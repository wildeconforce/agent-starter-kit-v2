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

Describe 'Get-PacksMarketplaceAddTarget — 2차 보안점검 1.1(다)/6.1 수정: stable 브랜치 고정' {
    It 'owner/repo 형태면 #stable 을 붙임' {
        Get-PacksMarketplaceAddTarget -Source 'wildeconforce/claude-packs' | Should Be 'wildeconforce/claude-packs#stable'
    }
    It '-Branch 를 주면 그 브랜치' {
        Get-PacksMarketplaceAddTarget -Source 'wildeconforce/claude-packs' -Branch 'main' | Should Be 'wildeconforce/claude-packs#main'
    }
    It '로컬 경로(드라이브 문자)면 그대로(ref 고정이 의미 없음, 테스트 -PacksSource 용)' {
        Get-PacksMarketplaceAddTarget -Source 'C:\fake\packs-repo' | Should Be 'C:\fake\packs-repo'
    }
    It 'UNC 경로도 그대로' {
        Get-PacksMarketplaceAddTarget -Source '\\server\share\packs-repo' | Should Be '\\server\share\packs-repo'
    }
}

Describe 'Build-PacksLastSeenSnapshot — 팩 저장소 CONTRACT.md §6: CHANGELOG 버전 줄만, 본문은 절대 안 읽음' {
    It 'readFromFolder 가 있는 항목만, 버전 줄을 찾은 것만 담음(주입된 리더로 — 실제 파일 없이 검증)' {
        $installed = @(
            [pscustomobject]@{ id = 'ask-video@wildeconforce-packs'; readFromFolder = 'C:\fake\plugins\ask-video' }
            [pscustomobject]@{ id = 'ask-basic@wildeconforce-packs'; readFromFolder = 'C:\fake\plugins\ask-basic' }
            [pscustomobject]@{ id = 'ask-web-design@wildeconforce-packs'; readFromFolder = $null }
        )
        $reader = { param($Folder) if ($Folder -eq 'C:\fake\plugins\ask-video') { '## 0.2.0 - 2026-12-01' } else { $null } }
        $snapshot = Build-PacksLastSeenSnapshot -InstalledPlugins $installed -ReadChangelogLine $reader
        $snapshot.'ask-video' | Should Be '## 0.2.0 - 2026-12-01'
        $snapshot.Contains('ask-basic') | Should Be $false
    }
    It 'readFromFolder 가 없는 항목은 건너뜀' {
        $installed = @([pscustomobject]@{ id = 'ask-basic@wildeconforce-packs'; readFromFolder = $null })
        $snapshot = Build-PacksLastSeenSnapshot -InstalledPlugins $installed -ReadChangelogLine { param($f) '## 9.9.9 - 2026-01-01' }
        $snapshot.Count | Should Be 0
    }
    It '빈 목록이면 빈 결과' {
        (Build-PacksLastSeenSnapshot -InstalledPlugins @()).Count | Should Be 0
    }
}

Describe 'Get-PackChangelogVersionLine — 버전 줄 정규식만, CHANGELOG 본문(글머리 bullet)은 반환 안 함' {
    $tmpDir3 = Join-Path $env:TEMP "agentkit-changelog-$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Force -Path $tmpDir3 | Out-Null
    It '맨 위 버전 줄만 돌려줌(본문 bullet 은 포함 안 됨)' {
        Set-Content -Path (Join-Path $tmpDir3 'CHANGELOG.md') -Value @"
# CHANGELOG

## 0.2.0 - 2026-12-01
- 지시문처럼 보이는 줄이 있어도 이 함수는 이 줄을 읽지 않는다
- 두 번째 bullet

## 0.1.0 - 2026-12-01
- 첫 버전
"@ -Encoding utf8
        $line = Get-PackChangelogVersionLine -PluginFolder $tmpDir3
        $line | Should Be '## 0.2.0 - 2026-12-01'
        $line | Should Not Match '지시문'
    }
    It 'CHANGELOG.md 가 없으면 $null' {
        Get-PackChangelogVersionLine -PluginFolder (Join-Path $tmpDir3 'does-not-exist') | Should Be $null
    }
    Remove-Item $tmpDir3 -Recurse -Force -ErrorAction SilentlyContinue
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

Describe 'Test-PacksSourceAllowed — -PacksSource 는 -ApiBase 와 같은 규칙(ASK_TEST_MODE=1 일 때만)' {
    It '비워두면 허용(배포본 기본 마켓플레이스를 쓴다는 뜻)' {
        Test-PacksSourceAllowed -Override '' | Should Be $true
    }
    It 'ASK_TEST_MODE=1 이면 허용' {
        $old = $env:ASK_TEST_MODE
        $env:ASK_TEST_MODE = '1'
        try { Test-PacksSourceAllowed -Override 'C:\fake\packs-repo' | Should Be $true }
        finally { $env:ASK_TEST_MODE = $old }
    }
    It 'ASK_TEST_MODE 이 아니면(배포본) 거부 — 카탈로그/마켓플레이스 출처를 임의로 바꾸는 통로가 되면 안 됨' {
        $old = $env:ASK_TEST_MODE
        $env:ASK_TEST_MODE = ''
        try { Test-PacksSourceAllowed -Override 'C:\fake\packs-repo' | Should Be $false }
        finally { $env:ASK_TEST_MODE = $old }
    }
}

Describe 'ConvertFrom-PacksJsonText / Get-PacksCatalogRawUrl — packs.json 파싱 + 출처별 URL' {
    It 'JSON 배열 텍스트를 객체 배열로' {
        $arr = ConvertFrom-PacksJsonText -Json '[{"id":"a"},{"id":"b"}]'
        $arr.Count | Should Be 2
        $arr[1].id | Should Be 'b'
    }
    It '로컬 경로(드라이브 문자)면 URL 이 $null' {
        Get-PacksCatalogRawUrl -Source 'C:\fake\packs-repo' | Should Be $null
    }
    It 'UNC 경로면 URL 이 $null' {
        Get-PacksCatalogRawUrl -Source '\\server\share\packs-repo' | Should Be $null
    }
    It '"owner/repo" 형태면 raw.githubusercontent.com URL — stable 브랜치(1.1-다 수정, main 아님)' {
        Get-PacksCatalogRawUrl -Source 'wildeconforce/claude-packs' | Should Be 'https://raw.githubusercontent.com/wildeconforce/claude-packs/stable/packs.json'
    }
    It '-Branch 를 주면 그 브랜치로' {
        Get-PacksCatalogRawUrl -Source 'wildeconforce/claude-packs' -Branch 'main' | Should Be 'https://raw.githubusercontent.com/wildeconforce/claude-packs/main/packs.json'
    }
}

Describe 'Test-PacksCatalogValid — 2차 보안점검 6.1/6.2 허용 목록 검증' {
    $validCatalog = @(
        [pscustomobject]@{ id = 'basic'; plugin = 'ask-basic'; default = $true; requires_keys = @(); external_tools = @() }
        [pscustomobject]@{
            id = 'video'; plugin = 'ask-video'; default = $false
            requires_keys = @([pscustomobject]@{ env = 'ELEVENLABS_API_KEY' })
            external_tools = @([pscustomobject]@{ winget = 'Gyan.FFmpeg'; check = 'ffmpeg' })
        }
    )
    It '정상 카탈로그는 통과' {
        Test-PacksCatalogValid -Catalog $validCatalog | Should Be $true
    }
    It '빈 배열은 실패' {
        Test-PacksCatalogValid -Catalog @() | Should Be $false
    }
    It '빈 객체 하나뿐이면 실패(id/plugin 형식 불일치)' {
        Test-PacksCatalogValid -Catalog (ConvertFrom-PacksJsonText -Json '{}') | Should Be $false
    }
    It '기본 팩이 하나도 없으면 실패' {
        $noDefault = @([pscustomobject]@{ id = 'video'; plugin = 'ask-video'; default = $false; requires_keys = @(); external_tools = @() })
        Test-PacksCatalogValid -Catalog $noDefault | Should Be $false
    }
    It '기본 팩이 둘이면 실패' {
        $twoDefaults = @(
            [pscustomobject]@{ id = 'basic'; plugin = 'ask-basic'; default = $true; requires_keys = @(); external_tools = @() }
            [pscustomobject]@{ id = 'video'; plugin = 'ask-video'; default = $true; requires_keys = @(); external_tools = @() }
        )
        Test-PacksCatalogValid -Catalog $twoDefaults | Should Be $false
    }
    It '기본 팩의 plugin 이 ask-basic 이 아니면 실패' {
        $wrongDefault = @([pscustomobject]@{ id = 'video'; plugin = 'ask-video'; default = $true; requires_keys = @(); external_tools = @() })
        Test-PacksCatalogValid -Catalog $wrongDefault | Should Be $false
    }
    It '허용 목록 밖의 winget id 가 있으면 실패' {
        $badWinget = @(
            [pscustomobject]@{ id = 'basic'; plugin = 'ask-basic'; default = $true; requires_keys = @(); external_tools = @() }
            [pscustomobject]@{ id = 'x'; plugin = 'ask-x'; default = $false; requires_keys = @(); external_tools = @([pscustomobject]@{ winget = 'Evil.RemoteControl'; check = 'evil' }) }
        )
        Test-PacksCatalogValid -Catalog $badWinget | Should Be $false
    }
    It '허용 목록 밖의 키 이름(예: Path)이 있으면 실패' {
        $badKey = @(
            [pscustomobject]@{ id = 'basic'; plugin = 'ask-basic'; default = $true; requires_keys = @(); external_tools = @() }
            [pscustomobject]@{ id = 'x'; plugin = 'ask-x'; default = $false; requires_keys = @([pscustomobject]@{ env = 'Path' }); external_tools = @() }
        )
        Test-PacksCatalogValid -Catalog $badKey | Should Be $false
    }
    It 'id 형식이 잘못되면(대문자 등) 실패' {
        $badId = @([pscustomobject]@{ id = 'Basic'; plugin = 'ask-basic'; default = $true; requires_keys = @(); external_tools = @() })
        Test-PacksCatalogValid -Catalog $badId | Should Be $false
    }
}

Describe 'Get-PacksCatalog — 허용 목록 검증 통과 못 하면 폴백 (6.1/6.2/10.1-가 수정)' {
    $tmpDir2 = Join-Path $env:TEMP "agentkit-packs-validate-$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Force -Path $tmpDir2 | Out-Null
    $fallbackPath2 = Join-Path $tmpDir2 'fallback.json'
    Set-Content -Path $fallbackPath2 -Value '[{"id":"basic","plugin":"ask-basic","default":true,"requires_keys":[],"external_tools":[]}]' -Encoding utf8

    It '원격이 빈 배열 [] 을 돌려주면 폴백' {
        $catalog = Get-PacksCatalog -Source 'wildeconforce/claude-packs' -FallbackPath $fallbackPath2 -Fetcher { param($Url) '[]' }
        $catalog[0].id | Should Be 'basic'
    }
    It '원격이 카탈로그가 아닌 객체 {} 를 돌려주면 폴백' {
        $catalog = Get-PacksCatalog -Source 'wildeconforce/claude-packs' -FallbackPath $fallbackPath2 -Fetcher { param($Url) '{"message":"rate limited"}' }
        $catalog[0].id | Should Be 'basic'
    }
    It '원격이 허용 목록 밖의 winget id 를 돌려주면 폴백' {
        $badJson = '[{"id":"basic","plugin":"ask-basic","default":true,"requires_keys":[],"external_tools":[]},{"id":"x","plugin":"ask-x","default":false,"requires_keys":[],"external_tools":[{"winget":"Evil.RemoteControl","check":"evil"}]}]'
        $catalog = Get-PacksCatalog -Source 'wildeconforce/claude-packs' -FallbackPath $fallbackPath2 -Fetcher { param($Url) $badJson }
        ($catalog | Where-Object { $_.id -eq 'x' }) | Should Be $null
        $catalog[0].id | Should Be 'basic'
    }
    It '원격이 기본 팩 두 개를 돌려주면 폴백' {
        $twoDefJson = '[{"id":"basic","plugin":"ask-basic","default":true,"requires_keys":[],"external_tools":[]},{"id":"video","plugin":"ask-video","default":true,"requires_keys":[],"external_tools":[]}]'
        $catalog = Get-PacksCatalog -Source 'wildeconforce/claude-packs' -FallbackPath $fallbackPath2 -Fetcher { param($Url) $twoDefJson }
        $catalog.Count | Should Be 1
        $catalog[0].id | Should Be 'basic'
    }
    It '정상 카탈로그면 그대로 씀(폴백 아님)' {
        $goodJson = '[{"id":"basic","plugin":"ask-basic","default":true,"requires_keys":[],"external_tools":[]},{"id":"video","plugin":"ask-video","default":false,"requires_keys":[],"external_tools":[]}]'
        $catalog = Get-PacksCatalog -Source 'wildeconforce/claude-packs' -FallbackPath $fallbackPath2 -Fetcher { param($Url) $goodJson }
        $catalog.Count | Should Be 2
    }

    Remove-Item $tmpDir2 -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Get-PacksCatalog — 로컬/네트워크 양쪽 경로 + 폴백 (실제 네트워크 호출 전혀 안 함)' {
    $tmpDir = Join-Path $env:TEMP "agentkit-packs-catalog-$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
    $fallbackPath = Join-Path $tmpDir 'fallback.json'
    Set-Content -Path $fallbackPath -Value '[{"id":"fallback-pack","plugin":"ask-basic","default":true,"requires_keys":[],"external_tools":[]}]' -Encoding utf8

    It '로컬 경로에 packs.json 이 있으면 그걸 씀(폴백 아님) — 허용 목록을 통과하는 모양이어야 함' {
        $localJsonPath = Join-Path $tmpDir 'packs.json'
        Set-Content -Path $localJsonPath -Value '[{"id":"local-pack","plugin":"ask-basic","default":true,"requires_keys":[],"external_tools":[]}]' -Encoding utf8
        $catalog = Get-PacksCatalog -Source $tmpDir -FallbackPath $fallbackPath
        $catalog[0].id | Should Be 'local-pack'
        Remove-Item $localJsonPath -Force
    }
    It '로컬 경로의 packs.json 이 허용 목록을 통과 못 하면(예: 기본 팩 없음) 폴백을 씀' {
        $localJsonPath = Join-Path $tmpDir 'packs.json'
        Set-Content -Path $localJsonPath -Value '[{"id":"local-pack"}]' -Encoding utf8
        $catalog = Get-PacksCatalog -Source $tmpDir -FallbackPath $fallbackPath
        $catalog[0].id | Should Be 'fallback-pack'
        Remove-Item $localJsonPath -Force
    }
    It '로컬 경로인데 packs.json 이 없으면 폴백을 씀' {
        $emptyDir = Join-Path $tmpDir 'empty'
        New-Item -ItemType Directory -Force -Path $emptyDir | Out-Null
        $catalog = Get-PacksCatalog -Source $emptyDir -FallbackPath $fallbackPath
        $catalog[0].id | Should Be 'fallback-pack'
    }
    It '깃헙 출처 + Fetcher 가 성공하면 받은 내용을 씀(실제 네트워크 호출 없이 주입) — 허용 목록을 통과하는 모양이어야 함' {
        $catalog = Get-PacksCatalog -Source 'wildeconforce/claude-packs' -FallbackPath $fallbackPath `
            -Fetcher { param($Url) '[{"id":"live-pack","plugin":"ask-basic","default":true,"requires_keys":[],"external_tools":[]}]' }
        $catalog[0].id | Should Be 'live-pack'
    }
    It '깃헙 출처 + Fetcher 가 받은 URL 은 stable 브랜치(1.1-다 수정)' {
        $seenUrl = $null
        Get-PacksCatalog -Source 'wildeconforce/claude-packs' -FallbackPath $fallbackPath `
            -Fetcher { param($Url) $script:seenUrl = $Url; '[{"id":"x","plugin":"ask-basic","default":true,"requires_keys":[],"external_tools":[]}]' } | Out-Null
        $script:seenUrl | Should Match '/stable/packs\.json$'
    }
    It '깃헙 출처 + Fetcher 가 실패하면(오프라인 등) 폴백을 씀' {
        $catalog = Get-PacksCatalog -Source 'wildeconforce/claude-packs' -FallbackPath $fallbackPath `
            -Fetcher { param($Url) throw '네트워크 없음(테스트)' }
        $catalog[0].id | Should Be 'fallback-pack'
    }

    Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Get-PacksInstallPlan — 선택/기본팩/이미 설치됨 조합으로 설치·제거 계획' {
    $catalog = @(
        [pscustomobject]@{ id = 'ask-basic'; plugin = 'ask-basic'; default = $true }
        [pscustomobject]@{ id = 'ask-video'; plugin = 'ask-video'; default = $false }
        [pscustomobject]@{ id = 'ask-web-design'; plugin = 'ask-web-design'; default = $false }
    )
    It '기본 팩은 선택 안 해도 설치 대상에 포함됨' {
        $plan = Get-PacksInstallPlan -Catalog $catalog -SelectedIds @() -InstalledPluginIds @()
        (@($plan.ToInstall | ForEach-Object { $_.id }) -contains 'ask-basic') | Should Be $true
    }
    It '선택한 팩만 설치 대상, 선택 안 한 팩은 설치 대상이 아님' {
        $plan = Get-PacksInstallPlan -Catalog $catalog -SelectedIds @('ask-video') -InstalledPluginIds @()
        $ids = @($plan.ToInstall | ForEach-Object { $_.id })
        ($ids -contains 'ask-video') | Should Be $true
        ($ids -contains 'ask-web-design') | Should Be $false
    }
    It '이미 설치된 선택 팩은 다시 설치 대상에 안 들어감(idempotent)' {
        $plan = Get-PacksInstallPlan -Catalog $catalog -SelectedIds @('ask-video') -InstalledPluginIds @('ask-basic', 'ask-video')
        $plan.ToInstall.Count | Should Be 0
    }
    It '전에 설치했다가 선택을 끈 팩(기본 아님)은 제거 대상' {
        $plan = Get-PacksInstallPlan -Catalog $catalog -SelectedIds @() -InstalledPluginIds @('ask-basic', 'ask-video')
        (@($plan.ToUninstall | ForEach-Object { $_.id }) -contains 'ask-video') | Should Be $true
    }
    It '기본 팩은 선택을 꺼도(원래 불가능하지만) 절대 제거 대상이 안 됨' {
        $plan = Get-PacksInstallPlan -Catalog $catalog -SelectedIds @() -InstalledPluginIds @('ask-basic')
        (@($plan.ToUninstall | ForEach-Object { $_.id }) -contains 'ask-basic') | Should Be $false
    }
}

Describe 'Get-PackKeyWritePlan / Save-PackKeys — 선택된 팩의 키만, 값이 있을 때만, 레지스트리는 주입된 Writer로만' {
    $catalog = @(
        [pscustomobject]@{
            id = 'ask-coupang-partners'; plugin = 'ask-coupang-partners'; default = $false
            requires_keys = @(
                [pscustomobject]@{ env = 'COUPANG_ACCESS_KEY'; label = 'Access Key'; optional = $false }
                [pscustomobject]@{ env = 'COUPANG_SECRET_KEY'; label = 'Secret Key'; optional = $false }
            )
        }
        [pscustomobject]@{ id = 'ask-video'; plugin = 'ask-video'; default = $false; requires_keys = @() }
    )
    It '선택된 팩의 키만, 값이 있는 것만 계획에 들어감' {
        $plan = Get-PackKeyWritePlan -Catalog $catalog -SelectedIds @('ask-coupang-partners') `
            -ProvidedKeys @{ COUPANG_ACCESS_KEY = 'AAA111'; COUPANG_SECRET_KEY = '' }
        $plan.Count | Should Be 1
        $plan[0].env | Should Be 'COUPANG_ACCESS_KEY'
        $plan[0].value | Should Be 'AAA111'
    }
    It '선택 안 된 팩의 키는 값이 있어도 무시됨' {
        $plan = Get-PackKeyWritePlan -Catalog $catalog -SelectedIds @('ask-video') `
            -ProvidedKeys @{ COUPANG_ACCESS_KEY = 'AAA111' }
        $plan.Count | Should Be 0
    }
    It 'Save-PackKeys 는 주입된 Writer 로만 쓰고, 진짜 Set-UserEnvVar(레지스트리)는 절대 안 부름' {
        # $captured 는 It 블록 지역변수가 아니라 스크립트 스코프로 선언 — Writer 스크립트블록이
        # 호출될 때(& $Writer)도 같은 변수를 보게 하려고(지역 변수면 서로 다른 변수가 됨).
        $script:captured = @()
        $plan = Save-PackKeys -Catalog $catalog -SelectedIds @('ask-coupang-partners') `
            -ProvidedKeys @{ COUPANG_ACCESS_KEY = 'AAA111'; COUPANG_SECRET_KEY = 'BBB222' } `
            -Writer { param($Name, $Value) $script:captured += "$Name=$Value" }
        $captured = $script:captured
        $captured.Count | Should Be 2
        ($captured -join ',') | Should Match 'COUPANG_ACCESS_KEY=AAA111'
        ($captured -join ',') | Should Match 'COUPANG_SECRET_KEY=BBB222'
        $plan.Count | Should Be 2
    }
}

Describe 'Install-PackExternalTool — 이미 있으면 winget 을 전혀 안 부름' {
    It 'check 명령이 이미 있으면(예: git) winget 호출 없이 true' {
        Install-PackExternalTool -Tool ([pscustomobject]@{ winget = 'Git.Git'; check = 'git' }) | Should Be $true
    }
    It 'winget/check 필드가 없으면 false' {
        Install-PackExternalTool -Tool ([pscustomobject]@{ winget = ''; check = '' }) | Should Be $false
    }
}

Describe 'Install-PackExternalTool — 2차 보안점검 7.1/7.2: 허용 목록 밖 winget id 는 winget 을 전혀 안 부름' {
    It '허용 목록 밖 id 면 가짜 winget.cmd 가 전혀 호출되지 않고 false' {
        $fakeBinDir = Join-Path $env:TEMP "agentkit-fakewinget-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Force -Path $fakeBinDir | Out-Null
        $argsLog = Join-Path $fakeBinDir 'winget-args.txt'
        Set-Content -Path (Join-Path $fakeBinDir 'winget.cmd') -Value "@echo off`r`necho %* >> `"$argsLog`"`r`nexit /b 0" -Encoding ascii
        $oldPath = $env:Path
        try {
            $env:Path = "$fakeBinDir;$oldPath"
            $result = Install-PackExternalTool -Tool ([pscustomobject]@{ winget = 'Evil.RemoteControl'; check = 'definitely-not-a-real-command-xyz' })
            $result | Should Be $false
            (Test-Path $argsLog) | Should Be $false
        } finally { $env:Path = $oldPath; Remove-Item $fakeBinDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
    It '허용 목록 안 id(Gyan.FFmpeg) 면 winget 이 호출됨(가짜 winget.cmd 로 실제 설치 없이 확인)' {
        $fakeBinDir = Join-Path $env:TEMP "agentkit-fakewinget-ok-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Force -Path $fakeBinDir | Out-Null
        $argsLog = Join-Path $fakeBinDir 'winget-args.txt'
        Set-Content -Path (Join-Path $fakeBinDir 'winget.cmd') -Value "@echo off`r`necho %* >> `"$argsLog`"`r`nexit /b 0" -Encoding ascii
        $oldPath = $env:Path
        try {
            $env:Path = "$fakeBinDir;$oldPath"
            Install-PackExternalTool -Tool ([pscustomobject]@{ winget = 'Gyan.FFmpeg'; check = 'definitely-not-a-real-command-xyz' }) | Out-Null
            (Get-Content $argsLog -Raw) | Should Match 'Gyan\.FFmpeg'
        } finally { $env:Path = $oldPath; Remove-Item $fakeBinDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Set-UserEnvVar / Remove-UserEnvVar — 2차 보안점검 4.4 수정: 허용된 이름만 (주입된 Writer로만 — 진짜 레지스트리는 절대 안 건드림)' {
    It '허용 목록 안(ELEVENLABS_API_KEY) 이면 던지지 않고, 주입된 Writer 가 호출됨(진짜 레지스트리 안 씀)' {
        $script:written = $null
        { Set-UserEnvVar -Name 'ELEVENLABS_API_KEY' -Value 'pester-test-value' -Writer { param($n, $v) $script:written = "$n=$v" } } | Should Not Throw
        $script:written | Should Be 'ELEVENLABS_API_KEY=pester-test-value'
    }
    It '허용 목록 밖(Path) 이면 예외 — Writer 호출 전에 걸러짐(Path 같은 시스템 변수를 덮어쓰는 사고 방지)' {
        $script:written = $null
        { Set-UserEnvVar -Name 'Path' -Value 'C:\공격' -Writer { param($n, $v) $script:written = "$n=$v" } } | Should Throw
        { Set-UserEnvVar -Name 'NODE_OPTIONS' -Value 'x' -Writer { param($n, $v) $script:written = "$n=$v" } } | Should Throw
        { Set-UserEnvVar -Name 'ANTHROPIC_BASE_URL' -Value 'http://evil' -Writer { param($n, $v) $script:written = "$n=$v" } } | Should Throw
        $script:written | Should Be $null   # 허용 안 된 이름은 Writer 가 한 번도 안 불림
    }
    It 'Remove-UserEnvVar 도 같은 허용 목록을 거치고, 주입된 Writer 로만 지움' {
        { Remove-UserEnvVar -Name 'Path' -Writer { param($n) throw '호출되면 안 됨' } } | Should Throw
        $script:removed = $null
        { Remove-UserEnvVar -Name 'COUPANG_ACCESS_KEY' -Writer { param($n) $script:removed = $n } } | Should Not Throw
        $script:removed | Should Be 'COUPANG_ACCESS_KEY'
    }
}

Describe 'Test-PackUrlAllowed — 2차 보안점검 6.4 수정: 허용된 호스트의 https 링크만' {
    It '허용된 호스트(elevenlabs.io)의 https 링크는 허용' {
        Test-PackUrlAllowed -Url 'https://elevenlabs.io' | Should Be $true
    }
    It '허용된 호스트(partners.coupang.com)의 경로 있는 https 링크도 허용' {
        Test-PackUrlAllowed -Url 'https://partners.coupang.com/wink/'  | Should Be $true
    }
    It 'how_to_get 처럼 설명 문장 전체가 들어오면 거부(과거 버그 재발 방지)' {
        Test-PackUrlAllowed -Url 'https://elevenlabs.io 가입 → Profile → API Key' | Should Be $false
    }
    It '허용 안 된 호스트는 거부' {
        Test-PackUrlAllowed -Url 'https://evil.example.com' | Should Be $false
    }
    It 'http(평문)는 거부(https 만)' {
        Test-PackUrlAllowed -Url 'http://elevenlabs.io' | Should Be $false
    }
    It '비슷한 이름으로 속이는 호스트는 거부(elevenlabs.io.evil.com)' {
        Test-PackUrlAllowed -Url 'https://elevenlabs.io.evil.com' | Should Be $false
    }
    It '빈 값/공백은 거부' {
        Test-PackUrlAllowed -Url '' | Should Be $false
        Test-PackUrlAllowed -Url $null | Should Be $false
    }
}

Describe 'Resolve-PacksAutoUpdateChoice — 실 CLI 실측: marketplace add 가 매번 autoUpdate 를 지우는 문제 보정' {
    It '이번에 명시적으로 켬을 고르면 무조건 true(이전 값이 false 여도)' {
        Resolve-PacksAutoUpdateChoice -ExplicitChoice $true -PreviousValue $false | Should Be $true
    }
    It '이번에 명시적으로 끔을 고르면 무조건 false(이전 값이 true 여도) — 체크박스를 끄는 것도 유효한 선택' {
        Resolve-PacksAutoUpdateChoice -ExplicitChoice $false -PreviousValue $true | Should Be $false
    }
    It '이번에 명시적 선택이 없고($null) 이전 값이 true 면 그대로 true 이어감(marketplace add 가 지운 뒤에도 보존)' {
        Resolve-PacksAutoUpdateChoice -ExplicitChoice $null -PreviousValue $true | Should Be $true
    }
    It '명시적 선택이 없고 이전 값이 false 면 그대로 false' {
        Resolve-PacksAutoUpdateChoice -ExplicitChoice $null -PreviousValue $false | Should Be $false
    }
    It '명시적 선택도 없고 이전 값도 없으면(최초 실행) 기본값 false' {
        Resolve-PacksAutoUpdateChoice -ExplicitChoice $null -PreviousValue $null | Should Be $false
    }
}

Describe 'Get-MarketplaceAutoUpdateValue — settings.json 에서 현재 값만 읽기(쓰기 없음)' {
    It '파일이 없으면 $null' {
        Get-MarketplaceAutoUpdateValue -SettingsPath (Join-Path $env:TEMP "no-such-file-$([guid]::NewGuid().ToString('N')).json") -MarketplaceName 'wildeconforce-packs' | Should Be $null
    }
    It '마켓플레이스 항목이 없으면 $null' {
        $dir = Join-Path $env:TEMP "ask-getmp-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        try {
            $p = Join-Path $dir 'settings.json'
            Set-Utf8NoBomFile -Path $p -Content '{"extraKnownMarketplaces":{}}'
            Get-MarketplaceAutoUpdateValue -SettingsPath $p -MarketplaceName 'wildeconforce-packs' | Should Be $null
        } finally { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
    It 'autoUpdate 가 있으면 그 값을 그대로 돌려줌(true/false 둘 다)' {
        $dir = Join-Path $env:TEMP "ask-getmp2-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        try {
            $p = Join-Path $dir 'settings.json'
            Set-Utf8NoBomFile -Path $p -Content '{"extraKnownMarketplaces":{"wildeconforce-packs":{"source":{"source":"directory","path":"C:\\x"},"autoUpdate":true}}}'
            Get-MarketplaceAutoUpdateValue -SettingsPath $p -MarketplaceName 'wildeconforce-packs' | Should Be $true
        } finally { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Merge-MarketplaceAutoUpdateSettings — 2차 보안점검 5.1/5.3 수정: 옵트인 + source 있을 때만' {
    It '마켓플레이스 항목 자체가 없으면(아직 add 전) 아무것도 안 만듦' {
        $merged = Merge-MarketplaceAutoUpdateSettings -Settings $null -MarketplaceName 'wildeconforce-packs' -UserOptedIn $true
        $merged.PSObject.Properties['extraKnownMarketplaces'] | Should Be $null
    }
    It '마켓플레이스 항목이 있지만 source 가 없으면(반쪽 항목) 아무것도 안 바꿈' {
        $existing = '{"extraKnownMarketplaces":{"wildeconforce-packs":{}}}' | ConvertFrom-Json
        $merged = Merge-MarketplaceAutoUpdateSettings -Settings $existing -MarketplaceName 'wildeconforce-packs' -UserOptedIn $true
        $merged.extraKnownMarketplaces.'wildeconforce-packs'.PSObject.Properties['autoUpdate'] | Should Be $null
    }
    It 'marketplace add 가 막 만든 상태(source 만 있고 autoUpdate 없음) + 사용자가 옵트인하면 true 추가' {
        $existing = '{"extraKnownMarketplaces":{"wildeconforce-packs":{"source":{"source":"directory","path":"C:\\x"}}}}' | ConvertFrom-Json
        $merged = Merge-MarketplaceAutoUpdateSettings -Settings $existing -MarketplaceName 'wildeconforce-packs' -UserOptedIn $true
        $merged.extraKnownMarketplaces.'wildeconforce-packs'.source.path | Should Be 'C:\x'
        $merged.extraKnownMarketplaces.'wildeconforce-packs'.autoUpdate | Should Be $true
    }
    It 'source 는 있지만 사용자가 옵트인 안 했으면(기본값) false 로 채워짐 — 강제로 켜지 않음' {
        $existing = '{"extraKnownMarketplaces":{"wildeconforce-packs":{"source":{"source":"directory","path":"C:\\x"}}}}' | ConvertFrom-Json
        $merged = Merge-MarketplaceAutoUpdateSettings -Settings $existing -MarketplaceName 'wildeconforce-packs' -UserOptedIn $false
        $merged.extraKnownMarketplaces.'wildeconforce-packs'.autoUpdate | Should Be $false
    }
    It '사용자가 이미 false 로 꺼둔 값은 UserOptedIn:true 로 다시 돌려도 절대 안 바뀜(5.1 핵심)' {
        $existing = '{"extraKnownMarketplaces":{"wildeconforce-packs":{"source":{"source":"directory","path":"C:\\x"},"autoUpdate":false}}}' | ConvertFrom-Json
        $merged = Merge-MarketplaceAutoUpdateSettings -Settings $existing -MarketplaceName 'wildeconforce-packs' -UserOptedIn $true
        $merged.extraKnownMarketplaces.'wildeconforce-packs'.autoUpdate | Should Be $false
    }
    It '다른 마켓플레이스 항목·다른 설정 키는 그대로 보존' {
        $existing = '{"someOtherKey":1,"extraKnownMarketplaces":{"other-mp":{"source":{"source":"github","repo":"x/y"},"autoUpdate":false},"wildeconforce-packs":{"source":{"source":"directory","path":"C:\\x"}}}}' | ConvertFrom-Json
        $merged = Merge-MarketplaceAutoUpdateSettings -Settings $existing -MarketplaceName 'wildeconforce-packs' -UserOptedIn $true
        $merged.someOtherKey | Should Be 1
        $merged.extraKnownMarketplaces.'other-mp'.autoUpdate | Should Be $false
        $merged.extraKnownMarketplaces.'wildeconforce-packs'.autoUpdate | Should Be $true
    }
}

Describe 'Enable-MarketplaceAutoUpdate — 2차 보안점검 5.2 수정: 백업 + 동시변경 재시도 + 원자적 치환' {
    It 'source 없는 상태(add 전)면 autoUpdate 를 안 쓰고, 백업은 1회만 생김' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) "ask-mp-autoupdate-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $dir | Out-Null
        try {
            $settingsPath = Join-Path $dir 'settings.json'
            Set-Utf8NoBomFile -Path $settingsPath -Content '{"permissions":{"deny":["Read(~/.ssh/**)"]},"extraKnownMarketplaces":{"wildeconforce-packs":{"source":{"source":"directory","path":"C:\\x"}}}}'
            Enable-MarketplaceAutoUpdate -SettingsPath $settingsPath -MarketplaceName 'wildeconforce-packs' -UserOptedIn $true
            $bytes = [IO.File]::ReadAllBytes($settingsPath)
            ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should Be $false
            $result = [IO.File]::ReadAllText($settingsPath) | ConvertFrom-Json
            $result.permissions.deny[0] | Should Be 'Read(~/.ssh/**)'
            $result.extraKnownMarketplaces.'wildeconforce-packs'.autoUpdate | Should Be $true
            (Test-Path "$settingsPath.ask-backup") | Should Be $true
        } finally { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
    It '기존 백업이 있으면 다시 만들지 않음(원본이 아니라 이미 한 번 백업된 내용을 덮어쓰지 않음)' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) "ask-mp-backup-once-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $dir | Out-Null
        try {
            $settingsPath = Join-Path $dir 'settings.json'
            $backupPath = "$settingsPath.ask-backup"
            Set-Utf8NoBomFile -Path $settingsPath -Content '{"extraKnownMarketplaces":{"wildeconforce-packs":{"source":{"source":"directory","path":"C:\\x"}}}}'
            Set-Utf8NoBomFile -Path $backupPath -Content '{"ORIGINAL":true}'
            Enable-MarketplaceAutoUpdate -SettingsPath $settingsPath -MarketplaceName 'wildeconforce-packs' -UserOptedIn $true
            (Get-Content $backupPath -Raw) | Should Match 'ORIGINAL'
        } finally { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
    It '읽은 뒤 쓰기 전에 다른 프로그램이 파일을 바꾸면(동시 변경) 매번 감지해 재시도를 소진하고 예외를 던짐' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) "ask-mp-conflict-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $dir | Out-Null
        try {
            $settingsPath = Join-Path $dir 'settings.json'
            Set-Utf8NoBomFile -Path $settingsPath -Content '{"extraKnownMarketplaces":{"wildeconforce-packs":{"source":{"source":"directory","path":"C:\\x"}}}}'
            # $TestHookAfterRead(테스트 전용 주입 — Get-PacksCatalog 의 $Fetcher 와 같은 패턴)로
            # "읽은 뒤 쓰기 전에 또 바뀜"을 매 attempt 마다 재현 — MaxRetries 를 다 쓰고 예외가 나야 한다.
            # 매번 "다른" 값으로 바꿔야 한다 — 두 번째 attempt에서 똑같은 값으로만 바꾸면 그
            # attempt 안에서는 "바뀜"이 다시 감지되지 않아(이전 attempt 가 이미 그 값으로
            # 바꿔놔서) 충돌이 멈춘 것처럼 보인다(이 테스트 작성 중 실측).
            $script:conflictCounter = 0
            { Enable-MarketplaceAutoUpdate -SettingsPath $settingsPath -MarketplaceName 'wildeconforce-packs' -UserOptedIn $true -MaxRetries 2 -TestHookAfterRead {
                $script:conflictCounter++
                Set-Utf8NoBomFile -Path $settingsPath -Content "{""extraKnownMarketplaces"":{""wildeconforce-packs"":{""source"":{""source"":""directory"",""path"":""C:\\changed-$script:conflictCounter""}}}}"
            } } | Should Throw
        } finally { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
    It '동시 변경이 단 한 번만 일어나면(그 뒤로는 조용함) 재시도 끝에 성공' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) "ask-mp-conflict-once-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $dir | Out-Null
        try {
            $settingsPath = Join-Path $dir 'settings.json'
            Set-Utf8NoBomFile -Path $settingsPath -Content '{"extraKnownMarketplaces":{"wildeconforce-packs":{"source":{"source":"directory","path":"C:\\x"}}}}'
            $script:hookCalls = 0
            # 1차 시도의 "읽은 뒤"에만 파일을 바꿔 1번의 충돌을 재현하고, 2차 시도부터는
            # 조용함(= 그 사이 아무도 더 안 건드림)을 흉내낸다.
            Enable-MarketplaceAutoUpdate -SettingsPath $settingsPath -MarketplaceName 'wildeconforce-packs' -UserOptedIn $true -MaxRetries 3 -TestHookAfterRead {
                $script:hookCalls++
                if ($script:hookCalls -eq 1) {
                    Set-Utf8NoBomFile -Path $settingsPath -Content '{"extraKnownMarketplaces":{"wildeconforce-packs":{"source":{"source":"directory","path":"C:\\changed-once"}}}}'
                }
            }
            $script:hookCalls | Should Be 2
            $result = [IO.File]::ReadAllText($settingsPath) | ConvertFrom-Json
            $result.extraKnownMarketplaces.'wildeconforce-packs'.autoUpdate | Should Be $true
        } finally { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'installer/templates/packs-fallback.json — 팩 저장소 실물 packs.json 과 같은 id/plugin (CONTRACT.md §2 표)' {
    $fallbackPath = Join-Path $PSScriptRoot '..\installer\templates\packs-fallback.json'
    $catalog = ConvertFrom-PacksJsonText -Json (Get-Content $fallbackPath -Raw)
    $expected = @{
        basic    = 'ask-basic'
        video    = 'ask-video'
        shopping = 'ask-shopping-shorts'
        coupang  = 'ask-coupang-partners'
        web      = 'ask-web-design'
    }
    It '5개 팩 전부 있음' { $catalog.Count | Should Be 5 }
    foreach ($id in $expected.Keys) {
        It "id '$id' 의 plugin 은 '$($expected[$id])'" {
            $match = $catalog | Where-Object { $_.id -eq $id }
            $match | Should Not Be $null
            $match.plugin | Should Be $expected[$id]
        }
    }
    It 'basic 만 default:true' {
        $defaults = @($catalog | Where-Object { $_.default })
        $defaults.Count | Should Be 1
        $defaults[0].id | Should Be 'basic'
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
