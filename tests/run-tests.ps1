<#
.SYNOPSIS
  테스트 실행기. Pester 가 있으면 그걸로(이 PC 에는 Windows 기본 Pester 3.4.0 이 있음),
  없는 PC 라면 에러로 알려준다 — 새 의존성을 깔지 않는다(ponytail: 이미 있는 것부터).

  실제 설치/로그인/텔레그램 API 는 절대 건드리지 않는다. 전부 -DryRun 이거나
  ASK_HOME 가짜 홈 또는 로컬 가짜 서버로만 검증.
#>
param(
    [switch]$CI
)

$pester = Get-Module -ListAvailable Pester | Select-Object -First 1
if (-not $pester) {
    Write-Error 'Pester 모듈을 찾을 수 없음 — Windows 10/11 에는 기본 내장돼 있어야 함'
    exit 1
}
Import-Module Pester -RequiredVersion $pester.Version -Force

$result = Invoke-Pester -Script $PSScriptRoot -PassThru -EnableExit:$false

Write-Host ''
Write-Host "=== 테스트 결과: 통과 $($result.PassedCount) / 실패 $($result.FailedCount) / 건너뜀 $($result.SkippedCount) ==="

if ($result.FailedCount -gt 0) { exit 1 }
exit 0
