import SwiftUI

struct Toast: Identifiable {
    enum Kind { case plain, success, error, info }

    let id = UUID()
    let text: String
    var detail: String?
    var kind = Kind.plain
    var actionLabel: String?
    var action: () -> Void = {}
}

/// Short messages at the edge of a window.
@Observable final class Toasts {
    private static let time = Duration.seconds(5)
    private static let maxCount = 3

    private(set) var items: [Toast] = []

    func show(_ toast: Toast) {
        items = items.suffix(Self.maxCount - 1) + [toast]
        Task {
            try? await Task.sleep(for: Self.time)
            hide(toast.id)
        }
    }

    func show(_ text: String) { show(Toast(text: text)) }
    func fail(_ text: String) { show(Toast(text: text, kind: .error)) }

    /// Says what was done and lets the user take it back.
    func offer(_ text: String, _ actionLabel: String, action: @escaping () -> Void) {
        show(Toast(text: text, actionLabel: actionLabel, action: action))
    }

    func hide(_ id: UUID) { items.removeAll { $0.id == id } }
}

struct ToastStack: View {
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(toasts.items) { toast in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: toast.text).text(.xs, .semibold, lineHeight: 16).foregroundStyle(.ink)
                        if let detail = toast.detail { Text(verbatim: detail).text(.xxs, lineHeight: 15).foregroundStyle(.mutedInk) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let label = toast.actionLabel {
                        BoxButton(label, size: .sm) {
                            toasts.hide(toast.id)
                            toast.action()
                        }
                    }
                    Button { toasts.hide(toast.id) } label: { Icon(.x, size: 12).foregroundStyle(.mutedInk).frame(width: 20, height: 20) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(words("ui.close"))
                }
                .padding(.leading, 12)
                .padding(.trailing, 8)
                .padding(.vertical, 10)
                .overlay(alignment: .leading) { Rectangle().fill(edge(of: toast)).frame(width: 4) }
                .background(.popover)
                .clipShape(.rect(cornerRadius: 2))
                .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.border) }
                .frame(width: 320)
                .accessibilityElement(children: .combine)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onAppear { AccessibilityNotification.Announcement(toast.text).post() }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .animation(.easeOut(duration: 0.18), value: toasts.items.map(\.id))
        .allowsHitTesting(!toasts.items.isEmpty)
    }

    private func edge(of toast: Toast) -> Tone {
        switch toast.kind {
        case .plain: .strong
        case .success: .success
        case .error: .destructive
        case .info: .ring
        }
    }
}
