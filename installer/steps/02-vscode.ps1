<#
.SYNOPSIS
  2단계: VS Code 설치 + 공식 Claude Code 확장 설치.
  둘 다 이미 돼 있으면 건너뜀(각각 독립적으로 체크 — 확장만 빠졌으면 확장만 설치).
#>
param(
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

$EXT_ID = 'anthropic.claude-code'

$codeInstalled = Test-CommandExists -Name 'code'
$extInstalled = $false
if ($codeInstalled) {
    $exts = & code --list-extensions 2>$null
    $extInstalled = [bool]($exts -match [regex]::Escape($EXT_ID))
}

if ($codeInstalled -and $extInstalled) {
    Write-StepLog -Message 'VS Code + Claude Code 확장 이미 설치됨 — 건너뜀' -DryRun:$DryRun
    exit 0
}

if (-not $codeInstalled) {
    $wingetArgs = @('install', '--id', 'Microsoft.VisualStudioCode', '-e', '--silent',
        '--accept-package-agreements', '--accept-source-agreements')
    if ($DryRun) {
        Write-StepLog -Message "실행 예정: winget $($wingetArgs -join ' ')" -DryRun
    } else {
        Write-StepLog -Message 'winget 으로 VS Code 설치 중...'
        & winget @wingetArgs
        if ($LASTEXITCODE -ne 0) {
            Write-Error "VS Code 설치 실패 (winget 종료코드 $LASTEXITCODE)"
            exit 1
        }
    }
}

if ($DryRun) {
    Write-StepLog -Message "실행 예정: code --install-extension $EXT_ID" -DryRun
    exit 0
}

Write-StepLog -Message 'Claude Code VS Code 확장 설치 중...'
& code --install-extension $EXT_ID
if ($LASTEXITCODE -ne 0) {
    Write-Error "VS Code 확장 설치 실패 (종료코드 $LASTEXITCODE)"
    exit 1
}
Write-StepLog -Message 'VS Code + 확장 설치 완료'
