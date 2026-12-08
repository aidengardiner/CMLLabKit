# CML lab settings. Build-CmlLab.ps1 uses these when it builds the VM.
# Change a value, save, and run Build-CmlLab.ps1.
#
# Which settings apply when:
#   CPUs, MemoryGB, Network       - any time; run Build-CmlLab.ps1 again with the VM switched off
#   everything else               - only when the VM is first built; to change them, run
#                                   Remove-CmlLab.ps1 and then Build-CmlLab.ps1 again

$LabConfig = @{
    # Name of the VM in Workstation, and of its folder. Letters, numbers, - and _ only.
    VMName          = 'CML'

    # Where the VM goes. It gets its own folder inside, named after VMName.
    #   ''          - the vm folder inside this kit folder (the default)
    #   'D:\VMs'    - or any folder outside OneDrive, for example on a bigger or faster drive
    VMFolder        = ''

    # Virtual processors. CML recommends at least 4. Can't be more than this PC has.
    CPUs            = 4

    # Memory in GB. CML needs at least 8. CML-Free's 5 nodes run comfortably in 12 to 16.
    MemoryGB        = 12

    # Size of the VM's disk in GB, at least 32. It only takes up the space it actually uses.
    DiskGB          = 100

    # 'nat'      - the VM shares this PC's connection (simplest, recommended)
    # 'bridged'  - the VM joins your home network and gets its own address from your router
    # 'hostonly' - only this PC can reach the VM; no internet for the VM after setup
    Network         = 'nat'

    # The VM's network name.
    Hostname        = 'cml-controller'

    # User name for CML's web page.
    AdminUser       = 'admin'

    # User name for the server underneath (SSH on port 1122 and the Cockpit page on port 9090).
    SysadminUser    = 'sysadmin'

    # SSH key for logging in to the server underneath (port 1122). Only the PUBLIC key goes in the VM.
    #   ''                     - the kit makes a key pair for you in credentials\cmllabkit_ed25519
    #   'ssh-ed25519 AAAA...'  - paste your own public key, for example from a password manager.
    #                            In 1Password it is the "public key" field of the SSH key item
    #   'C:\path\to\key.pub'   - or give the path to a public key file
    # Never paste a private key. Only applies to a new build.
    SshPublicKey    = ''

    # Time zone for the server's clock and logs, as a Region/City name.
    #   ''                  - the same as this PC (the default)
    #   'Europe/London'     - or any other name, for example 'America/New_York' or 'UTC'
    TimeZone        = ''

    # Keyboard layout for the VM's own screen. You only need it if you type there.
    #   ''                  - the same as this PC (the default)
    #   'gb'                - or a Linux layout name, for example 'us', 'de', 'fr' or 'es'
    KeyboardLayout  = ''

    # Licence, for paid editions of CML only. CML-Free needs no licence: leave LicenseToken empty.
    # UNTESTED: the kit's developer only uses CML-Free, so this hasn't been tried with a real
    # licence. If you try it, please report how it went. See "Applying a licence" in the README.
    #   LicenseToken  - the registration token from Cisco's Smart Software Manager
    #   LicenseType   - 'CML_Personal', 'CML_Personal40', 'CML_Enterprise' or 'CML_Education'
    #   LicenseNodes  - extra node licences beyond those included; Enterprise and Education only
    # The token is registered once CML is ready after the VM's first restart.
    LicenseToken    = ''
    LicenseType     = 'CML_Personal'
    LicenseNodes    = 0

    # PATty: lets you reach lab devices' consoles through ports on the CML server. $true or $false.
    EnablePatty     = $true

    # Start the VM once it's built. Off by default. When on, it only starts if
    # Hyper-V is off (CML mode); otherwise it says so and leaves it.
    StartAfterBuild = $false
}
