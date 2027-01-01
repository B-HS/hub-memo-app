import SwiftUI

/// Whether the pointer is over a view, which only exists where there is one.
struct Hovering<Content: View>: View {
    @State private var isHovered = false
    @ViewBuilder let content: (Bool) -> Content

    var body: some View { content(isHovered).onHover { isHovered = $0 } }
}

enum ButtonLook { case strong, outline, secondary, ghost, destructive, signal }

enum ButtonSize {
    case xs, sm, md, lg

    var height: Double {
        switch self {
        case .xs: Platform.isPhone ? 34 : 24
        case .sm: Platform.isPhone ? 38 : 28
        case .md: Platform.isPhone ? 46 : 32
        case .lg: Platform.isPhone ? 50 : 36
        }
    }

    fileprivate var padding: Double {
        switch self {
        case .xs: 8
        case .sm: 10
        case .md: 12
        case .lg: 16
        }
    }

    fileprivate var text: TextSize { self == .xs || self == .sm ? .xxs : .xs }
    fileprivate var icon: Double { self == .xs ? 12 : 14 }
}

extension ButtonLook {
    fileprivate func fill(_ isHovered: Bool) -> Tone {
        switch self {
        case .strong: .strong.faded(isHovered ? 0.9 : 1)
        case .outline, .ghost: isHovered ? .muted.faded(0.6) : .clear
        case .secondary: .secondaryFill.faded(isHovered ? 0.85 : 1)
        case .destructive: .destructive.faded(isHovered ? 0.22 : 0.15)
        case .signal: .signal.faded(isHovered ? 0.9 : 1)
        }
    }

    fileprivate var ink: Tone {
        switch self {
        case .strong: .onStrong
        case .outline, .ghost: .ink
        case .secondary: .onSecondaryFill
        case .destructive: .destructive
        case .signal: .onSignal
        }
    }

    fileprivate var frame: Tone {
        switch self {
        case .outline: .border
        case .destructive: .destructive.faded(0.35)
        default: .clear
        }
    }
}

struct BoxButtonStyle: ButtonStyle {
    var look = ButtonLook.strong
    var size = ButtonSize.md
    var isWide = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isSheetFooter) private var isSheetFooter

    private var corner: Double { isSheetFooter ? 25 : 2 }

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered in
            configuration.label
                .text(isSheetFooter ? .xs : size.text, isSheetFooter ? .semibold : .medium)
                .lineLimit(1)
                .foregroundStyle(look.ink)
                .padding(.horizontal, size.padding)
                .frame(maxWidth: isWide || isSheetFooter ? .infinity : nil, minHeight: isSheetFooter ? 50 : size.height, maxHeight: isSheetFooter ? 50 : size.height)
                .background(isSheetFooter && (look == .outline || look == .ghost) ? .muted : look.fill(isHovered), in: .rect(cornerRadius: corner))
                .overlay { RoundedRectangle(cornerRadius: corner).strokeBorder(isSheetFooter ? .clear : look.frame) }
                .contentShape(.rect)
                .offset(y: configuration.isPressed && !Platform.isPhone ? 1 : 0)
                .opacity(isEnabled ? configuration.isPressed && Platform.isPhone ? 0.5 : 1 : 0.4)
        }
    }
}

/// The words of a button with a picture before them, which turns into a spinner while something is going on.
struct ButtonLabel: View {
    let text: String
    var icon: IconName?
    var isBusy = false
    var iconSize: Double = 14

    var body: some View {
        HStack(spacing: 6) {
            if isBusy { Spinner(size: iconSize) } else if let icon { Icon(icon, size: iconSize) }
            Text(verbatim: text)
        }
    }
}

struct BoxButton: View {
    let text: String
    var icon: IconName?
    var look = ButtonLook.strong
    var size = ButtonSize.md
    var isBusy = false
    var isWide = false
    let action: () -> Void

    init(
        _ text: String, icon: IconName? = nil, look: ButtonLook = .strong, size: ButtonSize = .md, isBusy: Bool = false, isWide: Bool = false,
        action: @escaping () -> Void
    ) {
        self.text = text
        self.icon = icon
        self.look = look
        self.size = size
        self.isBusy = isBusy
        self.isWide = isWide
        self.action = action
    }

    var body: some View {
        Button(action: action) { ButtonLabel(text: text, icon: icon, isBusy: isBusy, iconSize: size.icon) }
            .buttonStyle(BoxButtonStyle(look: look, size: size, isWide: isWide))
            .allowsHitTesting(!isBusy)
    }
}

/// A square button with only a picture.
struct IconButton: View {
    let label: String
    let icon: IconName
    var size = ButtonSize.md
    var look = ButtonLook.ghost
    let action: () -> Void

    init(_ label: String, _ icon: IconName, size: ButtonSize = .md, look: ButtonLook = .ghost, action: @escaping () -> Void) {
        self.label = label
        self.icon = icon
        self.size = size
        self.look = look
        self.action = action
    }

    var body: some View {
        Button(action: action) { Icon(icon, size: size.icon).frame(width: size.height - 2 * size.padding) }
            .buttonStyle(BoxButtonStyle(look: look, size: size))
            .accessibilityLabel(label)
            .help(label)
    }
}

struct Spinner: View {
    var size: Double = 14
    @State private var isTurned = false

    var body: some View {
        Icon(.loaderCircle, size: size)
            .rotationEffect(.degrees(isTurned ? 360 : 0))
            .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: isTurned)
            .onAppear { isTurned = true }
    }
}
