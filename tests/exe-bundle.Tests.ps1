<#
  exe 자기완결성 테스트. build-exe.ps1 이 steps/install.ps1/templates 를 exe 안에
  같이 묶어내는지 확인한다 — exe "하나만" 빈 폴더에 떨어뜨려 놓고 숨은 인자
  -SelfTest 로 돌려도(= 옆에 steps/*.ps1 이 전혀 없어도) install.ps1 -DryRun 까지
  끝까지 동작해야 한다. 실제 GUI 는 띄우지 않는다.

  ps2exe 모듈이 없는 PC 에서는 새로 깔라고 강요하지 않고 건너뜀.

  (Describe 블록 맨 위에서 바로 대입한 변수는 Pester 3.4 의 BeforeAll 스코프에
  안 보여서 — 파일 최상단 스크립트 스코프에 둔다. 이 파일의 다른 테스트들과 같은
  패턴: $scratchRoot 처럼 파일 맨 위.)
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
$resultFile = Join-Path $loneDir 'selftest-result.txt'

Describe 'exe 빌드 — steps/install.ps1/templates 를 같이 묶어서 단독으로 동작' {

    if (-not $ps2exeAvailable) {
        It 'ps2exe 모듈이 없음 — 건너뜀 (새 의존성 강제 설치 안 함)' {
            Write-Host '[건너뜀] ps2exe 모듈이 없어 exe 자기완결성 테스트를 건너뜁니다'
            $true | Should Be $true
        }
        return
    }

    BeforeAll {
        & powershell -NoProfile -ExecutionPolicy Bypass -File $buildScript -OutputDir $buildDir 2>&1 | Out-Null

        New-Item -ItemType Directory -Force -Path $loneDir | Out-Null
        if (Test-Path $builtExe) { Copy-Item -Path $builtExe -Destination $loneDir -Force }

        # 빈 폴더에 exe 하나만 둔 상태 — 여기엔 steps/install.ps1/templates 가 전혀 없음.
        $env:ASK_HOME = $fakeAskHome
        if (Test-Path $loneExe) { & $loneExe -SelfTest }

        $deadline = (Get-Date).AddSeconds(30)
        while (-not (Test-Path $resultFile) -and (Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 300
        }
        Remove-Item Env:\ASK_HOME -ErrorAction SilentlyContinue
    }

    AfterAll {
        Get-Process -Name 'AgentStarterKitV2' -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -eq $loneExe } | Stop-Process -Force -ErrorAction SilentlyContinue
        Remove-Item $buildDir -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item $loneDir -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item $fakeAskHome -Recurse -Force -ErrorAction SilentlyContinue
    }

    It '빌드된 exe 가 존재함' {
        $builtExe | Should Exist
    }

    It '빈 폴더에 exe 하나만 두고 -SelfTest 실행해도 결과 파일을 남김' {
        $resultFile | Should Exist
    }

    It '결과 파일에 9단계 dry-run 전체 출력이 들어있고 에러가 없음(= 내부 압축 페이로드로 steps/install.ps1 을 찾아냄)' {
        $content = Get-Content $resultFile -Raw
        $content | Should Match '설치 시작'
        $content | Should Match '설치 완료'
        $content | Should Not Match 'SELFTEST ERROR'
    }

    It 'ASK_HOME 오버라이드를 지켜 진짜 %LOCALAPPDATA%\AgentStarterKit 는 만들지 않음' {
        (Join-Path $env:LOCALAPPDATA 'AgentStarterKit') | Should Not Exist
    }
}
