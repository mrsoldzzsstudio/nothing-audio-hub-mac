import Foundation
import Testing
@testable import NothingAudioHubCore

@Suite("Diagnostics Sanitization")
struct DiagnosticsTests {

    @Test("DiagnosticLogger redacts Bluetooth MAC addresses and macOS user paths")
    func redactsMacAddressesAndUserPaths() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nothing_hub_mac_diag_test_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let logURL = tempDir.appendingPathComponent("log.txt")
        let logger = DiagnosticLogger(logFileURL: logURL)
        logger.ensureLogFileExists(versionBanner: "NOTHING AUDIO HUB macOS Phase 1")

        let device = DiscoveredNothingDevice(
            modelId: .headphone1,
            name: "Nothing Headphone (1)",
            address: "3C:B0:ED:A7:ED:78",
            isConnected: true
        )

        logger.logDiscovery(allNames: ["Nothing Headphone (1)", "Pebble M350s"], matched: [device])
        logger.logTransportAttempt(
            modelId: .headphone1,
            transport: "RFCOMM",
            detail: "Probe addr 3C:B0:ED:A7:ED:78 and aa-bb-cc-dd-ee-ff at /Users/someuser/Documents/test.txt"
        )
        logger.logError("RFCOMM", code: ConnectionGuard.ioReturnBusy, "Channel busy at \(NSHomeDirectory())/Library/Logs")
        let rawReply = try #require(NothingProtocol.bytes(fromHex: "5560014240090003312E302E312E313031FA36"))
        logger.logRawReplyFrame(transport: "RFCOMM", rawBytes: rawReply, decodedSummary: "Firmware=1.0.1.101")

        let content = try String(contentsOf: logURL, encoding: .utf8)
        #expect(content.contains("Nothing Headphone (1)"))
        #expect(content.contains("5560014240090003312E302E312E313031FA36"))
        #expect(content.contains("[MAC-REDACTED]"))
        #expect(content.contains("[USER-PATH]"))

        #expect(!content.localizedCaseInsensitiveContains("3C:B0:ED:A7:ED:78"))
        #expect(!content.localizedCaseInsensitiveContains("aa-bb-cc-dd-ee-ff"))
        #expect(!content.contains("/Users/someuser"))
        #expect(!content.contains(NSHomeDirectory()))
    }
}
