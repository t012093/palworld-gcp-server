require('dotenv').config();

const APP_ID = process.env.DISCORD_APPLICATION_ID;
const BOT_TOKEN = process.env.DISCORD_BOT_TOKEN;
const GUILD_ID = process.env.DISCORD_GUILD_ID; // 省略時はグローバル登録

if (!APP_ID || !BOT_TOKEN) {
  console.error("❌ Error: DISCORD_APPLICATION_ID and DISCORD_BOT_TOKEN must be set in .env");
  process.exit(1);
}

const commands = [
  {
    name: "server",
    description: "パルワールドサーバーの管理コマンド",
    options: [
      {
        name: "start",
        description: "サーバーを起動します",
        type: 1 // SUB_COMMAND
      },
      {
        name: "stop",
        description: "サーバーを停止します",
        type: 1
      },
      {
        name: "status",
        description: "現在のサーバー稼働状況と参加人数を確認します",
        type: 1
      },
      {
        name: "panel",
        description: "常設のコントロールパネル（ボタン付き）を表示します",
        type: 1
      }
    ]
  }
];

const url = GUILD_ID
  ? `https://discord.com/api/v10/applications/${APP_ID}/guilds/${GUILD_ID}/commands`
  : `https://discord.com/api/v10/applications/${APP_ID}/commands`;

async function registerCommands() {
  console.log(`📡 Registering slash commands to Discord (${GUILD_ID ? 'Guild' : 'Global'})...`);
  try {
    const response = await fetch(url, {
      method: "PUT",
      headers: {
        "Authorization": `Bot ${BOT_TOKEN}`,
        "Content-Type": "application/json"
      },
      body: JSON.stringify(commands)
    });

    if (response.ok) {
      console.log("✅ Successfully registered slash commands!");
    } else {
      const errText = await response.text();
      console.error("❌ Failed to register commands:", errText);
      process.exit(1);
    }
  } catch (err) {
    console.error("❌ Network error while registering commands:", err.message);
    process.exit(1);
  }
}

registerCommands().catch((err) => {
  console.error("❌ Fatal error:", err);
  process.exit(1);
});
