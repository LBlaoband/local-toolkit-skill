#Requires -Version 5.1
<#
.SYNOPSIS
  Install or sync the local-toolkit Agent Skill on Windows.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Agent all
  powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -TargetPath "D:\repo\.agents\skills\local-toolkit"
#>

param(
    [ValidateSet('agents', 'antigravity', 'claude', 'codex', 'cursor', 'all')]
    [string]$Agent = 'agents',
    [string]$TargetPath = '',
    [switch]$Link,
    [switch]$SkipSmoke
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path $PSScriptRoot -Parent
$sourceDir = Join-Path $repoRoot 'skills\local-toolkit'

if (-not (Test-Path (Join-Path $sourceDir 'SKILL.md'))) {
    throw "Skill source not found at $sourceDir"
}

$targets = New-Object System.Collections.ArrayList
if ($TargetPath) {
    [void]$targets.Add($TargetPath)
} else {
    $map = @{
        agents      = Join-Path $HOME '.agents\skills\local-toolkit'
        antigravity = Join-Path $HOME '.agents\skills\local-toolkit'
        claude      = Join-Path $HOME '.claude\skills\local-toolkit'
        codex       = Join-Path $HOME '.codex\skills\local-toolkit'
        cursor      = Join-Path $HOME '.cursor\skills\local-toolkit'
    }
    if ($Agent -eq 'all') {
        foreach ($k in @('agents', 'claude', 'codex', 'cursor')) {
            [void]$targets.Add($map[$k])
        }
    } else {
        [void]$targets.Add($map[$Agent])
    }
}

foreach ($dest in $targets) {
    $parent = Split-Path $dest -Parent
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $destAttrs = $null
    try { $destAttrs = [IO.File]::GetAttributes($dest) } catch { $destAttrs = $null }
    if ($null -ne $destAttrs) {
        if ($destAttrs -band [IO.FileAttributes]::ReparsePoint) {
            cmd /c rmdir "$dest" | Out-Null
            if ($LASTEXITCODE -ne 0) { Remove-Item -LiteralPath $dest -Force }
        } else {
            Remove-Item -LiteralPath $dest -Recurse -Force
        }
    }
    if ($Link) {
        cmd /c mklink /J "$dest" "$sourceDir" | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Failed to create junction at $dest" }
        Write-Output "Linked (junction): $dest -> $sourceDir"
    } else {
        Copy-Item -LiteralPath $sourceDir -Destination $dest -Recurse -Force
        Write-Output "Installed (copied): $dest"
    }
}

if (-not $SkipSmoke -and $targets.Count -gt 0) {
    $probePath = Join-Path $targets[0] 'scripts\probe.ps1'
    Write-Output "Running post-install smoke check: $probePath --no-cache"
    $jsonOut = & powershell -NoProfile -ExecutionPolicy Bypass -File $probePath --no-cache
    if ($LASTEXITCODE -ne 0) { throw "Post-install probe exited with $LASTEXITCODE" }
    $parsed = $jsonOut | ConvertFrom-Json
    if ($parsed.meta.schema -ne 1) { throw "Unexpected probe schema: $($parsed.meta.schema)" }
    Write-Output ("Smoke check passed: os={0}, shell={1}, text_search={2}, file_find={3}" -f $parsed.os.family, $parsed.shell.active, $parsed.routing.text_search, $parsed.routing.file_find)
}
