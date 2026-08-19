#!/bin/bash
set -euo pipefail

echo "=========================================="
echo "🚀 Deploying Discord Bot to Cloud Functions"
echo "=========================================="

if [ ! -f .env ]; then
    echo "❌ .env file not found in bot/ directory. Copy .env.example to .env and configure it."
    exit 1
fi

# .env を安全に読み込み（スペースや特殊文字対応）
while IFS='=' read -r key value; do
    [[ -z "$key" || "$key" =~ ^# ]] && continue
    value="${value%\"}"
    value="${value#\"}"
    export "$key=$value"
done < .env

# 必須変数チェック
for var in DISCORD_APPLICATION_ID DISCORD_PUBLIC_KEY DISCORD_BOT_TOKEN GCP_PROJECT_ID GCP_ZONE GCP_INSTANCE_NAME; do
    if [ -z "${!var:-}" ]; then
        echo "❌ Error: $var is not set in .env"
        exit 1
    fi
done

# 1. スラッシュコマンドの登録
echo "📡 Registering Discord Slash Commands..."
npm install
node register_commands.js

# 2. Cloud Functions 実行用サービスアカウントへの権限付与 (P0-2: 正しい SA を使用)
echo "🔑 Setting up IAM permissions for Compute Engine control..."

# Cloud Functions gen2 のデフォルト SA を特定
# gen2 は Cloud Run 上で動作するため、App Engine デフォルト SA または明示的に設定された SA を使う
CF_SA=$(gcloud functions describe palworld-discord-bot --gen2 --region=asia-northeast1 \
    --format="value(serviceConfig.serviceAccountEmail)" 2>/dev/null || echo "")

if [ -z "$CF_SA" ]; then
    # 初回デプロイ時（関数がまだ存在しない場合）は Compute Engine デフォルト SA にフォールバック
    PROJECT_NUMBER=$(gcloud projects describe "$GCP_PROJECT_ID" --format="value(projectNumber)")
    CF_SA="${PROJECT_NUMBER}-compute@developer.gserviceaccount.com"
    echo "ℹ️ Function not yet deployed, using default SA: $CF_SA"
else
    echo "✅ Detected Cloud Functions SA: $CF_SA"
fi

gcloud projects add-iam-policy-binding "$GCP_PROJECT_ID" \
    --member="serviceAccount:$CF_SA" \
    --role="roles/compute.instanceAdmin.v1" \
    --condition=None --quiet >/dev/null 2>&1 || true

echo "✅ IAM permissions configured for: $CF_SA"

# 3. Cloud Functions へのデプロイ (第2世代 / Node.js 20)
FUNCTION_NAME="palworld-discord-bot"

echo "☁️ Deploying to Google Cloud Functions..."
gcloud functions deploy "$FUNCTION_NAME" \
    --gen2 \
    --runtime=nodejs20 \
    --region=asia-northeast1 \
    --source=. \
    --entry-point=discordHandler \
    --trigger-http \
    --allow-unauthenticated \
    --set-env-vars="DISCORD_PUBLIC_KEY=$DISCORD_PUBLIC_KEY,DISCORD_APPLICATION_ID=$DISCORD_APPLICATION_ID,GCP_PROJECT_ID=$GCP_PROJECT_ID,GCP_ZONE=$GCP_ZONE,GCP_INSTANCE_NAME=$GCP_INSTANCE_NAME"

# 4. デプロイ後の SA 再確認（初回デプロイ後に正しい SA に権限付与）
DEPLOYED_SA=$(gcloud functions describe "$FUNCTION_NAME" --gen2 --region=asia-northeast1 \
    --format="value(serviceConfig.serviceAccountEmail)" 2>/dev/null || echo "")

if [ -n "$DEPLOYED_SA" ] && [ "$DEPLOYED_SA" != "$CF_SA" ]; then
    echo "🔑 Re-granting IAM to actual deployed SA: $DEPLOYED_SA"
    gcloud projects add-iam-policy-binding "$GCP_PROJECT_ID" \
        --member="serviceAccount:$DEPLOYED_SA" \
        --role="roles/compute.instanceAdmin.v1" \
        --condition=None --quiet >/dev/null 2>&1 || true
fi

# エンドポイントURLを取得して表示
ENDPOINT_URL=$(gcloud functions describe "$FUNCTION_NAME" --gen2 --region=asia-northeast1 --format="value(serviceConfig.uri)")

echo "=========================================="
echo "🎉 Deployment Success!"
echo "👉 Copy this URL and paste into Discord Developer Portal -> 'Interactions Endpoint URL':"
echo "$ENDPOINT_URL"
echo "=========================================="
