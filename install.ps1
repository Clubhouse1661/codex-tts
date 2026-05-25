$ErrorActionPreference = "Stop"

$sourceDir = $PSScriptRoot
$hooksDir = Join-Path $env:USERPROFILE ".codex\hooks"
$testsDir = Join-Path $hooksDir "tests"

New-Item -ItemType Directory -Force -Path $hooksDir | Out-Null
New-Item -ItemType Directory -Force -Path $testsDir | Out-Null

$rootFiles = @(
    "codex_tts_monitor.ps1",
    "tts_worker.ps1",
    "tts_routes_gui.ps1",
    "tts_routes_gui_launcher.vbs",
    "start_tts_monitor.ps1",
    "stop_tts_monitor.ps1",
    "stop_tts.ps1"
)

foreach ($file in $rootFiles) {
    Copy-Item -LiteralPath (Join-Path $sourceDir $file) -Destination (Join-Path $hooksDir $file) -Force
}

Get-ChildItem -LiteralPath (Join-Path $sourceDir "tests") -Filter "test_tts_*.ps1" -File |
    ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $testsDir $_.Name) -Force }

$routesPath = Join-Path $hooksDir "tts_routes.json"
if (-not (Test-Path -LiteralPath $routesPath)) {
    Copy-Item -LiteralPath (Join-Path $sourceDir "tts_routes.example.json") -Destination $routesPath -Force
}

& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $hooksDir "tts_routes_gui.ps1") -CreateShortcut | Out-Null

"Installed Codex TTS to $hooksDir"
