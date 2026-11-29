<#
.SYNOPSIS
  에이전트 스타터팩 v2 — 원클릭 설치기 오케스트레이터.
  installer/steps/ 의 9단계를 순서대로 실행. 각 단계는 자체적으로 "이미 됐나?" 를
  체크해서 건너뛰므로, 중간에 끊겨도 다시 실행하면 이어서 진행된다(resume).

.PARAMETER BotToken
  6단계(텔레그램 봇)용 토큰. 안 주면 그 단계에서 직접 입력받음(또는 GUI 가 넘겨줌).

.PARAMETER DryRun
  아무것도 설치/변경하지 않고 각 단계가 "무엇을 할지"만 출력.

.PARAMETER AskHome
  테스트용 — %USERPROFILE% 대신 쓸 가짜 홈 경로. 비우면 $env:ASK_HOME 또는 진짜 홈.

.PARAMETER StepsOnly
  쉼표로 구분한 단계 이름만 실행(예: '01-git,02-vscode'). GUI 가 페이지별로
  일부 단계만 돌릴 때 씀. 비우면 9단계 전부.
#>
param(
    [string]$BotToken,
    [string]$ApiBase,
    [string]$AskHome,
    [string]$StepsOnly,
    [switch]$DryRun
)

$stepsDir = Join-Path $PSScriptRoot 'steps'
. (Join-Path $stepsDir '_common.ps1')

if (-not $AskHome) { $AskHome = Get-AskHome }
$progressFile = Join-Path $AskHome '.claude\agent-starter-kit-v2-install-progress.json'

function Get-CompletedSteps {
    if (-not (Test-Path $progressFile)) { return @() }
    try { return @((Get-Content $progressFile -Raw | ConvertFrom-Json)) } catch { return @() }
}

function Add-CompletedStep {
    param([string]$StepName)
    if ($DryRun) { return } # dry-run 은 진행 상태를 저장하지 않음(아무것도 안 바꾸는 게 원칙)
    $completed = @(Get-CompletedSteps) + $StepName | Select-Object -Unique
    $dir = Split-Path $progressFile -Parent
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    ($completed | ConvertTo-Json) | Set-Content -Path $progressFile -Encoding utf8
}

# 순서 고정. 각 항목: 이름, 스크립트, 공통 외 추가 파라미터(해시테이블 — 이름으로
# 정확히 바인딩되게. 배열을 splat 하면 위치 기반으로 바인딩돼 값이 엉뚱한 파라미터로
# 들어갈 수 있다 — 실제로 한 번 이렇게 걸려서 해시테이블 방식으로 고쳤다).
$steps = @(
    @{ Name = '01-git'; Script = '01-git.ps1'; ExtraParams = @{} }
    @{ Name = '02-vscode'; Script = '02-vscode.ps1'; ExtraParams = @{} }
    @{ Name = '03-claude-code'; Script = '03-claude-code.ps1'; ExtraParams = @{} }
    @{ Name = '04-bun'; Script = '04-bun.ps1'; ExtraParams = @{} }
    @{ Name = '05-login'; Script = '05-login.ps1'; ExtraParams = @{} }
    @{ Name = '06-telegram-bot'; Script = '06-telegram-bot.ps1'; ExtraParams = @{ BotToken = $BotToken; ApiBase = $ApiBase; AskHome = $AskHome } }
    @{ Name = '07-telegram-plugin'; Script = '07-telegram-plugin.ps1'; ExtraParams = @{} }
    @{ Name = '08-workspace'; Script = '08-workspace.ps1'; ExtraParams = @{ AskHome = $AskHome } }
    @{ Name = '09-launcher-autostart'; Script = '09-launcher-autostart.ps1'; ExtraParams = @{ AskHome = $AskHome } }
)

if ($StepsOnly) {
    $wanted = @($StepsOnly -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $steps = @($steps | Where-Object { $wanted -contains $_.Name })
}

$completed = @(Get-CompletedSteps)
Write-Host '=== 에이전트 스타터팩 v2 설치 시작 ==='

foreach ($step in $steps) {
    if ($completed -contains $step.Name) {
        Write-Host "[건너뜀] $($step.Name) — 이전 실행에서 완료됨"
        continue
    }

    $scriptPath = Join-Path $stepsDir $step.Script
    $callParams = @{}
    foreach ($key in $step.ExtraParams.Keys) {
        $val = $step.ExtraParams[$key]
        if ($null -ne $val -and $val -ne '') { $callParams[$key] = $val }
    }
    if ($DryRun) { $callParams['DryRun'] = $true }

    Write-Host "--- $($step.Name) ---"
    & $scriptPath @callParams
    $exitCode = $LASTEXITCODE

    if ($exitCode -ne 0) {
        Write-Host ""
        Write-Error "`"$($step.Name)`" 단계 실패 (종료코드 $exitCode). 문제 해결 후 install.ps1 을 다시 실행하면 여기서부터 이어서 진행합니다."
        exit $exitCode
    }
    Add-CompletedStep -StepName $step.Name
}

Write-Host '=== 설치 완료 ==='
if (-not $DryRun) {
    Write-Host "작업 폴더: $(Join-Path $AskHome 'Desktop\내-에이전트')"
    Write-Host '텔레그램에서 말을 걸어보세요.'
}
