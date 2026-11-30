<#
  순수 함수 단위 테스트 — 네트워크/파일 I/O 없음(일부는 임시 파일만 씀). installer/steps/_common.ps1
  의 함수들을 직접 호출해서 입력→출력만 확인한다.
#>
. (Join-Path $PSScriptRoot '..\installer\steps\_common.ps1')

Describe 'Get-AskHome — ASK_TEST_MODE=1 일 때만 ASK_HOME 을 읽음 (1-6 수정)' {
    It 'ASK_TEST_MODE=1 + ASK_HOME 이 있으면 그걸 씀' {
        $oldHome = $env:ASK_HOME; $oldMode = $env:ASK_TEST_MODE
        $env:ASK_TEST_MODE = '1'
        $env:ASK_HOME = 'C:\fake\ask\home'
        try {
            Get-AskHome | Should Be 'C:\fake\ask\home'
        } finally {
            $env:ASK_HOME = $oldHome; $env:ASK_TEST_MODE = $oldMode
        }
    }
    It 'ASK_TEST_MODE 이 없으면(배포본 기본) ASK_HOME 이 있어도 무시하고 진짜 USERPROFILE 을 씀' {
        $oldHome = $env:ASK_HOME; $oldMode = $env:ASK_TEST_MODE
        $env:ASK_TEST_MODE = ''
        $env:ASK_HOME = 'C:\fake\ask\home'
        try {
            Get-AskHome | Should Be $env:USERPROFILE
        } finally {
            $env:ASK_HOME = $oldHome; $env:ASK_TEST_MODE = $oldMode
        }
    }
    It 'ASK_HOME 이 없으면 USERPROFILE 을 씀' {
        $oldHome = $env:ASK_HOME; $oldMode = $env:ASK_TEST_MODE
        $env:ASK_TEST_MODE = '1'
        $env:ASK_HOME = ''
        try {
            Get-AskHome | Should Be $env:USERPROFILE
        } finally {
            $env:ASK_HOME = $oldHome; $env:ASK_TEST_MODE = $oldMode
        }
    }
}

Describe 'Get-AskDesktop / Get-AskStartupFolder / Get-AskLocalAppData — 가짜 AskHome 이면 진짜 폴더를 절대 안 건드림' {
    It '가짜 AskHome(진짜 USERPROFILE 과 다름) 이면 그 아래 가짜 하위폴더를 돌려줌' {
        $fake = 'C:\fake\ask\home'
        Get-AskDesktop -AskHome $fake | Should Be (Join-Path $fake 'Desktop')
        Get-AskStartupFolder -AskHome $fake | Should Be (Join-Path $fake 'Startup')
        Get-AskLocalAppData -AskHome $fake | Should Be (Join-Path $fake 'AppData\Local')
    }
    It 'AskHome 이 진짜 USERPROFILE 이면 실제 특수폴더 API 값을 돌려줌(OneDrive 리다이렉션까지 반영)' {
        Get-AskDesktop -AskHome $env:USERPROFILE | Should Be ([Environment]::GetFolderPath('Desktop'))
        Get-AskStartupFolder -AskHome $env:USERPROFILE | Should Be ([Environment]::GetFolderPath('Startup'))
        Get-AskLocalAppData -AskHome $env:USERPROFILE | Should Be $env:LOCALAPPDATA
    }
}

Describe 'Protect-Secret — 토큰이 로그에 원문으로 안 남게' {
    It '토큰 전체를 그대로 반환하지 않음' {
        $masked = Protect-Secret -Secret '123456789:AAHfiqksKZ8SuperSecretRestOfToken'
        $masked | Should Not Be '123456789:AAHfiqksKZ8SuperSecretRestOfToken'
        $masked | Should Not Match 'SuperSecretRestOfToken'
    }
    It '앞 6글자는 보여줌(봇 구분용)' {
        (Protect-Secret -Secret '123456789:AAHfiq...') | Should Match '^123456'
    }
}

Describe 'New-EnvFileContent — 텔레그램 플러그인과 같은 형식(따옴표 없음, KEY=VALUE)' {
    It '새 파일이면 TELEGRAM_BOT_TOKEN=<토큰> 한 줄' {
        $content = New-EnvFileContent -Token '123:ABC'
        $content | Should Be "TELEGRAM_BOT_TOKEN=123:ABC`n"
    }
    It '기존 내용이 있으면 TELEGRAM_BOT_TOKEN 줄만 바꾸고 나머지는 보존' {
        $existing = "SOME_OTHER_KEY=keepme`nTELEGRAM_BOT_TOKEN=oldtoken`n"
        $content = New-EnvFileContent -Token 'newtoken' -ExistingContent $existing
        $content | Should Match 'SOME_OTHER_KEY=keepme'
        $content | Should Match 'TELEGRAM_BOT_TOKEN=newtoken'
        $content | Should Not Match 'oldtoken'
    }
}

Describe 'New-AccessJsonObject — ACCESS.md 스키마와 일치' {
    It 'dmPolicy=allowlist, allowFrom=[id] (문자열)' {
        $obj = New-AccessJsonObject -UserId '412587349'
        $obj.dmPolicy | Should Be 'allowlist'
        $obj.allowFrom.Count | Should Be 1
        $obj.allowFrom[0] | Should Be '412587349'
        $obj.allowFrom[0].GetType().Name | Should Be 'String'
    }
}

Describe 'Merge-AccessJsonAllowFrom — 기존 access.json 의 다른 필드는 보존 (1-7 수정)' {
    It '파일이 없으면 dmPolicy/allowFrom 만 있는 새 객체' {
        $path = Join-Path $env:TEMP "agentkit-access-test-$([guid]::NewGuid().ToString('N')).json"
        try {
            $merged = Merge-AccessJsonAllowFrom -Path $path -UserId '111'
            $merged.dmPolicy | Should Be 'allowlist'
            $merged.allowFrom | Should Be '111'
        } finally { Remove-Item $path -ErrorAction SilentlyContinue }
    }
    It '기존 파일에 다른 필드(예: groupPolicy)가 있으면 그대로 보존하고 dmPolicy/allowFrom 만 바꿈' {
        $path = Join-Path $env:TEMP "agentkit-access-test-$([guid]::NewGuid().ToString('N')).json"
        try {
            Set-Utf8NoBomFile -Path $path -Content (@{ dmPolicy = 'allowlist'; allowFrom = @('999'); groupPolicy = 'deny' } | ConvertTo-Json)
            $merged = Merge-AccessJsonAllowFrom -Path $path -UserId '222'
            $merged.allowFrom | Should Be '222'
            $merged.groupPolicy | Should Be 'deny'
        } finally { Remove-Item $path -ErrorAction SilentlyContinue }
    }
}

Describe 'New-PairingCode — 6자리 숫자' {
    It '정규식 ^\d{6}$ 를 만족' {
        1..5 | ForEach-Object {
            New-PairingCode | Should Match '^\d{6}$'
        }
    }
}

Describe 'Select-PairingSender — getUpdates 파싱 (1-1 수정: 코드/시각/개인대화/봇아님 전부 맞아야 함)' {
    $code = '654321'
    $startedAt = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

    function New-FakeUpdatesResponse {
        param([hashtable[]]$Messages)
        $i = 0
        $updates = @($Messages | ForEach-Object {
            $i++
            @{ update_id = $i; message = $_ }
        })
        return (@{ ok = $true; result = $updates } | ConvertTo-Json -Depth 8 | ConvertFrom-Json)
    }

    It '개인 대화 + 코드 포함 + 최근 메시지면 발신자를 고름' {
        $resp = New-FakeUpdatesResponse -Messages @(
            @{ chat = @{ id = 555; type = 'private' }; from = @{ id = 555; is_bot = $false; username = 'owner' }; date = $startedAt + 10; text = "$code" }
        )
        $sender = Select-PairingSender -UpdatesResponse $resp -Code $code -StartedAtUnix $startedAt
        $sender.id | Should Be 555
    }
    It '먼저 말을 건 사람이라도 코드가 없으면 무시(치명 버그 1-1 재발 방지)' {
        $resp = New-FakeUpdatesResponse -Messages @(
            @{ chat = @{ id = 777; type = 'private' }; from = @{ id = 777; is_bot = $false }; date = $startedAt + 10; text = '/start' }
        )
        Select-PairingSender -UpdatesResponse $resp -Code $code -StartedAtUnix $startedAt | Should Be $null
    }
    It '그룹 채팅이면 무시' {
        $resp = New-FakeUpdatesResponse -Messages @(
            @{ chat = @{ id = -100123; type = 'supergroup' }; from = @{ id = 111; is_bot = $false }; date = $startedAt + 10; text = "$code" }
        )
        Select-PairingSender -UpdatesResponse $resp -Code $code -StartedAtUnix $startedAt | Should Be $null
    }
    It '봇 계정이면 무시' {
        $resp = New-FakeUpdatesResponse -Messages @(
            @{ chat = @{ id = 888; type = 'private' }; from = @{ id = 888; is_bot = $true }; date = $startedAt + 10; text = "$code" }
        )
        Select-PairingSender -UpdatesResponse $resp -Code $code -StartedAtUnix $startedAt | Should Be $null
    }
    It '폴링 시작 전(지난) 메시지면 무시 — 밀린 업데이트 재사용 방지' {
        $resp = New-FakeUpdatesResponse -Messages @(
            @{ chat = @{ id = 999; type = 'private' }; from = @{ id = 999; is_bot = $false }; date = $startedAt - 3600; text = "$code" }
        )
        Select-PairingSender -UpdatesResponse $resp -Code $code -StartedAtUnix $startedAt | Should Be $null
    }
    It 'chat.id 와 from.id 가 다르면(= 나와의 1:1 이 아님) 무시' {
        $resp = New-FakeUpdatesResponse -Messages @(
            @{ chat = @{ id = 1; type = 'private' }; from = @{ id = 2; is_bot = $false }; date = $startedAt + 10; text = "$code" }
        )
        Select-PairingSender -UpdatesResponse $resp -Code $code -StartedAtUnix $startedAt | Should Be $null
    }
    It '여러 메시지 중 조건을 만족하는 것만 고름' {
        $resp = New-FakeUpdatesResponse -Messages @(
            @{ chat = @{ id = 1; type = 'group' }; from = @{ id = 1; is_bot = $false }; date = $startedAt + 10; text = "$code" }
            @{ chat = @{ id = 2; type = 'private' }; from = @{ id = 2; is_bot = $false }; date = $startedAt + 10; text = '아무말' }
            @{ chat = @{ id = 3; type = 'private' }; from = @{ id = 3; is_bot = $false }; date = $startedAt + 10; text = "코드는 $code 입니다" }
        )
        $sender = Select-PairingSender -UpdatesResponse $resp -Code $code -StartedAtUnix $startedAt
        $sender.id | Should Be 3
    }
}

Describe 'Test-ApiBaseAllowed — -ApiBase 는 로컬 가짜 서버만 (1-6 수정)' {
    It '비워두면 허용(실제 텔레그램 API 를 쓴다는 뜻)' {
        Test-ApiBaseAllowed -Override '' | Should Be $true
    }
    It '127.0.0.1/localhost 는 허용' {
        Test-ApiBaseAllowed -Override 'http://127.0.0.1:18765' | Should Be $true
        Test-ApiBaseAllowed -Override 'http://localhost:18765/' | Should Be $true
    }
    It '그 외 호스트는 거부(토큰을 임의 서버로 보내는 통로가 되면 안 됨)' {
        Test-ApiBaseAllowed -Override 'http://evil.example.com' | Should Be $false
        Test-ApiBaseAllowed -Override 'https://api.telegram.org' | Should Be $false
    }
}

Describe 'Set-Utf8NoBomFile — 텔레그램 서버(Bun/Node)가 읽는 파일은 BOM 없이' {
    It 'BOM 바이트(EF BB BF)가 없어야 함 — 있으면 .env 첫 줄 정규식/JSON.parse 가 깨짐' {
        $path = Join-Path $env:TEMP "agentkit-bom-test-$([Guid]::NewGuid().ToString('N')).txt"
        try {
            Set-Utf8NoBomFile -Path $path -Content "TELEGRAM_BOT_TOKEN=123:ABC`n"
            $bytes = [IO.File]::ReadAllBytes($path)
            ($bytes[0], $bytes[1], $bytes[2]) -join ',' | Should Not Be '239,187,191'
            [Text.Encoding]::UTF8.GetString($bytes) | Should Be "TELEGRAM_BOT_TOKEN=123:ABC`n"
        } finally {
            Remove-Item $path -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Get-TelegramApiBase' {
    It '오버라이드 없으면 진짜 텔레그램 API' {
        Get-TelegramApiBase -Override '' | Should Be 'https://api.telegram.org'
    }
    It '오버라이드 있으면 그걸 씀(테스트에서 가짜 서버로)' {
        Get-TelegramApiBase -Override 'http://127.0.0.1:18765/' | Should Be 'http://127.0.0.1:18765'
    }
}

Describe 'Get-AskExitCodeFromLines — GUI 가 Job 출력에서 종료코드 마커를 읽는 판정 로직 (7-1 수정)' {
    It '##ASK_EXIT=0 이 있으면 0' {
        Get-AskExitCodeFromLines -Lines @('일반 로그', '##ASK_EXIT=0') | Should Be 0
    }
    It '##ASK_EXIT=1 이 있으면 1' {
        Get-AskExitCodeFromLines -Lines @('일반 로그', '##ASK_EXIT=1') | Should Be 1
    }
    It '마커가 없으면 $null(= 아직 모름, 성공으로 간주하면 안 됨)' {
        Get-AskExitCodeFromLines -Lines @('일반 로그만 있음') | Should Be $null
    }
    It '마커가 여러 번 있으면 마지막 값' {
        Get-AskExitCodeFromLines -Lines @('##ASK_EXIT=1', '더 진행', '##ASK_EXIT=0') | Should Be 0
    }
}

Describe 'Get-HttpStatusCode — 예외에서 상태 코드만 뽑기 (1-5 수정, 토큰 든 URL 노출 방지)' {
    It 'Response 가 없는 일반 예외면 $null' {
        $ex = New-Object System.Exception('그냥 에러')
        Get-HttpStatusCode -Exception $ex | Should Be $null
    }
}

Describe 'Add-PathEntryString — 사용자 PATH 에 claude 위치 추가 (애저 실기 시험 11-30)' {
    It '없으면 끝에 붙인다' {
        Add-PathEntryString -Current 'C:\a;C:\b' -Entry 'C:\Users\me\.local\bin' | Should Be 'C:\a;C:\b;C:\Users\me\.local\bin'
    }
    It '이미 있으면(대소문자·끝 역슬래시 달라도) $null — 중복 추가 안 함' {
        Add-PathEntryString -Current 'C:\a;c:\users\me\.local\bin\' -Entry 'C:\Users\me\.local\bin' | Should BeNullOrEmpty
    }
    It 'PATH 가 비어 있으면 항목 하나만' {
        Add-PathEntryString -Current '' -Entry 'C:\x' | Should Be 'C:\x'
    }
    It '끝에 세미콜론이 있어도 두 번 붙이지 않음' {
        Add-PathEntryString -Current 'C:\a;' -Entry 'C:\x' | Should Be 'C:\a;C:\x'
    }
    It '%USERPROFILE% 같은 원문은 그대로 둔다' {
        Add-PathEntryString -Current '%USERPROFILE%\bin' -Entry 'C:\x' | Should Be '%USERPROFILE%\bin;C:\x'
    }
}

Describe 'Set-ClaudeFirstRunObject — 첫 실행 관문 미리 끝내기 (애저 실기 시험 11-30)' {
    It '빈 설정에서 온보딩 완료·테마·작업 폴더 신뢰를 채운다(키는 슬래시 경로)' {
        $c = Set-ClaudeFirstRunObject -Config $null -Workspace 'C:\Users\me\내-에이전트'
        $c.hasCompletedOnboarding | Should Be $true
        $c.theme | Should Be 'dark'
        $c.projects.'C:/Users/me/내-에이전트'.hasTrustDialogAccepted | Should Be $true
    }
    It '기존 값(테마·다른 프로젝트·로그인 정보 등)은 건드리지 않는다' {
        $orig = '{"theme":"light","oauthAccount":{"x":1},"projects":{"C:/other":{"hasTrustDialogAccepted":false,"allowedTools":[]}}}' | ConvertFrom-Json
        $c = Set-ClaudeFirstRunObject -Config $orig -Workspace 'C:\Users\me\ws\'
        $c.theme | Should Be 'light'
        $c.oauthAccount.x | Should Be 1
        $c.projects.'C:/other'.hasTrustDialogAccepted | Should Be $false
        $c.projects.'C:/Users/me/ws'.hasTrustDialogAccepted | Should Be $true
    }
    It '두 번 돌려도 같은 결과(이미 신뢰된 프로젝트의 다른 필드 유지)' {
        $orig = '{"projects":{"C:/Users/me/ws":{"hasTrustDialogAccepted":false,"history":["a"]}}}' | ConvertFrom-Json
        $c = Set-ClaudeFirstRunObject -Config (Set-ClaudeFirstRunObject -Config $orig -Workspace 'C:\Users\me\ws') -Workspace 'C:\Users\me\ws'
        $c.projects.'C:/Users/me/ws'.hasTrustDialogAccepted | Should Be $true
        @($c.projects.'C:/Users/me/ws'.history)[0] | Should Be 'a'
    }
}

Describe 'Set-ClaudeFirstRunDone — 파일 왕복 + 원본 백업' {
    It '기존 파일을 백업하고, 다시 읽었을 때 값이 살아 있다' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) "ask-frd-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $dir | Out-Null
        try {
            $cfg = Join-Path $dir '.claude.json'
            Set-Utf8NoBomFile -Path $cfg -Content '{"numStartups":3,"projects":{}}'
            Set-ClaudeFirstRunDone -ConfigPath $cfg -Workspace 'C:\Users\me\내-에이전트'
            Test-Path "$cfg.ask-backup" | Should Be $true
            $back = [IO.File]::ReadAllText($cfg) | ConvertFrom-Json
            $back.numStartups | Should Be 3
            $back.hasCompletedOnboarding | Should Be $true
            $back.projects.'C:/Users/me/내-에이전트'.hasTrustDialogAccepted | Should Be $true
            [IO.File]::ReadAllBytes($cfg)[0] | Should Not Be 0xEF
        } finally { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
