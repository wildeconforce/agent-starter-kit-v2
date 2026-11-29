<#
.SYNOPSIS
  gui.ps1 을 더블클릭 exe 로 묶는다. ps2exe(PowerShell Gallery 공식 모듈)를 씀 —
  Python/PyInstaller 안 씀(이미 PowerShell 로 짰으니 같은 생태계에서 가장 작은 도구).

  없으면 설치: Install-Module ps2exe -Scope CurrentUser -Force
  (NuGet 공급자가 없으면 먼저: Install-PackageProvider NuGet -Scope CurrentUser -Force)

.EXAMPLE
  .\installer\gui\build-exe.ps1
#>
param(
    [string]$OutputDir = (Join-Path $PSScriptRoot 'dist')
)

if (-not (Get-Module -ListAvailable ps2exe)) {
    Write-Host 'ps2exe 모듈이 없음 — 설치 중...'
    try {
        if (-not (Get-PackageProvider -Name NuGet -ErrorAction SilentlyContinue)) {
            Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope CurrentUser | Out-Null
        }
        Install-Module ps2exe -Scope CurrentUser -Force -ErrorAction Stop
    } catch {
        Write-Error "ps2exe 설치 실패: $($_.Exception.Message)`n수동 설치: Install-Module ps2exe -Scope CurrentUser -Force"
        exit 1
    }
}

Import-Module ps2exe -Force
New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
$outExe = Join-Path $OutputDir 'AgentStarterKitV2.exe'

Invoke-ps2exe -inputFile (Join-Path $PSScriptRoot 'gui.ps1') -outputFile $outExe `
    -title '에이전트 스타터팩 v2' -noConsole -requireAdmin:$false

if (Test-Path $outExe) {
    Write-Host "빌드 완료: $outExe"
} else {
    Write-Error 'exe 빌드 실패'
    exit 1
}
