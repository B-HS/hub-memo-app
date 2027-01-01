import MemoKit
import SwiftUI

/// Where the cells of a bar stand.
nonisolated enum BarPlace {
    /// Side by side in a bar of the app, with lines between them.
    case bar
    /// In the bar that the system draws over a screen of a phone.
    case top
    /// Over the screen of a phone, at its lower edge.
    case floating
}

extension EnvironmentValues {
    @Entry var barPlace = BarPlace.bar
    /// Whether the screen stands in the navigation of the system, which has a bar and a way back of its own.
    @Entry var isPhoneScreen = false
    /// Whether no other screen stands over it.
    @Entry var isTopScreen = true
    /// Whether the rows stand in a menu that the system draws.
    @Entry var isSystemMenu = false
}

extension View {
    /// The material of the system for what floats. Before iOS 26 there is none.
    @ViewBuilder func floatingFace(_ shape: some InsettableShape, isStrong: Bool = false) -> some View {
        #if os(iOS)
            if #available(iOS 26.0, *) {
                glassEffect(isStrong ? .regular.tint(Tone.strong.color).interactive() : .regular.interactive(), in: shape)
            } else {
                plainFace(shape, isStrong)
            }
        #else
            plainFace(shape, isStrong)
        #endif
    }

    private func plainFace(_ shape: some InsettableShape, _ isStrong: Bool) -> some View {
        background(isStrong ? Tone.strong : .popover, in: shape).overlay { shape.strokeBorder(isStrong ? Tone.clear : .border) }.shadow(color: .black.opacity(0.2), radius: 8, y: 3)
    }
}

#if os(iOS)
    /// The bar of the system over a screen: its name with what there is to know about it, and what can be done at the end. What the lower bar holds elsewhere floats.
    struct PhoneFrame<Heading: View, Note: View, End: View, Actions: View>: ViewModifier {
        static var actionRoom: Double { 84 }

        @ViewBuilder let heading: () -> Heading
        @ViewBuilder let note: () -> Note
        @ViewBuilder let end: () -> End
        @ViewBuilder let actions: () -> Actions

        /// An end without any button would leave an empty face in the bar.
        @State private var hasEnd = false
        @State private var hasActions = false

        func body(content: Content) -> some View {
            content
                .environment(\.floatingRoom, hasActions ? Self.actionRoom : 0)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 1) {
                            heading()
                            HStack(spacing: 8, content: note)
                        }
                        .environment(\.barPlace, .top)
                    }
                    if End.self != EmptyView.self { PhoneEnd(hasContent: hasEnd) { cells } }
                }
                .overlay(alignment: .bottomTrailing) {
                    HStack(spacing: 10, content: actions).environment(\.barPlace, .floating)
                        .onGeometryChange(for: Bool.self) { $0.size.width > 1 } action: { hasActions = $0 }
                        .padding(.horizontal, 20).padding(.bottom, 8)
                }
        }

        private var cells: some View {
            HStack(spacing: 0, content: end).environment(\.barPlace, .top).onGeometryChange(for: Bool.self) { $0.size.width > 1 } action: { hasEnd = $0 }
        }
    }

    private struct PhoneEnd<Cells: View>: ToolbarContent {
        let hasContent: Bool
        @ViewBuilder let cells: () -> Cells

        var body: some ToolbarContent {
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarTrailing, content: cells).sharedBackgroundVisibility(hasContent ? .automatic : .hidden)
            } else {
                ToolbarItem(placement: .topBarTrailing, content: cells)
            }
        }
    }

    /// The name of a screen in the bar of the system.
    struct PhoneTitle: View {
        let text: String
        init(_ text: String) { self.text = text }

        var body: some View { Text(verbatim: text).font(.memo(16, .semibold)).foregroundStyle(.ink).lineLimit(1).accessibilityAddTraits(.isHeader) }
    }

    /// The button at the lower corner. A press shows everything that it can begin, the most usual nearest to the finger.
    struct FloatingMenu: View {
        let label: String
        let icon: IconName
        /// From the top to the button.
        let actions: [MenuAction]
        /// Whether it stands on the screen under all others.
        var isFirst = false
        @State private var id = UUID()
        @Environment(\.isTopScreen) private var isTopScreen
        @Environment(Floating.self) private var floating
        @Environment(Navigator.self) private var navigator

        var body: some View {
            FloatingCircle(icon: icon, size: 58, isStrong: true) { if actions.count == 1 { actions[0].action() } else { open() } }.accessibilityLabel(label)
                .task { await showInPicture() }
        }

        /// Pictures of the app show what the upper screen offers.
        private func showInPicture() async {
            guard Sample.isCreating, isTopScreen else { return }
            guard (try? await Task.sleep(for: .milliseconds(600))) != nil else { return }
            if !isFirst || navigator.route == .home { open() }
        }

        private func open() {
            floating.show(FloatingItem(id: id, kind: .screen, content: AnyView(FloatingChoices(actions: actions)), onDismiss: {}))
        }
    }

    private struct FloatingCircle: View {
        let icon: IconName
        var size = 50.0
        var isStrong = false
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Image(icon.rawValue).renderingMode(.template).resizable().frame(width: size * 0.4, height: size * 0.4).foregroundStyle(isStrong ? Tone.onStrong : .ink)
                    .frame(width: size, height: size).contentShape(.circle)
            }
            .buttonStyle(.plain)
            .floatingFace(.circle, isStrong: isStrong)
        }
    }

    /// What the button has to offer, one over the other, with the screen in the dark behind it.
    private struct FloatingChoices: View {
        let actions: [MenuAction]
        @State private var isShown = false
        @Environment(\.accessibilityReduceMotion) private var isStill
        @Environment(\.dismissFloating) private var dismiss
        @Environment(\.words) private var words

        var body: some View {
            ZStack(alignment: .bottomTrailing) {
                Rectangle().fill(.shade).ignoresSafeArea().onTapGesture(perform: dismiss).accessibilityHidden(true)
                VStack(alignment: .trailing, spacing: 14) {
                    ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                        HStack(spacing: 14) {
                            Text(verbatim: action.label).font(.memo(16, .semibold)).foregroundStyle(.white).accessibilityHidden(true)
                            FloatingCircle(icon: action.icon ?? .plus) {
                                dismiss()
                                action.action()
                            }
                            .accessibilityLabel(action.label)
                        }
                        .padding(.trailing, 4)
                        .opacity(isShown ? 1 : 0)
                        .offset(y: isShown || isStill ? 0 : 24)
                        .animation(.snappy(duration: 0.22).delay(Double(actions.count - 1 - index) * 0.03), value: isShown)
                    }
                    FloatingCircle(icon: .x, size: 58, isStrong: true, action: dismiss).accessibilityLabel(words("close"))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
            .accessibilityAction(.escape, dismiss)
            .onAppear { isShown = true }
        }
    }
#endif

/// Begins a memo, on a phone with everything that one can begin with.
struct CreateButton: View {
    var folderId: String?
    var view = ListView.all
    /// Whether the folder takes memos made from a template.
    var takesTemplates = true
    /// Whether it stands on the screen under all others.
    var isFirst = false
    @Commands private var commands
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.isPhoneScreen) private var isPhoneScreen
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    var body: some View {
        #if os(iOS)
            if isPhoneScreen { FloatingMenu(label: words("createMemo"), icon: .squarePen, actions: choices, isFirst: isFirst) } else { cell }
        #else
            cell
        #endif
    }

    private var cell: some View {
        BarButton(words("createMemo"), icon: .squarePen, look: .strong, line: .none, minWidth: width == .phone ? 112 : 80) { commands.openNewMemo(in: folderId, view: view) }
    }

    #if os(iOS)
        private func begin(with kind: InsertKind) {
            navigator.awaitedInsert = kind
            commands.openNewMemo(in: folderId, view: view)
        }

        private var choices: [MenuAction] {
            let templates = takesTemplates ? store.pages.list(.templates) : []
            return [
                MenuAction("recording", words("blockName.recording"), .mic) { begin(with: .recording) },
                MenuAction("scan", words("blockName.scan"), .scanText) { begin(with: .scan) },
                MenuAction("image", words("blockName.image"), .camera) { begin(with: .image) },
            ]
                + templates.prefix(3).map { template in
                    MenuAction("template \(template.id)", words.name(of: template), .layoutTemplate) {
                        Task { await commands.createMemo(from: template, in: folderId, view: view) }
                    }
                }
                + [
                    MenuAction("quick", words("quickNote"), .zap) { navigator.dialog = .quickNote(QuickNote()) },
                    MenuAction("memo", words("createMemo"), .squarePen) { commands.openNewMemo(in: folderId, view: view) },
                ]
        }
    #endif
}
