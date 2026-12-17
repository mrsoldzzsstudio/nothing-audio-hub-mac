import AppKit
import NothingAudioHubCore
import SwiftUI

/// Manages the menu bar `NSStatusItem`, `NSPopover`, right-click quick menu, and About `NSWindow`.
/// Keeps zero Dock icon (`LSUIElement = true`) and minimal idle memory/CPU.
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let controller: AppController
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var aboutWindow: NSWindow?
    private var eventMonitor: Any?

    init(controller: AppController) {
        self.controller = controller
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        configureStatusItem()
        configurePopover()

        controller.onStatusIndicatorChanged = { [weak self] in
            self?.updateStatusIcon()
        }
        updateStatusIcon()
    }

    deinit {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = "Nothing Audio Hub (MRSOLDZ.STUDIO)"
        button.setAccessibilityLabel("Nothing Audio Hub")
    }

    private func configurePopover() {
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let rootView = PopoverRootView(
            controller: controller,
            onOpenAbout: { [weak self] in
                self?.closePopover()
                self?.showAboutWindow()
            },
            onQuit: { [weak self] in
                self?.quitApp()
            },
            onPopoverSizeChange: { [weak self] size in
                self?.popover.contentSize = size
            }
        )

        let hosting = NSHostingController(rootView: rootView)
        popover.contentViewController = hosting
        popover.contentSize = PopoverRootView.computeTargetSize(for: controller)
    }

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }

        let symbolName = controller.tapEngineState.isRunning
            ? "headphones.circle.fill"
            : (controller.isHardwareConnected ? "headphones" : "headphones")
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Nothing Audio Hub")?
            .withSymbolConfiguration(config)
        {
            img.isTemplate = true
            button.image = img
        }

        var tooltipParts = ["Nothing Audio Hub"]
        if controller.isHardwareConnected {
            tooltipParts.append("\(controller.selectedModel.displayName) · \(controller.deviceState.battery.formatHeadline())")
        } else {
            tooltipParts.append("Offline")
        }
        tooltipParts.append("EQ: \(controller.eqStatusSubtitle)")
        button.toolTip = tooltipParts.joined(separator: " — ")
    }

    @objc private func handleStatusItemClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }
        if event.type == .rightMouseUp {
            showRightClickMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        if popover.isShown {
            closePopover()
        } else {
            openPopover()
        }
    }

    func openPopover() {
        guard let button = statusItem.button else { return }
        popover.contentSize = PopoverRootView.computeTargetSize(for: controller)
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        clearInitialPopoverFocus()
        DispatchQueue.main.async { [weak self] in
            self?.clearInitialPopoverFocus()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            self?.clearInitialPopoverFocus()
        }

        if eventMonitor == nil {
            eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor [weak self] in
                    if self?.popover.isShown == true {
                        self?.closePopover()
                    }
                }
            }
        }
    }

    func popoverDidShow(_ notification: Notification) {
        clearInitialPopoverFocus()
        DispatchQueue.main.async { [weak self] in
            self?.clearInitialPopoverFocus()
        }
    }

    private func clearInitialPopoverFocus() {
        guard let window = popover.contentViewController?.view.window else { return }
        clearInitialWindowFocus(window)
    }

    /// Removes automatic initial control focus when a popover or window opens while preserving Tab navigation.
    private func clearInitialWindowFocus(_ window: NSWindow) {
        window.initialFirstResponder = nil
        window.makeFirstResponder(nil)
        DispatchQueue.main.async { [weak window] in
            window?.initialFirstResponder = nil
            window?.makeFirstResponder(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak window] in
            window?.initialFirstResponder = nil
            window?.makeFirstResponder(nil)
        }
    }

    func closePopover() {
        popover.performClose(nil)
        removeEventMonitor()
    }

    func popoverDidClose(_ notification: Notification) {
        removeEventMonitor()
    }

    private func removeEventMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    private func showRightClickMenu() {
        closePopover()
        let menu = NSMenu()

        let statusTitle = controller.isHardwareConnected
            ? "\(controller.selectedModel.displayName) · \(controller.deviceState.battery.formatHeadline())"
            : (controller.selectedModel == .ear3 ? ConnectionGuard.hintEarbudsNotConnected : ConnectionGuard.hintNotConnected)
        let headerItem = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        menu.addItem(.separator())

        let eqItem = NSMenuItem(
            title: controller.isEqEnabled ? "Turn System EQ Off" : "Turn System EQ On",
            action: #selector(menuToggleEq),
            keyEquivalent: ""
        )
        eqItem.target = self
        menu.addItem(eqItem)

        let reconnectItem = NSMenuItem(
            title: "Reconnect Headphone",
            action: #selector(menuReconnect),
            keyEquivalent: ""
        )
        reconnectItem.target = self
        menu.addItem(reconnectItem)

        menu.addItem(.separator())

        let logItem = NSMenuItem(title: "Open Diagnostic Log", action: #selector(menuOpenLog), keyEquivalent: "")
        logItem.target = self
        menu.addItem(logItem)

        let aboutItem = NSMenuItem(title: "About Nothing Audio Hub", action: #selector(menuOpenAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Nothing Audio Hub", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuToggleEq() {
        controller.setEqEnabled(!controller.isEqEnabled)
    }

    @objc private func menuReconnect() {
        controller.reconnectNow()
    }

    @objc private func menuOpenLog() {
        controller.openDiagnosticLog()
    }

    @objc private func menuOpenAbout() {
        showAboutWindow()
    }

    @objc private func menuQuit() {
        quitApp()
    }

    func showAboutWindow() {
        if let existing = aboutWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            clearInitialWindowFocus(existing)
            return
        }

        let aboutView = AboutView(controller: controller)
        let hosting = NSHostingController(rootView: aboutView)
        let window = NSWindow(contentViewController: hosting)
        window.title = "About Nothing Audio Hub"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.initialFirstResponder = nil
        window.center()
        aboutWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        clearInitialWindowFocus(window)
    }

    private func quitApp() {
        controller.shutdown()
        NSApp.terminate(nil)
    }
}
