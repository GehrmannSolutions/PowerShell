<#
    .SYNOPSIS
    Erstellt das .intunewin-Paket fuer den Synology Drive Client.

    .DESCRIPTION
    Benoetigt das Microsoft Win32 Content Prep Tool (IntuneWinAppUtil.exe).
    Download: https://github.com/microsoft/Microsoft-Win32-Content-Prep-Tool

    Legt IntuneWinAppUtil.exe am besten direkt neben dieses Skript.
    Das fertige .intunewin landet in .\Output\.

    Konfiguration: config.example.json nach Source\config.json kopieren und
    Server/Benutzer/Passwort eintragen. Source\config.json ist per .gitignore
    ausgeschlossen und wird nie ins Repository uebertragen.

    .NOTES
    Intune-Einstellungen nach dem Upload:
      Install-Befehl:
        powershell.exe -ExecutionPolicy Bypass -File install.ps1
      Uninstall-Befehl:
        powershell.exe -ExecutionPolicy Bypass -File uninstall.ps1
      Erkennungsregel:
        Benutzerdefiniertes Skript -> Detection\detect.ps1
      Installationskontext: System
#>

$ToolName   = 'IntuneWinAppUtil.exe'
$SourceDir  = Join-Path $PSScriptRoot 'Source'
$SetupFile  = 'install.ps1'
$OutputDir  = Join-Path $PSScriptRoot 'Output'
$ToolPath   = Join-Path $PSScriptRoot $ToolName

# Pruefe ob Konfiguration vorhanden und ausgefuellt ist
$ConfigFile    = Join-Path $SourceDir 'config.json'
$ConfigExample = Join-Path $PSScriptRoot 'config.example.json'
if (-not (Test-Path $ConfigFile)) {
    Copy-Item -Path $ConfigExample -Destination $ConfigFile
    Write-Error "Source\config.json fehlte und wurde aus config.example.json angelegt. Bitte Zugangsdaten eintragen und Skript erneut starten."
    exit 1
}
if ((Get-Content $ConfigFile -Raw) -match 'NAS-IP-ODER-DDNS|PASSWORT-HIER-EINTRAGEN') {
    Write-Error "Source\config.json enthaelt noch Platzhalter. Bitte Server und Passwort eintragen."
    exit 1
}

# Pruefe ob MSI vorhanden ist
$MsiFiles = Get-ChildItem -Path $SourceDir -Filter '*.msi' -ErrorAction SilentlyContinue
if (-not $MsiFiles) {
    Write-Warning "Kein MSI in $SourceDir gefunden."
    Write-Warning "Bitte das Synology Drive Client MSI (x64) herunterladen und nach Source\ kopieren."
    Write-Warning "Download: https://www.synology.com/de-de/support/download"
}

# Pruefe ob Tool vorhanden
if (-not (Test-Path $ToolPath)) {
    Write-Error @"
IntuneWinAppUtil.exe nicht gefunden.
Bitte herunterladen von:
  https://github.com/microsoft/Microsoft-Win32-Content-Prep-Tool/releases/latest
und nach $PSScriptRoot kopieren.
"@
    exit 1
}

# Output-Verzeichnis leeren
if (Test-Path $OutputDir) {
    Get-ChildItem $OutputDir -Filter '*.intunewin' | Remove-Item -Force
}

Write-Output 'Erstelle .intunewin-Paket ...'

$ArgList = @(
    '-c', "`"$SourceDir`""
    '-s', $SetupFile
    '-o', "`"$OutputDir`""
    '-q'
)

$Proc = Start-Process -FilePath $ToolPath -ArgumentList $ArgList -Wait -PassThru -NoNewWindow

if ($Proc.ExitCode -eq 0) {
    $OutFile = Get-ChildItem $OutputDir -Filter '*.intunewin' | Select-Object -First 1
    Write-Output "Fertig: $($OutFile.FullName)"
} else {
    Write-Error "IntuneWinAppUtil.exe Fehler (Exit $($Proc.ExitCode))"
    exit $Proc.ExitCode
}
