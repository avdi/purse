# purse-shell-init.ps1 - load tool shell integrations without paying for a
# process spawn per shell.
#
# zoxide, starship and worktrunk each work the same way: you run the binary, it
# prints a PowerShell script, you evaluate it. The printed script is the same
# every time until the binary itself changes, so there is no reason to ask for
# it again on every new shell. We cache it under
# %LOCALAPPDATA%\purse\shell-init\<name>.ps1 and dot-source the file instead.
#
# Cold, on a Windows box with Defender in the way, that is the difference
# between roughly 1.1 seconds and three file reads.
#
# mise is deliberately NOT cached. `mise activate pwsh` bakes the *current*
# $Env:PATH into the first line of its output; a cached copy would quietly
# restore a stale PATH into every future shell. It is materialised live.
#
# Usage, from the PowerShell profile:
#
#     . "$HOME\.local\bin\purse-shell-init.ps1"
#     foreach ($i in (Get-PurseShellInits)) { . $i }
#
# Get-PurseShellInits emits, in order, either a path to a cached init script or
# a scriptblock to run. `. $i` handles both. Nothing here is fatal: a tool that
# is missing or misbehaving is skipped with a warning, because this runs before
# the user has a prompt to read errors with.
#
# Run with -Refresh to throw the cache away (after a tool upgrade that kept the
# same binary timestamp, say).

param([switch]$Refresh)

$script:PurseShellInitVersion = 1

function Get-PurseShellInitCacheDir {
    $root = $env:LOCALAPPDATA
    if (-not $root) { $root = Join-Path $HOME '.cache' }
    Join-Path $root 'purse\shell-init'
}

function Clear-PurseShellInitCache {
    $dir = Get-PurseShellInitCacheDir
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
}

function Get-PurseShellInits {
    [CmdletBinding()]
    param()

    # Order matters and is the order these were originally initialised in:
    # zoxide and mise both register a LocationChangedAction, starship installs
    # the prompt, and shuffling them risks one quietly dropping another's hook.
    $tools = @(
        [pscustomobject]@{
            Name = 'zoxide'; Command = 'zoxide'
            Arguments = @('init', 'powershell')
            Cache = $true; Before = $null
        }
        [pscustomobject]@{
            # The plain `starship init powershell` output is only a stub that
            # shells out again for --print-full-init, so caching that would
            # cache the spawn. Ask for the real thing.
            Name = 'starship'; Command = 'starship'
            Arguments = @('init', 'powershell', '--print-full-init')
            Cache = $true; Before = $null
        }
        [pscustomobject]@{
            Name = 'mise'; Command = 'mise'
            Arguments = @('activate', 'pwsh')
            Cache = $false; Before = $null
        }
        [pscustomobject]@{
            # On Windows `wt` is also Windows Terminal, a WindowsApps
            # app-execution alias that usually sorts first on PATH. Resolve past
            # it, and hand worktrunk its own path through WORKTRUNK_BIN so the
            # integration does not repeat the mistake.
            Name = 'worktrunk'; Command = 'wt'
            Arguments = @('config', 'shell', 'init', 'powershell')
            Cache = $true
            Before = { param($Path) $env:WORKTRUNK_BIN = $Path }
        }
    )

    $dir = Get-PurseShellInitCacheDir

    foreach ($tool in $tools) {
        try {
            $cache = Join-Path $dir ($tool.Name + '.ps1')
            $binary = $null

            # A valid cache header records the binary it came from. If that
            # binary is still there and still has the same timestamp, we can
            # trust the cache AND skip the PATH scan that would otherwise cost
            # another 25ms per tool.
            if ($tool.Cache -and (Test-Path -LiteralPath $cache)) {
                $header = (Get-Content -LiteralPath $cache -TotalCount 1 -ErrorAction SilentlyContinue)
                $fields = "$header" -split ' \| '
                if ($fields.Count -eq 3 -and $fields[0] -eq "# purse-shell-init $script:PurseShellInitVersion") {
                    $recorded = Get-Item -LiteralPath $fields[1] -ErrorAction SilentlyContinue
                    if ($recorded -and "$($recorded.LastWriteTimeUtc.Ticks)" -eq $fields[2]) {
                        $binary = $fields[1]
                        if ($tool.Before) { & $tool.Before $binary }
                        Write-Output $cache
                        continue
                    }
                }
            }

            # Cache miss (or an uncacheable tool): find the binary the slow way.
            $binary = Get-Command $tool.Command -CommandType Application -ErrorAction SilentlyContinue |
                Where-Object { $_.Source -notlike '*\WindowsApps\*' } |
                Select-Object -First 1 -ExpandProperty Source
            if (-not $binary) {
                # Not installed here. Drop any cache left from when it was.
                if (Test-Path -LiteralPath $cache) { Remove-Item -LiteralPath $cache -Force -ErrorAction SilentlyContinue }
                continue
            }

            if ($tool.Before) { & $tool.Before $binary }

            $text = (& $binary @($tool.Arguments) | Out-String)
            if (-not $text.Trim()) {
                Write-Warning "purse-shell-init: $($tool.Name) printed nothing; skipping it."
                continue
            }

            if (-not $tool.Cache) {
                Write-Output ([scriptblock]::Create($text))
                continue
            }

            $item = Get-Item -LiteralPath $binary
            $header = "# purse-shell-init $script:PurseShellInitVersion | $binary | $($item.LastWriteTimeUtc.Ticks)"
            if (-not (Test-Path -LiteralPath $dir)) {
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
            }
            # A BOM, on purpose: Windows PowerShell 5.1 reads a BOM-less file as
            # ANSI, and these are generated files we do not control the bytes of.
            [System.IO.File]::WriteAllText(
                $cache,
                ($header + "`r`n" + $text),
                (New-Object System.Text.UTF8Encoding($true)))
            Write-Output $cache
        }
        catch {
            # Never take the shell down over a prompt decoration.
            Write-Warning "purse-shell-init: $($tool.Name) failed to initialise: $($_.Exception.Message)"
        }
    }
}

if ($Refresh) {
    Clear-PurseShellInitCache
    Write-Host "purse-shell-init: cache cleared ($(Get-PurseShellInitCacheDir))"
}
