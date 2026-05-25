$ErrorActionPreference = "Stop"

$tests = @(
    "test_tts_monitor_parser.ps1",
    "test_tts_routes_gui.ps1",
    "test_tts_session_routing.ps1",
    "test_tts_stale_worker_pid.ps1",
    "test_tts_worker_json_queue.ps1"
)

foreach ($test in $tests) {
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "tests\$test")
}

"PASS all tests"
