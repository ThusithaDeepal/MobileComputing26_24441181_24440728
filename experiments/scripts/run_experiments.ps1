<#
.SYNOPSIS
  Runs the benchmark on the Android emulator under several emulated network
  conditions and pulls the CSVs to experiments/results/raw/.

.DESCRIPTION
  For each network profile it:
    1. shapes the emulator network   (adb emu network speed / delay)
    2. starts the app with the benchmark settings as intent extras
    3. waits until the app writes results/LAST_DONE.txt
    4. pulls the new CSV
  At the end the emulator network is reset to full speed.

  Prerequisites: emulator running, release build installed, test set pushed,
  edge server running (docker start mc-edge).

.EXAMPLE
  powershell -File experiments/scripts/run_experiments.ps1
  powershell -File experiments/scripts/run_experiments.ps1 -Profiles wifi,3g -Reps 1 -MaxImages 10
#>
param(
    [string[]]$Profiles = @("wifi", "4g", "hspa", "3g", "edge"),
    [int]$Reps = 3,
    [int]$MaxImages = 0,            # 0 = profile default (fewer images on slow networks)
    [string]$Modes = "device,edge,cloud,auto",
    [string]$Models = "float,quant",
    [string]$Formats = "original,compressed",
    [int]$Warmup = 2,
    [int]$TimeoutMinutes = 180,
    # The edge server is reached via the laptop's LAN IP, NOT 10.0.2.2: the emulator's
    # 10.0.2.2 host alias bypasses its network shaping, so edge traffic would never
    # be slowed down. Default: auto-detected LAN IP.
    [string]$EdgeUrl = ""
)

$ErrorActionPreference = "Stop"
# "-File script.ps1 -Profiles wifi,3g" passes one string: split it
$Profiles = $Profiles | ForEach-Object { $_ -split "," } | ForEach-Object { $_.Trim() } | Where-Object { $_ }
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
$pkg = "lk.cmb.mcs4302.offload_classifier"
$remoteResults = "/sdcard/Android/data/$pkg/files/results"
$root = Resolve-Path "$PSScriptRoot\..\.."
$rawDir = Join-Path $root "experiments\results\raw"
New-Item -ItemType Directory -Force $rawDir | Out-Null

# Emulator network profiles. Speeds/delays are the emulator's presets:
#   speed: full | lte (58/173 Mbps) | hsdpa (5.76/13.98 Mbps) | umts (0.384/0.384 Mbps) | edge (0.118/0.237 Mbps)
#   delay: none | umts (35-200 ms) | edge (80-400 ms)
# The emulator applies speed/delay only to its MOBILE DATA link, so cellular
# profiles switch the emulator's Wi-Fi off (wifi = $false); "wifi" uses the
# emulator's Wi-Fi, i.e. the laptop's real connection.
# Slow profiles use fewer images so a run finishes in reasonable time.
$profileTable = @{
    "wifi" = @{ speed = "full";  delay = "none"; wifi = $true;  images = 100 }
    "4g"   = @{ speed = "lte";   delay = "none"; wifi = $false; images = 100 }
    "hspa" = @{ speed = "hsdpa"; delay = "umts"; wifi = $false; images = 50 }
    "3g"   = @{ speed = "umts";  delay = "umts"; wifi = $false; images = 20 }
    "edge" = @{ speed = "edge";  delay = "edge"; wifi = $false; images = 10 }
}

if (-not $EdgeUrl) {
    $ip = (Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -ne $null -and $_.NetAdapter.Status -eq "Up" } |
           Select-Object -First 1).IPv4Address.IPAddress
    if (-not $ip) { throw "Could not detect the laptop's LAN IP; pass -EdgeUrl http://<ip>:8000" }
    $EdgeUrl = "http://${ip}:8000"
}
Write-Host "Edge server URL for the emulator: $EdgeUrl"

function Invoke-Adb([string[]]$a) {
    # adb writes normal messages to stderr; in Windows PowerShell 5.1 that would
    # become a terminating error under "Stop", so relax it for this call only.
    $old = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try { & $adb @a 2>&1 | ForEach-Object { "$_" } | Out-String }
    finally { $ErrorActionPreference = $old }
}

if (-not ((& $adb devices) -match "emulator-\d+\s+device")) { throw "No emulator running." }

Write-Host "Waking the cloud server (Render free tier sleeps when idle)..."
try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 120 "https://mc-offload-cloud.onrender.com/health" | Out-Null }
catch { Write-Warning "Cloud server did not answer: $_" }
try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 10 "http://localhost:8000/health" | Out-Null }
catch { throw "Edge server is not running on localhost:8000 (docker start mc-edge)." }

try {
    foreach ($name in $Profiles) {
        $p = $profileTable[$name]
        if (-not $p) { throw "Unknown profile '$name'. Known: $($profileTable.Keys -join ', ')" }
        $images = if ($MaxImages -gt 0) { $MaxImages } else { $p.images }

        Write-Host "`n=== $name  (speed=$($p.speed), delay=$($p.delay), wifi=$($p.wifi), images=$images, reps=$Reps) ==="
        Invoke-Adb @("emu", "network", "speed", $p.speed) | Out-Null
        Invoke-Adb @("emu", "network", "delay", $p.delay) | Out-Null
        Invoke-Adb @("shell", "svc", "data", "enable") | Out-Null
        Invoke-Adb @("shell", "svc", "wifi", $(if ($p.wifi) { "enable" } else { "disable" })) | Out-Null
        Start-Sleep -Seconds 8   # let Android switch the default network

        Invoke-Adb @("shell", "rm", "-f", "$remoteResults/LAST_DONE.txt") | Out-Null
        Invoke-Adb @("shell", "am", "force-stop", $pkg) | Out-Null
        $extras = @("--es", "bench", "1", "--es", "network", $name, "--es", "modes", $Modes,
                    "--es", "models", $Models, "--es", "formats", $Formats,
                    "--es", "reps", "$Reps", "--es", "warmup", "$Warmup",
                    "--es", "max_images", "$images", "--es", "shuffle", "1",
                    "--es", "edge_url", $EdgeUrl)
        Invoke-Adb (@("shell", "am", "start", "-n", "$pkg/.MainActivity") + $extras) | Out-Null

        $start = Get-Date
        $done = ""
        while (-not $done) {
            Start-Sleep -Seconds 15
            $out = Invoke-Adb @("shell", "cat", "$remoteResults/LAST_DONE.txt")
            if ($out -match "^(finished|cancelled) ") { $done = $out.Trim() }
            $mins = [math]::Round(((Get-Date) - $start).TotalMinutes, 1)
            if (-not $done) { Write-Host "  running... $mins min" }
            if ($mins -gt $TimeoutMinutes) { throw "Timed out after $TimeoutMinutes minutes on '$name'." }
        }
        $csv = ($done -split " ", 2)[1]
        Invoke-Adb @("pull", $csv, $rawDir) | Out-Null
        Write-Host "  $done"
        Write-Host "  pulled $(Split-Path $csv -Leaf) to experiments/results/raw/"
    }
}
finally {
    Invoke-Adb @("emu", "network", "speed", "full") | Out-Null
    Invoke-Adb @("emu", "network", "delay", "none") | Out-Null
    Invoke-Adb @("shell", "svc", "wifi", "enable") | Out-Null
    Write-Host "`nEmulator network reset to full speed, Wi-Fi on."
}
Write-Host "Done. Analyse with:  python experiments/scripts/analyze.py"
