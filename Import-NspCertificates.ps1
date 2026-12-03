<#
.SYNOPSIS
    Importiert PKCS#12-Zertifikate (.p12/.pfx) inkl. privatem Schluessel per OData in NoSpamProxy.

.DESCRIPTION
    Liest alle .p12/.pfx-Dateien aus einem Ordner, ermittelt das zugehoerige Passwort aus einer
    Textdatei und laedt jedes Zertifikat ueber
    POST /odata/v4/CertificateConfigurations/UploadCertificate hoch.

    Passwortdatei-Zuordnung (in dieser Reihenfolge):
      1. KMS-Export-Schema:
         certificate_for_<adresse>_valid_till_<datum>.p12
         -> pass_for_<adresse>_certificate_valid_till_<datum>.txt
      2. Gleicher Dateiname mit .txt:  <name>.p12 -> <name>.txt

.PARAMETER Url
    NoSpamProxy-URL, z. B. https://firma.cloud.nospamproxy.com oder
    https://firma.cloud.nospamproxy.com/odata/v4

.PARAMETER ApiKey
    NoSpamProxy API-Key (Personal Access Token).

.PARAMETER Directory
    Ordner mit den Zertifikatsdateien und den Passwort-Textdateien.

.PARAMETER ResultFile
    Optionaler Pfad fuer eine CSV-Datei mit dem Ergebnis je Zertifikat.

.EXAMPLE
    .\Import-NspCertificates.ps1 -Url https://firma.cloud.nospamproxy.com -ApiKey 0400... -Directory C:\Export

.EXAMPLE
    .\Import-NspCertificates.ps1 -Url https://firma.cloud.nospamproxy.com -ApiKey 0400... -Directory C:\Export -WhatIf
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)][string] $Url,
    [Parameter(Mandatory = $true)][string] $ApiKey,
    [Parameter(Mandatory = $true)][string] $Directory,
    [string] $ResultFile
)

$ErrorActionPreference = 'Stop'
$ScriptVersion = '1.0.0 (Build 1, 2026-12-03)'

$parsed = $null
if (-not [Uri]::TryCreate($Url.Trim(), [UriKind]::Absolute, [ref]$parsed) -or $parsed.Scheme -ne 'https') {
    throw "Ungueltige URL '$Url'. Erwartet wird eine https-URL."
}
$rootUrl = $parsed.GetLeftPart([UriPartial]::Authority)
$odataUrl = "$rootUrl/odata/v4"

if (-not (Test-Path -LiteralPath $Directory -PathType Container)) {
    throw "Ordner '$Directory' wurde nicht gefunden."
}

$script:Token = $null
$script:TokenExpiry = [DateTimeOffset]::MinValue

function Get-NspToken {
    if ($script:Token -and $script:TokenExpiry -gt [DateTimeOffset]::UtcNow.AddSeconds(60)) {
        return $script:Token
    }
    try {
        $login = Invoke-RestMethod -Uri "$rootUrl/api/identity-service/account/login/pat" -Method Get `
            -Headers @{ Authorization = "Bearer $ApiKey"; Accept = 'application/json' } -TimeoutSec 30
    }
    catch {
        $code = $_.Exception.Response.StatusCode.value__
        throw "Anmeldung an NoSpamProxy fehlgeschlagen (HTTP $code). API-Key und URL pruefen."
    }
    $token = if ($login.token) { $login.token } else { $login.access_token }
    if (-not $token) { throw 'Anmeldung lieferte kein Token.' }
    $script:Token = $token
    $script:TokenExpiry = [DateTimeOffset]::UtcNow.AddMinutes(55)
    return $script:Token
}

function Get-PasswordFile([IO.FileInfo] $File) {
    $candidates = @()
    if ($File.BaseName -match '^certificate_for_(.+)_valid_till_(.+)$') {
        $candidates += "pass_for_$($Matches[1])_certificate_valid_till_$($Matches[2]).txt"
    }
    $candidates += "$($File.BaseName).txt"
    foreach ($name in $candidates) {
        $path = Join-Path $File.DirectoryName $name
        if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    }
    return $null
}

function Get-CertificateCount {
    $r = Invoke-RestMethod -Uri "$odataUrl/CertificateConfigurations?`$count=true&`$top=0" `
        -Headers @{ Authorization = "Bearer $(Get-NspToken)" } -TimeoutSec 60
    return [int]$r.'@odata.count'
}

Write-Host "NoSpamProxy KeyImport $ScriptVersion"
Write-Host "Ziel:   $odataUrl"
Write-Host "Ordner: $Directory"

$files = @(Get-ChildItem -LiteralPath $Directory -File | Where-Object { $_.Extension -in '.p12', '.pfx' } | Sort-Object Name)
if ($files.Count -eq 0) { throw "Keine .p12/.pfx-Dateien in '$Directory' gefunden." }

$before = Get-CertificateCount
Write-Host "Zertifikate im NoSpamProxy vorher: $before"
Write-Host "Gefundene Zertifikatsdateien:      $($files.Count)"

$results = New-Object System.Collections.Generic.List[object]
$i = 0
foreach ($file in $files) {
    $i++
    Write-Progress -Activity 'Zertifikate importieren' -Status $file.Name -PercentComplete ($i * 100 / $files.Count)

    $pwPath = Get-PasswordFile $file
    if (-not $pwPath) {
        $results.Add([pscustomobject]@{ File = $file.Name; Status = 'NO_PASSWORD_FILE'; Detail = '' })
        Write-Warning "$($file.Name): keine Passwortdatei gefunden"
        continue
    }

    if (-not $PSCmdlet.ShouldProcess($file.Name, 'Zertifikat hochladen')) {
        $results.Add([pscustomobject]@{ File = $file.Name; Status = 'SKIPPED (WhatIf)'; Detail = (Split-Path $pwPath -Leaf) })
        continue
    }

    $body = @{
        Certificate = [Convert]::ToBase64String([IO.File]::ReadAllBytes($file.FullName))
        Password    = (Get-Content -LiteralPath $pwPath -Raw).Trim()
    } | ConvertTo-Json

    try {
        $resp = Invoke-WebRequest -Uri "$odataUrl/CertificateConfigurations/UploadCertificate" -Method Post `
            -Headers @{ Authorization = "Bearer $(Get-NspToken)" } -ContentType 'application/json' `
            -Body $body -UseBasicParsing -TimeoutSec 120
        $results.Add([pscustomobject]@{ File = $file.Name; Status = 'OK'; Detail = "HTTP $($resp.StatusCode)" })
    }
    catch {
        $code = $_.Exception.Response.StatusCode.value__
        $msg = if ($_.ErrorDetails.Message) { $_.ErrorDetails.Message } else { $_.Exception.Message }
        $results.Add([pscustomobject]@{ File = $file.Name; Status = 'ERROR'; Detail = "HTTP $code $msg" })
        Write-Warning "$($file.Name): HTTP $code $msg"
    }
}
Write-Progress -Activity 'Zertifikate importieren' -Completed

$after = Get-CertificateCount
Write-Host ''
$results | Group-Object Status | Select-Object Name, Count | Format-Table -AutoSize | Out-Host
Write-Host "Zertifikate im NoSpamProxy nachher: $after (vorher: $before)"

if ($ResultFile) {
    $results | Export-Csv -LiteralPath $ResultFile -NoTypeInformation -Encoding UTF8
    Write-Host "Ergebnis gespeichert: $ResultFile"
}

$failed = @($results | Where-Object { $_.Status -in 'ERROR', 'NO_PASSWORD_FILE' })
if ($failed.Count -gt 0) {
    $failed | Format-Table File, Status, Detail -Wrap | Out-Host
    exit 1
}
exit 0
