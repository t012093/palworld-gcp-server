#!/usr/bin/env python3
"""
Palworld Save Migration & Diagnostics Helper
ローカルPCのセーブデータをGCP専用サーバーへ移行する際の検証・支援ツール
"""

import os
import sys
import glob

def check_save_structure(target_dir):
    print("==========================================")
    print("🔍 Palworld Save Migration Diagnostics")
    print(f"Target Directory: {target_dir}")
    print("==========================================")

    if not os.path.exists(target_dir):
        print(f"❌ Error: Directory '{target_dir}' does not exist.")
        print("\nUsage:")
        print("  python3 scripts/migrate_save.py [path_to_world_folder]")
        print("Example:")
        print("  python3 scripts/migrate_save.py ./data/Pal/Saved/SaveGames/0/4F78A9C...")
        return False

    # Level.sav の存在チェック
    level_sav = os.path.join(target_dir, "Level.sav")
    level_meta = os.path.join(target_dir, "LevelMeta.sav")
    players_dir = os.path.join(target_dir, "Players")

    has_level = os.path.isfile(level_sav)
    has_meta = os.path.isfile(level_meta)
    has_players = os.path.isdir(players_dir)

    print(f"[{'✅' if has_level else '❌'}] Level.sav (World Data)")
    print(f"[{'✅' if has_meta else '⚠️'}] LevelMeta.sav (World Metadata)")
    print(f"[{'✅' if has_players else '❌'}] Players/ directory")

    if not has_level or not has_players:
        print("\n❌ Incomplete save structure. Ensure you copied the folder inside SaveGames/0/<WorldGUID>/")
        return False

    # プレイヤーファイルの診断
    player_files = glob.glob(os.path.join(players_dir, "*.sav"))
    print(f"\nFound {len(player_files)} player save file(s):")
    
    has_host_save = False
    for pf in player_files:
        basename = os.path.basename(pf)
        clean_name = basename.replace("-", "")
        if clean_name.startswith("00000000000000000000000000000001"):
            has_host_save = True
            print(f"  - ⚠️  {basename} (LOCAL CO-OP HOST SAVE)")
        else:
            print(f"  - 👤 {basename}")

    if has_host_save:
        print("\n" + "="*50)
        print("⚠️  ATTENTION: Co-op Host Save Detected!")
        print("="*50)
        print("When migrating from local co-op (invite code) to a dedicated server,")
        print("the host player's character ID changes from '0000...0001' to their Steam GUID.")
        print("\nTo fix this so the host keeps their level, items, and pals:")
        print("1. Start the dedicated server and have the host connect once to generate their new player .sav file.")
        print("2. Run 'palworld-host-save-fix' tool:")
        print("   https://github.com/xNul/palworld-host-save-fix")
        print("3. Command:")
        print("   python3 fix-host-save.py <save_dir> <new_player_guid> 00000000000000000000000000000001")
        print("="*50)
    else:
        print("\n✅ Save data appears to be ready for dedicated server import!")

    return True

if __name__ == "__main__":
    target = sys.argv[1] if len(sys.argv) > 1 else "./data/Pal/Saved/SaveGames/0"
    if os.path.exists(target):
        subdirs = sorted([os.path.join(target, d) for d in os.listdir(target) if os.path.isdir(os.path.join(target, d))])
        if subdirs:
            target = subdirs[0]

    success = check_save_structure(target)
    sys.exit(0 if success else 1)
