#!/usr/bin/env bash
# Daily encrypted PostgreSQL backup -> Cloudflare R2 (Free Tier, 30-day retention)
set -euo pipefail

TIMESTAMP=$(date -u +"%Y%m%dT%H%M%SZ")
OUT_FILE="/tmp/skipq-${TIMESTAMP}.sql.gz"
ENC_FILE="${OUT_FILE}.enc"

: "${DATABASE_URL:?DATABASE_URL is required}"
: "${BACKUP_PASSPHRASE:?BACKUP_PASSPHRASE is required}"
: "${R2_BUCKET:?R2_BUCKET is required}"
: "${R2_ENDPOINT:?R2_ENDPOINT is required}"

pg_dump "$DATABASE_URL" --no-owner --format=plain | gzip -9 > "$OUT_FILE"
openssl enc -aes-256-cbc -pbkdf2 -salt -in "$OUT_FILE" -out "$ENC_FILE" -pass env:BACKUP_PASSPHRASE
rm -f "$OUT_FILE"

aws s3 cp "$ENC_FILE" "s3://${R2_BUCKET}/backups/$(basename "$ENC_FILE")" --endpoint-url "$R2_ENDPOINT"
rm -f "$ENC_FILE"

echo "[backup] Uploaded encrypted snapshot skipq-${TIMESTAMP}.sql.gz.enc"
