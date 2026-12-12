#requires -Version 5.1
<#
.SYNOPSIS
    HintergrundBildWechsler – wechselt das Windows-Hintergrundbild in einem
    einstellbaren Zeitintervall mit Bildern aus dem Ordner "Hintergrundbilder".

.DESCRIPTION
    Das Programm läuft im Hintergrund und ist über ein Tray-Symbol erreichbar.
    Einstellungen (Ordner, Intervall, Darstellung, Zufall, Autostart) werden in
    der Datei config.json neben diesem Skript gespeichert.

.NOTES
    Benötigt Windows 10/11 und Windows PowerShell 5.1 (vorinstalliert).
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Windows unterstützt die Sperrbildschirm-API nicht aus 32-Bit-Prozessen.
# Auf 64-Bit-Windows wird das Skript daher einmalig in der nativen
# PowerShell-Version neu gestartet.
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    $nativePowerShell = Join-Path $env:SystemRoot 'Sysnative\WindowsPowerShell\v1.0\powershell.exe'

    $currentScriptPath = $PSCommandPath
    if ([string]::IsNullOrEmpty($currentScriptPath)) { $currentScriptPath = $MyInvocation.MyCommand.Path }

    if ((Test-Path -LiteralPath $nativePowerShell) -and -not [string]::IsNullOrEmpty($currentScriptPath)) {
        $arguments = '-NoProfile -Sta -ExecutionPolicy Bypass'
        if ([Environment]::CommandLine -match '(?i)-WindowStyle\s+Hidden') {
            $arguments += ' -WindowStyle Hidden'
        }
        $arguments += (' -File "{0}"' -f $currentScriptPath)

        try {
            Start-Process -FilePath $nativePowerShell -ArgumentList $arguments
            return
        }
        catch {
            # Neustart nicht möglich: Das Programm läuft im 32-Bit-Prozess
            # weiter. Der Desktop-Wechsel funktioniert, nur der
            # Sperrbildschirm meldet dann einen Fehler.
        }
    }
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Die LIB-Umgebungsvariable nur während Add-Type ausblenden, damit keine
# Compiler-Warnungen entstehen. Danach wird der exakte vorherige Zustand
# wiederhergestellt, auch wenn Add-Type fehlschlägt.
$hadLib = Test-Path Env:LIB
$savedLib = $env:LIB

try {
    $env:LIB = $null

    if (-not ('WallpaperNative' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class WallpaperNative
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool SystemParametersInfo(uint uAction, uint uParam, string lpvParam, uint fuWinIni);
}
'@
    }
}
finally {
    if ($hadLib) { $env:LIB = $savedLib }
    else { Remove-Item Env:LIB -ErrorAction SilentlyContinue }
}

# ---------------------------------------------------------------------------
# Globale Zustände und Pfade
# ---------------------------------------------------------------------------

$script:AppTitle       = 'HintergrundBildWechsler'
$script:ScriptPath     = $PSCommandPath
if ([string]::IsNullOrEmpty($script:ScriptPath)) { $script:ScriptPath = $MyInvocation.MyCommand.Path }
$script:ScriptDir      = Split-Path -Parent $script:ScriptPath
$script:ConfigPath     = Join-Path $script:ScriptDir 'config.json'
$script:LogPath        = Join-Path $script:ScriptDir 'wechsler.log'
$script:SupportedExtensions = @('.jpg', '.jpeg', '.png', '.bmp')
$script:AllowedStyles  = @('Fill', 'Fit', 'Stretch', 'Center', 'Tile', 'Span')

try { [System.IO.Directory]::SetCurrentDirectory($script:ScriptDir) } catch { }

$script:StyleLabels = [ordered]@{
    'Füllen (empfohlen)'    = 'Fill'
    'Anpassen'              = 'Fit'
    'Strecken'              = 'Stretch'
    'Zentriert'             = 'Center'
    'Kacheln'               = 'Tile'
    'Über alle Monitore'    = 'Span'
}

$script:Notify          = $null
$script:Timer           = $null
$script:StartupTimer    = $null
$script:Context         = $null
$script:Mutex           = $null
$script:LastWallpaper   = $null
$script:NextIndex       = 0
$script:ShuffleBag      = $null
$script:ShuffleRoundFiles = $null
$script:SettingsOpen    = $false
$script:SettingsResult  = $null
$script:SettingsForm    = $null
$script:uiFolder        = $null
$script:uiCount         = $null
$script:uiInterval      = $null
$script:uiStyle         = $null
$script:uiShuffle       = $null
$script:uiSubfolders    = $null
$script:uiNotify        = $null
$script:uiAutostart     = $null
$script:uiLockScreen    = $null
$script:LockScreenPolicyReported = $false

# ---------------------------------------------------------------------------
# Hilfsfunktionen
# ---------------------------------------------------------------------------

function Write-Log {
    param([Parameter(Mandatory)][string]$Message)

    try {
        if (Test-Path -LiteralPath $script:LogPath) {
            $info = Get-Item -LiteralPath $script:LogPath
            if ($info.Length -gt 1MB) {
                Move-Item -LiteralPath $script:LogPath -Destination ($script:LogPath + '.old') -Force
            }
        }

        $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Message
        Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8
    }
    catch {
        # Logging darf das Programm nie beenden.
    }
}

function Show-Balloon {
    param(
        [Parameter(Mandatory)][string]$Title,
        [Parameter(Mandatory)][string]$Text,
        [System.Windows.Forms.ToolTipIcon]$Icon = [System.Windows.Forms.ToolTipIcon]::Info
    )

    if ($null -eq $script:Notify) { return }

    if ($Title.Length -gt 63) { $Title = $Title.Substring(0, 60) + '...' }
    if ($Text.Length -gt 250) { $Text = $Text.Substring(0, 247) + '...' }

    try {
        $script:Notify.BalloonTipTitle = $Title
        $script:Notify.BalloonTipText = $Text
        $script:Notify.BalloonTipIcon = $Icon
        $script:Notify.ShowBalloonTip(3000)
    }
    catch {
        # Benachrichtigungen sind optional.
    }
}

function Get-DefaultConfig {
    return @{
        Folder            = (Join-Path $script:ScriptDir 'Hintergrundbilder')
        IntervalMinutes   = 30
        Style             = 'Fill'
        Shuffle           = $true
        IncludeSubfolders = $false
        ShowNotifications = $false
        Autostart         = $false
        LockScreen        = $false
    }
}

function Read-Config {
    $config = Get-DefaultConfig

    if (Test-Path -LiteralPath $script:ConfigPath) {
        try {
            $json = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8
            if (-not [string]::IsNullOrWhiteSpace($json)) {
                $raw = $json | ConvertFrom-Json
                if ($null -ne $raw) {
                    $names = @($raw.PSObject.Properties.Name)

                    foreach ($key in @($config.Keys)) {
                        if ($names -notcontains $key) { continue }
                        $value = $raw.$key

                        switch ($key) {
                            'Folder' {
                                if (-not [string]::IsNullOrWhiteSpace([string]$value)) {
                                    $config[$key] = [string]$value
                                }
                            }
                            'IntervalMinutes' {
                                $number = 0
                                if ([int]::TryParse([string]$value, [ref]$number) -and $number -ge 1 -and $number -le 1440) {
                                    $config[$key] = $number
                                }
                            }
                            'Style' {
                                if ($script:AllowedStyles -contains [string]$value) {
                                    $config[$key] = [string]$value
                                }
                            }
                            'Shuffle'           { $config[$key] = [bool]$value }
                            'IncludeSubfolders' { $config[$key] = [bool]$value }
                            'ShowNotifications' { $config[$key] = [bool]$value }
                            'Autostart'         { $config[$key] = [bool]$value }
                            'LockScreen'        { $config[$key] = [bool]$value }
                        }
                    }
                }
            }
        }
        catch {
            Write-Log "Konfiguration konnte nicht gelesen werden: $($_.Exception.Message)"
        }
    }

    if (-not [string]::IsNullOrWhiteSpace([string]$config.Folder)) {
        try {
            $config.Folder = [Environment]::ExpandEnvironmentVariables([string]$config.Folder)
        }
        catch {
            # Pfad unverändert übernehmen.
        }
    }

    return $config
}

function Save-Config {
    try {
        $script:Config | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $script:ConfigPath -Encoding UTF8
    }
    catch {
        Write-Log "Konfiguration konnte nicht gespeichert werden: $($_.Exception.Message)"
        Show-Balloon 'Fehler' 'Die Einstellungen konnten nicht gespeichert werden.' ([System.Windows.Forms.ToolTipIcon]::Error)
    }
}

function Get-AutostartShortcutPath {
    $startup = [Environment]::GetFolderPath([System.Environment+SpecialFolder]::Startup)
    return (Join-Path $startup ($script:AppTitle + '.lnk'))
}

function Test-Autostart {
    return (Test-Path -LiteralPath (Get-AutostartShortcutPath))
}

function Set-Autostart {
    param([bool]$Enabled)

    $shortcutPath = Get-AutostartShortcutPath

    if ($Enabled) {
        $shell = $null
        $shortcut = $null

        try {
            $shell = New-Object -ComObject WScript.Shell
            $shortcut = $shell.CreateShortcut($shortcutPath)
            $shortcut.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $shortcut.Arguments = '-NoProfile -Sta -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f $script:ScriptPath
            $shortcut.WorkingDirectory = $script:ScriptDir
            $shortcut.WindowStyle = 7
            $shortcut.Description = 'Wechselt automatisch das Windows-Hintergrundbild'
            $shortcut.Save()
            Write-Log 'Autostart aktiviert.'
        }
        finally {
            if ($null -ne $shortcut) { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shortcut) }
            if ($null -ne $shell) { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
        }
    }
    else {
        if (Test-Path -LiteralPath $shortcutPath) {
            Remove-Item -LiteralPath $shortcutPath -Force
            Write-Log 'Autostart deaktiviert.'
        }
    }
}

function Ensure-WallpaperFolder {
    $folder = [string]$script:Config.Folder

    if ([string]::IsNullOrWhiteSpace($folder)) {
        $folder = Join-Path $script:ScriptDir 'Hintergrundbilder'
        $script:Config.Folder = $folder
    }

    if (-not (Test-Path -LiteralPath $folder -PathType Container)) {
        try {
            [void][System.IO.Directory]::CreateDirectory($folder)
            Write-Log "Ordner erstellt: $folder"
            Show-Balloon 'Ordner angelegt' "Bitte Bilder in den Ordner `"$folder`" legen."
        }
        catch {
            Write-Log "Ordner konnte nicht erstellt werden: $($_.Exception.Message)"
            Show-Balloon 'Fehler' "Der Ordner `"$folder`" konnte nicht erstellt werden." ([System.Windows.Forms.ToolTipIcon]::Error)
        }
    }
}

function Get-WallpaperFiles {
    param(
        [string]$FolderPath,
        [bool]$IncludeSubfolders = $false
    )

    if ([string]::IsNullOrWhiteSpace($FolderPath)) { return @() }

    $folder = [Environment]::ExpandEnvironmentVariables($FolderPath)
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { return @() }

    $params = @{
        LiteralPath  = $folder
        File         = $true
        ErrorAction  = 'SilentlyContinue'
    }
    if ($IncludeSubfolders) { $params['Recurse'] = $true }

    $files = @(Get-ChildItem @params)
    return @(
        $files |
            Where-Object { $script:SupportedExtensions -contains $_.Extension.ToLowerInvariant() } |
            Sort-Object -Property FullName
    )
}

function Reset-ShuffleBag {
    $script:ShuffleBag = New-Object System.Collections.ArrayList
    $script:ShuffleRoundFiles = @{}
}

function Get-ShuffledList {
    param([Parameter(Mandatory)][System.Collections.IList]$Items)

    $list = New-Object System.Collections.ArrayList
    foreach ($item in $Items) { [void]$list.Add($item) }

    # Fisher-Yates-Mischen für eine gleichmäßige Verteilung.
    for ($i = $list.Count - 1; $i -gt 0; $i--) {
        $j = Get-Random -Minimum 0 -Maximum ($i + 1)
        $temp = $list[$i]
        $list[$i] = $list[$j]
        $list[$j] = $temp
    }

    return ,$list
}

function Get-NextShuffleFile {
    param([Parameter(Mandatory)][System.IO.FileInfo[]]$Files)

    if ($null -eq $script:ShuffleBag -or $null -eq $script:ShuffleRoundFiles) {
        Reset-ShuffleBag
    }

    $bag = $script:ShuffleBag
    $round = $script:ShuffleRoundFiles
    $startNewRound = ($round.Count -eq 0)

    if (-not $startNewRound) {
        # Nachschlagewerk mit dem aktuell vorhandenen Dateibestand.
        $current = @{}
        foreach ($item in $Files) { $current[$item.FullName] = $true }

        # Gelöschte Dateien aus Beutel und laufender Runde entfernen.
        for ($i = $bag.Count - 1; $i -ge 0; $i--) {
            if (-not $current.ContainsKey([string]$bag[$i].FullName)) { $bag.RemoveAt($i) }
        }
        foreach ($path in @($round.Keys)) {
            if (-not $current.ContainsKey([string]$path)) { $round.Remove($path) }
        }

        # Neu hinzugekommene Bilder noch in den laufenden Durchlauf aufnehmen.
        $newFiles = New-Object System.Collections.ArrayList
        foreach ($item in $Files) {
            if (-not $round.ContainsKey($item.FullName)) {
                $round[$item.FullName] = $true
                [void]$newFiles.Add($item)
            }
        }
        if ($newFiles.Count -gt 0) {
            [void]$bag.AddRange($newFiles)
            $bag = Get-ShuffledList -Items $bag
            $script:ShuffleBag = $bag
        }
    }

    # Ist der Beutel leer, beginnt ein neuer Durchlauf.
    if ($startNewRound -or $bag.Count -eq 0) {
        $round = @{}
        foreach ($item in $Files) { $round[$item.FullName] = $true }

        $bag = Get-ShuffledList -Items $Files

        # Den Durchlauf nicht mit dem zuletzt gezeigten Bild beginnen.
        if ($bag.Count -gt 1 -and $script:LastWallpaper) {
            if ([string]::Equals([string]$bag[0].FullName, [string]$script:LastWallpaper, [System.StringComparison]::OrdinalIgnoreCase)) {
                $swapIndex = Get-Random -Minimum 1 -Maximum $bag.Count
                $temp = $bag[0]
                $bag[0] = $bag[$swapIndex]
                $bag[$swapIndex] = $temp
            }
        }

        $script:ShuffleBag = $bag
        $script:ShuffleRoundFiles = $round
    }

    $file = $bag[0]
    $bag.RemoveAt(0)
    $script:ShuffleBag = $bag

    return $file
}

function Set-Wallpaper {
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$Style = 'Fill'
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Die Bilddatei `"$Path`" existiert nicht."
    }

    if ($script:AllowedStyles -notcontains $Style) { $Style = 'Fill' }

    $wallpaperStyle = '10'
    $tileWallpaper = '0'

    switch ($Style) {
        'Center'  { $wallpaperStyle = '0' }
        'Tile'    { $wallpaperStyle = '0'; $tileWallpaper = '1' }
        'Stretch' { $wallpaperStyle = '2' }
        'Fit'     { $wallpaperStyle = '6' }
        'Span'    { $wallpaperStyle = '22' }
        default   { $wallpaperStyle = '10' }
    }

    Set-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -Name 'WallpaperStyle' -Value $wallpaperStyle
    Set-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -Name 'TileWallpaper' -Value $tileWallpaper

    $success = [WallpaperNative]::SystemParametersInfo(20, 0, $Path, 3)
    if (-not $success) {
        throw "Windows konnte das Hintergrundbild nicht setzen (Fehlercode $([System.Runtime.InteropServices.Marshal]::GetLastWin32Error()))."
    }
}

function Wait-WinRtOperation {
    param(
        [Parameter(Mandatory)]$Operation,
        [Parameter(Mandatory)][Type]$ResultType
    )

    $asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and
        $_.GetParameters().Count -eq 1 -and
        $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
    })[0]

    if ($null -eq $asTaskGeneric) {
        throw 'Die Windows-Runtime-Hilfsmethode für asynchrone Vorgänge wurde nicht gefunden.'
    }

    $task = $asTaskGeneric.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
    return $task.GetAwaiter().GetResult()
}

function Wait-WinRtAction {
    param([Parameter(Mandatory)]$Action)

    $asTaskAction = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and
        $_.GetParameters().Count -eq 1 -and
        -not $_.IsGenericMethod
    })[0]

    if ($null -eq $asTaskAction) {
        throw 'Die Windows-Runtime-Hilfsmethode für asynchrone Aktionen wurde nicht gefunden.'
    }

    $task = $asTaskAction.Invoke($null, @($Action))
    $task.GetAwaiter().GetResult()
}

function Set-LockScreenPictureMode {
    # Windows zeigt den Sperrbildschirm je nach Einstellung als Windows
    # Spotlight oder als Diashow an. In beiden Fällen wird ein über die API
    # gesetztes Einzelbild nicht angezeigt. Die folgenden benutzerspezifischen
    # Werte schalten auf den Modus "Bild" um; dafür sind keine Adminrechte nötig.
    $contentDeliveryKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
    $lockScreenKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lock Screen'
    $desktopKey = 'HKCU:\Control Panel\Desktop'

    foreach ($key in @($contentDeliveryKey, $lockScreenKey, $desktopKey)) {
        if (-not (Test-Path -LiteralPath $key)) {
            New-Item -Path $key -Force | Out-Null
        }
    }

    $values = @(
        @{ Key = $contentDeliveryKey; Name = 'RotatingLockScreenEnabled'; Value = '0'; Type = 'DWord' }
        @{ Key = $contentDeliveryKey; Name = 'RotatingLockScreenOverlayEnabled'; Value = '0'; Type = 'DWord' }
        @{ Key = $lockScreenKey; Name = 'SlideshowEnabled'; Value = '0'; Type = 'DWord' }
        @{ Key = $desktopKey; Name = 'LockScreenAutoLockActive'; Value = '0'; Type = 'String' }
    )

    $changed = $false

    foreach ($item in $values) {
        $current = $null
        try {
            $current = Get-ItemPropertyValue -LiteralPath $item.Key -Name $item.Name -ErrorAction Stop
        }
        catch {
            # Wert existiert noch nicht.
        }

        if ($null -eq $current -or [string]$current -ne $item.Value) {
            New-ItemProperty -LiteralPath $item.Key -Name $item.Name -PropertyType $item.Type -Value $item.Value -Force | Out-Null
            $changed = $true
        }
    }

    return $changed
}

function Get-LockScreenPolicyDetails {
    $details = @()
    $cspKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP'

    try {
        $status = Get-ItemPropertyValue -LiteralPath $cspKey -Name 'LockScreenImageStatus' -ErrorAction Stop
        if ([int]$status -eq 1) {
            $path = $null
            $url = $null

            try { $path = Get-ItemPropertyValue -LiteralPath $cspKey -Name 'LockScreenImagePath' -ErrorAction Stop } catch { }
            try { $url = Get-ItemPropertyValue -LiteralPath $cspKey -Name 'LockScreenImageUrl' -ErrorAction Stop } catch { }

            if (-not [string]::IsNullOrWhiteSpace([string]$path) -or
                -not [string]::IsNullOrWhiteSpace([string]$url)) {
                $details += "PersonalizationCSP: LockScreenImageStatus=1, Pfad='$path', Url='$url'"
            }
            else {
                $details += 'PersonalizationCSP: LockScreenImageStatus=1, aber kein Bildpfad/URL hinterlegt'
            }
        }
    }
    catch {
        # Kein Personalization-CSP vorhanden.
    }

    foreach ($key in @(
            'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization'
            'HKCU:\SOFTWARE\Policies\Microsoft\Windows\Personalization'
        )) {
        try {
            $value = Get-ItemPropertyValue -LiteralPath $key -Name 'LockScreenImage' -ErrorAction Stop
            if (-not [string]::IsNullOrWhiteSpace([string]$value)) {
                $details += "Richtlinie LockScreenImage ($key): '$value'"
            }
        }
        catch {
            # Keine Richtlinie an diesem Pfad.
        }
    }

    return $details
}

function Test-LockScreenPolicy {
    foreach ($detail in @(Get-LockScreenPolicyDetails)) {
        if ($detail -notlike '*kein Bildpfad/URL*') { return $true }
    }

    return $false
}

function Set-LockScreen {
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Die Bilddatei `"$Path`" existiert nicht."
    }

    $policyDetails = @(Get-LockScreenPolicyDetails)
    foreach ($detail in $policyDetails) {
        Write-Log "Sperrbildschirm-Richtlinie: $detail"
    }

    if (Test-LockScreenPolicy) {
        Write-Log 'Hinweis: Der Sperrbildschirm wird durch eine Richtlinie vorgegeben. Die Benutzereinstellung kann davon überschrieben werden.'
    }

    # Die Windows-API wird laut Microsoft nicht aus 32-Bit-Konsolenprozessen
    # auf 64-Bit-Systemen unterstützt.
    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
        throw 'Der Sperrbildschirm kann nur aus der 64-Bit-PowerShell geändert werden.'
    }

    # Erst auf den Modus "Bild" umschalten, damit weder Windows Spotlight
    # noch eine Diashow das gesetzte Bild überdecken.
    if (Set-LockScreenPictureMode) {
        Write-Log 'Sperrbildschirm-Modus auf "Bild" umgestellt (Spotlight und Diashow deaktiviert).'
    }
    else {
        Write-Log 'Sperrbildschirm-Modus: Bild (Spotlight und Diashow deaktiviert).'
    }

    # Windows erkennt das Bild am Dateinamen. Eine eindeutig benannte Kopie
    # verhindert, dass bei erneutem Setzen das alte Bild im Cache bleibt.
    $extension = [System.IO.Path]::GetExtension($Path)
    $tempPath = Join-Path ([System.IO.Path]::GetTempPath()) ('HintergrundBildWechsler_' + [guid]::NewGuid().ToString('N') + $extension)

    Copy-Item -LiteralPath $Path -Destination $tempPath -Force

    try {
        Add-Type -AssemblyName System.Runtime.WindowsRuntime
        [Windows.System.UserProfile.LockScreen, Windows.System.UserProfile, ContentType = WindowsRuntime] | Out-Null
        [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime] | Out-Null

        $storageFile = Wait-WinRtOperation -Operation ([Windows.Storage.StorageFile]::GetFileFromPathAsync($tempPath)) -ResultType ([Windows.Storage.StorageFile])
        Wait-WinRtAction -Action ([Windows.System.UserProfile.LockScreen]::SetImageFileAsync($storageFile))
    }
    finally {
        Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
    }
}

function Update-LockScreen {
    param([Parameter(Mandatory)][string]$Path)

    if (Test-LockScreenPolicy) {
        if (-not $script:LockScreenPolicyReported) {
            $script:LockScreenPolicyReported = $true

            foreach ($detail in @(Get-LockScreenPolicyDetails)) {
                Write-Log "Sperrbildschirm-Richtlinie: $detail"
            }

            $message = 'Der Sperrbildschirm wird auf diesem PC durch eine Richtlinie vorgegeben und kann ohne Administratorrechte nicht geändert werden.'
            Write-Log $message
            Show-Balloon 'Sperrbildschirm' $message ([System.Windows.Forms.ToolTipIcon]::Warning)
        }
        return
    }

    try {
        Set-LockScreen -Path $Path
        Write-Log "Sperrbildschirm gesetzt: $Path"
    }
    catch {
        $message = "Der Sperrbildschirm konnte nicht geändert werden: $($_.Exception.Message)"
        Write-Log $message
        Show-Balloon 'Sperrbildschirm' $message ([System.Windows.Forms.ToolTipIcon]::Warning)
    }
}

function Update-TrayText {
    if ($null -eq $script:Notify) { return }

    if ($script:LastWallpaper) {
        $text = '{0} – {1}' -f $script:AppTitle, (Split-Path -Leaf $script:LastWallpaper)
        if ($text.Length -gt 63) { $text = $text.Substring(0, 60) + '...' }
        $script:Notify.Text = $text
    }
    else {
        $script:Notify.Text = $script:AppTitle
    }
}

function Update-Wallpaper {
    param(
        [switch]$Manual,
        [switch]$Startup
    )

    $files = @(Get-WallpaperFiles -FolderPath $script:Config.Folder -IncludeSubfolders ([bool]$script:Config.IncludeSubfolders))

    if ($files.Count -eq 0) {
        $message = "Im Ordner `"$($script:Config.Folder)`" wurden keine Bilder gefunden. Unterstützt werden JPG, PNG und BMP."
        Write-Log $message
        if ($Manual -or $Startup -or $script:Config.ShowNotifications) {
            Show-Balloon 'Keine Bilder gefunden' $message ([System.Windows.Forms.ToolTipIcon]::Warning)
        }
        return
    }

    if ($script:Config.Shuffle) {
        $file = Get-NextShuffleFile -Files $files
    }
    else {
        if ($script:NextIndex -ge $files.Count) { $script:NextIndex = 0 }
        $file = $files[$script:NextIndex]
        $script:NextIndex = ($script:NextIndex + 1) % $files.Count
    }

    try {
        Set-Wallpaper -Path $file.FullName -Style $script:Config.Style
        $script:LastWallpaper = $file.FullName
        Write-Log "Hintergrundbild gesetzt: $($file.FullName)"
        Update-TrayText

        if ($script:Config.ShowNotifications -or $Manual) {
            Show-Balloon 'Hintergrundbild gewechselt' $file.Name
        }

        if ($script:Config.LockScreen) {
            Update-LockScreen -Path $file.FullName
        }
    }
    catch {
        $message = "Das Hintergrundbild konnte nicht gesetzt werden: $($_.Exception.Message)"
        Write-Log $message
        Show-Balloon 'Fehler' $message ([System.Windows.Forms.ToolTipIcon]::Error)
    }
}

function Restart-Timer {
    if ($null -eq $script:Timer) { return }

    $script:Timer.Stop()

    $milliseconds = [double]$script:Config.IntervalMinutes * 60000
    if ($milliseconds -lt 60000) { $milliseconds = 60000 }
    if ($milliseconds -gt [int]::MaxValue) { $milliseconds = [int]::MaxValue }

    $script:Timer.Interval = [int]$milliseconds
    $script:Timer.Start()
}

function Update-SettingsCount {
    if ($null -eq $script:uiFolder) { return }

    $folder = $script:uiFolder.Text.Trim()
    $expanded = $folder

    try { $expanded = [Environment]::ExpandEnvironmentVariables($folder) } catch { }

    if ([string]::IsNullOrWhiteSpace($folder) -or -not (Test-Path -LiteralPath $expanded -PathType Container)) {
        $script:uiCount.Text = 'Ordner nicht gefunden.'
        $script:uiCount.ForeColor = [System.Drawing.Color]::Firebrick
        return
    }

    $includeSubfolders = $false
    if ($null -ne $script:uiSubfolders) { $includeSubfolders = [bool]$script:uiSubfolders.Checked }

    $count = @(Get-WallpaperFiles -FolderPath $folder -IncludeSubfolders $includeSubfolders).Count
    $script:uiCount.Text = "$count Bild(er) gefunden."
    $script:uiCount.ForeColor = [System.Drawing.Color]::DimGray
}

function Apply-Settings {
    param([Parameter(Mandatory)][hashtable]$NewConfig)

    $oldFolder = $script:Config.Folder
    $oldIncludeSubfolders = [bool]$script:Config.IncludeSubfolders
    $oldShuffle = [bool]$script:Config.Shuffle
    $oldLockScreen = [bool]$script:Config.LockScreen
    $script:Config = $NewConfig

    Ensure-WallpaperFolder
    Save-Config

    try {
        Set-Autostart -Enabled ([bool]$NewConfig.Autostart)
    }
    catch {
        Write-Log "Autostart konnte nicht geändert werden: $($_.Exception.Message)"
        Show-Balloon 'Autostart' "Der Autostart konnte nicht geändert werden: $($_.Exception.Message)" ([System.Windows.Forms.ToolTipIcon]::Warning)
    }

    if ($oldFolder -ne $script:Config.Folder -or
        $oldIncludeSubfolders -ne [bool]$script:Config.IncludeSubfolders -or
        $oldShuffle -ne [bool]$script:Config.Shuffle) {
        Reset-ShuffleBag
    }

    $script:NextIndex = 0
    Restart-Timer
    Update-TrayText
    Write-Log 'Einstellungen gespeichert.'

    if ($oldFolder -ne $script:Config.Folder) {
        Update-Wallpaper
    }
    elseif (-not $oldLockScreen -and [bool]$script:Config.LockScreen -and
            $script:LastWallpaper -and (Test-Path -LiteralPath $script:LastWallpaper -PathType Leaf)) {
        # Beim erstmaligen Aktivieren sofort das zuletzt gesetzte Bild übernehmen.
        Update-LockScreen -Path $script:LastWallpaper
    }
}

function Show-SettingsDialog {
    if ($script:SettingsOpen) { return }

    $script:SettingsOpen = $true
    $script:SettingsResult = $null
    $applyConfig = $null

    $form = New-Object System.Windows.Forms.Form
    $script:SettingsForm = $form

    try {
        $form.Text = "$($script:AppTitle) – Einstellungen"
        $form.ClientSize = New-Object System.Drawing.Size(560, 400)
        $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
        $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
        $form.MaximizeBox = $false
        $form.MinimizeBox = $false
        $form.ShowIcon = $false
        $form.Font = New-Object System.Drawing.Font('Segoe UI', 9)
        $form.AutoScaleDimensions = New-Object System.Drawing.SizeF(7.0, 15.0)
        $form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Font

        $labelFolder = New-Object System.Windows.Forms.Label
        $labelFolder.Text = 'Bildordner:'
        $labelFolder.SetBounds(20, 23, 90, 20)
        $form.Controls.Add($labelFolder)

        $script:uiFolder = New-Object System.Windows.Forms.TextBox
        $script:uiFolder.SetBounds(115, 20, 330, 23)
        $script:uiFolder.Text = $script:Config.Folder
        $form.Controls.Add($script:uiFolder)

        $buttonBrowse = New-Object System.Windows.Forms.Button
        $buttonBrowse.Text = 'Durchsuchen…'
        $buttonBrowse.SetBounds(450, 19, 90, 25)
        $form.Controls.Add($buttonBrowse)

        $script:uiCount = New-Object System.Windows.Forms.Label
        $script:uiCount.SetBounds(115, 47, 425, 18)
        $script:uiCount.Text = ''
        $script:uiCount.ForeColor = [System.Drawing.Color]::DimGray
        $form.Controls.Add($script:uiCount)

        $labelInterval = New-Object System.Windows.Forms.Label
        $labelInterval.Text = 'Wechselintervall:'
        $labelInterval.SetBounds(20, 80, 120, 20)
        $form.Controls.Add($labelInterval)

        $script:uiInterval = New-Object System.Windows.Forms.NumericUpDown
        $script:uiInterval.SetBounds(145, 77, 80, 23)
        $script:uiInterval.Minimum = 1
        $script:uiInterval.Maximum = 1440
        $script:uiInterval.Value = [decimal]$script:Config.IntervalMinutes
        $form.Controls.Add($script:uiInterval)

        $labelMinutes = New-Object System.Windows.Forms.Label
        $labelMinutes.Text = 'Minuten'
        $labelMinutes.SetBounds(232, 80, 60, 20)
        $form.Controls.Add($labelMinutes)

        $labelStyle = New-Object System.Windows.Forms.Label
        $labelStyle.Text = 'Darstellung:'
        $labelStyle.SetBounds(20, 117, 90, 20)
        $form.Controls.Add($labelStyle)

        $script:uiStyle = New-Object System.Windows.Forms.ComboBox
        $script:uiStyle.SetBounds(145, 114, 230, 23)
        $script:uiStyle.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
        foreach ($label in $script:StyleLabels.Keys) { [void]$script:uiStyle.Items.Add($label) }

        $currentLabel = $null
        foreach ($entry in $script:StyleLabels.GetEnumerator()) {
            if ($entry.Value -eq $script:Config.Style) { $currentLabel = $entry.Key; break }
        }
        if ($currentLabel) { $script:uiStyle.SelectedItem = $currentLabel }
        else { $script:uiStyle.SelectedIndex = 0 }
        $form.Controls.Add($script:uiStyle)

        $script:uiShuffle = New-Object System.Windows.Forms.CheckBox
        $script:uiShuffle.Text = 'Bilder in zufälliger Reihenfolge anzeigen (jedes Bild einmal pro Durchlauf)'
        $script:uiShuffle.SetBounds(20, 158, 510, 22)
        $script:uiShuffle.Checked = [bool]$script:Config.Shuffle
        $form.Controls.Add($script:uiShuffle)

        $script:uiSubfolders = New-Object System.Windows.Forms.CheckBox
        $script:uiSubfolders.Text = 'Unterordner einbeziehen'
        $script:uiSubfolders.SetBounds(20, 186, 300, 22)
        $script:uiSubfolders.Checked = [bool]$script:Config.IncludeSubfolders
        $form.Controls.Add($script:uiSubfolders)

        $script:uiNotify = New-Object System.Windows.Forms.CheckBox
        $script:uiNotify.Text = 'Beim Wechsel eine Benachrichtigung anzeigen'
        $script:uiNotify.SetBounds(20, 214, 350, 22)
        $script:uiNotify.Checked = [bool]$script:Config.ShowNotifications
        $form.Controls.Add($script:uiNotify)

        $script:uiAutostart = New-Object System.Windows.Forms.CheckBox
        $script:uiAutostart.Text = 'Automatisch mit Windows starten'
        $script:uiAutostart.SetBounds(20, 242, 350, 22)
        $script:uiAutostart.Checked = Test-Autostart
        $form.Controls.Add($script:uiAutostart)

        $lockScreenBlocked = Test-LockScreenPolicy
        $script:uiLockScreen = New-Object System.Windows.Forms.CheckBox
        $script:uiLockScreen.SetBounds(20, 270, 480, 22)
        if ($lockScreenBlocked) {
            $script:uiLockScreen.Text = 'Sperrbildschirm ebenfalls ändern (durch Richtlinie gesperrt)'
            $script:uiLockScreen.Checked = $false
            $script:uiLockScreen.Enabled = $false
        }
        else {
            $script:uiLockScreen.Text = 'Sperrbildschirm ebenfalls ändern (Modus Bild)'
            $script:uiLockScreen.Checked = [bool]$script:Config.LockScreen
        }
        $form.Controls.Add($script:uiLockScreen)

        $labelHint = New-Object System.Windows.Forms.Label
        $labelHint.Text = 'Unterstützte Formate: JPG, PNG und BMP. Änderungen werden nach dem Speichern übernommen.'
        $labelHint.SetBounds(20, 300, 520, 40)
        $labelHint.ForeColor = [System.Drawing.Color]::DimGray
        $form.Controls.Add($labelHint)

        $buttonOpenFolder = New-Object System.Windows.Forms.Button
        $buttonOpenFolder.Text = 'Ordner öffnen'
        $buttonOpenFolder.SetBounds(20, 350, 110, 30)
        $form.Controls.Add($buttonOpenFolder)

        $buttonSave = New-Object System.Windows.Forms.Button
        $buttonSave.Text = 'Speichern'
        $buttonSave.SetBounds(350, 350, 100, 30)
        $form.Controls.Add($buttonSave)

        $buttonCancel = New-Object System.Windows.Forms.Button
        $buttonCancel.Text = 'Abbrechen'
        $buttonCancel.SetBounds(458, 350, 82, 30)
        $buttonCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
        $form.Controls.Add($buttonCancel)

        $form.CancelButton = $buttonCancel
        $form.AcceptButton = $buttonSave
        $form.add_Shown({
            if ($null -ne $script:SettingsForm) {
                $script:SettingsForm.Activate()
                $script:SettingsForm.BringToFront()
            }
        })

        $buttonBrowse.add_Click({
            $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
            try {
                $dialog.Description = 'Ordner mit Hintergrundbildern auswählen'
                $dialog.ShowNewFolderButton = $true
                if (Test-Path -LiteralPath $script:uiFolder.Text) {
                    $dialog.SelectedPath = $script:uiFolder.Text
                }
                if ($dialog.ShowDialog($script:SettingsForm) -eq [System.Windows.Forms.DialogResult]::OK) {
                    $script:uiFolder.Text = $dialog.SelectedPath
                    Update-SettingsCount
                }
            }
            finally {
                $dialog.Dispose()
            }
        })

        $buttonOpenFolder.add_Click({
            $folder = $script:uiFolder.Text.Trim()
            try { $folder = [Environment]::ExpandEnvironmentVariables($folder) } catch { }

            if (Test-Path -LiteralPath $folder -PathType Container) {
                Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$folder`""
            }
            else {
                [System.Windows.Forms.MessageBox]::Show(
                    $script:SettingsForm,
                    "Der Ordner `"$folder`" existiert nicht.",
                    $script:AppTitle,
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Warning
                ) | Out-Null
            }
        })

        $buttonSave.add_Click({
            $folder = $script:uiFolder.Text.Trim()

            if ([string]::IsNullOrWhiteSpace($folder)) {
                [System.Windows.Forms.MessageBox]::Show(
                    $script:SettingsForm,
                    'Bitte einen Bildordner auswählen.',
                    $script:AppTitle,
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Warning
                ) | Out-Null
                return
            }

            try {
                $folder = [System.IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($folder))
            }
            catch {
                [System.Windows.Forms.MessageBox]::Show(
                    $script:SettingsForm,
                    'Der angegebene Ordnerpfad ist ungültig.',
                    $script:AppTitle,
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Warning
                ) | Out-Null
                return
            }

            if (-not (Test-Path -LiteralPath $folder -PathType Container)) {
                $answer = [System.Windows.Forms.MessageBox]::Show(
                    $script:SettingsForm,
                    "Der Ordner `"$folder`" existiert nicht. Soll er erstellt werden?",
                    $script:AppTitle,
                    [System.Windows.Forms.MessageBoxButtons]::YesNo,
                    [System.Windows.Forms.MessageBoxIcon]::Question
                )
                if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }

                try {
                    [void][System.IO.Directory]::CreateDirectory($folder)
                }
                catch {
                    [System.Windows.Forms.MessageBox]::Show(
                        $script:SettingsForm,
                        "Der Ordner konnte nicht erstellt werden: $($_.Exception.Message)",
                        $script:AppTitle,
                        [System.Windows.Forms.MessageBoxButtons]::OK,
                        [System.Windows.Forms.MessageBoxIcon]::Error
                    ) | Out-Null
                    return
                }
            }

            $styleLabel = [string]$script:uiStyle.SelectedItem
            $style = 'Fill'
            if (-not [string]::IsNullOrWhiteSpace($styleLabel) -and $null -ne $script:StyleLabels[$styleLabel]) {
                $style = [string]$script:StyleLabels[$styleLabel]
            }

            $script:SettingsResult = @{
                Folder            = $folder
                IntervalMinutes   = [int]$script:uiInterval.Value
                Style             = $style
                Shuffle           = [bool]$script:uiShuffle.Checked
                IncludeSubfolders = [bool]$script:uiSubfolders.Checked
                ShowNotifications = [bool]$script:uiNotify.Checked
                Autostart         = [bool]$script:uiAutostart.Checked
                LockScreen        = [bool]$script:uiLockScreen.Checked
            }

            $script:SettingsForm.DialogResult = [System.Windows.Forms.DialogResult]::OK
        })

        $script:uiFolder.add_TextChanged({ Update-SettingsCount })
        $script:uiSubfolders.add_CheckedChanged({ Update-SettingsCount })

        Update-SettingsCount

        if ($form.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $applyConfig = $script:SettingsResult
        }
    }
    finally {
        $script:SettingsOpen = $false
        $script:SettingsResult = $null
        $script:SettingsForm = $null
        $form.Dispose()
    }

    if ($null -ne $applyConfig) {
        Apply-Settings -NewConfig $applyConfig
    }
}

function Initialize-Tray {
    $script:Notify = New-Object System.Windows.Forms.NotifyIcon
    $script:Notify.Icon = [System.Drawing.SystemIcons]::Application
    $script:Notify.Text = $script:AppTitle
    $script:Notify.Visible = $true

    $menu = New-Object System.Windows.Forms.ContextMenuStrip

    $itemSettings = $menu.Items.Add('Einstellungen…')
    $itemNext = $menu.Items.Add('Nächstes Bild')
    $itemFolder = $menu.Items.Add('Bildordner öffnen')
    [void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
    $itemExit = $menu.Items.Add('Beenden')

    $itemSettings.add_Click({ Show-SettingsDialog })
    $itemNext.add_Click({ Update-Wallpaper -Manual })
    $itemFolder.add_Click({
        $folder = [string]$script:Config.Folder
        if (Test-Path -LiteralPath $folder -PathType Container) {
            Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$folder`""
        }
        else {
            Show-Balloon 'Ordner nicht gefunden' "Der Ordner `"$folder`" existiert nicht." ([System.Windows.Forms.ToolTipIcon]::Warning)
        }
    })
    $itemExit.add_Click({
        if ($null -ne $script:Timer) { $script:Timer.Stop() }
        if ($null -ne $script:StartupTimer) { $script:StartupTimer.Stop() }
        if ($null -ne $script:Notify) {
            $script:Notify.Visible = $false
            $script:Notify.Dispose()
            $script:Notify = $null
        }
        [System.Windows.Forms.Application]::ExitThread()
    })

    $script:Notify.ContextMenuStrip = $menu
    $script:Notify.add_DoubleClick({ Show-SettingsDialog })
}

# ---------------------------------------------------------------------------
# Start
# ---------------------------------------------------------------------------

[System.Windows.Forms.Application]::EnableVisualStyles()

$script:Config = Read-Config

$createdNew = $false
$script:Mutex = [System.Threading.Mutex]::new($true, 'Local\HintergrundBildWechsler.SingleInstance', [ref]$createdNew)

if (-not $createdNew) {
    $script:Mutex.Dispose()
    return
}

try {
    $firstRun = -not (Test-Path -LiteralPath $script:ConfigPath)

    Initialize-Tray
    Ensure-WallpaperFolder

    if ($firstRun) { Save-Config }

    $script:Timer = New-Object System.Windows.Forms.Timer
    $script:Timer.add_Tick({ Update-Wallpaper })
    Restart-Timer

    $script:StartupTimer = New-Object System.Windows.Forms.Timer
    $script:StartupTimer.Interval = 700
    $script:StartupTimer.add_Tick({
        if ($null -ne $script:StartupTimer) {
            $script:StartupTimer.Stop()
            $script:StartupTimer.Dispose()
            $script:StartupTimer = $null
        }
        Update-Wallpaper -Startup
    })
    $script:StartupTimer.Start()

    $script:Context = New-Object System.Windows.Forms.ApplicationContext
    $bitness = if ([Environment]::Is64BitProcess) { '64' } else { '32' }
    Write-Log "Programm gestartet (PowerShell $($PSVersionTable.PSVersion), $bitness-Bit)."

    [System.Windows.Forms.Application]::Run($script:Context)
}
finally {
    if ($null -ne $script:StartupTimer) {
        $script:StartupTimer.Stop()
        $script:StartupTimer.Dispose()
        $script:StartupTimer = $null
    }
    if ($null -ne $script:Timer) {
        $script:Timer.Stop()
        $script:Timer.Dispose()
        $script:Timer = $null
    }
    if ($null -ne $script:Notify) {
        $script:Notify.Visible = $false
        $script:Notify.Dispose()
        $script:Notify = $null
    }
    try { $script:Mutex.ReleaseMutex() } catch { }
    if ($null -ne $script:Mutex) {
        $script:Mutex.Dispose()
        $script:Mutex = $null
    }
    Write-Log 'Programm beendet.'
}
