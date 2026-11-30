import SwiftUI
import AppKit

/// The share queue: a right-side drawer you add genuine tags to (each ~5 s on the
/// reader), name their colours, and submit as one pull request.
struct ShareQueueDrawer: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            githubStatus
            Divider()
            captureZone
            Divider()

            if model.shareQueue.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(model.shareQueue.enumerated()), id: \.element.id) { idx, _ in
                            row($model.shareQueue[idx])
                            if idx < model.shareQueue.count - 1 { Divider().padding(.leading, 59) }
                        }
                    }
                }
            }

            Divider()
            footer
        }
        .frame(width: 360)
        .frame(maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .leading) { Divider() }
        .shadow(color: .black.opacity(0.16), radius: 14, x: -3, y: 0)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.and.arrow.up").font(.system(size: 14)).foregroundStyle(.secondary)
            Text("Share queue").font(.system(size: 15, weight: .semibold))
            if !model.shareQueue.isEmpty {
                Text("\(model.shareQueue.count)")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Color(nsColor: .separatorColor).opacity(0.5)))
            }
            Spacer()
            Button { model.showShareDrawer = false } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    // MARK: GitHub status

    @ViewBuilder private var githubStatus: some View {
        HStack(spacing: 7) {
            if model.githubChecking {
                ProgressView().controlSize(.small)
                Text("Checking GitHub…").font(.system(size: 12)).foregroundStyle(.secondary)
            } else if let login = model.githubLogin {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                Text("Signed in as @\(login)").font(.system(size: 12)).foregroundStyle(.secondary)
            } else if model.githubToken.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("Add a GitHub token in Settings").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Image(systemName: "xmark.seal.fill").foregroundStyle(.red)
                Text("GitHub token isn't valid").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    // MARK: Capture zone

    @ViewBuilder private var captureZone: some View {
        Group {
            if model.capturing {
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text(model.captureStatus.isEmpty ? "Reading…" : model.captureStatus)
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(.tint)
                    Spacer(minLength: 0)
                }
            } else {
                Button { model.captureTag() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "plus.circle")
                        Text("Add the tag on the reader").font(.system(size: 13, weight: .medium))
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(Color(nsColor: .separatorColor), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    // MARK: Rows

    private func row(_ q: Binding<QueuedTag>) -> some View {
        let tag = q.wrappedValue
        return HStack(spacing: 11) {
            RoundedRectangle(cornerRadius: 7).fill(swatch(tag.rgb))
                .frame(width: 34, height: 34)
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
            VStack(alignment: .leading, spacing: 3) {
                ColourComboBox(text: q.colour,
                               options: model.colourOptions(category: tag.category, type: tag.type))
                    .frame(height: 24)
                Text("\(tag.type) · \(tag.uid)")
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { model.removeFromQueue(tag.id) } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove from the queue")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    private var emptyState: some View {
        VStack(spacing: 7) {
            Image(systemName: "square.and.arrow.up").font(.system(size: 26)).foregroundStyle(.tertiary)
            Text("No tags queued").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            Text("Place a genuine Bambu tag on the reader\nand add it — about 5 seconds each.")
                .font(.system(size: 11)).foregroundStyle(.tertiary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 20)
    }

    // MARK: Footer

    private var footer: some View {
        let unnamed = model.shareQueue.contains { $0.colour.trimmingCharacters(in: .whitespaces).isEmpty }
        let canSubmit = !model.shareQueue.isEmpty && model.githubLogin != nil && !model.submitting && !unnamed
        return VStack(spacing: 8) {
            Button {
                model.submitQueue()
            } label: {
                HStack {
                    if model.submitting { ProgressView().controlSize(.small) }
                    Text(model.submitting ? "Opening pull request…"
                         : model.shareQueue.count == 1 ? "Submit 1 tag"
                         : "Submit \(model.shareQueue.count) tags")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!canSubmit)

            Text(submitHint(unnamed: unnamed))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        }
        .padding(14)
    }

    private func submitHint(unnamed: Bool) -> String {
        if model.shareQueue.isEmpty { return "Add tags above to share them." }
        if model.githubLogin == nil { return "Sign in with a GitHub token in Settings to submit." }
        if unnamed { return "Name every colour before submitting." }
        return "Opens one pull request with all \(model.shareQueue.count) tag\(model.shareQueue.count == 1 ? "" : "s")."
    }

    private func swatch(_ hex: String?) -> Color {
        guard let hex, hex.count == 6, let v = UInt32(hex, radix: 16) else { return Color.gray.opacity(0.25) }
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// An editable macOS combo box: pick an existing colour for this filament type,
/// or type a new one. SwiftUI has no native combo box, so this wraps NSComboBox.
struct ColourComboBox: NSViewRepresentable {
    @Binding var text: String
    var options: [String]

    func makeNSView(context: Context) -> NSComboBox {
        let cb = NSComboBox()
        cb.completes = true
        cb.hasVerticalScroller = true
        cb.numberOfVisibleItems = 10
        cb.font = .systemFont(ofSize: 13)
        cb.delegate = context.coordinator
        cb.placeholderString = "Colour name"
        cb.addItems(withObjectValues: options)
        cb.stringValue = text
        return cb
    }

    func updateNSView(_ cb: NSComboBox, context: Context) {
        if cb.currentEditor() == nil, cb.stringValue != text { cb.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSComboBoxDelegate {
        var parent: ColourComboBox
        init(_ parent: ColourComboBox) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let cb = obj.object as? NSComboBox else { return }
            parent.text = cb.stringValue
        }
        func comboBoxSelectionDidChange(_ note: Notification) {
            guard let cb = note.object as? NSComboBox else { return }
            let idx = cb.indexOfSelectedItem
            guard idx >= 0, idx < parent.options.count else { return }
            let value = parent.options[idx]
            DispatchQueue.main.async { self.parent.text = value }
        }
    }
}
