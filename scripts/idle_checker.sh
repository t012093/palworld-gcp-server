#!/bin/bash
# ==========================================================
# Palworld Idle Checker & Auto Shutdown Script
# プレイヤーが0人の状態が指定時間継続したら自動停止
# cron で */5 * * * * で実行される想定
# ==========================================================

IDLE_LIMIT_MINUTES=30
STATE_FILE="/tmp/palworld_idle_state"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# --- server.env の安全な読み込み (P0-3: スペース含む値でも壊れない) ---
DISCORD_WEBHOOK_URL=""
ADMIN_PASSWORD=""
if [ -f "$SCRIPT_DIR/server.env" ]; then
    while IFS='=' read -r key value; do
        [[ -z "$key" || "$key" =~ ^# ]] && continue
        value="${value%\"}"
        value="${value#\"}"
        value="${value%\'}"
        value="${value#\'}"
        case "$key" in
            DISCORD_WEBHOOK_URL) DISCORD_WEBHOOK_URL="$value" ;;
            ADMIN_PASSWORD) ADMIN_PASSWORD="$value" ;;
        esac
    done < "$SCRIPT_DIR/server.env"
fi

# コンテナが動いていない場合は何もしない
if ! docker ps --format '{{.Names}}' | grep -qx "palworld-server"; then
    rm -f "$STATE_FILE"
    exit 0
fi

# --- REST API 経由でプレイヤー数を取得 (P0-8: API障害時のフェイルセーフ) ---
PLAYER_COUNT=""
METRICS_URL="http://127.0.0.1:8212/v1/api/metrics"

if [ -n "$ADMIN_PASSWORD" ]; then
    HTTP_RESP=$(curl -s --max-time 10 -u "admin:$ADMIN_PASSWORD" "$METRICS_URL" || echo "")
    if echo "$HTTP_RESP" | jq -e .currentplayernum >/dev/null 2>&1; then
        PLAYER_COUNT=$(echo "$HTTP_RESP" | jq -r .currentplayernum)
    fi
fi

# API からプレイヤー数が取得できなかった場合 → アイドルカウントをリセットして安全側に倒す
if ! [[ "$PLAYER_COUNT" =~ ^[0-9]+$ ]]; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] WARNING: Failed to get player count from API. Resetting idle timer (safety)."
    rm -f "$STATE_FILE"
    exit 0
fi

echo "[$(date '+%Y-%m-%d %H:%M:%S')] Current online players: $PLAYER_COUNT"

if [ "$PLAYER_COUNT" -gt 0 ]; then
    rm -f "$STATE_FILE"
    exit 0
fi

# --- アイドル時間の追跡（タイムスタンプベース） (P1-15) ---
NOW=$(date +%s)

if [ -f "$STATE_FILE" ]; then
    IDLE_SINCE=$(cat "$STATE_FILE" 2>/dev/null)
    if ! [[ "$IDLE_SINCE" =~ ^[0-9]+$ ]]; then
        IDLE_SINCE=$NOW
        echo "$NOW" > "$STATE_FILE"
    fi
else
    IDLE_SINCE=$NOW
    echo "$NOW" > "$STATE_FILE"
fi

IDLE_SECONDS=$((NOW - IDLE_SINCE))
IDLE_MINUTES=$((IDLE_SECONDS / 60))
WARN_MINUTES=$((IDLE_LIMIT_MINUTES - 10))

echo "[$(date '+%Y-%m-%d %H:%M:%S')] Server idle for $IDLE_MINUTES min (Limit: $IDLE_LIMIT_MINUTES min)"

# --- Discord Webhook 通知関数 (安全な JSON エスケープ) ---
send_discord_alert() {
    local msg="$1"
    if [ -n "$DISCORD_WEBHOOK_URL" ]; then
        local json
        json=$(jq -n --arg content "$msg" '{content: $content}')
        curl -s -H "Content-Type: application/json" \
             -X POST \
             -d "$json" \
             "$DISCORD_WEBHOOK_URL" > /dev/null 2>&1 || true
    fi
}

# --- 停止前の警告通知 (P1-15: 範囲ベース判定) ---
if [ "$IDLE_MINUTES" -ge "$WARN_MINUTES" ] && [ "$IDLE_MINUTES" -lt "$IDLE_LIMIT_MINUTES" ]; then
    # 警告は WARN_MINUTES 到達直後の1回だけ送信（5分刻みの最初のマッチ時）
    PREV_IDLE=$(( (IDLE_SECONDS - 300) / 60 ))  # 前回チェック時の推定分数
    if [ "$PREV_IDLE" -lt "$WARN_MINUTES" ]; then
        send_discord_alert "⚠️ **【サーバー停止予告】** プレイヤーが 0 人の状態が ${IDLE_MINUTES} 分続いています。あと約 $((IDLE_LIMIT_MINUTES - IDLE_MINUTES)) 分で自動停止します。"
    fi
fi

# --- 30分無人でシャットダウン (P0-4: 正しい停止シーケンス) ---
if [ "$IDLE_MINUTES" -ge "$IDLE_LIMIT_MINUTES" ]; then
    echo "🚨 Idle limit reached. Starting safe shutdown sequence..."
    send_discord_alert "🛑 **【サーバー自動停止】** プレイヤーが 0 人のため、データを保存してサーバーを停止します。"

    # Step 1: RCON で Save コマンド発行（書き込み中データの安全な保存）
    if [ -n "$ADMIN_PASSWORD" ]; then
        echo "💾 Sending Save command via REST API..."
        curl -s --max-time 15 -u "admin:$ADMIN_PASSWORD" \
             -X POST "http://127.0.0.1:8212/v1/api/save" || true
        sleep 5  # セーブ完了を待つ
    fi

    # Step 2: Docker コンテナの安全な停止
    echo "🐳 Stopping Docker container..."
    cd "$SCRIPT_DIR"
    docker compose down || true
    sleep 3

    # Step 3: GCS バックアップ（コンテナ停止後の安全なデータ）
    if [ -f "$SCRIPT_DIR/scripts/backup_gcs.sh" ]; then
        echo "☁️ Uploading backup to GCS..."
        bash "$SCRIPT_DIR/scripts/backup_gcs.sh" || true
    fi

    # Step 4: VM シャットダウン
    rm -f "$STATE_FILE"
    sudo shutdown -h now
fi
