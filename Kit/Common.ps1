# Shared by New-CmlLab.ps1, Build-CmlLab.ps1, Show-CmlLab.ps1 and Remove-CmlLab.ps1.
# Dot-source it:  . (Join-Path $PSScriptRoot 'Kit\Common.ps1')

# The kit is written and tested for Windows PowerShell 5.1, which comes with
# Windows. PowerShell 7 behaves differently in places (Show-CmlLab couldn't
# accept CML's own certificate, and files are written in another encoding), so
# stop before anything happens. An exit here would only end this file, not the
# script that loaded it, so each script checks $KitWrongPowerShell and exits.
$KitWrongPowerShell = $PSVersionTable.PSVersion.Major -ge 6
if ($KitWrongPowerShell) {
    Write-Host 'Please run this in Windows PowerShell, not PowerShell 7.'
    Write-Host 'Open Windows PowerShell from the Start menu, or type powershell and press Enter, then run the script again.'
}

function Write-Step($text) { Write-Host ''; Write-Host "== $text" }
function Write-Info($text) { Write-Host "   $text" }

# Shows an error as one plain message, instead of PowerShell's usual block of
# red detail (script line, position, category), which a screen reader reads out
# in full. The kit's own errors are already written for people, so they're
# shown as they are. Anything else is a surprise, so it also gets the script
# and line number, for a bug report. Each script calls this from its catch (so
# the message reaches setup.log) or its trap, then exits with code 1.
function Write-KitError($err) {
    Write-Host ''
    Write-Host "Error: $($err.Exception.Message)"
    if (-not $err.Exception.WasThrownFromThrowStatement -and $err.InvocationInfo.ScriptName) {
        Write-Host "   (For a bug report: $(Split-Path -Leaf $err.InvocationInfo.ScriptName), line $($err.InvocationInfo.ScriptLineNumber).)"
    }
}

# Plays Windows' notification sound. Screen readers often don't read text that
# appears after a long quiet wait, so the scripts play this when they finish,
# or need an answer, after one; it says "read the screen now". It waits for
# the sound to end, as a script that exits straight away would cut it off.
function Invoke-DoneSound {
    try {
        $wav = Join-Path $env:WINDIR 'Media\Windows Notify System Generic.wav'
        if (Test-Path $wav) { (New-Object System.Media.SoundPlayer $wav).PlaySync() }
        else { [System.Media.SystemSounds]::Asterisk.Play(); Start-Sleep -Milliseconds 800 }
    } catch { }   # no sound device: carry on silently
}

# Run a program, returning its output as text without PowerShell treating
# messages on its error stream as failures.
function Invoke-Quiet {
    param([string]$Exe, [string[]]$Arguments)
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $out = & $Exe @Arguments 2>&1 | ForEach-Object { "$_" } }
    finally { $ErrorActionPreference = $old }
    [pscustomobject]@{ Output = ($out -join "`n"); ExitCode = $LASTEXITCODE }
}

# Run one of VMware's tools. When it works, it says nothing: the caller says
# what's happening in plain words. When it fails, its messages are shown (and
# so kept in setup.log), without the hundreds of percentage lines.
function Invoke-Tool {
    param([string]$Exe, [string[]]$Arguments, [string]$Name)
    $r = Invoke-Quiet $Exe $Arguments
    if (-not $r.ExitCode) { return }
    $skip = '^\s*$|Disk progress:|Grow: \d+% done|third-party|utility in the virtual machine|partitions\. For more|std_adp\.php|^WARNING: If the virtual disk|enableMPTSupport|^Warning:\s*$'
    $r.Output -split "`r?`n" | Where-Object { $_ -notmatch $skip } | ForEach-Object { Write-Info ($_.Trim()) }
    throw "$Name failed (exit $($r.ExitCode))."
}

# VMware Workstation's folder: 26H1 and later are 64-bit, in Program Files;
# older versions were in Program Files (x86). Returns $null if not installed.
function Find-Workstation {
    'C:\Program Files\VMware\VMware Workstation', 'C:\Program Files (x86)\VMware\VMware Workstation' |
        Where-Object { Test-Path (Join-Path $_ 'vmrun.exe') } | Select-Object -First 1
}

# Whether Hyper-V would stop the CML VM from starting. CML needs nested
# virtualisation, which VMware can only give when Windows' hypervisor is off.
#   Off           - the hypervisor isn't running, so the VM can start.
#   On            - it's running and the kit's switch script hasn't been run.
#   RestartNeeded - "Switch to CML mode.cmd" has run (it leaves a record in
#                   ProgramData), but Windows hasn't restarted since.
# Reading these needs no admin rights.
function Get-HyperVState {
    if (-not (Get-CimInstance Win32_ComputerSystem).HypervisorPresent) { return 'Off' }
    if (Test-Path (Join-Path $env:ProgramData 'CMLLabKit\hyperv-before.txt')) { return 'RestartNeeded' }
    'On'
}

# Runs "Switch to CML mode.cmd" from the Kit folder, elevated, without letting
# it restart the PC. Windows asks for permission first. Returns $true if it
# finished without errors.
function Invoke-CmlModeSwitch($KitRoot) {
    $cmd = Join-Path $KitRoot 'Kit\Switch to CML mode.cmd'
    try {
        $proc = Start-Process -FilePath $cmd -ArgumentList 'norestart' -Verb RunAs -Wait -PassThru
        return ($proc.ExitCode -eq 0)
    } catch {
        # Most often the Windows permission prompt was declined.
        return $false
    }
}

# All the paths the kit uses. Like MSLab, everything lives in the kit folder
# itself; only the VM can go elsewhere (VMFolder in LabConfig.ps1).
function Get-LabPaths($KitRoot) {
    $p = @{ Root = $KitRoot }
    $p.Media   = Join-Path $KitRoot 'media'
    $p.Ubuntu  = Join-Path $KitRoot 'ubuntu'
    $p.Build   = Join-Path $KitRoot 'build'
    $p.CmlData = Join-Path $p.Build 'cloud-cml-data'
    $p.VmDir   = Join-Path $KitRoot 'vm'            # replaced by VMFolder if it's set
    $p.Config  = Join-Path $KitRoot 'LabConfig.ps1'
    $p.Log     = Join-Path $KitRoot 'setup.log'
    $p.BuiltVm = Join-Path $p.Build 'built-vm.txt'  # where Build-CmlLab.ps1 put the VM
    $p.Creds   = Join-Path $KitRoot 'credentials'   # passwords and the kit's SSH key
    $p.SshKey  = Join-Path $p.Creds 'cmllabkit_ed25519'
    $p
}

# Whether a .vmx has a setting, by name (VMware ignores case in names).
function Test-VmxKey($Vmx, $Key) {
    [bool](Select-String -LiteralPath $Vmx -Pattern ('^\s*' + [regex]::Escape($Key) + '\s*=') -Quiet)
}

# Whether this kit built the VM, so it's safe to change or delete. Either the
# .vmx carries the kit's marker (make_vm_config.py writes it, from 0.1.3), or
# it's the VM Build-CmlLab.ps1 recorded straight after importing it. A folder
# and .vmx with the same name isn't enough: Workstation lays out every VM so.
function Test-KitVm($P, $Vmx) {
    if (Test-VmxKey $Vmx 'guestinfo.cmllabkit') { return $true }
    if (Test-Path $P.BuiltVm) {
        $recorded = (Get-Content $P.BuiltVm -Raw).Trim()
        if ($recorded -and (Test-Path -LiteralPath $recorded) -and
            (Resolve-Path -LiteralPath $recorded).Path -eq (Resolve-Path -LiteralPath $Vmx).Path) { return $true }
    }
    $false
}

# Whether the build finished. The first-boot settings are the last thing the
# build writes, all at once, so a .vmx without them is from a build that failed
# part-way: it would start as plain Ubuntu, with nothing to install CML.
# Once CML is installed the value is cleared, but the line stays (see
# Clear-FirstBootData).
function Test-VmFinished($Vmx) { Test-VmxKey $Vmx 'guestinfo.userdata' }

# Runs vmrun with a time limit. Returns an object with ExitCode and Lines (the
# output), or $null if it didn't finish in time. vmrun can hang indefinitely,
# for example while Workstation waits for an answer to a question about the
# VM, and stays hung even after the question is answered; so a stuck call is
# ended and the script carries on. Callers must check ExitCode: a failed call
# is not an answer either.
function Invoke-Vmrun($Vmrun, [string[]]$Arguments, [int]$TimeoutSec = 30) {
    $psi = New-Object Diagnostics.ProcessStartInfo $Vmrun
    $psi.Arguments = (@('-T', 'ws') + $Arguments | ForEach-Object { '"' + $_ + '"' }) -join ' '
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $proc = [Diagnostics.Process]::Start($psi)
    # Read both streams while waiting, so a full buffer can't stall vmrun.
    $out = $proc.StandardOutput.ReadToEndAsync()
    $null = $proc.StandardError.ReadToEndAsync()
    if (-not $proc.WaitForExit($TimeoutSec * 1000)) {
        try { $proc.Kill() } catch { }
        $script:VmrunTimedOut = $true   # for callers that only get "no answer" back, like Get-VmIp
        return $null
    }
    $proc.WaitForExit()   # lets the output finish arriving
    [pscustomobject]@{
        ExitCode = $proc.ExitCode
        Lines    = @($out.Result -split "`r?`n" | Where-Object { $_.Trim() })
    }
}

# The .vmx paths of the running VMs, or $null if that isn't known for sure.
# Anything but a clean answer counts as "not known": a timeout, a failure, or
# output not in vmrun's usual form ("Total running VMs: N", then N paths). It
# must never look like "nothing running", or a running VM could be changed or
# deleted.
function Get-RunningVms($Vmrun) {
    $r = Invoke-Vmrun $Vmrun @('list')
    if ($null -eq $r -or $r.ExitCode -ne 0 -or $r.Lines.Count -lt 1) { return $null }
    if ($r.Lines[0] -match '^Total running VMs:\s*(\d+)\s*$') { $count = [int]$Matches[1] } else { return $null }
    $vms = @($r.Lines | Select-Object -Skip 1)
    if ($vms.Count -ne $count) { return $null }
    # The comma keeps an empty list as an empty list: PowerShell would
    # otherwise turn it into $null, which means "not known" here.
    , $vms
}

# Starts the VM in the background, without Workstation's window. The first
# start must happen this way: started from Workstation's window, the VM is
# blocked from its shared folder (Workstation does that for any VM it didn't
# create), and CML installs from that folder. Returns $true if it started.
function Start-KitVm($Vmrun, $Vmx) {
    $r = Invoke-Vmrun $Vmrun @('start', $Vmx, 'nogui') 120
    if ($null -eq $r) { Write-Host $VmrunStuckText; return $false }
    if ($r.ExitCode) {
        Write-Host "Workstation couldn't start the VM: $(($r.Lines | Select-Object -First 1))"
        return $false
    }
    $true
}

# Whether the VM still has the kit's shared folder (cmlmedia), which
# Show-CmlLab.ps1 removes after the install. Only the first maxNum entries
# count: once a folder is removed, Workstation lowers maxNum but can leave the
# old sharedFolderN lines in the .vmx. A share the user added later isn't
# the kit's, so it's ignored.
function Test-KitSharedFolder($Vmx) {
    $vals = @{}
    foreach ($line in [IO.File]::ReadAllLines($Vmx)) {
        if ($line -match '^\s*(sharedFolder[^=\s]*)\s*=\s*"([^"]*)"') { $vals[$Matches[1].ToLower()] = $Matches[2] }
    }
    $max = 0; [void][int]::TryParse("$($vals['sharedfolder.maxnum'])", [ref]$max)
    for ($i = 0; $i -lt $max; $i++) {
        if ($vals["sharedfolder$i.guestname"] -eq 'cmlmedia' -and $vals["sharedfolder$i.present"] -ne 'FALSE') { return $true }
    }
    $false
}

# Notes kept with the VM's credentials, so Remove-CmlLab.ps1 deletes them with it.
# The network to switch to once CML is installed: Build-CmlLab.ps1 writes it
# when Network is hostonly (the install needs the internet, so the VM starts on
# nat), and Show-CmlLab.ps1 applies it.
function Get-PendingNetworkPath($P) { Join-Path $P.Creds 'network-after-install.txt' }
# The VM's SSH host keys at every address Show-CmlLab.ps1 has reported, one
# "address type key" per line, so Remove-CmlLab.ps1 can clear the VM's
# known-hosts entries even after its address has changed (a network change, or
# a new address from nat), without touching another machine that has since
# used one of those addresses.
function Get-HostKeysPath($P) { Join-Path $P.Creds 'host-keys.txt' }

# The VM's SSH host keys, as "type key" strings, or an empty list. On its first
# boot the VM prints them to its console, which the kit saves as serial.log
# in the VM's folder, between "BEGIN SSH HOST KEY KEYS" and "END SSH HOST KEY
# KEYS". (ssh-keyscan can't be used: Windows' copy offers a key exchange it
# doesn't support, and this server picks it, so it gets no keys back.)
function Get-VmHostKeys($Vmx) {
    $log = Join-Path (Split-Path $Vmx) 'serial.log'
    if (-not (Test-Path -LiteralPath $log)) { return @() }
    $keys = @(); $inBlock = $false
    # Get-Content, as Workstation keeps the file open while the VM runs.
    foreach ($l in @(Get-Content -LiteralPath $log -ErrorAction SilentlyContinue)) {
        if ($l -match 'BEGIN SSH HOST KEY KEYS') { $inBlock = $true; continue }
        if ($l -match 'END SSH HOST KEY KEYS') { $inBlock = $false; continue }
        if ($inBlock -and $l -match '(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) (AAAA[A-Za-z0-9+/]+={0,3})') {
            $keys += "$($Matches[1]) $($Matches[3])"
        }
    }
    @($keys | Select-Object -Unique)   # case-sensitive, as base64 keys need
}

# Removes known_hosts lines for [address]:1122 whose key is one of the given
# "type key" strings, keeping everything else exactly as it was. Hashed
# entries are found with ssh-keygen -F. Lines naming several hosts are left
# alone, as they also vouch for something else. Returns how many match; with
# -CountOnly, nothing is changed. Throws if the file can't be searched, so a
# failure is never mistaken for "no entries".
function Remove-KnownHostKeys($KnownHosts, $Ip, [string[]]$Keys, [switch]$CountOnly) {
    if (-not (Test-Path -LiteralPath $KnownHosts) -or -not $Keys) { return 0 }
    # In Windows PowerShell 5.1, under the scripts' 'Stop', redirecting a
    # program's error stream (2>$null) turns anything it writes there into an
    # error that ends the script. The exit code is checked instead.
    $ErrorActionPreference = 'Continue'
    $text = [IO.File]::ReadAllText($KnownHosts)
    $nl = if ($text -match "`r`n") { "`r`n" } else { "`n" }
    $lines = $text -split "`r?`n"
    $found = @(& ssh-keygen.exe -F "[$Ip]:1122" -f $KnownHosts 2>$null)
    # ssh-keygen -F: 0 found, 1 not found, anything else couldn't search.
    if ($LASTEXITCODE -notin 0, 1) { throw "ssh-keygen couldn't search your SSH known-hosts file (exit $LASTEXITCODE)." }
    $drop = @{}
    foreach ($m in $found) {
        if ("$m" -match 'found: line (\d+)') {
            $i = [int]$Matches[1] - 1
            $f = $lines[$i] -split '\s+'
            # -ccontains: keys are base64, where upper and lower case differ.
            if ($f.Count -ge 3 -and $f[0] -notmatch ',' -and $Keys -ccontains "$($f[1]) $($f[2])") { $drop[$i] = $true }
        }
    }
    if ($drop.Count -and -not $CountOnly) {
        $kept = for ($i = 0; $i -lt $lines.Count; $i++) { if (-not $drop[$i]) { $lines[$i] } }
        [IO.File]::WriteAllText($KnownHosts, ($kept -join $nl), (New-Object Text.UTF8Encoding($false)))
    }
    $drop.Count
}

# Sets one setting in a switched-off VM's .vmx, keeping everything else. With
# -Remove, also deletes those settings, in the same write. The new version is
# written beside the .vmx, then swapped in with one step, so if this is
# interrupted the .vmx is either the old one or the new one, never part of
# each. The swap keeps the .vmx's permissions. The new file's name is unique,
# and only the file made here is ever cleaned up.
function Set-VmxValue($Vmx, $Key, $Value, [string[]]$Remove = @()) {
    $pat = '^\s*' + [regex]::Escape($Key) + '\s*='
    $new = "$Key = `"$Value`""
    $found = $false
    $out = foreach ($l in [IO.File]::ReadAllLines($Vmx)) {
        if ($l -match $pat) { $found = $true; $new; continue }
        $name = ($l -split '=', 2)[0].Trim()
        if ($Remove -notcontains $name) { $l }
    }
    if (-not $found) { $out = @($out) + $new }
    $tmp = "$Vmx.$([Guid]::NewGuid().ToString('N')).new"
    $stream = [IO.File]::Open($tmp, 'CreateNew', 'Write', 'None')   # fails if the file exists, before the clean-up below applies
    try {
        try {
            $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes((@($out) -join "`r`n") + "`r`n")
            $stream.Write($bytes, 0, $bytes.Length)
        } finally { $stream.Dispose() }
        [IO.File]::Replace($tmp, $Vmx, [NullString]::Value)   # no backup copy: it would hold the old values
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
    }
}

# The first-boot data in the .vmx (guestinfo.userdata) holds the setup
# passwords, the cluster secret and any licence token, only encoded, not
# encrypted. It's needed for the install and never again, so Show-CmlLab.ps1
# clears it once CML is installed. "---" is cloud-init's own "no data" value:
# the line stays, so Test-VmFinished still sees a finished build, and the
# metadata (the instance ID) stays too, so cloud-init knows it's the same VM
# and doesn't set it up again. vmrun can't change guestinfo settings on a
# running VM, so the VM must be switched off.
# The encoding setting goes too, as "---" isn't encoded; if it's still there,
# the clear-out isn't complete.
function Test-FirstBootDataLeft($Vmx) {
    $l = Select-String -LiteralPath $Vmx -Pattern '^\s*guestinfo\.userdata\s*=' | Select-Object -First 1
    [bool]($l -and ($l.Line -notmatch '=\s*"---"\s*$' -or (Test-VmxKey $Vmx 'guestinfo.userdata.encoding')))
}
function Clear-FirstBootData($Vmx) {
    Set-VmxValue $Vmx 'guestinfo.userdata' '---' -Remove 'guestinfo.userdata.encoding'
}

# Shuts the VM down, gently, then by force after 90 seconds. Returns $true
# once Workstation confirms it's off; "no answer" never counts as off.
function Stop-KitVm($Vmrun, $Vmx) {
    $null = Invoke-Vmrun $Vmrun @('stop', $Vmx, 'soft') 120
    $t = 0
    while ($t -lt 90) {
        $r = Get-RunningVms $Vmrun
        if ($null -ne $r -and $r -notcontains $Vmx) { return $true }
        Start-Sleep 5; $t += 5
    }
    $null = Invoke-Vmrun $Vmrun @('stop', $Vmx, 'hard') 60
    Start-Sleep 5
    $r = Get-RunningVms $Vmrun
    ($null -ne $r -and $r -notcontains $Vmx)
}

# What to tell people when Workstation doesn't answer vmrun properly.
$VmrunStuckText = 'Workstation isn''t answering. If its window is asking a question about the VM, answer it.'

# The VM's IP address, or $null. getGuestIPAddress is the usual way, but on a
# VM started with vmrun it can wrongly say VMware Tools aren't running once the
# VM has restarted itself; the address the tools publish still works then.
function Get-VmIp($Vmrun, $Vmx) {
    foreach ($try in @(@('getGuestIPAddress', $Vmx), @('readVariable', $Vmx, 'guestVar', 'ip'))) {
        $r = Invoke-Vmrun $Vmrun $try 15
        if ($null -eq $r -or $r.ExitCode -ne 0) { continue }
        $out = "$($r.Lines | Select-Object -First 1)".Trim()
        if ($out -match '^\d+\.\d+\.\d+\.\d+$' -and $out -ne '0.0.0.0') { return $out }
    }
    $null
}

# Creates the credentials folder so that only the current user can open it.
# Files made inside inherit that, which Windows' ssh also insists on for keys.
function New-CredentialsFolder($Path) {
    if (-not (Test-Path $Path)) { New-Item -ItemType Directory $Path | Out-Null }
    $me = "$env:USERDOMAIN\$env:USERNAME"
    $r = Invoke-Quiet icacls.exe @($Path, '/inheritance:r', '/grant:r', "${me}:(OI)(CI)F")
    if ($r.ExitCode) { throw "Couldn't restrict $Path to your account (icacls exit $($r.ExitCode)): $($r.Output)" }
}

# The OneDrive folder a path is inside, or $null. OneDrive would try to sync
# gigabytes of CML files and VM disks, and can lock them while it does.
function Get-OneDriveParent($Path) {
    foreach ($od in $env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial) {
        if ($od -and ($Path.TrimEnd('\') + '\').StartsWith($od.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { return $od }
    }
    $null
}

# Stops if the kit folder is inside OneDrive.
function Assert-NotOneDrive($KitRoot) {
    $od = Get-OneDriveParent $KitRoot
    if ($od) {
        throw ("The kit folder is inside OneDrive.`n" +
            "   The kit keeps about 3 GB of CML files in its own folder, and OneDrive would try to upload them all.`n" +
            "   Move the whole kit folder somewhere outside OneDrive, for example C:\CMLLabKit, then run this again from there.")
    }
}

# The VM's .vmx path for the given settings.
function Get-VmxPath($P, $Cfg) {
    Join-Path $P.VmDir "$($Cfg.VMName)\$($Cfg.VMName).vmx"
}

# Time zone names. Windows uses its own names ("GMT Standard Time"), Ubuntu
# uses IANA names ("Europe/London"). Windows 10 1903 and later include ICU,
# which converts between them, so this PC's zone can be used and a typed name
# can be checked. Without ICU, both helpers return $null.
function Initialize-Icu {
    if ('CmlLabKit.Icu' -as [type]) { return $true }
    try {
        Add-Type -ErrorAction Stop -Namespace CmlLabKit -Name Icu -MemberDefinition @'
[DllImport("icu.dll", CharSet = CharSet.Unicode)]
public static extern int ucal_getTimeZoneIDForWindowsID(string winid, int len, IntPtr region, System.Text.StringBuilder id, int capacity, ref int status);
[DllImport("icu.dll", CharSet = CharSet.Unicode)]
public static extern int ucal_getWindowsTimeZoneID(string id, int len, System.Text.StringBuilder winid, int capacity, ref int status);
'@
        return $true
    } catch { return $false }
}

# This PC's time zone as an IANA name, or $null if it can't be worked out.
function Get-HostTimeZone {
    if (-not (Initialize-Icu)) { return $null }
    try {
        $win = (Get-TimeZone).Id
        $sb = New-Object System.Text.StringBuilder 128; $status = 0
        $n = [CmlLabKit.Icu]::ucal_getTimeZoneIDForWindowsID($win, $win.Length, [IntPtr]::Zero, $sb, $sb.Capacity, [ref]$status)
        if ($status -le 0 -and $n -gt 0) { return $sb.ToString() }
    } catch { }
    $null
}

# $true or $false for whether an IANA name is known, or $null if it can't be checked.
function Test-TimeZoneName($Name) {
    if ($Name -in 'UTC', 'Etc/UTC') { return $true }
    if (-not (Initialize-Icu)) { return $null }
    try {
        $sb = New-Object System.Text.StringBuilder 128; $status = 0
        $n = [CmlLabKit.Icu]::ucal_getWindowsTimeZoneID($Name, $Name.Length, $sb, $sb.Capacity, [ref]$status)
        return ($status -le 0 -and $n -gt 0)
    } catch { return $null }
}

# This PC's keyboard layout as a Linux (XKB) layout name, or $null if it
# isn't one of the common ones below.
function Get-HostKeyboardLayout {
    $map = @{
        '00000409' = 'us'; '00020409' = 'us'; '00010409' = 'us'; '00000809' = 'gb'; '00001809' = 'ie'
        '00001009' = 'ca'; '00000c0c' = 'ca'; '00000407' = 'de'; '00000807' = 'ch'; '0000100c' = 'ch'
        '0000040c' = 'fr'; '0000080c' = 'be'; '00000813' = 'be'; '00000413' = 'nl'; '00000410' = 'it'
        '0000040a' = 'es'; '0000080a' = 'latam'; '00000816' = 'pt'; '00000416' = 'br'; '00010416' = 'br'
        '00000406' = 'dk'; '00000414' = 'no'; '0000041d' = 'se'; '0000040b' = 'fi'; '0000040f' = 'is'
        '00000415' = 'pl'; '00000405' = 'cz'; '0000041b' = 'sk'; '0000040e' = 'hu'; '00000418' = 'ro'
        '00000419' = 'ru'; '00000422' = 'ua'; '00000408' = 'gr'; '0000041f' = 'tr'; '00000411' = 'jp'
        '00000412' = 'kr'; '0000040d' = 'il'
    }
    try {
        $tip = @((Get-WinUserLanguageList)[0].InputMethodTips)[0]
        if ($tip -match '^[0-9A-Fa-f]{4}:([0-9A-Fa-f]{8})$') { return $map[$Matches[1].ToLower()] }
    } catch { }
    $null
}

# Reads LabConfig.ps1, fills in anything missing with the defaults from the
# template, and stops with a plain explanation if a value isn't usable.
function Read-LabConfig {
    param([string]$KitRoot, [string]$ConfigFile)
    . (Join-Path $KitRoot 'Kit\LabConfig.template.ps1')
    $defaults = $LabConfig
    $parseErrors = $null
    [void][Management.Automation.Language.Parser]::ParseFile($ConfigFile, [ref]$null, [ref]$parseErrors)
    if ($parseErrors) {
        $e = $parseErrors[0]
        throw ("LabConfig.ps1 can't be read: line $($e.Extent.StartLineNumber): $($e.Message)`n" +
            "   Check that every value has matching quotes and each setting is on its own line.`n" +
            "   To start again, delete LabConfig.ps1 and run New-CmlLab.ps1; a fresh one with the defaults is created.")
    }
    . $ConfigFile
    if ($LabConfig -isnot [hashtable]) { throw "$ConfigFile must set `$LabConfig = @{ ... }." }
    $c = @{}
    foreach ($k in $defaults.Keys) { $c[$k] = if ($LabConfig.ContainsKey($k)) { $LabConfig[$k] } else { $defaults[$k] } }
    # Settings earlier versions had. Still accepted, so an old LabConfig.ps1
    # keeps working, but ignored; RetiredSettings says which were found.
    $retired = @('StartAfterBuild')   # retired once the kit always started a new VM itself (see Build-CmlLab.ps1)
    $c.RetiredSettings = @($LabConfig.Keys | Where-Object { $_ -in $retired })
    foreach ($k in $LabConfig.Keys) { if (-not $defaults.ContainsKey($k) -and $k -notin $retired) { throw "LabConfig.ps1: unknown setting '$k'. Check the spelling." } }

    $problems = @()
    $hostCpus = (Get-CimInstance Win32_ComputerSystem).NumberOfLogicalProcessors
    $hostGB   = [math]::Floor((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
    if ($c.VMName -notmatch '^[A-Za-z0-9_-]{1,40}$') { $problems += "VMName '$($c.VMName)': use only letters, numbers, - and _." }
    if (-not ($c.CPUs -is [int]) -or $c.CPUs -lt 2 -or $c.CPUs -gt $hostCpus) { $problems += "CPUs $($c.CPUs): must be a whole number from 2 to $hostCpus (this PC's limit)." }
    if (-not ($c.MemoryGB -is [int]) -or $c.MemoryGB -lt 8 -or $c.MemoryGB -gt ($hostGB - 4)) { $problems += "MemoryGB $($c.MemoryGB): must be a whole number from 8 to $($hostGB - 4) (this PC has $hostGB GB; Windows needs about 4)." }
    if (-not ($c.DiskGB -is [int]) -or $c.DiskGB -lt 32 -or $c.DiskGB -gt 2000) { $problems += "DiskGB $($c.DiskGB): must be a whole number from 32 to 2000." }
    if ($c.Network -notin 'nat', 'bridged', 'hostonly') { $problems += "Network '$($c.Network)': must be 'nat', 'bridged' or 'hostonly'." }
    if ($c.Hostname -notmatch '^(?=.{1,63}$)[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$') { $problems += "Hostname '$($c.Hostname)': letters, numbers and -, not starting or ending with -." }
    foreach ($u in 'AdminUser', 'SysadminUser') {
        if ($c[$u] -cnotmatch '^[a-z_][a-z0-9_-]{0,31}$') { $problems += "$u '$($c[$u])': lower-case letters, numbers, - and _, starting with a letter." }
    }
    if ($c.SysadminUser -in 'root', 'ubuntu', 'virl2', 'libvirt-qemu', 'daemon', 'bin', 'sys', 'nobody') { $problems += "SysadminUser '$($c.SysadminUser)' is reserved on the server. Pick another name." }
    if ($c.AdminUser -eq $c.SysadminUser) { $problems += 'AdminUser and SysadminUser must be different.' }
    # Licence: only for paid editions; empty for CML-Free.
    if ($c.LicenseToken -isnot [string]) { $problems += "LicenseToken must be text in quotes, or ''." }
    else {
        $c.LicenseToken = $c.LicenseToken.Trim()
        # Goes into a shell file in quotes, so only the characters tokens use.
        if ($c.LicenseToken -and $c.LicenseToken -notmatch '^[A-Za-z0-9%+/=._-]{20,2000}$') {
            $problems += "LicenseToken doesn't look like a registration token. Copy it again from Cisco's Smart Software Manager; it's one long line of letters, numbers and symbols such as % and =."
        }
    }
    if ($c.LicenseType -cnotin 'CML_Personal', 'CML_Personal40', 'CML_Enterprise', 'CML_Education') {
        $problems += "LicenseType '$($c.LicenseType)': must be 'CML_Personal', 'CML_Personal40', 'CML_Enterprise' or 'CML_Education'."
    }
    if (-not ($c.LicenseNodes -is [int]) -or $c.LicenseNodes -lt 0 -or $c.LicenseNodes -gt 10000) {
        $problems += "LicenseNodes $($c.LicenseNodes): must be a whole number, 0 or more."
    } elseif ($c.LicenseNodes -gt 0 -and $c.LicenseType -notin 'CML_Enterprise', 'CML_Education') {
        $problems += "LicenseNodes only applies to CML_Enterprise and CML_Education. Set it to 0 for $($c.LicenseType)."
    }
    if ($c.EnablePatty -isnot [bool]) { $problems += "EnablePatty must be `$true or `$false." }

    # VM folder: empty means the vm folder inside the kit.
    if ($c.VMFolder -isnot [string]) { $problems += "VMFolder must be a folder path in quotes, or ''." }
    elseif ($c.VMFolder.Trim()) {
        $vf = $c.VMFolder.Trim()
        if ($vf.IndexOfAny([IO.Path]::GetInvalidPathChars()) -ge 0 -or $vf -notmatch '^[A-Za-z]:\\') {
            $problems += "VMFolder '$vf': use a full path starting with a drive letter, for example 'D:\VMs'."
        } elseif (Get-OneDriveParent $vf) {
            $problems += "VMFolder '$vf' is inside OneDrive, which would try to upload the VM's disk. Pick a folder outside OneDrive."
        } elseif (-not (Test-Path -LiteralPath ([IO.Path]::GetPathRoot($vf)))) {
            $problems += "VMFolder '$vf': drive $([IO.Path]::GetPathRoot($vf)) doesn't exist."
        } else { $c.VMFolder = $vf.TrimEnd('\') }
    } else { $c.VMFolder = '' }

    # Time zone and keyboard: empty means the same as this PC.
    $c.TimeZoneNote = ''
    if ($c.TimeZone -isnot [string]) { $problems += "TimeZone must be text in quotes, or ''." }
    elseif (-not $c.TimeZone.Trim()) {
        $tz = Get-HostTimeZone
        if ($tz) { $c.TimeZone = $tz; $c.TimeZoneNote = ' (same as this PC)' }
        else { $c.TimeZone = 'UTC'; $c.TimeZoneNote = " (this PC's couldn't be worked out; set TimeZone to change it)" }
    } else {
        $c.TimeZone = $c.TimeZone.Trim()
        $ok = Test-TimeZoneName $c.TimeZone
        if ($ok -eq $false -or ($ok -eq $null -and $c.TimeZone -notmatch '^[A-Za-z_]+(/[A-Za-z0-9_+-]+){0,2}$')) {
            $problems += "TimeZone '$($c.TimeZone)' isn't a time zone name Linux knows. Use the form Region/City, for example 'Europe/London' or 'America/New_York', or 'UTC'."
        }
    }
    $c.KeyboardNote = ''
    if ($c.KeyboardLayout -isnot [string]) { $problems += "KeyboardLayout must be text in quotes, or ''." }
    elseif (-not $c.KeyboardLayout.Trim()) {
        $kb = Get-HostKeyboardLayout
        if ($kb) { $c.KeyboardLayout = $kb; $c.KeyboardNote = ' (same as this PC)' }
        else { $c.KeyboardLayout = 'us'; $c.KeyboardNote = " (this PC's couldn't be worked out; set KeyboardLayout to change it)" }
    } elseif ($c.KeyboardLayout.Trim() -cnotmatch '^[a-z]{2,6}$') {
        $problems += "KeyboardLayout '$($c.KeyboardLayout)': use a Linux layout name in lower case, for example 'gb', 'us', 'de' or 'fr'."
    } else { $c.KeyboardLayout = $c.KeyboardLayout.Trim() }

    # SSH key: empty means the kit makes one; otherwise public key text or a .pub file path.
    $c.SshKeyFingerprint = ''
    if ($c.SshPublicKey -isnot [string]) { $problems += "SshPublicKey must be text in quotes, or ''." }
    elseif ($c.SshPublicKey.Trim()) {
        $k = $c.SshPublicKey.Trim()
        $isFile = $false
        if ($k -notmatch '^(ssh-|ecdsa-|sk-)' -and $k -notmatch '[\r\n]' -and $k.IndexOfAny([IO.Path]::GetInvalidPathChars()) -lt 0) {
            $isFile = Test-Path -LiteralPath $k -PathType Leaf
        }
        if ($isFile) {
            $k = (Get-Content -LiteralPath $k | Where-Object { $_.Trim() } | Select-Object -First 1)
            if ($k) { $k = $k.Trim() }
        }
        if ($k -match 'PRIVATE KEY') {
            $problems += 'SshPublicKey contains a PRIVATE key. Remove it from LabConfig.ps1 now, and paste the PUBLIC key instead (it starts with ssh-ed25519 or ssh-rsa).'
        } elseif ($k -notmatch '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com) [A-Za-z0-9+/]+={0,3}( [^\r\n]*)?$') {
            $problems += "SshPublicKey isn't a public key or a path to one. It should be one line starting with ssh-ed25519 or ssh-rsa."
        } else {
            $tmp = Join-Path $env:TEMP "cmllab-key-$PID.pub"
            Set-Content -Encoding ascii -LiteralPath $tmp $k
            $fp = Invoke-Quiet ssh-keygen.exe @('-l', '-f', $tmp)
            Remove-Item -LiteralPath $tmp -Force
            if ($fp.ExitCode) { $problems += 'SshPublicKey looks like a key but is damaged or incomplete. Copy the whole public key again; it is one long line.' }
            else { $c.SshPublicKey = $k; $c.SshKeyFingerprint = ($fp.Output -split '\s+')[1] }
        }
    } else { $c.SshPublicKey = '' }

    if ($problems) {
        throw ("LabConfig.ps1 has problems. Fix them, save, and run this again:`n   - " + ($problems -join "`n   - "))
    }
    $c
}

# Reads the lab's settings back in one sentence, plus the SSH key.
function Write-LabSettings($Cfg) {
    Write-Info ("Settings: VM '{0}', {1} CPUs, {2} GB memory, {3} GB disk, {4} network, hostname {5}, users {6} and {7}, PATty {8}." -f
        $Cfg.VMName, $Cfg.CPUs, $Cfg.MemoryGB, $Cfg.DiskGB, $Cfg.Network, $Cfg.Hostname, $Cfg.AdminUser, $Cfg.SysadminUser,
        $(if ($Cfg.EnablePatty) { 'on' } else { 'off' }))
    foreach ($k in $Cfg.RetiredSettings) { Write-Info "$k in LabConfig.ps1 isn't used any more, so it was ignored. You can delete that line." }
    if ($Cfg.VMFolder) { Write-Info "VM folder: your VMFolder setting" }
    else { Write-Info "VM folder: the kit's vm folder" }
    Write-Info "Time zone: $($Cfg.TimeZone)$($Cfg.TimeZoneNote)"
    Write-Info "Keyboard layout: $($Cfg.KeyboardLayout)$($Cfg.KeyboardNote)"
    if ($Cfg.SshPublicKey) { Write-Info "SSH key: your own public key, fingerprint $($Cfg.SshKeyFingerprint)" }
    else { Write-Info 'SSH key: the kit''s own, in the credentials folder' }
    if ($Cfg.LicenseToken) {
        $extra = if ($Cfg.LicenseNodes) { " with $($Cfg.LicenseNodes) extra nodes" } else { '' }
        Write-Info "Licence: $($Cfg.LicenseType)$extra, registered after the first restart. This is untested."
    } else { Write-Info 'Licence: none (CML-Free)' }
}
