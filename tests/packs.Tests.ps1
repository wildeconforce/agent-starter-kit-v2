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
# ConvertFrom-PacksJsonText 등 순수 함수를 이 테스트 파일 스코프에서도 바로 쓰기 위해(10-packs.ps1
# 은 항상 별도 powershell 프로세스로 실행하지만, 결과 파일을 검증하는 코드는 이 스코프에서 돈다).
. (Join-Path $stepsDir '_common.ps1')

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
            requires_keys = @(@{ env = 'COUPANG_ACCESS_KEY'; label = '테스트 키'; how_to_get = 'https://example.com'; optional = $false })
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

# 상태를 기억하는 가짜 claude.cmd(PowerShell 로 위임) — "plugin install/uninstall 이 실제로
# 설치 목록을 바꾼다"를 흉내낸다. 10-packs.ps1 이 끝에서 다시 `plugin list --json` 을 불러
# ask-basic 이 실제로 있는지 확인하므로(2차 보안점검 6.2 수정), 그 확인이 "같은 프로세스
# 안에서 방금 한 install 을 반영"하려면 list 응답이 고정 문자열이 아니라 상태를 따라가야 한다.
# $EnvDumpPath 를 주면 매 호출마다 ASK_PACK_KEY__* 로 시작하는 환경변수 이름을 전부
# 적어서(값은 적지 않음) "자식 프로세스가 그 변수들을 물려받았는지"(4.2 수정)를 검증한다.
function New-StatefulFakeClaudeCmd {
    param([string]$Path, [string]$ArgsLogPath, [string]$StateJsonPath, [string]$FailOn = '', [string]$EnvDumpPath = '')
    if (-not (Test-Path $StateJsonPath)) { Set-Content -Path $StateJsonPath -Value '[]' -Encoding utf8 }
    $handlerPath = "$Path.handler.ps1"
    $handlerLines = @(
        "`$argsLogPath = '$ArgsLogPath'"
        "`$stateJsonPath = '$StateJsonPath'"
        "`$failOn = '$FailOn'"
        "`$envDumpPath = '$EnvDumpPath'"
        '$joined = ($args -join " ")'
        'Add-Content -Path $argsLogPath -Value $joined'
        'if ($envDumpPath) {'
        '    $names = @(Get-ChildItem Env: | Where-Object { $_.Name -like "ASK_PACK_KEY__*" } | ForEach-Object { $_.Name })'
        '    Add-Content -Path $envDumpPath -Value ("[" + ($names -join ",") + "]")'
        '}'
        # 주의(이 헬퍼 작성 중 실측): 콤마 연산자(,X)로 "배열이 스칼라로 풀리는 문제"를 막는
        # 트릭은 오직 "함수의 반환값이 함수 경계를 넘어갈 때"만 의미가 있다 — 여기처럼 함수
        # 없이 바로 변수에 대입할 때 ,[Array](...) 를 쓰면 오히려 그 배열을 한 번 더 감싸버려
        # (元소 1개짜리 "배열의 배열") ConvertTo-Json 결과가 {"value":...,"Count":...} 식으로
        # 깨진다. 그래서 여기서는 함수로 감싸지 않고, 콤마 없이 [Array] 캐스트만 바로 쓴다
        # (스칼라/빈배열/여러개 전부 올바른 배열이 됨 — 직접 실측 확인).
        '$ids = [Array](ConvertFrom-Json -InputObject (Get-Content $stateJsonPath -Raw))'
        'if ($args.Count -ge 2 -and $args[0] -eq "plugin" -and $args[1] -eq "list") {'
        '    $objs = @($ids | ForEach-Object { [pscustomobject]@{ id = $_ } })'
        '    Write-Output ($objs | ConvertTo-Json -Depth 4)'
        '    exit 0'
        '}'
        'if ($args.Count -ge 3 -and $args[0] -eq "plugin" -and $args[1] -eq "install") {'
        '    if ($failOn -and $joined -match [regex]::Escape($failOn)) { exit 1 }'
        '    if ($ids -notcontains $args[2]) { $ids = @($ids) + $args[2] }'
        '    Set-Content -Path $stateJsonPath -Value (@($ids) | ConvertTo-Json -Depth 3)'
        '    exit 0'
        '}'
        'if ($args.Count -ge 3 -and $args[0] -eq "plugin" -and $args[1] -eq "uninstall") {'
        # 주의(실측): $args 는 Where-Object 스크립트블록 "안"에서는 바깥 스크립트의 $args 를
        # 가리키지 않고 그 블록 자신의(비어 있는) $args 로 가려진다(shadow) — 그래서
        # `$_ -ne $args[2]` 는 늘 "$_ -ne $null" 이 되어 아무것도 안 걸러진다(이 테스트
        # 헬퍼를 만들며 직접 겪음). 블록에 들어가기 전에 지역 변수로 먼저 꺼내야 한다.
        '    $targetId = $args[2]'
        '    $ids = @($ids | Where-Object { $_ -ne $targetId })'
        '    Set-Content -Path $stateJsonPath -Value (@($ids) | ConvertTo-Json -Depth 3)'
        '    exit 0'
        '}'
        'exit 0'
    )
    Set-Content -Path $handlerPath -Value ($handlerLines -join "`r`n") -Encoding utf8
    Set-Content -Path $Path -Value (@('@echo off', "powershell -NoProfile -ExecutionPolicy Bypass -File ""$handlerPath"" %*") -join "`r`n") -Encoding ascii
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

Describe '10-packs.ps1 — 실제 설치/제거 흐름(상태를 기억하는 가짜 claude.cmd) + idempotent + 선택 해제시 제거 + ask-basic 설치 확인(6.2 수정)' {
    $askHome = New-ScratchAskHome
    $repo = New-TestPacksRepo
    $fakeBinDir = Join-Path $scratchRoot ("fakebin-$([Guid]::NewGuid().ToString('N'))")
    New-Item -ItemType Directory -Force -Path $fakeBinDir | Out-Null
    $fakeClaudeCmd = Join-Path $fakeBinDir 'claude.cmd'
    $argsLog = Join-Path $scratchRoot "argslog-$([Guid]::NewGuid().ToString('N')).txt"
    New-Item -ItemType File -Path $argsLog -Force | Out-Null
    $stateJson = Join-Path $scratchRoot "state-$([Guid]::NewGuid().ToString('N')).json"
    New-StatefulFakeClaudeCmd -Path $fakeClaudeCmd -ArgsLogPath $argsLog -StateJsonPath $stateJson   # 처음엔 아무것도 설치 안 된 상태

    $oldPath = $env:Path
    try {
        $env:Path = "$fakeBinDir;$oldPath"

        It '1차 실행: 기본 팩 + ask-video 선택 → 둘 다 설치 호출됨(종료코드 0 — ask-basic 실제 설치 확인도 통과)' {
            $out = & powershell -NoProfile -File $scriptPath -AskHome $askHome -PacksSource $repo -PacksSelected 'ask-video' 2>&1
            $text = $out -join "`n"
            $LASTEXITCODE | Should Be 0
            $text | Should Match '##ASK:PACK_OK ask-basic'
            $text | Should Match '##ASK:PACK_OK ask-video'
            (Get-Content $argsLog -Raw) | Should Match 'install ask-basic@wildeconforce-packs'
            (Get-Content $argsLog -Raw) | Should Match 'install ask-video@wildeconforce-packs'
            (Get-Content $stateJson -Raw) | Should Match 'ask-basic@wildeconforce-packs'
        }

        It '2차 실행(같은 선택): idempotent — install 호출이 전혀 안 생김(가짜 claude 상태가 1차 실행에서 그대로 이어짐)' {
            Set-Content -Path $argsLog -Value '' -Encoding ascii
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
            (Get-Content $stateJson -Raw) | Should Not Match 'ask-video'
            (Get-Content $stateJson -Raw) | Should Match 'ask-basic@wildeconforce-packs'
        }
    } finally {
        $env:Path = $oldPath
    }
}

Describe '10-packs.ps1 — ask-basic 이 실제로 설치되지 않으면 "설치 완료"로 끝나지 않음(6.2 수정, 10.1-가)' {
    It '설치 루프는 성공처럼 보여도(가짜가 install 호출마다 조용히 무시) 마지막 list 확인에서 ask-basic 이 없으면 종료코드 1' {
        $askHome = New-ScratchAskHome
        $repo = New-TestPacksRepo
        $fakeBinDir = Join-Path $scratchRoot ("fakebin-ghost-$([Guid]::NewGuid().ToString('N'))")
        New-Item -ItemType Directory -Force -Path $fakeBinDir | Out-Null
        $fakeClaudeCmd = Join-Path $fakeBinDir 'claude.cmd'
        $argsLog = Join-Path $scratchRoot "argslog-ghost-$([Guid]::NewGuid().ToString('N')).txt"
        New-Item -ItemType File -Path $argsLog -Force | Out-Null
        # list 호출은 늘 빈 배열(= 실제로는 아무것도 안 깔림), install/uninstall 은 종료코드 0
        # (= claude 쪽이 "성공"이라 말해도 실제로는 반영이 안 된 상황을 흉내냄).
        $listJson = Join-Path $scratchRoot "list-ghost-$([Guid]::NewGuid().ToString('N')).json"
        Set-Content -Path $listJson -Value '[]' -Encoding ascii
        New-FakeClaudeCmd -Path $fakeClaudeCmd -ArgsLogPath $argsLog -ListJsonPath $listJson

        $oldPath = $env:Path
        try {
            $env:Path = "$fakeBinDir;$oldPath"
            $out = & powershell -NoProfile -File $scriptPath -AskHome $askHome -PacksSource $repo -PacksSelected 'ask-video' 2>&1
            $text = $out -join "`n"
            $LASTEXITCODE | Should Be 1
            $text | Should Match 'ask-basic'
        } finally { $env:Path = $oldPath }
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
    $stateJson = Join-Path $scratchRoot "state-key-$([Guid]::NewGuid().ToString('N')).json"
    $envDumpLog = Join-Path $scratchRoot "envdump-key-$([Guid]::NewGuid().ToString('N')).txt"
    New-Item -ItemType File -Path $envDumpLog -Force | Out-Null
    New-StatefulFakeClaudeCmd -Path $fakeClaudeCmd -ArgsLogPath $argsLog -StateJsonPath $stateJson -EnvDumpPath $envDumpLog
    $keyTestLog = Join-Path $scratchRoot "keylog-$([Guid]::NewGuid().ToString('N')).txt"
    $SECRET = 'SUPER-SECRET-VALUE-999'

    $oldPath = $env:Path
    try {
        $env:Path = "$fakeBinDir;$oldPath"
        $job = Start-Job -ScriptBlock {
            param($script, $askHome, $repo, $secret, $keyLog)
            $env:ASK_TEST_MODE = '1'
            $env:ASK_PACK_KEY__COUPANG_ACCESS_KEY = $secret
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
            (Get-Content $keyTestLog -Raw) | Should Match 'COUPANG_ACCESS_KEY'
            (Get-Content $keyTestLog -Raw) | Should Not Match ([regex]::Escape($SECRET))
        }
        It '4.2 수정: claude(자식 프로세스) 호출 전체(마켓플레이스 add/update·install·list 전부)에서 ASK_PACK_KEY__* 환경변수를 단 한 번도 물려받지 않음' {
            $envDumpLog | Should Exist
            $dumpLines = @(Get-Content $envDumpLog | Where-Object { $_ })
            $dumpLines.Count | Should BeGreaterThan 0
            foreach ($line in $dumpLines) { $line | Should Be '[]' }
        }
    } finally {
        $env:Path = $oldPath
    }
}

Describe '10-packs.ps1 — 실제 packs.json 모양(id ≠ plugin) 전체 흐름 (10.1-다 수정)' {
    It 'packs-fallback.json 과 같은 모양(id=video, plugin=ask-video)의 카탈로그로 -PacksSelected ''video'' 를 주면 ask-video@wildeconforce-packs 가 설치됨' {
        $askHome = New-ScratchAskHome
        $repo = Join-Path $scratchRoot ("real-shape-repo-$([Guid]::NewGuid().ToString('N'))")
        New-Item -ItemType Directory -Force -Path $repo | Out-Null
        $realFallback = Join-Path $PSScriptRoot '..\installer\templates\packs-fallback.json'
        Copy-Item $realFallback (Join-Path $repo 'packs.json')

        $fakeBinDir = Join-Path $scratchRoot ("fakebin-realshape-$([Guid]::NewGuid().ToString('N'))")
        New-Item -ItemType Directory -Force -Path $fakeBinDir | Out-Null
        $fakeClaudeCmd = Join-Path $fakeBinDir 'claude.cmd'
        $argsLog = Join-Path $scratchRoot "argslog-realshape-$([Guid]::NewGuid().ToString('N')).txt"
        New-Item -ItemType File -Path $argsLog -Force | Out-Null
        $stateJson = Join-Path $scratchRoot "state-realshape-$([Guid]::NewGuid().ToString('N')).json"
        New-StatefulFakeClaudeCmd -Path $fakeClaudeCmd -ArgsLogPath $argsLog -StateJsonPath $stateJson

        $oldPath = $env:Path
        try {
            $env:Path = "$fakeBinDir;$oldPath"
            & powershell -NoProfile -File $scriptPath -AskHome $askHome -PacksSource $repo -PacksSelected 'video' 2>&1 | Out-Null
            $LASTEXITCODE | Should Be 0
            (Get-Content $argsLog -Raw) | Should Match 'install ask-video@wildeconforce-packs'
            (Get-Content $argsLog -Raw) | Should Match 'install ask-basic@wildeconforce-packs'
            (Get-Content $argsLog -Raw) | Should Not Match 'install video@wildeconforce-packs'
            # 로컬 경로 소스는 #stable 이 안 붙어야 함(ref 고정이 드라이브 경로엔 의미 없음).
            (Get-Content $argsLog -Raw) | Should Not Match '#stable'

            # 팩 저장소 CONTRACT.md §3.1/§6 수정: 검증된 카탈로그 사본과 업데이트 알림 기준값이
            # 작업 폴더 .ask\ 에 생겨야 pack-manager 스킬이 읽을 수 있다.
            $askCatalogPath = Join-Path $askHome '내-에이전트\.ask\packs.json'
            $lastSeenPath = Join-Path $askHome '내-에이전트\.ask\lastseen.json'
            $askCatalogPath | Should Exist
            $lastSeenPath | Should Exist
            $copiedCatalog = ConvertFrom-PacksJsonText -Json (Get-Content $askCatalogPath -Raw)
            ($copiedCatalog | Where-Object { $_.id -eq 'video' }).plugin | Should Be 'ask-video'
        } finally { $env:Path = $oldPath }
    }
}

Describe '10-packs.ps1 — 실 CLI 실측 버그 재현: marketplace add 가 매번 autoUpdate 를 지워도 사용자 선택이 살아남음' {
    # 실제 claude 2.1.332 로 격리 설정에서 직접 확인한 동작: `claude plugin marketplace add`
    # 를 이미 등록된 마켓플레이스에 다시 불러도 그 항목을 source 만 남기고 다시 쓴다(= 우리가
    # 전에 추가한 autoUpdate 필드가 사라짐). 이 가짜 claude.cmd 는 "marketplace add" 호출마다
    # settings.json 의 그 항목을 source 만 남기고 초기화해서 그 실제 동작을 흉내낸다.
    It '1차: -PacksAutoUpdate 로 켬 → true. 2차: 스위치 없이 재실행해도 add 가 지운 뒤 true 로 복원됨(5.1 핵심)' {
        $askHome = New-ScratchAskHome
        $repo = New-TestPacksRepo
        $fakeBinDir = Join-Path $scratchRoot ("fakebin-mpwipe-$([Guid]::NewGuid().ToString('N'))")
        New-Item -ItemType Directory -Force -Path $fakeBinDir | Out-Null
        $fakeClaudeCmd = Join-Path $fakeBinDir 'claude.cmd'
        $argsLog = Join-Path $scratchRoot "argslog-mpwipe-$([Guid]::NewGuid().ToString('N')).txt"
        New-Item -ItemType File -Path $argsLog -Force | Out-Null
        $listJson = Join-Path $scratchRoot "list-mpwipe-$([Guid]::NewGuid().ToString('N')).json"
        Set-Content -Path $listJson -Value '[{"id":"ask-basic@wildeconforce-packs"}]' -Encoding ascii
        $settingsPath = Join-Path $askHome '.claude\settings.json'
        New-Item -ItemType Directory -Force -Path (Split-Path $settingsPath -Parent) | Out-Null

        $handlerPath = "$fakeClaudeCmd.handler.ps1"
        $handlerLines = @(
            "`$argsLogPath = '$argsLog'"
            "`$listJsonPath = '$listJson'"
            "`$settingsPath = '$settingsPath'"
            '$joined = ($args -join " ")'
            'Add-Content -Path $argsLogPath -Value $joined'
            'if ($args.Count -ge 2 -and $args[0] -eq "plugin" -and $args[1] -eq "list") {'
            '    Get-Content $listJsonPath -Raw'
            '    exit 0'
            '}'
            'if ($args.Count -ge 2 -and $args[0] -eq "plugin" -and $args[1] -eq "marketplace" -and $args[2] -eq "add") {'
            '    New-Item -ItemType Directory -Force -Path (Split-Path $settingsPath -Parent) | Out-Null'
            '    $settings = if (Test-Path $settingsPath) { [IO.File]::ReadAllText($settingsPath) | ConvertFrom-Json } else { [pscustomobject]@{} }'
            '    if (-not $settings.PSObject.Properties["extraKnownMarketplaces"]) { $settings | Add-Member -NotePropertyName "extraKnownMarketplaces" -NotePropertyValue ([pscustomobject]@{}) }'
            '    $settings.extraKnownMarketplaces | Add-Member -NotePropertyName "wildeconforce-packs" -NotePropertyValue ([pscustomobject]@{ source = [pscustomobject]@{ source = "directory"; path = $args[3] } }) -Force'
            '    [IO.File]::WriteAllText($settingsPath, ($settings | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding $false))'
            '    exit 0'
            '}'
            'exit 0'
        )
        Set-Content -Path $handlerPath -Value ($handlerLines -join "`r`n") -Encoding utf8
        Set-Content -Path $fakeClaudeCmd -Value (@('@echo off', "powershell -NoProfile -ExecutionPolicy Bypass -File ""$handlerPath"" %*") -join "`r`n") -Encoding ascii

        $oldPath = $env:Path
        try {
            $env:Path = "$fakeBinDir;$oldPath"

            & powershell -NoProfile -File $scriptPath -AskHome $askHome -PacksSource $repo -PacksAutoUpdate 'true' 2>&1 | Out-Null
            $afterRun1 = Get-Content $settingsPath -Raw | ConvertFrom-Json
            $afterRun1.extraKnownMarketplaces.'wildeconforce-packs'.autoUpdate | Should Be $true

            # 2차 실행: 명시적 선택 없이(= 화면에서 체크박스를 안 건드림) — add 호출이 그 사이에
            # 항목을 source 만 남기고 초기화했을 것이다. 그래도 최종 결과는 true 로 돌아와야 한다.
            & powershell -NoProfile -File $scriptPath -AskHome $askHome -PacksSource $repo 2>&1 | Out-Null
            $afterRun2 = Get-Content $settingsPath -Raw | ConvertFrom-Json
            $afterRun2.extraKnownMarketplaces.'wildeconforce-packs'.autoUpdate | Should Be $true

            # 3차 실행: 이번엔 명시적으로 끔(체크박스를 직접 끔) — true 였어도 false 로 가야
            # 한다(체크를 끄는 것도 유효한 선택, [switch] 로는 표현 못 했던 부분).
            & powershell -NoProfile -File $scriptPath -AskHome $askHome -PacksSource $repo -PacksAutoUpdate 'false' 2>&1 | Out-Null
            $afterRun3 = Get-Content $settingsPath -Raw | ConvertFrom-Json
            $afterRun3.extraKnownMarketplaces.'wildeconforce-packs'.autoUpdate | Should Be $false
        } finally { $env:Path = $oldPath }
    }
}

Describe '정리' {
    It 'scratch 디렉터리 삭제' {
        if (Test-Path $scratchRoot) { Remove-Item -Path $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }
        $true | Should Be $true
    }
}
