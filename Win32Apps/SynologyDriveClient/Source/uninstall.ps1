#Requires -RunAsAdministrator
<#
    Synology Drive Client – Deinstallation fuer Intune Win32-Deployment
#>

$ErrorActionPreference = 'SilentlyContinue'

# Produkt in der Registry suchen (32- und 64-Bit-Pfade)
$RegPaths = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
)

$Entry = Get-ItemProperty $RegPaths -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -like 'Synology Drive Client*' } |
    Select-Object -First 1

if (-not $Entry) {
    Write-Output 'Synology Drive Client nicht gefunden – nichts zu tun.'
    exit 0
}

Write-Output "Deinstalliere: $($Entry.DisplayName) $($Entry.DisplayVersion)"

# Deinstallation per MSI-Produktcode
$ProductCode = $Entry.PSChildName
$ArgList = '/x', $ProductCode, '/qn',
           '/l*v', "`"$env:TEMP\SynologyDriveClient_Uninstall.log`""

$Proc = Start-Process msiexec.exe -ArgumentList $ArgList -Wait -PassThru
Write-Output "MSI-Exitcode: $($Proc.ExitCode)"

# Konfigurationsverzeichnis bereinigen
$ConfigDir = 'C:\ProgramData\SynologyDriveClient'
if (Test-Path $ConfigDir) {
    Remove-Item -Path $ConfigDir -Recurse -Force -ErrorAction SilentlyContinue
}

exit $Proc.ExitCode
