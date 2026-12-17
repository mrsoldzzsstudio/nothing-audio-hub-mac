import AppKit
import Foundation

@main
@MainActor
struct NothingAudioHubAppEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = NothingAudioHubAppDelegate()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class NothingAudioHubAppDelegate: NSObject, NSApplicationDelegate {
    private var controller: AppController?
    private var statusBar: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu-bar-only accessory app: zero Dock icon
        NSApp.setActivationPolicy(.accessory)

        let appController = AppController()
        let barController = StatusBarController(controller: appController)
        self.controller = appController
        self.statusBar = barController

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            appController.startHardwareServices()
        }

        if CommandLine.arguments.contains("--open-popover") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                barController.openPopover()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.shutdown()
    }
}
