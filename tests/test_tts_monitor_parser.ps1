$ErrorActionPreference = "Stop"

$script = Join-Path (Split-Path -Parent $PSScriptRoot) "codex_tts_monitor.ps1"
$fixture = Join-Path $env:TEMP ("codex-tts-monitor-fixture-" + [guid]::NewGuid().ToString() + ".jsonl")

try {
    if (-not (Test-Path -LiteralPath $script)) {
        throw "Monitor script not found: $script"
    }

    $lines = @(
        @{
            timestamp = "2026-05-25T15:00:00.000Z"
            type = "event_msg"
            payload = @{
                type = "user_message"
                message = "Do not speak user text."
            }
        },
        @{
            timestamp = "2026-05-25T15:00:01.000Z"
            type = "event_msg"
            payload = @{
                type = "agent_message"
                message = "Speak this intermediary message."
                phase = "commentary"
            }
        },
        @{
            timestamp = "2026-05-25T15:00:02.000Z"
            type = "response_item"
            payload = @{
                type = "function_call"
                name = "shell_command"
            }
        },
        @{
            timestamp = "2026-05-25T15:00:03.000Z"
            type = "event_msg"
            payload = @{
                type = "agent_message"
                message = @'
Before code.

```json
{ "enabled": true, "voice": "Microsoft David Desktop" }
```

After code.
'@
                phase = "final"
            }
        },
        @{
            timestamp = "2026-05-25T15:00:04.000Z"
            type = "event_msg"
            payload = @{
                type = "agent_message"
                message = "Speak this final message."
                phase = "final"
            }
        }
    )

    [System.IO.File]::WriteAllLines(
        $fixture,
        ($lines | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 20 }),
        [System.Text.Encoding]::UTF8
    )

    $actual = & powershell -NoProfile -ExecutionPolicy Bypass -File $script -ExtractMessagesFrom $fixture
    $expected = @(
        "Speak this intermediary message."
        "Before code. After code."
        "Speak this final message."
    )

    $actualArray = @($actual)
    if ($actualArray.Count -ne $expected.Count) {
        throw "Expected $($expected.Count) messages, got $($actualArray.Count): $($actualArray -join ' | ')"
    }

    for ($i = 0; $i -lt $expected.Count; $i++) {
        if ($actualArray[$i] -ne $expected[$i]) {
            throw "Message $i mismatch. Expected '$($expected[$i])', got '$($actualArray[$i])'."
        }
    }

    "PASS monitor parser"
} finally {
    Remove-Item -LiteralPath $fixture -Force -ErrorAction SilentlyContinue
}
