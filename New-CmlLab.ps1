<#
.SYNOPSIS
    Prepares this kit folder for a local Cisco Modeling Labs (CML-Free) VM.

.DESCRIPTION
    Like MSLab, everything is kept in the kit folder itself, so run it from
    there. It:
      1. checks VMware Workstation, Python and ssh-keygen are installed;
      2. creates the media, ubuntu and build folders and LabConfig.ps1 (the
         lab's settings), and checks the settings;
      3. downloads Cisco's cloud-cml install scripts from GitHub;
      4. downloads the Ubuntu 24.04 cloud image and checks its checksum;
      5. finds the CML-Free files you downloaded from Cisco, unpacks them and
         checks Cisco's signatures. It looks in the kit's media folder first,
         then in your Downloads folder.
    It does NOT build the VM: check LabConfig.ps1, then run Build-CmlLab.ps1.
    It is safe to run again: finished steps are skipped. Everything it
    prints is also saved to setup.log in the kit folder.

.EXAMPLE
    .\New-CmlLab.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # progress bars make downloads very slow in PowerShell 5.1
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
. (Join-Path $PSScriptRoot 'Kit\Common.ps1')
if ($KitWrongPowerShell) { exit 1 }   # see the PowerShell version check in Kit\Common.ps1
trap { Write-KitError $_; exit 1 }   # errors outside the main try block: one plain message (see Kit\Common.ps1)

# ------------------------------------------------------------------ settings
$KitRoot       = $PSScriptRoot
$CloudCmlTag   = 'v2.10.1'
$CloudCmlRaw   = "https://raw.githubusercontent.com/CiscoDevNet/cloud-cml/$CloudCmlTag"
$CloudCmlFiles = 'cml.sh', 'common.sh', 'copyfile.sh', 'del.sh', 'interface_fix.py', 'license.py', 'virl2-base-config.yml'
# SHA256 of each file at $CloudCmlTag. Git tags can be moved, so these make sure
# the scripts that run as root inside the VM are exactly the ones the kit was
# tested with. Update them together with $CloudCmlTag.
$CloudCmlHashes = @{
    'cml.sh'                = 'e242e10b202e1454e65392c51bf8b80576696e60678cb1e011ad489b68172556'
    'common.sh'             = 'da063d16de79fbf320b383c61f085ac3caf7ec4d61abaa14d2df0d7e4906af28'
    'copyfile.sh'           = '8de1e3e27165184df0d4b12d40c1447253c4c44d1db80c4bca1f08d89f4cfe72'
    'del.sh'                = '87a348d64c1b216e5cabc5dbc118b10e09d1479a64a504d60bd60d3ad81556cd'
    'interface_fix.py'      = 'e262261d6af29ee972ea4ba0f155c457233f999dcc527c64f98e8c68194ba207'
    'license.py'            = '894012896b2541e2b0323f05dbb6acf33a9f8362f10380441e7f6aab299ac104'
    'virl2-base-config.yml' = 'a581baf30c0033654d88d3ffb72aaec66da3f54231e62b5fd24055ac274bb51a'
}
$UbuntuBase    = 'https://cloud-images.ubuntu.com/releases/noble/release'
$UbuntuOva     = 'ubuntu-24.04-server-cloudimg-amd64.ova'
$CiscoPage     = 'https://software.cisco.com/download/home/286193282/type/286326381/release/CML-Free'
$Downloads     = Join-Path $env:USERPROFILE 'Downloads'

# ------------------------------------------------------------------ start
Assert-NotOneDrive $KitRoot
$P = Get-LabPaths $KitRoot

Start-Transcript -Path $P.Log -Append | Out-Null
try {
    Write-Host 'Preparing the CML lab kit.'

    # -------------------------------------------------------------- 1 checks
    Write-Step 'Step 1 of 5: checking installed software'
    $ws = Find-Workstation
    if (-not $ws) { throw 'VMware Workstation is not installed. Install it, then run this again.' }
    Write-Info 'VMware Workstation: found'

    if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
        throw 'Python was not found. Install it from python.org (tick "Add python.exe to PATH"), then run this again.'
    }
    $py = Invoke-Quiet python @('-c', 'import sys; print(sys.version.split()[0]); sys.exit(0 if sys.version_info >= (3, 8) else 1)')
    if ($py.ExitCode -ne 0) { throw 'Python 3.8 or newer is needed. Install it from python.org (tick "Add python.exe to PATH"), then run this again.' }
    Write-Info "Python $($py.Output): found"

    if (-not (Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue)) {
        throw 'ssh-keygen was not found. Turn on the Windows "OpenSSH Client" optional feature, then run this again.'
    }
    Write-Info 'OpenSSH client: found'

    # Hyper-V doesn't stop the build, only the VM starting, so this never stops
    # the script. The switch is only made if you say so, and never restarts.
    $hv = Get-HyperVState
    if ($hv -eq 'Off') {
        Write-Info 'Hyper-V: off, so the CML VM can start.'
    } elseif ($hv -eq 'RestartNeeded') {
        Write-Info 'Hyper-V: switched off, but Windows needs a restart before the CML VM can start.'
    } else {
        Write-Info 'Hyper-V: on. The lab can still be built, but the CML VM won''t start while Hyper-V is on.'
        Write-Info 'Switching to CML mode turns off Hyper-V and virtualisation-based security (VBS), which includes'
        Write-Info 'Windows'' Memory integrity protection. WSL 2, Docker and Windows Sandbox stop working until you switch back'
        Write-Info 'with "Switch to Hyper-V mode.cmd" in the Kit folder, which restores your current settings.'
        $answer = Read-Host '   Type Y to switch to CML mode now (Windows will ask for permission, and nothing restarts), or anything else to leave it'
        if ($answer -match '^\s*y(es)?\s*$') {
            if (Invoke-CmlModeSwitch $KitRoot) { $hv = Get-HyperVState }
            if ($hv -eq 'RestartNeeded') { Write-Info 'Switched. Restart Windows when you''re ready; the CML VM won''t start until you do.' }
            else { Write-Info 'Hyper-V wasn''t switched, perhaps because the permission prompt was declined. You can run "Switch to CML mode.cmd" in the Kit folder later.' }
        } else {
            Write-Info 'Left as it is. Run "Switch to CML mode.cmd" in the Kit folder before starting the VM.'
        }
    }

    # -------------------------------------------------------------- 2 folders
    Write-Step 'Step 2 of 5: folders and settings'
    foreach ($d in $P.Media, $P.Ubuntu, $P.Build, $P.CmlData) { New-Item -ItemType Directory -Force $d | Out-Null }
    Write-Info 'media, ubuntu and build folders are ready.'
    if (-not (Test-Path $P.Config)) {
        Copy-Item (Join-Path $KitRoot 'Kit\LabConfig.template.ps1') $P.Config
        Write-Info 'Created LabConfig.ps1 with the default settings.'
    }
    $Cfg = Read-LabConfig $KitRoot $P.Config
    Write-LabSettings $Cfg

    # -------------------------------------------------------------- 3 cloud-cml
    # cloud-cml has its own version numbers, separate from CML's.
    Write-Step "Step 3 of 5: Cisco's cloud-cml install scripts (cloud-cml $CloudCmlTag, not the CML version)"
    $sourceTxt = Join-Path $P.CmlData 'SOURCE.txt'
    $haveAll = -not ($CloudCmlFiles | Where-Object { -not (Test-Path (Join-Path $P.CmlData $_)) })
    if ($haveAll -and (Test-Path $sourceTxt) -and (Select-String -Path $sourceTxt -SimpleMatch "Release: $CloudCmlTag" -Quiet)) {
        Write-Info 'Already downloaded.'
    } else {
        foreach ($f in $CloudCmlFiles) {
            Invoke-WebRequest -UseBasicParsing "$CloudCmlRaw/modules/deploy/data/$f" -OutFile (Join-Path $P.CmlData $f)
        }
        Invoke-WebRequest -UseBasicParsing "$CloudCmlRaw/LICENSE" -OutFile (Join-Path $P.CmlData 'LICENSE')
        @(
            'Downloaded from https://github.com/CiscoDevNet/cloud-cml'
            'Path: modules/deploy/data'
            "Release: $CloudCmlTag"
            "Downloaded: $(Get-Date -Format yyyy-MM-dd)"
            'Licence: Apache License 2.0, copy in LICENSE alongside.'
        ) | Set-Content -Encoding ascii $sourceTxt
        Write-Info "Downloaded $($CloudCmlFiles.Count) scripts from GitHub."
    }
    # Checked on every run, so a file changed after download is caught too.
    $badFiles = @($CloudCmlFiles | Where-Object {
            (Get-FileHash (Join-Path $P.CmlData $_) -Algorithm SHA256).Hash -ne $CloudCmlHashes[$_] })
    if ($badFiles) {
        foreach ($f in $badFiles) { Remove-Item -LiteralPath (Join-Path $P.CmlData $f) -Force }
        Remove-Item -LiteralPath $sourceTxt -Force -ErrorAction SilentlyContinue
        throw "Cisco's install scripts didn't match the versions this kit was tested with ($($badFiles -join ', ')), so they were deleted and nothing was built. Run this again to download them afresh; if it happens again, the kit needs updating for a newer cloud-cml."
    }
    Write-Info 'Checked against the versions this kit was tested with.'

    # -------------------------------------------------------------- 4 ubuntu
    Write-Step 'Step 4 of 5: Ubuntu 24.04 cloud image'
    $sums = (Invoke-WebRequest -UseBasicParsing "$UbuntuBase/SHA256SUMS").Content
    if ($sums -is [byte[]]) { $sums = [Text.Encoding]::ASCII.GetString($sums) }
    $sums | Set-Content -Encoding ascii (Join-Path $P.Ubuntu 'SHA256SUMS')
    $line = ($sums -split "`n") | Where-Object { $_ -match ([regex]::Escape($UbuntuOva) + '\s*$') } | Select-Object -First 1
    if (-not $line) { throw "Ubuntu's checksum list doesn't mention $UbuntuOva. The download site may have changed." }
    $expected = ($line -split '\s+')[0].ToLower()

    $ovas = @(Get-ChildItem $P.Ubuntu -Filter *.ova -File)
    if ($ovas.Count -gt 1) { throw "There's more than one .ova in the ubuntu folder ($($ovas.Name -join ', ')). Keep one and run this again." }
    # Each image's checksum is recorded beside it once checked, so an older
    # release can still be told apart from a damaged or replaced file after
    # Ubuntu's list has moved on.
    if ($ovas.Count -eq 1) {
        $record = "$($ovas[0].FullName).verified"
        $hash = (Get-FileHash $ovas[0].FullName -Algorithm SHA256).Hash.ToLower()
        $recorded = if (Test-Path -LiteralPath $record) { (Get-Content -LiteralPath $record -Raw).Trim().ToLower() } else { '' }
        if ($hash -eq $expected) {
            Set-Content -Encoding ascii -LiteralPath $record $hash
            Write-Info 'The Ubuntu image is already here and up to date.'
        } elseif ($recorded -and $hash -eq $recorded) {
            Write-Info 'The Ubuntu image here is an older release, checked when it was downloaded. Using it anyway; delete it from the ubuntu folder to download the current one.'
        } else {
            # Not today's image, and not the one that was checked: it may be
            # damaged or replaced (or be from 0.1.2, which kept no record), so
            # it's never used. It's only deleted if you say so.
            Write-Info 'The Ubuntu image here can''t be checked: it matches neither today''s checksum nor one the kit recorded when it downloaded an image.'
            $answer = Read-Host '   Type Y to delete it and download the current one (about 560 MB), or anything else to stop'
            if ($answer -notmatch '^\s*y(es)?\s*$') {
                throw 'Stopped, and the Ubuntu image was kept. It won''t be used: delete it from the ubuntu folder, or run this again and type Y.'
            }
            Remove-Item -LiteralPath $ovas[0].FullName -Force
            Remove-Item -LiteralPath $record -Force -ErrorAction SilentlyContinue
            Write-Info 'Deleted.'
            $ovas = @()
        }
    }
    if ($ovas.Count -eq 0) {
        $part = Join-Path $P.Ubuntu "$UbuntuOva.part"
        Write-Info 'Downloading about 560 MB from cloud-images.ubuntu.com. This can take a few minutes...'
        & curl.exe -L --fail --retry 3 -sS -o $part "$UbuntuBase/$UbuntuOva"
        if ($LASTEXITCODE) { throw "The Ubuntu download failed (curl exit $LASTEXITCODE). Run this again to retry." }
        $hash = (Get-FileHash $part -Algorithm SHA256).Hash.ToLower()
        if ($hash -ne $expected) { Remove-Item $part; throw 'The Ubuntu download was damaged (checksum mismatch) and has been deleted. Run this again to retry.' }
        Move-Item $part (Join-Path $P.Ubuntu $UbuntuOva)
        Set-Content -Encoding ascii -LiteralPath (Join-Path $P.Ubuntu "$UbuntuOva.verified") $hash
        Write-Info 'Downloaded and checksum verified.'
    }

    # -------------------------------------------------------------- 5 cisco
    Write-Step 'Step 5 of 5: CML-Free files from Cisco'
    $sigRoot = Join-Path $P.Media 'signatures'
    $missing = @()
    $found = @{}
    $ciscoItems = @(
        @{ What = 'CML package'; Pattern = 'cml2_*.pkg';    Zip = 'cml2_*pkg*.zip' },
        @{ What = 'refplat ISO'; Pattern = 'refplat-*.iso'; Zip = 'refplat-*iso*.zip' })
    foreach ($item in $ciscoItems) {
        $hits = @(Get-ChildItem $P.Media -Filter $item.Pattern -File)
        if ($hits.Count -gt 1) { throw "There's more than one $($item.What) in the media folder ($($hits.Name -join ', ')). Keep one and run this again." }
        if ($hits.Count -eq 0) {
            # The lab's media folder comes first; Downloads is only searched if it has nothing.
            $zip = $null
            foreach ($place in $P.Media, $Downloads) {
                $placeName = if ($place -eq $P.Media) { 'the media folder' } else { 'your Downloads folder' }
                $zips = @(Get-ChildItem $place -Filter $item.Zip -File -ErrorAction SilentlyContinue)
                if ($zips.Count -gt 1) { throw "There's more than one $($item.What) zip in $placeName ($($zips.Name -join ', ')). Keep one and run this again." }
                if ($zips.Count -eq 1) { $zip = $zips[0]; $zipFrom = $placeName; break }
            }
            if ($zip) {
                $mb = [math]::Round($zip.Length / 1MB)
                Write-Info "Unpacking $($zip.Name) ($mb MB) from $zipFrom..."
                $dest = Join-Path $sigRoot $zip.BaseName
                Expand-Archive -LiteralPath $zip.FullName -DestinationPath $dest -Force
                $inner = @(Get-ChildItem $dest -Filter $item.Pattern -File)
                if ($inner.Count -ne 1) { throw "$($zip.Name) doesn't contain exactly one $($item.Pattern)." }
                Move-Item $inner[0].FullName $P.Media -Force
                $hits = @(Get-ChildItem $P.Media -Filter $item.Pattern -File)
            }
        }
        if ($hits.Count -eq 1) { $found[$item.What] = $hits[0]; Write-Info "$($item.What): $($hits[0].Name)" }
        else { $missing += $item.What }
    }
    if ($missing) {
        Write-Host ''
        Write-Host "Missing: $($missing -join ' and ')."
        Write-Host 'Download them from Cisco (needs a free Cisco account):'
        Write-Host "   $CiscoPage"
        Write-Host '   - the CML-Free package zip (cml2_f_..._amd64-...-pkg.zip)'
        Write-Host '   - the CML-Free reference platform ISO zip (refplat-...-free-iso.zip)'
        Write-Host 'Leave the zips in your Downloads folder, or copy them into the media folder in the kit, then run this again.'
        return
    }

    # Cisco's signature check needs openssl, which comes with Git for Windows.
    $openssl = Get-Command openssl.exe -ErrorAction SilentlyContinue
    if (-not $openssl -and (Test-Path 'C:\Program Files\Git\usr\bin\openssl.exe')) {
        $env:PATH = "C:\Program Files\Git\usr\bin;$env:PATH"; $openssl = $true
    }
    $verified = @{}
    foreach ($file in $found.Values) {
        $sig =Get-ChildItem $sigRoot -Recurse -Filter "$($file.Name).signature" -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $sig) { Write-Info "No Cisco signature file for $($file.Name), so it can't be checked. Carrying on."; continue }
        $stamp = "$($file.Length) $($file.LastWriteTimeUtc.ToString('o'))"
        $okFile = "$($sig.FullName).verified"
        if ((Test-Path $okFile) -and ((Get-Content $okFile -Raw).Trim() -eq $stamp)) { Write-Info "$($file.Name): signature already verified."; $verified[$file.Name] = $true; continue }
        if (-not $openssl) { Write-Info "Skipping the signature check for $($file.Name): openssl not found (install Git for Windows to enable it)."; continue }
        Write-Info "Checking Cisco's signature on $($file.Name)..."
        Push-Location $sig.DirectoryName
        try {
            $r = Invoke-Quiet python @('-I', 'cisco_x509_verify_release.py3', '-e', 'CML-IMG-REL-CCO_RELEASE.pem',
                '-i', $file.FullName, '-s', $sig.FullName, '-v', 'dgst', '-sha512', '--failExpiredCerts')
        } finally { Pop-Location }
        if ($r.Output -notmatch 'Successfully verified the signature') {
            Write-Host $r.Output
            throw "Cisco's signature check FAILED for $($file.Name). Delete it (and its zip), download it again from Cisco, then run this again."
        }
        Set-Content -Encoding ascii $okFile $stamp
        Write-Info 'Signature verified.'
        $verified[$file.Name] = $true
    }

    # The zips aren't needed once their contents are unpacked and Cisco's signature
    # has passed. Offer to delete them so there's only one copy. A zip only counts
    # if the kit unpacked it (its folder is under signatures) and that file verified.
    $spareZips = @()
    foreach ($item in $ciscoItems) {
        if (-not $verified[$found[$item.What].Name]) { continue }
        foreach ($place in $P.Media, $Downloads) {
            $spareZips += @(Get-ChildItem $place -Filter $item.Zip -File -ErrorAction SilentlyContinue |
                Where-Object { Test-Path (Join-Path $sigRoot $_.BaseName) })
        }
    }
    if ($spareZips) {
        $gb = [math]::Round(($spareZips | Measure-Object Length -Sum).Sum / 1GB, 1)
        $inDownloads = [bool]($spareZips | Where-Object { $_.DirectoryName -eq $Downloads })
        $inMedia = [bool]($spareZips | Where-Object { $_.DirectoryName -ne $Downloads })
        $where = if ($inDownloads -and $inMedia) { 'your Downloads folder and the media folder' }
                 elseif ($inDownloads) { 'your Downloads folder' } else { 'the media folder' }
        Write-Host ''
        Write-Host "The Cisco zips in $where aren't needed any more ($gb GB). Their contents are unpacked and checked."
        Invoke-DoneSound   # this question comes after the long unpacking
        $answer = Read-Host 'Type Y to delete them, or anything else to keep them'
        if ($answer -match '^\s*y(es)?\s*$') {
            $spareZips | Remove-Item -Force
            Write-Info 'Zips deleted.'
        } else {
            Write-Info 'Zips kept.'
        }
    }

    Write-Host ''
    Write-Host 'Ready to build. Nothing has been built yet.'
    Write-Host 'Next:'
    Write-Host '  1. Check the settings in LabConfig.ps1 in the kit folder and change anything you want. Save it.'
    Write-Host '  2. Build the VM by running .\Build-CmlLab.ps1 in the kit folder.'
    if ($hv -eq 'RestartNeeded') { Write-Host '  Restart Windows before starting the VM, to finish switching Hyper-V off.' }
    elseif ($hv -eq 'On') { Write-Host '  Hyper-V is still on: run "Switch to CML mode.cmd" in the Kit folder and restart before starting the VM.' }
}
catch {
    Write-KitError $_   # one plain message, also saved to setup.log
    $failed = $true
}
finally {
    Stop-Transcript | Out-Null
    Invoke-DoneSound   # finished, stopped early or failed: time to read the screen
}
if ($failed) { exit 1 }   # after finally, so the log is closed and the sound has played; 1 tells a caller it failed
