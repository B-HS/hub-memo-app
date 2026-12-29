# memo

b-hub 의 메모를 셸에서 읽고 고친다. 사람도 쓰지만 Claude Code 나 Codex 같은 에이전트가 부르기 좋게 만들었다.

![memo 로 메모를 찾고 고치는 모습](../docs/images/cli-edit.png)

## 넣기

```sh
gh release download --repo B-HS/hub-memo-app --pattern 'memo-macos-arm64*'
shasum -a 256 -c memo-macos-arm64.sha256
install -m 755 memo-macos-arm64 ~/.local/bin/memo
```

Linux 는 `memo-linux-x64` 나 `memo-linux-arm64`, Windows 는 `memo-windows-x64.exe` 다. 저장소에서 바로 만들려면 `cargo install --path cli --locked` 를 쓴다.

## 붙이기

gumyo.net 의 설정에서 API 토큰을 발급해 표준 입력으로 준다.

```sh
memo login < 토큰을-적은-파일
memo whoami
```

| 권한 | 되는 것 |
| --- | --- |
| `own:memo:read` | 찾기와 읽기만. 무엇을 시켜도 고치지 못한다 |
| `own:memo:write` | 만들고 고치기 |
| `own:memo:delete` | 휴지통에 넣기 |
| `own:ai:read`, `own:ai:write` | `ask` 로 hub 에 연결한 AI 부르기 |

## 에이전트에게 알려 주기

```sh
mkdir -p ~/.claude/skills/memo
memo guide --skill > ~/.claude/skills/memo/SKILL.md
```

명령과 예는 `memo guide` 에 있다.

## 환경변수

| 이름 | 뜻 |
| --- | --- |
| `MEMO_TOKEN` | 토큰. 있으면 보관함보다 먼저 쓴다 |
| `MEMO_API` | hub 의 주소. 기본값은 `https://api.gumyo.net` |
| `MEMO_LLM_URL`, `MEMO_LLM_MODEL`, `MEMO_LLM_KEY` | `ask --local` 이 부를 서버와 모델, 키 |
