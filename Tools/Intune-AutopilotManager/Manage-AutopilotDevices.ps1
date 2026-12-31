<#
.SYNOPSIS
    Verwaltet Windows Autopilot-Geraete ueber die Microsoft Graph API.

.DESCRIPTION
    Liest und verwaltet Autopilot-Geraete direkt per Graph API - zeigt immer
    den aktuellen Stand, unabhaengig vom Intune-Portal-Cache.

    Modi:
    - List   : Alle Geraete auflisten (Status, Group Tag, Benutzer, Profil)
    - Update : Group Tag und/oder zugewiesenen Benutzer aendern
    - Delete : Geraet aus Autopilot entfernen
    - Export : Alle Geraete als CSV exportieren

.PARAMETER Mode
    Betriebsmodus: List, Update, Delete oder Export.

.PARAMETER SerialNumber
    Seriennummer zur Geraetesuche (Teilstring moeglich).

.PARAMETER DeviceId
    Autopilot-Geraete-ID (GUID) fuer Update/Delete als Alternative zur Seriennummer.

.PARAMETER GroupTag
    Neuer Group Tag (Update-Modus).

.PARAMETER AssignedUser
    UPN des zuzuweisenden Benutzers (Update-Modus). Leerstring '' hebt Zuweisung auf.

.PARAMETER ExportPath
    Zielpfad fuer den CSV-Export. Standard: Skriptverzeichnis\autopilot-export_DATUM.csv

.EXAMPLE
    # Alle Geraete auflisten
    .\Manage-AutopilotDevices.ps1 -Mode List

.EXAMPLE
    # Geraet per Seriennummer suchen
    .\Manage-AutopilotDevices.ps1 -Mode List -SerialNumber "SN12345678"

.EXAMPLE
    # Group Tag aendern
    .\Manage-AutopilotDevices.ps1 -Mode Update -SerialNumber "SN12345678" -GroupTag "Marketing"

.EXAMPLE
    # Benutzer-Zuweisung aufheben
    .\Manage-AutopilotDevices.ps1 -Mode Update -SerialNumber "SN12345678" -AssignedUser ""

.EXAMPLE
    # Geraet aus Autopilot entfernen
    .\Manage-AutopilotDevices.ps1 -Mode Delete -SerialNumber "SN12345678"

.EXAMPLE
    # Alle Geraete exportieren
    .\Manage-AutopilotDevices.ps1 -Mode Export

.NOTES
    Erfordert:
    - PowerShell 7+ oder Windows PowerShell 5.1
    - Microsoft.Graph.Authentication Modul
    - Berechtigung: DeviceManagementServiceConfig.ReadWrite.All
      (fuer List/Export genuegt DeviceManagementServiceConfig.Read.All)

.AUTHOR
    Marius Gehrmann - Business IT Solutions
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory, HelpMessage = "Modus: List, Update, Delete oder Export")]
    [ValidateSet('List', 'Update', 'Delete', 'Export', 'Sync')]
    [string]$Mode,

    [Parameter(HelpMessage = "Seriennummer zur Geraetesuche (Teilstring moeglich)")]
    [string]$SerialNumber,

    [Parameter(HelpMessage = "Autopilot-Geraete-ID (GUID)")]
    [string]$DeviceId,

    [Parameter(HelpMessage = "Neuer Group Tag (Update-Modus)")]
    [string]$GroupTag,

    [Parameter(HelpMessage = "UPN des Benutzers (Update-Modus, leer = Zuweisung aufheben)")]
    [string]$AssignedUser,

    [Parameter(HelpMessage = "Zielpfad fuer CSV-Export")]
    [string]$ExportPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ============================================================================
# Transcript
# ============================================================================

$logDir = Join-Path $PSScriptRoot "Logs"
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir | Out-Null }
$logFile = Join-Path $logDir "autopilot-$(Get-Date -Format 'yyyy-MM-dd_HH-mm-ss').log"
Start-Transcript -Path $logFile -Append | Out-Null
Write-Host "Log: $logFile" -ForegroundColor DarkGray

# ============================================================================
# Hilfsfunktionen
# ============================================================================

function Exit-Script {
    param([int]$ExitCode = 0)
    Stop-Transcript -ErrorAction SilentlyContinue | Out-Null
    Write-Host ""
    Read-Host "Druecke Enter zum Beenden"
    exit $ExitCode
}

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('Info', 'Success', 'Warning', 'Error')]
        [string]$Level = 'Info'
    )
    $colors = @{ Info = 'Cyan'; Success = 'Green'; Warning = 'Yellow'; Error = 'Red' }
    Write-Host "[$(Get-Date -Format 'HH:mm:ss')] $Message" -ForegroundColor $colors[$Level]
}

function Invoke-GraphGet {
    <#
    .SYNOPSIS
        GET-Anfrage gegen Graph API mit automatischem Paging.
    #>
    param([string]$Uri)

    $results = [System.Collections.Generic.List[object]]::new()
    $nextUri  = $Uri

    do {
        $response = Invoke-MgGraphRequest -Uri $nextUri -Method GET -OutputType PSObject
        if ($response.value) { $results.AddRange([object[]]$response.value) }
        $nextUri = if ($response.PSObject.Properties['@odata.nextLink']) { $response.'@odata.nextLink' } else { $null }
    } while ($nextUri)

    return $results
}

function Format-Device {
    param($d)
    [PSCustomObject]@{
        SerialNumber    = $d.serialNumber
        Model           = $d.model
        Manufacturer    = $d.manufacturer
        GroupTag        = $d.groupTag
        AssignedUser    = $d.userPrincipalName
        EnrollmentState = $d.enrollmentState
        ProfileStatus   = $d.deploymentProfileAssignmentStatus
        LastContact     = if ($d.lastContactedDateTime) { [datetime]$d.lastContactedDateTime } else { $null }
        DeviceId        = $d.id
        AzureAdDeviceId = $d.azureAdDeviceId
        ManagedDeviceId = $d.managedDeviceId
    }
}

function Show-DeviceTable {
    param([object[]]$Devices)

    if (-not $Devices -or $Devices.Count -eq 0) {
        Write-Log "Keine Geraete gefunden." -Level Warning
        return
    }

    $colWidths = @{ SN = 22; User = 32; Tag = 16; Profile = 22; Enr = 14 }

    Write-Host ""
    Write-Host ("  {0,-$($colWidths.SN)} {1,-$($colWidths.User)} {2,-$($colWidths.Tag)} {3,-$($colWidths.Profile)} {4,-$($colWidths.Enr)} {5}" -f `
        "Seriennummer", "Benutzer", "Group Tag", "Profil-Status", "Enr.Status", "Letzter Kontakt") `
        -ForegroundColor White
    Write-Host ("  " + ([string]"-" * 120)) -ForegroundColor DarkGray

    $i = 1
    foreach ($d in $Devices) {
        $lastContact = if ($d.LastContact) { $d.LastContact.ToString('yyyy-MM-dd HH:mm') } else { "—" }
        $user        = if ($d.AssignedUser) { $d.AssignedUser } else { "—" }
        $tag         = if ($d.GroupTag) { $d.GroupTag } else { "—" }

        $profileColor = switch ($d.ProfileStatus) {
            'assigned'                { 'Green' }
            'assignedUnkownSyncState' { 'Yellow' }
            'notAssigned'             { 'Gray' }
            default                   { 'DarkYellow' }
        }

        Write-Host ("  [{0,2}] {1,-$($colWidths.SN - 5)} {2,-$($colWidths.User)} {3,-$($colWidths.Tag)} " -f `
            $i, $d.SerialNumber, $user, $tag) -NoNewline
        Write-Host ("{0,-$($colWidths.Profile)} " -f $d.ProfileStatus) -ForegroundColor $profileColor -NoNewline
        Write-Host ("{0,-$($colWidths.Enr)} {1}" -f $d.EnrollmentState, $lastContact) -ForegroundColor DarkGray
        $i++
    }

    Write-Host ""
    Write-Log "Gesamt: $($Devices.Count) Geraet(e)" -Level Info
}

# ============================================================================
# Modul & Verbindung
# ============================================================================

if (-not (Get-Module -ListAvailable -Name Microsoft.Graph.Authentication)) {
    Write-Log "Installiere Microsoft.Graph.Authentication..." -Level Warning
    Install-Module Microsoft.Graph.Authentication -Force -AllowClobber -Scope CurrentUser
}
Import-Module Microsoft.Graph.Authentication -ErrorAction Stop

$scopes = if ($Mode -in 'Update', 'Delete', 'Sync') {
    'DeviceManagementServiceConfig.ReadWrite.All'
} else {
    'DeviceManagementServiceConfig.Read.All'
}

Write-Log "Verbinde zu Microsoft Graph (Scope: $scopes)..."
Connect-MgGraph -Scopes $scopes -NoWelcome -ErrorAction Stop

$ctx = Get-MgContext
Write-Log "Verbunden: $($ctx.Account) | Tenant: $($ctx.TenantId)" -Level Success

# ============================================================================
# Modus: Sync (Autopilot-Service -> Intune synchronisieren)
# ============================================================================

if ($Mode -eq 'Sync') {
    Write-Log "Starte Autopilot-Sync (Autopilot-Service -> Intune)..."
    try {
        Invoke-MgGraphRequest -Uri 'https://graph.microsoft.com/beta/deviceManagement/windowsAutopilotSettings/sync' `
            -Method POST | Out-Null
        Write-Log "Sync ausgeloest. Warte ca. 60 Sekunden und fuhre dann 'List' aus." -Level Success
        Write-Log "Tipp: Microsoft benoetigt manchmal bis zu 10 Minuten fuer den vollstaendigen Abgleich." -Level Warning
    } catch {
        Write-Log "Sync fehlgeschlagen: $($_.Exception.Message)" -Level Error
        Exit-Script 1
    }
    Exit-Script 0
}

# ============================================================================
# Geraete laden
# ============================================================================

$baseUri = 'https://graph.microsoft.com/beta/deviceManagement/windowsAutopilotDeviceIdentities'

Write-Log "Lade Autopilot-Geraete direkt per Graph..."
$rawDevices = Invoke-GraphGet -Uri $baseUri
Write-Log "$($rawDevices.Count) Geraet(e) geladen." -Level Success

if ($rawDevices.Count -eq 0) {
    Write-Log "Keine Autopilot-Geraete im Tenant." -Level Warning
    Exit-Script 0
}

# Filter anwenden
if ($SerialNumber) {
    $rawDevices = @($rawDevices | Where-Object { $_.serialNumber -like "*$SerialNumber*" })
    if ($rawDevices.Count -eq 0) {
        Write-Log "Kein Geraet mit Seriennummer wie '$SerialNumber' gefunden." -Level Warning
        Exit-Script 0
    }
    Write-Log "$($rawDevices.Count) Treffer fuer '$SerialNumber'."
}
if ($DeviceId) {
    $rawDevices = @($rawDevices | Where-Object { $_.id -eq $DeviceId })
    if ($rawDevices.Count -eq 0) {
        Write-Log "Kein Geraet mit ID '$DeviceId' gefunden." -Level Warning
        Exit-Script 0
    }
}

$devices = @($rawDevices | ForEach-Object { Format-Device $_ })

# ============================================================================
# Modus: List
# ============================================================================

if ($Mode -eq 'List') {
    Show-DeviceTable -Devices $devices
}

# ============================================================================
# Modus: Export
# ============================================================================

if ($Mode -eq 'Export') {
    Show-DeviceTable -Devices $devices

    if (-not $ExportPath) {
        $ExportPath = Join-Path $PSScriptRoot "autopilot-export_$(Get-Date -Format 'yyyy-MM-dd').csv"
    }

    $devices | Select-Object SerialNumber, Model, Manufacturer, GroupTag, AssignedUser,
        EnrollmentState, ProfileStatus, LastContact,
        DeviceId, AzureAdDeviceId, ManagedDeviceId |
        Export-Csv -Path $ExportPath -Encoding UTF8 -NoTypeInformation

    Write-Log "Exportiert: $ExportPath" -Level Success
}

# ============================================================================
# Einzelgeraet auswaehlen (fuer Update/Delete)
# ============================================================================

if ($Mode -in 'Update', 'Delete') {
    $target = $null

    if ($devices.Count -eq 1) {
        $target = $devices[0]
    } else {
        Write-Log "$($devices.Count) Geraete gefunden - bitte auswaehlen:" -Level Warning
        Show-DeviceTable -Devices $devices
        do {
            $sel = Read-Host "Index eingeben (1-$($devices.Count))"
            $idx = [int]$sel - 1
        } while ($idx -lt 0 -or $idx -ge $devices.Count)
        $target = $devices[$idx]
    }

    Write-Host ""
    Write-Host "  Geraet: $($target.SerialNumber) | $($target.Manufacturer) $($target.Model)" -ForegroundColor White
    Write-Host "  Group Tag:  $($target.GroupTag)" -ForegroundColor Gray
    Write-Host "  Benutzer:   $($target.AssignedUser)" -ForegroundColor Gray
    Write-Host ""

    # ============================================================================
    # Modus: Update
    # ============================================================================

    if ($Mode -eq 'Update') {
        if (-not $PSBoundParameters.ContainsKey('GroupTag') -and -not $PSBoundParameters.ContainsKey('AssignedUser')) {
            Write-Log "Fuer Update muss -GroupTag und/oder -AssignedUser angegeben werden." -Level Error
            Exit-Script 1
        }

        if ($PSBoundParameters.ContainsKey('GroupTag')) {
            Write-Log "  Group Tag:  '$($target.GroupTag)' -> '$GroupTag'"
        }
        if ($PSBoundParameters.ContainsKey('AssignedUser')) {
            $newUser = if ($AssignedUser) { $AssignedUser } else { "(aufgehoben)" }
            Write-Log "  Benutzer:   '$($target.AssignedUser)' -> $newUser"
        }
        Write-Host ""

        $confirm = Read-Host "Aenderung speichern? (j/n)"
        if ($confirm -ne 'j') {
            Write-Log "Abgebrochen." -Level Warning
            Exit-Script 0
        }

        $body = [ordered]@{}
        if ($PSBoundParameters.ContainsKey('GroupTag'))    { $body.groupTag          = $GroupTag }
        if ($PSBoundParameters.ContainsKey('AssignedUser')) { $body.userPrincipalName = $AssignedUser }

        Invoke-MgGraphRequest -Uri "$baseUri/$($target.DeviceId)/updateDeviceProperties" `
            -Method POST -Body ($body | ConvertTo-Json) -ContentType 'application/json' | Out-Null

        Write-Log "Geraet aktualisiert." -Level Success
    }

    # ============================================================================
    # Modus: Delete
    # ============================================================================

    if ($Mode -eq 'Delete') {
        Write-Host "  ACHTUNG: Das Geraet wird unwiderruflich aus Autopilot entfernt!" -ForegroundColor Red
        Write-Host ""

        $confirm = Read-Host "Zur Bestaetigung 'LOESCHEN' eingeben"
        if ($confirm -ne 'LOESCHEN') {
            Write-Log "Abgebrochen." -Level Warning
            Exit-Script 0
        }

        Invoke-MgGraphRequest -Uri "$baseUri/$($target.DeviceId)" -Method DELETE | Out-Null
        Write-Log "Geraet '$($target.SerialNumber)' geloescht." -Level Success
    }
}

# ============================================================================
# Ende
# ============================================================================

Stop-Transcript -ErrorAction SilentlyContinue | Out-Null
Write-Host ""
Write-Host "Log: $logFile" -ForegroundColor DarkGray
Read-Host "Druecke Enter zum Beenden"
