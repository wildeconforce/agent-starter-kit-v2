<#
.SYNOPSIS
  5단계: 클로드 로그인. 설치기는 이메일/비번/토큰을 절대 받지 않음 — 브라우저 OAuth로
  사용자 본인이 직접 로그인. `claude auth status --json` 으로 로그인 여부를 확인하고,
  안 돼 있으면 `claude auth login`(브라우저 OAuth, 구독 로그인이 기본)을 띄운다.

  참고: 계획서는 "run `claude` 로 로그인" 이라 적었지만, `claude --help` 를 보면
  로그인 전용 명령 `claude auth login` 이 있고 `claude auth status --json` 으로
  상태를 바로 읽을 수 있다 — 이게 더 정확한 방법이라 이걸로 구현.
#>
param(
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

if (-not (Test-CommandExists -Name 'claude')) {
    Write-Error 'claude 명령을 찾을 수 없음 — 3단계(Claude Code 설치)를 먼저 실행하세요'
    exit 1
}

function Test-ClaudeLoggedIn {
    try {
        $json = & claude auth status --json 2>$null
        if (-not $json) { return $false }
        $status = $json | ConvertFrom-Json
        return [bool]$status.loggedIn
    } catch {
        return $false
    }
}

if (Test-ClaudeLoggedIn) {
    Write-StepLog -Message '클로드 로그인 이미 돼 있음 — 건너뜀' -DryRun:$DryRun
    exit 0
}

Write-StepLog -Message '클로드 로그인 필요 — 브라우저가 열립니다. 본인 클로드 계정으로 로그인하세요.' -DryRun:$DryRun
Write-StepLog -Message '(설치기는 이메일/비밀번호/토큰을 절대 요청하지 않습니다)' -DryRun:$DryRun

if ($DryRun) {
    Write-StepLog -Message '실행 예정: claude auth login' -DryRun
    exit 0
}

& claude auth login
if (-not (Test-ClaudeLoggedIn)) {
    Write-Error '로그인이 확인되지 않음 — GUI 에서 "로그인 확인" 버튼을 다시 눌러주세요'
    exit 1
}
Write-StepLog -Message '클로드 로그인 확인됨'
exit 0
