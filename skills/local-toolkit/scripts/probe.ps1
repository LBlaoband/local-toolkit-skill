#Requires -Version 5.1
<#
.SYNOPSIS
  High-speed, zero-dependency Windows environment probe for the local-toolkit Agent Skill.
.DESCRIPTION
  Performs two-layer probing:
    Layer 1 (Machine cache): OS, active shell, UTF-8 needs, alt shells, package managers,
            and disambiguated CLI tools. Uses pure .NET PATH lookup (no slow Get-Command)
            and caches by hash(os + shell + normalized_PATH) for 6 hours.
    Layer 2 (Workspace live): CWD, Git repo/root (zero-spawn .git walk), .gitignore,
            WSL boundary, local runtimes and project manifests. Always probed live.
  Emits compact schema-v1 JSON to stdout.

  Flags: --refresh, --no-cache, --pretty, --cache-dir <path>
#>

$ErrorActionPreference = 'SilentlyContinue'

# Capture original console encoding before forcing UTF-8 output
$origEncoding = ''
try { $origEncoding = [Console]::OutputEncoding.WebName } catch { $origEncoding = '' }
try {
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [Console]::OutputEncoding = $utf8NoBom
    $OutputEncoding = $utf8NoBom
} catch {}

# Parse CLI flags manually so both --flag and -Flag work reliably on PS 5.1 & pwsh 7
$refresh = $false
$noCache = $false
$pretty = $false
$customCacheDir = $null

for ($i = 0; $i -lt $args.Count; $i++) {
    $a = [string]$args[$i]
    switch -Regex ($a) {
        '^(--refresh|-Refresh)$'    { $refresh = $true }
        '^(--no-cache|-NoCache)$'   { $noCache = $true }
        '^(--pretty|-Pretty)$'      { $pretty = $true }
        '^(--cache-dir|-CacheDir)$' {
            if (($i + 1) -lt $args.Count) {
                $i++
                $customCacheDir = [string]$args[$i]
            }
        }
        '^--cache-dir=(.+)$'        { $customCacheDir = $Matches[1] }
    }
}

$CACHE_TTL_SEC = 21600  # 6 hours

function Get-Sha256Prefix {
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
        $hash = $sha.ComputeHash($bytes)
        return ([System.BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant().Substring(0, 16)
    } finally {
        $sha.Dispose()
    }
}

function Get-NormalizedPathForHash {
    param([string]$RawPath)
    if (-not $RawPath) { return '' }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $kept = New-Object System.Collections.ArrayList
    foreach ($seg in ($RawPath -split ';')) {
        $s = ($seg.Trim().Trim('"').Trim() -replace '/', '\').TrimEnd('\')
        if (-not $s) { continue }
        # Surgically exclude known per-command ephemeral agent shims only (never blanket-filter Temp)
        if ($s -match '(?i)\\plugin_cli_shims\\agy-plugin-cli-[^\\]+$') { continue }
        if ($seen.Add($s)) { [void]$kept.Add($s) }
    }
    return ($kept -join ';')
}

function Get-PathMtimeSig {
    param([string]$NormalizedPath)
    if (-not $NormalizedPath) { return '' }
    $sb = New-Object System.Text.StringBuilder
    foreach ($seg in ($NormalizedPath -split ';')) {
        if (-not $seg) { continue }
        $d = if ($seg -match '^[A-Za-z]:$') { "$seg\" } else { $seg }
        try {
            if ([System.IO.Directory]::Exists($d)) {
                $ticks = [System.IO.Directory]::GetLastWriteTimeUtc($d).Ticks
                [void]$sb.Append($d.ToLowerInvariant()).Append('=').Append($ticks).Append(';')
            }
        } catch {}
    }
    return (Get-Sha256Prefix $sb.ToString())
}

function Invoke-BoundedProcess {
    param(
        [string]$FilePath,
        [string]$Arguments,
        [int]$TimeoutMs = 1500
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    try {
        if (-not $proc.Start()) {
            return @{ Ok = $false; ExitCode = -1; StdOut = ''; StdErr = '' }
        }
        $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit($TimeoutMs)) {
            # Kill entire process tree (handles .cmd/.bat shims spawning grandchildren holding stdout pipes)
            try {
                $tk = New-Object System.Diagnostics.ProcessStartInfo
                $tk.FileName = 'taskkill.exe'
                $tk.Arguments = "/PID $($proc.Id) /T /F"
                $tk.UseShellExecute = $false
                $tk.RedirectStandardOutput = $true
                $tk.RedirectStandardError = $true
                $tk.CreateNoWindow = $true
                $tkProc = [System.Diagnostics.Process]::Start($tk)
                if ($tkProc) { [void]$tkProc.WaitForExit(1000); $tkProc.Dispose() }
            } catch {}
            try { if (-not $proc.HasExited) { $proc.Kill() } } catch {}
            return @{ Ok = $false; ExitCode = -2; StdOut = ''; StdErr = 'timeout' }
        }
        $out = ''
        $err = ''
        try { $out = $stdoutTask.Result } catch {}
        try { $err = $stderrTask.Result } catch {}
        return @{ Ok = $true; ExitCode = $proc.ExitCode; StdOut = $out; StdErr = $err }
    } catch {
        return @{ Ok = $false; ExitCode = -1; StdOut = ''; StdErr = '' }
    } finally {
        try { $proc.Dispose() } catch {}
    }
}

# Build deduplicated list of existing PATH directories once (pure .NET, zero Get-Command overhead)
$script:PathDirs = $null
$script:PathExts = @('.exe', '.cmd', '.bat', '.com')

function Initialize-PathDirs {
    if ($null -ne $script:PathDirs) { return }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $list = New-Object System.Collections.ArrayList
    foreach ($seg in ($env:PATH -split ';')) {
        $d = $seg.Trim().Trim('"')
        if (-not $d) { continue }
        if ($seen.Add($d) -and [System.IO.Directory]::Exists($d)) {
            [void]$list.Add($d)
        }
    }
    $script:PathDirs = [string[]]$list.ToArray([string])
}

function Find-App {
    param(
        [string[]]$Names,
        [switch]$SkipWindowsApps
    )
    Initialize-PathDirs
    foreach ($n in $Names) {
        $hasExt = $n.Contains('.')
        foreach ($d in $script:PathDirs) {
            if ($SkipWindowsApps -and ($d -like '*\Microsoft\WindowsApps*')) { continue }
            if ($hasExt) {
                $full = [System.IO.Path]::Combine($d, $n)
                if ([System.IO.File]::Exists($full)) {
                    return @{ Name = $n; Source = $full }
                }
            } else {
                foreach ($ext in $script:PathExts) {
                    $full = [System.IO.Path]::Combine($d, $n + $ext)
                    if ([System.IO.File]::Exists($full)) {
                        return @{ Name = $n; Source = $full }
                    }
                }
            }
        }
    }
    return $null
}

function Find-RealPython {
    Initialize-PathDirs
    $shadowedFallback = $null
    foreach ($candidate in @('python', 'python3', 'py')) {
        $shadowedByWinApps = $false
        foreach ($d in $script:PathDirs) {
            $isWinApps = ($d -like '*\Microsoft\WindowsApps*')
            foreach ($ext in $script:PathExts) {
                $full = [System.IO.Path]::Combine($d, $candidate + $ext)
                if (-not [System.IO.File]::Exists($full)) { continue }
                if ($isWinApps) {
                    $shadowedByWinApps = $true
                    break
                }
                $res = Invoke-BoundedProcess -FilePath $full -Arguments '--version' -TimeoutMs 1500
                $combined = ($res.StdOut + ' ' + $res.StdErr)
                if ($res.Ok -and $res.ExitCode -eq 0 -and ($combined -match 'Python\s+\d')) {
                    if (-not $shadowedByWinApps) {
                        return @{ Cmd = $candidate; Source = $full }
                    }
                    if ($null -eq $shadowedFallback) {
                        $shadowedFallback = @{ Cmd = $full; Source = $full }
                    }
                    break
                }
            }
            if ($shadowedByWinApps -and $null -ne $shadowedFallback) { break }
        }
    }
    return $shadowedFallback
}

function Test-PythonYaml {
    param([string]$PythonSource)
    if (-not $PythonSource) { return $false }
    $res = Invoke-BoundedProcess -FilePath $PythonSource -Arguments '-c "import yaml; print(''PY_YAML_OK'')"' -TimeoutMs 1500
    return ($res.Ok -and $res.ExitCode -eq 0 -and ($res.StdOut -match 'PY_YAML_OK'))
}

function Find-AstGrep {
    $ag = Find-App @('ast-grep')
    if ($ag) { return 'ast-grep' }
    $sg = Find-App @('sg')
    if ($sg) {
        $res = Invoke-BoundedProcess -FilePath $sg.Source -Arguments '--version' -TimeoutMs 1500
        $combined = ($res.StdOut + ' ' + $res.StdErr)
        if ($res.Ok -and $res.ExitCode -eq 0 -and ($combined -match '(?i)ast-grep')) {
            return 'sg'
        }
    }
    return $null
}

function Find-Yq {
    $yq = Find-App @('yq')
    if (-not $yq) { return $null }
    $flavor = 'unknown'
    $res = Invoke-BoundedProcess -FilePath $yq.Source -Arguments '--version' -TimeoutMs 1500
    $combined = ($res.StdOut + ' ' + $res.StdErr).Trim()
    if ($res.Ok -and $res.ExitCode -eq 0) {
        if ($combined -match '(?i)mikefarah' -or $combined -match '(?i)version\s+v?4\.') {
            $flavor = 'mikefarah'
        } elseif ($combined -match '(?i)kislyuk' -or $combined -match '^yq\s+\d+\.\d+') {
            $flavor = 'kislyuk'
        }
    }
    return [ordered]@{ bin = 'yq'; flavor = $flavor }
}

function Find-EverythingCli {
    $es = Find-App @('es')
    if (-not $es) { return $null }
    $res = Invoke-BoundedProcess -FilePath $es.Source -Arguments '-n 1' -TimeoutMs 1500
    if ($res.Ok -and $res.ExitCode -eq 0) {
        return 'ready'
    }
    return 'service_stopped'
}

function Test-WslReady {
    $wsl = Find-App @('wsl')
    if (-not $wsl) { return $false }
    # Fast <1ms .NET registry check: skip spawning wsl.exe if zero user distros are registered
    try {
        $lxss = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Lxss')
        if ($null -eq $lxss) { return $false }
        try {
            if ($lxss.SubKeyCount -eq 0) { return $false }
        } finally {
            $lxss.Close()
        }
    } catch {}
    $res = Invoke-BoundedProcess -FilePath $wsl.Source -Arguments '-l -q' -TimeoutMs 1500
    if (-not $res.Ok -or $res.ExitCode -ne 0) { return $false }
    $cleaned = ($res.StdOut -replace "`0", '').Trim()
    return ($cleaned.Length -gt 0)
}

function Find-GitBash {
    param([string]$GitSource)
    $bash = Find-App @('bash')
    if ($bash) { return $true }
    if ($GitSource) {
        $gitDir = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetDirectoryName($GitSource))
        if ($gitDir) {
            foreach ($rel in @('bin\bash.exe', 'usr\bin\bash.exe')) {
                if ([System.IO.File]::Exists([System.IO.Path]::Combine($gitDir, $rel))) { return $true }
            }
        }
    }
    foreach ($fallback in @("$env:ProgramFiles\Git\bin\bash.exe", "${env:ProgramFiles(x86)}\Git\bin\bash.exe")) {
        if ($fallback -and [System.IO.File]::Exists($fallback)) { return $true }
    }
    return $false
}

function Get-InstallHint {
    param(
        [string]$Tool,
        [string]$PkgMgr
    )
    $table = @{
        'rg' = @{
            winget = 'winget install BurntSushi.ripgrep.MSVC'
            scoop  = 'scoop install ripgrep'
            choco  = 'choco install ripgrep'
            cargo  = 'cargo install ripgrep'
        }
        'fd' = @{
            winget = 'winget install sharkdp.fd'
            scoop  = 'scoop install fd'
            choco  = 'choco install fd'
            cargo  = 'cargo install fd-find'
        }
        'jq' = @{
            winget = 'winget install jqlang.jq'
            scoop  = 'scoop install jq'
            choco  = 'choco install jq'
        }
        'ast-grep' = @{
            winget = 'winget install ast-grep.ast-grep'
            scoop  = 'scoop install ast-grep'
            cargo  = 'cargo install ast-grep --locked'
        }
        'es' = @{
            winget = 'winget install voidtools.Everything.CLI'
            scoop  = 'scoop install everything-cli'
            choco  = 'choco install es'
        }
    }
    if (-not $table.ContainsKey($Tool)) { return $null }
    $byMgr = $table[$Tool]
    if ($PkgMgr -and $byMgr.ContainsKey($PkgMgr)) { return $byMgr[$PkgMgr] }
    if ($byMgr.ContainsKey('winget')) { return $byMgr['winget'] }
    return $null
}

# Determine active shell metadata
$psMajor = $PSVersionTable.PSVersion.Major
$psMinor = $PSVersionTable.PSVersion.Minor
if ($psMajor -ge 7) {
    $activeShell = "pwsh-$psMajor.$psMinor"
    $chainOp = '&&'
} else {
    $activeShell = "powershell-$psMajor.$psMinor"
    $chainOp = ';'
}
$utf8FixNeeded = ($psMajor -lt 7) -or ($origEncoding -notmatch '(?i)^utf-?8$')

# Resolve architecture
$arch = 'x64'
if ($env:PROCESSOR_ARCHITECTURE -match 'ARM64') { $arch = 'arm64' }
elseif ($env:PROCESSOR_ARCHITECTURE -eq 'x86' -and -not $env:PROCESSOR_ARCHITEW6432) { $arch = 'x86' }

# Resolve cache directory and key (with surgical ephemeral-shim filtering)
if ($customCacheDir) {
    $cacheDir = $customCacheDir
} elseif ($env:LOCALAPPDATA) {
    $cacheDir = [System.IO.Path]::Combine($env:LOCALAPPDATA, 'Temp\local-toolkit')
} else {
    $cacheDir = [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), 'local-toolkit')
}
$normPath = Get-NormalizedPathForHash -RawPath $env:PATH
$cacheKey = Get-Sha256Prefix ("windows|" + $activeShell + "|" + $normPath)
$cacheFile = [System.IO.Path]::Combine($cacheDir, "machine_" + $cacheKey + ".json")
$pathMtimeSig = if (-not $noCache) { Get-PathMtimeSig -NormalizedPath $normPath } else { '' }

$nowUnix = [int64][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$cached = $false
$cacheAgeSec = 0
$machine = $null

if (-not $noCache -and -not $refresh -and [System.IO.File]::Exists($cacheFile)) {
    try {
        $raw = [System.IO.File]::ReadAllText($cacheFile, [System.Text.Encoding]::UTF8)
        $parsed = $raw | ConvertFrom-Json -ErrorAction Stop
        if ($parsed -and $parsed.schema -eq 1 -and $parsed.probed_at_unix -and ($parsed.path_mtime_sig -eq $pathMtimeSig)) {
            $age = $nowUnix - [int64]$parsed.probed_at_unix
            if ($age -ge 0 -and $age -le $CACHE_TTL_SEC) {
                $machine = $parsed
                $cached = $true
                $cacheAgeSec = [int]$age
            }
        }
    } catch {
        $machine = $null
    }
}

if (-not $machine) {
    $gitApp = Find-App @('git')
    $rgApp = Find-App @('rg')
    $fdApp = Find-App @('fd', 'fdfind')
    $ugrepApp = Find-App @('ugrep', 'ug')
    $agApp = Find-App @('ag')
    $jqApp = Find-App @('jq')
    $ctagsApp = Find-App @('ctags')
    $sqliteApp = Find-App @('sqlite3')
    $nodeApp = Find-App @('node')
    $ezaApp = Find-App @('eza', 'exa')
    # Only accept GNU/third-party tree.exe; exclude built-in Windows tree.com (no depth limit, no gitignore, OEM mojibake)
    $treeApp = Find-App @('tree.exe')
    $batApp = Find-App @('bat', 'batcat')

    $yqInfo = Find-Yq
    $astGrepBin = Find-AstGrep
    $pythonInfo = Find-RealPython
    $pythonBin = if ($pythonInfo) { $pythonInfo.Cmd } else { $null }
    $pythonYaml = if ((-not $yqInfo) -and $pythonInfo) { Test-PythonYaml -PythonSource $pythonInfo.Source } else { $false }
    $esStatus = Find-EverythingCli

    $altShells = New-Object System.Collections.ArrayList
    if ($psMajor -lt 7 -and (Find-App @('pwsh'))) { [void]$altShells.Add('pwsh') }
    if (Find-GitBash -GitSource $(if ($gitApp) { $gitApp.Source } else { $null })) { [void]$altShells.Add('git-bash') }
    if (Test-WslReady) { [void]$altShells.Add('wsl') }

    $pkgManagers = New-Object System.Collections.ArrayList
    foreach ($pm in @('winget', 'scoop', 'choco', 'cargo')) {
        if (Find-App @($pm)) { [void]$pkgManagers.Add($pm) }
    }

    $machine = [ordered]@{
        schema         = 1
        probed_at_unix = $nowUnix
        path_mtime_sig = $pathMtimeSig
        arch           = $arch
        alt_shells     = [object[]]@($altShells.ToArray())
        pkg_managers   = [object[]]@($pkgManagers.ToArray())
        python_yaml    = $pythonYaml
        tools          = [ordered]@{
            rg       = $(if ($rgApp) { $rgApp.Name } else { $null })
            fd       = $(if ($fdApp) { $fdApp.Name } else { $null })
            ugrep    = $(if ($ugrepApp) { $ugrepApp.Name } else { $null })
            ag       = $(if ($agApp) { $agApp.Name } else { $null })
            es       = $esStatus
            git      = $(if ($gitApp) { $gitApp.Name } else { $null })
            jq       = $(if ($jqApp) { $jqApp.Name } else { $null })
            yq       = $yqInfo
            ast_grep = $astGrepBin
            ctags    = $(if ($ctagsApp) { $ctagsApp.Name } else { $null })
            sqlite3  = $(if ($sqliteApp) { $sqliteApp.Name } else { $null })
            python   = $pythonBin
            node     = $(if ($nodeApp) { $nodeApp.Name } else { $null })
            eza      = $(if ($ezaApp) { $ezaApp.Name } else { $null })
            tree     = $(if ($treeApp) { $treeApp.Name } else { $null })
            bat      = $(if ($batApp) { $batApp.Name } else { $null })
        }
    }

    if (-not $noCache) {
        try {
            if (-not [System.IO.Directory]::Exists($cacheDir)) {
                [void][System.IO.Directory]::CreateDirectory($cacheDir)
            }
            $jsonCache = $machine | ConvertTo-Json -Depth 6 -Compress
            $tmpCache = "$cacheFile.tmp.$PID.$([Guid]::NewGuid().ToString('N').Substring(0,6))"
            [System.IO.File]::WriteAllText($tmpCache, $jsonCache, (New-Object System.Text.UTF8Encoding($false)))
            try {
                if ([System.IO.File]::Exists($cacheFile)) {
                    [System.IO.File]::Replace($tmpCache, $cacheFile, $null)
                } else {
                    [System.IO.File]::Move($tmpCache, $cacheFile)
                }
            } catch {
                try { [System.IO.File]::Copy($tmpCache, $cacheFile, $true) } catch {}
                try { [System.IO.File]::Delete($tmpCache) } catch {}
            }
        } catch {
            # Read-only or restricted sandbox: silently proceed without caching
        }
    }
}

# Layer 2: Live workspace probe (zero process spawns, pure .NET filesystem checks)
# Work around PS 5.1 bug where spawning powershell.exe in a CWD containing [brackets]
# silently resets Get-Location to WindowsPowerShell\v1.0 while Win32 CWD remains intact.
$psCwd = (Get-Location).ProviderPath
$winCwd = [System.IO.Directory]::GetCurrentDirectory()
if ($psCwd -like '*\WindowsPowerShell\v1.0' -and $winCwd -notlike '*\WindowsPowerShell\v1.0') {
    $cwdRaw = $winCwd
} else {
    $cwdRaw = $psCwd
}
$cwdNorm = $cwdRaw -replace '\\', '/'
$wslPath = ($cwdRaw -match '^\\\\wsl(\.localhost|\$)\\')

$isGit = $false
$gitRoot = $null
$walk = $cwdRaw
while ($walk) {
    $dotGit = [System.IO.Path]::Combine($walk, '.git')
    if ([System.IO.Directory]::Exists($dotGit) -or [System.IO.File]::Exists($dotGit)) {
        $isGit = $true
        $gitRoot = $walk -replace '\\', '/'
        break
    }
    $parent = [System.IO.Path]::GetDirectoryName($walk)
    if (-not $parent -or $parent -eq $walk) { break }
    $walk = $parent
}

$checkRoot = if ($gitRoot) { $gitRoot -replace '/', '\' } else { $cwdRaw }
$sameRoot = ($checkRoot -eq $cwdRaw)
$hasGitignore = [System.IO.File]::Exists([System.IO.Path]::Combine($cwdRaw, '.gitignore')) -or
                ((-not $sameRoot) -and [System.IO.File]::Exists([System.IO.Path]::Combine($checkRoot, '.gitignore')))

$runtimes = New-Object System.Collections.ArrayList
foreach ($rt in @('.venv', 'venv', 'node_modules\.bin')) {
    $p1 = [System.IO.Path]::Combine($cwdRaw, $rt)
    $exists = [System.IO.Directory]::Exists($p1) -or [System.IO.File]::Exists($p1)
    if (-not $exists -and -not $sameRoot) {
        $p2 = [System.IO.Path]::Combine($checkRoot, $rt)
        $exists = [System.IO.Directory]::Exists($p2) -or [System.IO.File]::Exists($p2)
    }
    if ($exists) { [void]$runtimes.Add(($rt -replace '\\', '/')) }
}

$manifests = New-Object System.Collections.ArrayList
foreach ($mf in @('pyproject.toml', 'uv.lock', 'package.json', 'pnpm-lock.yaml', 'yarn.lock', 'Cargo.toml', 'go.mod', 'Makefile', 'justfile')) {
    $exists = [System.IO.File]::Exists([System.IO.Path]::Combine($cwdRaw, $mf))
    if (-not $exists -and -not $sameRoot) {
        $exists = [System.IO.File]::Exists([System.IO.Path]::Combine($checkRoot, $mf))
    }
    if ($exists) { [void]$manifests.Add($mf) }
}

# Precompute deterministic CLI-first routing table
$t = $machine.tools

$routeFileFind = if ($t.fd) { $t.fd }
    elseif ($t.rg) { 'rg --files' }
    elseif ($isGit -and $t.git) { 'git ls-files' }
    else { 'Get-ChildItem' }

$routeGlobalFind = if ($t.es -eq 'ready') { 'es' } else { $null }

$routeTextSearch = if ($t.rg) { $t.rg }
    elseif ($t.ugrep) { $t.ugrep }
    elseif ($t.ag) { $t.ag }
    elseif ($isGit -and $t.git) { 'git grep' }
    else { 'Select-String' }

$routeGitOps = if ($isGit -and $t.git) { 'git' } else { $null }

$routeJson = if ($t.jq) { 'jq' }
    elseif ($t.python) { $t.python }
    elseif ($t.node) { 'node' }
    else { 'ConvertFrom-Json' }

$routeYaml = if ($t.yq -and $t.yq.bin) { "$($t.yq.bin):$($t.yq.flavor)" }
    elseif ($t.python -and ($machine.python_yaml -eq $true)) { $t.python }
    else { $null }

$routeAst = if ($t.ast_grep) { $t.ast_grep }
    elseif ($t.ctags) { 'ctags' }
    elseif ($t.rg) { 'rg-heuristic' }
    else { 'fallback' }

$routeTree = if ($t.eza) { "$($t.eza) --tree" }
    elseif ($t.fd) { "$($t.fd) -d 3" }
    elseif ($t.tree) { $t.tree }
    else { 'Get-ChildItem' }

# Compute missing recommended Tier-1 power tools with primary package manager install hints
$pkgList = @($machine.pkg_managers)
$primaryPkg = if ($pkgList.Count -gt 0) { [string]$pkgList[0] } else { $null }

$missingRec = New-Object System.Collections.ArrayList
$recDefs = @(
    @{ Key = 'rg';       Tool = 'rg';       Benefit = 'Ultra-fast gitignore-aware regex search' },
    @{ Key = 'fd';       Tool = 'fd';       Benefit = 'Fast gitignore-aware file & directory discovery' },
    @{ Key = 'jq';       Tool = 'jq';       Benefit = 'Concise JSON querying & filtering' },
    @{ Key = 'ast_grep'; Tool = 'ast-grep'; Benefit = 'Structural AST code search & refactoring' },
    @{ Key = 'es';       Tool = 'es';       Benefit = 'Instant whole-machine file search via Everything CLI' }
)
foreach ($r in $recDefs) {
    $val = $t.($r.Key)
    $isMissing = ($null -eq $val) -or ($val -eq '')
    if ($isMissing) {
        [void]$missingRec.Add([ordered]@{
            tool    = $r.Tool
            benefit = $r.Benefit
            install = (Get-InstallHint -Tool $r.Tool -PkgMgr $primaryPkg)
        })
    }
}

$output = [ordered]@{
    meta = [ordered]@{
        schema        = 1
        cached        = $cached
        cache_age_sec = $cacheAgeSec
    }
    os = [ordered]@{
        family   = 'windows'
        arch     = $machine.arch
        is_wsl   = $false
        wsl_path = $wslPath
    }
    shell = [ordered]@{
        active          = $activeShell
        chain_op        = $chainOp
        utf8_fix_needed = $utf8FixNeeded
        alt_shells      = [object[]]@($machine.alt_shells)
    }
    pkg_managers = [object[]]@($machine.pkg_managers)
    workspace = [ordered]@{
        cwd           = $cwdNorm
        is_git        = $isGit
        git_root      = $gitRoot
        has_gitignore = $hasGitignore
        runtimes      = [object[]]@($runtimes.ToArray())
        manifests     = [object[]]@($manifests.ToArray())
    }
    tools = [ordered]@{
        rg       = $t.rg
        fd       = $t.fd
        ugrep    = $t.ugrep
        ag       = $t.ag
        es       = $t.es
        git      = $t.git
        jq       = $t.jq
        yq       = $t.yq
        ast_grep = $t.ast_grep
        ctags    = $t.ctags
        sqlite3  = $t.sqlite3
        python   = $t.python
        node     = $t.node
        eza      = $t.eza
        tree     = $t.tree
        bat      = $t.bat
    }
    routing = [ordered]@{
        file_find   = $routeFileFind
        global_find = $routeGlobalFind
        text_search = $routeTextSearch
        git_ops     = $routeGitOps
        json        = $routeJson
        yaml        = $routeYaml
        ast         = $routeAst
        tree        = $routeTree
    }
    missing_recommended = [object[]]@($missingRec.ToArray())
}

if ($pretty) {
    $output | ConvertTo-Json -Depth 6
} else {
    $output | ConvertTo-Json -Depth 6 -Compress
}
