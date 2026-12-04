# Crumpet-HassmicTrial.ps1
# Handover step 4b, trial: run the crumpet build of echo-dot-assist's hassmic from /data/local/hassmic, NO install:
# nothing on flash changes, a reboot (or -Stop) gives stock FireOS back exactly as before.
#
# Needs the build artifact "hassmic-crumpet" (GitHub Actions, workflow "hassmic for crumpet") as a zip in Downloads
# or C:\crumpet (newest hassmic-crumpet*.zip is used; -Zip <path> to pick one).
#
# Start:  powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\crumpet\Crumpet-HassmicTrial.ps1
#           checks the zip's checksums, pushes to /data/local/hassmic, checks the daemon user's groups resolve, then
#           starts echo-dot-assist's run.sh in the background: it stops the Alexa client, OTA, Bluetooth and setup
#           services (runtime only) and runs hassmic as the puffin user. Home Assistant then finds it as an ESPHome device.
# Log:    ... -File C:\crumpet\Crumpet-HassmicTrial.ps1 -Log      (pulls hassmic's log, shows the end)
# Stop:   ... -File C:\crumpet\Crumpet-HassmicTrial.ps1 -Stop     (stops hassmic, starts Alexa again; updaters stay off)
# ADB:    over the USB cable by default (adb -d); -Wifi uses 192.168.1.50:5555 instead. hassmic itself still talks
#         to Home Assistant over Wi-Fi either way.
# Output: C:\crumpet\hassmic-trial-<date>\trial.txt  

param([string]$Zip, [switch]$Stop, [switch]$Log, [switch]$Wifi)

$ErrorActionPreference = 'Continue'
Remove-Item Function:adb -ErrorAction SilentlyContinue
$adb   = 'adb'
$dev   = '192.168.1.50:5555'
$stamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$out   = "C:\crumpet\hassmic-trial-$stamp"
$sum   = Join-Path $out 'trial.txt'
$H     = '/data/local/hassmic'
if ($Wifi) { $sel = @('-s', $dev) } else { $sel = @('-d') }   # which Echo adb talks to (always an array)
$via   = if ($Wifi) { "Wi-Fi ($dev)" } else { 'the USB cable' }
New-Item -ItemType Directory -Path $out -Force | Out-Null
Set-Content -Path $sum -Value "Crumpet hassmic trial - $stamp $(if ($Stop) { '(-Stop)' } elseif ($Log) { '(-Log)' })"

function Say([string]$text, [string]$color = 'Gray') { Write-Host $text -ForegroundColor $color; Add-Content -Path $sum -Value $text }
function Log($lines) { foreach ($l in @($lines)) { Add-Content -Path $sum -Value "    $l" } }
# (no double quotes inside adb shell strings: Windows PowerShell mangles them)
function Sh([string]$cmd) { @(& $adb @sel shell $cmd 2>&1 | ForEach-Object { "$_".TrimEnd("`r") }) }
function Done { Write-Host ""; Write-Host "Output file:" -ForegroundColor Green; Write-Host "  $sum" -ForegroundColor Green }
function Fail([string]$why) { Say $why 'Red'; Done; exit 1 }

if ($Wifi) { & $adb connect $dev | Out-Null }
$idOut = Sh 'id'
if ("$idOut" -notmatch 'uid=0') {
    Say "adb said: $idOut" 'Yellow'
    Say "adb devices:" 'Yellow'; Log (& $adb devices 2>&1)
    & $adb devices
    Fail "Can't reach the Echo as root over $via."
}
Say "ADB over $via"
if ("$(Sh 'getprop ro.product.device')" -ne 'crumpet') { Fail "That Echo isn't crumpet ($(Sh 'getprop ro.product.device'))." }

function Show-State {
    $hp = "$(Sh 'pidof hassmic')"
    Say ("  hassmic pid: {0}   PuffinApp: {1}   mixer: {2}   avahi: {3}" -f $(if ($hp) { $hp } else { 'not running' }),
        $(if ("$(Sh 'pidof PuffinApp')") { 'running' } else { 'stopped' }), "$(Sh 'getprop init.svc.mixer')", $(if ("$(Sh 'pidof avahi-daemon')") { 'running' } else { 'stopped' }))
    Say ("  keeper: {0}   amp shim: {1}   adb port: {2}   otad: {3}" -f "$(Sh 'getprop init.svc.rootadb_keeper')", "$(Sh 'getprop init.svc.rootadb_amp')",
        "$(Sh 'getprop service.adb.tcp.port')", "$(Sh 'getprop init.svc.otad')")
    # listening TCP ports, hex in /proc/net/tcp: 65C5 = 26053 (ESPHome API), 7103 = 28931 (settings page)
    $ports = Sh "grep -E ':(65C5|7103) [0-9A-F]+:0000 0A' /proc/net/tcp /proc/net/tcp6"     # IPv4 or IPv6 (any remote = all zeros)
    Say ("  ESPHome port 26053: {0}   settings page 28931: {1}" -f $(if ("$ports" -match ':65C5 ') { 'listening' } else { 'not listening' }), $(if ("$ports" -match ':7103 ') { 'listening' } else { 'not listening' }))
    return ([bool]$hp -and "$ports" -match ':65C5 ')
}

function Pull-Log([int]$n) {
    & $adb @sel pull "$H/trial.log" (Join-Path $out 'hassmic.log') | Out-Null
    $f = Join-Path $out 'hassmic.log'
    if (Test-Path $f) {
        Say "  --- last $n lines of hassmic's log (whole log: $f) ---"
        Get-Content $f -Tail $n | ForEach-Object { Say "  $_" }
    } else { Say "  (no log on the Echo yet)" 'Yellow' }
}

# ---------------- -Log ----------------
if ($Log) { [void](Show-State); Pull-Log 80; Done; exit 0 }

# ---------------- -Stop ----------------
if ($Stop) {
    Say "Stopping hassmic and giving the Echo back to Alexa (updaters stay off until a reboot)..." 'Yellow'
    Log (Sh "sh $H/crumpet-stop.sh")
    Start-Sleep -Seconds 5
    [void](Show-State)
    Say ("  Alexa client: " + ((@('puffin', 'puffinmrmd', 'dacd', 'smarthomed') | ForEach-Object { "$_=$(Sh "getprop init.svc.$_")" }) -join '  '))
    Pull-Log 30
    Done; exit 0
}

# ---------------- start: the build ----------------
if (-not $Zip) {
    $Zip = @(Get-ChildItem -Path "$env:USERPROFILE\Downloads\hassmic-crumpet*.zip", 'C:\crumpet\hassmic-crumpet*.zip' -ErrorAction SilentlyContinue |
             Sort-Object LastWriteTime -Descending | Select-Object -First 1 | ForEach-Object { $_.FullName })[0]
}
if (-not $Zip -or -not (Test-Path $Zip)) { Fail "No hassmic-crumpet*.zip in Downloads or C:\crumpet. Download the artifact from the Actions run first." }
Say "Build: $Zip ($((Get-Item $Zip).LastWriteTime))" 'Green'
$pkg = Join-Path $out 'pkg'
Expand-Archive -Path $Zip -DestinationPath $pkg -Force
if (Test-Path (Join-Path $pkg 'hassmic-crumpet\hassmic')) { $pkg = Join-Path $pkg 'hassmic-crumpet' }
if (-not (Test-Path (Join-Path $pkg 'SHA256SUMS'))) { Fail "SHA256SUMS missing in the zip - not a hassmic-crumpet build?" }
Log (Get-Content (Join-Path $pkg 'BUILD-INFO') -ErrorAction SilentlyContinue)
foreach ($l in Get-Content (Join-Path $pkg 'SHA256SUMS')) {
    $want, $name = $l -split '\s+', 2
    $got = (Get-FileHash -Algorithm SHA256 (Join-Path $pkg $name)).Hash.ToLower()
    if ($got -ne $want) { Fail "$name checksum mismatch - zip damaged? Stopping." }
}
Say "  checksums ok: $(((Get-Content (Join-Path $pkg 'SHA256SUMS')) | ForEach-Object { ($_ -split '\s+')[1] }) -join ', ')"

# ---------------- helper scripts for the Echo ----------------
$startSh = @'
#!/system/bin/sh
# crumpet-start.sh: echo-dot-assist's run.sh in the background, detached from the adb shell, log in trial.log
H=/data/local/hassmic
BB=/sbin/root-adb/busybox
S=
[ -x $BB ] && $BB --list 2>/dev/null | grep -qx setsid && S="$BB setsid"
for p in $(pidof hassmic); do kill $p; done
sleep 1
for p in $(pidof hassmic); do kill -9 $p; done
cd $H
# Amazon's device attestation HAL (amzn_dha.mt8167.so, get_dsn) waits forever on crumpet when hassmic asks it at start
# (stack 2026-12-04: dha_jwt -> get_dsn -> wait4), so the ESPHome port never opens.  It only serves Amazon model
# downloads (davs.c), which the firewall rules out anyway: point hassmic at no HAL, it says "no attestation" and goes on
export HASSMIC_DHA_HAL=/nonexistent/no-dha.so
$S nohup sh $H/run.sh > $H/trial.log 2>&1 < /dev/null &
echo started
'@
$stopSh = @'
#!/system/bin/sh
# crumpet-stop.sh: undo run.sh / alexa-off.sh without a reboot, but leave the updaters off
H=/data/local/hassmic
. $H/device.conf || exit 1
for n in hassmic plugrun mixcap mixplay; do for p in $(pidof $n); do kill $p; done; done
rm -f /data/misc/avahi/services/hassmic.service
pkill avahi-daemon; sleep 1; start avahi-daemon
for s in $BT_SERVICE $UX_SERVICE; do start $s; done
[ -n "$ALEXA_PROP" ] && setprop $ALEXA_PROP 1      # init's trigger starts puffin, puffinmrmd, dacd, smarthomed
for s in $ALEXA_SERVICES; do start $s; done
echo stopped
'@
$tmp = Join-Path $out '_push'
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $tmp 'crumpet-start.sh'), ($startSh -replace "`r`n", "`n"))
[IO.File]::WriteAllText((Join-Path $tmp 'crumpet-stop.sh'), ($stopSh -replace "`r`n", "`n"))

# ---------------- push ----------------
Say ""
Say "Pushing to $H (nothing outside it changes)..." 'Yellow'
Sh 'for p in $(pidof hassmic); do kill $p; done' | Out-Null
Sh "mkdir -p $H" | Out-Null
$files = @(Get-ChildItem -File $pkg | Where-Object { $_.Name -notin @('SHA256SUMS', 'BUILD-INFO', 'hassmic.rc', 'sepolicy.rules') }) +
         @(Get-ChildItem -File (Join-Path $pkg 'wakealign')) + @(Get-ChildItem -File $tmp)
$bad = 0
foreach ($f in $files) {
    $r = & $adb @sel push $f.FullName "$H/$($f.Name)" 2>&1
    if ($LASTEXITCODE -ne 0) { $bad++; Log "push $($f.Name): $r" }
}
if ($bad) { Fail "$bad of $($files.Count) pushes failed (details in this file). Nothing started." }
Sh "chmod 755 $H; chmod 755 $H/*; chmod 644 $H/*.wa $H/*.was $H/LICENSE-echo-dot-assist $H/alexa_espeak.raw $H/device.conf" | Out-Null
Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
$there = "$(Sh "ls $H | wc -l")".Trim()
Say "  $($files.Count) files pushed, $there in $H"
if ("$(Sh "ls $H/runas $H/hassmic $H/device.conf $H/run.sh 2>&1")" -match 'No such') { Fail "The push didn't land in $H. Nothing started." }

# ---------------- checks before starting ----------------
Say ""
Say "===== checks =====" 'Cyan'
$groups = "$(Sh "grep ^DAEMON_GROUPS= $H/device.conf")" -replace '^DAEMON_GROUPS=', ''
$idOut = Sh "$H/runas puffin $groups id"
Say "  runas puffin $groups -> $idOut"
if ("$idOut" -notmatch 'uid=5100') {
    Fail "The daemon's groups don't all resolve on crumpet. Nothing started. Send me this file."
}
# an unknown option: hassmic prints its usage and exits, which proves the dynamic linker found every library it needs
$v = Sh "$H/hassmic -x 2>&1 | grep usage | head -1"
Say "  hassmic binary loads on the Echo: $v"
if ("$v" -notmatch 'usage') { Fail "hassmic doesn't start on the Echo (above). Nothing started." }

# ---------------- start ----------------
Say ""
Say "===== starting hassmic (Alexa client stops, runtime only) =====" 'Cyan'
Log (Sh "sh $H/crumpet-start.sh")
Start-Sleep -Seconds 25
$up = Show-State
if (-not $up) {
    Pull-Log 40
    Say "hassmic isn't running. Trying once more without the plugins launcher (plugrun)..." 'Yellow'
    Sh "chmod 644 $H/plugrun" | Out-Null
    Log (Sh "sh $H/crumpet-start.sh")
    Start-Sleep -Seconds 25
    $up = Show-State
}
Pull-Log 40
if ($up) {
    Say ""
    Say "hassmic is running. Next, in Home Assistant:" 'Green'
    Say "  Settings -> Devices & services: under 'Discovered' there should be an ESPHome device 'Echo Dot 3 ...' -> Add -> Submit."
    Say "  Then pair it with your Home Assistant Assist pipeline."
    Say "  To give the Echo back to Alexa:  powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\crumpet\Crumpet-HassmicTrial.ps1 -Stop"
} else {
    Say "hassmic didn't stay up. The log lines above say why. Run with -Stop to give the Echo back to Alexa." 'Red'
}
Done
