import AppKit
import Foundation

@main
@MainActor
struct NothingAudioHubAppEntry {
    static func main() {
        let args = CommandLine.arguments

        // Synchronous build-time utility: generate macOS .iconset PNGs from the shared vector logo (zero Bluetooth / UI).
        if let idx = args.firstIndex(of: "--generate-icon"), idx + 1 < args.count {
            let outURL = URL(fileURLWithPath: args[idx + 1], isDirectory: true)
            do {
                try AppIconRenderer.generateIconset(at: outURL)
                exit(0)
            } catch {
                fputs("Failed to generate iconset: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }

        // Synchronous QA utility: render crisp @2x screenshots of the real SwiftUI app views (zero Bluetooth / audio tap).
        if let idx = args.firstIndex(of: "--render-screenshots"), idx + 1 < args.count {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            let outURL = URL(fileURLWithPath: args[idx + 1], isDirectory: true)
            do {
                try ScreenshotRenderer.renderAll(to: outURL)
                exit(0)
            } catch {
                fputs("Failed to render screenshots: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }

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
