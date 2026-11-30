<#
.SYNOPSIS
  6단계: 텔레그램 봇 연결. BotFather 안내 → 토큰 검증(getMe) → .env 저장 →
  확인 코드 기반 페어링(getUpdates 폴링 → 등록 "대기" → GUI 확인 후 access.json 기록) →
  확인 메시지 전송.

  토큰은 어떤 Write-Host / 로그에도 원문으로 찍히지 않는다(명령줄 인자로도 받지 않음 —
  -BotToken 이 비어 있으면 ASK_BOT_TOKEN 환경변수를 1회용으로 읽고 지운다. 1-2 수정).
  -ApiBase 로 텔레그램 API 베이스 URL을 바꿀 수 있지만 127.0.0.1/localhost 만 허용된다
  (1-6 수정) — 테스트에서는 이 파라미터로 로컬 가짜 서버를 가리킨다.

  두 단계로 나뉜다(1-1 수정 — "먼저 말 건 사람"이 아니라 "확인 코드를 보낸 사람"만,
  그리고 그 사람을 사용자가 직접 확인한 뒤에만 주인으로 등록):
    1) 기본 호출: 토큰 검증 + 6자리 코드 발급 + 코드를 보낸 사람 찾기 →
       pending-pairing.json 에 "대기" 상태로만 적어두고 끝(##ASK:PAIRING_FOUND 마커 출력).
    2) -ConfirmPairing / -RejectPairing: GUI 가 사용자에게 "○○님을 등록할까요?"를 물어본
       뒤 그 결과로 호출 — 승인이면 access.json 에 실제로 기록, 거절이면 대기 파일 삭제.
#>
param(
    [string]$BotToken,
    [string]$ApiBase,
    [int]$MaxWaitSec = 120,
    [int]$PollTimeoutSec = 25,
    [string]$AskHome,
    [switch]$ConfirmPairing,
    [switch]$RejectPairing,
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

# 토큰을 명령줄 인자로 받지 않고 환경변수로 받는다 — 프로세스 생성 감사(이벤트 4688)나
# 같은 사용자 권한의 다른 프로그램이 명령줄에서 토큰을 읽을 수 없게(1-2 수정).
if (-not $BotToken -and $env:ASK_BOT_TOKEN) {
    $BotToken = $env:ASK_BOT_TOKEN
    Remove-Item Env:\ASK_BOT_TOKEN -ErrorAction SilentlyContinue
}

if (-not $AskHome) { $AskHome = Get-AskHome }
$stateDir = Join-Path $AskHome '.claude\channels\telegram'
$envPath = Join-Path $stateDir '.env'
$accessPath = Join-Path $stateDir 'access.json'
$pendingPath = Join-Path $stateDir 'pending-pairing.json'

if ($ApiBase -and -not (Test-ApiBaseAllowed -Override $ApiBase)) {
    Write-Error '-ApiBase 는 http://127.0.0.1 또는 http://localhost 형태(테스트용 로컬 서버)만 허용됩니다'
    exit 1
}

# ---------- 2단계: 사용자가 GUI 에서 등록을 확인/거절한 뒤의 후처리 ----------
if ($ConfirmPairing) {
    if (-not (Test-Path $pendingPath)) {
        Write-Error '대기 중인 페어링 요청이 없습니다 — 코드 받기부터 다시 시도하세요'
        exit 1
    }
    $pending = Get-Content $pendingPath -Raw | ConvertFrom-Json
    New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
    $access = Merge-AccessJsonAllowFrom -Path $accessPath -UserId "$($pending.id)"
    Set-Utf8NoBomFile -Path $accessPath -Content ($access | ConvertTo-Json -Depth 5)
    Remove-Item $pendingPath -Force -ErrorAction SilentlyContinue
    Write-StepLog -Message '페어링 완료 — user id 등록됨, dmPolicy=allowlist 로 낯선 사람 차단'
    if ($BotToken -and $BotToken -match '^\d{6,12}:[A-Za-z0-9_-]{30,50}$') {
        try {
            Invoke-TelegramSendMessage -Token $BotToken -ApiBase $ApiBase -ChatId "$($pending.id)" `
                -Text '✅ 연결 완료! 이제 이 텔레그램으로 에이전트에게 말을 걸 수 있어요.' | Out-Null
        } catch {
            Write-StepLog -Message '(확인 메시지 전송은 실패했지만 페어링 자체는 완료됨)'
        }
    }
    Write-Host '##ASK:PAIRED'
    exit 0
}

if ($RejectPairing) {
    Remove-Item $pendingPath -Force -ErrorAction SilentlyContinue
    Write-StepLog -Message '등록을 거절했습니다 — 코드 받기부터 다시 시도하세요'
    Write-Host '##ASK:PAIRING_REJECTED'
    exit 0
}

# ---------- 1단계: 토큰 검증 + 코드 발급 + 코드 보낸 사람 찾기 ----------

function Test-TelegramAlreadyPaired {
    param([string]$CurrentToken)
    if (-not (Test-Path $envPath) -or -not (Test-Path $accessPath)) { return $false }
    $envContent = Get-Content $envPath -Raw -ErrorAction SilentlyContinue
    if ($envContent -notmatch 'TELEGRAM_BOT_TOKEN=(\S+)') { return $false }
    $storedToken = $Matches[1]
    # 1-7 수정: 토큰이 바뀌었으면(=다른 봇) 이미 페어링된 걸로 치지 않고 다시 페어링한다.
    if ($CurrentToken -and $storedToken -ne $CurrentToken) { return $false }
    try {
        $access = Get-Content $accessPath -Raw | ConvertFrom-Json
        return [bool]($access.allowFrom -and $access.allowFrom.Count -gt 0)
    } catch { return $false }
}

if (Test-TelegramAlreadyPaired -CurrentToken $BotToken) {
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

# 1-3 수정: 네트워크 호출 전에 형식부터 검사 — 줄바꿈이 섞인 값이 .env 에 다른 줄을
# 끼워넣는 것도 여기서 막힌다.
if ($BotToken -notmatch '^\d{6,12}:[A-Za-z0-9_-]{30,50}$') {
    Write-Error '토큰 형식이 올바르지 않습니다'
    exit 1
}

if ($DryRun) {
    Write-StepLog -Message "실행 예정: getMe 로 토큰 검증 (토큰: $(Protect-Secret $BotToken))" -DryRun
    Write-StepLog -Message "실행 예정: $envPath 에 TELEGRAM_BOT_TOKEN 저장" -DryRun
    Write-StepLog -Message "실행 예정: 확인 코드 발급 → 코드를 보낸 사람을 찾아 사용자 확인 후 $accessPath 에 allowFrom 기록" -DryRun
    exit 0
}

Write-StepLog -Message '토큰 검증 중...'
try {
    $me = Invoke-TelegramGetMe -Token $BotToken -ApiBase $ApiBase
} catch {
    $status = Get-HttpStatusCode -Exception $_.Exception
    Write-Error "토큰 검증 실패 — 토큰이 올바른지 확인하세요 (상태코드: $status)"
    exit 1
}
if (-not $me.ok) {
    Write-Error '토큰이 올바르지 않습니다 (getMe 응답에 ok:false)'
    exit 1
}
Write-StepLog -Message "토큰 확인됨 — 봇: @$($me.result.username)"
Write-Host "##ASK:TOKEN_OK $($me.result.username)"

New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
Protect-StateDirectory -Path $stateDir
$existing = Get-Content $envPath -Raw -ErrorAction SilentlyContinue
$envContent = New-EnvFileContent -Token $BotToken -ExistingContent $existing
Set-Utf8NoBomFile -Path $envPath -Content $envContent
Write-StepLog -Message '.env 저장 완료 (토큰 원문은 로그에 남기지 않음)'

# 1-1 수정: 폴링 전에 밀린 업데이트를 버리고, 이후 "이 시각 이후 + 이 코드를 포함한" 메시지만 받는다.
$offset = Get-TelegramBacklogOffset -Token $BotToken -ApiBase $ApiBase
$startedAtUnix = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$code = New-PairingCode
Write-StepLog -Message "텔레그램에서 방금 만든 봇에게 다음 숫자를 보내세요: $code (최대 ${MaxWaitSec}초 대기)"
Write-Host "##ASK:PAIRING_CODE $code"

$deadline = (Get-Date).AddSeconds($MaxWaitSec)
$sender = $null
while ((Get-Date) -lt $deadline) {
    try {
        $updates = Invoke-TelegramGetUpdates -Token $BotToken -ApiBase $ApiBase -Offset $offset -TimeoutSec $PollTimeoutSec
    } catch {
        # 1-8 수정: 이미 켜져 있는 에이전트가 같은 토큰으로 폴링 중이면 409 Conflict —
        # 그냥 재시도하며 시간을 날리지 말고 바로 명확한 안내로 멈춘다.
        $status = Get-HttpStatusCode -Exception $_.Exception
        if ($status -eq 409) {
            Write-Error '에이전트가 켜져 있으면 끄고 다시 시도하세요 (같은 봇 토큰으로 이미 폴링 중입니다 — 409 Conflict)'
            exit 1
        }
        Start-Sleep -Seconds 2
        continue
    }
    if ($updates.result -and $updates.result.Count -gt 0) {
        $offset = [int64](($updates.result | ForEach-Object { [int64]$_.update_id } | Measure-Object -Maximum).Maximum) + 1
        $sender = Select-PairingSender -UpdatesResponse $updates -Code $code -StartedAtUnix $startedAtUnix
        if ($sender) { break }
    } else {
        Start-Sleep -Seconds 1
    }
}

# 코드 메시지를 텔레그램 쪽에서 "읽음" 처리 — 안 하면 에이전트가 켜질 때 그 숫자를 첫 메시지로
# 받아 "이 숫자 뭐예요?"라고 답하던 문제(애저 실기 시험 11-30).
if ($sender) {
    try { Invoke-TelegramGetUpdates -Token $BotToken -ApiBase $ApiBase -Offset $offset -TimeoutSec 0 | Out-Null } catch {}
}

if (-not $sender) {
    Write-Error "코드를 받지 못함 — ${MaxWaitSec}초 안에 올바른 메시지가 안 왔습니다. 다시 시도하세요."
    exit 1
}

$pendingObj = [ordered]@{
    id        = "$($sender.id)"
    username  = "$($sender.username)"
    firstName = "$($sender.first_name)"
    foundAt   = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
}
Set-Utf8NoBomFile -Path $pendingPath -Content ($pendingObj | ConvertTo-Json -Depth 5)

$displayName = if ($sender.username) { "$($sender.first_name) (@$($sender.username))" } else { "$($sender.first_name) (id: $($sender.id))" }
Write-StepLog -Message "$displayName 님이 코드를 보냈습니다 — 이 사람을 주인으로 등록할지 확인해 주세요"
Write-Host "##ASK:PAIRING_FOUND $($sender.id) $displayName"
exit 0
