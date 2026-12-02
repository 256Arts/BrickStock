import BrickStoreKit
import SwiftUI

/// Picks a catalog color: the colors the item is known in first, then (on request) all others.
/// Filter by typing; `choose` is the primary action (double-click/Return, or a tap on iOS).
struct ColorChooser: View {
    let database: BrickLink.Database
    /// Without an item (or for mixed lots) every color is listed.
    let item: BrickLink.Item?
    @Binding var selection: BrickLink.Color?
    var choose: (BrickLink.Color) -> Void = { _ in }

    @AppStorage("colorOrder") private var order = BrickLink.ColorOrder.hue
    @State private var showsAllColors = false
    @State private var filter = ""
    @FocusState private var isFilterFocused: Bool

    var body: some View {
        let known = knownColors
        let others = showsAllColors || known.isEmpty ? otherColors(excluding: known) : []
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Filter Colors", text: $filter, prompt: Text("Filter Colors"))
                    .textFieldStyle(.roundedBorder)
                    .focused($isFilterFocused)
                    .onSubmit { if let color = selection ?? (known + others).first { choose(color) } }
                    .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                        move(by: press.key == .upArrow ? -1 : 1, in: known + others)
                        return .handled
                    }
                Menu("Sort and Filter", systemImage: "line.3.horizontal.decrease") {
                    Picker("Sort By", selection: $order) {
                        Text("Hue").tag(BrickLink.ColorOrder.hue)
                        Text("Name").tag(BrickLink.ColorOrder.name)
                        Text("Popularity").tag(BrickLink.ColorOrder.popularity)
                    }
                    if !known.isEmpty {
                        Toggle("Show All Colors", isOn: $showsAllColors)
                    }
                }
                .labelStyle(.iconOnly)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .padding(10)
            Divider()
            ScrollViewReader { proxy in
                List(selection: $selection) {
                    if !known.isEmpty {
                        Section("Known Colors") {
                            ForEach(known) { ColorRow(color: $0).tag(Optional($0)).id($0) }
                        }
                    }
                    if !others.isEmpty {
                        Section(known.isEmpty ? "Colors" : "Other Colors") {
                            ForEach(others) { ColorRow(color: $0).tag(Optional($0)).id($0) }
                        }
                    } else if !known.isEmpty, filter.isEmpty {
                        Button("Show All Colors") { showsAllColors = true }
                            .buttonStyle(.borderless)
                            .selectionDisabled()
                    }
                }
                .contextMenu(forSelectionType: BrickLink.Color.self) { _ in
                } primaryAction: { colors in
                    guard let color = colors.first else { return }
                    selection = color
                    choose(color)
                }
                .overlay {
                    if known.isEmpty, others.isEmpty {
                        ContentUnavailableView.search(text: filter)
                    }
                }
                .onAppear { if let selection { proxy.scrollTo(selection, anchor: .center) } }
                .onChange(of: selection) { if let selection { proxy.scrollTo(selection) } }
            }
        }
        .onAppear {
            // A color the item isn't known in is still shown.
            if let selection, !known.contains(selection) { showsAllColors = true }
        }
    }

    private var knownColors: [BrickLink.Color] {
        guard let item, item.itemType?.hasColors == true else { return [] }
        return item.knownColors.filter(matches).sorted(by: order)
    }

    private func otherColors(excluding known: [BrickLink.Color]) -> [BrickLink.Color] {
        let knownIDs = Set(known.map(\.id))
        return database.colors.filter { !knownIDs.contains($0.id) && matches($0) }.sorted(by: order)
    }

    private func matches(_ color: BrickLink.Color) -> Bool {
        filter.isEmpty || color.name.localizedStandardContains(filter)
    }

    private func move(by offset: Int, in colors: [BrickLink.Color]) {
        guard !colors.isEmpty else { return }
        let current = selection.flatMap { colors.firstIndex(of: $0) }
        selection = colors[current.map { min(max($0 + offset, 0), colors.count - 1) } ?? 0]
    }
}

struct ColorRow: View {
    let color: BrickLink.Color

    var body: some View {
        HStack(spacing: 8) {
            ColorSwatch(color: color, size: 16)
            Text(color.name)
            Spacer(minLength: 0)
            if let year = color.yearReleased {
                let last = color.yearLastProduced ?? year
                Text(verbatim: year == last ? String(year) : "\(year)–\(last)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}

/// A color chip (transparent colors translucent, "(Not Applicable)" empty).
struct ColorSwatch: View {
    let color: BrickLink.Color?
    var size: CGFloat = 12

    var body: some View {
        RoundedRectangle(cornerRadius: size / 4)
            .fill(fill)
            .strokeBorder(.secondary.opacity(0.5), lineWidth: 0.5)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private var fill: Color {
        guard let rgb = color?.rgb, color?.id != 0 else { return .clear }
        let opacity = color?.type.contains(.transparent) == true ? 0.6 : 1
        return Color(red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255, opacity: opacity)
    }
}
