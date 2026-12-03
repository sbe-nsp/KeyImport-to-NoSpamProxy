<#
.SYNOPSIS
    Importiert PKCS#12-Zertifikate (.p12/.pfx) inkl. privatem Schluessel per OData in NoSpamProxy.

.DESCRIPTION
    Liest alle .p12/.pfx-Dateien aus einem Ordner, ermittelt das passende Passwort aus den
    Textdateien im selben Ordner und laedt jedes Zertifikat ueber
    POST /odata/v4/CertificateConfigurations/UploadCertificate hoch.

    Jedes Passwort wird vor dem Upload lokal gegen die Zertifikatsdatei geprueft.
    Passwortsuche je Zertifikat:
      1. Textdatei mit passendem Namen:
         - KMS-Export: certificate_for_<adresse>_valid_till_<datum>.p12
                       -> pass_for_<adresse>_certificate_valid_till_<datum>.txt
         - <name>.p12 -> <name>.txt
      2. Passt keine davon, werden alle Textdateien im Ordner nacheinander durchprobiert
         (noch nicht zugeordnete zuerst).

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
$ScriptVersion = '1.1.0 (Build 2, 2026-12-03)'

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

function Get-CertificateCount {
    $r = Invoke-RestMethod -Uri "$odataUrl/CertificateConfigurations?`$count=true&`$top=0" `
        -Headers @{ Authorization = "Bearer $(Get-NspToken)" } -TimeoutSec 60
    return [int]$r.'@odata.count'
}

# EphemeralKeySet vermeidet, dass beim Pruefen Schluessel im Benutzerprofil abgelegt werden (ab .NET 4.7.2).
$script:KeyFlags = [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::UserKeySet
if ([Enum]::GetNames([System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]) -contains 'EphemeralKeySet') {
    $script:KeyFlags = [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]'EphemeralKeySet'
}

function Test-Pkcs12Password([byte[]] $Bytes, [string] $Password) {
    $cert = $null
    try {
        $cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 -ArgumentList $Bytes, $Password, $script:KeyFlags
        return $true
    }
    catch { return $false }
    finally { if ($cert) { $cert.Dispose() } }
}

function Get-NamedPasswordFile([IO.FileInfo] $File) {
    $names = @()
    if ($File.BaseName -match '^certificate_for_(.+)_valid_till_(.+)$') {
        $names += "pass_for_$($Matches[1])_certificate_valid_till_$($Matches[2]).txt"
    }
    $names += "$($File.BaseName).txt"
    foreach ($name in $names) {
        $path = Join-Path $File.DirectoryName $name
        if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    }
    return $null
}

function Find-Password([IO.FileInfo] $File, [byte[]] $Bytes) {
    $named = Get-NamedPasswordFile $File
    if ($named) {
        $entry = $script:Passwords | Where-Object Path -eq $named | Select-Object -First 1
        if ($entry -and (Test-Pkcs12Password $Bytes $entry.Password)) {
            return [pscustomobject]@{ Entry = $entry; Method = 'Name' }
        }
    }

    # Unbenutzte Passwortdateien zuerst, damit 1:1-Zuordnungen schnell gefunden werden.
    $ordered = @($script:Passwords | Sort-Object Used, Name)
    $tried = @{}
    foreach ($entry in $ordered) {
        if ($entry.Path -eq $named -or $tried.ContainsKey($entry.Password)) { continue }
        $tried[$entry.Password] = $true
        if (Test-Pkcs12Password $Bytes $entry.Password) {
            return [pscustomobject]@{ Entry = $entry; Method = 'Durchprobiert' }
        }
    }
    return $null
}

Write-Host "NoSpamProxy KeyImport $ScriptVersion"
Write-Host "Ziel:   $odataUrl"
Write-Host "Ordner: $Directory"

$files = @(Get-ChildItem -LiteralPath $Directory -File | Where-Object { $_.Extension -in '.p12', '.pfx' } | Sort-Object Name)
if ($files.Count -eq 0) { throw "Keine .p12/.pfx-Dateien in '$Directory' gefunden." }

$script:Passwords = @(Get-ChildItem -LiteralPath $Directory -File -Filter *.txt | Sort-Object Name | ForEach-Object {
        [pscustomobject]@{ Name = $_.Name; Path = $_.FullName; Password = (Get-Content -LiteralPath $_.FullName -Raw).Trim(); Used = $false }
    })
Write-Host "Gefundene Zertifikatsdateien:      $($files.Count)"
Write-Host "Gefundene Passwortdateien:         $($script:Passwords.Count)"

$dryRun = $WhatIfPreference
if (-not $dryRun) {
    $before = Get-CertificateCount
    Write-Host "Zertifikate im NoSpamProxy vorher: $before"
}

$results = New-Object System.Collections.Generic.List[object]
$i = 0
foreach ($file in $files) {
    $i++
    Write-Progress -Activity 'Zertifikate importieren' -Status $file.Name -PercentComplete ($i * 100 / $files.Count)

    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    $match = Find-Password $file $bytes
    if (-not $match) {
        $results.Add([pscustomobject]@{ File = $file.Name; Status = 'NO_PASSWORD'; PasswordFile = ''; Detail = 'Kein passendes Passwort gefunden' })
        Write-Warning "$($file.Name): kein passendes Passwort gefunden"
        continue
    }
    $match.Entry.Used = $true
    $pwInfo = "$($match.Entry.Name) ($($match.Method))"

    if (-not $PSCmdlet.ShouldProcess($file.Name, "Zertifikat hochladen mit Passwort aus $pwInfo")) {
        $results.Add([pscustomobject]@{ File = $file.Name; Status = 'SKIPPED (WhatIf)'; PasswordFile = $pwInfo; Detail = '' })
        continue
    }

    $body = @{
        Certificate = [Convert]::ToBase64String($bytes)
        Password    = $match.Entry.Password
    } | ConvertTo-Json

    try {
        $resp = Invoke-WebRequest -Uri "$odataUrl/CertificateConfigurations/UploadCertificate" -Method Post `
            -Headers @{ Authorization = "Bearer $(Get-NspToken)" } -ContentType 'application/json' `
            -Body $body -UseBasicParsing -TimeoutSec 120
        $results.Add([pscustomobject]@{ File = $file.Name; Status = 'OK'; PasswordFile = $pwInfo; Detail = "HTTP $($resp.StatusCode)" })
    }
    catch {
        $code = $_.Exception.Response.StatusCode.value__
        $msg = if ($_.ErrorDetails.Message) { $_.ErrorDetails.Message } else { $_.Exception.Message }
        $results.Add([pscustomobject]@{ File = $file.Name; Status = 'ERROR'; PasswordFile = $pwInfo; Detail = "HTTP $code $msg" })
        Write-Warning "$($file.Name): HTTP $code $msg"
    }
}
Write-Progress -Activity 'Zertifikate importieren' -Completed

Write-Host ''
$results | Group-Object Status | Select-Object Name, Count | Format-Table -AutoSize | Out-Host
$bruteForced = @($results | Where-Object PasswordFile -like '*(Durchprobiert)')
if ($bruteForced.Count -gt 0) {
    Write-Host "Zuordnung durch Durchprobieren:"
    $bruteForced | Format-Table File, PasswordFile -AutoSize | Out-Host
}
if (-not $dryRun) {
    $after = Get-CertificateCount
    Write-Host "Zertifikate im NoSpamProxy nachher: $after (vorher: $before)"
}

if ($ResultFile) {
    $results | Export-Csv -LiteralPath $ResultFile -NoTypeInformation -Encoding UTF8 -WhatIf:$false
    Write-Host "Ergebnis gespeichert: $ResultFile"
}

$failed = @($results | Where-Object { $_.Status -in 'ERROR', 'NO_PASSWORD' })
if ($failed.Count -gt 0) {
    $failed | Format-Table File, Status, Detail -Wrap | Out-Host
    exit 1
}
exit 0
