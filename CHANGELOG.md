# Changelog

## v1.1.0 – Build 2 – 2026-12-03

- **Neu:** Passwortdateien dürfen beliebig benannt sein. Passt kein Dateiname, werden alle Textdateien im Ordner nacheinander gegen das Zertifikat probiert (unbenutzte zuerst, doppelte Passwörter nur einmal).
- **Neu:** Jedes Passwort wird vor dem Upload lokal gegen die `.p12`/`.pfx` geprüft – keine Upload-Fehlversuche mehr wegen falscher Passwörter.
- **Neu:** Ausgabe und CSV zeigen die verwendete Passwortdatei und ob sie über den Namen oder per Durchprobieren gefunden wurde.
- **Geändert:** `-WhatIf` läuft komplett offline (keine Anmeldung), ideal zum Prüfen der Zuordnung.
- **Geändert:** Status `NO_PASSWORD_FILE` heißt jetzt `NO_PASSWORD`.
- **Behoben:** `-ResultFile` wurde bei `-WhatIf` nicht geschrieben.

## v1.0.0 – Build 1 – 2026-12-03

Erste Version.

- Import aller `.p12`/`.pfx`-Dateien eines Ordners per OData (`CertificateConfigurations/UploadCertificate`)
- Parameter `-Url`, `-ApiKey`, `-Directory`, optional `-ResultFile`
- Automatische Zuordnung der Passwortdateien (KMS-Export-Schema und `<name>.txt`)
- Testlauf mit `-WhatIf`
- Automatische Token-Erneuerung bei langen Läufen
- Zusammenfassung mit Anzahl vorher/nachher, CSV-Export und Exit-Code
