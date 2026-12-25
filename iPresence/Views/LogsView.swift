import SwiftUI

struct LogsView: View {
    @State private var selectedLevel: LogLevel?
    @State private var copied = false

    private var filteredEntries: [LogEntry] {
        guard let selectedLevel else { return Logger.shared.entries }
        return Logger.shared.entries.filter { $0.level == selectedLevel }
    }

    var body: some View {
        NavigationStack {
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
                    ContentUnavailableView(
                        "No Logs Yet",
                        systemImage: "text.alignleft",
                        description: Text("Connection events, track updates, and diagnostics will appear here.")
                    )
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
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        UIPasteboard.general.string = Logger.shared.exportText()
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copied = false
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .disabled(Logger.shared.entries.isEmpty)

                    Button(role: .destructive) {
                        Logger.shared.clear()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(Logger.shared.entries.isEmpty)
                }
            }
        }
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
