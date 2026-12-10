"""Turn cloud-cml's first-boot scripts into cloud-init settings for a local
VMware Workstation VM, and write them (plus hardware settings) into its .vmx.

Run:  python -I make_vm_config.py                  (new VM: everything)
      python -I make_vm_config.py --hardware-only  (existing VM: CPUs, memory, network)
Build-CmlLab.ps1 runs it. Settings come from build\\settings.json, which
Build-CmlLab.ps1 writes from LabConfig.ps1. Re-running is safe: it reuses the saved
credentials and rewrites only the .vmx keys it manages.
"""

import argparse
import base64
import gzip
import json
import os
import secrets
import string
import subprocess
from pathlib import Path

# Everything is found relative to this script, which lives in the kit's
# Kit folder, so BASE is the kit folder.
BASE = Path(__file__).resolve().parent.parent
REPO = BASE / "build" / "cloud-cml-data"  # Cisco's cloud-cml scripts, see SOURCE.txt
SETTINGS_FILE = BASE / "build" / "settings.json"
MEDIA = BASE / "media"
# The kit's version, written into the VM's marker setting (see vmx_settings).
KIT_VERSION = (BASE / "Kit" / "VERSION").read_text(encoding="utf-8-sig").strip() or "unknown"
# Each kit keeps its own passwords and SSH key, in a folder only the current
# user can open (Build-CmlLab.ps1 creates it). Remove-CmlLab.ps1 deletes it.
CRED_DIR = BASE / "credentials"
CREDS = CRED_DIR / "initial-credentials.txt"
SSH_PUB = CRED_DIR / "cmllabkit_ed25519.pub"

DEFAULTS = {
    "VMName": "CML",
    "CPUs": 4,
    "MemoryGB": 12,
    "Network": "nat",
    "Hostname": "cml-controller",
    "AdminUser": "admin",
    "SysadminUser": "sysadmin",
    "EnablePatty": True,
    "SshPublicKey": "",  # empty: use the kit's own key at SSH_PUB
    "TimeZone": "UTC",  # Build-CmlLab.ps1 fills in this PC's when LabConfig leaves it empty
    "KeyboardLayout": "us",
    "LicenseType": "CML_Personal",
    "LicenseNodes": 0,
}
# The licence token comes from Build-CmlLab.ps1 in an environment variable,
# so it isn't written to settings.json. Empty for CML-Free.
LICENSE_TOKEN = os.environ.get("CMLLAB_LICENSE_TOKEN", "").strip()


def load_settings():
    s = dict(DEFAULTS)
    if SETTINGS_FILE.exists():
        s.update(json.loads(SETTINGS_FILE.read_text(encoding="utf-8-sig")))
    return s


SETTINGS = load_settings()
# Build-CmlLab.ps1 passes the VM folder (the kit's vm folder, or VMFolder).
VM_DIR = Path(SETTINGS.get("VmDir") or BASE / "vm")
VMX = VM_DIR / SETTINGS["VMName"] / f"{SETTINGS['VMName']}.vmx"


def find_one(folder, pattern, what):
    """Return the single file matching pattern; stop if there are none or several."""
    hits = sorted(folder.glob(pattern))
    if len(hits) != 1:
        names = ", ".join(h.name for h in hits) or "none"
        raise SystemExit(f"Expected exactly one {what} ({pattern}) in {folder}, found: {names}")
    return hits[0]


HOSTNAME = SETTINGS["Hostname"]
APP_USER = SETTINGS["AdminUser"]
SYS_USER = SETTINGS["SysadminUser"]


# ---------------------------------------------------------------- credentials
def make_password(n=24):
    # Letters and digits only: these end up inside shell and YAML files on the
    # VM, where symbols would need quoting. 24 characters is still plenty.
    alphabet = string.ascii_letters + string.digits
    return "".join(secrets.choice(alphabet) for _ in range(n))


def save_creds(creds):
    CREDS.parent.mkdir(parents=True, exist_ok=True)
    new_file = not CREDS.exists()
    CREDS.write_text(
        "# One-time setup passwords for the local CML VM. Replace them after first boot.\n"
        + "".join(f"{k}={v}\n" for k, v in creds.items())
    )
    if new_file:
        restrict_to_current_user()


def load_or_create_creds():
    if CREDS.exists():
        creds = dict(
            line.split("=", 1) for line in CREDS.read_text().splitlines() if "=" in line
        )
        # Keep the passwords, but follow user-name changes in LabConfig.ps1.
        if (creds.get("app_user"), creds.get("sys_user")) != (APP_USER, SYS_USER):
            creds["app_user"], creds["sys_user"] = APP_USER, SYS_USER
            save_creds(creds)
        return creds
    creds = {
        "app_user": APP_USER,
        "app_pass": make_password(),
        "sys_user": SYS_USER,
        "sys_pass": make_password(),
        "cluster_secret": make_password(),
    }
    save_creds(creds)
    return creds


def restrict_to_current_user():
    # Only the current user may read the passwords file.
    subprocess.run(
        [
            "icacls",
            str(CREDS),
            "/inheritance:r",
            "/grant:r",
            f"{os.environ['USERDOMAIN']}\\{os.environ['USERNAME']}:F",
        ],
        check=True,
        capture_output=True,
    )


# ---------------------------------------------------------------- scripts
# The snippets below are spliced into Cisco's cloud-cml scripts by the build_*
# functions further down, which say where each one goes and why.

# Replaces cml.sh's wait for the controller; see build_cml_sh.
WAIT_FOR_CONTROLLER_VMWARE = r'''    if [ -n "$CFG_LICENSE_TOKEN" ]; then
        systemctl enable cmllabkit-license.service
        echo "The CML licence is registered after the restart, once CML is ready."
    else
        echo "CML-Free has no licence to apply, so there's no need to wait for the controller."
    fi
    echo "The VM restarts now; CML is ready about a minute after that."
    return 0
'''

# Registers a paid licence once, after the restart (UNTESTED: the kit's
# developer only has CML-Free). Runs in the background so it never holds up
# the start. On success, or after three tries, it removes the token from the
# VM's settings and switches itself off.
LICENSE_JOB_SH = r'''#!/bin/bash
# CML Lab Kit: registers the CML licence once, after the VM's first restart.
source /provision/vars.sh
say() { echo "CML licence: $*"; }
finish() {
    sed -i 's/^CFG_LICENSE_TOKEN=.*/CFG_LICENSE_TOKEN=""/' /provision/vars.sh
    systemctl disable cmllabkit-license.service
}
if [ -z "$CFG_LICENSE_TOKEN" ]; then
    systemctl disable cmllabkit-license.service
    exit 0
fi
tries_file=/var/lib/cmllabkit-license-tries
n=$(( $(cat "$tries_file" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$tries_file"
if [ "$n" -gt 3 ]; then
    say "not registered after 3 tries, so giving up. Register it in CML under Tools > Licensing."
    finish
    exit 1
fi
API="http://ip6-localhost:8001/api/v0"
say "waiting for CML to be ready (try $n of 3)..."
waited=0
until [ "true" = "$(curl -s $API/system_information | jq -r .ready)" ]; do
    waited=$((waited + 1))
    if [ "$waited" -gt 120 ]; then
        say "CML wasn't ready after 10 minutes, so the licence was NOT registered. It tries again at the next start."
        exit 1
    fi
    sleep 5
done
export CFG_APP_USER CFG_APP_PASS CFG_LICENSE_NODES CFG_LICENSE_FLAVOR CFG_LICENSE_TOKEN
if HOME=/var/local/virl2 python3 /provision/license.py; then
    say "registered."
    finish
else
    say "registration FAILED (see above). It tries again at the next start."
    exit 1
fi
'''

LICENSE_JOB_UNIT = """[Unit]
Description=CML Lab Kit: register the CML licence once
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
ExecStart=/provision/cmllabkit-license.sh
StandardOutput=journal+console
StandardError=journal+console

[Install]
WantedBy=multi-user.target
"""

SETUP_PRE_VMWARE = r'''
function setup_pre_vmware() {
    # Local VMware Workstation: the CML package and refplat ISO come from a
    # read-only shared folder called "cmlmedia".
    mkdir -p /mnt/hgfs /mnt/cmlsrc/refplat
    for i in $(seq 1 30); do
        if vmhgfs-fuse .host:/cmlmedia /mnt/hgfs -o allow_other,ro; then
            break
        fi
        echo "waiting for shared folder (attempt $i)..."
        sleep 5
    done
    if [ ! -f "/mnt/hgfs/${CFG_APP_SOFTWARE}" ]; then
        echo "CML package ${CFG_APP_SOFTWARE} not found in shared folder" >&2
        exit 1
    fi
    ln -sf "/mnt/hgfs/${CFG_APP_SOFTWARE}" "/mnt/cmlsrc/${CFG_APP_SOFTWARE}"
    iso=$(ls /mnt/hgfs/refplat-*.iso | head -1)
    if [ -z "$iso" ] || ! mount -o ro,loop "$iso" /mnt/cmlsrc/refplat; then
        echo "could not mount the refplat ISO" >&2
        exit 1
    fi
    echo "media ready: ${CFG_APP_SOFTWARE} and $iso"
}
'''

# copyfile.sh is how cml.sh fetches the CML package and node images; it only
# knows AWS and Azure storage. This adds a "vmware" case that copies from the
# media mounted by setup_pre_vmware instead.
COPYFILE_VMWARE = r'''        vmware)
            S="/mnt/cmlsrc/$SRC"
            if [ -n "$RECURSIVE" ]; then
                D="$DST"
                if [ -n "$ITEM" ]; then
                    D="$DST/$ITEM"
                fi
                mkdir -p "$D"
                cp -r "${S%/}/." "$D/"
            else
                cp "$S" "$DST"
            fi
            ;;
'''


def build_cml_sh():
    # Each change is made by finding an exact piece of Cisco's script. The
    # asserts stop the build if a new cloud-cml version has changed that piece,
    # rather than producing a VM that fails halfway through its install.
    src = (REPO / "cml.sh").read_text()
    marker = "function wait_for_network_manager() {"
    assert marker in src, "cml.sh layout changed"
    src = src.replace(marker, SETUP_PRE_VMWARE.lstrip() + "\n" + marker, 1)
    case = "    azure)\n        setup_pre_azure\n        ;;\n"
    assert case in src, "cml.sh target case changed"
    src = src.replace(case, case + "    vmware)\n        setup_pre_vmware\n        ;;\n", 1)
    # CML is installed during this first boot, and its controller doesn't
    # report "ready" until the VM has restarted once (the appliance doesn't
    # hit this: CML is already installed in its disk image). cloud-cml waits
    # for "ready" only to apply a licence token, then restarts, so on
    # Workstation it would wait forever. Skip the wait: CML-Free has no token,
    # and a paid licence is registered after the restart by LICENSE_JOB_SH.
    wait = (
        '    until [ "true" = "$(curl -s $API/system_information | jq -r .ready)" ]; do\n'
        '        echo "Waiting for controller to be ready..."\n'
        "        sleep 5\n"
        "    done\n"
    )
    assert wait in src, "cml.sh controller wait changed"
    src = src.replace(wait, WAIT_FOR_CONTROLLER_VMWARE, 1)
    return src


def build_copyfile_sh():
    src = (REPO / "copyfile.sh").read_text()
    marker = "        *) ;;"
    assert marker in src, "copyfile.sh layout changed"
    return src.replace(marker, COPYFILE_VMWARE + marker, 1)


def build_vars_sh(c):
    # /provision/vars.sh holds the settings cloud-cml's scripts read. The AWS and
    # Azure ones aren't used here but must exist, as the scripts refer to them.
    values = {
        "CFG_APP_SOFTWARE": find_one(MEDIA, "cml2_*.pkg", "CML package").name,
        "CFG_APP_PASS": c["app_pass"],
        "CFG_APP_USER": c["app_user"],
        "CFG_AWS_BUCKET": "",
        "CFG_AWS_REGION": "",
        "CFG_AZURE_CONTAINER_NAME": "",
        "CFG_AZURE_STORAGE_ACCOUNT": "",
        "CFG_COMMON_HOSTNAME": HOSTNAME,
        "CFG_COMMON_ENABLE_PATTY": "true" if SETTINGS["EnablePatty"] else "false",
        "CFG_LICENSE_FLAVOR": SETTINGS["LicenseType"],
        "CFG_LICENSE_NODES": str(int(SETTINGS["LicenseNodes"])),
        "CFG_LICENSE_TOKEN": LICENSE_TOKEN,  # empty for CML-Free: licensing is skipped
        "CFG_SAS_TOKEN": "undefined",
        "CFG_SYS_PASS": c["sys_pass"],
        "CFG_SYS_USER": c["sys_user"],
        "CFG_TARGET": "vmware",
    }
    return "".join(f'{k}="{v}"\n' for k, v in values.items())


def build_base_config(c):
    # CML's first-time setup reads /etc/virl2-base-config.yml instead of asking
    # questions. Fill in cloud-cml's template the way its Terraform would for
    # a single, non-clustered machine.
    tpl = (REPO / "virl2-base-config.yml").read_text()
    repl = {
        "${cfg.secrets.app.secret}": c["app_pass"],
        "${cfg.secrets.app.username}": c["app_user"],
        "${cfg.secrets.sys.secret}": c["sys_pass"],
        "${cfg.secrets.sys.username}": c["sys_user"],
        "${cfg.secrets.cluster.secret}": c["cluster_secret"],
        "${cfg.common.controller_hostname}": HOSTNAME,
        "${hostname}": HOSTNAME,
        "${cfg.cluster.enable_cluster}": "false",
        # A single VM is both the controller and the machine that runs the nodes.
        # cloud-cml sets is_compute true whenever clustering is off; with false,
        # CML refuses every node start ("cml-controller is not a simulator").
        "${is_compute}": "true",
        "${is_controller}": "true",
    }
    for k, v in repl.items():
        tpl = tpl.replace(k, v)
    assert "${" not in tpl, "unfilled placeholder in base config"
    return tpl


def block(text, indent=6):
    pad = " " * indent
    return "\n".join(pad + line if line else "" for line in text.splitlines())


def write_file_entry(path, perms, content):
    return (
        f"  - path: {path}\n"
        f"    owner: root:root\n"
        f'    permissions: "{perms}"\n'
        f"    content: |\n{block(content)}\n"
    )


def build_user_data(c):
    # Only a public key goes in the VM; the LabConfig checks have already made
    # sure SshPublicKey isn't a private key.
    key = (SETTINGS.get("SshPublicKey") or "").strip() or SSH_PUB.read_text().strip()
    files = [
        # Lists of node images to copy. Left empty, cml.sh copies every image
        # on the refplat ISO instead.
        ("/provision/refplat", "0644", json.dumps({"definitions": [], "images": []})),
        ("/provision/cml.sh", "0700", build_cml_sh()),
        ("/provision/common.sh", "0700", (REPO / "common.sh").read_text()),
        ("/provision/copyfile.sh", "0700", build_copyfile_sh()),
        ("/provision/vars.sh", "0600", build_vars_sh(c)),
        ("/provision/del.sh", "0700", (REPO / "del.sh").read_text()),
        ("/provision/interface_fix.py", "0700", (REPO / "interface_fix.py").read_text()),
        ("/provision/license.py", "0700", (REPO / "license.py").read_text()),
        # Holds the passwords, so root-only (CML's setup runs as root).
        ("/etc/virl2-base-config.yml", "0600", build_base_config(c)),
    ]
    if LICENSE_TOKEN:
        files += [
            ("/provision/cmllabkit-license.sh", "0700", LICENSE_JOB_SH),
            ("/etc/systemd/system/cmllabkit-license.service", "0644", LICENSE_JOB_UNIT),
        ]
    out = [
        "#cloud-config",
        "package_update: true",
        "package_upgrade: true",
        f"hostname: {HOSTNAME}",
        "manage_etc_hosts: true",
        f"timezone: {SETTINGS.get('TimeZone') or 'UTC'}",
        "keyboard:",
        f"  layout: {SETTINGS.get('KeyboardLayout') or 'us'}",
        "ssh_pwauth: false",
        "ssh_authorized_keys:",
        f"  - {key}",
        "packages:",
        "  - curl",
        "  - jq",
        "write_files:",
    ]
    text = "\n".join(out) + "\n" + "".join(write_file_entry(*f) for f in files)
    # Run the install, and restart only if it succeeded, so a failed install
    # stays on screen and in serial.log instead of disappearing in a restart.
    text += (
        "runcmd:\n"
        '  - /provision/cml.sh && touch /run/reboot || echo "CML provisioning failed.  Not rebooting"\n'
        "power_state:\n"
        "  mode: reboot\n"
        "  condition: test -f /run/reboot\n"
    )
    return text


def build_meta_data():
    return f"instance-id: cmllabkit-1\nlocal-hostname: {HOSTNAME}\n"


def encode(text):
    # .vmx values must be one line. cloud-init's VMware data source understands
    # gzip+base64, which also keeps the large user-data small.
    return base64.b64encode(gzip.compress(text.encode())).decode()


# ---------------------------------------------------------------- vmx
def hardware_settings():
    """The settings that can change on an existing (switched-off) VM."""
    cpus = int(SETTINGS["CPUs"])
    return {
        "numvcpus": str(cpus),
        "cpuid.coresPerSocket": str(cpus),  # one socket with all the cores
        "memsize": str(int(SETTINGS["MemoryGB"]) * 1024),
        "ethernet0.connectionType": SETTINGS["Network"],
        # Starting the VM from Workstation's window otherwise asks every time
        # whether to replace or append to the existing serial.log, and the VM
        # waits for the answer (vmrun calls hang meanwhile). This answers it
        # in advance: append, so earlier install and licence messages are kept.
        # Here rather than in vmx_settings, so running Build-CmlLab.ps1 again
        # adds it to a VM built by an earlier version too.
        "answer.msg.serial.file.open": "Append",
    }


def vmx_settings(c):
    return {
        **hardware_settings(),
        # Nested virtualisation: CML runs most nodes as VMs inside this VM.
        "vhv.enable": "TRUE",
        # CML queries host stats via vmware-toolbox-cmd; without this, its
        # low-level driver never syncs and the controller never becomes ready.
        "tools.guestlib.enableHostInfo": "TRUE",
        "floppy0.present": "FALSE",
        # ovftool writes "preset" here, which Workstation rejects at power-on.
        "powerType.powerOff": "soft",
        "powerType.powerOn": "soft",
        "powerType.suspend": "soft",
        "powerType.reset": "soft",
        # Boot and install progress goes to this file, readable without a screen.
        "serial0.present": "TRUE",
        "serial0.fileType": "file",
        "serial0.fileName": "serial.log",
        "serial0.startConnected": "TRUE",
        # Read-only shared folder with the CML package and refplat ISO.
        "isolation.tools.hgfs.disable": "FALSE",
        "sharedFolder.option": "alwaysEnabled",
        "sharedFolder.maxNum": "1",
        "sharedFolder0.present": "TRUE",
        "sharedFolder0.enabled": "TRUE",
        "sharedFolder0.readAccess": "TRUE",
        "sharedFolder0.writeAccess": "FALSE",
        "sharedFolder0.hostPath": str(MEDIA),
        "sharedFolder0.guestName": "cmlmedia",
        "sharedFolder0.expiration": "never",
        # Marks the VM as this kit's, so Remove-CmlLab.ps1 and Build-CmlLab.ps1
        # never touch a VM they didn't build (see Test-KitVm in Common.ps1).
        "guestinfo.cmllabkit": KIT_VERSION,
        # cloud-init (VMware datasource) first-boot instructions. Written in the
        # same step as the marker, and last, so their presence means the build
        # finished (see Test-VmFinished in Common.ps1).
        "guestinfo.metadata": encode(build_meta_data()),
        "guestinfo.metadata.encoding": "gzip+base64",
        "guestinfo.userdata": encode(build_user_data(c)),
        "guestinfo.userdata.encoding": "gzip+base64",
    }


def update_vmx(settings):
    # Replace only the keys we manage and leave the rest of the .vmx alone.
    # VMware treats key names case-insensitively, so compare them that way.
    lines = VMX.read_text(encoding="utf-8").splitlines()
    keys = {k.lower() for k in settings}
    kept = [l for l in lines if l.split("=", 1)[0].strip().lower() not in keys]
    kept += [f'{k} = "{v}"' for k, v in settings.items()]
    VMX.write_text("\n".join(kept) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--hardware-only", action="store_true",
                        help="only update CPUs, memory and network on an existing VM")
    args = parser.parse_args()
    if not VMX.exists():
        raise SystemExit(f"No VM at {VMX}. Run Build-CmlLab.ps1 instead.")
    if args.hardware_only:
        hw = hardware_settings()
        update_vmx(hw)
        print(f"Now {hw['numvcpus']} CPUs, {SETTINGS['MemoryGB']} GB memory, {hw['ethernet0.connectionType']} network.")
        return
    # Check the media up front so a missing or duplicate file stops the run early.
    pkg = find_one(MEDIA, "cml2_*.pkg", "CML package").name
    iso = find_one(MEDIA, "refplat-*.iso", "refplat ISO").name
    print(f"It will install {pkg} with {iso}.")
    creds = load_or_create_creds()
    settings = vmx_settings(creds)
    update_vmx(settings)
    # Keep a readable copy of the generated user-data, without passwords, for review.
    preview = build_user_data(creds)
    for v in (creds["app_pass"], creds["sys_pass"], creds["cluster_secret"], LICENSE_TOKEN):
        if not v:
            continue
        preview = preview.replace(v, "********")
    (BASE / "build" / "user-data.preview.yaml").write_text(preview)


if __name__ == "__main__":
    main()
