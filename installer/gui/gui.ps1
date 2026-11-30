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

# 목적별 작업 팩 카탈로그 — 설치기 exe 에 같이 담긴 폴백(기본값으로는 이것만으로 화면을
# 그린다; 실제 설치/최신화는 10-packs.ps1 이 마켓플레이스에서 직접 받는다). 재실행 때는
# 전에 고른 체크 상태도 같이 보여준다(팩 관리).
$packsFallbackPath = Join-Path $installerRoot 'templates\packs-fallback.json'
$packsCatalog = @()
try { if (Test-Path $packsFallbackPath) { $packsCatalog = ConvertFrom-PacksJsonText -Json (Get-Content $packsFallbackPath -Raw) } } catch {}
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
# claude plugin marketplace 로 직접 한다(이 GUI 는 네트워크를 안 탐).
$pPacks = New-Page -Key 'packs'
$lblPacksIntro = New-Object System.Windows.Forms.Label
$lblPacksIntro.Location = New-Object System.Drawing.Point(0, 0)
$lblPacksIntro.Size = New-Object System.Drawing.Size(580, 34)
$lblPacksIntro.Text = '무엇을 하고 싶으세요? 필요한 팩만 고르세요(기본 팩은 항상 켜져 있습니다).'
$pPacks.Controls.Add($lblPacksIntro)

$packsScroll = New-Object System.Windows.Forms.Panel
$packsScroll.Location = New-Object System.Drawing.Point(0, 38)
$packsScroll.Size = New-Object System.Drawing.Size(580, 240)
$packsScroll.AutoScroll = $true
$packsScroll.BorderStyle = 'FixedSingle'
$pPacks.Controls.Add($packsScroll)

$script:packCheckboxes = @{}
$script:packKeyBoxes = @{}
$packsYPos = 6
foreach ($pack in $packsCatalog) {
    $cb = New-Object System.Windows.Forms.CheckBox
    $cb.Location = New-Object System.Drawing.Point(6, $packsYPos)
    $cb.Size = New-Object System.Drawing.Size(540, 20)
    $cb.Text = "$($pack.name) — $($pack.desc)"
    $cb.Checked = ([bool]$pack.default) -or (@($packsExistingSelection) -contains $pack.id)
    $cb.Enabled = -not [bool]$pack.default
    $packsScroll.Controls.Add($cb)
    $script:packCheckboxes[$pack.id] = $cb
    $packsYPos += 24

    foreach ($k in @($pack.requires_keys)) {
        if (-not $k) { continue }
        $optionalText = if ($k.optional) { ' (선택, 비워도 됨)' } else { '' }
        $lblKey = New-Object System.Windows.Forms.Label
        $lblKey.Location = New-Object System.Drawing.Point(26, $packsYPos)
        $lblKey.Size = New-Object System.Drawing.Size(160, 20)
        $lblKey.Text = "$($k.label)$optionalText"
        $packsScroll.Controls.Add($lblKey)

        $txtKey = New-Object System.Windows.Forms.TextBox
        $txtKey.Location = New-Object System.Drawing.Point(190, ($packsYPos - 2))
        $txtKey.Size = New-Object System.Drawing.Size(220, 22)
        $txtKey.UseSystemPasswordChar = $true
        $packsScroll.Controls.Add($txtKey)
        $script:packKeyBoxes[$k.env] = $txtKey

        if ($k.how_to_get) {
            $lnkHow = New-Object System.Windows.Forms.LinkLabel
            $lnkHow.Location = New-Object System.Drawing.Point(416, $packsYPos)
            $lnkHow.Size = New-Object System.Drawing.Size(80, 20)
            $lnkHow.Text = '받는 법'
            $howUrl = "$($k.how_to_get)"
            $lnkHow.Add_Click({ Start-Process $howUrl }.GetNewClosure())
            $packsScroll.Controls.Add($lnkHow)
        }
        $packsYPos += 26
    }
    $packsYPos += 4
}

$lblPacksStatus = New-Object System.Windows.Forms.Label
$lblPacksStatus.Location = New-Object System.Drawing.Point(0, 284)
$lblPacksStatus.Size = New-Object System.Drawing.Size(440, 36)
$lblPacksStatus.Text = '키는 이 PC의 사용자 환경변수로만 저장됩니다 — 어디로도 전송되지 않습니다.'
$pPacks.Controls.Add($lblPacksStatus)

$btnPacksInstall = New-Object System.Windows.Forms.Button
$btnPacksInstall.Text = '선택한 대로 설치'
$btnPacksInstall.Location = New-Object System.Drawing.Point(440, 285)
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
$btnPacksInstall.Add_Click({
    $btnPacksInstall.Enabled = $false
    $selectedIds = @($script:packCheckboxes.Keys | Where-Object { $script:packCheckboxes[$_].Checked })
    $selectedCsv = $selectedIds -join ','
    $keyPairs = @()
    foreach ($envName in $script:packKeyBoxes.Keys) {
        $val = $script:packKeyBoxes[$envName].Text.Trim()
        if ($val) { $keyPairs += "$envName=$val" }
    }
    $keyPairsJoined = $keyPairs -join "`n"

    Show-Page -Key 'done' -Title '5/6 — 마무리 중...'
    $job = Start-Job -ScriptBlock {
        param($script, $selectedCsv, $keyPairsJoined)
        try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch {}
        foreach ($line in ($keyPairsJoined -split "`n")) {
            if (-not $line) { continue }
            $eq = $line.IndexOf('=')
            if ($eq -lt 1) { continue }
            Set-Item -Path ("Env:ASK_PACK_KEY__" + $line.Substring(0, $eq)) -Value $line.Substring($eq + 1)
        }
        & powershell -NoProfile -ExecutionPolicy Bypass -File $script `
            -StepsOnly '07-telegram-plugin,08-workspace,09-launcher-autostart,10-packs' -PacksSelected $selectedCsv 2>&1 |
            ForEach-Object { "$_" }
        "##ASK_EXIT=$LASTEXITCODE"
    } -ArgumentList $installScript, $selectedCsv, $keyPairsJoined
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
