<#
.SYNOPSIS
  gui.ps1 을 더블클릭 exe 로 묶는다. ps2exe(PowerShell Gallery 공식 모듈)를 씀 —
  Python/PyInstaller 안 씀(이미 PowerShell 로 짰으니 같은 생태계에서 가장 작은 도구).

  없으면 설치: Install-Module ps2exe -Scope CurrentUser -Force -RequiredVersion 1.0.18
  (NuGet 공급자가 없으면 먼저: Install-PackageProvider NuGet -Scope CurrentUser -Force)
  (2-5 수정: 버전을 고정한다 — 이 PC 에서 실제로 쓰고 검증한 1.0.18. 매번 최신을 받으면
  PowerShell Gallery 의 그 커뮤니티 모듈이 오염될 경우 배포되는 모든 exe 가 오염된다.)

  ps2exe 는 gui.ps1 "한 파일"만 exe 로 컴파일한다 — 하지만 gui.ps1 은 실행 중에
  installer\steps\*.ps1, installer\install.ps1, installer\templates\* 를 디스크에서
  찾아서 돌린다. exe 하나만 받은 사용자 PC 에는 그 파일들이 없으므로 그대로 깨진다.
  그래서 이 빌드 스크립트는:
    1) steps/install.ps1/templates 를 zip 으로 묶어 base64 로 만들고, 그 안의 파일별
       SHA256 목록(매니페스트)도 같이 만들고
    2) 그 base64 + 매니페스트 + "압축 풀기/검증" 부트스트랩 코드를 gui.ps1 본문 앞에
       붙인 임시 "bundled gui" 스크립트를 만들어
    3) 그 임시 스크립트를 ps2exe 로 컴파일한다.
  exe 가 실행되면 부트스트랩이 %LOCALAPPDATA%\AgentStarterKit\installer\ (테스트에서는
  ASK_HOME 아래, ASK_TEST_MODE=1 일 때만)에 이미 풀려있는 파일들의 SHA256 을 exe 에
  박아둔 매니페스트와 대조한다. 전부 맞으면(=이전 실행에서 그대로) 다시 풀지 않고 그대로
  쓰고, 하나라도 다르거나 없으면(=변조됐거나 처음 실행) 폴더를 지우고 새로 푼다.

  (3-2 수정: 처음엔 "매번 새 run-<guid> 폴더에 풀고 끝나면 지우기"로 만들었는데, 실제로
  재현해보니 매번 새 폴더에 수십 개 파일을 새로 풀 때마다 Windows Defender 실시간 보호가
  "한 번도 못 본 파일"이라며 매번 다시 스캔해서 실행마다 수십 초~수 분이 걸렸다(이 PC에서
  실측 — 2단계 중첩 powershell 자식 프로세스가 CPU 는 안 쓰면서 몇 분째 멈춰 있는 것으로
  확인). 그래서 "고정 경로에 풀고 재사용" 방식으로 되돌리되, 재사용 조건을 "버전 해시 파일
  하나가 같다"가 아니라 "exe 안에 미리 박아둔 파일별 SHA256 전부가 실제 디스크 파일과
  일치한다"로 강화했다 — 그러면 같은 사용자 권한의 다른 프로그램이 풀린 steps\*.ps1 을
  표시 파일만 맞춰 몰래 바꿔둬도 다음 실행 때 매니페스트 불일치로 걸려 새로 풀린다.)

.EXAMPLE
  .\installer\gui\build-exe.ps1
#>
param(
    [string]$OutputDir = (Join-Path $PSScriptRoot 'dist'),
    [string]$Ps2ExeVersion = '1.0.18'
)

$ps2exeModule = Get-Module -ListAvailable ps2exe | Where-Object { $_.Version -eq [version]$Ps2ExeVersion } | Select-Object -First 1
if (-not $ps2exeModule) {
    Write-Host "ps2exe $Ps2ExeVersion 모듈이 없음 — 설치 중..."
    try {
        if (-not (Get-PackageProvider -Name NuGet -ErrorAction SilentlyContinue)) {
            Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope CurrentUser | Out-Null
        }
        Install-Module ps2exe -Scope CurrentUser -Force -RequiredVersion $Ps2ExeVersion -ErrorAction Stop
    } catch {
        Write-Error "ps2exe $Ps2ExeVersion 설치 실패: $($_.Exception.Message)`n수동 설치: Install-Module ps2exe -Scope CurrentUser -Force -RequiredVersion $Ps2ExeVersion"
        exit 1
    }
}

Import-Module ps2exe -RequiredVersion $Ps2ExeVersion -Force
New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
$outExe = Join-Path $OutputDir 'AgentStarterKitV2.exe'

$installerDir = Split-Path $PSScriptRoot -Parent   # installer/
$guiScript = Join-Path $PSScriptRoot 'gui.ps1'

# ---------- 1) 런타임에 필요한 페이로드(steps/install.ps1/templates) 를 zip → base64,
#              그리고 압축 풀린 뒤 파일별 SHA256 매니페스트도 같이 계산 ----------
$payloadPaths = @(
    (Join-Path $installerDir 'steps'),
    (Join-Path $installerDir 'install.ps1'),
    (Join-Path $installerDir 'templates')
)
$tmpZip = Join-Path ([IO.Path]::GetTempPath()) "agentkit-payload-$([guid]::NewGuid().ToString('N')).zip"
if (Test-Path $tmpZip) { Remove-Item $tmpZip -Force }
Compress-Archive -Path $payloadPaths -DestinationPath $tmpZip -CompressionLevel Optimal
$zipBase64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($tmpZip))

$tmpExtractForManifest = Join-Path ([IO.Path]::GetTempPath()) "agentkit-manifest-$([guid]::NewGuid().ToString('N'))"
Expand-Archive -Path $tmpZip -DestinationPath $tmpExtractForManifest -Force
$manifest = [ordered]@{}
Get-ChildItem -Path $tmpExtractForManifest -Recurse -File | ForEach-Object {
    $rel = $_.FullName.Substring($tmpExtractForManifest.Length + 1).Replace('\', '/')
    $manifest[$rel] = (Get-FileHash -Path $_.FullName -Algorithm SHA256).Hash
}
$manifestJsonBase64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($manifest | ConvertTo-Json -Compress)))
Remove-Item $tmpZip -Force
Remove-Item $tmpExtractForManifest -Recurse -Force

# ---------- 2) 부트스트랩(고정 템플릿, 변수 보간 없음) + gui.ps1 본문을 합친 임시 스크립트 ----------
# 홑따옴표 here-string 이라 `$`가 전혀 해석되지 않음 — 전부 exe 실행 시점에 평가된다.
# 자리표시자(__BUNDLE_ZIP_BASE64__)만 지금 값으로 치환한다.
$bootstrapTemplate = @'
param([switch]$SelfTest, [switch]$Packs)

# ===== exe 전용 부트스트랩 (build-exe.ps1 이 자동 생성 — 직접 수정하지 말 것) =====

# 3-5 수정: 같은 exe 두 개를 동시에 실행하면 압축 풀기/삭제가 서로 겹친다 — 전역 뮤텍스로
# 한 개만 돌게 막는다. 이미 하나 떠 있으면 조용히 끝낸다(-SelfTest 가 아닐 때만 안내창).
$script:AskMutex = New-Object System.Threading.Mutex($false, 'Global\AgentStarterKitV2-SingleInstance')
if (-not $script:AskMutex.WaitOne(0)) {
    if (-not $SelfTest) {
        try {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
            [System.Windows.Forms.MessageBox]::Show('이미 실행 중입니다.', '에이전트 스타터팩 v2', 'OK', 'Information') | Out-Null
        } catch {}
    }
    exit 0
}

# 3-1 수정: ps2exe 는 exe 에 들어간 스크립트 "본문"만 실행 정책과 무관하게 돌리고, 그
# 안에서 디스크의 다른 .ps1 을 dot-source 하는 것(아래 steps\_common.ps1 등)은 PC 의
# 실행 정책을 따른다. 일반 Windows 의 기본값(Restricted)에서는 그 dot-source 가 막혀
# GUI 가 반쪽만 뜬다. 현재 프로세스 범위만 Bypass 로 바꿔서 막는다.
$script:AskGpoBlocked = $false
try {
    Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force -ErrorAction Stop
} catch {
    try {
        $policies = Get-ExecutionPolicy -List | Where-Object { $_.Scope -in @('MachinePolicy', 'UserPolicy') -and $_.ExecutionPolicy -ne 'Undefined' }
        if ($policies) { $script:AskGpoBlocked = $true }
    } catch {}
}
if ($script:AskGpoBlocked) {
    if (-not $SelfTest) {
        try {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
            [System.Windows.Forms.MessageBox]::Show(
                "이 PC는 조직 정책(그룹 정책)으로 PowerShell 스크립트 실행이 제한되어 있어 이 설치기를 실행할 수 없습니다.`nPC 관리자에게 문의하세요.",
                '에이전트 스타터팩 v2', 'OK', 'Error') | Out-Null
        } catch {}
    }
    exit 1
}

# steps/install.ps1/templates 를 %LOCALAPPDATA%\AgentStarterKit\installer\ (ASK_HOME 이
# 있고 ASK_TEST_MODE=1 이면 그 가짜 루트 아래)에 푼다. 이미 풀려있고 파일별 SHA256 이
# exe 안에 박아둔 매니페스트와 전부 일치하면(3-2 수정) 다시 풀지 않고 그대로 재사용한다
# — 그래서 첫 실행 한 번만 Windows Defender 의 "처음 보는 파일" 스캔을 타고, 다음
# 실행부터는 바로 뜬다. 하나라도 달라졌으면(변조/손상/버전 변경) 통째로 지우고 새로 푼다.
$script:AskBundleZipBase64 = '__BUNDLE_ZIP_BASE64__'
$script:AskBundleManifestJsonBase64 = '__BUNDLE_MANIFEST_JSON_BASE64__'

function Get-AskLocalAppDataRoot {
    if ($env:ASK_TEST_MODE -eq '1' -and $env:ASK_HOME -and $env:ASK_HOME.Trim()) { return $env:ASK_HOME }
    return $env:LOCALAPPDATA
}

function Test-AskExtractedInstallerValid {
    param([string]$Root, $Manifest)
    if (-not (Test-Path $Root)) { return $false }
    foreach ($prop in $Manifest.PSObject.Properties) {
        $full = Join-Path $Root ($prop.Name -replace '/', '\')
        if (-not (Test-Path $full -PathType Leaf)) { return $false }
        $liveHash = (Get-FileHash -Path $full -Algorithm SHA256).Hash
        if ($liveHash -ne $prop.Value) { return $false }
    }
    return $true
}

function Initialize-BundledInstaller {
    $extractRoot = Join-Path (Get-AskLocalAppDataRoot) 'AgentStarterKit\installer'
    $manifest = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($script:AskBundleManifestJsonBase64)) | ConvertFrom-Json
    if (-not (Test-AskExtractedInstallerValid -Root $extractRoot -Manifest $manifest)) {
        if (Test-Path $extractRoot) { Remove-Item $extractRoot -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path $extractRoot | Out-Null
        $tmpZip = Join-Path ([IO.Path]::GetTempPath()) "agentkit-bundle-$([guid]::NewGuid().ToString('N')).zip"
        [IO.File]::WriteAllBytes($tmpZip, [Convert]::FromBase64String($script:AskBundleZipBase64))
        Expand-Archive -Path $tmpZip -DestinationPath $extractRoot -Force
        Remove-Item $tmpZip -Force
    }
    return $extractRoot
}

$installerRoot = Initialize-BundledInstaller

# -Packs 로 열면(이미 설치된 뒤 "팩 관리"로 재진입) gui.ps1 본문이 처음 화면 대신 바로
# 팩 페이지를 띄운다 — 변수 하나만 두고 평범한 플레인 변수로(gui.ps1 에 두 번째 param()
# 블록을 둘 수 없으므로 $installerRoot 와 같은 가드 패턴 재사용).
$AskStartPage = if ($Packs) { 'packs' } else { 'start' }

if ($SelfTest) {
    # GUI 없이: 압축 풀기(또는 재사용) → install.ps1 -DryRun 을 가짜 ASK_HOME 에 대해
    # 실행 → 결과를 %TEMP% 에 쓰고(3-4 수정 — 예전엔 exe 옆 폴더에 써서, 받은 그대로 빈
    # 폴더에 두고 테스트하는 취지와 안 맞고 exe 가 있는 폴더에 쓰기 권한이 없을 수도
    # 있었다) 그 종료코드로 끝낸다. 풀린 installer 폴더는 다음 실행에 재사용하려고 일부러
    # 안 지운다(3-2 수정 참고).
    $fakeAskHome = if ($env:ASK_HOME) { $env:ASK_HOME } else { Join-Path $env:TEMP "AgentStarterKit-selftest-$([guid]::NewGuid().ToString('N'))" }
    $resultPath = Join-Path $env:TEMP 'AgentStarterKitV2-selftest-result.txt'
    $installScriptPath = Join-Path $installerRoot 'install.ps1'
    $code = 1
    try {
        $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $installScriptPath -AskHome $fakeAskHome -DryRun 2>&1
        $code = $LASTEXITCODE
        ($out | Out-String) | Out-File -FilePath $resultPath -Encoding utf8
    } catch {
        "SELFTEST ERROR: $($_.Exception.Message)" | Out-File -FilePath $resultPath -Encoding utf8
        $code = 1
    }
    exit $code
}

'@

$bootstrap = $bootstrapTemplate.Replace('__BUNDLE_ZIP_BASE64__', $zipBase64).Replace('__BUNDLE_MANIFEST_JSON_BASE64__', $manifestJsonBase64)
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
    # 2-5/3-3 수정: 릴리스에 적을 수 있게 빌드 때마다 exe 의 SHA256 을 출력한다.
    $exeHash = (Get-FileHash -Path $outExe -Algorithm SHA256).Hash
    Write-Host "빌드 완료: $outExe"
    Write-Host "SHA256: $exeHash"
} else {
    Write-Error 'exe 빌드 실패'
    exit 1
}
