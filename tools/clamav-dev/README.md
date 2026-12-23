# PLAZ Local ClamAV Development Scanner (Free, Loopback-Only)

This folder provides a **free, Docker-based, local-only** ClamAV REST wrapper matching the exact contract expected by `supabase/functions/_shared/malware-scanner.ts` (`POST /scan` with `Authorization: Bearer <key>`).

> **Safety:** Binds strictly to `127.0.0.1:8088`. Never expose publicly, never create an unauthenticated tunnel, and never commit `.env`. Supabase Staging (`dtnjmavceiuetxethepu`) remains fail-closed until a real private scanner is separately approved and configured.

## 1. Configure Local Key (Windows PowerShell)

```powershell
cd tools\clamav-dev
Copy-Item .env.example .env
# Generate a random 64-hex-char local key and paste it into .env as MALWARE_SCANNER_API_KEY
-join ((1..32) | ForEach-Object { '{0:x2}' -f (Get-Random -Minimum 0 -Maximum 256) })
```

## 2. Start & Check Health

```powershell
docker compose up -d --build
curl.exe http://127.0.0.1:8088/health
```

*(First boot downloads ClamAV virus definitions and may take 1–3 minutes before `clamd` reports `PONG`.)*

## 3. Update Virus Signatures

```powershell
docker exec plaz-clamd-dev freshclam
```

## 4. Test Clean & EICAR Files Locally

```powershell
$key = (Get-Content .env | Select-String '^MALWARE_SCANNER_API_KEY=').Line.Split('=',2)[1]
# Clean bytes
curl.exe -s -X POST http://127.0.0.1:8088/scan -H "Authorization: Bearer $key" -H "Content-Type: application/pdf" --data-binary "%PDF-1.4 clean test"
# Standard harmless EICAR test signature
$eicar = 'X5O!P%@AP[4\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*'
curl.exe -s -X POST http://127.0.0.1:8088/scan -H "Authorization: Bearer $key" -H "Content-Type: application/octet-stream" --data-binary $eicar
```

## 5. Stop

```powershell
docker compose down
```
