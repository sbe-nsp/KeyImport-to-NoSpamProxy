# Changelog

## v1.0.0 – Build 1 – 2026-12-03

Erste Version.

- Import aller `.p12`/`.pfx`-Dateien eines Ordners per OData (`CertificateConfigurations/UploadCertificate`)
- Parameter `-Url`, `-ApiKey`, `-Directory`, optional `-ResultFile`
- Automatische Zuordnung der Passwortdateien (KMS-Export-Schema und `<name>.txt`)
- Testlauf mit `-WhatIf`
- Automatische Token-Erneuerung bei langen Läufen
- Zusammenfassung mit Anzahl vorher/nachher, CSV-Export und Exit-Code
