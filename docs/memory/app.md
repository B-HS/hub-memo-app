# macOS 와 iOS 앱

## 정한 것

| 항목 | 결정 | 근거 |
| --- | --- | --- |
| 만드는 방법 | Swift 네이티브. macOS 와 iOS 만 | 사용자 결정 2026-12-31. Tauri 2 와 Android 를 대신한다 |
| 모양 | 웹의 Sharpening 디자인과 같게 | 사용자 결정 2026-12-31 |
| 배포 | iPhone 은 Ad Hoc, Mac 은 Developer ID | 사용자 결정 2026-12-31. App Store 와 TestFlight 를 쓰지 않는다 |
| 위치와 날씨 | 관리자 계정만. WeatherKit, Core Location, MapKit | 사용자 결정 2026-12-31 |
| 가장 낮은 버전 | iOS 18, macOS 15 | TextKit 2 와 `@Observable` 을 우회 없이 쓴다 |

## 구조

| 층 | 언어 | 맡은 일 |
| --- | --- | --- |
| `core/` | Rust | 본문(Yjs 문서)을 줄의 목록으로 읽고, 줄 단위의 편집을 문서에 쓴다. 웹의 편집기와 같은 문서를 만든다 |
| `apple/MemoKit` | Swift, Foundation 만 | 기기의 저장소(SQLite), hub 와 맞추기, 주소, 권한, 정렬, 화면의 글. Linux 에서도 빌드하고 시험한다 |
| `apple/Memo` | SwiftUI, TextKit 2 | 화면 |

- 본문은 `yrs` 로 다룬다. 웹이 Yjs 를 쓰므로 여러 기기가 같은 글을 동시에 고쳐도 합쳐진다.
- Rust 와 Swift 사이는 UniFFI 가 만든 코드가 잇는다. 만든 코드와 `MemoCoreFFI.xcframework` 는 커밋하지 않고 `apple/scripts/` 로 만든다.
- 기기에서 고친 것은 먼저 저장소에 들어가고 그다음 hub 로 간다. 인터넷이 없으면 저장소에 남았다가 이어지면 간다.
- 화면의 글은 웹의 `messages/*/memo.json` 을 그대로 옮긴 `Words/*.json` 이고, 앱에만 있는 글은 `Words/app-*.json` 에 둔다.
- 아이콘은 `apple/scripts/icons.txt` 에 이름을 더하고 `node apple/scripts/icons.mjs <lucide-react 폴더>` 로 만든다.

## 편집기

- 글자는 시스템의 텍스트 뷰(NSTextView, UITextView)가 먼저 받는다. 한글 조합, 자동 완성, 받아쓰기가 다른 앱과 똑같이 된다. 조합이 끝난 글자만 `core` 로 간다.
- 줄이 바뀌는 일(엔터, 백스페이스로 합치기, 목록, 제목)은 `core` 가 먼저 하고 화면은 그 결과를 보여 준다.
- 줄마다 `LineFragment` 하나가 상자, 목록 표시, 체크 상자를 그린다. 보이는 줄만 그린다.
- 웹과 다른 점: 고른 범위가 표나 단의 안과 밖에 걸칠 수 없다. 긴 코드 줄은 옆으로 넘기지 않고 줄을 바꾼다.

- 붙여 넣은 글은 블록, 파일, 주소, HTML, Markdown 표시, 글의 순서로 알아본다. HTML 은 `core/src/html.rs` 가 웹의 편집기와 같은 규칙으로 읽고 쓴다. 복사할 때는 글, HTML, 블록을 함께 놓는다.
- 블록은 `BlockSlots` 가 글이 비워 둔 자리에 얹은 SwiftUI 화면이다. 표의 칸, 단, 탭, 토글 안의 글도 같은 편집기다.
- 수식, 다이어그램, 동영상 삽입만 작은 웹 화면으로 그린다. 시스템에 LaTeX 와 Mermaid 를 그리는 기능이 없어서 웹과 같은 라이브러리를 쓴다.

## 데이터베이스

- 거르기, 정렬, 묶기, 계산, 차트의 규칙은 `MemoKit/Database` 에 있고 웹과 같은 답을 낸다. 시험도 웹의 것과 같은 값을 쓴다. 화면은 `ShownView` 하나를 받아 행과 할 수 있는 일을 안다.
- 롤업과 수식은 hub 가 계산한다. 앱은 마지막 답을 기기에 남겨 두고(`SeenSources`), 고친 것이 모두 hub 로 간 뒤에 다시 묻는다.
- 행의 값은 메모처럼 기기에 먼저 들어간다. 속성, 보기, 양식처럼 데이터베이스를 만드는 일은 인터넷이 있어야 된다.
- 데이터베이스는 목록 자리까지 쓴다. 행은 창이 1024 보다 넓으면 옆에, 아니면 그 자리에 열린다.
- 표와 타임라인은 가로와 세로로 함께 움직이는 `PlaneScroll` 위에 있고, 보이는 행만 그린다.
- 글 안의 데이터베이스(`EmbeddedDatabase`)는 자기 보기를 따로 가진다. 높이는 행 수로 정하고 448 을 넘지 않는다.
- 지도 보기는 관리자에게만 보인다.

## 창

- 사이드바는 닫혀도 아이콘이 제자리에 있고 이름만 잘린다. 웹의 Sharpening 1.2.1 과 같다. 닫힌 폭은 48 이고, Mac 에서는 창 단추가 놓이도록 위의 막대가 그 위까지 이어진다.
- Option 을 누른 채 메모를 열면 지금 메모 옆이나 가운데의 창에 열린다(`Peek`). Mac 에서는 새 창으로도 연다.
- 인쇄는 메모를 종이 폭으로 한 번 더 놓고 PDF 로 만든다(`PagePrinter`). 글자는 글자로, 블록은 그림으로 들어가고 누르는 단추는 빠진다.

## 견본

개발용 빌드에 `-sample YES` 을 주면 메모리에만 있는 hub 로 견본 메모를 연다. CI 는 이것으로 화면 사진을 찍는다(`apple/scripts/pictures.sh`). 배포용 빌드에는 들어가지 않는다.

## CI

- macOS 러너는 Linux 의 열 배쯤 비싸다. PR 에서는 두 플랫폼의 빌드와 Mac 의 시험만 하고, `ci/` 로 시작하는 브랜치에 올리면 시뮬레이터의 시험과 화면 사진까지 한다.
- 사진은 `Print the pictures` 의 기록에 base64 로 남는다.
- `MemoKit` 의 시험은 Linux 에서 한다. Apple 의 SDK 는 Mac 밖에서 쓸 수 없으므로 화면 코드는 Mac 러너에서만 빌드한다.
