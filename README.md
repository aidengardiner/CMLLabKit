# CML Lab Kit for VMware Workstation

This kit builds a working copy of **Cisco Modeling Labs Free (CML-Free)** as a virtual machine in **VMware Workstation** on Windows. You never have to look at the VM's own screen: you run three scripts, wait, and then use CML from your web browser like any other website.

CML's own installer is a text-mode wizard on the VM's console, which is slow to work through and can't be read with a screen reader. Cisco's [cloud-cml](https://github.com/CiscoDevNet/cloud-cml) project already knows how to install CML with no wizard at all, for AWS and Azure, so this kit borrows those scripts and points them at a VM on your own PC instead.

- [Notes](#notes)
- [What you need](#what-you-need)
- [Setup overview](#setup-overview)
- [Step 1 - Download the software](#step-1---download-the-software)
- [Step 2 - Install the kit](#step-2---install-the-kit)
- [Step 3 - Prepare the lab](#step-3---prepare-the-lab)
- [Step 4 - Check the settings](#step-4---check-the-settings)
- [Step 5 - Build the VM](#step-5---build-the-vm)
- [Step 6 - Turn off Hyper-V](#step-6---turn-off-hyper-v)
- [Step 7 - Start the VM and log in](#step-7---start-the-vm-and-log-in)
- [Adding more node images](#adding-more-node-images)
- [Applying a licence](#applying-a-licence)
- [Changing the settings later](#changing-the-settings-later)
- [Using your own SSH key](#using-your-own-ssh-key)
- [Removing a lab](#removing-a-lab)
- [Upgrading CML](#upgrading-cml)
- [Troubleshooting](#troubleshooting)
- [What's in the kit folder](#whats-in-the-kit-folder)
- [Security](#security)
- [Contributing](#contributing)
- [Licence](#licence)
- [Credits](#credits)

## Notes

**Not a Cisco product:** This kit is an independent project, not affiliated with or endorsed by Cisco. You download CML-Free from Cisco yourself, with your own free Cisco account, and its licence terms are between you and Cisco. Cisco and Cisco Modeling Labs (CML) are trademarks of Cisco Systems, Inc.

**Hyper-V:** CML runs its routers and switches as virtual machines inside its own VM. VMware can only do that while Windows' own hypervisor (Hyper-V) is switched off, so you'll be restarting your PC to switch between CML and anything that needs Hyper-V, like WSL 2, Docker or Windows Sandbox. The kit includes two small scripts that make that switch for you.

**Listen for the sound:** Screen readers often don't read text that appears after a long wait. So each script plays the Windows notification sound when it finishes, whether it worked or not, and when it needs an answer after a long wait. When you hear it, read the last few lines on screen with your screen reader's review cursor, for example the JAWS cursor or NVDA's review cursor.

**Nothing happens until you ask:** Preparing a lab and building the VM are separate scripts, so you always get a chance to check the settings before anything is built.

**Tested on:** Windows 11 with VMware Workstation Pro 17.5.2, 26H1 Update 1 and 26H2 (26.5.0), and CML-Free 2.11.0. Older versions of Workstation 17 may work, but haven't been tried.

## What you need

**Your PC:**

- Windows 10 or 11, 64-bit. The kit has only been tested on Windows 11.
- A processor with at least 4 cores, with virtualisation turned on in the PC's BIOS or UEFI settings. Most PCs have it on already. If it's off, Workstation says so when the VM starts. Cisco only fully supports CML on Intel processors. AMD processors usually work, but some node types may not.
- 16 GB of memory or more. The VM uses 12 GB by default, and the kit always leaves at least 4 GB for Windows. With 12 GB, you can set the VM as low as 8 GB in step 4. Less than 12 GB isn't enough.
- About 7 GB of disk space for the downloads while the kit prepares, dropping to about 4 GB if you let it delete Cisco's zips afterwards (see step 3). Plus room for the VM. The VM's disk only takes the space it actually uses, but it can grow up to 100 GB by default.
- An administrator account, for switching Hyper-V off. Nothing else needs administrator rights.
- An internet connection.

**Accounts**, both free:

- A Cisco account, to download CML-Free.
- A Broadcom account, to download VMware Workstation Pro.

**Software**, all free. Step 1 says where to get each one:

- VMware Workstation Pro 17 or newer.
- Python 3.8 or newer.
- Git for Windows, optional, for checking Cisco's signatures.
- The Windows OpenSSH Client, which comes with Windows and is usually on already.
- Windows PowerShell, which comes with Windows. The scripts don't run in the separate PowerShell 7: if you start one there, it says so and stops.

Cisco's own requirements for CML are on its [system requirements page](https://developer.cisco.com/docs/modeling-labs/system-requirements/). It's worth a look if your PC is on the small side.

## Setup overview

In short, there are seven steps:

1. Download CML-Free from Cisco, and the kit.
2. Install the kit, which just means unzipping it.
3. Prepare the lab. A script downloads everything else and checks it.
4. Check the lab's settings.
5. Build the VM with the second script.
6. Turn off Hyper-V, if the first script didn't, and restart.
7. Run the third script, which starts the VM if needed and waits the seven or so minutes CML takes to install. Then log in to CML.

The rest of this page goes through each step in detail.

## Step 1 - Download the software

You need a free Cisco account for the CML files. Everything else is free to download without an account.

1\. From Cisco's CML-Free download page, download these two files:

- The CML-Free **upgrade package** (the file name ends in **pkg.zip**), for example **cml2_f_2.11.0-4_amd64-4-pkg.zip** (about 150 MB).
- The CML-Free reference platform ISO, for example **refplat-20261113-free-iso.zip** (about 3 GB).

Cisco's download page: <https://software.cisco.com/download/home/286193282/type/286326381/release/CML-Free>

>**Note:** You don't need the OVA, which Cisco's page also offers. The kit builds its own VM, then installs CML into it from the upgrade package.

>**Note:** Don't unzip them. The kit unzips them itself and, if Git for Windows is installed (see below), checks Cisco's digital signatures on them. You'll tell it where they are in step 3.

2\. If you don't have them already, install:

- **VMware Workstation Pro.** It's been free since late 2024. You'll need a Broadcom account to download it.
- **Python 3.8 or newer** from <https://www.python.org/downloads/>. Tick **Add python.exe to PATH** on the first screen of the installer.
- **Git for Windows** from <https://git-scm.com/download/win> (optional). The kit uses a tool that comes with it to check Cisco's signatures. Without it, the check is skipped and the kit tells you so.
- **The OpenSSH Client**, if it isn't on already. It comes with Windows, but has to be turned on in Windows' **Optional features** settings. The kit checks in step 3, and tells you if it's missing.

3\. Download the kit itself from its releases page on GitHub, <https://github.com/aidengardiner/CMLLabKit/releases/latest>. Under **Assets**, download the zip named after the version, for example **CMLLabKit_v0.2.1.zip**, not the **Source code** zips.

## Step 2 - Install the kit

1\. Unblock the kit's zip before you unzip it. Windows marks downloaded files as coming from the internet, and if you skip this, you'll get a security warning every time you run one of the kit's scripts. In PowerShell:

```powershell
Unblock-File "$env:USERPROFILE\Downloads\CMLLabKit_v*.zip"
```

Or right-click the zip, choose **Properties**, tick **Unblock**, and press **OK**.

2\. Unzip it to a folder with plenty of free space, outside OneDrive, for example **C:\CMLLabKit**. The examples in this README use that folder. If you unzip it somewhere else, such as the **CMLLabKit_v0.2.1** folder Windows' **Extract All** suggests, use that folder instead wherever you see C:\CMLLabKit.

The folder should now contain four PowerShell scripts (**New-CmlLab.ps1**, **Build-CmlLab.ps1**, **Show-CmlLab.ps1** and **Remove-CmlLab.ps1**), this README (**README.html**), the **LICENSE** file, and two sub-folders:

- **media**, which is empty apart from a short note. You can put the two CML zips here now if you like (see step 3).
- **Kit**, which holds the code the scripts share, the settings template, the Hyper-V switch scripts and the version number. You only need to open it to switch Hyper-V off or on.

>**Note:** Like MSLab, the kit keeps everything in its own folder: your settings, 4 to 7 GB of downloads, and by default the VM too. That's why it needs space, and why it mustn't be in OneDrive, which would try to upload all of it. The scripts check, and stop if the kit is inside OneDrive. If you want a second CML lab, unzip a second copy of the kit.

## Step 3 - Prepare the lab

1\. Open Windows PowerShell and go to the kit folder. It doesn't need to be an administrator window.

```powershell
cd C:\CMLLabKit
```

2\. Run the preparation script:

```powershell
.\New-CmlLab.ps1
```

>**Note:** If PowerShell says running scripts is disabled on this system, run `Set-ExecutionPolicy -Scope Process Bypass` first. It only affects that one PowerShell window.

The script works through five numbered steps and says what it's doing as it goes:

1. Checks VMware Workstation, Python and the OpenSSH Client are installed, and whether Hyper-V is on (see below).
2. Creates the **ubuntu** and **build** folders (and **media**, if it's missing), and a settings file called **LabConfig.ps1**.
3. Downloads the install scripts from Cisco's cloud-cml project on GitHub.
4. Downloads the Ubuntu 24.04 server image (about 560 MB) and checks it isn't damaged.
5. Looks for the two CML zips, unzips them and checks Cisco's signatures.

For the CML zips, it looks in the kit's **media** folder first (for example **C:\CMLLabKit\media**), and then in your **Downloads** folder. So you can either leave them in Downloads, or, if you'd rather keep things tidy, move them into the media folder before you run the script. If the script has already stopped because it couldn't find them, put them in either place and run it again.

Once the zips are unzipped and Cisco's signatures have passed, the zips aren't needed any more, so the script offers to delete them (about 3 GB). Type **Y** to delete them, or anything else to keep them. It only offers this when the signature check has actually run, so if it was skipped, the zips are always kept.

If Hyper-V is on, the script explains what switching it off means and asks whether to do it now. Type **Y**, approve the Windows prompt asking for permission, read what the switch window says, and press any key to close it. Nothing restarts: you restart Windows yourself whenever suits you, and the lab can be built in the meantime. Type anything else to leave Hyper-V alone; you can switch later in step 6. If Hyper-V is already off, it just says so.

The first run takes around ten minutes, depending on your internet connection, most of it downloading and unzipping. When it finishes, you should see **Ready to build. Nothing has been built yet.**

>**Note:** If something's missing, the script says exactly what and stops. Fix it and run the script again; anything already done is skipped. Everything the script prints is also saved in **setup.log** in the kit folder.

## Step 4 - Check the settings

Open **LabConfig.ps1** in the kit folder with Notepad. It starts with sensible defaults, and each setting has a comment above it explaining what it does.

| Setting | Default | What it does |
|---|---|---|
| VMName | CML | The VM's name in Workstation, and the name of its folder |
| VMFolder | (empty) | Where the VM goes. Empty means the **vm** folder in the kit. Set it to something like **D:\VMs** to put the VM on another drive; it gets its own folder inside, named after VMName |
| CPUs | 4 | Virtual processors. CML recommends at least 4 |
| MemoryGB | 12 | Memory in GB. At least 8; CML-Free's five nodes are comfortable in 12 to 16 |
| DiskGB | 100 | Disk size in GB. It only takes up the space it actually uses |
| Network | nat | **nat** shares your PC's connection, **bridged** joins your home network, **hostonly** means only your PC can reach the VM, and the VM has no internet. The install needs the internet, so a hostonly VM is installed on nat, then Show-CmlLab.ps1 switches it to hostonly once CML is ready, which takes a minute or two more |
| Hostname | cml-controller | The VM's network name |
| AdminUser | admin | Your user name on CML's web page |
| SysadminUser | sysadmin | The user name for the server underneath CML |
| SshPublicKey | (empty) | Empty means the kit makes a key for you. See [Using your own SSH key](#using-your-own-ssh-key) |
| TimeZone | (empty) | The server's time zone, as a name like **Europe/London**. Empty means the same as your PC |
| KeyboardLayout | (empty) | The keyboard layout on the VM's own screen, as a name like **gb** or **us**. Empty means the same as your PC |
| LicenseToken | (empty) | For paid editions of CML only; leave it empty for CML-Free. A registration token from Cisco's Smart Software Manager. Untested: see [Applying a licence](#applying-a-licence) |
| LicenseType | CML_Personal | Which paid edition the token is for: **CML_Personal**, **CML_Personal40**, **CML_Enterprise** or **CML_Education**. Ignored without a token |
| LicenseNodes | 0 | Extra node licences beyond those included, for CML_Enterprise and CML_Education only |
| EnablePatty | $true | PATty lets you reach lab devices' consoles through ports on the CML server |

>**Note:** Earlier versions had a StartAfterBuild setting. It isn't used any more, because the kit now always starts a new VM itself. If your LabConfig.ps1 still has it, the scripts say so and ignore it, and you can delete that line.

Change anything you want and save the file. If you're happy with the defaults, there's nothing to do.

>**Note:** Both scripts check every value before using it. If something's wrong, they list exactly what to fix, such as "CPUs 99: must be a whole number from 2 to 12".

## Step 5 - Build the VM

In the same PowerShell window, run the build script:

```powershell
.\Build-CmlLab.ps1
```

It reads your settings back to you, checks the kit has everything step 3 prepared, and builds the VM. That takes a minute or two. If Hyper-V is already off, it then starts the VM in the background, to install CML, and you should see **Done. The VM is built and installing CML**. Otherwise, you should see **Done. The VM is built but not started**, and the VM starts in step 7.

>**Note:** Once the VM is built, leave the kit folder where it is until CML is installed, because the VM installs CML from the kit's media folder. After that, the scripts still need the kit folder for the VM's passwords and settings, so to move the kit, remove the VM first (see [Removing a lab](#removing-a-lab)), move the folder, and build again.

The build script won't run until the kit has been prepared; it tells you to run New-CmlLab.ps1 first. Each kit folder builds one VM. To build a different one, remove the first.

## Step 6 - Turn off Hyper-V

If you switched Hyper-V off when New-CmlLab.ps1 asked, just restart Windows now, if you haven't already. Both scripts remind you if a restart is still needed.

Otherwise, open the kit's **Kit** folder and run **Switch to CML mode.cmd**. It changes two Windows settings: it turns off Hyper-V, and virtualisation-based security (VBS), which can keep Hyper-V running. Turning VBS off weakens some of Windows' protections; see [Security](#security). Approve the Windows prompt asking for permission, and read what it says. Then type **Y** to restart now, with Hyper-V off afterwards, or **N** to restart later yourself. Closing the window also means later.

When you want Hyper-V back, run **Switch to Hyper-V mode.cmd** the same way. It puts both settings back exactly as they were before you first switched to CML mode. Switch to CML mode saves them in **C:\ProgramData\CMLLabKit\hyperv-before.txt** for this.

>**Note:** If you never use Hyper-V for anything else, you only need to do this once.

>**Note:** The switch scripts have only been tried in a test run so far, on a PC where Hyper-V was already off. If anything doesn't work as described, please open an issue saying what happened.

## Step 7 - Start the VM and log in

If Hyper-V was already off, Build-CmlLab.ps1 started the VM for you, and you can go straight on. If not, the VM starts in the first step below.

1\. In PowerShell, in the kit folder, run:

```powershell
.\Show-CmlLab.ps1
```

If the VM isn't running, it asks whether to start it: type **Y** and press Enter.

>**Note:** Let the kit start the VM the first time, not Workstation, and leave the VM alone in Workstation until Show-CmlLab.ps1 says CML is ready. CML installs from the kit's media folder through a shared folder, and Workstation blocks shared folders when it starts a VM it didn't create itself. If that happens, the install gives up after two and a half minutes, Show-CmlLab.ps1 says so, and the VM has to be removed and built again.

2\. Wait. On its first start, the VM installs updates and then CML, and restarts itself once, which takes about seven minutes, depending on your internet connection. Then the kit restarts it once more, which takes a minute or two (see below). The script says what the install is doing as each stage starts, such as installing updates or installing CML, and how long it's been once a minute. When CML is ready, it says its web address (for example https://192.168.129.130), copies the address to the clipboard, and asks whether to open it in your browser. You can run it again whenever you need the address.

The first time CML is ready, the script also removes the VM's shared folder, as it was only needed for the install. It also removes the setup passwords from the VM's settings file, where the install needed them; that means restarting the VM once, and then it waits for CML again. The passwords stay in **credentials\initial-credentials.txt**. If CML was already running when you ran the script, for example in a lab built with an earlier version of the kit, it asks before restarting the VM, in case labs are running. If you press Enter instead of typing **Y**, the setup passwords stay in the settings file, and a hostonly VM stays on nat, until you run the script again and type **Y**. From then on, the VM is like any other in Workstation. To see it there, choose **File > Open** and pick its .vmx file, which is named after VMName: with the default settings, **CML.vmx** in the kit's **vm\CML** folder, or in a folder named after VMName in your VMFolder. You can start it from Workstation, or with Show-CmlLab.ps1, which starts it in the background, without Workstation's window.

3\. Open the address in your browser. Your browser will warn that the certificate isn't trusted. That's expected, because CML makes its own certificate, so carry on to the site. In Chrome and Edge, that means choosing **Advanced**, then **Continue to** (Edge) or **Proceed to** (Chrome) followed by the address.

4\. Log in with the user name **admin** (or what you set in AdminUser) and the password from **credentials\initial-credentials.txt** in the kit folder (the **app_pass** line). Change it once you're in.

>**Note:** The **credentials** folder holds this VM's setup passwords and SSH key, and only your Windows account can open it. Don't copy or share the kit folder while a VM exists; run Remove-CmlLab.ps1 first, which deletes the credentials folder.

## Adding more node images

The build copies the images from your reference platform ISO onto the VM's disk. To add images from another ISO later, for example a supplementary one from Cisco, you can do it with the VM running:

1\. Stop any labs that are running. The copy fails if any nodes are running.

2\. Check there's room. The VM's disk is the size you set in **DiskGB**, and the images take about as much space as the ISO.

3\. Put the ISO in the VM's CD/DVD drive. Choose **VM > Settings**, select **CD/DVD**, choose **Use ISO image file**, pick the ISO, tick **Connected**, and press **OK**.

4\. In your web browser, go to the address Show-CmlLab.ps1 gives you, with **:9090** added on the end, for example https://192.168.129.130:9090. This is the Cockpit page. Log in as **sysadmin** (or what you set in SysadminUser) with the **sys_pass** password from **credentials\initial-credentials.txt**.

5\. Choose **CML2**, and under **Maintenance** expand **Copy Refplat ISO**, then press the copy button. Keep the page open until it finishes. If the page loses its connection part-way through, run the copy again.

6\. When it's done, untick **Connected** for the CD/DVD drive in VM Settings. The new node types appear in CML's web page.

## Applying a licence

CML-Free doesn't need a licence, so most people can skip this. If you use a paid edition of CML instead, you can register it by hand once the VM is running, or have the kit do it for you. Either way, first make a registration token for your CML licence in Cisco's Smart Software Manager and copy it. The VM needs internet access to register, so it won't work with the **hostonly** network setting.

**By hand (works any time):**

1\. Log in to CML's web page as **admin** (or your AdminUser), and choose **Tools > Licensing**.

2\. Press **Register**, paste the token, and press **Register** again. After a minute or so it should show **Registered** and **Authorized**.

**Automatically, when the VM is built (untested):**

>**Note:** The kit's developer only uses CML-Free, so this has never been tried with a real licence. If you try it, please report how it went, whether it worked or not. If it doesn't work, register by hand as above.

1\. Before building, set **LicenseToken** in LabConfig.ps1 to your token, and **LicenseType** to your edition. For Enterprise or Education with extra node licences, set **LicenseNodes** too.

2\. Build and start the VM as usual. The VM can't register the licence during its first start, because CML isn't ready until after the restart. So the install sets up a one-time job that registers it a minute or two after the restart.

3\. Run **Show-CmlLab.ps1**. When a token is set, it also says whether the licence is registered.

If registration fails, the job tries again at the next two starts, then gives up. Its messages are in **serial.log**, on lines starting "CML licence:". Once it has registered, or given up, the job removes the token from the VM's own setup files.

>**Note:** The token is also kept in the VM's settings file (the .vmx), because that's how the VM receives its first-start instructions, and in LabConfig.ps1. Don't share either. Registration tokens can be revoked in Cisco's Smart Software Manager once you've finished with them.

## Changing the settings later

CPUs, memory and network can be changed whenever you like. Shut the VM down, edit LabConfig.ps1, and run **Build-CmlLab.ps1** again. It sees the VM already exists and just applies those three settings.

Everything else only takes effect when the VM is first built. To change those, remove the lab (see [Removing a lab](#removing-a-lab)), edit LabConfig.ps1, and run **Build-CmlLab.ps1** again. The downloads are kept, so there's no need to run New-CmlLab.ps1 again.

## Using your own SSH key

You can log in to the server underneath CML over SSH, as the sysadmin user (or your SysadminUser) on port 1122. By default the kit makes a key pair for this in the kit's **credentials** folder. Because it isn't in your usual **.ssh** folder, tell ssh where it is. In the kit folder:

```powershell
ssh -i .\credentials\cmllabkit_ed25519 -p 1122 sysadmin@<IP address>
```

**Show-CmlLab.ps1** prints this command with the VM's address filled in.

If you'd rather use a key you already have, for example one kept in a password manager like 1Password, paste its **public** key into **SshPublicKey** in LabConfig.ps1. In 1Password, that's the **public key** field of the SSH key item. It's one long line starting with **ssh-ed25519** or **ssh-rsa**:

```powershell
SshPublicKey    = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAA... me@my-pc'
```

You can also give the path to a .pub file instead. The scripts check the key and show its fingerprint, so you can compare it with the one your password manager shows.

>**Note:** Only ever paste the public key. If you paste a private key by mistake, the scripts refuse to use it and tell you to remove it from the file.

If your password manager has an SSH agent (1Password does), `ssh -p 1122 sysadmin@<IP address>` then just works.

## Removing a lab

In the kit folder, run:

```powershell
.\Remove-CmlLab.ps1
```

The script says what it's about to delete and asks you to type **Y**. Anything else cancels without deleting anything.

If you deleted the VM in Workstation instead (**Delete from Disk**), run the script anyway. It tidies up what Workstation leaves behind, so you can build again.

It always removes the VM (shutting it down first if needed), the **credentials** folder with its setup passwords and SSH key, and the VM's entries in your SSH known-hosts file. It only removes entries that carry the VM's own key, so another machine that later uses one of its addresses keeps its entry. It keeps the downloads and your LabConfig.ps1, so you can build again straight away with **Build-CmlLab.ps1**.

To delete the downloads as well, run `.\Remove-CmlLab.ps1 -IncludeDownloads`. That removes the **media**, **ubuntu** and **build** folders and setup.log, including any Cisco zips you copied into media. The scripts and LabConfig.ps1 are always kept, so the kit is back to how it was after you unzipped it, plus your settings, except that the media folder is gone too. New-CmlLab.ps1 makes a new one when you next run it.

It only ever deletes the VM's own folder, even if VMFolder points at a folder you share with other VMs, and only a VM this kit built. If LabConfig.ps1 names a VM the kit didn't build, the script says so and leaves it alone. It never changes the Hyper-V setting, and it never touches your own SSH keys.

## Upgrading CML

1. Remove the lab, as above.
2. Delete the old CML package and ISO from the kit's **media** folder.
3. Download the new zips from Cisco, into Downloads or the media folder.
4. Run **New-CmlLab.ps1** to unzip and check them, then **Build-CmlLab.ps1**.

If the kit finds more than one CML package or ISO, it stops and asks you to keep just one, rather than guessing which you meant.

## What happens inside the VM

The VM starts as a plain Ubuntu server. On its first start, it installs CML using Cisco's own install scripts from their cloud-cml project, with the answers the kit prepared:

1. Ubuntu installs its updates, and is set up with your hostname, time zone, keyboard layout and SSH key. Password logins over SSH are turned off.
2. The CML package and node images are read from the kit's shared folder, and the node images are copied into the VM.
3. CML is installed, with what it needs: QEMU to run the nodes, Docker, the Cockpit management page, and a web server.
4. CML's first-time setup runs with the users, passwords and hostname the kit prepared, instead of asking questions on the VM's console.
5. The VM restarts once, and CML starts.
6. Show-CmlLab.ps1 removes the shared folder. Then it restarts the VM once to remove the setup passwords from the VM's settings file, and switches it to hostonly networking at the same time if you chose that.

Each stage is recorded in **serial.log**, next to the VM's .vmx file. Lines starting with **###** mark where Cisco's install moves on to its next part. If an install fails, that file shows how far it got, and it's the most useful thing to attach to a bug report.

## Troubleshooting

**A script stopped with an error.** Read the last few lines: the message starts with **Error:** and says what went wrong in plain English, and what to do about it. If it also gives a script name and line number, that's something the kit didn't expect, so please report it with those details. The full record is in **setup.log** in the kit folder.

**The VM won't start, and Workstation says something about Hyper-V or "Virtualized Intel VT-x/EPT".** Hyper-V is still on. Run **Switch to CML mode.cmd** from the Kit folder and restart. If it's still a problem after that, Windows' virtualisation-based security may be keeping Hyper-V running; the switch script turns that off too, but some PCs have it forced on by a company policy.

**Show-CmlLab.ps1 says the install has failed.** It watches the install's log, and stops as soon as the install gives up, rather than waiting. If it says the VM couldn't reach the CML files, the VM was first started from Workstation's window instead of by the kit (see step 7). Otherwise, the log says why; a download problem on Ubuntu's side usually goes away if you build again. Either way, remove the lab and build it again.

**Build-CmlLab.ps1 says the last build didn't finish.** An earlier build stopped part-way, so the VM was never given its install instructions. Run **Remove-CmlLab.ps1**, then build again.

**Workstation asks whether to replace or append to serial.log every time the VM starts.** VMs built with version 0.1.4 or later answer this by themselves. For a VM built with an earlier version, shut it down and run **Build-CmlLab.ps1** again, which adds the answer without changing anything else. Until then, choose **Append**, which keeps the earlier messages.

**A script says Workstation isn't answering.** Workstation is probably waiting for an answer to a question in its window, such as the serial.log one above. Answer it: Show-CmlLab.ps1 carries on by itself, and for the other scripts, run them again.

**CML never seems to finish installing.** The VM writes its install progress to **serial.log** next to its .vmx file, which you can open in Notepad even while the VM's running. A normal first start takes about seven minutes. Near the end you'll see "CML-Free has no licence to apply", and the VM restarts itself. CML is ready about a minute after that restart.

**serial.log has red FAILED lines.** While CML installs, a few of its services (such as the RPC firewall guard, rpcbind, the NFS services and the Docker shim) try to start before the install has finished setting them up, and the log shows FAILED or DEPEND for them. That's expected, and the install carries on. They start properly after the restart.

**The web page won't load.** Run **Show-CmlLab.ps1** again to check the address: with **nat** networking it can change. Also check that you typed **https://**, not **http://**.

## What's in the kit folder

Once you've run the scripts, the kit folder has these alongside the scripts, the README, LICENSE and the Kit folder:

| Item | What it is |
|---|---|
| LabConfig.ps1 | Your settings, made from **Kit\LabConfig.template.ps1** the first time New-CmlLab.ps1 runs |
| media | The CML package and ISO, which the VM installs from through a read-only shared folder. Cisco's signature files are in **media\signatures** |
| ubuntu | The Ubuntu 24.04 server image and its checksum list |
| build | The scripts that prepare the VM's first start, including Cisco's (see **SOURCE.txt**) |
| vm | The VM itself, once it's built, unless you set VMFolder |
| credentials | The VM's setup passwords and, unless you set SshPublicKey, its SSH key. Only your Windows account can open it |
| setup.log | A record of every time the scripts have run |

## Security

What the kit does to keep things safe:

- **Downloads are checked.** Cisco's CML files must pass Cisco's own digital signature check (if openssl from Git for Windows is installed). The Ubuntu image must match Ubuntu's published checksum. Cisco's cloud-cml install scripts must match the exact versions the kit was tested with, or they're deleted and nothing is built.
- **Passwords stay private.** The setup passwords are made fresh for each lab. They're kept in the credentials folder. The VM's settings file in its own folder also holds them, encoded but not encrypted, until CML is installed; Show-CmlLab.ps1 then removes them from it, unless you choose to leave that for later. Only your Windows account (plus Windows itself and administrators) can open either folder, even if the kit is outside your user folder. Inside the VM, the settings files that hold them can only be read by root.
- **No password logins to the server underneath.** Its SSH login (port 1122) only accepts your SSH key.
- **Nothing runs as administrator** except the two Hyper-V switch scripts, and only after Windows asks your permission. The settings they save can only be changed by administrators, and anything in that file the kit didn't write is ignored.

What to know:

- **Change the setup passwords** once you've logged in, especially if you use **bridged** networking, which puts CML on your home network.
- **CML uses its own certificate**, so your browser warns about it. That's expected for a lab on your own PC.
- **CML mode turns off virtualisation-based security (VBS).** Windows protections that depend on it, such as Memory integrity (under Core isolation in Windows Security) and Credential Guard, stop working while the PC is in CML mode, which makes it somewhat easier to attack. Switch to Hyper-V mode puts VBS back as it was. If you don't need CML for a while, switch back.
- **A licence token**, if you add one, is kept in LabConfig.ps1 as plain text. Treat that file like a password.

## Contributing

Bug reports, fixes and ideas are welcome. See the [contributing guide](https://github.com/aidengardiner/CMLLabKit/blob/main/CONTRIBUTING.md) on GitHub for how to help.

## Licence

Copyright 2026 Aiden Gardiner. The kit is under the Apache License 2.0; see the LICENSE file, and the NOTICE file in the Kit folder. CML-Free itself is Cisco's software under Cisco's own licence terms.

## Credits

The install scripts that do the real work inside the VM come from Cisco's [cloud-cml](https://github.com/CiscoDevNet/cloud-cml) project (Apache 2.0 licence). The preparation script downloads them from GitHub; they aren't included in the kit.

The layout of this kit, and of this README, owes a lot to Johan Arwidmark's [Hydration Kit](https://github.com/DeploymentResearch/HydrationKitWS2025) and Microsoft's [MSLab](https://github.com/microsoft/MSLab). The settings file, the cleanup script and splitting preparation from building are all ideas from those two.

The one setting that took the longest to find: CML on Workstation needs **tools.guestlib.enableHostInfo = "TRUE"** in the VM's settings, or it never reports that it's ready. The kit sets it for you.
