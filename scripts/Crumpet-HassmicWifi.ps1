# Crumpet-HassmicWifi.ps1 - install or update hassmic over Wi-Fi, on an Echo whose boot image already has the launcher.
#
# For a crumpet that is unlocked and rooted with this repo's patch applied (it has /sbin/root-adb/hassmic.sh). Copies the
# build into /data/local/hassmic, writes hassmic.conf and reboots. No USB, no Fastboot, nothing written to boot, system
# or the bootchain. Same steps as part 1 of Crumpet-HassmicInstall.ps1. It stops if the launcher isn't there.
#
# Undo: adb -s <ip>:5555 shell rm /data/local/hassmic/hassmic.conf, then reboot -> stock FireOS with Alexa.
#
# Needs hassmic-crumpet*.zip (this repo's Actions artifact) in Downloads or C:\crumpet, or pass -Zip.
# Run:  powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\crumpet\Crumpet-HassmicWifi.ps1 -WifiIp 192.168.1.50
#       go back to the build before: add -Rollback (each install keeps the previous one in sys.old)
#       optional: -Serial <serial> (stops if that IP turns out to be a different Echo)  -Zip <hassmic-crumpet.zip>

param(
    [string]$WifiIp,
    [string]$Serial,
    [string]$Zip,
    [switch]$Rollback
)

$ErrorActionPreference = 'Continue'
$Adb     = 'adb'
if (-not $WifiIp) { $WifiIp = (Read-Host "The Echo's IP address on your Wi-Fi (e.g. 192.168.1.50)").Trim() }
$Dev     = "${WifiIp}:5555"
$H       = '/data/local/hassmic'
$S       = "$H/sys"
$Stamp   = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$Out     = "C:\crumpet\hassmicwifi-$Stamp"
$Log     = "$Out\hassmicwifi.log"

if (Test-Path Function:adb) { Remove-Item Function:adb }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
function Log($text) { "$text" | Tee-Object -FilePath $Log -Append | Out-Host }
# no double quotes inside the shell strings (Windows PowerShell mangles them)
function U([string]$cmd) { @(& $Adb -s $Dev shell $cmd 2>&1 | ForEach-Object { "$_".TrimEnd("`r") }) }
function Stop-Here([string]$why) { Log $why; Write-Host "`nLog: $Log (attach it to a GitHub issue if you need help)" -ForegroundColor Green; exit 1 }

# ---------- 0. files on the PC ----------
if (-not $WifiIp) { Stop-Here 'No Wi-Fi IP given - stopping. Nothing was changed.' }
if (-not (Get-Command $Adb -ErrorAction SilentlyContinue)) { Stop-Here 'adb not found on PATH - stopping. Nothing was changed.' }
if (-not $Rollback) {
if (-not $Zip) {
    $Zip = @(Get-ChildItem -Path "$env:USERPROFILE\Downloads\hassmic-crumpet*.zip", 'C:\crumpet\hassmic-crumpet*.zip' -ErrorAction SilentlyContinue |
             Sort-Object LastWriteTime -Descending | Select-Object -First 1 | ForEach-Object { $_.FullName })[0]
}
if (-not $Zip -or -not (Test-Path $Zip)) { Stop-Here 'No hassmic-crumpet*.zip in Downloads or C:\crumpet. Nothing was changed.' }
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
}

# ---------- 1. the files on the Echo (normal boot, Wi-Fi) ----------
& $Adb start-server 2>&1 | Out-Null
& $Adb connect $Dev 2>&1 | Out-Host
if ("$(U 'id')" -notmatch 'uid=0') { & $Adb devices | Out-Host; Stop-Here "Can't reach the Echo as root at $Dev. Nothing was changed." }
$sn = "$(U 'getprop ro.serialno')".Trim()
if ($Serial -and $sn -ne $Serial) { Stop-Here "Wrong Echo: $Dev has serial '$sn', expected $Serial. Nothing was changed." }
if ("$(U 'getprop ro.product.device')" -ne 'crumpet') { Stop-Here 'That is not crumpet. Nothing was changed.' }
if ("$(U 'ls /sbin/root-adb/hassmic.sh 2>&1')" -match 'No such') { Stop-Here 'The boot image has no hassmic launcher (/sbin/root-adb/hassmic.sh): use Crumpet-HassmicInstall.ps1. Nothing was changed.' }
Log "Echo: slot $(U 'getprop ro.boot.slot_suffix'), build $(U 'getprop ro.build.version.incremental')"

if ($Rollback) {
Log "`n===== 1. back to the build before ====="
if ("$(U "ls $S.old/main.sh $S.old/hassmic $S.old/device.conf 2>&1")" -match 'No such') { Stop-Here "No earlier build in $S.old. Nothing was changed." }
U 'for p in $(pidof hassmic); do kill $p; done' | Out-Null
U "rm -rf $S.swap; mv $S $S.swap && mv $S.old $S && mv $S.swap $S.old" | Out-Null
if ("$(U "ls $S/main.sh $S/hassmic $S/device.conf 2>&1")" -match 'No such') { Stop-Here "The swap failed: look at $H on the Echo before rebooting it." }
Log 'Swapped: the build you had before is active, the other one is in sys.old.'
} else {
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
    $r = & $Adb -s $Dev push $f.FullName "$S.new/$($f.Name)" 2>&1
    if ($LASTEXITCODE -ne 0) { $bad++; Log "push $($f.Name): $r" }
}
if ($bad) { U "rm -rf $S.new" | Out-Null; Stop-Here "$bad pushes failed. hassmic is not switched on; $S untouched." }
# stock's LED animations: without LED_CUSTOM=0 main.sh would remount /system read-write to add its own
U "grep -q ^LED_CUSTOM=0 $S.new/device.conf || echo LED_CUSTOM=0 >> $S.new/device.conf" | Out-Null
# root's alone: files 0644, programs and scripts 0755, nothing writable by anyone else
# (FireOS's toybox chmod silently ignores "chmod 0755 ." - 2026-12-04: the folder stayed 0777 and the launcher, rightly,
# refused to start; busybox's chmod on the full path works)
$BB = '/sbin/root-adb/busybox'
U "cd $S.new && chown -R 0:0 . && chmod 0644 * && chmod 0755 hassmic runas plugrun otatool mixcap mixplay pryon_test *.sh && $BB chmod 755 $S.new" | Out-Null
U "rm -rf $S.old; [ -d $S ] && mv $S $S.old; mv $S.new $S" | Out-Null   # sys.old stays, for -Rollback
$ww = U "$BB stat -c %A $S; $BB find $S -perm -o+w -o -perm -g+w"
Log "sys folder: $ww"
if ("$($ww | Select-Object -First 1)" -ne 'drwxr-xr-x' -or @($ww).Count -gt 1) { Stop-Here "$S or a file in it is writable by others: the launcher would refuse it. hassmic is not switched on." }
Log (U "ls -l $S | head -50; echo; ls $S | wc -l")
if ("$(U "ls $S/main.sh $S/hassmic $S/device.conf $S/lockdown.sh 2>&1")" -match 'No such') { Stop-Here "Files didn't land in $S. hassmic is not switched on." }
if ("$(U "grep -c ^LED_CUSTOM=0 $S/device.conf")".Trim() -eq '0') { Stop-Here "LED_CUSTOM=0 missing from $S/device.conf. hassmic is not switched on." }

Log "`n===== trial leftovers out of $H (state/ and hassmic.conf stay) ====="
# the trial's binary in $H/hassmic would run in place of the installed one (main.sh TRIAL)
U "cd $H && for f in *; do [ -f `$f ] && [ `$f != hassmic.conf ] && [ `$f != boot.log ] && rm -f `$f; done; ls -la $H" | ForEach-Object { Log "    $_" }

Log "`n===== hassmic.conf ====="
$conf = Join-Path $Out 'hassmic.conf'
[IO.File]::WriteAllText($conf, "# hassmic on crumpet (Crumpet-HassmicWifi.ps1 $Stamp). Delete this file + reboot = stock FireOS with Alexa.`n# ADB_WIFI=1: leave ADB over Wi-Fi open (the Root-ADB keeper keeps port 5555 for the LAN, key auth required).`nADB_WIFI=1`n")
& $Adb -s $Dev push $conf "$H/hassmic.conf" | Out-Null
U "chown 0:0 $H $H/hassmic.conf; $BB chmod 755 $H; $BB chmod 644 $H/hassmic.conf; $BB stat -c %A:%u $H $H/hassmic.conf; cat $H/hassmic.conf" | ForEach-Object { Log "    $_" }
$groups = "$(U "grep ^DAEMON_GROUPS= $S/device.conf")" -replace '^DAEMON_GROUPS=', ''
$idOut = U "$S/runas puffin $groups id"
Log "runas check: $idOut"
if ("$idOut" -notmatch 'uid=5100') { U "rm -f $H/hassmic.conf" | Out-Null; Stop-Here 'The daemon user check failed. hassmic is not switched on.' }
}

# ---------- 2. reboot and check ----------
Log "`n===== rebooting ====="
& $Adb -s $Dev reboot 2>&1 | Out-Null
Start-Sleep -Seconds 30
& $Adb disconnect $Dev 2>&1 | Out-Null
Log 'Waiting for the Echo to come back on Wi-Fi (up to 6 minutes)...'
$ok = $false
for ($i = 0; $i -lt 36; $i++) {
    & $Adb connect $Dev 2>&1 | Out-Null
    if ("$(U 'id')" -match 'uid=0') { $ok = $true; break }
    & $Adb disconnect $Dev 2>&1 | Out-Null
    Start-Sleep -Seconds 10
}
if (-not $ok) { Stop-Here "Not back at $Dev after 6 minutes. Check its IP in the router." }
Log "Back, slot $(U 'getprop ro.boot.slot_suffix')."

Log 'Waiting for hassmic on its ESPHome port 26053 (up to 4 minutes)...'
$up = $false
for ($i = 0; $i -lt 48; $i++) {
    if ("$(U 'grep -E :65C5\ [0-9A-F]+:0000\ 0A /proc/net/tcp /proc/net/tcp6')" -match ':65C5') { $up = $true; break }
    Start-Sleep -Seconds 5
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

if ($up) {
    Write-Host ''
    Write-Host "hassmic is running. Add it in Home Assistant (ESPHome, port 26053) and set its Wake word to Alexa." -ForegroundColor Green
} else {
    Write-Host ''
    Write-Host 'hassmic did not come up on its port. Leave the Echo on and check the log (boot log and launcher log sections).' -ForegroundColor Red
}
Log "`nDone. Log: $Log"
