import MemoKit
import SwiftUI

/// The theme, the language and the account at the foot of the sidebar.
struct SidebarFooter: View {
    var isCollapsed = false
    @State private var isAsking = false
    @State private var isLeaving = false
    @Environment(AppModel.self) private var model
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        let layout = isCollapsed ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            cell { themeButton }
            cell { languageMenu }
            accountMenu.frame(maxWidth: isCollapsed ? nil : .infinity)
        }
        // Where the pictures above it are.
        .frame(width: isCollapsed ? 47 : nil, height: isCollapsed ? nil : BarHeight.bar)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dialog(isPresented: $isAsking) {
            ConfirmDialog(
                title: words("signOutLosesTitle"), description: words("signOutLosesDescription", ["count": .count(store.waitingCount)]),
                confirmLabel: words("logout"), onConfirm: signOut)
        }
    }

    private func cell(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 0) {
            content().frame(width: isCollapsed ? nil : 40).frame(maxWidth: isCollapsed ? .infinity : nil, minHeight: 40, maxHeight: 40)
            if !isCollapsed { Hairline(isVertical: true) }
        }
    }

    private var themeButton: some View {
        let icon: IconName = switch model.theme {
        case .system: .monitor
        case .light: .sun
        case .dark: .moon
        }
        let names: [Theme: String] = [.system: words("ui.themeSystem"), .light: words("ui.themeLight"), .dark: words("ui.themeDark")]
        let next: Theme = switch model.theme {
        case .system: .light
        case .light: .dark
        case .dark: .system
        }
        let label = words("ui.themeAction", ["current": .text(names[model.theme] ?? ""), "next": .text(names[next] ?? "")])
        return Button { model.theme = next } label: { FooterIcon(icon: icon) }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private var languageMenu: some View {
        BoxMenu(place: .above, alignsEnd: false) {
            MenuRows(
                actions: Language.allCases.map { language in
                    MenuAction(language.rawValue, language.name, isOn: language == model.language) { model.language = language }
                })
        } label: { _ in
            Hovering { isHovered in
                Text(verbatim: model.language.rawValue.uppercased())
                    .text(.xxs, .medium, .mono)
                    .foregroundStyle(isHovered ? Tone.onSidebarAccent : .sidebarInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(isHovered ? .sidebarAccent : Tone.clear)
                    .contentShape(.rect)
            }
        }
        .accessibilityLabel(words("ui.language"))
    }

    private var accountMenu: some View {
        BoxMenu(place: .above, alignsEnd: false) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: session.account.name).text(.xs, .medium).foregroundStyle(.ink)
                Text(verbatim: session.account.email).text(.xxs).foregroundStyle(.mutedInk)
            }
            .padding(8)
            MenuDivider()
            MenuRows(actions: [
                MenuAction("settings", words("settings"), .settings) { navigator.open(.settings(nil, webhookId: nil)) },
                MenuAction("sign-out", words("logout"), .logOut) { if store.waitingCount > 0 { isAsking = true } else { signOut() } }
            ])
        } label: { _ in
            Hovering { isHovered in
                HStack(spacing: 8) {
                    if isLeaving { Spinner() } else { Avatar(name: session.account.name, address: session.account.image) }
                    if !isCollapsed {
                        Text(verbatim: session.account.name).text(.xs, .medium).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
                .foregroundStyle(isHovered ? Tone.onSidebarAccent : .sidebarInk)
                .padding(.horizontal, isCollapsed ? 0 : 10)
                .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40)
                .background(isHovered ? .sidebarAccent : Tone.clear)
                .contentShape(.rect)
            }
        }
        .accessibilityLabel(words("accountMenu", ["name": .text(session.account.name)]))
    }

    private func signOut() {
        isLeaving = true
        Task {
            do { try await model.signOut() } catch { toasts.fail(words("signOutFailed")) }
            isLeaving = false
        }
    }
}

/// The same behind the picture of the user, for the bar of a phone.
struct AccountMenu: View {
    @State private var isAsking = false
    @State private var isLeaving = false
    @Environment(AppModel.self) private var model
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        @Bindable var model = model
        Menu {
            Section(session.account.email) {
                Button { navigator.open(.settings(nil, webhookId: nil)) } label: { Label { Text(verbatim: words("settings")) } icon: { Image(IconName.settings.rawValue).renderingMode(.template) } }
            }
            Picker(selection: $model.theme) {
                Text(verbatim: words("ui.themeSystem")).tag(Theme.system)
                Text(verbatim: words("ui.themeLight")).tag(Theme.light)
                Text(verbatim: words("ui.themeDark")).tag(Theme.dark)
            } label: { Label { Text(verbatim: words("look.theme")) } icon: { Image(IconName.sun.rawValue).renderingMode(.template) } }
            .pickerStyle(.menu)
            Picker(selection: $model.language) { ForEach(Language.allCases, id: \.self) { Text(verbatim: $0.name).tag($0) } } label: {
                Label { Text(verbatim: words("ui.language")) } icon: { Image(IconName.globe.rawValue).renderingMode(.template) }
            }
            .pickerStyle(.menu)
            Divider()
            Button(role: .destructive) { if store.waitingCount > 0 { isAsking = true } else { signOut() } } label: {
                Label { Text(verbatim: words("logout")) } icon: { Image(IconName.logOut.rawValue).renderingMode(.template) }
            }
        } label: {
            if isLeaving { Spinner() } else { Avatar(name: session.account.name, address: session.account.image, size: 26).clipShape(.circle).frame(width: 40, height: 36) }
        }
        .accessibilityLabel(words("accountMenu", ["name": .text(session.account.name)]))
        .dialog(isPresented: $isAsking) {
            ConfirmDialog(
                title: words("signOutLosesTitle"), description: words("signOutLosesDescription", ["count": .count(store.waitingCount)]),
                confirmLabel: words("logout"), onConfirm: signOut)
        }
    }

    private func signOut() {
        isLeaving = true
        Task {
            do { try await model.signOut() } catch { toasts.fail(words("signOutFailed")) }
            isLeaving = false
        }
    }
}

private struct FooterIcon: View {
    let icon: IconName

    var body: some View {
        Hovering { isHovered in
            Icon(icon, size: 14)
                .foregroundStyle(isHovered ? Tone.onSidebarAccent : .sidebarInk)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(isHovered ? .sidebarAccent : Tone.clear)
                .contentShape(.rect)
        }
    }
}

/// The picture of somebody, or the first letter of their name.
struct Avatar: View {
    let name: String
    let address: String?
    var size: Double = 20

    var body: some View {
        AsyncImage(url: address.flatMap(URL.init)) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Text(verbatim: String(name.prefix(1)).uppercased()).text(.xxs, .medium).foregroundStyle(.mutedInk)
                .frame(width: size, height: size).background(.muted)
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 2))
        .accessibilityHidden(true)
    }
}
