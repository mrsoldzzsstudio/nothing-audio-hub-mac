import AppKit
import NothingAudioHubCore
import NothingAudioHubHardware
import SwiftUI

/// Offscreen Retina (`@2x`) renderer used only when `--render-screenshots <dir>` is passed,
/// capturing pixel-accurate PNGs of the real SwiftUI app views, native vector logo, and macOS app icon.
@MainActor
enum ScreenshotRenderer {
    static func renderAll(to outputDir: URL) throws {
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let controller = AppController(forOfflineRender: true)

        let connectedHp1 = LiveDeviceState(
            modelId: .headphone1,
            transport: .bluetoothRfcomm,
            isHardwareConnected: true,
            deviceName: "Nothing Headphone (1)",
            firmwareVersion: "1.0.1.78",
            battery: BatteryStatus(singlePercent: 90, isCharging: false, hasSeparateBuds: false),
            noiseControl: .anc,
            ancStrength: .high,
            lowLatencyEnabled: false,
            inEarDetectionEnabled: true
        )

        let zeroLat = CoreAudioLatencyMetrics(
            deviceLatencyFrames: 0,
            safetyOffsetFrames: 0,
            streamLatencyFrames: 0,
            bufferFrameSize: 256,
            sampleRateHz: 44100.0
        )
        let activeSession = TapEngineSessionInfo(
            targetDeviceName: "Nothing Headphone (1)",
            targetDeviceTransport: "Bluetooth",
            matchedNothingModel: .headphone1,
            tapMode: "device-stream-0",
            sampleRateHz: 44100.0,
            tapFormatSampleRateHz: 44100.0,
            tapFormatChannels: 2,
            tapBufferFrameSize: 256,
            outputBufferFrameSize: 256,
            targetOutputLatency: zeroLat,
            tapAggregateInputLatency: zeroLat,
            ownProcessExcluded: true
        )

        // 1. Overview — Headphone (1) Connected (6 presets incl. 06 GAME, 90% dot-matrix zero, EQ ON)
        controller.applyRenderSnapshot(
            model: .headphone1,
            deviceState: connectedHp1,
            isEqEnabled: true,
            tapEngineState: .running(activeSession),
            theme: .carbon,
            page: .overview,
            presetIndex: 5
        )
        try renderPopover(controller: controller, to: outputDir.appendingPathComponent("01_overview_hp1_carbon.png"))

        // 2. Overview — Headphone (1) Connected, EQ OFF & ANC OFF (dimmed preset highlight + dimmed ANC levels, clickable)
        var connectedAncOff = connectedHp1
        connectedAncOff.noiseControl = .off
        connectedAncOff.ancStrength = .high
        controller.applyRenderSnapshot(
            model: .headphone1,
            deviceState: connectedAncOff,
            isEqEnabled: false,
            tapEngineState: .stopped(reason: "EQ off"),
            theme: .carbon,
            page: .overview,
            presetIndex: 1
        )
        try renderPopover(controller: controller, to: outputDir.appendingPathComponent("02_overview_dimmed_eq_anc_off.png"))

        // 3. Overview — Headphone (1) Pro Offline (BETA + Headphone not connected notice, neutral off toggles, unclipped)
        var offlineProWithPriorOn = AppController.makeOfflineState(for: .headphone1Pro)
        // Deliberately simulate stale prior "on" state to confirm offline UI still shows neutral OFF
        offlineProWithPriorOn.inEarDetectionEnabled = true
        offlineProWithPriorOn.lowLatencyEnabled = true
        controller.applyRenderSnapshot(
            model: .headphone1Pro,
            deviceState: offlineProWithPriorOn,
            isEqEnabled: true,
            tapEngineState: .stopped(reason: "not a Nothing"),
            theme: .carbon,
            page: .overview,
            presetIndex: 0
        )
        try renderPopover(controller: controller, to: outputDir.appendingPathComponent("03_overview_hp1_pro_notice_banner.png"))

        // 4. Overview — Ear (3) UNTESTED ("Earbuds not connected") in Paper Light theme
        controller.applyRenderSnapshot(
            model: .ear3,
            deviceState: AppController.makeOfflineState(for: .ear3),
            isEqEnabled: true,
            tapEngineState: .stopped(reason: "not a Nothing"),
            theme: .paper,
            page: .overview,
            presetIndex: 0
        )
        try renderPopover(controller: controller, to: outputDir.appendingPathComponent("04_overview_ear3_paper_notice.png"))

        // 5. Level 2 PEQ & Curve — Headphone (1) 06 GAME (bipolar center-zero gain sliders, System EQ A/B toggle)
        controller.applyRenderSnapshot(
            model: .headphone1,
            deviceState: connectedHp1,
            isEqEnabled: true,
            tapEngineState: .running(activeSession),
            theme: .carbon,
            page: .peqEditor,
            presetIndex: 5
        )
        try renderPopover(controller: controller, to: outputDir.appendingPathComponent("05_peq_curve_carbon.png"))

        // 6. About Window — Carbon Dark (large native vector MRSOLDZ.STUDIO logo)
        controller.themePreference = .carbon
        try renderFittingView(
            AboutView(controller: controller),
            appearance: NSAppearance(named: .darkAqua),
            to: outputDir.appendingPathComponent("06_about_carbon.png")
        )

        // 7. About Window — Paper Light (verifies Paper adaptation of vector logo)
        controller.themePreference = .paper
        try renderFittingView(
            AboutView(controller: controller),
            appearance: NSAppearance(named: .aqua),
            to: outputDir.appendingPathComponent("07_about_paper.png")
        )

        // 8. Standalone high-res logo render on #0C0C0C (for direct side-by-side comparison with user reference image)
        let logoCheckView = ZStack {
            Color(.sRGB, red: 0.047, green: 0.047, blue: 0.047, opacity: 1.0)
            MrsoldzLogoView(
                primaryColor: Color(.sRGB, red: 0.955, green: 0.955, blue: 0.960, opacity: 1.0),
                accentRed: Color(.sRGB, red: 0.890, green: 0.145, blue: 0.165, opacity: 1.0)
            )
            .padding(60)
        }
        try renderView(
            logoCheckView,
            size: NSSize(width: 668, height: 494),
            appearance: NSAppearance(named: .darkAqua),
            to: outputDir.appendingPathComponent("08_logo_vector_close_check.png")
        )

        // 9. App Icon preview (1024x1024 master PNG)
        let iconPng = try AppIconRenderer.renderIconPng(pixelSize: 512)
        try iconPng.write(to: outputDir.appendingPathComponent("09_app_icon_512.png"), options: .atomic)
    }

    private static func renderPopover(controller: AppController, to url: URL) throws {
        let size = PopoverRootView.computeTargetSize(for: controller)
        let view = PopoverRootView(
            controller: controller,
            onOpenAbout: {},
            onQuit: {},
            onPopoverSizeChange: { _ in }
        )
        let appearance = NSAppearance(named: controller.themePreference == .paper ? .aqua : .darkAqua)
        try renderView(view, size: size, appearance: appearance, to: url)
    }

    private static func renderFittingView<V: View>(
        _ view: V,
        appearance: NSAppearance?,
        to url: URL
    ) throws {
        let probe = NSHostingView(rootView: view)
        probe.appearance = appearance
        let natural = probe.fittingSize
        try renderView(view, size: NSSize(width: ceil(natural.width), height: ceil(natural.height)), appearance: appearance, to: url)
    }

    private static func renderView<V: View>(
        _ view: V,
        size: NSSize,
        appearance: NSAppearance?,
        to url: URL
    ) throws {
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = appearance
        hosting.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        window.layoutIfNeeded()

        // Render at 2x Retina backing resolution for crisp inspection
        let scale: CGFloat = 2.0
        let pixelW = Int(size.width * scale)
        let pixelH = Int(size.height * scale)

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "ScreenshotRenderer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
        }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)

        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "ScreenshotRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
        }
        try png.write(to: url, options: .atomic)
    }
}
