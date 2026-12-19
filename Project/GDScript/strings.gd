extends RefCounted
const WORDS := {
	"Could not switch saves. Current save kept.": ["切換失敗，已保留目前存檔。", "切换失败，已保留当前存档。"],
	"Could not delete save. Current save kept.": ["刪除失敗，已保留目前存檔。", "删除失败，已保留当前存档。"],
	"DLC Content:": ["DLC 擴充內容：", "DLC 扩充内容："],
	"DLC Content": ["DLC 擴充內容", "DLC 扩充内容"],
	"ON (Waves 1-100 • Lv 20)": ["開啟（1-100 關 • 等級 20）", "开启（1-100 关 • 等级 20）"],
	"ON (Waves 1-100 • Lv 15)": ["開啟（1-100 關 • 等級 15）", "开启（1-100 关 • 等级 15）"],
	"ON (Waves 1-100)": ["開啟（1-100 關）", "开启（1-100 关）"],
	"OFF (Original 1-50)": ["關閉（原版 1-50 關）", "关闭（原版 1-50 关）"],
	"Endless Mode:": ["無盡模式：", "无尽模式："],
	"Insane (DLC Max)": ["瘋狂模式（DLC 滿等敵軍）", "疯狂模式（DLC 满级敌军）"],
	"Endless (Classic)": ["經典無盡（原版）", "经典无尽（原版）"],
	"Insane": ["瘋狂模式", "疯狂模式"],
	"Insane ∞": ["瘋狂 ∞", "疯狂 ∞"],
	"Insane: %s": ["瘋狂：%s", "疯狂：%s"],
	"DLC: +%d%% Archer Attack Bonus": ["DLC：+%d%% 弓箭手攻擊加成", "DLC：+%d%% 弓箭手攻击加成"],
	"DLC: +%d%% Peasant Attack Bonus": ["DLC：+%d%% 農兵攻擊加成", "DLC：+%d%% 农兵攻击加成"],
	"DLC: Max %d Active, 12s Cooldown": ["DLC：同時上限 %d 位，冷卻 12 秒", "DLC：同时上限 %d 位，冷却 12 秒"],
	"DLC: Summons %d Archers": ["DLC：隨行 %d 位弓箭手", "DLC：随行 %d 位弓箭手"],
	"DLC: %d%% Damage Reflect": ["DLC：%d%% 反彈敵方傷害", "DLC：%d%% 反弹敌方伤害"],
	"DLC: %d%% Damage Reduction": ["DLC：%d%% 傷害減免", "DLC：%d%% 伤害减免"],
	"DLC: -%d%% Cooldown": ["DLC：冷卻縮減 %d%%", "DLC：冷却缩减 %d%%"],
	"DLC: %d%% Damage Reduction, -%d%% Cooldown": ["DLC：%d%% 傷害減免，冷卻縮減 %d%%", "DLC：%d%% 伤害减免，冷却缩减 %d%%"],
	"DLC: %d%% Enemy Move Slow": ["DLC：攻擊緩速敵軍 %d%%", "DLC：攻击缓速敌军 %d%%"],
	"DLC: -%d%% Enemy Move & Attack Speed": ["DLC：降低敵軍 %d%% 移速與攻速", "DLC：降低敌军 %d%% 移速与攻速"],
	"DLC: Reduce enemy move and attack speed by %d%%": ["DLC：降低敵方移速與攻速 %d%%", "DLC：降低敌方移速与攻速 %d%%"],
	"DLC: Freezes enemies for %.1fs": ["DLC：凍結敵人 %.1f 秒", "DLC：冻结敌人 %.1f 秒"],
	"DLC: Freezes enemies %s (Bosses: -50%% dmg/atk spd)": ["DLC：凍結敵人 %s（Boss：傷害與攻速 -50%%）", "DLC：冻结敌人 %s（Boss：伤害与攻速 -50%%）"],
	"DLC: Pulls enemies together for %.2gs": ["DLC：聚攏敵軍 %.2g 秒", "DLC：聚拢敌军 %.2g 秒"],
	"DLC: Pulls enemies together for %s": ["DLC：聚攏敵軍 %s", "DLC：聚拢敌军 %s"],
	"DLC: +%d%% Enemy Vulnerability for 5s": ["DLC：敵軍易傷 +%d%%（持續 5 秒）", "DLC：敌军易伤 +%d%%（持续 5 秒）"],
	"DLC: %s Vulnerability, -%d%% Cooldown": ["DLC：易傷 %s，冷卻縮減 %d%%", "DLC：易伤 %s，冷却缩减 %d%%"],
	"DLC: %s Enemy Vulnerability": ["DLC：敵軍易傷 %s", "DLC：敌军易伤 %s"],
	"DLC: %s Enemy Move & Attack Speed (non-stacking)": ["DLC：降低敵軍移速與攻速 %s（不與 Ash 疊加）", "DLC：降低敌军移速与攻速 %s（不与 Ash 叠加）"],
	"DLC: Drive-through and slows remaining enemies -%d%% (10s)": ["DLC：貫穿碾壓並緩速剩餘敵軍 -%d%%（10 秒）", "DLC：贯穿碾压并缓速剩余敌军 -%d%%（10 秒）"],
	"Original Knockback:": ["原版擊退：", "原版击退："],
	"Original Catapults:": ["原版碎石陣：", "原版碎石阵："],
	"Original Mechanism:": ["原版機制：", "原版机制："],
	"Original Mechanism": ["原版機制", "原版机制"],
	"Adjust": ["調整", "调整"],
	"Original Catapults": ["原版碎石陣", "原版碎石阵"],
	"Original Knockback": ["原版擊退", "原版击退"],
	"Original Wiseman Heal": ["原版智者補血邏輯", "原版智者补血逻辑"],
	"Original Healer Logic": ["原版補血與走位邏輯", "原版补血与走位逻辑"],
	"Restore 2011 Catapult Volley multi-rock damage calculation": ["還原 2011 原版碎石陣多段滾石傷害公式", "还原 2011 原版碎石阵多段滚石伤害公式"],
	"Restore 2011 probabilistic knockback on all melee hits": ["還原 2011 原版全近戰機率擊退機制", "还原 2011 原版全近战概率击退机制"],
	"Restore 2011 frontmost-ally lock & walk-by heal behavior": ["還原 2011 原版智者鎖定最前線友軍與行進補血邏輯", "还原 2011 原版智者锁定最前线友军与行进补血逻辑"],
	"Restore 2011 Payload heal priority, walk-by heal & positioning": ["還原 2011 原版補血優先順序、行進補血與走位邏輯", "还原 2011 原版补血优先顺序、行进补血与走位逻辑"],
	"DLC: Summons Lv %d Allies": ["DLC：召喚 Lv %d 友軍", "DLC：召唤 Lv %d 友军"],
	"DLC: Summons Lv %d Allies, Heals +%d%%": ["DLC：召喚 Lv %d 友軍，並回復全體友軍 +%d%% 生命", "DLC：召唤 Lv %d 友军，并回复全体友军 +%d%% 生命"],
	"ON (Original)": ["開啟（原版擊退）", "开启（原版击退）"],
	"ON (Original Catapults)": ["開啟（原版碎石陣）", "开启（原版碎石阵）"],
	"OFF (Default)": ["關閉（預設）", "关闭（默认）"],
	"Portrait Zoom:": ["直立鏡頭縮放：", "竖屏镜头缩放："],
	"Delete Save?": ["刪除存檔？", "删除存档？"],
	"Are you sure you want to delete \"%s\"?": ["確定要刪除存檔「%s」嗎？", "确定要删除存档“%s”吗？"],
	"Enabling Custom Gold or Levels will not affect your original saved progress.": ["開啟自訂金幣或等級不會影響原有存檔進度。", "开启自定义金币或等级不会影响原有存档进度。"],
	"Thank You for Playing!": ["感謝遊玩！", "感谢游玩！"],
	"You cleared all 100 waves! Insane Mode is now unlocked!": ["感謝遊玩！您已通關全部 100 波，Insane 模式已解鎖！", "感谢游玩！您已通关全部 100 波，Insane 模式已解锁！"],
	"DLC: Negative value reduces enemy move & attack speed (-%d%%)": ["DLC：負值代表降低敵方移速與攻速（-%d%%）", "DLC：负值代表降低敌方移速与攻速（-%d%%）"],
	"DLC: %d%% Lifesteal": ["DLC：%d%% 攻擊吸血", "DLC：%d%% 攻击吸血"],
	"DLC: Heals Allies +%d%%": ["DLC：為友軍回復 +%d%% 生命", "DLC：为友军回复 +%d%% 生命"],
	"DLC: Starts at L%d (%d Iron Cap)": ["DLC：開局 L%d（%d 鐵上限）", "DLC：开局 L%d（%d 铁上限）"],
	"Toggling DLC ON or OFF will not affect your existing progress.": ["關閉或開啟 DLC 不會影響原有進度。", "关闭或开启 DLC 不会影响原有进度。"],
	"DLC Disabled": ["已關閉 DLC", "已关闭 DLC"],
	"Your DLC progress and upgrades are safely kept and will not be deleted. Re-enable DLC Content anytime to continue.": ["已遊玩的 DLC 進度與升級不會被刪除，隨時可重新開啟 DLC 繼續遊玩。", "已游玩的 DLC 进度与升级不会被删除，随时可重新开启 DLC 继续游玩。"],
	"Campaign Complete!": ["普通模式通關！", "普通模式通关！"],
	"You completed all 50 waves! DLC Content (Waves 51-100, Insane Mode & raised upgrade level caps above Lv 10) is now unlocked in Options > Game Settings.": ["恭喜完成全部 50 關！您現在可在「設定 → 遊戲設定」中開啟 DLC 擴充內容（51–100 關、瘋狂模式，並開放單位等級上限提升至 10 等以上）。", "恭喜完成全部 50 关！您现在可在「设置 → 游戏设置」中开启 DLC 扩充内容（51–100 关、疯狂模式，并开放单位等级上限提升至 10 级以上）。"],
	"DLC Level Cap Unlocked!": ["等級上限已提升！", "等级上限已提升！"],
	"You cleared Wave 50! DLC Waves 51-100 and higher upgrade level caps (Lv 11+) are now unlocked!": ["恭喜通關第 50 關！DLC 第 51–100 關以及單位升級等級上限（10 等以上）現已正式開放！", "恭喜通关第 50 关！DLC 第 51–100 关以及单位升级等级上限（10 级以上）现已正式开放！"],
	"Enable DLC": ["開啟 DLC", "开启 DLC"],
	"Later": ["稍後再說", "稍后再说"],
	"Done": ["完成", "完成"],
	"Portrait Mode:": ["直立模式：", "竖屏模式："],
	"ON (Portrait 19.5:9)": ["開啟（直立 19.5:9）", "开启（竖屏 19.5:9）"],
	"OFF (Landscape)": ["關閉（橫向顯示）", "关闭（横向显示）"],
	"Enter Wave Number": ["輸入自訂關卡", "输入自定义关卡"],
	"Wave 1 - %d (or ∞)": ["關卡 1 - %d（或無盡 ∞）", "关卡 1 - %d（或无尽 ∞）"],
	"Replaces Iron Fist": ["取代鐵拳","取代铁拳"],
	"Previous wave": ["上一關","上一关"],
	"Next wave": ["下一關","下一关"],
	"You Unlocked": [
		"新解鎖",
		"新解锁"
	],
	"Play": [
		"開始遊戲",
		"开始游戏"
	],
	"Options": [
		"設定",
		"设置"
	],
	"Endless": [
		"無盡模式",
		"无尽模式"
	],
	"Menu": [
		"選單",
		"菜单"
	],
	"Back": [
		"返回",
		"返回"
	],
	"Continue": [
		"繼續",
		"继续"
	],
	"Credits": [
		"製作名單",
		"制作名单"
	],
	"Reset Game": [
		"重設遊戲",
		"重置游戏"
	],
	"Reset Current Game": [
		"重設遊戲？",
		"重置游戏？"
	],
	"Intro": [
		"開場動畫",
		"开场动画"
	],
	"Sound": [
		"音效",
		"音效"
	],
	"Music": [
		"音樂",
		"音乐"
	],
	"Resume": [
		"繼續",
		"继续"
	],
	"Restart": [
		"重新開始",
		"重新开始"
	],
	"Quit": [
		"退出",
		"退出"
	],
	"Paused": [
		"暫停",
		"暂停"
	],
	"Victory": [
		"勝利",
		"胜利"
	],
	"Defeat": [
		"戰敗",
		"战败"
	],
	"Upgrades": [
		"升級",
		"升级"
	],
	"Select Troops": [
		"選擇兵種",
		"选择兵种"
	],
	"Select Skills": [
		"選擇技能",
		"选择技能"
	],
	"Select A Unit": [
		"選擇兵種",
		"选择兵种"
	],
	"Select An Ability": [
		"選擇技能",
		"选择技能"
	],
	"Select at least one unit.": [
		"請至少選擇一個兵種。",
		"请至少选择一个兵种。"
	],
	"Select at least one ability.": [
		"請至少選擇一個技能。",
		"请至少选择一个技能。"
	],
	"Awarded:": [
		"過關獎勵",
		"过关奖励"
	],
	"Collected:": [
		"戰場拾取",
		"战场拾取"
	],
	"Total:": [
		"總計",
		"总计"
	],
	"Score: %s": [
		"得分 %s",
		"得分 %s"
	],
	"Troops": [
		"兵種",
		"兵种"
	],
	"Castle": [
		"城堡",
		"城堡"
	],
	"Troop": [
		"兵種",
		"兵种"
	],
	"Castle Upgrade": [
		"城堡升級",
		"城堡升级"
	],
	"Unique Troop": [
		"特殊兵種",
		"特殊兵种"
	],
	"Hero": [
		"英雄",
		"英雄"
	],
	"Skill": [
		"技能",
		"技能"
	],
	"Weapon": [
		"武器",
		"武器"
	],
	"- Skill -": [
		"－ 技能 －",
		"－ 技能 －"
	],
	"- Weapon -": [
		"－ 武器 －",
		"－ 武器 －"
	],
	"Wave ∞": [
		"無盡模式",
		"无尽模式"
	],
	"Wave %d": [
		"第 %d 關",
		"第 %d 关"
	],
	"LEVEL %d": [
		"等級 %d",
		"等级 %d"
	],
	"Lvl %d": [
		"等級 %d",
		"等级 %d"
	],
	"Unlocked At Wave %d": [
		"第 %d 關解鎖",
		"第 %d 关解锁"
	],
	"MAX": [
		"滿級",
		"满级"
	],
	"USE FIST": [
		"換上鐵拳",
		"换上铁拳"
	],
	"USE SAW": [
		"換上電鋸",
		"换上电锯"
	],
	"BUY": [
		"購買",
		"购买"
	],
	"UPGRADE": [
		"升級",
		"升级"
	],
	"DOWNGRADE": [
		"降級",
		"降级"
	],
	"*Must buy to use": [
		"＊購買後即可使用",
		"＊购买后即可使用"
	],
	"A hero has appeared!": [
		"英雄登場！",
		"英雄登场！"
	],
	"Ash is hurt! Tap to resume.": [
		"艾許受傷了！點一下繼續",
		"艾许受伤了！点一下继续"
	],
	"Trial progress is temporary. Turn both off to restore.": [
		"自訂進度暫時生效，關閉兩項即可復原。",
		"自定义进度暂时生效，关闭两项即可复原。"
	],
	"Gold": ["金幣", "金币"],
	"Levels": ["等級", "等级"],
	"Set all levels": ["全局等級", "全局等级"],
	"Applies to all unlocked upgrades up to each item's limit.": [
		"套用至所有已解鎖的項目，最高為各項等級上限。",
		"应用至所有已解锁的项目，最高为各项等级上限。"
	],
	"Set the current trial balance.": ["設定本次試玩的金幣餘額。", "设置本次试玩的金币余额。"],
	"TRIAL SETTINGS": [
		"自訂遊戲",
		"自定义游戏"
	],
	"Custom gold": [
		"自訂金幣",
		"自定义金币"
	],
	"Upgrade level": [
		"自訂等級",
		"自定义等级"
	],
	"Cancel": [
		"取消",
		"取消"
	],
	"Apply": [
		"套用",
		"应用"
	],
	"RESET": [
		"重設",
		"重设"
	],
	"GRAPHICS & LEVELS": [
		"顯示與關卡",
		"显示与关卡"
	],
	"DISPLAY, GRAPHICS & LEVELS": [
		"顯示與關卡",
		"显示与关卡"
	],
	"Trial active • Gold / Levels": [
		"自訂遊戲（已啟用）",
		"自定义游戏（已启用）"
	],
	"Trial • Gold / Levels": [
		"自訂遊戲",
		"自定义游戏"
	],
	"Display Mode:": [
		"顯示模式",
		"显示模式"
	],
	"Fullscreen": [
		"全螢幕",
		"全屏"
	],
	"Windowed": [
		"視窗",
		"窗口"
	],
	"Display: Fullscreen": [
		"全螢幕",
		"全屏"
	],
	"Display: Windowed": [
		"視窗模式",
		"窗口模式"
	],
	"ON": ["開啟","开启"],
	"OFF": ["關閉","关闭"],
	"Unavailable": ["不支援","不支持"],
	"Auto (Native)": ["自動（原生）","自动（原生）"],
	"Auto (Fullscreen)": ["自動（全螢幕）","自动（全屏）"],
	"All levels": ["全局等級","全局等级"],
	"Resolution:": [
		"解析度",
		"分辨率"
	],
	"Custom W x H:": [
		"自訂寬高",
		"自定义宽高"
	],
	"Level Select:": [
		"關卡選擇",
		"关卡选择"
	],
	"ON (Wave Picker Enabled)": [
		"開啟選關",
		"开启选关"
	],
	"OFF (Normal Progress)": [
		"依序闖關",
		"依序闯关"
	],
	"Choose Wave:": [
		"選擇關卡",
		"选择关卡"
	],
	"Go": [
		"前往",
		"前往"
	],
	"Language": [
		"語言",
		"语言"
	],
	"Game Settings": [
		"遊戲設定",
		"游戏设置"
	],
	"Settings": [
		"設定",
		"设置"
	],
	"Loading": [
		"載入中",
		"加载中"
	],
	"NEW": [
		"新",
		"新"
	],
	"Boomstick": [
		"霰彈槍",
		"霰弹枪"
	],
	"Deathcoaster": [
		"死亡戰車",
		"死亡战车"
	],
	"Crossbow Skeletons": [
		"骷髏弩手",
		"骷髅弩手"
	],
	"Drummer Skeleton": [
		"骷髏鼓手",
		"骷髅鼓手"
	],
	"Dryads": [
		"樹妖",
		"树妖"
	],
	"Evil Ash": [
		"邪惡艾許",
		"邪恶艾许"
	],
	"Evil Sheila": [
		"邪惡希拉",
		"邪恶希拉"
	],
	"Flute Skeleton": [
		"骷髏笛手",
		"骷髅笛手"
	],
	"Flying Necronomicon": [
		"飛行魔法書",
		"飞行魔法书"
	],
	"Horseback Skeletons": [
		"骷髏騎兵",
		"骷髅骑兵"
	],
	"Mini Ashes": [
		"迷你艾許",
		"迷你艾许"
	],
	"Pit Monsters": [
		"深坑怪物",
		"深坑怪物"
	],
	"Shield Skeleton": [
		"盾牌骷髏",
		"盾牌骷髅"
	],
	"Spear Skeletons": [
		"骷髏槍兵",
		"骷髅枪兵"
	],
	"Sword Skeletons": [
		"骷髏劍士",
		"骷髅剑士"
	],
	"Deadite Witch": [
		"亡靈女巫",
		"亡灵女巫"
	],
	"Insufficient\nGold": [
		"金幣不足",
		"金币不足"
	],
	"SWITCH TO\nIRON FIST": [
		"換上鐵拳",
		"换上铁拳"
	],
	"SWITCH TO\nCHAINSAW": [
		"換上電鋸",
		"换上电锯"
	],
	"All awarded gold, item upgrades, and the current wave will be reset.\n\nAre you sure you want to continue?": [
		"獲得的金幣、物品等級和關卡進度都會重設。\n\n確定要繼續嗎？",
		"获得的金币、物品等级和关卡进度都会重设。\n\n确定要继续吗？"
	],
	"Protect the book!": [
		"保護魔法書！",
		"保护魔法书！"
	],
	"Touch the screen": [
		"按住畫面左右兩側",
		"按住画面左右两侧"
	],
	"to move Ash left or right": [
		"讓艾許往左或往右移動",
		"让艾许往左或往右移动"
	],
	"Ash attacks automatically": [
		"艾許會自動攻擊",
		"艾许会自动攻击"
	],
	"Tap the Skill button": [
		"點一下技能按鈕",
		"点一下技能按钮"
	],
	"for a powerful attack": [
		"發動強力攻擊",
		"发动强力攻击"
	],
	"Ash is hurt!": [
		"艾許受傷了！",
		"艾许受伤了！"
	],
	"Run left to avoid attacks": [
		"往左跑，躲開敵人的攻擊",
		"往左跑，躲开敌人的攻击"
	],
	"You lose if he falls": [
		"艾許倒下就會戰敗",
		"艾许倒下就会战败"
	],
	"Smithy makes iron": [
		"鐵匠會打造鐵錠",
		"铁匠会打造铁锭"
	],
	"to summon allies": [
		"消耗鐵錠就能召喚友軍",
		"消耗铁锭就能召唤友军"
	],
	"Tap the peasant": [
		"點一下農夫圖示",
		"点一下农夫图示"
	],
	"to summon him": [
		"召喚農夫",
		"召唤农夫"
	],
	"Grab iron bars": [
		"撿起鐵錠",
		"捡起铁锭"
	],
	"for your smithy": [
		"交給鐵匠",
		"交给铁匠"
	],
	"Grab gold coins": [
		"撿起金幣",
		"捡起金币"
	],
	"for upgrades": [
		"用來升級",
		"用来升级"
	],
	"Upgrade your smithy": [
		"升級鐵匠",
		"升级铁匠"
	],
	"so he works faster": [
		"加快打造鐵錠的速度",
		"加快打造铁锭的速度"
	],
	"Archer": [
		"弓箭手",
		"弓箭手"
	],
	"Long range\nLow damage\nLow health": [
		"遠距離／低傷害／低生命值",
		"远距离／低伤害／低生命值"
	],
	"A person becomes an archer for two reasons: first, they can't stand all that heavy armor, and second, because they hate getting hit.": [
		"有人當弓箭手是因為眼力好，也有人只是不想站在前排。",
		"有人当弓箭手是因为眼力好，也有人只是不想站在前排。"
	],
	"Armored Guard": [
		"重甲士兵",
		"重甲士兵"
	],
	"Slow attack\nHigh health": [
		"攻速慢／高生命值",
		"攻速慢／高生命值"
	],
	"This guy is armored so heavily that he almost can't swing his gigantic sword! But, all of that armor takes a while for the enemies to break through.": [
		"穿著這身重甲，光是抬起手來就得費一番功夫。",
		"穿着这身重甲，光是抬起手来就得费一番功夫。"
	],
	"Arthur": [
		"雅瑟",
		"雅瑟"
	],
	"Comes with archers\nMedium damage\nHigh health": [
		"率領弓箭手出戰／中等傷害／高生命值",
		"率领弓箭手出战／中等伤害／高生命值"
	],
	"Untrusting at first, but he commands the loyalty of his subjects. Once you convince him to fight for you, he should prove to be a valuable ally indeed.": [
		"他起初不信任你，卻能一聲令下，讓弓箭手為你而戰。",
		"他起初不信任你，却能一声令下，让弓箭手为你而战。"
	],
	"Ash": [
		"艾許",
		"艾许"
	],
	"Medium damage\nMedium health": [
		"中等傷害／中等生命值",
		"中等伤害／中等生命值"
	],
	"Ashley J. 'Ash' Williams: Housewares. Sent back in time by the Necronomicon to lead the resistance against the Army of Darkness.": [
		"艾許原本在百貨公司賣家用品，卻被魔法書送回過去，率領眾人抵抗黑暗大軍。",
		"艾许原本在百货公司卖家用品，却被魔法书送回过去，率领众人抵抗黑暗大军。"
	],
	"Wall Catapults": [
		"城牆投石機",
		"城墙投石机"
	],
	"Adds catapults to castle walls: boulders will knock back enemies": [
		"在城牆上架設投石機，巨石能擊退敵人。",
		"在城墙上架设投石机，巨石能击退敌人。"
	],
	"\"Sticks and stones will break your bones\" is a great motto when fighting skeletons. This takes care of the \"stones\" part. Plus, the more you invest, the more you get.": [
		"對付骷髏，大石頭正好派上用場。投入越多，火力越強。",
		"对付骷髅，大石头正好派上用场。投入越多，火力越强。"
	],
	"Henry": [
		"亨利",
		"亨利"
	],
	"Moves fast\nHigh damage\nHigh health": [
		"移動快／高傷害／高生命值",
		"移动快／高伤害／高生命值"
	],
	"Henry the Red, Lord of the Northlands and leader of its people.": [
		"紅髮亨利是北境領主，也是北境人民的領袖。",
		"红发亨利是北境领主，也是北境人民的领袖。"
	],
	"Horseman": [
		"騎兵",
		"骑兵"
	],
	"Moves fast\nHigh damage\nLow health": [
		"移動快／高傷害／低生命值",
		"移动快／高伤害／低生命值"
	],
	"Speak softly and carry a big stick. Riding an armored horse helps, too.": [
		"輕聲細語，手持大棒。再騎上一匹披甲戰馬就更好了。",
		"轻声细语，手持大棒。再骑上一匹披甲战马就更好了。"
	],
	"Wall Archers": [
		"城牆弓箭手",
		"城墙弓箭手"
	],
	"Adds archers to the castle walls": [
		"在城牆上部署弓箭手。",
		"在城墙上部署弓箭手。"
	],
	"Wouldn't you love to stand on the castle walls, safe from harm, raining death upon the Deadites below? So would these guys. With enough funding, they may even be able to afford flaming arrows.": [
		"站在城牆上向下射擊，安全又痛快。經費充足的話，還能用上火箭。",
		"站在城墙上向下射击，安全又痛快。经费充足的话，还能用上火箭。"
	],
	"Necronomicon": [
		"魔法書",
		"魔法书"
	],
	"Increase health of the gate protecting the Necronomicon": [
		"提高守護魔法書的城門生命值。",
		"提高守护魔法书的城门生命值。"
	],
	"You spent all that time getting the book, and you kind of need it to get back to your own time, so you may as well spend a little coin to beef up the gate protecting it, right?": [
		"好不容易才拿到這本書，還得靠它回家。花點金幣加固城門吧！",
		"好不容易才拿到这本书，还得靠它回家。花点金币加固城门吧！"
	],
	"Peasant": [
		"農夫",
		"农夫"
	],
	"Low damage\nLow health": [
		"低傷害／低生命值",
		"低伤害／低生命值"
	],
	"Primitive minds, incapable of understanding molecular compounds and alloys, make great fodder for slowing down the hordes.": [
		"雖然不懂分子和合金，拖慢敵軍腳步倒是很在行。",
		"虽然不懂分子和合金，拖慢敌军脚步倒是很在行。"
	],
	"Smithy": [
		"鐵匠",
		"铁匠"
	],
	"Start at higher smithy level": [
		"提高戰鬥開始時的鐵匠等級。",
		"提高战斗开始时的铁匠等级。"
	],
	"The iron smith may never be your friend, but he knows the value of hard work. He also knows the value of quick work. If you pay him gold, he is sure to go the extra mile for you and get iron out more quickly.": [
		"鐵匠未必是你的朋友，但他懂得勤奮的價值。多給點金幣，他的手腳就會更快。",
		"铁匠未必是你的朋友，但他懂得勤奋的价值。多给点金币，他的手脚就会更快。"
	],
	"Spearman": [
		"長槍兵",
		"长枪兵"
	],
	"Medium range\nHigh damage\nLow health": [
		"中距離／高傷害／低生命值",
		"中距离／高伤害／低生命值"
	],
	"They prefer to stand a bit behind the front lines, poking your enemies with spears.": [
		"他們喜歡站在前線稍後方，用長槍刺向敵人。",
		"他们喜欢站在前线稍后方，用长枪刺向敌人。"
	],
	"Sword-boy": [
		"送劍童子",
		"送剑童子"
	],
	"Gives swords to peasants\nMoves fast\nLow health": [
		"為農夫配劍／移動快／低生命值",
		"为农夫配剑／移动快／低生命值"
	],
	"Little guy with lots of swords, runs through the ranks outfitting your peasants with real weapons.": [
		"小傢伙背著滿滿的劍穿梭隊伍，讓農夫也能拿到像樣的武器。",
		"小家伙背着满满的剑穿梭队伍，让农夫也能拿到像样的武器。"
	],
	"Swordsman": [
		"劍士",
		"剑士"
	],
	"The bread and butter of medieval combat. One part armor, one part sword, two parts brute strength. A bit primitive, but a solid fighter ready to hold the line.": [
		"一份盔甲、一份利劍、兩份蠻力。這就是能守住陣線的中世紀戰士。",
		"一份盔甲、一份利剑、两份蛮力。这就是能守住阵线的中世纪战士。"
	],
	"The Pit": [
		"陷阱",
		"陷阱"
	],
	"Enemies who get knocked back may fall in": [
		"被擊退的敵人有機會掉入深坑。",
		"被击退的敌人有机会掉入深坑。"
	],
	"The only person ever to escape the pit was Ashley Williams (you). So knocking Deadites in basically guarantees they won't be coming back. Unfortunately, not even a skeleton is stupid enough to fall in by accident.": [
		"只有艾許曾從坑裡逃出來。就連骷髏也不會自己往下跳，得推牠們一把。",
		"只有艾许曾从坑里逃出来。就连骷髅也不会自己往下跳，得推牠们一把。"
	],
	"Torch-boy": [
		"火炬童子",
		"火炬童子"
	],
	"Gives archers fire arrows\nMoves fast\nLow health": [
		"為弓箭手點燃箭矢／移動快／低生命值",
		"为弓箭手点燃箭矢／移动快／低生命值"
	],
	"Someone has to light the arrows on fire, right? This guy right here!": [
		"總得有人替箭頭點火，就是他了！",
		"总得有人替箭头点火，就是他了！"
	],
	"Wiseman": [
		"智者",
		"智者"
	],
	"Heals allies\nLow health": [
		"治療友軍／低生命值",
		"治疗友军／低生命值"
	],
	"Sure, he tells you what to do and makes you memorize stupid words, but he heals your units, which isn't all bad.": [
		"他總愛發號施令，還要你記住古怪的咒語。幸好，他也會治療你的軍隊。",
		"他总爱发号施令，还要你记住古怪的咒语。幸好，他也会治疗你的军队。"
	],
	"Arrow Volley": [
		"箭雨",
		"箭雨"
	],
	"Shoots flaming arrows in front of Ash": [
		"向艾許前方射出火箭。",
		"向艾许前方射出火箭。"
	],
	"At your signal, archers will rain fire upon the enemies who stand before you.": [
		"只要一聲令下，弓箭手就會讓敵人沐浴在火雨之中。",
		"只要一声令下，弓箭手就会让敌人沐浴在火雨之中。"
	],
	"Catapult Volley": [
		"巨石陣",
		"巨石阵"
	],
	"Launch catapult boulders in front of Ash: damage is spread across enemies": [
		"朝艾許前方投擲巨石，傷害由範圍內的敵人分攤。",
		"朝艾许前方投掷巨石，伤害由范围内的敌人分摊。"
	],
	"One rock hurts a lot, so it's safe to guess that many rocks hurt a lot more.": [
		"挨一顆石頭已經夠痛了，挨上一整片呢？",
		"挨一颗石头已经够痛了，挨上一整片呢？"
	],
	"Summon the Deathcoaster to attack all enemies": [
		"召喚死亡戰車衝撞所有敵人。",
		"召唤死亡战车冲撞所有敌人。"
	],
	"A 1973 Oldsmobile Delta 88, retrofitted with the latest in steam and Deadite demolishing technology. The crowning achievement in Ash's long history in science.": [
		"一九七三年的奧茲摩比 Delta 88，加裝了蒸汽動力與掃蕩亡靈的裝置。艾許的科學傑作！",
		"一九七三年的奥兹摩比 Delta 88，加装了蒸汽动力与扫荡亡灵的装置。艾许的科学杰作！"
	],
	"Magic Words": [
		"魔法咒語",
		"魔法咒语"
	],
	"Summon random allies, just don't forget the words": [
		"隨機召喚友軍，別忘了咒語！",
		"随机召唤友军，别忘了咒语！"
	],
	"Clatto Verata N... Necktie? Nectar? Nickel? Noodle?": [
		"克拉圖、維拉塔、尼……尼龍？泥巴？麵條？",
		"克拉图、维拉塔、尼……尼龙？泥巴？面条？"
	],
	"Super Boomstick": [
		"超級霰彈槍",
		"超级霰弹枪"
	],
	"A powerful shotgun blast": [
		"發射威力強大的霰彈。",
		"发射威力强大的霰弹。"
	],
	"A twelve-gauge double-barreled Remington. S-Mart's top of the line. This sweet baby was made in Grand Rapids, Michigan. Retails for about a $109.95. It's got a walnut stock, cobalt blue steel, and a hair trigger.": [
		"密西根州出產的雷明頓雙管霰彈槍，配上胡桃木槍托和鈷藍鋼。這可是超市裡的頂級貨。",
		"密西根州出产的雷明顿双管霰弹枪，配上胡桃木枪托和钴蓝钢。这可是超市里的顶级货。"
	],
	"The Wrong Book": [
		"吸人魔法書",
		"吸人魔法书"
	],
	"Absorbs some enemies, based on their remaining health": [
		"依敵人剩餘的生命值吸入部分敵軍。",
		"依敌人剩余的生命值吸入部分敌军。"
	],
	"This fake Necronomicon sucks... but maybe you can turn this to your advantage when pointed at a deadite horde.": [
		"這本假魔法書可真會吸。把它對準亡靈大軍就對了。",
		"这本假魔法书可真会吸。把它对准亡灵大军就对了。"
	],
	"Chainsaw": [
		"電鋸",
		"电锯"
	],
	"Medium range weapon: replaces Iron Fist": [
		"中距離武器，裝備後取代鐵拳。",
		"中距离武器，装备后取代铁拳。"
	],
	"The same chainsaw that was used to remove Ash's hand, now his most lethal weapon": [
		"曾經奪走艾許一隻手的電鋸，如今成了他最致命的武器。",
		"曾经夺走艾许一只手的电锯，如今成了他最致命的武器。"
	],
	"Iron Fist": [
		"鐵拳",
		"铁拳"
	],
	"Short range weapon: punch enemies close to Ash": [
		"近距離武器，打擊靠近艾許的敵人。",
		"近距离武器，打击靠近艾许的敌人。"
	],
	"This fine piece of medievil engineering makes modern prosthetics look frail by comparison": [
		"在這件中世紀工藝傑作面前，現代義肢也顯得脆弱。",
		"在这件中世纪工艺杰作面前，现代义肢也显得脆弱。"
	],
	"Save Files": [
		"存檔管理",
		"存档管理"
	],
	"SAVE FILES": [
		"存檔管理",
		"存档管理"
	],
	"Default Save": [
		"預設存檔",
		"默认存档"
	],
	"Enter save name": [
		"輸入存檔名稱",
		"输入存档名称"
	],
	"New Save": [
		"新增存檔",
		"新建存档"
	],
	"Save Copy": [
		"另存副本",
		"另存副本"
	],
	"Load": [
		"讀取",
		"读取"
	],
	"Active": [
		"使用中",
		"使用中"
	],
	"Rename": [
		"改名",
		"改名"
	],
	"Delete": [
		"刪除",
		"删除"
	],
	"CUSTOM SETTINGS": [
		"自訂設定",
		"自定义设置"
	],
	"Custom • Gold / Levels": [
		"自訂 • 金幣 / 等級",
		"自定义 • 金币 / 等级"
	],
	"Custom active • Gold / Levels": [
		"自訂啟用 • 金幣 / 等級",
		"自定义启用 • 金币 / 等级"
	],
	"Changes save to your current file. Turn both off to restore pre-custom progress.": [
		"修改會直接存入目前存檔；兩項全關並套用可回退至自訂前狀態。",
		"修改会直接存入当前存档；两项全关并应用可回退至自定义前状态。"
	],
	"Set the current gold balance.": [
		"直接設定目前存檔的金幣餘額。",
		"直接设置当前存档的金币余额。"
	],
	"Restore": [
		"回退",
		"回退"
	],
	"Max": [
		"滿級",
		"满级"
	],
	"Gold: %d": [
		"金幣：%d",
		"金币：%d"
	],
	"Current Save: %s": [
		"目前存檔：%s",
		"当前存档：%s"
	],
	"Current Save: %s (%s)": [
		"目前存檔：%s（%s）",
		"当前存档：%s（%s）"
	],
	"Loaded": [
		"★ 已載入",
		"★ 已加载"
	],
	"Loaded: %s (%s)": [
		"已載入存檔：%s（%s）",
		"已加载存档：%s（%s）"
	],
	"Created & Loaded: %s": [
		"已建立並載入：%s",
		"已新建并加载：%s"
	],
	"Saved Copy: %s": [
		"已另存並載入：%s",
		"已另存并加载：%s"
	],
	"Renamed: %s": [
		"已重新命名：%s",
		"已重命名：%s"
	],
	"DLC: Scorches ground, burning passing enemies %d/s (%s)": [
		"DLC：留下燃燒地面，經過敵軍受到每秒 %d 灼燒傷害（%s）",
		"DLC：留下燃烧地面，经过敌军受到每秒 %d 灼烧伤害（%s）"
	],
	"Camera Zoom:": [
		"鏡頭遠近：",
		"镜头远近："
	],
	"Camera Zoom": [
		"鏡頭遠近",
		"镜头远近"
	]
}
