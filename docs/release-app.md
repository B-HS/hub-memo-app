# 앱을 만들어 설치하기까지

App Store와 TestFlight는 쓰지 않는다. iPhone은 Ad Hoc(등록한 기기에만), Mac은 Developer ID로 서명하고, 만든 앱은 hub에 올려 거기서 설치한다.

## 순서

1. 올릴 커밋에 `app-v<버전>` 태그를 달아 올린다. 태그의 숫자가 앱의 버전이 되므로 `apple/Memo.xcodeproj`는 고치지 않는다.

   ```bash
   git switch main && git pull --ff-only
   git tag app-v1.1.0 && git push origin app-v1.1.0
   ```

2. Actions의 **Release the app**이 iPhone과 Mac을 따로 만들고 서명해 hub에 올린다. 한쪽만 실패하면 그 실행에서 Re-run failed jobs를 누른다. 올라간 쪽은 다시 만들지 않는다.
3. 메모 웹의 설정 > 앱에서 설치한다. iPhone은 Safari로 열어야 설치를 묻는다.

- `v1.1.0`처럼 `app-`이 없는 태그는 `memo` 명령의 릴리스이다. 앱은 만들지 않는다.
- 빌드 번호는 Actions의 실행 번호에 100을 더한 값이다. hub는 이미 있는 것보다 큰 번호만 받는다. 그래서 태그로 한 번 올린 뒤에 Mac에서 직접 올리려면 그보다 큰 번호를 준다.
- Actions에서 직접 실행하면(Run workflow) 서명까지만 해 보고 hub에 올리지 않는다. 열쇠를 넣거나 바꾼 뒤에 쓴다.
- GitHub의 Mac은 `xcode-27`이고 Xcode는 27.3으로 고정했다. 앱을 만드는 Mac의 Xcode를 올리면 여기도 함께 올린다.
- GitHub의 Mac은 1분이 Linux의 10분으로 계산된다. 저장소 변수 `MAC_RUNNER`에 직접 연결한 Mac의 라벨을 넣으면 그 Mac이 대신한다.

Mac에서 직접 만들 때는 아래의 값을 환경변수로 두고 `apple/scripts/release.sh ios 12 --keep`을 실행한다. `--keep`은 hub에 올리지 않고 `build/release`에 둔다. 숫자는 빌드 번호이고, 버전은 프로젝트의 것을 쓰거나 `MEMO_VERSION`으로 준다.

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
- 2027-01-01에 Mac에서 직접 만든 두 앱을 진짜 열쇠로 서명하고 hub에 올려 설치했다. 같은 날 `app-v1.1.0` 태그로 처음 자동 배포했다(빌드 103).
