#!/bin/bash
set -euo pipefail

echo "=========================================="
echo "🤖 Palworld Discord Bot Setup (systemd)"
echo "=========================================="

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BOT_DIR="$SCRIPT_DIR"
SERVICE_NAME="palworld-bot"

# 1. 依存パッケージ & Node.js 20 LTS のインストール
if ! command -v node &> /dev/null; then
    echo "📦 Installing Node.js 20 LTS..."
    sudo apt-get update
    sudo apt-get install -y curl ca-certificates gnupg
    curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
    sudo apt-get install -y nodejs
    echo "✅ Node.js installed: $(node -v)"
else
    echo "ℹ️ Node.js is already installed: $(node -v)"
fi

# 2. npm パッケージのインストール
cd "$BOT_DIR"
echo "📦 Installing npm dependencies..."
npm install --production

# 3. .env の存在確認
if [ ! -f "$BOT_DIR/.env" ]; then
    if [ -f "$BOT_DIR/.env.example" ]; then
        echo "⚠️ .env not found. Copying .env.example to .env..."
        cp "$BOT_DIR/.env.example" "$BOT_DIR/.env"
        echo "Please edit $BOT_DIR/.env before starting the bot."
    else
        echo "❌ Error: .env file is missing."
        exit 1
    fi
fi

# 4. systemd サービスファイルの生成・登録
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"
NODE_PATH="$(which node)"
RUN_USER="$(id -un)"

echo "⚙️ Creating systemd service at $SERVICE_FILE..."
sudo bash -c "cat <<EOF > $SERVICE_FILE
[Unit]
Description=Palworld Discord Control Bot
After=network.target

[Service]
Type=simple
User=$RUN_USER
WorkingDirectory=$BOT_DIR
ExecStart=$NODE_PATH $BOT_DIR/gateway_bot.js
Restart=always
RestartSec=10
EnvironmentFile=$BOT_DIR/.env

[Install]
WantedBy=multi-user.target
EOF"

# 5. systemd リロード & 自動起動有効化
echo "🚀 Starting and enabling ${SERVICE_NAME} service..."
sudo systemctl daemon-reload
sudo systemctl enable "${SERVICE_NAME}"
sudo systemctl restart "${SERVICE_NAME}"

echo "=========================================="
echo "🎉 Setup Complete!"
echo "Check status with: sudo systemctl status ${SERVICE_NAME}"
echo "View logs with:   sudo journalctl -u ${SERVICE_NAME} -f"
echo "=========================================="
