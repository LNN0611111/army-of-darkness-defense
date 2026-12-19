class_name EndlessDirector
extends Node
## Endless mode (the original's wave 51): challenge grows with the XP of everything that spawns, four group patterns stream forever; deliberate deviations: live-unit counts, FIFO spawn queue, float score, and death freezes the spawn queue too.

const SCORE_TIME_BASE := 10.0    # score per second per challenge level
const FILLER_GAP := 4.0          # lua: spawn_timer - total_spawn_time > 4
const BOSS_COOLDOWN := 5.0       # lua: LuaAction(5) clears m_boss

var main: Node2D
var data: Dictionary = {}
var insane_mode := false
var _insane_cfg: Dictionary = {}
var xp := 0.0
var challenge := 1
var score := 0.0
var dead := false
var spawned_count := 0

var _t := 0.0
var _score_acc := 0.0
var _last_spawn_at := 0.0
var _queue: Array = []           # [{delay, unit, level, tag?, check_pushback?}]
var _queue_wait := 0.0
var _last_group := ""
var _tagged: Unit = null
var _boss: Unit = null
var _boss_cd := 0.0
var _should_spawn_boss := false
var _pushing_back := false
var _anti_camp_cd := 0.0
var _evaluate := false
var _log_at := 0.0
var _insane_boss_waves_10plus := 0

func _max_challenge() -> int:
	return maxi(int(_insane_cfg.get("max_challenge", 20)), 10) if insane_mode else 10

func _challenge_thresholds() -> Array:
	if insane_mode:
		var custom: Variant = _insane_cfg.get("challenge_xp", null)
		if custom is Array and not (custom as Array).is_empty():
			return custom as Array
	return data.get("challenge_xp", [])

func insane_max_crossbows(ch := -1) -> int:
	## Insane enemy crossbow archer live cap scales smoothly from 10 to 15 with hidden challenge level (8..20).
	var c := challenge if ch <= 0 else ch
	var max_ch := _max_challenge()
	var start_ch := clampi(int(_insane_cfg.get("start_challenge", 8)), 1, max_ch)
	var t := clampf(float(c - start_ch) / maxf(float(max_ch - start_ch), 1.0), 0.0, 1.0)
	var lo := float(_insane_cfg.get("max_live_crossbow_start", 10))
	var hi := float(_insane_cfg.get("max_live_crossbow_max", 15))
	return clampi(int(round(lerpf(lo, hi, t))), int(lo), int(hi))

func insane_boss_limits(ch := -1) -> Dictionary:
	var c := challenge if ch <= 0 else ch
	var max_ch := _max_challenge()
	var start_ch := clampi(int(_insane_cfg.get("start_challenge", 8)), 1, max_ch)
	var t := clampf(float(c - start_ch) / maxf(float(max_ch - start_ch), 1.0), 0.0, 1.0)
	var chance_start := float(_insane_cfg.get("multi_boss_chance_start", 0.30))
	var chance_max := float(_insane_cfg.get("multi_boss_chance_max", 1.00))
	var full_cap_start := float(_insane_cfg.get("full_boss_cap_chance_start", 0.05))
	var full_cap_max := float(_insane_cfg.get("full_boss_cap_chance_max", 0.15))
	var ash_start := float(_insane_cfg.get("max_evil_ash_start", 1))
	var ash_max := float(_insane_cfg.get("max_evil_ash_max", 5))
	var sheila_start := float(_insane_cfg.get("max_evil_sheila_start", 1))
	var sheila_max := float(_insane_cfg.get("max_evil_sheila_max", 5))
	return {
		"t": t,
		"multi_chance": clampf(lerpf(chance_start, chance_max, t), 0.0, 1.0),
		"full_cap_chance": clampf(lerpf(full_cap_start, full_cap_max, t), 0.0, 1.0),
		"max_ash": clampi(int(round(lerpf(ash_start, ash_max, t))), 1, int(ash_max)),
		"max_sheila": clampi(int(round(lerpf(sheila_start, sheila_max, t))), 1, int(sheila_max)),
	}

func start() -> void:
	data = DB.load_json("res://data/endless.json")
	if insane_mode:
		_insane_cfg = DB.insane_config()
		var max_ch := _max_challenge()
		challenge = clampi(int(_insane_cfg.get("start_challenge", 8)), 1, max_ch)
		var thresholds := _challenge_thresholds()
		if challenge > 1 and challenge - 2 < thresholds.size():
			xp = float(thresholds[challenge - 2])
	_evaluate = true  # spawnWave -> evaluate -> smattering, 5s, tank-n-spank

func _delay(base_d: float) -> float:
	if insane_mode:
		return maxf(base_d * float(_insane_cfg.get("spawn_delay_mult", 0.68)), 0.12)
	return maxf(base_d, 0.0)

func _filler_gap() -> float:
	return float(_insane_cfg.get("filler_gap", 2.6)) if insane_mode else FILLER_GAP

func _anti_camp_cooldown() -> float:
	return float(_insane_cfg.get("anti_camp_cd", 4.2)) if insane_mode else 6.0

func _extra_units() -> int:
	return int(_insane_cfg.get("extra_group_units", 2)) if insane_mode else 0

func _process(dt: float) -> void:
	if dead or main == null:
		return
	_t += dt
	_score_acc += dt * SCORE_TIME_BASE * float(challenge)
	if _score_acc >= 1.0:
		var whole := floorf(_score_acc)
		score += whole
		_score_acc -= whole
	if _boss_cd > 0.0:
		_boss_cd -= dt
		if _boss_cd <= 0.0:
			_boss = null
	elif not insane_mode and _boss != null and (not is_instance_valid(_boss) or _boss.state == Unit.State.DEAD):
		_boss_cd = BOSS_COOLDOWN
	_process_queue(dt)
	if _evaluate:
		_evaluate = false
		if _last_group == "":
			_spawn_base_smattering()
			_queue.append({"delay": _delay(5.0), "unit": "", "level": 1})  # SleepAction(5)
			_spawn_tank_and_spank(challenge)
		else:
			_spawn_base_smattering()
	var allies := _live_count(Unit.Team.ALLY)
	var enemies := _live_count(Unit.Team.ENEMY)
	if _anti_camp_cd > 0.0:
		_anti_camp_cd -= dt
	var max_ch_f := float(_max_challenge())
	if allies > enemies:
		var ratio := gate_camp_ratio()
		if _anti_camp_cd <= 0.0 and _queue.size() < 24:
			if ratio > 0.8:
				_spawn_tank_and_spank(challenge + 2)
				_anti_camp_cd = _anti_camp_cooldown()
			elif ratio > 0.4:
				_spawn_tank_and_spank(challenge)
				_anti_camp_cd = _anti_camp_cooldown()
		var start_push := 0.6 + 0.4 * (1.0 - float(challenge) / max_ch_f)
		if ratio > start_push and not _pushing_back:
			_pushing_back = true
			_spawn_push_back()
	if _should_spawn_boss:
		_should_spawn_boss = false
		if insane_mode:
			_spawn_insane_boss_wave()
		elif _boss == null and _boss_cd <= 0.0 and not _has_live_enemy("evil_ash") and not _has_live_enemy("evil_sheila"):
			var r := randi_range(1, 15)
			var boss_type := "evil_sheila" if (10 - r) > challenge else "evil_ash"
			_boss = _spawn(boss_type, 1)
			# Always send 2 crossbow_skeleton escorts right behind an Endless boss so archers can group behind the tank.
			var cb_lvl := _generate_level("crossbow_skeleton", challenge)
			_queue.insert(0, {"delay": _delay(0.55), "unit": "crossbow_skeleton", "level": cb_lvl})
			_queue.insert(0, {"delay": _delay(0.75), "unit": "crossbow_skeleton", "level": cb_lvl})
			_queue_wait = minf(_queue_wait, float(_queue[0]["delay"]))
	if _t - _last_spawn_at > _filler_gap():
		_spawn_filler_wave()
	if _t - _log_at >= 10.0:
		_log_at = _t
		print("[%s] t=%.0fs score=%d challenge=%d spawned=%d allies=%d enemies=%d" % [
			"insane" if insane_mode else "endless", _t, int(score), challenge, spawned_count, allies, enemies])

func _process_queue(dt: float) -> void:
	if _queue.is_empty():
		return
	_queue_wait -= dt
	while _queue_wait <= 0.0 and not _queue.is_empty():
		var e: Dictionary = _queue.pop_front()
		if e.has("check_pushback"):
			var ratio := gate_camp_ratio()
			var let_off := 0.5 - 0.3 * (1.0 - float(challenge) / float(_max_challenge()))
			if ratio < let_off:
				_pushing_back = false
			else:
				_spawn_push_back()
		elif str(e["unit"]) != "":
			var utype := str(e["unit"])
			var ulvl := int(e["level"])
			# Insane mode cap: scales from 10..15 live enemy crossbow archers by hidden challenge level; convert excess to max melee skeleton.
			if insane_mode and utype == "crossbow_skeleton":
				var max_archers := insane_max_crossbows()
				if _count_live_enemy("crossbow_skeleton") >= max_archers:
					utype = "sword_skeleton"
					ulvl = _generate_level(utype, challenge)
			var blocked_boss := false
			if utype == "evil_ash" or utype == "evil_sheila":
				if insane_mode:
					var lim := insane_boss_limits()
					var cap := int(lim["max_ash"]) if utype == "evil_ash" else int(lim["max_sheila"])
					blocked_boss = _count_live_enemy(utype) >= cap
				else:
					# Original tutorials/endless.luc: only m_boss (evil_ash / evil_sheila) is capped to 1 alive; witch has NO cap.
					blocked_boss = _has_live_enemy("evil_ash") or _has_live_enemy("evil_sheila")
			if not blocked_boss:
				var u := _spawn(utype, ulvl, bool(e.get("silent_spawn_voice", false)))
				if e.get("tag", false):
					_tagged = u
			_last_spawn_at = _t
		if _queue.is_empty():
			break
		_queue_wait += maxf(float(_queue[0].get("delay", 0.0)), 0.0)

func _spawn(type_name: String, lvl: int, silent_spawn_voice := false) -> Unit:
	spawned_count += 1
	return main.spawn_enemy(type_name, lvl, silent_spawn_voice)

func _spawn_base_smattering() -> void:
	_last_group = "smattering"
	var unit_count := randi_range(2, 5) + challenge + _extra_units()
	var tag_number := int(floor(float(unit_count) / 2.0)) - 1
	var avg_unit_time := maxf(2.0 - (float(challenge) / float(_max_challenge())) * 1.5, 0.35)
	var unit := "sword_skeleton"
	var is_melee := true
	var spawned := 0
	var i := 0
	while i < unit_count:
		var switch_rand := randi_range(1, unit_count)
		if switch_rand < spawned:
			if is_melee:
				is_melee = false
				unit = "spear_skeleton" if randi_range(1, 10) < 6 else "crossbow_skeleton"
			else:
				is_melee = true
				unit = "horseback_skeleton" if (insane_mode and randi_range(1, 10) > 8) else "sword_skeleton"
		_queue.append({
			"delay": _delay(avg_unit_time + randf() - 0.5),
			"unit": unit,
			"level": _generate_level(unit, challenge),
			"tag": i == tag_number,
		})
		spawned += 1
		i += 1

func _find_tank(challenge_arg: int) -> String:
	var ch := clampi(challenge_arg, 1, _max_challenge())
	var r := randi_range(1, 10)
	if ch < 8:
		return "shield_skeleton" if r > 5 else "pit_monster"
	elif ch < 10:
		return "shield_skeleton" if r > 8 else "pit_monster"
	return "shield_skeleton"  # challenge 10+: only shield skeletons

func _spawn_tank_and_spank(challenge_arg: int) -> void:
	_last_group = "tank-n-spank"
	var ch := clampi(challenge_arg, 1, _max_challenge())
	var unit_count := 1 + int(ceil(float(ch) / 2.0)) + _extra_units()
	var tank := _find_tank(ch)
	_queue.append({"delay": 0.0, "unit": tank, "level": _generate_level(tank, ch)})
	var unit := "spear_skeleton"
	var avg_time := maxf(1.5 - float(ch) / float(_max_challenge()), 0.35)
	var has_changed := false
	var half := int(floor(float(unit_count) / 2.0))
	var i := 0
	while i < unit_count:
		if i > half and not has_changed:
			var r := randi_range(1, 10)
			if r > 4:
				unit = "sword_skeleton" if r > 7 else "crossbow_skeleton"
				has_changed = true
		_queue.append({
			"delay": _delay(avg_time + randf() - 0.5),
			"unit": unit,
			"level": _generate_level(unit, ch),
		})
		i += 1

func _spawn_filler_wave() -> void:
	_last_group = "filler"
	var unit_count := randi_range(3, 5) + _extra_units()
	var avg_unit_time := maxf(2.2 - (float(challenge) / float(_max_challenge())) * 1.5, 0.45)
	var ch := maxi(challenge - 3, 1)
	var unit := "sword_skeleton"
	var is_melee := true
	var spawned := 0
	var i := 0
	while i < unit_count:
		var switch_rand := randi_range(1, unit_count)
		if switch_rand < spawned:
			if is_melee:
				is_melee = false
				unit = "spear_skeleton" if randi_range(1, 10) < 6 else "crossbow_skeleton"
			else:
				is_melee = true
				unit = "sword_skeleton"
		_queue.append({
			"delay": _delay(avg_unit_time + randf() - 0.5),
			"unit": unit,
			"level": _generate_level(unit, ch),
		})
		spawned += 1
		i += 1
	_last_spawn_at = _t
	# Original tutorials/endless.luc:796-812: if r > 4 -> (r > 7: witch, elif r > 8: flute, else: drummer_skeleton).
	# In DLC / Insane mode, fix the unreachable r > 8 branch so flute_skeleton spawns properly.
	var r := randi_range(1, 10)
	if r > 4:
		if (insane_mode or GameState.dlc_content) and r > 8:
			_queue.append({"delay": _delay(1.0), "unit": "flute_skeleton", "level": 1})
		elif r > 7:
			_queue.append({"delay": _delay(1.0), "unit": "witch", "level": 1})
		elif r > 8:
			_queue.append({"delay": _delay(1.0), "unit": "flute_skeleton", "level": 1})
		else:
			_queue.append({"delay": _delay(1.0), "unit": "drummer_skeleton", "level": 1})

func _spawn_push_back() -> void:
	_last_group = "pushback"
	var unit_count := randi_range(2, 5) + _extra_units()
	var avg_unit_time := maxf(1.5 - float(challenge) / float(_max_challenge()), 0.35)
	var unit := "sword_skeleton"
	var is_melee := true
	var spawned := 0
	var i := 0
	while i < unit_count:
		var switch_rand := randi_range(1, unit_count)
		if switch_rand < spawned:
			if is_melee:
				is_melee = false
				unit = "spear_skeleton" if randi_range(1, 10) < 6 else "crossbow_skeleton"
			else:
				is_melee = true
				unit = "sword_skeleton"
		_queue.append({
			"delay": _delay(avg_unit_time + randf() - 0.5),
			"unit": unit,
			"level": _generate_level(unit, challenge),
		})
		spawned += 1
		i += 1
	_last_spawn_at = _t
	var r := randi_range(1, 5)
	if r > 4:
		_queue.append({"delay": _delay(1.0), "unit": "witch", "level": 1})
	elif r > 3:
		_queue.append({"delay": _delay(1.0), "unit": "drummer_skeleton", "level": 1})
	elif r > 2:
		_queue.append({"delay": _delay(1.0), "unit": "dryad", "level": 1})
	_queue.append({"delay": _delay(1.0), "unit": "", "level": 1, "check_pushback": true})

func _insane_true_max_level(unit: String) -> int:
	## Pick the true combat maximum level (highest HP entry in level_stat) so tutorial/weak trailing rows
	## like sword_skeleton Lv 7 (30 HP wooden-club tutorial skeleton) are NEVER chosen in Insane mode.
	var lvls: Array = DB.get_levels("units", unit)
	if lvls.is_empty():
		return 1
	var best_lvl := 1
	var best_hp := -1.0
	for i in lvls.size():
		var row: Variant = lvls[i]
		if row is Dictionary:
			var hp := float((row as Dictionary).get("health", 0.0))
			if hp >= best_hp:
				best_hp = hp
				best_lvl = i + 1
	return best_lvl

func _generate_level(unit: String, challenge_arg: int) -> int:
	if insane_mode:
		# Insane mode uses the true combat maximum level for every enemy type (never tutorial weak rows).
		return _insane_true_max_level(unit)
	var ch := clampi(challenge_arg, 1, 10)
	var sets: Array = data.get("units", {}).get(unit, {}).get("levels", [[1]])
	var set: Array = sets[ch - 1] if ch - 1 < sets.size() else [1]
	return int(set[randi_range(0, set.size() - 1)]) if not set.is_empty() else 1

func gate_camp_ratio() -> float:
	## midpoint(leftmost enemy, front-most ally) / ally-path end.
	var leftmost_enemy := INF
	var foremost_ally := -INF
	for u: Unit in main._team_objects(Unit.Team.ENEMY):
		if u.state != Unit.State.DEAD:
			leftmost_enemy = minf(leftmost_enemy, u.position.x)
	for u: Unit in main._team_objects(Unit.Team.ALLY):
		if u.state != Unit.State.DEAD and not u.is_gate and not u.is_prop \
				and not u.is_wall_archer and not u.is_catapult:
			foremost_ally = maxf(foremost_ally, u.position.x)
	if leftmost_enemy == INF or foremost_ally == -INF:
		return 0.0
	var far_right: float = float(main.human_path[-1].x) if not main.human_path.is_empty() else float(main.enemy_spawn_x)
	var ratio: float = ((leftmost_enemy + foremost_ally) * 0.5) / maxf(far_right, 1.0)
	if ratio > 0.95:
		_should_spawn_boss = true
	return clampf(ratio, 0.0, 1.0)

func _live_count(team: Unit.Team) -> int:
	var n := 0
	for u: Unit in main._team_objects(team):
		if u.state != Unit.State.DEAD and not u.is_gate \
				and not u.is_prop and not u.is_wall_archer and not u.is_catapult:
			n += 1
	return n

func _count_live_enemy(type_name: String) -> int:
	if main == null or main.units_layer == null:
		return 0
	var n := 0
	for u: Unit in main._team_objects(Unit.Team.ENEMY):
		if u.state != Unit.State.DEAD and u.unit_type == type_name:
			n += 1
	return n

func _count_queued_enemy(type_name: String) -> int:
	var n := 0
	for e: Dictionary in _queue:
		if str(e.get("unit", "")) == type_name:
			n += 1
	return n

func _has_live_enemy(type_name: String) -> bool:
	return _count_live_enemy(type_name) > 0

func insane_boss_level() -> int:
	## In Insane mode at challenge >= 10, scale Evil Ash & Evil Sheila level by boss wave / challenge up to max Lv 5.
	if not insane_mode:
		return 1
	var min_ch := int(_insane_cfg.get("boss_scale_min_challenge", 10))
	var max_blvl := int(_insane_cfg.get("boss_max_level", 5))
	if challenge < min_ch:
		return 1
	var by_wave := maxi(_insane_boss_waves_10plus, 1)
	var by_ch := 1 + int(floor(float(challenge - min_ch) / 2.0))
	return clampi(maxi(by_wave, by_ch), 1, max_blvl)

func _pick_insane_multi_boss_count(total_avail: int, lim: Dictionary) -> int:
	## Weighted multi-boss batch size curve:
	## - Small explicit probability (5% at Ch 8 -> 15% at Ch 20) to trigger a full-cap swarm (up to 5 Ash + 5 Sheila = 10).
	## - Otherwise, sample from a bell-shaped weight curve across [2 .. total_avail - 1] peaking around ~60% of capacity,
	##   so Ch 20 averages ~6 bosses per wave with a dramatic 15% chance for the full 10-boss mega-wave.
	if total_avail <= 2:
		return total_avail
	if randf() < float(lim.get("full_cap_chance", 0.15)):
		return total_avail
	var upper := total_avail - 1
	if upper <= 2:
		return 2
	var t := clampf(float(lim.get("t", 1.0)), 0.0, 1.0)
	var peak := lerpf(2.0, float(total_avail) * 0.60, t)
	var sigma := maxf(float(upper - 2) * 0.28, 0.85)
	var weights: Array[float] = []
	var total_w := 0.0
	for k in range(2, upper + 1):
		var d := (float(k) - peak) / sigma
		var w := exp(-0.5 * d * d) + 0.08
		weights.append(w)
		total_w += w
	var roll := randf() * total_w
	var acc := 0.0
	for i in weights.size():
		acc += weights[i]
		if roll <= acc:
			return 2 + i
	return upper

func _spawn_insane_boss_wave() -> Array:
	## Insane multi-boss spawner: scales multi-boss probability 30% (ch 8) -> 100% (ch 20)
	## and field caps from (1 Evil Ash, 1 Evil Sheila) up to (5 Evil Ash, 5 Evil Sheila = 10 total),
	## using a weighted count distribution (15% full-cap 5+5 at Ch 20; average ~6 bosses) instead of spamming 10 every wave.
	if _boss_cd > 0.0:
		return []
	var lim := insane_boss_limits()
	var avail_ash := maxi(0, int(lim["max_ash"]) - _count_live_enemy("evil_ash") - _count_queued_enemy("evil_ash"))
	var avail_sheila := maxi(0, int(lim["max_sheila"]) - _count_live_enemy("evil_sheila") - _count_queued_enemy("evil_sheila"))
	var total_avail := avail_ash + avail_sheila
	if total_avail <= 0:
		return []
	var min_ch := int(_insane_cfg.get("boss_scale_min_challenge", 10))
	var is_multi := (total_avail >= 2) and (randf() < float(lim["multi_chance"]))
	var batch: Array = []
	if not is_multi:
		if challenge >= min_ch:
			# At Insane Challenge 10+, Evil Sheila NEVER spawns alone — she always accompanies Evil Ash.
			if avail_ash > 0 and avail_sheila > 0:
				if randf() < float(avail_sheila) / float(total_avail):
					batch.append("evil_ash")
					batch.append("evil_sheila")
				else:
					batch.append("evil_ash")
			elif avail_ash > 0:
				batch.append("evil_ash")
			elif _count_live_enemy("evil_ash") + _count_queued_enemy("evil_ash") > 0:
				batch.append("evil_sheila")
			else:
				return []
		elif avail_ash > 0 and avail_sheila > 0:
			batch.append("evil_sheila" if randf() < float(avail_sheila) / float(total_avail) else "evil_ash")
		elif avail_ash > 0:
			batch.append("evil_ash")
		else:
			batch.append("evil_sheila")
	else:
		var target_total := _pick_insane_multi_boss_count(total_avail, lim)
		var rem_ash := avail_ash
		var rem_sheila := avail_sheila
		# Favor mixed King + Red Witch pairing whenever both types have remaining room.
		if rem_ash > 0 and rem_sheila > 0:
			batch.append("evil_ash")
			batch.append("evil_sheila")
			rem_ash -= 1
			rem_sheila -= 1
		while batch.size() < target_total and (rem_ash + rem_sheila) > 0:
			if rem_ash > 0 and rem_sheila > 0:
				if randf() < float(rem_sheila) / float(rem_ash + rem_sheila):
					batch.append("evil_sheila")
					rem_sheila -= 1
				else:
					batch.append("evil_ash")
					rem_ash -= 1
			elif rem_ash > 0:
				batch.append("evil_ash")
				rem_ash -= 1
			else:
				batch.append("evil_sheila")
				rem_sheila -= 1
		# At Insane Challenge 10+, Evil Sheila never appears without Evil Ash on the field or in the same wave.
		if challenge >= min_ch and batch.has("evil_sheila") and not batch.has("evil_ash"):
			if _count_live_enemy("evil_ash") + _count_queued_enemy("evil_ash") <= 0:
				if avail_ash > 0:
					batch.insert(0, "evil_ash")
				else:
					return []
		batch.shuffle()
		# Ensure Evil Ash leads when paired with Evil Sheila at Challenge 10+.
		if challenge >= min_ch and batch.has("evil_ash") and batch.has("evil_sheila"):
			var ai := batch.find("evil_ash")
			if ai > 0:
				batch.remove_at(ai)
				batch.insert(0, "evil_ash")
	if batch.is_empty():
		return []
	if challenge >= min_ch:
		_insane_boss_waves_10plus += 1
	var blvl := insane_boss_level()
	_boss = _spawn(str(batch[0]), blvl, false)
	_boss_cd = BOSS_COOLDOWN
	# Enqueue trailing bosses AND 2..4 crossbow_skeleton escorts at the FRONT of _queue so archers march out
	# directly behind the boss tanks (keeping normal archer wave spawns intact as well).
	var front_pack: Array = []
	for i in range(1, batch.size()):
		front_pack.append({"delay": _delay(0.65), "unit": str(batch[i]), "level": blvl, "silent_spawn_voice": true})
	var escort_n := clampi(batch.size() + 1, 2, 4)
	var cb_lvl := _generate_level("crossbow_skeleton", challenge)
	for e_i in escort_n:
		front_pack.append({"delay": _delay(0.60 if e_i == 0 else 0.45), "unit": "crossbow_skeleton", "level": cb_lvl})
	if not front_pack.is_empty():
		for fi in range(front_pack.size() - 1, -1, -1):
			_queue.insert(0, front_pack[fi])
		_queue_wait = minf(_queue_wait, float(_queue[0]["delay"]))
	return batch

func on_ally_spawned(type_name: String) -> void:
	var xp_val: Variant = data.get("allies", {}).get(type_name, {}).get("xp")
	if xp_val != null:
		xp += float(xp_val)
		_check_level_up()

func on_enemy_spawned(type_name: String) -> void:
	var xp_val: Variant = data.get("units", {}).get(type_name, {}).get("xp")
	if xp_val != null:
		xp += float(xp_val)
		_check_level_up()

func on_enemy_killed(u: Unit) -> void:
	# kills during the defeat banner must not score — the HUD repaints the live score every frame, so an unguarded hook pumps a visibly moving value.
	if dead:
		return
	var pts: Variant = data.get("units", {}).get(u.unit_type, {}).get("points")
	var base := float(pts) if pts != null else 200.0
	var mult := float(_insane_cfg.get("score_mult", 1.5)) if insane_mode else 1.0
	score += base * float(u.level) * float(challenge) * mult

func notify_died(u: Unit) -> void:
	if u == _tagged:
		_tagged = null
		_evaluate = true
	if not insane_mode and u == _boss:
		_boss_cd = BOSS_COOLDOWN

func _check_level_up() -> void:
	var max_ch := _max_challenge()
	var thresholds := _challenge_thresholds()
	while challenge < max_ch and challenge - 1 < thresholds.size() and xp > float(thresholds[challenge - 1]):
		challenge += 1
		print("[%s] challenge level -> %d" % ["insane" if insane_mode else "endless", challenge])
