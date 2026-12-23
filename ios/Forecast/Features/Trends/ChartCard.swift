import SwiftUI
import ForecastCore

struct NoteDraft: Identifiable {
    let id = UUID()
    var noteID: UUID?
    let seriesID: String
    let time: Date
    let dateLabel: String
    let value: Double
    var text = ""
}

struct ChartCard: View {
    @Bindable var workspace: Workspace
    let dataset: TrendsDataset
    let openChat: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var scheme
    @State private var legendExpanded = false
    @State private var draft: NoteDraft?
    private let collapsedCount = 8

    private var labels: [String: String] { dataset.labels }

    var body: some View {
        Card(padding: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Trends").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if workspace.isPrevious { Text("Previous results").font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.warningFill, in: Capsule()) }
            }
            ChartToolbar(workspace: workspace, dataset: dataset, openChat: openChat).padding(.horizontal, -8)
            Text(Self.subtitle(dataset)).font(.footnote).foregroundStyle(Theme.inkSecondary)
            if workspace.chart.anyVisible {
                TrendsChart(dataset: dataset, state: workspace.chart, notes: workspace.visibleNotes, selectedTime: workspace.selectedTime,
                            selectedNote: workspace.selectedNote, height: type.isAccessibilitySize ? 340 : 280, maxTicks: type.isAccessibilitySize ? 2 : 4,
                            onSelect: { workspace.selectedTime = $0; workspace.selectedNote = nil }, onSelectNote: { workspace.selectedNote = $0 })
                    .accessibilityIdentifier("chart")
            } else {
                Text("All keywords are hidden. Tap one below to show it.").font(.subheadline).foregroundStyle(Theme.inkSecondary)
                    .frame(maxWidth: .infinity, minHeight: 280)
            }
            legend
            readout
            notes
            if dataset.scale.mode != .shared && dataset.series.count > 1 { footnote(dataset.scale.explanation) }
            if dataset.approximatedCount > 0 { footnote("Values reported as “<1” are drawn as 0.5.") }
        }
        .sheet(item: $draft) { NoteEditor(draft: $0, label: labels[$0.seriesID] ?? "", save: { workspace.saveNote(id: $0.noteID, seriesID: $0.seriesID, time: $0.time, text: $0.text) }) }
    }

    static func subtitle(_ d: TrendsDataset) -> String {
        if case .csv(let name) = d.source { return "Imported from \(name)" }
        return "\(TimeRangeOption.title(for: d.query.timeRange)) · \(Location.title(for: d.query.geo)) · \(d.query.searchType.title)"
    }
    private func footnote(_ s: String) -> some View { Text(s).font(.footnote).foregroundStyle(Theme.inkSecondary) }

    private var legend: some View {
        let shown = legendExpanded || dataset.series.count <= collapsedCount + 1 ? dataset.series : Array(dataset.series.prefix(collapsedCount))
        return FlowLayout(spacing: 8, lineSpacing: 4) {
            ForEach(shown) { s in legendItem(s.id) }
            if dataset.series.count > collapsedCount + 1 {
                Button(legendExpanded ? "Show fewer" : "\(dataset.series.count - collapsedCount) more") { withAnimation { legendExpanded.toggle() } }
                    .font(.subheadline.weight(.semibold)).buttonStyle(.plain).padding(.horizontal, 12).frame(minHeight: Theme.hit).contentShape(Rectangle())
            }
        }
    }
    private func legendItem(_ id: String) -> some View {
        let on = workspace.chart.isVisible(id), name = labels[id] ?? id
        return Button { workspace.chart.toggle(id) } label: {
            HStack(spacing: 8) {
                Circle().fill(Theme.seriesColor(workspace.chart.style(id).color, dark: scheme == .dark)).frame(width: 10, height: 10).opacity(on ? 1 : 0.5)
                Text(name).font(.subheadline).strikethrough(!on).foregroundStyle(on ? Theme.ink : Theme.inkSecondary).lineLimit(2)
            }
            .padding(.horizontal, 12).frame(minWidth: Theme.hit, minHeight: Theme.hit)
            .background { Capsule().fill(on ? Theme.field : .clear).padding(.vertical, 4) }
            .overlay { Capsule().strokeBorder(Theme.border).padding(.vertical, 4) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name).accessibilityValue(on ? "Shown" : "Hidden").accessibilityHint(on ? "Hides it from the chart" : "Shows it on the chart")
        .accessibilityIdentifier("legend-\(id)")
    }

    @ViewBuilder private var readout: some View {
        if let t = workspace.selectedTime, let s = dataset.samples.first(where: { $0.time == t }), workspace.chart.anyVisible {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 0) {
                    IconButton("chevron.left", "Previous date") { workspace.step(-1) }
                    Text(s.label).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).multilineTextAlignment(.center)
                    IconButton("chevron.right", "Next date") { workspace.step(1) }
                    IconButton("xmark", "Clear selected date") { workspace.selectedTime = nil }
                }
                ForEach(workspace.chart.visible, id: \.self) { id in readoutRow(id, s) }
                if s.isPartial { Text("This period isn’t complete yet.").font(.footnote).foregroundStyle(Theme.inkSecondary).padding(.horizontal, 12).padding(.bottom, 8) }
            }
            .padding(.vertical, 2)
            .background(Theme.field, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else if workspace.chart.anyVisible {
            Button { workspace.step(-1) } label: {
                Label("Drag across the chart to see values", systemImage: "hand.draw").font(.footnote).foregroundStyle(Theme.inkSecondary)
                    .frame(minHeight: Theme.hit).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Show latest values")
        }
    }
    private func readoutRow(_ id: String, _ s: Sample) -> some View {
        HStack(spacing: 8) {
            Circle().fill(Theme.seriesColor(workspace.chart.style(id).color, dark: scheme == .dark)).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(labels[id] ?? id).font(.subheadline).lineLimit(2)
            Spacer(minLength: 8)
            Text(s.values[id].map { Self.number($0) } ?? "No data").font(.subheadline.weight(.semibold).monospacedDigit())
            if let v = s.values[id] {
                IconButton("text.bubble", "Add note to \(labels[id] ?? id)") { draft = NoteDraft(seriesID: id, time: s.time, dateLabel: s.label, value: v) }
            }
        }
        .padding(.leading, 12).frame(minHeight: Theme.hit)
    }
    static func number(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1))) }

    @ViewBuilder private var notes: some View {
        ForEach(workspace.visibleNotes.sorted { $0.time < $1.time }) { n in
            let chosen = n.id == workspace.selectedNote
            HStack(alignment: .top, spacing: 0) {
                Button { workspace.selectedNote = chosen ? nil : n.id } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Circle().fill(Theme.seriesColor(workspace.chart.style(n.seriesID).color, dark: scheme == .dark)).frame(width: 8, height: 8)
                            Text("\(labels[n.seriesID] ?? n.seriesID) · \(Self.number(n.value))").font(.caption.weight(.semibold))
                        }
                        Text(n.dateLabel).font(.caption).foregroundStyle(Theme.inkSecondary)
                        Text(n.text).font(.subheadline).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, minHeight: Theme.hit, alignment: .leading).padding(.leading, 12).padding(.vertical, 10).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
                IconButton("pencil", "Edit note") { draft = NoteDraft(noteID: n.id, seriesID: n.seriesID, time: n.time, dateLabel: n.dateLabel, value: n.value, text: n.text) }
                IconButton("trash", "Delete note") { workspace.deleteNote(n.id) }
            }
            .background(Theme.field, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(chosen ? Theme.ink : Theme.border, lineWidth: chosen ? 2 : 1) }
        }
    }
}

struct NoteEditor: View {
    @State var draft: NoteDraft
    let label: String
    let save: (NoteDraft) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(label) · \(ChartCard.number(draft.value))").font(.headline)
                    Text(draft.dateLabel).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                    TextField("What happened here?", text: $draft.text, axis: .vertical).lineLimit(3...8).padding(.vertical, 12).fieldStyle().focused($focused)
                }.padding(20)
            }
            .background(Theme.canvas.ignoresSafeArea())
            .navigationTitle(draft.noteID == nil ? "Add Note" : "Edit Note").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(draft); dismiss() }.disabled(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ChartTypesCard: View {
    @Bindable var workspace: Workspace
    let dataset: TrendsDataset
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Card {
            HStack {
                Text("Chart Types").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Reset") { workspace.chart.resetStyles() }.font(.subheadline.weight(.medium)).buttonStyle(.plain)
                    .frame(minWidth: Theme.hit, minHeight: Theme.hit).contentShape(Rectangle()).accessibilityLabel("Reset chart types and colors")
            }
            if workspace.chart.isTrendActive {
                Text("Trend is on, so leaders use its colors. Yours come back when you turn it off.").font(.footnote).foregroundStyle(Theme.inkSecondary)
            }
            let labels = dataset.labels
            ForEach(dataset.series) { s in row(s.id, labels[s.id] ?? s.keyword) }
            if dataset.series.contains(where: { workspace.chart.styles[$0.id]?.kind == .bar }) {
                LabeledField(title: "Bar width") {
                    Slider(value: $workspace.chart.barWidth, in: 0.2...1).frame(minHeight: Theme.hit).accessibilityLabel("Bar width")
                        .accessibilityValue(workspace.chart.barWidth.formatted(.percent.precision(.fractionLength(0))))
                }
            }
        }
    }

    private func row(_ id: String, _ name: String) -> some View {
        HStack(spacing: 4) {
            Text(name).font(.body).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            kindButton(id, name, .line, "chart.xyaxis.line", "Line")
            kindButton(id, name, .bar, "chart.bar.fill", "Bar")
            ColorPicker("Color for \(name)", selection: color(id), supportsOpacity: false).labelsHidden()
                .frame(width: Theme.hit, height: Theme.hit).contentShape(Rectangle())
        }
    }
    private func kindButton(_ id: String, _ name: String, _ kind: ChartKind, _ icon: String, _ title: String) -> some View {
        IconButton(icon, "\(title) for \(name)", selected: workspace.chart.styles[id]?.kind == kind) { workspace.chart.styles[id]?.kind = kind }
    }
    private func color(_ id: String) -> Binding<Color> {
        Binding(get: { Theme.seriesColor(workspace.chart.styles[id]?.color ?? "gray", dark: scheme == .dark) },
                set: { workspace.chart.styles[id]?.color = Theme.hex($0) })
    }
}
