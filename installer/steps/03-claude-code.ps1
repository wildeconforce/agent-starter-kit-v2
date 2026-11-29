<#
.SYNOPSIS
  3단계: Claude Code 네이티브 설치기(공식 install.ps1). winget 이 아니라
  Anthropic 공식 설치 스크립트를 그대로 씀 — 이미 설치돼 있으면 건너뜀.
#>
param(
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

if (Test-CommandExists -Name 'claude') {
    $version = & claude --version 2>$null
    Write-StepLog -Message "Claude Code 이미 설치됨 ($version) — 건너뜀" -DryRun:$DryRun
    exit 0
}

Write-StepLog -Message 'Claude Code 네이티브 설치 필요' -DryRun:$DryRun

if ($DryRun) {
    Write-StepLog -Message '실행 예정: irm https://claude.ai/install.ps1 | iex' -DryRun
    exit 0
}

Write-StepLog -Message 'Claude Code 설치 중 (공식 스크립트)...'
Invoke-Expression (Invoke-RestMethod -Uri 'https://claude.ai/install.ps1')

if (-not (Test-CommandExists -Name 'claude')) {
    Write-Error 'Claude Code 설치 후에도 claude 명령을 찾을 수 없음 — PATH 갱신 후 재시도 필요'
    exit 1
}
$version = & claude --version 2>$null
Write-StepLog -Message "Claude Code 설치 완료 ($version)"
