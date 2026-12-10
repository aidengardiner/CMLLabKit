<#
.SYNOPSIS
    Builds the CML VM, once New-CmlLab.ps1 has prepared the kit folder.

.DESCRIPTION
    Run New-CmlLab.ps1 first, and check LabConfig.ps1. Then run this from the
    kit folder. It:
      1. checks VMware Workstation and Python are installed;
      2. reads and checks LabConfig.ps1, and checks the kit folder has
         everything New-CmlLab.ps1 prepares;
      3. builds the VM, in the kit's vm folder or in VMFolder if that's set.
         If the VM already exists, it applies CPU, memory and network changes
         instead, as long as the VM is switched off.
    A new VM is then started in the background to install CML, if Hyper-V is
    off; otherwise Show-CmlLab.ps1 starts it once Hyper-V is off.
    Everything it prints is also saved to setup.log in the kit folder.

.EXAMPLE
    .\Build-CmlLab.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Kit\Common.ps1')
if ($KitWrongPowerShell) { exit 1 }   # see the PowerShell version check in Kit\Common.ps1
trap { Write-KitError $_; exit 1 }   # errors outside the main try block: one plain message (see Kit\Common.ps1)
$KitRoot = $PSScriptRoot
Assert-NotOneDrive $KitRoot
$P = Get-LabPaths $KitRoot
if (-not (Test-Path $P.Config)) {
    throw "The kit hasn't been prepared yet (there's no LabConfig.ps1). Run .\New-CmlLab.ps1 first."
}

Start-Transcript -Path $P.Log -Append | Out-Null
try {
    Write-Host 'Building the CML lab.'

    # -------------------------------------------------------------- 1 checks
    Write-Step 'Step 1 of 3: checking installed software'
    $ws = Find-Workstation
    if (-not $ws) { throw 'VMware Workstation is not installed. Install it, then run this again.' }
    Write-Info 'VMware Workstation: found'
    if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
        throw 'Python was not found. Install it from python.org (tick "Add python.exe to PATH"), then run this again.'
    }
    Write-Info 'Python: found'

    # -------------------------------------------------------------- 2 settings and files
    Write-Step 'Step 2 of 3: settings and prepared files'
    $Cfg = Read-LabConfig $KitRoot $P.Config
    if ($Cfg.VMFolder) { $P.VmDir = $Cfg.VMFolder }
    Write-LabSettings $Cfg

    # Refuse to build from a half-prepared kit: each of these must exist exactly
    # once, or the generator wouldn't know which file to use.
    $notReady = @()
    if (-not (Test-Path (Join-Path $P.CmlData 'cml.sh'))) { $notReady += "Cisco's cloud-cml scripts" }
    if (@(Get-ChildItem $P.Ubuntu -Filter *.ova -File -ErrorAction SilentlyContinue).Count -ne 1) { $notReady += 'the Ubuntu image' }
    if (@(Get-ChildItem $P.Media -Filter 'cml2_*.pkg' -File -ErrorAction SilentlyContinue).Count -ne 1) { $notReady += 'the CML package' }
    if (@(Get-ChildItem $P.Media -Filter 'refplat-*.iso' -File -ErrorAction SilentlyContinue).Count -ne 1) { $notReady += 'the refplat ISO' }
    if ($notReady) {
        throw "The kit isn't fully prepared: missing or more than one of $($notReady -join ', '). Run .\New-CmlLab.ps1 first."
    }
    # New-CmlLab.ps1 leaves a .verified file beside each signature it checked.
    # A missing one isn't fatal (openssl may not be installed), just worth saying.
    $unchecked = @(Get-ChildItem (Join-Path $P.Media 'signatures') -Recurse -Filter *.signature -File -ErrorAction SilentlyContinue |
            Where-Object { -not (Test-Path "$($_.FullName).verified") })
    if ($unchecked) { Write-Info "Note: Cisco's signatures haven't been checked on $($unchecked.Count) file(s). Install Git for Windows and run New-CmlLab.ps1 again if you want them checked." }
    Write-Info 'Everything needed is in place.'

    $Vmx = Get-VmxPath $P $Cfg
    # One VM per kit folder, like MSLab. If the VM was built under another
    # name or folder, it has to be removed before building a new one.
    if (Test-Path $P.BuiltVm) {
        $old = (Get-Content $P.BuiltVm -Raw).Trim()
        if ($old -and $old -ne $Vmx -and (Test-Path -LiteralPath $old)) {
            throw ("This kit already has a VM called '$([IO.Path]::GetFileNameWithoutExtension($old))', and LabConfig.ps1 now names a different one.`n" +
                "   Change VMName and VMFolder back, or run .\Remove-CmlLab.ps1 to remove the old VM first.")
        }
    }

    # The generator (Kit\make_vm_config.py) reads the checked settings from
    # build\settings.json, so it never has to understand PowerShell files.
    $s = @{}; foreach ($k in $Cfg.Keys) { $s[$k] = $Cfg[$k] }
    $s.VmDir = $P.VmDir
    $s.Remove('LicenseToken')   # passed to the generator privately, not saved in the build folder
    $s.Remove('RetiredSettings')
    $s | ConvertTo-Json | Set-Content -Encoding utf8 (Join-Path $P.Build 'settings.json')
    $generator = Join-Path $KitRoot 'Kit\make_vm_config.py'

    # -------------------------------------------------------------- 3 the VM
    Write-Step 'Step 3 of 3: the VM'
    $vmrun = Join-Path $ws 'vmrun.exe'
    $newlyBuilt = $false
    # An existing VM is never rebuilt: everything except CPUs, memory and network
    # was baked in at its first boot, so changing it needs a remove and rebuild.
    if (Test-Path $Vmx) {
        # Only touch a VM this kit built, and only one whose build finished
        # (see Test-KitVm and Test-VmFinished in Kit\Common.ps1).
        if (-not (Test-KitVm $P $Vmx)) {
            throw ("There's already a VM called '$($Cfg.VMName)' where LabConfig.ps1 says this kit's VM goes, and this kit didn't build it, so it was left alone.`n" +
                "   Pick another VMName or VMFolder in LabConfig.ps1.")
        }
        if (-not (Test-VmFinished $Vmx)) {
            throw ("The last build of '$($Cfg.VMName)' didn't finish, so the VM isn't set up to install CML.`n" +
                "   Run .\Remove-CmlLab.ps1, then run this again.")
        }
        $running = Get-RunningVms $vmrun   # time-limited (see Invoke-Vmrun in Kit\Common.ps1)
        if ($null -eq $running) { throw "$VmrunStuckText Then run this again." }
        if ($running -contains $Vmx) {
            Write-Info "The VM '$($Cfg.VMName)' already exists and is running, so it was left alone."
            Write-Info 'To apply CPU, memory or network changes, shut it down and run this again.'
        } else {
            Write-Info "The VM '$($Cfg.VMName)' already exists. Applying the CPU, memory and network settings..."
            # While the switch to hostonly is still waiting, CML may not be
            # installed yet (the VM may never have started), and the install
            # needs the internet. So it stays on nat, and the note stays for
            # Show-CmlLab.ps1. Changing Network to nat or bridged ends the wait.
            $pending = Get-PendingNetworkPath $P
            $keepNat = ($Cfg.Network -eq 'hostonly') -and (Test-Path -LiteralPath $pending)
            if ($keepNat) {
                $s.Network = 'nat'
                $s | ConvertTo-Json | Set-Content -Encoding utf8 (Join-Path $P.Build 'settings.json')
            }
            $r = Invoke-Quiet python @('-I', $generator, '--hardware-only')
            $r.Output -split "`r?`n" | Where-Object { $_.Trim() } | ForEach-Object { Write-Info $_ }
            if ($r.ExitCode) { throw "make_vm_config.py failed (exit $($r.ExitCode))." }
            if ($keepNat) {
                Write-Info 'It stays on nat until Show-CmlLab.ps1 has seen CML installed, then switches to hostonly.'
            } elseif (Test-Path -LiteralPath $pending) {
                Remove-Item -LiteralPath $pending -Force   # LabConfig.ps1's network applies now
            }
        }
        Write-Info 'Other settings only apply to a new build: run .\Remove-CmlLab.ps1 first to start again.'
    } else {
        $newlyBuilt = $true
        $vmFolder = Split-Path $Vmx
        if ((Test-Path $vmFolder) -and (Get-ChildItem $vmFolder -Force)) {
            throw "There's already a folder called '$($Cfg.VMName)' with files in it where the VM would go, so nothing was built. Pick another VMName or VMFolder, or run .\Remove-CmlLab.ps1 if it's left over from an earlier VM."
        }
        Write-Info "Importing the Ubuntu image as '$($Cfg.VMName)'. This takes a minute or two..."
        New-Item -ItemType Directory -Force $P.VmDir | Out-Null
        $ova = (Get-ChildItem $P.Ubuntu -Filter *.ova -File)[0].FullName
        # ovftool ships with Workstation. The Ubuntu OVA carries extra VM
        # settings, which ovftool only imports with --allowExtraConfig.
        Invoke-Tool (Join-Path $ws 'OVFTool\ovftool.exe') @('--acceptAllEulas', '--allowExtraConfig', "--name=$($Cfg.VMName)", $ova, $P.VmDir) 'ovftool'
        # Recorded straight away, so Show-CmlLab.ps1 and Remove-CmlLab.ps1 can
        # find the VM even if a later step fails.
        Set-Content -Encoding utf8 $P.BuiltVm $Vmx

        # The .vmx will hold the first-boot settings, setup passwords included.
        # Outside the user profile (C:\CMLLabKit, say) every account on the PC
        # could read it, so give the VM's own folder the same access a profile
        # folder has: this account, Windows itself and administrators.
        $me = "$env:USERDOMAIN\$env:USERNAME"
        $r = Invoke-Quiet icacls.exe @($vmFolder, '/inheritance:r', '/grant:r', "${me}:(OI)(CI)F", '*S-1-5-18:(OI)(CI)F', '*S-1-5-32-544:(OI)(CI)F')
        if ($r.ExitCode) { throw "Couldn't restrict the VM's folder to your account (icacls exit $($r.ExitCode)): $($r.Output)" }

        Write-Info "Growing the disk to $($Cfg.DiskGB) GB (it only uses space as it fills)..."
        $vmdk = @(Get-ChildItem $vmFolder -Filter *.vmdk -File)
        if ($vmdk.Count -ne 1) { throw "Expected one disk file in the VM's folder, found $($vmdk.Count)." }
        Invoke-Tool (Join-Path $ws 'vmware-vdiskmanager.exe') @('-x', "$($Cfg.DiskGB)GB", $vmdk[0].FullName) 'vmware-vdiskmanager'

        New-CredentialsFolder $P.Creds
        if (-not $Cfg.SshPublicKey -and -not (Test-Path $P.SshKey)) {
            if (-not (Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue)) {
                throw 'ssh-keygen was not found. Turn on the Windows "OpenSSH Client" optional feature, or set SshPublicKey in LabConfig.ps1, then run this again.'
            }
            Write-Info 'Creating an SSH key for logging in to the VM...'
            # '""' is how Windows PowerShell 5.1 passes an empty passphrase to a
            # native program; a plain '' would be dropped as a missing argument.
            & ssh-keygen.exe -q -t ed25519 -N '""' -C 'cmllabkit' -f $P.SshKey | Out-Null
            if ($LASTEXITCODE) { throw "ssh-keygen failed (exit $LASTEXITCODE)." }
        }

        # The generator writes the cloud-init data (users, passwords, CML install
        # steps) and points the VM at it, so everything happens at first boot.
        # The licence token goes through an environment variable for this one
        # run only, so it's never written to the build folder or the log.
        # The install needs the internet, which hostonly doesn't have. So the
        # VM is built on nat, and Show-CmlLab.ps1 switches it to hostonly once
        # CML is installed (see Get-PendingNetworkPath in Kit\Common.ps1).
        $pending = Get-PendingNetworkPath $P
        if ($Cfg.Network -eq 'hostonly') {
            $s.Network = 'nat'
            $s | ConvertTo-Json | Set-Content -Encoding utf8 (Join-Path $P.Build 'settings.json')
            Set-Content -Encoding ascii -LiteralPath $pending 'hostonly'
            Write-Info 'The install needs the internet, so the VM starts on nat. Show-CmlLab.ps1 switches it to hostonly once CML is installed.'
        } elseif (Test-Path -LiteralPath $pending) { Remove-Item -LiteralPath $pending -Force }

        Write-Info 'Writing the first-boot settings...'
        $env:CMLLAB_LICENSE_TOKEN = $Cfg.LicenseToken
        try { $r = Invoke-Quiet python @('-I', $generator) }
        finally { Remove-Item Env:\CMLLAB_LICENSE_TOKEN -ErrorAction SilentlyContinue }
        $r.Output -split "`r?`n" | Where-Object { $_.Trim() } | ForEach-Object { Write-Info $_ }
        if ($r.ExitCode) { throw "make_vm_config.py failed (exit $($r.ExitCode))." }
    }

    # A new VM is started here, in the background, because its first start
    # must not come from Workstation's window (see Start-KitVm in
    # Kit\Common.ps1). Starting while Hyper-V runs would fail (CML needs nested
    # virtualisation), so then Show-CmlLab.ps1 starts it later instead.
    $started = $false
    $hv = Get-HyperVState
    if ($newlyBuilt -and $hv -eq 'Off') {
        Write-Info 'Starting the VM in the background, to install CML...'
        $started = Start-KitVm $vmrun $Vmx
        if (-not $started) { Write-Info 'Run .\Show-CmlLab.ps1 to try again.' }
    }

    Write-Host ''
    if ($started) {
        Write-Host 'Done. The VM is built and installing CML, which takes about seven minutes.'
        Write-Host 'Next: run .\Show-CmlLab.ps1 in the kit folder. It waits until CML is ready and tells you its address.'
        Write-Host '  Leave the VM alone in Workstation until then.'
    } elseif ($newlyBuilt) {
        Write-Host 'Done. The VM is built but not started.'
        Write-Host 'Next:'
        if ($hv -eq 'On') { Write-Host '  1. Hyper-V is on: run "Switch to CML mode.cmd" in the kit''s Kit folder, then restart Windows.' }
        elseif ($hv -eq 'RestartNeeded') { Write-Host '  1. Restart Windows, to finish switching Hyper-V off.' }
        else { Write-Host '  1. Hyper-V is already off, so there''s nothing to do for this step.' }
        Write-Host '  2. Run .\Show-CmlLab.ps1 in the kit folder. It starts the VM, waits until CML is ready, and tells you its address.'
        Write-Host '     Don''t start the VM from Workstation the first time: the install needs the kit to start it.'
    } else {
        Write-Host 'Done.'
        Write-Host '  Run .\Show-CmlLab.ps1 in the kit folder for CML''s address. It can also start the VM.'
    }
    Write-Host '  The setup passwords are in credentials\initial-credentials.txt in the kit folder.'
    if ($Cfg.SshPublicKey) {
        Write-Host "  SSH to the server underneath: ssh -p 1122 $($Cfg.SysadminUser)@<the VM's IP address>, using your own key. Show-CmlLab.ps1 fills in the address."
    } else {
        Write-Host "  SSH to the server underneath, from the kit folder: ssh -i .\credentials\cmllabkit_ed25519 -p 1122 $($Cfg.SysadminUser)@<the VM's IP address>"
        Write-Host '  Show-CmlLab.ps1 shows this command with the address filled in.'
    }
    Write-Host '  The credentials folder is only readable by your account. Don''t share the kit folder while a VM exists.'
    if ($newlyBuilt) {
        Write-Host ''
        Write-Host "Keep the kit folder where it is: the VM installs CML from the kit's media folder."
        Write-Host 'To move the kit, run .\Remove-CmlLab.ps1 first, move it, then build again.'
    }
}
catch {
    Write-KitError $_   # one plain message, also saved to setup.log
    $failed = $true
}
finally {
    Stop-Transcript | Out-Null
    Invoke-DoneSound   # finished or failed: time to read the screen
}
if ($failed) { exit 1 }   # after finally, so the log is closed and the sound has played; 1 tells a caller it failed
