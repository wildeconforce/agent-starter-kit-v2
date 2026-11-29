<#
.SYNOPSIS
  1단계: Git for Windows 설치 (Claude Code 가 Windows 에서 Git Bash 를 필요로 함).
  이미 설치돼 있으면 건너뜀. -DryRun 이면 무엇을 할지만 출력하고 아무것도 바꾸지 않음.
#>
param(
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

if (Test-CommandExists -Name 'git') {
    Write-StepLog -Message 'Git 이미 설치됨 — 건너뜀' -DryRun:$DryRun
    exit 0
}

Write-StepLog -Message 'Git for Windows 설치 필요' -DryRun:$DryRun

$wingetArgs = @('install', '--id', 'Git.Git', '-e', '--silent',
    '--accept-package-agreements', '--accept-source-agreements')

if ($DryRun) {
    Write-StepLog -Message "실행 예정: winget $($wingetArgs -join ' ')" -DryRun
    exit 0
}

Write-StepLog -Message 'winget 으로 Git 설치 중... (몇 분 걸릴 수 있음)'
& winget @wingetArgs
if ($LASTEXITCODE -ne 0) {
    Write-Error "Git 설치 실패 (winget 종료코드 $LASTEXITCODE)"
    exit 1
}
Write-StepLog -Message 'Git 설치 완료'
