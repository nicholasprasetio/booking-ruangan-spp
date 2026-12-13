#!/usr/bin/env bash
# Update aplikasi booking ruangan di node Node.js DewaCloud TANPA menghapus data.
# - Database (MySQL node terpisah) tidak disentuh.
# - Folder uploads/ (foto ruangan, template surat) di-backup dan tidak disentuh git (ada di .gitignore).
# - Build lama (.output) di-backup supaya bisa rollback.
#
# Jalankan di Web SSH node Node.js (bukan sebagai root):
#   curl -fsSL https://raw.githubusercontent.com/nicholasprasetio/booking-ruangan-spp/main/scripts/deploy-dewacloud.sh | bash
set -euo pipefail

APP_DIR="${APP_DIR:-/home/jelastic/ROOT}"
APP_PORT="${APP_PORT:-3001}"
PM2_APP="${PM2_APP:-booking-room}"   # hanya app ini yang di-reload (jangan ganggu app lain di node yang sama)
TS=$(date +%Y%m%d-%H%M%S)
BACKUP_DIR="${BACKUP_BASE:-/home/jelastic}/backup-deploy-$TS"

if [ "$(id -u)" -eq 0 ]; then
  echo "!! Jangan jalankan sebagai root (pm2 & file milik user nodejs). Jalankan: su - nodejs, lalu ulangi." >&2
  exit 1
fi

cd "$APP_DIR"

echo "== 1/6 Cek kondisi repo"
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  echo "!! Ada file ter-track yang diubah langsung di server. Deploy dibatalkan agar tidak tertimpa:" >&2
  git status --short --untracked-files=no >&2
  exit 1
fi
OLD_COMMIT=$(git rev-parse HEAD)
UPLOADS_BEFORE=$(find uploads -type f 2>/dev/null | wc -l)
echo "Commit sekarang: $OLD_COMMIT | file uploads: $UPLOADS_BEFORE"

echo "== 2/6 Backup ke $BACKUP_DIR"
mkdir -p "$BACKUP_DIR"
echo "$OLD_COMMIT" > "$BACKUP_DIR/commit.txt"
[ -d uploads ] && cp -a uploads "$BACKUP_DIR/uploads"
[ -d .output ] && cp -a .output "$BACKUP_DIR/.output"
for f in .env .env.*; do [ -e "$f" ] && cp -a "$f" "$BACKUP_DIR/"; done
echo "Backup selesai ($(du -sh "$BACKUP_DIR" | cut -f1))"

echo "== 3/6 Ambil versi terbaru dari GitHub (main)"
git fetch origin main
git merge --ff-only origin/main
NEW_COMMIT=$(git rev-parse HEAD)
echo "Commit baru: $NEW_COMMIT"
git --no-pager log --oneline "$OLD_COMMIT..$NEW_COMMIT"

echo "== 4/6 Install dependency (hanya jika package.json berubah)"
if git diff --name-only "$OLD_COMMIT" "$NEW_COMMIT" | grep -qE '^package(-lock)?\.json$'; then
  npm install --legacy-peer-deps --no-audit --no-fund
else
  echo "package.json tidak berubah, dilewati."
fi

echo "== 5/6 Build"
if ! npx nuxt build; then
  echo "!! Build gagal. Rollback ke versi sebelumnya..." >&2
  git reset --hard "$OLD_COMMIT"
  rm -rf .output && cp -a "$BACKUP_DIR/.output" .output
  echo "Rollback selesai, aplikasi lama tetap jalan." >&2
  exit 1
fi

echo "== 6/6 Restart aplikasi (pm2)"
pm2 reload "$PM2_APP" || pm2 restart "$PM2_APP"
sleep 5

UPLOADS_AFTER=$(find uploads -type f 2>/dev/null | wc -l)
HTTP_CODE=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${APP_PORT}/" || true)
echo
echo "== Hasil"
echo "HTTP lokal port $APP_PORT : $HTTP_CODE"
echo "File uploads sebelum/sesudah : $UPLOADS_BEFORE / $UPLOADS_AFTER"
echo "Backup                       : $BACKUP_DIR"
echo
echo "Rollback manual bila perlu:"
echo "  cd $APP_DIR && git reset --hard $OLD_COMMIT && rm -rf .output && cp -a $BACKUP_DIR/.output .output && pm2 reload $PM2_APP"
