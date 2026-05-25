$ErrorActionPreference = "SilentlyContinue"

$queueDir = if ($env:CODEX_TTS_QUEUE_DIR) {
    $env:CODEX_TTS_QUEUE_DIR
} else {
    Join-Path $env:TEMP "codex-tts-queue"
}

$stateDir = if ($env:CODEX_TTS_STATE_DIR) {
    $env:CODEX_TTS_STATE_DIR
} else {
    Join-Path $env:TEMP "codex-tts-state"
}

$pidPath = Join-Path $stateDir "worker.pid"
$workerScript = Join-Path $env:USERPROFILE ".codex\hooks\tts_worker.ps1"

function Test-TtsWorkerProcess {
    param([int]$ProcessId)

    try {
        $process = Get-CimInstance Win32_Process -Filter "ProcessId = $ProcessId" -ErrorAction SilentlyContinue
        if (-not $process) {
            return $false
        }

        return $process.CommandLine -like "*tts_worker.ps1*"
    } catch {
        return $false
    }
}

if (Test-Path -LiteralPath $pidPath) {
    try {
        $workerPid = [int]([System.IO.File]::ReadAllText($pidPath).Trim())
        if (Test-TtsWorkerProcess -ProcessId $workerPid) {
            Stop-Process -Id $workerPid -Force
        }
    } catch {
    }

    Remove-Item -LiteralPath $pidPath -Force
}

Get-CimInstance Win32_Process -Filter "name='powershell.exe'" |
    Where-Object { $_.CommandLine -like "*-File $workerScript*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

if (Test-Path -LiteralPath $queueDir) {
    Get-ChildItem -LiteralPath $queueDir -Filter "*.json" -File | Remove-Item -Force
    Get-ChildItem -LiteralPath $queueDir -Filter "*.txt" -File | Remove-Item -Force
    Get-ChildItem -LiteralPath $queueDir -Filter "*.tmp" -File | Remove-Item -Force
}

[System.Media.SystemSounds]::Asterisk.Play()
