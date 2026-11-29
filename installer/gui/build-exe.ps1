<#
.SYNOPSIS
  gui.ps1 을 더블클릭 exe 로 묶는다. ps2exe(PowerShell Gallery 공식 모듈)를 씀 —
  Python/PyInstaller 안 씀(이미 PowerShell 로 짰으니 같은 생태계에서 가장 작은 도구).

  없으면 설치: Install-Module ps2exe -Scope CurrentUser -Force
  (NuGet 공급자가 없으면 먼저: Install-PackageProvider NuGet -Scope CurrentUser -Force)

  ps2exe 는 gui.ps1 "한 파일"만 exe 로 컴파일한다 — 하지만 gui.ps1 은 실행 중에
  installer\steps\*.ps1, installer\install.ps1, installer\templates\* 를 디스크에서
  찾아서 돌린다. exe 하나만 받은 사용자 PC 에는 그 파일들이 없으므로 그대로 깨진다.
  그래서 이 빌드 스크립트는:
    1) steps/install.ps1/templates 를 zip 으로 묶어 base64 로 만들고
    2) 그 base64 + "압축 풀기" 부트스트랩 코드를 gui.ps1 본문 앞에 붙인 임시
       "bundled gui" 스크립트를 만들어
    3) 그 임시 스크립트를 ps2exe 로 컴파일한다.
  exe 가 실행되면 부트스트랩이 %LOCALAPPDATA%\AgentStarterKit\installer\ (테스트에서는
  ASK_HOME 아래)로 압축을 풀고, gui.ps1 본문은 그 풀린 경로를 그대로 쓴다.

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

$installerDir = Split-Path $PSScriptRoot -Parent   # installer/
$guiScript = Join-Path $PSScriptRoot 'gui.ps1'

# ---------- 1) 런타임에 필요한 페이로드(steps/install.ps1/templates) 를 zip → base64 ----------
$payloadPaths = @(
    (Join-Path $installerDir 'steps'),
    (Join-Path $installerDir 'install.ps1'),
    (Join-Path $installerDir 'templates')
)
$tmpZip = Join-Path ([IO.Path]::GetTempPath()) "agentkit-payload-$([guid]::NewGuid().ToString('N')).zip"
if (Test-Path $tmpZip) { Remove-Item $tmpZip -Force }
Compress-Archive -Path $payloadPaths -DestinationPath $tmpZip -CompressionLevel Optimal
$bundleVersion = (Get-FileHash -Path $tmpZip -Algorithm SHA256).Hash
$zipBase64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($tmpZip))
Remove-Item $tmpZip -Force

# ---------- 2) 부트스트랩(고정 템플릿, 변수 보간 없음) + gui.ps1 본문을 합친 임시 스크립트 ----------
# 홑따옴표 here-string 이라 `$`가 전혀 해석되지 않음 — 전부 exe 실행 시점에 평가된다.
# 두 자리표시자(__BUNDLE_VERSION__ / __BUNDLE_ZIP_BASE64__)만 지금 값으로 치환한다.
$bootstrapTemplate = @'
param([switch]$SelfTest)

# ===== exe 전용 부트스트랩 (build-exe.ps1 이 자동 생성 — 직접 수정하지 말 것) =====
# steps/install.ps1/templates 를 %LOCALAPPDATA%\AgentStarterKit\installer\ 로 풀어낸다.
# ASK_HOME 이 있으면(테스트용 가짜 루트) 그 아래로 푼다 — _common.ps1 의 Get-AskHome 과
# 같은 규칙을 재사용.
$script:AskBundleVersion = '__BUNDLE_VERSION__'
$script:AskBundleZipBase64 = '__BUNDLE_ZIP_BASE64__'

function Get-AskLocalAppDataRoot {
    if ($env:ASK_HOME -and $env:ASK_HOME.Trim()) { return $env:ASK_HOME }
    return $env:LOCALAPPDATA
}

function Initialize-BundledInstaller {
    $extractRoot = Join-Path (Get-AskLocalAppDataRoot) 'AgentStarterKit\installer'
    $versionFile = Join-Path $extractRoot '.bundle-version'
    $current = $null
    if (Test-Path $versionFile) { $current = (Get-Content $versionFile -Raw -ErrorAction SilentlyContinue).Trim() }
    if ($current -ne $script:AskBundleVersion) {
        if (Test-Path $extractRoot) { Remove-Item $extractRoot -Recurse -Force }
        New-Item -ItemType Directory -Force -Path $extractRoot | Out-Null
        $tmpZip = Join-Path ([IO.Path]::GetTempPath()) "agentkit-bundle-$([guid]::NewGuid().ToString('N')).zip"
        [IO.File]::WriteAllBytes($tmpZip, [Convert]::FromBase64String($script:AskBundleZipBase64))
        Expand-Archive -Path $tmpZip -DestinationPath $extractRoot -Force
        Remove-Item $tmpZip -Force
        Set-Content -Path $versionFile -Value $script:AskBundleVersion -Encoding utf8 -NoNewline
    }
    return $extractRoot
}

$installerRoot = Initialize-BundledInstaller

if ($SelfTest) {
    # GUI 없이: 압축 풀기 → install.ps1 -DryRun 을 가짜 ASK_HOME 에 대해 실행 →
    # 결과를 exe 옆 파일에 쓰고 그 종료코드로 끝낸다(빈 폴더에 exe 하나만 두고 검증용).
    $fakeAskHome = if ($env:ASK_HOME) { $env:ASK_HOME } else { Join-Path $env:TEMP "AgentStarterKit-selftest-$([guid]::NewGuid().ToString('N'))" }
    $exeDir = Split-Path ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName) -Parent
    $resultPath = Join-Path $exeDir 'selftest-result.txt'
    $installScriptPath = Join-Path $installerRoot 'install.ps1'
    try {
        $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $installScriptPath -AskHome $fakeAskHome -DryRun 2>&1
        $code = $LASTEXITCODE
        ($out | Out-String) | Out-File -FilePath $resultPath -Encoding utf8
        exit $code
    } catch {
        "SELFTEST ERROR: $($_.Exception.Message)" | Out-File -FilePath $resultPath -Encoding utf8
        exit 1
    }
}

'@

$bootstrap = $bootstrapTemplate.Replace('__BUNDLE_VERSION__', $bundleVersion).Replace('__BUNDLE_ZIP_BASE64__', $zipBase64)
$guiBody = Get-Content -Path $guiScript -Raw
$bundledScript = $bootstrap + $guiBody

$tmpGuiScript = Join-Path ([IO.Path]::GetTempPath()) "agentkit-bundled-gui-$([guid]::NewGuid().ToString('N')).ps1"
Set-Content -Path $tmpGuiScript -Value $bundledScript -Encoding utf8

try {
    Invoke-ps2exe -inputFile $tmpGuiScript -outputFile $outExe `
        -title '에이전트 스타터팩 v2' -noConsole -requireAdmin:$false
} finally {
    Remove-Item $tmpGuiScript -Force -ErrorAction SilentlyContinue
}

if (Test-Path $outExe) {
    Write-Host "빌드 완료: $outExe"
} else {
    Write-Error 'exe 빌드 실패'
    exit 1
}
