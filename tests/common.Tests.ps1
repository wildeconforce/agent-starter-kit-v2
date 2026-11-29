<#
  순수 함수 단위 테스트 — 네트워크/파일 I/O 없음. installer/steps/_common.ps1 의
  함수들을 직접 호출해서 입력→출력만 확인한다.
#>
. (Join-Path $PSScriptRoot '..\installer\steps\_common.ps1')

Describe 'Get-AskHome' {
    It '환경변수 ASK_HOME 이 있으면 그걸 씀' {
        $old = $env:ASK_HOME
        $env:ASK_HOME = 'C:\fake\ask\home'
        try {
            Get-AskHome | Should Be 'C:\fake\ask\home'
        } finally {
            $env:ASK_HOME = $old
        }
    }
    It 'ASK_HOME 이 없으면 USERPROFILE 을 씀' {
        $old = $env:ASK_HOME
        $env:ASK_HOME = ''
        try {
            Get-AskHome | Should Be $env:USERPROFILE
        } finally {
            $env:ASK_HOME = $old
        }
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

Describe 'Select-PrivateChatSenderId — getUpdates 파싱' {
    It '개인 채팅(private) 발신자 id 를 고름' {
        $resp = @{
            ok     = $true
            result = @(
                @{ update_id = 1; message = @{ chat = @{ id = -100123; type = 'supergroup' }; from = @{ id = 111 } } }
                @{ update_id = 2; message = @{ chat = @{ id = 999888777; type = 'private' }; from = @{ id = 999888777 }; text = '/start' } }
            )
        } | ConvertTo-Json -Depth 5 | ConvertFrom-Json
        Select-PrivateChatSenderId -UpdatesResponse $resp | Should Be '999888777'
    }
    It '개인 채팅이 없으면 $null' {
        $resp = @{
            ok     = $true
            result = @(
                @{ update_id = 1; message = @{ chat = @{ id = -100123; type = 'group' }; from = @{ id = 111 } } }
            )
        } | ConvertTo-Json -Depth 5 | ConvertFrom-Json
        Select-PrivateChatSenderId -UpdatesResponse $resp | Should Be $null
    }
    It 'result 가 비어있으면 $null' {
        $resp = @{ ok = $true; result = @() } | ConvertTo-Json | ConvertFrom-Json
        Select-PrivateChatSenderId -UpdatesResponse $resp | Should Be $null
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
