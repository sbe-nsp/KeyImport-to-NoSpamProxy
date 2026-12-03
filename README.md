# KeyImport-from-Directory

PowerShell-Skript, das S/MIME-Zertifikate mit privatem Schlüssel (`.p12` / `.pfx`) aus einem Ordner per OData in NoSpamProxy importiert.

## Voraussetzungen

- PowerShell 5.1 oder PowerShell 7+
- NoSpamProxy-API-Key (Personal Access Token) mit dem Recht, Zertifikate zu verwalten
- Ein Ordner mit Zertifikatsdateien und den zugehörigen Passwort-Textdateien

## Dateischema

Zu jeder Zertifikatsdatei muss eine Textdatei mit dem Passwort existieren. Unterstützt werden:

| Zertifikat | Passwortdatei |
|---|---|
| `certificate_for_<adresse>_valid_till_<datum>.p12` (KMS-Export) | `pass_for_<adresse>_certificate_valid_till_<datum>.txt` |
| `<name>.p12` / `<name>.pfx` | `<name>.txt` |

Führende und abschließende Leerzeichen/Zeilenumbrüche in der Passwortdatei werden ignoriert.

## Verwendung

```powershell
.\Import-NspCertificates.ps1 `
    -Url "https://firma.cloud.nospamproxy.com" `
    -ApiKey "<API-KEY>" `
    -Directory "C:\Export\KMS_exported_certificates"
```

| Parameter | Pflicht | Beschreibung |
|---|---|---|
| `-Url` | ja | NoSpamProxy-URL, mit oder ohne `/odata/v4` |
| `-ApiKey` | ja | NoSpamProxy API-Key |
| `-Directory` | ja | Ordner mit Zertifikaten und Passwortdateien |
| `-ResultFile` | nein | CSV-Datei mit dem Ergebnis je Zertifikat |
| `-WhatIf` | nein | Testlauf: meldet sich an und prüft die Zuordnung, lädt aber nichts hoch |

Beispiel mit Testlauf und Ergebnisdatei:

```powershell
.\Import-NspCertificates.ps1 -Url https://firma.cloud.nospamproxy.com -ApiKey <API-KEY> -Directory C:\Export -WhatIf
.\Import-NspCertificates.ps1 -Url https://firma.cloud.nospamproxy.com -ApiKey <API-KEY> -Directory C:\Export -ResultFile C:\Export\result.csv
```

Falls die Ausführung blockiert wird: `Unblock-File .\Import-NspCertificates.ps1` oder `powershell -ExecutionPolicy Bypass -File .\Import-NspCertificates.ps1 ...`

## Ablauf

1. Anmeldung: `GET /api/identity-service/account/login/pat` mit `Authorization: Bearer <API-Key>`; das Token wird nach 55 Minuten automatisch erneuert.
2. Anzahl der vorhandenen Zertifikate: `GET /odata/v4/CertificateConfigurations?$count=true&$top=0`
3. Upload je Datei: `POST /odata/v4/CertificateConfigurations/UploadCertificate` mit
   ```json
   { "Certificate": "<Base64 der .p12>", "Password": "<Passwort>" }
   ```
4. Zusammenfassung (OK / ERROR / NO_PASSWORD_FILE) und Anzahl der Zertifikate vorher/nachher.

Bereits vorhandene Zertifikate wurden in Tests von NoSpamProxy nicht doppelt angelegt. Ein erneuter Lauf ist daher in der Regel unkritisch; die Anzahl vorher/nachher zeigt, wie viele Zertifikate tatsächlich neu hinzugekommen sind.

## Exit-Code

- `0` – alle Zertifikate erfolgreich importiert
- `1` – mindestens ein Fehler oder eine fehlende Passwortdatei
