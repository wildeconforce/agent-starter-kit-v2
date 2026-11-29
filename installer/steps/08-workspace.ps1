<#
.SYNOPSIS
  8단계: 작업 폴더 생성 — %USERPROFILE%\Desktop\내-에이전트\ 에 한국어 초보자용
  CLAUDE.md / MEMORY.md 를 복사. 이미 있으면 덮어쓰지 않고 건너뜀(사용자가 채워둔
  내용을 지우지 않기 위함).
#>
param(
    [string]$AskHome,
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

if (-not $AskHome) { $AskHome = Get-AskHome }
$workspace = Join-Path $AskHome 'Desktop\내-에이전트'
$claudeMdPath = Join-Path $workspace 'CLAUDE.md'
$memoryMdPath = Join-Path $workspace 'MEMORY.md'

if ((Test-Path $claudeMdPath) -and (Test-Path $memoryMdPath)) {
    Write-StepLog -Message "작업 폴더 이미 있음 ($workspace) — 건너뜀" -DryRun:$DryRun
    exit 0
}

if ($DryRun) {
    Write-StepLog -Message "실행 예정: $workspace 생성 + CLAUDE.md / MEMORY.md 복사" -DryRun
    exit 0
}

New-Item -ItemType Directory -Force -Path $workspace | Out-Null

$templatesDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'templates'
if (-not (Test-Path $claudeMdPath)) {
    Copy-Item (Join-Path $templatesDir 'starter-CLAUDE.md') $claudeMdPath
}
if (-not (Test-Path $memoryMdPath)) {
    Copy-Item (Join-Path $templatesDir 'starter-MEMORY.md') $memoryMdPath
}
Write-StepLog -Message "작업 폴더 준비 완료: $workspace"
