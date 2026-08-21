require('dotenv').config();
const { Client, GatewayIntentBits, EmbedBuilder, ActionRowBuilder, ButtonBuilder, ButtonStyle } = require('discord.js');
const { execFile } = require('child_process');
const util = require('util');
const execFileAsync = util.promisify(execFile);

const PROJECT_ID = process.env.GCP_PROJECT_ID || '';
const ZONE = process.env.GCP_ZONE || 'asia-northeast1-b';
const INSTANCE_NAME = process.env.GCP_INSTANCE_NAME || 'palworld-server-vm';
const BOT_TOKEN = process.env.DISCORD_BOT_TOKEN;
const SERVER_PASSWORD = process.env.SERVER_PASSWORD || '';

const client = new Client({
  intents: [GatewayIntentBits.Guilds, GatewayIntentBits.GuildMessages],
});

async function runGcloud(args) {
  try {
    const { stdout } = await execFileAsync('gcloud', [
      ...args,
      '--project', PROJECT_ID,
      '--zone', ZONE,
      '--quiet',
    ]);
    return { success: true, stdout };
  } catch (err) {
    console.error('runGcloud error:', err.message);
    return { success: false, error: err.stderr || err.message };
  }
}

async function getVMStatus() {
  try {
    const res = await runGcloud([
      'compute', 'instances', 'describe', INSTANCE_NAME,
      '--format=json(status,networkInterfaces[0].accessConfigs[0].natIP)',
    ]);
    if (!res.success) {
      return { status: 'UNKNOWN', ip: '不明', error: res.error };
    }
    const data = JSON.parse(res.stdout);
    const ip = data.networkInterfaces?.[0]?.accessConfigs?.[0]?.natIP || '未割り当て';
    return { status: data.status, ip };
  } catch (err) {
    console.error('getVMStatus parse error:', err);
    return { status: 'UNKNOWN', ip: '不明', error: err.message };
  }
}

async function startVM() {
  const res = await runGcloud(['compute', 'instances', 'start', INSTANCE_NAME]);
  return res;
}

async function stopVM() {
  const res = await runGcloud(['compute', 'instances', 'stop', INSTANCE_NAME]);
  return res;
}

function createControlPanel(status, ip) {
  const isRunning = status === 'RUNNING';
  const isTransitioning = ['PROVISIONING', 'STAGING', 'STOPPING', 'SUSPENDING', 'REPAIRING'].includes(status);

  let color, statusText, desc;
  const pwText = SERVER_PASSWORD ? `\n🔑 **パスワード:** \`${SERVER_PASSWORD}\`` : '';
  if (isRunning) {
    color = 0x57F287; // 緑
    statusText = '🟢 稼働中 (ONLINE)';
    desc = `🌐 **接続IP:** \`${ip}:8211\`${pwText}\n👥 **最大人数:** 16人\n⏱️ **無人監視:** 30分間0人で自動停止`;
  } else if (isTransitioning) {
    color = 0xFEE75C; // 黄
    statusText = `🟡 状態変更中 (${status})`;
    desc = 'しばらくお待ちの上、「🔄 状態更新」ボタンを押してください。';
  } else {
    color = 0xED4245; // 赤
    statusText = '🔴 停止中 (OFFLINE)';
    desc = `下の「🟢 サーバー起動」ボタンを押すと約1〜2分で起動します。${pwText ? '\n\n' + pwText.trim() : ''}`;
  }

  const embed = new EmbedBuilder()
    .setTitle('🎮 Palworld Server Control Panel')
    .setDescription(`**ステータス:** ${statusText}\n\n${desc}`)
    .setColor(color)
    .setFooter({ text: `VM: ${INSTANCE_NAME} | Zone: ${ZONE}` })
    .setTimestamp();

  const row = new ActionRowBuilder().addComponents(
    new ButtonBuilder()
      .setCustomId('btn_start')
      .setLabel('🟢 サーバー起動')
      .setStyle(ButtonStyle.Success)
      .setDisabled(isRunning || isTransitioning),
    new ButtonBuilder()
      .setCustomId('btn_stop')
      .setLabel('🔴 サーバー停止')
      .setStyle(ButtonStyle.Danger)
      .setDisabled(!isRunning || isTransitioning),
    new ButtonBuilder()
      .setCustomId('btn_status')
      .setLabel('🔄 状態更新')
      .setStyle(ButtonStyle.Secondary)
  );

  return { embeds: [embed], components: [row] };
}

client.once('ready', () => {
  console.log(`✅ Logged in as ${client.user.tag}!`);
  console.log('🤖 Palworld Discord Bot is online and listening via gcloud CLI.');
});

client.on('interactionCreate', async (interaction) => {
  try {
    const isButton = interaction.isButton();
    const isCommand = interaction.isChatInputCommand();

    if (!isButton && !isCommand) return;

    await interaction.deferReply().catch(() => {});

    const action = isButton
      ? interaction.customId.replace('btn_', '')
      : interaction.options.getSubcommand();

    if (action === 'start') {
      const { status, ip, error } = await getVMStatus();
      if (error) {
        return interaction.editReply({ content: `❌ VM 状態の取得に失敗しました: ${error}` });
      }
      if (status === 'RUNNING') {
        const data = isButton
          ? createControlPanel(status, ip)
          : { content: `⚠️ サーバーは既に稼働しています！ 接続IP: \`${ip}:8211\`${SERVER_PASSWORD ? ` (PW: \`${SERVER_PASSWORD}\`)` : ''}` };
        return interaction.editReply(data);
      }
      const result = await startVM();
      if (!result.success) {
        return interaction.editReply({ content: `❌ サーバー起動に失敗しました: ${result.error}` });
      }
      await new Promise(r => setTimeout(r, 4000));
      const updated = await getVMStatus();
      const data = isButton
        ? createControlPanel(updated.status, updated.ip)
        : { content: `🚀 **サーバー起動リクエストを受け付けました！**\n約1〜2分で接続可能になります。\n接続IP: \`${updated.ip}:8211\`${SERVER_PASSWORD ? ` (PW: \`${SERVER_PASSWORD}\`)` : ''}` };
      return interaction.editReply(data);
    }

    if (action === 'stop') {
      const { status, ip, error } = await getVMStatus();
      if (error) {
        return interaction.editReply({ content: `❌ VM 状態の取得に失敗しました: ${error}` });
      }
      if (status === 'TERMINATED' || status === 'STOPPED') {
        const data = isButton
          ? createControlPanel(status, ip)
          : { content: '⚠️ サーバーは既に停止しています。' };
        return interaction.editReply(data);
      }
      const result = await stopVM();
      if (!result.success) {
        return interaction.editReply({ content: `❌ サーバー停止に失敗しました: ${result.error}` });
      }
      const data = isButton
        ? createControlPanel('STOPPING', ip)
        : { content: '🛑 **サーバー停止リクエストを受け付けました。**\nデータを安全に保存してシャットダウンします。' };
      return interaction.editReply(data);
    }

    if (action === 'status' || action === 'panel') {
      const { status, ip } = await getVMStatus();
      return interaction.editReply(createControlPanel(status, ip));
    }
  } catch (err) {
    console.error('Interaction error:', err);
    if (interaction.deferred || interaction.replied) {
      interaction.editReply({ content: '❌ エラーが発生しました。' }).catch(() => {});
    }
  }
});

client.login(BOT_TOKEN);
