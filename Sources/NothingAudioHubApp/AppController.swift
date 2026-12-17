import AppKit
import CoreAudio
import Foundation
import IOBluetooth
import NothingAudioHubCore
import NothingAudioHubHardware
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// Main application controller orchestrating Bluetooth RFCOMM hardware telemetry/control,
/// Core Audio process tap EQ, event-driven auto-reconnect, 30-second stability diagnostic logging,
/// user presets, `.txt` export, theme preference, and Launch at Login.
@MainActor
final class AppController: NSObject, ObservableObject {
    static let appVersion = "1.0.0"
    static let supportURL = URL(string: "https://buymeacoffee.com/mrsoldzstudio")!

    // MARK: - Published UI State

    @Published private(set) var database: AcousticDatabase?
    @Published var selectedModel: DeviceModelId = .headphone1
    @Published private(set) var deviceState: LiveDeviceState = LiveDeviceState(modelId: .headphone1)
    @Published private(set) var isProbingBluetooth: Bool = false

    @Published var isEqEnabled: Bool = false
    @Published private(set) var tapEngineState: TapEngineState = .stopped(reason: "EQ off")
    @Published var selectedPresetId: String = ""
    @Published var activePresetTitle: String = ""
    @Published var activeBands: [PeqBand] = []
    @Published private(set) var computedPreampDb: Double = 0.0
    @Published private(set) var computedPeakBoostDb: Double = 0.0
    @Published private(set) var curveSamples: [FrequencyCurveSample] = []
    @Published private(set) var userPresets: [UserPresetRecord] = []

    @Published var themePreference: AppThemePreference = .system
    @Published var bufferFrameSize: UInt32 = 256
    @Published private(set) var launchAtLoginEnabled: Bool = false
    @Published private(set) var launchAtLoginMessage: String? = nil
    @Published var transientFeedback: String? = nil
    @Published var activePage: PopoverPage = .overview
    @Published var newPresetName: String = ""
    @Published var graphHoverLocation: CGPoint? = nil

    // MARK: - Core Services

    let logger = DiagnosticLogger()
    private let repository = AcousticProfileRepository()
    private let rfcomm: NothingRfcommTransport
    private var tapEngine: AnyObject? // ProcessTapEqEngine (guarded @available(macOS 14.4, *))

    // Timers & OS observers (kept strictly zero while idle/offline!)
    private var telemetryPollTimer: DispatchSourceTimer?
    private var stabilityLogTimer: DispatchSourceTimer?
    private var lastStabilityUnderruns: UInt64 = 0
    private var lastStabilityOverruns: UInt64 = 0
    private var lastStabilityTrims: UInt64 = 0

    private var btConnectNotification: IOBluetoothUserNotification?
    private var wakeObserver: NSObjectProtocol?
    private var probeTask: Task<Void, Never>?
    private var feedbackClearTask: Task<Void, Never>?

    var onStatusIndicatorChanged: (() -> Void)?

    // MARK: - UserDefaults Keys

    private enum PrefKey {
        static let model = "nothing.hub.selectedModel"
        static let presetPrefix = "nothing.hub.selectedPreset."
        static let eqEnabled = "nothing.hub.isEqEnabled"
        static let theme = "nothing.hub.themePreference"
        static let bufferSize = "nothing.hub.bufferFrameSize"
    }

    override init() {
        self.rfcomm = NothingRfcommTransport(logger: logger)
        super.init()

        logger.ensureLogFileExists(versionBanner: "NOTHING AUDIO HUB macOS v\(Self.appVersion)")
        logger.logInfo("INIT", "Nothing Audio Hub macOS v\(Self.appVersion) launched.")

        loadDatabaseAndPreferences()
        setupRfcommCallbacks()
        setupTapEngine()
        refreshLaunchAtLoginStatus()
    }

    /// Lightweight non-hardware initializer used exclusively by `--render-screenshots`
    /// so UI captures render real SwiftUI views & real biquad curves without touching IOBluetooth or CoreAudio.
    init(forOfflineRender: Bool) {
        self.rfcomm = NothingRfcommTransport(logger: logger)
        super.init()
        if forOfflineRender {
            database = try? repository.loadDatabase()
            userPresets = []
            selectedModel = .headphone1
            deviceState = Self.makeOfflineState(for: .headphone1)
            loadSavedOrDefaultPreset(for: .headphone1, pushToEngine: false)
        } else {
            loadDatabaseAndPreferences()
            setupRfcommCallbacks()
            setupTapEngine()
            refreshLaunchAtLoginStatus()
        }
    }

    /// Configures deterministic state for offscreen UI screenshot verification only.
    func applyRenderSnapshot(
        model: DeviceModelId,
        deviceState: LiveDeviceState,
        isEqEnabled: Bool,
        tapEngineState: TapEngineState,
        theme: AppThemePreference,
        page: PopoverPage,
        presetIndex: Int = 0
    ) {
        self.selectedModel = model
        self.deviceState = deviceState
        self.isEqEnabled = isEqEnabled
        self.tapEngineState = tapEngineState
        self.themePreference = theme
        self.activePage = page
        if let profile = database?.device(for: model),
           presetIndex >= 0 && presetIndex < profile.presets.count
        {
            let preset = profile.presets[presetIndex]
            self.selectedPresetId = preset.id
            self.activePresetTitle = preset.displayTitle
            self.activeBands = preset.bands
        }
        recomputeMetrics(pushToEngine: false)
    }

    /// Starts Bluetooth connect notifications, wake observer, and initial RFCOMM probe
    /// asynchronously AFTER `applicationDidFinishLaunching` so the menu bar icon appears immediately
    /// even if macOS displays its first-launch Bluetooth permission dialog.
    func startHardwareServices() {
        setupAutoReconnectObservers()
        scheduleReconnectProbe(delaySeconds: 0.2, reason: "startup")
    }

    func shutdown() {
        probeTask?.cancel()
        stopTelemetryPollTimer()
        stopStabilityLogTimer()
        btConnectNotification?.unregister()
        btConnectNotification = nil
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            wakeObserver = nil
        }

        if #available(macOS 14.4, *), let engine = tapEngine as? ProcessTapEqEngine {
            logFinalStabilitySnapshotIfRunning(engine: engine, reason: "appQuit")
            engine.stopSync(reason: "Application quitting")
        }

        Task {
            await rfcomm.disconnect()
        }
    }

    // MARK: - Computed Helpers

    var currentDeviceProfile: DeviceProfile? {
        database?.device(for: selectedModel)
    }

    var communityPresets: [EqPreset] {
        currentDeviceProfile?.presets ?? []
    }

    var userPresetsForSelectedModel: [UserPresetRecord] {
        userPresets.filter { $0.deviceId == selectedModel.rawValue }
    }

    var isHardwareConnected: Bool {
        deviceState.isHardwareConnected
    }

    var connectionNotice: DeviceConnectionNotice {
        ConnectionGuard.evaluateNotice(deviceState)
    }

    var isTapPermissionDenied: Bool {
        if case .permissionDenied = tapEngineState { return true }
        return false
    }

    var hasActiveNoticeBanner: Bool {
        isTapPermissionDenied || connectionNotice.isVisible
    }

    var tapPermissionDeniedDetail: String? {
        if case .permissionDenied(let detail) = tapEngineState { return detail }
        return nil
    }

    var headroomGuardSummary: String {
        BiquadCalculator.formatHeadroomGuardSummary(preampDb: computedPreampDb, peakBoostDb: computedPeakBoostDb)
    }

    var eqStatusSubtitle: String {
        if !isEqEnabled {
            return "Off"
        }
        switch tapEngineState {
        case .running(let session):
            let srKhz = PosixFormat.khz1(session.sampleRateHz)
            return "Active · \(srKhz) · \(session.outputBufferFrameSize)f"
        case .starting:
            return "Starting..."
        case .permissionDenied:
            return "Audio capture permission required"
        case .error(_, let detail):
            return "Paused (\(detail))"
        case .stopped(let reason):
            if reason.localizedCaseInsensitiveContains("not a Nothing") {
                return "Standby · switch output to Nothing"
            }
            if reason.localizedCaseInsensitiveContains("HFP") || reason.localizedCaseInsensitiveContains("voice") {
                return "Paused during voice call"
            }
            if reason.localizedCaseInsensitiveContains("sleep") {
                return "Paused for sleep"
            }
            return "Standby"
        }
    }

    // MARK: - Setup

    private func loadDatabaseAndPreferences() {
        do {
            database = try repository.loadDatabase()
        } catch {
            logger.logError("DB", code: nil, "Failed to load acoustic_profiles.json: \(error.localizedDescription)")
        }
        userPresets = repository.loadUserPresets()

        let defaults = UserDefaults.standard
        if let savedThemeRaw = defaults.string(forKey: PrefKey.theme),
           let savedTheme = AppThemePreference(rawValue: savedThemeRaw)
        {
            themePreference = savedTheme
        } else {
            themePreference = .system
        }

        let savedBuf = defaults.integer(forKey: PrefKey.bufferSize)
        if savedBuf == 256 || savedBuf == 512 {
            bufferFrameSize = UInt32(savedBuf)
        }

        if let savedModelRaw = defaults.string(forKey: PrefKey.model),
           let savedModel = DeviceModelId(rawValue: savedModelRaw)
        {
            selectedModel = savedModel
        } else {
            selectedModel = .headphone1
        }

        deviceState = Self.makeOfflineState(for: selectedModel)
        loadSavedOrDefaultPreset(for: selectedModel, pushToEngine: false)

        isEqEnabled = defaults.bool(forKey: PrefKey.eqEnabled)
    }

    private func setupRfcommCallbacks() {
        rfcomm.onStateUpdated = { [weak self] newState in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.deviceState = newState
                if newState.isHardwareConnected {
                    self.startTelemetryPollTimer()
                } else {
                    self.stopTelemetryPollTimer()
                }
                self.onStatusIndicatorChanged?()
            }
        }
        rfcomm.onDiagnosticLog = { _ in
            // Already logged inside NothingRfcommTransport via DiagnosticLogger
        }
    }

    private func setupTapEngine() {
        guard #available(macOS 14.4, *) else { return }
        let engine = ProcessTapEqEngine(logger: logger, onlyWhenNothingOutput: true)
        engine.setPreferredBufferFrameSize(bufferFrameSize)
        engine.updateEq(bands: activeBands, preampDb: nil)

        engine.onStateChanged = { [weak self] newState in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasRunning = self.tapEngineState.isRunning
                self.tapEngineState = newState

                if newState.isRunning {
                    self.startStabilityLogTimer()
                    // Also check if a Nothing headphone just became active audio output while RFCOMM was offline
                    if !self.isHardwareConnected && !self.isProbingBluetooth {
                        self.scheduleReconnectProbe(delaySeconds: 0.5, reason: "audioOutputBecameNothing")
                    }
                } else {
                    if wasRunning {
                        self.stopStabilityLogTimer()
                    }
                    // Check USB-C DAC mode on Headphone (1) when audio state changes
                    self.refreshUsbCStatusIfOffline()
                }
                self.onStatusIndicatorChanged?()
            }
        }

        tapEngine = engine
        if isEqEnabled {
            engine.setEnabled(true)
        }
    }

    private func setupAutoReconnectObservers() {
        btConnectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(handleBluetoothDeviceConnected(_:device:))
        )

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.logger.logInfo("SESSION", "System woke from sleep; scheduling Bluetooth reconnect check.")
                self.scheduleReconnectProbe(delaySeconds: 2.0, reason: "didWake")
            }
        }
    }

    @objc private func handleBluetoothDeviceConnected(_ notification: IOBluetoothUserNotification?, device: IOBluetoothDevice?) {
        guard let name = device?.name, let matchedModel = ConnectionGuard.matchSupportedModel(name) else {
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.logger.logInfo("SESSION", "Bluetooth connect notification for supported model \"\(name)\" (\(matchedModel.rawValue)).")
            if !self.isHardwareConnected && self.selectedModel != matchedModel {
                self.selectModel(matchedModel, triggerProbe: false)
            }
            if !self.isHardwareConnected {
                self.scheduleReconnectProbe(delaySeconds: 1.0, reason: "btDeviceConnected")
            }
        }
    }

    // MARK: - Model Selection & Hardware Probe / Auto-Reconnect

    func selectModel(_ model: DeviceModelId, triggerProbe: Bool = true) {
        let modelChanged = (selectedModel != model)
        selectedModel = model
        UserDefaults.standard.set(model.rawValue, forKey: PrefKey.model)

        if modelChanged {
            loadSavedOrDefaultPreset(for: model, pushToEngine: true)
            if triggerProbe {
                scheduleReconnectProbe(delaySeconds: 0.05, reason: "modelSelected")
            }
        }
    }

    func reconnectNow() {
        scheduleReconnectProbe(delaySeconds: 0.0, reason: "manualReconnect")
    }

    private func scheduleReconnectProbe(delaySeconds: Double, reason: String) {
        probeTask?.cancel()
        probeTask = Task { @MainActor [weak self] in
            if delaySeconds > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            }
            guard !Task.isCancelled, let self else { return }
            await self.probeSelectedModel(reason: reason)
        }
    }

    private func probeSelectedModel(reason: String) async {
        isProbingBluetooth = true
        defer {
            isProbingBluetooth = false
            onStatusIndicatorChanged?()
        }

        var targetModel = selectedModel
        await rfcomm.disconnect()
        stopTelemetryPollTimer()

        let snapshot = MacBluetoothDiscovery.discoverDevices()
        logger.logDiscovery(allNames: snapshot.allBluetoothDeviceNames, matched: snapshot.supportedDevices)

        // On startup, if a different supported Nothing model is actively BT-connected and our saved model isn't, auto-select it
        if reason == "startup",
           !snapshot.supportedDevices.contains(where: { $0.modelId == targetModel && $0.isConnected }),
           let activeConnected = snapshot.supportedDevices.first(where: { $0.isConnected })
        {
            targetModel = activeConnected.modelId
            selectModel(activeConnected.modelId, triggerProbe: false)
        }

        let usbCActive = isHeadphone1UsbCAudioActive()
        let matchingDevice = snapshot.supportedDevices
            .filter { $0.modelId == targetModel }
            .sorted { ($0.isConnected ? 1 : 0) > ($1.isConnected ? 1 : 0) }
            .first

        // Headphone (1) USB-C audio-only mode disables Bluetooth control while macOS system EQ DSP remains active
        if targetModel == .headphone1 && usbCActive && !(matchingDevice?.isConnected ?? false) {
            logger.logTransportAttempt(modelId: targetModel, transport: "USB-C", detail: "Detected USB-C DAC audio-only mode (\(reason)).")
            deviceState = LiveDeviceState(
                modelId: .headphone1,
                transport: .usbCDspOnly,
                isHardwareConnected: false,
                deviceName: "Nothing Headphone (1)",
                firmwareVersion: "USB-C DAC",
                battery: BatteryStatus(hasSeparateBuds: false),
                usbCAudioActive: true
            )
            return
        }

        guard let candidate = matchingDevice else {
            logger.logTransportAttempt(modelId: targetModel, transport: "NONE", detail: "No paired matching device found (\(reason)).")
            deviceState = Self.makeOfflineState(for: targetModel)
            return
        }

        guard candidate.isConnected else {
            logger.logTransportAttempt(modelId: targetModel, transport: "OFFLINE", detail: "\"\(candidate.name)\" is paired but not Bluetooth-connected (\(reason)).")
            deviceState = Self.makeOfflineState(for: targetModel)
            return
        }

        logger.logTransportAttempt(modelId: targetModel, transport: "RFCOMM", detail: "Probing \"\(candidate.name)\" (\(reason)).")
        let verified = await rfcomm.connect(to: candidate)
        if verified && rfcomm.isConnected {
            deviceState = rfcomm.currentState
            await rfcomm.refreshTelemetry()
            deviceState = rfcomm.currentState
            startTelemetryPollTimer()
        } else {
            let report = rfcomm.lastConnectionReport
            var offline = Self.makeOfflineState(for: targetModel)
            offline.controlChannelBusy = report?.controlChannelBusy ?? false
            deviceState = offline
        }
    }

    private func isHeadphone1UsbCAudioActive() -> Bool {
        guard let defOut = CoreAudioHelpers.defaultOutputDeviceID(),
              let info = CoreAudioHelpers.deviceInfo(for: defOut)
        else { return false }
        return info.matchedNothingModel == .headphone1 && info.isUsb
    }

    private func refreshUsbCStatusIfOffline() {
        guard !isHardwareConnected && selectedModel == .headphone1 else { return }
        if isHeadphone1UsbCAudioActive() {
            deviceState.transport = .usbCDspOnly
            deviceState.usbCAudioActive = true
            deviceState.firmwareVersion = "USB-C DAC"
        } else if deviceState.usbCAudioActive {
            deviceState = Self.makeOfflineState(for: .headphone1)
        }
    }

    private func startTelemetryPollTimer() {
        stopTelemetryPollTimer()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        // Gentle 60-second poll only while connected (unsolicited push updates arrive immediately)
        timer.schedule(deadline: .now() + 60.0, repeating: 60.0)
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.rfcomm.isConnected else {
                    self?.stopTelemetryPollTimer()
                    return
                }
                await self.rfcomm.refreshTelemetry()
            }
        }
        telemetryPollTimer = timer
        timer.resume()
    }

    private func stopTelemetryPollTimer() {
        telemetryPollTimer?.cancel()
        telemetryPollTimer = nil
    }

    // MARK: - Hardware Controls (Disabled When Offline)

    func setNoiseControl(mode: NoiseControlMode, level: AncLevel? = nil) {
        guard isHardwareConnected else { return }
        let targetLevel = level ?? deviceState.ancStrength
        if ConnectionGuard.isControlLockedByFlatEqSwitch(deviceState, requestedMode: mode) {
            showFeedback("Transparency locked by physical Flat EQ switch")
            return
        }
        Task {
            let ok = await rfcomm.setNoiseControl(mode: mode, level: targetLevel)
            if ok {
                try? await Task.sleep(nanoseconds: 250_000_000)
                _ = await rfcomm.readAncState()
            }
        }
    }

    func setWearDetect(_ enabled: Bool) {
        guard isHardwareConnected else { return }
        Task {
            _ = await rfcomm.setInEarDetection(enabled: enabled)
        }
    }

    func setLowLatency(_ enabled: Bool) {
        guard isHardwareConnected else { return }
        Task {
            _ = await rfcomm.setLowLatency(enabled: enabled)
        }
    }

    // MARK: - System-Wide EQ, Presets, 8-Band PEQ & 30s Stability Logging

    func setEqEnabled(_ enabled: Bool) {
        isEqEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: PrefKey.eqEnabled)
        guard #available(macOS 14.4, *), let engine = tapEngine as? ProcessTapEqEngine else { return }
        if enabled {
            engine.updateEq(bands: activeBands, preampDb: nil)
            engine.setEnabled(true)
        } else {
            logFinalStabilitySnapshotIfRunning(engine: engine, reason: "eqToggledOff")
            stopStabilityLogTimer()
            engine.setEnabled(false)
        }
        onStatusIndicatorChanged?()
    }

    func setBufferFrameSize(_ frames: UInt32) {
        guard frames == 256 || frames == 512 else { return }
        bufferFrameSize = frames
        UserDefaults.standard.set(Int(frames), forKey: PrefKey.bufferSize)
        if #available(macOS 14.4, *), let engine = tapEngine as? ProcessTapEqEngine {
            engine.setPreferredBufferFrameSize(frames)
        }
    }

    func selectCommunityPreset(_ preset: EqPreset) {
        selectedPresetId = preset.id
        activePresetTitle = preset.displayTitle
        activeBands = preset.bands
        UserDefaults.standard.set(preset.id, forKey: PrefKey.presetPrefix + selectedModel.rawValue)
        recomputeMetricsAndPushToEngine()
    }

    func loadUserPreset(_ record: UserPresetRecord) {
        selectedPresetId = "user:\(record.id)"
        activePresetTitle = record.name
        activeBands = record.bands
        UserDefaults.standard.set(selectedPresetId, forKey: PrefKey.presetPrefix + selectedModel.rawValue)
        recomputeMetricsAndPushToEngine()
    }

    func updateBand(at index: Int, _ transform: (inout PeqBand) -> Void) {
        guard index >= 0 && index < activeBands.count else { return }
        var updated = activeBands
        transform(&updated[index])
        updated[index].frequencyHz = min(max(updated[index].frequencyHz, 20.0), 20000.0)
        updated[index].gainDb = min(max(updated[index].gainDb, -12.0), 12.0)
        updated[index].q = min(max(updated[index].q, 0.3), 10.0)
        activeBands = updated
        if !selectedPresetId.hasPrefix("custom") {
            selectedPresetId = "custom"
            activePresetTitle = "CUSTOM"
        }
        recomputeMetricsAndPushToEngine()
    }

    func resetCurrentPresetToFlat() {
        let defaultFreqs: [(PeqFilterType, Double, Double)] = [
            (.LS, 65, 0.71),
            (.PK, 160, 1.2),
            (.PK, 400, 1.2),
            (.PK, 1000, 1.4),
            (.PK, 2500, 1.8),
            (.PK, 4000, 2.5),
            (.PK, 7500, 2.5),
            (.HS, 11000, 0.71),
        ]
        activeBands = defaultFreqs.map { PeqBand(filterType: $0.0, frequencyHz: $0.1, gainDb: 0.0, q: $0.2) }
        selectedPresetId = "custom"
        activePresetTitle = "FLAT (0 dB)"
        recomputeMetricsAndPushToEngine()
    }

    func saveUserPreset(named rawName: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showFeedback("Enter a preset name first")
            return
        }
        let record = UserPresetRecord(
            deviceId: selectedModel.rawValue,
            name: trimmed.uppercased(),
            bands: activeBands
        )
        do {
            try repository.saveUserPreset(record)
            userPresets = repository.loadUserPresets()
            selectedPresetId = "user:\(record.id)"
            activePresetTitle = record.name
            UserDefaults.standard.set(selectedPresetId, forKey: PrefKey.presetPrefix + selectedModel.rawValue)
            showFeedback("Saved preset \"\(record.name)\"")
        } catch {
            logger.logError("PRESET", code: nil, "Failed to save user preset: \(error.localizedDescription)")
            showFeedback("Failed to save preset")
        }
    }

    func deleteUserPreset(_ record: UserPresetRecord) {
        do {
            _ = try repository.deleteUserPreset(id: record.id)
            userPresets = repository.loadUserPresets()
            if selectedPresetId == "user:\(record.id)" {
                loadSavedOrDefaultPreset(for: selectedModel, pushToEngine: true)
            }
            showFeedback("Deleted \"\(record.name)\"")
        } catch {
            logger.logError("PRESET", code: nil, "Failed to delete user preset: \(error.localizedDescription)")
        }
    }

    private func loadSavedOrDefaultPreset(for model: DeviceModelId, pushToEngine: Bool) {
        guard let profile = database?.device(for: model) else { return }
        let savedId = UserDefaults.standard.string(forKey: PrefKey.presetPrefix + model.rawValue)

        if let savedId, savedId.hasPrefix("user:") {
            let userId = String(savedId.dropFirst(5))
            if let found = userPresets.first(where: { $0.id.caseInsensitiveCompare(userId) == .orderedSame && $0.deviceId == model.rawValue }) {
                selectedPresetId = savedId
                activePresetTitle = found.name
                activeBands = found.bands
                recomputeMetrics(pushToEngine: pushToEngine)
                return
            }
        }

        if let savedId, let community = profile.presets.first(where: { $0.id == savedId }) {
            selectedPresetId = community.id
            activePresetTitle = community.displayTitle
            activeBands = community.bands
            recomputeMetrics(pushToEngine: pushToEngine)
            return
        }

        if let first = profile.presets.first {
            selectedPresetId = first.id
            activePresetTitle = first.displayTitle
            activeBands = first.bands
            recomputeMetrics(pushToEngine: pushToEngine)
        }
    }

    private func recomputeMetricsAndPushToEngine() {
        recomputeMetrics(pushToEngine: true)
    }

    private func recomputeMetrics(pushToEngine: Bool) {
        let evalRate: Double
        if case .running(let session) = tapEngineState {
            evalRate = session.sampleRateHz
        } else {
            evalRate = BiquadCalculator.defaultSampleRateHz
        }

        computedPeakBoostDb = BiquadCalculator.computePeakPositiveGainDb(bands: activeBands, sampleRateHz: evalRate)
        computedPreampDb = BiquadCalculator.computeRequiredPreampDb(bands: activeBands, sampleRateHz: evalRate)

        if let profile = currentDeviceProfile {
            curveSamples = BiquadCalculator.computeCurves(
                stockPoints: profile.stockFrequencyResponse,
                bands: activeBands,
                gridPoints: 180,
                sampleRateHz: evalRate
            )
        } else {
            curveSamples = []
        }

        if pushToEngine, #available(macOS 14.4, *), let engine = tapEngine as? ProcessTapEqEngine {
            // Pass preampDb: nil so ProcessTapEqEngine ALWAYS computes exact clip-free preamp at live device sample rate
            engine.updateEq(bands: activeBands, preampDb: nil)
        }
    }

    // MARK: - 30-Second Long-Session Stability Diagnostic Logging

    private func startStabilityLogTimer() {
        stopStabilityLogTimer()
        lastStabilityUnderruns = 0
        lastStabilityOverruns = 0
        lastStabilityTrims = 0

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 30.0, repeating: 30.0)
        timer.setEventHandler { [weak self] in
            self?.logStabilityTick(tag: "DSP-30S")
        }
        stabilityLogTimer = timer
        timer.resume()
    }

    private func stopStabilityLogTimer() {
        stabilityLogTimer?.cancel()
        stabilityLogTimer = nil
    }

    private func logStabilityTick(tag: String) {
        guard #available(macOS 14.4, *),
              let engine = tapEngine as? ProcessTapEqEngine,
              case .running(let session) = tapEngineState,
              let ring = engine.snapshotTimingTelemetry()
        else {
            stopStabilityLogTimer()
            return
        }

        let dsp = engine.processor.snapshotTelemetry()
        let uDelta = ring.ringUnderruns >= lastStabilityUnderruns ? (ring.ringUnderruns - lastStabilityUnderruns) : ring.ringUnderruns
        let oDelta = ring.ringOverruns >= lastStabilityOverruns ? (ring.ringOverruns - lastStabilityOverruns) : ring.ringOverruns
        let tDelta = ring.ringLatencyTrims >= lastStabilityTrims ? (ring.ringLatencyTrims - lastStabilityTrims) : ring.ringLatencyTrims
        lastStabilityUnderruns = ring.ringUnderruns
        lastStabilityOverruns = ring.ringOverruns
        lastStabilityTrims = ring.ringLatencyTrims

        let msg = String(
            format: "preset=\"%@\" sr=%.0fHz buf=%u/%u | underruns=%llu (+%llu) overruns=%llu (+%llu) trims=%llu (+%llu) ringFill=%u (max=%u) | dsp=%.1f/%.1fµs",
            locale: PosixFormat.locale,
            activePresetTitle,
            session.sampleRateHz,
            session.tapBufferFrameSize,
            session.outputBufferFrameSize,
            ring.ringUnderruns, uDelta,
            ring.ringOverruns, oDelta,
            ring.ringLatencyTrims, tDelta,
            ring.currentRingFillFrames,
            ring.maxRingFillFrames,
            dsp.averageCallbackDurationUs,
            dsp.maxCallbackDurationUs
        )
        logger.logInfo(tag, msg)
    }

    @available(macOS 14.4, *)
    private func logFinalStabilitySnapshotIfRunning(engine: ProcessTapEqEngine, reason: String) {
        guard case .running(let session) = tapEngineState,
              let ring = engine.snapshotTimingTelemetry()
        else { return }
        let dsp = engine.processor.snapshotTelemetry()
        let msg = String(
            format: "reason=%@ preset=\"%@\" sr=%.0fHz buf=%u/%u | totalUnderruns=%llu totalOverruns=%llu totalTrims=%llu maxFill=%u | tapFrames=%llu outFrames=%llu dspAvg=%.1fµs",
            locale: PosixFormat.locale,
            reason,
            activePresetTitle,
            session.sampleRateHz,
            session.tapBufferFrameSize,
            session.outputBufferFrameSize,
            ring.ringUnderruns,
            ring.ringOverruns,
            ring.ringLatencyTrims,
            ring.maxRingFillFrames,
            ring.tapFramesTotal,
            ring.outputFramesTotal,
            dsp.averageCallbackDurationUs
        )
        logger.logInfo("DSP-STOP", msg)
    }

    // MARK: - Export, Theme, Login Item, Logs & Links

    func setThemePreference(_ pref: AppThemePreference) {
        themePreference = pref
        UserDefaults.standard.set(pref.rawValue, forKey: PrefKey.theme)
    }

    func exportCurrentPresetTxt() {
        guard let profile = currentDeviceProfile else { return }
        let content = PresetExporter.generateEqualizerApoTxt(
            device: profile,
            presetName: activePresetTitle,
            bands: activeBands,
            acousticDescription: communityPresets.first(where: { $0.id == selectedPresetId })?.acousticDescription
        )

        let panel = NSSavePanel()
        panel.title = "Export Parametric EQ Profile (.txt)"
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = PresetExporter.suggestedFileName(device: profile, presetName: activePresetTitle)
        panel.canCreateDirectories = true

        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                showFeedback("Exported \(url.lastPathComponent)")
            } catch {
                logger.logError("EXPORT", code: nil, "Failed to export preset .txt: \(error.localizedDescription)")
                showFeedback("Export failed")
            }
        }
    }

    func copyNothingXSpec() {
        guard let profile = currentDeviceProfile else { return }
        let spec = PresetExporter.formatNothingXSpec(
            device: profile,
            presetName: activePresetTitle,
            bands: activeBands,
            acousticDescription: communityPresets.first(where: { $0.id == selectedPresetId })?.acousticDescription
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(spec, forType: .string)
        showFeedback("Copied Nothing X 8-band spec")
    }

    func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        switch status {
        case .enabled:
            launchAtLoginEnabled = true
            launchAtLoginMessage = nil
        case .requiresApproval:
            launchAtLoginEnabled = true
            launchAtLoginMessage = "Approve in System Settings → General → Login Items"
        default:
            launchAtLoginEnabled = false
            launchAtLoginMessage = nil
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshLaunchAtLoginStatus()
            logger.logInfo("LOGIN", "Launch at login set to \(enabled) (status=\(SMAppService.mainApp.status.rawValue)).")
        } catch {
            logger.logError("LOGIN", code: nil, "SMAppService update failed: \(error.localizedDescription)")
            refreshLaunchAtLoginStatus()
            launchAtLoginMessage = "Move app to /Applications to enable Launch at Login"
        }
    }

    func openDiagnosticLog() {
        logger.ensureLogFileExists(versionBanner: "NOTHING AUDIO HUB macOS v\(Self.appVersion)")
        NSWorkspace.shared.open(logger.logFileURL)
    }

    func revealDiagnosticLogInFinder() {
        logger.ensureLogFileExists(versionBanner: "NOTHING AUDIO HUB macOS v\(Self.appVersion)")
        NSWorkspace.shared.activateFileViewerSelecting([logger.logFileURL])
    }

    func openAudioCapturePrivacySettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
            "x-apple.systempreferences:com.apple.preference.security",
        ]
        for str in urls {
            if let url = URL(string: str), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    func openSupportLink() {
        NSWorkspace.shared.open(Self.supportURL)
    }

    private func showFeedback(_ message: String) {
        transientFeedback = message
        feedbackClearTask?.cancel()
        feedbackClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            self?.transientFeedback = nil
        }
    }

    static func makeOfflineState(for model: DeviceModelId) -> LiveDeviceState {
        LiveDeviceState(
            modelId: model,
            transport: .preview,
            isHardwareConnected: false,
            deviceName: model.displayName,
            firmwareVersion: "-",
            battery: BatteryStatus(hasSeparateBuds: model.hasSeparateBuds),
            noiseControl: .anc,
            ancStrength: model == .headphone1 ? .high : .adaptive,
            lowLatencyEnabled: false,
            inEarDetectionEnabled: false
        )
    }
}
