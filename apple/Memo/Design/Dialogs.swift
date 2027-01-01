import MemoKit
import SwiftUI

/// The frame of a dialog: what it is about, its content and its buttons.
struct DialogFrame<Content: View, Footer: View>: View {
    let title: String
    var description: String?
    var width: Double = 448
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    init(
        _ title: String, description: String? = nil, width: Double = 448, @ViewBuilder content: @escaping () -> Content = { EmptyView() },
        @ViewBuilder footer: @escaping () -> Footer = { EmptyView() }
    ) {
        self.title = title
        self.description = description
        self.width = width
        self.content = content
        self.footer = footer
    }

    @Environment(\.isPhoneSheet) private var isPhoneSheet

    var body: some View { if isPhoneSheet { sheet } else { window } }

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: title, description: description) {}
            if Content.self != EmptyView.self { Hairline() }
            content()
            if Footer.self != EmptyView.self {
                if Content.self != EmptyView.self { Hairline() }
                HStack(spacing: 10, content: footer).environment(\.isSheetFooter, true).padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var window: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).text(.sm, .semibold, lineHeight: 20).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                if let description { Text(verbatim: description).text(.xs, lineHeight: 17).foregroundStyle(.mutedInk) }
            }
            .padding(16)
            .padding(.trailing, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topTrailing) { IconButton(words("ui.close"), .x, size: .xs, action: dismiss).padding(12) }
            Hairline()
            content()
            if Footer.self != EmptyView.self {
                Hairline()
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    footer()
                }
                .padding(12)
                .background(.muted.faded(0.35))
            }
        }
        .frame(maxWidth: width)
        .fixedSize(horizontal: false, vertical: true)
        .overlay { Rectangle().strokeBorder(.border) }
        .background { Rectangle().fill(.popover).shadow(color: .black.opacity(0.24), radius: 16, y: 8) }
    }
}

/// What a sheet is about, with what can be done there and the way out.
struct SheetHead<End: View>: View {
    let title: String
    var description: String?
    @ViewBuilder let end: () -> End
    @State private var hasEnd = false
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).font(.memo(20, .semibold)).foregroundStyle(.ink).accessibilityAddTraits(.isHeader).frame(minHeight: 40)
                if let description { Text(verbatim: description).font(.memo(15)).lineSpacing(4).foregroundStyle(.mutedInk) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0, content: end).environment(\.barPlace, .top).onGeometryChange(for: Bool.self) { $0.size.width > 1 } action: { hasEnd = $0 }
                .padding(.horizontal, hasEnd ? 4 : 0).frame(height: 40).background(hasEnd ? .muted : .clear, in: .capsule)
            Button(action: dismiss) { Icon(.x, size: 14).foregroundStyle(.ink).frame(width: 40, height: 40).background(.muted, in: .circle).contentShape(.circle) }.buttonStyle(.plain)
                .accessibilityLabel(words("ui.close"))
        }
        .padding(.leading, 20)
        .padding(.trailing, 14)
        .padding(.top, 6)
        .padding(.bottom, 14)
    }
}

/// Asks before something that is hard to take back.
struct ConfirmDialog: View {
    let title: String
    let description: String
    let confirmLabel: String
    var cancelLabel: String?
    var isDestructive = true
    var isBusy = false
    let onConfirm: () -> Void
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        if Platform.isPhone {
            SystemQuestion(
                title: title, description: description, cancelLabel: cancelLabel, isReady: !isBusy,
                answers: [Answer(label: confirmLabel, isDestructive: isDestructive, action: onConfirm)])
        } else {
            DialogFrame(title, description: description) {
                BoxButton(cancelLabel ?? words("cancel"), look: .outline, action: dismiss)
                BoxButton(confirmLabel, look: isDestructive ? .destructive : .strong, isBusy: isBusy) {
                    dismiss()
                    onConfirm()
                }
            }
        }
    }

    init(
        title: String, description: String, confirmLabel: String, cancelLabel: String? = nil, isDestructive: Bool = true, isBusy: Bool = false,
        onConfirm: @escaping () -> Void
    ) {
        self.title = title
        self.description = description
        self.confirmLabel = confirmLabel
        self.cancelLabel = cancelLabel
        self.isDestructive = isDestructive
        self.isBusy = isBusy
        self.onConfirm = onConfirm
    }
}

/// Asks for one line of text, such as the name of a folder.
struct PromptDialog: View {
    let title: String
    var description: String?
    let label: String
    let confirmLabel: String
    var maxLength = 1000
    var isEmptyAllowed = false
    let onConfirm: (String) -> Void
    @State private var text: String
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    init(
        title: String, description: String? = nil, label: String, text: String = "", confirmLabel: String, maxLength: Int = 1000,
        isEmptyAllowed: Bool = false, onConfirm: @escaping (String) -> Void
    ) {
        self.title = title
        self.description = description
        self.label = label
        self.confirmLabel = confirmLabel
        self.maxLength = maxLength
        self.isEmptyAllowed = isEmptyAllowed
        self.onConfirm = onConfirm
        _text = State(initialValue: text)
    }

    private var answer: String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxLength)) }

    var body: some View {
        DialogFrame(title, description: description) {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: label).text(.xs, .medium).foregroundStyle(.ink)
                TextBox(label: label, text: $text, onSubmit: confirm)
            }
            .padding(16)
        } footer: {
            BoxButton(words("cancel"), look: .outline, action: dismiss)
            BoxButton(confirmLabel, action: confirm).disabled(answer.isEmpty && !isEmptyAllowed)
        }
    }

    private func confirm() {
        guard !answer.isEmpty || isEmptyAllowed else { return }
        dismiss()
        onConfirm(answer)
    }
}

/// What a list or a pane shows when it has nothing.
struct EmptyBox<Action: View>: View {
    let title: String
    var description: String?
    var icon: IconName?
    @ViewBuilder var action: () -> Action

    init(_ title: String, description: String? = nil, icon: IconName? = nil, @ViewBuilder action: @escaping () -> Action = { EmptyView() }) {
        self.title = title
        self.description = description
        self.icon = icon
        self.action = action
    }

    var body: some View {
        VStack(spacing: 10) {
            if let icon { Icon(icon, size: 24).foregroundStyle(.mutedInk).frame(width: 56, height: 56) }
            Text(verbatim: title).text(.sm, .semibold, lineHeight: 20).foregroundStyle(.ink)
            if let description { Text(verbatim: description).text(.xs, lineHeight: 19.5).foregroundStyle(.mutedInk).frame(maxWidth: 320) }
            action()
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 176)
    }
}

/// Asks for several things at once and stays until they are saved.
struct SubmitDialog<Content: View>: View {
    let title: String
    var description: String?
    let submitLabel: String
    var width = 448.0
    var canSubmit = true
    /// Returns whether it worked, and with that whether the dialog goes.
    let onSubmit: () async -> Bool
    @ViewBuilder let content: () -> Content
    @State private var isBusy = false
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        DialogFrame(title, description: description, width: width) {
            BoundedScroll(440) { content().frame(maxWidth: .infinity, alignment: .leading) }.allowsHitTesting(!isBusy)
        } footer: {
            BoxButton(words("cancel"), look: .outline, action: dismiss)
            BoxButton(submitLabel, isBusy: isBusy, action: submit).disabled(!canSubmit)
        }
    }

    private func submit() {
        guard canSubmit, !isBusy else { return }
        isBusy = true
        Task {
            if await onSubmit() { dismiss() }
            isBusy = false
        }
    }
}
