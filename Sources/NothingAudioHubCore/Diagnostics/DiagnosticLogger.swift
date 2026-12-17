import Foundation

/// Thread-safe file diagnostic logger for NOTHING AUDIO HUB (macOS).
/// Strictly scrubs Bluetooth MAC addresses AND user home/file paths from all log entries.
public final class DiagnosticLogger: @unchecked Sendable {
    private static let maxLogBytes: UInt64 = 512 * 1024
    private static let keepTailBytes: Int = 128 * 1024

    // Colon or hyphen separated 6-byte MACs (AA:BB:CC:DD:EE:FF or aa-bb-cc-dd-ee-ff)
    private static let colonOrDashMacRegex = try! NSRegularExpression(
        pattern: #"(?<![0-9A-Fa-f])(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}(?![0-9A-Fa-f])"#
    )
    // Dot-separated 3-word MACs (AABB.CCDD.EEFF)
    private static let dotMacRegex = try! NSRegularExpression(
        pattern: #"(?<![0-9A-Fa-f])(?:[0-9A-Fa-f]{4}\.){2}[0-9A-Fa-f]{4}(?![0-9A-Fa-f])"#
    )
    // Core Audio Bluetooth UIDs or compact device paths embedding 12-hex MACs
    private static let compactBtMacRegex = try! NSRegularExpression(
        pattern: #"(?i)\b((?:DEV_|BTHENUM\\|BTHLE\\|AppleBluetooth|Bluetooth)[A-Za-z0-9_\\-]*?)[0-9A-F]{12}\b"#
    )
    // macOS user paths (/Users/<username>/... or /Users/<username>)
    private static let macUserPathRegex = try! NSRegularExpression(
        pattern: #"/Users/[^/\s:,;"')\]}]+"#
    )

    private let lock = NSLock()
    public let logFileURL: URL

    public init(logFileURL: URL? = nil) {
        if let customURL = logFileURL {
            self.logFileURL = customURL
        } else {
            let logsDir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.logFileURL = logsDir
                .appendingPathComponent("Logs", isDirectory: true)
                .appendingPathComponent("NothingAudioHub", isDirectory: true)
                .appendingPathComponent("log.txt", isDirectory: false)
        }
    }

    public static func sanitize(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        var result = text

        let home = NSHomeDirectory()
        if !home.isEmpty {
            result = result.replacingOccurrences(of: home, with: "[USER-PATH]")
        }

        result = replace(regex: macUserPathRegex, in: result, with: "[USER-PATH]")
        result = replace(regex: colonOrDashMacRegex, in: result, with: "[MAC-REDACTED]")
        result = replace(regex: dotMacRegex, in: result, with: "[MAC-REDACTED]")
        result = replace(regex: compactBtMacRegex, in: result, with: "$1[MAC-REDACTED]")
        return result
    }

    private static func replace(regex: NSRegularExpression, in text: String, with template: String) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    public func ensureLogFileExists(versionBanner: String = "NOTHING AUDIO HUB macOS") {
        lock.lock()
        defer { lock.unlock() }
        do {
            let dir = logFileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: logFileURL.path) {
                let header = "[\(Self.formatTimestamp())] [INIT] \(Self.sanitize(versionBanner)) diagnostic log initialized (MAC addresses & user paths excluded).\n"
                try header.write(to: logFileURL, atomically: true, encoding: .utf8)
            }
        } catch {
            // Diagnostic logging must never crash the app.
        }
    }

    public func logInfo(_ category: String, _ message: String) {
        writeEntry(category: category, message: message)
    }

    public func logError(_ category: String, code: Int32? = nil, _ message: String) {
        let codePart: String
        if let code {
            codePart = String(format: " [code=%d / 0x%08X]", code, UInt32(bitPattern: code))
        } else {
            codePart = ""
        }
        writeEntry(category: category, message: "ERROR\(codePart): \(message)")
    }

    public func logDiscovery(allNames: [String], matched: [DiscoveredNothingDevice]) {
        if allNames.isEmpty {
            writeEntry(category: "DISCOVERY", message: "Paired Bluetooth devices detected: none.")
        } else {
            let quoted = allNames.map { "\"\($0)\"" }.joined(separator: ", ")
            writeEntry(category: "DISCOVERY", message: "Detected Bluetooth device names (\(allNames.count)): \(quoted)")
        }

        if matched.isEmpty {
            writeEntry(category: "DISCOVERY", message: "Matched supported Nothing models: none.")
        } else {
            let summary = matched.map {
                "\($0.modelId.rawValue) (name=\"\($0.name)\", btConnected=\($0.isConnected), usbCAudio=\($0.isUsbCAudioActive))"
            }.joined(separator: "; ")
            writeEntry(category: "DISCOVERY", message: "Matched supported Nothing models (\(matched.count)): \(summary)")
        }
    }

    public func logTransportAttempt(modelId: DeviceModelId, transport: String, detail: String) {
        writeEntry(category: "TRANSPORT", message: "model=\(modelId.rawValue) transport=\(transport) — \(detail)")
    }

    public func logRawReplyFrame(transport: String, rawBytes: [UInt8], decodedSummary: String? = nil) {
        let hex = rawBytes.isEmpty ? "<empty>" : NothingProtocol.hexString(from: rawBytes)
        let suffix = (decodedSummary?.isEmpty == false) ? " -> \(decodedSummary!)" : ""
        writeEntry(category: "RX:\(transport)", message: "RAW=\(hex) (\(rawBytes.count) bytes)\(suffix)")
    }

    private func writeEntry(category: String, message: String) {
        let cleanCategory = Self.sanitize(category).trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMessage = Self.sanitize(message)
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        let line = "[\(Self.formatTimestamp())] [\(cleanCategory)] \(cleanMessage)\n"

        lock.lock()
        defer { lock.unlock() }
        do {
            let dir = logFileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            truncateIfOversizedLocked()
            if let data = line.data(using: .utf8) {
                if FileManager.default.fileExists(atPath: logFileURL.path) {
                    let handle = try FileHandle(forWritingTo: logFileURL)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: data)
                } else {
                    try data.write(to: logFileURL, options: .atomic)
                }
            }
        } catch {
            // Ignore file lock or disk errors during diagnostic logging.
        }
    }

    private func truncateIfOversizedLocked() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logFileURL.path),
              let size = attrs[.size] as? UInt64,
              size > Self.maxLogBytes,
              let all = try? Data(contentsOf: logFileURL)
        else {
            return
        }

        var start = max(0, all.count - Self.keepTailBytes)
        if let nl = all[start...].firstIndex(of: 0x0A), nl + 1 < all.count {
            start = nl + 1
        }
        let header = "[\(Self.formatTimestamp())] [INIT] Log trimmed to latest entries.\n".data(using: .utf8) ?? Data()
        var trimmed = Data()
        trimmed.append(header)
        trimmed.append(all[start...])
        try? trimmed.write(to: logFileURL, options: .atomic)
    }

    private static func formatTimestamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }
}
