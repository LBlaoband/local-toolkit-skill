#Requires -Version 5.1
<#
.SYNOPSIS
  Automated test suite for skills/local-toolkit/scripts/probe.ps1
#>

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path $PSScriptRoot -Parent
$probe = Join-Path $repoRoot 'skills\local-toolkit\scripts\probe.ps1'

$passed = 0
$failed = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if ($Condition) {
        Write-Output "[PASS] $Message"
        $script:passed++
    } else {
        Write-Output "[FAIL] $Message"
        $script:failed++
    }
}

function Run-ProbeJson {
    param([string[]]$ExtraArgs = @())
    $allArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $probe) + $ExtraArgs
    $raw = & powershell @allArgs
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "probe.ps1 exited with code $exitCode"
    }
    $text = ($raw -join "`n").Trim()
    return ($text | ConvertFrom-Json)
}

$tempBase = Join-Path ([System.IO.Path]::GetTempPath()) ("lt_ps_test_" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tempBase -Force | Out-Null

try {
    # 1. Live host probe (--no-cache)
    $live = Run-ProbeJson @('--no-cache')
    Assert-True ($live.meta.schema -eq 1) "Live probe emits schema v1"
    Assert-True ($live.meta.cached -eq $false) "Live --no-cache returns cached=false"
    Assert-True ($live.os.family -eq 'windows') "Live OS family is windows"
    Assert-True ($live.shell.active -match '^(powershell|pwsh)-') "Active shell detected ($($live.shell.active))"
    Assert-True (-not [string]::IsNullOrWhiteSpace($live.workspace.cwd)) "Workspace CWD populated"
    Assert-True ($null -ne $live.routing.file_find -and $null -ne $live.routing.text_search) "Routing table computed"

    # Verify Windows Store python stub is never selected
    if ($live.tools.python) {
        $pyCmd = Get-Command $live.tools.python -CommandType Application -All -ErrorAction SilentlyContinue |
                 Where-Object { $_.Source -notlike '*\Microsoft\WindowsApps\*' } | Select-Object -First 1
        Assert-True ($null -ne $pyCmd) "Detected python ($($live.tools.python)) resolves to non-WindowsApps binary"
    } else {
        Assert-True $true "No non-stub python on PATH (acceptable)"
    }

    # 2. Cache lifecycle: miss -> hit -> --refresh -> PATH change invalidation
    $cacheDir = Join-Path $tempBase 'cache'
    $r1 = Run-ProbeJson @('--cache-dir', $cacheDir)
    Assert-True ($r1.meta.cached -eq $false) "Cache first run is a miss (cached=false)"

    $r2 = Run-ProbeJson @('--cache-dir', $cacheDir)
    Assert-True ($r2.meta.cached -eq $true) "Cache second run is a hit (cached=true)"

    $r3 = Run-ProbeJson @('--cache-dir', $cacheDir, '--refresh')
    Assert-True ($r3.meta.cached -eq $false) "--refresh bypasses cache (cached=false)"

    $origPath = $env:PATH
    try {
        # Ephemeral per-command agent shim dirs must NOT bust the cache key
        $env:PATH = "C:\Users\demo\.gemini\antigravity\plugin_cli_shims\agy-plugin-cli-111111;$origPath"
        $rShim1 = Run-ProbeJson @('--cache-dir', $cacheDir)
        $env:PATH = "C:\Users\demo\.gemini\antigravity\plugin_cli_shims\agy-plugin-cli-999999;$origPath"
        $rShim2 = Run-ProbeJson @('--cache-dir', $cacheDir)
        Assert-True ($rShim1.meta.cached -eq $true -and $rShim2.meta.cached -eq $true) "Rotating agy-plugin-cli-* ephemeral shims still hits existing cache"

        # Quoted / trailing-slash / duplicate PATH entries in existing order normalize identically
        $firstSeg = ($origPath -split ';' | Where-Object { $_ } | Select-Object -First 1).Trim('"').TrimEnd('\', '/')
        $env:PATH = "$origPath;;`"$firstSeg\`";$($firstSeg -replace '\\','/')/"
        $rDirty = Run-ProbeJson @('--cache-dir', $cacheDir)
        Assert-True ($rDirty.meta.cached -eq $true) "Quoted/duplicate/trailing-slash PATH segments normalize to same cache key"

        # Real Temp toolchain dirs MUST still invalidate the cache key
        $extraDir = Join-Path $tempBase 'extra_path'
        New-Item -ItemType Directory -Path $extraDir -Force | Out-Null
        $env:PATH = "$extraDir;$origPath"
        $r4 = Run-ProbeJson @('--cache-dir', $cacheDir)
        Assert-True ($r4.meta.cached -eq $false) "Mutating PATH (including Temp toolchain dir) still auto-invalidates cache key"

        # Installing/removing a binary INSIDE an existing PATH dir auto-invalidates cache in-place (zero orphan files)
        $mtimeCache = Join-Path $tempBase 'mtime_cache'
        $watchBin = Join-Path $tempBase 'watch_bin'
        New-Item -ItemType Directory -Path $watchBin -Force | Out-Null
        $env:PATH = "$watchBin;$env:SystemRoot\System32;$env:SystemRoot\System32\WindowsPowerShell\v1.0"
        $mt1 = Run-ProbeJson @('--cache-dir', $mtimeCache)
        $mt2 = Run-ProbeJson @('--cache-dir', $mtimeCache)
        Assert-True ($mt1.meta.cached -eq $false -and $mt2.meta.cached -eq $true -and $null -eq $mt2.tools.jq) "Existing PATH dir hits cache before new tool install"

        Start-Sleep -Milliseconds 30
        Set-Content -Path (Join-Path $watchBin 'jq.cmd') -Value "@echo off`r`necho jq-1.7" -Encoding Ascii
        $mt3 = Run-ProbeJson @('--cache-dir', $mtimeCache)
        $mt4 = Run-ProbeJson @('--cache-dir', $mtimeCache)
        $mtFiles = @(Get-ChildItem -LiteralPath $mtimeCache -Filter 'machine_*.json')
        Assert-True ($mt3.meta.cached -eq $false -and $mt3.tools.jq -eq 'jq' -and $mt3.routing.json -eq 'jq') "Installing jq into existing PATH dir auto-invalidates cache and detects jq immediately"
        Assert-True ($mt4.meta.cached -eq $true -and $mt4.tools.jq -eq 'jq' -and $mtFiles.Count -eq 1) "Subsequent run hits updated single cache file in-place (files=$($mtFiles.Count))"

        Start-Sleep -Milliseconds 30
        Remove-Item -LiteralPath (Join-Path $watchBin 'jq.cmd') -Force
        $mt5 = Run-ProbeJson @('--cache-dir', $mtimeCache)
        Assert-True ($mt5.meta.cached -eq $false -and $null -eq $mt5.tools.jq) "Removing jq from existing PATH dir auto-invalidates cache immediately"
    } finally {
        $env:PATH = $origPath
    }

    # 3. Read-only / unwritable cache dir degrades gracefully
    $blockerFile = Join-Path $tempBase 'not_a_dir'
    Set-Content -Path $blockerFile -Value 'blocker' -Encoding Ascii
    $rRo = Run-ProbeJson @('--cache-dir', $blockerFile)
    Assert-True ($rRo.meta.schema -eq 1 -and $rRo.meta.cached -eq $false) "Unwritable cache dir degrades gracefully without error"

    # 3b. Corrupt cache file self-heal & expired TTL refresh (isolated dir so hash sort order never matters)
    $healDir = Join-Path $tempBase 'cache_heal'
    $null = Run-ProbeJson @('--cache-dir', $healDir)
    $cFile = (Get-ChildItem $healDir -Filter 'machine_*.json' | Select-Object -First 1).FullName
    Assert-True ($null -ne $cFile) "Isolated cache file created for self-heal test"
    [IO.File]::WriteAllText($cFile, '{{{broken json')
    $rHeal = Run-ProbeJson @('--cache-dir', $healDir)
    Assert-True ($rHeal.meta.schema -eq 1 -and $rHeal.meta.cached -eq $false) "Corrupt cache JSON self-heals cleanly"

    $cObj = [IO.File]::ReadAllText($cFile) | ConvertFrom-Json
    $cObj.probed_at_unix = 1000
    [IO.File]::WriteAllText($cFile, ($cObj | ConvertTo-Json -Depth 6 -Compress))
    $rExp = Run-ProbeJson @('--cache-dir', $healDir)
    Assert-True ($rExp.meta.cached -eq $false) "Expired TTL cache refreshes automatically"

    # 3c. Chinese UTF-8 + spaces + [id] brackets + single-quote + $ in CWD & git worktree (.git file)
    $zhDir = Join-Path $tempBase "测试目录 (2026) & [id] it's `$1\nested"
    [void][IO.Directory]::CreateDirectory($zhDir)
    [IO.File]::WriteAllText((Join-Path (Split-Path $zhDir -Parent) '.git'), 'gitdir: ../fake', (New-Object Text.UTF8Encoding($false)))
    $savedLoc = (Get-Location).ProviderPath
    try {
        Set-Location -LiteralPath $zhDir
        # Also sync Win32 CWD so spawned child powershell.exe inherits the [id] path directly (testing the PS 5.1 [id] fallback workaround!)
        $prevWinCwd = [IO.Directory]::GetCurrentDirectory()
        [IO.Directory]::SetCurrentDirectory($zhDir)
        try {
            $rZh = Run-ProbeJson @('--no-cache')
            Assert-True ($rZh.workspace.is_git -eq $true -and $rZh.workspace.cwd.EndsWith("测试目录 (2026) & [id] it's `$1/nested")) ("Handles Chinese/space/[id]/quote/`$ CWD and git worktree ({0})" -f $rZh.workspace.cwd)
        } finally {
            [IO.Directory]::SetCurrentDirectory($prevWinCwd)
        }
    } finally {
        Set-Location -LiteralPath $savedLoc
    }

    # 4. Mock binary disambiguation & hung es.cmd process-tree timeout kill
    $mockHungEs = Join-Path $tempBase 'mock_hung_es'
    New-Item -ItemType Directory -Path $mockHungEs -Force | Out-Null
    Set-Content -Path (Join-Path $mockHungEs 'es.cmd') -Value "@echo off`r`nping -n 6 127.0.0.1 >nul`r`nexit /b 0" -Encoding Ascii

    $mockBin1 = Join-Path $tempBase 'mock_fake_sg_mf_yq'
    New-Item -ItemType Directory -Path $mockBin1 -Force | Out-Null
    Set-Content -Path (Join-Path $mockBin1 'sg.cmd') -Value "@echo off`r`necho Usage: sg group [[-c] command]`r`nexit /b 1" -Encoding Ascii
    Set-Content -Path (Join-Path $mockBin1 'yq.cmd') -Value "@echo off`r`necho yq (https://github.com/mikefarah/yq/) version v4.44.1" -Encoding Ascii

    $mockBin2 = Join-Path $tempBase 'mock_real_sg_kislyuk_yq'
    New-Item -ItemType Directory -Path $mockBin2 -Force | Out-Null
    Set-Content -Path (Join-Path $mockBin2 'sg.cmd') -Value "@echo off`r`necho ast-grep 0.30.0" -Encoding Ascii
    Set-Content -Path (Join-Path $mockBin2 'yq.cmd') -Value "@echo off`r`necho yq 3.2.3" -Encoding Ascii

    # Mock WindowsApps shadowing + PyYAML presence/absence
    $mockWinApps = Join-Path $tempBase 'Microsoft\WindowsApps'
    $mockRealPyNoYaml = Join-Path $tempBase 'mock_py_noyaml'
    $mockRealPyYaml = Join-Path $tempBase 'mock_py_yaml'
    $mockPyLauncher = Join-Path $tempBase 'mock_py_launcher'
    New-Item -ItemType Directory -Path $mockWinApps, $mockRealPyNoYaml, $mockRealPyYaml, $mockPyLauncher -Force | Out-Null
    Set-Content -Path (Join-Path $mockWinApps 'python.cmd') -Value "@echo off`r`necho STORE STUB>&2`r`nexit /b 9009" -Encoding Ascii
    Set-Content -Path (Join-Path $mockRealPyNoYaml 'python.cmd') -Value "@echo off`r`nif ""%~1""==""--version"" (echo Python 3.12.5 & exit /b 0)`r`nexit /b 1" -Encoding Ascii
    Set-Content -Path (Join-Path $mockRealPyYaml 'python.cmd') -Value "@echo off`r`nif ""%~1""==""--version"" (echo Python 3.12.5 & exit /b 0)`r`necho PY_YAML_OK`r`nexit /b 0" -Encoding Ascii
    Set-Content -Path (Join-Path $mockPyLauncher 'py.cmd') -Value "@echo off`r`nif ""%~1""==""--version"" (echo Python 3.12.5 & exit /b 0)`r`nexit /b 1" -Encoding Ascii

    $winSys = "$env:SystemRoot\System32;$env:SystemRoot\System32\WindowsPowerShell\v1.0"
    try {
        $env:PATH = "$mockHungEs;$winSys"
        $swH = [Diagnostics.Stopwatch]::StartNew()
        $rHung = Run-ProbeJson @('--no-cache')
        $swH.Stop()
        Assert-True ($rHung.tools.es -eq 'service_stopped' -and $swH.ElapsedMilliseconds -lt 3500) ("Hung es.cmd process tree killed within timeout ({0}ms)" -f $swH.ElapsedMilliseconds)

        $env:PATH = "$mockBin1;$winSys"
        $m1 = Run-ProbeJson @('--no-cache')
        Assert-True ($null -eq $m1.tools.ast_grep) "Fake shadow-utils sg.cmd is REJECTED as ast-grep"
        Assert-True ($m1.tools.yq.flavor -eq 'mikefarah') "Mike Farah yq classified as flavor=mikefarah"
        Assert-True ($m1.routing.yaml -eq 'yq:mikefarah') "YAML routing uses yq:mikefarah"
        Assert-True ($m1.routing.file_find -eq 'Get-ChildItem') "Minimal PATH degrades file_find to Get-ChildItem"
        Assert-True ($m1.routing.text_search -eq 'Select-String') "Minimal PATH degrades text_search to Select-String"
        Assert-True ($null -eq $m1.tools.tree -and $m1.routing.tree -eq 'Get-ChildItem') "Windows built-in tree.com is rejected; routing.tree degrades to Get-ChildItem"
        $missingTools = @($m1.missing_recommended | ForEach-Object { $_.tool })
        Assert-True (($missingTools -contains 'rg') -and ($missingTools -contains 'fd')) "Minimal PATH recommends missing rg and fd"

        $env:PATH = "$mockBin2;$winSys"
        $m2 = Run-ProbeJson @('--no-cache')
        Assert-True ($m2.tools.ast_grep -eq 'sg') "Verified ast-grep sg.cmd is ACCEPTED as tools.ast_grep=sg"
        Assert-True ($m2.routing.ast -eq 'sg') "AST routing picks verified sg"
        Assert-True ($m2.tools.yq.flavor -eq 'kislyuk') "Kislyuk yq classified as flavor=kislyuk"
        Assert-True ($m2.routing.yaml -eq 'yq:kislyuk') "YAML routing uses yq:kislyuk"

        # WindowsApps shadows bare 'python', no 'py' -> must return full real path (never shadowed bare 'python')
        $env:PATH = "$mockWinApps;$mockRealPyNoYaml;$winSys"
        $mShad1 = Run-ProbeJson @('--no-cache')
        Assert-True ($mShad1.tools.python -eq (Join-Path $mockRealPyNoYaml 'python.cmd')) ("WindowsApps-shadowed python returns real full path ({0})" -f $mShad1.tools.python)
        Assert-True ($null -eq $mShad1.routing.yaml) "routing.yaml is null when yq is absent and python lacks PyYAML"

        # WindowsApps shadows bare 'python', unshadowed 'py' exists -> prefers unshadowed bare 'py'
        $env:PATH = "$mockWinApps;$mockRealPyNoYaml;$mockPyLauncher;$winSys"
        $mShad2 = Run-ProbeJson @('--no-cache')
        Assert-True ($mShad2.tools.python -eq 'py') "Prefers unshadowed bare 'py' when 'python' is shadowed by WindowsApps"

        # Python with PyYAML installed -> routing.yaml routes to python
        $env:PATH = "$mockRealPyYaml;$winSys"
        $mYaml = Run-ProbeJson @('--no-cache')
        Assert-True ($mYaml.tools.python -eq 'python' -and $mYaml.routing.yaml -eq 'python') "routing.yaml routes to python when PyYAML is verified"
    } finally {
        $env:PATH = $origPath
    }
} finally {
    Remove-Item -Path $tempBase -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Output ("--- Summary: {0} passed, {1} failed ---" -f $passed, $failed)
if ($failed -gt 0) { exit 1 }
exit 0
