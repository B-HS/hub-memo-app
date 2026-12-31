#if os(macOS)
    import MemoKit
    import ServiceManagement
    import SwiftUI

    /// The memos in the menu bar of the Mac.
    struct MemoMenuBar: Scene {
        private static let recentCount = 7

        let model: AppModel
        @AppStorage(DeviceKey.hidesMenuBar) private var isHidden = false

        var body: some Scene {
            MenuBarExtra(isInserted: Binding { !isHidden && !Sample.isAsked } set: { isHidden = !$0 }) {
                let words = Words(model.language)
                Button("\(words("quickNote"))\(keys(.quickNote))") { QuickPanel.toggle(.quickNote, model) }
                Button("\(words("search"))\(keys(.search))") { QuickPanel.toggle(.search, model) }
                if case .signedIn(let session) = model.phase {
                    let recent = session.recentPages.lazy.compactMap { session.store.pages[$0] }.filter { $0.trashedAt == nil }.prefix(Self.recentCount)
                    if !recent.isEmpty {
                        Divider()
                        ForEach(Array(recent)) { page in Button(words.name(of: page)) { AppLink.open(page.route()) } }
                    }
                }
                Divider()
                Button(words("app.menuBar.open")) { QuickPanel.openApp() }
                Button(words("app.menuBar.quit")) { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "note.text").accessibilityLabel(Words(model.language)("quickNote"))
            }
        }

        private func keys(_ act: HotKeyAct) -> String { act.keys.map { "  \($0.shown)" } ?? "" }
    }

    /// What this Mac does outside of the windows of the app.
    struct MacSettings: View {
        @AppStorage(DeviceKey.hidesMenuBar) private var isHidden = false
        @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
        @Environment(Toasts.self) private var toasts
        @Environment(\.words) private var words

        var body: some View {
            SectionBar(words("app.menuBar.section"))
            SettingSwitch(words("app.menuBar.show"), hint: words("app.menuBar.showHint"), isOn: !isHidden) { isHidden = !$0 }
            SettingsLine(words("app.menuBar.quickNote"), hint: words("app.menuBar.quickNoteHint")) { HotKeyField(words("app.menuBar.quickNote"), act: .quickNote) }
            SettingsLine(words("app.menuBar.search"), hint: words("app.menuBar.searchHint")) { HotKeyField(words("app.menuBar.search"), act: .search) }
            SettingSwitch(words("app.menuBar.login"), hint: words("app.menuBar.loginHint"), isOn: opensAtLogin) { isOn in
                do { if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { toasts.fail(words("app.menuBar.loginFailed")) }
                opensAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }

    /// Takes text that the user has chosen in another app, from the services menu there.
    final class ServiceProvider: NSObject {
        @objc func addToMemo(_ board: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
            let text = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return }
            Task { await Self.keep(text) }
        }

        /// Without a connection it waits on this device, as what comes from the share sheet.
        private static func keep(_ text: String) async {
            let handoff = Handoff(text: text)
            do { try handoff.write() } catch { return Log.error("받은 글을 적어 두지 못했다", error) }
            guard case .signedIn(let session)? = AppModel.current?.phase else { return }
            guard (try? await session.hub.write(QuickNote(id: handoff.id, text: text))) != nil else { return }
            handoff.remove()
            await session.store.sync()
        }
    }
#endif
