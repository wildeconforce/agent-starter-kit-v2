<#
  exe 자기완결성 테스트. build-exe.ps1 이 steps/install.ps1/templates 를 exe 안에
  같이 묶어내는지 확인한다 — exe "하나만" 빈 폴더에 떨어뜨려 놓고 숨은 인자
  -SelfTest 로 돌려도(= 옆에 steps/*.ps1 이 전혀 없어도) install.ps1 -DryRun 까지
  끝까지 동작해야 한다. 실제 GUI 는 띄우지 않는다.

  ps2exe 모듈이 없는 PC 에서는 새로 깔라고 강요하지 않고 건너뜀.

  (Describe 블록 맨 위에서 바로 대입한 변수는 Pester 3.4 의 BeforeAll 스코프에
  안 보여서 — 파일 최상단 스크립트 스코프에 둔다. 이 파일의 다른 테스트들과 같은
  패턴: $scratchRoot 처럼 파일 맨 위.)

  (3-4 수정: SelfTest 결과 파일은 exe 옆이 아니라 %TEMP% 의 고정 이름에 씀 — "빈 폴더에
  exe 하나만" 두는 테스트 취지에 맞고, exe 가 있는 폴더에 쓰기 권한이 없는 경우도 피함.
   77-78 수정: "진짜 %LOCALAPPDATA%\AgentStarterKit 가 없어야 한다" 는 이 PC 에서 실제
  설치기를 한 번이라도 돌려본 적이 있으면 항상 실패한다 — 그 디렉터리가 테스트 전부터
  이미 있었다면 "이번 테스트로 새로 생기거나 바뀌지 않았는지"만 비교하도록 바꾼다.
   3-2 수정: 압축 해제 폴더는 매번 새로 풀고 지우는 대신(Defender 가 "처음 보는 파일"마다
  다시 스캔해서 실행마다 수십 초~몇 분이 걸리는 걸 이 PC에서 실측) 고정 경로에 풀고
  재사용한다 — 재사용 전에 파일별 SHA256 을 exe 에 박힌 매니페스트와 대조해서, 누가
  풀린 파일을 몰래 바꿔두면 다음 실행 때 걸려서 새로 풀리는지도 같이 검증한다.)
#>

$repoRoot = Join-Path $PSScriptRoot '..'
$buildScript = Join-Path $repoRoot 'installer\gui\build-exe.ps1'
$ps2exeAvailable = [bool](Get-Module -ListAvailable ps2exe)

$exeName = 'AgentStarterKitV2.exe'
$buildDir = Join-Path $env:TEMP "agentkit-v2-pester-exe-build-$([guid]::NewGuid().ToString('N'))"
$loneDir = Join-Path $env:TEMP "agentkit-v2-pester-exe-lone-$([guid]::NewGuid().ToString('N'))"
$fakeAskHome = Join-Path $env:TEMP "agentkit-v2-pester-exe-askhome-$([guid]::NewGuid().ToString('N'))"
$builtExe = Join-Path $buildDir $exeName
$loneExe = Join-Path $loneDir $exeName
$resultFile = Join-Path $env:TEMP 'AgentStarterKitV2-selftest-result.txt'
$realAgentStarterKitDir = Join-Path $env:LOCALAPPDATA 'AgentStarterKit'

# ps2exe 의 -noConsole 로 빌드한 exe 는 스크립트가 exit 를 불러도 OS 프로세스 종료가
# (호스트 런타임 정리 때문에) 꽤 늦게까지 지연될 수 있다(이 PC에서 실측 — 결과 파일은
# 금방 쓰는데 프로세스는 한참 더 떠 있음). -SelfTest 는 전역 뮤텍스로 한 번에 하나만
# 도므로, 다음 호출이 "이미 실행 중"으로 조용히 아무것도 안 하고 끝나는 걸 피하려면
# 이전 호출의 "결과 파일"뿐 아니라 "프로세스 자체가 끝났는지"까지 확인해야 한다.
function Invoke-SelfTestAndWaitExit {
    param([string]$Exe, [string]$ResultFile, [int]$ResultTimeoutSec = 90, [int]$ExitTimeoutSec = 60)
    Remove-Item $ResultFile -Force -ErrorAction SilentlyContinue
    $proc = Start-Process -FilePath $Exe -ArgumentList '-SelfTest' -PassThru
    $deadline = (Get-Date).AddSeconds($ResultTimeoutSec)
    while (-not (Test-Path $ResultFile) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 300 }
    $exitDeadline = (Get-Date).AddSeconds($ExitTimeoutSec)
    while (-not $proc.HasExited -and (Get-Date) -lt $exitDeadline) { Start-Sleep -Milliseconds 300 }
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    return (Test-Path $ResultFile)
}

Describe 'exe 빌드 — steps/install.ps1/templates 를 같이 묶어서 단독으로 동작' {

    if (-not $ps2exeAvailable) {
        It 'ps2exe 모듈이 없음 — 건너뜀 (새 의존성 강제 설치 안 함)' {
            Write-Host '[건너뜀] ps2exe 모듈이 없어 exe 자기완결성 테스트를 건너뜁니다'
            $true | Should Be $true
        }
        return
    }

    BeforeAll {
        # 실제 설치기를 이전에 한 번이라도 돌려본 PC 라면 이 디렉터리가 이미 있을 수
        # 있다 — "없어야 한다"가 아니라 "이번 테스트로 안 바뀌어야 한다"를 보려고 미리
        # 스냅샷을 떠둔다.
        $script:realDirExistedBefore = Test-Path $realAgentStarterKitDir
        $script:realDirCountBefore = if ($script:realDirExistedBefore) {
            (Get-ChildItem $realAgentStarterKitDir -Recurse -ErrorAction SilentlyContinue | Measure-Object).Count
        } else { $null }

        Remove-Item $resultFile -Force -ErrorAction SilentlyContinue

        & powershell -NoProfile -ExecutionPolicy Bypass -File $buildScript -OutputDir $buildDir 2>&1 | Out-Null

        New-Item -ItemType Directory -Force -Path $loneDir | Out-Null
        if (Test-Path $builtExe) { Copy-Item -Path $builtExe -Destination $loneDir -Force }

        # 새로 빌드된(=처음 보는 해시의) 서명 없는 exe 는 Defender 실시간 보호의 클라우드
        # 평판 조회 때문에 "처음 실행"이 몇 초~몇 분 느려질 수 있다 — 미리 한 번 검사해서
        # 평판을 확정해두면 뒤의 -SelfTest 실행이 그 지연 없이 바로 끝난다.
        $mpCmdRun = 'C:\Program Files\Windows Defender\MpCmdRun.exe'
        if ((Test-Path $loneExe) -and (Test-Path $mpCmdRun)) {
            & $mpCmdRun -Scan -ScanType 3 -File $loneExe 2>&1 | Out-Null
        }

        # 빈 폴더에 exe 하나만 둔 상태 — 여기엔 steps/install.ps1/templates 가 전혀 없음.
        $env:ASK_TEST_MODE = '1'
        $env:ASK_HOME = $fakeAskHome
        if (Test-Path $loneExe) { Invoke-SelfTestAndWaitExit -Exe $loneExe -ResultFile $resultFile | Out-Null }
        Remove-Item Env:\ASK_HOME -ErrorAction SilentlyContinue
        Remove-Item Env:\ASK_TEST_MODE -ErrorAction SilentlyContinue
    }

    AfterAll {
        Get-Process -Name 'AgentStarterKitV2' -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -eq $loneExe } | Stop-Process -Force -ErrorAction SilentlyContinue
        Remove-Item $buildDir -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item $loneDir -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item $fakeAskHome -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item $resultFile -Force -ErrorAction SilentlyContinue
    }

    It '빌드된 exe 가 존재함' {
        $builtExe | Should Exist
    }

    It '빈 폴더에 exe 하나만 두고 -SelfTest 실행해도 %TEMP% 에 결과 파일을 남김' {
        $resultFile | Should Exist
    }

    It '결과 파일에 9단계 dry-run 전체 출력이 들어있고 에러가 없음(= 내부 압축 페이로드로 steps/install.ps1 을 찾아냄)' {
        $content = Get-Content $resultFile -Raw
        $content | Should Match '설치 시작'
        $content | Should Match '설치 완료'
        $content | Should Not Match 'SELFTEST ERROR'
    }

    It 'ASK_HOME 오버라이드를 지켜 진짜 %LOCALAPPDATA%\AgentStarterKit 를 새로 만들거나 내용을 바꾸지 않음 (77-78 수정)' {
        if ($script:realDirExistedBefore) {
            $realAgentStarterKitDir | Should Exist
            $countAfter = (Get-ChildItem $realAgentStarterKitDir -Recurse -ErrorAction SilentlyContinue | Measure-Object).Count
            $countAfter | Should Be $script:realDirCountBefore
        } else {
            $realAgentStarterKitDir | Should Not Exist
        }
    }

    It '압축 해제된 installer 폴더가 고정 경로(가짜 AskHome 아래)에 재사용되게 남아있음' {
        (Join-Path $fakeAskHome 'AgentStarterKit\installer\install.ps1') | Should Exist
    }

    Context '풀린 파일이 변조되면(매니페스트 불일치) 다음 실행 때 다시 풀어서 되돌림 (3-2 수정)' {
        $tamperedFile = Join-Path $fakeAskHome 'AgentStarterKit\installer\steps\01-git.ps1'

        It '변조 전: 두 번째 -SelfTest 실행도 정상 결과를 남김(이미 검증된 내용 재사용)' {
            $env:ASK_TEST_MODE = '1'; $env:ASK_HOME = $fakeAskHome
            $ok = Invoke-SelfTestAndWaitExit -Exe $loneExe -ResultFile $resultFile
            Remove-Item Env:\ASK_HOME -ErrorAction SilentlyContinue
            Remove-Item Env:\ASK_TEST_MODE -ErrorAction SilentlyContinue
            $ok | Should Be $true
        }

        It '풀린 steps\01-git.ps1 을 몰래 바꿔둠(= 같은 사용자 권한의 다른 프로그램을 가정)' {
            $tamperedFile | Should Exist
            Add-Content -Path $tamperedFile -Value "`n# TAMPERED $([guid]::NewGuid())"
        }

        It '변조 후 다시 -SelfTest 를 돌리면 매니페스트 불일치를 감지해 새로 풀고, 변조 내용은 사라짐' {
            $env:ASK_TEST_MODE = '1'; $env:ASK_HOME = $fakeAskHome
            $ok = Invoke-SelfTestAndWaitExit -Exe $loneExe -ResultFile $resultFile
            Remove-Item Env:\ASK_HOME -ErrorAction SilentlyContinue
            Remove-Item Env:\ASK_TEST_MODE -ErrorAction SilentlyContinue

            $ok | Should Be $true
            (Get-Content $resultFile -Raw) | Should Match '설치 완료'
            (Get-Content $tamperedFile -Raw) | Should Not Match 'TAMPERED'
        }
    }
}
