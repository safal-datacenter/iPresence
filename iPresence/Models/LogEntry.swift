import Foundation

enum LogLevel: String, CaseIterable, Sendable {
    case info = "INFO"
    case success = "OK"
    case warning = "WARN"
    case error = "ERR"
}

struct LogEntry: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let level: LogLevel
    let category: String
    let message: String

    private static let formatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    var formattedTime: String {
        Self.formatter.string(from: timestamp)
    }
}
