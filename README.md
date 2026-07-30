# Claude Usage → RunCat Neo 연동

Claude.ai 개인 계정의 5시간 세션 / 7일 사용량을 1시간마다 자동으로 가져와서 [RunCat Neo](https://github.com/runcat-dev/RunCatNeo)(macOS 메뉴바 앱) Custom Metrics 카드로 띄우는 파이프라인. `launchd`로 등록해두면 재부팅 후에도 별도 조작 없이 계속 돈다.

## 사전 준비

- macOS + [RunCat Neo](https://github.com/runcat-dev/RunCatNeo) 설치돼 있을 것
- `jq` — 없으면 `brew install jq`
- `swift` — Xcode Command Line Tools. 없으면 `xcode-select --install`
- 이 레포를 `~/runcat-neo-extension`에 clone했다는 전제로 아래 명령들이 쓰여 있음. 다른 경로에 뒀다면 해당 경로로 바꿔서 읽을 것

## 구성 요소

| 파일 | 역할 |
|---|---|
| `scripts/claude-usage-to-runcat.sh` | 오케스트레이션: fetch 호출 → JSON 파싱 → RunCat JSON 작성 |
| `scripts/fetch-usage.swift` | 실제 usage API 호출 (`URLSession`) |
| `~/.claude-usage-session` | 세션 키/조직 ID. **레포 밖(`$HOME`)에 직접 생성하는 파일이라 저장소엔 절대 안 들어감** |
| `launchd/com.yujin.claude-usage-runcat.plist` | launchd에 등록할 job 정의. `Label`의 `yujin`은 임의 식별자라 바꿔도 무방(파일명이랑 안의 `Label` 값을 일치시킬 것) |
| `data/claude-usage.json` | RunCat Neo가 watch할 최종 파일 (`.gitignore`로 제외됨 — 매 실행마다 갱신되는 산출물이라 레포엔 안 남음) |
| `data/claude-usage.log` | 스크립트 실행 로그 (`.gitignore`로 제외됨) |

### 왜 curl이 아니라 Swift인가

claude.ai의 usage 엔드포인트는 Cloudflare Managed Challenge로 보호돼 있다. curl은 TLS 핸드셰이크 지문(JA3)이 자동화 도구로 식별돼 **쿠키를 완벽히 맞춰도 차단**된다(브라우저 DevTools의 "Copy as cURL"로 `cf_clearance` 포함 전체 쿠키를 그대로 복사해도 재현됨 — 실측 확인). `fetch-usage.swift`는 `URLSession`(Apple 네이티브 TLS 스택)으로 요청을 보내 이 지문 문제를 우회한다 — 오픈소스 Claude 사용량 트래커들이 전부 네이티브 Swift 앱인 이유이기도 하다.

> 이것도 100% 보장은 아니다. Cloudflare가 URLSession 트래픽까지 막기 시작하면 아래 3단계 테스트에서 다시 403이 뜰 수 있고, 그 경우 실제 브라우저(Playwright나 Safari AppleScript 등)를 구동해서 그 안에서 `fetch()`를 실행시키는 방식으로 우회해야 한다 — 이 레포엔 아직 미구현.

---

## 1단계 — sessionKey / org_id 추출

1. 브라우저에서 [claude.ai](https://claude.ai) 로그인
2. `⌘⌥I`(개발자 도구) → **Application** 탭 → **Cookies** → `https://claude.ai`
3. `sessionKey` 값 복사 (`sk-ant-sid01-...`로 시작)
4. `lastActiveOrg` 값 복사 (조직 ID)

> ⚠️ `sessionKey`는 계정 전체 접근 권한을 가진 값이다. 비밀번호처럼 취급할 것 — 코드/커밋/블로그 어디에도 붙여넣지 말 것. 만료되면(주기는 공식 문서에 없음) 위 과정을 반복해 갱신해야 한다.

## 2단계 — 세션 파일 생성

```bash
cp ~/runcat-neo-extension/config/claude-usage-session.txt ~/.claude-usage-session
nano ~/.claude-usage-session   # SESSION_KEY, ORG_ID 값 채우기
chmod 600 ~/.claude-usage-session
```

이 파일은 레포 **밖**(`$HOME`)에 만드는 것이므로 실수로 git에 잡힐 일이 없다.

## 3단계 — 스크립트 동작 확인

```bash
chmod +x ~/runcat-neo-extension/scripts/claude-usage-to-runcat.sh
~/runcat-neo-extension/scripts/claude-usage-to-runcat.sh
cat ~/runcat-neo-extension/data/claude-usage.json
```

정상이면 `metrics` 배열에 5h/7일 항목이 채워진 JSON이 출력된다. **`7일 Opus` 항목은 계정/플랜에 따라 `"formattedValue": "데이터 없음"`으로만 나올 수 있다** — API가 `seven_day_opus`를 `null`로 주는 계정이 있어서(Opus 별도 추적이 없는 플랜/사용 패턴), 정상 동작이다.

실패 시 `data/claude-usage.log` 확인 — 대부분 세션 키 만료(401/403) 아니면 `jq`/`swift` 미설치다.

## 4단계 — launchd 등록 (재부팅 시 자동 실행)

plist 안에 절대경로가 들어 있어서, **복사하기 전에 자기 홈 디렉토리로 치환**해야 한다(launchd는 `~`를 확장해주지 않음):

```bash
sed "s|/Users/yujin|$HOME|g" \
  ~/runcat-neo-extension/launchd/com.yujin.claude-usage-runcat.plist \
  > ~/Library/LaunchAgents/com.yujin.claude-usage-runcat.plist

launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.yujin.claude-usage-runcat.plist
```

macOS 13 미만이면 `launchctl load` 사용:

```bash
launchctl load ~/Library/LaunchAgents/com.yujin.claude-usage-runcat.plist
```

즉시 1회 강제 실행(테스트용):

```bash
launchctl kickstart -k gui/$(id -u)/com.yujin.claude-usage-runcat
```

등록 확인:

```bash
launchctl list | grep claude-usage-runcat
```

이제 재부팅/재로그인해도 launchd가 자동으로 로드하고, 이후 1시간마다 스크립트가 실행된다.

## 5단계 — RunCat Neo에 소스 등록

1. RunCat Neo 설정 → **Custom Metrics** → **Add JSON Source**
2. 파일 선택: `~/runcat-neo-extension/data/claude-usage.json`
3. 필요 시 **Metrics Bar**에서 이 소스의 토글을 켜면 메뉴바에 5h 잔여율이 표시됨

---

## Automator로 대신 등록하고 싶다면

launchd 대신 GUI로 하려면:

1. Automator 실행 → **애플리케이션** 새로 만들기
2. **셸 스크립트 실행** 액션 추가, 내용(자기 홈 디렉토리로 바꿀 것):
   ```bash
   /bin/bash "$HOME/runcat-neo-extension/scripts/claude-usage-to-runcat.sh"
   ```
3. `ClaudeUsageSync.app`으로 저장 (예: `~/Applications/`)
4. **시스템 설정 → 일반 → 로그인 항목**에 이 앱 추가
5. 단, 이 방식은 로그인 시 1회 실행만 됨 — 시간당 반복 실행을 위해선 별도로 `cron`이나 launchd가 필요하므로, 결국 4단계의 launchd 방식이 더 간단하다.

---

## 문제 해결

| 증상 | 원인 | 조치 |
|---|---|---|
| `fetch-usage.swift failed` + 로그에 `HTTP 403` + `Just a moment` | Cloudflare가 URLSession도 챌린지하기 시작 | 브라우저 기반 fetch로 우회 필요 (미구현, 위 "왜 curl이 아니라 Swift인가" 참고) |
| `fetch-usage.swift failed` + `HTTP 401`/`403`인데 챌린지 페이지는 아님 | 세션 키 만료/오타 | 1단계 반복해 키 재발급 |
| `jq` 파싱 에러 / 특정 필드가 계속 `null`·누락 | 비공식 API라 스키마가 예고 없이 바뀔 수 있음 | `source ~/.claude-usage-session && SESSION_KEY="$SESSION_KEY" ORG_ID="$ORG_ID" swift ~/runcat-neo-extension/scripts/fetch-usage.swift \| jq .`로 실제 응답 구조를 직접 찍어서 `claude-usage-to-runcat.sh`의 jq 쿼리를 맞출 것 |
| `swift not found` | Xcode Command Line Tools 미설치 | `xcode-select --install` |
| `jq not found` | jq 미설치 | `brew install jq` |
| RunCat 카드에 `Failed` 표시 | JSON 파일 갱신 안 됨 | `launchctl list \| grep claude-usage-runcat`로 로드 여부 확인, `data/claude-usage.log` 확인 |
| 재부팅 후 안 돌아감 | plist 미등록 또는 경로 치환 안 함 | 4단계 다시 (특히 `sed` 치환 빠뜨렸는지 확인) |

## 제거

```bash
launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.yujin.claude-usage-runcat.plist
rm ~/Library/LaunchAgents/com.yujin.claude-usage-runcat.plist
rm ~/.claude-usage-session
```
