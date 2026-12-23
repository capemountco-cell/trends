import SwiftUI

struct AccountSheet: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var creating = false
    @State private var name = ""
    @State private var code = ""
    @State private var pin = ""
    @State private var again = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var created = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if created, let a = session.account { welcome(a) } else { form }
                }.padding(20)
            }
            .scrollDismissesKeyboard(.interactively).background(Theme.canvas.ignoresSafeArea())
            .navigationTitle(created ? "Session Created" : "Your Session").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .interactiveDismissDisabled(busy)
    }

    @ViewBuilder private var form: some View {
        Picker("Session", selection: $creating) { Text("Log In").tag(false); Text("Create").tag(true) }.pickerStyle(.segmented)
        if creating {
            LabeledField(title: "Session name (optional)") { TextField("My session", text: $name).fieldStyle() }
        } else {
            LabeledField(title: "Session code") { TextField("ABCD-EFGH", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled().fieldStyle() }
        }
        LabeledField(title: creating ? "PIN, at least 4 digits" : "PIN") { SecureField("PIN", text: $pin).keyboardType(.numberPad).textContentType(creating ? .newPassword : .password).fieldStyle() }
        if creating { LabeledField(title: "Confirm PIN") { SecureField("PIN again", text: $again).keyboardType(.numberPad).textContentType(.newPassword).fieldStyle() } }
        if let problem { Notice(.error, problem) }
        Button(action: submit) { if busy { ProgressView().tint(Theme.onInk) } else { Text(creating ? "Create Session" : "Log In") } }.buttonStyle(.primaryCapsule).disabled(busy)
        Button("Continue Without Login") { dismiss() }.buttonStyle(.secondaryCapsule).disabled(busy)
        Text("Without a login, dashboards stay on this iPhone.").font(.footnote).foregroundStyle(Theme.inkSecondary)
    }
    private func welcome(_ a: Account) -> some View {
        VStack(spacing: 16) {
            Text(a.displayCode).font(.system(.largeTitle, design: .monospaced).weight(.semibold)).minimumScaleFactor(0.6).lineLimit(1).textSelection(.enabled).accessibilityLabel(a.displayCode.map(String.init).joined(separator: " "))
            Text("Keep this session code. You’ll need it with your PIN to log in on another iPhone, and it can’t be recovered.").font(.body).multilineTextAlignment(.center)
            Button("Copy Code") { UIPasteboard.general.string = a.displayCode }.buttonStyle(.secondaryCapsule)
            Button("Done") { dismiss() }.buttonStyle(.primaryCapsule)
        }
    }
    private func submit() {
        problem = nil
        if creating {
            guard pin.count >= 4, pin.count <= 12, pin.allSatisfy(\.isNumber) else { problem = "Use a PIN of 4 to 12 digits."; return }
            guard pin == again else { problem = "The PINs don’t match."; return }
        } else if code.isEmpty || pin.isEmpty { problem = "Enter your session code and PIN."; return }
        busy = true
        Task {
            defer { busy = false }
            do {
                if creating { try await session.create(name: name, pin: pin); created = true } else { try await session.login(code: code, pin: pin); dismiss() }
                pin = ""; again = ""
            } catch { problem = error.localizedDescription }
        }
    }
}

struct AdminLoginSheet: View {
    let opened: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var busy = false
    @State private var problem: String?
    @FocusState private var typing: Bool
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    LabeledField(title: "Admin password") { SecureField("Password", text: $password).focused($typing).textContentType(.password).submitLabel(.go).onSubmit(submit).fieldStyle().accessibilityIdentifier("admin-password") }
                    if let problem { Notice(.error, problem) }
                    Button(action: submit) { if busy { ProgressView().tint(Theme.onInk) } else { Text("Sign In") } }.buttonStyle(.primaryCapsule).disabled(busy || password.isEmpty)
                }.padding(20)
            }
            .background(Theme.canvas.ignoresSafeArea()).navigationTitle("Admin Sign-In").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }.presentationDetents([.medium, .large])
        .onAppear { typing = true }
    }
    private func submit() {
        guard !busy, !password.isEmpty else { return }
        busy = true; problem = nil
        Task {
            defer { busy = false }
            do { try await session.adminLogin(password: password); password = ""; dismiss(); opened() } catch { problem = error.localizedDescription }
        }
    }
}

struct PaywallSheet: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var problem: String?
    static let plans = [("Single Search", "$1", "One search"), ("Weekly Unlimited", "$9.99", "per week"), ("Monthly Unlimited", "$29.99", "per month"), ("Yearly Unlimited", "$99", "per year")]
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("You’ve used your free search").font(.title2.weight(.semibold))
                    Text("Your charts and CSV imports still work.").foregroundStyle(Theme.inkSecondary)
                    ForEach(Self.plans, id: \.0) { p in
                        HStack { VStack(alignment: .leading) { Text(p.0).font(.headline); Text(p.2).font(.subheadline).foregroundStyle(Theme.inkSecondary) }; Spacer(); Text(p.1).font(.title3.weight(.semibold)) }
                            .padding(16).background(Theme.card, in: RoundedRectangle(cornerRadius: 18)).overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border) }.accessibilityElement(children: .combine)
                    }
                    // Purchases need App Store products and server verification, which aren't set up.
                    Notice(.info, "Purchases aren’t available yet.")
                    if let problem { Notice(.error, problem) }
                    if session.access?.overrideEnabled ?? true {
                        Button { override() } label: { if busy { ProgressView().tint(Theme.onInk) } else { Text("Override") } }.buttonStyle(.primaryCapsule).disabled(busy)
                        Text("Restores your free search.").font(.footnote).foregroundStyle(Theme.inkSecondary).frame(maxWidth: .infinity)
                    }
                }.padding(20)
            }
            .background(Theme.canvas.ignoresSafeArea()).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
    private func override() {
        busy = true; problem = nil
        Task { defer { busy = false }; do { try await session.resetTrial(); dismiss() } catch { problem = error.localizedDescription } }
    }
}
