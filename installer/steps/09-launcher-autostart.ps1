<#
.SYNOPSIS
  9단계: 실행기(start-agent.cmd) + 로그온 시 자동 시작(시작프로그램 바로가기, 관리자 권한
  불필요) + 데스크톱 바로가기. 권한 모드는 기본값 유지 — --dangerously-skip-permissions
  사용 안 함. 권한 요청은 텔레그램 플러그인이 승인 버튼으로 중계한다.

  (4-1 수정: 실행기를 에이전트가 쓸 수 있는 작업 폴더 밖 — %LOCALAPPDATA%\AgentStarterKit —
  에 두고, claude 를 PATH 검색이 아니라 설치 시점에 찾은 절대 경로로 호출한다. 그래야
  작업 폴더 안에 같은 이름의 가짜 claude.cmd 를 만들어도(= cmd.exe 는 현재 폴더를 PATH
  보다 먼저 봄) 그걸 실행하지 않는다.
   4-2 수정: 작업 스케줄러(관리자 권한 없이 AtLogOn 트리거 등록이 거부될 수 있고, 실패해도
  스크립트가 안 멈춰 "등록 완료"로 잘못 기록되는 문제) 대신 시작프로그램 폴더 바로가기를
  쓴다 — 더 간단하고 관리자 권한이 전혀 필요 없다. 이걸로 4-3(72시간 제한)·4-4(공백 경로
  인용) 문제도 같이 없어진다(작업 스케줄러 자체를 안 쓰므로).
   4-5 수정: 작업 폴더는 바탕화면이 아니라 홈 바로 밑(08 참고, OneDrive 백업 회피) —
  바탕화면에는 바로가기만 둔다.
   비상 정지(STOP 플래그, 팩 기능과 함께 추가): 실행기는 시작하기 전에
  %LOCALAPPDATA%\AgentStarterKit\STOP 파일이 있는지 본다. 있으면 클로드를 켜지 않고
  한국어 안내만 띄우고 즉시 끝난다 — 폭주하는 세션을 PC 재부팅 없이 멈추는 비상 버튼.
  이미 만들어진 실행기에 이 체크가 없으면(= 이 기능 추가 전 버전) 새로 만들어서
  업그레이드한다 — 그래서 "이미 준비됨" 판정에 마커 문자열 확인이 들어간다.)
#>
param(
    [string]$AskHome,
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

if (-not $AskHome) { $AskHome = Get-AskHome }
$workspace = Join-Path $AskHome '내-에이전트'
$launcherDir = Join-Path (Get-AskLocalAppData -AskHome $AskHome) 'AgentStarterKit'
$launcherPath = Join-Path $launcherDir 'start-agent.cmd'
$stopFlagPath = Join-Path $launcherDir 'STOP'
$startupFolder = Get-AskStartupFolder -AskHome $AskHome
$startupShortcut = Join-Path $startupFolder '내 에이전트 시작.cmd'
$desktopFolder = Get-AskDesktop -AskHome $AskHome
$desktopShortcut = Join-Path $desktopFolder '내 에이전트 시작.cmd'

# 텔레그램 채널 + 리모트 컨트롤을 켠 채로 세션 시작. --channels 는 "채널(research
# preview)" 기능 플래그로, claude --help 에는 안 보이지만(미리보기 기능이라 의도적으로
# 숨김) 실제로 동작한다 — 이 PC 의 claude 2.1.332 로 직접 확인됨(7-8 — 이전엔 추측이었음).
$CLAUDE_ARGS = '--channels plugin:telegram@claude-plugins-official --remote-control'

# 첫 실행 관문(글자색·보안 안내·폴더 신뢰)을 미리 끝내 둔다 — 자동 시작된 봇이 그 화면에서
# 조용히 멈추지 않게. 로그인(05) 뒤에 돌아야 하므로 여기서 하고, 이미 돼 있어도 매번 확인.
$claudeConfig = Join-Path $AskHome '.claude.json'
if ($DryRun) {
    Write-StepLog -Message "실행 예정: $claudeConfig 에 첫 실행 완료·작업 폴더 신뢰 표시" -DryRun
} else {
    Set-ClaudeFirstRunDone -ConfigPath $claudeConfig -Workspace $workspace
    Write-StepLog -Message '클로드 첫 실행 설정 완료(작업 폴더 신뢰 표시)'
}

$STOP_CHECK_MARKER = 'ASK_STOP_CHECK_V1'
# 마커 문자열까지 확인 — 이 기능 추가 전에 만들어진 실행기는 "이미 있음"으로 치지 않고
# 다시 만들어서 STOP 체크를 넣어준다(업그레이드).
$launcherExists = (Test-Path $launcherPath) -and ((Get-Content $launcherPath -Raw -ErrorAction SilentlyContinue) -match [regex]::Escape($STOP_CHECK_MARKER))
$startupExists = Test-Path $startupShortcut
$desktopExists = Test-Path $desktopShortcut

if ($launcherExists -and $startupExists -and $desktopExists) {
    Write-StepLog -Message '실행기 + 자동 시작(시작프로그램) + 바로가기 이미 준비됨 — 건너뜀' -DryRun:$DryRun
    exit 0
}

if ($DryRun) {
    if (-not $launcherExists) { Write-StepLog -Message "실행 예정: $launcherPath 생성 (작업 폴더 밖, claude 절대 경로)" -DryRun }
    if (-not $startupExists) { Write-StepLog -Message "실행 예정: 시작프로그램 바로가기 생성 ($startupShortcut) — 관리자 권한 불필요" -DryRun }
    if (-not $desktopExists) { Write-StepLog -Message "실행 예정: 데스크톱 바로가기 생성 ($desktopShortcut)" -DryRun }
    exit 0
}

New-Item -ItemType Directory -Force -Path $workspace | Out-Null
New-Item -ItemType Directory -Force -Path $launcherDir | Out-Null

if (-not $launcherExists) {
    $claudeCmd = Get-Command claude -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $claudeCmd) {
        Write-Error 'claude 명령을 찾을 수 없음 — 3단계(Claude Code 설치)가 끝났는지, PATH 가 갱신됐는지 확인하세요'
        exit 1
    }
    $claudeExe = $claudeCmd.Source
    $cmdLines = @(
        '@echo off'
        "rem $STOP_CHECK_MARKER"
        'chcp 65001 >nul'
        "if exist ""$stopFlagPath"" goto askstop"
        "cd /d ""$workspace"""
        """$claudeExe"" $CLAUDE_ARGS"
        'if errorlevel 1 pause'
        'goto :eof'
        ':askstop'
        'echo 비상 정지 파일이 있어 에이전트를 시작하지 않습니다.'
        "echo 다시 시작하려면 이 파일을 지우세요: ""$stopFlagPath"""
        'exit /b 0'
    )
    # 한글 경로/문구가 들어가므로 BOM 없는 UTF-8 + chcp 65001 조합으로 저장(4-1 수정).
    Set-Utf8NoBomFile -Path $launcherPath -Content (($cmdLines -join "`r`n") + "`r`n")
    Write-StepLog -Message "실행기 생성: $launcherPath (작업 폴더 밖, claude 절대 경로 호출)"
}

# 바로가기(.lnk, WScript.Shell)는 영어 윈도우에서 한글 이름·경로가 들어가면 저장이 실패하고,
# 그 오류가 위로 안 올라와 "완료"로 표시되던 문제(애저 실기 시험 11-30) — 시작프로그램·바탕화면에
# 실행기를 부르는 작은 .cmd 를 둔다(시작프로그램 폴더의 .cmd 도 로그온 때 실행된다).
# 실행기 경로에 한글이 있어도 되게 chcp 65001 + BOM 없는 UTF-8.
$ErrorActionPreference = 'Stop'
$callerContent = (@(
    '@echo off'
    'chcp 65001 >nul'
    "start """" ""$launcherPath"""
) -join "`r`n") + "`r`n"

if (-not $startupExists) {
    New-Item -ItemType Directory -Force -Path $startupFolder | Out-Null
    Set-Utf8NoBomFile -Path $startupShortcut -Content $callerContent
    if (-not (Test-Path $startupShortcut)) { Write-Error "시작프로그램 등록 실패: $startupShortcut"; exit 1 }
    Write-StepLog -Message "시작프로그램 등록 완료(관리자 권한 불필요): $startupShortcut"
}

if (-not $desktopExists) {
    New-Item -ItemType Directory -Force -Path $desktopFolder | Out-Null
    Set-Utf8NoBomFile -Path $desktopShortcut -Content $callerContent
    if (-not (Test-Path $desktopShortcut)) { Write-Error "바탕화면 실행 파일 생성 실패: $desktopShortcut"; exit 1 }
    Write-StepLog -Message "바탕화면 실행 파일 생성: $desktopShortcut"
}

Write-StepLog -Message '실행기 + 자동 시작 + 바로가기 준비 완료'
exit 0
