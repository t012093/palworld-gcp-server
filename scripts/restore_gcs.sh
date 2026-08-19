#!/bin/bash
set -euo pipefail

# ==========================================================
# Palworld GCS Restore Script
# GCS からセーブデータを取得してローカルに復元
# ==========================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DATA_DIR="$SCRIPT_DIR/data"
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

# gcloud フォールバック
if [ -z "$GCS_BUCKET" ]; then
    PROJECT_ID=$(gcloud config get-value project 2>/dev/null || echo "")
    if [ -n "$PROJECT_ID" ]; then
        GCS_BUCKET="gs://palworld-backups-$PROJECT_ID"
    fi
fi

if [ -z "$GCS_BUCKET" ]; then
    echo "❌ Error: GCS_BUCKET_NAME is not set (env, server.env, gcloud config all empty)."
    exit 1
fi

TARGET_ARCHIVE="${1:-latest.tar.gz}"

echo "=========================================="
echo "📦 Palworld Restore from GCS"
echo "Target archive: $GCS_BUCKET/$TARGET_ARCHIVE"
echo "=========================================="

# サーバーが動いていたら停止
if docker ps --format '{{.Names}}' | grep -qx "palworld-server"; then
    echo "🛑 Stopping running palworld server container..."
    cd "$SCRIPT_DIR"
    docker compose down
fi

# GCS からアーカイブをダウンロード
echo "⬇️ Downloading backup from GCS..."
RESTORE_DIR="/tmp/palworld_restore_$$"
mkdir -p "$RESTORE_DIR"
gsutil cp "$GCS_BUCKET/$TARGET_ARCHIVE" "$RESTORE_DIR/archive.tar.gz"

# (P1-16) 展開をテストディレクトリで先に試行（失敗時にデータロストしない）
echo "📂 Verifying and extracting archive..."
TEST_DIR="$RESTORE_DIR/test_extract"
mkdir -p "$TEST_DIR"

if ! tar -xzf "$RESTORE_DIR/archive.tar.gz" -C "$TEST_DIR/"; then
    echo "❌ Error: Archive extraction failed. Existing data has NOT been modified."
    rm -rf "$RESTORE_DIR"
    exit 1
fi

# 展開後の構造チェック
if [ ! -d "$TEST_DIR/Saved" ]; then
    echo "❌ Error: Extracted archive does not contain 'Saved/' directory. Aborting restore."
    rm -rf "$RESTORE_DIR"
    exit 1
fi

echo "✅ Archive verification passed."

# 既存の Saved ディレクトリをバックアップ（永続ストレージに退避）
BACKUP_OLD_DIR="$SCRIPT_DIR/backups"
mkdir -p "$BACKUP_OLD_DIR"
if [ -d "$DATA_DIR/Pal/Saved" ]; then
    BACKUP_OLD="$BACKUP_OLD_DIR/Saved_before_restore_$(date '+%Y%m%d_%H%M%S').tar.gz"
    echo "⚠️ Backing up existing data to $BACKUP_OLD ..."
    tar -czf "$BACKUP_OLD" -C "$DATA_DIR/Pal" Saved
    rm -rf "$DATA_DIR/Pal/Saved"
fi

# 検証済みデータを配置
mkdir -p "$DATA_DIR/Pal"
mv "$TEST_DIR/Saved" "$DATA_DIR/Pal/Saved"

# 権限の調整 (UID 1000)
sudo chown -R 1000:1000 "$DATA_DIR" 2>/dev/null || true

# 一時ファイル削除
rm -rf "$RESTORE_DIR"

echo "=========================================="
echo "🎉 Restore Complete!"
echo "To start the server with restored data: docker compose up -d"
echo "=========================================="
