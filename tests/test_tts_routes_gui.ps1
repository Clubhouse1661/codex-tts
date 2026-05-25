$ErrorActionPreference = "Stop"

$gui = Join-Path (Split-Path -Parent $PSScriptRoot) "tts_routes_gui.ps1"
$sessionsRoot = Join-Path $env:TEMP ("codex-tts-gui-sessions-" + [guid]::NewGuid().ToString())
$routesPath = Join-Path $env:TEMP ("codex-tts-gui-routes-" + [guid]::NewGuid().ToString() + ".json")
$sessionIndexPath = Join-Path $env:TEMP ("codex-tts-gui-session-index-" + [guid]::NewGuid().ToString() + ".jsonl")

try {
    $sessionDir = Join-Path $sessionsRoot "2026\05\25"
    New-Item -ItemType Directory -Force -Path $sessionDir | Out-Null

    $sessionPath = Join-Path $sessionDir "rollout-2026-05-25T10-00-00-session-one.jsonl"
    $lines = @(
        @{
            timestamp = "2026-05-25T15:00:00.000Z"
            type = "session_meta"
            payload = @{
                id = "session-one"
                cwd = "C:\Work\Project One"
                originator = "Codex Desktop"
            }
        },
        @{
            timestamp = "2026-05-25T15:00:01.000Z"
            type = "event_msg"
            payload = @{
                type = "agent_message"
                message = "Hello."
            }
        }
    )
    [System.IO.File]::WriteAllLines(
        $sessionPath,
        ($lines | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 20 }),
        [System.Text.Encoding]::UTF8
    )

    $routes = [ordered]@{
        default = [ordered]@{
            enabled = $true
            voice = "Microsoft David Desktop"
        }
        "session-one" = [ordered]@{
            enabled = $false
            voice = "Microsoft Zira Desktop"
        }
    }
    [System.IO.File]::WriteAllText(
        $routesPath,
        ($routes | ConvertTo-Json -Depth 20),
        [System.Text.Encoding]::UTF8
    )

    $indexLines = @(
        @{
            id = "session-one"
            thread_name = "Old Title"
            updated_at = "2026-05-25T14:00:00Z"
        },
        @{
            id = "session-one"
            thread_name = "Current Title"
            updated_at = "2026-05-25T15:00:00Z"
        }
    )
    [System.IO.File]::WriteAllLines(
        $sessionIndexPath,
        ($indexLines | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 20 }),
        [System.Text.Encoding]::UTF8
    )

    $json = & powershell -NoProfile -ExecutionPolicy Bypass -File $gui -ListModelJson -SessionsRoot $sessionsRoot -RoutesPath $routesPath -SessionIndexPath $sessionIndexPath
    $model = $json | ConvertFrom-Json

    if ($model.default.enabled -ne $true) {
        throw "Default enabled mismatch."
    }

    if ($model.sessions.Count -ne 1) {
        throw "Expected one session, got $($model.sessions.Count)."
    }

    $session = $model.sessions[0]
    if ($session.sessionId -ne "session-one") {
        throw "Session id mismatch: $($session.sessionId)"
    }

    if ($session.enabled -ne $false) {
        throw "Session enabled route mismatch."
    }

    if ($session.voice -ne "Microsoft Zira Desktop") {
        throw "Session voice route mismatch: $($session.voice)"
    }

    if ($session.PSObject.Properties.Name -contains "hasOverride") {
        throw "Session rows should not expose an Override flag."
    }

    if ($session.workspace -ne "Project One") {
        throw "Workspace label mismatch: $($session.workspace)"
    }

    if ($session.title -ne "Current Title") {
        throw "Title mismatch: $($session.title)"
    }

    "PASS routes gui model"
} finally {
    Remove-Item -LiteralPath $sessionsRoot -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $routesPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $sessionIndexPath -Force -ErrorAction SilentlyContinue
}
