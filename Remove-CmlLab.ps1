<#
.SYNOPSIS
    Removes the CML VM built by Build-CmlLab.ps1.

.DESCRIPTION
    Run it from the kit folder. It says what it will delete, then asks you to
    type Y before deleting anything. It always removes the VM, the kit's
    setup passwords and SSH key for it, and its known-hosts entries. It keeps
    LabConfig.ps1, and unless -IncludeDownloads is given, the downloads
    (Ubuntu image, CML files, Cisco's scripts), so Build-CmlLab.ps1 can build
    again without downloading anything.
    If the VM was deleted in Workstation instead, it tidies up what's left.
    Only the VM's own folder is deleted, even if VMFolder points at a folder
    shared with other VMs, and only a VM this kit built. Windows' Hyper-V setting is not touched.

.PARAMETER IncludeDownloads
    Also delete the downloads: the media, ubuntu and build folders and
    setup.log. The scripts and LabConfig.ps1 are always kept.

.EXAMPLE
    .\Remove-CmlLab.ps1
#>
[CmdletBinding()]
param([switch]$IncludeDownloads)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Kit\Common.ps1')
if ($KitWrongPowerShell) { exit 1 }   # see the PowerShell version check in Kit\Common.ps1
trap { Write-KitError $_; exit 1 }   # errors outside the main try block: one plain message (see Kit\Common.ps1)
$KitRoot = $PSScriptRoot
$P = Get-LabPaths $KitRoot

function Get-SizeText($p) {
    $bytes = (Get-ChildItem -LiteralPath $p -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    if ($bytes -ge 1GB) { '{0:N1} GB' -f ($bytes / 1GB) } else { '{0:N0} MB' -f ($bytes / 1MB) }
}
function Get-VmName($vmx) { [IO.Path]::GetFileNameWithoutExtension($vmx) }

# ------------------------------------------------------------------ find the VM
# Where Build-CmlLab.ps1 recorded it, where LabConfig.ps1 says it is now, and
# anything in the kit's own vm folder. LabConfig is read loosely here, so a
# mistake in it doesn't stop the cleanup.
$recorded = if (Test-Path $P.BuiltVm) { (Get-Content $P.BuiltVm -Raw).Trim() } else { '' }
$candidates = @()
if ($recorded) { $candidates += $recorded }
$name = 'CML'; $folder = ''
try {
    . $P.Config
    if ($LabConfig.VMName) { $name = "$($LabConfig.VMName)" }
    if ($LabConfig.VMFolder) { $folder = "$($LabConfig.VMFolder)".Trim().TrimEnd('\') }
} catch { }
$vmDir = if ($folder) { $folder } else { $P.VmDir }
$candidates += Join-Path $vmDir "$name\$name.vmx"
$candidates += @(Get-ChildItem $P.VmDir -Directory -ErrorAction SilentlyContinue |
        ForEach-Object { Join-Path $_.FullName "$($_.Name).vmx" })
# Only a .vmx inside a folder of the same name, which is how the kit builds
# them, so nothing else in a shared VM folder can be picked up.
function Test-KitShaped($vmx) { (Split-Path (Split-Path $vmx) -Leaf) -eq (Get-VmName $vmx) }
# And only a VM this kit built (see Test-KitVm in Kit\Common.ps1). Otherwise
# pointing VMName and VMFolder at someone's other VM would offer to delete it.
$found = @($candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } |
        ForEach-Object { (Resolve-Path -LiteralPath $_).Path } | Sort-Object -Unique |
        Where-Object { Test-KitShaped $_ })
$vms = @($found | Where-Object { Test-KitVm $P $_ })
$notOurs = @($found | Where-Object { $vms -notcontains $_ })

# Leftovers of a VM deleted in Workstation rather than by this script: only
# the folder of the VM Build-CmlLab.ps1 recorded, with its .vmx gone. The
# record is the proof this kit made the folder; any other folder, even in the
# kit's own vm folder, is left alone. Never a folder that still holds a VM
# anywhere inside it.
$leftovers = @()
if ($recorded -and -not (Test-Path -LiteralPath $recorded) -and (Test-KitShaped $recorded)) {
    $d = Split-Path $recorded
    if ((Test-Path -LiteralPath $d) -and -not (Get-ChildItem -LiteralPath $d -Filter *.vmx -File -Recurse -ErrorAction SilentlyContinue)) {
        $leftovers += $d
    }
}

$ws = Find-Workstation
$vmrun = if ($ws) { Join-Path $ws 'vmrun.exe' } else { $null }
# Without knowing whether a VM is running, it can't be shut down or deleted
# safely. With no VM left to delete, there's nothing to ask Workstation, so
# the rest (passwords, keys, a leftover folder) can still be tidied.
$running = @()
if ($vms) {
    if (-not $vmrun) {
        throw ("VMware Workstation wasn't found, so the kit can't tell whether the VM is running, and won't delete it.`n" +
            "   Reinstall Workstation and run this again, or delete the VM's folder yourself once you're sure it isn't running.")
    }
    $running = Get-RunningVms $vmrun
    if ($null -eq $running) { throw "$VmrunStuckText Then run this again." }
}

$knownHost = Join-Path $env:USERPROFILE '.ssh\known_hosts'
# Earlier versions of the kit kept these in the user profile instead.
$oldKey    = Join-Path $env:USERPROFILE '.ssh\cmllabkit_ed25519'
$oldCreds  = Join-Path $env:USERPROFILE '.cmllabkit'
$preview   = Join-Path $P.Build 'user-data.preview.yaml'
$downloads = @($P.Media, $P.Ubuntu, $P.Build, $P.Log) | Where-Object { Test-Path $_ }

# ------------------------------------------------------------------ list
Write-Host 'Removing the CML lab.'
Write-Host ''
$lines = @()
$ips = @()
foreach ($v in $vms) {
    $isOn = $running -contains $v
    $state = if ($isOn) { 'running; it will be shut down first' } else { 'switched off' }
    $lines += "The VM '$(Get-VmName $v)' ($state, $(Get-SizeText (Split-Path $v)))."
    if ($isOn) {
        $ip = Get-VmIp $vmrun $v
        if ($ip) { $ips += $ip }
    }
}
foreach ($d in $leftovers) {
    $lines += "What's left of the VM '$(Split-Path $d -Leaf)', which was deleted in Workstation."
}

# The VM's known-hosts entries: only lines for [address]:1122 whose key is the
# VM's own, so another machine that has used one of these addresses keeps its
# entry. Keys come from the VM's own log (see Get-VmHostKeys), for its current
# address, and from what Show-CmlLab.ps1 noted at each address it reported
# (see Get-HostKeysPath in Kit\Common.ps1).
$vmKeys = @{}   # address -> list of "type key"
$logKeys = @(foreach ($v in $vms) { Get-VmHostKeys $v })
foreach ($ip in $ips) { $vmKeys[$ip] = $logKeys }
$keysFile = Get-HostKeysPath $P
if (Test-Path -LiteralPath $keysFile) {
    foreach ($l in Get-Content -LiteralPath $keysFile) {
        $f = "$l".Trim() -split '\s+'
        if ($f.Count -eq 3 -and $f[0] -match '^\d{1,3}(\.\d{1,3}){3}$') { $vmKeys[$f[0]] = @($vmKeys[$f[0]]) + "$($f[1]) $($f[2])" }
    }
}
$hostCount = 0
try {
    foreach ($ip in @($vmKeys.Keys)) { $hostCount += Remove-KnownHostKeys $knownHost $ip $vmKeys[$ip] -CountOnly }
    if ($hostCount) { $lines += 'Its entries in your SSH known-hosts file.' }
} catch {
    # Tried again when deleting; if it still fails, the credentials folder
    # (with the keys to look for) is kept, so running this again can finish.
    $hostCount = -1
    $lines += 'Its entries in your SSH known-hosts file, if any. The file couldn''t be checked just now.'
}

$others = @()
if (Test-Path $P.Creds) {
    $others += $P.Creds
    $lines += 'The setup passwords and SSH key the kit made for it.'
}
$old = @()
if (Test-Path $oldKey) { $old += $oldKey; $old += "$oldKey.pub" }
if (Test-Path $oldCreds) { $old += $oldCreds }
if ($old) { $lines += 'Passwords and an SSH key left in your user folder by an earlier version of the kit.' }
$others += $old
if ($IncludeDownloads -and $downloads) {
    $total = 0
    foreach ($d in $downloads) {
        $total += (Get-ChildItem -LiteralPath $d -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    }
    $lines += "The downloads: the media, ubuntu and build folders, and setup.log ($('{0:N1} GB' -f ($total / 1GB)))."
}

# Small things that need no mention: the preview file, and the kit's note of
# which VM it built once that VM is gone.
$quiet = @()
if (Test-Path $preview) { $quiet += $preview }
if ((Test-Path $P.BuiltVm) -and ($vms -or $leftovers -or -not ($recorded -and (Test-Path -LiteralPath $recorded)))) { $quiet += $P.BuiltVm }

foreach ($n in $notOurs) {
    Write-Host "Left alone: the VM '$(Get-VmName $n)', because this kit didn't build it. Delete it in Workstation if you meant to."
}
if ($notOurs) { Write-Host '' }

if (-not $lines) {
    foreach ($q in $quiet) { Remove-Item -LiteralPath $q -Force }
    Write-Host 'There''s no lab to remove.'
    return
}

Write-Host 'This deletes:'
foreach ($l in $lines) { Write-Info $l }
Write-Host ''
if ($IncludeDownloads) {
    Write-Host 'LabConfig.ps1 and the scripts are kept. Your own SSH keys, for example in a password manager, are never touched.'
} else {
    Write-Host 'The downloads and LabConfig.ps1 are kept, so you can build again straight away. Your own SSH keys, for example in a password manager, are never touched.'
}

# ------------------------------------------------------------------ confirm
Write-Host ''
$answer = Read-Host 'Type Y to delete these, or anything else to cancel'
if ($answer -ne 'Y') { Write-Host 'Cancelled. Nothing was deleted.'; return }

# Save every address and key the known-hosts step will look for, before the
# VM (and the serial.log some of them came from) is deleted. If that step
# fails, running this again finds them here.
$credsMade = $false
if ($hostCount) {
    if (-not (Test-Path $P.Creds)) { $null = New-Item -ItemType Directory $P.Creds; $credsMade = $true }
    $have = if (Test-Path -LiteralPath $keysFile) { @(Get-Content -LiteralPath $keysFile) } else { @() }
    $add = @(foreach ($ip in @($vmKeys.Keys)) { foreach ($k in $vmKeys[$ip]) { "$ip $k" } }) |
        Where-Object { $have -cnotcontains $_ } | Select-Object -Unique
    if ($add) { Add-Content -Encoding ascii -LiteralPath $keysFile $add }
}

# ------------------------------------------------------------------ delete
# Shutting the VM down can take a minute or more of silence, so the sound at
# the end (success or failure) says when to read the screen.
try {
    foreach ($v in $vms) {
        $vn = Get-VmName $v
        if ($running -contains $v) {
            Write-Info "Shutting down '$vn'..."
            # Every vmrun call has a time limit (see Invoke-Vmrun); "no answer"
            # counts as still running, so nothing is deleted from under it.
            $null = Invoke-Vmrun $vmrun @('stop', $v, 'soft') 120
            function Test-StillOn { $r = Get-RunningVms $vmrun; ($null -eq $r) -or ($r -contains $v) }
            $t = 0
            while ((Test-StillOn) -and $t -lt 90) { Start-Sleep 5; $t += 5 }
            if (Test-StillOn) {
                Write-Info 'It didn''t shut down in time, so it''s being switched off.'
                $null = Invoke-Vmrun $vmrun @('stop', $v, 'hard') 60
                Start-Sleep 5
                if (Test-StillOn) { throw "Couldn't shut down '$vn'. $VmrunStuckText Then run this again." }
            }
        }
        try { Remove-Item -LiteralPath (Split-Path $v) -Recurse -Force; Write-Info "The VM '$vn' is deleted." }
        catch { throw "Couldn't delete the VM '$vn'. If it's open in a Workstation tab, close the tab and run this again. ($($_.Exception.Message))" }
    }
    foreach ($d in $leftovers) {
        try { Remove-Item -LiteralPath $d -Recurse -Force; Write-Info "What was left of '$(Split-Path $d -Leaf)' is deleted." }
        catch { throw "Couldn't delete what was left of '$(Split-Path $d -Leaf)'. If it's open in Workstation, close it and run this again. ($($_.Exception.Message))" }
    }
    if ((Test-Path $P.VmDir) -and -not (Get-ChildItem $P.VmDir -Force)) { Remove-Item -LiteralPath $P.VmDir -Force }
    # Before the credentials folder goes: it holds the keys to look for, so
    # if this fails, running Remove-CmlLab.ps1 again can still finish it.
    if ($hostCount) {
        try { foreach ($ip in @($vmKeys.Keys)) { $null = Remove-KnownHostKeys $knownHost $ip $vmKeys[$ip] } }
        catch { throw "Your SSH known-hosts file couldn't be updated ($($_.Exception.Message)) The kit's credentials folder was kept, with what's needed to finish; run this again." }
        Write-Info 'Known-hosts entries removed.'
    }
    foreach ($o in $others) { if (Test-Path $o) { Remove-Item -LiteralPath $o -Recurse -Force } }
    if ($others) { Write-Info 'Passwords and SSH key removed.' }
    if ($credsMade -and (Test-Path $P.Creds)) { Remove-Item -LiteralPath $P.Creds -Recurse -Force }
    foreach ($q in $quiet) { if (Test-Path $q) { Remove-Item -LiteralPath $q -Force } }
    if ($IncludeDownloads) {
        foreach ($d in $downloads) { if (Test-Path $d) { Remove-Item -LiteralPath $d -Recurse -Force } }
        if ($downloads) { Write-Info 'Downloads deleted.' }
    }

    Write-Host ''
    Write-Host 'Done. If the VM is still listed in Workstation''s library, it''ll show as missing; remove it there.'
    Write-Host 'Hyper-V wasn''t changed. Use "Switch to Hyper-V mode.cmd" in the kit''s Kit folder if you want it back on.'
}
catch {
    Write-KitError $_   # one plain message, also saved to setup.log
    $failed = $true
}
finally {
    Invoke-DoneSound
}
if ($failed) { exit 1 }   # after finally, so the log is closed and the sound has played; 1 tells a caller it failed
