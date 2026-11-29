<#
.SYNOPSIS
  8단계: 작업 폴더 생성 — %USERPROFILE%\내-에이전트\ 에 한국어 초보자용
  CLAUDE.md / MEMORY.md 를 복사하고, 이 폴더만 읽기/쓰기 하도록 제한하는
  .claude\settings.json 도 같이 만든다(5-1 수정). 이미 있으면 덮어쓰지 않고 건너뜀
  (사용자가 채워둔 내용을 지우지 않기 위함).

  (4-5 수정: 바탕화면이 아니라 홈 바로 밑에 둔다 — OneDrive 백업이 켜진 PC 에서는
  바탕화면이 자동으로 클라우드에 올라가는데, MEMORY.md 는 활동 기록이라 거기 두면 안 됨.
  바탕화면에는 09 단계가 바로가기만 만든다.)
#>
param(
    [string]$AskHome,
    [switch]$DryRun
)

. "$PSScriptRoot\_common.ps1"

if (-not $AskHome) { $AskHome = Get-AskHome }
$workspace = Join-Path $AskHome '내-에이전트'
$claudeMdPath = Join-Path $workspace 'CLAUDE.md'
$memoryMdPath = Join-Path $workspace 'MEMORY.md'
$settingsPath = Join-Path $workspace '.claude\settings.json'

if ((Test-Path $claudeMdPath) -and (Test-Path $memoryMdPath) -and (Test-Path $settingsPath)) {
    Write-StepLog -Message "작업 폴더 이미 있음 ($workspace) — 건너뜀" -DryRun:$DryRun
    exit 0
}

if ($DryRun) {
    Write-StepLog -Message "실행 예정: $workspace 생성 + CLAUDE.md / MEMORY.md / .claude\settings.json 복사" -DryRun
    exit 0
}

New-Item -ItemType Directory -Force -Path $workspace | Out-Null

$templatesDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'templates'
if (-not (Test-Path $claudeMdPath)) {
    Copy-Item (Join-Path $templatesDir 'starter-CLAUDE.md') $claudeMdPath
}
if (-not (Test-Path $memoryMdPath)) {
    Copy-Item (Join-Path $templatesDir 'starter-MEMORY.md') $memoryMdPath
}
if (-not (Test-Path $settingsPath)) {
    New-Item -ItemType Directory -Force -Path (Split-Path $settingsPath -Parent) | Out-Null
    # 5-1 수정: 기본 권한 모드는 "읽기"에 승인을 받지 않는다 — 토큰이 든 .env, SSH 키,
    # 다른 폴더의 .env 등을 프롬프트 인젝션에 당해 읽어가지 못하도록 명시적으로 막는다.
    $settingsJson = @'
{
  "permissions": {
    "deny": [
      "Read(~/.claude/channels/**)",
      "Edit(~/.claude/**)",
      "Read(~/.ssh/**)",
      "Edit(~/.ssh/**)",
      "Read(**/.env)",
      "Edit(**/.env)",
      "Read(~/AppData/**)",
      "Edit(~/AppData/**)",
      "Edit(./.claude/settings.json)"
    ]
  }
}
'@
    Set-Utf8NoBomFile -Path $settingsPath -Content $settingsJson
}
Write-StepLog -Message "작업 폴더 준비 완료: $workspace"
exit 0
