param(
    [switch]$ListModelJson,
    [switch]$CreateShortcut,
    [string]$RoutesPath = (Join-Path $env:USERPROFILE ".codex\hooks\tts_routes.json"),
    [string]$SessionsRoot = (Join-Path $env:USERPROFILE ".codex\sessions"),
    [string]$SessionIndexPath = (Join-Path $env:USERPROFILE ".codex\session_index.jsonl"),
    [int]$MaxSessions = 100
)

$ErrorActionPreference = "Stop"

$script:DefaultVoice = "Microsoft David Desktop"
$script:CodexHome = Join-Path $env:USERPROFILE ".codex"
$script:HooksDir = Join-Path $script:CodexHome "hooks"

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
            voice = $script:DefaultVoice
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

function Get-InstalledVoiceNames {
    try {
        Add-Type -AssemblyName System.Speech
        $synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
        try {
            return @($synth.GetInstalledVoices() | ForEach-Object { $_.VoiceInfo.Name })
        } finally {
            $synth.Dispose()
        }
    } catch {
        return @($script:DefaultVoice)
    }
}

function Read-SessionMeta {
    param([string]$Path)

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

            if ($entry.type -ne "session_meta") {
                continue
            }

            $id = Get-JsonProperty -Object $entry.payload -Name "id"
            if ([string]::IsNullOrWhiteSpace($id)) {
                continue
            }

            return [pscustomobject]@{
                sessionId = [string]$id
                cwd = [string](Get-JsonProperty -Object $entry.payload -Name "cwd")
                timestamp = [string](Get-JsonProperty -Object $entry.payload -Name "timestamp")
                originator = [string](Get-JsonProperty -Object $entry.payload -Name "originator")
            }
        }
    } finally {
        $reader.Dispose()
        $stream.Dispose()
    }

    return $null
}

function Get-WorkspaceLabel {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return ""
    }

    try {
        return Split-Path -Leaf $Path
    } catch {
        return $Path
    }
}

function Read-SessionTitles {
    $titles = @{}

    if (-not (Test-Path -LiteralPath $SessionIndexPath)) {
        return $titles
    }

    $reader = [System.IO.StreamReader]::new($SessionIndexPath, [System.Text.Encoding]::UTF8)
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

            if ([string]::IsNullOrWhiteSpace($entry.id) -or [string]::IsNullOrWhiteSpace($entry.thread_name)) {
                continue
            }

            $titles[[string]$entry.id] = [string]$entry.thread_name
        }
    } finally {
        $reader.Dispose()
    }

    return $titles
}

function Get-RouteForSession {
    param(
        [object]$Routes,
        [string]$SessionId
    )

    $defaultRoute = Get-JsonProperty -Object $Routes -Name "default"
    $enabled = $true
    $voice = $script:DefaultVoice

    if ($defaultRoute) {
        $defaultEnabled = Get-JsonProperty -Object $defaultRoute -Name "enabled"
        if ($null -ne $defaultEnabled) {
            $enabled = [bool]$defaultEnabled
        }

        $defaultVoice = Get-JsonProperty -Object $defaultRoute -Name "voice"
        if (-not [string]::IsNullOrWhiteSpace($defaultVoice)) {
            $voice = [string]$defaultVoice
        }
    }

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

    return [pscustomobject]@{
        enabled = $enabled
        voice = $voice
    }
}

function Get-RoutesGuiModel {
    $routes = Read-TtsRoutes
    $voices = Get-InstalledVoiceNames
    $titles = Read-SessionTitles
    $defaultRoute = Get-RouteForSession -Routes $routes -SessionId $null
    $sessions = New-Object System.Collections.Generic.List[object]

    if (Test-Path -LiteralPath $SessionsRoot) {
        $files = Get-ChildItem -LiteralPath $SessionsRoot -Recurse -File -Filter "*.jsonl" -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTimeUtc -Descending |
            Select-Object -First $MaxSessions

        foreach ($file in $files) {
            try {
                $meta = Read-SessionMeta -Path $file.FullName
            } catch {
                continue
            }

            if (-not $meta) {
                continue
            }

            $route = Get-RouteForSession -Routes $routes -SessionId $meta.sessionId
            $title = if ($titles.ContainsKey($meta.sessionId)) { $titles[$meta.sessionId] } else { "" }
            $sessions.Add([pscustomobject]@{
                sessionId = $meta.sessionId
                title = $title
                workspace = Get-WorkspaceLabel -Path $meta.cwd
                cwd = $meta.cwd
                lastWriteTime = $file.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss")
                enabled = $route.enabled
                voice = $route.voice
                path = $file.FullName
            })
        }
    }

    return [pscustomobject]@{
        "default" = [pscustomobject]@{
            enabled = $defaultRoute.enabled
            voice = $defaultRoute.voice
        }
        voices = $voices
        sessions = @($sessions.ToArray())
    }
}

function Save-RoutesFromRows {
    param(
        [bool]$DefaultEnabled,
        [string]$DefaultVoice,
        [System.Collections.IEnumerable]$Rows
    )

    $existing = Read-TtsRoutes
    $object = [ordered]@{
        default = [ordered]@{
            enabled = $DefaultEnabled
            voice = $DefaultVoice
        }
    }

    foreach ($property in $existing.PSObject.Properties) {
        if ($property.Name -eq "default") {
            continue
        }
        $object[$property.Name] = $property.Value
    }

    foreach ($row in $Rows) {
        if ([string]::IsNullOrWhiteSpace($row.sessionId)) {
            continue
        }

        $object[$row.sessionId] = [ordered]@{
            enabled = [bool]$row.enabled
            voice = [string]$row.voice
        }
    }

    [System.IO.File]::WriteAllText(
        $RoutesPath,
        ($object | ConvertTo-Json -Depth 20),
        [System.Text.Encoding]::UTF8
    )
}

function Start-TtsMonitor {
    $start = Join-Path $script:HooksDir "start_tts_monitor.ps1"
    & powershell -NoProfile -ExecutionPolicy Bypass -File $start
}

function Stop-TtsMonitor {
    $stop = Join-Path $script:HooksDir "stop_tts_monitor.ps1"
    & powershell -NoProfile -ExecutionPolicy Bypass -File $stop
}

function Restart-TtsMonitor {
    Stop-TtsMonitor
    Start-TtsMonitor
}

function Stop-TtsSpeech {
    $stop = Join-Path $script:HooksDir "stop_tts.ps1"
    & powershell -NoProfile -ExecutionPolicy Bypass -File $stop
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

function Add-TestSpeech {
    param([string]$Voice)

    $queueDir = Join-Path $env:TEMP "codex-tts-queue"
    $stateDir = Join-Path $env:TEMP "codex-tts-state"
    New-Item -ItemType Directory -Force -Path $queueDir | Out-Null
    New-Item -ItemType Directory -Force -Path $stateDir | Out-Null

    $name = "{0:yyyyMMddHHmmssfff}-{1}.json" -f [DateTime]::UtcNow, [guid]::NewGuid().ToString()
    $payload = [ordered]@{
        text = "Codex TTS voice test."
        sessionId = "gui-test"
        voice = $Voice
    }
    [System.IO.File]::WriteAllText(
        (Join-Path $queueDir $name),
        ($payload | ConvertTo-Json -Compress),
        [System.Text.Encoding]::UTF8
    )

    $worker = Join-Path $script:HooksDir "tts_worker.ps1"
    $pidPath = Join-Path $stateDir "worker.pid"
    $running = $false
    if (Test-Path -LiteralPath $pidPath) {
        try {
            $workerPid = [int]([System.IO.File]::ReadAllText($pidPath).Trim())
            $running = Test-TtsWorkerProcess -ProcessId $workerPid
            if (-not $running) {
                Remove-Item -LiteralPath $pidPath -Force -ErrorAction SilentlyContinue
            }
        } catch {
            Remove-Item -LiteralPath $pidPath -Force -ErrorAction SilentlyContinue
            $running = $false
        }
    }

    if (-not $running) {
        Start-Process -FilePath "powershell" -WindowStyle Hidden -ArgumentList @(
            "-NoProfile",
            "-ExecutionPolicy", "Bypass",
            "-File", $worker,
            "-QueueDir", $queueDir,
            "-StateDir", $stateDir
        ) | Out-Null
    }
}

function New-DesktopShortcut {
    $desktop = [Environment]::GetFolderPath("Desktop")
    $shortcutPath = Join-Path $desktop "Codex TTS.lnk"
    $launcherPath = Join-Path $script:HooksDir "tts_routes_gui_launcher.vbs"
    $launcher = @"
Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
guiScript = fso.BuildPath(scriptDir, "tts_routes_gui.ps1")
shell.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File """ & guiScript & """", 0, False
"@
    [System.IO.File]::WriteAllText($launcherPath, $launcher, [System.Text.Encoding]::ASCII)

    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($shortcutPath)
    $shortcut.TargetPath = "wscript.exe"
    $shortcut.Arguments = "`"$launcherPath`""
    $shortcut.WorkingDirectory = $script:HooksDir
    $shortcut.IconLocation = "shell32.dll,220"
    $shortcut.Save()
    return $shortcutPath
}

function Show-RoutesWindow {
    if ([Threading.Thread]::CurrentThread.ApartmentState -ne "STA") {
        Start-Process -FilePath "powershell" -ArgumentList @(
            "-NoProfile",
            "-ExecutionPolicy", "Bypass",
            "-STA",
            "-File", $PSCommandPath
        ) | Out-Null
        return
    }

    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase

    $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Codex TTS" Height="650" Width="1080" MinHeight="520" MinWidth="840"
        WindowStartupLocation="CenterScreen">
  <DockPanel Margin="12">
    <StackPanel DockPanel.Dock="Top" Margin="0,0,0,10">
      <TextBlock Text="Default Route" FontWeight="SemiBold" Margin="0,0,0,6"/>
      <StackPanel Orientation="Horizontal">
        <CheckBox x:Name="DefaultEnabled" Content="Enabled" VerticalAlignment="Center" Margin="0,0,16,0"/>
        <TextBlock Text="Voice" VerticalAlignment="Center" Margin="0,0,6,0"/>
        <ComboBox x:Name="DefaultVoice" Width="240" Margin="0,0,16,0"/>
        <Button x:Name="EnableAll" Content="Enable All" Width="86" Margin="0,0,8,0"/>
        <Button x:Name="DisableAll" Content="Disable All" Width="86" Margin="0,0,8,0"/>
        <Button x:Name="TestVoice" Content="Test Voice" Width="92" Margin="0,0,8,0"/>
      </StackPanel>
      <StackPanel Orientation="Horizontal" Margin="0,8,0,0">
        <Button x:Name="StartMonitor" Content="Start Monitor" Width="104" Margin="0,0,8,0"/>
        <Button x:Name="StopMonitor" Content="Stop Monitor" Width="104" Margin="0,0,8,0"/>
        <Button x:Name="RestartMonitor" Content="Restart Monitor" Width="112" Margin="0,0,8,0"/>
        <Button x:Name="StopSpeech" Content="Stop Speech" Width="96"/>
      </StackPanel>
    </StackPanel>
    <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,10,0,0">
      <TextBlock x:Name="StatusText" VerticalAlignment="Center" Margin="0,0,16,0"/>
      <Button x:Name="RefreshButton" Content="Refresh" Width="80" Margin="0,0,8,0"/>
      <Button x:Name="SaveButton" Content="Save" Width="80"/>
    </StackPanel>
    <DataGrid x:Name="SessionsGrid" AutoGenerateColumns="False" CanUserAddRows="False"
              SelectionMode="Extended" GridLinesVisibility="Horizontal"
              HorizontalScrollBarVisibility="Visible" ScrollViewer.HorizontalScrollBarVisibility="Visible"
              ScrollViewer.CanContentScroll="True">
      <DataGrid.Columns>
        <DataGridCheckBoxColumn Header="Enabled" Binding="{Binding enabled, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" Width="70"/>
        <DataGridComboBoxColumn Header="Voice" SelectedItemBinding="{Binding voice, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" Width="210"/>
        <DataGridTextColumn Header="Title" Binding="{Binding title}" IsReadOnly="True" Width="180"/>
        <DataGridTextColumn Header="Workspace" Binding="{Binding workspace}" IsReadOnly="True" Width="160"/>
        <DataGridTextColumn Header="Last Active" Binding="{Binding lastWriteTime}" IsReadOnly="True" Width="140"/>
        <DataGridTextColumn Header="Session ID" Binding="{Binding sessionId}" IsReadOnly="True" Width="280"/>
        <DataGridTextColumn Header="Path" Binding="{Binding path}" IsReadOnly="True" Width="420"/>
      </DataGrid.Columns>
    </DataGrid>
  </DockPanel>
</Window>
"@

    $reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($xaml))
    $window = [Windows.Markup.XamlReader]::Load($reader)

    $defaultEnabled = $window.FindName("DefaultEnabled")
    $defaultVoice = $window.FindName("DefaultVoice")
    $enableAll = $window.FindName("EnableAll")
    $disableAll = $window.FindName("DisableAll")
    $testVoice = $window.FindName("TestVoice")
    $startMonitor = $window.FindName("StartMonitor")
    $stopMonitor = $window.FindName("StopMonitor")
    $stopSpeech = $window.FindName("StopSpeech")
    $restartMonitor = $window.FindName("RestartMonitor")
    $sessionsGrid = $window.FindName("SessionsGrid")
    $statusText = $window.FindName("StatusText")
    $refreshButton = $window.FindName("RefreshButton")
    $saveButton = $window.FindName("SaveButton")

    $load = {
        $model = Get-RoutesGuiModel
        $defaultEnabled.IsChecked = [bool]$model.default.enabled
        $defaultVoice.ItemsSource = $model.voices
        $defaultVoice.SelectedItem = [string]$model.default.voice
        foreach ($column in $sessionsGrid.Columns) {
            if ($column.Header -eq "Voice") {
                $column.ItemsSource = $model.voices
            }
        }
        $sessionsGrid.ItemsSource = @($model.sessions)
        $statusText.Text = "Loaded $($model.sessions.Count) sessions"
    }

    $save = {
        Save-RoutesFromRows -DefaultEnabled ([bool]$defaultEnabled.IsChecked) -DefaultVoice ([string]$defaultVoice.SelectedItem) -Rows $sessionsGrid.ItemsSource
        $statusText.Text = "Saved routes"
    }

    $setAll = {
        param([bool]$Enabled)

        $defaultEnabled.IsChecked = $Enabled
        foreach ($row in $sessionsGrid.ItemsSource) {
            $row.enabled = $Enabled
        }
        $sessionsGrid.Items.Refresh()
        $statusText.Text = if ($Enabled) { "Marked all loaded sessions enabled" } else { "Marked all loaded sessions disabled" }
    }

    $refreshButton.Add_Click({ & $load })
    $saveButton.Add_Click({ & $save })
    $enableAll.Add_Click({ & $setAll $true })
    $disableAll.Add_Click({ & $setAll $false })
    $startMonitor.Add_Click({
        Start-TtsMonitor
        $statusText.Text = "Started monitor"
    })
    $stopMonitor.Add_Click({
        Stop-TtsMonitor
        $statusText.Text = "Stopped monitor"
    })
    $restartMonitor.Add_Click({
        Restart-TtsMonitor
        $statusText.Text = "Restarted monitor"
    })
    $stopSpeech.Add_Click({
        Stop-TtsSpeech
        $statusText.Text = "Stopped speech"
    })
    $testVoice.Add_Click({
        Add-TestSpeech -Voice ([string]$defaultVoice.SelectedItem)
        $statusText.Text = "Queued voice test"
    })

    & $load
    $window.ShowDialog() | Out-Null
}

if ($ListModelJson) {
    Get-RoutesGuiModel | ConvertTo-Json -Depth 20
    exit 0
}

if ($CreateShortcut) {
    New-DesktopShortcut
    exit 0
}

Show-RoutesWindow
