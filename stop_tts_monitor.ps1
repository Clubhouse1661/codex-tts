$ErrorActionPreference = "SilentlyContinue"

$monitorStateDir = Join-Path $env:TEMP "codex-tts-monitor-state"
$monitorPidPath = Join-Path $monitorStateDir "monitor.pid"
$monitorScript = Join-Path $env:USERPROFILE ".codex\hooks\codex_tts_monitor.ps1"

Get-CimInstance Win32_Process -Filter "name='powershell.exe'" |
    Where-Object { $_.CommandLine -like "*-File $monitorScript*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

Remove-Item -LiteralPath $monitorPidPath -Force -ErrorAction SilentlyContinue

[System.Media.SystemSounds]::Asterisk.Play()
