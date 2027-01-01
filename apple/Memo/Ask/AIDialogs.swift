import MemoKit
import SwiftUI

/// The AIs that can answer: those that the hub reaches for the user, and on a Mac one on this computer. Codex takes a login, which the web asks for.
struct AIConnections: View {
    @AskTools private var tools
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    private var room: AskRoom { session.asks }

    var body: some View {
        VStack(spacing: 0) {
            if let providers = room.providers {
                ForEach(AIProvider.Name.allCases, id: \.self) { provider in
                    let connection = providers.first { $0.provider == provider }
                    line(
                        provider.title, words("aiStatus.\(connection?.status.rawValue ?? "none")"), isBad: connection?.status == .needsKey,
                        connect: connection == nil || connection?.status == .needsKey
                            ? { if provider.takesKey { navigator.dialog = .connectAI(provider) } else { openURL(AskCommands.connections) } } : nil,
                        isOutside: !provider.takesKey, actions: connection.map(actions) ?? [])
                }
                #if os(macOS)
                    line(
                        words("aiLocal"), room.localModel.map { "\($0.modelId) · \($0.address)" } ?? words("aiLocalHint"),
                        connect: room.localModel == nil ? { navigator.dialog = .localAI } : nil,
                        actions: room.localModel == nil ? [] : [MenuAction("change", words("aiLocalChange"), .pencilLine) { navigator.dialog = .localAI }])
                #endif
            } else if room.hasMissedProviders {
                EmptyBox(words("aiLoadFailed"), description: words("publishLoadFailedDescription"), icon: .cloudOff) {
                    BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await room.readProviders(isFresh: true) } }
                }
            } else {
                RowSkeleton(count: AIProvider.Name.allCases.count)
            }
        }
        .task { await room.readProviders(isFresh: true) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("ai"))
    }

    private func actions(_ connection: AIProvider) -> [MenuAction] {
        var actions: [MenuAction] = []
        if connection.provider.takesKey { actions.append(MenuAction("renew", words("aiRenewKey"), .keyRound) { navigator.dialog = .connectAI(connection.provider) }) }
        switch connection.status {
        case .active: actions.append(MenuAction("pause", words("aiPause"), .pause) { tools.setStatus(of: connection, isActive: false) })
        case .disabled: actions.append(MenuAction("resume", words("aiResume"), .play) { tools.setStatus(of: connection, isActive: true) })
        case .needsKey: break
        }
        return actions + [MenuAction("disconnect", words("aiDisconnect"), .unplug, isDestructive: true) { navigator.dialog = .disconnectAI(connection) }]
    }

    private func line(_ name: String, _ state: String, isBad: Bool = false, connect: (() -> Void)?, isOutside: Bool = false, actions: [MenuAction]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name).text(.xs, .medium).lineLimit(1)
                    Text(verbatim: state).text(.xxs).foregroundStyle(isBad ? Tone.destructive : .mutedInk).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let connect {
                    BoxButton(words("aiConnect"), icon: isOutside ? .externalLink : nil, look: .outline, size: .sm, action: connect)
                        .accessibilityLabel(words("aiConnectName", ["name": .text(name)]))
                }
                if !actions.isEmpty {
                    BoxMenu { MenuRows(actions: actions) } label: { isOpen in BarIconFace(.ellipsis, line: .none, isOpen: isOpen, width: 28).frame(height: 28) }
                        .accessibilityLabel(words("aiMenu", ["name": .text(name)]))
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .frame(height: BarHeight.row - 1)
            Hairline()
        }
        .background(.card)
    }
}

/// Which AI answers, and whether the memos are also found by their meaning.
struct AISettings: View {
    @State private var index: IndexSettings?
    @State private var hasFailed = false
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        SectionBar(words("ai"))
        AIConnections()
        SectionBar(words("index"))
        Group {
            if let index { settings(index) } else if hasFailed {
                EmptyBox(words("indexFailed"), description: words("publishLoadFailedDescription"), icon: .cloudOff) {
                    BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await read() } }
                }
            } else {
                RowSkeleton(count: 1)
            }
        }
        .task(id: navigator.dialogNumber) { await read() }
    }

    private func read() async {
        hasFailed = false
        do { index = try await session.hub.readIndexSettings() } catch { hasFailed = !Task.isCancelled }
    }

    @ViewBuilder private func settings(_ index: IndexSettings) -> some View {
        let isOn = index.indexer != nil
        SettingSwitch(words("indexSwitch"), hint: words("indexHint"), isOn: isOn) { _ in navigator.dialog = .indexing(!isOn) }
        if isOn {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    LabeledProgress(
                        label: words("indexProgress"), value: Double(index.indexedPageCount), total: Double(index.pageCount),
                        text: words("indexCount", ["count": .text(index.pageCount.formatted()), "done": .text(index.indexedPageCount.formatted())]))
                    Text(verbatim: index.serverSeenAt.map { words("indexSeenAt", ["time": .text(Moment.whole($0))]) } ?? words("indexNeverSeen"))
                        .text(.xxs, lineHeight: 16).monospacedDigit().foregroundStyle(.mutedInk)
                }
                .padding(.horizontal, Hand.side)
                .padding(.vertical, 12)
                Hairline()
            }
            .background(.card)
        }
    }
}

/// How far something is.
struct LabeledProgress: View {
    let label: String
    let value: Double
    let total: Double
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(verbatim: label).text(.xs, .medium)
                Spacer(minLength: 8)
                Text(verbatim: text).text(.xxs).monospacedDigit().foregroundStyle(.mutedInk)
            }
            Rectangle().fill(.muted).frame(height: 4).overlay(alignment: .leading) {
                GeometryReader { place in Rectangle().fill(.ink).frame(width: total > 0 ? place.size.width * min(1, value / total) : 0) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(text)
    }
}

/// Gives the hub a key for an AI, or another one in its place. The app keeps it nowhere.
struct ConnectAIDialog: View {
    private static let maxKey = 512

    let provider: AIProvider.Name
    @State private var key = ""
    @State private var error: String?
    @Environment(MemoSession.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    private var trimmed: String { String(key.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxKey)) }

    var body: some View {
        SubmitDialog(
            title: words("aiConnectName", ["name": .text(provider.title)]), description: words("aiConnectDescription"), submitLabel: words("aiConnect"),
            canSubmit: !trimmed.isEmpty
        ) {
            error = nil
            do {
                try await session.asks.connect(provider, key: trimmed)
                toasts.show(Toast(text: words("aiConnected"), kind: .success))
                return true
            } catch {
                self.error = words.trouble(withAI: error)
                return false
            }
        } content: {
            FormField(words("aiKey"), hint: words("aiKeyHint"), error: error) { TextBox(label: words("aiKey"), text: $key, isSecret: true, hasError: error != nil) }.padding(16)
        }
    }
}

/// Lets a model on this computer answer. Its address and key stay on this Mac.
struct LocalAIDialog: View {
    @State private var address: String
    @State private var key: String
    @State private var models: [String]
    @State private var modelId: String
    @State private var isChecking = false
    @State private var error: String?
    private let isKnown: Bool
    @Environment(MemoSession.self) private var session
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    init(model: LocalModel?) {
        isKnown = model != nil
        _address = State(initialValue: model?.address ?? LocalModel.example)
        _key = State(initialValue: model?.key ?? "")
        _models = State(initialValue: model.map { [$0.modelId] } ?? [])
        _modelId = State(initialValue: model?.modelId ?? "")
    }

    private var server: LocalModel? { LocalModel.read(address: address).map { LocalModel(address: $0, key: key.trimmingCharacters(in: .whitespacesAndNewlines), modelId: modelId) } }

    var body: some View {
        SubmitDialog(
            title: words("aiLocal"), description: words("app.aiLocalDescription"), submitLabel: words("aiLocalSubmit"), canSubmit: server != nil && !modelId.isEmpty
        ) {
            session.setLocalModel(server)
            return true
        } content: {
            VStack(alignment: .leading, spacing: 20) {
                FormField(words("aiLocalAddress"), hint: words("aiLocalAddressHint"), error: error) {
                    TextBox(label: words("aiLocalAddress"), text: $address, hasError: error != nil)
                }
                FormField("\(words("aiKey")) (\(words("optional")))") { TextBox(label: words("aiKey"), text: $key, isSecret: true) }
                HStack(spacing: 8) {
                    BoxButton(words(isChecking ? "aiLocalChecking" : "aiLocalCheck"), look: .outline, isBusy: isChecking, action: check)
                    if isKnown {
                        BoxButton(words("aiLocalRemove"), look: .ghost) {
                            session.setLocalModel(nil)
                            dismiss()
                        }
                    }
                }
                if !models.isEmpty {
                    FormField(words("askModel")) { OptionBox(label: words("askModel"), options: models.map { ($0, $0) }, value: modelId) { modelId = $0 } }
                }
            }
            .padding(16)
        }
        .onChange(of: address + "\n" + key) { (models, modelId, error) = ([], "", nil) }
    }

    private func check() {
        guard let server else { return error = words("aiLocalAddressRefused") }
        (isChecking, error) = (true, nil)
        Task {
            do {
                let found = try await server.readModels()
                models = found
                modelId = found.contains(modelId) ? modelId : found.first ?? ""
                if found.isEmpty { error = words("aiLocalNoModels") }
            } catch { self.error = words.trouble(withAI: error) }
            isChecking = false
        }
    }
}

/// Asks before the memos go to the index server, or before what it has made is deleted.
struct IndexDialog: View {
    let isStart: Bool
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        ConfirmDialog(
            title: words(isStart ? "indexStartTitle" : "indexStopTitle"), description: words(isStart ? "indexStartDescription" : "indexStopDescription"),
            confirmLabel: words(isStart ? "indexStart" : "indexStop"), isDestructive: !isStart
        ) {
            Task {
                do { _ = try await session.hub.setIndexing(isStart) } catch { toasts.fail(words.trouble(withAI: error)) }
                // The settings read again what the hub does now.
                navigator.dialog = nil
            }
        }
    }
}
