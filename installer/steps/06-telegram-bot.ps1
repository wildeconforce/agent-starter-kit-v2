<#
.SYNOPSIS
  6단계: 텔레그램 봇 연결. BotFather 안내 → 토큰 검증(getMe) → .env 저장 →
  /start 자동 페어링(getUpdates 폴링 → access.json 에 allowFrom 기록) → 확인 메시지 전송.

  토큰은 어떤 Write-Host / 로그에도 원문으로 찍히지 않는다(Protect-Secret 로만 표시).
  -ApiBase 로 텔레그램 API 베이스 URL을 바꿀 수 있다 — 테스트에서는 절대 실제
  api.telegram.org 를 호출하지 않고 이 파라미터로 로컬 가짜 서버를 가리킨다.
#>
param(
    [string]$BotToken,
    [string]$ApiBase,
    [int]$MaxWaitSec = 120,
    [int]$PollTimeoutSec = 25,
    [string]$AskHome,
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

if (-not $AskHome) { $AskHome = Get-AskHome }
$stateDir = Join-Path $AskHome '.claude\channels\telegram'
$envPath = Join-Path $stateDir '.env'
$accessPath = Join-Path $stateDir 'access.json'

function Test-TelegramAlreadyPaired {
    if (-not (Test-Path $envPath) -or -not (Test-Path $accessPath)) { return $false }
    $envContent = Get-Content $envPath -Raw -ErrorAction SilentlyContinue
    if ($envContent -notmatch 'TELEGRAM_BOT_TOKEN=\S') { return $false }
    try {
        $access = Get-Content $accessPath -Raw | ConvertFrom-Json
        return [bool]($access.allowFrom -and $access.allowFrom.Count -gt 0)
    } catch { return $false }
}

if (Test-TelegramAlreadyPaired) {
    Write-StepLog -Message '텔레그램 봇 이미 연결 + 페어링 완료됨 — 건너뜀' -DryRun:$DryRun
    exit 0
}

Write-StepLog -Message '텔레그램 봇 만들기:' -DryRun:$DryRun
Write-StepLog -Message '  1) 텔레그램에서 @BotFather 열고 /newbot 전송' -DryRun:$DryRun
Write-StepLog -Message '  2) 봇 이름(아무거나) → 봇 아이디(bot 으로 끝나야 함) 입력' -DryRun:$DryRun
Write-StepLog -Message '  3) 받은 토큰(숫자:영문조합)을 여기에 붙여넣기' -DryRun:$DryRun

if (-not $BotToken) {
    if ($DryRun) {
        Write-StepLog -Message '(토큰 미입력 — dry-run 이라 검증/저장 단계는 생략)' -DryRun
        exit 0
    }
    $secure = Read-Host -Prompt '봇 토큰 붙여넣기' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { $BotToken = [Runtime.InteropServices.Marshal]::PtrToStringUni($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

if (-not $BotToken) {
    Write-Error '봇 토큰이 없습니다'
    exit 1
}

if ($DryRun) {
    Write-StepLog -Message "실행 예정: getMe 로 토큰 검증 (토큰: $(Protect-Secret $BotToken))" -DryRun
    Write-StepLog -Message "실행 예정: $envPath 에 TELEGRAM_BOT_TOKEN 저장" -DryRun
    Write-StepLog -Message "실행 예정: /start 수신 대기 후 $accessPath 에 allowFrom 기록" -DryRun
    exit 0
}

Write-StepLog -Message '토큰 검증 중...'
try {
    $me = Invoke-TelegramGetMe -Token $BotToken -ApiBase $ApiBase
} catch {
    Write-Error "토큰 검증 실패 — 토큰이 올바른지 확인하세요 ($($_.Exception.Message))"
    exit 1
}
if (-not $me.ok) {
    Write-Error '토큰이 올바르지 않습니다 (getMe 응답에 ok:false)'
    exit 1
}
Write-StepLog -Message "토큰 확인됨 — 봇: @$($me.result.username)"

New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
$existing = Get-Content $envPath -Raw -ErrorAction SilentlyContinue
$envContent = New-EnvFileContent -Token $BotToken -ExistingContent $existing
Set-Utf8NoBomFile -Path $envPath -Content $envContent
Write-StepLog -Message '.env 저장 완료 (토큰 원문은 로그에 남기지 않음)'

Write-StepLog -Message "텔레그램에서 방금 만든 봇에게 /start 를 보내세요 (최대 ${MaxWaitSec}초 대기)"
$deadline = (Get-Date).AddSeconds($MaxWaitSec)
$offset = 0
$senderId = $null
while ((Get-Date) -lt $deadline) {
    try {
        $updates = Invoke-TelegramGetUpdates -Token $BotToken -ApiBase $ApiBase -Offset $offset -TimeoutSec $PollTimeoutSec
    } catch {
        Start-Sleep -Seconds 2
        continue
    }
    if ($updates.result -and $updates.result.Count -gt 0) {
        $offset = ($updates.result | ForEach-Object { $_.update_id } | Measure-Object -Maximum).Maximum + 1
        $senderId = Select-PrivateChatSenderId -UpdatesResponse $updates
        if ($senderId) { break }
    } else {
        Start-Sleep -Seconds 1
    }
}

if (-not $senderId) {
    Write-Error "/start 수신 못 함 — ${MaxWaitSec}초 안에 메시지가 안 왔습니다. 다시 시도하세요."
    exit 1
}

$access = New-AccessJsonObject -UserId $senderId
Set-Utf8NoBomFile -Path $accessPath -Content ($access | ConvertTo-Json -Depth 5)
Write-StepLog -Message "페어링 완료 — user id 등록됨, dmPolicy=allowlist 로 낯선 사람 차단"

try {
    Invoke-TelegramSendMessage -Token $BotToken -ApiBase $ApiBase -ChatId $senderId `
        -Text '✅ 연결 완료! 이제 이 텔레그램으로 에이전트에게 말을 걸 수 있어요.' | Out-Null
} catch {
    Write-StepLog -Message '(확인 메시지 전송은 실패했지만 페어링 자체는 완료됨)'
}
Write-StepLog -Message '텔레그램 봇 연결 완료'
