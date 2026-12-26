import SwiftUI

struct LogsView: View {
    @ObservedObject private var logger = Logger.shared
    @State private var selectedLevel: LogLevel?
    @State private var copied = false

    private var filteredEntries: [LogEntry] {
        guard let selectedLevel else { return logger.entries }
        return logger.entries.filter { $0.level == selectedLevel }
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip(title: "All", level: nil)
                        ForEach(LogLevel.allCases, id: \.self) { level in
                            filterChip(title: level.rawValue, level: level)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                }
                .background(Color(.secondarySystemGroupedBackground))

                Divider()

                if filteredEntries.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "text.alignleft")
                            .font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text("No Logs Yet")
                            .font(.headline)
                        Text("Connection events, track updates, and diagnostics will appear here.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(filteredEntries) { entry in
                        HStack(alignment: .top, spacing: 10) {
                            Text(entry.level.rawValue)
                                .font(.caption2.weight(.bold).monospaced())
                                .foregroundStyle(color(for: entry.level))
                                .frame(width: 36, alignment: .leading)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(entry.category)
                                        .font(.caption.weight(.semibold))
                                    Spacer()
                                    Text(entry.formattedTime)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Text(entry.message)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Logs")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        UIPasteboard.general.string = logger.exportText()
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copied = false
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .disabled(logger.entries.isEmpty)

                    Button(role: .destructive) {
                        logger.clear()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(logger.entries.isEmpty)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func filterChip(title: String, level: LogLevel?) -> some View {
        let isSelected = selectedLevel == level
        return Button {
            selectedLevel = level
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
                .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    private func color(for level: LogLevel) -> Color {
        switch level {
        case .info: return .blue
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}