# 내 Mac에서 메모 앱 이어서 만들기

2027-01-01. Mac에서 처음 빌드해 오류를 고쳤다. macOS 27.2와 Xcode 27.3에서 `mac`, `phone`, `kit`, `test`, `test-phone`과 Rust 검사가 모두 통과하고, 견본 화면 108장을 눈으로 보았다. 실제 기기에서만 되는 것은 아직 확인하지 않았다.

## 시작하기

준비물: macOS 26.2 이상, Xcode 26.6 이상(iOS 시뮬레이터 포함), Rust(https://rustup.rs).

```
git clone https://github.com/B-HS/hub-memo-app.git
cd hub-memo-app
git switch feat/apple-native
rustup target add aarch64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim
apple/scripts/local.sh core
apple/scripts/local.sh mac -sample YES
```

`core`는 Rust 본문 엔진을 Apple용으로 만든다. 처음 한 번과 `core/`를 고친 뒤에만 한다.

로컬의 Claude Code에는 이렇게 시키면 된다.

> docs/local-start.md 를 읽고 "남은 일"을 위에서부터 이어서 해 줘.

## 명령

모두 저장소 폴더에서 실행한다. 기록은 `build/*.log`에 남고 오류만 화면에 나온다.

| 하고 싶은 것 | 명령 |
| --- | --- |
| 견본 메모로 Mac 앱 열기(로그인 없음) | `apple/scripts/local.sh mac -sample YES` |
| 견본의 한 화면 바로 열기 | `apple/scripts/local.sh mac -sample YES -open /app/calendar` |
| 내 메모로 Mac 앱 열기 | `apple/scripts/local.sh mac` 뒤에 GitHub이나 Google로 로그인 |
| 견본 메모로 iPhone 시뮬레이터 | `apple/scripts/local.sh phone -sample YES` |
| 내 메모로 iPhone 시뮬레이터 | `apple/scripts/local.sh phone` |
| 화면 없는 부분의 시험(1분쯤) | `apple/scripts/local.sh kit` |
| 앱 안의 시험 | `apple/scripts/local.sh test`, 시뮬레이터는 `test-phone` |
| 화면 사진 찍기 | `apple/scripts/local.sh pictures`, 일부만은 이름으로 `pictures mac-rail`. `build/pictures`에 생긴다 |
| 마지막 빌드의 오류만 다시 보기 | `apple/scripts/local.sh errors` |
| Xcode로 하기 | `open apple/Memo.xcodeproj`, 스킴 `Memo`. 견본은 Scheme > Run > Arguments에서 `-sample YES`를 켠다 |

- 내 메모로 열면 **운영의 hub(api.gumyo.net)** 에 붙는다. 고치고 지우는 것이 진짜 메모에 남는다. 시험은 견본으로 한다.
- 사진을 찍는 동안 앱 창이 여러 번 떴다 사라진다.
- `kit`은 Mac에서 `apple/MemoKit/Package.resolved`를 지운다. Linux의 시험이 쓰는 파일이므로 `git restore apple/MemoKit/Package.resolved`로 되돌린다.

## Apple 계정이 있어야 하는 것

서명하지 않은 Mac 앱에서는 **위젯, 공유 시트, 알림, Touch ID로 열기**가 안 된다. 나머지는 계정 없이 된다. iPhone 시뮬레이터에서는 위젯과 공유 시트까지 계정 없이 볼 수 있다.

1. Xcode > Settings > Accounts에 개발자 계정으로 로그인한다.
2. `apple/Local.xcconfig` 파일을 만들고 한 줄을 적는다. Git에는 올라가지 않는다.
   ```
   DEVELOPMENT_TEAM = (계정의 Membership에 있는 Team ID)
   ```
3. 다시 `apple/scripts/local.sh mac`. 앱 ID와 권한은 Xcode가 만든다. 이미 만들었으면 그것을 쓴다. 이 Mac이 등록되지 않았다는 오류가 나면 `xcodebuild`에 `-allowProvisioningUpdates -allowProvisioningDeviceRegistration`을 함께 주어 한 번 빌드한다.

브라우저에서 미리 할 일(앱 그룹, 앱 ID 셋, 푸시 열쇠, 날씨 ID, 배포용 열쇠)은 프로젝트 파일 `memo-app-native/apple-keys.md`에 순서대로 있다. 이 저장소에는 열쇠를 넣지 않는다.

실제 iPhone에서만 되는 것: 알람(iOS 26.1부터), Face ID, 잠금 화면 위젯과 제어 센터 단추, 카메라.

## 실제 기기에서 아직 써 보지 않은 코드

빌드와 시험, 견본의 사진까지는 확인했다.

| 커밋 | 내용 | 먼저 볼 것 |
| --- | --- | --- |
| `build/mac-by-hand`(PR 6) | Actions의 Mac 작업을 직접 실행할 때만 | GitHub에서 한 번 실행해 보기 |
| `feat/apple-sharing`(PR 5)의 마지막 두 커밋 | 발표와 내보내기의 늦게 온 글, Word 파일 읽기 | 사진 `mac-present`, `mac-export` |
| 사이드바 머리 | MEMO 제목을 빼고 접는 단추를 오른쪽 끝 칸에. 접으면 창 단추 옆의 막대에 선다 | 사진 `mac-light`, `mac-rail` |
| `Memo/Lock/` | 메모 잠그기, 열기, 비밀번호 바꾸기, 저절로 닫기, Touch ID와 Face ID | 사진 `mac-lock`, `mac-settings-lock` |
| `Memo/Alerts/` | 리마인더 알림과 알람, 알림 설정, 푸시 받기. 글이 없는 소식의 문구 일곱 개(`push.short.*`)도 세 언어로 있다 | 사진 `mac-settings-alerts` |
| `MemoWidgets/`, `Memo/Alerts/WidgetFeed.swift`, `Shared/` | 위젯, 제어 센터 단추 | 시뮬레이터 홈 화면 |
| `Memo/Intents/` | 단축어, Siri, Spotlight | 단축어 앱 |
| `MemoShare/`, `Memo/App/HandoffBox.swift` | 공유 시트 | Safari에서 공유 |
| `Memo/Audio/`, `Memo/Blocks/AudioBlock.swift` | 녹음, 받아쓰기, 이어 녹음, 요약과 회의록 | 본문에서 `/녹음`. 마이크와 음성 인식을 처음 쓸 때 묻는지 |
| `Memo/Scan/`, `Memo/Files/CameraPicker.swift` | 문서 스캔. iPhone은 시스템의 스캐너, Mac은 사진이나 가까운 iPhone | 사진 `mac-scan` |
| `Memo/Mac/` | 메뉴 막대, 어디서나 쓰는 단축키(⌃⌥N, ⌃⌥K), 서비스 메뉴, 창을 위에 두기(⌥⌘T) | 설정 > 일반의 "이 Mac" |
| `Memo/Files/TextReader.swift`, `Memo/Transfer/RichTextFile.swift` | 사진과 PDF의 글자 찾기, RTF와 스티커 가져오기 | 사진의 메뉴에서 "글자 복사" |
| `Memo/Place/` | 쓴 곳과 그때의 날씨(관리자만) | 사진 `mac-origin` |
| `apple/scripts/release.sh`, `release-app.yml` | 서명해 hub에 올리기 | [release-app.md](./release-app.md) |
| `Memo.xcodeproj` | 확장 두 개를 손으로 더했다 | Xcode에서 열리는지. 다른 대상의 파일을 함께 쓰는 곳은 `membershipExceptions` |

오류가 날 만한 곳: Swift 6의 격리(시스템이 부르는 delegate, AppIntents의 형식은 `nonisolated`), iOS와 macOS 가운데 한쪽에만 있는 API.

## 정한 것과 까닭

자세한 구조는 [memory/app.md](./memory/app.md)에 있다.

- **웹과 똑같이.** 디자인은 Sharpening 그대로이고 시험판은 없다. 스크롤바는 직접 만든 `ThinScroll`을 쓴다.
- **위치는 관리자만.** 한국에서 위치 서비스를 하려면 사업자 신고가 필요하다. 관리자가 아니면 기능을 숨기고 권한도 묻지 않으며 hub도 막는다.
- **날씨는 저장하지 않는다.** Apple 약관 때문이다. 메모에는 어디서, 언제 썼는지만 두고 볼 때마다 다시 묻는다. 지도에서 고른 곳은 Place ID만 둔다. iPhone은 WeatherKit에 바로, Mac은 hub를 거쳐 묻는다(Developer ID 앱에는 WeatherKit이 열리지 않는다).
- **리마인더는 기기가 울린다.** 인터넷이 없어도 울리도록 가까운 50개를 걸어 둔다. hub에는 cron을 두지 않는다.
- **위젯은 앱이 적어 둔 것만 읽는다.** `widgets.json`에는 잠긴 메모의 글이 없다. 어디를 눌러도 메모 목록이 열린다.
- **공유 시트는 먼저 기기에 적는다.** 파일이 없으면 바로 hub로 보내고, 있으면 앱을 열 때 메모가 된다.
- **배포는 iPhone Ad Hoc, Mac Developer ID.** App Store와 TestFlight는 쓰지 않는다.

hub와의 약속은 프로젝트 파일 `memo-app-native/`에 있다: `hub-contract.md`(쓴 곳, 날씨), `origin.md`, `push.md`(푸시. b-hub PR 80), `app-builds.md`(설치 파일 올리기), `trend-quote.md`.

## 남은 일

위에서부터 한다.

1. 새 기능을 실제로 써 보며 고치기: 녹음과 받아쓰기, 문서 스캔, 메뉴 막대와 단축키, 쓴 곳과 날씨. 확인할 것은 [PROCESS.md](./PROCESS.md)의 묶음 5에 있다.
2. 서명과 배포를 진짜 열쇠로 한 번 돌리기([release-app.md](./release-app.md)).
3. hub의 푸시는 b-hub PR 80에 있으니 여기서 만들지 않는다. Xcode에서 바로 넣은 앱에 푸시가 오려면 열쇠의 환경에 Sandbox도 들어 있어야 한다. 앱을 받는 웹 화면은 gumyo.net PR 138, 기획 문서는 b-hub PR 81에 있다.
4. 실제 기기에서 직접 써 보기: 로그인, 한글 입력, 끌어 옮기기, 잠금, 알림이 제시간에 오는지, 위젯.

## PR 순서

`main` ← PR 6(`build/mac-by-hand`) ← PR 5(`feat/apple-sharing`) ← PR 7(`feat/apple-native`). 앞의 것부터 병합한다. 모두 Mac에서 한 번 통과한 다음에 병합하고, 힘으로 밀어 넣기(force push)는 하지 않는다. Actions는 2027-01-01에 돌아올 예정이고, 그때 맨 위 브랜치에서 Apple을 한 번만 실행한다.

## 지킬 것

- 커밋의 사람은 `Hyunseok Byun` 하나. `Co-Authored-By`나 AI 표시는 커밋과 PR에 넣지 않는다.
- 커밋은 Conventional Commits, 설명은 한국어 명사형. `git add -A`는 쓰지 않는다. 규칙 전체는 `B-HS/llm-rules`.
- `.env`, 열쇠 파일, `apple/Local.xcconfig`는 커밋하지 않는다.
- `core/`를 고치면 `cargo fmt`, `cargo test --locked`, `cargo clippy --all-targets --locked -- -D warnings`.
- 화면의 글은 웹과 같은 `Words/{ko,en,ja}.json`, 앱에만 있는 글은 `Words/app-*.json`에 세 말로 함께 넣는다.
