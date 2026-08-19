# 🎮 Palworld GCP Server with Discord Bot

[![GCP](https://img.shields.io/badge/Google_Cloud-4285F4?style=flat&logo=google-cloud&logoColor=white)](https://cloud.google.com/)
[![Docker](https://img.shields.io/badge/Docker-2496ED?style=flat&logo=docker&logoColor=white)](https://www.docker.com/)
[![Discord](https://img.shields.io/badge/Discord_Bot-5865F2?style=flat&logo=discord&logoColor=white)](https://discord.com/)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

**Google Cloud Platform (GCP) 上で動作するパルワールド（Palworld）専用サーバーと、Discord からワンタップで起動・停止・自動シャットダウンができる運用管理テンプレートです。**

友達と遊ぶときだけ起動し、誰もいなくなったら自動停止するため、**月額 約 3,000〜4,500 円** の最小限コストで快適なマルチプレイ環境を実現します。

---

## ✨ 主な機能

- 🟢 **Discord からワンタップ起動 & 停止**:
  - コマンド（`/server start`, `/server stop`）や、チャンネルに常設されたボタンパネルから誰でも起動・停止。
  - Deferred Response（遅延応答）アーキテクチャにより、Discord の 3 秒タイムアウトを完全に回避して快適に応答。
  - GCP ログインや IAM 権限の配布は一切不要。
- 🛑 **無人自動シャットダウン（コスト安全網）**:
  - プレイヤーが 0 人の状態が 30 分継続すると、ゲーム内データを安全に Save してからサーバーを停止。切り忘れによる高額請求を防止。
- ☁️ **GCS 外部二重バックアップ & ワンコマンド復元**:
  - サーバー稼働中は 2 時間おき、およびサーバー停止時にセーブデータを Google Cloud Storage (GCS) へ自動アップロード。
  - リストア用スクリプト（`restore_gcs.sh`）でいつでも過去の状態に安全に復旧可能。
- 🔄 **起動時自動アップデート**:
  - パルワールド公式のパッチ配信時も、サーバーを再起動するだけで最新版に自動追従。
- 🧠 **クラッシュ予防（8GB Swap）**:
  - パルワールド特有のメモリ肥大化に備え、スワップ領域を初期設定で自動構築。

---

## 📁 ディレクトリ構成

```text
palworld-gcp-server/
├── README.md               # 本ドキュメント
├── SPEC.md                 # 詳細システム仕様書
├── LICENSE                 # MIT ライセンス
├── .gitignore              # パスワードやセーブデータの誤Push防止
├── docker-compose.yml      # パルワールドサーバー Docker 定義
├── server.env.example      # サーバー設定テンプレート
├── config/
│   └── PalWorldSettings.ini # 設定リファレンス
├── scripts/
│   ├── setup_vm.sh         # Docker導入・Swap作成・自動化cronを一括設定
│   ├── idle_checker.sh     # 0人検知・30分無人自動シャットダウン監視
│   ├── backup_gcs.sh       # GCS自動二重バックアップ & 古いアーカイブ削除
│   ├── restore_gcs.sh      # GCSからのセーブデータ復元スクリプト
│   └── migrate_save.py     # ローカルセーブデータの診断・移行支援ツール
└── bot/
    ├── package.json
    ├── index.js            # Discord Interaction ハンドラ (Cloud Functions)
    ├── register_commands.js # スラッシュコマンド一括登録
    ├── deploy.sh           # IAM権限自動設定 & Cloud Functions デプロイスクリプト
    ├── .gcloudignore       # デプロイ時除外設定
    └── .env.example        # Bot 用環境変数テンプレート
```

---

## 🛠️ クイックセットアップ手順

### Step 1: GCP リソースの作成
1. [Google Cloud Console](https://console.cloud.google.com/) で Compute Engine VM を作成します。
   - **インスタンス名**: `palworld-server-vm`
   - **リージョン / ゾーン**: `asia-northeast1-b` (東京)
   - **マシンタイプ**: `e2-standard-4` (4 vCPU / 16 GB RAM)
   - **OS**: Ubuntu 22.04 LTS (50GB SSD)
   - **ネットワークタグ**: `palworld-node`
2. **ファイアウォールルールの作成**:
   - ターゲットタグ: `palworld-node`
   - プロトコル/ポート: UDP `8211` を許可

---

### Step 2: サーバー環境の初期化
VM に SSH 接続し、リポジトリをクローンしてセットアップスクリプトを実行します。

```bash
git clone https://github.com/<your-username>/palworld-gcp-server.git ~/palworld-gcp-server
cd ~/palworld-gcp-server

# 初期セットアップ（Docker導入・Swap作成・cron登録・サーバー起動）
bash scripts/setup_vm.sh --start
```

---

### Step 3: Discord Bot の連携（無料の Cloud Functions）

1. [Discord Developer Portal](https://discord.com/developers/applications) で新しい Application を作成。
2. **General Information** から `APPLICATION ID` と `PUBLIC KEY` を取得。
3. **Bot** タブで Bot Token を発行（`TOKEN` を取得）。
4. `bot/.env.example` をコピーして `.env` を作成し、ID とトークンを入力：
   ```bash
   cd ~/palworld-gcp-server/bot
   cp .env.example .env
   nano .env  # 取得したキーを設定
   ```
5. デプロイスクリプトを実行（**IAM権限の付与も自動で行われます**）：
   ```bash
   bash deploy.sh
   ```
6. ターミナルに表示されたエンドポイント URL を Discord Developer Portal の **「Interactions Endpoint URL」** に貼り付ければ完了！

---

## 🎮 Discord での操作

| コマンド / 操作 | 動作 |
| :--- | :--- |
| `/server start` | サーバーを起動（約1〜2分で接続可能になり IP を通知） |
| `/server stop` | データを安全に保存してサーバーを停止 |
| `/server status` | 現在の稼働状況・IPアドレスを表示 |
| `/server panel` | チャンネルに固定するボタン付きコントロールパネルを表示 |

---

## 📦 セーブデータのバックアップ & 復元

### GCS バックアップの手動実行
```bash
bash scripts/backup_gcs.sh
```

### GCS バックアップからの復元
```bash
# 最新のバックアップから復元
bash scripts/restore_gcs.sh

# 特定の日時のバックアップから復元
bash scripts/restore_gcs.sh daily/palworld_save_20260819_120000.tar.gz
```

---

## 🚚 ローカルデータの移行（PC → GCP）

1. `%localappdata%\Pal\Saved\SaveGames\0\<ワールドID>` を zip 圧縮。
2. GCP サーバーの `~/palworld-gcp-server/data/Pal/Saved/SaveGames/0/<ワールドID>` に展開。
3. 移行診断スクリプトを実行：
   ```bash
   python3 scripts/migrate_save.py
   ```
4. ホストキャラクター（招待マルチ時）の GUID 修正案内を確認後、`docker compose restart` で反映。

---

## 📄 ライセンス
[MIT License](LICENSE)
