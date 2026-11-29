<#
.SYNOPSIS
  4단계: Bun 설치 (공식 텔레그램 플러그인의 MCP 서버가 Bun 위에서 돈다). winget 만 쓴다.
  (2-1 수정: 예전엔 winget 실패 시 bun.sh 의 `irm | iex` 를 검증 없이 돌렸다 — 그 폴백을
  없애고, 실패하면 사용자에게 수동 설치 방법을 안내하고 멈춘다.)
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

$wingetArgs = @('install', '--id', 'Oven-sh.Bun', '-e', '--silent', '--source', 'winget',
    '--accept-package-agreements', '--accept-source-agreements')

if ($DryRun) {
    Write-StepLog -Message "실행 예정: winget $($wingetArgs -join ' ')" -DryRun
    exit 0
}

if (-not (Test-WingetAvailable)) {
    Write-Error 'winget 을 찾을 수 없습니다. Microsoft Store 에서 "앱 설치 관리자"(App Installer)를 설치한 뒤 다시 실행하세요.'
    exit 1
}

Write-StepLog -Message 'winget 으로 Bun 설치 중...'
& winget @wingetArgs
$installExit = $LASTEXITCODE
Update-SessionPath

if ($installExit -ne 0 -or -not (Test-CommandExists -Name 'bun')) {
    Write-Error "Bun 설치 실패 (winget 종료코드 $installExit). 수동 설치: winget install --id Oven-sh.Bun -e --source winget"
    exit 1
}
Write-StepLog -Message 'Bun 설치 완료'
exit 0
