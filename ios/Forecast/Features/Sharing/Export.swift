import SwiftUI
import Photos
import UIKit
import ForecastCore

/// A purpose-built image of the chart. It is laid out at its own size, so nothing on screen can crop it.
struct ExportView: View {
    static let width: CGFloat = 800
    let dataset: TrendsDataset
    let state: ChartState
    let notes: [Annotation]
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(ChartCard.subtitle(dataset)).font(.system(size: 15)).foregroundStyle(Theme.rgb(0x5C5C5C))
            TrendsChart(dataset: dataset, state: state, notes: notes, height: 420, maxTicks: 8)
            FlowLayout(spacing: 20, lineSpacing: 10) {
                let labels = dataset.labels
                ForEach(state.visible, id: \.self) { id in
                    HStack(spacing: 8) {
                        Circle().fill(Theme.seriesColor(state.style(id).color, dark: false)).frame(width: 12, height: 12)
                        Text(labels[id] ?? id).font(.system(size: 16)).foregroundStyle(Theme.rgb(0x0D0D0D))
                    }
                }
            }
            if dataset.scale.mode == .separate && state.visible.count > 1 {
                Text(dataset.scale.explanation).font(.system(size: 13)).foregroundStyle(Theme.rgb(0x5C5C5C))
            }
        }
        .padding(36).frame(width: Self.width).fixedSize(horizontal: false, vertical: true)
        .modifier(WholePoints()).background(Theme.exportBackground)
        .environment(\.colorScheme, .light).environment(\.dynamicTypeSize, .large)
    }
}

/// Rounds the height up, so the image never ends in a half-transparent row of pixels.
private struct WholePoints: ViewModifier {
    struct Rounded: Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let s = subviews.first?.sizeThatFits(proposal) ?? .zero
            return CGSize(width: s.width.rounded(.up), height: s.height.rounded(.up))
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: proposal)
        }
    }
    func body(content: Content) -> some View { Rounded { content } }
}

enum Exporter {
    @MainActor static func png(_ dataset: TrendsDataset, _ state: ChartState, _ notes: [Annotation]) -> Data? {
        let r = ImageRenderer(content: ExportView(dataset: dataset, state: state, notes: notes))
        r.scale = 3; r.isOpaque = true
        return r.uiImage?.pngData()
    }
    static func fileName(_ d: TrendsDataset, _ ext: String) -> String {
        let words = d.series.prefix(3).map(\.keyword).joined(separator: "-")
        let safe = words.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined().split(separator: "-").joined(separator: "-")
        return "forecast-\(safe.prefix(48)).\(ext)"
    }
    static func write(_ data: Data, name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    enum PhotosResult: Equatable { case saved, denied, failed(String) }
    /// Runs off the main actor because Photos calls back on its own queue.
    nonisolated static func saveToPhotos(_ png: Data) async -> PhotosResult {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return .denied }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: png, options: nil)
            }
            return .saved
        } catch { return .failed(error.localizedDescription) }
    }
}

struct ShareItem: Identifiable { let id = UUID(); let url: URL }

/// The system share sheet, reporting what really happened.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    let done: (Bool, Error?) -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let c = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        c.completionWithItemsHandler = { _, completed, _, error in done(completed, error) }
        return c
    }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

struct PNGSheet: View {
    let png: Data
    let name: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var item: ShareItem?
    @State private var busy = false
    @State private var status: (kind: Notice.Kind, text: String)?
    @State private var denied = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let image = UIImage(data: png) {
                        Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border) }
                            .accessibilityLabel("Chart image preview").accessibilityIdentifier("png-preview")
                    }
                    if let status { Notice(status.kind, status.text) }
                    Button { Task { await save() } } label: { if busy { ProgressView().tint(Theme.onInk) } else { Text("Save to Photos") } }.buttonStyle(.primaryCapsule).disabled(busy)
                    if denied, let url = URL(string: UIApplication.openSettingsURLString) { Button("Open Settings") { openURL(url) }.buttonStyle(.secondaryCapsule) }
                    Button("Share Image") {
                        do { item = ShareItem(url: try Exporter.write(png, name: name)) } catch { status = (.error, "The image couldn’t be prepared: \(error.localizedDescription)") }
                    }.buttonStyle(.secondaryCapsule)
                }.padding(20)
            }
            .background(Theme.canvas.ignoresSafeArea()).navigationTitle("PNG").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .sheet(item: $item) { i in
                ShareSheet(url: i.url) { completed, error in
                    if let error { status = (.error, "Sharing failed: \(error.localizedDescription)") } else if completed { status = (.info, "Image shared.") }
                    item = nil
                }.presentationDetents([.medium, .large])
            }
        }
    }
    private func save() async {
        busy = true; defer { busy = false }
        switch await Exporter.saveToPhotos(png) {
        case .saved: status = (.info, "Saved to Photos."); denied = false
        case .denied: status = (.error, "Not saved. Forecast isn’t allowed to add to Photos."); denied = true
        case .failed(let m): status = (.error, "Not saved. \(m)")
        }
    }
}

struct ChartToolbar: View {
    @Bindable var workspace: Workspace
    let dataset: TrendsDataset
    let openChat: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    @State private var image: Rendered?
    @State private var csv: ShareItem?
    @State private var linking = false
    struct Rendered: Identifiable { let id = UUID(); let data: Data }

    var body: some View {
        HStack(spacing: 0) {
            item { IconButton("chart.line.uptrend.xyaxis", "Trend", selected: workspace.chart.isTrendActive) { workspace.toggleTrend() } }
            item { IconButton(workspace.chart.anyVisible ? "eye.slash" : "eye", workspace.chart.anyVisible ? "Hide all" : "Show all") { workspace.chart.toggleAll() } }
            item { IconButton("bubble.left.and.text.bubble.right", "Chat", action: openChat) }
            item { IconButton("photo", "Export PNG", action: exportPNG) }
            item { IconButton("tablecells", "Export CSV", action: exportCSV) }
            item { IconButton("link", "Copy share link", busy: linking) { Task { await copyLink() } } }
            item { IconButton("arrow.up.right.square", "Open in Google Trends") { openURL(dataset.query.googleTrendsURL) } }
        }
        .sheet(item: $image) { PNGSheet(png: $0.data, name: Exporter.fileName(dataset, "png")) }
        .sheet(item: $csv) { i in
            ShareSheet(url: i.url) { completed, error in
                if let error { workspace.message = "The CSV wasn’t exported: \(error.localizedDescription)" } else if completed { workspace.message = "CSV exported with \(dataset.series.count) keyword\(dataset.series.count == 1 ? "" : "s")." }
                csv = nil
            }.presentationDetents([.medium, .large])
        }
    }
    private func item(@ViewBuilder _ v: () -> some View) -> some View { v().frame(maxWidth: .infinity) }

    private func exportPNG() {
        guard workspace.chart.anyVisible else { workspace.message = "Show at least one keyword to export an image."; return }
        if let d = Exporter.png(dataset, workspace.chart, workspace.visibleNotes) { image = Rendered(data: d) } else { workspace.message = "The image couldn’t be created. Try again." }
    }
    private func exportCSV() {
        do { csv = ShareItem(url: try Exporter.write(Data(CSVExporter.export(dataset).utf8), name: Exporter.fileName(dataset, "csv"))) } catch { workspace.message = "The CSV couldn’t be created: \(error.localizedDescription)" }
    }
    private func copyLink() async {
        struct Link: Decodable { let url: URL }
        linking = true; defer { linking = false }
        do {
            let link: Link = try await session.api.call("share_create", ["query": try jsonObject(dataset.query)])
            let board = UIPasteboard.general, before = board.changeCount
            board.string = link.url.absoluteString
            // The change count confirms the write without reading the clipboard, which would prompt the person.
            guard board.changeCount != before, board.hasStrings else { workspace.message = "The link was created but couldn’t be copied. Try again."; return }
            workspace.message = "Link copied."
        } catch { workspace.message = "No link was created. \(error.localizedDescription)" }
    }
}
