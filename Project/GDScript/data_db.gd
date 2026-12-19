extends Node
## getStat semantics: level = force_level or the saved type level, clamped into level_stat; stat falls back to unit-level data.

const DATA := {
	"units": "res://data/units.json",
	"weapons": "res://data/weapons.json",
	"items": "res://data/items.json",
	"waves": "res://data/waves.json",
	"spells": "res://data/spells.json",
	"ammo": "res://data/ammo.json",
	"globals": "res://data/globals.json",
}

const DLC_PATH := "res://data/dlc_content.json"

var _tables := {}
var _json_cache := {}
var _dlc_root := {}
var _dlc_extra := {}
var _dlc_waves := {}
var _merged_levels_cache := {}  # "cat:type" -> Array (vanilla + DLC levels)

func _ready() -> void:
	for cat: String in DATA:
		var text := FileAccess.get_file_as_string(DATA[cat])
		_tables[cat] = JSON.parse_string(text)
		assert(_tables[cat] != null, "failed to parse %s" % DATA[cat])
		_json_cache[DATA[cat]] = _tables[cat]
	if FileAccess.file_exists(DLC_PATH):
		var dlc_text := FileAccess.get_file_as_string(DLC_PATH)
		var parsed: Variant = JSON.parse_string(dlc_text)
		if parsed is Dictionary:
			_dlc_root = parsed
			var ex: Variant = parsed.get("extra_levels", {})
			if ex is Dictionary:
				_dlc_extra = ex
			var wv: Variant = parsed.get("waves", {})
			if wv is Dictionary:
				_dlc_waves = wv

func table(cat: String) -> Dictionary:
	return _tables.get(cat, {})

func entry(cat: String, type_name: String) -> Dictionary:
	return _tables.get(cat, {}).get(type_name, {})

func _is_enemy_unit_or_weapon(cat: String, type_name: String) -> bool:
	if cat == "units":
		var e := entry("units", type_name)
		return not e.is_empty() and not bool(e.get("ally", false)) and type_name not in ["ash", "necronomicon", "smithy", "the_pit", "inner_wall_archer", "catapults"]
	if cat == "weapons":
		return type_name in ["evilash_sword", "sheila_spear"]
	return false

func get_levels(cat: String, type_name: String) -> Array:
	var base_v: Variant = entry(cat, type_name).get("level_stat", [])
	var base: Array = base_v if base_v is Array else []
	if GameState == null or not GameState.dlc_content:
		return base
	# Player upgrades above Lv 10 only open AFTER clearing Wave 50; enemy boss tables stay active in DLC/Insane.
	if not _is_enemy_unit_or_weapon(cat, type_name) and not GameState.dlc_upgrades_unlocked():
		return base
	var extra_v: Variant = _dlc_extra.get(cat, {}).get(type_name, null)
	if not (extra_v is Array) or (extra_v as Array).is_empty():
		return base
	var key := cat + ":" + type_name
	if not _merged_levels_cache.has(key):
		var merged := base.duplicate()
		merged.append_array(extra_v)
		_merged_levels_cache[key] = merged
	return _merged_levels_cache[key]

func get_vanilla_level_count(cat: String, type_name: String) -> int:
	var base_v: Variant = entry(cat, type_name).get("level_stat", [])
	return (base_v as Array).size() if base_v is Array else 0

func get_level_count(cat: String, type_name: String) -> int:
	return get_levels(cat, type_name).size()

func max_level_for_id(type_name: String) -> int:
	for cat in ["units", "spells", "weapons"]:
		if _tables.get(cat, {}).has(type_name):
			return get_level_count(cat, type_name)
	return 0

func get_stat(cat: String, type_name: String, stat: String, force_level: int = 0) -> Variant:
	var type_data: Dictionary = entry(cat, type_name)
	if type_data.is_empty():
		return null
	var level := force_level
	if level <= 0:
		level = GameState.get_type_level(type_name)
	var levels := get_levels(cat, type_name)
	if levels.is_empty():
		return type_data.get(stat)
	var clamped := clampi(level, 1, levels.size())
	var level_data: Dictionary = levels[clamped - 1]
	# DLC-only fix for original Payload Lv 8 range typo (120 -> 220) on arrow_volley & catapults_spell.
	if GameState != null and GameState.dlc_content and cat == "spells" and stat == "range" \
			and clamped == 8 and (type_name == "arrow_volley" or type_name == "catapults_spell"):
		return 220
	return level_data.get(stat, type_data.get(stat))

func get_level_data(type_data: Dictionary, level: int) -> Dictionary:
	var levels: Array = type_data.get("level_stat", [])
	if levels.is_empty():
		return {}
	level = clampi(level, 1, levels.size())
	return levels[level - 1]

func get_wave_data(wave_num: int) -> Dictionary:
	var final_w: int = GameState.active_final_wave() if GameState != null else 50
	if wave_num > final_w:
		return _tables.get("waves", {}).get("wave_51", {})
	if GameState != null and GameState.dlc_content and wave_num > 50:
		return _dlc_waves.get("wave_%02d" % wave_num, {})
	return _tables.get("waves", {}).get("wave_%02d" % wave_num, {})

func iron_level_caps() -> Array:
	if GameState != null and GameState.dlc_upgrades_unlocked():
		var dc: Variant = _dlc_root.get("iron_level_cap", null)
		if dc is Array and not (dc as Array).is_empty():
			return dc
	return _tables.get("globals", {}).get("iron_level_cap", [50, 75, 100, 125])

func iron_level_upgrade_prices() -> Array:
	if GameState != null and GameState.dlc_upgrades_unlocked():
		var dp: Variant = _dlc_root.get("iron_level_cap_upgrade_price", null)
		if dp is Array and not (dp as Array).is_empty():
			return dp
	return _tables.get("globals", {}).get("iron_level_cap_upgrade_price", [30, 50, 75, 100])

func insane_config() -> Dictionary:
	var cfg: Variant = _dlc_root.get("insane_mode", {})
	return cfg if cfg is Dictionary else {}

func load_json(path: String) -> Dictionary:
	if _json_cache.has(path):
		return _json_cache[path]
	var text := FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(text)
	var out: Dictionary = parsed if parsed is Dictionary else {}
	_json_cache[path] = out
	return out
