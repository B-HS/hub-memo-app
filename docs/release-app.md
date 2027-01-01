# 앱을 만들어 설치하기까지

App Store와 TestFlight는 쓰지 않는다. iPhone은 Ad Hoc(등록한 기기에만), Mac은 Developer ID로 서명하고, 만든 앱은 hub에 올려 거기서 설치한다.

## 순서

1. 앱의 버전을 올릴 때는 `apple/Memo.xcodeproj`의 `MARKETING_VERSION`을 바꾼다. 빌드 번호는 Actions의 실행 번호에 100을 더한 값이라서 고칠 것이 없다. Mac에서 직접 만들어 먼저 올린 번호(1부터)와 겹치면 hub가 거절하기 때문이다.
2. Actions > **Release the app** > Run workflow. iPhone과 Mac을 차례로 만든다. 하나만 만들 수도 있다.
3. 메모 웹의 설정 > 앱에서 설치한다. iPhone은 Safari로 열어야 설치를 묻는다.

Mac에서 직접 만들 때는 아래의 값을 환경변수로 두고 `apple/scripts/release.sh ios 12 --keep`을 실행한다. `--keep`은 hub에 올리지 않고 `build/release`에 둔다. 숫자는 빌드 번호이고 hub에 올릴 때는 앞의 것보다 커야 한다.

## 저장소의 비밀 값

Settings > Secrets and variables > Actions에 넣는다. 값은 코드, 문서, 대화에 적지 않는다.

| 이름 | 무엇 |
| --- | --- |
| `ASC_KEY`, `ASC_KEY_ID`, `ASC_ISSUER_ID` | App Store Connect API의 팀 키(Admin). iPhone의 서명과 프로파일, Mac의 프로파일과 공증에 쓴다 |
| `APPLE_TEAM_ID` | 개발자 계정의 Team ID |
| `DEVELOPER_ID_P12`, `DEVELOPER_ID_PASSWORD` | Developer ID Application 인증서(base64)와 그 암호 |
| `MEMO_RELEASE_TOKEN` | gumyo.net의 API 토큰. 권한은 `all:memo:release` 하나 |

## 알아 둘 것

- 서명은 두 번 한다. 먼저 인증서 없이 서명해 앱의 권한을 적어 두고, 내보낼 때 진짜 인증서로 바꾼다. 개발용 인증서가 실행마다 하나씩 늘어나지 않게 하기 위해서다.
- Mac의 인증서는 잠깐 쓰는 키체인에 넣고 끝나면 지운다.
- Mac은 Xcode의 자동 서명을 쓰지 못한다. Developer ID는 계정의 소유자에게만 주어서, 팀 키로 내보내면 `Cloud signing permission error`로 멈춘다. 그래서 `apple/scripts/profiles.mjs`가 `.p12`의 인증서에 맞는 프로파일을 Apple에서 찾거나 만들고, 그 둘로 직접 서명한다. 인증서를 바꾸면 프로파일도 새로 만들고 앞의 것은 지우지 않는다.
- Mac의 공증은 앱 안의 확장까지 본다. 확장에 hardened runtime이 없으면 `Invalid`가 된다. 이유는 `xcrun notarytool log <id>`에 나온다.
- 권한 파일의 푸시는 `development`이다. iPhone은 내보낼 때 Xcode가, Mac은 `release.sh`가 `production`으로 바꾼다.
- iPhone 앱은 프로파일이 끝나는 1년 뒤에 열리지 않는다. 그 전에 한 번 다시 만들어 설치한다.
- 2027-01-01에 진짜 열쇠로 iPhone의 서명과 Mac의 서명, 공증까지 통과했다. 아직 보지 못한 것은 hub의 `done` 답이다.
