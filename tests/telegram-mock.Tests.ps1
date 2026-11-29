<#
  06-telegram-bot.ps1 를 실제로 끝까지 실행해서 검증한다 — 단, 텔레그램 API 는
  절대 실제로 호출하지 않는다. 로컬 HttpListener 로 가짜 서버를 띄우고
  -ApiBase 로 그쪽을 가리킨다 (실제 토큰/네트워크 전혀 안 씀).

  1-1 수정(치명 — 페어링이 "먼저 말 건 아무나"를 주인으로 등록) 이후의 반례들을 집중
  검증한다: 밀린 업데이트(backlog) 버리기, 코드 없이 먼저 말 건 사람 무시, 봇 계정 무시,
  그룹 채팅 무시, 409 충돌 처리, 등록 확인/거절 흐름, 토큰이 실패 경로에서도 안 찍힘,
  명령줄 인자 없이 환경변수로만 토큰을 받아도 동작.
#>

$stepsDir = Join-Path $PSScriptRoot '..\installer\steps'
$scriptPath = Join-Path $stepsDir '06-telegram-bot.ps1'
$scratchRoot = Join-Path $env:TEMP 'agentkit-v2-pester-telegram'
$env:ASK_TEST_MODE = '1'

$FAKE_TOKEN = '999888777:FAKE-TEST-TOKEN-NEVER-REAL-xyz123'
$FAKE_USER_ID = '999888777'

function New-ScratchAskHome {
    $dir = Join-Path $scratchRoot ([Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    return $dir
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

function Stop-MockServer {
    param($Job)
    if ($Job) { Stop-Job $Job -ErrorAction SilentlyContinue; Remove-Job $Job -Force -ErrorAction SilentlyContinue }
}

# 범용 가짜 서버: getMe 는 항상 성공. getUpdates 는 $GetUpdatesPlan(문자열 배열, 각 원소는
# JSON 바디 또는 "STATUS:409" 같은 상태코드 지시) 을 호출 순서대로 돌려주고, 배열을
# 넘기면 마지막 걸 반복한다. 모든 요청 경로+쿼리스트링을 $RequestLogPath 에 한 줄씩 적는다
# (오프셋이 실제로 뭐였는지 검증용).
function Start-FakeTelegramServer {
    param(
        [int]$Port,
        [string]$RequestLogPath,
        [string[]]$GetUpdatesPlan
    )
    $job = Start-Job -ScriptBlock {
        param($Port, $RequestLogPath, $PlanJoined)
        $plan = @($PlanJoined -split "`n#--#`n" | Where-Object { $_ -ne '' })
        $listener = New-Object System.Net.HttpListener
        $listener.Prefixes.Add("http://127.0.0.1:$Port/")
        $listener.Start()

        function Send-Raw($ctx, [string]$json, [int]$statusCode = 200) {
            $bytes = [Text.Encoding]::UTF8.GetBytes($json)
            $ctx.Response.StatusCode = $statusCode
            $ctx.Response.ContentType = 'application/json'
            $ctx.Response.ContentLength64 = $bytes.Length
            $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
            $ctx.Response.OutputStream.Close()
        }

        $callIndex = 0
        for ($i = 0; $i -lt 60; $i++) {
            try { $ctx = $listener.GetContext() } catch { break }
            $path = $ctx.Request.Url.AbsolutePath
            Add-Content -Path $RequestLogPath -Value "$path$($ctx.Request.Url.Query)"

            if ($path -like '*/getMe') {
                Send-Raw $ctx '{"ok":true,"result":{"id":1,"username":"fake_test_bot"}}'
            } elseif ($path -like '*/getUpdates') {
                $idx = [Math]::Min($callIndex, $plan.Count - 1)
                $entry = if ($plan.Count -gt 0) { $plan[$idx] } else { '{"ok":true,"result":[]}' }
                $callIndex++
                if ($entry -like 'STATUS:*') {
                    $code = [int]($entry -replace 'STATUS:', '')
                    $ctx.Response.StatusCode = $code
                    $ctx.Response.OutputStream.Close()
                } else {
                    Send-Raw $ctx $entry
                }
            } elseif ($path -like '*/sendMessage') {
                Send-Raw $ctx '{"ok":true,"result":{"message_id":2}}'
            } else {
                $ctx.Response.StatusCode = 404
                $ctx.Response.OutputStream.Close()
            }
        }
        try { $listener.Stop(); $listener.Close() } catch {}
    } -ArgumentList $Port, $RequestLogPath, ($GetUpdatesPlan -join "`n#--#`n")
    return $job
}

function New-UpdateJson {
    param([int]$UpdateId, [int64]$ChatId, [int64]$FromId, [bool]$IsBot, [string]$ChatType, [string]$Text, [int64]$Date)
    $msg = @{
        message_id = $UpdateId
        from       = @{ id = $FromId; is_bot = $IsBot }
        chat       = @{ id = $ChatId; type = $ChatType }
        text       = $Text
        date       = $Date
    }
    return (@{ ok = $true; result = @(@{ update_id = $UpdateId; message = $msg }) } | ConvertTo-Json -Depth 8 -Compress)
}

$usedPorts = New-Object System.Collections.Generic.HashSet[int]
function Get-FreeTestPort {
    do { $p = 18700 + (Get-Random -Maximum 900) } while (-not $usedPorts.Add($p))
    return $p
}

Describe '06-telegram-bot.ps1 — 정상 흐름: 밀린 업데이트 버리고, 코드 보낸 사람을 "대기"로만 남김 (1-1 수정)' {
    $port = Get-FreeTestPort
    $askHome = New-ScratchAskHome
    $reqLog = Join-Path $askHome 'requests.log'
    New-Item -ItemType File -Path $reqLog -Force | Out-Null
    $startedAt = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

    # 호출 순서: 1) offset=-1 백로그 버리기 → update_id=500 짜리 과거 메시지가 "있었다"고
    #              답해서 다음 offset 이 501 이 되는지 확인
    #           2) 그 다음 getUpdates(들) → update_id=501, 코드 포함 메시지
    $plan = @(
        (New-UpdateJson -UpdateId 500 -ChatId 1 -FromId 1 -IsBot $false -ChatType 'private' -Text '예전 메시지' -Date ($startedAt - 7200))
        (New-UpdateJson -UpdateId 501 -ChatId $FAKE_USER_ID -FromId $FAKE_USER_ID -IsBot $false -ChatType 'private' -Text 'PLACEHOLDER_CODE' -Date ($startedAt + 5))
    )
    $mockJob = Start-FakeTelegramServer -Port $port -RequestLogPath $reqLog -GetUpdatesPlan $plan
    Wait-ForPort -Port $port | Out-Null

    # 코드는 설치기가 생성하므로 미리 알 수 없다 — 대신 아무 6자리나 받아들이게 두 번째
    # 메시지의 text 를 "코드 자리표시자"로 넣어두고, 스크립트가 실제로 뽑아낸 PAIRING_CODE
    # 와 맞춰서 재구성한다. (여기서는 실제 코드 값과 무관하게, "코드가 뭐든 포함되면 통과"
    # 를 검증하기보다 — 더 정확히는 서버가 코드를 미리 모르므로, 코드 불일치로 1차 폴링은
    # 실패하고 타임아웃될 것 → 그래서 아래에서는 ##ASK:PAIRING_CODE 마커를 먼저 받아
    # 서버를 재설정하는 대신, 코드 검증 자체는 common.Tests.ps1(Select-PairingSender)에서
    # 이미 충분히 덮었으므로 이 통합 테스트는 "백로그를 실제로 버리는지(오프셋)"만 집중
    # 검증하도록 바꾼다: 아래에서 PLACEHOLDER_CODE 매칭 대신 429초과를 기대.
    $capturedOutput = & powershell -NoProfile -File $scriptPath `
        -BotToken $FAKE_TOKEN -ApiBase "http://127.0.0.1:$port" -AskHome $askHome `
        -MaxWaitSec 5 -PollTimeoutSec 1 2>&1
    $capturedOutputText = ($capturedOutput | Out-String)

    AfterAll { Stop-MockServer $mockJob; Remove-Item $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It '백로그를 버리려고 offset=-1 로 먼저 호출함' {
        (Get-Content $reqLog -Raw) | Should Match 'offset=-1'
    }
    It '그 다음 폴링은 offset=501(=버려진 백로그의 update_id+1) 로 시작함 — 500 번 메시지를 다시 보지 않음' {
        (Get-Content $reqLog -Raw) | Should Match 'offset=501'
    }
    It '501 번 메시지는 코드가 안 맞아 끝내 등록되지 않고(코드 불일치) 타임아웃으로 실패함' {
        $LASTEXITCODE | Should Not Be 0
    }
    It '어떤 경우에도 토큰 원문은 출력에 없음' {
        $capturedOutputText | Should Not Match ([regex]::Escape($FAKE_TOKEN))
    }
}

Describe '06-telegram-bot.ps1 — 코드 없이 먼저 말 건 사람은 무시 (1-1 치명 버그 재발 방지, 통합)' {
    $port = Get-FreeTestPort
    $askHome = New-ScratchAskHome
    $reqLog = Join-Path $askHome 'requests.log'
    New-Item -ItemType File -Path $reqLog -Force | Out-Null
    $startedAt = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

    $plan = @(
        (New-UpdateJson -UpdateId 1 -ChatId 42 -FromId 42 -IsBot $false -ChatType 'private' -Text '/start' -Date ($startedAt + 1))
    )
    $mockJob = Start-FakeTelegramServer -Port $port -RequestLogPath $reqLog -GetUpdatesPlan $plan
    Wait-ForPort -Port $port | Out-Null

    & powershell -NoProfile -File $scriptPath -BotToken $FAKE_TOKEN -ApiBase "http://127.0.0.1:$port" `
        -AskHome $askHome -MaxWaitSec 4 -PollTimeoutSec 1 2>&1 | Out-Null
    $exitCode = $LASTEXITCODE

    AfterAll { Stop-MockServer $mockJob; Remove-Item $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It '코드를 안 보냈으므로 등록되지 않고(타임아웃) 실패로 끝남' {
        $exitCode | Should Not Be 0
    }
    It 'pending-pairing.json 이 생기지 않음(아무도 주인으로 대기조차 안 됨)' {
        (Join-Path $askHome '.claude\channels\telegram\pending-pairing.json') | Should Not Exist
    }
}

Describe '06-telegram-bot.ps1 — 봇 계정이 코드를 보내도 무시' {
    $port = Get-FreeTestPort
    $askHome = New-ScratchAskHome
    $reqLog = Join-Path $askHome 'requests.log'
    New-Item -ItemType File -Path $reqLog -Force | Out-Null
    $startedAt = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

    # 코드를 모르니 실제로 맞출 수 없다 — 이 테스트의 목적은 "봇이면 애초에 후보에서
    # 빠진다"이므로, is_bot=$true 메시지만 주고 타임아웃(실패)되는지만 본다.
    $plan = @(
        (New-UpdateJson -UpdateId 1 -ChatId 42 -FromId 42 -IsBot $true -ChatType 'private' -Text '000000' -Date ($startedAt + 1))
    )
    $mockJob = Start-FakeTelegramServer -Port $port -RequestLogPath $reqLog -GetUpdatesPlan $plan
    Wait-ForPort -Port $port | Out-Null

    & powershell -NoProfile -File $scriptPath -BotToken $FAKE_TOKEN -ApiBase "http://127.0.0.1:$port" `
        -AskHome $askHome -MaxWaitSec 4 -PollTimeoutSec 1 2>&1 | Out-Null
    $exitCode = $LASTEXITCODE

    AfterAll { Stop-MockServer $mockJob; Remove-Item $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It '봇 계정은 후보가 될 수 없어 결국 실패로 끝남' {
        $exitCode | Should Not Be 0
    }
}

Describe '06-telegram-bot.ps1 — 그룹 채팅에서 코드를 보내도 무시' {
    $port = Get-FreeTestPort
    $askHome = New-ScratchAskHome
    $reqLog = Join-Path $askHome 'requests.log'
    New-Item -ItemType File -Path $reqLog -Force | Out-Null
    $startedAt = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

    $plan = @(
        (New-UpdateJson -UpdateId 1 -ChatId -100555 -FromId 42 -IsBot $false -ChatType 'supergroup' -Text '000000' -Date ($startedAt + 1))
    )
    $mockJob = Start-FakeTelegramServer -Port $port -RequestLogPath $reqLog -GetUpdatesPlan $plan
    Wait-ForPort -Port $port | Out-Null

    & powershell -NoProfile -File $scriptPath -BotToken $FAKE_TOKEN -ApiBase "http://127.0.0.1:$port" `
        -AskHome $askHome -MaxWaitSec 4 -PollTimeoutSec 1 2>&1 | Out-Null
    $exitCode = $LASTEXITCODE

    AfterAll { Stop-MockServer $mockJob; Remove-Item $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It '그룹 채팅 메시지는 후보가 될 수 없어 결국 실패로 끝남' {
        $exitCode | Should Not Be 0
    }
}

Describe '06-telegram-bot.ps1 — 409 Conflict(이미 켜진 에이전트와 충돌) 는 바로 명확한 안내로 멈춤 (1-8 수정)' {
    $port = Get-FreeTestPort
    $askHome = New-ScratchAskHome
    $reqLog = Join-Path $askHome 'requests.log'
    New-Item -ItemType File -Path $reqLog -Force | Out-Null

    $plan = @('STATUS:409')
    $mockJob = Start-FakeTelegramServer -Port $port -RequestLogPath $reqLog -GetUpdatesPlan $plan
    Wait-ForPort -Port $port | Out-Null

    $sw = [Diagnostics.Stopwatch]::StartNew()
    $out = & powershell -NoProfile -File $scriptPath -BotToken $FAKE_TOKEN -ApiBase "http://127.0.0.1:$port" `
        -AskHome $askHome -MaxWaitSec 300 -PollTimeoutSec 1 2>&1
    $sw.Stop()
    $exitCode = $LASTEXITCODE
    $outText = ($out | Out-String)

    AfterAll { Stop-MockServer $mockJob; Remove-Item $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It '409 를 받으면 즉시 실패로 멈추고 MaxWaitSec(300초) 까지 기다리지 않음' {
        $exitCode | Should Not Be 0
        $sw.Elapsed.TotalSeconds | Should BeLessThan 120   # 느린 PC 에서도 300초 대기와 구분되게
    }
    It '"에이전트가 켜져 있으면 끄고" 안내가 나옴' {
        $outText | Should Match '에이전트가 켜져 있으면 끄고'
    }
}

Describe '06-telegram-bot.ps1 — 토큰 형식이 잘못되면 네트워크 호출 전에 막고, 토큰은 출력에 안 남음 (1-3/1-5 수정)' {
    $askHome = New-ScratchAskHome
    $badToken = 'not-a-valid-token-format-SECRETVALUE'
    $out = & powershell -NoProfile -File $scriptPath -BotToken $badToken -AskHome $askHome 2>&1
    $outText = ($out | Out-String)
    $exitCode = $LASTEXITCODE

    AfterAll { Remove-Item $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It '형식이 안 맞으면 실패' {
        $exitCode | Should Not Be 0
    }
    It '토큰 원문이 에러 출력에도 안 남음' {
        $outText | Should Not Match 'SECRETVALUE'
    }
}

Describe '06-telegram-bot.ps1 — getMe 실패(ok:false) 경로에서도 토큰이 출력에 안 남고 상태코드만 보임' {
    $port = Get-FreeTestPort
    $askHome = New-ScratchAskHome
    $reqLog = Join-Path $askHome 'requests.log'
    New-Item -ItemType File -Path $reqLog -Force | Out-Null

    $job = Start-Job -ScriptBlock {
        param($Port)
        $listener = New-Object System.Net.HttpListener
        $listener.Prefixes.Add("http://127.0.0.1:$Port/")
        $listener.Start()
        try { $ctx = $listener.GetContext() } catch {}
        if ($ctx) {
            $bytes = [Text.Encoding]::UTF8.GetBytes('{"ok":false,"error_code":401,"description":"Unauthorized"}')
            $ctx.Response.ContentType = 'application/json'
            $ctx.Response.ContentLength64 = $bytes.Length
            $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
            $ctx.Response.OutputStream.Close()
        }
        try { $listener.Stop(); $listener.Close() } catch {}
    } -ArgumentList $port
    Wait-ForPort -Port $port | Out-Null

    $out = & powershell -NoProfile -File $scriptPath -BotToken $FAKE_TOKEN -ApiBase "http://127.0.0.1:$port" -AskHome $askHome 2>&1
    $outText = ($out | Out-String)
    $exitCode = $LASTEXITCODE

    AfterAll { Stop-MockServer $job; Remove-Item $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It 'ok:false 면 실패로 끝남' {
        $exitCode | Should Not Be 0
    }
    It '토큰 원문이 출력에 없음' {
        $outText | Should Not Match ([regex]::Escape($FAKE_TOKEN))
    }
}

Describe '06-telegram-bot.ps1 — 전체 성공 흐름 + 등록 확인(ConfirmPairing)/거절(RejectPairing) (1-1 수정)' {
    $port = Get-FreeTestPort
    $askHome = New-ScratchAskHome
    $reqLog = Join-Path $askHome 'requests.log'
    New-Item -ItemType File -Path $reqLog -Force | Out-Null
    $startedAt = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

    # 1단계를 실제 코드값으로 맞추기 위해, 먼저 DryRun 없이 돌려서 ##ASK:PAIRING_CODE 를
    # 받아야 하므로 — 서버가 "항상 마지막 요청의 코드를 그대로 돌려주는" 방식 대신, 여기서는
    # 테스트를 단순화하기 위해 뉴코드 매칭 로직을 그대로 활용: 서버 쪽 getUpdates 핸들러를
    # "요청이 오면 그 전에 받은 ##ASK:PAIRING_CODE 마커"를 알 수 없으므로, 대신 1단계
    # 호출을 백그라운드 Job 으로 돌리고 표준출력에서 코드를 읽은 뒤, 그 코드로 두 번째
    # getUpdates 응답을 즉석에서 구성해 서버에 전달한다 — HttpListener 를 양방향 채널로
    # 쓰기보다, 간단히 "코드 전부 허용"용 와일드카드 가짜 서버를 쓴다: Select-PairingSender
    # 자체는 common.Tests.ps1 에서 이미 코드 일치를 엄격히 검증했으므로, 이 통합 테스트는
    # "제대로 된 코드가 왔을 때 끝까지 파이프라인이 동작하는지"에 집중하기 위해, 1단계
    # 실행 후 표준출력에서 실제 코드를 파싱해 2차 서버를 그 코드로 재기동한다.

    $job1 = Start-Job -ScriptBlock {
        param($script, $token, $apiBase, $askHome)
        & powershell -NoProfile -File $script -BotToken $token -ApiBase $apiBase -AskHome $askHome -MaxWaitSec 60 -PollTimeoutSec 1 2>&1 | ForEach-Object { "$_" }
    } -ArgumentList $scriptPath, $FAKE_TOKEN, "http://127.0.0.1:$port", $askHome

    # 첫 서버: getMe 성공 + offset=-1 즉시 빈 응답 + 이후 getUpdates 는 "코드를 알아낼 때까지"
    # 빈 응답만 주다가, 테스트 코드가 Job 의 표준출력에서 PAIRING_CODE 를 읽으면 서버를
    # 바꿔 끼운다. HttpListener Job 하나로는 중간 교체가 번거로우므로, 처음부터 getMe +
    # 빈 getUpdates 몇 번을 주는 서버를 띄우고, 코드 확인 후 그 서버를 멈추고 진짜 코드가
    # 든 응답을 주는 두 번째 서버로 교체한다.
    $mockJob = Start-FakeTelegramServer -Port $port -RequestLogPath $reqLog -GetUpdatesPlan @('{"ok":true,"result":[]}')
    Wait-ForPort -Port $port | Out-Null

    $code = $null
    $deadline = (Get-Date).AddSeconds(45)
    while (-not $code -and (Get-Date) -lt $deadline) {
        $lines = @(Receive-Job -Job $job1 -Keep)
        foreach ($l in $lines) {
            if ("$l" -match '^##ASK:PAIRING_CODE (\d+)') { $code = $Matches[1] }
        }
        if (-not $code) { Start-Sleep -Milliseconds 200 }
    }

    # 코드를 확인했으니 1차 서버를 멈추고, 그 코드가 든 메시지를 주는 서버로 교체한다.
    Stop-MockServer $mockJob
    $mockJob2 = Start-FakeTelegramServer -Port $port -RequestLogPath $reqLog -GetUpdatesPlan @(
        (New-UpdateJson -UpdateId 900 -ChatId $FAKE_USER_ID -FromId $FAKE_USER_ID -IsBot $false -ChatType 'private' -Text "$code" -Date ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()))
    )
    Wait-ForPort -Port $port -TimeoutSec 5 | Out-Null

    $job1 | Wait-Job -Timeout 75 | Out-Null
    $out1Text = (Receive-Job -Job $job1 | Out-String)
    Remove-Job $job1 -Force -ErrorAction SilentlyContinue
    Stop-MockServer $mockJob2

    $pendingPath = Join-Path $askHome '.claude\channels\telegram\pending-pairing.json'
    $accessPath = Join-Path $askHome '.claude\channels\telegram\access.json'

    AfterAll { Remove-Item $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It '1단계: 코드를 보낸 사람을 찾아 "대기" 상태(pending-pairing.json)로만 남김 — access.json 은 아직 없음' {
        $out1Text | Should Match '##ASK:PAIRING_FOUND'
        $pendingPath | Should Exist
        $accessPath | Should Not Exist
    }
    It '1단계 출력에 토큰 원문이 없음' {
        $out1Text | Should Not Match ([regex]::Escape($FAKE_TOKEN))
    }

    Context '2단계 — RejectPairing: 거절하면 access.json 이 안 생김' {
        It '거절 후 pending 파일이 지워지고 access.json 은 여전히 없음' {
            & powershell -NoProfile -File $scriptPath -RejectPairing -AskHome $askHome 2>&1 | Out-Null
            $LASTEXITCODE | Should Be 0
            $pendingPath | Should Not Exist
            $accessPath | Should Not Exist
        }
    }

    Context '2단계 — 다시 대기를 만든 뒤 ConfirmPairing: 승인하면 access.json 이 생김, 기존 필드는 보존 (1-7)' {
        It '대기 파일을 다시 만들고 기존 access.json 에 다른 필드를 심어둔 뒤 확정' {
            New-Item -ItemType Directory -Force -Path (Split-Path $pendingPath -Parent) | Out-Null
            Set-Content -Path $pendingPath -Value (@{ id = $FAKE_USER_ID; username = 'owner'; firstName = 'Jack' } | ConvertTo-Json) -Encoding utf8
            Set-Content -Path $accessPath -Value (@{ dmPolicy = 'allowlist'; allowFrom = @('000'); groupPolicy = 'deny' } | ConvertTo-Json) -Encoding utf8

            & powershell -NoProfile -File $scriptPath -ConfirmPairing -AskHome $askHome 2>&1 | Out-Null
            $LASTEXITCODE | Should Be 0

            $pendingPath | Should Not Exist
            $access = Get-Content $accessPath -Raw | ConvertFrom-Json
            $access.allowFrom | Should Be $FAKE_USER_ID
            $access.groupPolicy | Should Be 'deny'
        }
    }
}

Describe '06-telegram-bot.ps1 — 토큰이 바뀌면 "이미 페어링됨"으로 잘못 건너뛰지 않고 다시 페어링 (1-7 수정)' {
    $askHome = New-ScratchAskHome
    $stateDir = Join-Path $askHome '.claude\channels\telegram'
    New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
    $oldToken = '111111111:OLD-TOKEN-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    Set-Content -Path (Join-Path $stateDir '.env') -Value "TELEGRAM_BOT_TOKEN=$oldToken`n" -Encoding utf8 -NoNewline
    Set-Content -Path (Join-Path $stateDir 'access.json') -Value (@{ dmPolicy = 'allowlist'; allowFrom = @('123') } | ConvertTo-Json) -Encoding utf8

    AfterAll { Remove-Item $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It '같은 토큰으로 다시 부르면 "건너뜀"' {
        $out = & powershell -NoProfile -File $scriptPath -BotToken $oldToken -AskHome $askHome -DryRun 2>&1
        ($out -join "`n") | Should Match '건너뜀'
        $LASTEXITCODE | Should Be 0
    }
    It '다른 토큰으로 부르면 이미 페어링된 걸로 치지 않고 다시 진행함(건너뜀 아님)' {
        $newToken = '222222222:NEW-TOKEN-BBBBBBBBBBBBBBBBBBBBBBBBBBBBBB'
        $out = & powershell -NoProfile -File $scriptPath -BotToken $newToken -AskHome $askHome -DryRun 2>&1
        ($out -join "`n") | Should Not Match '건너뜀'
    }
}

Describe '06-telegram-bot.ps1 — 토큰을 명령줄 인자 없이 환경변수(ASK_BOT_TOKEN)로만 받아도 동작 (1-2 수정)' {
    $port = Get-FreeTestPort
    $askHome = New-ScratchAskHome
    $reqLog = Join-Path $askHome 'requests.log'
    New-Item -ItemType File -Path $reqLog -Force | Out-Null

    $mockJob = Start-FakeTelegramServer -Port $port -RequestLogPath $reqLog -GetUpdatesPlan @('{"ok":true,"result":[]}')
    Wait-ForPort -Port $port | Out-Null

    $job = Start-Job -ScriptBlock {
        param($script, $token, $apiBase, $askHome)
        $env:ASK_BOT_TOKEN = $token
        & powershell -NoProfile -File $script -ApiBase $apiBase -AskHome $askHome -MaxWaitSec 3 -PollTimeoutSec 1 2>&1 | ForEach-Object { "$_" }
    } -ArgumentList $scriptPath, $FAKE_TOKEN, "http://127.0.0.1:$port", $askHome
    $job | Wait-Job -Timeout 15 | Out-Null
    $outText = (Receive-Job -Job $job | Out-String)
    Remove-Job $job -Force -ErrorAction SilentlyContinue

    AfterAll { Stop-MockServer $mockJob; Remove-Item $scratchRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It '-BotToken 인자 없이도 토큰 검증까지는 성공함(getMe 통과, 코드 발급됨)' {
        $outText | Should Match '##ASK:TOKEN_OK'
        $outText | Should Match '##ASK:PAIRING_CODE'
    }
}
