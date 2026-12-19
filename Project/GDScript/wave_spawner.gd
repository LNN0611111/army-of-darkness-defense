class_name WaveSpawner
extends Node
## Sequential spawn timeline from the wave's unit_stat; the adaptive-difficulty factor speeds it up as the front line advances.

signal all_spawned
signal enemy_spawned(unit: Unit)

var main: Node2D
var _events: Array = []
var _planned := 0
var _fired := 0
var _wave_time := 0.0
var _factor_lo := 1.0
var _factor_hi := 5.0
var _dt_curve := 10.0
var factor := 1.0
var active := false
var _front_total := 0.0
var _samples := 0
var _wave_id := 0

func record_front() -> void:
	if _samples == 0 or _wave_id < 1 or _wave_id > GameState.active_final_wave():
		return
	var key := str(_wave_id)
	var prev: Array = GameState.front_history.get(key, [0.0, 0])
	GameState.front_history[key] = [float(prev[0]) + _front_total / float(_samples), int(prev[1]) + 1]
	_samples = 0


func total_planned() -> int:
	## enemy spawns planned for the current wave (wave-progress denominator)
	return _planned

func start(wave_data: Dictionary) -> void:
	_events = []
	_planned = 0
	_fired = 0
	_wave_time = 0.0
	_front_total = 0.0
	_samples = 0
	_wave_id = GameState.current_wave
	var sum := 0.0
	for wave in range(1, _wave_id + 1):
		var item: Array = GameState.front_history.get(str(wave), [0.0, 1])
		sum += float(item[0]) / maxf(1.0, float(item[1]))
	var avg := sum / maxf(1.0, float(_wave_id))
	_factor_lo = 1.0 + 4.0 * pow(clampf((avg - 0.5) * 2.0, 0.0, 1.0), 3.0)
	factor = _factor_lo
	active = false

	var cumulative := 0.0
	for v: Dictionary in wave_data.get("unit_stat", []):
		cumulative += float(v.get("delay", 0.0))
		# Preserve timing and tags on tally rows, but only count real enemies.
		var id := str(v.get("unit", ""))
		var spawnable := not DB.entry("units", id).is_empty()
		if spawnable:
			_planned += 1
		_events.append({"t": cumulative, "spawnable": spawnable, "unit": id, "level": int(v.get("level", 1)), "tag": v.get("tag", "")})
	# Ensure every boss appearance (W45+ campaign / DLC waves) has crossbow_skeleton escorts right behind the boss
	# so enemy archers can advance behind the boss tank instead of spawning unprotected, while keeping all normal spawns intact.
	if _wave_id >= 45 and not _events.is_empty():
		var cb_lvl := 3 if _wave_id >= 50 else 2
		for ev: Dictionary in _events:
			if str(ev["unit"]) == "crossbow_skeleton":
				cb_lvl = maxi(cb_lvl, int(ev["level"]))
		var extras: Array = []
		for i in _events.size():
			var ev: Dictionary = _events[i]
			var uid := str(ev["unit"])
			if uid != "evil_ash" and uid != "evil_sheila":
				continue
			# If another boss spawns immediately behind this one (e.g. Evil Ash -> Evil Sheila pair), attach escorts behind the pair's tail.
			var has_trailing_boss := false
			for j in range(i + 1, mini(i + 3, _events.size())):
				if bool(_events[j]["spawnable"]) and str(_events[j]["unit"]) in ["evil_ash", "evil_sheila"] and float(_events[j]["t"]) - float(ev["t"]) <= 2.5:
					has_trailing_boss = true
					break
			if has_trailing_boss:
				continue
			var following_cb := 0
			var checked := 0
			for j in range(i + 1, _events.size()):
				if not bool(_events[j]["spawnable"]):
					continue
				if float(_events[j]["t"]) - float(ev["t"]) > 4.5 or checked >= 4:
					break
				checked += 1
				if str(_events[j]["unit"]) == "crossbow_skeleton":
					following_cb += 1
			var need := maxi(0, 2 - following_cb)
			for k in need:
				extras.append({
					"t": float(ev["t"]) + 0.85 + float(k) * 0.60,
					"spawnable": true,
					"unit": "crossbow_skeleton",
					"level": cb_lvl,
					"tag": "",
				})
				_planned += 1
		if not extras.is_empty():
			_events.append_array(extras)
			_events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["t"]) < float(b["t"]))
	if _events.is_empty():
		all_spawned.emit.call_deferred()
		return
	active = true

func stop() -> void:
	## empties _events so main's win check (_events.size() > 0) goes inert; idempotent.
	_events = []
	_planned = 0
	_fired = 0
	_wave_time = 0.0
	active = false

func _process(dt: float) -> void:
	if not active:
		return
	_wave_time += dt * factor
	while _fired < _events.size() and _events[_fired]["t"] <= _wave_time:
		var e: Dictionary = _events[_fired]
		_fired += 1
		var tag := str(e["tag"])
		if tag == "push":
			main.on_wave_push()
		if not e["spawnable"]:
			continue  # "tally" and other pseudo-entries are pure timeline delays
		var u: Unit = main.spawn_enemy(e["unit"], e["level"])
		if tag.begins_with("spawn_"):
			main.on_wave_hero_spawn(tag.trim_prefix("spawn_"))
		enemy_spawned.emit(u)
		_adjust_difficulty()
	if _fired >= _events.size():
		active = false
		all_spawned.emit.call_deferred()

func _adjust_difficulty() -> void:
	var ratio: float = main.get_front_line_ratio()
	_samples += 1
	_front_total += ratio
	var difficulty := pow(ratio, _dt_curve)
	factor = _factor_lo + (_factor_hi - _factor_lo) * difficulty
