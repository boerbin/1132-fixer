import SwiftUI
import AppKit

@main
struct Fixer1132App: App {
    // Owned once here and injected into every ContentView instance. This
    // matters because WindowGroup can spawn a brand-new window (and thus a
    // brand-new ContentView) in response to an external "open URL" Apple
    // Event (e.g. a zoommtg:// meeting link) instead of routing it to the
    // already-open window — sharing one AppViewModel means any such extra
    // window at least shows consistent state before it gets closed by
    // closeDuplicateWindows() below.
    @StateObject private var vm = AppViewModel()

    init() {
        // SwiftPM executables are not app bundles and have no main bundle ID.
        // Disable automatic tabbing so AppKit does not try to index tabs by bundle identifier.
        NSWindow.allowsAutomaticWindowTabbing = false

        // Avoid Bundle.module here: if the SwiftPM resource bundle is missing in a packaged app,
        // Bundle.module can trap during startup and crash the app.
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
           let iconImage = NSImage(contentsOf: iconURL) {
            NSApplication.shared.applicationIconImage = iconImage
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView(vm: vm)
                .onAppear { closeDuplicateWindows() }
        }
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified(showsTitle: false))
        .windowStyle(.hiddenTitleBar)
    }

    /// 1132 Fixer is a single-window utility app. WindowGroup, by default,
    /// opens a new window for each external "open URL" event it receives
    /// (verified on-device: clicking a zoommtg:// link repeatedly produced
    /// multiple windows, all in the same process, each with independent
    /// state before the @StateObject sharing above). Enforce single-window
    /// behavior by closing any extras, keeping the first (oldest) one.
    private func closeDuplicateWindows() {
        DispatchQueue.main.async {
            let visibleWindows = NSApp.windows.filter { $0.isVisible && $0.canBecomeKey }
            guard visibleWindows.count > 1 else { return }
            for extraWindow in visibleWindows.dropFirst() {
                extraWindow.close()
            }
        }
    }
}
