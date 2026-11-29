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

$wingetArgs = @('install', '--id', 'Git.Git', '-e', '--silent', '--source', 'winget',
    '--accept-package-agreements', '--accept-source-agreements')

if ($DryRun) {
    Write-StepLog -Message "실행 예정: winget $($wingetArgs -join ' ')" -DryRun
    exit 0
}

if (-not (Test-WingetAvailable)) {
    Write-Error 'winget 을 찾을 수 없습니다. Microsoft Store 에서 "앱 설치 관리자"(App Installer)를 설치한 뒤 다시 실행하세요.'
    exit 1
}

Write-StepLog -Message 'winget 으로 Git 설치 중... (몇 분 걸릴 수 있음, 관리자 승인창이 뜰 수 있습니다)'
& winget @wingetArgs
$installExit = $LASTEXITCODE
Update-SessionPath
if ($installExit -ne 0 -or -not (Test-CommandExists -Name 'git')) {
    Write-Error "Git 설치 실패 (winget 종료코드 $installExit)"
    exit 1
}
Write-StepLog -Message 'Git 설치 완료'
exit 0
