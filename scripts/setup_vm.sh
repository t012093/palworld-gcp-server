#!/bin/bash
set -euo pipefail

echo "=========================================="
echo "🚀 Palworld GCP Server Initial Setup"
echo "=========================================="

AUTO_START="${1:-}"

# 1. システムアップデート & 必要パッケージのインストール
echo "📦 Updating system packages..."
sudo apt-get update
sudo apt-get install -y curl wget git jq zip unzip ca-certificates gnupg lsb-release python3 logrotate

# 2. 仮想メモリ (Swap 8GB) のセットアップ（メモリ不足によるクラッシュ防止）
if [ ! -f /swapfile ]; then
    echo "🧠 Creating 8GB Swap file..."
    sudo fallocate -l 8G /swapfile
    sudo chmod 600 /swapfile
    sudo mkswap /swapfile
    sudo swapon /swapfile
    # fstab 重複チェック付き追記
    if ! grep -q "/swapfile" /etc/fstab; then
        echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
    fi
    echo "✅ Swap file created successfully."
else
    echo "ℹ️ Swap file already exists."
    # swapfile はあるが fstab にない場合の補完
    if ! grep -q "/swapfile" /etc/fstab; then
        echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
    fi
    sudo swapon /swapfile 2>/dev/null || true
fi

# 3. Docker & Docker Compose のインストール
if ! command -v docker &> /dev/null; then
    echo "🐳 Installing Docker Engine..."
    sudo install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg
    sudo chmod a+r /etc/apt/keyrings/docker.gpg

    echo \
      "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu \
      $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
      sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

    sudo apt-get update
    sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

    # $USER が root の場合は $SUDO_USER を使用
    TARGET_USER="${SUDO_USER:-$USER}"
    sudo usermod -aG docker "$TARGET_USER"
    echo "✅ Docker installed successfully."
fi

# 4. server.env の準備
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$SCRIPT_DIR"

if [ ! -f server.env.example ]; then
    echo "❌ server.env.example not found. Ensure the repository was cloned correctly."
    exit 1
fi

if [ ! -f server.env ]; then
    echo "📝 Generating server.env from template..."
    cp server.env.example server.env
    # 十分な長さの Base64 入力からフィルタリング (P1-17)
    RANDOM_PASS=$(openssl rand -base64 48 | tr -dc 'a-zA-Z0-9' | head -c 16)
    RANDOM_ADMIN=$(openssl rand -base64 48 | tr -dc 'a-zA-Z0-9' | head -c 20)
    sed -i "s/change_this_password/$RANDOM_PASS/g" server.env
    sed -i "s/change_this_admin_password/$RANDOM_ADMIN/g" server.env
    echo "🔑 Generated random passwords in server.env"
fi

# 5. ディレクトリの作成とスクリプト実行権限付与
mkdir -p data backups config
chmod +x "$SCRIPT_DIR/scripts"/*.sh 2>/dev/null || true

# 6. cron ジョブの設定（アイドル監視 5分毎 + GCS バックアップ 2時間毎） (P0-5)
echo "⏰ Setting up cron jobs..."
IDLE_SCRIPT="$SCRIPT_DIR/scripts/idle_checker.sh"
BACKUP_SCRIPT="$SCRIPT_DIR/scripts/backup_gcs.sh"

CRON_ENTRIES="*/5 * * * * $IDLE_SCRIPT >> /var/log/palworld-idle.log 2>&1
0 */2 * * * $BACKUP_SCRIPT >> /var/log/palworld-backup.log 2>&1"

# 既存の palworld 関連 cron を除去してから再登録
(crontab -l 2>/dev/null | grep -v "idle_checker.sh" | grep -v "backup_gcs.sh" || true; echo "$CRON_ENTRIES") | crontab -

# 7. ログローテーション設定 (P2-22)
sudo tee /etc/logrotate.d/palworld > /dev/null << 'LOGROTATE'
/var/log/palworld-*.log {
    weekly
    rotate 4
    compress
    missingok
    notifempty
    create 0644 root root
}
LOGROTATE

echo "=========================================="
echo "🎉 Setup Complete!"

if [ "$AUTO_START" = "--start" ] || [ "$AUTO_START" = "-s" ]; then
    echo "🚀 Starting server now..."
    # newgrp が必要な場合があるため sg を使用
    sg docker -c "docker compose up -d" 2>/dev/null || docker compose up -d
else
    echo "To start server manually, run: docker compose up -d"
fi
echo "=========================================="
