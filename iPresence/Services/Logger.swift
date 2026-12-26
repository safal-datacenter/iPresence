import Foundation
import Combine

@MainActor
final class Logger: ObservableObject {
    static let shared = Logger()

    @Published private(set) var entries: [LogEntry] = []
    private let maxEntries = 200

    private init() {}

    func log(_ level: LogLevel, category: String, _ message: String) {
        let entry = LogEntry(
            timestamp: Date(),
            level: level,
            category: category,
            message: message
        )
        entries.insert(entry, at: 0)
        if entries.count > maxEntries {
            entries.removeLast(entries.count - maxEntries)
        }
        #if DEBUG
        print("[\(entry.formattedTime)] [\(level.rawValue)] [\(category)] \(message)")
        #endif
    }

    func info(_ category: String, _ message: String) {
        log(.info, category: category, message)
    }

    func success(_ category: String, _ message: String) {
        log(.success, category: category, message)
    }

    func warn(_ category: String, _ message: String) {
        log(.warning, category: category, message)
    }

    func error(_ category: String, _ message: String) {
        log(.error, category: category, message)
    }

    func clear() {
        entries.removeAll()
    }

    func exportText() -> String {
        entries.reversed().map { entry in
            "[\(entry.formattedTime)] [\(entry.level.rawValue)] [\(entry.category)] \(entry.message)"
        }.joined(separator: "\n")
    }
}
