import Foundation

/// Always formats numeric readouts with an explicit POSIX dot (`.`) decimal separator,
/// regardless of macOS system region settings (e.g. `-5.0 dB`, `44.1 kHz`, `0.71`).
public enum PosixFormat {
    public static let locale = Locale(identifier: "en_US_POSIX")

    public static func f1(_ value: Double) -> String {
        String(format: "%.1f", locale: locale, value)
    }

    public static func signedF1(_ value: Double) -> String {
        if abs(value) < 0.05 { return "0.0" }
        return String(format: "%+.1f", locale: locale, value)
    }

    public static func f2(_ value: Double) -> String {
        String(format: "%.2f", locale: locale, value)
    }

    public static func hz(_ frequencyHz: Double) -> String {
        if frequencyHz >= 1000.0 {
            return String(format: "%.2fkHz", locale: locale, frequencyHz / 1000.0)
        }
        return String(format: "%.0fHz", locale: locale, frequencyHz)
    }

    public static func khz1(_ sampleRateHz: Double) -> String {
        String(format: "%.1f kHz", locale: locale, sampleRateHz / 1000.0)
    }
}
