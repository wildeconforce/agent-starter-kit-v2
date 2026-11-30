<#
  10-packs.ps1 통합 테스트. 실제 claude CLI/네트워크/winget/레지스트리는 전혀 안 건드린다:
    - claude 는 PATH 에 넣은 가짜 claude.cmd(인자를 로그 파일에 적고, `plugin list --json`
      일 때만 미리 정해둔 JSON 을 돌려줌) — 07-telegram-plugin 테스트와 같은 패턴.
    - 카탈로그는 -PacksSource 로 이 테스트가 만든 로컬 packs.json 을 가리킴
      (ASK_TEST_MODE=1 이라 허용됨 — Test-PacksSourceAllowed).
    - 키는 ASK_PACK_KEY_TEST_LOG 로 받는 테스트 전용 안전장치(10-packs.ps1 이 ASK_TEST_MODE=1
      이면 진짜 Set-UserEnvVar/레지스트리를 절대 안 부르고 이 파일에 "이름"만 적음)로 검증한다
      — 잭의 실제 사용자 환경변수는 어떤 경우에도 건드리지 않는다.
    - external_tools 가 없는 팩만 써서 winget 호출 경로 자체를 테스트에서 건드리지 않는다.
#>

$stepsDir = Join-Path $PSScriptRoot '..\installer\steps'
$scriptPath = Join-Path $stepsDir '10-packs.ps1'
$scratchRoot = Join-Path $env:TEMP 'agentkit-v2-pester-packs'
$env:ASK_TEST_MODE = '1'

function New-ScratchAskHome {
    $dir = Join-Path $scratchRoot ([Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    return $dir
}

# 테스트용 로컬 "팩 저장소"(packs.json 만 있으면 충분 — -PacksSource 가 바로 이 폴더를 가리킴).
function New-TestPacksRepo {
    $dir = Join-Path $scratchRoot ("repo-$([Guid]::NewGuid().ToString('N'))")
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $catalog = @(
        @{ id = 'ask-basic'; plugin = 'ask-basic'; name = '기본 팩'; desc = '기본'; default = $true; requires_keys = @(); external_tools = @() }
        @{ id = 'ask-video'; plugin = 'ask-video'; name = '영상 팩'; desc = '영상'; default = $false; requires_keys = @(); external_tools = @() }
        @{
            id = 'ask-keytest'; plugin = 'ask-keytest'; name = '키 테스트 팩'; desc = '키'; default = $false
            requires_keys = @(@{ env = 'ASK_TEST_SECRET_KEY'; label = '테스트 키'; how_to_get = 'https://example.com'; optional = $false })
            external_tools = @()
        }
    )
    Set-Content -Path (Join-Path $dir 'packs.json') -Value ($catalog | ConvertTo-Json -Depth 6) -Encoding utf8
    return $dir
}

# 가짜 claude.cmd: 모든 호출의 전체 인자를 로그에 한 줄로 적고, "plugin list" 호출일 때만
# $ListJsonPath 의 내용을 그대로 출력한다. $FailOn 에 적힌 플러그인 이름이 install/uninstall
# 인자에 보이면 종료코드 1 (실패 경로 테스트용).
function New-FakeClaudeCmd {
    param([string]$Path, [string]$ArgsLogPath, [string]$ListJsonPath, [string]$FailOn = '')
    $lines = @(
        '@echo off'
        "echo %* >> ""$ArgsLogPath"""
        "if /I ""%~1""==""plugin"" if /I ""%~2""==""list"" goto dolist"
    )
    if ($FailOn) {
        $lines += "echo %* | findstr /C:""$FailOn"" >nul"
        $lines += 'if not errorlevel 1 exit /b 1'
    }
    $lines += 'exit /b 0'
    $lines += ':dolist'
    $lines += "type ""$ListJsonPath"""
    $lines += 'exit /b 0'
    Set-Content -Path $Path -Value ($lines -join "`r`n") -Encoding ascii
}

Describe '10-packs.ps1 — -PacksSource 는 ASK_TEST_MODE=1 이 아니면 거부' {
    It 'ASK_TEST_MODE 꺼져 있으면 -PacksSource 거부(배포본 안전장치)' {
        $askHome = New-ScratchAskHome
        $old = $env:ASK_TEST_MODE
        $env:ASK_TEST_MODE = ''
        try {
            $out = & powershell -NoProfile -File $scriptPath -AskHome $askHome -PacksSource 'C:\누가\바꾼\경로' -DryRun 2>&1
            $LASTEXITCODE | Should Not Be 0
            ($out -join "`n") | Should Match 'ASK_TEST_MODE'
        } finally { $env:ASK_TEST_MODE = $old }
    }
}

Describe '10-packs.ps1 — DryRun: 설치 계획만 보여주고 claude 를 실제로 부르지 않음' {
    # claude plugin list --json 은 DryRun 이어도 계획 계산에 쓰이므로 호출된다(읽기 전용) —
    # 그래도 잭의 진짜 claude 를 타지 않게 여기도 가짜 claude.cmd 를 PATH 에 둔다.
    $fakeBinDir = Join-Path $scratchRoot ("fakebin-dryrun-$([Guid]::NewGuid().ToString('N'))")
    New-Item -ItemType Directory -Force -Path $fakeBinDir | Out-Null
    $fakeClaudeCmd = Join-Path $fakeBinDir 'claude.cmd'
    $argsLog = Join-Path $scratchRoot "argslog-dryrun-$([Guid]::NewGuid().ToString('N')).txt"
    New-Item -ItemType File -Path $argsLog -Force | Out-Null
    $listJson = Join-Path $scratchRoot "list-dryrun-$([Guid]::NewGuid().ToString('N')).json"
    Set-Content -Path $listJson -Value '[]' -Encoding ascii
    New-FakeClaudeCmd -Path $fakeClaudeCmd -ArgsLogPath $argsLog -ListJsonPath $listJson

    $oldPath = $env:Path
    try {
        $env:Path = "$fakeBinDir;$oldPath"
        $askHome = New-ScratchAskHome
        $repo = New-TestPacksRepo
        $out = & powershell -NoProfile -File $scriptPath -AskHome $askHome -PacksSource $repo -DryRun 2>&1
        $text = $out -join "`n"

        It '기본 팩이 설치 예정으로 나옴' {
            $LASTEXITCODE | Should Be 0
            $text | Should Match 'ask-basic'
            $text | Should Match '실행 예정'
        }
        It 'marketplace add/install 등 실제 변경 명령은 전혀 안 나감(조회 — plugin list 만 호출됨)' {
            (Get-Content $argsLog -Raw) | Should Not Match 'marketplace add'
            (Get-Content $argsLog -Raw) | Should Not Match 'plugin install'
        }
    } finally {
        $env:Path = $oldPath
    }
}

Describe '10-packs.ps1 — 실제 설치/제거 흐름(가짜 claude.cmd) + idempotent + 선택 해제시 제거' {
    $askHome = New-ScratchAskHome
    $repo = New-TestPacksRepo
    $fakeBinDir = Join-Path $scratchRoot ("fakebin-$([Guid]::NewGuid().ToString('N'))")
    New-Item -ItemType Directory -Force -Path $fakeBinDir | Out-Null
    $fakeClaudeCmd = Join-Path $fakeBinDir 'claude.cmd'
    $argsLog = Join-Path $scratchRoot "argslog-$([Guid]::NewGuid().ToString('N')).txt"
    New-Item -ItemType File -Path $argsLog -Force | Out-Null
    $listJson = Join-Path $scratchRoot "list-$([Guid]::NewGuid().ToString('N')).json"
    Set-Content -Path $listJson -Value '[]' -Encoding ascii   # 처음엔 아무것도 설치 안 된 상태
    New-FakeClaudeCmd -Path $fakeClaudeCmd -ArgsLogPath $argsLog -ListJsonPath $listJson

    $oldPath = $env:Path
    try {
        $env:Path = "$fakeBinDir;$oldPath"

        It '1차 실행: 기본 팩 + ask-video 선택 → 둘 다 설치 호출됨' {
            $out = & powershell -NoProfile -File $scriptPath -AskHome $askHome -PacksSource $repo -PacksSelected 'ask-video' 2>&1
            $text = $out -join "`n"
            $LASTEXITCODE | Should Be 0
            $text | Should Match '##ASK:PACK_OK ask-basic'
            $text | Should Match '##ASK:PACK_OK ask-video'
            (Get-Content $argsLog -Raw) | Should Match 'install ask-basic@wildeconforce-packs'
            (Get-Content $argsLog -Raw) | Should Match 'install ask-video@wildeconforce-packs'
        }

        It '다음 실행을 위해 "이미 둘 다 설치됨"으로 가짜 응답을 바꿔둠' {
            $installedJson = '[{"id":"ask-basic@wildeconforce-packs"},{"id":"ask-video@wildeconforce-packs"}]'
            Set-Content -Path $listJson -Value $installedJson -Encoding ascii
            Set-Content -Path $argsLog -Value '' -Encoding ascii   # 로그 비우고 다시 관찰
            $true | Should Be $true
        }

        It '2차 실행(같은 선택): idempotent — install 호출이 전혀 안 생김' {
            & powershell -NoProfile -File $scriptPath -AskHome $askHome -PacksSource $repo -PacksSelected 'ask-video' 2>&1 | Out-Null
            $LASTEXITCODE | Should Be 0
            (Get-Content $argsLog -Raw) | Should Not Match 'plugin install'
        }

        It '3차 실행: ask-video 선택 해제 → 제거(uninstall) 호출됨, 기본 팩은 그대로' {
            Set-Content -Path $argsLog -Value '' -Encoding ascii
            # GUI 는 항상 체크된(기본팩 포함) 목록을 그대로 쉼표로 넘긴다 — ask-basic 체크박스는
            # 항상 켜져 있으므로 실사용에서 이 문자열이 완전히 빈 채로 오는 경우는 없다.
            & powershell -NoProfile -File $scriptPath -AskHome $askHome -PacksSource $repo -PacksSelected 'ask-basic' 2>&1 | Out-Null
            $LASTEXITCODE | Should Be 0
            (Get-Content $argsLog -Raw) | Should Match 'uninstall ask-video@wildeconforce-packs'
            (Get-Content $argsLog -Raw) | Should Not Match 'uninstall ask-basic@wildeconforce-packs'
        }
    } finally {
        $env:Path = $oldPath
    }
}

Describe '10-packs.ps1 — 플러그인 설치 실패시 ##ASK:PACK_FAIL + 전체 종료코드 1' {
    $askHome = New-ScratchAskHome
    $repo = New-TestPacksRepo
    $fakeBinDir = Join-Path $scratchRoot ("fakebin-fail-$([Guid]::NewGuid().ToString('N'))")
    New-Item -ItemType Directory -Force -Path $fakeBinDir | Out-Null
    $fakeClaudeCmd = Join-Path $fakeBinDir 'claude.cmd'
    $argsLog = Join-Path $scratchRoot "argslog-fail-$([Guid]::NewGuid().ToString('N')).txt"
    New-Item -ItemType File -Path $argsLog -Force | Out-Null
    $listJson = Join-Path $scratchRoot "list-fail-$([Guid]::NewGuid().ToString('N')).json"
    Set-Content -Path $listJson -Value '[]' -Encoding ascii
    New-FakeClaudeCmd -Path $fakeClaudeCmd -ArgsLogPath $argsLog -ListJsonPath $listJson -FailOn 'ask-video'

    $oldPath = $env:Path
    try {
        $env:Path = "$fakeBinDir;$oldPath"
        $out = & powershell -NoProfile -File $scriptPath -AskHome $askHome -PacksSource $repo -PacksSelected 'ask-video' 2>&1
        $text = $out -join "`n"

        It 'ask-video 설치 실패 마커가 나옴' {
            $text | Should Match '##ASK:PACK_FAIL ask-video'
        }
        It '기본 팩(ask-basic)은 영향 없이 성공 마커가 나옴' {
            $text | Should Match '##ASK:PACK_OK ask-basic'
        }
        It '하나라도 실패하면 전체 종료코드는 1' {
            $LASTEXITCODE | Should Be 1
        }
    } finally {
        $env:Path = $oldPath
    }
}

Describe '10-packs.ps1 — 키는 명령줄 인자 없이 환경변수로만, 값이 출력/로그에 전혀 안 남음 (ASK_TEST_MODE 안전장치)' {
    $askHome = New-ScratchAskHome
    $repo = New-TestPacksRepo
    $fakeBinDir = Join-Path $scratchRoot ("fakebin-key-$([Guid]::NewGuid().ToString('N'))")
    New-Item -ItemType Directory -Force -Path $fakeBinDir | Out-Null
    $fakeClaudeCmd = Join-Path $fakeBinDir 'claude.cmd'
    $argsLog = Join-Path $scratchRoot "argslog-key-$([Guid]::NewGuid().ToString('N')).txt"
    New-Item -ItemType File -Path $argsLog -Force | Out-Null
    $listJson = Join-Path $scratchRoot "list-key-$([Guid]::NewGuid().ToString('N')).json"
    Set-Content -Path $listJson -Value '[]' -Encoding ascii
    New-FakeClaudeCmd -Path $fakeClaudeCmd -ArgsLogPath $argsLog -ListJsonPath $listJson
    $keyTestLog = Join-Path $scratchRoot "keylog-$([Guid]::NewGuid().ToString('N')).txt"
    $SECRET = 'SUPER-SECRET-VALUE-999'

    $oldPath = $env:Path
    try {
        $env:Path = "$fakeBinDir;$oldPath"
        $job = Start-Job -ScriptBlock {
            param($script, $askHome, $repo, $secret, $keyLog)
            $env:ASK_TEST_MODE = '1'
            $env:ASK_PACK_KEY__ASK_TEST_SECRET_KEY = $secret
            $env:ASK_PACK_KEY_TEST_LOG = $keyLog
            & powershell -NoProfile -File $script -AskHome $askHome -PacksSource $repo -PacksSelected 'ask-keytest' 2>&1 | ForEach-Object { "$_" }
        } -ArgumentList $scriptPath, $askHome, $repo, $SECRET, $keyTestLog
        $job | Wait-Job -Timeout 30 | Out-Null
        $outText = (Receive-Job -Job $job | Out-String)
        Remove-Job $job -Force -ErrorAction SilentlyContinue

        It '값이 표준출력에 전혀 안 나타남' {
            $outText | Should Not Match ([regex]::Escape($SECRET))
        }
        It '값이 claude.cmd 로 넘어간 인자 로그에도 안 나타남(명령줄 인자로 안 넘김)' {
            (Get-Content $argsLog -Raw) | Should Not Match ([regex]::Escape($SECRET))
        }
        It '테스트 안전장치 로그에 키 "이름"은 기록됨(= Save-PackKeys 가 실제로 호출됐다는 뜻, 값은 기록 안 함)' {
            $keyTestLog | Should Exist
            (Get-Content $keyTestLog -Raw) | Should Match 'ASK_TEST_SECRET_KEY'
            (Get-Content $keyTestLog -Raw) | Should Not Match ([regex]::Escape($SECRET))
        }
    } finally {
        $env:Path = $oldPath
    }
}

Describe '정리' {
    It 'scratch 디렉터리 삭제' {
        if (Test-Path $scratchRoot) { Remove-Item -Path $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }
        $true | Should Be $true
    }
}
