$ErrorActionPreference = "Stop"

$monitor = Join-Path (Split-Path -Parent $PSScriptRoot) "codex_tts_monitor.ps1"
$stateDir = Join-Path $env:TEMP ("codex-tts-stale-worker-state-" + [guid]::NewGuid().ToString())

try {
    New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
    [System.IO.File]::WriteAllText(
        (Join-Path $stateDir "worker.pid"),
        $PID.ToString(),
        [System.Text.Encoding]::UTF8
    )

    $result = & powershell -NoProfile -ExecutionPolicy Bypass -File $monitor -CheckWorkerRunningStateDir $stateDir
    if ($result -ne "False") {
        throw "Expected stale non-worker PID to be false, got: $result"
    }

    "PASS stale worker pid"
} finally {
    Remove-Item -LiteralPath $stateDir -Recurse -Force -ErrorAction SilentlyContinue
}
