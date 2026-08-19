#!/bin/bash
set -euo pipefail

# ==========================================================
# Palworld GCS Backup Script
# ==========================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BACKUP_DIR="$SCRIPT_DIR/backups"
GCS_BUCKET="${GCS_BUCKET_NAME:-}"

# server.env から設定を安全に読み込む (P0-7)
if [ -z "$GCS_BUCKET" ] && [ -f "$SCRIPT_DIR/server.env" ]; then
    while IFS='=' read -r key value; do
        [[ -z "$key" || "$key" =~ ^# ]] && continue
        value="${value%\"}"
        value="${value#\"}"
        if [ "$key" = "GCS_BUCKET_NAME" ]; then
            GCS_BUCKET="$value"
        fi
    done < "$SCRIPT_DIR/server.env"
fi

# gcloud config からプロジェクトIDを拾ってフォールバック
if [ -z "$GCS_BUCKET" ]; then
    PROJECT_ID=$(gcloud config get-value project 2>/dev/null || echo "")
    if [ -n "$PROJECT_ID" ]; then
        GCS_BUCKET="gs://palworld-backups-$PROJECT_ID"
    fi
fi

if [ -z "$GCS_BUCKET" ]; then
    echo "⚠️ GCS_BUCKET_NAME is not set (env, server.env, gcloud config all empty). Skipping GCS sync."
    exit 0
fi

echo "📦 Syncing backups with Google Cloud Storage: $GCS_BUCKET"

# バケットが存在しない場合は作成
if ! gsutil ls "$GCS_BUCKET" >/dev/null 2>&1; then
    echo "Creating bucket $GCS_BUCKET ..."
    gsutil mb -l asia-northeast1 "$GCS_BUCKET" || true
fi

# 最新セーブデータを圧縮してGCSにアップロード
TIMESTAMP=$(date '+%Y%m%d_%H%M%S')
DATA_SAVE_DIR="$SCRIPT_DIR/data/Pal/Saved"

if [ ! -d "$DATA_SAVE_DIR" ]; then
    echo "⚠️ Save data directory not found: $DATA_SAVE_DIR — nothing to back up."
    exit 0
fi

ARCHIVE_NAME="palworld_save_$TIMESTAMP.tar.gz"
TMP_ARCHIVE="/tmp/$ARCHIVE_NAME"
echo "Compressing saved data..."
tar -czf "$TMP_ARCHIVE" -C "$SCRIPT_DIR/data/Pal" Saved

# アトミックアップロード: 一時名 → リネームで latest.tar.gz の破損を防止
echo "Uploading to GCS..."
gsutil cp "$TMP_ARCHIVE" "$GCS_BUCKET/daily/$ARCHIVE_NAME"
gsutil cp "$TMP_ARCHIVE" "$GCS_BUCKET/.latest_uploading.tar.gz"
gsutil mv "$GCS_BUCKET/.latest_uploading.tar.gz" "$GCS_BUCKET/latest.tar.gz"
rm -f "$TMP_ARCHIVE"
echo "✅ Backup successfully uploaded to $GCS_BUCKET/latest.tar.gz"

# ローカルバックアップのクリーンアップ（14日経過分）
mkdir -p "$BACKUP_DIR"
find "$BACKUP_DIR" -type f -mtime +14 -delete 2>/dev/null || true

# GCS 側の古い日次バックアップ削除（30日経過分）
echo "🧹 Cleaning up old GCS backups..."
THRESHOLD_DATE=$(date -d "30 days ago" '+%Y%m%d' 2>/dev/null || date -v-30d '+%Y%m%d' 2>/dev/null || echo "")
if [ -n "$THRESHOLD_DATE" ]; then
    gsutil ls "$GCS_BUCKET/daily/" 2>/dev/null | while read -r file; do
        filename=$(basename "$file")
        file_date=$(echo "$filename" | grep -oE '[0-9]{8}' | head -1 || true)
        if [ -n "$file_date" ] && [ "$file_date" -lt "$THRESHOLD_DATE" ] 2>/dev/null; then
            echo "🗑️ Removing old GCS backup: $file"
            gsutil rm "$file" 2>/dev/null || true
        fi
    done || true  # パイプ全体の失敗を許容
fi
