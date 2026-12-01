<#
.SYNOPSIS
  에이전트 스타터팩 v2 — 초보자용 설치 마법사(WinForms). installer/steps/ 와
  installer/install.ps1 을 그대로 호출만 한다 — 로직은 전부 PowerShell 단계
  스크립트에 있고 이 GUI 는 껍데기(ponytail: 새 의존성 없이 .NET WinForms 재사용).

  페이지: 시작 → 설치 진행(로그) → 클로드 로그인 → 텔레그램 봇 만들기 →
         확인 코드 보내기(자동 페어링 + 등록 확인) → 목적별 작업 팩 → 완료.

  실행: powershell -NoProfile -ExecutionPolicy Bypass -File gui.ps1
  (팩 관리로 바로 열기: exe 는 -Packs 인자. 소스 직접 실행은 항상 처음 페이지부터.)
#>

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# exe 로 빌드될 때는 build-exe.ps1 이 만든 부트스트랩 블록이 이 변수들을 먼저 설정해둔다
# (압축 해제된 위치, -Packs 로 열었는지). 소스에서 바로 실행할 때는 여기서 옛날처럼 계산한다.
if (-not $installerRoot) { $installerRoot = Split-Path $PSScriptRoot -Parent }
if (-not $AskStartPage) { $AskStartPage = 'start' }
$stepsDir = Join-Path $installerRoot 'steps'
$installScript = Join-Path $installerRoot 'install.ps1'
. (Join-Path $stepsDir '_common.ps1')

$workspace = Join-Path (Get-AskHome) '내-에이전트'
$launcherPath = Join-Path (Join-Path (Get-AskLocalAppData) 'AgentStarterKit') 'start-agent.cmd'

# 목적별 작업 팩 카탈로그 — 2차 보안점검 6.1 수정: 화면도 10-packs.ps1 이 실제 설치에 쓰는
# 바로 그 함수(Get-PacksCatalog, 같은 기본 출처)로 그린다 — 원격이 유효하면 원격, 실패/변조
# 시엔 exe 안의 폴백(Test-PacksCatalogValid 가 양쪽 다 거친다). 화면과 설치가 다른 카탈로그를
# 보는 사고를 원천적으로 없앤다. 네트워크가 없거나 느려도 Get-PacksCatalog 자체가 폴백으로
# 떨어지므로 화면이 비는 일은 없다.
$packsFallbackPath = Join-Path $installerRoot 'templates\packs-fallback.json'
$packsCatalog = @()
try { $packsCatalog = @(Get-PacksCatalog -Source $ASK_PACKS_MARKETPLACE_SOURCE_DEFAULT -FallbackPath $packsFallbackPath) } catch { $packsCatalog = @() }
if ($packsCatalog.Count -eq 0) {
    try { if (Test-Path $packsFallbackPath) { $packsCatalog = @(ConvertFrom-PacksJsonText -Json (Get-Content $packsFallbackPath -Raw)) } } catch {}
}

# 3.3 수정: 체크 상태의 1순위 출처는 "지금 실제로 설치돼 있는 팩"(claude plugin list --json)
# 이다 — 텔레그램으로 설치/삭제한 팩이 packs-selected.json 과 어긋나 있어도 화면이 실제
# 상태를 보여주고, "선택한 대로 설치"를 눌렀을 때 그 어긋남 때문에 멀쩡한 팩이 제거되는
# 사고를 막는다. packs-selected.json 은 claude 를 못 찾는 드문 경우의 보조 출처로만 남긴다.
Update-SessionPath
$packsInstalledIds = @()
try {
    $pluginJson = & claude plugin list --json 2>$null
    if ($pluginJson) {
        # 외부 프로세스 출력은 줄 배열로 캡처된다 — ConvertFrom-Json 의 -InputObject 는 배열을
        # 못 받으므로(이 저장소에서 실측) 파이프로 넘겨 여러 줄을 한 JSON 문서로 합쳐 파싱한다.
        $packsInstalledIds = @([Array]($pluginJson | ConvertFrom-Json) | ForEach-Object { ("$($_.id)" -split '@')[0] })
    }
} catch {}
$packsExistingSelection = @()
try {
    $packsSelectionPath = Join-Path (Get-AskHome) '.claude\packs-selected.json'
    if (Test-Path $packsSelectionPath) { $packsExistingSelection = ConvertFrom-PacksJsonText -Json (Get-Content $packsSelectionPath -Raw) }
} catch {}

# ---------- 7-1 수정: 종료코드 판정 로직을 함수로 빼서 창 없이도 테스트할 수 있게 ----------
# (Get-AskExitCodeFromLines 는 installer/steps/_common.ps1 에 있음 — tests/common.Tests.ps1 에서
# 직접 단위 테스트됨)

# ---------- 공용: 폼 ----------
$form = New-Object System.Windows.Forms.Form
$form.Text = '에이전트 스타터팩 v2'
$form.Size = New-Object System.Drawing.Size(620, 460)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.Font = New-Object System.Drawing.Font('맑은 고딕', 10)

$titleLabel = New-Object System.Windows.Forms.Label
$titleLabel.Location = New-Object System.Drawing.Point(20, 15)
$titleLabel.Size = New-Object System.Drawing.Size(580, 30)
$titleLabel.Font = New-Object System.Drawing.Font('맑은 고딕', 14, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($titleLabel)

$panels = @{}
function New-Page {
    param([string]$Key)
    $p = New-Object System.Windows.Forms.Panel
    $p.Location = New-Object System.Drawing.Point(20, 55)
    $p.Size = New-Object System.Drawing.Size(580, 330)
    $p.Visible = $false
    $form.Controls.Add($p)
    $panels[$Key] = $p
    return $p
}
function Show-Page {
    param([string]$Key, [string]$Title)
    foreach ($k in $panels.Keys) { $panels[$k].Visible = ($k -eq $Key) }
    $titleLabel.Text = $Title
}

# ---------- 백그라운드 작업 공용 폴러 ----------
# Start-Job 으로 돌리고 Timer 로 새 줄만 textbox 에 붙인다(폼이 멈추지 않게).
# ##ASK_EXIT=<n> 마커 줄은 화면에 보이지 않게 걸러내고 OnDone 에 종료코드로 넘긴다
# (7-1 수정: Job.State 는 자식 powershell 이 실패해도 'Completed' 라서 그것만으론
#  성공 여부를 알 수 없다).
# $seen 은 클로저가 아니라 해시테이블로 들고 다닌다(7-5 수정: GetNewClosure 가 캡처한
# 지역변수 갱신이 매 Tick 마다 반영되는지 이 PC에서 확실히 검증하지 못했으므로, 참조형에
# 담아 모호함을 없앤다).
function Start-Poller {
    param(
        [System.Management.Automation.Job]$Job,
        [System.Windows.Forms.TextBox]$LogBox,
        [scriptblock]$OnLine,
        [scriptblock]$OnDone
    )
    $state = @{ seen = 0; exitCode = $null; busy = $false }
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 400
    $timer.Add_Tick({
        # 확인창(MessageBox)이 떠 있는 동안에도 Tick 이 다시 들어온다 — 같은 줄을 또 처리해
        # 확인창이 수십 개 겹쳐 뜨던 문제(애저 실기 시험 11-30). 처리 중이면 건너뛰고,
        # 읽은 위치는 처리 전에 먼저 옮긴다.
        if ($state.busy) { return }
        $state.busy = $true
        try {
        $lines = @(Receive-Job -Job $Job -Keep)
        if ($lines.Count -gt $state.seen) {
            $new = $lines[$state.seen..($lines.Count - 1)]
            $state.seen = $lines.Count
            foreach ($line in $new) {
                $text = "$line"
                if ($text -match '^##ASK_EXIT=') { continue }
                if ($LogBox) { $LogBox.AppendText("$text`r`n") }
                if ($OnLine) { & $OnLine $text }
            }
            $code = Get-AskExitCodeFromLines -Lines $lines
            if ($null -ne $code) { $state.exitCode = $code }
        }
        if ($Job.State -in @('Completed', 'Failed', 'Stopped') -and $lines.Count -le $state.seen) {
            $timer.Stop()
            $timer.Dispose()
            if ($OnDone) { & $OnDone $Job $state.exitCode }
        }
        } finally { $state.busy = $false }
    }.GetNewClosure())
    $timer.Start()
    return $timer
}

# ================= 페이지 1: 시작 =================
$pStart = New-Page -Key 'start'
$lbl = New-Object System.Windows.Forms.Label
$lbl.Location = New-Object System.Drawing.Point(0, 0)
$lbl.Size = New-Object System.Drawing.Size(580, 220)
$lbl.Text = @"
클로드 구독(Pro/Max) 만 있으면 됩니다.
API 키 없이, 지금 쓰는 클로드 계정으로 로그인만 하면 끝.

이 설치기가 하는 일:
  1. Git, VS Code, Claude Code, Bun 설치 (이미 있으면 건너뜀)
  2. 클로드 로그인 (브라우저에서 본인 계정으로 — 비번은 설치기가 절대 안 받음)
  3. 텔레그램 봇 만들기 + 확인 코드로 연결
  4. 자동 시작 등록 (시작프로그램 바로가기, 관리자 권한 불필요)

중간에 창을 닫아도 다시 실행하면 이어서 진행됩니다.
"@
$pStart.Controls.Add($lbl)

$btnStart = New-Object System.Windows.Forms.Button
$btnStart.Text = '설치 시작'
$btnStart.Location = New-Object System.Drawing.Point(230, 260)
$btnStart.Size = New-Object System.Drawing.Size(120, 36)
$pStart.Controls.Add($btnStart)

# ================= 페이지 2: 설치 진행(로그) =================
$pLog = New-Page -Key 'log'
$logBox = New-Object System.Windows.Forms.TextBox
$logBox.Multiline = $true
$logBox.ReadOnly = $true
$logBox.ScrollBars = 'Vertical'
$logBox.Font = New-Object System.Drawing.Font('Consolas', 9)
$logBox.Location = New-Object System.Drawing.Point(0, 0)
$logBox.Size = New-Object System.Drawing.Size(580, 270)
$pLog.Controls.Add($logBox)

$btnLogNext = New-Object System.Windows.Forms.Button
$btnLogNext.Text = '다음'
$btnLogNext.Enabled = $false
$btnLogNext.Location = New-Object System.Drawing.Point(460, 285)
$btnLogNext.Size = New-Object System.Drawing.Size(120, 36)
$pLog.Controls.Add($btnLogNext)

$btnStart.Add_Click({
    Show-Page -Key 'log' -Title '1/6 — 기본 도구 설치 중...'
    $job = Start-Job -ScriptBlock {
        param($script)
        try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch {}
        & powershell -NoProfile -ExecutionPolicy Bypass -File $script -StepsOnly '01-git,02-vscode,03-claude-code,04-bun,07-telegram-plugin' 2>&1 |
            ForEach-Object { "$_" }
        "##ASK_EXIT=$LASTEXITCODE"
    } -ArgumentList $installScript
    $script:currentTimer = Start-Poller -Job $job -LogBox $logBox -OnDone {
        param($j, $exitCode)
        if ($exitCode -eq 0) {
            $btnLogNext.Enabled = $true
            $logBox.AppendText("`r`n[완료] 기본 도구 준비됨.`r`n")
        } else {
            $logBox.AppendText("`r`n[오류] 설치 중 문제가 생겼습니다 (종료코드 $exitCode). 위 로그를 확인한 뒤 창을 닫고 다시 실행하면 끝난 부분은 건너뛰고 이어서 진행됩니다.`r`n")
        }
    }
})

# ================= 페이지 3: 클로드 로그인 =================
$pLogin = New-Page -Key 'login'
$lblLogin = New-Object System.Windows.Forms.Label
$lblLogin.Location = New-Object System.Drawing.Point(0, 0)
$lblLogin.Size = New-Object System.Drawing.Size(580, 100)
$lblLogin.Text = "아래 버튼을 누르면 브라우저가 열립니다.`n본인 클로드 계정으로 로그인하세요.`n(이메일/비밀번호를 이 설치기가 직접 받는 일은 없습니다)"
$pLogin.Controls.Add($lblLogin)

$btnDoLogin = New-Object System.Windows.Forms.Button
$btnDoLogin.Text = '로그인 하기 (브라우저 열기)'
$btnDoLogin.Location = New-Object System.Drawing.Point(0, 110)
$btnDoLogin.Size = New-Object System.Drawing.Size(220, 36)
$pLogin.Controls.Add($btnDoLogin)

$lblLoginStatus = New-Object System.Windows.Forms.Label
$lblLoginStatus.Location = New-Object System.Drawing.Point(0, 160)
$lblLoginStatus.Size = New-Object System.Drawing.Size(560, 40)
$pLogin.Controls.Add($lblLoginStatus)

$btnCheckLogin = New-Object System.Windows.Forms.Button
$btnCheckLogin.Text = '로그인 확인'
$btnCheckLogin.Location = New-Object System.Drawing.Point(0, 210)
$btnCheckLogin.Size = New-Object System.Drawing.Size(140, 36)
$pLogin.Controls.Add($btnCheckLogin)

$btnLoginNext = New-Object System.Windows.Forms.Button
$btnLoginNext.Text = '다음'
$btnLoginNext.Enabled = $false
$btnLoginNext.Location = New-Object System.Drawing.Point(460, 285)
$btnLoginNext.Size = New-Object System.Drawing.Size(120, 36)
$pLogin.Controls.Add($btnLoginNext)

function Test-ClaudeLoggedInGui {
    # 설치 화면은 도구 설치 전에 켜져서 PATH 에 claude 가 없다 — 매번 새로 읽는다(애저 실기 시험 11-30).
    Update-SessionPath
    try {
        $json = & claude auth status --json 2>$null
        if (-not $json) { return $false }
        return [bool](($json | ConvertFrom-Json).loggedIn)
    } catch { return $false }
}

$btnLogNext.Add_Click({
    Show-Page -Key 'login' -Title '2/6 — 클로드 로그인'
    if (Test-ClaudeLoggedInGui) {
        $lblLoginStatus.Text = '이미 로그인돼 있습니다.'
        $btnLoginNext.Enabled = $true
    }
})
$btnDoLogin.Add_Click({
    Update-SessionPath
    Start-Process -FilePath 'claude' -ArgumentList 'auth login'
    $lblLoginStatus.Text = '브라우저에서 로그인 후 "로그인 확인"을 눌러주세요.'
})
$btnCheckLogin.Add_Click({
    if (Test-ClaudeLoggedInGui) {
        $lblLoginStatus.Text = '로그인 확인됨!'
        $btnLoginNext.Enabled = $true
    } else {
        $lblLoginStatus.Text = '아직 로그인이 안 된 것 같습니다. 브라우저를 확인해주세요.'
    }
})

# ================= 페이지 4+5: 텔레그램 봇 만들기 / 확인 코드 보내기 =================
$pTelegram = New-Page -Key 'telegram'
$lblTg = New-Object System.Windows.Forms.Label
$lblTg.Location = New-Object System.Drawing.Point(0, 0)
$lblTg.Size = New-Object System.Drawing.Size(580, 120)
$lblTg.Text = @"
1) 텔레그램 앱에서 @BotFather 를 열고 /newbot 전송
2) 봇 이름(아무거나) → 봇 아이디 입력(bot 으로 끝나야 함)
3) (선택, 권장) /setjoingroups → Disable 로 이 봇이 그룹에 못 들어오게 해두면 더 안전
4) 받은 토큰을 아래에 붙여넣기
"@
$pTelegram.Controls.Add($lblTg)

$btnOpenBotFather = New-Object System.Windows.Forms.Button
$btnOpenBotFather.Text = '@BotFather 열기'
$btnOpenBotFather.Location = New-Object System.Drawing.Point(0, 125)
$btnOpenBotFather.Size = New-Object System.Drawing.Size(150, 32)
$pTelegram.Controls.Add($btnOpenBotFather)

$tokenBox = New-Object System.Windows.Forms.TextBox
$tokenBox.Location = New-Object System.Drawing.Point(0, 168)
$tokenBox.Size = New-Object System.Drawing.Size(420, 28)
$tokenBox.UseSystemPasswordChar = $true
$pTelegram.Controls.Add($tokenBox)

$btnValidateToken = New-Object System.Windows.Forms.Button
$btnValidateToken.Text = '확인'
$btnValidateToken.Location = New-Object System.Drawing.Point(430, 166)
$btnValidateToken.Size = New-Object System.Drawing.Size(100, 30)
$pTelegram.Controls.Add($btnValidateToken)

$lblTgStatus = New-Object System.Windows.Forms.Label
$lblTgStatus.Location = New-Object System.Drawing.Point(0, 206)
$lblTgStatus.Size = New-Object System.Drawing.Size(560, 84)
$pTelegram.Controls.Add($lblTgStatus)

$btnTelegramNext = New-Object System.Windows.Forms.Button
$btnTelegramNext.Text = '다음'
$btnTelegramNext.Enabled = $false
$btnTelegramNext.Location = New-Object System.Drawing.Point(460, 285)
$btnTelegramNext.Size = New-Object System.Drawing.Size(120, 36)
$pTelegram.Controls.Add($btnTelegramNext)

$btnLoginNext.Add_Click({
    Show-Page -Key 'telegram' -Title '3/6 — 텔레그램 봇 연결'
})
$btnOpenBotFather.Add_Click({ Start-Process 'https://t.me/BotFather' })

$btnValidateToken.Add_Click({
    $token = $tokenBox.Text.Trim()
    if (-not $token) { $lblTgStatus.Text = '토큰을 붙여넣어 주세요.'; return }
    $btnValidateToken.Enabled = $false
    $lblTgStatus.Text = '검증 중...'
    # 1-2 수정: 토큰을 자식 프로세스의 명령줄 인자로 넘기지 않고 환경변수로 넘긴다.
    $script:tgJob = Start-Job -ScriptBlock {
        param($script, $tok)
        try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch {}
        $env:ASK_BOT_TOKEN = $tok
        & powershell -NoProfile -ExecutionPolicy Bypass -File $script -MaxWaitSec 180 2>&1 | ForEach-Object { "$_" }
        "##ASK_EXIT=$LASTEXITCODE"
    } -ArgumentList (Join-Path $stepsDir '06-telegram-bot.ps1'), $token
    $script:tgTimer = Start-Poller -Job $script:tgJob -LogBox $null -OnLine {
        param($text)
        if ($text -match '^##ASK:TOKEN_OK') {
            $lblTgStatus.Text = '토큰 확인됨. 코드를 받으면 알려드립니다...'
        }
        elseif ($text -match '^##ASK:PAIRING_CODE (\S+)') {
            $lblTgStatus.Text = "방금 만든 봇에게 이 숫자를 보내주세요: $($Matches[1])`n(최대 3분 기다립니다)"
        }
        elseif ($text -match '^##ASK:PAIRING_FOUND (\S+) (.+)$') {
            $pendingId = $Matches[1]
            $displayName = $Matches[2]
            $confirm = [System.Windows.Forms.MessageBox]::Show(
                "$displayName 님을 주인으로 등록할까요?`n(id: $pendingId)",
                '에이전트 스타터팩 v2', 'YesNo', 'Question')
            $decisionSwitch = if ($confirm -eq [System.Windows.Forms.DialogResult]::Yes) { '-ConfirmPairing' } else { '-RejectPairing' }
            $confirmJob = Start-Job -ScriptBlock {
                param($script, $tok, $switchArg)
                try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch {}
                $env:ASK_BOT_TOKEN = $tok
                & powershell -NoProfile -ExecutionPolicy Bypass -File $script $switchArg 2>&1 | ForEach-Object { "$_" }
            } -ArgumentList (Join-Path $stepsDir '06-telegram-bot.ps1'), $token, $decisionSwitch
            $confirmJob | Wait-Job | Out-Null
            $confirmOutText = (Receive-Job -Job $confirmJob | Out-String)
            Remove-Job $confirmJob -Force -ErrorAction SilentlyContinue
            if ($decisionSwitch -eq '-ConfirmPairing' -and $confirmOutText -match '##ASK:PAIRED') {
                $lblTgStatus.Text = '연결 완료!'
                $btnTelegramNext.Enabled = $true
            } else {
                $lblTgStatus.Text = '등록을 취소했습니다. "확인"을 다시 눌러 코드를 새로 받으세요.'
                $btnValidateToken.Enabled = $true
            }
        }
        elseif ($text -match '올바르지 않습니다') { $lblTgStatus.Text = '토큰이 올바르지 않습니다. 다시 확인해주세요.'; $btnValidateToken.Enabled = $true }
        elseif ($text -match '에이전트가 켜져 있으면') { $lblTgStatus.Text = '에이전트가 이미 켜져서 같은 토큰으로 돌고 있는 것 같습니다. 꺼두고 다시 시도하세요.'; $btnValidateToken.Enabled = $true }
    } -OnDone {
        param($j, $exitCode)
        $btnValidateToken.Enabled = $true
        if (-not $btnTelegramNext.Enabled -and $exitCode -ne 0) {
            $lblTgStatus.Text = "코드를 받지 못했습니다. 다시 눌러서 재시도하세요."
        }
    }
})

# ================= 페이지 5: 목적별 작업 팩 (잭 12-01 지시 — 핵심 차별점) =================
# installer/templates/packs-fallback.json 을 화면에 보여주고(기본 팩은 항상 체크+비활성화),
# 선택과 키 입력값은 10-packs.ps1 에 그대로 넘긴다 — 실제 설치/카탈로그 갱신은 그 단계가
# claude plugin marketplace 로 직접 한다.
$pPacks = New-Page -Key 'packs'
$lblPacksIntro = New-Object System.Windows.Forms.Label
$lblPacksIntro.Location = New-Object System.Drawing.Point(0, 0)
$lblPacksIntro.Size = New-Object System.Drawing.Size(580, 34)
$lblPacksIntro.Text = '무엇을 하고 싶으세요? 필요한 팩만 고르세요(기본 팩은 항상 켜져 있습니다).'
$pPacks.Controls.Add($lblPacksIntro)

$packsScroll = New-Object System.Windows.Forms.Panel
$packsScroll.Location = New-Object System.Drawing.Point(0, 36)
$packsScroll.Size = New-Object System.Drawing.Size(580, 160)
$packsScroll.AutoScroll = $true
$packsScroll.BorderStyle = 'FixedSingle'
$pPacks.Controls.Add($packsScroll)

$packsToolTip = New-Object System.Windows.Forms.ToolTip
$script:packCheckboxes = @{}
$script:packKeyBoxes = @{}
$script:packKeyUrls = @{}
$script:packKeyClearedByUser = @{}
$packsYPos = 6
foreach ($pack in $packsCatalog) {
    $cb = New-Object System.Windows.Forms.CheckBox
    $cb.Location = New-Object System.Drawing.Point(6, $packsYPos)
    $cb.Size = New-Object System.Drawing.Size(540, 20)
    $cb.Text = "$($pack.name) — $($pack.desc)"
    # 3.3 수정: 1순위 출처는 지금 실제로 설치된 목록(claude plugin list --json) — 텔레그램으로
    # 설치/삭제한 팩도 정확히 반영된다. packs-selected.json 은 claude 를 못 찾을 때의 보조.
    $cb.Checked = ([bool]$pack.default) -or ($packsInstalledIds -contains $pack.plugin) -or (@($packsExistingSelection) -contains $pack.id)
    $cb.Enabled = -not [bool]$pack.default
    $packsScroll.Controls.Add($cb)
    $script:packCheckboxes[$pack.id] = $cb
    $packsYPos += 24

    foreach ($k in @($pack.requires_keys)) {
        if (-not $k) { continue }
        $optionalText = if ($k.optional) { ' (선택, 비워도 됨)' } else { '' }
        $lblKey = New-Object System.Windows.Forms.Label
        $lblKey.Location = New-Object System.Drawing.Point(26, $packsYPos)
        $lblKey.Size = New-Object System.Drawing.Size(150, 20)
        $lblKey.Text = "$($k.label)$optionalText"
        $packsScroll.Controls.Add($lblKey)

        $txtKey = New-Object System.Windows.Forms.TextBox
        $txtKey.Location = New-Object System.Drawing.Point(180, ($packsYPos - 2))
        $txtKey.Size = New-Object System.Drawing.Size(190, 22)
        $txtKey.UseSystemPasswordChar = $true
        $packsScroll.Controls.Add($txtKey)
        $script:packKeyBoxes[$k.env] = $txtKey

        # 6.4 수정: "받는 법" 은 이제 how_to_get(설명 문장, 툴팁으로 보여줌)이 아니라 별도
        # url 필드만 열고, 그 url 도 허용된 호스트일 때만 Start-Process 한다.
        if ($k.url -or $k.how_to_get) {
            $lnkHow = New-Object System.Windows.Forms.LinkLabel
            $lnkHow.Location = New-Object System.Drawing.Point(372, $packsYPos)
            $lnkHow.Size = New-Object System.Drawing.Size(58, 20)
            $lnkHow.Text = '받는 법'
            $howUrl = "$($k.url)"
            $lnkHow.Add_Click({
                if (Test-PackUrlAllowed -Url $howUrl) { Start-Process $howUrl }
                else { [System.Windows.Forms.MessageBox]::Show('이 링크는 허용된 주소가 아니라 열지 않았습니다.', '에이전트 스타터팩 v2') | Out-Null }
            }.GetNewClosure())
            if ($k.how_to_get) { $packsToolTip.SetToolTip($lnkHow, "$($k.how_to_get)") }
            $packsScroll.Controls.Add($lnkHow)
        }

        # 4.3 수정: 이미 저장된 키는 "저장됨" 표시 + "지우기" 버튼을 바로 아래 줄에 둔다.
        $script:packKeyUrls[$k.env] = $k
        $savedAlready = [bool]([Environment]::GetEnvironmentVariable($k.env, 'User'))
        $packsYPos += 24
        $lblSaved = New-Object System.Windows.Forms.Label
        $lblSaved.Location = New-Object System.Drawing.Point(180, $packsYPos)
        $lblSaved.Size = New-Object System.Drawing.Size(60, 18)
        $lblSaved.ForeColor = [System.Drawing.Color]::DarkGreen
        $lblSaved.Text = '저장됨'
        $lblSaved.Visible = $savedAlready
        $packsScroll.Controls.Add($lblSaved)
        $btnClearKey = New-Object System.Windows.Forms.Button
        $btnClearKey.Location = New-Object System.Drawing.Point(244, ($packsYPos - 2))
        $btnClearKey.Size = New-Object System.Drawing.Size(56, 20)
        $btnClearKey.Text = '지우기'
        $btnClearKey.Visible = $savedAlready
        $envNameForClear = "$($k.env)"
        $btnClearKey.Add_Click({
            Remove-UserEnvVar -Name $envNameForClear
            $script:packKeyClearedByUser[$envNameForClear] = $true
            $lblSaved.Visible = $false
            $btnClearKey.Visible = $false
        }.GetNewClosure())
        $packsScroll.Controls.Add($btnClearKey)
        $packsYPos += 20
    }
    $packsYPos += 4
}

# 1.1(가)/5.1 수정: 자동 업데이트는 기본 꺼짐 — 미토스 권고대로 사용자가 직접 켜야 한다.
$chkAutoUpdate = New-Object System.Windows.Forms.CheckBox
$chkAutoUpdate.Location = New-Object System.Drawing.Point(0, 200)
$chkAutoUpdate.Size = New-Object System.Drawing.Size(200, 20)
$chkAutoUpdate.Text = '팩 자동 업데이트'
# 기본은 꺼짐이지만, 이미 켜둔 적이 있으면(사용자 전역 settings.json 에 실제로 true 로
# 남아있으면) 체크 상태가 실제 상태를 보여줘야 한다 — 안 그러면 "분명 켰었는데 왜 꺼져
# 보이지" 하고 다시 켜려다 오해할 수 있다. 값이 없거나 못 읽으면(최초 설치) 기본 꺼짐.
try {
    $globalSettingsPathForGui = Join-Path (Get-AskHome) '.claude\settings.json'
    $currentAutoUpdate = Get-MarketplaceAutoUpdateValue -SettingsPath $globalSettingsPathForGui -MarketplaceName $ASK_PACKS_MARKETPLACE_NAME
    $chkAutoUpdate.Checked = [bool]$currentAutoUpdate
} catch { $chkAutoUpdate.Checked = $false }
$pPacks.Controls.Add($chkAutoUpdate)

$lblAutoUpdateExplain = New-Object System.Windows.Forms.Label
$lblAutoUpdateExplain.Location = New-Object System.Drawing.Point(0, 219)
$lblAutoUpdateExplain.Size = New-Object System.Drawing.Size(580, 30)
$lblAutoUpdateExplain.ForeColor = [System.Drawing.Color]::DimGray
$lblAutoUpdateExplain.Text = "켜면 대화를 시작할 때마다 백그라운드에서 팩 저장소의 최신 버전을 확인해 받아둡니다(재시작 후 적용).`n꺼두면(기본값) 이 설치기를 다시 열 때만 갱신됩니다."
$pPacks.Controls.Add($lblAutoUpdateExplain)

$lblPacksStatus = New-Object System.Windows.Forms.Label
$lblPacksStatus.Location = New-Object System.Drawing.Point(0, 251)
$lblPacksStatus.Size = New-Object System.Drawing.Size(580, 34)
# 4.1 수정: "어디로도 전송되지 않습니다"는 저장되는 그 순간만 맞는 말이다 — 저장된 값은
# 같은 계정의 다른 프로그램·에이전트가 읽을 수 있다는 사실까지 솔직하게 적는다.
$lblPacksStatus.Text = '키는 이 PC의 사용자 환경변수에 저장됩니다 — 내 계정으로 도는 프로그램과 에이전트가 읽을 수 있습니다. 설치기·만든 사람·외부 서버로 전송되지 않습니다.'
$pPacks.Controls.Add($lblPacksStatus)

$btnPacksInstall = New-Object System.Windows.Forms.Button
$btnPacksInstall.Text = '선택한 대로 설치'
$btnPacksInstall.Location = New-Object System.Drawing.Point(440, 288)
$btnPacksInstall.Size = New-Object System.Drawing.Size(140, 36)
$pPacks.Controls.Add($btnPacksInstall)

$btnTelegramNext.Add_Click({
    Show-Page -Key 'packs' -Title '4/6 — 무엇을 하고 싶으세요?'
})

# ================= 페이지 6: 완료 =================
$pDone = New-Page -Key 'done'
$lblDone = New-Object System.Windows.Forms.Label
$lblDone.Location = New-Object System.Drawing.Point(0, 0)
$lblDone.Size = New-Object System.Drawing.Size(580, 230)
$lblDone.Text = @"
설치 완료!

텔레그램에서 방금 만든 봇에게 말을 걸어보세요.
이어서 쓰기: claude.ai/code 나 클로드 앱에서도 같은 세션을 이어서 쓸 수 있어요
(리모트 컨트롤 — PC 가 켜져있어야 합니다).

권한이 필요한 작업(파일 삭제, 명령 실행 등)은 텔레그램으로 승인 버튼이 옵니다.
 - 내가 방금 시킨 일과 상관없는 승인 요청은 거절하세요.
 - "항상 허용"은 누르지 마세요 — 누를수록 승인 없이 되는 범위가 계속 넓어집니다.
 - 토큰이 샜다고 생각되면 BotFather 에서 /revoke 로 즉시 폐기하세요.
 - 클로드 계정에 2단계 인증을 켜두길 권합니다 — 리모트 컨트롤은 계정이 뚫리면 PC 조작으로 이어집니다.
"@
$pDone.Controls.Add($lblDone)

$btnOpenWorkspace = New-Object System.Windows.Forms.Button
$btnOpenWorkspace.Text = '작업 폴더 열기'
$btnOpenWorkspace.Location = New-Object System.Drawing.Point(0, 240)
$btnOpenWorkspace.Size = New-Object System.Drawing.Size(140, 36)
$pDone.Controls.Add($btnOpenWorkspace)
$btnOpenWorkspace.Add_Click({ Start-Process 'explorer.exe' -ArgumentList "`"$workspace`"" })

# 7-7 수정: 자동 시작만 믿지 말고 지금 한 번 직접 실행해서 "이 폴더를 신뢰하시겠습니까"
# 같은 첫 실행 확인을 사용자가 직접 보게 한다.
$btnFirstRun = New-Object System.Windows.Forms.Button
$btnFirstRun.Text = '지금 한 번 실행해보기'
$btnFirstRun.Location = New-Object System.Drawing.Point(150, 240)
$btnFirstRun.Size = New-Object System.Drawing.Size(160, 36)
$pDone.Controls.Add($btnFirstRun)
$btnFirstRun.Add_Click({
    if (Test-Path $launcherPath) {
        Start-Process -FilePath $launcherPath -WorkingDirectory $workspace
    } else {
        [System.Windows.Forms.MessageBox]::Show('실행기를 아직 찾을 수 없습니다 — 5/6 단계가 끝났는지 확인해주세요.', '에이전트 스타터팩 v2') | Out-Null
    }
})

$btnFinish = New-Object System.Windows.Forms.Button
$btnFinish.Text = '닫기'
$btnFinish.Location = New-Object System.Drawing.Point(460, 285)
$btnFinish.Size = New-Object System.Drawing.Size(120, 36)
$pDone.Controls.Add($btnFinish)
$btnFinish.Add_Click({ $form.Close() })

# 5단계(팩) "선택한 대로 설치" — 07/08/09 마무리 단계와 10-packs 를 한 Job 으로 묶는다.
# 선택 목록은 쉼표 문자열로, 키는 "ENV이름=값" 줄바꿈 목록으로 Job 에 넘긴다(복잡한 객체
# 직렬화에 의존하지 않음 — ponytail: 가장 단순한 형태). Job 안에서만 1회용 환경변수
# (ASK_PACK_KEY__<이름>) 로 바꿔 10-packs.ps1 에 넘긴다 — 명령줄 인자로도, 부모 프로세스
# 환경에도 값이 남지 않는다(06 의 ASK_BOT_TOKEN 과 같은 규칙).
#
# 2차 보안점검 6.1/3.3/4.3 수정: Job 을 시작하기 전에 "무엇이 설치/제거될지"를 같은
# 카탈로그(Get-PacksCatalog, 10-packs.ps1 과 동일 출처)로 미리 계산해 확인창을 띄운다.
# 제거될 팩이 있으면 그 팩이 쓰던 키도 지울지 따로 물어본다.
$btnPacksInstall.Add_Click({
    $selectedIds = @($script:packCheckboxes.Keys | Where-Object { $script:packCheckboxes[$_].Checked })
    $plan = Get-PacksInstallPlan -Catalog $packsCatalog -SelectedIds $selectedIds -InstalledPluginIds $packsInstalledIds

    $extToolLines = @()
    foreach ($p in $packsCatalog) {
        if ($selectedIds -notcontains $p.id -and -not $p.default) { continue }
        foreach ($tool in @($p.external_tools)) {
            if (-not $tool -or -not $tool.winget) { continue }
            if ($tool.check -and (Test-CommandExists -Name $tool.check)) { continue }
            $extToolLines += "외부 프로그램: $($tool.winget)"
        }
    }
    $confirmLines = @()
    foreach ($p in $plan.ToInstall) { $confirmLines += "+ 설치: $($p.name)" }
    foreach ($p in $plan.ToUninstall) { $confirmLines += "- 제거: $($p.name)" }
    $confirmLines += $extToolLines

    if ($confirmLines.Count -gt 0) {
        $msg = "다음을 진행합니다:`n`n" + ($confirmLines -join "`n") + "`n`n계속할까요?"
        $confirm = [System.Windows.Forms.MessageBox]::Show($msg, '에이전트 스타터팩 v2', 'YesNo', 'Question')
        if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    }

    # 4.3 수정: 제거되는 팩 중 키가 저장돼 있던 것이 있으면 그 키도 지울지 따로 묻는다.
    $keysOfRemovedPacks = @()
    foreach ($p in $plan.ToUninstall) {
        foreach ($k in @($p.requires_keys)) {
            if ($k -and $k.env -and [Environment]::GetEnvironmentVariable($k.env, 'User')) { $keysOfRemovedPacks += $k.env }
        }
    }
    $keysOfRemovedPacks = @($keysOfRemovedPacks | Select-Object -Unique)
    if ($keysOfRemovedPacks.Count -gt 0) {
        $askDelete = [System.Windows.Forms.MessageBox]::Show(
            "제거되는 팩이 쓰던 키가 저장돼 있습니다: $($keysOfRemovedPacks -join ', ')`n이 키도 지울까요?",
            '에이전트 스타터팩 v2', 'YesNo', 'Question')
        if ($askDelete -eq [System.Windows.Forms.DialogResult]::Yes) {
            foreach ($envName in $keysOfRemovedPacks) { Remove-UserEnvVar -Name $envName }
        }
    }

    $btnPacksInstall.Enabled = $false
    $selectedCsv = $selectedIds -join ','
    $keyPairs = @()
    foreach ($envName in $script:packKeyBoxes.Keys) {
        $val = $script:packKeyBoxes[$envName].Text.Trim()
        if ($val) { $keyPairs += "$envName=$val" }
    }
    $keyPairsJoined = $keyPairs -join "`n"
    # 체크박스는 이제 "지금 실제 상태"로 미리 채워져 있으므로(위 초기화 부분), 체크를 끄는
    # 것도 켜는 것만큼 사용자의 명시적 선택이다 — [switch] 로는 "안 줌(이전 값 유지)"과
    # "명시적으로 끔" 을 구분 못 해서(10-packs.ps1 상단 주석 참고) 문자열로 항상 명시해 넘긴다.
    $autoUpdateChoice = if ($chkAutoUpdate.Checked) { 'true' } else { 'false' }

    Show-Page -Key 'done' -Title '5/6 — 마무리 중...'
    $job = Start-Job -ScriptBlock {
        param($script, $selectedCsv, $keyPairsJoined, $autoUpdateChoice)
        try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch {}
        foreach ($line in ($keyPairsJoined -split "`n")) {
            if (-not $line) { continue }
            $eq = $line.IndexOf('=')
            if ($eq -lt 1) { continue }
            Set-Item -Path ("Env:ASK_PACK_KEY__" + $line.Substring(0, $eq)) -Value $line.Substring($eq + 1)
        }
        & powershell -NoProfile -ExecutionPolicy Bypass -File $script `
            -StepsOnly '07-telegram-plugin,08-workspace,09-launcher-autostart,10-packs' -PacksSelected $selectedCsv -PacksAutoUpdate $autoUpdateChoice 2>&1 |
            ForEach-Object { "$_" }
        "##ASK_EXIT=$LASTEXITCODE"
    } -ArgumentList $installScript, $selectedCsv, $keyPairsJoined, $autoUpdateChoice
    Start-Poller -Job $job -LogBox $null -OnDone {
        param($j, $exitCode)
        if ($exitCode -eq 0) {
            Show-Page -Key 'done' -Title '6/6 — 완료'
        } else {
            Show-Page -Key 'done' -Title '6/6 — 일부 실패'
            $lblDone.Text = "일부 마무리 작업이 실패했습니다 (종료코드 $exitCode). 이 창을 닫고 설치기를 다시 실행하면 끝난 부분은 건너뛰고 이어서 진행됩니다.`n`n$($lblDone.Text)"
        }
    } | Out-Null
})

# -Packs 로 열렸으면(완료된 설치에 "팩 관리"로 재진입) 처음 화면 대신 바로 팩 페이지로.
if ($AskStartPage -eq 'packs') {
    Show-Page -Key 'packs' -Title '팩 관리 — 무엇을 하고 싶으세요?'
} else {
    Show-Page -Key 'start' -Title '에이전트 스타터팩 v2 설치'
}
[void]$form.ShowDialog()
