<#
.SYNOPSIS
  10단계: 목적별 작업 팩 선택 설치. wildeconforce/claude-packs 마켓플레이스(마켓 이름
  wildeconforce-packs)에서 사용자가 고른 팩(ask-basic 은 항상)을 설치하고, 재실행 때
  체크를 끈 팩은 제거한다. 각 팩의 requires_keys 로 받은 API 키는 명령줄 인자가 아니라
  환경변수로만 받아 사용자 환경변수(HKCU\Environment)에 저장한다 — 로그/화면에 값이
  남지 않는다(06 의 ASK_BOT_TOKEN 과 같은 규칙).

  카탈로그(packs.json)는 기본적으로 마켓플레이스 저장소에서 받아오고, 실패하면(오프라인/
  저장소 접근 불가) exe 안에 같이 담아둔 폴백(templates/packs-fallback.json)을 쓴다.
  -PacksSource 로 로컬 경로/다른 깃헙 저장소로 바꾸는 건 -ApiBase 와 같은 이유로
  ASK_TEST_MODE=1 일 때만 허용한다(그렇지 않으면 배포본에서 카탈로그·마켓플레이스 출처를
  임의로 바꾸는 통로가 된다).

  claude plugin marketplace add 는 다시 불러도 "이미 있음"으로 안전하게 끝난다(이 PC의
  claude 2.1.332 로 직접 확인). 마켓플레이스/플러그인의 "자동 업데이트"는 별도 토글이
  없다 — claude --help 의 --bare 설명대로 일반(비-bare) 세션이 시작될 때마다 플러그인
  동기화가 자동으로 돈다. 이 설치기가 만드는 실행기(09단계, start-agent.cmd)는 --bare 를
  안 쓰므로 그걸로 자동 업데이트가 이뤄진다. 그래도 이 단계에서 매번 명시적으로
  `marketplace update` 도 한 번 호출해 이번 실행에서도 최신인지 확실히 한다.
#>
param(
    [string]$PacksSelected,
    [string]$PacksSource,
    [string]$AskHome,
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

$MARKETPLACE_NAME = 'wildeconforce-packs'
$MARKETPLACE_SOURCE_DEFAULT = 'wildeconforce/claude-packs'

if (-not $AskHome) { $AskHome = Get-AskHome }

if ($PacksSource -and -not (Test-PacksSourceAllowed -Override $PacksSource)) {
    Write-Error '-PacksSource 는 ASK_TEST_MODE=1 일 때만 허용됩니다'
    exit 1
}
$effectiveSource = if ($PacksSource -and $PacksSource.Trim()) { $PacksSource.Trim() } else { $MARKETPLACE_SOURCE_DEFAULT }

if (-not (Test-CommandExists -Name 'claude')) {
    Write-Error 'claude 명령을 찾을 수 없음 — 3단계(Claude Code 설치)를 먼저 실행하세요'
    exit 1
}

# 선택 목록: 파라미터(쉼표 목록) > GUI 가 남겨둔 packs-selected.json > 기본 팩만.
$selectionPath = Join-Path $AskHome '.claude\packs-selected.json'
$selectedIds = @()
if ($PacksSelected) {
    $selectedIds = @($PacksSelected -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
} elseif (Test-Path $selectionPath) {
    try { $selectedIds = ConvertFrom-PacksJsonText -Json (Get-Content $selectionPath -Raw) } catch { $selectedIds = @() }
}

$fallbackPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'templates\packs-fallback.json'
$catalog = Get-PacksCatalog -Source $effectiveSource -FallbackPath $fallbackPath

# 기본 팩은 선택 안 해도 항상 켜져 있다 — 카탈로그 기준으로 최종 선택 집합을 고정한다.
$finalSelectedIds = @(New-Object 'System.Collections.Generic.HashSet[string]')
$selSet = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($id in $selectedIds) { if ($id) { [void]$selSet.Add($id) } }
foreach ($p in $catalog) { if ($p.default) { [void]$selSet.Add($p.id) } }
$finalSelectedIds = @($selSet)

$installedPluginIds = @()
try {
    $json = & claude plugin list --json 2>$null
    if ($json) {
        $installedPluginIds = @(($json | ConvertFrom-Json) | ForEach-Object { ("$($_.id)" -split '@')[0] })
    }
} catch {}

$plan = Get-PacksInstallPlan -Catalog $catalog -SelectedIds $finalSelectedIds -InstalledPluginIds $installedPluginIds

if ($DryRun) {
    Write-StepLog -Message "실행 예정: claude plugin marketplace add $effectiveSource (이미 있으면 그대로 둠)" -DryRun
    Write-StepLog -Message "실행 예정: $(Join-Path $AskHome '.claude\settings.json') 에 extraKnownMarketplaces.$MARKETPLACE_NAME.autoUpdate=true 병합" -DryRun
    foreach ($p in $plan.ToInstall) { Write-StepLog -Message "실행 예정: claude plugin install $($p.plugin)@$MARKETPLACE_NAME ($($p.name))" -DryRun }
    foreach ($p in $plan.ToUninstall) { Write-StepLog -Message "실행 예정: claude plugin uninstall $($p.plugin)@$MARKETPLACE_NAME ($($p.name) — 선택 해제됨)" -DryRun }
    if ($plan.ToInstall.Count -eq 0 -and $plan.ToUninstall.Count -eq 0) {
        Write-StepLog -Message '팩 구성 이미 선택대로 설치됨 — 건너뜀' -DryRun
    }
    exit 0
}

Write-StepLog -Message '팩 마켓플레이스 확인 중...'
& claude plugin marketplace add $effectiveSource --json 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Error "마켓플레이스 추가 실패 (종료코드 $LASTEXITCODE)"
    exit 1
}
# 최신 카탈로그로 갱신(실패해도 설치 자체를 막지 않음 — 방금 add 로 이미 최신일 수 있음).
& claude plugin marketplace update $MARKETPLACE_NAME --json 2>$null | Out-Null

# 서드파티 마켓플레이스는 "연결만" 하면 자동 업데이트가 꺼진 채로 등록된다(팩 저장소
# CONTRACT.md 2026-12-01 실측) — 사용자 전역 settings.json 에 autoUpdate:true 를 병합해야
# "연결된 팩은 자동 업데이트"가 실제로 켜진다. 적용은 다음 재시작부터(클로드 공식 동작).
$globalSettingsPath = Join-Path $AskHome '.claude\settings.json'
try {
    Enable-MarketplaceAutoUpdate -SettingsPath $globalSettingsPath -MarketplaceName $MARKETPLACE_NAME
    Write-StepLog -Message '마켓플레이스 자동 업데이트 켬 (다음 재시작부터 적용)'
} catch {
    Write-StepLog -Message "(자동 업데이트 설정 저장 실패 — 무시하고 계속: $($_.Exception.Message))"
}

$hadFailure = $false
foreach ($p in $plan.ToInstall) {
    Write-StepLog -Message "팩 설치 중: $($p.name)"
    & claude plugin install "$($p.plugin)@$MARKETPLACE_NAME" -y --json 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "##ASK:PACK_OK $($p.id)"
    } else {
        Write-Host "##ASK:PACK_FAIL $($p.id)"
        $hadFailure = $true
    }
}
foreach ($p in $plan.ToUninstall) {
    Write-StepLog -Message "팩 제거 중(선택 해제됨): $($p.name)"
    & claude plugin uninstall "$($p.plugin)@$MARKETPLACE_NAME" -y --json 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "##ASK:PACK_OK $($p.id)"
    } else {
        Write-StepLog -Message "(제거 실패 — 무시하고 계속: $($p.name))"
    }
}

# 선택된 팩들의 external_tools(winget) 설치 — 01/02/04 와 같은 패턴.
foreach ($p in $catalog) {
    if ($finalSelectedIds -notcontains $p.id) { continue }
    foreach ($tool in @($p.external_tools)) {
        if (-not $tool) { continue }
        if (-not (Install-PackExternalTool -Tool $tool)) {
            Write-StepLog -Message "($($p.name) 의 외부 도구($($tool.winget)) 설치 실패 — 무시하고 계속, 나중에 수동 설치 가능)"
        }
    }
}

# 키: GUI 가 ASK_PACK_KEY__<env 이름> 환경변수로 1회용으로 넘겨준다(명령줄 인자 없음,
# 06 의 ASK_BOT_TOKEN 과 같은 규칙) — 읽는 즉시 지우고, 값은 Write-StepLog 로 넘기지 않는다.
$provided = @{}
foreach ($p in $catalog) {
    foreach ($k in @($p.requires_keys)) {
        if (-not $k -or -not $k.env) { continue }
        $stagingName = "ASK_PACK_KEY__$($k.env)"
        $val = [Environment]::GetEnvironmentVariable($stagingName, 'Process')
        if ($val) {
            $provided[$k.env] = $val
            Remove-Item "Env:\$stagingName" -ErrorAction SilentlyContinue
        }
    }
}
# ASK_TEST_MODE=1 이면 진짜 Set-UserEnvVar(=레지스트리)를 절대 안 부른다 — 테스트가 실수로
# 잭의 실제 사용자 환경변수를 건드리는 경로를 원천적으로 막는다(Get-AskHome 류와 같은 신뢰
# 경계). ASK_PACK_KEY_TEST_LOG 가 있으면 "어떤 키 이름이 저장되려 했는지"만(값은 제외) 적어
# 테스트가 로직을 끝까지 검증할 수 있게 한다.
$packKeyWriter = if ($env:ASK_TEST_MODE -eq '1') {
    {
        param($Name, $Value)
        if ($env:ASK_PACK_KEY_TEST_LOG) { Add-Content -Path $env:ASK_PACK_KEY_TEST_LOG -Value $Name }
    }
} else {
    { param($Name, $Value) Set-UserEnvVar -Name $Name -Value $Value }
}
$savedKeys = Save-PackKeys -Catalog $catalog -SelectedIds $finalSelectedIds -ProvidedKeys $provided -Writer $packKeyWriter
if ($savedKeys.Count -gt 0) {
    Write-StepLog -Message "$($savedKeys.Count)개의 키를 사용자 환경변수로 저장했습니다 (화면/로그에 값 없음)"
}

# 다음에 설치기를 다시 열었을 때(팩 관리) 체크 상태를 그대로 보여주기 위한 기록.
New-Item -ItemType Directory -Force -Path (Split-Path $selectionPath -Parent) | Out-Null
Set-Utf8NoBomFile -Path $selectionPath -Content ($finalSelectedIds | ConvertTo-Json -Depth 3)

if ($hadFailure) { exit 1 }
Write-StepLog -Message '팩 설치 완료'
exit 0
