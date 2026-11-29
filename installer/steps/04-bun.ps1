<#
.SYNOPSIS
  4단계: Bun 설치 (공식 텔레그램 플러그인의 MCP 서버가 Bun 위에서 돈다).
  winget 우선, 실패하면 공식 설치 스크립트로 fallback.
#>
param(
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

if (Test-CommandExists -Name 'bun') {
    Write-StepLog -Message 'Bun 이미 설치됨 — 건너뜀' -DryRun:$DryRun
    exit 0
}

Write-StepLog -Message 'Bun 설치 필요' -DryRun:$DryRun

$wingetArgs = @('install', '--id', 'Oven-sh.Bun', '-e', '--silent',
    '--accept-package-agreements', '--accept-source-agreements')

if ($DryRun) {
    Write-StepLog -Message "실행 예정: winget $($wingetArgs -join ' ')" -DryRun
    Write-StepLog -Message '(실패 시 fallback) 실행 예정: irm bun.sh/install.ps1 | iex' -DryRun
    exit 0
}

Write-StepLog -Message 'winget 으로 Bun 설치 중...'
& winget @wingetArgs
if ($LASTEXITCODE -ne 0 -or -not (Test-CommandExists -Name 'bun')) {
    Write-StepLog -Message 'winget 설치 실패/미검출 — 공식 설치 스크립트로 재시도'
    Invoke-Expression (Invoke-RestMethod -Uri 'https://bun.sh/install.ps1')
}

if (-not (Test-CommandExists -Name 'bun')) {
    Write-Error 'Bun 설치 후에도 bun 명령을 찾을 수 없음 — PATH 갱신 후 재시도 필요'
    exit 1
}
Write-StepLog -Message 'Bun 설치 완료'
