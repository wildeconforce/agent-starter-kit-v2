<#
.SYNOPSIS
  9단계: 실행기(start-agent.cmd + start-agent-watch.ps1) + 로그온 시 자동 시작(시작프로그램
  바로가기, 관리자 권한 불필요) + 데스크톱 바로가기 + 비상 정지 도구(ask-stop.cmd) + 데스크톱
  재개 파일. 권한 모드는 기본값 유지 — --dangerously-skip-permissions 사용 안 함. 권한
  요청은 텔레그램 플러그인이 승인 버튼으로 중계한다.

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

  2차 보안점검 8.1/8.2/8.3 수정 — 비상 정지가 "다음 자동 시작부터"만 막던 문제를 고친다:
   - start-agent.cmd 는 이제 claude 를 직접 부르지 않고, 같은 폴더의
     start-agent-watch.ps1(PowerShell)을 부른다. 그 스크립트가 claude 를
     Start-Process -NoNewWindow 로 띄운 뒤(같은 콘솔을 그대로 물려받아 대화형 터미널이
     그대로 보인다 — 가짜 claude 로 장시간 실행 + taskkill 흐름을 이 세션에서 실측 확인함,
     문서 하단 참고) STOP 파일을 몇 초 간격으로 지켜보다가 생기면 taskkill /T /F 로 그
     세션(자식 프로세스 포함) 을 그 자리에서 끝낸다 — "다음 로그인부터"가 아니라 지금
     당장 선다.
   - ask-stop.cmd(+ask-stop.ps1, 둘 다 실행기 폴더의 절대 경로, 8.2 수정: 스킬이
     %LOCALAPPDATA% 같은 환경변수 표기를 직접 풀 필요가 없다)를 만든다 — STOP 파일에
     시각을 적고 STOP_OK/STOP_FAIL 을 찍는다. emergency-stop 스킬은 이 고정 스크립트만
     실행하면 된다(팩 저장소 CONTRACT.md 와 공유하는 경로 계약).
   - 바탕화면에 "에이전트 다시 켜기.cmd" 를 추가로 둔다 — STOP 을 지우고 실행기를 다시
     시작한다. 8.3 수정: 재개는 에이전트가 하지 않고(emergency-stop 스킬의 allowed-tools
     에는 이 파일이 없음 — 팩 저장소 쪽 계약) 사람이 직접 눌러야 한다.

  실측(헤드리스 에이전트 환경의 한계 안에서, docs 하단에 더 적음): 가짜 claude.cmd(수십
  초짜리 반복 작업을 흉내냄)를 이 흐름으로 띄우고 STOP 을 만들면 taskkill /T /F 가 즉시
  그 프로세스(와 그 아래 자식)를 끝내는 것을 Start-Job + 반복 polling 으로 확인했다.
  Start-Process -NoNewWindow 가 .cmd/.exe 를 직접(쉘 연계 없이) 띄우는 것도 확인했다.
  실제 눈으로 보는 터미널 렌더링·키보드 입력(클로드 코드의 ink 기반 화면이 그 상태에서
  정상적으로 그려지는지)은 헤드리스 환경이라 이 세션에서 직접 보지 못했다 — 다음 깨끗한
  PC 실기 시험 항목으로 남긴다(docs/clean-pc-checklist.md).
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
$watchScriptPath = Join-Path $launcherDir 'start-agent-watch.ps1'
$askStopCmdPath = Join-Path $launcherDir 'ask-stop.cmd'
$askStopPs1Path = Join-Path $launcherDir 'ask-stop.ps1'
$stopFlagPath = Join-Path $launcherDir 'STOP'
$startupFolder = Get-AskStartupFolder -AskHome $AskHome
$startupShortcut = Join-Path $startupFolder '내 에이전트 시작.cmd'
$desktopFolder = Get-AskDesktop -AskHome $AskHome
$desktopShortcut = Join-Path $desktopFolder '내 에이전트 시작.cmd'
$desktopResumeShortcut = Join-Path $desktopFolder '에이전트 다시 켜기.cmd'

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

$STOP_CHECK_MARKER = 'ASK_STOP_CHECK_V2_WATCHER'
# 마커 문자열까지 확인 — 이 기능(또는 이전 버전의 STOP 체크) 추가 전에 만들어진 실행기는
# "이미 있음"으로 치지 않고 다시 만들어서 지금 지켜보는 방식으로 업그레이드한다.
$launcherExists = (Test-Path $launcherPath) -and ((Get-Content $launcherPath -Raw -ErrorAction SilentlyContinue) -match [regex]::Escape($STOP_CHECK_MARKER))
$startupExists = Test-Path $startupShortcut
$desktopExists = Test-Path $desktopShortcut
$resumeExists = Test-Path $desktopResumeShortcut

if ($launcherExists -and $startupExists -and $desktopExists -and $resumeExists) {
    Write-StepLog -Message '실행기 + 자동 시작(시작프로그램) + 바로가기 + 비상 정지 도구 이미 준비됨 — 건너뜀' -DryRun:$DryRun
    exit 0
}

if ($DryRun) {
    if (-not $launcherExists) { Write-StepLog -Message "실행 예정: $launcherPath + $watchScriptPath + $askStopCmdPath 생성 (작업 폴더 밖, claude 절대 경로, STOP 감시)" -DryRun }
    if (-not $startupExists) { Write-StepLog -Message "실행 예정: 시작프로그램 바로가기 생성 ($startupShortcut) — 관리자 권한 불필요" -DryRun }
    if (-not $desktopExists) { Write-StepLog -Message "실행 예정: 데스크톱 바로가기 생성 ($desktopShortcut)" -DryRun }
    if (-not $resumeExists) { Write-StepLog -Message "실행 예정: 데스크톱 재개 파일 생성 ($desktopResumeShortcut)" -DryRun }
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

    # start-agent-watch.ps1: claude 경로/인자는 매번 start-agent.cmd 가 인자로 넘긴다
    # (이 파일 자체는 어느 설치든 같은 범용 내용 — 8.1 수정 핵심).
    $watchLines = @(
        'param('
        '    [Parameter(Mandatory)][string]$ClaudeExe,'
        '    [Parameter(Mandatory)][string]$ClaudeArgs,'
        '    [Parameter(Mandatory)][string]$Workspace,'
        '    [Parameter(Mandatory)][string]$StopFlagPath'
        ')'
        'if (Test-Path $StopFlagPath) {'
        '    Write-Host "비상 정지 파일이 있어 에이전트를 시작하지 않습니다."'
        '    exit 0'
        '}'
        '$p = Start-Process -FilePath $ClaudeExe -ArgumentList $ClaudeArgs -WorkingDirectory $Workspace -NoNewWindow -PassThru'
        'while (-not $p.HasExited) {'
        '    if (Test-Path $StopFlagPath) {'
        '        try { & taskkill /PID $p.Id /T /F | Out-Null } catch {}'
        '        break'
        '    }'
        '    Start-Sleep -Seconds 4'
        '}'
        'exit 0'
    )
    Set-Utf8NoBomFile -Path $watchScriptPath -Content (($watchLines -join "`r`n") + "`r`n")

    $cmdLines = @(
        '@echo off'
        "rem $STOP_CHECK_MARKER"
        'chcp 65001 >nul'
        "if exist ""$stopFlagPath"" goto askstop"
        "cd /d ""$workspace"""
        "powershell -NoProfile -ExecutionPolicy Bypass -File ""$watchScriptPath"" -ClaudeExe ""$claudeExe"" -ClaudeArgs ""$CLAUDE_ARGS"" -Workspace ""$workspace"" -StopFlagPath ""$stopFlagPath"""
        'goto :eof'
        ':askstop'
        'echo 비상 정지 파일이 있어 에이전트를 시작하지 않습니다.'
        "echo 다시 시작하려면 바탕화면의 ""에이전트 다시 켜기"" 를 누르세요."
        'exit /b 0'
    )
    # 한글 경로/문구가 들어가므로 BOM 없는 UTF-8 + chcp 65001 조합으로 저장(4-1 수정).
    Set-Utf8NoBomFile -Path $launcherPath -Content (($cmdLines -join "`r`n") + "`r`n")
    Write-StepLog -Message "실행기 생성: $launcherPath (작업 폴더 밖, claude 절대 경로 호출, STOP 지속 감시)"

    # ask-stop.cmd/.ps1 — emergency-stop 스킬(팩 저장소)이 실행하는 고정 스크립트.
    # STOP 파일에 시각을 적고 성공하면 STOP_OK, 실패하면 STOP_FAIL + exit 1(8.2 수정:
    # 스킬이 %LOCALAPPDATA% 를 직접 풀 필요가 없게 절대 경로를 미리 파일에 박아둠).
    $askStopPs1Lines = @(
        'param([Parameter(ValueFromRemainingArguments = $true)]$Reason)'
        "`$stopFlagPath = '$stopFlagPath'"
        'try {'
        '    $line = "$(Get-Date -Format ''yyyy-MM-dd HH:mm:ss'') STOP $($Reason -join '' '')"'
        '    [IO.File]::WriteAllText($stopFlagPath, $line, (New-Object Text.UTF8Encoding $false))'
        '    if (Test-Path $stopFlagPath) { Write-Host "STOP_OK"; exit 0 }'
        '    Write-Host "STOP_FAIL"'
        '    exit 1'
        '} catch {'
        '    Write-Host "STOP_FAIL"'
        '    exit 1'
        '}'
    )
    Set-Utf8NoBomFile -Path $askStopPs1Path -Content (($askStopPs1Lines -join "`r`n") + "`r`n")
    $askStopCmdLines = @(
        '@echo off'
        'chcp 65001 >nul'
        "powershell -NoProfile -ExecutionPolicy Bypass -File ""$askStopPs1Path"" %*"
        'exit /b %ERRORLEVEL%'
    )
    Set-Utf8NoBomFile -Path $askStopCmdPath -Content (($askStopCmdLines -join "`r`n") + "`r`n")
    Write-StepLog -Message "비상 정지 도구 생성: $askStopCmdPath"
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

if (-not $resumeExists) {
    New-Item -ItemType Directory -Force -Path $desktopFolder | Out-Null
    # 8.3 수정: 재개는 사람이 직접 눌러야 한다 — STOP 을 지우고 실행기를 다시 시작하는 것뿐인
    # 아주 짧은 파일. emergency-stop 스킬의 allowed-tools 에는 이 파일이 없다(팩 저장소 계약).
    $resumeContent = (@(
        '@echo off'
        'chcp 65001 >nul'
        "if exist ""$stopFlagPath"" del ""$stopFlagPath"" >nul 2>nul"
        "start """" ""$launcherPath"""
    ) -join "`r`n") + "`r`n"
    Set-Utf8NoBomFile -Path $desktopResumeShortcut -Content $resumeContent
    if (-not (Test-Path $desktopResumeShortcut)) { Write-Error "데스크톱 재개 파일 생성 실패: $desktopResumeShortcut"; exit 1 }
    Write-StepLog -Message "데스크톱 재개 파일 생성: $desktopResumeShortcut"
}

Write-StepLog -Message '실행기 + 자동 시작 + 바로가기 + 비상 정지 도구 준비 완료'
exit 0
