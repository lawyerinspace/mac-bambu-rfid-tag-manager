import SwiftUI
import AppKit

struct LogView: View {
    @ObservedObject var store: LogStore
    var onClose: () -> Void
    @State private var errorsOnly = false

    var body: some View {
        let entries = store.entries.filter { errorsOnly ? !$0.ok : true }
        return VStack(spacing: 0) {
            HStack {
                Text("Proxmark3 log").font(.system(size: 14, weight: .semibold))
                Spacer()
                Picker("", selection: $errorsOnly) { Text("All").tag(false); Text("Errors only").tag(true) }
                    .pickerStyle(.segmented).fixedSize()
            }
            .padding(12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if entries.isEmpty {
                        Text("Nothing logged yet.").font(.system(size: 12)).foregroundStyle(.secondary).padding(8)
                    }
                    ForEach(entries.reversed()) { e in entryView(e) }
                }
                .padding(14)
            }
            Divider()
            HStack {
                Button("Copy log") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.plainText, forType: .string)
                }
                Button("Clear") { store.clear() }
                Spacer()
                Button("Close") { onClose() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 780, height: 480)
    }

    private func entryView(_ e: CommandLog) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(e.ok ? Color.green : .red).frame(width: 8, height: 8)
                Text(time(e.time)).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                Text(e.label).font(.system(size: 12, weight: .semibold))
                if !e.ok {
                    Text("failed").font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(Color.red.opacity(0.15))).foregroundStyle(.red)
                }
                Spacer()
            }
            Text(e.command).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text(e.output.isEmpty ? "(no output)" : e.output)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
            if let hint = e.hint {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "lightbulb").foregroundStyle(.orange)
                    Text(hint).font(.system(size: 12))
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
            }
        }
    }

    private func time(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f.string(from: d)
    }
}
