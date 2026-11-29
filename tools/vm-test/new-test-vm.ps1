<#
.SYNOPSIS
  깨끗한 Windows 11 가상 PC(VirtualBox)를 만들어 AgentStarterKitV2.exe 를 실제로 시험한다.
  개발용 도구 — 배포 exe 에는 들어가지 않는다. 점검 항목은 docs/clean-pc-checklist.md.

.EXAMPLE
  .\tools\vm-test\new-test-vm.ps1                # VirtualBox 설치 → ISO 준비 → 가상 PC 생성·윈도우 자동 설치
  .\tools\vm-test\new-test-vm.ps1 -Snapshot      # 윈도우 바탕화면이 뜬 뒤 1회: 깨끗한 상태 저장
  .\tools\vm-test\new-test-vm.ps1 -Reset         # 시험 후: 깨끗한 상태로 되돌리기
  .\tools\vm-test\new-test-vm.ps1 -UpdateExe     # 새로 빌드한 exe 를 공유 폴더에 다시 넣기
  .\tools\vm-test\new-test-vm.ps1 -Remove        # 가상 PC 와 디스크 통째로 삭제
#>
param(
    [string]$Name = 'ask-clean-win11',
    [string]$VmRoot = (Join-Path $env:USERPROFILE 'VirtualBox VMs'),
    [string]$IsoPath = '',
    [int]$MemoryMB = 6144,
    [int]$Cpus = 4,
    [int]$DiskGB = 64,
    [int]$MinFreeGB = 45,
    [switch]$Snapshot,
    [switch]$Reset,
    [switch]$UpdateExe,
    [switch]$Remove
)
$ErrorActionPreference = 'Stop'

$repo = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$exe = Join-Path $repo 'installer\gui\dist\AgentStarterKitV2.exe'
$share = Join-Path $VmRoot "$Name-share"
$vbm = Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'

function Vbm {
    & $vbm @args
    if ($LASTEXITCODE -ne 0) { throw "VBoxManage $($args -join ' ') 실패 (종료코드 $LASTEXITCODE)" }
}

function Copy-Exe {
    if (-not (Test-Path $exe)) { throw "exe 가 없습니다. 먼저 빌드: .\installer\gui\build-exe.ps1" }
    New-Item -ItemType Directory -Force -Path $share | Out-Null
    # 공유 폴더에는 exe 하나만 둔다(점검표 3-4: 빈 폴더에 exe 만).
    Get-ChildItem $share -Force | Remove-Item -Recurse -Force
    Copy-Item $exe $share
    $hash = (Get-FileHash (Join-Path $share 'AgentStarterKitV2.exe') -Algorithm SHA256).Hash
    Write-Host "exe 넣음: $share  (SHA256 $hash)"
}

function Test-VmExists { (& $vbm list vms) -match "^`"$([regex]::Escape($Name))`"" }

# ── 이미 만든 가상 PC 다루기 ──────────────────────────────────────────
if ($Snapshot -or $Reset -or $UpdateExe -or $Remove) {
    if (-not (Test-Path $vbm)) { throw 'VirtualBox 가 설치돼 있지 않습니다.' }
    if (-not (Test-VmExists)) { throw "가상 PC '$Name' 이 없습니다." }
    if ($UpdateExe) { Copy-Exe }
    if ($Snapshot) {
        Vbm snapshot $Name take clean-install --description '윈도우 설치 직후, exe 실행 전' --live
        Write-Host "깨끗한 상태 저장 완료(clean-install). 시험 후 -Reset 으로 되돌립니다."
    }
    if ($Reset) {
        & $vbm controlvm $Name poweroff 2>$null | Out-Null
        Start-Sleep -Seconds 3
        Vbm snapshot $Name restore clean-install
        Vbm startvm $Name --type gui
        Write-Host '깨끗한 상태로 되돌리고 다시 켰습니다.'
    }
    if ($Remove) {
        & $vbm controlvm $Name poweroff 2>$null | Out-Null
        Start-Sleep -Seconds 3
        Vbm unregistervm $Name --delete
        if (Test-Path $share) { Remove-Item $share -Recurse -Force }
        Write-Host "가상 PC '$Name' 삭제 완료."
    }
    return
}

# ── 0. 디스크 여유 확인 ───────────────────────────────────────────────
$drive = Get-PSDrive -Name ((Split-Path $VmRoot -Qualifier).TrimEnd(':'))
$freeGB = [math]::Floor($drive.Free / 1GB)
if ($freeGB -lt $MinFreeGB) {
    throw "$($drive.Name): 여유 ${freeGB}GB — 가상 PC 에는 ${MinFreeGB}GB 이상 필요합니다(윈도우 ISO 6GB + 가상 디스크 25~40GB). 정리 후 다시 실행하세요."
}
Write-Host "디스크 여유 ${freeGB}GB — 충분합니다."

# ── 1. VirtualBox ─────────────────────────────────────────────────────
if (-not (Test-Path $vbm)) {
    Write-Host 'VirtualBox 설치 중... (관리자 승인 창이 뜨면 "예")'
    winget install --id Oracle.VirtualBox -e --source winget --accept-package-agreements --accept-source-agreements
    if (-not (Test-Path $vbm)) { throw 'VirtualBox 설치를 확인하지 못했습니다. 설치 후 다시 실행하세요.' }
}
Write-Host "VirtualBox: $(& $vbm --version)"
if ((Get-CimInstance Win32_ComputerSystem).HypervisorPresent) {
    Write-Host '참고: 이 PC 는 Hyper-V(가상화 기반 보안)가 켜져 있어 VirtualBox 가 느린 호환 모드로 돕니다. 설치가 오래 걸릴 수 있습니다.'
}

# ── 2. 윈도우 11 ISO ──────────────────────────────────────────────────
if (-not $IsoPath) {
    $downloads = Join-Path $env:USERPROFILE 'Downloads'
    $find = { Get-ChildItem $downloads -Filter 'Win11*.iso' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1 }
    $iso = & $find
    if (-not $iso) {
        Write-Host '윈도우 11 ISO 가 없습니다. 마이크로소프트 공식 페이지를 엽니다:'
        Write-Host '  "Windows 11 디스크 이미지(ISO) 다운로드" → Windows 11 선택 → 한국어 → 64비트 다운로드'
        Start-Process 'https://www.microsoft.com/ko-kr/software-download/windows11'
        Write-Host '다운로드 폴더에 Win11*.iso 가 다 받아질 때까지 기다립니다(최대 2시간)...'
        $deadline = (Get-Date).AddHours(2)
        $lastSize = -1
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Seconds 20
            $iso = & $find
            # 받는 중이면 브라우저가 .crdownload 등 다른 이름을 쓰므로, 이름이 .iso 이고 크기가 멈춘 것만 인정.
            if ($iso -and $iso.Length -gt 4GB -and $iso.Length -eq $lastSize) { break }
            $lastSize = if ($iso) { $iso.Length } else { -1 }
            $iso = $null
        }
        if (-not $iso) { throw 'ISO 를 찾지 못했습니다. 받은 뒤 -IsoPath 로 경로를 넘겨 다시 실행하세요.' }
    }
    $IsoPath = $iso.FullName
}
if (-not (Test-Path $IsoPath)) { throw "ISO 없음: $IsoPath" }
Write-Host "ISO: $IsoPath"

# ── 3. 가상 PC 만들기 + 윈도우 자동 설치 ─────────────────────────────
if (Test-VmExists) { throw "가상 PC '$Name' 이 이미 있습니다. 되돌리기는 -Reset, 새로 만들려면 -Remove 후 다시." }
Copy-Exe

$vmDir = Join-Path $VmRoot $Name
$disk = Join-Path $vmDir "$Name.vdi"
Vbm createvm --name $Name --ostype Windows11_64 --register --basefolder $VmRoot
Vbm modifyvm $Name --memory $MemoryMB --cpus $Cpus --firmware efi --tpm-type 2.0 `
    --graphicscontroller vboxsvga --vram 128 --nic1 nat --clipboard-mode bidirectional
Vbm createmedium disk --filename $disk --size ($DiskGB * 1024) --variant Standard
Vbm storagectl $Name --name SATA --add sata --controller IntelAhci --portcount 2
Vbm storageattach $Name --storagectl SATA --port 0 --device 0 --type hdd --medium $disk
Vbm sharedfolder add $Name --name ask --hostpath $share --readonly --automount

# 시험용 로컬 계정. 이 가상 PC 밖에서는 의미 없는 값이라 파일로 남겨 둔다.
$password = -join ((48..57) + (65..90) + (97..122) | Get-Random -Count 14 | ForEach-Object { [char]$_ })
Set-Content -Path (Join-Path $vmDir 'login.txt') -Value "계정: tester`r`n비밀번호: $password" -Encoding UTF8

Vbm unattended install $Name --iso=$IsoPath --user=tester --password=$password --full-user-name=tester `
    --locale=ko_KR --country=KR --time-zone='Korea Standard Time' --install-additions --start-vm=gui

Write-Host ''
Write-Host '윈도우 자동 설치를 시작했습니다(30분~1시간). 그동안 가상 PC 창은 건드리지 마세요.'
Write-Host "로그인 정보: $(Join-Path $vmDir 'login.txt')"
Write-Host '바탕화면이 뜨면:'
Write-Host '  1) 이 PC 에서  .\tools\vm-test\new-test-vm.ps1 -Snapshot   (깨끗한 상태 저장)'
Write-Host '  2) 가상 PC 탐색기 → 네트워크 드라이브의 "ask" 폴더 → AgentStarterKitV2.exe 를 바탕화면에 복사해 실행'
Write-Host '  3) docs/clean-pc-checklist.md 순서대로 점검, 끝나면 -Reset 으로 되돌려 다시 시험'
