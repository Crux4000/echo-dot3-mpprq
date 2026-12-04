# Credits and third-party notices

This repository contains **only its author's own work** (the PowerShell scripts, the
device-side shell scripts in `root-adb-addons/`, the `crumpet` port under `hassmic/`, and
the changes in `patches/`), released under the MIT License (see `LICENSE`).

It deliberately does **not** include the upstream TWRP device tree or host installer that
this work builds on. To build or run anything here you obtain that tooling yourself from
its own project (see below) and apply `patches/` against it.

## Foundation this work builds on (not included here)

- **R0rt1z2** — original Amazon Echo MT8167 TWRP device tree and the exploit research that
  makes these devices unlockable at all. This work would not exist without it.
  <https://github.com/R0rt1z2/twrp_device_amazon_echo-mt8167>
- **The `crumpet` TWRP device tree and host installer** that the `patches/` here modify
  (RAM-TWRP fastboot, NAND backup, bootchain installer, Root-ADB patcher). Obtain it from
  its own project. The patches in this repo were made against it as of late 2026.

> Note: the upstream MT8167 Echo TWRP tooling has been the subject of an ongoing licensing
> dispute over attribution. This repository takes no side in it and, to stay clear of it,
> ships none of the disputed tree — only original work plus the clearly-attributed MIT/GPL
> pieces listed below.

## Dependencies referenced by this repository

- **echo-dot-assist** by Julian Imhof (`Gamer92000`) — MIT License, Copyright (c) 2026
  Julian Imhof. The `hassmic/` port here follows echo-dot-assist's `devices/` layout and
  derives `hassmic/devices/crumpet/board.c` from its `donut` board file; the CI workflow
  builds against echo-dot-assist pinned at a fixed commit. Its own `LICENSE` ships inside
  any build artifact this produces.
  <https://github.com/Gamer92000/echo-dot-assist>
- **radar** (echo-dot-assist contributor) — the stub symbol lists under
  `hassmic/devices/crumpet/stubs/`, and the origin of `hassmic.rc` / `sepolicy.rules`.
- **BusyBox** — GPLv2. The Root-ADB add-ons in `root-adb-addons/` call a statically linked
  BusyBox at runtime on the device; no BusyBox binary is distributed in this repository.

No Amazon firmware, binaries, keys, or device-identity data are included in this repository.
