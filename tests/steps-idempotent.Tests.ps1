<#
  이미 설치된 것(git/vscode/claude/bun/로그인/플러그인)을 다시 설치 시도하지 않고
  건너뜨는지 확인. 이 테스트 PC 에는 이미 다 깔려있으니 "이미 설치됨" 분기가
  자연스럽게 테스트된다 — winget/실제 네트워크 설치는 어차피 호출 안 됨.

  08/09 은 ASK_HOME(가짜 홈)에만 파일을 쓰므로 실제로 비-DryRun 으로도 실행해서
  검증한다. 09 의 작업 스케줄러 등록은 이 PC에서 절대 실행하면 안 되므로 -DryRun 만.
#>

$stepsDir = Join-Path $PSScriptRoot '..\installer\steps'
$scratchRoot = Join-Path $env:TEMP 'agentkit-v2-pester'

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
    It '07-telegram-plugin.ps1 -DryRun: 이미 설치+활성화됨 — 건너뜀' {
        $out = & powershell -NoProfile -File (Join-Path $stepsDir '07-telegram-plugin.ps1') -DryRun 2>&1
        $LASTEXITCODE | Should Be 0
        ($out -join "`n") | Should Match '건너뜀'
    }
}

Describe '08-workspace.ps1 — 작업 폴더 생성 + 재실행해도 덮어쓰지 않음' {
    $askHome = New-ScratchAskHome

    It '처음 실행하면 CLAUDE.md / MEMORY.md 생성' {
        & powershell -NoProfile -File (Join-Path $stepsDir '08-workspace.ps1') -AskHome $askHome 2>&1 | Out-Null
        $LASTEXITCODE | Should Be 0
        (Join-Path $askHome 'Desktop\내-에이전트\CLAUDE.md') | Should Exist
        (Join-Path $askHome 'Desktop\내-에이전트\MEMORY.md') | Should Exist
    }

    It '사용자가 CLAUDE.md 를 고친 뒤 재실행해도 덮어쓰지 않음(건너뜀)' {
        $claudeMd = Join-Path $askHome 'Desktop\내-에이전트\CLAUDE.md'
        Set-Content -Path $claudeMd -Value '내가 직접 수정한 내용' -Encoding utf8
        $out = & powershell -NoProfile -File (Join-Path $stepsDir '08-workspace.ps1') -AskHome $askHome 2>&1
        $LASTEXITCODE | Should Be 0
        ($out -join "`n") | Should Match '건너뜀'
        (Get-Content $claudeMd -Raw) | Should Match '내가 직접 수정한 내용'
    }

    It '-DryRun 이면 폴더를 만들지 않음' {
        $freshHome = New-ScratchAskHome
        & powershell -NoProfile -File (Join-Path $stepsDir '08-workspace.ps1') -AskHome $freshHome -DryRun 2>&1 | Out-Null
        (Join-Path $freshHome 'Desktop\내-에이전트') | Should Not Exist
    }
}

Describe '09-launcher-autostart.ps1 — DryRun 이면 아무 것도 안 만듦(작업 스케줄러 포함)' {
    It '-DryRun: 실행기/바로가기/작업 스케줄러 전부 미생성' {
        $askHome = New-ScratchAskHome
        $out = & powershell -NoProfile -File (Join-Path $stepsDir '09-launcher-autostart.ps1') -AskHome $askHome -DryRun 2>&1
        $LASTEXITCODE | Should Be 0
        (Join-Path $askHome 'Desktop\내-에이전트\start-agent.cmd') | Should Not Exist
        (Join-Path $askHome 'Desktop\내 에이전트 시작.lnk') | Should Not Exist
        ($out -join "`n") | Should Match '작업 스케줄러'
    }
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

Describe '정리' {
    It 'scratch 홈 디렉터리 삭제' {
        if (Test-Path $scratchRoot) { Remove-Item -Path $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }
        $true | Should Be $true
    }
}
