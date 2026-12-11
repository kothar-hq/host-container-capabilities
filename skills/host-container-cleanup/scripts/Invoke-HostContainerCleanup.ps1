<#
.SYNOPSIS
Frees disk space used by containers on a Windows host: prunes images on the Windows engine and on each WSL distro's
own Docker, and compacts WSL disk images.

.DESCRIPTION
Each step runs only when it is asked for and its preconditions hold. A step whose preconditions don't hold is
reported as skipped, with the reason, and the other steps still run.

  -WindowsImagePrune  docker image prune on the Windows engine behind the default docker context. Runs only if that
                      engine answers and reports OSType windows.
  -WslImagePrune      docker image prune inside each selected WSL 2 distro that has its own Docker answering.
                      Probing a stopped distro boots it.
  -CompactWsl         Trims each selected distro's filesystem (fstrim, as root), shuts WSL down, and compacts each
                      selected distro's ext4.vhdx with Optimize-VHD, or diskpart where the Hyper-V module is missing.
                      Needs an elevated session. wsl --shutdown stops every distro, and every devcontainer in them.
  -All                All three.

By default the prunes remove only dangling images (untagged leftovers of rebuilt images), which no container uses.
-IncludeUnusedImages passes -a, which also removes every tagged image that no container uses; those have to be
pulled or built again.

The script asks before each change (ConfirmImpact High). Run it with -WhatIf first to see what it would do.

It never runs docker system prune, never removes containers or volumes, and never touches docker-desktop distros.

.PARAMETER Distribution
The WSL distros to prune and compact. Defaults to every registered WSL 2 distro except docker-desktop*.

.PARAMETER AsJson
Print the results as JSON text instead of returning objects.

.EXAMPLE
./Invoke-HostContainerCleanup.ps1 -All -WhatIf

.EXAMPLE
./Invoke-HostContainerCleanup.ps1 -WindowsImagePrune -WslImagePrune -Confirm:$false

.EXAMPLE
# From an elevated PowerShell 7
./Invoke-HostContainerCleanup.ps1 -CompactWsl -Distribution Ubuntu
#>
#Requires -Version 7.0
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [switch]$WindowsImagePrune,
    [switch]$WslImagePrune,
    [switch]$CompactWsl,
    [switch]$All,
    [string[]]$Distribution,
    [switch]$IncludeUnusedImages,
    [switch]$AsJson
)
$ErrorActionPreference = 'Stop'

if ($All) { $WindowsImagePrune = $WslImagePrune = $CompactWsl = [switch]$true }
if (-not ($WindowsImagePrune -or $WslImagePrune -or $CompactWsl)) {
    throw 'Nothing to do. Pass -WindowsImagePrune, -WslImagePrune, -CompactWsl or -All.'
}
if (-not $IsWindows) {
    throw 'This script runs on Windows only. Inside WSL, Linux or macOS, run docker image prune directly.'
}

# wsl.exe writes UTF-16 unless this is set.
$env:WSL_UTF8 = '1'
$results = [System.Collections.Generic.List[object]]::new()

function Add-Result([string]$Step, [string]$Target, [string]$Status, [string]$Detail, $Bytes = $null) {
    $results.Add([pscustomobject]@{
            step       = $Step
            target     = $Target
            status     = $Status
            detail     = $Detail
            freedBytes = $Bytes
        })
}

function ConvertFrom-DockerSize([string]$Text) {
    if ($Text -notmatch '([\d.]+)\s*([KMGT]?B)') { return $null }
    $unit = @{ B = 1; KB = 1e3; MB = 1e6; GB = 1e9; TB = 1e12 }[$Matches[2]]
    [long]([double]$Matches[1] * $unit)
}

function Get-WslDistribution {
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    if (-not (Test-Path $key)) { return @() }
    Get-ChildItem $key | ForEach-Object {
        $p = Get-ItemProperty $_.PSPath
        if (-not $p.DistributionName) { return }
        $base = ($p.BasePath -replace '^\\\\\?\\', '')
        $vhdName = if ($p.VhdFileName) { $p.VhdFileName } else { 'ext4.vhdx' }
        [pscustomobject]@{
            Name    = $p.DistributionName
            Version = $p.Version
            Vhd     = Join-Path $base $vhdName
        }
    }
}

# The prune command for one engine: what to show in -WhatIf, and the arguments to run.
function Get-PruneArgument([bool]$IncludeUnused) {
    $pruneArgs = @('image', 'prune', '--force')
    if ($IncludeUnused) { $pruneArgs += '--all' }
    , $pruneArgs
}

function Invoke-ImagePrune([string]$Target, [string[]]$Command, [string[]]$PruneArgs) {
    $exe = $Command[0]
    $prefix = @($Command | Select-Object -Skip 1)
    $out = (& $exe @prefix @PruneArgs 2>&1) -join "`n"
    if ($LASTEXITCODE) {
        Add-Result 'image-prune' $Target 'failed' $out
        return
    }
    $line = ($out -split "`n" | Where-Object { $_ -match 'Total reclaimed space' } | Select-Object -Last 1)
    Add-Result 'image-prune' $Target 'done' $line (ConvertFrom-DockerSize $line)
}

function Invoke-VhdCompaction([string]$Path, [bool]$UseHyperV) {
    if ($UseHyperV) {
        Optimize-VHD -Path $Path -Mode Full
        return
    }
    $diskpartScript = New-TemporaryFile
    try {
        @(
            "select vdisk file=`"$Path`""
            'attach vdisk readonly'
            'compact vdisk'
            'detach vdisk'
        ) | Set-Content -LiteralPath $diskpartScript -Encoding ascii
        $out = (& diskpart.exe /s $diskpartScript 2>&1) -join "`n"
        if ($LASTEXITCODE) { throw "diskpart failed: $out" }
    } finally {
        Remove-Item -LiteralPath $diskpartScript -ErrorAction SilentlyContinue
    }
}

# The programs (by parent process) whose wsl.exe processes are attached to a distro, such as Code.exe.
function Get-WslClient([string]$Name) {
    $pattern = "(-d|--distribution)\s+`"?$([regex]::Escape($Name))`"?(\s|$)"
    Get-CimInstance Win32_Process -Filter "Name='wsl.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -match $pattern } |
        ForEach-Object {
            $parent = Get-CimInstance Win32_Process -Filter "ProcessId=$($_.ParentProcessId)" -ErrorAction SilentlyContinue
            if ($parent -and $parent.Name -ne 'wsl.exe') { $parent.Name }
        } |
        Sort-Object -Unique
}

# The docker server's OS type, or $null if no engine answers through this command.
function Get-EngineOsType([string[]]$Command) {
    $exe = $Command[0]
    $prefix = @($Command | Select-Object -Skip 1)
    try {
        $os = (& $exe @prefix version --format '{{.Server.Os}}' 2>$null | Select-Object -Last 1)
        if ($LASTEXITCODE -eq 0 -and $os) { return $os.Trim() }
    } catch {
        Write-Verbose "$($Command -join ' ') failed: $_"
    }
    $null
}

$pruneArgs = Get-PruneArgument $IncludeUnusedImages.IsPresent
$pruneText = "docker $($pruneArgs -join ' ')"

$distros = @(Get-WslDistribution | Where-Object { $_.Version -eq 2 -and $_.Name -notlike 'docker-desktop*' })
if ($Distribution) {
    $missing = $Distribution | Where-Object { $_ -notin $distros.Name }
    foreach ($name in $missing) { Add-Result 'select' $name 'skipped' 'not a registered WSL 2 distro' }
    $distros = @($distros | Where-Object { $_.Name -in $Distribution })
}

# 1. The Windows engine.
if ($WindowsImagePrune) {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        Add-Result 'image-prune' 'windows' 'skipped' 'docker is not on PATH'
    } else {
        $os = Get-EngineOsType @('docker')
        if ($os -ne 'windows') {
            Add-Result 'image-prune' 'windows' 'skipped' "the default docker context is not a Windows engine (server OS: $(if ($os) { $os } else { 'no answer' }))"
        } else {
            if ($PSCmdlet.ShouldProcess('windows', $pruneText)) {
                Invoke-ImagePrune 'windows' @('docker') $pruneArgs
            } else {
                Add-Result 'image-prune' 'windows' 'whatif' $pruneText
            }
        }
    }
}

# 2. Each WSL distro's own Docker.
if ($WslImagePrune) {
    if (-not $distros) { Add-Result 'image-prune' 'wsl' 'skipped' 'no WSL 2 distros selected' }
    foreach ($d in $distros) {
        $cmd = @('wsl.exe', '--distribution', $d.Name, '--exec', 'docker')
        $os = Get-EngineOsType $cmd
        if ($os -ne 'linux') {
            Add-Result 'image-prune' "wsl:$($d.Name)" 'skipped' 'no Docker engine answers inside this distro'
        } else {
            if ($PSCmdlet.ShouldProcess("wsl:$($d.Name)", $pruneText)) {
                Invoke-ImagePrune "wsl:$($d.Name)" $cmd $pruneArgs
            } else {
                Add-Result 'image-prune' "wsl:$($d.Name)" 'whatif' $pruneText
            }
        }
    }
}

# 3. Compact the WSL disk images.
if ($CompactWsl) {
    $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
    $targets = @($distros | Where-Object { Test-Path -LiteralPath $_.Vhd })
    foreach ($d in ($distros | Where-Object { $_ -notin $targets })) {
        Add-Result 'compact' "wsl:$($d.Name)" 'skipped' "no disk image at $($d.Vhd)"
    }
    if (-not $admin) {
        foreach ($d in $targets) { Add-Result 'compact' "wsl:$($d.Name)" 'skipped' 'needs an elevated session' }
    } elseif ($targets -and $PSCmdlet.ShouldProcess(($targets.Name -join ', '), 'fstrim, wsl --shutdown (stops every distro), compact the disk images')) {
        # Trimming first tells the virtual disk which blocks are free, so compaction can release them.
        foreach ($d in $targets) {
            $trim = (& wsl.exe --distribution $d.Name --user root --exec fstrim --all --verbose 2>&1) -join ' '
            Write-Verbose "fstrim in $($d.Name): $trim"
        }
        $useHyperV = [bool](Get-Command Optimize-VHD -ErrorAction SilentlyContinue)
        $attempts = 5
        foreach ($d in $targets) {
            $before = (Get-Item -LiteralPath $d.Vhd).Length
            for ($attempt = 1; $attempt -le $attempts; $attempt++) {
                # Clients such as VS Code's Remote - WSL restart a distro within seconds of wsl --shutdown, and
                # wsl --terminate doesn't reliably release the disk image. So shut WSL down and start compacting at
                # once, with no wait in between: while the compaction holds the disk image, WSL can't reopen it.
                & wsl.exe --shutdown
                try {
                    Invoke-VhdCompaction $d.Vhd $useHyperV
                    $after = (Get-Item -LiteralPath $d.Vhd).Length
                    $how = if ($useHyperV) { 'Optimize-VHD' } else { 'diskpart' }
                    $detail = "{0}: {1:N1} GB -> {2:N1} GB" -f $how, ($before / 1GB), ($after / 1GB)
                    if ($attempt -gt 1) { $detail += " (attempt $attempt)" }
                    Add-Result 'compact' "wsl:$($d.Name)" 'done' $detail ($before - $after)
                    break
                } catch {
                    $inUse = "$_" -match '0x80070020|being used by another process'
                    if ($inUse -and $attempt -lt $attempts) {
                        Write-Verbose "$($d.Name): disk image in use, attempt $attempt of $attempts"
                        Start-Sleep -Seconds 1
                        continue
                    }
                    $detail = "$_"
                    if ($inUse) {
                        $clients = Get-WslClient $d.Name
                        if ($clients) { $detail += " The distro was restarted by: $($clients -join ', '). Close them and run -CompactWsl again." }
                    }
                    Add-Result 'compact' "wsl:$($d.Name)" 'failed' $detail
                }
            }
        }
    } elseif ($targets) {
        foreach ($d in $targets) { Add-Result 'compact' "wsl:$($d.Name)" 'whatif' 'fstrim, wsl --shutdown, compact' }
    }
}

if ($AsJson) { $results | ConvertTo-Json -AsArray } else { $results }
