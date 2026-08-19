# Palworld GCP Server & Discord Bot システム仕様書 (SPEC.md)

本仕様書は、GCP 上におけるパルワールド専用サーバーのインフラ設計、Docker 構成、Discord Bot による運用自動化、無人自動停止、バックアップ、およびローカルデータ移行の詳細仕様を定義します。

---

## 1. システムアーキテクチャ

```mermaid
flowchart TD
    subgraph DiscordClient["Discord サーバー (友達 / 管理者)"]
        UserAction["ボタン / コマンド (/server start, stop, status, panel)"]
        Panel["常設ダッシュボード Embed (状態遷移・色変更)"]
    end

    subgraph Serverless["サーバーレス管理基盤 (コスト 0円)"]
        CloudFunctions["Cloud Functions (第2世代 / Node.js 20)<br>Deferred Response (Type 5/6)"]
        IAM["IAM ロール (roles/compute.instanceAdmin.v1)"]
    end

    subgraph GCP_GCE["GCP Compute Engine (asia-northeast1)"]
        VM["VM インスタンス (e2-standard-4)"]
        StaticIP["静的外部 IP (Static External IP)"]
        Docker["Docker Engine (stop_grace_period: 30s)"]
        PalContainer["thijsvanloef/palworld-server-docker"]
        IdleChecker["無人監視 cron (30分0人で停止)"]
        LocalSwap["Swap 8GB (クラッシュ予防)"]
    end

    subgraph GCS["Google Cloud Storage"]
        BackupBucket["gs://palworld-backups-[PROJECT_ID]/"]
    end

    UserAction -->|HTTP POST (Discord Interaction)| CloudFunctions
    CloudFunctions -->|即座に ACK (Type 5/6)| DiscordClient
    CloudFunctions -->|GCE API: instances.start / stop| VM
    CloudFunctions -->|Webhook Followup / Embed更新| Panel
    
    IdleChecker -->|0人検知・停止前通知| DiscordClient
    IdleChecker -->|Save API → Docker Down → GCS同期| BackupBucket
```

---

## 2. インフラ・GCP リソース仕様

### 2.1 Compute Engine (VM)
* **リソース名**: `palworld-server-vm`
* **リージョン / ゾーン**: `asia-northeast1-b` (東京)
* **マシンタイプ**: `e2-standard-4` (4 vCPU, 16 GB RAM)
* **ブートディスク**: 50 GB（バランスド永続ディスク `pd-balanced`、Ubuntu 22.04 LTS Minimal）
* **ネットワークタグ**: `palworld-node`
* **スワップ設定**: 8 GB（`/swapfile`）
* **外部 IP**: 静的外部 IP（`palworld-static-ip`）

### 2.2 VPC ファイアウォール
| ルール名 | ターゲットタグ | 方向 | プロトコル/ポート | 送信元 | 目的 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `allow-palworld-udp` | `palworld-node` | 上り (INGRESS) | `udp:8211` | `0.0.0.0/0` | ゲーム接続 |

### 2.3 Cloud Storage (GCS)
* **バケット名**: `palworld-backups-[PROJECT_ID]`
* **ストレージクラス**: Standard
* **世代管理 / クリーンアップ**: 30日以上経過した日次バックアップを `backup_gcs.sh` で自動削除

---

## 3. サーバーソフトウェア仕様 (Docker)

### 3.1 コンテナ構成 (`docker-compose.yml`)
```yaml
services:
  palworld-server:
    image: thijsvanloef/palworld-server-docker:latest
    container_name: palworld-server
    restart: unless-stopped
    ports:
      - "8211:8211/udp"
      - "25575:25575/tcp"
      - "8212:8212/tcp"
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Tokyo
    env_file:
      - server.env
    volumes:
      - ./data:/palworld/
      - ./backups:/palworld/backups/
    deploy:
      resources:
        limits:
          memory: 15G
    stop_grace_period: 30s
```

---

## 4. Discord Bot 連携仕様

### 4.1 応答タイプ制御（3秒タイムアウト完全回避）
* **インタラクション受信時**: 即座に `DEFERRED_CHANNEL_MESSAGE_WITH_SOURCE` (Type 5) または `DEFERRED_UPDATE_MESSAGE` (Type 6) で ACK 応答。
* **処理完了後**: Discord Webhook エンドポイント（`PATCH /webhooks/{app_id}/{token}/messages/@original`）に処理結果を非同期送信。

### 4.2 コマンド一覧
* `/server start`: VM を起動し、起動中ステータスと接続 IP を返信。
* `/server stop`: データを保存（GCS同期）した上で安全に VM をシャットダウン。
* `/server status`: 現在の VM 状態（稼働中 / 停止中 / 起動中）、接続IPを表示。
* `/server panel`: ボタン付きの常設ダッシュボード Embed を出力。

---

## 5. 自動化スクリプト一覧

| スクリプト | 役割 |
| :--- | :--- |
| [`setup_vm.sh`](file:///Users/2005nk/.gemini/antigravity/scratch/palworld-gcp-server/scripts/setup_vm.sh) | Docker導入、8GB Swap作成、環境変数初期化、cron登録（アイドル監視+2時間おきGCSバックアップ）、logrotate設定、コンテナ起動を一括実行 |
| [`idle_checker.sh`](file:///Users/2005nk/.gemini/antigravity/scratch/palworld-gcp-server/scripts/idle_checker.sh) | REST API で人数を監視し、30分無人で REST Save → Docker Down → GCSバックアップ → VM停止の順に安全シャットダウン |
| [`backup_gcs.sh`](file:///Users/2005nk/.gemini/antigravity/scratch/palworld-gcp-server/scripts/backup_gcs.sh) | セーブデータを tar.gz 化し GCS バケットへアトミックアップロード & 30日以上前のアーカイブ自動削除 |
| [`restore_gcs.sh`](file:///Users/2005nk/.gemini/antigravity/scratch/palworld-gcp-server/scripts/restore_gcs.sh) | GCS からバックアップを取得し、展開テストと整合性検証を行った上で安全に復元 |
| [`migrate_save.py`](file:///Users/2005nk/.gemini/antigravity/scratch/palworld-gcp-server/scripts/migrate_save.py) | ローカルセーブデータの整合性診断とホストGUID移行支援 |

---

## 6. コスト試算（東京リージョン）

| 項目 | 単価 | 月間稼働想定 | 月額概算 |
| :--- | :--- | :--- | :--- |
| **Compute Engine (`e2-standard-4`)** | $0.162 / 時間 | 120時間（平日夜+週末） | **約 $19.4 (約 2,900 円)** |
| **永続ディスク (50GB SSD)** | $0.054 / GB / 月 | 730時間（常時維持） | **約 $2.7 (約 400 円)** |
| **静的外部 IP (停止中)** | $0.010 / 時間 | 610時間（停止中時間） | **約 $6.1 (約 900 円)** |
| **Cloud Storage (バックアップ)** | $0.023 / GB / 月 | 5GB | **約 $0.1 (約 15 円)** |
| **Cloud Functions (Bot)** | 200万回無料 | 数千回 | **$0.0 (0 円)** |
| **合計** | - | - | **約 4,200 円 / 月** |
