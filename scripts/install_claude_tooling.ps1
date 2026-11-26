<#
.SYNOPSIS
  Windows PC의 Claude Code(사용자 범위)에 도구를 설치한다.
  클라우드 Default 환경 setup script와 같은 구성 + PC에서만 의미 있는 도구.

.DESCRIPTION
  설치 항목 (한 단계가 실패해도 다음 단계는 계속 진행):
    1. Superpowers 스킬 12개 (MIT, 커밋 22f0b46 고정) -> %USERPROFILE%\.claude\skills
       제외: using-superpowers, brainstorming (모든 작업에 강제로 끼어듦),
             diagnosing-superpowers (플러그인 설치 전용)
       "superpowers:x" 참조는 "x" 로 바꾼다 (플러그인 네임스페이스가 없으므로).
    2. Serena MCP (PyPI serena-agent 2.1.0, GPL-3.0) -> claude mcp add -s user
       레포마다 만드는 .serena/ 는 전역 git ignore 파일에 추가.
    3. Chrome DevTools MCP 1.14.0 (Apache-2.0) -> PC에 설치된 Chrome 사용,
       Google 사용통계 / CrUX 조회 끔, 임시 프로필(--isolated).
    4. RTK (winget rtk-ai.rtk) + rtk init -g     [-SkipRtk 로 생략]
    5. Claude HUD 플러그인 (MIT)                  [-SkipHud 로 생략]
  설치 없이 쓰는 것: ccusage (npx), Context7 (claude.ai 커넥터)

  주의: Linux 클라우드 세션에서 작성됐고 Windows에서 실행 테스트는 하지 않았다.
  같은 구성의 bash 버전(클라우드 setup script)은 실제 설치·연결까지 확인했다.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\install_claude_tooling.ps1
  powershell -ExecutionPolicy Bypass -File scripts\install_claude_tooling.ps1 -SkipRtk -SkipHud
#>
param([switch]$SkipRtk, [switch]$SkipHud)

$ErrorActionPreference = 'Stop'
$results = New-Object System.Collections.Generic.List[string]

function Invoke-Native {
    # 네이티브 명령 실행. 종료 코드가 0이 아니면 예외.
    param([string]$Exe, [string[]]$ArgList)
    & $Exe @ArgList
    if ($LASTEXITCODE -ne 0) { throw "$Exe $($ArgList -join ' ') -> exit $LASTEXITCODE" }
}

function Invoke-NativeQuiet {
    # 실패해도 되는 명령 (예: 아직 없는 MCP 서버 제거). PS 5.1에서 stderr 리다이렉트가
    # 예외로 바뀌지 않도록 이 호출 동안만 ErrorActionPreference를 Continue로 둔다.
    param([string]$Exe, [string[]]$ArgList)
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $Exe @ArgList *> $null } finally { $ErrorActionPreference = $old }
}

function Invoke-Step {
    param([string]$Name, [scriptblock]$Body)
    Write-Host "`n== $Name" -ForegroundColor Cyan
    try {
        & $Body
        $results.Add("[OK]   $Name")
    } catch {
        Write-Warning $_.Exception.Message
        $results.Add("[SKIP] $Name - $($_.Exception.Message)")
    }
}

function Test-Cmd([string]$Name) { [bool](Get-Command $Name -ErrorAction SilentlyContinue) }

function Update-SessionPath {
    # winget/uv 설치 직후 새 PATH를 현재 세션에 반영
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
                [Environment]::GetEnvironmentVariable('Path', 'User')
}

foreach ($c in 'git', 'claude', 'npx') {
    if (-not (Test-Cmd $c)) { throw "$c 이(가) PATH에 없습니다. 먼저 설치한 뒤 다시 실행하세요." }
}

Invoke-Step 'Superpowers 스킬 12개' {
    $skills = Join-Path $HOME '.claude\skills'
    $vendor = Join-Path $HOME '.claude\vendor\superpowers'
    $commit = '22f0b463e7a5e579904dd6211a520321035526f7'
    $names = @(
        'dispatching-parallel-agents', 'executing-plans', 'finishing-a-development-branch',
        'receiving-code-review', 'requesting-code-review', 'subagent-driven-development',
        'systematic-debugging', 'test-driven-development', 'using-git-worktrees',
        'verification-before-completion', 'writing-plans', 'writing-skills')
    New-Item -ItemType Directory -Force -Path $skills, $vendor | Out-Null
    if (-not (Test-Path (Join-Path $vendor '.git'))) { Invoke-Native git @('init', '-q', $vendor) }
    Invoke-Native git @('-C', $vendor, 'fetch', '-q', '--depth', '1', 'https://github.com/obra/superpowers', $commit)
    Invoke-Native git @('-C', $vendor, 'checkout', '-q', 'FETCH_HEAD')
    $utf8 = New-Object System.Text.UTF8Encoding $false
    foreach ($k in $names) {
        $dst = Join-Path $skills $k
        if (Test-Path $dst) { Remove-Item -Recurse -Force $dst }
        Copy-Item -Recurse -Path (Join-Path $vendor "skills\$k") -Destination $dst
        Get-ChildItem -Path $dst -Recurse -Filter '*.md' | ForEach-Object {
            $t = [IO.File]::ReadAllText($_.FullName)
            $n = [regex]::Replace($t, 'superpowers:([a-z][a-z-]*)', '$1')
            if ($n -ne $t) { [IO.File]::WriteAllText($_.FullName, $n, $utf8) }
        }
    }
}

Invoke-Step 'Serena MCP (serena-agent 2.1.0)' {
    if (-not (Test-Cmd 'uv')) { throw 'uv 없음 - winget install astral-sh.uv 후 다시 실행하세요' }
    Invoke-Native uv @('tool', 'install', '-p', '3.13', 'serena-agent==2.1.0')
    Update-SessionPath
    $serena = (Get-Command serena -ErrorAction SilentlyContinue).Source
    if (-not $serena) { $serena = Join-Path $HOME '.local\bin\serena.exe' }
    Invoke-NativeQuiet claude @('mcp', 'remove', '-s', 'user', 'serena')
    Invoke-Native claude @('mcp', 'add', '-s', 'user', 'serena', '--', $serena,
        'start-mcp-server', '--context', 'claude-code', '--project-from-cwd')
    # Serena가 레포마다 만드는 .serena/ 를 전역 git ignore에 추가
    $ign = & git config --global --get core.excludesFile
    if (-not $ign) { $ign = Join-Path $HOME '.config\git\ignore' }
    $ign = $ign -replace '^~', $HOME
    New-Item -ItemType Directory -Force -Path (Split-Path $ign) | Out-Null
    if (-not ((Test-Path $ign) -and (Select-String -Path $ign -SimpleMatch -Quiet -Pattern '.serena/'))) {
        Add-Content -Path $ign -Value '.serena/'
    }
}

Invoke-Step 'Chrome DevTools MCP 1.14.0' {
    # 첫 실행 때 npx 다운로드로 MCP 시작이 시간 초과되지 않게 패키지를 미리 받아 둔다
    Invoke-NativeQuiet npx @('-y', 'chrome-devtools-mcp@1.14.0', '--help')
    Invoke-NativeQuiet claude @('mcp', 'remove', '-s', 'user', 'chrome-devtools')
    # Windows에서 npx 기반 MCP 서버는 cmd /c 로 감싸야 한다
    Invoke-Native claude @('mcp', 'add', '-s', 'user', 'chrome-devtools', '--', 'cmd', '/c', 'npx', '-y',
        'chrome-devtools-mcp@1.14.0', '--isolated', '--no-usage-statistics', '--no-performance-crux')
}

if (-not $SkipRtk) {
    Invoke-Step 'RTK (winget rtk-ai.rtk) + rtk init -g' {
        if (-not (Test-Cmd 'rtk')) {
            if (-not (Test-Cmd 'winget')) { throw 'winget 없음' }
            Invoke-Native winget @('install', '--id', 'rtk-ai.rtk', '-e',
                '--accept-source-agreements', '--accept-package-agreements')
            Update-SessionPath
        }
        Write-Host '  rtk init -g 가 물으면: 텔레메트리 = N, RTK Proxy 설정 = N' -ForegroundColor Yellow
        Invoke-Native rtk @('init', '-g')
        # crates.io의 동명 프로젝트가 아닌지 확인 (정상이면 절감 대시보드가 나온다)
        Invoke-Native rtk @('gain')
    }
}

if (-not $SkipHud) {
    Invoke-Step 'Claude HUD 플러그인' {
        Invoke-NativeQuiet claude @('plugin', 'marketplace', 'add', 'jarrodwatts/claude-hud')
        Invoke-Native claude @('plugin', 'install', 'claude-hud@claude-hud')
    }
}

Write-Host "`n== 결과" -ForegroundColor Cyan
$results | ForEach-Object { Write-Host $_ }
Write-Host @"

남은 수동 단계:
  1. Claude Code 재시작 후 'claude mcp list' 로 serena / chrome-devtools 연결 확인
  2. Claude HUD: Claude Code 안에서 /reload-plugins 다음 /hud
  3. Context7 (모든 Claude 공용): https://claude.ai/customize/connectors
     -> 커스텀 커넥터 추가 -> URL: https://mcp.context7.com/mcp
  4. ccusage (설치 불필요): npx ccusage@20.1.2 daily
  5. RTK를 끄려면: rtk init -g --uninstall
"@
