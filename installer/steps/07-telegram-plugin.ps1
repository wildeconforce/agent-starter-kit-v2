<#
.SYNOPSIS
  7단계: 공식 텔레그램 플러그인 설치 (claude-plugins-official 마켓플레이스).
  이미 설치+활성화 돼 있으면 건너뜀.
#>
param(
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

$PLUGIN_ID = 'telegram@claude-plugins-official'

if (-not (Test-CommandExists -Name 'claude')) {
    Write-Error 'claude 명령을 찾을 수 없음 — 3단계(Claude Code 설치)를 먼저 실행하세요'
    exit 1
}

# 2-6 수정: 문자열 비교(✔ enabled) 는 다른 플러그인이 켜져 있어도 참이 되거나, 콘솔
# 인코딩/언어에 따라 영영 거짓이 될 수 있다 — `claude plugin list --json` 으로 이 플러그인의
# id 를 정확히 찾아 enabled 필드만 본다.
# (12-01 수정: PowerShell 5.1 의 ConvertFrom-Json 은 배열 결과를 "안 풀기" 표시로 내보내서
# @(...) 로 감싸면 이중 래핑돼 설치된 플러그인이 1개 초과일 때 전부 못 찾게 되는 버그가
# 있었다(실측 — 설치된 플러그인 5개인데 .Count=1, Where-Object 매치 실패) — [Array] 캐스트로
# 교체. 목적별 작업 팩(10-packs.ps1) 작업 중 발견.)
function Test-TelegramPluginEnabled {
    try {
        $json = & claude plugin list --json 2>$null
        if (-not $json) { return $false }
        $plugins = [Array]($json | ConvertFrom-Json)
        $match = $plugins | Where-Object { $_.id -eq $PLUGIN_ID } | Select-Object -First 1
        return [bool]($match -and $match.enabled)
    } catch { return $false }
}

if (Test-TelegramPluginEnabled) {
    Write-StepLog -Message '텔레그램 플러그인 이미 설치+활성화됨 — 건너뜀' -DryRun:$DryRun
    exit 0
}

if ($DryRun) {
    Write-StepLog -Message '실행 예정: claude plugin marketplace add anthropics/claude-plugins-official (이미 있으면 무시)' -DryRun
    Write-StepLog -Message "실행 예정: claude plugin install $PLUGIN_ID -y --json" -DryRun
    exit 0
}

Write-StepLog -Message '마켓플레이스 확인 중...'
& claude plugin marketplace add anthropics/claude-plugins-official 2>$null | Out-Null

Write-StepLog -Message "텔레그램 플러그인 설치 중 ($PLUGIN_ID)..."
& claude plugin install $PLUGIN_ID -y --json
if ($LASTEXITCODE -ne 0) {
    Write-Error "플러그인 설치 실패 (종료코드 $LASTEXITCODE)"
    exit 1
}
Write-StepLog -Message '텔레그램 플러그인 설치 완료 (재시작 후 적용)'
exit 0
