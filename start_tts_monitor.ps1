$ErrorActionPreference = "Stop"

$monitorScript = Join-Path $env:USERPROFILE ".codex\hooks\codex_tts_monitor.ps1"
$monitorStateDir = Join-Path $env:TEMP "codex-tts-monitor-state"
$monitorPidPath = Join-Path $monitorStateDir "monitor.pid"

New-Item -ItemType Directory -Force -Path $monitorStateDir | Out-Null

function Get-TtsMonitorProcesses {
    Get-CimInstance Win32_Process -Filter "name='powershell.exe'" |
        Where-Object { $_.CommandLine -like "*-File $monitorScript*" }
}

$existing = @(Get-TtsMonitorProcesses)
if ($existing.Count -gt 0) {
    [System.IO.File]::WriteAllText($monitorPidPath, ([string]$existing[0].ProcessId), [System.Text.Encoding]::UTF8)
    [System.Media.SystemSounds]::Asterisk.Play()
    exit 0
}

if (Test-Path -LiteralPath $monitorPidPath) {
    try {
        $monitorPid = [int]([System.IO.File]::ReadAllText($monitorPidPath).Trim())
        $process = Get-CimInstance Win32_Process -Filter "ProcessId = $monitorPid" -ErrorAction SilentlyContinue
        if ($process -and $process.CommandLine -like "*-File $monitorScript*") {
            [System.Media.SystemSounds]::Asterisk.Play()
            exit 0
        }
    } catch {
    }
}

Remove-Item -LiteralPath $monitorPidPath -Force -ErrorAction SilentlyContinue

Start-Process -FilePath "powershell" -WindowStyle Hidden -ArgumentList @(
    "-NoProfile",
    "-ExecutionPolicy", "Bypass",
    "-File", $monitorScript,
    "-AllSessions"
) | Out-Null

[System.Media.SystemSounds]::Asterisk.Play()
