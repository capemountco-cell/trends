import SwiftUI
import Observation
import ForecastCore

struct ChatMessage: Identifiable, Equatable { let id = UUID(); let fromUser: Bool; let text: String }

/// A conversation about one dataset. Every turn carries that dataset's computed statistics.
@MainActor @Observable final class ChatModel {
    private(set) var messages: [ChatMessage] = []
    private(set) var busy = false
    private(set) var problem: String?
    @ObservationIgnored private let session: Session
    @ObservationIgnored private var dataset: TrendsDataset?
    @ObservationIgnored private var task: Task<Void, Never>?
    init(session: Session) { self.session = session }

    /// Called only by a tap on Chat. The first tap for a dataset asks for its analysis.
    func opened(with d: TrendsDataset) {
        if dataset?.id != d.id { task?.cancel(); messages = []; problem = nil; busy = false; dataset = d }
        if messages.isEmpty && !busy { request() }
    }
    func send(_ text: String) {
        guard !busy else { return }
        messages.append(ChatMessage(fromUser: true, text: text)); request()
    }
    func retry() { if !busy { request() } }

    private func request() {
        guard let dataset else { return }
        busy = true; problem = nil
        let id = dataset.id, history = messages.map { ["role": $0.fromUser ? "user" : "assistant", "content": $0.text] }
        task = Task { [weak self] in
            guard let self else { return }
            struct R: Decodable { let text: String }
            do {
                let analysis = try jsonObject(Analysis(dataset))
                let r: R = try await self.session.api.call("insights", ["analysis": analysis, "messages": history], timeout: 75)
                guard self.dataset?.id == id else { return }
                self.messages.append(ChatMessage(fromUser: false, text: r.text))
            } catch {
                guard self.dataset?.id == id else { return }
                self.problem = error is CancellationError ? nil : error.localizedDescription
            }
            self.busy = false
        }
    }
}

struct ChatSheet: View {
    let model: ChatModel
    let dataset: TrendsDataset
    @Environment(\.dismiss) private var dismiss
    @State private var detent = PresentationDetent.large
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading) {
                    Text("Chat").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text("About this chart’s \(dataset.series.count) keyword\(dataset.series.count == 1 ? "" : "s")").font(.footnote).foregroundStyle(Theme.inkSecondary)
                }
                Spacer()
                IconButton(detent == .large ? "chevron.down" : "chevron.up", detent == .large ? "Collapse chat" : "Expand chat") { detent = detent == .large ? .medium : .large }
                IconButton("xmark", "Close chat") { dismiss() }
            }.padding(.leading, 20).padding(.trailing, 8).padding(.top, 14).padding(.bottom, 6)
            Divider()
            Conversation(messages: model.messages, busy: model.busy, problem: model.problem, prompt: "Ask about this data", retry: model.retry, send: model.send)
        }
        .foregroundStyle(Theme.ink).background(Theme.canvas.ignoresSafeArea())
        .presentationDetents([.medium, .large], selection: $detent).presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium)).presentationCornerRadius(28)
    }
}

/// Message history with an input bar that stays above the keyboard.
struct Conversation: View {
    let messages: [ChatMessage]
    let busy: Bool
    let problem: String?
    let prompt: String
    let retry: () -> Void
    let send: (String) -> Void
    @State private var text = ""
    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(messages) { m in
                        if m.fromUser {
                            Text(m.text).padding(.horizontal, 16).padding(.vertical, 10).foregroundStyle(Theme.onInk).background(Theme.ink, in: RoundedRectangle(cornerRadius: 18))
                                .frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 40)
                        } else { SectionedText(text: m.text) }
                    }
                    if busy { HStack(spacing: 10) { ProgressView(); Text("Analyzing…").foregroundStyle(Theme.inkSecondary) } }
                    if let problem { Notice(.error, problem); Button("Try Again", action: retry).buttonStyle(.secondaryCapsule) }
                    Color.clear.frame(height: 1).id("end")
                }.padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.count) { withAnimation { reader.scrollTo(messages.last?.fromUser == false ? AnyHashable(messages.last!.id) : AnyHashable("end"), anchor: .top) } }
        }
        .safeAreaInset(edge: .bottom) {
            HStack(alignment: .bottom, spacing: 0) {
                TextField(prompt, text: $text, axis: .vertical).lineLimit(1...4).padding(.vertical, 13).accessibilityLabel(prompt)
                Button(action: submit) {
                    Image(systemName: "arrow.up").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.onInk).frame(width: 36, height: 36).background(Theme.ink, in: Circle())
                        .frame(width: 48, height: 48).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(busy || clean.isEmpty).opacity(busy || clean.isEmpty ? 0.45 : 1).accessibilityLabel("Send")
            }
            .padding(.leading, 16).background(Theme.field, in: RoundedRectangle(cornerRadius: 24)).overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(Theme.border) }
            .padding(.horizontal, 16).padding(.vertical, 8).background(Theme.canvas.ignoresSafeArea())
        }
    }
    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func submit() { guard !busy, !clean.isEmpty else { return }; send(clean); text = "" }
}
