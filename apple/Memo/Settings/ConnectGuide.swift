import MemoKit
import SwiftUI

/// Says how an AI app outside gets to the memos. The token is made elsewhere and never comes here.
struct ConnectGuide: View {
    private enum App: String, CaseIterable { case claudeCode, codex, vscode, other }

    /// What the hub lets a token do with the memos, and the tools that an app gets with it.
    private static let rights: [(name: String, tools: [String])] = [
        ("read", ["search_memos", "find_passages", "list_memos", "list_tags", "read_memo", "read_database", "query_rows"]),
        (
            "write",
            [
                "create_memo", "write_quick_note", "append_to_memo", "replace_in_memo", "rewrite_memo", "update_memo", "move_memo", "set_values",
                "restore_memo",
            ]
        ),
        ("delete", ["trash_memo"]),
    ]
    private static let address = "https://api.gumyo.net/api/memo/mcp"

    @State private var app = App.claudeCode
    @Environment(Toasts.self) private var toasts
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            hint("connectGuide.description")
            VStack(alignment: .leading, spacing: 10) {
                heading("connectGuide.makeToken")
                hint("connectGuide.makeTokenHint")
                VStack(spacing: 0) { ForEach(Self.rights, id: \.name) { right in row(right.name, right.tools) } }
                    .overlay { Rectangle().strokeBorder(.border) }
                BoxButton(words("connectGuide.openTokens"), icon: .externalLink, look: .outline, size: .sm) { openURL(DeveloperSettings.tokens) }
            }
            VStack(alignment: .leading, spacing: 10) {
                heading("connectGuide.addServer")
                Segments(
                    label: words("connectGuide.app"), options: App.allCases.map { ($0, .text(words("connectGuide.appName.\($0.rawValue)"))) }, value: app
                ) { app = $0 }
                hint("connectGuide.appHint.\(app.rawValue)")
                code(snippet, words("connectGuide.appName.\(app.rawValue)"))
            }
            VStack(alignment: .leading, spacing: 10) {
                heading("connectGuide.address")
                hint("connectGuide.addressHint")
                code(Self.address, words("connectGuide.address"))
            }
        }
        .padding(14)
        .frame(maxWidth: 672, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func heading(_ key: String) -> some View {
        Text(verbatim: words(key)).text(.xs, .medium, lineHeight: 16).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
    }

    private func hint(_ key: String) -> some View { Text(verbatim: words(key)).text(.xs, lineHeight: 19.5).foregroundStyle(.mutedInk) }

    private func row(_ name: String, _ tools: [String]) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text(verbatim: words("connectGuide.right.\(name)")).text(.xs, .medium, lineHeight: 20).foregroundStyle(.ink).frame(width: 80, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: words("connectGuide.rightHint.\(name)")).text(.xs, lineHeight: 20)
                    Text(verbatim: tools.joined(separator: ", ")).text(.xxs, .regular, .mono, lineHeight: 16)
                }
                .foregroundStyle(.mutedInk)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            if name != Self.rights.last?.name { Hairline() }
        }
    }

    private func code(_ text: String, _ name: String) -> some View {
        VStack(spacing: 0) {
            ThinScroll(.horizontal) {
                Text(verbatim: text).text(.xs, .regular, .mono, lineHeight: 20).foregroundStyle(.ink).textSelection(.enabled).fixedSize().padding(.horizontal, 12)
                    .padding(.vertical, 10)
            }
            .accessibilityLabel(name)
            Hairline()
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                BoxButton(words("connectGuide.copy"), icon: .copy, look: .ghost, size: .sm) {
                    Clipboard.copy(text)
                    toasts.show(Toast(text: words("connectGuide.copied"), kind: .success))
                }
            }
            .padding(6)
        }
        .background(.muted.faded(0.3))
        .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
    }

    /// What has to be written into the app.
    private var snippet: String {
        let token = words("connectGuide.token")
        return switch app {
        case .claudeCode: "claude mcp add --transport http memo \(Self.address) --header \"Authorization: Bearer \(token)\""
        case .codex: "[mcp_servers.memo]\nurl = \"\(Self.address)\"\nbearer_token_env_var = \"MEMO_API_TOKEN\""
        case .vscode:
            """
            {
              "inputs": [
                {
                  "type": "promptString",
                  "id": "memo-token",
                  "description": "\(token)",
                  "password": true
                }
              ],
              "servers": {
                "memo": {
                  "type": "http",
                  "url": "\(Self.address)",
                  "headers": {
                    "Authorization": "Bearer ${input:memo-token}"
                  }
                }
              }
            }
            """
        case .other:
            """
            {
              "mcpServers": {
                "memo": {
                  "url": "\(Self.address)",
                  "headers": {
                    "Authorization": "Bearer \(token)"
                  }
                }
              }
            }
            """
        }
    }
}
