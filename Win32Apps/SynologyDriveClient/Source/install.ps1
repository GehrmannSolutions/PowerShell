#Requires -RunAsAdministrator
<#
    Synology Drive Client – Intune Win32-Deployment
    Laeuft als SYSTEM-Kontext. Legt die Konfigurationsdatei unter
    C:\ProgramData\SynologyDriveClient\ ab, damit der Client sie beim
    ersten Benutzer-Login einlesen kann.
#>

$ErrorActionPreference = 'Stop'

$ConfigDir  = 'C:\ProgramData\SynologyDriveClient'
$ConfigDest = "$ConfigDir\config.json"
$MsiName    = 'SynologyDriveClient-x64.msi'
$MsiPath    = Join-Path $PSScriptRoot $MsiName
$ConfigSrc  = Join-Path $PSScriptRoot 'config.json'

# --- Konfigurationsverzeichnis anlegen ---
if (-not (Test-Path $ConfigDir)) {
    New-Item -ItemType Directory -Path $ConfigDir -Force | Out-Null
}

# Benutzer duerfen lesen (Synology Drive Client liest die Datei im User-Kontext)
$Acl  = Get-Acl $ConfigDir
$Rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
    'BUILTIN\Users', 'ReadAndExecute',
    'ContainerInherit,ObjectInherit', 'None', 'Allow'
)
$Acl.AddAccessRule($Rule)
Set-Acl -Path $ConfigDir -AclObject $Acl

# Konfiguration ablegen
Copy-Item -Path $ConfigSrc -Destination $ConfigDest -Force

# --- MSI installieren ---
if (-not (Test-Path $MsiPath)) {
    Write-Error "MSI nicht gefunden: $MsiPath"
    exit 1
}

$ArgList = '/i', "`"$MsiPath`"", '/qn',
           "CONFIGPATH=`"$ConfigDest`"",
           '/l*v', "`"$env:TEMP\SynologyDriveClient_Install.log`""

$Proc = Start-Process msiexec.exe -ArgumentList $ArgList -Wait -PassThru
Write-Output "MSI-Exitcode: $($Proc.ExitCode)"
exit $Proc.ExitCode
