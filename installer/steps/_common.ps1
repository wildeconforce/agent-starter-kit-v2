<#
.SYNOPSIS
  에이전트 스타터팩 v2 설치기 — 공용 헬퍼. 모든 단계 스크립트가 dot-source 함.

  순수 함수(네트워크/파일 I/O 없음)와 얇은 I/O 래퍼를 분리해둔다 — 순수 함수는
  tests/ 에서 네트워크 없이 바로 단위 테스트한다 (ponytail: 가장 작은 테스트 가능 단위).
#>

# ASK_HOME 환경변수로 테스트용 가짜 홈을 덮어쓸 수 있게 한다. 기본값 = 진짜 사용자 홈.
function Get-AskHome {
    if ($env:ASK_HOME -and $env:ASK_HOME.Trim()) { return $env:ASK_HOME }
    return $env:USERPROFILE
}

# PowerShell 5.1 의 `-Encoding utf8` 은 BOM 을 붙인다. .env / access.json 은
# 텔레그램 플러그인의 Bun/Node 서버가 fs.readFileSync 로 원문 그대로 읽으므로
# BOM 이 있으면 첫 줄 정규식 매치(.env) 나 JSON.parse(access.json) 가 깨진다 —
# 그래서 이 둘은 반드시 BOM 없는 UTF-8 로 쓴다.
function Set-Utf8NoBomFile {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Content)
    [IO.File]::WriteAllText($Path, $Content, (New-Object Text.UTF8Encoding $false))
}

function Write-StepLog {
    param(
        [Parameter(Mandatory)][string]$Message,
        [switch]$DryRun
    )
    $prefix = if ($DryRun) { '[DRY RUN]' } else { '[설치]' }
    Write-Host "$prefix $Message"
}

function Test-CommandExists {
    param([Parameter(Mandatory)][string]$Name)
    return [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

# 로그에 토큰 원문이 절대 안 찍히게 — 앞 6글자만 보이고 나머지는 마스킹.
function Protect-Secret {
    param([Parameter(Mandatory)][string]$Secret)
    if ($Secret.Length -le 6) { return '******' }
    return ($Secret.Substring(0, 6) + ('*' * 10))
}

# 텔레그램 플러그인(/telegram:configure)이 쓰는 형식과 동일: 따옴표 없이 KEY=VALUE, 다른 줄 보존.
function New-EnvFileContent {
    param(
        [Parameter(Mandatory)][string]$Token,
        [string]$ExistingContent = ''
    )
    $lines = @()
    $replaced = $false
    if ($ExistingContent) {
        foreach ($line in ($ExistingContent -split "`n")) {
            $trimmed = $line.TrimEnd("`r")
            if ($trimmed -match '^TELEGRAM_BOT_TOKEN=') {
                $lines += "TELEGRAM_BOT_TOKEN=$Token"
                $replaced = $true
            } elseif ($trimmed -ne '') {
                $lines += $trimmed
            }
        }
    }
    if (-not $replaced) { $lines += "TELEGRAM_BOT_TOKEN=$Token" }
    return ($lines -join "`n") + "`n"
}

# ACCESS.md 스키마와 동일: dmPolicy + allowFrom(숫자 ID 문자열 배열).
function New-AccessJsonObject {
    param([Parameter(Mandatory)][string]$UserId)
    return [ordered]@{
        dmPolicy  = 'allowlist'
        allowFrom = @("$UserId")
    }
}

# Telegram getUpdates 응답(파싱된 객체)에서 /start 를 보낸 개인 채팅(private chat) 의
# 발신자 numeric id 를 고른다. 그룹/채널 메시지는 무시. 못 찾으면 $null.
function Select-PrivateChatSenderId {
    param($UpdatesResponse)
    if (-not $UpdatesResponse -or -not $UpdatesResponse.result) { return $null }
    foreach ($update in $UpdatesResponse.result) {
        $msg = $update.message
        if (-not $msg) { continue }
        if ($msg.chat -and $msg.chat.type -eq 'private' -and $msg.from -and $msg.from.id) {
            return "$($msg.from.id)"
        }
    }
    return $null
}

function Get-TelegramApiBase {
    param([string]$Override)
    if ($Override -and $Override.Trim()) { return $Override.TrimEnd('/') }
    return 'https://api.telegram.org'
}

function Invoke-TelegramGetMe {
    param([Parameter(Mandatory)][string]$Token, [string]$ApiBase)
    $base = Get-TelegramApiBase -Override $ApiBase
    return Invoke-RestMethod -Uri "$base/bot$Token/getMe" -Method Get
}

function Invoke-TelegramGetUpdates {
    param(
        [Parameter(Mandatory)][string]$Token,
        [string]$ApiBase,
        [int]$Offset = 0,
        [int]$TimeoutSec = 2
    )
    $base = Get-TelegramApiBase -Override $ApiBase
    $uri = "$base/bot$Token/getUpdates?timeout=$TimeoutSec&offset=$Offset"
    return Invoke-RestMethod -Uri $uri -Method Get
}

function Invoke-TelegramSendMessage {
    param(
        [Parameter(Mandatory)][string]$Token,
        [string]$ApiBase,
        [Parameter(Mandatory)][string]$ChatId,
        [Parameter(Mandatory)][string]$Text
    )
    $base = Get-TelegramApiBase -Override $ApiBase
    $uri = "$base/bot$Token/sendMessage"
    $body = @{ chat_id = $ChatId; text = $Text } | ConvertTo-Json -Compress
    return Invoke-RestMethod -Uri $uri -Method Post -ContentType 'application/json; charset=utf-8' -Body $body
}
