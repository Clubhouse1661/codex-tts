param(
    [string]$SessionPath,
    [switch]$AllSessions,
    [string]$ExtractMessagesFrom,
    [string]$ExtractQueueItemsFrom,
    [string]$CheckWorkerRunningStateDir,
    [string]$RoutesPath = (Join-Path $env:USERPROFILE ".codex\hooks\tts_routes.json"),
    [switch]$Stop,
    [int]$PollMilliseconds = 250
)

$ErrorActionPreference = "Stop"

$codexHome = Join-Path $env:USERPROFILE ".codex"
$monitorStateDir = Join-Path $env:TEMP "codex-tts-monitor-state"
$monitorPidPath = Join-Path $monitorStateDir "monitor.pid"
$monitorOffsetsPath = Join-Path $monitorStateDir "offsets.json"
$queueDir = Join-Path $env:TEMP "codex-tts-queue"
$ttsStateDir = Join-Path $env:TEMP "codex-tts-state"
$defaultVoice = "Microsoft David Desktop"

function Convert-DisplayText {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $null
    }

    $clean = $Text.Trim()
    $clean = [regex]::Replace($clean, '(?s)```.*?```', ' ')
    $clean = [regex]::Replace($clean, '\[([^\]]+)\]\((?:<[^>]+>|[^)]+)\)', '$1')
    $clean = [regex]::Replace($clean, '\s+', ' ').Trim()

    if ([string]::IsNullOrWhiteSpace($clean)) {
        return $null
    }

    return $clean
}

function Get-AgentMessagesFromLine {
    param([string]$Line)

    if ([string]::IsNullOrWhiteSpace($Line)) {
        return @()
    }

    try {
        $entry = $Line | ConvertFrom-Json
    } catch {
        return @()
    }

    if ($entry.type -ne "event_msg") {
        return @()
    }

    if ($entry.payload.type -ne "agent_message") {
        return @()
    }

    $message = Convert-DisplayText -Text $entry.payload.message
    if (-not $message) {
        return @()
    }

    return @($message)
}

function Get-JsonProperty {
    param(
        [object]$Object,
        [string]$Name
    )

    if ($null -eq $Object) {
        return $null
    }

    foreach ($property in $Object.PSObject.Properties) {
        if ($property.Name -eq $Name) {
            return $property.Value
        }
    }

    return $null
}

function New-DefaultRoutes {
    return [pscustomobject]@{
        default = [pscustomobject]@{
            enabled = $true
            voice = $defaultVoice
        }
    }
}

function Ensure-RoutesFile {
    if (Test-Path -LiteralPath $RoutesPath) {
        return
    }

    $parent = Split-Path -Parent $RoutesPath
    if ($parent) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }

    [System.IO.File]::WriteAllText(
        $RoutesPath,
        (New-DefaultRoutes | ConvertTo-Json -Depth 20),
        [System.Text.Encoding]::UTF8
    )
}

function Read-TtsRoutes {
    try {
        Ensure-RoutesFile
        $json = [System.IO.File]::ReadAllText($RoutesPath, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($json)) {
            return New-DefaultRoutes
        }

        return $json | ConvertFrom-Json
    } catch {
        return New-DefaultRoutes
    }
}

function Get-SessionIdFromEntry {
    param([object]$Entry)

    if ($Entry.type -ne "session_meta") {
        return $null
    }

    $sessionId = Get-JsonProperty -Object $Entry.payload -Name "id"
    if ([string]::IsNullOrWhiteSpace($sessionId)) {
        return $null
    }

    return [string]$sessionId
}

function Get-SessionIdFromFile {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return $null
    }

    $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    $reader = [System.IO.StreamReader]::new($stream, [System.Text.Encoding]::UTF8)
    try {
        while (($line = $reader.ReadLine()) -ne $null) {
            if ([string]::IsNullOrWhiteSpace($line)) {
                continue
            }

            try {
                $entry = $line | ConvertFrom-Json
            } catch {
                continue
            }

            $sessionId = Get-SessionIdFromEntry -Entry $entry
            if ($sessionId) {
                return $sessionId
            }
        }
    } finally {
        $reader.Dispose()
        $stream.Dispose()
    }

    return $null
}

function Get-RouteForSession {
    param(
        [object]$Routes,
        [string]$SessionId
    )

    $enabled = $true
    $voice = $defaultVoice

    $defaultRoute = Get-JsonProperty -Object $Routes -Name "default"
    if ($defaultRoute) {
        $defaultEnabled = Get-JsonProperty -Object $defaultRoute -Name "enabled"
        if ($null -ne $defaultEnabled) {
            $enabled = [bool]$defaultEnabled
        }

        $defaultRouteVoice = Get-JsonProperty -Object $defaultRoute -Name "voice"
        if (-not [string]::IsNullOrWhiteSpace($defaultRouteVoice)) {
            $voice = [string]$defaultRouteVoice
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($SessionId)) {
        $sessionRoute = Get-JsonProperty -Object $Routes -Name $SessionId
        if ($sessionRoute) {
            $sessionEnabled = Get-JsonProperty -Object $sessionRoute -Name "enabled"
            if ($null -ne $sessionEnabled) {
                $enabled = [bool]$sessionEnabled
            }

            $sessionVoice = Get-JsonProperty -Object $sessionRoute -Name "voice"
            if (-not [string]::IsNullOrWhiteSpace($sessionVoice)) {
                $voice = [string]$sessionVoice
            }
        }
    }

    return [pscustomobject]@{
        enabled = $enabled
        voice = $voice
    }
}

function Get-AgentMessageFromEntry {
    param([object]$Entry)

    if ($Entry.type -ne "event_msg") {
        return $null
    }

    if ($Entry.payload.type -ne "agent_message") {
        return $null
    }

    return Convert-DisplayText -Text $Entry.payload.message
}

function Get-SpeechQueueItemsFromFile {
    param([string]$Path)

    $items = New-Object System.Collections.Generic.List[object]
    $sessionId = $null
    $reader = [System.IO.StreamReader]::new($Path, [System.Text.Encoding]::UTF8)
    try {
        while (($line = $reader.ReadLine()) -ne $null) {
            if ([string]::IsNullOrWhiteSpace($line)) {
                continue
            }

            try {
                $entry = $line | ConvertFrom-Json
            } catch {
                continue
            }

            $nextSessionId = Get-SessionIdFromEntry -Entry $entry
            if ($nextSessionId) {
                $sessionId = $nextSessionId
                continue
            }

            $message = Get-AgentMessageFromEntry -Entry $entry
            if (-not $message) {
                continue
            }

            $route = Get-RouteForSession -Routes (Read-TtsRoutes) -SessionId $sessionId
            if (-not $route.enabled) {
                continue
            }

            $items.Add([pscustomobject]@{
                text = $message
                sessionId = $sessionId
                voice = $route.voice
            })
        }
    } finally {
        $reader.Dispose()
    }

    return $items
}

function Get-AgentMessagesFromFile {
    param([string]$Path)

    $messages = New-Object System.Collections.Generic.List[string]
    $reader = [System.IO.StreamReader]::new($Path, [System.Text.Encoding]::UTF8)
    try {
        while (($line = $reader.ReadLine()) -ne $null) {
            foreach ($message in Get-AgentMessagesFromLine -Line $line) {
                $messages.Add($message)
            }
        }
    } finally {
        $reader.Dispose()
    }

    return $messages
}

function Get-LatestSessionPath {
    $sessionsDir = Join-Path $codexHome "sessions"
    $latest = Get-ChildItem -LiteralPath $sessionsDir -Recurse -File -Filter "*.jsonl" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTimeUtc -Descending |
        Select-Object -First 1

    if ($latest) {
        return $latest.FullName
    }

    return $null
}

function Get-MonitoredSessionPaths {
    if ($SessionPath) {
        return @(Resolve-Path -LiteralPath $SessionPath | ForEach-Object { $_.Path })
    }

    if ($AllSessions) {
        return @(Get-ChildItem -LiteralPath (Join-Path $codexHome "sessions") -Recurse -File -Filter "*.jsonl" -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty FullName)
    }

    $latest = Get-LatestSessionPath
    if ($latest) {
        return @($latest)
    }

    return @()
}

function Read-Offsets {
    if (-not (Test-Path -LiteralPath $monitorOffsetsPath)) {
        return @{}
    }

    try {
        $json = [System.IO.File]::ReadAllText($monitorOffsetsPath, [System.Text.Encoding]::UTF8)
        $data = $json | ConvertFrom-Json
        $offsets = @{}
        foreach ($property in $data.PSObject.Properties) {
            $offsets[$property.Name] = [int64]$property.Value
        }
        return $offsets
    } catch {
        return @{}
    }
}

function Write-Offsets {
    param([hashtable]$Offsets)

    New-Item -ItemType Directory -Force -Path $monitorStateDir | Out-Null
    $object = [ordered]@{}
    foreach ($key in $Offsets.Keys) {
        $object[$key] = $Offsets[$key]
    }

    [System.IO.File]::WriteAllText(
        $monitorOffsetsPath,
        ($object | ConvertTo-Json -Compress),
        [System.Text.Encoding]::UTF8
    )
}

function Add-SpeechToQueue {
    param(
        [string]$Text,
        [string]$SessionId,
        [string]$Voice
    )

    New-Item -ItemType Directory -Force -Path $queueDir | Out-Null
    New-Item -ItemType Directory -Force -Path $ttsStateDir | Out-Null

    $name = "{0:yyyyMMddHHmmssfff}-{1}" -f [DateTime]::UtcNow, [guid]::NewGuid().ToString()
    $tempPath = Join-Path $queueDir "$name.tmp"
    $queuePath = Join-Path $queueDir "$name.json"
    $payload = [ordered]@{
        text = $Text
        sessionId = $SessionId
        voice = $Voice
    }
    [System.IO.File]::WriteAllText($tempPath, ($payload | ConvertTo-Json -Compress), [System.Text.Encoding]::UTF8)
    Move-Item -LiteralPath $tempPath -Destination $queuePath -Force
}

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

function Test-TtsWorkerRunning {
    param([string]$StateDir = $ttsStateDir)

    $pidPath = Join-Path $StateDir "worker.pid"
    if (-not (Test-Path -LiteralPath $pidPath)) {
        return $false
    }

    try {
        $workerPid = [int]([System.IO.File]::ReadAllText($pidPath).Trim())
        $running = Test-TtsWorkerProcess -ProcessId $workerPid
        if (-not $running) {
            Remove-Item -LiteralPath $pidPath -Force -ErrorAction SilentlyContinue
        }

        return $running
    } catch {
        Remove-Item -LiteralPath $pidPath -Force -ErrorAction SilentlyContinue
        return $false
    }
}

function Start-TtsWorkerIfNeeded {
    if (Test-TtsWorkerRunning) {
        return
    }

    $workerScript = Join-Path $codexHome "hooks\tts_worker.ps1"
    if (-not (Test-Path -LiteralPath $workerScript)) {
        return
    }

    Start-Process -FilePath "powershell" -WindowStyle Hidden -ArgumentList @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", $workerScript,
        "-QueueDir", $queueDir,
        "-StateDir", $ttsStateDir
    ) | Out-Null
}

function Stop-Monitor {
    if (-not (Test-Path -LiteralPath $monitorPidPath)) {
        return
    }

    try {
        $monitorPid = [int]([System.IO.File]::ReadAllText($monitorPidPath).Trim())
        if ($monitorPid -ne $PID) {
            Stop-Process -Id $monitorPid -Force -ErrorAction SilentlyContinue
        }
    } catch {
    }

    Remove-Item -LiteralPath $monitorPidPath -Force -ErrorAction SilentlyContinue
}

if ($ExtractMessagesFrom) {
    foreach ($message in Get-AgentMessagesFromFile -Path $ExtractMessagesFrom) {
        $message
    }
    exit 0
}

if ($ExtractQueueItemsFrom) {
    foreach ($item in Get-SpeechQueueItemsFromFile -Path $ExtractQueueItemsFrom) {
        $item | ConvertTo-Json -Compress
    }
    exit 0
}

if ($CheckWorkerRunningStateDir) {
    (Test-TtsWorkerRunning -StateDir $CheckWorkerRunningStateDir).ToString()
    exit 0
}

if ($Stop) {
    Stop-Monitor
    exit 0
}

New-Item -ItemType Directory -Force -Path $monitorStateDir | Out-Null
[System.IO.File]::WriteAllText($monitorPidPath, $PID.ToString(), [System.Text.Encoding]::UTF8)

$offsets = Read-Offsets
$sessionIds = @{}
foreach ($path in Get-MonitoredSessionPaths) {
    if (-not $offsets.ContainsKey($path)) {
        $offsets[$path] = (Get-Item -LiteralPath $path).Length
    }
    $sessionIds[$path] = Get-SessionIdFromFile -Path $path
}
Write-Offsets -Offsets $offsets

try {
    while ($true) {
        $routes = Read-TtsRoutes
        foreach ($path in Get-MonitoredSessionPaths) {
            if (-not (Test-Path -LiteralPath $path)) {
                continue
            }

            $file = Get-Item -LiteralPath $path
            if (-not $sessionIds.ContainsKey($path)) {
                $sessionIds[$path] = Get-SessionIdFromFile -Path $path
            }

            $offset = if ($offsets.ContainsKey($path)) { [int64]$offsets[$path] } else { $file.Length }
            if ($file.Length -lt $offset) {
                $offset = 0
            }

            if ($file.Length -eq $offset) {
                $offsets[$path] = $offset
                continue
            }

            $stream = [System.IO.File]::Open($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            try {
                $stream.Seek($offset, [System.IO.SeekOrigin]::Begin) | Out-Null
                $reader = [System.IO.StreamReader]::new($stream, [System.Text.Encoding]::UTF8)
                try {
                    $sessionId = $sessionIds[$path]
                    while (($line = $reader.ReadLine()) -ne $null) {
                        if ([string]::IsNullOrWhiteSpace($line)) {
                            continue
                        }

                        try {
                            $entry = $line | ConvertFrom-Json
                        } catch {
                            continue
                        }

                        $nextSessionId = Get-SessionIdFromEntry -Entry $entry
                        if ($nextSessionId) {
                            $sessionId = $nextSessionId
                            $sessionIds[$path] = $nextSessionId
                            continue
                        }

                        $message = Get-AgentMessageFromEntry -Entry $entry
                        if ($message) {
                            $route = Get-RouteForSession -Routes $routes -SessionId $sessionId
                            if (-not $route.enabled) {
                                continue
                            }

                            Add-SpeechToQueue -Text $message -SessionId $sessionId -Voice $route.voice
                            Start-TtsWorkerIfNeeded
                        }
                    }
                    $offsets[$path] = $stream.Position
                } finally {
                    $reader.Dispose()
                }
            } finally {
                $stream.Dispose()
            }
        }

        Write-Offsets -Offsets $offsets
        Start-Sleep -Milliseconds $PollMilliseconds
    }
} finally {
    try {
        if (Test-Path -LiteralPath $monitorPidPath) {
            $recordedPid = [System.IO.File]::ReadAllText($monitorPidPath).Trim()
            if ($recordedPid -eq $PID.ToString()) {
                Remove-Item -LiteralPath $monitorPidPath -Force -ErrorAction SilentlyContinue
            }
        }
    } catch {
    }
}
