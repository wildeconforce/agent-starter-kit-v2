<#
  이미 설치된 것(git/vscode/claude/bun/로그인/플러그인)을 다시 설치 시도하지 않고
  건너뜨는지 확인. 이 테스트 PC 에는 이미 다 깔려있으니 "이미 설치됨" 분기가
  자연스럽게 테스트된다 — winget/실제 네트워크 설치는 어차피 호출 안 됨.

  08/09 은 ASK_HOME(가짜 홈)에만 파일을 쓰므로 실제로 비-DryRun 으로도 실행해서
  검증한다. 09 의 시작프로그램/바탕화면 바로가기도 ASK_TEST_MODE=1 + 가짜 AskHome 일
  때만 가짜 경로를 쓰므로(안전 규칙), 진짜 시작프로그램/바탕화면은 절대 안 건드린다.
#>

$stepsDir = Join-Path $PSScriptRoot '..\installer\steps'
$scratchRoot = Join-Path $env:TEMP 'agentkit-v2-pester'
$env:ASK_TEST_MODE = '1'

function New-ScratchAskHome {
    $dir = Join-Path $scratchRoot ([Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    return $dir
}

Describe '이미 설치된 도구는 건너뜀 (이 테스트 PC = git/code/claude/bun 전부 설치됨)' {
    It '01-git.ps1 -DryRun: 건너뜀 메시지 + exit 0, winget 호출 안 함' {
        $out = & powershell -NoProfile -File (Join-Path $stepsDir '01-git.ps1') -DryRun 2>&1
        $LASTEXITCODE | Should Be 0
        ($out -join "`n") | Should Match '이미 설치됨'
        ($out -join "`n") | Should Not Match 'winget install'
    }
    It '02-vscode.ps1 -DryRun: 건너뜀' {
        & powershell -NoProfile -File (Join-Path $stepsDir '02-vscode.ps1') -DryRun 2>&1 | Out-Null
        $LASTEXITCODE | Should Be 0
    }
    It '03-claude-code.ps1 -DryRun: 건너뜀' {
        & powershell -NoProfile -File (Join-Path $stepsDir '03-claude-code.ps1') -DryRun 2>&1 | Out-Null
        $LASTEXITCODE | Should Be 0
    }
    It '04-bun.ps1 -DryRun: 건너뜀' {
        & powershell -NoProfile -File (Join-Path $stepsDir '04-bun.ps1') -DryRun 2>&1 | Out-Null
        $LASTEXITCODE | Should Be 0
    }
    It '05-login.ps1 -DryRun: 이미 로그인됨 — 건너뜀 (claude auth login 안 띄움)' {
        $out = & powershell -NoProfile -File (Join-Path $stepsDir '05-login.ps1') -DryRun 2>&1
        $LASTEXITCODE | Should Be 0
        ($out -join "`n") | Should Match '로그인'
    }
    It '07-telegram-plugin.ps1 -DryRun: 이미 설치+활성화됨 — 건너뜀 (실제 claude plugin list --json 사용)' {
        $out = & powershell -NoProfile -File (Join-Path $stepsDir '07-telegram-plugin.ps1') -DryRun 2>&1
        $LASTEXITCODE | Should Be 0
        ($out -join "`n") | Should Match '건너뜀'
    }
}

Describe '07-telegram-plugin.ps1 — claude plugin list --json 응답을 정확히 해석 (2-6 수정: 문자열 비교 대신 JSON)' {
    $fakeBinDir = Join-Path $scratchRoot ("fakebin-07-$([Guid]::NewGuid().ToString('N'))")
    New-Item -ItemType Directory -Force -Path $fakeBinDir | Out-Null
    $fakeClaudeCmd = Join-Path $fakeBinDir 'claude.cmd'
    # (fakeBinDir 는 $scratchRoot 아래라 파일 맨 끝 '정리' Describe 에서 통째로 지워짐 —
    # Pester 3.4 는 Describe 본문에서 바로 대입한 변수가 AfterAll 스코프에 안 보여서
    # 여기서 따로 AfterAll 을 안 둔다.)

    It '가짜 claude 가 enabled:true 로 응답하면 "건너뜀" — 실제 설치/네트워크 호출 전혀 안 함' {
        # 다른 플러그인은 enabled 지만 우리가 찾는 id 는 없는 경우까지 같이 넣어 식별이
        # id 로 정확히 되는지도 같이 본다(문자열 비교였다면 '✔ enabled' 만 보고 참이 됐을 상황).
        Set-Content -Path $fakeClaudeCmd -Value @'
@echo off
echo [{"id":"other-plugin@someone","enabled":true},{"id":"telegram@claude-plugins-official","enabled":true}]
'@ -Encoding ascii

        $oldPath = $env:Path
        try {
            $env:Path = "$fakeBinDir;$oldPath"
            $out = & powershell -NoProfile -File (Join-Path $stepsDir '07-telegram-plugin.ps1') 2>&1
            ($out -join "`n") | Should Match '건너뜀'
            $LASTEXITCODE | Should Be 0
        } finally {
            $env:Path = $oldPath
        }
    }

    It '가짜 claude 가 enabled:false 로 응답하면 "건너뜀" 판정이 나오지 않음(=설치를 다시 시도하려 함)' {
        Set-Content -Path $fakeClaudeCmd -Value @'
@echo off
echo [{"id":"telegram@claude-plugins-official","enabled":false}]
'@ -Encoding ascii

        $oldPath = $env:Path
        try {
            $env:Path = "$fakeBinDir;$oldPath"
            $out = & powershell -NoProfile -File (Join-Path $stepsDir '07-telegram-plugin.ps1') -DryRun 2>&1
            ($out -join "`n") | Should Not Match '건너뜀'
            ($out -join "`n") | Should Match 'install'
        } finally {
            $env:Path = $oldPath
        }
    }
}

Describe '08-workspace.ps1 — 작업 폴더 생성(바탕화면 아님, 4-5 수정) + 재실행해도 덮어쓰지 않음 + deny 설정(5-1)' {
    $askHome = New-ScratchAskHome

    It '처음 실행하면 홈 바로 밑에 CLAUDE.md / MEMORY.md / .claude/settings.json 생성' {
        & powershell -NoProfile -File (Join-Path $stepsDir '08-workspace.ps1') -AskHome $askHome 2>&1 | Out-Null
        $LASTEXITCODE | Should Be 0
        (Join-Path $askHome '내-에이전트\CLAUDE.md') | Should Exist
        (Join-Path $askHome '내-에이전트\MEMORY.md') | Should Exist
        (Join-Path $askHome '내-에이전트\.claude\settings.json') | Should Exist
        (Join-Path $askHome 'Desktop\내-에이전트') | Should Not Exist
    }

    It '.claude/settings.json 에 permissions.deny 가 있고 .env/.ssh/.claude 를 막음' {
        $settings = Get-Content (Join-Path $askHome '내-에이전트\.claude\settings.json') -Raw | ConvertFrom-Json
        $settings.permissions.deny | Should Not Be $null
        ($settings.permissions.deny -join ' ') | Should Match '\.env'
        ($settings.permissions.deny -join ' ') | Should Match '\.ssh'
    }

    It '.claude/settings.json 의 deny 가 실행기 폴더(AgentStarterKit)도 막음(2차 보안점검 8.3 수정)' {
        $settings = Get-Content (Join-Path $askHome '내-에이전트\.claude\settings.json') -Raw | ConvertFrom-Json
        ($settings.permissions.deny -join ' ') | Should Match 'AgentStarterKit'
    }

    It 'starter-CLAUDE.md 에 키 출력 금지 규칙과 정확히 두 가지 예외(비상정지/팩 설치삭제)가 있고, "다시 켜줘"는 빠져 있음(3.2/4.1 수정)' {
        $claudeMd = Join-Path $askHome '내-에이전트\CLAUDE.md'
        $content = Get-Content $claudeMd -Raw
        $content | Should Match 'API 키'
        $content | Should Match 'ask-stop\.cmd'
        $content | Should Match 'claude plugin install'
        $content | Should Match 'claude plugin uninstall'
        $content | Should Match '다시 켜줘.{0,20}이 예외에 없습니다'
    }

    It '사용자가 CLAUDE.md 를 고친 뒤 재실행해도 덮어쓰지 않음(건너뜀)' {
        $claudeMd = Join-Path $askHome '내-에이전트\CLAUDE.md'
        Set-Content -Path $claudeMd -Value '내가 직접 수정한 내용' -Encoding utf8
        $out = & powershell -NoProfile -File (Join-Path $stepsDir '08-workspace.ps1') -AskHome $askHome 2>&1
        $LASTEXITCODE | Should Be 0
        ($out -join "`n") | Should Match '건너뜀'
        (Get-Content $claudeMd -Raw) | Should Match '내가 직접 수정한 내용'
    }

    It '-DryRun 이면 폴더를 만들지 않음' {
        $freshHome = New-ScratchAskHome
        & powershell -NoProfile -File (Join-Path $stepsDir '08-workspace.ps1') -AskHome $freshHome -DryRun 2>&1 | Out-Null
        (Join-Path $freshHome '내-에이전트') | Should Not Exist
    }
}

Describe '09-launcher-autostart.ps1 — DryRun 이면 아무 것도 안 만듦' {
    It '-DryRun: 실행기/바로가기 전부 미생성, 작업 스케줄러 대신 시작프로그램 방식임을 안내' {
        $askHome = New-ScratchAskHome
        $out = & powershell -NoProfile -File (Join-Path $stepsDir '09-launcher-autostart.ps1') -AskHome $askHome -DryRun 2>&1
        $LASTEXITCODE | Should Be 0
        (Join-Path $askHome '내-에이전트\start-agent.cmd') | Should Not Exist
        (Join-Path $askHome 'Startup\내 에이전트 시작.cmd') | Should Not Exist
        (Join-Path $askHome 'Desktop\내 에이전트 시작.cmd') | Should Not Exist
        ($out -join "`n") | Should Match '시작프로그램'
    }
}

Describe '09-launcher-autostart.ps1 — 실행기가 작업 폴더 밖에 있고 claude 를 절대 경로로 부름 (4-1 수정)' {
    $askHome = Join-Path $scratchRoot ("launcher-$([Guid]::NewGuid().ToString('N'))-한글폴더")
    New-Item -ItemType Directory -Force -Path $askHome | Out-Null

    # 가짜 claude.cmd: 받은 인자를 그대로 파일에 적고 종료 — 실행기가 PATH 검색이 아니라
    # 절대 경로로 "바로 이 파일"을 부르는지 확인하기 위함.
    # (echo 의 ">" 리다이렉션 대상 파일 경로는 일부러 순수 ASCII 폴더에 둔다 — 이 PC는
    # 시스템 ANSI 코드페이지가 65001(UTF-8 베타)인데, 그 상태에서 배치파일이 "내부에서
    # > 로 리다이렉션하는 대상 경로"에 한글이 있으면 그 리다이렉션 자체가 깨지는 별개의
    # 레거시 버그를 이 세션에서 실측했다. claude.cmd 를 한글 경로에서 "호출"하는 것
    # 자체는 정상 동작함(직접 검증됨) — 이건 테스트용 가짜 로그 파일의 위치 문제일 뿐,
    # 실행기(start-agent.cmd)는 어디에도 ">" 리다이렉션을 안 쓰므로 실제 제품 코드와는
    # 무관하다.)
    $asciiLogDir = Join-Path $env:TEMP "agentkit-v2-pester-launcher-log-$([Guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Force -Path $asciiLogDir | Out-Null
    $fakeBinDir = Join-Path $askHome 'fakebin'
    New-Item -ItemType Directory -Force -Path $fakeBinDir | Out-Null
    $echoLog = Join-Path $asciiLogDir 'claude-args-seen.txt'
    $fakeClaudeCmd = Join-Path $fakeBinDir 'claude.cmd'
    Set-Content -Path $fakeClaudeCmd -Value "@echo off`r`necho %* > `"$echoLog`"`r`n" -Encoding ascii

    # 워크스페이스(작업 폴더) 안에도 "가짜" claude.cmd 를 하나 심어둔다 — cmd.exe 는
    # 현재 폴더를 PATH 보다 먼저 보므로, 실행기가 절대 경로로 안 부르고 그냥 `claude` 로
    # 불렀다면 이 "함정" 파일이 실행돼 함정 로그가 생길 것이다(= 버그 재발 감지용).
    $workspace = Join-Path $askHome '내-에이전트'
    New-Item -ItemType Directory -Force -Path $workspace | Out-Null
    $trapLog = Join-Path $asciiLogDir 'trap-triggered.txt'
    Set-Content -Path (Join-Path $workspace 'claude.cmd') -Value "@echo off`r`necho TRAP > `"$trapLog`"`r`n" -Encoding ascii

    $oldPath = $env:Path
    try {
        $env:Path = "$fakeBinDir;$oldPath"
        & powershell -NoProfile -File (Join-Path $stepsDir '09-launcher-autostart.ps1') -AskHome $askHome 2>&1 | Out-Null
        $genExit = $LASTEXITCODE

        $launcherDir = Join-Path $askHome 'AppData\Local\AgentStarterKit'
        $launcherPath = Join-Path $launcherDir 'start-agent.cmd'

        It '실행기 생성 자체가 성공함' {
            $genExit | Should Be 0
        }
        It '실행기가 작업 폴더 밖(LOCALAPPDATA 상당 경로)에 생성됨' {
            $launcherPath | Should Exist
        }
        It '실행기 내용이 claude 를 절대 경로(가짜 claude.cmd 의 전체 경로)로 호출함' {
            $content = Get-Content $launcherPath -Raw
            $content | Should Match ([regex]::Escape($fakeClaudeCmd))
        }
        It 'BOM 없는 UTF-8 로 저장됨(한글 처리, 7-6)' {
            $bytes = [IO.File]::ReadAllBytes($launcherPath)
            ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should Be $false
        }

        if (Test-Path $echoLog) { Remove-Item $echoLog -Force }
        if (Test-Path $trapLog) { Remove-Item $trapLog -Force }
        & $launcherPath

        It '실제로 실행하면(한글 경로 포함) 가짜 claude.cmd 가 기대한 인자를 받음' {
            $echoLog | Should Exist
            (Get-Content $echoLog -Raw) | Should Match '--channels plugin:telegram@claude-plugins-official --remote-control'
        }
        It '작업 폴더 안의 "함정" claude.cmd 는 실행되지 않음(절대 경로 호출 확인)' {
            $trapLog | Should Not Exist
        }
    } finally {
        $env:Path = $oldPath
        Remove-Item $askHome -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item $asciiLogDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe '09-launcher-autostart.ps1 — 비상 정지(STOP) 플래그' {
    $askHome = Join-Path $scratchRoot ("stop-$([Guid]::NewGuid().ToString('N'))")
    New-Item -ItemType Directory -Force -Path $askHome | Out-Null

    $asciiLogDir = Join-Path $env:TEMP "agentkit-v2-pester-stop-log-$([Guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Force -Path $asciiLogDir | Out-Null
    $fakeBinDir = Join-Path $askHome 'fakebin'
    New-Item -ItemType Directory -Force -Path $fakeBinDir | Out-Null
    $echoLog = Join-Path $asciiLogDir 'claude-args-seen.txt'
    $fakeClaudeCmd = Join-Path $fakeBinDir 'claude.cmd'
    Set-Content -Path $fakeClaudeCmd -Value "@echo off`r`necho CALLED > `"$echoLog`"`r`n" -Encoding ascii

    $launcherDir = Join-Path $askHome 'AppData\Local\AgentStarterKit'
    $launcherPath = Join-Path $launcherDir 'start-agent.cmd'
    $stopFlagPath = Join-Path $launcherDir 'STOP'

    $oldPath = $env:Path
    try {
        $env:Path = "$fakeBinDir;$oldPath"
        & powershell -NoProfile -File (Join-Path $stepsDir '09-launcher-autostart.ps1') -AskHome $askHome 2>&1 | Out-Null

        It '평소에는(STOP 없음) 실행기가 claude 를 부름' {
            if (Test-Path $echoLog) { Remove-Item $echoLog -Force }
            & $launcherPath
            $echoLog | Should Exist
        }

        It 'STOP 파일을 만들면 실행기가 claude 를 부르지 않고 안내만 하고 끝남(exit 0)' {
            Remove-Item $echoLog -Force -ErrorAction SilentlyContinue
            New-Item -ItemType Directory -Force -Path $launcherDir | Out-Null
            Set-Content -Path $stopFlagPath -Value 'stop' -Encoding ascii
            $out = & $launcherPath
            $exitCode = $LASTEXITCODE
            $exitCode | Should Be 0
            $echoLog | Should Not Exist
            ($out -join "`n") | Should Match '비상 정지'
        }

        It 'STOP 파일을 지우면 다시 정상 동작' {
            Remove-Item $stopFlagPath -Force -ErrorAction SilentlyContinue
            Remove-Item $echoLog -Force -ErrorAction SilentlyContinue
            & $launcherPath
            $echoLog | Should Exist
        }

        It '옛 버전(STOP 체크 마커 없음) 실행기는 "이미 준비됨"으로 치지 않고 다시 생성해 업그레이드함' {
            Set-Content -Path $launcherPath -Value "@echo off`r`necho old version, no stop check`r`n" -Encoding ascii
            $out = & powershell -NoProfile -File (Join-Path $stepsDir '09-launcher-autostart.ps1') -AskHome $askHome 2>&1
            ($out -join "`n") | Should Not Match '이미 준비됨'
            (Get-Content $launcherPath -Raw) | Should Match 'ASK_STOP_CHECK_V2_WATCHER'
        }
    } finally {
        $env:Path = $oldPath
        Remove-Item $askHome -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item $asciiLogDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe '09-launcher-autostart.ps1 — 2차 보안점검 8.1 수정: STOP 이 "지금 도는" 세션도 끝냄(실시간 감시)' {
    It '장시간 실행되는 가짜 claude 를 띄운 뒤 STOP 을 만들면 taskkill 로 즉시 끝남(다음 로그인까지 안 기다림)' {
        $askHome = Join-Path $scratchRoot ("stopwatch-$([Guid]::NewGuid().ToString('N'))")
        New-Item -ItemType Directory -Force -Path $askHome | Out-Null
        $asciiLogDir = Join-Path $env:TEMP "agentkit-v2-pester-stopwatch-$([Guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Force -Path $asciiLogDir | Out-Null
        $fakeBinDir = Join-Path $askHome 'fakebin'
        New-Item -ItemType Directory -Force -Path $fakeBinDir | Out-Null
        $fakeClaudeCmd = Join-Path $fakeBinDir 'claude.cmd'
        $tickLog = Join-Path $asciiLogDir 'ticklog.txt'
        # 가짜 claude: 1초마다 tick 을 60번까지 적는 "장시간 대화형 세션" 흉내(ping 을 타이머로 씀).
        $fakeContent = (@(
            '@echo off'
            'setlocal enabledelayedexpansion'
            'set /a i=0'
            ':loop'
            'set /a i=i+1'
            "echo tick %i% >> ""$tickLog"""
            'ping -n 2 127.0.0.1 >nul'
            'if %i% lss 60 goto loop'
        ) -join "`r`n") + "`r`n"
        Set-Content -Path $fakeClaudeCmd -Value $fakeContent -Encoding ascii

        $oldPath = $env:Path
        try {
            $env:Path = "$fakeBinDir;$oldPath"
            & powershell -NoProfile -File (Join-Path $stepsDir '09-launcher-autostart.ps1') -AskHome $askHome 2>&1 | Out-Null
            $launcherDir = Join-Path $askHome 'AppData\Local\AgentStarterKit'
            $launcherPath = Join-Path $launcherDir 'start-agent.cmd'
            $stopFlagPath = Join-Path $launcherDir 'STOP'

            # 실행기는 claude(가짜)가 끝날 때까지 안 돌아오므로 백그라운드로 띄운다
            # (실사용에서도 시작프로그램이 실행기를 띄우고, 이 PowerShell 창은 그 뒤로 claude
            # 세션이 끝날 때까지 떠 있는 것과 같은 모양).
            $job = Start-Job -ScriptBlock { param($p) & $p } -ArgumentList $launcherPath

            Start-Sleep -Seconds 3
            $beforeCount = if (Test-Path $tickLog) { @(Get-Content $tickLog | Where-Object { $_ }).Count } else { 0 }
            $beforeCount | Should BeGreaterThan 0   # claude(가짜)가 실제로 돌고 있었다는 확인

            New-Item -ItemType File -Path $stopFlagPath -Force | Out-Null   # "비상 정지" 신호

            # watch.ps1 은 STOP 을 최대 4초 간격으로 확인하므로(Start-Sleep -Seconds 4), 감지해서
            # 실제로 taskkill 할 때까지 그 정도 지연은 정상이다 — 그래서 "STOP 직전" 과 비교하지
            # 않고, "Job(= 실행기 전체)이 실제로 끝난 뒤"의 tick 수가 "그 뒤로도 더 늘지 않는지"
            # 로 종료를 확인한다(지연 자체는 버그가 아니라 설계된 polling 간격).
            $doneJob = $job | Wait-Job -Timeout 20
            $doneJob | Should Not Be $null   # 타임아웃 없이 실제로 끝남 (= 실행기가 멈춰섬)
            $job.State | Should Be 'Completed'
            $afterJobCount = @(Get-Content $tickLog | Where-Object { $_ }).Count
            Start-Sleep -Seconds 3   # 혹시 안 죽었으면 이 사이에 tick 이 계속 늘어날 것
            $afterSleepCount = @(Get-Content $tickLog | Where-Object { $_ }).Count
            $afterSleepCount | Should Be $afterJobCount   # 작업 완료 이후로는 더 늘지 않음 = 실제로 종료됨

            Remove-Job $job -Force -ErrorAction SilentlyContinue
        } finally {
            $env:Path = $oldPath
            Remove-Item $askHome -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item $asciiLogDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe '09-launcher-autostart.ps1 — 2차 보안점검 8.2/8.3 수정: ask-stop.cmd(고정 경로) + 데스크톱 재개 파일' {
    $askHome = New-ScratchAskHome
    & powershell -NoProfile -File (Join-Path $stepsDir '09-launcher-autostart.ps1') -AskHome $askHome 2>&1 | Out-Null
    $launcherDir = Join-Path $askHome 'AppData\Local\AgentStarterKit'
    $askStopCmdPath = Join-Path $launcherDir 'ask-stop.cmd'
    $stopFlagPath = Join-Path $launcherDir 'STOP'
    $desktopResumeShortcut = Join-Path $askHome 'Desktop\에이전트 다시 켜기.cmd'

    It 'ask-stop.cmd 가 실행기 폴더(작업 폴더 밖)에 생성됨' {
        $askStopCmdPath | Should Exist
    }
    It 'ask-stop.cmd 를 실행하면 STOP 파일이 생기고 STOP_OK 를 찍고 종료코드 0' {
        Remove-Item $stopFlagPath -Force -ErrorAction SilentlyContinue
        $out = & $askStopCmdPath '테스트 정지'
        $exitCode = $LASTEXITCODE
        $exitCode | Should Be 0
        ($out -join "`n") | Should Match 'STOP_OK'
        $stopFlagPath | Should Exist
        (Get-Content $stopFlagPath -Raw) | Should Match 'STOP'
    }
    It '데스크톱 "에이전트 다시 켜기.cmd" 가 생성되고, STOP 삭제 + 실행기 시작을 담고 있음(사람만 누르는 재개)' {
        $desktopResumeShortcut | Should Exist
        $content = Get-Content $desktopResumeShortcut -Raw
        $content | Should Match ([regex]::Escape($stopFlagPath))
        $content | Should Match 'del '
        $content | Should Match ([regex]::Escape((Join-Path $launcherDir 'start-agent.cmd')))
    }

    Remove-Item $askHome -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'install.ps1 -StepsOnly — GUI 가 페이지별로 일부 단계만 돌릴 때 쓰는 필터' {
    $installScript = Join-Path $stepsDir '..\install.ps1'
    It '지정한 단계만 실행하고 나머지는 건드리지 않음' {
        $askHome = New-ScratchAskHome
        $out = & powershell -NoProfile -File $installScript -AskHome $askHome -DryRun -StepsOnly '01-git,04-bun' 2>&1
        $text = $out -join "`n"
        $LASTEXITCODE | Should Be 0
        $text | Should Match '01-git'
        $text | Should Match '04-bun'
        $text | Should Not Match '02-vscode'
        $text | Should Not Match '03-claude-code'
    }
}

Describe '.ps1 파일 인코딩 — 한글이 든 설치기 스크립트는 전부 UTF-8 BOM (7-6 수정)' {
    $repoRoot = Join-Path $PSScriptRoot '..'
    $targets = @(
        (Join-Path $repoRoot 'installer\install.ps1')
        (Join-Path $repoRoot 'installer\gui\gui.ps1')
        (Join-Path $repoRoot 'installer\gui\build-exe.ps1')
    ) + (Get-ChildItem (Join-Path $repoRoot 'installer\steps') -Filter '*.ps1' | ForEach-Object { $_.FullName })

    foreach ($file in $targets) {
        $name = Split-Path $file -Leaf
        It "$name — 한글이 있으면 BOM 있는 UTF-8" {
            $bytes = [IO.File]::ReadAllBytes($file)
            $text = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8)
            $hasKorean = [bool]($text -match '[가-힣]')
            if ($hasKorean) {
                $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
                $hasBom | Should Be $true
            } else {
                $true | Should Be $true
            }
        }
    }
}

Describe '정리' {
    It 'scratch 홈 디렉터리 삭제' {
        if (Test-Path $scratchRoot) { Remove-Item -Path $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }
        $true | Should Be $true
    }
}
