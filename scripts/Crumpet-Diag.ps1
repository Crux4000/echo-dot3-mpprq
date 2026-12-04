# Crumpet-Diag.ps1 - READ-ONLY health check after the bootchain unlock.
# Writes NOTHING to the Echo. RAM-boots TWRP, reads slot status, and verifies
# the installed bootchain matches this unit's generated patch (--ensure, plan only).
# Run from PowerShell:  powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\crumpet\Crumpet-Diag.ps1

$ErrorActionPreference = 'Continue'
$Repo   = 'C:\crumpet\twrp-upstream'
$Adb    = 'adb'
$Bundle = 'C:\crumpet\crumpet-twrp.bin'
$Serial = '0123456789ABCDEF'
$Stamp  = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$Out    = "C:\crumpet\diag-$Stamp"
$Log    = "$Out\diag.log"

# The PATH 'adb' is a function hardcoded to the network host - get rid of it for this run.
if (Test-Path Function:adb) { Remove-Item Function:adb }

New-Item -ItemType Directory -Path $Out -Force | Out-Null
# Output goes to the screen + log only (Out-Host), so Run returns JUST the exit code.
function Log($text) { $text | Tee-Object -FilePath $Log -Append | Out-Host }
function Run($label, $exe, [string[]]$argList) {
    Log "`n===== $label ====="
    & $exe @argList 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $Log -Append | Out-Host
    $code = $LASTEXITCODE
    Log "(exit code $code)"
    return $code
}

foreach ($p in @($Repo, $Adb, $Bundle)) {
    if (-not (Test-Path $p)) { Log "MISSING: $p - stopping."; exit 1 }
}
$Py = Join-Path $Repo '.venv\Scripts\python.exe'
if (-not (Test-Path $Py)) { $Py = 'python' }
Set-Location $Repo
Log "Crumpet read-only diagnostic $Stamp  (python: $Py)"

& $Adb kill-server 2>&1 | Out-Null
& $Adb start-server 2>&1 | Out-Null

# The bootchain check needs the keystone assembler in this Python; install it if missing.
& $Py -c "import keystone" 2>$null
if ($LASTEXITCODE -ne 0) {
    Log 'Installing keystone-engine into this Python (needed for the bootchain check)...'
    $null = Run 'pip install keystone-engine' $Py @('-m','pip','install','keystone-engine')
}

# Skip the Fastboot step if RAM-TWRP is still running from a previous run.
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
        Log 'Fastboot check failed - Dot not in Fastboot. Nothing was written. Re-run the script and try the button again.'; exit 1
    }
    if ((Run 'RAM-boot TWRP' $Py @('tools\run_crumpet_fastboot.py','--bundle',$Bundle,'--adb',$Adb,'--execute','--log',"$Out\fastboot-run.json")) -ne 0) {
        Log 'RAM TWRP did not come up. Nothing was written. Send me diag.log.'; exit 1
    }
}

$null = Run 'adb state'          $Adb @('-s',$Serial,'get-state')
$null = Run 'Active slot'        $Adb @('-s',$Serial,'shell','sh /sbin/crumpet-active-slot.sh')
$null = Run 'A/B slot status'    $Adb @('-s',$Serial,'shell','sh /sbin/crumpet-bcb.sh status')
$null = Run 'MTD layout'         $Adb @('-s',$Serial,'shell','cat /proc/mtd')
$null = Run 'Boot A header'      $Adb @('-s',$Serial,'shell','dd if=/dev/crumpet/mtd/boot_a bs=64 count=1 2>/dev/null | od -c | head -4')
$null = Run 'Boot B header'      $Adb @('-s',$Serial,'shell','dd if=/dev/crumpet/mtd/boot_b bs=64 count=1 2>/dev/null | od -c | head -4')

# Plan-only: no --execute, so this reads NAND and compares - zero writes.
$null = Run 'Bootchain verify (--ensure, plan only, NO writes)' $Py @('tools\install_bootchain.py','--adb',$Adb,'--work',"$Out\bootchain-verify",'--dummy-meid','--ensure')
if (Test-Path "$Out\bootchain-verify\events.jsonl") {
    Log "`n===== bootchain events ====="
    Get-Content "$Out\bootchain-verify\events.jsonl" | Tee-Object -FilePath $Log -Append
}

Log "`nDone. Nothing was written to the Echo. You can unplug it."
Log "Send me: $Log"
Write-Host "`nAll output saved to $Log" -ForegroundColor Green
