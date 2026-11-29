<#
  06-telegram-bot.ps1 를 실제로 끝까지 실행해서 검증한다 — 단, 텔레그램 API 는
  절대 실제로 호출하지 않는다. 로컬 HttpListener 로 가짜 서버를 띄우고
  -ApiBase 로 그쪽을 가리킨다 (실제 토큰/네트워크 전혀 안 씀).

  확인 항목: .env / access.json 내용이 플러그인 스키마와 일치, getUpdates 파싱이
  개인 채팅 발신자를 고름, 콘솔 출력에 토큰 원문이 안 찍힘, 재실행 시 건너뜀.
#>

$stepsDir = Join-Path $PSScriptRoot '..\installer\steps'
$scriptPath = Join-Path $stepsDir '06-telegram-bot.ps1'
$scratchRoot = Join-Path $env:TEMP 'agentkit-v2-pester-telegram'

$FAKE_TOKEN = '999888777:FAKE-TEST-TOKEN-NEVER-REAL-xyz123'
$FAKE_USER_ID = '999888777'

$mockServerJob = $null
$port = 0

function Start-MockTelegramServer {
    param([int]$Port, [string]$Token, [string]$UserId)
    $job = Start-Job -ScriptBlock {
        param($Port, $Token, $UserId)
        Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue
        $listener = New-Object System.Net.HttpListener
        $listener.Prefixes.Add("http://127.0.0.1:$Port/")
        $listener.Start()

        function Send-Json($ctx, $obj) {
            $json = $obj | ConvertTo-Json -Depth 8 -Compress
            $bytes = [Text.Encoding]::UTF8.GetBytes($json)
            $ctx.Response.ContentType = 'application/json'
            $ctx.Response.ContentLength64 = $bytes.Length
            $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
            $ctx.Response.OutputStream.Close()
        }

        # getMe, getUpdates, sendMessage — 딱 이 3개만 받고 종료.
        for ($i = 0; $i -lt 6; $i++) {
            try { $ctx = $listener.GetContext() } catch { break }
            $path = $ctx.Request.Url.AbsolutePath
            if ($path -like '*/getMe') {
                Send-Json $ctx @{ ok = $true; result = @{ id = 1; username = 'fake_test_bot' } }
            } elseif ($path -like '*/getUpdates') {
                Send-Json $ctx @{
                    ok     = $true
                    result = @(@{
                        update_id = 1
                        message   = @{
                            message_id = 1
                            from       = @{ id = [int64]$UserId }
                            chat       = @{ id = [int64]$UserId; type = 'private' }
                            text       = '/start'
                        }
                    })
                }
            } elseif ($path -like '*/sendMessage') {
                Send-Json $ctx @{ ok = $true; result = @{ message_id = 2 } }
                break
            } else {
                $ctx.Response.StatusCode = 404
                $ctx.Response.OutputStream.Close()
            }
        }
        try { $listener.Stop(); $listener.Close() } catch {}
    } -ArgumentList $Port, $Token, $UserId
    return $job
}

function Wait-ForPort {
    param([int]$Port, [int]$TimeoutSec = 5)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        try {
            $client = New-Object Net.Sockets.TcpClient
            $client.Connect('127.0.0.1', $Port)
            $client.Close()
            return $true
        } catch { Start-Sleep -Milliseconds 200 }
    }
    return $false
}

Describe '06-telegram-bot.ps1 — 가짜 텔레그램 서버로 전체 흐름 검증 (실제 API 호출 없음)' {

    BeforeAll {
        $port = 18700 + (Get-Random -Maximum 300)
        $askHome = Join-Path $scratchRoot ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $askHome | Out-Null
        $mockServerJob = Start-MockTelegramServer -Port $port -Token $FAKE_TOKEN -UserId $FAKE_USER_ID
        Wait-ForPort -Port $port -TimeoutSec 5 | Out-Null

        $apiBase = "http://127.0.0.1:$port"
        $capturedOutput = & powershell -NoProfile -File $scriptPath `
            -BotToken $FAKE_TOKEN -ApiBase $apiBase -AskHome $askHome `
            -MaxWaitSec 10 -PollTimeoutSec 2 2>&1
        $capturedOutputText = ($capturedOutput | Out-String)
        $exitCode = $LASTEXITCODE

        $envPath = Join-Path $askHome '.claude\channels\telegram\.env'
        $accessPath = Join-Path $askHome '.claude\channels\telegram\access.json'
    }

    AfterAll {
        if ($mockServerJob) { Stop-Job $mockServerJob -ErrorAction SilentlyContinue; Remove-Job $mockServerJob -Force -ErrorAction SilentlyContinue }
        if (Test-Path $scratchRoot) { Remove-Item $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It '정상 종료 (exit 0)' {
        $exitCode | Should Be 0
    }

    It '.env 에 TELEGRAM_BOT_TOKEN=<토큰> 저장됨 (플러그인과 같은 형식, 따옴표 없음)' {
        $envPath | Should Exist
        (Get-Content $envPath -Raw) | Should Be "TELEGRAM_BOT_TOKEN=$FAKE_TOKEN`n"
    }

    It '.env 에 BOM 이 없음 (Bun 서버가 그대로 읽으므로)' {
        $bytes = [IO.File]::ReadAllBytes($envPath)
        ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should Be $false
    }

    It 'access.json 이 ACCESS.md 스키마와 일치 (dmPolicy=allowlist, allowFrom=[개인채팅 id])' {
        $accessPath | Should Exist
        $access = Get-Content $accessPath -Raw | ConvertFrom-Json
        $access.dmPolicy | Should Be 'allowlist'
        $access.allowFrom | Should Be $FAKE_USER_ID
    }

    It '콘솔 출력에 토큰 원문이 절대 안 찍힘' {
        $capturedOutputText | Should Not Match ([regex]::Escape($FAKE_TOKEN))
    }

    It '대신 토큰 없이도 어떤 봇인지 알 수 있게 username 은 로그에 보임' {
        # 06-telegram-bot.ps1 은 토큰을 마스킹도 안 하고 그냥 아예 로그에 안 올린다
        # (Protect-Secret 자체는 common.Tests.ps1 에서 별도로 검증) — 대신 getMe 로
        # 받은 공개 정보인 username 으로 "맞는 봇인지" 확인할 수 있어야 함.
        $capturedOutputText | Should Match 'fake_test_bot'
    }

    It '재실행하면 이미 페어링됨을 감지하고 건너뜀 (서버 호출 없이)' {
        $apiBaseDead = "http://127.0.0.1:1" # 접속 불가 포트 — 호출되면 바로 실패해야 "건너뜀"이 증명됨
        & powershell -NoProfile -File $scriptPath -BotToken $FAKE_TOKEN -ApiBase $apiBaseDead -AskHome $askHome 2>&1 |
            Out-String | Should Match '건너뜀'
        $LASTEXITCODE | Should Be 0
    }
}
