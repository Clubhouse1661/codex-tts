$ErrorActionPreference = "Stop"

$worker = Join-Path (Split-Path -Parent $PSScriptRoot) "tts_worker.ps1"
$queueDir = Join-Path $env:TEMP ("codex-tts-worker-queue-" + [guid]::NewGuid().ToString())
$stateDir = Join-Path $env:TEMP ("codex-tts-worker-state-" + [guid]::NewGuid().ToString())

try {
    New-Item -ItemType Directory -Force -Path $queueDir | Out-Null
    New-Item -ItemType Directory -Force -Path $stateDir | Out-Null

    $payload = [ordered]@{
        text = "JSON queue item."
        sessionId = "session-zira"
        voice = "Microsoft Zira Desktop"
    }
    [System.IO.File]::WriteAllText(
        (Join-Path $queueDir "001.json"),
        ($payload | ConvertTo-Json -Compress),
        [System.Text.Encoding]::UTF8
    )
    [System.IO.File]::WriteAllText(
        (Join-Path $queueDir "002.txt"),
        "Plain text queue item.",
        [System.Text.Encoding]::UTF8
    )

    $env:CODEX_TTS_TEST_NO_SPEAK = "1"
    $env:CODEX_TTS_WORKER_IDLE_SECONDS = "1"
    & powershell -NoProfile -ExecutionPolicy Bypass -File $worker -QueueDir $queueDir -StateDir $stateDir

    $remaining = @(Get-ChildItem -LiteralPath $queueDir -File -ErrorAction SilentlyContinue)
    if ($remaining.Count -ne 0) {
        throw "Expected worker to consume all queue files, found $($remaining.Count)."
    }

    "PASS worker json queue"
} finally {
    Remove-Item Env:\CODEX_TTS_TEST_NO_SPEAK -ErrorAction SilentlyContinue
    Remove-Item Env:\CODEX_TTS_WORKER_IDLE_SECONDS -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $queueDir -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $stateDir -Recurse -Force -ErrorAction SilentlyContinue
}
