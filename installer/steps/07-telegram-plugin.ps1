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

function Test-TelegramPluginEnabled {
    try {
        $list = & claude plugin list 2>$null
        return [bool]($list -match [regex]::Escape($PLUGIN_ID) -and $list -match '✔ enabled')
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
