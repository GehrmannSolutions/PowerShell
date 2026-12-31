<#
    Erkennungsregel fuer Intune – Synology Drive Client
    Prueft ob die App installiert ist und gibt Version aus.
    Exit 0 = gefunden, Exit 1 = nicht gefunden.
#>

$MinVersion = [Version]'3.2.0'

$RegPaths = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
)

$Entry = Get-ItemProperty $RegPaths -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -like 'Synology Drive Client*' } |
    Select-Object -First 1

if ($Entry) {
    $InstalledVersion = [Version]($Entry.DisplayVersion -replace '[^0-9.]')
    if ($InstalledVersion -ge $MinVersion) {
        Write-Output "Gefunden: $($Entry.DisplayName) $($Entry.DisplayVersion)"
        exit 0
    }
}

exit 1
