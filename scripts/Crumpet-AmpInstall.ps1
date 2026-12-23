# Crumpet-AmpInstall.ps1 - make the speaker fix permanent (starts on every boot).
#
# Installs the updated Root-ADB boot patch (adds the rootadb_amp service) to slot B and makes
# slot B active. Slot A (your current working root + Wi-Fi) stays untouched as the fallback.
# It always writes slot B, so it stops if slot B is the active slot (one Amazon OTA can leave it there): that would
# overwrite the working slot. -OverwriteActiveSlot goes ahead anyway.
# The bootchain is NOT touched (--skip-bootchain). The patch tool verifies its write and rolls
# itself back if anything fails.
#
# Before running:
#   - The upstream crumpet TWRP tree checked out at -Repo (default C:\crumpet\twrp-upstream) with this repo's
#     patches\crumpet-mpprq-amp-hassmic.patch applied to it (git apply). The script checks for that.
#   - USB data cable connected between the Echo and this PC (needed for Fastboot/TWRP).
#   - The Echo already on your Wi-Fi (Crumpet-WiFi.ps1): the check after the reboot is done over Wi-Fi.
# Run:  powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\crumpet\Crumpet-AmpInstall.ps1 -WifiIp 192.168.1.50
#       (leave -WifiIp out and the script asks for it)

param(
    [string]$Repo = 'C:\crumpet\twrp-upstream',
    [string]$WifiIp,
    [switch]$OverwriteActiveSlot
)

$ErrorActionPreference = 'Continue'
$Adb     = 'adb'
$Bundle  = 'C:\crumpet\crumpet-twrp.bin'
$PubKey  = Join-Path $env:USERPROFILE '.android\adbkey.pub'
$Serial  = '0123456789ABCDEF'
if (-not $WifiIp) { $WifiIp = (Read-Host "The Echo's IP address on your Wi-Fi (e.g. 192.168.1.50)").Trim() }
$WifiDev = "${WifiIp}:5555"
$Stamp   = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$Out     = "C:\crumpet\ampinstall-$Stamp"
$Log     = "$Out\ampinstall.log"

if (Test-Path Function:adb) { Remove-Item Function:adb }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
function Log($text) { $text | Tee-Object -FilePath $Log -Append | Out-Host }
function Run($label, $exe, [string[]]$argList) {
    Log "`n===== $label ====="
    & $exe @argList 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $Log -Append | Out-Host
    $code = $LASTEXITCODE
    Log "(exit code $code)"
    return $code
}

# ---------- 1. check the patched tool is in the upstream tree ----------
foreach ($p in @($Repo, $Bundle, $PubKey)) {
    if (-not (Test-Path $p)) { Log "MISSING: $p - stopping. Nothing was changed."; exit 1 }
}
if (-not (Get-Command $Adb -ErrorAction SilentlyContinue)) { Log "adb not found on PATH - stopping. Nothing was changed."; exit 1 }
if (-not $WifiIp) { Log 'No Wi-Fi IP given - stopping. Nothing was changed.'; exit 1 }
$Tool = Join-Path $Repo 'tools\patch_fireos_root_adb.py'
if (-not (Test-Path $Tool) -or -not (Select-String -Path $Tool -Pattern 'rootadb_amp' -Quiet)) {
    Log "$Tool doesn't have this repo's patch applied (no rootadb_amp)."
    Log "In $Repo run:  git apply <path to echo-dot3-mpprq>\patches\crumpet-mpprq-amp-hassmic.patch"
    Log 'then re-run this script. Nothing was changed.'; exit 1
}
Log "Patch tool: $Tool (has the speaker shim)"

$Py = Join-Path $Repo '.venv\Scripts\python.exe'
if (-not (Test-Path $Py)) { $Py = 'python' }
Set-Location $Repo
if ((Run 'Offline asset check' $Py @('tools\patch_fireos_root_adb.py','--check-assets','--adb-public-key',$PubKey)) -ne 0) {
    Log 'Asset check failed. Nothing was written to the Echo. Details are in ampinstall.log in the output folder.'; exit 1
}

# ---------- 2. RAM-boot TWRP ----------
& $Adb kill-server 2>&1 | Out-Null
& $Adb start-server 2>&1 | Out-Null
Start-Sleep -Seconds 3
$state = (& $Adb -s $Serial get-state 2>$null) -join ''
if ($state.Trim() -eq 'recovery') {
    Log 'RAM-TWRP already running - skipping the Fastboot step.'
} else {
    Write-Host ''
    Write-Host 'Put the Dot into Fastboot now:' -ForegroundColor Yellow
    Write-Host '  1. Unplug the Dot from mains (USB data cable stays connected).'
    Write-Host '  2. Hold the action button.'
    Write-Host '  3. Plug mains back in, keep holding about 10 seconds, then let go.'
    Read-Host 'Press Enter once you have let go of the button'
    if ((Run 'Fastboot check' $Py @('tools\run_crumpet_fastboot.py','--bundle',$Bundle,'--adb',$Adb,'--check')) -ne 0) {
        Log 'Not in Fastboot. Nothing was written. Re-run and try the button again.'; exit 1
    }
    if ((Run 'RAM-boot TWRP' $Py @('tools\run_crumpet_fastboot.py','--bundle',$Bundle,'--adb',$Adb,'--execute','--log',"$Out\fastboot-run.json")) -ne 0) {
        Log 'RAM-TWRP did not come up. Nothing was written. Details are in ampinstall.log in the output folder.'; exit 1
    }
}
$null = Run 'A/B slot status (before)' $Adb @('-s',$Serial,'shell','sh /sbin/crumpet-bcb.sh status')
$active = ((& $Adb -s $Serial shell "sh /sbin/crumpet-active-slot.sh" 2>$null) -join '').Trim()
Log "Active slot: $active"
if ($active -notin @('a', 'b')) { Log "Can't read the active slot from RAM-TWRP (got '$active'). Nothing was written."; exit 1 }
if ($active -eq 'b' -and -not $OverwriteActiveSlot) {
    Log 'Slot B is the active slot: writing it would overwrite the working slot. Nothing was written. (-OverwriteActiveSlot goes ahead anyway; see the README.)'; exit 1
}

# ---------- 3. write the patched boot image to slot B ----------
Write-Host ''
Write-Host 'Ready to write the Root-ADB + speaker patch to slot B and switch to it.' -ForegroundColor Yellow
Write-Host 'Slot A and the bootchain are not touched.'
if ($active -eq 'b') { Write-Host 'WARNING: slot B is the slot the Echo runs from now. Slot A may not be a working fallback.' -ForegroundColor Red }
Read-Host 'Press Enter to write (or close this window to cancel)'
$code = Run 'Root-ADB + amp shim -> slot B' $Py @(
    'tools\patch_fireos_root_adb.py','--adb',$Adb,'--serial',$Serial,
    '--work',"$Out\rootadb",'--adb-public-key',$PubKey,
    '--slot','b','--skip-bootchain','--execute','--yes')
if (Test-Path "$Out\rootadb\events.jsonl") {
    Log "`n===== patch events ====="
    Get-Content "$Out\rootadb\events.jsonl" | Tee-Object -FilePath $Log -Append | Out-Host
}
if ($code -ne 0) {
    Log 'The patch tool reported a failure (it rolls itself back). Do NOT power-cycle yet - check ampinstall.log (attach it to a GitHub issue if you need help).'; exit 1
}

# ---------- 4. normal boot + check over Wi-Fi ----------
Write-Host ''
Write-Host 'Written. Now: unplug the USB data cable, unplug mains, plug mains back in (no button).' -ForegroundColor Yellow
Read-Host 'Press Enter once it is powered back up'
Log 'Waiting for the Echo on Wi-Fi (up to 3 minutes)...'
$ok = $false
for ($i = 0; $i -lt 36; $i++) {
    Start-Sleep -Seconds 5
    & $Adb connect $WifiDev 2>&1 | Out-Null
    $id = (& $Adb -s $WifiDev shell id 2>$null) -join ''
    if ($id -match 'uid=0') { $ok = $true; break }
}
if (-not $ok) {
    Log "No root ADB on $WifiDev after 3 minutes. Slot B may not have booted - after 7 failed tries it falls back to slot A by itself. Details are in ampinstall.log in the output folder."
    exit 1
}
Log 'Root ADB over Wi-Fi OK.'
Start-Sleep -Seconds 10
$null = Run 'Slot + services' $Adb @('-s',$WifiDev,'shell','getprop ro.boot.slot_suffix; getprop init.svc.rootadb_amp; getprop init.svc.rootadb_keeper')
$null = Run 'Amp shim log'    $Adb @('-s',$WifiDev,'shell','logcat -d -s rootadb-amp rootadb-keeper | tail -20')

# 1.5 s 880 Hz beep, -14 dBFS
$wav = "$Out\beep.wav"
$rate = 48000; $ch = 2; $amp = 6554; $n = 72000; $dataLen = $n * $ch * 2
$fs = [IO.File]::Create($wav); $bw = New-Object IO.BinaryWriter($fs)
$bw.Write([Text.Encoding]::ASCII.GetBytes('RIFF')); $bw.Write([int](36 + $dataLen))
$bw.Write([Text.Encoding]::ASCII.GetBytes('WAVEfmt ')); $bw.Write([int]16)
$bw.Write([int16]1); $bw.Write([int16]$ch); $bw.Write([int]$rate)
$bw.Write([int]($rate * $ch * 2)); $bw.Write([int16]($ch * 2)); $bw.Write([int16]16)
$bw.Write([Text.Encoding]::ASCII.GetBytes('data')); $bw.Write([int]$dataLen)
for ($i = 0; $i -lt $n; $i++) {
    $g = 1.0; if ($i -lt 2400) { $g = $i / 2400 } elseif ($i -gt ($n - 2400)) { $g = ($n - $i) / 2400 }
    $s = [int16]([math]::Round($amp * $g * [math]::Sin(2 * [math]::PI * 880 * $i / $rate)))
    $bw.Write($s); $bw.Write($s)
}
$bw.Close(); $fs.Close()
& $Adb -s $WifiDev push $wav /data/local/tmp/beep.wav 2>&1 | Out-Null

Write-Host ''
Read-Host 'Ear near the Echo, press Enter for the beep test'
& $Adb -s $WifiDev shell '/system/bin/tinyplay /data/local/tmp/beep.wav -D 0 -d 6 >/dev/null 2>&1' | Out-Null
$heard = Read-Host 'Did you hear the beep? (y/n)'
Log "===== you heard after reboot: $heard ====="

Log "`nDone. Log: $Log"
Write-Host "`nAll output saved to $Log" -ForegroundColor Green
