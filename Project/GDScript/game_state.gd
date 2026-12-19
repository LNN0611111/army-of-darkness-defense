extends Node
## Session state (wave/gold/upgrade levels) persisted to user://save.json; loads automatically on boot.

const SAVE_PATH := "user://save.json"
const SAVES_DIR := "user://saves"
const SAVES_INDEX_PATH := "user://saves_index.json"

var active_slot_id := "default"
var active_slot_name := "Default Save"
var save_slots: Array = []
var _recovery_slot := ""

var current_wave := 1
var front_history: Dictionary = {}
var trial_gold := false
var trial_levels := false
var trial_amount := 10000
var trial_level := 5
var _trial_seeded := {}
var custom_backup: Dictionary = {}
var gold := 0

func trial_active() -> bool:
	return trial_gold or trial_levels

func has_custom_backup() -> bool:
	return not custom_backup.is_empty()

func _capture_custom_backup() -> void:
	if not custom_backup.is_empty():
		return
	custom_backup = {
		"dlc_saved_wave": dlc_saved_wave,
		"dlc_content": dlc_content,
		"current_wave": current_wave,
		"front_history": front_history.duplicate(true),
		"gold": gold,
		"total_gold": total_gold,
		"type_levels": _type_levels.duplicate(true),
		"selected_units": selected_units.duplicate(true),
		"selected_spells": selected_spells.duplicate(true),
		"endless_best": endless_best,
		"endless_unlocked": endless_unlocked,
		"insane_best": insane_best,
		"insane_unlocked": insane_unlocked,
		"insane_mode_selected": insane_mode_selected,
		"iron_cap_level": iron_cap_level,
		"weapon_locks": weapon_locks.duplicate(true),
		"active_melee_weapon": active_melee_weapon,
	}

func restore_custom_backup() -> bool:
	if custom_backup.is_empty():
		return false
	current_wave = int(custom_backup.get("current_wave", current_wave))
	var fh: Variant = custom_backup.get("front_history", {})
	if fh is Dictionary:
		front_history = fh.duplicate(true)
	gold = int(custom_backup.get("gold", 0))
	total_gold = int(custom_backup.get("total_gold", gold))
	var tl: Variant = custom_backup.get("type_levels", {})
	if tl is Dictionary:
		_type_levels = tl.duplicate(true)
	var su: Variant = custom_backup.get("selected_units", [])
	if su is Array:
		selected_units = su.duplicate(true)
	var ss: Variant = custom_backup.get("selected_spells", [])
	if ss is Array:
		selected_spells = ss.duplicate(true)
	endless_best = int(custom_backup.get("endless_best", endless_best))
	endless_unlocked = bool(custom_backup.get("endless_unlocked", endless_unlocked))
	insane_best = int(custom_backup.get("insane_best", insane_best))
	insane_unlocked = bool(custom_backup.get("insane_unlocked", insane_unlocked))
	insane_mode_selected = bool(custom_backup.get("insane_mode_selected", insane_mode_selected))
	iron_cap_level = clampi(int(custom_backup.get("iron_cap_level", 1)), 1, 6)
	var wl: Variant = custom_backup.get("weapon_locks", {})
	if wl is Dictionary:
		weapon_locks = wl.duplicate(true)
	active_melee_weapon = str(custom_backup.get("active_melee_weapon", ""))
	dlc_saved_wave = int(custom_backup.get("dlc_saved_wave", dlc_saved_wave))
	_align_saved_wave(custom_backup)
	custom_backup = {}
	trial_gold = false
	trial_levels = false
	_trial_seeded.clear()
	filter_loadout()
	save()
	return true

func configure_trial(override_money: bool, money: int, override_rank: bool, rank: int, wave_override := -1) -> void:
	# Apply directly to the active save (no separate progress split), while keeping a
	# rollback snapshot so turning both off restores pre-custom progress cleanly.
	if not override_money and not override_rank:
		if has_custom_backup():
			restore_custom_backup()
		else:
			trial_gold = false
			trial_levels = false
			_trial_seeded.clear()
			save()
		return
	if not has_custom_backup():
		_capture_custom_backup()
	if wave_override > 0:
		current_wave = clampi(wave_override, 1, active_final_wave() + 1)
	var was_trial_levels := trial_levels
	var prev_trial_level := trial_level
	trial_gold = override_money
	trial_levels = override_rank
	trial_amount = clampi(money, 0, 99999999)
	trial_level = clampi(rank, 1, max_custom_level())
	# Only reset per-item seed tracking when first enabling trial_levels or when the player actively changed the global rank;
	# editing custom gold alone must NOT overwrite manual upgrades/downgrades.
	if not trial_levels:
		_trial_seeded.clear()
	elif not was_trial_levels or trial_level != prev_trial_level:
		_trial_seeded.clear()
	if trial_gold:
		gold = trial_amount
	apply_trial_levels()
	save()

# Shop edits update the active save directly and persist immediately.
func edit_trial_gold(amount: int) -> void:
	if trial_gold:
		if not has_custom_backup():
			_capture_custom_backup()
		trial_amount = clampi(amount, 0, 99999999)
		gold = trial_amount
		save()

func edit_trial_levels(rank: int) -> void:
	if trial_levels:
		if not has_custom_backup():
			_capture_custom_backup()
		trial_level = clampi(rank, 1, max_custom_level())
		_trial_seeded.clear()
		apply_trial_levels()
		save()

func apply_trial_levels() -> void:
	filter_loadout()
	if trial_levels:
		var dlc_wave_cap := dlc_upgrades_unlocked()
		trial_level = clampi(trial_level, 1, max_custom_level())
		# Seed each unlocked item once per trial. Purchases and downgrades
		# must survive returning to the shop or changing the wave.
		for cat in ["units", "weapons", "spells"]:
			for key: String in DB.table(cat):
				var row := DB.entry(cat, key)
				if cat == "units" and not row.get("ally", false) and key not in ["ash","necronomicon","smithy","the_pit","inner_wall_archer","catapults"]:
					continue
				var count := DB.get_level_count(cat, key) if dlc_wave_cap else DB.get_vanilla_level_count(cat, key)
				if _trial_seeded.has(key):
					if count > 0 and get_type_level(key) > count:
						set_type_level(key, count)
					continue
				if count > 0 and current_wave >= int(row.get("unlock_wave", 1)):
					set_type_level(key, mini(count, trial_level))
					_trial_seeded[key] = true

var total_gold := 0

# type name -> 1-based upgrade level, chosen in the between-wave upgrade menu; defaults to 1 like a fresh save (castle upgrades default 0 until bought).
var _type_levels := {}

# the original seeds NO roster — auto-select fills it; the HUD tray re-gates per wave, so a stale list never fields locked troops.
var selected_units: Array = []

# the two spell slots picked in the upgrades SPELLS tab (empty -> main auto-equips by unlock order like a fresh save).
var selected_spells: Array = []

var endless_best := 0

# set once the campaign is beaten; also true implicitly once current_wave passes FINAL_WAVE (see is_endless_unlocked).
var endless_unlocked := false

# Separate post-Wave-100 Endless mode ("Insane") for DLC Content; stored independently from vanilla Endless.
var insane_best := 0
var insane_unlocked := false
var insane_mode_selected := false

const FINAL_WAVE := 50  # globals.final_wave (vanilla)
const DLC_FINAL_WAVE := 100
const FEATURE_HENRY_LIFESTEAL := true  # Rollback switch for Henry DLC lifesteal (Lv 11-20: 10%..100%)
const FEATURE_DLC_TROOP_CDR := true    # Rollback switch for non-hero/non-boy troop DLC cooldown reduction (up to 30% at max level)
const FEATURE_DLC_BOOMSTICK_FREEZE := true  # Rollback switch for Super Boomstick DLC Lv 11-15 freeze (1.5s..4.0s; bosses: -50% dmg/atk spd for half dur)
const FEATURE_DLC_VORTEX_PULL := true       # Rollback switch for Vortex DLC Lv 11-15 enemy pull/gather (2.0s..4.0s)
const FEATURE_VORTEX_SHIELD_FRONT := true   # Rollback switch for Vortex pulling shield_skeleton in front of other pulled enemies
const FEATURE_DLC_VULNERABILITY := true     # Rollback switch for DLC vulnerability debuff (Arrow Volley 12%..60%, Spearman 1%..12%, Horseman 3%..30%)
const FEATURE_DLC_TOWER_SLOW := true        # Rollback switch for Wall Archer DLC non-stacking slow (2.5%..10%)
const FEATURE_DLC_DEATHCOASTER_DRIVE_SLOW := true  # Rollback switch for Deathcoaster DLC drive-through + up to 30% slow for 10s
const FEATURE_DLC_SHEILA_LIFESTEAL := true    # Rollback switch for Evil Sheila DLC Wave 70-100 & Insane lifesteal (0%..50%)
const FEATURE_DLC_CATAPULT_BURN := true       # Rollback switch for Catapult Volley DLC Lv 11-15 burning ground hazard (up to 5s burn, 317 DPS at max)
const FEATURE_PORTRAIT_UI_V2 := true        # Rollback switch for mobile portrait black-mist non-stretch backgrounds & enlarged UI/HUD V2
const FEATURE_PORTRAIT_TROOPS_V3 := true      # Rollback switch for mobile portrait Select Troops 3x4 no-scroll layout, larger icons/tight stats, and enlarged tray slots
const FEATURE_PORTRAIT_UPGRADES_4ROW := true  # Rollback switch for mobile portrait Upgrades upward expansion to show 4 rows while keeping row/button/detail sizes unchanged
const TROOP_CDR_UNITS := ["peasant", "swordsman", "spearman", "archer", "armored_guard", "horseman"]

var dlc_content := false
var dlc_saved_wave := 0
var original_knockback := false
var original_catapults := false
var original_wiseman_heal := false

func set_original_knockback(on: bool) -> void:
	original_knockback = on

func set_original_catapults(on: bool) -> void:
	original_catapults = on

func set_original_wiseman_heal(on: bool) -> void:
	original_wiseman_heal = on

func has_cleared_wave_50() -> bool:
	return endless_unlocked or current_wave > FINAL_WAVE or dlc_saved_wave > FINAL_WAVE

func dlc_upgrades_unlocked() -> bool:
	## DLC upgrade caps (> Lv 10) open only after the player has cleared Wave 50.
	return dlc_content and has_cleared_wave_50()

func active_final_wave() -> int:
	return DLC_FINAL_WAVE if dlc_content else FINAL_WAVE

func endless_wave() -> int:
	return active_final_wave() + 1

func max_custom_level(wave_override := -1) -> int:
	if wave_override >= 0:
		return 21 if (dlc_content and (wave_override > FINAL_WAVE or has_cleared_wave_50())) else 10
	return 21 if dlc_upgrades_unlocked() else 10

func max_iron_level() -> int:
	return maxi(DB.iron_level_caps().size(), 1)

func max_alive_for_unit(type_name: String, lvl_override := 0) -> int:
	## Vanilla unique allies allow 1 alive at a time; in DLC mode (post-Wave 50) Wiseman unlocks 2 alive at Lv 16+.
	if not dlc_upgrades_unlocked() or type_name != "wiseman":
		return 1
	var lvl := lvl_override if lvl_override > 0 else get_type_level("wiseman")
	return 2 if lvl >= 16 else 1

func arthur_subordinate_count(lvl := 0) -> int:
	## Vanilla Arthur brings 2 archers; in DLC mode Lv 11+ silently upgrades to 4 archers.
	if not dlc_upgrades_unlocked():
		return 2
	var l := lvl if lvl > 0 else get_type_level("arthur")
	return 4 if l >= 11 else 2

func arthur_reflect_pct(lvl := 0) -> float:
	## DLC Arthur thorns/reflect: Lv 1-10 = 0%, Lv 11-20 = 4%..35% (integer-rounded).
	if not dlc_upgrades_unlocked():
		return 0.0
	var l := lvl if lvl > 0 else get_type_level("arthur")
	if l < 11:
		return 0.0
	var v: Variant = DB.get_stat("units", "arthur", "reflect_pct", l)
	if v != null:
		return clampf(float(v), 0.0, 0.35)
	return clampf(roundf(float(l - 10) * 3.5) / 100.0, 0.0, 0.35)

func ash_slow_pct(lvl := 0) -> float:
	## DLC Ash frost slow (move & attack speed): Lv 1-10 = 0%, Lv 11-20 = 2%..20%.
	if not dlc_upgrades_unlocked():
		return 0.0
	var l := lvl if lvl > 0 else get_type_level("ash")
	if l < 11:
		return 0.0
	var v: Variant = DB.get_stat("units", "ash", "slow_pct", l)
	if v != null:
		return clampf(float(v), 0.0, 0.20)
	return clampf(float(l - 10) * 0.02, 0.0, 0.20)

func ash_slow_duration(lvl := 0) -> float:
	## Fixed 5.0s duration regardless of Ash's level whenever Ash's DLC slow is active.
	if ash_slow_pct(lvl) <= 0.0:
		return 0.0
	return 5.0

func henry_lifesteal_pct(lvl := 0) -> float:
	## DLC Henry lifesteal (rollback-guarded): Lv 1-10 = 0%, Lv 11-20 = 10%..100%.
	if not FEATURE_HENRY_LIFESTEAL or not dlc_upgrades_unlocked():
		return 0.0
	var l := lvl if lvl > 0 else get_type_level("henry")
	if l < 11:
		return 0.0
	var v: Variant = DB.get_stat("units", "henry", "lifesteal_pct", l)
	if v != null:
		return clampf(float(v), 0.0, 1.00)
	return clampf(float(l - 10) * 0.10, 0.0, 1.00)

func sheila_lifesteal_pct(wave_num: int, is_insane: bool) -> float:
	## DLC Evil Sheila lifesteal (rollback-guarded): 0% through Wave 70, linearly ramping 0%->50% from Wave 70 to Wave 100 (50% in Insane).
	if not FEATURE_DLC_SHEILA_LIFESTEAL:
		return 0.0
	if is_insane:
		return 0.50
	if dlc_content and wave_num > 70:
		var t70 := clampf(float(wave_num - 70) / 30.0, 0.0, 1.0)
		return lerpf(0.0, 0.50, t70)
	return 0.0

func armored_guard_dr_pct(lvl := 0) -> float:
	## DLC Armored Guard damage reduction: Lv 1-10 = 0%, Lv 11-20 = 5%..50%.
	if not dlc_upgrades_unlocked():
		return 0.0
	var l := lvl if lvl > 0 else get_type_level("armored_guard")
	if l < 11:
		return 0.0
	var v: Variant = DB.get_stat("units", "armored_guard", "damage_reduction_pct", l)
	if v != null:
		return clampf(float(v), 0.0, 0.50)
	return clampf(float(l - 10) * 0.05, 0.0, 0.50)

func swordsman_dr_pct(lvl := 0) -> float:
	## DLC Swordsman damage reduction: Lv 1-10 = 0%, Lv 11-20 = 3%..30%.
	if not dlc_upgrades_unlocked():
		return 0.0
	var l := lvl if lvl > 0 else get_type_level("swordsman")
	if l < 11:
		return 0.0
	var v: Variant = DB.get_stat("units", "swordsman", "damage_reduction_pct", l)
	if v != null:
		return clampf(float(v), 0.0, 0.30)
	return clampf(float(l - 10) * 0.03, 0.0, 0.30)

func unit_dr_pct(type_name: String, lvl := 0) -> float:
	if type_name == "armored_guard":
		return armored_guard_dr_pct(lvl)
	if type_name == "swordsman":
		return swordsman_dr_pct(lvl)
	return 0.0

func super_boomstick_freeze_sec(lvl := 0) -> float:
	## DLC Super Boomstick freeze: Lv 1-10 = 0s, Lv 11-15 = 1.5s..4.0s (rollback via FEATURE_DLC_BOOMSTICK_FREEZE).
	## Bosses cannot be frozen; they instead receive -50% damage and -50% attack speed for half the duration.
	if not FEATURE_DLC_BOOMSTICK_FREEZE or not dlc_upgrades_unlocked():
		return 0.0
	var l := lvl if lvl > 0 else get_type_level("super_boomstick_blast")
	if l < 11:
		return 0.0
	var v: Variant = DB.get_stat("spells", "super_boomstick_blast", "freeze_duration", l)
	if v != null:
		return maxf(float(v), 0.0)
	return 1.5 + float(l - 11) * 0.625

func vortex_pull_sec(lvl := 0) -> float:
	## DLC Vortex enemy pull/gather: Lv 1-10 = 0s, Lv 11-15 = 2.0s..4.0s (rollback via FEATURE_DLC_VORTEX_PULL).
	if not FEATURE_DLC_VORTEX_PULL or not dlc_upgrades_unlocked():
		return 0.0
	var l := lvl if lvl > 0 else get_type_level("vortex")
	if l < 11:
		return 0.0
	var v: Variant = DB.get_stat("spells", "vortex", "pull_duration", l)
	if v != null:
		return maxf(float(v), 0.0)
	return clampf(2.0 + float(l - 11) * 0.5, 2.0, 4.0)

func arrow_volley_vuln_pct(lvl := 0) -> float:
	## DLC Arrow Volley vulnerability: Lv 1-10 = 0%, Lv 11-15 = 12%..60% for 5.0s (rollback via FEATURE_DLC_VULNERABILITY).
	if not FEATURE_DLC_VULNERABILITY or not dlc_upgrades_unlocked():
		return 0.0
	var l := lvl if lvl > 0 else get_type_level("arrow_volley")
	if l < 11:
		return 0.0
	var v: Variant = DB.get_stat("spells", "arrow_volley", "vuln_pct", l)
	if v != null:
		return clampf(float(v), 0.0, 1.0)
	return clampf(0.12 * float(l - 10), 0.0, 0.60)

func arrow_volley_vuln_dur(lvl := 0) -> float:
	if arrow_volley_vuln_pct(lvl) <= 0.0:
		return 0.0
	var l := lvl if lvl > 0 else get_type_level("arrow_volley")
	var v: Variant = DB.get_stat("spells", "arrow_volley", "vuln_duration", l)
	return float(v) if v != null else 5.0

func unit_vuln_pct(type_name: String, lvl := 0) -> float:
	## DLC Spearman (1%..12% rounded int) & Horseman (3%..30%) vulnerability on hit (Lv 11-20, rollback via FEATURE_DLC_VULNERABILITY).
	if not FEATURE_DLC_VULNERABILITY or not dlc_upgrades_unlocked():
		return 0.0
	if not (type_name in ["spearman", "horseman"]):
		return 0.0
	var l := lvl if lvl > 0 else get_type_level(type_name)
	if l < 11:
		return 0.0
	var v: Variant = DB.get_stat("units", type_name, "vuln_pct", l)
	if v != null:
		return clampf(float(v), 0.0, 1.0)
	if type_name == "spearman":
		return clampf(roundf(12.0 * float(l - 10) / 10.0) / 100.0, 0.0, 0.12)
	return clampf(0.30 * float(l - 10) / 10.0, 0.0, 0.30)

func wall_archer_slow_pct(lvl := 0) -> float:
	## DLC Wall Archer non-stacking move & attack speed slow: Lv 1-8 = 0%, Lv 9-12 = 2.5%..10%.
	if not FEATURE_DLC_TOWER_SLOW or not dlc_upgrades_unlocked():
		return 0.0
	var l := lvl if lvl > 0 else get_castle_level("inner_wall_archer")
	if l < 9:
		return 0.0
	var v: Variant = DB.get_stat("units", "inner_wall_archer", "slow_pct", l)
	if v != null:
		return clampf(float(v), 0.0, 0.25)
	return clampf(0.025 * float(l - 8), 0.0, 0.10)

func wall_archer_slow_duration(lvl := 0) -> float:
	return 3.0 if wall_archer_slow_pct(lvl) > 0.0 else 0.0

func deathcoaster_slow_pct(lvl := 0) -> float:
	## DLC Deathcoaster remaining-path slow: Lv 1-5 = 0%, Lv 6-8 = 10%..30% (rollback via FEATURE_DLC_DEATHCOASTER_DRIVE_SLOW).
	if not FEATURE_DLC_DEATHCOASTER_DRIVE_SLOW or not dlc_upgrades_unlocked():
		return 0.0
	var l := lvl if lvl > 0 else get_type_level("deathcoaster_spell")
	if l < 6:
		return 0.0
	var v: Variant = DB.get_stat("spells", "deathcoaster_spell", "slow_pct", l)
	if v != null:
		return clampf(float(v), 0.0, 0.50)
	return clampf(0.10 * float(l - 5), 0.0, 0.30)

func deathcoaster_slow_duration(lvl := 0) -> float:
	## Fixed 10.0s duration regardless of level whenever Deathcoaster slow is active.
	return 10.0 if deathcoaster_slow_pct(lvl) > 0.0 else 0.0

func catapult_burn_dps(lvl := 0) -> float:
	## DLC Catapult Volley burning ground DoT: Lv 1-10 = 0, Lv 11-15 = 428..1187 DPS (no slow).
	if not FEATURE_DLC_CATAPULT_BURN or not dlc_upgrades_unlocked():
		return 0.0
	var l := lvl if lvl > 0 else get_type_level("catapults_spell")
	if l < 11:
		return 0.0
	var v: Variant = DB.get_stat("spells", "catapults_spell", "burn_dps", l)
	if v != null:
		return maxf(float(v), 0.0)
	const FALLBACK := [428.0, 586.0, 774.0, 982.0, 1187.0]
	return FALLBACK[clampi(l - 11, 0, FALLBACK.size() - 1)]

func catapult_burn_duration(lvl := 0) -> float:
	## DLC Catapult Volley burning ground & burn duration: Lv 1-10 = 0s, Lv 11-15 = 3.0s..5.0s (max 5s).
	if catapult_burn_dps(lvl) <= 0.0:
		return 0.0
	var l := lvl if lvl > 0 else get_type_level("catapults_spell")
	var v: Variant = DB.get_stat("spells", "catapults_spell", "burn_duration", l)
	if v != null:
		return clampf(float(v), 0.0, 5.0)
	return clampf(3.0 + float(l - 11) * 0.5, 3.0, 5.0)

func troop_cooldown_reduction_pct(type_name: String, lvl := 0) -> float:
	## DLC troop cooldown reduction (rollback-guarded via FEATURE_DLC_TROOP_CDR):
	## Applies to standard troops (peasant/swordsman/spearman/archer/armored_guard/horseman),
	## excluding the 3 heroes (wiseman/arthur/henry) and swordboy/torchboy.
	## Scales proportionally across DLC levels (vanilla_max+1 .. dlc_max) from 6% up to 30% at max level.
	if not FEATURE_DLC_TROOP_CDR or not dlc_upgrades_unlocked():
		return 0.0
	if type_name not in TROOP_CDR_UNITS:
		return 0.0
	var l := lvl if lvl > 0 else get_type_level(type_name)
	var vanilla_max := DB.get_vanilla_level_count("units", type_name)
	var dlc_max := DB.get_level_count("units", type_name)
	if vanilla_max <= 0 or dlc_max <= vanilla_max or l <= vanilla_max:
		return 0.0
	return clampf(float(l - vanilla_max) / float(dlc_max - vanilla_max) * 0.30, 0.0, 0.30)

func swordboy_bonus_pct(lvl := 0) -> float:
	## Peasant attack multiplier bonus: vanilla / Lv 1 = +50%, DLC (post-Wave 50) Lv 2..5 -> +56% / +62% / +68% / +75%.
	if not dlc_upgrades_unlocked():
		return 0.50
	var l := lvl if lvl > 0 else get_type_level("swordboy")
	if l <= 1:
		return 0.50
	var v: Variant = DB.get_stat("units", "swordboy", "buff_bonus_pct", l)
	return float(v) if v != null else 0.50

func torchboy_bonus_pct(lvl := 0) -> float:
	## DLC (post-Wave 50) Archer attack multiplier bonus: Lv 1 = +10%, Lv 2 = +20%, ..., Lv 5 = +50% (0% before Wave 50 / vanilla).
	if not dlc_upgrades_unlocked():
		return 0.0
	var l := lvl if lvl > 0 else get_type_level("torchboy")
	if l <= 1:
		return 0.10
	var v: Variant = DB.get_stat("units", "torchboy", "buff_bonus_pct", l)
	return float(v) if v != null else 0.10

func is_insane_unlocked() -> bool:
	return insane_unlocked or (dlc_content and current_wave > DLC_FINAL_WAVE)

func unlock_insane() -> void:
	insane_unlocked = true

func is_insane_active() -> bool:
	return dlc_content and insane_mode_selected

func set_insane_mode(on: bool, persist_save := true) -> void:
	insane_mode_selected = on and dlc_content
	if persist_save:
		save()

func record_insane_score(score: int) -> void:
	if score > insane_best:
		insane_best = score

func _align_saved_wave(data: Dictionary) -> void:
	# Apply the current global DLC setting to a slot/backup saved under the other mode.
	var default_dlc := current_wave > FINAL_WAVE + 1 or (current_wave == FINAL_WAVE + 1 and not endless_unlocked)
	var saved_dlc := bool(data.get("dlc_content", default_dlc))
	if saved_dlc != dlc_content:
		var target := dlc_content
		dlc_content = saved_dlc
		set_dlc_content(target, false)

func set_dlc_content(enabled: bool, persist_save := true) -> void:
	if dlc_content == enabled:
		return
	if not enabled:
		# Non-destructive switch back to vanilla: preserve DLC wave (including 101 Endless/Insane) in dlc_saved_wave and NEVER erase earned _type_levels!
		if current_wave > FINAL_WAVE and current_wave <= DLC_FINAL_WAVE:
			if current_wave == FINAL_WAVE + 1 and endless_unlocked:
				# Classic Endless is already unlocked: preserve DLC Wave 51 while staying on Classic Endless (51).
				dlc_saved_wave = FINAL_WAVE + 1
				current_wave = FINAL_WAVE + 1
			else:
				dlc_saved_wave = current_wave
				current_wave = FINAL_WAVE
		elif current_wave > DLC_FINAL_WAVE:
			dlc_saved_wave = DLC_FINAL_WAVE + 1
			current_wave = FINAL_WAVE + 1
		dlc_content = false
		trial_level = clampi(trial_level, 1, 10)
	else:
		dlc_content = true
		if dlc_saved_wave > FINAL_WAVE and (current_wave == FINAL_WAVE or current_wave == FINAL_WAVE + 1):
			current_wave = mini(dlc_saved_wave, DLC_FINAL_WAVE + 1)
			dlc_saved_wave = 0
		elif current_wave == FINAL_WAVE + 1 and is_insane_unlocked():
			current_wave = DLC_FINAL_WAVE + 1
			dlc_saved_wave = 0
	if persist_save:
		save()

# 1-based iron-cap upgrade bought at the HUD smithy chip with IRON; persisted so the purchase survives restarts.
var iron_cap_level := 1

# getLocked semantics: true = NOT bought, so a fresh save fights gun-only.
var weapon_locks := {"iron_fist": true, "chainsaw": true}
# Currently equipped Ash melee weapon ("chainsaw", "iron_fist", or ""); allows reverting Chainsaw -> Iron Fist.
var active_melee_weapon := ""

var seen_smithy_tutorial := false

# the original's intro movie plays once, on the FIRST press of PLAY; set true on every video completion (replays included — idempotent).
var has_seen_intro := false

# Castle upgrades whose level 1 must be bought with gold start at 0 (unbought).
const CASTLE_DEFAULT_ZERO := ["inner_wall_archer", "catapults", "the_pit"]

func _preload_dlc_pref() -> void:
	## Load dlc_content flag from settings.json BEFORE load_save() so DLC trial_level (>10)
	## and DLC waves (51-100 / Insane) are never prematurely clamped during cold boot.
	var text := WebStore.get_item("settings")
	if text.is_empty() and FileAccess.file_exists("user://settings.json"):
		text = FileAccess.get_file_as_string("user://settings.json")
	if text.is_empty():
		return
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary and parsed.has("dlc_content"):
		dlc_content = bool(parsed.get("dlc_content", false))

func _ready() -> void:
	_preload_dlc_pref()
	_load_slots_index()
	if not load_save():
		_ensure_default_slot()
	filter_loadout()

func _exit_tree() -> void:
	if OS.get_cmdline_user_args().is_empty():
		save()

func _slot_path(slot_id: String) -> String:
	return "%s/%s.json" % [SAVES_DIR, slot_id]

func _ensure_saves_dir() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SAVES_DIR))

func _sanitize_slot_name(raw: String) -> String:
	var s := raw.strip_edges()
	if s.is_empty():
		return L10n.t("Default Save")
	if s.length() > 24:
		s = s.substr(0, 24)
	return s

func _load_slots_index() -> void:
	save_slots = []
	active_slot_id = "default"
	active_slot_name = "Default Save"
	if not FileAccess.file_exists(SAVES_INDEX_PATH):
		return
	var text := FileAccess.get_file_as_string(SAVES_INDEX_PATH)
	var parsed: Variant = JSON.parse_string(text) if not text.is_empty() else null
	if not (parsed is Dictionary):
		return
	var slots: Variant = parsed.get("slots", [])
	if slots is Array:
		for item in slots:
			if item is Dictionary and str(item.get("id", "")).is_valid_identifier():
				save_slots.append(item)
	var aid := str(parsed.get("active_id", "default"))
	for item in save_slots:
		if str(item.get("id", "")) == aid:
			active_slot_id = aid
			active_slot_name = str(item.get("name", "Default Save"))
			return
	if not save_slots.is_empty():
		active_slot_id = str(save_slots[0].get("id", "default"))
		active_slot_name = str(save_slots[0].get("name", "Default Save"))

func _save_slots_index() -> bool:
	if not OS.get_cmdline_user_args().is_empty():
		return true
	_ensure_saves_dir()
	return _write_atomic(SAVES_INDEX_PATH, JSON.stringify({
		"version": 1,
		"active_id": active_slot_id,
		"slots": save_slots,
	}))

func _write_atomic(path: String, text: String) -> bool:
	var tmp := path + ".tmp"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return false
	var ok := file.store_string(text)
	file.flush()
	ok = ok and file.get_error() == OK
	file.close()
	var g_tmp := ProjectSettings.globalize_path(tmp)
	var g_dst := ProjectSettings.globalize_path(path)
	if ok and DirAccess.rename_absolute(g_tmp, g_dst) == OK:
		return true
	DirAccess.remove_absolute(g_tmp)
	return false

func _ensure_default_slot() -> void:
	for item in save_slots:
		if str(item.get("id", "")) == active_slot_id:
			return
	save_slots.append({
		"id": active_slot_id,
		"name": active_slot_name,
		"wave": current_wave,
		"gold": gold,
		"insane": is_insane_active() and current_wave > active_final_wave(),
		"updated_at": Time.get_unix_time_from_system(),
	})

func _update_active_slot_meta() -> void:
	_ensure_default_slot()
	for item in save_slots:
		if str(item.get("id", "")) == active_slot_id:
			item["name"] = active_slot_name
			item["wave"] = current_wave
			item["gold"] = gold
			item["insane"] = is_insane_active() and current_wave > active_final_wave()
			item["updated_at"] = Time.get_unix_time_from_system()
			return

func is_slot_insane(slot: Dictionary) -> bool:
	var sid := str(slot.get("id", ""))
	if sid == active_slot_id:
		return is_insane_active() and current_wave > active_final_wave()
	if slot.has("insane"):
		return bool(slot.get("insane", false))
	var swave := int(slot.get("wave", 1))
	if swave > DLC_FINAL_WAVE:
		# Older slot index entries before "insane" metadata was persisted: peek at saved file if present.
		var sp := _slot_path(sid)
		if FileAccess.file_exists(sp):
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(sp))
			if parsed is Dictionary:
				return bool(parsed.get("insane_mode_selected", false))
		return true
	return false

func list_save_slots() -> Array:
	_ensure_default_slot()
	_update_active_slot_meta()
	return save_slots.duplicate(true)

func _new_slot_id() -> String:
	while true:
		var sid := "slot_%d_%d" % [int(Time.get_unix_time_from_system()), randi()]
		if not FileAccess.file_exists(_slot_path(sid)) and not save_slots.any(func(item: Dictionary) -> bool: return item.get("id") == sid):
			return sid
	return ""

func create_save_slot(slot_name: String, copy_current := false) -> Dictionary:
	if not save():
		return {}
	var previous := _serialize_save()
	var prev_id := active_slot_id
	var prev_name := active_slot_name
	var clean_name := _sanitize_slot_name(slot_name)
	var new_id := _new_slot_id()
	if not copy_current:
		reset_run()
	active_slot_id = new_id
	active_slot_name = clean_name
	var meta := {
		"id": new_id,
		"name": clean_name,
		"wave": current_wave,
		"gold": gold,
		"insane": is_insane_active() and current_wave > active_final_wave(),
		"updated_at": Time.get_unix_time_from_system(),
	}
	save_slots.append(meta)
	if not save():
		save_slots.pop_back()
		active_slot_id = prev_id
		active_slot_name = prev_name
		_apply_parsed_save(JSON.parse_string(previous))
		return {}
	return meta

func load_save_slot(slot_id: String) -> bool:
	var target_name := ""
	for item in save_slots:
		if str(item.get("id", "")) == slot_id:
			target_name = str(item.get("name", "Default Save"))
			break
	if target_name == "":
		return false
	if slot_id == active_slot_id:
		return true
	var target := _read_slot(slot_id)
	if target.is_empty() or not save():
		return false
	var prev_state := _serialize_save()
	var prev_id := active_slot_id
	var prev_name := active_slot_name
	active_slot_id = slot_id
	active_slot_name = target_name
	_apply_parsed_save(target)
	filter_loadout()
	if not save():
		active_slot_id = prev_id
		active_slot_name = prev_name
		_apply_parsed_save(JSON.parse_string(prev_state))
		return false
	return true

func rename_save_slot(slot_id: String, new_name: String) -> bool:
	var clean := _sanitize_slot_name(new_name)
	for item in save_slots:
		if str(item.get("id", "")) == slot_id:
			var old_name := str(item.get("name", "Default Save"))
			item["name"] = clean
			if slot_id == active_slot_id:
				active_slot_name = clean
			if not _save_slots_index():
				item["name"] = old_name
				if slot_id == active_slot_id:
					active_slot_name = old_name
				return false
			return true
	return false

func delete_save_slot(slot_id: String) -> bool:
	var idx := -1
	for i in save_slots.size():
		if str(save_slots[i].get("id", "")) == slot_id:
			idx = i
			break
	if idx < 0:
		return false
	var next_slot: Dictionary = {}
	var next_data: Dictionary = {}
	if slot_id == active_slot_id and save_slots.size() > 1:
		for item: Dictionary in save_slots:
			var cand_id := str(item.get("id", ""))
			if cand_id == slot_id:
				continue
			next_data = _read_slot(cand_id)
			if not next_data.is_empty():
				next_slot = item
				break
		if next_slot.is_empty():
			return false
	var p := _slot_path(slot_id)
	if OS.get_cmdline_user_args().is_empty() and FileAccess.file_exists(p):
		if DirAccess.remove_absolute(ProjectSettings.globalize_path(p)) != OK:
			return false
	save_slots.remove_at(idx)
	if slot_id == active_slot_id:
		if save_slots.is_empty():
			active_slot_id = "default"
			active_slot_name = "Default Save"
			reset_run()
		else:
			active_slot_id = str(next_slot.get("id", "default"))
			active_slot_name = str(next_slot.get("name", "Default Save"))
			_apply_parsed_save(next_data)
			filter_loadout()
		_ensure_default_slot()
		save()
	else:
		_save_slots_index()
	return true

func _serialize_save() -> String:
	var data := {
		"version": 1,
		"slot_id": active_slot_id,
		"slot_name": active_slot_name,
		"front_history": front_history,
		"current_wave": current_wave,
		"gold": gold,
		"total_gold": total_gold,
		"type_levels": _type_levels,
		"selected_units": selected_units,
		"selected_spells": selected_spells,
		"endless_best": endless_best,
		"endless_unlocked": endless_unlocked,
		"insane_best": insane_best,
		"insane_unlocked": insane_unlocked,
		"insane_mode_selected": insane_mode_selected,
		"iron_cap_level": iron_cap_level,
		"weapon_locks": weapon_locks,
		"active_melee_weapon": active_melee_weapon,
		"seen_smithy_tutorial": seen_smithy_tutorial,
		# additive keys, no version bump — old saves load fine and default cleanly.
		"has_seen_intro": has_seen_intro,
		"trial_gold": trial_gold,
		"trial_levels": trial_levels,
		"trial_seeded": _trial_seeded,
		"dlc_content": dlc_content,
		"trial_amount": trial_amount,
		"trial_level": trial_level,
		"custom_backup": custom_backup,
		"dlc_saved_wave": dlc_saved_wave,
	}
	return JSON.stringify(data)

func save() -> bool:
	# harness runs (any cmdline user arg) must never touch the real save — a --fresh screenshot run once overwrote it via the window-close save; real saves come from arg-less play only.
	if not OS.get_cmdline_user_args().is_empty():
		return true
	var text := _serialize_save()
	_ensure_saves_dir()
	if not _write_atomic(_slot_path(active_slot_id), text):
		return false
	_write_atomic(SAVE_PATH, text)
	_update_active_slot_meta()
	if not _save_slots_index():
		return false
	# Web: user://'s IndexedDB flush is unreliable — localStorage is the durable mirror (see WebStore).
	WebStore.put("save", text)
	return true

func _valid_progress(data: Dictionary) -> bool:
	for key in ["current_wave", "gold", "total_gold", "endless_best", "insane_best", "iron_cap_level", "trial_amount", "trial_level", "dlc_saved_wave"]:
		if data.has(key) and typeof(data[key]) not in [TYPE_INT, TYPE_FLOAT]:
			return false
	if int(data.get("current_wave", 0)) not in range(1, DLC_FINAL_WAVE + 2) or not data.has("gold"):
		return false
	for key in ["front_history", "type_levels", "weapon_locks", "trial_seeded"]:
		if data.has(key) and not data[key] is Dictionary:
			return false
	for level in data.get("type_levels", {}).values():
		if typeof(level) not in [TYPE_INT, TYPE_FLOAT]:
			return false
	for entry in data.get("front_history", {}).values():
		if not entry is Array or entry.size() < 2 or typeof(entry[0]) not in [TYPE_INT, TYPE_FLOAT] or typeof(entry[1]) not in [TYPE_INT, TYPE_FLOAT]:
			return false
	for key in ["selected_units", "selected_spells"]:
		if data.has(key) and not data[key] is Array:
			return false
		for id in data.get(key, []):
			if not id is String:
				return false
	return true

func _parse_slot(text: String, sid: String) -> Dictionary:
	var parser := JSON.new()
	if text.is_empty() or parser.parse(text) != OK:
		return {}
	var data: Variant = parser.data
	if not data is Dictionary or typeof(data.get("version")) not in [TYPE_INT, TYPE_FLOAT]:
		return {}
	if int(data.version) != 1 or str(data.get("slot_id", "default")) != sid:
		return {}
	if not _valid_progress(data):
		return {}
	var backup: Variant = data.get("custom_backup", {})
	if not backup is Dictionary or (not backup.is_empty() and not _valid_progress(backup)):
		return {}
	return data

func _read_slot(sid: String) -> Dictionary:
	var path := _slot_path(sid)
	return _parse_slot(FileAccess.get_file_as_string(path), sid) if FileAccess.file_exists(path) else {}

func _apply_parsed_save(parsed: Dictionary) -> void:
	reset_run()
	current_wave = int(parsed.get("current_wave", 1))
	front_history = parsed.get("front_history", {}).duplicate(true)
	gold = int(parsed.get("gold", 0))
	total_gold = int(parsed.get("total_gold", 0))
	var tl: Variant = parsed.get("type_levels", {})
	if tl is Dictionary:
		_type_levels = tl.duplicate(true)
	# Keep earned levels in the save. Active levels are gated by the selected wave.
	var su: Variant = parsed.get("selected_units", [])
	if su is Array:
		selected_units = su.duplicate(true)
	var ss: Variant = parsed.get("selected_spells", [])
	if ss is Array:
		selected_spells = ss.duplicate(true)
	endless_best = int(parsed.get("endless_best", 0))
	endless_unlocked = bool(parsed.get("endless_unlocked", false))
	insane_best = int(parsed.get("insane_best", 0))
	insane_unlocked = bool(parsed.get("insane_unlocked", false))
	insane_mode_selected = bool(parsed.get("insane_mode_selected", false))
	iron_cap_level = clampi(int(parsed.get("iron_cap_level", 1)), 1, 6)
	var wl: Variant = parsed.get("weapon_locks", {})
	if wl is Dictionary:
		weapon_locks = wl.duplicate(true)
	active_melee_weapon = str(parsed.get("active_melee_weapon", ""))
	if active_melee_weapon != "" and weapon_locked(active_melee_weapon):
		active_melee_weapon = ""
	seen_smithy_tutorial = bool(parsed.get("seen_smithy_tutorial", false))
	has_seen_intro = bool(parsed.get("has_seen_intro", false))
	trial_gold = bool(parsed.get("trial_gold", false))
	trial_levels = bool(parsed.get("trial_levels", false))
	trial_amount = clampi(int(parsed.get("trial_amount", 10000)), 0, 99999999)
	var cb: Variant = parsed.get("custom_backup", {})
	custom_backup = cb.duplicate(true) if cb is Dictionary else {}
	dlc_saved_wave = int(parsed.get("dlc_saved_wave", 0))
	_align_saved_wave(parsed)
	trial_level = clampi(int(parsed.get("trial_level", 5)), 1, max_custom_level())
	if trial_levels:
		var ts: Variant = parsed.get("trial_seeded", {})
		_trial_seeded = ts.duplicate(true) if ts is Dictionary else {}
		if not parsed.has("trial_seeded"):
			# Older saves did not record which upgrades had been seeded.
			for key in _type_levels:
				_trial_seeded[key] = true

func load_save() -> bool:
	var data := _read_slot(active_slot_id)
	if data.is_empty():
		data = _parse_slot(WebStore.get_item("save"), active_slot_id)
	if data.is_empty() and FileAccess.file_exists(SAVE_PATH):
		data = _parse_slot(FileAccess.get_file_as_string(SAVE_PATH), active_slot_id)
	if data.is_empty():
		# Never let a later auto-save overwrite an unreadable slot or corrupt legacy save.
		if active_slot_id != _recovery_slot and (FileAccess.file_exists(_slot_path(active_slot_id)) or (save_slots.is_empty() and FileAccess.file_exists(SAVE_PATH))):
			if OS.get_cmdline_user_args().is_empty() and FileAccess.file_exists(SAVE_PATH):
				var recovery_path := SAVE_PATH + ".recovery"
				if not FileAccess.file_exists(recovery_path):
					DirAccess.copy_absolute(ProjectSettings.globalize_path(SAVE_PATH), ProjectSettings.globalize_path(recovery_path))
			_ensure_default_slot()
			active_slot_id = _new_slot_id()
			_recovery_slot = active_slot_id
			active_slot_name = L10n.t("New Save")
			_ensure_default_slot()
		return false
	_apply_parsed_save(data)
	_update_active_slot_meta()
	return true

func clear_save() -> void:
	## --fresh ignores the persisted save for this run only — it once deleted the file here and wiped a live save.
	reset_run()

func fresh_start() -> void:
	## NEW GAME: reset the active save cleanly (guarded like save() so harness runs never touch real saves).
	reset_run()
	if OS.get_cmdline_user_args().is_empty():
		save()
	else:
		WebStore.put("save", "")

func get_type_level(type_name: String) -> int:
	var raw := int(_type_levels.get(type_name, 1))
	var cap := DB.max_level_for_id(type_name)
	return mini(raw, cap) if cap > 0 else raw

func unlocked(category: String, key: String) -> bool:
	var row := DB.entry(category,key)
	return not row.is_empty() and current_wave >= int(row.get("unlock_wave",1))

func filter_loadout() -> void:
	var valid := {}
	for e: Dictionary in get_valid_units():
		if int(e.unlock_wave) <= current_wave:
			valid[e.name] = true
	var troops := []
	for id in selected_units:
		if valid.has(id) and id not in troops and troops.size() < int(DB.table("globals").get("max_selected_units",5)):
			troops.append(id)
	selected_units.assign(troops)
	var spells := []
	for id in selected_spells:
		if unlocked("spells",id) and DB.entry("spells",id).has("script") and id not in spells and spells.size() < getNumSpellSlotsUnlocked():
			spells.append(id)
	selected_spells.assign(spells)

func get_castle_level(type_name: String) -> int:
	if not unlocked("units",type_name):
		return 0 if type_name in CASTLE_DEFAULT_ZERO else 1
	var raw := int(_type_levels.get(type_name, 0 if type_name in CASTLE_DEFAULT_ZERO else 1))
	var cap := DB.get_level_count("units", type_name)
	return mini(raw, cap) if cap > 0 else raw

func set_type_level(type_name: String, level: int) -> void:
	_type_levels[type_name] = level

func add_gold(amount: int) -> void:
	gold += amount
	total_gold += amount

func weapon_locked(name: String) -> bool:
	return bool(weapon_locks.get(name, true))

func purchase_weapon(name: String) -> void:
	weapon_locks[name] = false
	if name == "chainsaw" or name == "iron_fist":
		active_melee_weapon = name

func get_active_melee_weapon() -> String:
	if active_melee_weapon != "" and not weapon_locked(active_melee_weapon):
		return active_melee_weapon
	if not weapon_locked("chainsaw"):
		return "chainsaw"
	if not weapon_locked("iron_fist"):
		return "iron_fist"
	return ""

func set_active_melee_weapon(wname: String) -> void:
	if wname == "iron_fist" and not weapon_locked("chainsaw"):
		weapon_locks["iron_fist"] = false
	if wname == "" or not weapon_locked(wname):
		active_melee_weapon = wname

func record_endless_score(score: int) -> void:
	if score > endless_best:
		endless_best = score

func wave_label() -> String:
	## the single wave-text source; past active_final_wave renders "Wave ∞" (or "Insane ∞" when Insane mode is active).
	if current_wave > active_final_wave():
		return L10n.t("Insane ∞" if is_insane_active() else "Wave ∞")
	return L10n.t("Wave %d") % maxi(current_wave, 1)

func is_endless_unlocked() -> bool:
	return endless_unlocked or current_wave > FINAL_WAVE

func unlock_endless() -> void:
	endless_unlocked = true

func hasAnyUnitsUnlocked() -> bool:
	## false at wave 1 (peasant unlocks at 2) — the upgrade menu's CONTINUE then skips straight into the wave.
	for ally: Dictionary in DB.table("globals").get("ally_units", []):
		var unlock_v: Variant = DB.entry("units", str(ally.get("name", ""))).get("unlock_wave", 1)
		if current_wave >= int(unlock_v):
			return true
	return false

func getNumSpellSlotsUnlocked() -> int:
	var wave := current_wave
	var levels: Array = DB.table("globals").get("spell_slot_unlock_levels", [1, 2])
	for i in levels.size():
		if wave < int(levels[i]):
			return i
	return levels.size()

func get_valid_units() -> Array:
	var out: Array = []
	for ally: Dictionary in DB.table("globals").get("ally_units", []):
		var name_: String = str(ally.get("name", ""))
		out.append({
			"name": name_,
			"unlock_wave": int(DB.entry("units", name_).get("unlock_wave", 1)),
		})
	out.sort_custom(func(a, b): return int(a["unlock_wave"]) < int(b["unlock_wave"]))
	return out

func get_valid_spells() -> Array:
	var out: Array = []
	for name_: String in DB.table("spells").keys():
		var e: Dictionary = DB.entry("spells", name_)
		if not e.has("script"):
			continue
		out.append({"name": name_, "unlock_wave": int(e.get("unlock_wave", 1))})
	out.sort_custom(func(a, b): return int(a["unlock_wave"]) < int(b["unlock_wave"]))
	return out

func try_auto_select_objects() -> void:
	filter_loadout()
	if current_wave > int(DB.table("globals").get("auto_select_max_wave", 9)):
		return
	var max_units: Variant = DB.table("globals").get("max_selected_units", 5)
	_auto_select_list(selected_units, get_valid_units(), int(max_units))
	_auto_select_list(selected_spells, get_valid_spells(), getNumSpellSlotsUnlocked())

func _auto_select_list(list: Array, possible: Array, num_slots: int) -> void:
	if list.size() >= num_slots:
		return
	for v: Dictionary in possible:
		if list.size() >= num_slots:
			break
		if current_wave < int(v.get("unlock_wave", 1)):
			continue
		var name_: String = str(v.get("name", ""))
		if name_ == "" or name_ in list:
			continue
		list.append(name_)

func reset_run() -> void:
	_trial_seeded.clear()
	custom_backup = {}
	trial_gold = false
	trial_levels = false
	front_history = {}
	## fresh-boot state; selected_units deliberately EMPTY — auto-select refills it once unlocked units exist.
	current_wave = 1
	gold = 0
	total_gold = 0
	_type_levels = {}
	selected_units = []
	selected_spells = []
	endless_best = 0
	endless_unlocked = false
	insane_best = 0
	insane_unlocked = false
	insane_mode_selected = false
	dlc_saved_wave = 0
	weapon_locks = {"iron_fist": true, "chainsaw": true}
	active_melee_weapon = ""
	seen_smithy_tutorial = false
	has_seen_intro = false
	iron_cap_level = 1
