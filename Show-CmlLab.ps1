<#
.SYNOPSIS
    Tells you when CML is ready, and the address to open it.

.DESCRIPTION
    Run it from the kit folder, including straight after Build-CmlLab.ps1. If
    the VM is switched off, it offers to start it. It waits until CML has
    finished starting, then says the web address, copies it to the clipboard,
    and offers to open it in your browser. It also shows the SSH command.
    The first time CML is ready, it removes the VM's shared folder, which
    was only needed for the install, and restarts the VM once to remove the
    setup passwords from its settings file.

.EXAMPLE
    .\Show-CmlLab.ps1
#>
[CmdletBinding()]
param(
    # Both used only when this script runs itself: again after restarting the
    # VM, and inside the one-at-a-time check below.
    [Parameter(DontShow)][switch]$Restarted,
    [Parameter(DontShow)][switch]$Locked
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Kit\Common.ps1')
if ($KitWrongPowerShell) { exit 1 }   # see the PowerShell version check in Kit\Common.ps1
trap { Write-KitError $_; Invoke-DoneSound; exit 1 }   # any error: one plain message (see Kit\Common.ps1), then the sound, as the wait may have been long
$P = Get-LabPaths $PSScriptRoot

# ------------------------------------------------------------------ find the VM
if (-not (Test-Path $P.BuiltVm)) {
    Write-Host 'No VM has been built with this kit yet. Run Build-CmlLab.ps1 first.'
    return
}
$vmx = (Get-Content $P.BuiltVm -Raw).Trim()
$name = [IO.Path]::GetFileNameWithoutExtension($vmx)
if (-not (Test-Path -LiteralPath $vmx)) {
    Write-Host "The VM '$name' isn't there any more. Run Remove-CmlLab.ps1 to tidy up, then Build-CmlLab.ps1 to build it again."
    return
}
$ws = Find-Workstation
if (-not $ws) { Write-Host 'VMware Workstation isn''t installed, so the VM can''t be checked.'; return }
$vmrun = Join-Path $ws 'vmrun.exe'

# One copy at a time for each VM: two could switch it off and on, and change
# its settings file, under each other. The rest runs inside this check, so the
# lock is let go however it ends, including Ctrl+C. The lock is a named object
# in Windows' memory that lasts while a script holds it, so a closed window
# can't leave it behind.
if (-not $Locked) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $id = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($vmx.ToLowerInvariant()))).Replace('-', '')
    $isFirst = $false
    $showLock = New-Object Threading.Mutex($false, "Local\CMLLabKit-Show-$id", [ref]$isFirst)
    try {
        if (-not $isFirst) {
            Write-Host "Show-CmlLab.ps1 is already running for '$name' in another window. Carry on there, or close that window and run this again."
            return
        }
        & $PSCommandPath -Locked
        if (-not $?) { exit 1 }   # it has already said what went wrong
    } finally { $showLock.Dispose() }
    return
}

# $true or $false, or $null if Workstation didn't answer (see Invoke-Vmrun).
function Test-Running {
    $running = Get-RunningVms $vmrun
    if ($null -eq $running) { return $null }
    $running -contains $vmx
}
# When vmrun gets no answer (see Invoke-Vmrun): said once, with the sound, as it
# needs you to do something. Then the script keeps waiting: once the question is
# answered, new vmrun calls work again.
$saidStuck = $false
function Write-StuckOnce {
    if ($script:saidStuck) { return }
    Write-Host $VmrunStuckText
    Write-Host 'Still waiting.'
    Invoke-DoneSound
    $script:saidStuck = $true
}
# Only a clear "not running" stops here. No answer is said straight away, and
# the wait below keeps trying.
$state = Test-Running
if ($null -eq $state) { Write-StuckOnce }
elseif (-not $state) {
    # A build that stopped part-way has no first-boot settings, so started it
    # would be plain Ubuntu, with nothing to install CML (see Test-VmFinished).
    if (-not (Test-VmFinished $vmx)) {
        Write-Host "The last build of '$name' didn't finish, so the VM isn't set up to install CML."
        Write-Host 'Run .\Remove-CmlLab.ps1, then .\Build-CmlLab.ps1.'
        return
    }
    # Started here in the background, never from Workstation's window while
    # the VM still has its shared folder (see Start-KitVm in Kit\Common.ps1).
    $hv = Get-HyperVState
    if ($hv -ne 'Off') {
        Write-Host "The VM '$name' is switched off, and can't start while Hyper-V is on."
        if ($hv -eq 'RestartNeeded') { Write-Host 'Restart Windows to finish switching Hyper-V off, then run this again.' }
        else { Write-Host 'Run "Switch to CML mode.cmd" in the kit''s Kit folder, restart Windows, then run this again.' }
        return
    }
    $answer = Read-Host "The VM '$name' is switched off. Type Y to start it, or press Enter to finish"
    if ($answer -ne 'Y') { return }
    if (-not (Start-KitVm $vmrun $vmx)) { Invoke-DoneSound; return }
    Write-Host 'Started.'
}

# User names from LabConfig.ps1, read loosely so a mistake there doesn't matter.
$admin = 'admin'; $sysadmin = 'sysadmin'; $hasLicence = $false
try {
    . $P.Config
    if ($LabConfig.AdminUser) { $admin = "$($LabConfig.AdminUser)" }
    if ($LabConfig.SysadminUser) { $sysadmin = "$($LabConfig.SysadminUser)" }
    if ("$($LabConfig.LicenseToken)".Trim()) { $hasLicence = $true }
} catch { }

# A paid licence's status, from CML's own API. Returns one plain sentence.
function Get-LicenceText($ip) {
    $credFile = Join-Path $P.Creds 'initial-credentials.txt'
    $cred = @{}
    if (Test-Path $credFile) {
        Get-Content $credFile | ForEach-Object { $k, $v = $_ -split '=', 2; if ($v) { $cred[$k] = $v } }
    }
    if (-not $cred.app_pass) { return 'Licence: couldn''t check it here. Look in CML under Tools > Licensing.' }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    [Net.ServicePointManager]::ServerCertificateValidationCallback = { $true }   # CML's own certificate
    try {
        $body = @{ username = $cred.app_user; password = $cred.app_pass } | ConvertTo-Json
        $token = Invoke-RestMethod -Method Post -Uri "https://$ip/api/v0/authenticate" -ContentType 'application/json' -Body $body
        $lic = Invoke-RestMethod -Uri "https://$ip/api/v0/licensing" -Headers @{ Authorization = "Bearer $token" }
    } catch {
        return 'Licence: couldn''t check it, perhaps because the admin password has been changed. Look in CML under Tools > Licensing.'
    } finally {
        [Net.ServicePointManager]::ServerCertificateValidationCallback = $null
    }
    $reg = "$($lic.registration.status)"; $auth = "$($lic.authorization.status)"
    if ($reg -eq 'REGISTERED' -and $auth -eq 'IN_COMPLIANCE') { return 'Licence: registered and in compliance.' }
    if ($reg -eq 'NOT_REGISTERED') {
        return 'Licence: not registered yet. It''s registered in the background a minute or two after CML starts, so run this again shortly. If it stays like this, look in serial.log for lines starting "CML licence:".'
    }
    "Licence: registration $($reg.ToLower().Replace('_', ' ')), authorization $($auth.ToLower().Replace('_', ' '))."
}

# ------------------------------------------------------------------ wait
# The first start takes about seven minutes (install, then a restart); later
# starts about a minute. A progress line once a minute, not a stream.
if ($Restarted) { Write-Host "Waiting for CML on '$name' to start again, which takes about a minute." }
else { Write-Host "Waiting for CML on '$name' to be ready. The first start takes about seven minutes; after that, about a minute." }
Write-Host 'Press Ctrl+C to stop waiting; the VM carries on either way.'
$limit = 30
$start = Get-Date
$lastNote = 0
$ip = $null
$ready = $false
$serialLog = Join-Path (Split-Path $vmx) 'serial.log'
# The install's stages, as they show in serial.log during the VM's first boot
# (the install) and its second (CML's first start). Each is said once, as it
# starts; if this script starts part-way, only the stage it's on is said.
# Pattern, what to say when it starts, and a short name for the minute lines.
$stages = @(
    @("running 'modules:final'", 'Ubuntu is installing its updates.', 'installing updates'),
    @('### Provisioning via cml\.sh STARTS', 'The updates are done. Now installing CML and what it needs, and copying the node images.', 'installing CML'),
    @('initial setup start:', 'Running CML''s first-time setup.', 'running CML''s first-time setup'),
    @('Cloud-init v\. \S+ finished at', 'The install has finished. The VM restarts next.', 'finishing the install'),
    @('reboot: Restarting system', 'The VM is restarting.', 'restarting'),
    @('', 'The VM has restarted. CML is starting for the first time, which takes about a minute.', 'CML is starting')
)
$stageSaid = -1
$stageName = $null
while (-not $ready) {
    $mins = [int][Math]::Floor(((Get-Date) - $start).TotalMinutes)
    if ($mins -ge $limit) { break }
    $script:VmrunTimedOut = $false
    $state = Test-Running
    if ($null -eq $state) {
        Write-StuckOnce
        Start-Sleep 5
        continue
    }
    if (-not $state) {
        Write-Host "The VM '$name' has switched off. Start it again, then run this again."
        Invoke-DoneSound
        return
    }
    # A failed install never recovers, so say so now rather than after 30
    # minutes. Both lines come from the install inside the VM: the first from
    # the kit's own step (Kit\make_vm_config.py), the second from its last step.
    # "" around it: an empty or just-created log reads as $null.
    $serial = if (Test-Path -LiteralPath $serialLog) { "$(Get-Content -LiteralPath $serialLog -Raw -ErrorAction SilentlyContinue)" } else { '' }
    if ($serial -match 'not found in shared folder') {
        Write-Host ''
        Write-Host 'The install has failed: the VM couldn''t reach the CML files in its shared folder.'
        Write-Host 'That happens when a new VM is first started from Workstation''s window, which blocks the shared folder.'
        Write-Host 'Shut the VM down, run .\Remove-CmlLab.ps1, then .\Build-CmlLab.ps1, and let the kit start the VM.'
        Invoke-DoneSound
        return
    }
    if ($serial -match 'CML provisioning failed') {
        Write-Host ''
        Write-Host 'The install has failed inside the VM, so CML won''t start.'
        Write-Host 'serial.log in the VM''s folder says why: look a little above the line "CML provisioning failed".'
        Write-Host 'If it was a download problem, building again usually works: shut the VM down, run .\Remove-CmlLab.ps1, then .\Build-CmlLab.ps1.'
        Invoke-DoneSound
        return
    }
    # Which stage the first install has reached. Boot 1 is the install; boot 2,
    # after it, is CML's first start. Later starts have no stages to say.
    $boots = [regex]::Matches($serial, '\] Command line: BOOT_IMAGE').Count   # one per boot (case matters: not 'Kernel command line')
    $stage = -1
    if ($boots -eq 1) {
        for ($i = 0; $i -lt $stages.Count - 1; $i++) { if ($serial -match $stages[$i][0]) { $stage = $i } }
    } elseif ($boots -eq 2 -and $serial -match 'initial setup done') {
        # Only while that second boot is still under way. A VM switched off
        # after it (and being started again) has its finish line already.
        $boot2 = $serial.Substring($serial.LastIndexOf('] Command line: BOOT_IMAGE', [StringComparison]::Ordinal))
        if ($boot2 -notmatch 'Cloud-init v\. \S+ finished at') { $stage = $stages.Count - 1 }
    }
    $out = Get-VmIp $vmrun $vmx
    if ($script:VmrunTimedOut) { Write-StuckOnce }
    if ($out) {
        $ip = $out
        $json = curl.exe -sk --max-time 5 "https://$ip/api/v0/system_information" 2>$null
        if ("$json" -match '"ready"\s*:\s*true') { $ready = $true; break }
    }
    # Past the install's stages (or none apply): the minute lines go back to
    # the general "CML is still starting", rather than repeat an old stage.
    if ($stage -lt 0) { $stageName = $null }
    # Only once CML is known not to be ready, so a VM that's already up just
    # gets its address.
    if ($stage -gt $stageSaid) {
        $stageSaid = $stage
        $stageName = $stages[$stage][2]
        Write-Host $stages[$stage][1]
    }
    if ($mins -gt $lastNote) {
        $lastNote = $mins
        $what = if ($stageName) { $stageName } elseif ($ip) { 'CML is still starting' } else { 'the VM is still starting' }
        $unit = if ($mins -eq 1) { 'minute' } else { 'minutes' }
        Write-Host "Still waiting, $mins $unit so far; $what."
    }
    Start-Sleep 5
}

if (-not $ready) {
    Write-Host "CML still isn't ready after $limit minutes."
    if ($ip) { Write-Host "The VM's address is $ip, but CML isn't answering there yet." }
    Write-Host "Open serial.log in the VM's folder in Notepad to see how far it got. The Troubleshooting part of the README has more."
    Invoke-DoneSound
    return
}

# ------------------------------------------------------------------ shared folder
# CML is installed, so the shared folder isn't needed any more. With it gone,
# the VM can be started from Workstation's window like any other: there's
# nothing left for Workstation to block, and no notice about it.
$sharedNote = $null
if (Test-KitSharedFolder $vmx) {
    $r = Invoke-Vmrun $vmrun @('removeSharedFolder', $vmx, 'cmlmedia') 60
    $sharedNote = if ($r -and -not $r.ExitCode) {
        'CML is installed, so the VM''s shared folder has been removed. From now on you can start the VM from Workstation too.'
    } else {
        'The VM''s shared folder couldn''t be removed this time. That''s harmless; run this again later to retry.'
    }
}

# ------------------------------------------------------------------ after the install
# Two things need the VM switched off, so they share one restart:
# - A hostonly lab is installed on nat, as the install needs the internet (see
#   Build-CmlLab.ps1). Now it's switched over, and gets a new address.
# - The setup passwords in the VM's settings file are cleared (see
#   Clear-FirstBootData in Kit\Common.ps1).
$pending = Get-PendingNetworkPath $P
$toHostonly = $false
if (Test-Path -LiteralPath $pending) {
    if ("$(Get-Content -LiteralPath $pending -Raw)".Trim() -eq 'hostonly') { $toHostonly = $true }
    else { Remove-Item -LiteralPath $pending -Force }   # not one the kit writes
}
$clear = Test-FirstBootDataLeft $vmx
# Straight after an install (this run saw its stages) the VM isn't in use yet,
# so it just restarts. Otherwise CML was already running, perhaps with labs,
# so ask first. That includes a hostonly lab whose install finished while
# nobody was running this. Enter leaves everything, and the next run asks again.
if (($clear -or $toHostonly) -and $stageSaid -lt 0) {
    Write-Host ''
    if ($sharedNote) { Write-Host $sharedNote; $sharedNote = $null }
    if ($toHostonly) { Write-Host 'The VM is still on nat networking, which the install needed. It hasn''t been switched to hostonly yet, as set in LabConfig.ps1.' }
    if ($clear) { Write-Host 'The VM''s settings file still holds the setup passwords from the install. CML doesn''t need them there any more.' }
    Write-Host 'Finishing this means restarting the VM once, which takes a minute or two and stops any labs that are running.'
    $answer = Read-Host 'Type Y to restart the VM now and finish, or press Enter to leave it for now'
    if ($answer -ne 'Y') {
        if ($toHostonly) { Write-Host 'Left for now, so the VM stays on nat, with internet access.' }
        if ($clear) { Write-Host 'Left for now, so the setup passwords stay in the VM''s settings file.' }
        Write-Host 'Run this again whenever you want to finish it.'
        $clear = $false; $toHostonly = $false
    }
}
if ($toHostonly -or $clear) {
    Write-Host ''
    if ($sharedNote) { Write-Host $sharedNote; $sharedNote = $null }
    if ($toHostonly) { Write-Host 'CML is installed. Now switching the VM to hostonly networking, as set in LabConfig.ps1.' }
    if ($clear) { Write-Host 'Removing the setup passwords from the VM''s settings file, now that the install is done.' }
    $newIp = if ($toHostonly) { ', and then gets a new address' } else { '' }
    Write-Host "The VM shuts down and starts again, which takes a minute or two$newIp."
    if (-not (Stop-KitVm $vmrun $vmx)) {
        Write-Host "The VM didn't shut down, so nothing has been changed. $VmrunStuckText Then run this again."
        Invoke-DoneSound
        return
    }
    if ($toHostonly) {
        Set-VmxValue $vmx 'ethernet0.connectionType' 'hostonly'
        Remove-Item -LiteralPath $pending -Force
    }
    if ($clear) { Clear-FirstBootData $vmx }
    if (-not (Start-KitVm $vmrun $vmx)) {
        Write-Host 'The change is made, but the VM didn''t start again. Run this again to start it.'
        Invoke-DoneSound
        return
    }
    # Run this script again to wait for CML (at its new address, for hostonly)
    # and report it; nothing is left to change, so it only waits and reports.
    & $PSCommandPath -Restarted -Locked
    if (-not $?) { exit 1 }   # passes a failure on, as above
    return
}

# ------------------------------------------------------------------ report
# The VM's host keys at each address reported are noted, so Remove-CmlLab.ps1
# can clear exactly its known-hosts entries later, even once the VM has a
# different address (see Get-HostKeysPath in Kit\Common.ps1).
if (Test-Path $P.Creds) {
    $keysFile = Get-HostKeysPath $P
    $have = if (Test-Path -LiteralPath $keysFile) { @(Get-Content -LiteralPath $keysFile) } else { @() }
    $new = @(Get-VmHostKeys $vmx | ForEach-Object { "$ip $_" } | Where-Object { $have -cnotcontains $_ })   # case-sensitive: keys are base64
    if ($new) { Add-Content -Encoding ascii -LiteralPath $keysFile $new }
}
$url = "https://$ip"
Write-Host ''
if ($sharedNote) { Write-Host $sharedNote }
Write-Host "CML is ready at $url"
try { Set-Clipboard -Value $url; Write-Host 'The address is on the clipboard.' } catch { }
Write-Host "Log in as $admin. The first password is the app_pass line in credentials\initial-credentials.txt, unless you've changed it."
Write-Host 'Your browser will warn that the certificate isn''t trusted. That''s expected; carry on to the site.'
if ($hasLicence) { Write-Host (Get-LicenceText $ip) }
if (Test-Path $P.SshKey) {
    Write-Host "SSH, from the kit folder: ssh -i .\credentials\cmllabkit_ed25519 -p 1122 $sysadmin@$ip"
} else {
    Write-Host "SSH, with your own key: ssh -p 1122 $sysadmin@$ip"
}
Write-Host ''
Invoke-DoneSound   # CML may have taken minutes; the sound says it's ready
$showLock.Dispose()   # nothing left to change, so this question mustn't hold up another window
$answer = Read-Host 'Type Y to open CML in your browser now, or press Enter to finish'
if ($answer -eq 'Y') { Start-Process $url }
