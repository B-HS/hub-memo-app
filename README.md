<div align="center">

<img src="docs/assets/app-icon.svg" alt="Memo icon" width="96" />

# Memo

**Native notes and databases for macOS and iPhone. A Rust engine holds the text, SwiftUI draws it, and everything works offline.**

[Web version](https://memo.gumyo.net) · [Features](#features) · [Install](#install) · [Command line](#command-line) · [Shortcuts](#keyboard-shortcuts) · [Architecture](#architecture) · [Development](#development)

</div>

![Memo on the Mac with the sidebar, the list and a memo open](docs/assets/screenshot-mac.png)

Memo is the Apple app of [memo.gumyo.net](https://memo.gumyo.net), a block editor with databases in the spirit of Notion and the speed of Apple Notes. Every memo is a [Yjs](https://github.com/yjs/yjs) document stored on the device first. You can write without a connection, and edits made in two places are merged when they meet.

Letters go through the text view of the system, so Korean and Japanese input, dictation and autocorrection behave as in any other app. A web view appears in two places only: to draw formulas and diagrams, and to play embedded videos.

![Memo on the iPhone: first screen, the floating button, a memo, a board and the calendar](docs/assets/screenshot-iphone.png)

## Features

**Writing**

- Headings, lists, tasks, toggles, callouts, columns, tabs, tables, code, quotes, synced blocks, formulas, Mermaid diagrams and graphs of functions
- A `/` menu, Markdown signs as you type, and sums: a line that ends with `=` shows its answer
- Photos, video, audio, PDF and drawings in the text, with marks on photos and PDF pages
- Tags, smart folders, backlinks, templates, covers and icons
- Edit history that compares two versions and brings one back

**Databases**

- Table, board, list, gallery, calendar, timeline, chart, feed, form and dashboard
- Filters, sorting, groups, totals, relations, rollups and formulas
- Automations, buttons, sprints, and CSV in both directions
- A database inside of a memo, with views of its own

**Together**

- Sharing with people or by link, with roles
- Comments, suggested edits, mentions, and the cursors of others
- Publishing a memo to the web

**Capture**

- Recordings that are written down and summed up. The device does the transcription by itself where it knows the language, and asks before anything is sent elsewhere
- Document scanning, and search for the words in pictures
- Share sheet, quick note, widgets, Control Center, Shortcuts, and on the Mac a menu bar item and the Services menu

**AI**

- Questions about your memos, with the sources of each answer
- Help with writing, and AI that fills in the properties of a database
- A model on your own Mac through a local server, with its key in the Keychain
- An MCP address for Claude Code, Codex and other tools

**Privacy**

- Locked memos are encrypted on the device with AES-GCM. The server cannot read them, and Face ID or Touch ID opens them
- Links open web pages, mail and phone numbers only, never another program

**Import and export**

- Notion, Evernote, Markdown, HTML, Word, PDF and RTF in
- On the Mac, all of Apple Notes with its folders, pictures, tables and checklists. The original notes are only read, and another run brings only what is new
- Markdown or HTML in a ZIP file out, and printing

The whole app is in English, 한국어 and 日本語.

## Install

There is no public download. The iPhone app is signed for registered devices only, and both apps are handed out through the settings of the web version. Everyone else can use [memo.gumyo.net](https://memo.gumyo.net) in a browser or [build the app](#development).

Memo needs macOS 15 or iOS 18. You sign in with GitHub or Google.

## Command line

`memo` reads and changes memos from a shell, and speaks Markdown and JSON. It runs on macOS, Linux and Windows. Download it from [Releases](https://github.com/B-HS/hub-memo-app/releases/latest), or build it with `cargo install --path cli`.

```sh
memo login < token.txt              # a token from gumyo.net, kept in the keychain of the system
memo search release plan
memo read <id> --outline
echo "- [ ] Eggs" | memo append <id>
memo replace <id> --find milk --with "oat milk" --dry-run
```

`memo guide` prints the manual, and `memo guide --skill` prints it as a skill for coding agents. Both are in Korean.

## Keyboard shortcuts

| Key       | Action                                 |
| --------- | -------------------------------------- |
| ⌥N        | New memo                               |
| ⌥⇧N       | Quick note                             |
| ⌘⇧N       | New folder                             |
| ⌘K        | Search everything                      |
| ⌘F        | Find in the memo (⌘⇧F on iPhone)       |
| ⌘J        | Ask AI                                 |
| ⌘B        | Toggle sidebar                         |
| ⌘[ / ⌘]   | Go back / go forward                   |
| ⌘N        | New window                             |
| ⌥⌘T       | Keep the window on top                 |
| ⌃⌥N / ⌃⌥K | Quick note / search from any other app |

The last two can be changed in Settings.

## Architecture

| Path | Contents |
| --- | --- |
| `core/` | The text engine in Rust. It reads a Yjs document as lines and blocks, applies edits, and converts HTML and Markdown. The apps reach it through UniFFI |
| `apple/MemoKit` | Storage (SQLite), sync, permissions, databases, encryption and imports in Swift, without any interface. It is built and tested on Linux as well |
| `apple/Memo` | The SwiftUI app and its editor on TextKit 2 |
| `apple/MemoWidgets`, `apple/MemoShare`, `apple/Shared` | Widgets, the share sheet, and what they have in common with the app |
| `cli/` | The `memo` command in Rust |
| `docs/` | Decisions and progress (Korean), starting at [docs/memory/app.md](docs/memory/app.md) |

The server is [b-hub](https://github.com/B-HS/b-hub) and the web version lives in [gumyo.net](https://github.com/B-HS/gumyo.net). The look follows [Sharpening](https://github.com/B-HS/Sharpening).

## Development

You need a Mac with Xcode 27 and [Rust](https://rustup.rs).

```sh
rustup target add aarch64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim
apple/scripts/local.sh core               # once, and after every change in core/
apple/scripts/local.sh mac -sample YES    # the Mac app with sample memos, no account needed
apple/scripts/local.sh phone -sample YES  # the same in the iPhone simulator
```

An app started without `-sample YES` works on your real memos once you are signed in.

These are the checks. CI runs the first three for every pull request, and the last two need a Mac:

```sh
cargo fmt --check && cargo clippy --all-targets --locked -- -D warnings
cargo test --locked
apple/scripts/local.sh kit
apple/scripts/local.sh test
apple/scripts/local.sh test-phone
```

A tag such as `app-v1.1.0` builds, signs and hands out both apps ([docs/release-app.md](docs/release-app.md), Korean). Tags without `app-` belong to the `memo` command.

## License

[MIT](LICENSE). Bundled work of others keeps its own license: [Pretendard](apple/Memo/Resources/Fonts/OFL-Pretendard.txt) and [JetBrains Mono](apple/Memo/Resources/Fonts/OFL-JetBrainsMono.txt) (OFL), [Lucide](apple/Memo/Resources/lucide-license.txt) (ISC), [KaTeX](apple/Memo/Resources/Art/katex-license.txt) and [Mermaid](apple/Memo/Resources/Art/mermaid-license.txt) (MIT).
