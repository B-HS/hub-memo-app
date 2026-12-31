# hub-memo-app

b-hub 의 메모 앱 저장소다. macOS 와 iOS 앱, 그리고 셸에서 메모를 읽고 고치는 명령 `memo` 가 있다.

| 폴더 | 내용 |
| --- | --- |
| `apple/` | macOS 와 iOS 앱 (Swift). 설계는 [docs/memory/app.md](./docs/memory/app.md) 에 있다 |
| `core/` | 메모 본문을 읽고 고치는 엔진 (Rust). 앱이 쓴다 |
| `cli/` | `memo` 명령 (Rust) |
| `docs/` | 작업 상태와 결정 |

API 와 기능의 설계는 b-hub 의 `docs/memory/memo/` 에 있다.

## 앱 빌드

Xcode 26 과 Rust 가 있는 Mac 이 필요하다.

1. `rustup target add aarch64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim`
2. `apple/scripts/core-apple.sh`
3. `open apple/Memo.xcodeproj`

`core/` 를 고쳤으면 2번을 다시 실행한다. 실행 인자 `-sample YES` 을 켜면 로그인하지 않고 견본 메모로 열린다.
