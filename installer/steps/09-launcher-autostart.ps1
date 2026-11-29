<#
.SYNOPSIS
  9단계: 실행기(start-agent.cmd) + 로그온 시 자동 시작(작업 스케줄러, 관리자 권한 불필요)
  + 데스크톱 바로가기. 권한 모드는 기본값 유지 — --dangerously-skip-permissions 사용 안 함.
  권한 요청은 텔레그램 플러그인이 승인 버튼으로 중계한다.

  참고: 계획서/플러그인 README 는 `claude --channels plugin:telegram@...` 를 쓰라고
  하지만, 이 PC에 설치된 claude 2.1.332 의 `claude --help` 전역 옵션 목록에는
  `--channels` 가 보이지 않는다(--remote-control 은 있음). 플러그인 공식 문서가 더
  권위있는 출처라 그대로 쓰되, 실제 설치 테스트 때 버전 확인 필요(README 참고).
#>
param(
    [string]$AskHome,
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

if (-not $AskHome) { $AskHome = Get-AskHome }
$workspace = Join-Path $AskHome 'Desktop\내-에이전트'
$launcherPath = Join-Path $workspace 'start-agent.cmd'
$desktopShortcut = Join-Path $AskHome 'Desktop\내 에이전트 시작.lnk'
$TASK_NAME = 'AgentStarterKitV2-AutoStart'

$CLAUDE_ARGS = '--channels plugin:telegram@claude-plugins-official --remote-control'

function Test-AutoStartTaskExists {
    try {
        return [bool](Get-ScheduledTask -TaskName $TASK_NAME -ErrorAction SilentlyContinue)
    } catch { return $false }
}

$launcherExists = Test-Path $launcherPath
$taskExists = Test-AutoStartTaskExists
$shortcutExists = Test-Path $desktopShortcut

if ($launcherExists -and $taskExists -and $shortcutExists) {
    Write-StepLog -Message '실행기 + 자동 시작 + 바로가기 이미 준비됨 — 건너뜀' -DryRun:$DryRun
    exit 0
}

if ($DryRun) {
    if (-not $launcherExists) { Write-StepLog -Message "실행 예정: $launcherPath 생성" -DryRun }
    if (-not $taskExists) { Write-StepLog -Message "실행 예정: 작업 스케줄러 등록 '$TASK_NAME' (로그온 시, 관리자 권한 불필요)" -DryRun }
    if (-not $shortcutExists) { Write-StepLog -Message "실행 예정: 데스크톱 바로가기 생성 ($desktopShortcut)" -DryRun }
    exit 0
}

New-Item -ItemType Directory -Force -Path $workspace | Out-Null

if (-not $launcherExists) {
    $cmdContent = @"
@echo off
cd /d "%~dp0"
claude $CLAUDE_ARGS
"@
    Set-Content -Path $launcherPath -Value $cmdContent -Encoding ascii
    Write-StepLog -Message "실행기 생성: $launcherPath"
}

if (-not $taskExists) {
    $action = New-ScheduledTaskAction -Execute $launcherPath -WorkingDirectory $workspace
    $trigger = New-ScheduledTaskTrigger -AtLogOn
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName $TASK_NAME -Action $action -Trigger $trigger `
        -Settings $settings -RunLevel Limited -Description '에이전트 스타터팩 v2 — 로그온 시 자동 시작' | Out-Null
    Write-StepLog -Message "작업 스케줄러 등록 완료: $TASK_NAME (관리자 권한 불필요)"
}

if (-not $shortcutExists) {
    $wsh = New-Object -ComObject WScript.Shell
    $shortcut = $wsh.CreateShortcut($desktopShortcut)
    $shortcut.TargetPath = $launcherPath
    $shortcut.WorkingDirectory = $workspace
    $shortcut.Description = '내 에이전트 시작 (텔레그램 연결)'
    $shortcut.Save()
    Write-StepLog -Message "데스크톱 바로가기 생성: $desktopShortcut"
}

Write-StepLog -Message '실행기 + 자동 시작 + 바로가기 준비 완료'
