import SwiftUI
import Charts
import Observation
import ForecastCore

struct UsageAnalytics: Decodable, Equatable {
    struct Period: Decodable, Equatable, Identifiable { let name: String; let searches, keywords: Int; var id: String { name } }
    struct Top: Decodable, Equatable, Identifiable { let keyword: String; let searches: Int; var id: String { keyword } }
    let timeZone: String
    let periods: [Period]
    let topKeywords: [Top]
}
struct APIKeyInfo: Decodable, Equatable, Identifiable {
    let id, name, lastFour: String
    let priority, used, resetDay: Int
    let isDefault, exhausted: Bool
    let lastError, serverSecret: String?
    enum CodingKeys: String, CodingKey { case id, name, priority, used, exhausted, lastFour = "last_four", resetDay = "reset_day", isDefault = "is_default", lastError = "last_error", serverSecret = "server_secret" }
    var masked: String { serverSecret.map { "Server secret \($0)" } ?? "••••••••\(lastFour)" }
}
struct KeyList: Decodable, Equatable { let threshold: Int; let selectedId: String?; let keys: [APIKeyInfo]; let serverSecrets: [String] }
struct AdminSettings: Decodable, Equatable { let paywallEnabled, overrideEnabled: Bool; let shareBaseURL: String? }

@MainActor @Observable final class AdminModel {
    private(set) var usage: UsageAnalytics?
    private(set) var keys: KeyList?
    private(set) var settings: AdminSettings?
    private(set) var working = false
    var problem: String?
    var info: String?
    private(set) var chat: [ChatMessage] = []
    private(set) var chatBusy = false
    private(set) var chatProblem: String?
    @ObservationIgnored private let api: API
    init(api: API) { self.api = api }

    func load() async {
        await run { self.usage = try await self.fetchUsage() }
        await run { self.keys = try await self.api.call("keys_list") }
        await run { self.settings = try await self.api.call("settings_get") }
    }
    private func fetchUsage() async throws -> UsageAnalytics {
        struct R: Decodable { let analytics: UsageAnalytics }
        return (try await api.call("analytics", ["timeZone": TimeZone.current.identifier], as: R.self)).analytics
    }
    @discardableResult private func run(_ work: () async throws -> Void) async -> Bool {
        working = true; defer { working = false }
        do { try await work(); return true } catch { problem = error.localizedDescription; return false }
    }
    /// Every key change answers with the refreshed list, so the selection shown is always the server's.
    @discardableResult func key(_ action: String, _ body: [String: Any]) async -> Bool {
        problem = nil; info = nil
        return await run { self.keys = try await self.api.call(action, body) }
    }
    func set(_ body: [String: Any]) async { problem = nil; await run { self.settings = try await self.api.call("settings_set", body) } }
    func reveal(_ id: String) async -> String? {
        struct R: Decodable { let secret: String }
        var out: String?
        await run { out = (try await self.api.call("key_reveal", ["id": id], as: R.self)).secret }
        return out
    }
    func balance(_ k: APIKeyInfo) async {
        struct R: Decodable { let left: Int; let monthly: Int?; let usedThisMonth: Int? }
        problem = nil; info = nil
        await run { let r: R = try await self.api.call("key_balance", ["id": k.id]); self.info = "SerpApi reports \(r.left) searches left on “\(k.name)”." }
    }
    func ask(_ text: String?) {
        if let text { chat.append(ChatMessage(fromUser: true, text: text)) }
        guard !chatBusy, !chat.isEmpty else { return }
        chatBusy = true; chatProblem = nil
        Task {
            struct R: Decodable { let text: String }
            defer { chatBusy = false }
            do {
                let r: R = try await api.call("analytics_chat", ["timeZone": TimeZone.current.identifier, "messages": chat.map { ["role": $0.fromUser ? "user" : "assistant", "content": $0.text] }], timeout: 75)
                chat.append(ChatMessage(fromUser: false, text: r.text))
            } catch { chatProblem = error.localizedDescription }
        }
    }
}

struct AdminPanel: View {
    enum Tab: String, CaseIterable, Identifiable { case usage = "Usage", keys = "API Keys", settings = "Settings"; var id: String { rawValue } }
    @State private var model: AdminModel
    @State private var tab = Tab.usage
    init(session: Session) { _model = State(initialValue: AdminModel(api: session.api)) }
    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let p = model.problem { Notice(.error, p) { model.problem = nil } }
                    if let i = model.info { Notice(.info, i) { model.info = nil } }
                    switch tab {
                    case .usage: UsageSection(model: model)
                    case .keys: KeysSection(model: model)
                    case .settings: SettingsSection(model: model)
                    }
                }.padding(.horizontal, 16).padding(.bottom, 32)
            }
            .refreshable { await model.load() }.scrollDismissesKeyboard(.interactively)
        }
        .task { await model.load() }
    }
}

private struct UsageSection: View {
    let model: AdminModel
    @State private var chatting = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if let u = model.usage {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                ForEach(u.periods) { p in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                        Text(p.searches.formatted()).font(.title.weight(.semibold))
                        Text("\(p.keywords.formatted()) keywords").font(.footnote).foregroundStyle(Theme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14).background(Theme.card, in: RoundedRectangle(cornerRadius: 18)).overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border) }
                    .accessibilityElement(children: .combine)
                }
            }
            Card {
                Text("Searches").font(.headline)
                Chart(u.periods) { p in
                    BarMark(x: .value("Searches", p.searches), y: .value("Period", p.name), height: .fixed(16)).foregroundStyle(Theme.seriesColor("green", dark: scheme == .dark)).cornerRadius(4)
                        .annotation(position: .trailing) { Text(p.searches.formatted()).font(.caption).foregroundStyle(Theme.ink) }
                }
                .chartXAxis(.hidden).frame(height: 200)
                .chartYAxis { AxisMarks { v in AxisValueLabel { if let s = v.as(String.self) { Text(s).font(.caption).foregroundStyle(Theme.inkSecondary) } } } }
                Text("A search is one chart that loaded, including repeats served from the cache. Weeks start on Monday. Times are \(u.timeZone).").font(.footnote).foregroundStyle(Theme.inkSecondary)
            }
            if !u.topKeywords.isEmpty {
                Card {
                    Text("Most Searched").font(.headline)
                    ForEach(u.topKeywords) { t in HStack { Text(t.keyword); Spacer(); Text(t.searches.formatted()).monospacedDigit() }.font(.subheadline) }
                }
            }
            Button("Ask About Usage") { chatting = true }.buttonStyle(.secondaryCapsule)
                .sheet(isPresented: $chatting) {
                    NavigationStack {
                        Conversation(messages: model.chat, busy: model.chatBusy, problem: model.chatProblem, prompt: "Ask about these statistics", retry: { model.ask(nil) }, send: { model.ask($0) })
                            .background(Theme.canvas.ignoresSafeArea()).navigationTitle("Analytics Chat").navigationBarTitleDisplayMode(.inline)
                            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { chatting = false } } }
                    }.presentationDetents([.medium, .large])
                }
        } else if model.working { ProgressView().frame(maxWidth: .infinity).padding(40) }
    }
}

private struct KeysSection: View {
    let model: AdminModel
    @State private var editing: Form?
    @State private var deleting: APIKeyInfo?
    @State private var resetting: APIKeyInfo?
    @State private var revealed: (id: String, secret: String)?
    enum Form: Identifiable { case new, edit(APIKeyInfo); var id: String { if case .edit(let k) = self { k.id } else { "new" } } }

    var body: some View {
        if let list = model.keys {
            Card {
                Text("Currently selected for requests").font(.subheadline).foregroundStyle(Theme.inkSecondary)
                if let k = list.keys.first(where: { $0.id == list.selectedId }) {
                    HStack(alignment: .firstTextBaseline) { Text(k.name).font(.title3.weight(.semibold)); Spacer(); Text("\(k.used)/\(list.threshold)").font(.title3.weight(.semibold).monospacedDigit()) }
                    ProgressView(value: Double(min(k.used, list.threshold)), total: Double(max(list.threshold, 1))).tint(Theme.green).accessibilityHidden(true)
                } else { Text(list.keys.isEmpty ? "No keys yet" : "No key is under the limit").font(.title3.weight(.semibold)) }
                if list.keys.count > 1 {
                    let left = list.keys.filter { !$0.exhausted && $0.used < list.threshold }.count
                    Text("\(left) of \(list.keys.count) keys still have searches. When one runs out, the next takes over.").font(.subheadline)
                }
                Text("Counts are Forecast’s own estimate, not SerpApi’s balance.").font(.footnote).foregroundStyle(Theme.inkSecondary)
            }
            Button("Add API Key") { editing = .new }.buttonStyle(.primaryCapsule)
            ForEach(list.keys) { k in row(k, list) }
                .sheet(item: $editing) { KeyForm(model: model, existing: { if case .edit(let k) = $0 { k } else { nil } }($0), serverSecrets: list.serverSecrets) }
                .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { k in
                    Button("Delete Key", role: .destructive) { Task { await model.key("key_delete", ["id": k.id]) } }
                } message: { _ in Text("Requests move to the next key.") }
                .confirmationDialog("Reset usage for “\(resetting?.name ?? "")”?", isPresented: Binding(get: { resetting != nil }, set: { if !$0 { resetting = nil } }), titleVisibility: .visible, presenting: resetting) { k in
                    Button("Reset Usage") { Task { if await model.key("key_reset", ["id": k.id]) { model.info = "Forecast’s counter for “\(k.name)” is back to 0. SerpApi’s own limit hasn’t changed." } } }
                } message: { _ in Text("This resets Forecast’s counter only. It doesn’t add SerpApi searches.") }
        } else if model.working { ProgressView().frame(maxWidth: .infinity).padding(40) }
    }

    private func row(_ k: APIKeyInfo, _ list: KeyList) -> some View {
        Card {
            HStack(alignment: .firstTextBaseline) {
                Text(k.name).font(.headline)
                if k.isDefault { Text("Default").font(.caption.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 3).background(Theme.field, in: Capsule()) }
                Spacer()
                Text("\(k.used)/\(list.threshold)").font(.subheadline.weight(.semibold).monospacedDigit())
            }
            Text(revealed?.id == k.id ? revealed!.secret : k.masked).font(.system(.footnote, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Text("Priority \(k.priority) · resets on day \(k.resetDay) of each month (UTC)").font(.footnote).foregroundStyle(Theme.inkSecondary)
            if k.exhausted { Notice(.warning, "SerpApi says this key is out of searches. It’s skipped until it resets.") } else if let e = k.lastError { Notice(.warning, "Last problem: \(e)") }
            FlowLayout(spacing: 4, lineSpacing: 0) {
                if !k.isDefault { action("Make Default") { Task { await model.key("key_default", ["id": k.id]) } } }
                action("Edit") { editing = .edit(k) }
                if k.serverSecret == nil {
                    action(revealed?.id == k.id ? "Hide" : "Reveal") { if revealed?.id == k.id { revealed = nil } else { Task { if let s = await model.reveal(k.id) { revealed = (k.id, s) } } } }
                    action("Copy") { Task { if let s = await model.reveal(k.id) {
                        // Stays off other devices and leaves the clipboard after a minute.
                        UIPasteboard.general.setItems([["public.utf8-plain-text": s]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
                        model.info = "Key copied. It clears from the clipboard in a minute."
                    } } }
                }
                action("Check Balance") { Task { await model.balance(k) } }
                action("Reset Usage") { resetting = k }
                action("Delete") { deleting = k }
            }.disabled(model.working)
        }
        .onDisappear { revealed = nil }
    }
    private func action(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button(title, action: run).font(.subheadline.weight(.medium)).buttonStyle(.plain).foregroundStyle(title == "Delete" ? Theme.danger : Theme.purple)
            .padding(.trailing, 12).frame(minWidth: Theme.hit, minHeight: Theme.hit, alignment: .leading).contentShape(Rectangle())
    }
}

private struct KeyForm: View {
    let model: AdminModel
    let existing: APIKeyInfo?
    let serverSecrets: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var secret = ""
    @State private var serverSecret = ""
    @State private var priority = 100
    @State private var resetDay = 1
    @State private var saving = false
    @State private var several = false
    @State private var pasted = ""
    private var lines: [String] { pasted.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init) }
    private var ready: Bool {
        if several { return !lines.isEmpty }
        return !name.trimmingCharacters(in: .whitespaces).isEmpty && (existing != nil || !secret.isEmpty || !serverSecret.isEmpty)
    }
    var body: some View {
        NavigationStack {
            Form {
                if existing == nil { Section { Toggle("Add several keys", isOn: $several).tint(Theme.green) } }
                if several { severalSection } else { singleSections }
                if let p = model.problem { Section { Text(p).foregroundStyle(Theme.danger) } }
            }
            .navigationTitle(existing == nil ? "Add API Key" : "Edit API Key").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(saving || !ready) }
            }
            .onAppear { model.problem = nil; if let k = existing { name = k.name; priority = k.priority; resetDay = k.resetDay } }
        }
    }
    private var severalSection: some View {
        Section {
            TextField("One key per line", text: $pasted, axis: .vertical).lineLimit(7...14).font(.system(.footnote, design: .monospaced))
                .autocorrectionDisabled().textInputAutocapitalization(.never).privacySensitive()
        } footer: { Text("\(lines.count) key\(lines.count == 1 ? "" : "s"). They’re used in this order, each until it runs out. Stored encrypted on the server, never on this iPhone.") }
    }
    @ViewBuilder private var singleSections: some View {
                Section { TextField("Name", text: $name) }
                Section {
                    SecureField(existing == nil ? "SerpApi key" : "New key (leave empty to keep)", text: $secret).textContentType(.password).disabled(!serverSecret.isEmpty)
                    if existing == nil && !serverSecrets.isEmpty {
                        Picker("Or use a server secret", selection: $serverSecret) { Text("None").tag(""); ForEach(serverSecrets, id: \.self) { Text($0).tag($0) } }
                    }
                } footer: { Text("Stored encrypted on the server. It’s never kept on this iPhone.") }
                Section {
                    Stepper("Priority \(priority)", value: $priority, in: 1...999)
                    Stepper("Resets on day \(resetDay)", value: $resetDay, in: 1...28)
                } footer: { Text("After the default key, lower priority numbers are used first.") }
    }
    private func save() {
        saving = true
        if several {
            Task {
                let first = (model.keys?.keys.count ?? 0) + 1
                var waiting = lines
                for i in 0..<waiting.count {
                    guard await model.key("key_save", ["name": "SerpApi \(first + i)", "secret": waiting[0], "priority": min(first + i, 999)]) else { break }
                    waiting.removeFirst()
                }
                // Whatever wasn't accepted stays in the field next to the reason.
                pasted = waiting.joined(separator: "\n"); saving = false
                if waiting.isEmpty { dismiss() }
            }
            return
        }
        var body: [String: Any] = ["name": name, "priority": priority, "resetDay": resetDay]
        if let existing { body["id"] = existing.id }
        if !secret.isEmpty { body["secret"] = secret.trimmingCharacters(in: .whitespacesAndNewlines) } else if !serverSecret.isEmpty { body["serverSecret"] = serverSecret }
        Task { if await model.key("key_save", body) { secret = ""; dismiss() }; saving = false }
    }
}

private struct SettingsSection: View {
    let model: AdminModel
    @State private var address = ""
    var body: some View {
        if let s = model.settings {
            Card {
                Toggle("Paywall", isOn: Binding(get: { s.paywallEnabled }, set: { v in Task { await model.set(["paywallEnabled": v]) } })).tint(Theme.green).frame(minHeight: Theme.hit)
                Text(s.paywallEnabled ? "On for everyone except admins. Purchases aren’t set up yet, so people can only continue with Override." : "Off for everyone.").font(.footnote).foregroundStyle(Theme.inkSecondary)
                Toggle("Allow Override", isOn: Binding(get: { s.overrideEnabled }, set: { v in Task { await model.set(["overrideEnabled": v]) } })).tint(Theme.green).frame(minHeight: Theme.hit)
                Text("Lets anyone restore their free search from the paywall.").font(.footnote).foregroundStyle(Theme.inkSecondary)
            }.disabled(model.working)
            Card {
                LabeledField(title: "Share link address") { TextField("https://", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().fieldStyle() }
                Text("Where the web viewer is published. While it’s empty, links open the same comparison in Google Trends.").font(.footnote).foregroundStyle(Theme.inkSecondary)
                Button("Save Address") { Task { await model.set(["shareBaseURL": address]) } }.buttonStyle(.secondaryCapsule).disabled(model.working)
            }.onAppear { address = s.shareBaseURL ?? "" }
        } else if model.working { ProgressView().frame(maxWidth: .infinity).padding(40) }
    }
}
