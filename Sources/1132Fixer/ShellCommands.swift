import Foundation

/// Resolves the Zoom application location, allowing the user to select a custom
/// path when Zoom is not installed in the default `/Applications` location.
///
/// Sandbox-mode launch behavior is unchanged: the resolved binary is always run
/// through `sandbox-exec`. Only the location of the `zoom.us.app` bundle is
/// configurable.
enum ZoomLocation {
    private static let defaultsKey = "customZoomAppPath"

    static var defaultAppPath: String { ShellCommands.defaultZoomAppPath }

    /// The user-selected `zoom.us.app` bundle path, if one has been chosen.
    static var customAppPath: String? {
        get {
            let value = UserDefaults.standard.string(forKey: defaultsKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (value?.isEmpty == false) ? value : nil
        }
        set {
            let defaults = UserDefaults.standard
            if let path = newValue?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
                defaults.set(path, forKey: defaultsKey)
            } else {
                defaults.removeObject(forKey: defaultsKey)
            }
        }
    }

    /// The `zoom.us.app` bundle path currently in effect (custom if set, else default).
    static var appPath: String { customAppPath ?? defaultAppPath }

    /// The Zoom executable path currently in effect.
    static var binaryPath: String { ShellCommands.zoomBinaryPath(forAppPath: appPath) }

    /// Whether a usable Zoom executable exists at the currently-effective location.
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: binaryPath) }

    /// Validates that a chosen bundle path is a `zoom.us.app` containing the Zoom
    /// executable. Returns the normalized bundle path, or `nil` if invalid.
    static func validatedAppPath(_ selectedPath: String) -> String? {
        let path = selectedPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return nil }
        let binary = ShellCommands.zoomBinaryPath(forAppPath: path)
        guard FileManager.default.fileExists(atPath: binary) else { return nil }
        return path
    }
}

/// Represents one Zoom client 1132 Fixer can manage. The default instance
/// reproduces today's single-instance behavior exactly (real `$HOME`, the
/// `us.zoom.xos` bundle id, global process matching). Additional instances
/// are duplicated/ad-hoc-signed copies of the Zoom bundle with a rewritten
/// `CFBundleIdentifier` (required to defeat Zoom's own single-instance lock)
/// and an isolated `$HOME`, so their Zoom login/data state does not collide
/// with the default instance or with each other.
struct ZoomInstance: Identifiable, Codable, Equatable {
    static let defaultID = "default"
    static let defaultBundleIdentifier = "us.zoom.xos"

    let id: String
    var label: String
    var appPath: String
    var bundleIdentifier: String
    var isDefault: Bool
    /// `nil` for the default instance (uses the real `NSHomeDirectory()`).
    var homeDirectoryOverride: String?

    var binaryPath: String { ShellCommands.zoomBinaryPath(forAppPath: appPath) }

    var effectiveHomeDirectory: String {
        homeDirectoryOverride ?? NSHomeDirectory()
    }

    static var `default`: ZoomInstance {
        ZoomInstance(
            id: defaultID,
            label: "Default",
            appPath: ZoomLocation.appPath,
            bundleIdentifier: defaultBundleIdentifier,
            isDefault: true,
            homeDirectoryOverride: nil
        )
    }
}

/// Persists additional (non-default) `ZoomInstance` definitions across
/// launches. The default instance is never stored here — it is always
/// derived live from `ZoomLocation`.
enum ZoomInstanceStore {
    private static let defaultsKey = "zoomInstances"

    static func load() -> [ZoomInstance] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([ZoomInstance].self, from: data)
        else {
            return []
        }
        return decoded
    }

    static func save(_ additionalInstances: [ZoomInstance]) {
        guard let data = try? JSONEncoder().encode(additionalInstances) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }
}

enum ShellCommands {
    static let bashPath = "/bin/bash"
    static let osascriptPath = "/usr/bin/osascript"
    static let defaultZoomAppPath = "/Applications/zoom.us.app"

    /// Derives the Zoom executable path from a `zoom.us.app` bundle path.
    static func zoomBinaryPath(forAppPath appPath: String) -> String {
        (appPath as NSString).appendingPathComponent("Contents/MacOS/zoom.us")
    }

    /// Binary path for the default install location. A user-selected location is
    /// resolved through `ZoomLocation` and passed explicitly where it matters.
    static let zoomBinaryPath = "/Applications/zoom.us.app/Contents/MacOS/zoom.us"

    // MARK: - Shell Quoting

    static func shellSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: #"'"'"'"#) + "'"
    }

    static func appleScriptDoShellScript(_ command: String, administratorPrivileges: Bool) -> String {
        let escapedCommand = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let privilegeClause = administratorPrivileges ? " with administrator privileges" : ""
        return "do shell script \"\(escapedCommand)\"\(privilegeClause)"
    }

    // MARK: - Command Strings

    static let stopZoom = #"""
    zoom_processes="zoom.us caphost CptHost"
    if /usr/bin/pgrep -x "zoom.us" >/dev/null 2>&1 || /usr/bin/pgrep -x "caphost" >/dev/null 2>&1 || /usr/bin/pgrep -x "CptHost" >/dev/null 2>&1; then
      for proc in $zoom_processes; do
        /usr/bin/killall "$proc" 2>/dev/null || true
      done
      echo "Zoom was running and has been closed."
      for i in {1..10}; do
        if ! /usr/bin/pgrep -x "zoom.us" >/dev/null 2>&1 && ! /usr/bin/pgrep -x "caphost" >/dev/null 2>&1 && ! /usr/bin/pgrep -x "CptHost" >/dev/null 2>&1; then
          break
        fi
        /bin/sleep 0.5
      done
      if /usr/bin/pgrep -x "zoom.us" >/dev/null 2>&1 || /usr/bin/pgrep -x "caphost" >/dev/null 2>&1 || /usr/bin/pgrep -x "CptHost" >/dev/null 2>&1; then
        for proc in $zoom_processes; do
          /usr/bin/killall -9 "$proc" 2>/dev/null || true
        done
        /bin/sleep 1
      fi
    fi
    """#

    static let stopZoomUpdaters = #"""
    for proc in zAutoUpdate zPTUpdaterUI ZoomUpdater; do
      /usr/bin/pkill -x "$proc" 2>/dev/null || true
    done

    for domain in gui/"$(/usr/bin/id -u)" user; do
      for label in us.zoom.zAutoUpdate us.zoom.ZoomUpdater us.zoom.zPTUpdaterUI; do
        /bin/launchctl bootout "$domain" "/Library/LaunchAgents/$label.plist" 2>/dev/null || true
        /bin/launchctl bootout "$domain" "$HOME/Library/LaunchAgents/$label.plist" 2>/dev/null || true
        /bin/launchctl disable "$domain/$label" 2>/dev/null || true
      done
    done
    """#

    static func makeResetAndRefreshDNSCommand(homeDirectory: String) -> String {
        """
        (
        \(makeResetZoomDataCommand(homeDirectory: homeDirectory))
        )
        reset_status=$?
        /usr/bin/dscacheutil -flushcache
        dns_status=$?
        /usr/bin/killall -HUP mDNSResponder || dns_status=$?
        printf '\n__1132_RESET_STATUS__=%s\n__1132_DNS_STATUS__=%s\n' "$reset_status" "$dns_status"
        """
    }

    static func makeResetZoomDataCommand(homeDirectory: String) -> String {
        let home = shellSingleQuote(homeDirectory)
        return """
        home=\(home)
        zoom_data="$home/Library/Application Support/zoom.us"
        zoom_cache="$home/Library/Caches/us.zoom.xos"
        zoom_prefs="$home/Library/Preferences/us.zoom.xos.plist"
        zoom_logs="$home/Library/Logs/zoom.us.log"
        zoom_saved_state="$home/Library/Saved Application State/us.zoom.xos.savedState"

        /bin/rm -rf "$zoom_data" "$zoom_cache" "$zoom_prefs" "$zoom_saved_state"
        /bin/rm -f "$zoom_logs"*
        HOME="$home" /usr/bin/defaults delete us.zoom.xos >/dev/null 2>&1 || true

        remaining=0
        for path in "$zoom_data" "$zoom_cache" "$zoom_prefs" "$zoom_saved_state"; do
          if [ -e "$path" ]; then
            echo "Warning: Could not remove $path" >&2
            remaining=1
          fi
        done

        if /bin/ls "$zoom_logs"* >/dev/null 2>&1; then
          echo "Warning: Could not remove Zoom log files matching $zoom_logs*" >&2
          remaining=1
        fi

        exit "$remaining"
        """
    }

    static func makeBackupZoomDataCommand(homeDirectory: String) -> String {
        let timestamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let home = shellSingleQuote(homeDirectory)
        return """
        home=\(home)
        backups_root="$home/Library/Application Support/1132Fixer/Backups"
        backup_dir="$backups_root/\(timestamp)"
        mkdir -p "$backup_dir"
        for src in \
          "$home/Library/Application Support/zoom.us" \
          "$home/Library/Caches/us.zoom.xos" \
          "$home/Library/Preferences/us.zoom.xos.plist" \
          "$home/Library/Saved Application State/us.zoom.xos.savedState"; do
          [ -e "$src" ] && cp -a "$src" "$backup_dir/" 2>/dev/null || true
        done

        backup_count=0
        for backup in "$backups_root"/*; do
          [ -d "$backup" ] || continue
          backup_count=$((backup_count + 1))
        done
        backups_to_delete=$((backup_count - 3))
        for backup in "$backups_root"/*; do
          [ "$backups_to_delete" -gt 0 ] || break
          [ -d "$backup" ] || continue
          rm -rf "$backup"
          backups_to_delete=$((backups_to_delete - 1))
        done

        echo "$backup_dir"
        """
    }

    // MARK: - MAC Address

    static func generateRandomMACAddress() throws -> String {
        var bytes = (0..<6).map { _ in UInt8.random(in: 0...255) }
        bytes[0] = (bytes[0] | 0x02) & 0xFE // locally administered + unicast

        let mac = bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
        guard isValidMACAddress(mac) else {
            throw NSError(
                domain: "1132Fixer",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Generate MAC address: Failed to generate a valid MAC address."]
            )
        }
        return mac
    }

    static func isValidMACAddress(_ value: String) -> Bool {
        let pattern = #"^[0-9a-fA-F]{2}(:[0-9a-fA-F]{2}){5}$"#
        return value.range(of: pattern, options: .regularExpression) != nil
    }

    // MARK: - Interface Validation

    static func isSafeInterfaceName(_ value: String) -> Bool {
        let pattern = #"^[a-zA-Z0-9]+$"#
        return value.range(of: pattern, options: .regularExpression) != nil
    }

    // MARK: - Network Parsing

    enum InterfaceKind: String {
        case wifi = "Wi-Fi"
        case ethernet = "Ethernet"
    }

    struct InterfaceInfo {
        let device: String
        let hardwarePort: String
        let networkService: String
        let kind: InterfaceKind
    }

    static func parseDefaultRouteInterface(from output: String) throws -> String {
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("interface:") else { continue }

            let value = line.dropFirst("interface:".count).trimmingCharacters(in: .whitespaces)
            guard isSafeInterfaceName(value) else {
                throw NSError(domain: "1132Fixer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Detect active network interface: Invalid interface name '\(value)'."])
            }
            try ensureVPNIsNotActive(interfaceName: value)
            return value
        }

        throw NSError(domain: "1132Fixer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Detect active network interface: No default route interface was found. Make sure you are connected to Wi-Fi or Ethernet. If you just disconnected a VPN, wait a few seconds for your connection to restore and try again."])
    }

    static func ensureVPNIsNotActive(interfaceName: String) throws {
        let normalized = interfaceName.lowercased()
        let vpnPrefixes = ["utun", "ipsec", "ppp", "tun", "tap"]

        if vpnPrefixes.contains(where: normalized.hasPrefix) {
            throw NSError(domain: "1132Fixer", code: vpnDetectedErrorCode, userInfo: [NSLocalizedDescriptionKey: """
VPN detected on interface '\(interfaceName)'. \
MAC spoofing cannot work while a VPN is active because the VPN tunnel hides your real network interface. \
Turn off your VPN, wait a few seconds for your normal connection to restore, and run Start Zoom again.
"""])
        }
    }

    static func parseHardwarePorts(from output: String) -> [String: String] {
        var result: [String: String] = [:]
        var currentHardwarePort: String?

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)

            if line.hasPrefix("Hardware Port:") {
                currentHardwarePort = String(line.dropFirst("Hardware Port:".count)).trimmingCharacters(in: .whitespaces)
                continue
            }

            if line.hasPrefix("Device:"), let hardwarePort = currentHardwarePort {
                let device = String(line.dropFirst("Device:".count)).trimmingCharacters(in: .whitespaces)
                if isSafeInterfaceName(device) {
                    result[device] = hardwarePort
                }
            }
        }

        return result
    }

    static func classifySupportedInterface(hardwarePortName: String) throws -> InterfaceKind {
        let normalized = hardwarePortName.lowercased()

        if normalized.contains("wi-fi") || normalized.contains("wifi") {
            return .wifi
        }
        if normalized.contains("ethernet") {
            return .ethernet
        }
        if normalized.contains("usb") && normalized.contains("lan") {
            return .ethernet
        }

        throw NSError(domain: "1132Fixer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Detect active network interface: Active interface '\(hardwarePortName)' is not supported. Only Wi-Fi and Ethernet are supported."])
    }

    static func parseNetworkServiceOrder(from output: String) -> [String: String] {
        var result: [String: String] = [:]
        var pendingServiceName: String?

        let pattern = #"\(Hardware Port: .*?, Device: ([^)]+)\)"#
        let regex = try? NSRegularExpression(pattern: pattern)

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("("), let closingParen = line.firstIndex(of: ")"), line.index(after: closingParen) < line.endIndex {
                let serviceName = line[line.index(after: closingParen)...].trimmingCharacters(in: .whitespaces)
                let isDisabled = line.hasPrefix("(*")
                if !serviceName.isEmpty && !isDisabled {
                    pendingServiceName = serviceName
                } else {
                    pendingServiceName = nil
                }
                continue
            }

            guard line.hasPrefix("(Hardware Port:"), let serviceName = pendingServiceName, let regex else { continue }
            let nsLine = line as NSString
            let range = NSRange(location: 0, length: nsLine.length)
            guard let match = regex.firstMatch(in: line, options: [], range: range), match.numberOfRanges > 1 else { continue }

            let deviceRange = match.range(at: 1)
            guard deviceRange.location != NSNotFound else { continue }

            let device = nsLine.substring(with: deviceRange).trimmingCharacters(in: .whitespaces)
            if isSafeInterfaceName(device) {
                result[device] = serviceName
            }
        }

        return result
    }

    // MARK: - System Checks

    static func machineArchitecture() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let values = mirror.children.compactMap { child -> UInt8? in
            guard let value = child.value as? Int8, value != 0 else { return nil }
            return UInt8(value)
        }
        return String(bytes: values, encoding: .ascii) ?? "unknown"
    }

    static func isMacSpoofingBlockedOnWiFi() -> Bool {
        let isAppleSilicon = machineArchitecture() == "arm64"
        let isMacOS14OrLater = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 14
        return isAppleSilicon && isMacOS14OrLater
    }

    static let vpnDetectedErrorCode = 100

    // MARK: - Private Wi-Fi Address (Rotating MAC)

    static func makeGetPrivateAddressModeCommand(networkService: String) -> String {
        "/usr/sbin/networksetup -getPrivateNetworkAddress \(shellSingleQuote(networkService)) 2>/dev/null || echo 'unsupported'"
    }

    static func makeSetPrivateAddressModeCommand(networkService: String, mode: String) -> String {
        "/usr/sbin/networksetup -setPrivateNetworkAddress \(shellSingleQuote(networkService)) \(shellSingleQuote(mode))"
    }

    static func normalizePrivateAddressModeOutput(_ output: String) -> String {
        let normalizedLines = output
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }

        for mode in ["rotating", "fixed", "static", "off"] {
            if normalizedLines.contains(mode) {
                return mode
            }
        }

        let normalizedOutput = normalizedLines.joined(separator: "\n")
        if normalizedOutput.contains("not recognized")
            || normalizedOutput.contains("unsupported")
            || normalizedOutput.contains("networksetup -printcommands") {
            return "unsupported"
        }

        for mode in ["rotating", "fixed", "static", "off"] {
            if normalizedOutput.contains(mode) {
                return mode
            }
        }

        return normalizedOutput.isEmpty ? "unsupported" : normalizedOutput
    }

    /// Cycles the Wi-Fi interface off then on to generate a new rotating MAC address.
    /// The interface is always brought back up, even if the down step fails.
    static func makeRotatingMACResetCommand(device: String) -> String {
        let off = "/usr/sbin/networksetup -setairportpower \(shellSingleQuote(device)) off"
        let sleep1 = "/bin/sleep 1"
        let on = "/usr/sbin/networksetup -setairportpower \(shellSingleQuote(device)) on"
        let sleep2 = "/bin/sleep 2"
        // Always run `on`, regardless of whether `off` succeeded
        return "{ \(off); \(sleep1); } 2>/dev/null || true; \(on); \(sleep2)"
    }

    // MARK: - MAC Spoof Command

    static func makeSpoofCommand(device: String, spoofedMAC: String, networkService: String) -> String {
        let setMACCommand = "(/sbin/ifconfig \(shellSingleQuote(device)) lladdr \(shellSingleQuote(spoofedMAC)) || /sbin/ifconfig \(shellSingleQuote(device)) ether \(shellSingleQuote(spoofedMAC)))"
        let interfaceDownCommand = "/sbin/ifconfig \(shellSingleQuote(device)) down"
        let interfaceUpCommand = "/sbin/ifconfig \(shellSingleQuote(device)) up"
        let disableServiceCommand = "/usr/sbin/networksetup -setnetworkserviceenabled \(shellSingleQuote(networkService)) off"
        let enableServiceCommand = "/usr/sbin/networksetup -setnetworkserviceenabled \(shellSingleQuote(networkService)) on"
        let sleepShort = "/bin/sleep 1"
        let sleepReconnect = "/bin/sleep 2"

        let macAttempt = "(\(interfaceDownCommand) && \(sleepShort) && \(setMACCommand)) 2>/dev/null || true"
        let restoreUp = "\(interfaceUpCommand) 2>/dev/null || true"
        let recycleService = "\(disableServiceCommand) 2>/dev/null || true; \(sleepShort); \(enableServiceCommand)"
        return "\(macAttempt); \(restoreUp); \(sleepShort); \(recycleService); \(sleepReconnect)"
    }

    static func makeVerifyMACCommand(device: String) -> String {
        "/sbin/ifconfig \(shellSingleQuote(device)) | /usr/bin/awk '/^[[:space:]]*ether /{print $2; exit}'"
    }

    // MARK: - Launch Zoom

    // Zoom must stay inside sandbox-exec for this app. Do not replace this
    // profile-backed launch with /usr/bin/open or any other normal Zoom launch.
    static let zoomSandboxProfile = """
    (version 1)
    (allow default)

    ; Camera and microphone access must remain explicit because Zoom runs under
    ; sandbox-exec for the full session, including helper-based video capture.
    (allow device-camera)
    (allow device-microphone)
    (allow iokit-get-properties)
    (allow iokit-open
        (iokit-user-client-class "AppleAVE2UserClient")
        (iokit-user-client-class "AppleH13CamInUserClient")
        (iokit-user-client-class "AppleUSBHostFrameworkInterfaceClient")
        (iokit-user-client-class "H11ANEInDirectPathClient")
        (iokit-user-client-class "H1xANELoadBalancerClient")
        (iokit-user-client-class "H1xANELoadBalancerDirectPathClient")
        (iokit-user-client-class "IOSurfaceRootUserClient")
        (iokit-user-client-class "IOUSBDeviceUserClientV2")
        (iokit-user-client-class "IOUSBInterfaceUserClientV2")
        (iokit-user-client-class "IOUSBInterfaceUserClientV3")
        (iokit-user-client-class "IOUserUserClient")
        (iokit-user-client-class "RootDomainUserClient")
    )
    (allow mach-lookup
        (global-name "com.apple.SecurityServer")
        (global-name "com.apple.applecamerad")
        (global-name "com.apple.appleh13camerad")
        (global-name "com.apple.appleh16camerad")
        (global-name "com.apple.airplay.endpoint.xpc")
        (global-name "com.apple.audio.AudioComponentRegistrar")
        (global-name "com.apple.audio.AudioSession")
        (global-name "com.apple.audio.audiohald")
        (global-name "com.apple.audio.coreaudiod")
        (global-name "com.apple.cmio.AVCAssistant")
        (global-name "com.apple.cmio.VDCAssistant")
        (global-name "com.apple.cmio.AppleCameraAssistant")
        (global-name "com.apple.cmio.IIDCVideoAssistant")
        (global-name "com.apple.cmio.iOSScreenCaptureAssistant")
        (global-name "com.apple.cmio.registerassistantservice")
        (global-name "com.apple.cmio.registerassistantservice.system-extensions")
        (global-name "com.apple.cmio.system-extensions")
        (global-name "com.apple.coreservices.launchservicesd")
        (global-name "com.apple.coremedia.endpoint.xpc")
        (global-name "com.apple.coremedia.virtualdisplaycg")
        (global-name "com.apple.lsd.modifydb")
        (global-name "com.apple.mediaexperience.endpoint.xpc")
        (global-name "com.apple.pluginkit.pkd")
        (global-name "com.apple.rtcreportingd")
        (global-name "com.apple.runningboard")
        (global-name "com.apple.securityd.xpc")
        (global-name "com.apple.tccd")
        (global-name "com.apple.tccd.system")
        (global-name "com.apple.videoconference.camera")
        (global-name "com.apple.windowserver.active")
    )

    (deny iokit-get-properties
        (iokit-property "IOPlatformSerialNumber")
        (iokit-property "IOPlatformUUID")
        (iokit-property "board-id")
        (iokit-property "IOMACAddress")
    )
    (deny file-read-data
        (literal "/Library/Preferences/SystemConfiguration/NetworkInterfaces.plist")
    )
    """

    static func makeLaunchZoomCommand() -> String {
        makeLaunchZoomCommand(zoomBinaryPath: zoomBinaryPath)
    }

    static func makeLaunchZoomCommand(zoomBinaryPath: String) -> String {
        makeLaunchZoomCommand(
            zoomBinaryPath: zoomBinaryPath,
            zoomBinaryExists: FileManager.default.fileExists(atPath: zoomBinaryPath)
        )
    }

    static func makeLaunchZoomCommand(zoomBinaryExists: Bool) -> String {
        makeLaunchZoomCommand(zoomBinaryPath: zoomBinaryPath, zoomBinaryExists: zoomBinaryExists)
    }

    /// Stops Zoom processes. With `scopedToBundlePath == nil` this is
    /// identical to `stopZoom` (matches any "zoom.us"/"caphost"/"CptHost"
    /// process by name, i.e. every Zoom instance on the system) — the
    /// default instance's behavior is unchanged. When scoped to a bundle
    /// path, only processes launched from that specific instance's `.app`
    /// bundle are targeted (matched via `pgrep -f` against the full command
    /// line, since a duplicated instance's binary/helper processes are
    /// always invoked with their bundle's absolute path), leaving every
    /// other running instance untouched.
    static func makeStopZoomProcessesCommand(scopedToBundlePath bundlePath: String?) -> String {
        guard let bundlePath else {
            return stopZoom
        }
        let quotedPath = shellSingleQuote(bundlePath)
        return """
        zoom_instance_pids="$(/usr/bin/pgrep -f \(quotedPath) 2>/dev/null)"
        if [ -n "$zoom_instance_pids" ]; then
          kill $zoom_instance_pids 2>/dev/null || true
          echo "Zoom instance was running and has been closed."
          for i in {1..10}; do
            zoom_instance_pids="$(/usr/bin/pgrep -f \(quotedPath) 2>/dev/null)"
            if [ -z "$zoom_instance_pids" ]; then
              break
            fi
            /bin/sleep 0.5
          done
          zoom_instance_pids="$(/usr/bin/pgrep -f \(quotedPath) 2>/dev/null)"
          if [ -n "$zoom_instance_pids" ]; then
            kill -9 $zoom_instance_pids 2>/dev/null || true
            /bin/sleep 1
          fi
        fi
        """
    }

    static func makeLaunchZoomCommand(
        zoomBinaryPath: String,
        zoomBinaryExists: Bool,
        homeDirectory: String? = nil,
        stopScopeBundlePath: String? = nil
    ) -> String {
        guard zoomBinaryExists else {
            return """
            echo "Launch mode: sandboxRequiredMissingBinary"
            echo "Error: Zoom must be launched in sandbox mode, but the Zoom binary was not found at \(zoomBinaryPath). Install Zoom from https://zoom.us/download, or pick the correct Zoom location in 1132 Fixer, and try again."
            exit 1
            """
        }

        let encodedProfile = Data(zoomSandboxProfile.utf8).base64EncodedString()
        let homeExportSnippet = homeDirectory.map { "export HOME=\(shellSingleQuote($0))" }
            ?? ": # no HOME override; using the inherited environment"
        let processPresentCheck = stopScopeBundlePath.map { "/usr/bin/pgrep -f \(shellSingleQuote($0)) >/dev/null 2>&1" }
            ?? #"/usr/bin/pgrep -x "zoom.us" >/dev/null 2>&1"#
        let stopProcessesBody = makeStopZoomProcessesCommand(scopedToBundlePath: stopScopeBundlePath)
        // No outer `/bin/bash -c '...'` wrapper here: the caller already runs
        // this whole string via `Process(executable: /bin/bash, arguments:
        // ["-c", <this string>])`. Wrapping it in another single-quoted
        // `bash -c` would nest single quotes inside an already-open single
        // quote, which silently closes it at the first embedded `'` and
        // word-splits any interpolated path on whitespace — invisible for
        // "/Applications/zoom.us.app" (no spaces) but corrupts any path
        // under "Library/Application Support/..." (verified: produced a
        // silently-truncated, no-op script that still exited 0).
        return """
        set -u

        zoom_binary=\(shellSingleQuote(zoomBinaryPath))
        encoded_profile=\(shellSingleQuote(encodedProfile))
        profile_path="$(/usr/bin/mktemp "/tmp/1132fixer.zoom-sandbox.XXXXXX")" || exit 1

        cleanup() {
          /bin/rm -f "$profile_path"
        }

        zoom_process_present() {
          \(processPresentCheck)
        }

        wait_for_sandboxed_zoom_stability() {
          required_consecutive="$1"
          max_attempts="$2"
          i=0
          stable=0
          while [ "$i" -lt "$max_attempts" ]; do
            if zoom_process_present; then
              stable=$((stable + 1))
              if [ "$stable" -ge "$required_consecutive" ]; then
                return 0
              fi
            else
              stable=0
            fi
            /bin/sleep 1
            i=$((i + 1))
          done
          return 1
        }

        stop_zoom_processes() {
          \(stopProcessesBody)
        }

        trap cleanup EXIT
        /bin/echo "$encoded_profile" | /usr/bin/base64 --decode > "$profile_path" || exit 1
        \(homeExportSnippet)

        # Sandbox mode is required for 1132 Fixer. Normal Zoom launch mode does
        # not work for this workflow, so there is intentionally no open -a
        # fallback here.
        echo "Launch mode: persistentSandbox"
        stop_zoom_processes
        /usr/bin/sandbox-exec -f "$profile_path" "$zoom_binary" >/dev/null 2>&1 &
        sandbox_pid=$!
        /bin/sleep 1

        if /bin/kill -0 "$sandbox_pid" 2>/dev/null || zoom_process_present; then
          echo "Heuristic: sandbox launch started"
        else
          echo "Heuristic: sandbox launch started = no"
          exit 1
        fi

        if wait_for_sandboxed_zoom_stability 4 15; then
          echo "Heuristic: sandbox launch stabilized"
          exit 0
        fi

        if /bin/kill -0 "$sandbox_pid" 2>/dev/null; then
          echo "Heuristic: sandbox process still running without process-name stability confirmation"
          exit 0
        fi

        echo "Heuristic: sandbox launch stabilized = no"
        exit 1
        """
    }

    // MARK: - Multi-Instance Provisioning

    /// Duplicates `zoom.us.app`, rewrites its `CFBundleIdentifier` (required
    /// to defeat Zoom's own single-instance lock — verified empirically: an
    /// unmodified duplicate refuses to run as a second instance, while a
    /// bundle-id-rewritten one runs as a fully independent process), and
    /// ad-hoc re-signs it since any bundle content change invalidates
    /// Zoom's original Developer ID signature.
    ///
    /// `xattr -cr` before signing is required: `cp -R` from `/Applications`
    /// carries over a `com.apple.provenance` extended attribute that makes
    /// `codesign` fail with "resource fork ... not allowed" otherwise.
    ///
    /// The result is only ad-hoc signed, so Gatekeeper would reject it if
    /// opened via Finder/`open` (confirmed with `spctl`) — this is only safe
    /// because the app is launched directly via `sandbox-exec`, which execs
    /// the binary without going through Launch Services/Gatekeeper.
    static func makeDuplicateAndSignZoomBundleCommand(
        sourceAppPath: String,
        destinationAppPath: String,
        newBundleIdentifier: String,
        newDisplayName: String
    ) -> String {
        let source = shellSingleQuote(sourceAppPath)
        let destination = shellSingleQuote(destinationAppPath)
        let destinationParent = shellSingleQuote((destinationAppPath as NSString).deletingLastPathComponent)
        let plistPath = shellSingleQuote((destinationAppPath as NSString).appendingPathComponent("Contents/Info.plist"))
        let bundleID = shellSingleQuote(newBundleIdentifier)
        let displayName = shellSingleQuote(newDisplayName)

        return """
        set -e
        source_app=\(source)
        destination_app=\(destination)
        destination_parent=\(destinationParent)
        plist_path=\(plistPath)
        new_bundle_id=\(bundleID)
        new_display_name=\(displayName)

        if [ ! -d "$source_app" ]; then
          echo "Error: Source Zoom app not found at $source_app" >&2
          exit 1
        fi

        /bin/mkdir -p "$destination_parent"
        /bin/rm -rf "$destination_app"
        /bin/cp -R "$source_app" "$destination_app"

        # Remove Zoom's bundled auto-updater helpers. zoom.us forks these
        # directly at launch (not via launchd, so the default instance's
        # updater-disabling step doesn't reach them here); on a duplicated,
        # ad-hoc re-signed bundle they reliably fail to load their
        # cmmbiz.framework dependency and crash immediately, surfacing as a
        # "Zoom quit unexpectedly" dialog on every launch (verified via
        # repeated ZoomUpdater crash reports in DiagnosticReports). Deleting
        # them means the fork+exec just fails silently instead.
        /bin/rm -rf \
          "$destination_app/Contents/Library/LaunchAgents/ZoomUpdater.app" \
          "$destination_app/Contents/Library/LaunchAgents/ArchUpdater.app"

        # Strip extended attributes (e.g. com.apple.provenance) copied from
        # the source bundle; codesign refuses to sign a bundle carrying them.
        /usr/bin/xattr -cr "$destination_app"

        /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $new_bundle_id" "$plist_path"
        /usr/libexec/PlistBuddy -c "Set :CFBundleName $new_display_name" "$plist_path" 2>/dev/null || true
        /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $new_display_name" "$plist_path" 2>/dev/null || true

        /usr/bin/codesign --remove-signature "$destination_app" 2>/dev/null || true
        /usr/bin/codesign --force --deep -s - "$destination_app"
        /usr/bin/codesign --verify --deep --strict "$destination_app"

        echo "$destination_app"
        """
    }

    /// Creates the isolated `$HOME` directory a duplicated Zoom instance
    /// launches with, so its login/data state (Application Support, Caches,
    /// Preferences, Logs, Saved Application State) never collides with the
    /// real home directory or another instance's. File-picker-relevant
    /// folders, and the login keychain (required or Zoom fails with "Could
    /// not find the keychain to store 'Zoom'" — verified on-device), are
    /// symlinked back to the real home.
    static func makePrepareInstanceHomeDirectoryCommand(homeDirectory: String, realHomeDirectory: String) -> String {
        let home = shellSingleQuote(homeDirectory)
        let realHome = shellSingleQuote(realHomeDirectory)
        return """
        home=\(home)
        real_home=\(realHome)
        /bin/mkdir -p "$home/Library/Application Support" "$home/Library/Caches" "$home/Library/Preferences" "$home/Library/Logs" "$home/Library/Saved Application State"
        for shared in Desktop Documents Downloads Movies; do
          if [ ! -e "$home/$shared" ]; then
            /bin/ln -s "$real_home/$shared" "$home/$shared" 2>/dev/null || true
          fi
        done

        # Share the real login keychain: without a Library/Keychains, Zoom
        # fails with "Could not find the keychain to store 'Zoom'" (macOS
        # keychain lookup needs a real keychain database, not just an empty
        # directory). This means keychain items are NOT instance-isolated
        # like Application Support/Caches/Preferences are — both instances
        # share the same real keychain.
        if [ ! -e "$home/Library/Keychains" ]; then
          /bin/ln -s "$real_home/Library/Keychains" "$home/Library/Keychains" 2>/dev/null || true
        fi
        """
    }
}
