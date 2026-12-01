<#
.SYNOPSIS
  10단계: 목적별 작업 팩 선택 설치. wildeconforce/claude-packs 마켓플레이스(마켓 이름
  wildeconforce-packs)에서 사용자가 고른 팩(ask-basic 은 항상)을 설치하고, 재실행 때
  체크를 끈 팩은 제거한다. 각 팩의 requires_keys 로 받은 API 키는 명령줄 인자가 아니라
  환경변수로만 받아 사용자 환경변수(HKCU\Environment)에 저장한다 — 로그/화면에 값이
  남지 않는다(06 의 ASK_BOT_TOKEN 과 같은 규칙).

  카탈로그(packs.json)는 기본적으로 마켓플레이스 저장소의 stable 브랜치에서 받아오고,
  실패하거나 모양/값이 허용 목록을 통과하지 못하면(2차 보안점검 6.1/6.2 수정—
  Test-PacksCatalogValid) exe 안에 같이 담아둔 폴백(templates/packs-fallback.json)을 쓴다.
  -PacksSource 로 로컬 경로/다른 깃헙 저장소로 바꾸는 건 -ApiBase 와 같은 이유로
  ASK_TEST_MODE=1 일 때만 허용한다(그렇지 않으면 배포본에서 카탈로그·마켓플레이스 출처를
  임의로 바꾸는 통로가 된다).

  claude plugin marketplace add 는 다시 불러도 "이미 있음"으로 안전하게 끝난다(이 PC의
  claude 2.1.332 로 직접 확인).

  자동 업데이트(-PacksAutoUpdate 'true'/'false')는 2차 보안점검 1.1(가)/5.1 수정으로 기본
  꺼짐이다 — 사용자가 팩 화면의 체크박스로 옵트인해야만 사용자 전역 settings.json 에
  autoUpdate:true 를 쓴다. [switch] 가 아니라 [string]('true'/'false'/빈 문자열)인 이유:
  GUI 체크박스는 이제 "지금 실제 상태"를 보여주므로, 사용자가 체크를 끄는 것도(= 명시적
  꺼짐) 체크를 켜는 것만큼 유효한 선택이어야 하는데, [switch] 로는 "줬다/안 줬다"만 구분돼
  "꺼짐을 명시적으로 골랐다"를 표현할 수 없다(외부 프로세스 경계를 넘는 -Param:$false 전달도
  이 저장소에서 신뢰할 수 없음을 실측했다). 값을 안 주면(빈 문자열) "이번엔 명시적 선택
  없음" — 그러면 바로 아래처럼 이전 settings.json 값을 그대로 이어간다(claude plugin
  marketplace add 가 재등록 때마다 이 필드를 지우므로, 안 그러면 사용자가 켜둔 값이
  설치기를 다시 열 때마다 저절로 꺼진다 — 실측).
#>
param(
    [string]$PacksSelected,
    [string]$PacksSource,
    [string]$AskHome,
    [string]$PacksAutoUpdate,
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

# 2차 보안점검 4.2 수정: 자식 프로세스(claude, winget)를 하나라도 부르기 전에, 가장 먼저
# ASK_PACK_KEY__<이름> 환경변수를 전부 거둬서 이 프로세스의 환경에서 지운다. 과거엔 06~09
# 단계가 먼저 돌고 키를 "읽는 즉시 지우는" 코드가 맨 마지막에 있어서, claude/winget 자식
# 프로세스들이 그 사이 내내 키가 든 환경을 그대로 물려받았다(진단 로그에 찍힐 위험). 카탈로그
# 를 몰라도(아직 못 받았어도) 접두사만으로 전부 거둘 수 있다 — 그래서 가장 위로 올렸다.
$provided = @{}
foreach ($item in @(Get-ChildItem Env: | Where-Object { $_.Name -like 'ASK_PACK_KEY__*' })) {
    $provided[$item.Name.Substring('ASK_PACK_KEY__'.Length)] = $item.Value
    Remove-Item "Env:\$($item.Name)" -ErrorAction SilentlyContinue
}

if (-not $AskHome) { $AskHome = Get-AskHome }
$workspace = Join-Path $AskHome '내-에이전트'

if ($PacksSource -and -not (Test-PacksSourceAllowed -Override $PacksSource)) {
    Write-Error '-PacksSource 는 ASK_TEST_MODE=1 일 때만 허용됩니다'
    exit 1
}
$effectiveSource = if ($PacksSource -and $PacksSource.Trim()) { $PacksSource.Trim() } else { $ASK_PACKS_MARKETPLACE_SOURCE_DEFAULT }
$MARKETPLACE_NAME = $ASK_PACKS_MARKETPLACE_NAME

# 'true'/'false' 문자열을 nullable bool 로. 빈 문자열/인식 못 하는 값은 "이번엔 명시적
# 선택 없음"(=$null) — Resolve-PacksAutoUpdateChoice 가 이전 값을 이어간다.
$explicitAutoUpdateChoice = switch ("$PacksAutoUpdate".Trim().ToLowerInvariant()) {
    'true' { $true }
    'false' { $false }
    default { $null }
}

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
$selSet = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($id in $selectedIds) { if ($id) { [void]$selSet.Add($id) } }
foreach ($p in $catalog) { if ($p.default) { [void]$selSet.Add($p.id) } }
$finalSelectedIds = @($selSet)

$installedPluginIds = @()
try {
    $json = & claude plugin list --json 2>$null
    if ($json) {
        # 외부 프로세스(claude)의 표준출력을 캡처하면 PowerShell 이 줄 단위 문자열 배열로
        # 돌려준다(Get-Content -Raw 가 아님) — ConvertFrom-Json 의 -InputObject 는 배열을
        # 못 받아 바로 예외가 난다(이 저장소에서 실측). 파이프(|)로 넘기면 ConvertFrom-Json
        # 이 여러 입력 줄을 합쳐서 한 JSON 문서로 파싱해준다 — 그래서 반드시 파이프를 쓴다.
        $installedPluginIds = @([Array]($json | ConvertFrom-Json) | ForEach-Object { ("$($_.id)" -split '@')[0] })
    }
} catch {}

$plan = Get-PacksInstallPlan -Catalog $catalog -SelectedIds $finalSelectedIds -InstalledPluginIds $installedPluginIds

# 2차 보안점검 6.1 수정: 설치/제거뿐 아니라 같이 설치될 외부 프로그램까지 "설치할 것" 목록으로
# 미리 보여준다(DryRun 은 화면에, 실제 실행은 로그에 — GUI 는 이 계산을 똑같이 Get-PacksCatalog
# + Get-PacksInstallPlan 로 미리 해서 Job 시작 전에 확인창을 띄운다. 여기서도 한 번 더 남겨
# 터미널로 직접 돌리는 사용자도 확인할 수 있게 한다).
$extToolLines = @()
foreach ($p in $catalog) {
    if ($finalSelectedIds -notcontains $p.id) { continue }
    foreach ($tool in @($p.external_tools)) {
        if (-not $tool -or -not $tool.winget) { continue }
        if (Test-CommandExists -Name $tool.check) { continue }
        $extToolLines += "$($p.name) → $($tool.winget)"
    }
}

if ($DryRun) {
    Write-StepLog -Message "실행 예정: claude plugin marketplace add $(Get-PacksMarketplaceAddTarget -Source $effectiveSource) (이미 있으면 그대로 둠)" -DryRun
    $previewAutoUpdate = Resolve-PacksAutoUpdateChoice -ExplicitChoice $explicitAutoUpdateChoice -PreviousValue (Get-MarketplaceAutoUpdateValue -SettingsPath (Join-Path $AskHome '.claude\settings.json') -MarketplaceName $MARKETPLACE_NAME)
    if ($previewAutoUpdate) {
        Write-StepLog -Message "실행 예정: $(Join-Path $AskHome '.claude\settings.json') 에 extraKnownMarketplaces.$MARKETPLACE_NAME.autoUpdate=true 병합" -DryRun
    } else {
        Write-StepLog -Message '자동 업데이트는 꺼진 채로 둠(기본값 또는 사용자 선택)' -DryRun
    }
    foreach ($p in $plan.ToInstall) { Write-StepLog -Message "실행 예정: claude plugin install $($p.plugin)@$MARKETPLACE_NAME ($($p.name))" -DryRun }
    foreach ($p in $plan.ToUninstall) { Write-StepLog -Message "실행 예정: claude plugin uninstall $($p.plugin)@$MARKETPLACE_NAME ($($p.name) — 선택 해제됨)" -DryRun }
    foreach ($line in $extToolLines) { Write-StepLog -Message "실행 예정: 외부 프로그램 설치 — $line" -DryRun }
    if ($plan.ToInstall.Count -eq 0 -and $plan.ToUninstall.Count -eq 0) {
        Write-StepLog -Message '팩 구성 이미 선택대로 설치됨 — 건너뜀' -DryRun
    }
    exit 0
}

# 팩 저장소 CONTRACT.md §3.1 수정: pack-manager 스킬은 더 이상 마켓플레이스 폴더를 직접
# 찾지 않는다 — 검증을 끝낸 바로 이 카탈로그를 작업 폴더 안의 고정 경로에 그대로 복사해
# 둬야 스킬이 읽을 수 있다(홈 전체를 뒤지는 Glob 폴백을 없앤 대신 설치기가 책임짐).
$askCatalogDir = Join-Path $workspace '.ask'
New-Item -ItemType Directory -Force -Path $askCatalogDir | Out-Null
Set-Utf8NoBomFile -Path (Join-Path $askCatalogDir 'packs.json') -Content ($catalog | ConvertTo-Json -Depth 10)

$globalSettingsPath = Join-Path $AskHome '.claude\settings.json'
# 실제 claude 2.1.332 CLI 로 격리 설정에서 직접 확인(_common.ps1 의 Get-MarketplaceAutoUpdateValue
# 주석 참고): marketplace add 를 이미 등록된 마켓플레이스에 다시 불러도 그 항목을 source 만
# 남기고 다시 쓴다 — add/update 전에 지금 값을 먼저 떠 둬야 사용자가 옵트인해둔 자동 업데이트가
# 설치기를 다시 열 때마다 저절로 꺼지지 않는다.
$previousAutoUpdate = Get-MarketplaceAutoUpdateValue -SettingsPath $globalSettingsPath -MarketplaceName $MARKETPLACE_NAME

Write-StepLog -Message '팩 마켓플레이스 확인 중...'
# 2차 보안점검 1.1(다)/6.1 수정: 고정 없는 main 이 아니라 stable 브랜치에 고정해서 추가한다
# (팩 저장소 CONTRACT.md §6.1 실측 문법 owner/repo#ref — 로컬 경로 소스는 그대로 둔다).
$marketplaceAddTarget = Get-PacksMarketplaceAddTarget -Source $effectiveSource
& claude plugin marketplace add $marketplaceAddTarget --json 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Error "마켓플레이스 추가 실패 (종료코드 $LASTEXITCODE)"
    exit 1
}
# 최신 카탈로그로 갱신(실패해도 설치 자체를 막지 않음 — 방금 add 로 이미 최신일 수 있음).
& claude plugin marketplace update $MARKETPLACE_NAME --json 2>$null | Out-Null

# 2차 보안점검 1.1(가)/5.1 수정: 자동 업데이트는 기본 꺼짐. 사용자가 팩 화면에서 "팩 자동
# 업데이트" 체크박스를 켰을 때(-PacksAutoUpdate)만 옵트인으로 간주한다 — 안 켰으면 바로 위에서
# 떠둔 이전 값을 그대로 이어간다(Resolve-PacksAutoUpdateChoice). Enable-MarketplaceAutoUpdate
# 는 source 가 아직 없으면(= marketplace add 가 settings.json 에 반영이 안 된 드문 경우)
# 아무것도 쓰지 않는다.
$effectiveAutoUpdate = Resolve-PacksAutoUpdateChoice -ExplicitChoice $explicitAutoUpdateChoice -PreviousValue $previousAutoUpdate
try {
    Enable-MarketplaceAutoUpdate -SettingsPath $globalSettingsPath -MarketplaceName $MARKETPLACE_NAME -UserOptedIn:$effectiveAutoUpdate
    if ($effectiveAutoUpdate) {
        Write-StepLog -Message '마켓플레이스 자동 업데이트 켬(사용자 선택, 다음 재시작부터 적용)'
    } else {
        Write-StepLog -Message '자동 업데이트는 꺼진 채로 둠(기본값) — 이 설치기를 다시 열 때만 갱신됩니다'
    }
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

# 선택된 팩들의 external_tools(winget) 설치 — 01/02/04 와 같은 패턴. Install-PackExternalTool
# 자체가 허용 목록 검사 + 설치 시작/결과 로그 + winget 종료코드 확인을 전부 한다(_common.ps1).
foreach ($p in $catalog) {
    if ($finalSelectedIds -notcontains $p.id) { continue }
    foreach ($tool in @($p.external_tools)) {
        if (-not $tool) { continue }
        if (-not (Install-PackExternalTool -Tool $tool)) {
            Write-StepLog -Message "($($p.name) 의 외부 도구($($tool.winget)) 설치 실패 — 무시하고 계속, 나중에 수동 설치 가능)"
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

# 다음에 설치기를 다시 열었을 때(팩 관리) 체크 상태를 그대로 보여주기 위한 기록. (3.3 수정으로
# gui.ps1 은 이제 이 파일보다 `claude plugin list --json` 의 실제 설치 목록을 우선으로 쓰지만,
# claude 를 아직 못 찾는 상황(예: 네트워크 끊김) 대비용 보조 기록으로 계속 남겨둔다.)
New-Item -ItemType Directory -Force -Path (Split-Path $selectionPath -Parent) | Out-Null
Set-Utf8NoBomFile -Path $selectionPath -Content ($finalSelectedIds | ConvertTo-Json -Depth 3)

# 2차 보안점검 6.2/10.1 수정: 위 설치 루프가 전부 "성공"으로 끝나도, ask-basic 이 실제로
# 설치됐는지 claude plugin list --json 으로 다시 확인한다 — 카탈로그가 비정상이어서(예:
# Test-PacksCatalogValid 를 아직 통과 못 하는 예전 버전, 혹은 marketplace 쪽 문제로 install
# 명령이 "성공"을 반환했는데 실제로는 등록이 안 된 경우) 비상 정지/팩 관리 스킬 자체가 없는
# 상태로 "설치 완료"가 되는 일을 막는다.
$finalInstalledPluginIds = @()
$finalInstalledPluginObjs = @()
try {
    $json2 = & claude plugin list --json 2>$null
    if ($json2) {
        # 위와 같은 이유로 파이프를 쓴다(-InputObject 는 외부 프로세스의 줄 배열 출력을 못 받음).
        $finalInstalledPluginObjs = @([Array]($json2 | ConvertFrom-Json))
        $finalInstalledPluginIds = @($finalInstalledPluginObjs | ForEach-Object { ("$($_.id)" -split '@')[0] })
    }
} catch {}
if ($finalInstalledPluginIds -notcontains 'ask-basic') {
    Write-Error 'ask-basic 팩이 실제로 설치되어 있지 않습니다(claude plugin list --json 확인) — 비상 정지/팩 관리 기능을 쓸 수 없는 상태입니다'
    $hadFailure = $true
}

# 팩 저장소 CONTRACT.md §6 수정: 훅을 없앤 대신 pack-manager 스킬이 매번 CHANGELOG 맨 위
# 버전 줄을 이 파일과 비교해서 업데이트 알림을 띄운다. 설치기가 초기값(=지금 상태)을 적어
# 둬야 "설치하자마자 전부 업데이트됨"으로 잘못 뜨지 않는다. CHANGELOG 본문(글머리 bullet)은
# 절대 읽지 않는다(버전 줄 정규식만, Get-PackChangelogVersionLine).
try {
    $lastSeen = Build-PacksLastSeenSnapshot -InstalledPlugins $finalInstalledPluginObjs
    Set-Utf8NoBomFile -Path (Join-Path $askCatalogDir 'lastseen.json') -Content ($lastSeen | ConvertTo-Json -Depth 5)
} catch {
    Write-StepLog -Message "(업데이트 알림 기준값 저장 실패 — 무시하고 계속: $($_.Exception.Message))"
}

if ($hadFailure) { exit 1 }
Write-StepLog -Message '팩 설치 완료'
exit 0
