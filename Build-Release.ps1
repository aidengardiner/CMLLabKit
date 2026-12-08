<#
.SYNOPSIS
    Packs the kit into a release zip, the way a GitHub release would offer it.

.DESCRIPTION
    Makes README.html from README.md, then puts the user-facing files (the
    scripts, README.html, LICENSE and the Kit folder) into
    Output\CMLLabKit_v<version>.zip. The version comes from the VERSION file
    (0.x while the kit is early; bump it before each release). This script,
    Dev and Output are left out.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File Build-Release.ps1
#>
param([string]$Version = (Get-Content (Join-Path $PSScriptRoot 'Kit\VERSION') -TotalCount 1).Trim())

$ErrorActionPreference = 'Stop'

# Make the accessible HTML copy of the readme from README.md, so they always match.
& python -I (Join-Path $PSScriptRoot 'Dev\readme_to_html.py') (Join-Path $PSScriptRoot 'README.md') (Join-Path $PSScriptRoot 'README.html')
if ($LASTEXITCODE) { throw "Couldn't make README.html (exit $LASTEXITCODE)." }

$files = 'New-CmlLab.ps1', 'Build-CmlLab.ps1', 'Remove-CmlLab.ps1', 'Show-CmlLab.ps1', 'README.html', 'LICENSE',
    'Kit\Common.ps1', 'Kit\make_vm_config.py', 'Kit\LabConfig.template.ps1', 'Kit\NOTICE', 'Kit\VERSION',
    'Kit\Switch to CML mode.cmd', 'Kit\Switch to Hyper-V mode.cmd'

$out = Join-Path $PSScriptRoot 'Output'
$stage = Join-Path $out "stage-$PID"
$zip = Join-Path $out "CMLLabKit_v$Version.zip"
New-Item -ItemType Directory -Force $stage | Out-Null
try {
    foreach ($f in $files) {
        $src = Join-Path $PSScriptRoot $f
        if (-not (Test-Path $src)) { throw "Missing $f" }
        $dst = Join-Path $stage $f
        New-Item -ItemType Directory -Force (Split-Path $dst) | Out-Null
        Copy-Item $src $dst
    }
    # Ship an empty media folder, so the CML zips can go there before the first run.
    # A zip can't hold an empty folder, so it carries a short note instead.
    New-Item -ItemType Directory -Force (Join-Path $stage 'media') | Out-Null
    Set-Content -Encoding ascii (Join-Path $stage 'media\Put the CML zips here.txt') @(
        'Put the two CML-Free zips from Cisco in this folder, still zipped:'
        'the upgrade package (its name ends in pkg.zip) and the reference platform ISO zip.'
        'Or leave them in your Downloads folder: New-CmlLab.ps1 looks there too.'
    )
    $e = $null
    foreach ($ps in Get-ChildItem $stage -Filter *.ps1 -Recurse) {
        [void][Management.Automation.Language.Parser]::ParseFile($ps.FullName, [ref]$null, [ref]$e)
        if ($e) { throw "$($ps.Name) has a syntax error: $($e[0].Message)" }
    }
    Compress-Archive -Path "$stage\*" -DestinationPath $zip -CompressionLevel Optimal -Force
} finally {
    Remove-Item -LiteralPath $stage -Recurse -Force
}
Write-Host "Release: $zip ($([math]::Round((Get-Item $zip).Length / 1KB)) KB, $($files.Count + 1) files)"
