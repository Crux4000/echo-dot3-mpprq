# Crumpet-HassmicInstall.ps1 - make hassmic (your HA voice satellite) permanent: starts on every boot, no USB needed.
#
# 1. Over the USB cable (normal boot): puts the hassmic-crumpet build into /data/local/hassmic/sys (root's, read-only
#    to everyone else), clears the trial's leftovers, writes /data/local/hassmic/hassmic.conf (ADB_WIFI=1: the keeper
#    keeps ADB on 5555). hassmic's settings and Home Assistant pairing in /data/local/hassmic/state are kept.
# 2. Fastboot -> RAM-TWRP -> the Root-ADB boot patch, now with the hassmic launcher, to slot B (as Crumpet-AmpInstall.ps1:
#    --slot b --skip-bootchain; slot A and the bootchain are not touched; the tool verifies and rolls itself back).
#    It always writes slot B, so it stops if the Echo is running FROM slot B (one Amazon OTA can leave it there):
#    that would overwrite the working slot. -OverwriteActiveSlot goes ahead anyway.
# 3. Normal boot, still over USB: checks the services, that hassmic is up on its ESPHome port, the egress lock,
#    and ADB over Wi-Fi. Then the cable can come out.
#
# Undo without flashing: adb shell rm /data/local/hassmic/hassmic.conf, reboot -> stock FireOS with Alexa (the
# launcher does nothing without that file).
#
# This is the ONLY supported way to install hassmic on crumpet. Do not use echo-dot-assist's own installer or the
# sysinstall.sh / boot.sh / hassmic.rc from its packages: they install into /system/hassmic, and crumpet's /system is a
# read-only squashfs, so hassmic would never start after a reboot. Crumpet-HassmicTrial.ps1 is a test run only and is
# gone after a reboot by design.
#
# Before running:
#   - hassmic-crumpet.zip (this repo's Actions artifact) in Downloads or C:\crumpet, or pass -Zip.
#   - The upstream crumpet TWRP tree checked out at -Repo (default C:\crumpet\twrp-upstream) with this repo's
#     patches\crumpet-mpprq-amp-hassmic.patch applied to it (git apply). The script checks for that.
#   - USB data cable connected, Echo on (normal boot).
# Run:  powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\crumpet\Crumpet-HassmicInstall.ps1
#       optional: -Repo <upstream tree>  -Zip <hassmic-crumpet.zip>  -WifiIp <Echo's IP> (found from the Echo if left out)

param(
    [string]$Zip,
    [string]$Repo = 'C:\crumpet\twrp-upstream',
    [string]$WifiIp,
    [switch]$OverwriteActiveSlot
)

$ErrorActionPreference = 'Continue'
$Adb     = 'adb'
$Bundle  = 'C:\crumpet\crumpet-twrp.bin'
$PubKey  = Join-Path $env:USERPROFILE '.android\adbkey.pub'
$TwrpSer = '0123456789ABCDEF'          # RAM-TWRP's serial
$H       = '/data/local/hassmic'
$S       = "$H/sys"
$Stamp   = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$Out     = "C:\crumpet\hassmicinstall-$Stamp"
$Log     = "$Out\hassmicinstall.log"

if (Test-Path Function:adb) { Remove-Item Function:adb }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
function Log($text) { "$text" | Tee-Object -FilePath $Log -Append | Out-Host }
function Run($label, $exe, [string[]]$argList) {
    Log "`n===== $label ====="
    & $exe @argList 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $Log -Append | Out-Host
    $code = $LASTEXITCODE
    Log "(exit code $code)"
    return $code
}
# USB in normal boot (adb -d); no double quotes inside the shell strings (Windows PowerShell mangles them)
function U([string]$cmd) { @(& $Adb -d shell $cmd 2>&1 | ForEach-Object { "$_".TrimEnd("`r") }) }
function Stop-Here([string]$why) { Log $why; Write-Host "`nLog: $Log (attach it to a GitHub issue if you need help)" -ForegroundColor Green; exit 1 }

# ---------- 0. files on the PC ----------
foreach ($p in @($Repo, $Bundle, $PubKey)) { if (-not (Test-Path $p)) { Stop-Here "MISSING: $p - stopping. Nothing was changed." } }
if (-not (Get-Command $Adb -ErrorAction SilentlyContinue)) { Stop-Here 'adb not found on PATH - stopping. Nothing was changed.' }
# The Root-ADB patch tool must carry this repo's patch: it is what puts the hassmic launcher (/sbin/root-adb/hassmic.sh)
# and its two init services into the boot ramdisk. Without it hassmic is copied over but nothing ever starts it.
$Tool = Join-Path $Repo 'tools\patch_fireos_root_adb.py'
if (-not (Test-Path $Tool) -or -not (Select-String -Path $Tool -Pattern 'rootadb_hassmic' -Quiet)) {
    Stop-Here ("$Tool doesn't have this repo's patch applied (no rootadb_hassmic).`n" +
               "In $Repo run:  git apply <path to echo-dot3-mpprq>\patches\crumpet-mpprq-amp-hassmic.patch`n" +
               "(if git apply fails, your upstream copy differs from the one the patch was made against - open an issue " +
               "with the error rather than editing the tool by hand), then re-run. Nothing was changed.")
}
if (-not $Zip) {
    $Zip = @(Get-ChildItem -Path "$env:USERPROFILE\Downloads\hassmic-crumpet*.zip", 'C:\crumpet\hassmic-crumpet*.zip' -ErrorAction SilentlyContinue |
             Sort-Object LastWriteTime -Descending | Select-Object -First 1 | ForEach-Object { $_.FullName })[0]
}
if (-not $Zip -or -not (Test-Path $Zip)) { Stop-Here 'No hassmic-crumpet*.zip in Downloads or C:\crumpet. Nothing was changed.' }
Log "Patch tool: $Tool"
Log "Build:      $Zip"
$pkg = Join-Path $Out 'pkg'
Expand-Archive -Path $Zip -DestinationPath $pkg -Force
if (Test-Path (Join-Path $pkg 'hassmic-crumpet\hassmic')) { $pkg = Join-Path $pkg 'hassmic-crumpet' }
foreach ($l in Get-Content (Join-Path $pkg 'SHA256SUMS')) {
    $want, $name = $l -split '\s+', 2
    if ((Get-FileHash -Algorithm SHA256 (Join-Path $pkg $name)).Hash.ToLower() -ne $want) { Stop-Here "$name checksum mismatch - zip damaged? Nothing was changed." }
}
Log (Get-Content (Join-Path $pkg 'BUILD-INFO') -ErrorAction SilentlyContinue)
Log 'Build checksums OK.'

# ---------- 1. the files on the Echo (normal boot, USB) ----------
& $Adb start-server 2>&1 | Out-Null
if ("$(U 'id')" -notmatch 'uid=0') { & $Adb devices | Out-Host; Stop-Here "Can't reach the Echo as root over USB (adb -d). Nothing was changed." }
if ("$(U 'getprop ro.product.device')" -ne 'crumpet') { Stop-Here 'That is not crumpet. Nothing was changed.' }
$Slot = "$(U 'getprop ro.boot.slot_suffix')".Trim()
Log "Echo: slot $Slot, build $(U 'getprop ro.build.version.incremental')"
if ($Slot -notin @('_a', '_b')) { Stop-Here "Can't tell which slot the Echo is running from (got '$Slot'). Nothing was changed." }
if ($Slot -eq '_b' -and -not $OverwriteActiveSlot) {
    if ("$(U 'ls /sbin/root-adb/hassmic.sh 2>&1')" -notmatch 'No such') {
        Log 'This boot image already has the hassmic launcher, so nothing needs flashing: use Crumpet-HassmicWifi.ps1 instead.'
    }
    Stop-Here ("The Echo is running from slot B, and this script writes slot B: it would overwrite the working slot.`n" +
               "See 'Check your bootloader and slots first' in the README. To go ahead anyway, with a full NAND backup and`n" +
               "knowing slot A may not be a working fallback, re-run with -OverwriteActiveSlot. Nothing was changed.")
}

Log "`n===== 1. hassmic files -> $S ====="
U 'for p in $(pidof hassmic); do kill $p; done' | Out-Null
U "rm -rf $S.new; mkdir -p $S.new" | Out-Null
$bootShim = Join-Path $Out 'boot.sh'
[IO.File]::WriteAllText($bootShim, "#!/system/bin/sh`n# crumpet: hassmic is started by the Root-ADB boot patch (/sbin/root-adb/hassmic.sh), which main.sh calls back through this`nexec /sbin/root-adb/busybox sh /sbin/root-adb/hassmic.sh `"`$@`"`n")
# sysinstall.sh (remounts and writes /system) stays off the Echo: nothing writes /system on crumpet
$files = @(Get-ChildItem -File $pkg | Where-Object { $_.Name -notin @('SHA256SUMS', 'BUILD-INFO', 'CRUMPET-INSTALL.txt', 'hassmic.rc', 'sepolicy.rules') }) +
         @(Get-ChildItem -File (Join-Path $pkg 'wakealign')) +
         @(Get-ChildItem -File (Join-Path $pkg 'system') | Where-Object { $_.Name -notin @('boot.sh', 'sysinstall.sh', 'sepolicy-hassmic.rules') }) +
         @(Get-Item $bootShim)
$bad = 0
foreach ($f in $files) {
    $r = & $Adb -d push $f.FullName "$S.new/$($f.Name)" 2>&1
    if ($LASTEXITCODE -ne 0) { $bad++; Log "push $($f.Name): $r" }
}
if ($bad) { U "rm -rf $S.new" | Out-Null; Stop-Here "$bad pushes failed. Nothing was changed on flash; $S untouched." }
# stock's LED animations: without LED_CUSTOM=0 main.sh would remount /system read-write to add its own
U "grep -q ^LED_CUSTOM=0 $S.new/device.conf || echo LED_CUSTOM=0 >> $S.new/device.conf" | Out-Null
# root's alone: files 0644, programs and scripts 0755, nothing writable by anyone else
# (FireOS's toybox chmod silently ignores "chmod 0755 ." - 2026-12-04: the folder stayed 0777 and the launcher, rightly,
# refused to start; busybox's chmod on the full path works)
$BB = '/sbin/root-adb/busybox'
U "cd $S.new && chown -R 0:0 . && chmod 0644 * && chmod 0755 hassmic runas plugrun otatool mixcap mixplay pryon_test *.sh && $BB chmod 755 $S.new" | Out-Null
U "rm -rf $S.old; [ -d $S ] && mv $S $S.old; mv $S.new $S && rm -rf $S.old" | Out-Null
$ww = U "$BB stat -c %A $S; $BB find $S -perm -o+w -o -perm -g+w"
Log "sys folder: $ww"
if ("$($ww | Select-Object -First 1)" -ne 'drwxr-xr-x' -or @($ww).Count -gt 1) { Stop-Here "$S or a file in it is writable by others: the launcher would refuse it. Nothing was changed on flash." }
Log (U "ls -l $S | head -50; echo; ls $S | wc -l")
if ("$(U "ls $S/main.sh $S/hassmic $S/device.conf $S/lockdown.sh 2>&1")" -match 'No such') { Stop-Here "Files didn't land in $S. Nothing was changed on flash." }
if ("$(U "grep -c ^LED_CUSTOM=0 $S/device.conf")".Trim() -eq '0') { Stop-Here "LED_CUSTOM=0 missing from $S/device.conf. Nothing was changed on flash." }

Log "`n===== trial leftovers out of $H (state/ and hassmic.conf stay) ====="
# the trial's binary in $H/hassmic would run in place of the installed one (main.sh TRIAL)
U "cd $H && for f in *; do [ -f `$f ] && [ `$f != hassmic.conf ] && [ `$f != boot.log ] && rm -f `$f; done; ls -la $H" | ForEach-Object { Log "    $_" }

Log "`n===== hassmic.conf ====="
$conf = Join-Path $Out 'hassmic.conf'
[IO.File]::WriteAllText($conf, "# hassmic on crumpet (Crumpet-HassmicInstall.ps1 $Stamp). Delete this file + reboot = stock FireOS with Alexa.`n# ADB_WIFI=1: leave ADB over Wi-Fi open (the Root-ADB keeper keeps port 5555 for the LAN, key auth required).`nADB_WIFI=1`n")
& $Adb -d push $conf "$H/hassmic.conf" | Out-Null
U "chown 0:0 $H $H/hassmic.conf; $BB chmod 755 $H; $BB chmod 644 $H/hassmic.conf; $BB stat -c %A:%u $H $H/hassmic.conf; cat $H/hassmic.conf" | ForEach-Object { Log "    $_" }
$groups = "$(U "grep ^DAEMON_GROUPS= $S/device.conf")" -replace '^DAEMON_GROUPS=', ''
$idOut = U "$S/runas puffin $groups id"
Log "runas check: $idOut"
if ("$idOut" -notmatch 'uid=5100') { Stop-Here 'The daemon user check failed. Nothing was changed on flash.' }

# ---------- 2. the boot patch -> slot B ----------
$Py = Join-Path $Repo '.venv\Scripts\python.exe'
if (-not (Test-Path $Py)) { $Py = 'python' }
Set-Location $Repo
if ((Run 'Offline asset check' $Py @('tools\patch_fireos_root_adb.py', '--check-assets', '--adb-public-key', $PubKey)) -ne 0) {
    Stop-Here 'Asset check failed. Nothing was written to flash.'
}

& $Adb kill-server 2>&1 | Out-Null
& $Adb start-server 2>&1 | Out-Null
Start-Sleep -Seconds 3
$state = (& $Adb -s $TwrpSer get-state 2>$null) -join ''
if ($state.Trim() -eq 'recovery') {
    Log 'RAM-TWRP already running - skipping the Fastboot step.'
} else {
    Write-Host ''
    Write-Host 'Put the Dot into Fastboot now:' -ForegroundColor Yellow
    Write-Host '  1. Unplug the Dot from mains (USB data cable stays connected).'
    Write-Host '  2. Hold the action button.'
    Write-Host '  3. Plug mains back in, keep holding about 10 seconds, then let go.'
    Read-Host 'Press Enter once you have let go of the button'
    if ((Run 'Fastboot check' $Py @('tools\run_crumpet_fastboot.py', '--bundle', $Bundle, '--adb', $Adb, '--check')) -ne 0) {
        Stop-Here 'Not in Fastboot. Nothing was written to flash. Re-run and try the button again (step 1 is quick to repeat).'
    }
    if ((Run 'RAM-boot TWRP' $Py @('tools\run_crumpet_fastboot.py', '--bundle', $Bundle, '--adb', $Adb, '--execute', '--log', "$Out\fastboot-run.json")) -ne 0) {
        Stop-Here 'RAM-TWRP did not come up. Nothing was written to flash.'
    }
}
$null = Run 'A/B slot status (before)' $Adb @('-s', $TwrpSer, 'shell', 'sh /sbin/crumpet-bcb.sh status')
$active = ((& $Adb -s $TwrpSer shell "sh /sbin/crumpet-active-slot.sh" 2>$null) -join '').Trim()
Log "Active slot: $active"
if ($active -notin @('a', 'b')) { Stop-Here "Can't read the active slot from RAM-TWRP (got '$active'). Nothing was written to flash." }
if ($active -eq 'b' -and -not $OverwriteActiveSlot) {
    Stop-Here 'Slot B is the active slot: writing it would overwrite the working slot. Nothing was written to flash. (-OverwriteActiveSlot goes ahead anyway.)'
}

Write-Host ''
Write-Host 'Ready to write Root-ADB + amp shim + hassmic launcher to slot B and switch to it.' -ForegroundColor Yellow
Write-Host 'Slot A and the bootchain are not touched.'
if ($active -eq 'b') { Write-Host 'WARNING: slot B is the slot the Echo runs from now. Slot A may not be a working fallback.' -ForegroundColor Red }
Read-Host 'Press Enter to write (or close this window to cancel)'
$code = Run 'Root-ADB + amp shim + hassmic -> slot B' $Py @(
    'tools\patch_fireos_root_adb.py', '--adb', $Adb, '--serial', $TwrpSer,
    '--work', "$Out\rootadb", '--adb-public-key', $PubKey,
    '--slot', 'b', '--skip-bootchain', '--execute', '--yes')
if (Test-Path "$Out\rootadb\events.jsonl") {
    Log "`n===== patch events ====="
    Get-Content "$Out\rootadb\events.jsonl" | Tee-Object -FilePath $Log -Append | Out-Host
}
if ($code -ne 0) { Stop-Here 'The patch tool reported a failure (it rolls itself back). Do NOT power-cycle yet - check the log.' }

# ---------- 3. normal boot, checked over USB ----------
Write-Host ''
Write-Host 'Written. Now: unplug mains, plug it back in (no button). LEAVE the USB cable in for now.' -ForegroundColor Yellow
Read-Host 'Press Enter once it is powered back up'
& $Adb kill-server 2>&1 | Out-Null
& $Adb start-server 2>&1 | Out-Null
Log 'Waiting for root ADB over USB (up to 3 minutes)...'
$ok = $false
for ($i = 0; $i -lt 36; $i++) {
    Start-Sleep -Seconds 5
    if ("$(U 'id')" -match 'uid=0') { $ok = $true; break }
}
if (-not $ok) { Stop-Here 'No root ADB over USB after 3 minutes. Slot B may not have booted - after 7 failed tries it falls back to slot A by itself.' }
Log "Root ADB over USB OK, slot $(U 'getprop ro.boot.slot_suffix')."

Log 'Waiting for hassmic on its ESPHome port 26053 (up to 3 minutes)...'
$up = $false
for ($i = 0; $i -lt 36; $i++) {
    Start-Sleep -Seconds 5
    if ("$(U 'grep -E :65C5\ [0-9A-F]+:0000\ 0A /proc/net/tcp /proc/net/tcp6')" -match ':65C5') { $up = $true; break }
}
Log "`n===== services ====="
foreach ($svc in @('rootadb_keeper', 'rootadb_amp', 'rootadb_hmfw', 'rootadb_hassmic', 'puffin', 'otad', 'ace_otad', 'wifisvc', 'mixer')) {
    Log ("    {0,-16} {1}" -f $svc, "$(U "getprop init.svc.$svc")")
}
Log "    hassmic pid: $(U 'pidof hassmic')   ESPHome 26053: $(if ($up) { 'listening' } else { 'NOT listening' })"
Log "`n===== egress lock (Amazon cut off) ====="
U 'iptables -S hassmic_out 2>&1 | tail -8' | ForEach-Object { Log "    $_" }
Log "`n===== boot log ====="
U "tail -40 $H/boot.log" | ForEach-Object { Log "    $_" }
Log "`n===== launcher log ====="
U 'logcat -d -s rootadb-hassmic | tail -10' | ForEach-Object { Log "    $_" }

Log "`n===== ADB over Wi-Fi ====="
if (-not $WifiIp -and "$(U "ip -4 -o addr show wlan0 2>/dev/null || $BB ip -4 -o addr show wlan0")" -match 'inet (\d+\.\d+\.\d+\.\d+)') { $WifiIp = $Matches[1] }
if (-not $WifiIp) {
    Log '    skipped: no -WifiIp given and the Echo has no Wi-Fi address right now (Crumpet-WiFi.ps1 joins it). USB still works.'
} else {
    $WifiDev = "${WifiIp}:5555"
    & $Adb disconnect $WifiDev 2>&1 | Out-Null
    & $Adb connect $WifiDev 2>&1 | Out-Null
    $w = (& $Adb -s $WifiDev shell id 2>$null) -join ''
    Log ("    {0}" -f $(if ($w -match 'uid=0') { "OK ($WifiDev)" } else { "not answering right now on $WifiDev ($w) - Wi-Fi signal; USB still works" }))
}

if ($up) {
    Write-Host ''
    Write-Host 'hassmic starts by itself now. Say "Alexa, what time is it?" to check, then check the result.' -ForegroundColor Green
    Write-Host 'Once it answers: the USB cable can come out, and the Echo can go back together.' -ForegroundColor Green
} else {
    Write-Host ''
    Write-Host 'hassmic did not come up on its port within 3 minutes. Leave the cable in and check the log (boot log and launcher log sections).' -ForegroundColor Red
}
Log "`nDone. Log: $Log"
