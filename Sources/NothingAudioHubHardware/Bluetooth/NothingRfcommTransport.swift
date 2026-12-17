import Foundation
import IOBluetooth
import NothingAudioHubCore

public struct RfcommConnectionReport: Sendable {
    public let connected: Bool
    public let resolvedVia: String
    public let channelId: UInt8?
    public let sdpServicesFound: Int
    public let handshakeLatencyMs: Double?
    public let lastIoReturn: Int32
    public let controlChannelBusy: Bool
    public let state: LiveDeviceState
}

/// Native macOS IOBluetooth RFCOMM transport for Nothing Headphone (1), Headphone (1) Pro, and Ear (3).
///
/// Protocol invariants:
/// - Looks up Nothing SPP Service UUID `aeac4a03-dff5-498f-843a-34487cf133eb` via SDP, falling back to channel 15.
/// - Never reports "connected" merely because an RFCOMM channel opened; requires at least one valid
///   decoded Nothing protocol reply frame from the device during handshake verification.
/// - Runs IOBluetooth delegate interactions on the MainActor / main RunLoop.
public final class NothingRfcommTransport: NSObject, NothingTransport, IOBluetoothRFCOMMChannelDelegate, @unchecked Sendable {
    private static let sdpTimeoutSeconds: Double = 3.5
    private static let openTimeoutSeconds: Double = 4.0
    private static let handshakeReplyTimeoutSeconds: Double = 2.5

    private let logger: DiagnosticLogger?
    private let parser = NothingFrameStreamParser()

    private var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    private var opCounter: UInt8 = 0x01
    private var state = LiveDeviceState()

    // Async continuations driven by IOBluetooth callbacks on MainActor
    private var sdpContinuation: CheckedContinuation<IOReturn, Never>?
    private var openContinuation: CheckedContinuation<IOReturn, Never>?
    private var firstReplyContinuation: CheckedContinuation<Bool, Never>?
    private var hasReceivedVerifiedReply = false

    public var lastConnectionReport: RfcommConnectionReport?

    public var transportType: ConnectionTransport { .bluetoothRfcomm }
    public var isConnected: Bool { (channel?.isOpen() ?? false) && state.isHardwareConnected }
    public var currentState: LiveDeviceState { state }

    public var onStateUpdated: ((LiveDeviceState) -> Void)?
    public var onDiagnosticLog: ((String) -> Void)?

    public init(logger: DiagnosticLogger? = nil) {
        self.logger = logger
        super.init()
    }

    @MainActor
    public func connect(to discovered: DiscoveredNothingDevice) async -> Bool {
        await disconnect()

        state = LiveDeviceState(
            modelId: discovered.modelId,
            transport: discovered.isUsbCAudioActive && discovered.modelId == .headphone1 ? .usbCDspOnly : .preview,
            isHardwareConnected: false,
            deviceName: discovered.name,
            firmwareVersion: "-",
            battery: BatteryStatus(hasSeparateBuds: discovered.modelId.hasSeparateBuds),
            usbCAudioActive: discovered.isUsbCAudioActive
        )

        guard let btDevice = MacBluetoothDiscovery.findPairedDevice(for: discovered) else {
            log("RFCOMM skipped: paired IOBluetoothDevice not found for \"\(discovered.name)\".")
            lastConnectionReport = RfcommConnectionReport(
                connected: false,
                resolvedVia: "not-found",
                channelId: nil,
                sdpServicesFound: 0,
                handshakeLatencyMs: nil,
                lastIoReturn: kIOReturnNoDevice,
                controlChannelBusy: false,
                state: state
            )
            emitState()
            return false
        }

        self.device = btDevice
        let btConnected = btDevice.isConnected()
        log("Probing RFCOMM for \"\(discovered.name)\" (ioBluetoothIsConnected=\(btConnected)).")

        // Step 1: Resolve Nothing SPP UUID via SDP (cached first, then live SDP query if needed)
        let sdpResult = await resolveSdpRfcommChannel(on: btDevice)
        let sdpCount = (btDevice.services as? [IOBluetoothSDPServiceRecord])?.count ?? 0

        var attempts: [(label: String, channelId: BluetoothRFCOMMChannelID)] = []
        if let sdpChannel = sdpResult.channelId, sdpChannel > 0 {
            attempts.append(("SDP UUID (\(sdpResult.source)) ch \(sdpChannel)", sdpChannel))
        }
        if !attempts.contains(where: { $0.channelId == NothingProtocol.fallbackRfcommChannel }) {
            attempts.append(("fallback ch \(NothingProtocol.fallbackRfcommChannel)", NothingProtocol.fallbackRfcommChannel))
        }

        var openedChannel: IOBluetoothRFCOMMChannel?
        var resolvedVia = ""
        var openedChannelId: UInt8?
        var lastErr: IOReturn = kIOReturnError

        for attempt in attempts {
            log("Attempting RFCOMM open via \(attempt.label)...")
            let (ch, status) = await openChannelAsync(on: btDevice, channelId: attempt.channelId)
            if status == kIOReturnSuccess, let ch {
                openedChannel = ch
                resolvedVia = attempt.label
                openedChannelId = attempt.channelId
                lastErr = kIOReturnSuccess
                break
            } else {
                lastErr = status
                logger?.logError("RFCOMM", code: status, "RFCOMM open failed via \(attempt.label).")
                log(String(format: "RFCOMM open failed via %@ (IOReturn=0x%08X).", attempt.label, UInt32(bitPattern: status)))
            }
        }

        guard let activeChannel = openedChannel else {
            state.isHardwareConnected = false
            state.controlChannelBusy = ConnectionGuard.isRealBusyControlChannel(
                isDeviceBluetoothConnected: btConnected,
                isUsbCAudioActive: discovered.isUsbCAudioActive,
                ioReturn: lastErr
            )
            state.transport = discovered.isUsbCAudioActive && discovered.modelId == .headphone1 ? .usbCDspOnly : .preview
            lastConnectionReport = RfcommConnectionReport(
                connected: false,
                resolvedVia: "failed",
                channelId: nil,
                sdpServicesFound: sdpCount,
                handshakeLatencyMs: nil,
                lastIoReturn: lastErr,
                controlChannelBusy: state.controlChannelBusy,
                state: state
            )
            emitState()
            return false
        }

        // Channel opened — DO NOT mark connected until device answers a handshake request!
        self.channel = activeChannel
        parser.reset()
        hasReceivedVerifiedReply = false

        log("RFCOMM channel opened via \(resolvedVia) (MTU=\(activeChannel.getMTU())); verifying device handshake reply...")
        let handshakeStart = DispatchTime.now()

        let probeFrames = NothingProtocol.buildHandshakeProbeFrames(modelId: discovered.modelId, nextOp: nextOp)
        var anyProbeSent = false
        for probe in probeFrames {
            if hasReceivedVerifiedReply { break }
            if sendFrameOnMainActor(probe) {
                anyProbeSent = true
            }
            try? await Task.sleep(nanoseconds: 60_000_000)
        }

        var verified = hasReceivedVerifiedReply
        if !verified && anyProbeSent {
            verified = await waitForFirstReply(timeoutSeconds: Self.handshakeReplyTimeoutSeconds)
        }

        let handshakeMs = Double(DispatchTime.now().uptimeNanoseconds - handshakeStart.uptimeNanoseconds) / 1_000_000.0

        if !verified {
            logger?.logError("RFCOMM", code: nil, "RFCOMM channel opened via \(resolvedVia), but device answered zero requests within handshake timeout; closing channel.")
            log("Handshake verification FAILED (0 valid replies within \(Int(Self.handshakeReplyTimeoutSeconds * 1000)) ms); closing channel.")
            await disconnect()
            state.isHardwareConnected = false
            state.transport = discovered.isUsbCAudioActive && discovered.modelId == .headphone1 ? .usbCDspOnly : .preview
            lastConnectionReport = RfcommConnectionReport(
                connected: false,
                resolvedVia: resolvedVia,
                channelId: openedChannelId,
                sdpServicesFound: sdpCount,
                handshakeLatencyMs: handshakeMs,
                lastIoReturn: kIOReturnTimeout,
                controlChannelBusy: false,
                state: state
            )
            emitState()
            return false
        }

        state.isHardwareConnected = true
        state.controlChannelBusy = false
        state.transport = .bluetoothRfcomm
        lastConnectionReport = RfcommConnectionReport(
            connected: true,
            resolvedVia: resolvedVia,
            channelId: openedChannelId,
            sdpServicesFound: sdpCount,
            handshakeLatencyMs: handshakeMs,
            lastIoReturn: kIOReturnSuccess,
            controlChannelBusy: false,
            state: state
        )
        emitState()
        log(String(format: "Verified RFCOMM handshake via %@ in %.1f ms.", locale: PosixFormat.locale, resolvedVia, handshakeMs))
        return true
    }

    @MainActor
    public func disconnect() async {
        resolveFirstReply(false)
        resolveOpen(kIOReturnAborted)
        resolveSdp(kIOReturnAborted)

        if let ch = channel {
            ch.setDelegate(nil)
            if ch.isOpen() {
                _ = ch.close()
            }
            channel = nil
        }

        parser.reset()
        hasReceivedVerifiedReply = false
        state.isHardwareConnected = false
    }

    @MainActor
    public func refreshTelemetry() async {
        guard isConnected else { return }

        let frames: [[UInt8]] = [
            NothingProtocol.buildReadBatteryFrame(op: nextOp()),
            NothingProtocol.buildReadFirmwareFrame(op: nextOp()),
            NothingProtocol.buildReadAncFrame(op: nextOp()),
            NothingProtocol.buildReadLowLatencyFrame(op: nextOp()),
            NothingProtocol.buildReadInEarFrame(op: nextOp()),
            NothingProtocol.buildReadEqSlotFrame(op: nextOp()),
        ] + (state.modelId == .headphone1Pro ? [NothingProtocol.buildReadFlatEqSwitchFrame(op: nextOp())] : [])

        for frame in frames {
            guard isConnected else { break }
            _ = sendFrameOnMainActor(frame)
            try? await Task.sleep(nanoseconds: 75_000_000)
        }
    }

    @MainActor
    public func setNoiseControl(mode: NoiseControlMode, level: AncLevel) async -> Bool {
        guard isConnected else { return false }
        if ConnectionGuard.isControlLockedByFlatEqSwitch(state, requestedMode: mode) {
            log("Blocked Transparency request: Headphone (1) Pro physical Flat EQ switch is active.")
            return false
        }

        let frame = NothingProtocol.buildSetAncFrame(mode: mode, level: level, op: nextOp())
        let sent = sendFrameOnMainActor(frame)
        if sent {
            state.noiseControl = mode
            if mode == .anc {
                state.ancStrength = level
            }
            emitState()
        }
        return sent
    }

    @MainActor
    public func readAncState() async -> Bool {
        guard isConnected else { return false }
        return sendFrameOnMainActor(NothingProtocol.buildReadAncFrame(op: nextOp()))
    }

    @MainActor
    public func readBatteryState() async -> Bool {
        guard isConnected else { return false }
        return sendFrameOnMainActor(NothingProtocol.buildReadBatteryFrame(op: nextOp()))
    }

    @MainActor
    public func setLowLatency(enabled: Bool) async -> Bool {
        guard isConnected else { return false }
        let sent = sendFrameOnMainActor(NothingProtocol.buildSetLowLatencyFrame(enabled: enabled, op: nextOp()))
        if sent {
            state.lowLatencyEnabled = enabled
            emitState()
        }
        return sent
    }

    @MainActor
    public func setInEarDetection(enabled: Bool) async -> Bool {
        guard isConnected else { return false }
        let sent = sendFrameOnMainActor(NothingProtocol.buildSetInEarFrame(enabled: enabled, op: nextOp()))
        if sent {
            state.inEarDetectionEnabled = enabled
            emitState()
        }
        return sent
    }

    @MainActor
    public func setOnboardEqSlot(_ slot: OnboardEqSlot) async -> Bool {
        guard isConnected, !state.physicalFlatEqSwitchLocked else { return false }
        let sent = sendFrameOnMainActor(NothingProtocol.buildSetEqSlotFrame(slot: slot, op: nextOp()))
        if sent {
            state.onboardEq = slot
            emitState()
        }
        return sent
    }

    // MARK: - SDP Lookup

    @MainActor
    private func resolveSdpRfcommChannel(on btDevice: IOBluetoothDevice) async -> (channelId: BluetoothRFCOMMChannelID?, source: String) {
        let sdpUuid = IOBluetoothSDPUUID(
            bytes: NothingProtocol.nothingSppServiceUuidBytes,
            length: NothingProtocol.nothingSppServiceUuidBytes.count
        )

        if let cached = extractRfcommChannel(from: btDevice, matching: sdpUuid) {
            log("SDP cached lookup found Nothing SPP UUID on RFCOMM channel \(cached).")
            return (cached, "cached")
        }

        log("Nothing SPP UUID not in cached SDP records; running live SDP query...")
        let queryStatus = await performSdpQueryAsync(on: btDevice, uuid: sdpUuid)
        if queryStatus == kIOReturnSuccess, let queried = extractRfcommChannel(from: btDevice, matching: sdpUuid) {
            log("Live SDP query resolved Nothing SPP UUID to RFCOMM channel \(queried).")
            return (queried, "live-query")
        }

        // Also try full SDP query (some stacks don't return vendor 128-bit UUIDs on filtered queries)
        let fullStatus = await performSdpQueryAsync(on: btDevice, uuid: nil)
        if fullStatus == kIOReturnSuccess, let queried = extractRfcommChannel(from: btDevice, matching: sdpUuid) {
            log("Full live SDP query resolved Nothing SPP UUID to RFCOMM channel \(queried).")
            return (queried, "full-query")
        }

        let summary = MacBluetoothDiscovery.summarizeSdpServices(on: btDevice)
        log("SDP lookup did not return Nothing SPP UUID (services visible: \(summary.count)); will use fallback channel \(NothingProtocol.fallbackRfcommChannel).")
        return (nil, "fallback")
    }

    @MainActor
    private func extractRfcommChannel(from btDevice: IOBluetoothDevice, matching uuid: IOBluetoothSDPUUID?) -> BluetoothRFCOMMChannelID? {
        if let uuid, let record = btDevice.getServiceRecord(for: uuid) {
            var ch: BluetoothRFCOMMChannelID = 0
            if record.getRFCOMMChannelID(&ch) == kIOReturnSuccess, ch > 0 {
                return ch
            }
        }

        // Fallback scan across all service records checking UUID match explicitly
        if let uuid, let records = btDevice.services as? [IOBluetoothSDPServiceRecord] {
            for record in records where record.matchesUUIDArray([uuid]) {
                var ch: BluetoothRFCOMMChannelID = 0
                if record.getRFCOMMChannelID(&ch) == kIOReturnSuccess, ch > 0 {
                    return ch
                }
            }
        }
        return nil
    }

    @MainActor
    private func performSdpQueryAsync(on btDevice: IOBluetoothDevice, uuid: IOBluetoothSDPUUID?) async -> IOReturn {
        await withCheckedContinuation { continuation in
            self.sdpContinuation = continuation
            let status: IOReturn
            if let uuid {
                status = btDevice.performSDPQuery(self, uuids: [uuid])
            } else {
                status = btDevice.performSDPQuery(self)
            }
            if status != kIOReturnSuccess {
                self.resolveSdp(status)
                return
            }

            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(Self.sdpTimeoutSeconds * 1_000_000_000))
                self?.resolveSdp(kIOReturnTimeout)
            }
        }
    }

    @objc public func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        Task { @MainActor [weak self] in
            self?.resolveSdp(status)
        }
    }

    @MainActor
    private func resolveSdp(_ status: IOReturn) {
        if let cont = sdpContinuation {
            sdpContinuation = nil
            cont.resume(returning: status)
        }
    }

    // MARK: - Channel Open & Write

    @MainActor
    private func openChannelAsync(
        on btDevice: IOBluetoothDevice,
        channelId: BluetoothRFCOMMChannelID
    ) async -> (IOBluetoothRFCOMMChannel?, IOReturn) {
        var ch: IOBluetoothRFCOMMChannel?
        let status: IOReturn = await withCheckedContinuation { continuation in
            self.openContinuation = continuation
            let rc = btDevice.openRFCOMMChannelAsync(&ch, withChannelID: channelId, delegate: self)
            if rc != kIOReturnSuccess {
                self.resolveOpen(rc)
                return
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(Self.openTimeoutSeconds * 1_000_000_000))
                self?.resolveOpen(kIOReturnTimeout)
            }
        }

        if status != kIOReturnSuccess {
            if let ch {
                ch.setDelegate(nil)
                _ = ch.close()
            }
            return (nil, status)
        }
        return (ch, status)
    }

    @MainActor
    private func resolveOpen(_ status: IOReturn) {
        if let cont = openContinuation {
            openContinuation = nil
            cont.resume(returning: status)
        }
    }

    @MainActor
    private func waitForFirstReply(timeoutSeconds: Double) async -> Bool {
        if hasReceivedVerifiedReply { return true }
        return await withCheckedContinuation { continuation in
            self.firstReplyContinuation = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                self?.resolveFirstReply(false)
            }
        }
    }

    @MainActor
    private func resolveFirstReply(_ replied: Bool) {
        if let cont = firstReplyContinuation {
            firstReplyContinuation = nil
            cont.resume(returning: replied)
        }
    }

    @MainActor
    private func sendFrameOnMainActor(_ frame: [UInt8]) -> Bool {
        guard let activeChannel = channel, activeChannel.isOpen() else { return false }
        var mutable = frame
        let rc = mutable.withUnsafeMutableBytes { rawBuf -> IOReturn in
            guard let base = rawBuf.baseAddress else { return kIOReturnBadArgument }
            return activeChannel.writeSync(base, length: UInt16(rawBuf.count))
        }
        if rc == kIOReturnSuccess {
            return true
        }
        logger?.logError("RFCOMM", code: rc, "writeSync failed.")
        log(String(format: "RFCOMM writeSync failed (IOReturn=0x%08X).", UInt32(bitPattern: rc)))
        return false
    }

    // MARK: - IOBluetoothRFCOMMChannelDelegate

    public func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        Task { @MainActor [weak self] in
            self?.resolveOpen(error)
        }
    }

    public func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        guard let dataPointer, dataLength > 0 else { return }
        let bytes = Array(UnsafeBufferPointer(
            start: dataPointer.assumingMemoryBound(to: UInt8.self),
            count: dataLength
        ))

        Task { @MainActor [weak self] in
            self?.handleIncomingBytes(bytes)
        }
    }

    public func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.log("RFCOMM channel closed by remote device or macOS Bluetooth stack.")
            self.resolveOpen(kIOReturnNotOpen)
            self.resolveFirstReply(false)
            let wasConnected = self.state.isHardwareConnected
            self.state.isHardwareConnected = false
            self.state.transport = self.state.usbCAudioActive && self.state.modelId == .headphone1 ? .usbCDspOnly : .preview
            self.channel = nil
            if wasConnected {
                self.emitState()
            }
        }
    }

    @MainActor
    private func handleIncomingBytes(_ bytes: [UInt8]) {
        let frames = parser.feed(bytes)
        if frames.isEmpty {
            let preview = Array(bytes.prefix(128))
            logger?.logRawReplyFrame(transport: "RFCOMM-RAW", rawBytes: preview, decodedSummary: "unframed or partial chunk")
            return
        }

        for frame in frames {
            let result = NothingProtocol.applyFrame(frame, to: &state)
            let rawToLog = frame.rawBytes.isEmpty
                ? NothingProtocol.encodeFrame(
                    commandId: frame.commandId,
                    payload: frame.payload,
                    operationId: frame.operationId,
                    isPush: frame.isPushNotification
                )
                : frame.rawBytes
            let summary = String(format: "cmd=0x%04X op=0x%02X %@", frame.commandId, frame.operationId, result.summary)
            logger?.logRawReplyFrame(transport: "RFCOMM", rawBytes: rawToLog, decodedSummary: summary)
            log("RX \(summary)")

            hasReceivedVerifiedReply = true
            resolveFirstReply(true)

            if result.changed && state.isHardwareConnected {
                emitState()
            }
        }
    }

    private func nextOp() -> UInt8 {
        opCounter &+= 1
        if opCounter == 0 { opCounter = 1 }
        return opCounter
    }

    private func emitState() {
        onStateUpdated?(state)
    }

    private func log(_ msg: String) {
        logger?.logInfo("RFCOMM", msg)
        onDiagnosticLog?(DiagnosticLogger.sanitize(msg))
    }
}
