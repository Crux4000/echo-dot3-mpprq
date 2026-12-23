# Echo Dot 3 (crumpet, mp-prq) → Home Assistant voice satellite

[![Support on Ko-fi](https://img.shields.io/badge/Ko--fi-Buy%20me%20a%20coffee-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/crux40000)

> [!TIP]
> **New: [echo-dot3-crumpet-unlock](https://github.com/Crux4000/echo-dot3-crumpet-unlock)** is a guided setup that takes you
> from a stock Echo to Home Assistant with one command, using an unlock you download separately. It's an early test version
> that hasn't been run start to finish on a real Echo yet, so **testers with a spare Echo are welcome**.
>
> The manual steps below were written for older `crumpet` tooling. The patch here doesn't apply to
> `echo-mt8167-installer` v1.0.3; use the guided setup with that.

Tooling and notes for turning a rooted **Amazon Echo Dot 3rd Gen Refresh** (codename
`crumpet`, model C78MP8) into a local **Home Assistant** voice satellite — keeping Amazon's
on-device audio front end and wake-word engine, replacing only the Alexa client, and
firewalling the device off from Amazon.

This repo covers the **`mp-prq` board variant** specifically, and the layer that sits *on
top* of the base TWRP unlock: variant support, the speaker fix, mic/audio bring-up, Wi-Fi,
and the Home Assistant voice satellite.

> [!WARNING]
> **Permanent brick risk.** The base unlock modifies the Echo's early boot stages. With no
> BROM recovery path, a bad write or an unsupported variant can permanently brick the
> device. That step belongs to the upstream TWRP tooling (see **What this is / isn't**),
> not this repo — read its warnings, take the full NAND backup it offers, and proceed at
> your own risk. Everything here assumes you already have a working, backed-up, rooted unit.

## What this is / isn't

**This repo contains only original work** — the scripts, the device-side add-ons, the
`crumpet` hassmic port, and the patches. It is **not** a fork and does **not** include the
upstream TWRP device tree or host installer.

To use any of this you need the upstream `crumpet` TWRP tooling (RAM-TWRP fastboot bundle,
NAND backup, bootchain installer, Root-ADB patcher). Get it from its own project, then
apply `patches/` on top. See [`THIRD-PARTY.md`](THIRD-PARTY.md) for credits — above all to
**R0rt1z2**, whose MT8167 Echo work everything here ultimately rests on.

## The device and the goal

`crumpet` ships in more than one board variant. This unit is **`mp-prq`**, which the
upstream tooling didn't originally support. The goal is a self-contained HA satellite:

```
"Alexa …" → Amazon front end + Pryon wake word (on the Echo)
          → hassmic (ESPHome) → Home Assistant Assist pipeline
          → spoken reply out the Echo's speaker
```

The device keeps Amazon's beamforming / echo-cancelling / wake-word engine (it's good, and
there's no point reinventing it), but the Alexa client is replaced and the device is blocked
from the internet, so nothing leaves the LAN.

## What's here

### `patches/` — changes to the upstream tooling

`crumpet-mpprq-amp-hassmic.patch` — apply with `git apply` against the upstream `crumpet`
tree. It adds:

- **`mp-prq` variant support.** The IDME identity container sits at a different offset by
  factory layout (`pvt` at `0x180000`, `mp-prq` at `0x1C0000`). The patch locates it by
  scanning for the `beefdeed2.1` magic instead of hardcoding one offset, and adds
  `amzn,crumpet-mp-prq` to the accepted-board allowlist. `pvt` and `mp-prq` share the
  preloader / TEE1 / LK byte-for-byte and differ only in the speaker-amp device-tree node
  (`tas2770@44` vs `tas5770@34`), which the unlock does not write — so the same validated
  unlock path is safe on both. Other variants stay refused.
- **Boot-time services** wired into the Root-ADB patch for the speaker shim, the Wi-Fi /
  setup-mode keeper, and the hassmic launcher (the scripts in `root-adb-addons/`).

### `root-adb-addons/` — device-side scripts the patch installs

- **`amp-shim.sh`** — the speaker fix. On `mp-prq` the stock DTB drives a `tas2770` amp at
  i2c-2 `0x44` that doesn't exist on this board; the real amp is a TAS2770-family part
  (TAS5770) at i2c-2 `0x34` that nothing configures, so the speaker is silent. While any
  playback stream is running this configures and powers that amp (reg `0x07=0x07`,
  `0x0c=0x32`, leave `0x0a` at default, then `0x02=0x0c`) and shuts it down after. Writes go
  only to the amp chip at `0x34`.
- **`net-keeper.sh`** — on a never-registered unit, keeps Amazon's out-of-box setup mode
  stopped, re-enables saved Wi-Fi networks, and keeps the LAN ADB port reachable from
  RFC1918 ranges only (key auth still required).
- **`hassmic.sh`** — the launcher for the HA voice satellite. Inert unless its config file
  exists, and refuses to run if any of its files aren't root-owned and locked down.

### `scripts/` — Windows PowerShell host tooling

Each is self-contained. The two installers take `-Repo` (upstream tree) and `-WifiIp`; for the
others, edit the config block at the top (adb path, device IP/serial, output folder) before running. Read-only ones write nothing to the Echo.

| Script | Does | Writes to flash? |
|---|---|---|
| `Crumpet-Diag.ps1` | Post-unlock health check: slot status, bootchain verify (plan only) | No |
| `Crumpet-BootProbe.ps1` | Before/after storage diff around one power-up (does FireOS run?) | No |
| `Crumpet-WiFi.ps1` | Join the rooted Echo to Wi-Fi (PSK derived locally), test ADB over Wi-Fi | No (device settings only) |
| `Crumpet-EarsRecon.ps1` | Recon of the audio front end, wake-word libs, mic routing | No |
| `Crumpet-EarsTest.ps1` | Does Amazon's wake-word + mic path work before install? | No |
| `Crumpet-MicRecon.ps1` | Mic/capture recon + test recordings you can listen to | No |
| `Crumpet-AmpShim.ps1` | Run the speaker shim temporarily (until reboot) and test it | No |
| `Crumpet-AmpInstall.ps1` | Make the speaker shim permanent (starts on every boot) | Yes (slot B) |
| `Crumpet-HassmicTrial.ps1` | Run hassmic from `/data`, no install — reboot reverts | No |
| `Crumpet-HassmicInstall.ps1` | Make hassmic start on every boot | Yes (slot B) |
| `Crumpet-HassmicWifi.ps1` | Install or update hassmic over Wi-Fi when the boot image already has the launcher | No (`/data` only) |

`Crumpet-AmpInstall.ps1` and `Crumpet-HassmicInstall.ps1` **always write slot B**, and the bootchain is never touched
(`--skip-bootchain`). On an Echo running from slot A, that leaves the working slot as a fallback. If the Echo is running
from **slot B**, they stop, because they would overwrite the working slot. `-OverwriteActiveSlot` goes ahead anyway;
only use it with a full NAND backup, knowing slot A may not be a working fallback. (If you got to slot B by running one
of these scripts, slot A is still your earlier rooted slot.) To undo hassmic without
flashing: delete its config file and reboot — the launcher does nothing without it.

### `hassmic/` — the `crumpet` port of echo-dot-assist

A model directory in [echo-dot-assist](https://github.com/Gamer92000/echo-dot-assist)'s
layout (which supports `donut`, not `crumpet`). `board.c` takes `donut`'s values with every
audio path verified on `crumpet`; it builds against radar's stub libraries (crumpet's
`libmixerAPI.so` and `libpryon.so` are byte-identical to radar's). See
[`THIRD-PARTY.md`](THIRD-PARTY.md) — this folder includes MIT-licensed work by Julian Imhof
and files originating from radar, and is redistributed under those terms.

## Requirements

- An Echo Dot 3 Refresh (`crumpet`, `mp-prq`) that is **already unlocked and rooted** with
  the upstream TWRP tooling, with a full NAND backup banked.
- Windows with PowerShell, `adb` on PATH (or edit the script header), and the upstream
  `crumpet` TWRP tree checked out with its Python venv.
- Home Assistant with the Assist pipeline and ESPHome integration.

## Check your bootloader and slots first

Do this **before the upstream unlock**. Hold the action button while plugging in power, then:

```
fastboot getvar all
```

Look at `lk_build_desc`, and don't post the full output: it includes your serial and unlock codes.

| `lk_build_desc` | What it means |
|---|---|
| `6f7225e-20230407_002912` | The build the upstream Fastboot method was made for. |
| `df24712-20210312_072713` | A factory build from March 2021. The Fastboot method did not work on it: the download is accepted, then the bootloader hangs until the watchdog reboots it. |
| anything else | Not tested here. |

**If yours is the March 2021 build:** on the one unit tested here, registering it in the Alexa app and letting it take one
Amazon update moved it to the 2023 build. An update can't be undone. Afterwards, check that `lk_build_desc` changed and
the anti-rollback values are still `0x0001`, then block the Echo's internet access at your router.

**One update only changes one slot.** You end up with the 2023 bootloader in `lk_b`, the old one still in `lk_a`, and the
Echo running from slot B. Upstream tools that only look in `lk_a` then stop with *button Fastboot requires the qualified
original LK*. [echo-mt8167-installer PR #13](https://github.com/Devily0204/echo-mt8167-installer/pull/13) is reported to
work on units like this; it hasn't been tested here.

- **Don't use `--no-button-fastboot` to get past that error**, and don't stop at `--bootchain-only`. One owner who did
  both was left with no Fastboot, no root and no way back in.
- Check `getprop ro.boot.slot_suffix` before running the installers here. `_b` means they will stop (see `scripts/` above).

## Install, in order

Everything below assumes the **Requirements** above. Paths are examples: the scripts default to the upstream tree at
`C:\crumpet\twrp-upstream` and take `-Repo` if yours is elsewhere.

1. **Apply the patch to the upstream tree.** This is the step that makes hassmic start on boot: it adds the launcher
   and its two init services to the Root-ADB boot patch.
   ```powershell
   cd C:\crumpet\twrp-upstream
   git apply --check C:\path\to\echo-dot3-mpprq\patches\crumpet-mpprq-amp-hassmic.patch
   git apply C:\path\to\echo-dot3-mpprq\patches\crumpet-mpprq-amp-hassmic.patch
   ```
   If `--check` reports errors, stop there and open an issue with the output. Your upstream copy differs from the
   one the patch was made against; hand-editing the tool is how installs end up half-working.
2. **Join the Echo to your Wi-Fi:** `Crumpet-WiFi.ps1`.
3. **Optional checks before installing anything:** `Crumpet-EarsTest.ps1` (wake word + mics), `Crumpet-AmpShim.ps1`
   (speaker, until reboot).
4. **Build hassmic:** fork this repo, run the **hassmic for crumpet** workflow (Actions tab, *Run workflow*), and
   download the `hassmic-crumpet` artifact as `hassmic-crumpet.zip` into Downloads (or `C:\crumpet`). Artifacts need a
   GitHub login and expire after 30 days.
5. **Optional trial:** `Crumpet-HassmicTrial.ps1` runs hassmic from `/data` with nothing installed. **A reboot undoes
   it by design**, so "it stopped working after a reboot" is expected here.
6. **Install:** `Crumpet-HassmicInstall.ps1`, USB cable in, Echo booted normally. It copies hassmic to
   `/data/local/hassmic/sys`, writes `hassmic.conf`, then flashes the patched Root-ADB (launcher + speaker shim) to
   slot B and checks everything after the reboot. You don't need to run `Crumpet-AmpInstall.ps1` first: this writes the
   speaker shim too.
7. **Add it to Home Assistant** if it isn't discovered: *Settings → Devices & services → Add integration → ESPHome*,
   host = the Echo's IP, port `26053`.
8. **Set the wake word:** on the Echo's device page in Home Assistant, set **Wake word** to **Alexa**. It can start as
   *No wake word*, and then the Echo never answers. **Assistant** on *preferred* uses your default Assist pipeline. If
   the Voice Satellite setup wizard pops up, you can close it; it isn't needed.

**Updating hassmic later**, or installing it on an Echo that already has the launcher: `Crumpet-HassmicWifi.ps1 -WifiIp
<the Echo's IP>`. No USB and no flashing.

**Why not echo-dot-assist's own installer?** It puts hassmic in `/system/hassmic` and an rc file in
`/system/etc/init`. On crumpet `/system` is a read-only squashfs, so that can never survive a reboot. This repo
runs hassmic from `/data` and starts it from the boot ramdisk instead, which is why step 1 matters. The build package
leaves those `/system` files out, and `hassmic/devices/crumpet/hassmic.rc` is kept only for layout and isn't used.

### hassmic didn't start after a reboot

Check these over `adb shell`, in order:

1. `getprop ro.boot.slot_suffix` should be `_b`. If it's `_a`, slot B failed to boot and the Echo fell back to
   slot A, which doesn't have the launcher. Re-run `Crumpet-HassmicInstall.ps1` and keep its log.
2. `ls -l /data/local/hassmic/hassmic.conf` must exist. No file = hassmic off by design. Template:
   [`hassmic/hassmic.conf.example`](hassmic/hassmic.conf.example).
3. `getprop init.svc.rootadb_hmfw; getprop init.svc.rootadb_hassmic` should both show `running`. `stopped`
   means the launcher exited (step 5 says why). Empty output means the boot ramdisk has no launcher services: the patch wasn't applied before
   flashing. Go back to step 1 of the install, then re-run the installer. If the Echo is on slot B by now, the
   installer stops; read what it says about `-OverwriteActiveSlot` first.
4. `ls -l /sbin/root-adb/hassmic.sh` should exist (same cause as above if it doesn't).
5. `logcat -d -s rootadb-hassmic` shows why the launcher refused to start, e.g. a file that isn't root's, is
   writable by others, or is missing from `/data/local/hassmic/sys`. `Crumpet-HassmicWifi.ps1` copies the files again and fixes ownership.
6. `tail -40 /data/local/hassmic/boot.log` has hassmic's own startup log.

## Support

This project is free and always will be. If it saved an Echo from the drawer or saved you some time, you can [buy me a coffee](https://ko-fi.com/crux40000). It goes towards test hardware and late-night debugging.

## License

MIT — see [`LICENSE`](LICENSE). Third-party components under their own licenses, see
[`THIRD-PARTY.md`](THIRD-PARTY.md).
