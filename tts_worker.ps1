param(
    [Parameter(Mandatory = $true)]
    [string]$QueueDir,

    [Parameter(Mandatory = $true)]
    [string]$StateDir
)

$ErrorActionPreference = "Stop"

function Get-IntEnv {
    param(
        [string]$Name,
        [int]$Default
    )

    $value = [Environment]::GetEnvironmentVariable($Name)
    if ([string]::IsNullOrWhiteSpace($value)) {
        return $Default
    }

    try {
        return [int]$value
    } catch {
        return $Default
    }
}

function Get-NextSpeechFile {
    if (-not (Test-Path -LiteralPath $QueueDir)) {
        return $null
    }

    $files = @()
    $files += Get-ChildItem -LiteralPath $QueueDir -Filter "*.json" -File -ErrorAction SilentlyContinue
    $files += Get-ChildItem -LiteralPath $QueueDir -Filter "*.txt" -File -ErrorAction SilentlyContinue

    return $files |
        Sort-Object LastWriteTimeUtc, Name |
        Select-Object -First 1
}

function Read-SpeechItem {
    param([System.IO.FileInfo]$File)

    $content = [System.IO.File]::ReadAllText($File.FullName, [System.Text.Encoding]::UTF8).Trim()
    if ([string]::IsNullOrWhiteSpace($content)) {
        return [pscustomobject]@{
            text = $null
            voice = $null
        }
    }

    if ($File.Extension -eq ".json") {
        try {
            $payload = $content | ConvertFrom-Json
            return [pscustomobject]@{
                text = [string]$payload.text
                voice = [string]$payload.voice
            }
        } catch {
            return [pscustomobject]@{
                text = $content
                voice = $null
            }
        }
    }

    return [pscustomobject]@{
        text = $content
        voice = $null
    }
}

New-Item -ItemType Directory -Force -Path $QueueDir | Out-Null
New-Item -ItemType Directory -Force -Path $StateDir | Out-Null

$pidPath = Join-Path $StateDir "worker.pid"
[System.IO.File]::WriteAllText($pidPath, $PID.ToString(), [System.Text.Encoding]::UTF8)

$idleLimitSeconds = Get-IntEnv -Name "CODEX_TTS_WORKER_IDLE_SECONDS" -Default 600
$lastWorkAt = Get-Date

try {
    Add-Type -AssemblyName System.Speech
    $synth = New-Object System.Speech.Synthesis.SpeechSynthesizer

    $defaultVoice = if ($env:CODEX_TTS_WINDOWS_VOICE) { $env:CODEX_TTS_WINDOWS_VOICE } else { "Microsoft David Desktop" }
    $currentVoice = $null
    try {
        $synth.SelectVoice($defaultVoice)
        $currentVoice = $defaultVoice
    } catch {
    }

    $synth.Rate = Get-IntEnv -Name "CODEX_TTS_WINDOWS_RATE" -Default 0
    $synth.Volume = Get-IntEnv -Name "CODEX_TTS_WINDOWS_VOLUME" -Default 100

    while ($true) {
        $file = Get-NextSpeechFile
        if ($null -eq $file) {
            if (((Get-Date) - $lastWorkAt).TotalSeconds -ge $idleLimitSeconds) {
                break
            }

            Start-Sleep -Milliseconds 75
            continue
        }

        $lastWorkAt = Get-Date
        $item = Read-SpeechItem -File $file
        Remove-Item -LiteralPath $file.FullName -Force -ErrorAction SilentlyContinue

        if ([string]::IsNullOrWhiteSpace($item.text)) {
            continue
        }

        if ($env:CODEX_TTS_TEST_NO_SPEAK -eq "1") {
            continue
        }

        $targetVoice = if ([string]::IsNullOrWhiteSpace($item.voice)) { $defaultVoice } else { $item.voice }
        if ($targetVoice -ne $currentVoice) {
            try {
                $synth.SelectVoice($targetVoice)
                $currentVoice = $targetVoice
            } catch {
                try {
                    $synth.SelectVoice($defaultVoice)
                    $currentVoice = $defaultVoice
                } catch {
                }
            }
        }

        $synth.Speak($item.text)
    }
} catch {
} finally {
    if ($synth) {
        $synth.Dispose()
    }

    try {
        if (Test-Path -LiteralPath $pidPath) {
            $recordedPid = [System.IO.File]::ReadAllText($pidPath).Trim()
            if ($recordedPid -eq $PID.ToString()) {
                Remove-Item -LiteralPath $pidPath -Force -ErrorAction SilentlyContinue
            }
        }
    } catch {
    }
}
