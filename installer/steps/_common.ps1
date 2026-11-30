<#
.SYNOPSIS
  에이전트 스타터팩 v2 설치기 — 공용 헬퍼. 모든 단계 스크립트가 dot-source 함.

  순수 함수(네트워크/파일 I/O 없음)와 얇은 I/O 래퍼를 분리해둔다 — 순수 함수는
  tests/ 에서 네트워크 없이 바로 단위 테스트한다 (ponytail: 가장 작은 테스트 가능 단위).
#>

# 구형 Windows 10 의 PowerShell 5.1 은 기본 TLS 가 낮아 https 연결이 실패할 수 있다(2-4 수정).
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

# 설치 화면이 자식 프로세스 출력을 UTF-8 로 읽는다 — 영어 윈도우(코드페이지 437)에서 한글이 ?? 로 깨지던 문제(애저 실기 시험 11-30).
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch {}

# ASK_HOME 환경변수로 테스트용 가짜 홈을 덮어쓸 수 있게 한다 — 단 ASK_TEST_MODE=1 일 때만.
# (1-6 수정: 배포본에 남은 ASK_HOME 값 때문에 실제 설치에서 토큰 저장 위치가 바뀌면 안 됨)
function Get-AskHome {
    if ($env:ASK_TEST_MODE -eq '1' -and $env:ASK_HOME -and $env:ASK_HOME.Trim()) { return $env:ASK_HOME }
    return $env:USERPROFILE
}

# 바탕화면/시작프로그램 폴더는 OneDrive 리다이렉션 등으로 %USERPROFILE%\Desktop 과 다를 수
# 있어 실제 실행에서는 .NET 특수폴더 API 를 쓴다(4-5 수정). 테스트가 넘긴 가짜 AskHome(진짜
# USERPROFILE 과 다른 값)이면 그 아래 가짜 하위폴더를 써서 진짜 바탕화면/시작프로그램 폴더를
# 절대 건드리지 않는다.
function Get-AskDesktop {
    param([string]$AskHome)
    if (-not $AskHome) { $AskHome = Get-AskHome }
    if ($AskHome -ne $env:USERPROFILE) { return (Join-Path $AskHome 'Desktop') }
    return [Environment]::GetFolderPath('Desktop')
}

function Get-AskStartupFolder {
    param([string]$AskHome)
    if (-not $AskHome) { $AskHome = Get-AskHome }
    if ($AskHome -ne $env:USERPROFILE) { return (Join-Path $AskHome 'Startup') }
    return [Environment]::GetFolderPath('Startup')
}

# 실행기(start-agent.cmd)는 에이전트가 쓸 수 있는 작업 폴더 밖에 있어야 한다(4-1 수정).
# %LOCALAPPDATA% 상당 위치를 쓰고, 가짜 AskHome 이면 그 아래로.
function Get-AskLocalAppData {
    param([string]$AskHome)
    if (-not $AskHome) { $AskHome = Get-AskHome }
    if ($AskHome -ne $env:USERPROFILE) { return (Join-Path $AskHome 'AppData\Local') }
    return $env:LOCALAPPDATA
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

function Test-WingetAvailable {
    return (Test-CommandExists -Name 'winget')
}

# winget 설치는 현재 프로세스의 PATH 를 갱신하지 않는다 — 설치 직후 명령을 못 찾아서
# 다음 단계가 괜히 실패하거나 폴백이 또 도는 문제(2-2 수정). 설치 성공 뒤 매번 호출.
function Update-SessionPath {
    $parts = @(
        [Environment]::GetEnvironmentVariable('Path', 'Machine')
        [Environment]::GetEnvironmentVariable('Path', 'User')
        "$env:USERPROFILE\.local\bin"
        "$env:USERPROFILE\.bun\bin"
        "$env:LOCALAPPDATA\Programs\Microsoft VS Code\bin"
        "$env:ProgramFiles\Git\cmd"
    ) | Where-Object { $_ }
    $env:Path = ($parts -join ';')
}

# 클로드 공식 설치기는 ~/.local/bin 을 사용자 PATH 에 넣지 않는다("is not in your PATH" 경고)
# — 새 터미널에서 claude 를 못 찾고, 이 설치기도 매번 재설치하던 문제(애저 실기 시험 11-30).
# 순수 함수: 기존 PATH 문자열에 항목이 없으면 붙인 새 문자열, 이미 있으면 $null.
function Add-PathEntryString {
    param([string]$Current, [Parameter(Mandatory)][string]$Entry)
    $norm = { param($x) $x.Trim().TrimEnd('\').ToLowerInvariant() }
    $want = & $norm $Entry
    foreach ($part in ("$Current" -split ';')) {
        if ($part.Trim() -and (& $norm $part) -eq $want) { return $null }
    }
    if ([string]::IsNullOrWhiteSpace($Current)) { return $Entry }
    return ($Current.TrimEnd(';') + ';' + $Entry)
}

# 사용자 PATH(HKCU\Environment) 에 영구로 추가. %USERPROFILE% 같은 원문을 펼쳐 버리지 않게
# 레지스트리 값을 펼치지 않고 읽어 REG_EXPAND_SZ 로 다시 쓴다.
function Add-UserPathEntry {
    param([Parameter(Mandatory)][string]$Dir)
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    try {
        $raw = $key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $new = Add-PathEntryString -Current $raw -Entry $Dir
        if ($null -eq $new) { return $false }
        $key.SetValue('Path', $new, [Microsoft.Win32.RegistryValueKind]::ExpandString)
    } finally { $key.Close() }
    # 이미 떠 있는 탐색기·새 창이 바뀐 PATH 를 보게 알린다(실패해도 다음 로그온부터는 반영).
    try {
        Add-Type -Namespace AskNative -Name Env -MemberDefinition '[DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, UIntPtr w, string l, uint f, uint t, out UIntPtr r);' -ErrorAction SilentlyContinue
        $r = [UIntPtr]::Zero
        [AskNative.Env]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 2000, [ref]$r) | Out-Null
    } catch {}
    return $true
}

# 첫 실행 때 클로드가 묻는 화면들(글자색 고르기·보안 안내·"이 폴더를 신뢰하나요?" — 기본값이
# "아니오, 종료")을 미리 끝낸 상태로 만든다. 초보자가 Enter 만 눌러도 봇이 꺼지던 문제
# (애저 실기 시험 11-30). 순수 함수: 설정 객체를 받아 고친 객체를 돌려준다.
function Set-ClaudeFirstRunObject {
    param($Config, [Parameter(Mandatory)][string]$Workspace)
    if ($null -eq $Config) { $Config = [pscustomobject]@{} }
    $set = { param($obj, $name, $value) if ($obj.PSObject.Properties[$name]) { $obj.$name = $value } else { $obj | Add-Member -NotePropertyName $name -NotePropertyValue $value } }
    & $set $Config 'hasCompletedOnboarding' $true
    if (-not $Config.PSObject.Properties['theme']) { & $set $Config 'theme' 'dark' }
    if (-not $Config.PSObject.Properties['projects'] -or $null -eq $Config.projects) { & $set $Config 'projects' ([pscustomobject]@{}) }
    # 클로드는 윈도우 경로를 슬래시로 바꾼 문자열을 키로 쓴다(예: C:/Users/me/내-에이전트).
    $projKey = $Workspace.Replace('\', '/').TrimEnd('/')
    $proj = $Config.projects.PSObject.Properties[$projKey]
    if (-not $proj) { $Config.projects | Add-Member -NotePropertyName $projKey -NotePropertyValue ([pscustomobject]@{}); $proj = $Config.projects.PSObject.Properties[$projKey] }
    & $set $proj.Value 'hasTrustDialogAccepted' $true
    return $Config
}

function Set-ClaudeFirstRunDone {
    param([Parameter(Mandatory)][string]$ConfigPath, [Parameter(Mandatory)][string]$Workspace)
    $config = $null
    if (Test-Path $ConfigPath) {
        $text = [IO.File]::ReadAllText($ConfigPath)
        if ($text.Trim()) { $config = $text | ConvertFrom-Json }
        # 혹시 몰라 원본을 한 번만 남겨 둔다(덮어쓰지 않음).
        $backup = "$ConfigPath.ask-backup"
        if (-not (Test-Path $backup)) { Copy-Item $ConfigPath $backup }
    }
    $config = Set-ClaudeFirstRunObject -Config $config -Workspace $Workspace
    Set-Utf8NoBomFile -Path $ConfigPath -Content ($config | ConvertTo-Json -Depth 100)
}

# 로그에 토큰 원문이 절대 안 찍히게 — 앞 6글자만 보이고 나머지는 마스킹.
function Protect-Secret {
    param([Parameter(Mandatory)][string]$Secret)
    if ($Secret.Length -le 6) { return '******' }
    return ($Secret.Substring(0, 6) + ('*' * 10))
}

# .env / access.json 이 들어있는 폴더 권한을 현재 사용자 + SYSTEM 으로 좁힌다(1-4 수정).
# 실패해도(FAT 포맷, 권한 부족 등) 설치를 막지 않는다 — 최선 노력.
function Protect-StateDirectory {
    param([Parameter(Mandatory)][string]$Path)
    try {
        & icacls $Path /inheritance:r /grant:r "$($env:USERNAME):(OI)(CI)F" "SYSTEM:(OI)(CI)F" 2>&1 | Out-Null
    } catch {}
}

# 예외에서 HTTP 상태 코드만 뽑는다 — 예외 메시지 전체를 찍으면 바인딩 실패 같은 경우
# 토큰이 든 URL 이 섞여 나올 수 있다(1-5 수정).
function Get-HttpStatusCode {
    param($Exception)
    try {
        if (-not $Exception.Response) { return $null }
        return [int]$Exception.Response.StatusCode
    } catch { return $null }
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

# ACCESS.md 스키마와 동일: dmPolicy + allowFrom(숫자 ID 문자열 배열). 순수 함수(새 객체).
function New-AccessJsonObject {
    param([Parameter(Mandatory)][string]$UserId)
    return [ordered]@{
        dmPolicy  = 'allowlist'
        allowFrom = @("$UserId")
    }
}

# 기존 access.json 이 있으면 dmPolicy/allowFrom 두 필드만 바꾸고 나머지(예: 그룹 설정)는
# 그대로 보존한다(1-7 수정: 예전엔 통째로 덮어써서 다른 설정이 사라졌다).
function Merge-AccessJsonAllowFrom {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$UserId
    )
    $merged = [ordered]@{}
    if (Test-Path $Path) {
        try {
            $existing = Get-Content $Path -Raw | ConvertFrom-Json
            foreach ($prop in $existing.PSObject.Properties) { $merged[$prop.Name] = $prop.Value }
        } catch {}
    }
    $merged['dmPolicy'] = 'allowlist'
    $merged['allowFrom'] = @("$UserId")
    return $merged
}

# 6자리 확인 코드 — 페어링 때 "먼저 말 건 사람"이 아니라 "이 코드를 보낸 사람"만 주인으로
# 등록하기 위한 공유 비밀(1-1 수정).
function New-PairingCode {
    return ('{0:D6}' -f (Get-Random -Maximum 1000000))
}

# getUpdates 응답에서 "진짜 주인"의 메시지를 고른다. 전부 맞아야 함(1-1 수정):
#   - 개인 대화(그룹/채널 아님), 상대가 나 자신(= chat.id == from.id)
#   - 봇 계정 아님
#   - 설치기가 폴링을 시작한 시각 이후에 온 메시지(지난 업데이트 제외)
#   - 본문에 설치기가 화면에 보여준 확인 코드가 포함됨
function Select-PairingSender {
    param(
        $UpdatesResponse,
        [Parameter(Mandatory)][string]$Code,
        [Parameter(Mandatory)][int64]$StartedAtUnix
    )
    if (-not $UpdatesResponse -or -not $UpdatesResponse.result) { return $null }
    foreach ($update in $UpdatesResponse.result) {
        $msg = $update.message
        if (-not $msg -or -not $msg.chat -or -not $msg.from) { continue }
        if ($msg.chat.type -ne 'private') { continue }
        if ($msg.from.is_bot) { continue }
        if (-not $msg.from.id -or $msg.chat.id -ne $msg.from.id) { continue }
        if (-not $msg.date -or [int64]$msg.date -lt $StartedAtUnix) { continue }
        $text = "$($msg.text)".Trim()
        if ($text -notmatch "(^|\s)$([regex]::Escape($Code))(\s|$)") { continue }
        return $msg.from
    }
    return $null
}

function Get-TelegramApiBase {
    param([string]$Override)
    if ($Override -and $Override.Trim()) { return $Override.TrimEnd('/') }
    return 'https://api.telegram.org'
}

# -ApiBase 는 로컬 가짜 서버(테스트)만 가리킬 수 있어야 한다 — 그렇지 않으면 토큰을 임의
# 서버로 보내는 통로가 된다(1-6 수정).
function Test-ApiBaseAllowed {
    param([string]$Override)
    if (-not $Override -or -not $Override.Trim()) { return $true }
    return [bool]($Override.TrimEnd('/') -match '^https?://(127\.0\.0\.1|localhost)(:\d+)?$')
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

# 폴링을 시작하기 전에 밀린 업데이트(최대 24시간치)를 전부 버린다 — offset=-1 로 "마지막
# 한 건"만 받아 그 update_id+1 을 다음 offset 으로 쓰면 그 이전 것들은 텔레그램 서버에서
# ack 처리돼 다시 오지 않는다(1-1 수정: 예전엔 offset=0 으로 시작해 지난 메시지를 그대로 받았다).
function Get-TelegramBacklogOffset {
    param([Parameter(Mandatory)][string]$Token, [string]$ApiBase)
    try {
        $resp = Invoke-TelegramGetUpdates -Token $Token -ApiBase $ApiBase -Offset -1 -TimeoutSec 0
    } catch {
        return 0
    }
    if ($resp.result -and $resp.result.Count -gt 0) {
        return ([int64]$resp.result[-1].update_id + 1)
    }
    return 0
}

# GUI 가 백그라운드 Job 의 줄 출력에서 "##ASK_EXIT=<n>" 마커를 찾아 마지막 값을 돌려준다
# (7-1 수정: Job.State 는 자식 powershell 이 0 이 아닌 코드로 끝나도 'Completed' 라서
# 성공 여부를 판정할 수 없다 — 종료코드를 별도 줄로 내보내 그것으로 판정한다). 순수 함수라
# WinForms 없이도 테스트할 수 있다.
function Get-AskExitCodeFromLines {
    param([string[]]$Lines)
    $code = $null
    foreach ($line in $Lines) {
        if ("$line" -match '^##ASK_EXIT=(-?\d+)$') { $code = [int]$Matches[1] }
    }
    return $code
}
