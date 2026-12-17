import Foundation

/// Evaluates hardware connection edge cases and surfaces honest, non-intrusive guidance
/// for Nothing Headphone (1) Pro, Headphone (1), and Ear (3) on macOS.
public enum ConnectionGuard {
    public static let hintControlChannelBusy =
        "Close Nothing X on your phone to allow Mac control"

    public static let hintHeadphone1UsbC =
        "USB-C Audio Mode — Bluetooth control inactive, system EQ DSP active"

    public static let hintFlatEqSwitchLocked =
        "Physical Flat EQ switch active — Onboard EQ & Transparency locked on Headphone (1) Pro"

    public static let hintNotConnected =
        "Headphone not connected"

    public static let hintEarbudsNotConnected =
        "Earbuds not connected"

    public static let hintPreviewModeProBeta =
        "Headphone (1) Pro support is in beta."

    // Common IOKit IOReturn codes relevant to RFCOMM busy detection on macOS
    public static let ioReturnBusy: Int32 = Int32(bitPattern: 0xE00002D5)
    public static let ioReturnExclusiveAccess: Int32 = Int32(bitPattern: 0xE00002C5)
    public static let ioReturnStillOpen: Int32 = Int32(bitPattern: 0xE00002D2)
    public static let ioReturnNotPermitted: Int32 = Int32(bitPattern: 0xE00002E2)

    /// Distinguishes a genuine busy Bluetooth control channel (e.g. mobile Nothing X holding
    /// the RFCOMM slot on an actively connected device) from a headphone that is powered off,
    /// out of range, or disconnected.
    public static func isRealBusyControlChannel(
        isDeviceBluetoothConnected: Bool,
        isUsbCAudioActive: Bool,
        ioReturn: Int32
    ) -> Bool {
        guard isDeviceBluetoothConnected && !isUsbCAudioActive else {
            return false
        }
        return ioReturn == ioReturnBusy
            || ioReturn == ioReturnExclusiveAccess
            || ioReturn == ioReturnStillOpen
            || ioReturn == ioReturnNotPermitted
    }

    /// Classifies a Bluetooth or Core Audio device display name into one of the 3 supported flagship Nothing models.
    public static func matchSupportedModel(_ deviceName: String?) -> DeviceModelId? {
        guard let raw = deviceName else { return nil }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }

        // Check Headphone (1) Pro BEFORE Headphone (1) so prefix match does not collide!
        let proPatterns = ["Headphone (1) Pro", "Headphone(1) Pro", "Headphone 1 Pro", "HP1 Pro"]
        for pattern in proPatterns where normalized.range(of: pattern, options: .caseInsensitive) != nil {
            return .headphone1Pro
        }

        let hp1Patterns = ["Headphone (1)", "Headphone(1)", "Headphone 1"]
        for pattern in hp1Patterns where normalized.range(of: pattern, options: .caseInsensitive) != nil {
            return .headphone1
        }

        let ear3Patterns = ["Ear (3)", "Ear(3)", "Ear 3"]
        for pattern in ear3Patterns where normalized.range(of: pattern, options: .caseInsensitive) != nil {
            return .ear3
        }

        return nil
    }

    public static func evaluateNotice(_ state: LiveDeviceState) -> DeviceConnectionNotice {
        if state.modelId == .headphone1Pro && state.physicalFlatEqSwitchLocked {
            return DeviceConnectionNotice(
                severity: .warning,
                code: "FLAT_EQ_LOCK",
                title: "FLAT EQ SWITCH",
                message: hintFlatEqSwitchLocked
            )
        }

        if state.modelId == .headphone1 && (state.usbCAudioActive || state.transport == .usbCDspOnly) {
            return DeviceConnectionNotice(
                severity: .info,
                code: "USBC_AUDIO_MODE",
                title: "USB-C AUDIO",
                message: hintHeadphone1UsbC
            )
        }

        if state.controlChannelBusy {
            return DeviceConnectionNotice(
                severity: .warning,
                code: "CONTROL_BUSY",
                title: "CHANNEL BUSY",
                message: hintControlChannelBusy
            )
        }

        if !state.isHardwareConnected && state.transport == .preview {
            switch state.modelId {
            case .headphone1Pro:
                return DeviceConnectionNotice(
                    severity: .info,
                    code: "PREVIEW",
                    title: "BETA · NOT CONNECTED",
                    message: "\(hintPreviewModeProBeta)\n\(hintNotConnected)"
                )
            case .ear3:
                return DeviceConnectionNotice(
                    severity: .info,
                    code: "PREVIEW",
                    title: "NOT CONNECTED",
                    message: hintEarbudsNotConnected
                )
            case .headphone1:
                return DeviceConnectionNotice(
                    severity: .info,
                    code: "PREVIEW",
                    title: "NOT CONNECTED",
                    message: hintNotConnected
                )
            }
        }

        return .empty
    }

    public static func formatTransportPill(_ state: LiveDeviceState) -> String {
        switch state.transport {
        case .bluetoothBle: return "BT BLE"
        case .bluetoothRfcomm: return "BT RFCOMM"
        case .usbCDspOnly: return "USB-C DSP"
        case .preview: return "OFFLINE"
        }
    }

    public static func isControlLockedByFlatEqSwitch(_ state: LiveDeviceState, requestedMode: NoiseControlMode) -> Bool {
        state.modelId == .headphone1Pro
            && state.physicalFlatEqSwitchLocked
            && requestedMode == .transparency
    }
}
