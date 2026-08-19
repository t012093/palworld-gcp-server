const { verifyKey, InteractionType, InteractionResponseType } = require('discord-interactions');
const compute = require('@google-cloud/compute');

const instancesClient = new compute.InstancesClient();

const PROJECT_ID = process.env.GCP_PROJECT_ID;
const ZONE = process.env.GCP_ZONE || 'asia-northeast1-b';
const INSTANCE_NAME = process.env.GCP_INSTANCE_NAME || 'palworld-server-vm';
const PUBLIC_KEY = process.env.DISCORD_PUBLIC_KEY;
const APP_ID = process.env.DISCORD_APPLICATION_ID;

// 起動時バリデーション (P1-13)
if (!PROJECT_ID) console.error('FATAL: GCP_PROJECT_ID environment variable is not set.');
if (!PUBLIC_KEY) console.error('FATAL: DISCORD_PUBLIC_KEY environment variable is not set.');
if (!APP_ID) console.error('FATAL: DISCORD_APPLICATION_ID environment variable is not set.');

// ==============================
// GCP VM 操作（エラーのサニタイズ付き） (P1-10)
// ==============================

function sanitizeError(err) {
  const msg = err?.message || 'Unknown error';
  if (/permission|forbidden/i.test(msg)) return 'GCP 権限エラー。Cloud Functions のサービスアカウント権限を確認してください。';
  if (/not found/i.test(msg)) return `VM "${INSTANCE_NAME}" が見つかりません。インスタンス名・ゾーンを確認してください。`;
  if (/ECONNREFUSED|ETIMEDOUT|ENOTFOUND/i.test(msg)) return 'GCP API への接続に失敗しました。しばらく後に再試行してください。';
  return 'GCP API エラーが発生しました。管理者にログの確認を依頼してください。';
}

async function getVMStatus() {
  try {
    const [instance] = await instancesClient.get({
      project: PROJECT_ID, zone: ZONE, instance: INSTANCE_NAME,
    });
    return {
      status: instance.status,
      ip: instance.networkInterfaces?.[0]?.accessConfigs?.[0]?.natIP || '未割り当て',
    };
  } catch (err) {
    console.error('getVMStatus error:', err);
    return { status: 'UNKNOWN', ip: '不明', error: sanitizeError(err) };
  }
}

async function startVM() {
  try {
    const [operation] = await instancesClient.start({
      project: PROJECT_ID, zone: ZONE, instance: INSTANCE_NAME,
    });
    return { success: true, operation };
  } catch (err) {
    console.error('startVM error:', err);
    return { success: false, error: sanitizeError(err) };
  }
}

async function stopVM() {
  try {
    const [operation] = await instancesClient.stop({
      project: PROJECT_ID, zone: ZONE, instance: INSTANCE_NAME,
    });
    return { success: true, operation };
  } catch (err) {
    console.error('stopVM error:', err);
    return { success: false, error: sanitizeError(err) };
  }
}

// ==============================
// Discord Webhook followup / edit (P0-1: Deferred Response 対応)
// ==============================

async function editOriginal(interactionToken, data) {
  const url = `https://discord.com/api/v10/webhooks/${APP_ID}/${interactionToken}/messages/@original`;
  try {
    const resp = await fetch(url, {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(data),
    });
    if (!resp.ok) {
      console.error('editOriginal failed:', resp.status, await resp.text());
    }
  } catch (err) {
    console.error('editOriginal error:', err);
  }
}

// ==============================
// コントロールパネル Embed
// ==============================

function createControlPanel(status, ip) {
  const isRunning = status === 'RUNNING';
  const isTransitioning = ['PROVISIONING', 'STAGING', 'STOPPING', 'SUSPENDING', 'REPAIRING'].includes(status);

  let color, statusText, desc;
  if (isRunning) {
    color = 0x57F287;
    statusText = '🟢 稼働中 (ONLINE)';
    desc = `🌐 **接続IP:** \`${ip}:8211\`\n👥 **最大人数:** 16人\n⏱️ **無人監視:** 30分間0人で自動停止`;
  } else if (isTransitioning) {
    color = 0xFEE75C;
    statusText = `🟡 状態変更中 (${status})`;
    desc = 'しばらくお待ちの上、「🔄 状態更新」ボタンを押してください。';
  } else {
    color = 0xED4245;
    statusText = '🔴 停止中 (OFFLINE)';
    desc = '下のボタンを押すと約1〜2分で起動します。';
  }

  return {
    embeds: [{
      title: '🎮 Palworld Server Control Panel',
      description: `**ステータス:** ${statusText}\n\n${desc}`,
      color,
      footer: { text: `VM: ${INSTANCE_NAME} | Region: ${ZONE}` },
      timestamp: new Date().toISOString(),
    }],
    components: [{
      type: 1,
      components: [
        { type: 2, custom_id: 'btn_start', label: '🟢 サーバー起動', style: 3, disabled: isRunning || isTransitioning },
        { type: 2, custom_id: 'btn_stop', label: '🔴 サーバー停止', style: 4, disabled: !isRunning || isTransitioning },
        { type: 2, custom_id: 'btn_status', label: '🔄 状態更新', style: 2 },
      ],
    }],
  };
}

// ==============================
// バックグラウンド処理（Deferred 応答後に実行） (P0-1, P1-9, P1-12)
// ==============================

async function processAction(action, interactionToken, isButton) {
  try {
    if (action === 'start') {
      const { status, ip, error } = await getVMStatus();
      if (error) {
        await editOriginal(interactionToken, { content: `❌ VM 状態の取得に失敗しました: ${error}` });
        return;
      }
      if (status === 'RUNNING') {
        const data = isButton
          ? createControlPanel(status, ip)
          : { content: `⚠️ サーバーは既に稼働しています！ IP: \`${ip}:8211\`` };
        await editOriginal(interactionToken, data);
        return;
      }
      const result = await startVM();
      if (!result.success) {
        await editOriginal(interactionToken, { content: `❌ サーバー起動に失敗しました: ${result.error}` });
        return;
      }
      // 起動リクエスト成功後、少し待って IP を再取得
      await new Promise(resolve => setTimeout(resolve, 5000));
      const updated = await getVMStatus();
      const data = isButton
        ? createControlPanel(updated.status, updated.ip)
        : { content: `🚀 **サーバー起動リクエストを受け付けました！**\n約1〜2分で接続可能になります。\n接続IP: \`${updated.ip}:8211\`` };
      await editOriginal(interactionToken, data);
      return;
    }

    if (action === 'stop') {
      const { status, ip, error } = await getVMStatus();
      if (error) {
        await editOriginal(interactionToken, { content: `❌ VM 状態の取得に失敗しました: ${error}` });
        return;
      }
      if (status === 'TERMINATED' || status === 'STOPPED') {
        const data = isButton
          ? createControlPanel(status, ip)
          : { content: '⚠️ サーバーは既に停止しています。' };
        await editOriginal(interactionToken, data);
        return;
      }
      const result = await stopVM();
      if (!result.success) {
        await editOriginal(interactionToken, { content: `❌ サーバー停止に失敗しました: ${result.error}` });
        return;
      }
      const data = isButton
        ? createControlPanel('STOPPING', ip)
        : { content: '🛑 **サーバー停止リクエストを受け付けました。**\nデータを保存して安全にシャットダウンします。' };
      await editOriginal(interactionToken, data);
      return;
    }

    if (action === 'status' || action === 'panel') {
      const { status, ip } = await getVMStatus();
      await editOriginal(interactionToken, createControlPanel(status, ip));
      return;
    }

    // 未知の action (P1-12)
    await editOriginal(interactionToken, { content: '⚠️ 未知のコマンドです。' });
  } catch (err) {
    console.error('processAction unhandled error:', err);
    await editOriginal(interactionToken, {
      content: `❌ 予期しないエラーが発生しました: ${sanitizeError(err)}`,
    }).catch(() => {});
  }
}

// ==============================
// Cloud Functions エントリーポイント
// ==============================

exports.discordHandler = async (req, res) => {
  // 1. 署名検証 (P1-11: rawBody が存在しない場合は即拒否)
  const signature = req.headers['x-signature-ed25519'];
  const timestamp = req.headers['x-signature-timestamp'];
  const rawBody = req.rawBody;

  if (!rawBody) {
    return res.status(400).send('Missing raw request body');
  }

  const isValid = PUBLIC_KEY && verifyKey(rawBody, signature, timestamp, PUBLIC_KEY);
  if (!isValid) {
    return res.status(401).send('Invalid request signature');
  }

  const interaction = req.body;

  // 2. Discord PING
  if (interaction.type === InteractionType.PING) {
    return res.json({ type: InteractionResponseType.PONG });
  }

  // 3. スラッシュコマンド & ボタン
  const isButton = interaction.type === InteractionType.MESSAGE_COMPONENT;
  const isCommand = interaction.type === InteractionType.APPLICATION_COMMAND;

  if (isButton || isCommand) {
    const customId = interaction.data?.custom_id;
    const subCommand = interaction.data?.options?.[0]?.name;
    const action = customId ? customId.replace('btn_', '') : subCommand;

    // (P0-1) 即座に Deferred Response を返す（3秒タイムアウト回避）
    // type 6 = DEFERRED_UPDATE_MESSAGE (ボタン用: 既存メッセージを後で更新)
    // type 5 = DEFERRED_CHANNEL_MESSAGE_WITH_SOURCE (コマンド用: 「考え中...」表示)
    const deferType = isButton ? 6 : 5;
    res.json({ type: deferType });

    // バックグラウンドで GCP API 操作を実行し、完了後に followup で結果を送信
    // Cloud Functions gen2 (Cloud Run) では、レスポンス送信後も async 処理が完了するまでインスタンスは維持される
    await processAction(action, interaction.token, isButton);
    return;
  }

  // 未知の Interaction Type（MODAL_SUBMIT 等）には安全にACKを返す
  return res.json({ type: InteractionResponseType.PONG });
};
