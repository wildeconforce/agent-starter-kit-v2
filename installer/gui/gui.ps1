<#
.SYNOPSIS
  에이전트 스타터팩 v2 — 초보자용 설치 마법사(WinForms). installer/steps/ 와
  installer/install.ps1 을 그대로 호출만 한다 — 로직은 전부 PowerShell 단계
  스크립트에 있고 이 GUI 는 껍데기(ponytail: 새 의존성 없이 .NET WinForms 재사용).

  페이지: 시작 → 설치 진행(로그) → 클로드 로그인 → 텔레그램 봇 만들기 →
         /start 보내기(자동 페어링) → 완료.

  실행: powershell -NoProfile -ExecutionPolicy Bypass -File gui.ps1
#>

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# exe 로 빌드될 때는 build-exe.ps1 이 만든 부트스트랩 블록이 이 변수를 먼저 설정해둔다
# (압축 해제된 위치). 소스에서 바로 실행할 때는 여기서 옛날처럼 계산한다.
if (-not $installerRoot) { $installerRoot = Split-Path $PSScriptRoot -Parent }
$stepsDir = Join-Path $installerRoot 'steps'
$installScript = Join-Path $installerRoot 'install.ps1'
. (Join-Path $stepsDir '_common.ps1')

$workspace = Join-Path (Get-AskHome) 'Desktop\내-에이전트'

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
function Start-Poller {
    param(
        [System.Management.Automation.Job]$Job,
        [System.Windows.Forms.TextBox]$LogBox,
        [scriptblock]$OnLine,
        [scriptblock]$OnDone
    )
    $seen = 0
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 400
    $timer.Add_Tick({
        $lines = @(Receive-Job -Job $Job -Keep)
        if ($lines.Count -gt $seen) {
            $new = $lines[$seen..($lines.Count - 1)]
            foreach ($line in $new) {
                $text = "$line"
                if ($LogBox) { $LogBox.AppendText("$text`r`n") }
                if ($OnLine) { & $OnLine $text }
            }
            $seen = $lines.Count
        }
        if ($Job.State -in @('Completed', 'Failed', 'Stopped')) {
            $timer.Stop()
            $timer.Dispose()
            if ($OnDone) { & $OnDone $Job }
        }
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
  3. 텔레그램 봇 만들기 + 연결
  4. 자동 시작 등록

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
    Show-Page -Key 'log' -Title '1/5 — 기본 도구 설치 중...'
    $job = Start-Job -ScriptBlock {
        param($script)
        & powershell -NoProfile -ExecutionPolicy Bypass -File $script -StepsOnly '01-git,02-vscode,03-claude-code,04-bun,07-telegram-plugin' 2>&1 |
            ForEach-Object { "$_" }
    } -ArgumentList $installScript
    $script:currentTimer = Start-Poller -Job $job -LogBox $logBox -OnDone {
        param($j)
        $btnLogNext.Enabled = $true
        if ($j.State -eq 'Failed') { $logBox.AppendText("`r`n[오류] 설치 중 문제가 생겼습니다. 위 로그를 확인하세요.`r`n") }
        else { $logBox.AppendText("`r`n[완료] 기본 도구 준비됨.`r`n") }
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
    try {
        $json = & claude auth status --json 2>$null
        if (-not $json) { return $false }
        return [bool](($json | ConvertFrom-Json).loggedIn)
    } catch { return $false }
}

$btnLogNext.Add_Click({
    Show-Page -Key 'login' -Title '2/5 — 클로드 로그인'
    if (Test-ClaudeLoggedInGui) {
        $lblLoginStatus.Text = '이미 로그인돼 있습니다.'
        $btnLoginNext.Enabled = $true
    }
})
$btnDoLogin.Add_Click({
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

# ================= 페이지 4+5: 텔레그램 봇 만들기 / /start 보내기 =================
$pTelegram = New-Page -Key 'telegram'
$lblTg = New-Object System.Windows.Forms.Label
$lblTg.Location = New-Object System.Drawing.Point(0, 0)
$lblTg.Size = New-Object System.Drawing.Size(580, 110)
$lblTg.Text = @"
1) 텔레그램 앱에서 @BotFather 를 열고 /newbot 전송
2) 봇 이름(아무거나) → 봇 아이디 입력(bot 으로 끝나야 함)
3) 받은 토큰을 아래에 붙여넣기
"@
$pTelegram.Controls.Add($lblTg)

$btnOpenBotFather = New-Object System.Windows.Forms.Button
$btnOpenBotFather.Text = '@BotFather 열기'
$btnOpenBotFather.Location = New-Object System.Drawing.Point(0, 115)
$btnOpenBotFather.Size = New-Object System.Drawing.Size(150, 32)
$pTelegram.Controls.Add($btnOpenBotFather)

$tokenBox = New-Object System.Windows.Forms.TextBox
$tokenBox.Location = New-Object System.Drawing.Point(0, 160)
$tokenBox.Size = New-Object System.Drawing.Size(420, 28)
$tokenBox.UseSystemPasswordChar = $true
$pTelegram.Controls.Add($tokenBox)

$btnValidateToken = New-Object System.Windows.Forms.Button
$btnValidateToken.Text = '확인'
$btnValidateToken.Location = New-Object System.Drawing.Point(430, 158)
$btnValidateToken.Size = New-Object System.Drawing.Size(100, 30)
$pTelegram.Controls.Add($btnValidateToken)

$lblTgStatus = New-Object System.Windows.Forms.Label
$lblTgStatus.Location = New-Object System.Drawing.Point(0, 200)
$lblTgStatus.Size = New-Object System.Drawing.Size(560, 90)
$pTelegram.Controls.Add($lblTgStatus)

$btnTelegramNext = New-Object System.Windows.Forms.Button
$btnTelegramNext.Text = '다음'
$btnTelegramNext.Enabled = $false
$btnTelegramNext.Location = New-Object System.Drawing.Point(460, 285)
$btnTelegramNext.Size = New-Object System.Drawing.Size(120, 36)
$pTelegram.Controls.Add($btnTelegramNext)

$btnLoginNext.Add_Click({
    Show-Page -Key 'telegram' -Title '3/5 — 텔레그램 봇 연결'
})
$btnOpenBotFather.Add_Click({ Start-Process 'https://t.me/BotFather' })

$btnValidateToken.Add_Click({
    $token = $tokenBox.Text.Trim()
    if (-not $token) { $lblTgStatus.Text = '토큰을 붙여넣어 주세요.'; return }
    $btnValidateToken.Enabled = $false
    $lblTgStatus.Text = '검증 중...'
    $script:tgJob = Start-Job -ScriptBlock {
        param($script, $token)
        & powershell -NoProfile -ExecutionPolicy Bypass -File $script -BotToken $token -MaxWaitSec 180 2>&1 | ForEach-Object { "$_" }
    } -ArgumentList (Join-Path $stepsDir '06-telegram-bot.ps1'), $token
    $script:tgTimer = Start-Poller -Job $script:tgJob -LogBox $null -OnLine {
        param($text)
        if ($text -match '토큰 확인됨') { $lblTgStatus.Text = "토큰 확인됨. 텔레그램에서 방금 만든 봇에게 /start 를 보내주세요.`n(최대 3분 기다립니다)" }
        elseif ($text -match '페어링 완료') { $lblTgStatus.Text = '연결 완료!'; $btnTelegramNext.Enabled = $true }
        elseif ($text -match '올바르지 않습니다') { $lblTgStatus.Text = '토큰이 올바르지 않습니다. 다시 확인해주세요.'; $btnValidateToken.Enabled = $true }
    } -OnDone {
        param($j)
        $btnValidateToken.Enabled = $true
        if (-not $btnTelegramNext.Enabled) {
            $lblTgStatus.Text = "/start 메시지를 못 받았습니다. 다시 눌러서 재시도하세요."
        }
    }
})

# ================= 페이지 6: 완료 =================
$pDone = New-Page -Key 'done'
$lblDone = New-Object System.Windows.Forms.Label
$lblDone.Location = New-Object System.Drawing.Point(0, 0)
$lblDone.Size = New-Object System.Drawing.Size(580, 200)
$lblDone.Text = @"
✅ 설치 완료!

텔레그램에서 방금 만든 봇에게 말을 걸어보세요.

이어서 쓰기: claude.ai/code 나 클로드 앱에서도 같은 세션을 이어서 쓸 수 있어요
(리모트 컨트롤 — PC 가 켜져있어야 합니다).

권한이 필요한 작업(파일 삭제, 명령 실행 등)은 텔레그램으로 승인 버튼이 옵니다.
"@
$pDone.Controls.Add($lblDone)

$btnOpenWorkspace = New-Object System.Windows.Forms.Button
$btnOpenWorkspace.Text = '작업 폴더 열기'
$btnOpenWorkspace.Location = New-Object System.Drawing.Point(0, 210)
$btnOpenWorkspace.Size = New-Object System.Drawing.Size(160, 36)
$pDone.Controls.Add($btnOpenWorkspace)
$btnOpenWorkspace.Add_Click({ Start-Process 'explorer.exe' -ArgumentList "`"$workspace`"" })

$btnFinish = New-Object System.Windows.Forms.Button
$btnFinish.Text = '닫기'
$btnFinish.Location = New-Object System.Drawing.Point(460, 285)
$btnFinish.Size = New-Object System.Drawing.Size(120, 36)
$pDone.Controls.Add($btnFinish)
$btnFinish.Add_Click({ $form.Close() })

$btnTelegramNext.Add_Click({
    Show-Page -Key 'done' -Title '4/5 — 마무리 중...'
    $job = Start-Job -ScriptBlock {
        param($script)
        & powershell -NoProfile -ExecutionPolicy Bypass -File $script -StepsOnly '07-telegram-plugin,08-workspace,09-launcher-autostart' 2>&1 | ForEach-Object { "$_" }
    } -ArgumentList $installScript
    Start-Poller -Job $job -LogBox $null -OnDone {
        Show-Page -Key 'done' -Title '5/5 — 완료'
    } | Out-Null
})

Show-Page -Key 'start' -Title '에이전트 스타터팩 v2 설치'
[void]$form.ShowDialog()
