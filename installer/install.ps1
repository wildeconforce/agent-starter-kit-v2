<#
.SYNOPSIS
  에이전트 스타터팩 v2 — 원클릭 설치기 오케스트레이터.
  installer/steps/ 의 10단계를 순서대로 실행. 각 단계는 자체적으로 "이미 됐나?" 를
  체크해서 건너뛰므로, 중간에 끊겨도 다시 실행하면 이어서 진행된다(resume).

  (7-3 수정: 예전엔 "완료한 단계 목록"을 별도 진행 파일에 저장해두고 그 목록에 있으면
  단계 자신의 체크조차 없이 건너뛰었다 — 거짓으로 "성공" 기록이 남으면(예: 작업
  스케줄러 등록 실패인데 다음 줄이 그냥 넘어가던 옛 버그) 다시는 그 단계를 시도하지
  않는 문제가 있었다. 지금은 그 파일을 없애고 매번 각 단계 스스로의 "이미 됐나" 체크에만
  맡긴다 — 이미 설치된 건 그 단계가 즉시 건너뛰므로 다시 실행해도 비용이 거의 없다.)

.PARAMETER BotToken
  6단계(텔레그램 봇)용 토큰. 안 주면 그 단계에서 직접 입력받음(또는 GUI 가 넘겨줌).

.PARAMETER DryRun
  아무것도 설치/변경하지 않고 각 단계가 "무엇을 할지"만 출력.

.PARAMETER AskHome
  테스트용 — %USERPROFILE% 대신 쓸 가짜 홈 경로. 비우면 $env:ASK_HOME(ASK_TEST_MODE=1
  일 때만) 또는 진짜 홈.

.PARAMETER StepsOnly
  쉼표로 구분한 단계 이름만 실행(예: '01-git,02-vscode'). GUI 가 페이지별로
  일부 단계만 돌릴 때 씀. 비우면 10단계 전부.

.PARAMETER PacksSelected
  10단계(목적별 작업 팩)용 — 쉼표로 구분한 팩 id 목록(packs.json 의 id 필드, plugin 이름이
  아님 — 예: 'basic,video'. 10.1 수정: 예전엔 'ask-basic,ask-video' 로 잘못 적혀 있었는데,
  실제 id 는 plugin 과 다르다 — 이 설명대로 'ask-basic' 을 넘기면 카탈로그에 없는 id 라
  "선택 안 됨"으로 처리되어 설치돼 있던 팩이 제거된다).
  안 주면 그 단계가 GUI 가 남겨둔 packs-selected.json 또는 기본 팩만으로 진행.

.PARAMETER PacksSource
  10단계 카탈로그/마켓플레이스 출처를 로컬 경로나 다른 깃헙 저장소로 바꿈 —
  ASK_TEST_MODE=1 일 때만 허용(-ApiBase 와 같은 규칙).

.PARAMETER PacksAutoUpdate
  10단계 — 팩 마켓플레이스 자동 업데이트. 'true'/'false' 문자열(2차 보안점검 1.1(가)/5.1
  수정으로 기본은 꺼짐). [switch] 가 아닌 이유는 10-packs.ps1 상단 주석 참고 — "꺼짐을
  명시적으로 골랐다"와 "이번엔 아무 선택도 안 했다(이전 값 유지)"를 구분해야 해서다.
  비우면(기본) 이전 settings.json 값을 그대로 이어간다. 팩 화면의 "팩 자동 업데이트"
  체크박스 상태가 이 값으로 그대로 넘어온다.
#>
param(
    [string]$BotToken,
    [string]$ApiBase,
    [string]$AskHome,
    [string]$StepsOnly,
    [string]$PacksSelected,
    [string]$PacksSource,
    [string]$PacksAutoUpdate,
    [switch]$DryRun
)

$stepsDir = Join-Path $PSScriptRoot 'steps'
. (Join-Path $stepsDir '_common.ps1')

if (-not $AskHome) { $AskHome = Get-AskHome }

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
    @{ Name = '10-packs'; Script = '10-packs.ps1'; ExtraParams = @{ AskHome = $AskHome; PacksSelected = $PacksSelected; PacksSource = $PacksSource; PacksAutoUpdate = $PacksAutoUpdate } }
)

if ($StepsOnly) {
    $wanted = @($StepsOnly -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $steps = @($steps | Where-Object { $wanted -contains $_.Name })
}

Write-Host '=== 에이전트 스타터팩 v2 설치 시작 ==='

foreach ($step in $steps) {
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
        Write-Error "`"$($step.Name)`" 단계 실패 (종료코드 $exitCode). 문제 해결 후 install.ps1 을 다시 실행하면 이미 끝난 단계는 건너뛰고 이어서 진행합니다."
        exit $exitCode
    }

    # install.ps1 을 터미널에서 직접 돌리는 경우(GUI 는 06 을 따로 호출해서 직접 확인창을
    # 띄운다) — 06 이 코드를 보낸 사람을 찾아 "대기" 상태로만 남겼으면 여기서 Y/N 으로
    # 확인받고 확정/거절한다(1-1 수정: 확인 없이 등록되는 경로를 CLI 쪽에도 안 남긴다).
    if ($step.Name -eq '06-telegram-bot' -and -not $DryRun) {
        $pendingPath = Join-Path $AskHome '.claude\channels\telegram\pending-pairing.json'
        if (Test-Path $pendingPath) {
            $pending = Get-Content $pendingPath -Raw | ConvertFrom-Json
            $displayName = if ($pending.username) { "$($pending.firstName) (@$($pending.username))" } else { "$($pending.firstName) (id: $($pending.id))" }
            $answer = Read-Host "$displayName 님을 주인으로 등록할까요? (y/n)"
            $confirmParams = @{ AskHome = $AskHome }
            if ($BotToken) { $confirmParams['BotToken'] = $BotToken }
            if ($answer -match '^(y|Y|예)$') { $confirmParams['ConfirmPairing'] = $true } else { $confirmParams['RejectPairing'] = $true }
            & $scriptPath @confirmParams
            if ($LASTEXITCODE -ne 0) {
                Write-Error '페어링 확인 처리 실패'
                exit $LASTEXITCODE
            }
        }
    }
}

Write-Host '=== 설치 완료 ==='
if (-not $DryRun) {
    Write-Host "작업 폴더: $(Join-Path $AskHome '내-에이전트')"
    Write-Host '텔레그램에서 말을 걸어보세요.'
}
exit 0
