# 에이전트 스타터팩 v2

클로드 구독(Pro / Max) 은 있는데 에이전트 환경을 직접 설정하기 어려운 분들을 위한
**원클릭 Windows 설치기**입니다. 설치가 끝나면 텔레그램으로 말을 거는 것만으로
내 PC 의 클로드 코드 에이전트를 쓸 수 있습니다 — 파일 읽기/쓰기, 웹 검색, 작업 자동화 등.

> v1(자체 Gemini 봇, API 키 필요)은 [`legacy/`](legacy/) 에 남아있습니다. 아래 §9 참고.

---

## 1. 누구를 위한 건가요

- 클로드 Pro 또는 Max 구독자 (API 사용량 과금 계정 아님)
- 컴퓨터를 아예 처음 만지는 건 아니지만, 터미널 명령어를 직접 치긴 싫은 분
- "내 컴퓨터에서 도는 비서를 폰 텔레그램으로 부리고 싶다" 가 목표인 분

**안 되는 경우**: 회사 Team / Enterprise 플랜은 관리자가 먼저 채널(channels) 기능을
계정 설정에서 켜줘야 합니다 — 이 설치기가 대신 켜줄 수 없습니다.

---

## 2. 설치되는 것

| 구성 요소 | 역할 | 설치 방법 |
|---|---|---|
| Git for Windows | 클로드 코드가 Windows 에서 Git Bash 를 필요로 함 | winget |
| VS Code + Claude Code 확장 | 코드 보면서 쓰고 싶을 때 | winget + `code --install-extension` |
| Claude Code (네이티브) | 에이전트 본체 | 공식 설치 스크립트 (claude.ai/install.ps1, SHA256 로그에 남김) |
| Bun | 텔레그램 플러그인의 MCP 서버 실행기 | winget (실패하면 안내 후 중단 — 검증 안 된 스크립트를 대신 받지 않음) |
| 텔레그램 플러그인 (`telegram@claude-plugins-official`) | 텔레그램 ↔ 클로드 코드 연결 — **Anthropic 공식 플러그인**, 이 키트가 직접 만든 봇 코드 없음 | `claude plugin install` |

자체 제작 코드는 없습니다 — 공식 부품만 순서대로 설치하고 연결해주는 조립 설치기입니다.
API 키는 어디에도 필요 없습니다(구독 범위 안에서 동작).

**관리자 권한**: 이 설치기 자체는 관리자 권한을 요구하지 않습니다(자동 시작도 관리자
권한이 필요 없는 "시작프로그램" 바로가기 방식). 다만 **Git 설치는 winget 을 통해
관리자 승인창(UAC)을 띄울 수 있습니다** — PC 관리자 계정이거나 관리자 승인을 받을 수
있어야 그 단계가 끝까지 끝납니다.

---

## 3. 설치 흐름 (5단계, 예상 화면)

### 1) 시작
"설치 시작" 버튼 하나. 누르면 Git / VS Code / Claude Code / Bun 이 순서대로 설치됩니다
(이미 깔려있는 건 자동으로 건너뜀).

### 2) 설치 진행 (로그 화면)
진행 로그가 그대로 보입니다. 각 줄은 `[설치] ...` 형식. 어느 단계가 실패하면 로그에
오류가 표시되고 "다음" 버튼이 켜지지 않습니다 — 창을 닫고 설치기를 다시 실행하면 이미
끝난 단계는 건너뛰고 이어서 진행됩니다.

### 3) 클로드 로그인
"로그인 하기" 버튼 → 브라우저가 열리고 본인 클로드 계정으로 로그인
(이메일/비밀번호를 **이 설치기가 직접 받는 일은 절대 없습니다** — 브라우저 OAuth).
로그인 후 "로그인 확인" 버튼.

### 4) 텔레그램 봇 만들기 + 확인 코드 보내기
- "@BotFather 열기" → 텔레그램에서 `/newbot` → 이름 → `bot` 으로 끝나는 아이디 입력
  (`/setjoingroups` → `Disable` 로 이 봇이 그룹에 못 들어오게 해두면 더 안전합니다)
- 받은 토큰을 붙여넣고 "확인" — 설치기가 토큰이 유효한지 바로 검증하고, **6자리 확인
  코드**를 화면에 보여줍니다
- 화면에 나온 **그 숫자를 방금 만든 봇에게 텔레그램으로 보내면**, 그 메시지를 보낸
  사람이 누구인지(이름/아이디) 설치기가 다시 한 번 보여주고 **"이 사람을 주인으로
  등록할까요?"를 물어봅니다** — "예"를 눌러야 실제로 등록됩니다. 그냥 먼저 말을 건
  사람이 자동으로 등록되는 구조가 아닙니다.

### 5) 완료
"설치 완료" 화면. 작업 폴더(`내-에이전트`, 바탕화면이 아니라 홈 바로 아래 — OneDrive
백업과 안 섞이게)가 생겨있고, 바탕화면과 시작프로그램에 바로가기가 있어 로그온할 때마다
자동으로 시작됩니다. "지금 한 번 실행해보기" 버튼으로 첫 실행 때 뜰 수 있는 확인창을
미리 볼 수 있습니다.

---

## 4. 안전

- **비밀번호를 본 적도 받은 적도 없습니다.** 로그인은 전부 브라우저 OAuth.
- **텔레그램 토큰은 명령줄 인자로 넘기지 않습니다.** 환경변수로만 주고받고 쓰자마자
  지웁니다 — 같은 PC 의 다른 프로그램이 프로세스 목록(명령줄)에서 토큰을 읽을 수
  없습니다. 화면/로그에는 앞 6글자만 보이고 나머지는 마스킹됩니다.
- **등록은 "확인 코드 + 사용자 승인" 두 단계로만 이뤄집니다.** 설치기가 보여준 6자리
  코드를 보낸 사람(그것도 그룹이 아닌 1:1 대화, 봇이 아닌 실제 사람, 폴링을 시작한
  이후의 메시지만)을 찾아 화면에 보여주고, 사용자가 "예"를 눌러야 그 사람의 숫자 ID 가
  `access.json` 의 허용 목록(allowlist)에 등록됩니다(`dmPolicy: allowlist` — 그 외
  낯선 사람의 DM 은 조용히 무시됩니다).
- **위험한 작업은 텔레그램으로 승인받습니다.** 파일 삭제, 명령 실행 같은 권한이
  필요한 요청은 `--dangerously-skip-permissions` 없이 기본 권한 모드로 돌아가서,
  텔레그램 메시지로 승인/거절 버튼이 옵니다. 작업 폴더에는 `.claude/settings.json` 으로
  `.env`·SSH 키·다른 `.env` 파일 등을 읽지 못하게 미리 막아둡니다.
- 토큰은 `%USERPROFILE%\.claude\channels\telegram\.env` 에만 저장되고, 설치
  과정의 로그/화면 어디에도 원문으로 출력되지 않습니다. 그 폴더는 현재 사용자 +
  SYSTEM 만 접근하도록 권한을 좁혀둡니다.

---

## 5. 알려진 한계

- **코드 서명이 없어** Windows SmartScreen 경고가 뜹니다 — "추가 정보" → "실행"으로
  진행하기 전에, 받은 exe 의 SHA256 이 릴리스에 적힌 값과 같은지 확인하세요
  (`Get-FileHash .\AgentStarterKitV2.exe -Algorithm SHA256`). 일부 백신이 오탐할 수
  있습니다(서명 없는 PowerShell/exe 특성).
- **Pro/Max 개인 계정 기준.** Team/Enterprise 는 조직 관리자가 channels 기능을 먼저
  켜야 합니다.
- **회사/조직 PC(그룹 정책으로 PowerShell 실행이 막힌 PC)에서는 설치기 자체가 실행되지
  않습니다.** 설치기가 이를 감지해 안내하고 멈춥니다.
- **PC 가 켜져있어야** 텔레그램 봇이 응답합니다(클라우드 24/7 운영 아님). 로그온 시
  자동 시작되도록 바로가기를 등록은 하지만, PC 자체가 꺼져있으면 당연히 응답 안 합니다.
- 리모트 컨트롤(claude.ai/code, 클로드 앱)로 같은 세션을 이어볼 수 있지만, 이것도
  PC 가 켜져있고 세션이 떠있어야 합니다. 리모트 컨트롤은 클로드 계정이 뚫리면 PC 조작으로
  이어지므로, 클로드 계정에 2단계 인증을 켜두길 권합니다.
- 이 키트는 Windows 전용입니다(Mac 은 v1 의 [`legacy/INSTALL_MAC.md`](legacy/INSTALL_MAC.md) 참고 — 단, v1 은 자체 봇 방식이라 구조가 다릅니다).
- **실기 시험 범위(2026-11-30)**: 깨끗한 Windows Server 2025(애저)에서 설치 → 로그인 →
  텔레그램 연결 → 로그아웃·재로그인 후 자동 응답까지 확인. Windows 11 실기와 브라우저로
  받은 exe 의 SmartScreen 화면은 아직 확인 전입니다.

## 다음 버전에서 할 것

- **VS Code 바로 열기**: 지금은 VS Code 와 Claude Code 확장을 설치만 합니다. 완료 화면에서
  작업 폴더를 VS Code 로 바로 열고 클로드 패널까지 확인하는 버튼을 넣을 예정입니다.
- **크롬 연결(Claude in Chrome)**: 확장 프로그램 설치 페이지를 열어 "Chrome에 추가" 한 번으로
  붙이고, 실행기에 `--chrome` 을 켜는 방식(크롬 정책상 확장은 사용자가 직접 추가해야 함).
- **MCP 서버 등록**: `claude mcp add` 로 자주 쓰는 서버를 골라 등록하는 선택 화면.

---

## 6. 제거(Uninstall)

1. 자동 시작 끄기: 바탕화면 또는 `Win+R` → `shell:startup` 으로 시작프로그램 폴더를 열어
   `내 에이전트 시작.cmd` 삭제 (관리자 권한 불필요)
2. 텔레그램 플러그인 끄기: 클로드 코드에서 `claude plugin uninstall telegram@claude-plugins-official`
3. 토큰/허용목록 삭제: `%USERPROFILE%\.claude\channels\telegram\` 폴더 삭제
4. 실행기 삭제: `%LOCALAPPDATA%\AgentStarterKit\` 폴더 전체 삭제
5. 작업 폴더 삭제: `%USERPROFILE%\내-에이전트` 폴더와 바탕화면의
   `내 에이전트 시작.cmd` 삭제
6. 텔레그램 쪽도 정리하고 싶다면: BotFather 에서 `/revoke` 로 토큰 폐기(또는 `/deletebot`)
7. 클로드 로그아웃을 원하면: `claude auth logout`
8. (선택) Git / VS Code / Bun / Claude Code 자체를 지우고 싶다면 Windows "앱 및 기능"에서
   각각 제거 — 이 설치기가 깐 공식 프로그램이라 평범하게 지워집니다.

---

## 7. 개발자용 — 설치기 구조

```
installer/
├── install.ps1          ← 9단계 오케스트레이터 (각 단계 자체 "이미 됐나" 체크로 resume, -DryRun 지원)
├── steps/
│   ├── _common.ps1      ← 공용 헬퍼(순수 함수 + 얇은 I/O 래퍼)
│   ├── 01-git.ps1 .. 09-launcher-autostart.ps1
├── gui/
│   ├── gui.ps1           ← WinForms 마법사 (6페이지)
│   └── build-exe.ps1     ← ps2exe 로 exe 빌드(버전 고정, 빌드 때마다 SHA256 출력)
└── templates/            ← 작업 폴더에 복사되는 한국어 초보자용 CLAUDE.md / MEMORY.md

tests/                    ← Pester. 실제 설치/로그인/텔레그램 API 전혀 안 건드림
docs/                     ← 자동화로 못 덮는 부분의 수동 점검표(깨끗한 PC)
```

**exe 빌드**: `.\installer\gui\build-exe.ps1` (ps2exe 모듈 버전 고정 설치 시도,
PowerShell Gallery 접근 필요). 결과물은 `installer/gui/dist/AgentStarterKitV2.exe`
(git 에는 커밋 안 함 — 로컬에서 다시 빌드). 빌드가 끝나면 콘솔에 exe 의 SHA256 이
출력됩니다 — 릴리스 노트에 그 값을 적어두면 받는 사람이 `Get-FileHash` 로 대조할 수
있습니다.

**테스트 실행**: `.\tests\run-tests.ps1` — Windows 기본 내장 Pester 로 돈다.
전부 `ASK_TEST_MODE=1` + 가짜 홈(`ASK_HOME`)/로컬 가짜 텔레그램 서버로만 검증하고,
실제 winget 설치·실제 로그인·실제 텔레그램 API·실제 작업 스케줄러/시작프로그램 등록은
**절대 하지 않는다.**

---

## 8. 템플릿 (`templates/`)

v1 에서 만든 컨텍스트 엔지니어링 6종 세트는 그대로 있습니다 — `CLAUDE.md` /
`AGENTS.md` / `MEMORY.md` / `TESTING.md` / `GLOSSARY.md` / `docs/adr/0001-template.md`.
설치기가 작업 폴더에 복사하는 건 그보다 훨씬 짧은 초보자용 버전
(`installer/templates/starter-CLAUDE.md`, `starter-MEMORY.md`) 입니다. 더 깊게
쓰고 싶다면 이 폴더의 원본 템플릿을 작업 폴더에 가져와서 채우세요.

---

## 9. v1 (legacy)

이전 버전(자체 Gemini 챗봇, Google API 키 + 텔레그램 토큰을 직접 `bot.py` 에
입력하는 방식)은 [`legacy/`](legacy/) 에 보존돼 있습니다 — `bot.py`,
`requirements.txt`, `start_bot.bat` / `start_bot.command`, `INSTALL.md` / `INSTALL_MAC.md`.
구조·모델 비교·function calling 설명 등 교육 자료로는 여전히 유효하지만, v2 와는
독립적인 별도 흐름입니다(v1 흐름을 쓰려면 `legacy/` 안의 INSTALL 문서를 그대로 따르세요).

라이선스: MIT. 질문 / 버그: [Issues](https://github.com/wildeconforce/agent-starter-kit/issues)
