---
title: "RaspiBlitz PiKVM image build (Draft)"
sidebar_label: "PiKVM image build (Draft)"
description: "Wire a PiKVM to a Raspberry Pi 5, install the verified controller, build Minimal or Fatpack and collect the unsigned archive."
---

# RaspiBlitz PiKVM image build (Draft)

**Draft · first hardware trial 27 November 2026, revised 12 December 2026.** The PiKVM controls the bench. The attached Pi 5 builds a fresh ARM64 **Minimal** (headless) or **Fatpack** (LCD configuration, WebUI and preinstalled apps) image. Allow for downtime on the Pi 5. The controller checks that the original system boots again before it offers the unsigned `.img.gz` for collection.

**New bench?** [Wire the hardware](#wire-the-pikvm-and-pi-5), [install the kit](#download-and-install-the-controller) and [prepare the inputs and return image](#prepare-the-pikvm-once). Keep the bench on a trusted, isolated LAN. The disposable first boot uses factory credentials.

## Routine operation

On a configured bench, choose **one** way to start. Save the run ID. Starting a second time requests a new build.

| Task | On the PiKVM as root | On Windows in the [pickup script folder](#collect-the-image-on-windows) |
| --- | --- | --- |
| Check the inputs and space | `python "$controller" check --variant minimal` | `.\Get-Release.ps1 -Check minimal` |
| Build Minimal | `python "$controller" start --variant minimal` | `.\Get-Release.ps1 -Build minimal` starts, waits and collects |
| Build Fatpack | `python "$controller" start --variant fatpack` | `.\Get-Release.ps1 -Build fatpack` starts, waits and collects |
| Find a run | `python "$controller" list` | `.\Get-Release.ps1 -List` |
| Collect after `exported` | Leave the export in place | `.\Get-Release.ps1 -RunId RUN_ID` |

Set this variable once per PiKVM shell. The [build procedure](#start-a-build) covers other profiles and starting from a powered-down Pi.

```bash
controller=/var/lib/kvmd/msd/raspiblitz-image-build/controller/tools/pikvm-minimal/build.py
```

## How this compares with a manual release

The [manual procedure](dev.md#what-is-the-process-of-creating-a-new-raspberrypi-sd-card-image-release-manually) describes the release goal. The paths differ in how they produce and verify the bytes.

| Manual step | PiKVM equivalent and evidence |
| --- | --- |
| Verify Raspberry Pi OS and prepare the card | Verify the vendor signature once below. The controller checks the RAW SHA-256 as it copies the OS to a new virtual disk. A separate read-only USB helper supplies one-run credentials. |
| Run `build_sdcard.sh` and inspect the output | Pin the full Core commit, installer blob and version. Minimal uses `--fatpack 0 --display headless`. Fatpack builds directly with `--fatpack 1 --display lcd` from a fresh OS on the same pinned revision. It does not patch a previously exported Minimal image. Compare the Core and OS hashes across the pair. |
| Run `release` and shut down | The guest runs the installed `blitz.release.sh` as admin. Only its final shutdown command is handed back to the controller protocol. Check `guest.log` for warnings. APT errors, failed package audits and a missing release marker stop publication. |
| Read the card, shrink and compress | The detached virtual disk is the RAW. The controller checks the filesystems and release contents. Pinned PiShrink runs with `-n -s`, leaving first-boot expansion to RaspiBlitz. The controller records RAW and gzip hashes and boots a disposable copy reconstructed from the archive. |
| Test, keep a template and sign | Keep all four collected files. The archive can reproduce the original RAW using `gzip -dc` and the RAW checksum. The first-boot probe stops at setup. Complete installation, upgrades, feature tests, offline signing and publication remain separate release steps. |

The package repositories and Fatpack component branches can change between runs. Compare `debian_packages` and, for Fatpack, `fatpack_components` in `build.json`. Identical inputs alone do not guarantee byte-for-byte identical builds.

## Wire the PiKVM and Pi 5

The tested controller uses a Raspberry Pi 4 Model B, Geekworm KVM-A8 and X630 HDMI capture board. The target is a Pi 5 Model B with PowerBlock Rev. 3.0. Both have 8 GiB RAM. Disconnect both supplies before wiring. [Geekworm connection diagram](https://wiki.geekworm.com/KVM-A8#Connection_Diagram)

| Connection | How to wire it |
| --- | --- |
| Video | Connect the Pi 5 micro-HDMI port marked **HDMI0** to the X630 **HDMI IN**. The controller reads bootloader prompts from this picture. |
| USB data | Connect a USB-A host port on the Pi 5 to the Pi 4 USB-C OTG port with a data-capable cable. This single cable carries the writable system disk (drive 0) and the read-only build helper (drive 1). |
| Power | Give the KVM-A8 its own 5.1 V supply rated for at least 3 A at the X630-A8 USB-C power input. Mount the PowerBlock on the first 12 pins of the Pi 5 GPIO header and plug the official Pi 5 supply into the PowerBlock USB-C input. [PowerBlock setup](https://www.petrockblock.com/powerblock-getting-started/) |
| Buttons | Connect the KVM ATX **power** output to the PowerBlock **switch** input. Connect **reset** across the Pi 5 power-button contacts. Raspberry Pi provides the two J2 pads for this normally open momentary contact. The controller uses short pulses. [Pi 5 power button](https://www.raspberrypi.com/documentation/computers/raspberry-pi.html#add-your-own-power-button) |
| Network | Connect both Ethernet ports to the same LAN switch. Reserve the Pi 5 address by MAC in DHCP. The PiKVM reaches the Pi 5 on TCP 2222 (build SSH), 22 (boot checks) and 80 (Fatpack setup). The Pi 5 needs Internet access for source and packages. The operator’s computer reaches the PiKVM over SSH. |

Use a USB **power blocker** that isolates VBUS and passes data to prevent backfeeding. Its installation on the original bench remains unconfirmed. Check USB enumeration and detach with the assembled cable.

### Check the bench before the first build

Use a dedicated Pi 5. Check its firmware with `rpi-eeprom-update` and confirm the boot order before commissioning. The [native bootstrap in the example revision](https://github.com/geco91/raspiblitz/blob/9bece9d6852f0d6b951106c6cc8534666c925ef8/home.admin/_bootstrap.sh#L553-L572) can schedule an EEPROM update on older firmware. That change persists on the Pi after the disposable disk is gone.

1. Complete [the two-drive setup](#enable-the-two-usb-drives) below. Remove the Pi 5 microSD and disconnect other USB disks before starting. The build needs no data drive. The controller hides NVMe on both disposable boots. The guest refuses extra visible disks. Test USB boot from drive 0 after power-up and reboot with both drives configured. A USB-first boot order such as `0xf614` tries USB, SD, then NVMe. [PiKVM multiple drives](https://docs.pikvm.org/msd/#multiple-drives) · [Raspberry Pi boot order](https://www.raspberrypi.com/documentation/computers/raspberry-pi.html#BOOT_ORDER)
2. Verify HDMI capture and SSH. The PowerBlock setup reported 3 A and sometimes requested a button press before USB boot. Confirm a short **reset** pulse acknowledges the prompt.
3. On the return system, verify that a short **power** pulse triggers an orderly shutdown through its PowerBlock driver. Confirm the guest shuts down and the USB gadget stays detached before changing media. The ATX LED alone cannot establish that shutdown completed.

## Download and install the controller

The download is pinned to a revision of the maintainer’s documentation fork. Install the complete archive on the PiKVM. It contains the controller, guest script, filesystem checks, packaging helpers and Windows pickup script. The individual links also let you inspect the entry points.

| File | SHA-256 of the download |
| --- | --- |
| [Complete PiKVM kit (.tar.gz)](https://raw.githubusercontent.com/geco91/raspiblitz-docs/27ad751e6747c895bca187b7631a05bdc48ed531/static/downloads/pikvm-build-draft/pikvm-build-draft.tar.gz) · [checksum file](https://raw.githubusercontent.com/geco91/raspiblitz-docs/27ad751e6747c895bca187b7631a05bdc48ed531/static/downloads/pikvm-build-draft/pikvm-build-draft.tar.gz.sha256) | `aed16df23d20aad2f00f4d5de85c491a0b061cadeeab1b22ed9902e7b66566ae` |
| [Controller entry point (build.py)](https://raw.githubusercontent.com/geco91/raspiblitz-docs/27ad751e6747c895bca187b7631a05bdc48ed531/static/downloads/pikvm-build-draft/tools/pikvm-minimal/build.py) | `8333dbe6e857f3f52b5ffe54648f33e70ca30b77c3c633f53164b2108e04cb03` |
| [Windows pickup (Get-Release.ps1)](https://raw.githubusercontent.com/geco91/raspiblitz-docs/27ad751e6747c895bca187b7631a05bdc48ed531/static/downloads/pikvm-build-draft/tools/pikvm-minimal/Get-Release.ps1) | `77b708dbea430ef4fdffa54c1706126862a629b52d3ee3584afd29c0b27ffbc4` |

Run this block as root on the **PiKVM**. Leave `update=no` for a first install. For an upgrade, finish all builds and transfers, check the journal for unresolved media, and change only that line to `update=yes`. The block takes the controller lock, verifies the archive and all eight files, and saves the previous controller alongside the new one. It leaves profiles, inputs and exports in place. [Per-file checksums](https://raw.githubusercontent.com/geco91/raspiblitz-docs/27ad751e6747c895bca187b7631a05bdc48ed531/static/downloads/pikvm-build-draft/CONTENTS.sha256)

Use a trusted PiKVM with a private build directory owned by root. The media store must be controlled by root or the local `kvmd` account. Updates require GNU `mv` with `--exchange --no-copy` and filesystem support for exchanging directories. If unavailable, the running version stays in place. Inspect any staged directory before retrying.

```bash
(
  set -eu
  umask 077
  update=no
  state=/var/lib/kvmd/msd/raspiblitz-image-build
  mountpoint -q /var/lib/kvmd/msd
  case $(stat -c '%U:%a' /var/lib/kvmd/msd) in
    root:7[05][05]|kvmd:7[05][05]) ;;
    *) echo "Check the media store owner and permissions" >&2; exit 1 ;;
  esac
  kvmd-helper-otgmsd-remount rw
  test ! -L "$state"
  if [ ! -e "$state" ]; then mkdir -m 700 "$state"; fi
  test -d "$state" && test "$(stat -c '%u:%a' "$state")" = 0:700 || {
    echo "Expected a root-owned build directory with mode 0700" >&2
    exit 1
  }
  test ! -L "$state/.lock"
  if [ -e "$state/.lock" ]; then
    test -f "$state/.lock"
    test "$(stat -c '%u:%h' "$state/.lock")" = 0:1
  fi
  exec 9>>"$state/.lock"
  flock -n 9 || { echo "Controller busy" >&2; exit 1; }
  test ! -L "$state/controller"
  if [ "$update" = yes ]; then
    test -f "$state/controller/tools/pikvm-minimal/build.py"
  elif [ -e "$state/controller" ]; then
    echo "A controller is already installed" >&2
    exit 1
  fi
  stage=$(mktemp -d "$state/.controller-install.XXXXXXXX")
  trap 'rm -rf -- "$stage"' EXIT
  cd "$stage"
  url=https://raw.githubusercontent.com/geco91/raspiblitz-docs/27ad751e6747c895bca187b7631a05bdc48ed531/static/downloads/pikvm-build-draft
  curl -fSL "$url/pikvm-build-draft.tar.gz" -o kit.tar.gz
  printf '%s  %s\n' aed16df23d20aad2f00f4d5de85c491a0b061cadeeab1b22ed9902e7b66566ae kit.tar.gz | sha256sum -c -
  mkdir controller
  tar --no-same-owner --no-same-permissions -xzf kit.tar.gz -C controller
  (cd controller && sha256sum -c CONTENTS.sha256)
  python -B controller/tools/pikvm-minimal/build.py --help >/dev/null
  if [ "$update" = yes ]; then
    backup="$state/controller.before-$(date -u +%Y%m%dT%H%M%SZ)"
    mv -T --no-clobber controller "$backup"
    test ! -d controller
    mv -T --exchange --no-copy "$backup" "$state/controller"
    echo "Previous kit saved at $backup"
  else
    mv -T --no-clobber controller "$state/controller"
    test ! -d controller
  fi
)
```

After an update, refresh [the Windows script](#collect-the-image-on-windows) too. Run `check` before starting a job. To roll back with the bench idle, take the same lock and repeat the `mv -T --exchange --no-copy` command with the printed backup path and the installed controller directory. Restore the matching Windows script.

## Prepare the PiKVM once

Use a root shell on a PiKVM with the KVMD USB gadget, ATX control and HDMI capture working. The tested controller ran on Arch Linux ARM with KVMD 4.58, Python 3.13 and systemd. It needs Python 3.11 or later with `aiohttp`, Git, OpenSSH, sshpass, curl, parted, util-linux, dosfstools, e2fsprogs, gzip and Tesseract with English data. Pigz speeds up compression. Preparing the inputs below also uses GnuPG and xz. Use the PiKVM package repositories for missing tools. The controller also uses the local KVMD and uStreamer sockets under `/run/kvmd/` and the systemd sandbox on Arch ARM64. The build store must support sparse files, Linux permissions and loop mounts. Check the mounted store and its free space with `findmnt -T /var/lib/kvmd/msd` and `df -h /var/lib/kvmd/msd`. [PiKVM OS maintenance](https://docs.pikvm.org/faq/)

### Enable the two USB drives

Record the current system image with `kvmd-otgmsd -i 0`. Shut down the Pi 5 cleanly and confirm `cat /sys/class/udc/*/state` reports `not attached` before reconfiguring the gadget. On the PiKVM run `rw`, save a copy of `/etc/kvmd/override.yaml`, and merge these keys into its existing YAML. Reboot the **PiKVM**. Verify both drives with `kvmd-otgmsd -i 0` and `kvmd-otgmsd -i 1`. Leave drive 1 empty. The controller supplies its own read-only helper there on each run. [PiKVM multiple drives](https://docs.pikvm.org/msd/#multiple-drives)

```yaml
otg:
    devices:
        drives:
            enabled: true
            count: 1
            default:
                cdrom: false
                rw: false
```

### Prepare the verified build inputs

The hardware test used the **64-bit Raspberry Pi OS Bookworm desktop** image dated 13 May 2025. The profile below names its decompressed RAW. Run the following Bash block on the PiKVM for a fresh installation. It stops on a failed check. It verifies the vendor signature against the full signing fingerprint, authenticates the archive, expands it and checks the RAW separately. PiShrink is also pinned by commit and file hash. [RaspiBlitz ARM build inputs](https://github.com/raspiblitz/raspiblitz/blob/9bece9d6852f0d6b951106c6cc8534666c925ef8/ci/arm64-rpi/build.arm64-rpi.pkr.hcl) · [Raspberry Pi OS download and signature](https://downloads.raspberrypi.org/raspios_arm64/images/raspios_arm64-2025-05-13/) · [Tested PiShrink source](https://github.com/Drewsif/PiShrink/blob/a5f9463c01607ab07402c7e75c9cfd4bb3a0e886/pishrink.sh)

```bash
(
  set -euo pipefail
  umask 077
  state=/var/lib/kvmd/msd/raspiblitz-image-build
  mountpoint -q /var/lib/kvmd/msd
  kvmd-helper-otgmsd-remount rw
  install -d -m 700 "$state" "$state/inputs"
  cd "$state/inputs"
  export GNUPGHOME="$PWD/gnupg"
  install -d -m 700 "$GNUPGHOME"
  raw=2025-05-13-raspios-bookworm-arm64.img
  [[ ! -e "$raw" && ! -L "$raw" ]]
  url=https://downloads.raspberrypi.org/raspios_arm64/images/raspios_arm64-2025-05-13
  curl -fSLO "$url/$raw.xz"
  curl -fSLO "$url/$raw.xz.sig"
  curl -fsSLo vendor.asc https://www.raspberrypi.org/raspberrypi_downloads.gpg.key
  gpg --batch --yes --dearmor -o vendor.gpg vendor.asc
  gpgv --keyring "$PWD/vendor.gpg" --status-fd 1 "$raw.xz.sig" "$raw.xz" > signature.status
  awk -v fp=54C3DD610D9D1B4AF82A37758738CD6B956F460C \
    '$2 == "VALIDSIG" && ($3 == fp || $NF == fp) {valid=1} END {exit !valid}' signature.status
  printf '%s  %s\n' 1162c2a47c2ebda34c7ebeafc4afb71910a05b368d0721ae3736928e60ba5047 "$raw.xz" | sha256sum -c -
  xz -d "$raw.xz"
  printf '%s  %s\n' 776274c0d76f1a05e1f07d31acee7765a5129f95d8f3a78e7453a52fe589325c "$raw" | sha256sum -c -
  curl -fsSLo pishrink.sh https://raw.githubusercontent.com/Drewsif/PiShrink/a5f9463c01607ab07402c7e75c9cfd4bb3a0e886/pishrink.sh
  printf '%s  %s\n' 71026f0c02ac099e588a3eb8f70760c1b680aa8ea3acde61a0141fbaeb68c777 pishrink.sh | sha256sum -c -
)
```

### Prepare the system to return to

Choose an existing, boot-tested USB system image under `/var/lib/kvmd/msd/`, outside `raspiblitz-image-build/`. It needs FAT partition 1 and ext4 partition 2, SSH on TCP 22 at the reserved Pi 5 Ethernet address, and its own persistent `/etc/ssh/ssh_host_ed25519_key.pub`. The controller reads this public key from the detached image and checks the identity of the restarted system before publishing the build.

On a new bench, one way to provision that system is to make a **separate** sparse copy of the verified Raspberry Pi OS RAW at `/var/lib/kvmd/msd/return.img`. With the Pi off, both slots empty and that filename unused, copy the RAW using `cp --sparse=always`, extend the copy with `truncate -s 16G /var/lib/kvmd/msd/return.img`, then present it with `kvmd-otgmsd -i 0 --set-cdrom=0 --set-rw=1 --set-image=/var/lib/kvmd/msd/return.img`. Boot it once, complete first-time setup through HDMI/HID, enable SSH, and confirm the Ed25519 host key and Ethernet address on the Pi. The trial used the PowerBlock service on the return system. Check `systemctl is-active powerblock.service` there and confirm its switch-off action requests an orderly OS shutdown. Test a short power pulse on this disposable system before using the running-system start mode. For a bench where that shutdown path has yet to be verified, shut down the return system from its OS, confirm USB detach, and use `start --pi-stopped`. The controller still needs a working return image in this mode. [PowerBlock driver at the tested revision](https://github.com/petrockblog/PowerBlock/commit/4832bd44c50e0d8ce4e4d16e8bfbdaebeb2b73fa)

### Configure access and the build profile

The two local credentials serve different machines. On the PiKVM, run `rw`, set `umask 077` and create `/root/.config/raspiblitz-agent/` with mode 0700. Using an editor as root, place exactly these two lines in `kvmd-curl.conf` in that directory, replacing the placeholders with the local KVMD web/API account. The account must be able to read ATX state, issue short ATX clicks and start the video stream. This draft uses fixed request headers. A KVM login that requires a freshly generated one-time code on each request needs a different authentication integration. [PiKVM API authentication](https://docs.pikvm.org/api/#authentication)

```text
header = "X-KVMD-User: YOUR_KVMD_USER"
header = "X-KVMD-Passwd: YOUR_KVMD_PASSWORD"
```

Create `/root/.config/raspiblitz-agent/factory-password` with one line containing the stock **RaspiBlitz admin** password set by the pinned installer. The boot probe uses this to authenticate on the disposable first-boot copy. Keep both files owned by root, mode 0600, then run `ro`. This read-only ATX query checks the credentials and the same local TLS trust path used by the controller. It should return `"ok": true`. The PiKVM web certificate at that path must be valid for `localhost`. [Installer at the tested revision](https://github.com/geco91/raspiblitz/blob/9bece9d6852f0d6b951106c6cc8534666c925ef8/build_sdcard.sh)

```bash
curl --config /root/.config/raspiblitz-agent/kvmd-curl.conf \
  --cacert /etc/kvmd/nginx/ssl/server.crt --noproxy localhost \
  --resolve localhost:443:127.0.0.1 --fail --silent --show-error https://localhost/api/atx
```

Create `/var/lib/kvmd/msd/raspiblitz-image-build/minimal-profile.json` as root, mode 0600. Both variants use this filename. Replace the example IPv4 address and lowercase MAC with the Pi 5's reserved LAN address and wired MAC. Set `return_image` to the exact image prepared above. The other values reproduce the inputs of the hardware trial while the named branch points to the recorded commit.

```json
{
  "address": "192.0.2.15",
  "mac": "02:00:00:00:00:15",
  "return_image": "/var/lib/kvmd/msd/return.img",
  "base": "/var/lib/kvmd/msd/raspiblitz-image-build/inputs/2025-05-13-raspios-bookworm-arm64.img",
  "base_sha256": "776274c0d76f1a05e1f07d31acee7765a5129f95d8f3a78e7453a52fe589325c",
  "pishrink": "/var/lib/kvmd/msd/raspiblitz-image-build/inputs/pishrink.sh",
  "pishrink_sha256": "71026f0c02ac099e588a3eb8f70760c1b680aa8ea3acde61a0141fbaeb68c777",
  "owner": "geco91",
  "branch": "dev",
  "commit": "9bece9d6852f0d6b951106c6cc8534666c925ef8",
  "blob": "4451947bf40920afd191aafe3191b571da1f19ed",
  "version": "1.12.1",
  "factory_password_file": "/root/.config/raspiblitz-agent/factory-password"
}
```

For a new candidate select an existing RaspiBlitz branch under `owner`. Confirm its head with `git ls-remote https://github.com/OWNER/raspiblitz.git refs/heads/BRANCH`. From a local checkout containing that commit, use `git rev-parse 'COMMIT:build_sdcard.sh'` for `blob` and read `codeVersion` using `git show 'COMMIT:home.admin/_version.info'` (substitute the actual commit in both commands). A moving branch or changed installer layout can stop the build. To rerun this development snapshot after its branch advances, point a branch of your RaspiBlitz fork at the recorded commit and update `owner` and `branch`.

Optional profile values are integers in bytes. `minimal_working_bytes` defaults to 25,769,803,776 (24 GiB), `fatpack_working_bytes` to 64,000,000,000 and `target_bytes` to 64,000,000,000. Use complete 512-byte sectors and set the target to the smallest actual card capacity you intend to support. The working image can be larger. `reserve_bytes` preserves free space on the PiKVM (default 8 GiB). `fatpack_root_free_bytes` reserves space usable by ordinary applications inside Fatpack, checked cold and after first boot (default 2 GiB).

## Start a build

As **root on the PiKVM**, begin with Minimal. The normal starting state is the configured return image running on drive 0 with SSH available and drive 1 empty. First run the preflight. It checks the local tools, USB slots, return-system address and MAC, read access to the ATX API, available storage, GitHub branch and installer blob, and both input hashes. Reading the OS image can take several minutes. This command makes no power or media changes and performs no cleanup.

```bash
controller=/var/lib/kvmd/msd/raspiblitz-image-build/controller/tools/pikvm-minimal/build.py
python "$controller" check --variant minimal
```

Continue after `Preflight passed`. Check the printed version, branch, full commit and target size against your release plan. The default profile is also used by Windows. For an alternate JSON profile, put its absolute path immediately after `check` and `start` in both commands. For Fatpack substitute `fatpack` in both. If the Pi 5 is already shut down and USB detach is confirmed, append `--pi-stopped` to both commands. The controller still restores the return image.

```bash
python "$controller" start --variant minimal
```

Save the printed run ID. The systemd service keeps running if you close the operator terminal. Start one job at a time and leave both drives alone until it finishes. In a new shell, set `controller` again before listing runs. Use Ctrl+C to leave the journal.

```bash
python "$controller" list
# Replace RUN_ID with the value printed at start.
journalctl -fu rb-release-RUN_ID
```

**Collect only after `exported`.** The guest finishes the installer and release cleanup, signals readiness and shuts down. The PiKVM waits for stable USB detach, audits the filesystems, shrinks and compresses the image, then verifies the RAW hash while expanding the archive into a disposable boot copy. That copy boots on the Pi 5 at the target capacity. A responsive SSH port alone is insufficient. The probe must observe one of these states on the diskless test bench.

| State and phase | Meaning |
| --- | --- |
| `noHDD / boot` with `>=1TB` | Drive discovery finished and is waiting for storage. |
| `waitsetup / setup` with `Please start Setup` | The setup prompt is available. |

Minimal records the result from the guest in `minimal_setup_probe`. During this probe the guest can announce a restart to expand the root filesystem. The controller waits for one such restart, verifies the pinned SSH identity, root UUID, version and a new boot ID, then checks that the mounted filesystem covers at least 90% of the partition. This catches a partition that grew while its filesystem stayed small. The build SSH session still fails on any unexpected disconnect.

Fatpack must serve the expected WebUI, return matching setup status locally and over the LAN, and pass its application-space checks. See `fatpack_web_probe`. The controller then restores drive 0 and checks the return system’s SSH identity. The unsigned files stay under `/var/lib/kvmd/msd/raspiblitz-image-build/RUN_ID/export/` until collection. Verify application health and chain sync separately on a return system running a node.

### Capacity for a run

The published Raspberry Pi images target a **64 GB microSD**. Set `target_bytes` to the usable byte count of the smallest card you support, obtainable from a Linux card reader with `lsblk -b -d -o NAME,SIZE,MODEL`. This limit applies to the uncompressed image. The build disk can be larger. [RaspiBlitz Download / Flash](../setup/software-setup/1_download.md)

| Measured on the draft bench | Minimal | Fatpack |
| --- | ---: | ---: |
| Virtual build disk | 24 GiB | 64 GB |
| Finished RAW | 6.67 GB | 39.85 GB |
| Archive to collect | 1.89 GB | 10.60 GB |
| Build and Windows pickup | about 53 min | about 4 h 6 min |

The controller checks the larger of the input RAW size and a variant allowance (10 GiB Minimal, 32 GiB Fatpack), plus the configured reserve, before starting. This is an entry check. In the Fatpack trial the media store started with **76.41 GB** free and reached a sampled low of **30.22 GB**. Budget for the measured peak and future growth. The finished Fatpack left 24.15 GB below the 64 GB target and 2.40 GB available to ordinary applications immediately after its first boot. See `storage_min_sampled_free_bytes`, `target_spare_bytes` and the Fatpack free-space measurements in your own `build.json`.

With the default reserve and the example OS, the minimum to start is **18 GiB for Minimal** and **40 GiB for Fatpack**. The measured Fatpack peak plus the 8 GiB reserve amounts to about **55 GB**. Allow more for growth. If the check reports too little space, collect outstanding exports before retrying. Do not lower the reserve to force a run.

## Collect the image on Windows

Windows needs PowerShell and the OpenSSH client (`ssh` and `sftp`). Add this entry to `$HOME\.ssh\config` for a root SSH key already authorized on the PiKVM. Replace the example hostname with your controller’s address.

```text
Host pikvm-release
    HostName pikvm.example.net
    User root
```

Read the host fingerprint on the PiKVM console with `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`. On first connection from Windows, run `ssh -o HostKeyAlgorithms=ssh-ed25519 -o StrictHostKeyChecking=ask pikvm-release exit` and match the displayed fingerprint before accepting. Then run `ssh -o BatchMode=yes -o StrictHostKeyChecking=yes pikvm-release id -u` (expected output `0`). For another configured alias, pass `-PiKvm YOUR-ALIAS` to the pickup script.

Download the pickup script once in PowerShell. Verify it before running it. If PowerShell flags the downloaded file, `Unblock-File` below applies only to the file that passed the check.

```powershell
$uri = 'https://raw.githubusercontent.com/geco91/raspiblitz-docs/27ad751e6747c895bca187b7631a05bdc48ed531/static/downloads/pikvm-build-draft/tools/pikvm-minimal/Get-Release.ps1'
Invoke-WebRequest -Uri $uri -OutFile .\Get-Release.ps1 -UseBasicParsing
$expected = '77b708dbea430ef4fdffa54c1706126862a629b52d3ee3584afd29c0b27ffbc4'
if ((Get-FileHash .\Get-Release.ps1 -Algorithm SHA256).Hash -ne $expected) {
    throw 'Pickup script checksum mismatch'
}
Unblock-File -LiteralPath .\Get-Release.ps1
```

To **collect a finished run**, execute `.\Get-Release.ps1` when exactly one export is waiting. Otherwise list runs and replace `RUN_ID` with an `exported` ID. Choose a destination with room for the archive. Keep the same destination when resuming.

```powershell
.\Get-Release.ps1 -List | Where-Object Status -eq exported | Format-List
.\Get-Release.ps1 -RunId RUN_ID -Destination 'D:\Releases'
```

Check `Archive`, `Bytes` and `Commit` before choosing. Two builds on the same day can have the same filename. Their run IDs keep them separate. The new `-List` and `-Check` commands require the matching controller. On an older installation, use `python "$controller" list` on the PiKVM and collect by ID before updating.

To **start and collect with one command**, execute `.\Get-Release.ps1 -Build minimal` or `.\Get-Release.ps1 -Build fatpack`. The PiKVM owns the build. Windows waits, downloads and verifies the result. To check a bench without starting, use `.\Get-Release.ps1 -Check minimal` or `.\Get-Release.ps1 -Check fatpack`.

By default, the archive is in **`$HOME\Downloads\RaspiBlitz\RUN_ID\`**. Keep the `.img.gz`, its `.img.gz.sha256`, the uncompressed `.img.sha256` and `build.json` together. Windows checks both checksum files, hashes the compressed bytes and streams the decompressed bytes through SHA-256 without writing a second image. Both lengths must match the manifest. Older Minimal builds without a recorded setup state show a warning. Verify their setup separately.

**A successful pickup frees the remote export.** The script publishes the local directory before sending the receipt. The status changes to `downloaded`. Back up the local files. For release, compare the printed archive hash with the PiKVM journal, check the source revision in `build.json` and take the verified **compressed file** to the offline signing machine. Recheck its hash there and sign those exact bytes. Keep signing keys off the bench. [Manual release and signing notes](dev.md#what-is-the-process-of-creating-a-new-raspberrypi-sd-card-image-release-manually)

## Recover an interrupted run

| What happened | What to do |
| --- | --- |
| Windows terminal or download disconnected | Look up the run with `list`. Once it shows `exported`, repeat `Get-Release.ps1 -RunId RUN_ID` with the same destination. SFTP resumes a partial file. The same command retries an interrupted acknowledgement from the verified local copy. |
| Broken partial download | The rejected archive is kept under `.rejected-…` in the destination. Check free space and repeat the printed command. If the RAW digest or the sidecars disagree, keep the export and investigate before signing. |
| `start` printed an ID but `list` has no entry | Check `journalctl -u rb-release-RUN_ID`. An early failure such as a busy lock or insufficient storage can occur before a run directory exists. |
| PiKVM lost the build SSH session to the Pi 5 | The run fails. A local timer stops the guest build and requests power-off. Check `journalctl -u rb-release-RUN_ID` and the run’s `guest.log`. After confirmed shutdown, stable USB detach and recovery of the return system, the operator can start a fresh run. |
| Shutdown or medium ownership is unclear | Leave the media in place. A USB wait allows up to 15 minutes and requires five uninterrupted seconds of detach. Check HDMI, `cat /sys/class/udc/*/state` and both `kvmd-otgmsd -i 0` and `-i 1`. Neither the LED nor loss of SSH proves power-off. If `media-reserved` persists after the service exits, resolve the shutdown and media ownership before touching any image or held helper. `failed-detached` means no approved export. Check the return system before retrying. |
| `First-boot poweroff unconfirmed` | A reboot can interrupt USB briefly. Drive 0 stays reserved. Watch HDMI, confirm a clean shutdown from the guest and sustained USB detach, then restore the recorded return image as writable on drive 0. Check its SSH identity before retrying. |
| Insufficient free space | Check `df -h /var/lib/kvmd/msd` and `list`. Collect older `exported` runs. A new build cleans its recognized detached work files and preserves uncollected exports and diagnostic logs. |

To exercise the shutdown timer during commissioning, run `python "$controller" abort-probe` from the normal return-system state. It uses a disposable build copy and intentionally interrupts the guest SSH session. Check the journal, the restored return system and the final status `abort-tested` before relying on unattended operation.
