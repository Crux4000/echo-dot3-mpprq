# Echo Dot 3 (crumpet, mp-prq) → Home Assistant voice satellite

[![Support on Ko-fi](https://img.shields.io/badge/Ko--fi-Buy%20me%20a%20coffee-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/crux40000)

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

Each is self-contained; edit the config block at the top (adb path, device IP/serial,
output folder) before running. Read-only ones write nothing to the Echo.

| Script | Does | Writes to flash? |
|---|---|---|
| `Crumpet-Diag.ps1` | Post-unlock health check: slot status, bootchain verify (plan only) | No |
| `Crumpet-BootProbe.ps1` | Before/after storage diff around one power-up (does FireOS run?) | No |
| `Crumpet-WiFi.ps1` | Join the rooted Echo to Wi-Fi (PSK derived locally), test ADB over Wi-Fi | No (device settings only) |
| `Crumpet-EarsRecon.ps1` | Recon of the audio front end, wake-word libs, mic routing | No |
| `Crumpet-EarsTest.ps1` | Does Amazon's wake-word + mic path work before install? | No |
| `Crumpet-MicRecon.ps1` | Mic/capture recon + test recordings you can listen to | No |
| `Crumpet-AmpShim.ps1` | Run the speaker shim temporarily (until reboot) and test it | No |
| `Crumpet-AmpInstall.ps1` | Make the speaker shim permanent (installs to the inactive slot) | Yes (slot B) |
| `Crumpet-HassmicTrial.ps1` | Run hassmic from `/data`, no install — reboot reverts | No |
| `Crumpet-HassmicInstall.ps1` | Make hassmic start on every boot (inactive slot) | Yes (slot B) |

The two installers write to the **inactive** A/B slot and leave the working slot as a
fallback; the bootchain is never touched (`--skip-bootchain`). To undo hassmic without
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

## Support

This project is free and always will be. If it saved an Echo from the drawer or saved you some time, you can [buy me a coffee](https://ko-fi.com/crux40000). It goes towards test hardware and late-night debugging.

## License

MIT — see [`LICENSE`](LICENSE). Third-party components under their own licenses, see
[`THIRD-PARTY.md`](THIRD-PARTY.md).
