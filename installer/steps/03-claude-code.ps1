<#
.SYNOPSIS
  3단계: Claude Code 네이티브 설치기(공식 install.ps1). winget 이 아니라
  Anthropic 공식 설치 스크립트를 그대로 씀 — 이미 설치돼 있으면 건너뜀.

  (2-1 수정: 받은 스크립트를 그 자리에서 `iex` 하지 않고 임시 파일로 받아 SHA256 을
  로그에 남긴 뒤 별도 프로세스로 실행한다 — 받은 스크립트의 `exit`/변수 변경이 이
  단계 스크립트에 섞이지 않고, 받은 내용이 뭐였는지(해시) 기록이 남는다.)
#>
param(
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

# 공식 설치 위치(~/.local/bin)가 PATH 에 없어도 "이미 설치됨"을 알아보게 먼저 PATH 를 다시 읽는다.
Update-SessionPath
$claudeBin = Join-Path $env:USERPROFILE '.local\bin'

if (Test-CommandExists -Name 'claude') {
    $version = & claude --version 2>$null
    Write-StepLog -Message "Claude Code 이미 설치됨 ($version) — 건너뜀" -DryRun:$DryRun
    if (-not $DryRun -and (Test-Path (Join-Path $claudeBin 'claude.exe')) -and (Add-UserPathEntry -Dir $claudeBin)) {
        Write-StepLog -Message "사용자 PATH 에 $claudeBin 추가 (새 터미널에서 claude 명령이 바로 됨)"
    }
    exit 0
}

Write-StepLog -Message 'Claude Code 네이티브 설치 필요' -DryRun:$DryRun

if ($DryRun) {
    Write-StepLog -Message '실행 예정: https://claude.ai/install.ps1 을 임시 파일로 받아 SHA256 기록 후 실행' -DryRun
    exit 0
}

$tmpInstallScript = Join-Path ([IO.Path]::GetTempPath()) "claude-install-$([guid]::NewGuid().ToString('N')).ps1"
try {
    Write-StepLog -Message 'Claude Code 설치 중 (공식 스크립트 다운로드)...'
    Invoke-WebRequest -Uri 'https://claude.ai/install.ps1' -OutFile $tmpInstallScript -UseBasicParsing
    $hash = (Get-FileHash -Path $tmpInstallScript -Algorithm SHA256).Hash
    Write-StepLog -Message "다운로드 완료 (SHA256: $hash) — 별도 프로세스로 실행"
    & powershell -NoProfile -ExecutionPolicy Bypass -File $tmpInstallScript
    $installExit = $LASTEXITCODE
} finally {
    Remove-Item $tmpInstallScript -Force -ErrorAction SilentlyContinue
}

Update-SessionPath

if ($installExit -ne 0 -or -not (Test-CommandExists -Name 'claude')) {
    Write-Error "Claude Code 설치 실패 또는 PATH 갱신 후에도 claude 명령을 찾을 수 없음 (종료코드 $installExit)"
    exit 1
}
$version = & claude --version 2>$null
Write-StepLog -Message "Claude Code 설치 완료 ($version)"
if ((Test-Path (Join-Path $claudeBin 'claude.exe')) -and (Add-UserPathEntry -Dir $claudeBin)) {
    Write-StepLog -Message "사용자 PATH 에 $claudeBin 추가 (새 터미널에서 claude 명령이 바로 됨)"
}
exit 0
