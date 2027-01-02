# macOS 와 iOS 앱

## 정한 것

| 항목 | 결정 | 근거 |
| --- | --- | --- |
| 만드는 방법 | Swift 네이티브. macOS 와 iOS 만 | 사용자 결정 2026-12-31. Tauri 2 와 Android 를 대신한다 |
| 모양 | 웹의 Sharpening 디자인과 같게. iPhone 은 2027-01-01 부터 아래 줄을 따른다 | 사용자 결정 2026-12-31 |
| iPhone 의 모양 | 위는 iOS 의 내비게이션, 아래 막대 대신 오른쪽 아래의 떠 있는 단추(행동이 여럿이면 위로 펼침), 적거나 볼 것이 있는 대화상자와 서랍은 시트, 고르기만 하는 결정은 시스템의 알림창. 목록과 본문은 그대로 | 사용자 결정 2027-01-01. 규칙은 Sharpening 레포의 `docs/ios/RULES.md` |
| 배포 | iPhone 은 Ad Hoc, Mac 은 Developer ID | 사용자 결정 2026-12-31. App Store 와 TestFlight 를 쓰지 않는다 |
| 위치와 날씨 | 관리자 계정만. WeatherKit, Core Location, MapKit | 사용자 결정 2026-12-31 |
| 가장 낮은 버전 | iOS 18, macOS 15 | TextKit 2 와 `@Observable` 을 우회 없이 쓴다 |

## 구조

| 층 | 언어 | 맡은 일 |
| --- | --- | --- |
| `core/` | Rust | 본문(Yjs 문서)을 줄의 목록으로 읽고, 줄 단위의 편집을 문서에 쓴다. 웹의 편집기와 같은 문서를 만든다 |
| `apple/MemoKit` | Swift, Foundation 만 | 기기의 저장소(SQLite), hub 와 맞추기, 주소, 권한, 정렬, 화면의 글. Linux 에서도 빌드하고 시험한다 |
| `apple/Memo` | SwiftUI, TextKit 2 | 화면 |

- iPhone 의 뼈대는 `Shell/PhoneBars.swift`(`PhoneFrame`, `FloatingMenu`)와 `Design/Floating.swift` 의 `PhoneSheet` 이다. 같은 막대의 칸(`BarButton` 들)이 `barPlace` 에 따라 막대, 내비게이션, 떠 있는 단추의 모양으로 그려진다. Mac 과 iPad 는 바뀌지 않는다.
- 지우기처럼 대답만 하면 되는 것은 `Design/SystemQuestion.swift` 가 시스템의 알림창으로 묻는다. `ConfirmDialog` 를 쓰면 iPhone 에서는 저절로 그렇게 된다.
- iPhone 의 크기는 `Hand`, `BarHeight`, `TextSize.shown`, `ButtonSize` 에서 정한다. 화면에 숫자로 적지 않는다.
- iPhone 의 글자는 아직 시스템의 글자 크기 설정을 따라 커지지 않는다.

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

## 함께 쓰기와 다른 앱

- 공유, 댓글, 게시, 자동화, 웹훅은 hub 가 정하므로 인터넷이 있어야 된다. 각각 방 하나(`SharingRoom`, `PageThreads`, `AutomationRoom`, `WebhookRoom`)가 마지막 답을 들고 있다.
- 다른 사람이 있는 곳은 줄 이름과 글자 자리로 주고받는다(`Presence`). 화면에 그리는 일은 편집기가 한다.
- 메모를 볼 수 있는 사람은 `withPeople(of:)` 로 안쪽 화면에 준다. 혼자 보는 메모는 hub 에 묻지 않는다.
- AI 답은 조각으로 온다(`HubStream`). 이 Mac 에서 도는 모델은 앱이 직접 묻고, 키는 키체인에 둔다.
- 캘린더의 일정은 기존 캘린더에만 있다. 마지막으로 본 열두 기간은 기기에 남겨 인터넷이 없어도 보인다. 여러 화면이 같은 기간을 물으면 요청 하나를 같이 기다린다(`CalendarRoom`).
- 메일, 파일, 트렌드 글, 일정과 메모의 연결은 `ConnectionRoom` 이 맡는다. 블로그 초안은 관리자에게만 보인다.
- 발표는 구분선에서 글을 나눈다(`Body.slides`). 첫 장에는 제목이 온다.

## 가져오기와 내보내기

- 계획(`ImportPlan`)은 아무것도 보내지 않고 파일만 읽어 순서와 이름을 정한다. 같은 파일과 `seed` 는 늘 같은 id 를 내므로, 끊긴 뒤 이어서 보내도 두 번 들어가지 않는다.
- 고른 파일은 복사해 끝날 때까지 기기에 둔다. 앱을 껐다 켜면 `ImportRoom.restore` 가 찾는다.
- ZIP, HTML, Markdown 의 주소 찾기는 `core` 가 하고, Word 와 Evernote 는 `MemoKit` 이 읽는다. PDF 의 줄은 PDFKit 이 준다.
- 큰 파일은 메모리에 올리지 않고 묶음에서 바로 파일로 푼다.
- 붙인 파일이 그림이 아니면 본문을 만든 뒤에 블록을 넣는다. hub 는 이것을 오늘 고친 것으로 보므로, 본문 없이 한 번 더 보내 원래의 시각을 되돌린다.
- `zip` 9.10.1 을 쓴다. Apple 의 압축 기능은 ZIP 의 목록을 읽지 못하고 Linux 의 시험에서 쓸 수 없다.

### Apple 메모

사용자 결정(2027-01-03): Mac 앱이 메모 앱의 메모를 읽어 옮긴다. 원본은 읽기만 한다. 다시 실행하면 새로 생긴 메모만 더하고 이미 가져온 것은 건드리지 않는다. 최근 삭제한 항목은 가져오지 않는다.

- 메모 앱의 폴더(`~/Library/Group Containers/group.com.apple.notes`)는 시스템이 막는다. 사용자가 열기 창에서 그 폴더를 허용하면 창을 닫을 때까지만 읽는다.
- `NoteStore.sqlite` 와 아직 합쳐지지 않은 기록(`-wal`)을 복사해 복사본만 연다. 복사하는 동안 메모 앱이 쓰면 다시 복사한다. 복사본은 창을 닫을 때 지우고, 앱이 중간에 꺼져 남은 것은 다음에 켤 때 지운다.
- 읽는 일은 `MemoKit/Transfer/AppleNotes` 가 한다. 메모를 Markdown 과 첨부로 바꿔 다른 가져오기와 같은 길(`ImportPlan`)로 보낸다.

| 파일 | 맡은 일 |
| --- | --- |
| `NotesStore` | 데이터베이스의 표 |
| `NotesText`, `NotesObjects`, `WireMessage` | 본문과 표의 이진 형식 |
| `NotesBlocks` | 본문을 메모의 블록으로 |
| `NotesFiles` | 첨부가 있는 곳 |
| `NotesPacker`, `NotesLibrary` | 폴더를 세고, 고른 것을 파일로 쓰기 |

- id 는 사용자와 메모 앱의 번호로 만든다. 메모 앱에서 이름이나 폴더를 바꿔도 같은 메모로 알아본다. 이 앱에 있으면(휴지통 포함) 이미 가져온 것이다. 완전히 지운 것은 다시 온다.
- 한 표에 여러 종류가 있고 이름이 같은 열에는 번호가 붙는다(`ZTITLE1`, `ZTITLE2`). 번호는 macOS 마다 다르므로 번호를 적지 않고 같은 이름의 열을 모두 본다.
- 길이는 UTF-16 으로 센다. 표는 형식의 이름이 아니라 행, 열, 칸이 모두 있는지로 알아본다.
- 첫 줄은 제목이 되고 본문에서 빠진다. 링크나 첨부가 있거나, 목록이거나, 200자를 넘으면 본문에도 남긴다.
- 그리기와 스캔은 메모 앱이 만들어 둔 그림과 PDF 를 가져온다. TIFF 는 브라우저가 보이지 못해 PNG 로 바꾼다.
- 오지 않는 것: 잠긴 메모, iCloud 에만 있는 메모, 정렬, 글자색, 형광펜의 색(형광펜은 온다), 접은 상태, 스마트 폴더, 고정. 앞의 둘은 메모 앱에서 풀거나 내려받고 다시 하면 온다. iCloud 나 "나의 Mac" 이 아닌 계정(Gmail 등)의 메모는 다른 데이터베이스에 있어 읽지 않는다.
- 첨부가 남은 저장 공간보다 크면 시작하지 않는다. 첨부가 빠진 채 들어간 메모는 다시 실행해도 채워지지 않기 때문이다.

형식은 공개된 것이 없다. [Obsidian Importer](https://github.com/obsidianmd/obsidian-importer)와 [Apple Cloud Notes Parser](https://github.com/threeplanetssoftware/apple_cloud_notes_parser)의 분석을 읽고, macOS 27.2 의 `NotesShared.framework` 가 실제로 쓰는 것으로 확인했다. 시험 자료(`Tests/MemoKitTests/Fixtures/AppleNotes`)는 `docs/utils/notes-fixture.m` 이 그 프레임워크로 만든 가짜 메모다. 새 macOS 에서 형식이 바뀌었는지 보려면 그 Mac 에서 이 도구로 자료를 다시 만들어 시험한다.

## 창

- 사이드바는 닫혀도 아이콘이 제자리에 있고 이름만 잘린다. 웹의 Sharpening 1.2.1 과 같다. 닫힌 폭은 48 이고, Mac 에서는 창 단추가 놓이도록 위의 막대가 그 위까지 이어진다.
- 창 단추의 자리는 macOS 의 버전마다 다르다(27 은 9~69). 그래서 폭을 적어 두지 않고 창에 물어 앞의 여백만큼 뒤에도 비운다.
- 위의 막대는 제목 막대처럼 움직인다. 빈 곳을 끌면 창이 옮겨지고, 두 번 누르면 시스템 설정에서 고른 것(확대, 최소화, 하지 않음)을 한다.
- 다른 앱에서 돌아온 것과 떠난 것은 `onReturn`, `onLeave`(`App/Presence.swift`)로 안다. `scenePhase` 만 보지 않는다. Mac 에서는 다른 앱이 앞에 있어도 창이 `active` 로 남아 아무것도 알려 주지 않는다(macOS 27 에서 확인). 시스템 설정에서 바꾼 허용, 공유 시트로 넣은 것, 동기화가 여기에 기댄다.
- 메모에서 찾기는 Mac 에서 `⌘F`, iPhone 에서 `⌘⇧F` 다. iPhone 은 시스템의 찾기 메뉴가 `⌘F` 를 쓰고 앱에서 뺄 수 없다(사용자 결정 2027-01-01).
- 앱의 아이콘은 `Resources/AppIcon.icon`(Icon Composer)이다. PNG 로 만든 예전 형식은 macOS 26 부터 회색 틀 안에 놓인다.
- Option 을 누른 채 메모를 열면 지금 메모 옆이나 가운데의 창에 열린다(`Peek`). Mac 에서는 새 창으로도 연다.
- 인쇄는 메모를 종이 폭으로 한 번 더 놓고 PDF 로 만든다(`PagePrinter`). 글자는 글자로, 블록은 그림으로 들어가고 누르는 단추는 빠진다.

## 앱에만 있는 것

- 확장은 둘이다: `MemoWidgets`(위젯, 제어 센터 단추)와 `MemoShare`(공유 시트). `Shared/` 를 함께 쓰고, `EXTENSION` 조건으로 앱에만 있는 부분을 뺀다. 앱과는 앱 그룹의 폴더로 주고받는다.
- 위젯은 앱이 적어 둔 `widgets.json` 만 읽는다. 잠긴 메모의 글은 거기에 없다.
- 공유 시트와 서비스 메뉴가 받은 것은 `Handoff` 로 먼저 기기에 적는다. hub 가 받은 뒤에 지우므로 연결이 없어도 잃지 않는다.
- 리마인더는 `AlertPlan` 이 가까운 50개를 골라 기기에 건다. 새 소식은 hub 가 Apple 을 거쳐 보낸다.
- 잠금의 열쇠는 이 기기의 키체인에만 두고, 여는 데 Touch ID 나 Face ID 를 묻는다(`KeyGuard`).
- 녹음(`Recorder`)은 화면과 따로 돈다. 본문에는 처음부터 소리 블록이 있고, 끝나면 그 블록이 진짜 파일을 얻는다. 모든 녹음은 48kHz 한 채널의 AAC 라서 이어 붙일 수 있다. 소리와 받아쓰기는 `AVAudioEngine` 하나에서 함께 받는다.
- 받아쓰기는 되는 언어면 기기에서만 한다. 안 되면 Apple 로 보내기 전에 묻는다. 잠긴 메모에서는 받아쓰지 않는다. hub 가 글을 평문으로 받기 때문이다.
- 스캔은 iPhone 에서 시스템의 스캐너를, 그 밖에서는 `ScanDialog` 를 쓴다. 모서리는 Vision 이 찾고 펴는 것은 Core Image 가 한다.
- 사진, 그림, 스캔, PDF 의 글자는 처음 보여 준 기기가 읽어 `memo_file.text` 로 보낸다(`TextReader`). 내 메모의 것만이고 잠긴 메모는 뺀다.
- Mac 의 어디서나 쓰는 단축키는 Carbon 의 `RegisterEventHotKey` 다. 손쉬운 사용 권한 없이 되는 길이 이것뿐이다.
- 쓴 곳(`origin`)과 날씨는 관리자만. 날씨는 앱이 켜져 있는 동안만 메모리에 둔다. iPhone 은 WeatherKit 에, Mac 은 hub 에 묻고, 날씨 옆에는 늘 Apple Weather 표시가 있다.

## 견본

개발용 빌드에 `-sample YES` 을 주면 메모리에만 있는 hub 로 견본 메모를 연다. CI 는 이것으로 화면 사진을 찍는다(`apple/scripts/pictures.sh`). 배포용 빌드에는 들어가지 않는다.

## CI

- macOS 러너는 Linux 의 열 배쯤 비싸다. 그래서 Mac 의 작업은 PR 이나 push 로 돌지 않고, 쌓은 PR 의 맨 위 브랜치에서 직접 한 번 실행한다. 저장소 변수 `MAC_RUNNER` 에 라벨을 넣으면 직접 연결한 Mac 이 대신한다.
- 설치할 앱은 `release-app.yml` 이 만든다([release-app.md](../release-app.md)).
- 사진은 `Print the pictures` 의 기록에 base64 로 남는다.
- `MemoKit` 의 시험은 Linux 에서 한다. Apple 의 SDK 는 Mac 밖에서 쓸 수 없으므로 화면 코드는 Mac 러너에서만 빌드한다.
