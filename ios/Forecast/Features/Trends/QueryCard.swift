import SwiftUI
import UniformTypeIdentifiers
import ForecastCore

struct QueryCard: View {
    @Bindable var workspace: Workspace
    let fetch: () -> Void
    let pickFile: () -> Void
    let openLink: (ShareReference) -> Void
    @State private var text = ""
    @State private var anchorShown = false
    @FocusState private var typing: Bool

    var body: some View {
        Card {
            HStack {
                Text("Keywords").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { withAnimation(.easeOut(duration: 0.2)) { anchorShown.toggle() } } label: {
                    Label(anchorTitle, systemImage: "scope").font(.subheadline.weight(.medium)).lineLimit(1)
                        .frame(minHeight: Theme.hit).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Theme.purple)
                .accessibilityValue(anchorShown ? "Expanded" : "Collapsed").accessibilityIdentifier("anchor")
            }
            if anchorShown { anchorField }
            HStack(spacing: 0) {
                TextField("Paste or type keywords...", text: $text)
                    .focused($typing).submitLabel(.done).onSubmit(add).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .frame(minHeight: 48).accessibilityLabel("Keywords").accessibilityIdentifier("keywords")
                Button(action: add) {
                    Image(systemName: "plus").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.onInk)
                        .frame(width: 36, height: 36).background(Theme.ink, in: Circle()).frame(width: 48, height: 48).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Add keywords")
            }
            .padding(.leading, 14)
            .background(Theme.field, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.border) }

            if !workspace.query.keywords.isEmpty {
                FlowLayout(spacing: 8, lineSpacing: 4) { ForEach(workspace.query.keywords, id: \.self) { chip($0) } }
            }
            FlowLayout(spacing: 8, lineSpacing: 4) {
                menu("Time range", "calendar", TimeRangeOption.title(for: workspace.query.timeRange), $workspace.query.timeRange) {
                    ForEach(TimeRangeOption.all) { Text($0.title).tag($0.value) }
                    if !TimeRangeOption.all.contains(where: { $0.value == workspace.query.timeRange }) { Text(TimeRangeOption.title(for: workspace.query.timeRange)).tag(workspace.query.timeRange) }
                }
                menu("Location", "globe", Location.title(for: workspace.query.geo), $workspace.query.geo) {
                    ForEach(Location.all) { Text($0.title).tag($0.code) }
                    if !Location.all.contains(where: { $0.code == workspace.query.geo }) { Text(workspace.query.geo).tag(workspace.query.geo) }
                }
                menu("Search type", "magnifyingglass", workspace.query.searchType.title, $workspace.query.searchType) {
                    ForEach(SearchType.allCases) { Text($0.title).tag($0) }
                }
                if workspace.query.category != 0 {
                    Button { workspace.query.category = 0 } label: { pill("tag", "Category \(workspace.query.category)", "xmark") }
                        .buttonStyle(.plain).accessibilityLabel("Category \(workspace.query.category)").accessibilityHint("Clears the category")
                }
            }
            Toggle("Top & Rising", isOn: $workspace.includeRelated).tint(Theme.green).frame(minHeight: Theme.hit)
            actions
        }
    }

    @ViewBuilder private var actions: some View {
        if workspace.isLoading {
            HStack(spacing: 12) {
                ProgressView()
                Text("Fetching \(workspace.query.allKeywords.count) keyword\(workspace.query.allKeywords.count == 1 ? "" : "s")…").font(.subheadline)
                Spacer()
                Button("Cancel") { workspace.cancel() }.font(.subheadline.weight(.semibold)).buttonStyle(.plain).frame(minWidth: 60, minHeight: Theme.hit).contentShape(Rectangle())
            }
            .frame(minHeight: 48)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { fetchButton; importButton }
                VStack(spacing: 10) { fetchButton; importButton }
            }
        }
    }
    private var fetchButton: some View {
        Button("Fetch Trends") {
            if !text.isEmpty { add(); guard text.isEmpty else { return } }
            typing = false; fetch()
        }
        .buttonStyle(.primaryCapsule).disabled(workspace.query.keywords.isEmpty && text.trimmingCharacters(in: .whitespaces).isEmpty)
    }
    private var importButton: some View { Button("Import CSV") { typing = false; pickFile() }.buttonStyle(.secondaryCapsule) }

    private var anchorTitle: String {
        guard let a = workspace.query.anchorKeyword, !anchorShown else { return "Anchor" }
        return "Anchor: \(a)"
    }
    private var anchorField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                TextField("Optional comparison keyword", text: Binding(get: { workspace.query.anchorKeyword ?? "" }, set: { v in
                    let clean = String(v.replacingOccurrences(of: ",", with: " ").prefix(TrendsQuery.maxKeywordLength))
                    workspace.query.anchorKeyword = clean.trimmingCharacters(in: .whitespaces).isEmpty ? nil : clean
                })).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.done).frame(minHeight: 48).accessibilityLabel("Anchor keyword")
                if workspace.query.anchorKeyword != nil { IconButton("xmark.circle", "Clear anchor") { workspace.query.anchorKeyword = nil } }
            }
            .padding(.leading, 14).background(Theme.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border) }
            Text("Used to put more than five keywords on one scale. It’s also charted.").font(.footnote).foregroundStyle(Theme.inkSecondary)
        }
    }

    private func add() {
        if let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), let ref = ShareLinkParser.parse(url) { text = ""; openLink(ref); return }
        text = workspace.add(text) ?? ""
    }
    private func chip(_ word: String) -> some View {
        HStack(spacing: 0) {
            Text(word).font(.subheadline).lineLimit(3).padding(.leading, 14).padding(.vertical, 6)
            IconButton("xmark", "Remove \(word)") { workspace.remove(word) }
        }
        .background { Capsule().fill(Theme.field).padding(.vertical, 3) }
        .overlay { Capsule().strokeBorder(Theme.border).padding(.vertical, 3) }
    }
    private func pill(_ icon: String, _ title: String, _ trailing: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.footnote).foregroundStyle(Theme.inkSecondary)
            Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
            Image(systemName: trailing).font(.caption2.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
        }
        .foregroundStyle(Theme.ink).padding(.horizontal, 12).frame(minHeight: Theme.hit)
        .background(Theme.card, in: Capsule()).overlay { Capsule().strokeBorder(Theme.border) }.contentShape(Capsule())
    }
    private func menu<V: Hashable, Options: View>(_ name: String, _ icon: String, _ title: String, _ value: Binding<V>, @ViewBuilder _ options: () -> Options) -> some View {
        Menu { Picker(name, selection: value, content: options) } label: { pill(icon, title, "chevron.down") }
            .accessibilityLabel(name).accessibilityValue(title).accessibilityIdentifier(name)
    }
}

struct RelatedCard: View {
    @Bindable var workspace: Workspace
    let dataset: TrendsDataset
    @State private var chosen: String?
    @State private var rising = true

    var body: some View {
        let keys = dataset.series.map(\.id).filter { workspace.related[$0] != nil }
        if !keys.isEmpty || workspace.relatedProblem != nil {
            Card {
                Text("Top & Rising").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if let p = workspace.relatedProblem { Notice(.info, p) }
                if let id = chosen.flatMap({ keys.contains($0) ? $0 : nil }) ?? keys.first, let r = workspace.related[id] {
                    if keys.count > 1 {
                        Menu { Picker("Keyword", selection: Binding(get: { id }, set: { chosen = $0 })) { ForEach(keys, id: \.self) { Text(dataset.labels[$0] ?? $0).tag($0) } } } label: {
                            HStack { Text(dataset.labels[id] ?? id).lineLimit(1); Spacer(); Image(systemName: "chevron.down").font(.caption) }.foregroundStyle(Theme.ink).fieldStyle()
                        }.accessibilityLabel("Keyword").accessibilityValue(dataset.labels[id] ?? id)
                    }
                    Picker("List", selection: $rising) { Text("Rising").tag(true); Text("Top").tag(false) }.pickerStyle(.segmented)
                    let list = rising ? r.rising : r.top
                    if list.isEmpty { Text("Google Trends has no \(rising ? "rising" : "top") searches for this keyword.").font(.subheadline).foregroundStyle(Theme.inkSecondary) }
                    ForEach(Array(list.prefix(10).enumerated()), id: \.offset) { _, q in
                        HStack(spacing: 8) {
                            Text(q.query).font(.body).frame(maxWidth: .infinity, alignment: .leading)
                            Text(rising ? q.risingText : q.value).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(rising ? Theme.green : Theme.ink)
                            IconButton("plus", "Add \(q.query) to keywords") { _ = workspace.add(q.query.replacingOccurrences(of: ",", with: " ")) }
                        }
                        .frame(minHeight: Theme.hit)
                    }
                }
            }
        }
    }
}
