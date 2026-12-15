#!/usr/bin/env bash
set -euo pipefail

BACKUP_DIR="backups"
mkdir -p "$BACKUP_DIR"

if [ -f .env ]; then
    export $(grep -v '^#' .env | xargs)
fi

DB_USER="${POSTGRES_USER:-zt_admin}"
DB_NAME="${POSTGRES_DB:-zt_core_db}"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
BACKUP_FILE="$BACKUP_DIR/db_$TIMESTAMP.sql.gz"

echo "[*] Starting PostgreSQL backup for database '$DB_NAME'..."
docker exec zt-postgres pg_dump -U "$DB_USER" "$DB_NAME" | gzip > "$BACKUP_FILE"
echo "[+] Backup successfully created at $BACKUP_FILE"

echo "[*] Cleaning up backups older than 7 days..."
find "$BACKUP_DIR" -name "*.sql.gz" -mtime +7 -delete
echo "[+] Backup cleanup completed."
