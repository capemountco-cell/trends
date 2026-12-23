import SwiftUI

struct CapsuleButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger }
    var kind: Kind = .primary
    var fullWidth = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20).padding(.vertical, 12)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 48)
            .foregroundStyle(kind == .primary ? Theme.onInk : kind == .danger ? Theme.danger : Theme.ink)
            .background(kind == .primary ? Theme.ink : Theme.field, in: Capsule())
            .overlay { if kind != .primary { Capsule().strokeBorder(Theme.border) } }
            .opacity(enabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && !still ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

extension ButtonStyle where Self == CapsuleButtonStyle {
    static var primaryCapsule: CapsuleButtonStyle { .init(kind: .primary, fullWidth: true) }
    static var secondaryCapsule: CapsuleButtonStyle { .init(kind: .secondary, fullWidth: true) }
}

/// An icon-only control with a spoken name and a full-size target.
struct IconButton: View {
    let icon: String
    let label: String
    var selected = false
    var busy = false
    let action: () -> Void
    init(_ icon: String, _ label: String, selected: Bool = false, busy: Bool = false, action: @escaping () -> Void) {
        self.icon = icon; self.label = label; self.selected = selected; self.busy = busy; self.action = action
    }
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(Theme.ink).frame(width: 36, height: 36).opacity(selected ? 1 : 0)
                if busy { ProgressView().controlSize(.small) } else {
                    Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(selected ? Theme.onInk : Theme.ink)
                }
            }
            .frame(minWidth: Theme.hit, minHeight: Theme.hit).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(busy)
        .accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.border) }
    }
}

struct Notice: View {
    enum Kind { case info, warning, error }
    let kind: Kind
    let text: String
    var onDismiss: (() -> Void)?
    init(_ kind: Kind, _ text: String, onDismiss: (() -> Void)? = nil) { self.kind = kind; self.text = text; self.onDismiss = onDismiss }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: kind == .info ? "info.circle" : "exclamationmark.triangle")
                .foregroundStyle(kind == .error ? Theme.danger : Theme.ink).accessibilityHidden(true)
            Text(text).font(.subheadline).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
            if let onDismiss { IconButton("xmark", "Dismiss message", action: onDismiss) }
        }
        .padding(.leading, 14).padding(.trailing, onDismiss == nil ? 14 : 2)
        .background(kind == .info ? Theme.field : Theme.warningFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct LabeledField<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.inkSecondary)
            content
        }
    }
}

extension View {
    func fieldStyle() -> some View {
        padding(.horizontal, 14).frame(minHeight: 48)
            .background(Theme.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border) }
    }
}

/// Lays children out in rows, wrapping to the next row when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = arrange(proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? r.width, height: r.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, f) in zip(subviews, arrange(bounds.width, subviews).frames) {
            view.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], width: CGFloat, height: CGFloat) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            var s = v.sizeThatFits(.unspecified)
            if s.width > width { s = v.sizeThatFits(ProposedViewSize(width: width, height: nil)); s.width = min(s.width, width) }
            if x > 0, x + s.width > width { x = 0; y += row + lineSpacing; row = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: s))
            x += s.width + spacing; row = max(row, s.height); widest = max(widest, x - spacing)
        }
        return (frames, widest, y + row)
    }
}

/// A panel that slides in from the right edge, over the workspace.
struct SidePanel<Content: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder var content: Content
    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                Color.black.opacity(0.45).ignoresSafeArea().contentShape(Rectangle()).onTapGesture(perform: close).accessibilityHidden(true)
                VStack(spacing: 0) {
                    HStack {
                        Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        IconButton("xmark", "Close \(title)", action: close)
                    }
                    .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 6)
                    Divider()
                    content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .frame(width: min(geo.size.width - 28, 440))
                .background(Theme.canvas.ignoresSafeArea())
            }
        }
        .foregroundStyle(Theme.ink)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
    }
}

/// Text from the model: a short line ending in a colon is a section title and is set in bold.
struct SectionedText: View {
    let text: String
    static func isTitle(_ line: String) -> Bool { line.hasSuffix(":") && line.count < 60 && !line.contains(". ") }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                if Self.isTitle(line) { Text(line.dropLast()).font(.headline).padding(.top, 4).accessibilityAddTraits(.isHeader) } else { Text(line).font(.body) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
    }
}
