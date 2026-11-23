import Foundation
import Testing
@testable import _132Fixer

@Suite("ShellCommands")
struct ShellCommandsTests {

    // Regression test for a real bug (found on-device): without a
    // Library/Keychains, Zoom fails to launch with "Could not find the
    // keychain to store 'Zoom'" inside the isolated instance home.
    @Test func makePrepareInstanceHomeDirectoryCommandSymlinksKeychains() {
        let cmd = ShellCommands.makePrepareInstanceHomeDirectoryCommand(
            homeDirectory: "/Users/me/Library/Application Support/1132Fixer/ZoomInstances/instance-2/Home",
            realHomeDirectory: "/Users/me"
        )
        #expect(cmd.contains("Library/Keychains"))
        #expect(cmd.contains(#"/bin/ln -s "$real_home/Library/Keychains" "$home/Library/Keychains""#))
    }

    // Regression test for a real bug: makeLaunchZoomCommand used to wrap its
    // script in an extra `/bin/bash -c '...'`, and since the caller already
    // runs the whole returned string via `Process(bash, ["-c", <string>])`,
    // any shellSingleQuote'd value spliced inside that already-open outer
    // single quote silently closed it at the first embedded `'`, dropping
    // out of quoting and word-splitting the rest on whitespace. Invisible
    // for "/Applications/zoom.us.app" (no spaces); with a real Mac, verified
    // to silently truncate/corrupt into a no-op script (exit 0, zero output)
    // for any path under "Library/Application Support/...".
    @Test func makeLaunchZoomCommandHandlesPathsWithSpaces() throws {
        let bundlePath = "/Users/me/Library/Application Support/1132Fixer/ZoomInstances/instance-2/zoom.us.app"
        let binaryPath = ShellCommands.zoomBinaryPath(forAppPath: bundlePath)
        let home = "/Users/me/Library/Application Support/1132Fixer/ZoomInstances/instance-2/Home"
        let cmd = ShellCommands.makeLaunchZoomCommand(
            zoomBinaryPath: binaryPath,
            zoomBinaryExists: true,
            homeDirectory: home,
            stopScopeBundlePath: bundlePath
        )

        #expect(!cmd.contains("/bin/bash -c '"))
        #expect(cmd.contains("zoom_binary='\(binaryPath)'"))
        #expect(cmd.contains("export HOME='\(home)'"))
        #expect(cmd.contains("pgrep -f '\(bundlePath)'"))

        // Confirm the real shell parses it as valid, non-corrupted syntax.
        let syntaxCheck = Process()
        syntaxCheck.executableURL = URL(fileURLWithPath: "/bin/bash")
        syntaxCheck.arguments = ["-n", "-c", cmd]
        syntaxCheck.standardOutput = Pipe()
        syntaxCheck.standardError = Pipe()
        try syntaxCheck.run()
        syntaxCheck.waitUntilExit()
        #expect(syntaxCheck.terminationStatus == 0)
    }

    // MARK: - Shell Quoting

    @Test func shellSingleQuoteSimple() {
        #expect(ShellCommands.shellSingleQuote("hello") == "'hello'")
    }

    @Test func shellSingleQuoteWithSingleQuote() {
        let result = ShellCommands.shellSingleQuote("it's")
        #expect(result.contains("'\"'\"'"))
    }

    @Test func shellSingleQuoteEmpty() {
        #expect(ShellCommands.shellSingleQuote("") == "''")
    }

    @Test func shellSingleQuoteSpecialChars() {
        #expect(ShellCommands.shellSingleQuote("a b$c;d|e") == "'a b$c;d|e'")
    }

    // MARK: - MAC Address Validation

    @Test func validMACAddress() {
        #expect(ShellCommands.isValidMACAddress("02:ab:cd:ef:12:34"))
        #expect(ShellCommands.isValidMACAddress("AA:BB:CC:DD:EE:FF"))
    }

    @Test func invalidMACAddress() {
        #expect(!ShellCommands.isValidMACAddress(""))
        #expect(!ShellCommands.isValidMACAddress("not-a-mac"))
        #expect(!ShellCommands.isValidMACAddress("02:ab:cd:ef:12"))
        #expect(!ShellCommands.isValidMACAddress("02:ab:cd:ef:12:34:56"))
        #expect(!ShellCommands.isValidMACAddress("02-ab-cd-ef-12-34"))
        #expect(!ShellCommands.isValidMACAddress("GG:HH:II:JJ:KK:LL"))
    }

    @Test func generateRandomMACAddress() throws {
        let mac = try ShellCommands.generateRandomMACAddress()
        #expect(ShellCommands.isValidMACAddress(mac))

        let firstByte = UInt8(mac.prefix(2), radix: 16)!
        #expect(firstByte & 0x02 != 0, "Locally administered bit should be set")
        #expect(firstByte & 0x01 == 0, "Unicast bit should be clear")
    }

    @Test func generatedMACsAreRandom() throws {
        let mac1 = try ShellCommands.generateRandomMACAddress()
        let mac2 = try ShellCommands.generateRandomMACAddress()
        #expect(mac1 != mac2)
    }

    // MARK: - Interface Name Validation

    @Test func safeInterfaceNames() {
        #expect(ShellCommands.isSafeInterfaceName("en0"))
        #expect(ShellCommands.isSafeInterfaceName("en1"))
        #expect(ShellCommands.isSafeInterfaceName("bridge0"))
    }

    @Test func unsafeInterfaceNames() {
        #expect(!ShellCommands.isSafeInterfaceName(""))
        #expect(!ShellCommands.isSafeInterfaceName("en 0"))
        #expect(!ShellCommands.isSafeInterfaceName("en0;rm"))
        #expect(!ShellCommands.isSafeInterfaceName("en0|cat"))
        #expect(!ShellCommands.isSafeInterfaceName("../etc"))
    }

    // MARK: - Parse Default Route

    @Test func parseDefaultRouteInterface() throws {
        let output = """
           route to: default
        destination: default
               mask: default
            gateway: 192.168.1.1
          interface: en0
              flags: <UP,GATEWAY,DONE,STATIC,PRCLONING,GLOBAL>
        """
        let device = try ShellCommands.parseDefaultRouteInterface(from: output)
        #expect(device == "en0")
    }

    @Test func parseDefaultRouteNoInterface() {
        let output = "route: writing to routing socket: not in table"
        #expect(throws: (any Error).self) {
            try ShellCommands.parseDefaultRouteInterface(from: output)
        }
    }

    @Test func parseDefaultRouteVPNInterface() {
        let output = """
           route to: default
          interface: utun0
        """
        #expect(throws: (any Error).self) {
            try ShellCommands.parseDefaultRouteInterface(from: output)
        }
    }

    // MARK: - Parse Hardware Ports

    @Test func parseHardwarePorts() {
        let output = """
        Hardware Port: Wi-Fi
        Device: en0
        Ethernet Address: aa:bb:cc:dd:ee:ff

        Hardware Port: Thunderbolt Ethernet Slot 1
        Device: en1
        Ethernet Address: 11:22:33:44:55:66
        """
        let result = ShellCommands.parseHardwarePorts(from: output)
        #expect(result["en0"] == "Wi-Fi")
        #expect(result["en1"] == "Thunderbolt Ethernet Slot 1")
    }

    @Test func parseHardwarePortsEmpty() {
        let result = ShellCommands.parseHardwarePorts(from: "")
        #expect(result.isEmpty)
    }

    // MARK: - Classify Interface

    @Test func classifyWiFi() throws {
        let kind = try ShellCommands.classifySupportedInterface(hardwarePortName: "Wi-Fi")
        #expect(kind == .wifi)
    }

    @Test func classifyEthernet() throws {
        let kind = try ShellCommands.classifySupportedInterface(hardwarePortName: "Thunderbolt Ethernet Slot 1")
        #expect(kind == .ethernet)
    }

    @Test func classifyUSBLANAsEthernet() throws {
        let kind = try ShellCommands.classifySupportedInterface(hardwarePortName: "USB 10/100/1000 LAN")
        #expect(kind == .ethernet)
    }

    @Test func classifyUnsupported() {
        #expect(throws: (any Error).self) {
            try ShellCommands.classifySupportedInterface(hardwarePortName: "Bluetooth PAN")
        }
    }

    // MARK: - Parse Network Service Order

    @Test func parseNetworkServiceOrder() {
        let output = """
        (1) Wi-Fi
        (Hardware Port: Wi-Fi, Device: en0)

        (2) Thunderbolt Ethernet Slot 1
        (Hardware Port: Thunderbolt Ethernet Slot 1, Device: en1)
        """
        let result = ShellCommands.parseNetworkServiceOrder(from: output)
        #expect(result["en0"] == "Wi-Fi")
        #expect(result["en1"] == "Thunderbolt Ethernet Slot 1")
    }

    @Test func parseNetworkServiceOrderSkipsDisabled() {
        let output = """
        An asterisk (*) denotes that a network service is disabled.
        (1) Wi-Fi
        (Hardware Port: Wi-Fi, Device: en0)

        (*2) Thunderbolt Ethernet
        (Hardware Port: Thunderbolt Ethernet, Device: en1)
        """
        let result = ShellCommands.parseNetworkServiceOrder(from: output)
        #expect(result["en0"] == "Wi-Fi")
        #expect(result["en1"] == nil)
    }

    // MARK: - AppleScript Generation

    @Test func appleScriptDoShellScript() {
        let result = ShellCommands.appleScriptDoShellScript("echo hello", administratorPrivileges: false)
        #expect(result == #"do shell script "echo hello""#)
    }

    @Test func appleScriptDoShellScriptAdmin() {
        let result = ShellCommands.appleScriptDoShellScript("echo hello", administratorPrivileges: true)
        #expect(result == #"do shell script "echo hello" with administrator privileges"#)
    }

    @Test func appleScriptEscapesBackslashes() {
        let result = ShellCommands.appleScriptDoShellScript(#"echo \"test\""#, administratorPrivileges: false)
        #expect(result.contains("\\\\"))
    }

    // MARK: - VPN Detection

    @Test func vpnDetection() {
        #expect(throws: (any Error).self) { try ShellCommands.ensureVPNIsNotActive(interfaceName: "utun0") }
        #expect(throws: (any Error).self) { try ShellCommands.ensureVPNIsNotActive(interfaceName: "ppp0") }
        #expect(throws: (any Error).self) { try ShellCommands.ensureVPNIsNotActive(interfaceName: "ipsec0") }
        try! ShellCommands.ensureVPNIsNotActive(interfaceName: "en0")
        try! ShellCommands.ensureVPNIsNotActive(interfaceName: "en1")
    }

    @Test func vpnErrorHasSpecificCode() {
        do {
            try ShellCommands.ensureVPNIsNotActive(interfaceName: "utun0")
            Issue.record("Expected throw")
        } catch {
            let nsError = error as NSError
            #expect(nsError.domain == "1132Fixer")
            #expect(nsError.code == ShellCommands.vpnDetectedErrorCode)
        }
    }

    // MARK: - Spoof Command Generation

    @Test func makeSpoofCommand() {
        let cmd = ShellCommands.makeSpoofCommand(device: "en0", spoofedMAC: "02:ab:cd:ef:12:34", networkService: "Wi-Fi")
        #expect(cmd.contains("ifconfig"))
        #expect(cmd.contains("'en0'"))
        #expect(cmd.contains("'02:ab:cd:ef:12:34'"))
        #expect(cmd.contains("networksetup"))
        #expect(cmd.contains("'Wi-Fi'"))
    }

    @Test func makeVerifyMACCommand() {
        let cmd = ShellCommands.makeVerifyMACCommand(device: "en0")
        #expect(cmd.contains("ifconfig"))
        #expect(cmd.contains("'en0'"))
        #expect(cmd.contains("ether"))
    }

    @Test func normalizePrivateAddressModeOutput() {
        #expect(ShellCommands.normalizePrivateAddressModeOutput("Rotating\n") == "rotating")
        #expect(ShellCommands.normalizePrivateAddressModeOutput("** Error: The command is not recognized.") == "unsupported")
        #expect(ShellCommands.normalizePrivateAddressModeOutput("networksetup -listnetworkserviceorder\nnetworksetup -printcommands") == "unsupported")
    }

    @Test func makeResetZoomDataCommandUsesProvidedHome() {
        let cmd = ShellCommands.makeResetZoomDataCommand(homeDirectory: "/Users/test user")
        #expect(cmd.contains("home='/Users/test user'"))
        #expect(cmd.contains("Application Support/zoom.us"))
        #expect(cmd.contains("exit \"$remaining\""))
    }

    // The backup script keeps the upstream `backups_root` variable (used by the
    // prune-old-backups loop) but must derive it from the *provided* home
    // directory, not from `$HOME`. The isolated second Zoom instance runs with
    // its own home, so a `$HOME`-based root would prune and write the wrong
    // instance's backups.
    @Test func makeBackupZoomDataCommandUsesProvidedHomeForBackupsRoot() {
        let cmd = ShellCommands.makeBackupZoomDataCommand(homeDirectory: "/Users/test user")
        #expect(cmd.contains("home='/Users/test user'"))
        #expect(cmd.contains(#"backups_root="$home/Library/Application Support/1132Fixer/Backups""#))
        #expect(!cmd.contains("$HOME/Library/Application Support/1132Fixer"))
        #expect(cmd.contains(#"backup_dir="$backups_root/"#))
        #expect(cmd.contains(#"for backup in "$backups_root"/*"#))
    }

    @Test func zoomSandboxProfileAllowsCameraAndMicrophone() {
        #expect(ShellCommands.zoomSandboxProfile.contains("(allow device-camera)"))
        #expect(ShellCommands.zoomSandboxProfile.contains("(allow device-microphone)"))
        #expect(ShellCommands.zoomSandboxProfile.contains("(allow iokit-get-properties)"))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""AppleH13CamInUserClient""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""AppleUSBHostFrameworkInterfaceClient""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""IOUSBInterfaceUserClientV3""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.cmio.VDCAssistant""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.tccd""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.tccd.system""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.applecamerad""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.appleh13camerad""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.appleh16camerad""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.cmio.AVCAssistant""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.cmio.IIDCVideoAssistant""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.cmio.iOSScreenCaptureAssistant""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.cmio.registerassistantservice.system-extensions""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.cmio.system-extensions""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.coremedia.endpoint.xpc""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.mediaexperience.endpoint.xpc""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.runningboard""#))
        #expect(ShellCommands.zoomSandboxProfile.contains(#""com.apple.videoconference.camera""#))
    }

    @Test func stopZoomCommandsClearCaptureHelpers() {
        #expect(ShellCommands.stopZoom.contains(#""caphost""#))
        #expect(ShellCommands.stopZoom.contains(#""CptHost""#))

        let cmd = ShellCommands.makeLaunchZoomCommand(zoomBinaryExists: true)
        #expect(cmd.contains(#""caphost""#))
        #expect(cmd.contains(#""CptHost""#))
    }

    @Test func makeLaunchZoomCommandUsesPersistentSandboxOnly() {
        let cmd = ShellCommands.makeLaunchZoomCommand(zoomBinaryExists: true)
        #expect(cmd.contains("Launch mode: persistentSandbox"))
        #expect(cmd.contains("/usr/bin/sandbox-exec"))
        #expect(!cmd.contains(#"/usr/bin/open -a "zoom.us""#))
        #expect(!cmd.contains("launch_normal_zoom"))
        #expect(!cmd.contains("normalOpen"))
    }

    @Test func makeLaunchZoomCommandFailsWhenZoomBinaryIsMissing() {
        let cmd = ShellCommands.makeLaunchZoomCommand(zoomBinaryExists: false)
        #expect(cmd.contains("Launch mode: sandboxRequiredMissingBinary"))
        #expect(cmd.contains("Zoom must be launched in sandbox mode"))
        #expect(!cmd.contains(#"/usr/bin/open -a "zoom.us""#))
        #expect(!cmd.contains("/usr/bin/sandbox-exec"))
    }

    // MARK: - Custom Zoom Location

    @Test func zoomBinaryPathIsDerivedFromAppBundlePath() {
        #expect(ShellCommands.zoomBinaryPath(forAppPath: "/Applications/zoom.us.app")
            == "/Applications/zoom.us.app/Contents/MacOS/zoom.us")
        #expect(ShellCommands.zoomBinaryPath(forAppPath: "/Users/me/Apps/zoom.us.app")
            == "/Users/me/Apps/zoom.us.app/Contents/MacOS/zoom.us")
    }

    @Test func makeLaunchZoomCommandUsesCustomBinaryPath() {
        let customBinary = "/Users/me/Apps/zoom.us.app/Contents/MacOS/zoom.us"
        let cmd = ShellCommands.makeLaunchZoomCommand(zoomBinaryPath: customBinary, zoomBinaryExists: true)
        #expect(cmd.contains(customBinary))
        #expect(cmd.contains("Launch mode: persistentSandbox"))
        #expect(cmd.contains("/usr/bin/sandbox-exec"))
    }

    @Test func makeLaunchZoomCommandMissingBinaryMentionsCustomPath() {
        let customBinary = "/Users/me/Apps/zoom.us.app/Contents/MacOS/zoom.us"
        let cmd = ShellCommands.makeLaunchZoomCommand(zoomBinaryPath: customBinary, zoomBinaryExists: false)
        #expect(cmd.contains("Launch mode: sandboxRequiredMissingBinary"))
        #expect(cmd.contains(customBinary))
        #expect(!cmd.contains("/usr/bin/sandbox-exec"))
    }

    // MARK: - Machine Architecture

    @Test func machineArchitecture() {
        let arch = ShellCommands.machineArchitecture()
        #expect(!arch.isEmpty)
        #expect(arch == "arm64" || arch == "x86_64")
    }

    // MARK: - Zoom Instance Model

    @Test func zoomInstanceDefaultIsMarkedDefaultWithNilHomeOverride() {
        let instance = ZoomInstance.default
        #expect(instance.id == ZoomInstance.defaultID)
        #expect(instance.isDefault)
        #expect(instance.bundleIdentifier == ZoomInstance.defaultBundleIdentifier)
        #expect(instance.homeDirectoryOverride == nil)
        #expect(instance.effectiveHomeDirectory == NSHomeDirectory())
    }

    @Test func zoomInstanceBinaryPathDerivedFromAppPath() {
        let instance = ZoomInstance(
            id: "instance-2",
            label: "Second Instance",
            appPath: "/Users/me/Library/Application Support/1132Fixer/ZoomInstances/instance-2/zoom.us.app",
            bundleIdentifier: "us.zoom.xos.instance-2",
            isDefault: false,
            homeDirectoryOverride: "/Users/me/Library/Application Support/1132Fixer/ZoomInstances/instance-2/Home"
        )
        #expect(instance.binaryPath == "/Users/me/Library/Application Support/1132Fixer/ZoomInstances/instance-2/zoom.us.app/Contents/MacOS/zoom.us")
        #expect(instance.effectiveHomeDirectory == instance.homeDirectoryOverride)
    }

    // MARK: - Instance-Scoped Stop Command

    @Test func makeStopZoomProcessesCommandUnscopedMatchesGlobalStopZoom() {
        #expect(ShellCommands.makeStopZoomProcessesCommand(scopedToBundlePath: nil) == ShellCommands.stopZoom)
    }

    @Test func makeStopZoomProcessesCommandScopedUsesPathBasedPgrep() {
        let cmd = ShellCommands.makeStopZoomProcessesCommand(scopedToBundlePath: "/Users/me/Apps/zoom-instance2.app")
        #expect(cmd.contains("pgrep -f"))
        #expect(cmd.contains("'/Users/me/Apps/zoom-instance2.app'"))
        #expect(!cmd.contains(#"pgrep -x "zoom.us""#))
        #expect(!cmd.contains("killall"))
    }

    // MARK: - Instance-Scoped Launch Command

    @Test func makeLaunchZoomCommandDefaultParamsMatchLegacyBehavior() {
        let legacy = ShellCommands.makeLaunchZoomCommand(zoomBinaryExists: true)
        let withDefaults = ShellCommands.makeLaunchZoomCommand(zoomBinaryPath: ShellCommands.zoomBinaryPath, zoomBinaryExists: true)
        #expect(legacy == withDefaults)
        #expect(legacy.contains(#"/usr/bin/pgrep -x "zoom.us" >/dev/null 2>&1"#))
        #expect(legacy.contains(": # no HOME override; using the inherited environment"))
    }

    @Test func makeLaunchZoomCommandWithHomeDirectoryExportsHome() {
        let cmd = ShellCommands.makeLaunchZoomCommand(
            zoomBinaryPath: ShellCommands.zoomBinaryPath,
            zoomBinaryExists: true,
            homeDirectory: "/Users/me/Library/Application Support/1132Fixer/ZoomInstances/instance-2/Home"
        )
        #expect(cmd.contains("export HOME="))
        #expect(cmd.contains("'/Users/me/Library/Application Support/1132Fixer/ZoomInstances/instance-2/Home'"))
    }

    @Test func makeLaunchZoomCommandWithStopScopeUsesPathBasedMatching() {
        let bundlePath = "/Users/me/Library/Application Support/1132Fixer/ZoomInstances/instance-2/zoom.us.app"
        let cmd = ShellCommands.makeLaunchZoomCommand(
            zoomBinaryPath: ShellCommands.zoomBinaryPath(forAppPath: bundlePath),
            zoomBinaryExists: true,
            stopScopeBundlePath: bundlePath
        )
        #expect(cmd.contains("pgrep -f"))
        #expect(cmd.contains("'\(bundlePath)'"))
        #expect(!cmd.contains(#"pgrep -x "zoom.us""#))
        #expect(cmd.contains("Launch mode: persistentSandbox"))
        #expect(cmd.contains("/usr/bin/sandbox-exec"))
        #expect(!cmd.contains(#"/usr/bin/open -a "zoom.us""#))
    }

    // MARK: - Bundle Duplication & Signing

    @Test func makeDuplicateAndSignZoomBundleCommandStripsXattrsBeforeSigning() {
        let cmd = ShellCommands.makeDuplicateAndSignZoomBundleCommand(
            sourceAppPath: "/Applications/zoom.us.app",
            destinationAppPath: "/Users/me/Library/Application Support/1132Fixer/ZoomInstances/instance-2/zoom.us.app",
            newBundleIdentifier: "us.zoom.xos.instance-2",
            newDisplayName: "Second Instance"
        )
        #expect(cmd.contains("/usr/bin/xattr -cr"))
        let xattrRange = cmd.range(of: "/usr/bin/xattr -cr")
        let codesignRange = cmd.range(of: "/usr/bin/codesign --force --deep -s -")
        #expect(xattrRange != nil && codesignRange != nil)
        if let xattrRange, let codesignRange {
            #expect(xattrRange.lowerBound < codesignRange.lowerBound, "xattr must be stripped before signing")
        }
        #expect(cmd.contains("CFBundleIdentifier"))
        #expect(cmd.contains("'us.zoom.xos.instance-2'"))
        #expect(cmd.contains("codesign --verify"))
    }

    @Test func makeDuplicateAndSignZoomBundleCommandRemovesUpdaterHelpersBeforeSigning() {
        let cmd = ShellCommands.makeDuplicateAndSignZoomBundleCommand(
            sourceAppPath: "/Applications/zoom.us.app",
            destinationAppPath: "/Users/me/Library/Application Support/1132Fixer/ZoomInstances/instance-2/zoom.us.app",
            newBundleIdentifier: "us.zoom.xos.instance-2",
            newDisplayName: "Second Instance"
        )
        #expect(cmd.contains("Contents/Library/LaunchAgents/ZoomUpdater.app"))
        #expect(cmd.contains("Contents/Library/LaunchAgents/ArchUpdater.app"))
        let removalRange = cmd.range(of: "ZoomUpdater.app")
        let codesignRange = cmd.range(of: "/usr/bin/codesign --force --deep -s -")
        if let removalRange, let codesignRange {
            #expect(removalRange.lowerBound < codesignRange.lowerBound, "updater helpers must be removed before signing")
        } else {
            Issue.record("Expected both updater removal and codesign to be present")
        }
    }

    // MARK: - Instance Home Directory Preparation

    @Test func makePrepareInstanceHomeDirectoryCommandSymlinksSharedFolders() {
        let cmd = ShellCommands.makePrepareInstanceHomeDirectoryCommand(
            homeDirectory: "/Users/me/Library/Application Support/1132Fixer/ZoomInstances/instance-2/Home",
            realHomeDirectory: "/Users/me"
        )
        #expect(cmd.contains("Library/Application Support"))
        #expect(cmd.contains("Desktop Documents Downloads Movies"))
        #expect(cmd.contains("/bin/ln -s"))
    }
}
