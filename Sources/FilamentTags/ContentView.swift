import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    private let materialsWidth: CGFloat = 176
    private let typesWidth: CGFloat = 210

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    materialsRail.frame(width: materialsWidth)
                    Divider()
                    typesRail.frame(width: typesWidth)
                }
                .background(Color(nsColor: .windowBackgroundColor))
                Divider()
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topTrailing) {
                        if model.showShareDrawer { ShareQueueDrawer().environmentObject(model) }
                        else if model.showDrawer { drawer }
                    }
            }
            Divider()
            bottomBar
        }
        .overlay(alignment: .bottomTrailing) { toastStack.padding(.trailing, 16).padding(.bottom, 70) }
        .onAppear { model.onAppear() }
        .frame(minWidth: 960, minHeight: 560)
        .sheet(isPresented: Binding(get: { model.showLog }, set: { model.showLog = $0 })) {
            LogView(store: model.logStore) { model.showLog = false }
        }
    }

    // MARK: Materials rail

    private var materialsRail: some View {
        let rail = model.materialRail
        return List(selection: $model.selectedMaterial) {
            if !rail.favourites.isEmpty {
                Section("Favourites") { ForEach(rail.favourites) { materialRow($0) } }
                Section("Other materials") { ForEach(rail.others) { materialRow($0) } }
            } else {
                Section("Materials") { ForEach(rail.others) { materialRow($0) } }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    private func materialRow(_ s: MaterialSection) -> some View {
        let fav = model.isFavourite(s.material)
        return HStack(spacing: 6) {
            Text(s.material).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 2)
            Text("\(s.types.count)").font(.system(size: 11)).foregroundStyle(.secondary)
            Button { model.toggleFavourite(s.material) } label: {
                Image(systemName: fav ? "star.fill" : "star")
                    .foregroundStyle(fav ? Color.yellow : Color.secondary)
                    .font(.system(size: 11))
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 1)
        .tag(s.material)
        .contextMenu {
            Button(fav ? "Remove from Favourites" : "Add to Favourites") { model.toggleFavourite(s.material) }
        }
    }

    // MARK: Types rail

    @ViewBuilder private var typesRail: some View {
        if let m = model.selectedMaterial {
            List(selection: $model.selectedTypeID) {
                Section("\(m) types") {
                    ForEach(model.typesRail) { t in
                        Text(t.short).font(.system(size: 13)).tag(t.id)
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        } else {
            VStack {
                Spacer()
                Text("Pick a material").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var freshnessColor: Color {
        switch model.freshness {
        case .upToDate: return .green
        case .stale: return .orange
        case .checking: return .gray
        case .offline: return .secondary
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.selectedType != nil {
                colourGrid
            } else if model.selectedMaterial != nil {
                typeGrid
            } else {
                Spacer(); Text("Choose a material").foregroundStyle(.secondary); Spacer()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let t = model.selectedType {
                Text(t.full).font(.system(size: 15, weight: .medium))
                Text("· \(model.colorGroups.count) colours").font(.system(size: 13)).foregroundStyle(.secondary)
            } else if let m = model.selectedMaterial {
                Text(m).font(.system(size: 15, weight: .medium))
                Text("· \(model.typeOverview.count) types").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            if model.isLoadingSelection { ProgressView().controlSize(.small) }
            Spacer()
            Picker("", selection: $model.onlyFullSpools) {
                Text("All").tag(false)
                Text("1 kg only").tag(true)
            }
            .pickerStyle(.segmented).fixedSize()
            .help("Show every spool size, or only 1 kg spools")
            Button { model.showShareDrawer = false; model.showDrawer.toggle() } label: { Label("My tags", systemImage: "tray.full") }
            searchField
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
            TextField("Search", text: $model.query).textFieldStyle(.plain).frame(width: 150)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var colourGrid: some View {
        GeometryReader { geo in
            let pad: CGFloat = 16, gap: CGFloat = 14
            let usable = max(geo.size.width - pad * 2, 200)
            let cols = min(8, max(2, Int((usable / 240).rounded())))
            let w = (usable - gap * CGFloat(cols - 1)) / CGFloat(cols)
            ScrollView {
                if model.colorGroups.isEmpty {
                    Text(model.isLoadingSelection ? "Loading tags from GitHub…" : "No colours match.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).padding(pad)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: cols),
                          alignment: .leading, spacing: gap) {
                    ForEach(model.colorGroups) { g in colourTile(g, width: w) }
                }
                .padding(pad)
            }
        }
    }

    private var typeGrid: some View {
        GeometryReader { geo in
            let pad: CGFloat = 16, gap: CGFloat = 14
            let usable = max(geo.size.width - pad * 2, 200)
            let cols = min(6, max(2, Int((usable / 280).rounded())))
            let w = (usable - gap * CGFloat(cols - 1)) / CGFloat(cols)
            ScrollView {
                if model.typeOverview.isEmpty {
                    Text("No types match.").font(.system(size: 12)).foregroundStyle(.secondary).padding(pad)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: cols),
                          alignment: .leading, spacing: gap) {
                    ForEach(model.typeOverview) { o in typeTile(o, width: w) }
                }
                .padding(pad)
            }
        }
    }

    // MARK: Tiles

    private func colourTile(_ g: ColorGroup, width: CGFloat) -> some View {
        let cloned = g.clonedCount(model.writtenUIDs)
        let allUsed = g.unusedCount(model.writtenUIDs) == 0
        let selected = model.selectedColorID == g.id
        let scale = min(max(width / 170, 1), 1.5)
        let sh = width * 0.5, radius = 10 * scale
        return Button { model.selectedColorID = g.id } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    Rectangle().fill(swatch(g.rgb)).frame(height: sh)
                    HStack(spacing: 4) {
                        if cloned > 0 { chip("\(cloned) cloned", .blue, scale) }
                        if allUsed { chip("all used", .gray, scale) }
                    }.padding(6 * scale)
                }
                VStack(alignment: .leading, spacing: 2 * scale) {
                    Text(g.displayColor).font(.system(size: 13 * scale, weight: .medium)).lineLimit(1)
                    Text("\(g.type)").font(.system(size: 11 * scale)).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 9 * scale).padding(.vertical, 7 * scale)
            }
            .frame(width: width, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius)
                .strokeBorder(selected ? Color.accentColor : Color(nsColor: .separatorColor),
                              lineWidth: selected ? 2.5 : 0.5))
            .contentShape(RoundedRectangle(cornerRadius: radius))
        }
        .buttonStyle(.plain)
    }

    private func typeTile(_ o: TypeOverview, width: CGFloat) -> some View {
        let sw = (width - 24 - 5 * 4) / 6
        return Button { model.openType(o) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 4) {
                    ForEach(Array(o.swatches.enumerated()), id: \.offset) { _, rgb in
                        RoundedRectangle(cornerRadius: 5).fill(swatch(rgb))
                            .frame(width: sw, height: sw * 0.8)
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(o.short).font(.system(size: 14, weight: .medium))
                        Text("\(o.colourCount) colour\(o.colourCount == 1 ? "" : "s")")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if o.clonedCount > 0 { chip("\(o.clonedCount) cloned", .blue, 1) }
                }
            }
            .padding(12)
            .frame(width: width, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    private func chip(_ text: String, _ color: Color, _ scale: CGFloat) -> some View {
        Text(text).font(.system(size: 10 * scale, weight: .semibold))
            .padding(.horizontal, 7 * scale).padding(.vertical, 2.5 * scale)
            .background(Capsule().fill(color.opacity(0.92)))
            .foregroundStyle(.white)
    }

    // MARK: Drawer — My tags

    private var drawer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "tray.full").font(.system(size: 13)).foregroundStyle(.secondary)
                Text("My tags").font(.system(size: 15, weight: .semibold))
                Spacer()
                if !model.myTags.isEmpty {
                    Text("\(model.myTags.count)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(Color(nsColor: .separatorColor).opacity(0.5)))
                }
                Button { model.showDrawer = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            Divider()

            if let m = model.cardMatch, let uid = model.scan?.uid {
                HStack(spacing: 9) {
                    Image(systemName: "wave.3.right").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("On the reader now").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tint)
                        Text("\(uid) — \(m.name)\(m.isClone ? " (your clone)" : "")")
                            .font(.system(size: 12)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.1))
                Divider()
            }

            if model.myTags.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: "tray").font(.system(size: 28)).foregroundStyle(.tertiary)
                    Text("No tags cloned yet").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                    Text("Tags you write show up here so you\ncan see what's already been copied.")
                        .font(.system(size: 11)).foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 20)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(model.myTags.enumerated()), id: \.element.uid) { idx, e in
                            drawerRow(e)
                            if idx < model.myTags.count - 1 {
                                Divider().padding(.leading, 59)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: 330)
        .frame(maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .leading) { Divider() }
        .shadow(color: .black.opacity(0.16), radius: 14, x: -3, y: 0)
    }

    private func drawerRow(_ e: WrittenEntry) -> some View {
        HStack(spacing: 11) {
            RoundedRectangle(cornerRadius: 7).fill(swatch(model.rgbForUID(e.uid)))
                .frame(width: 34, height: 34)
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
            VStack(alignment: .leading, spacing: 2) {
                Text(e.filament).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text("\(e.uid) · \(shortDate(e.date))")
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button { model.unmark(e.uid) } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.borderless).foregroundStyle(.secondary).help("Mark as unused")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        HStack(spacing: 10) {
            // GitHub catalogue freshness + rescan
            HStack(spacing: 5) {
                Circle().fill(freshnessColor).frame(width: 7, height: 7)
                Text(model.freshness.shortLabel).font(.system(size: 11)).foregroundStyle(.secondary)
                Button { model.refreshCatalogue() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).controlSize(.small).help("Check GitHub for new tags")
            }
            .help(model.freshness.label)

            Divider().frame(height: 16)

            // Reader status
            Circle().fill(model.scan == nil ? Color.secondary : .green).frame(width: 7, height: 7)
            Image(systemName: "wave.3.right").foregroundStyle(.tint)
            if let s = model.scan {
                Text(s.uid).font(.system(size: 12, design: .monospaced))
                if s.kind == .plain {
                    Button { model.beginShare() } label: {
                        Label("Share tag", systemImage: "square.and.arrow.up")
                    }
                    .controlSize(.small).disabled(model.busy || model.capturing)
                    .help("Add this genuine Bambu tag to the share queue")
                } else {
                    kindBadge(s.kind)
                }
                if let m = model.cardMatch {
                    Text(m.isClone ? "\(m.name) (your clone)" : m.name)
                        .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                Text(model.pollingEnabled ? "Watching for a card…" : "No card")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if model.busy { ProgressView().controlSize(.small) }
            if !model.status.isEmpty {
                Text(model.status).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)

            if let tag = model.target, let g = model.selectedGroup {
                RoundedRectangle(cornerRadius: 4).fill(swatch(tag.rgb ?? g.rgb)).frame(width: 18, height: 18)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
                Text("\(g.type) · \(g.displayColor)").font(.system(size: 12)).lineLimit(1)
                tagMenu(g, current: tag)
            } else {
                Text("Pick a colour").font(.system(size: 12)).foregroundStyle(.secondary)
            }

            Button { model.printHolder() } label: { Label("Print holder", systemImage: "printer") }
                .disabled(model.target == nil)
            Button { model.writeAuto() } label: { Label("Write", systemImage: "square.and.arrow.down") }
                .buttonStyle(.borderedProminent).disabled(!model.canWrite)
            overflowMenu
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(.bar)
    }

    private func kindBadge(_ kind: MagicKind) -> some View {
        let tint: Color = {
            switch kind {
            case .fuid, .ufuid: return .green
            case .cuid, .unknown: return .orange
            case .gen1: return .red
            case .plain: return .secondary
            }
        }()
        return Text(kind.label).font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.15))).foregroundStyle(tint)
    }

    private func tagMenu(_ g: ColorGroup, current: Filament) -> some View {
        let used = g.tags.filter { model.writtenUIDs.contains($0.uid) }
        return Menu {
            Section("Write this tag") {
                ForEach(g.tags) { t in
                    Button { model.chosenTagID = t.id } label: {
                        if t.id == current.id { Label(tagLine(t), systemImage: "checkmark") } else { Text(tagLine(t)) }
                    }
                }
            }
            if !used.isEmpty {
                Section("Mark as unused") { ForEach(used) { t in Button(t.uid) { model.unmark(t.uid) } } }
            }
        } label: { Text(current.uid).font(.system(size: 12, design: .monospaced)) }
        .menuStyle(.borderlessButton).fixedSize()
    }

    private func tagLine(_ t: Filament) -> String {
        var s = "\(t.uid) · \(t.made ?? "no date")"
        if model.writtenUIDs.contains(t.uid) { s += " · used" }
        return s
    }

    private var overflowMenu: some View {
        Menu {
            Button(model.shareQueue.isEmpty ? "Share queue…" : "Share queue (\(model.shareQueue.count))…") {
                model.showDrawer = false; model.showShareDrawer = true
            }
            Button("Scan now") { model.scanCard() }
            Button("View log…") { model.showLog = true }
            Divider()
            Section("Manual write methods") {
                Button("Restore — Gen4 FUID / CUID") { model.write(.restore) }
                Button("Write + seal — Gen4 UFUID") { model.write(.ufuid) }
                Button("Gen1a cload (no seal)") { model.write(.cload) }
                Button("Restore with card's own keys") { model.write(.restoreKeyed) }
                Button("Fix block 0 only") { model.write(.block0Only) }
            }
        } label: { Image(systemName: "ellipsis.circle") }
        .menuStyle(.borderlessButton).fixedSize().disabled(model.busy)
    }

    // MARK: Toasts

    private var toastStack: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(model.toasts) { t in toastView(t) }
        }
        .frame(maxWidth: 420, alignment: .trailing)
    }

    private func toastView(_ t: Toast) -> some View {
        let (icon, color): (String, Color) = {
            switch t.kind {
            case .ok: return ("checkmark.circle.fill", .green)
            case .error: return ("exclamationmark.circle.fill", .red)
            case .info: return ("info.circle.fill", .accentColor)
            }
        }()
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).font(.system(size: 18))
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).font(.system(size: 13, weight: .semibold))
                if !t.message.isEmpty { Text(t.message).font(.system(size: 12)).foregroundStyle(.secondary) }
                if t.showLogLink { Button("View log") { model.showLog = true }.buttonStyle(.link).font(.system(size: 12)) }
            }
            Spacer(minLength: 4)
            Button { model.dismiss(t) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
        }
        .padding(12)
        .frame(width: 400, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
    }

    // MARK: helpers

    private func shortDate(_ iso: String) -> String {
        let f = ISO8601DateFormatter()
        guard let d = f.date(from: iso) else { return iso }
        let o = DateFormatter(); o.dateFormat = "d MMM HH:mm"
        return o.string(from: d)
    }

    private func swatch(_ hex: String?) -> Color {
        guard let hex, hex.count == 6, let v = UInt32(hex, radix: 16) else { return Color.gray.opacity(0.25) }
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
