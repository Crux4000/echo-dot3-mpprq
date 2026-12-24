# Patches on top of echo-dot-assist

Applied in name order by `.github/workflows/hassmic-crumpet.yml` to echo-dot-assist at the pinned release. A patch that no
longer applies fails the build: redo it against the new release, or remove it if echo-dot-assist has the change.

Both are by [Spionkiller01](https://github.com/Spionkiller01/echo-dot3-mpprq), taken unchanged from that fork.

| Patch | What it does |
|---|---|
| `0002-arb-offset-hassmic-mode.patch` | With two or more Echos, the setting `arbitration_offset` (dB) also counts in normal (hassmic) mode. An Echo in a quiet room can otherwise beat the one you are standing at. Default 0 changes nothing; raise it on the Echo that should win. |
| `0003-follow-up-quiet.patch` | When Home Assistant asks a question back, no wake sound plays and the first 300 ms of microphone audio are silent, so the Echo doesn't take the end of its own question for your answer. |
