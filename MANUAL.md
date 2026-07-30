# Claude Usage → RunCat Neo 연동 설치 매뉴얼

## 구성 요소

| 파일 | 역할 |
|---|---|
| `scripts/claude-usage-to-runcat.sh` | 오케스트레이션: fetch 호출 → JSON 파싱 → RunCat JSON 작성 |
| `scripts/fetch-usage.swift` | 실제 usage API 호출 (URLSession) |
| `~/.claude-usage-session` | 세션 키/조직 ID (본인만 생성, 저장소에 없음) |
| `~/Library/LaunchAgents/com.yujin.claude-usage-runcat.plist` | 1시간마다 + 로그인 시 스크립트 실행 |
| `data/claude-usage.json` | RunCat Neo가 watch할 최종 파일 |
| `data/claude-usage.log` | 스크립트 실행 로그 |

의존성: `jq`(없으면 `brew install jq`), `swift`(Xcode Command Line Tools — 없으면 `xcode-select --install`).

### 왜 curl이 아니라 Swift인가

claude.ai의 usage 엔드포인트는 Cloudflare Managed Challenge로 보호돼 있음. curl은 TLS 핸드셰이크 지문(JA3)이 자동화 도구로 식별돼 **쿠키를 완벽히 맞춰도 차단**됨(브라우저에서 `cf_clearance` 포함 전체 쿠키를 그대로 복사해도 재현됨 — 실측 확인함). `fetch-usage.swift`는 `URLSession`(Apple 네이티브 TLS 스택)으로 요청을 보내 이 지문 문제를 우회한다 — 오픈소스 Claude 사용량 트래커들이 전부 네이티브 Swift 앱인 이유이기도 함.

> 다만 이것도 100% 보장은 아님. Cloudflare가 URLSession 트래픽까지 막기 시작하면 3단계 테스트에서 다시 실패할 수 있고, 그 경우 Safari를 직접 구동해 그 안에서 `fetch()`를 실행시키는 방식(Plan B)으로 전환해야 함 — 필요하면 요청해줘.

---

## 1단계 — sessionKey / org_id 추출

1. 브라우저에서 [claude.ai](https://claude.ai) 로그인
2. `⌘⌥I` (개발자 도구) → **Application** 탭 → **Cookies** → `https://claude.ai`
3. `sessionKey` 값 복사 (`sk-ant-sid01-...`로 시작)
4. `lastActiveOrg` 값 복사 (조직 ID)

> ⚠️ `sessionKey`는 계정 전체 접근 권한을 가진 값입니다. 비밀번호처럼 취급하세요. 만료되면(주기는 공식 문서 없음) 위 과정을 반복해 갱신해야 합니다.

## 2단계 — 세션 파일 생성

```bash
cp ~/runcat-neo-extension/config/claude-usage-session.template ~/.claude-usage-session
nano ~/.claude-usage-session   # SESSION_KEY, ORG_ID 값 채우기
chmod 600 ~/.claude-usage-session
```

## 3단계 — 스크립트 배치 확인

`scripts/claude-usage-to-runcat.sh`는 이미 `~/runcat-neo-extension/scripts/`에 있어야 합니다. 실행 권한 확인:

```bash
chmod +x ~/runcat-neo-extension/scripts/claude-usage-to-runcat.sh
```

수동 1회 테스트:

```bash
~/runcat-neo-extension/scripts/claude-usage-to-runcat.sh
cat ~/runcat-neo-extension/data/claude-usage.json
```

정상이면 `metrics` 3개(5h/7일/7일 Opus)가 채워진 JSON이 출력됩니다. 실패 시 `data/claude-usage.log` 확인 — 대부분 세션 키 만료(401/403) 아니면 `jq` 미설치입니다.

## 4단계 — launchd 등록 (재부팅 시 자동 실행)

```bash
cp ~/runcat-neo-extension/launchd/com.yujin.claude-usage-runcat.plist ~/Library/LaunchAgents/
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

이제 재부팅/재로그인해도 launchd가 자동으로 로드하고, 이후 1시간마다 스크립트가 실행됩니다.

## 5단계 — RunCat Neo에 소스 등록

1. RunCat Neo 설정 → **Custom Metrics** → **Add JSON Source**
2. 파일 선택: `~/runcat-neo-extension/data/claude-usage.json`
3. 필요 시 **Metrics Bar**에서 이 소스의 토글을 켜면 메뉴바에 5h 잔여율이 표시됨

---

## Automator로 대신 등록하고 싶다면

launchd 대신 GUI로 하려면:

1. Automator 실행 → **애플리케이션** 새로 만들기
2. **셸 스크립트 실행** 액션 추가, 내용:
   ```bash
   /bin/bash /Users/yujin/runcat-neo-extension/scripts/claude-usage-to-runcat.sh
   ```
3. `ClaudeUsageSync.app`으로 저장 (예: `~/Applications/`)
4. **시스템 설정 → 일반 → 로그인 항목**에 이 앱 추가
5. 단, 이 방식은 로그인 시 1회 실행만 됨 — 시간당 반복 실행을 위해선 별도로 `cron`이나 launchd가 필요하므로, 결국 4단계의 launchd 방식이 더 간단합니다.

---

## 문제 해결

| 증상 | 원인 | 조치 |
|---|---|---|
| `fetch-usage.swift failed` + 로그에 `HTTP 403` + `Just a moment` | Cloudflare가 URLSession도 챌린지하기 시작 | Plan B(Safari 구동 방식) 필요 — 요청해줘 |
| `fetch-usage.swift failed` + `HTTP 401`/`403`인데 챌린지 페이지는 아님 | 세션 키 만료/오타 | 1단계 반복해 키 재발급 |
| `swift not found` | Xcode Command Line Tools 미설치 | `xcode-select --install` |
| `jq not found` | jq 미설치 | `brew install jq` |
| RunCat 카드에 `Failed` 표시 | JSON 파일 갱신 안 됨 | `launchctl list \| grep claude-usage-runcat` 로 로드 여부 확인, `data/claude-usage.log` 확인 |
| 재부팅 후 안 돌아감 | plist 미등록 | 4단계의 `launchctl bootstrap` 재실행 |

## 제거

```bash
launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.yujin.claude-usage-runcat.plist
rm ~/Library/LaunchAgents/com.yujin.claude-usage-runcat.plist
rm ~/.claude-usage-session
```
