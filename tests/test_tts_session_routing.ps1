$ErrorActionPreference = "Stop"

$script = Join-Path (Split-Path -Parent $PSScriptRoot) "codex_tts_monitor.ps1"
$fixture = Join-Path $env:TEMP ("codex-tts-routing-fixture-" + [guid]::NewGuid().ToString() + ".jsonl")
$routesPath = Join-Path $env:TEMP ("codex-tts-routes-" + [guid]::NewGuid().ToString() + ".json")

try {
    $lines = @(
        @{
            timestamp = "2026-05-25T15:00:00.000Z"
            type = "session_meta"
            payload = @{
                id = "session-muted"
            }
        },
        @{
            timestamp = "2026-05-25T15:00:01.000Z"
            type = "event_msg"
            payload = @{
                type = "agent_message"
                message = "This should not be queued."
            }
        },
        @{
            timestamp = "2026-05-25T15:00:02.000Z"
            type = "session_meta"
            payload = @{
                id = "session-zira"
            }
        },
        @{
            timestamp = "2026-05-25T15:00:03.000Z"
            type = "event_msg"
            payload = @{
                type = "agent_message"
                message = "This should use Zira."
            }
        }
    )

    [System.IO.File]::WriteAllLines(
        $fixture,
        ($lines | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 20 }),
        [System.Text.Encoding]::UTF8
    )

    $routes = [ordered]@{
        default = [ordered]@{
            enabled = $true
            voice = "Microsoft David Desktop"
        }
        "session-muted" = [ordered]@{
            enabled = $false
        }
        "session-zira" = [ordered]@{
            enabled = $true
            voice = "Microsoft Zira Desktop"
        }
    }
    [System.IO.File]::WriteAllText(
        $routesPath,
        ($routes | ConvertTo-Json -Depth 20),
        [System.Text.Encoding]::UTF8
    )

    $actual = & powershell -NoProfile -ExecutionPolicy Bypass -File $script -ExtractQueueItemsFrom $fixture -RoutesPath $routesPath
    $items = @($actual | ForEach-Object { $_ | ConvertFrom-Json })

    if ($items.Count -ne 1) {
        throw "Expected 1 queued item, got $($items.Count): $($actual -join ' | ')"
    }

    if ($items[0].text -ne "This should use Zira.") {
        throw "Text mismatch: $($items[0].text)"
    }

    if ($items[0].sessionId -ne "session-zira") {
        throw "Session mismatch: $($items[0].sessionId)"
    }

    if ($items[0].voice -ne "Microsoft Zira Desktop") {
        throw "Voice mismatch: $($items[0].voice)"
    }

    "PASS session routing"
} finally {
    Remove-Item -LiteralPath $fixture -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $routesPath -Force -ErrorAction SilentlyContinue
}
