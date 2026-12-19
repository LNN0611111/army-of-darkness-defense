class_name Unit
extends Node2D

signal died(unit: Unit)
signal damaged(unit: Unit, amount: int)
signal corpse_destroyed(unit: Unit)

enum Team { ALLY, ENEMY }

enum State { WALK_IN, COMBAT, DEAD }

const MELEE := "melee"

const CORPSE_HOLD := 0.7
const CORPSE_FADE := 0.5

# Rollback-safe retail parity feature flags (pre-change backup at scratch/rollback_pre_ash3/)
const FEATURE_ASH_DAMAGE_TEXTURE_FLASH := true  # Retail ash.luc 4-step ash_damage texture swap (0/0.1/0.2/0.3s)
const FEATURE_ASH_RETAIL_INTRO_WALK := true     # Retail util.luc createUnitOnPath (-100px -> ally_spawn_x at full speed)

# "strike" text-track timestamps per [glb_stem][clip_name]; missing entries keep the instant hit (delay 0)
const STRIKE_TIMES := {
	"ash": {"attack_a": 0.333, "attack_b": 0.300, "attack_c": 0.333, "cast": 0.433},
	"smithy": {"attack_a": 0.600, "hammertime": 0.333},
	"catapults": {"attack_a": 0.133},
	"arthur": {"attack_a": 0.467, "attack_b": 0.433},
	"henry": {"attack_a": 0.467, "attack_b": 0.533},
	"evil_ash": {"attack_a": 0.700, "attack_b": 0.433},
	"evil_sheila": {"attack_a": 0.467, "attack_b": 0.733},
	"flying_book": {"attack_a": 0.333, "attack_b": 0.067},
	"armored_guard": {"attack_a": 0.700, "attack_b": 0.433},
	"horseman": {"attack_a": 0.500, "attack_b": 0.533},
	"horseback_skeleton": {"attack_a": 0.500, "attack_b": 0.533},
	"mini_ash": {"attack_a": 0.500, "attack_b": 0.467},
	"peasant": {"attack_a": 0.167, "attack_b": 0.433},
	"pit_monster": {"attack_a": 0.500, "attack_b": 0.500},
	"crossbow_skeleton": {"attack_a": 0.033},
	"spear_skeleton": {"attack_a": 0.367, "attack_b": 0.433},
	"sword_skeleton": {"attack_a": 0.400, "attack_b": 0.367},
	"spearman": {"attack_a": 0.467, "attack_b": 0.567},
	"swordsman": {"attack_a": 0.233, "attack_b": 0.300},
	"dryad": {"attack_a": 0.567, "attack_b": 0.567},
	"wiseman": {"attack_a": 0.567, "attack_ab": 0.567, "attack_b": 0.567},
	"witch": {"attack_a": 0.367, "attack_b": 0.367},
	"archer": {"attack_a": 1.367},
	"vortex_book": {"idle": 0.667},
}

var main: Node2D
var unit_type := ""
var debris_key := ""  # bake key for T38 debris lookup (data/debris.json)
var shed_parts: Array[String] = []  # T43: parts already knocked off this body
var damaged_head := false  # T42: swapped to the __nohead bake
var level := 1
var team := Team.ALLY
var is_hero := false
var is_gate := false
var is_wall_archer := false
var is_catapult := false
var is_prop := false  # background NPC (blacksmith): no health bar

var max_health := 1.0
var health := 1.0
var speed := 50.0
var body_scale := 1.0
var height := 60.0
var regen_rate := 0.0
var can_be_knocked_back := true

# KnockbackOrder ballistic hop (gravity 500, solved to land on dest at T); distance 0 is a stun-only hold (pit / vortex / magic words)
var stumble_time := 0.0    # order time remaining (stun OR knockback flight)
var knock_flying := false  # signedDist != 0: the per-frame arc integration runs
var knock_vx := 0.0        # X velocity = signedDist / T (C++ order +0x24)
var knock_vy := 0.0        # Y-down launch velocity (dest - y)/T - 250*T (+0x28)
var knock_dest_x := 0.0    # clamped landing x (C++ order +0x10)
var knock_dest_y := 0.0    # landing ground line y (C++ order +0x14)

var weapon_name := ""
var weapon_range := 0.0
var weapon_min_range := 0.0
var splash_range := 0.0
var attack_damage := 0
var attack_interval := 1.0
var attack_cooldown := 0.0
var is_ranged := false
var ammo_name := ""

# Ash's melee slot: the gun/melee switch threshold is the melee weapon's own range -- the engine compare is unrecoverable
var melee_weapon_name := ""
var melee_range := 0.0
var melee_splash := 0.0
var melee_damage := 0
var melee_interval := 1.0
var melee_knockback := 0.0
var _active_melee := false  # which weapon the pending/current attack uses

var walk_in_x := 0.0
var intro_jogging := false  # brief wave-start fortress-exit jog before player takes control
var lane_offset := 0.0  # depth lane applied on top of the terrain line
var is_magic_summon := false  # true for allies spawned by Ash's Magic Words spell
var sheila_lifesteal_pct := 0.0  # DLC Wave 70-100 / Insane Evil Sheila lifesteal ratio (0.0..0.50)
var last_hit_by: Unit = null  # attacker of the final damage packet (kill credit)
var state := State.WALK_IN
var target: Unit = null
var _retarget_t := 0.0  # allyunit/enemyunit getClosestObjectToAttack re-poll (0.2 s)
var facing := 1.0
var super_aiming := false  # Skill owns facing and movement through recovery.
var cast_locking := false  # Standing spell cast (arrow_volley, catapults_spell, deathcoaster_spell, vortex) locks movement until clip finishes.
var super_fired := false
var ai_enabled := true  # --sandbox: false -> pose only; never think, move, or attack
var anim_lock := ""     # --sandbox: pinned clip name (state machine stands down)

var anim: AnimatedSprite2D  # baked paper-doll sprites (null -> stick figure)
var actor3d: GrannyActor3D  # live .glb paper doll (ARCH-01; null -> sprite path)
var _body_atlas_key := ""   # atlas key feeding the current body (baked-item check)
var _anim_ground := Vector2.ZERO  # baked AABB center: anchors model y=0 to the unit origin
var _authored_facing := 1.0  # direction the baked art faces (data/model_facing.json)
var _attack_anim_pending := 0.0
# pending swings land when the clip reaches its "strike" key -- cleared by death or knockback (either clears the unit's orders)
var _strikes_pending: Array = []  # [{t, melee, ranged, target}]

var equipped_slots: Dictionary = {}  # slot -> {name, tex, obj} (GP-02 pop-off data)
var is_healer := false               # wiseman.lua: never damages; heals via negative damage
var helper_kind := ""                # torch_sword_boy.lua: sword/torch/flute
var _previous_patients: Dictionary = {}  # wiseman.lua m_previous_patients (heal dedup)
var _time_since_last_heal := 0.0         # wiseman.lua m_time_since_last_heal (0.2s poll, 0.7s reload)
var _heal_scan_t := 0.0                  # wiseman.lua requestProcess(0.2) cadence
var _orig_heal_moving := false           # 2011 Payload MoveToObjectOrder active state (enter >range, exit <=range-1)
var _previous_victims: Dictionary = {}   # torch_sword_boy.lua m_previous_victims
var _scan_t := 0.0                   # the 0.2 s process cadence of torch_sword_boy.lua
var _note_t := 5.0                   # flute/drummer note loop (LoopAction 5.0)
var is_moving := false               # movement this frame (wiseman.lua orders:isMoving)
var _walk_paused := false            # evil_ash.lua scheduled stops
var _stop_timer := 0.0
var _stops_left := 0
var _buff_factor := 1.0              # PartWeapon damage buff (spec Q2)
var _buff_sources: Dictionary = {}   # instance_id -> {source, factor}
var _base_attack_damage := 0
var weapon_knockback := 0.0
var weapon_flame_dps := 0.0
var _buff_sprite: Sprite2D = null
var _debuff_vuln_sprite: Sprite2D = null
static var _debuff_vuln_tex: Texture2D = null
var slow_left := 0.0                 # Effective slow timer (max of Ash slow & Wall Archer slow; strictly non-stacking)
var slow_pct := 0.0                  # Effective move/attack speed reduction (max of Ash & Wall Archer)
var _slow_ash_left := 0.0
var _slow_ash_pct := 0.0
var _slow_tower_left := 0.0
var _slow_tower_pct := 0.0
var _slow_cart_left := 0.0
var _slow_cart_pct := 0.0
var freeze_left := 0.0               # DLC Super Boomstick freeze timer for non-boss enemies (halts movement, attacks, and animation)
var boss_chill_left := 0.0           # DLC Super Boomstick vs Bosses (Evil Ash/Evil Sheila): -50% outgoing damage & -50% attack speed
var vuln_left := 0.0                 # Effective DLC vulnerability timer (non-stacking max of Arrow Volley & Spearman/Horseman)
var vuln_pct := 0.0                  # Extra damage taken multiplier (e.g. 0.12 = +12%, 0.30 = +30%, 0.60 = +60%)
var _vuln_spell_left := 0.0
var _vuln_spell_pct := 0.0
var _vuln_unit_left := 0.0
var _vuln_unit_pct := 0.0

static func _anim_meta(type_name: String) -> Dictionary:
	return DB.load_json("res://data/unit_anims.json").get(type_name, {})

func _variant_type() -> String:
	var table: Dictionary = DB.load_json("res://data/unit_variants.json").get(unit_type, {})
	if not table.is_empty():
		var lvls: Dictionary = table.get("levels", {})
		var key: Variant = lvls.get(str(level), lvls.get(str(clampi(level, 1, max(1, lvls.size())))))
		if key != null and DB.load_json("res://data/unit_anims.json").has(str(key)):
			return str(key)
	var uri := str(DB.get_stat("units", unit_type, "texture", level))
	if uri.begins_with("texture/"):
		var cand := unit_type + "__" + uri.rsplit("/", 1)[-1]
		if DB.load_json("res://data/unit_anims.json").has(cand):
			return cand
	return unit_type

static func _facing_meta(type_name: String) -> float:
	var table: Variant = DB.load_json("res://data/model_facing.json").get("authored", {})
	var v: Variant = table.get(type_name, 1)
	return float(v) if v != null else 1.0

var _flash_time := 0.0
var _hp_display := 0.0
const PUSH_RANGE := 50.0
const PUSH_SECONDS := 0.5
var vortex_taken := false
var _regen_time := 0.0
var _orig_body_tex: Texture2D = null
var _damage_body_tex: Texture2D = null
var _damage_tex_tween: Tween = null
var base_tint := Color.WHITE  # permanent tint (e.g. Magic Words light-blue summon tint) preserved across hit/burn flashes
var burn_dps := 0.0
var burn_left := 0.0  # > 0 while burning; matches retail common/baseunit.luc (burns until onDeath)
var _burn_acc := 0.0
var _burn_tick_t := 0.0
var _burn_pulse := 0.0
var scorch_burn_dps := 0.0
var scorch_burn_left := 0.0  # DLC Catapult Volley timed burning-ground DoT (max 5s, no slow)
var _scorch_acc := 0.0
var _scorch_tick_t := 0.0
var scorch_burn_source: Unit
static var _fire_filter: ShaderMaterial

static func _smooth_flame() -> ShaderMaterial:
	if _fire_filter == null:
		var shader := Shader.new()
		shader.code = """
shader_type canvas_item;
varying vec4 tint;
void vertex() { tint = COLOR; }
void fragment() {
	vec2 cell = vec2(0.25,0.5);
	vec2 start = floor(UV/cell)*cell;
	vec2 lo = start + TEXTURE_PIXEL_SIZE * 0.5;
	vec2 hi = start + cell - TEXTURE_PIXEL_SIZE * 0.5;
	vec2 delta = TEXTURE_PIXEL_SIZE * 0.38;
	vec4 c = texture(TEXTURE,clamp(UV,lo,hi))*0.5;
	c += 0.125 * (texture(TEXTURE,clamp(UV+delta,lo,hi)) + texture(TEXTURE,clamp(UV-delta,lo,hi)));
	delta.y = -delta.y;
	c += 0.125 * (texture(TEXTURE,clamp(UV+delta,lo,hi)) + texture(TEXTURE,clamp(UV-delta,lo,hi)));
	COLOR = c*tint;
}"""
		_fire_filter = ShaderMaterial.new()
		_fire_filter.shader = shader
	return _fire_filter
var burn_source: Unit
var _flame: AnimatedSprite2D  # enflamed effect: engulfing fire while burning

func ignite(dps: float, src: Unit) -> void:
	if state == State.DEAD or dps <= 0.0:
		return
	if DB.entry("units", unit_type).get("flammable", true) == false:
		return
	burn_dps = maxf(burn_dps, dps)
	burn_left = 1.0  # retail baseunit.luc: enflamed persists continuously until onDeath
	burn_source = src

func apply_scorch_burn(dps: float, dur: float, src: Unit) -> void:
	## DLC Catapult Volley burning ground DoT (timed up to 5s, never slows, never overrides vanilla permanent burn).
	if state == State.DEAD or dps <= 0.0 or dur <= 0.0:
		return
	scorch_burn_dps = maxf(scorch_burn_dps, dps)
	scorch_burn_left = maxf(scorch_burn_left, clampf(dur, 0.0, 5.0))
	scorch_burn_source = src

static var _fires := {}

static func fire_frames(item: bool) -> SpriteFrames:
	if _fires.has(item):
		return _fires[item]
	var tex: Texture2D = load("res://assets/items/fire_sprite.webp" if item else "res://assets/map/fire_sprite.webp")
	var frames := SpriteFrames.new()
	frames.set_animation_speed("default", 15.0)
	frames.set_animation_loop("default", true)
		# frame 0 is the TOP-left cell -- bottom-row-first order played the loop mirrored vertically
	for i in range(8):
		var at := AtlasTexture.new()
		at.atlas = tex
		at.filter_clip = true
		at.region = Rect2(float(i % 4) * 32.0, (0.0 if i < 4 else 64.0), 32.0, 64.0)
		frames.add_frame("default", at)
	_fires[item] = frames
	return frames

func _spawn_flame() -> void:
	## Matches retail common/baseunit.luc:88-105 & flame.mov:
	## Full-opacity bright roaring flame behind unit body (z=-1) with one-shot ignite Scale/Move burst, then steady 15fps loop.
	_flame = AnimatedSprite2D.new()
	_flame.sprite_frames = fire_frames(false)
	_flame.material = _smooth_flame()
	var h := height * body_scale
	var base_scale := Vector2.ONE * clampf(h / 30.0, 1.5, 3.6)
	var base_pos := Vector2(0.0, -32.0 * base_scale.y + 8.0)
	_flame.position = base_pos
	_flame.scale = Vector2.ZERO  # LuaBaseUnit:95 m_enflamed_effect.scale = (0,0,1)
	_flame.z_index = -1  # LuaBaseUnit:91 z=-1.0: roaring flame sits behind unit body so helmet/shield/weapon stay crisp in front
	_flame.modulate.a = 1.0
	_flame.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	add_child(_flame)
	_flame.play("default")
	var peak_scale := Vector2(base_scale.x * 1.25, base_scale.y * 1.75)
	var tw := _flame.create_tween()
	tw.set_parallel(true)
	tw.tween_property(_flame, "scale", peak_scale, 0.5) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)  # Ramp
	tw.tween_property(_flame, "position:y", base_pos.y - 20.0, 0.25) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)  # MoveOffset +20 up
	tw.chain().set_parallel(true)
	tw.tween_property(_flame, "scale", base_scale, 0.5) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)  # Fall
	tw.tween_property(_flame, "position:y", base_pos.y, 0.5) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)  # MoveOffset -20
var _attack_anim_time := 0.0
var _gift_time := 0.0

static func create(game: Node2D, type_name: String, lvl: int, team_: Team) -> Unit:
	var u := Unit.new()
	u.main = game
	u.unit_type = type_name
	u.level = lvl
	u.team = team_
	u._load_stats()
	return u

# GDScript `or` yields a bool: null-check Variants explicitly, never `v or default`
func _stat_f(cat: String, stat: String, lvl: int, def: float, type_name := "") -> float:
	var v: Variant = DB.get_stat(cat, type_name if type_name != "" else unit_type, stat, lvl)
	return float(v) if v != null else def

func _stat_s(cat: String, stat: String, lvl: int, type_name := "") -> String:
	var v: Variant = DB.get_stat(cat, type_name if type_name != "" else unit_type, stat, lvl)
	return str(v) if v != null else ""

func _load_stats() -> void:
	max_health = _stat_f("units", "health", level, 1.0)
	health = max_health
	speed = _stat_f("units", "speed", level, 0.0)
	body_scale = _stat_f("units", "scale", level, 1.0)
	height = _stat_f("units", "height", level, 60.0)
	regen_rate = _stat_f("units", "regen_rate", level, 0.0)
	var kb: Variant = DB.entry("units", unit_type).get("can_be_knocked_back")
	can_be_knocked_back = true if kb == null else bool(kb)
	_load_weapon(str(DB.entry("units", unit_type).get("weapon", "")))
	var script := str(DB.entry("units", unit_type).get("script", ""))
	if script == "torch_sword_boy":
		if unit_type.contains("torch"):
			helper_kind = "torch"
		elif unit_type.contains("sword"):
			helper_kind = "sword"
		elif unit_type.contains("flute") or unit_type.contains("drummer"):
			helper_kind = "flute"
	var target_ally: bool = DB.get_stat("weapons", weapon_name, "target_ally", level) == true
	var ammo_dmg := 0.0
	if ammo_name != "":
		ammo_dmg = _stat_f("ammo", "damage", level, 0.0, ammo_name)
	is_healer = script == "wiseman" or (target_ally and ammo_dmg < 0.0)

func _load_weapon(wname: String) -> void:
	weapon_name = wname
	weapon_range = _stat_f("weapons", "range", level, 0.0, weapon_name)
	weapon_min_range = _stat_f("weapons", "min_range", level, 0.0, weapon_name)
	splash_range = _stat_f("weapons", "splash_range", level, 0.0, weapon_name)
	attack_interval = _stat_f("weapons", "reload_delay", level, 1.0, weapon_name)
	weapon_knockback = _stat_f("weapons", "knockback_multiplier", level, -1.0, weapon_name)
	weapon_flame_dps = _stat_f("weapons", "flame_dps", level, 0.0, weapon_name)
	if weapon_flame_dps <= 0.0 and DB.get_stat("weapons", weapon_name, "enflamed", level) == true:
		weapon_flame_dps = 10.0
	ammo_name = _stat_s("weapons", "ammo", level, weapon_name)
	if ammo_name != "":
		is_ranged = true
		_base_attack_damage = int(_stat_f("ammo", "damage", level, 0.0, ammo_name))
	else:
		is_ranged = weapon_range > 0.0  # hitscan guns (boomstick) have no ammo actor
		_base_attack_damage = int(_stat_f("weapons", "damage", level, 0.0, weapon_name))
	attack_damage = int(round(float(_base_attack_damage) * _buff_factor))

func equip_weapon(wname: String) -> void:
	_load_weapon(wname)

func equip_melee(wname: String) -> void:
	melee_weapon_name = wname
	melee_range = _stat_f("weapons", "range", level, 0.0, wname)
	melee_splash = _stat_f("weapons", "splash_range", level, 0.0, wname)
	melee_damage = int(_stat_f("weapons", "damage", level, 0.0, wname))
	melee_interval = _stat_f("weapons", "reload_delay", level, 1.0, wname)
	melee_knockback = _stat_f("weapons", "knockback_multiplier", level, -1.0, wname)
	if actor3d != null:
		_load_equipment()
		return
	if anim != null:
		var old := anim
		anim = null
		remove_child(old)
		old.queue_free()
		_setup_body()

func _ready() -> void:
	add_to_group("units")
	if team == Team.ENEMY:
		facing = -1.0
	var boss_fast: bool = GameState.dlc_content and (GameState.current_wave >= 70 \
		or (main != null and main.endless_mode and main.endless != null and main.endless.insane_mode))
	if unit_type == "evil_ash":
		if GameState.dlc_content and GameState.current_wave >= 60:
			# Wave 60-69: mirror Evil Sheila's continuous advance (no scheduled pauses, speed 30).
			# Wave 70+ (including Insane): continuous advance at speed 50.
			_stops_left = 0
			_walk_paused = false
			speed = 50.0 if boss_fast else 30.0
		else:
			_stop_timer = 5.0
			_stops_left = 5
	elif unit_type == "evil_sheila":
		if boss_fast:
			speed = 50.0
	_setup_body()

func _swap_to_headless() -> void:
	## head-off swap to the variant's __nohead twin bake (same frame size/aabb); the die clip stays WHOLE so the corpse collapses intact
	if anim == null or damaged_head or debris_key == "":
		return
	var nohead_key := debris_key + "__nohead"
	var nf: SpriteFrames = _get_cached_strip(nohead_key)
	if nf == null:
		var meta := _anim_meta(nohead_key)
		if meta.is_empty() or not ResourceLoader.exists(str(meta.get("atlas", ""))):
			return
		var whole := _anim_meta(debris_key)
		nf = warm_strip_from_textures(nohead_key, meta, {}, whole)
	if nf == null or nf.get_animation_names().is_empty():
		return
	var cur := anim.animation
	var fr := anim.frame
	anim.sprite_frames = nf
	if anim.has_meta("base_anim_scale"):
		anim.scale = anim.get_meta("base_anim_scale")
	if nf.has_animation(cur):
		anim.play(cur)
		anim.frame = clampi(fr, 0, nf.get_frame_count(cur) - 1)
	else:
		anim.play(_idle_clip_name())
	damaged_head = true
	if main != null and main.has_method("_debris_log") and main._debris_log():
		var t0: Texture2D = anim.sprite_frames.get_frame_texture(anim.animation, 0)
		var t0info := "?"
		if t0 is AtlasTexture and (t0 as AtlasTexture).atlas != null:
			t0info = (t0 as AtlasTexture).atlas.resource_path
		elif t0 != null:
			t0info = str(t0.get_size())
		print("[t42] head shed -> %s__nohead (clip=%s->%s frame=%d/%d tex0=%s clips=%s)" % [
			debris_key, cur, anim.animation, anim.frame, anim.sprite_frames.get_frame_count(anim.animation),
			t0info, anim.sprite_frames.get_animation_names()])

static func _load_strip_tex(path: String) -> Texture2D:
	if path == "":
		return null
	if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_LOADED:
		var res := ResourceLoader.load_threaded_get(path)
		if res is Texture2D:
			return res as Texture2D
	return load(path) as Texture2D

static func _add_clip_frames_static(frames: SpriteFrames, clip: String, info: Dictionary, fw: int, fh: int, preloaded_tex: Texture2D = null) -> void:
	var tex: Texture2D = preloaded_tex if preloaded_tex != null else _load_strip_tex(str(info["file"]))
	if tex == null:
		return
	var n := maxi(int(info.get("frames", 1)), 1)
	var cols := maxi(int(info.get("cols", n)), 1)
	var rows := maxi(int(ceil(float(n) / float(cols))), 1)
	# Reconstruct the original frame canvas from the stored visible region.
	var crop: Array = info.get("crop", [0, 0, fw, fh])
	var rfw := float(crop[2])
	var rfh := float(crop[3])
	# Guard against GPU/driver texture size clamping or mismatched strip dimensions so frames never slice giant or out-of-bounds.
	var tw := float(tex.get_width())
	var th := float(tex.get_height())
	if tw > 0.0 and absf(tw - rfw * float(cols)) > 4.0:
		rfw = tw / float(cols)
	if th > 0.0 and absf(th - rfh * float(rows)) > 4.0:
		rfh = th / float(rows)
	frames.add_animation(clip)
	frames.set_animation_speed(clip, float(info.get("fps", 18)))
	frames.set_animation_loop(clip, clip in ["idle", "idel", "walk", "win", "bind"])
	for i in n:
		var at := AtlasTexture.new()
		at.atlas = tex
		at.filter_clip = true
		at.margin = Rect2(float(crop[0]), float(crop[1]), fw - rfw, fh - rfh)
		at.region = Rect2(float(i % cols) * rfw, float(i / cols) * rfh, rfw, rfh)
		frames.add_frame(clip, at)

func _add_clip_frames(frames: SpriteFrames, clip: String, info: Dictionary, fw: int, fh: int, _half_res := false) -> void:
	_add_clip_frames_static(frames, clip, info, fw, fh)

func on_part_shed(part_name: String) -> void:
	## a living body never sheds the same part twice; the head swaps to the headless bake
	if part_name == "":
		return
	if not shed_parts.has(part_name):
		shed_parts.append(part_name)
	if part_name == "head":
		_swap_to_headless()

# Use the authored six baked strips for the drummer. This keeps both sticks
# and the drum on one image regardless of skin binds and viewport backend.
static var _drum_frames: SpriteFrames

static func warm_drummer() -> SpriteFrames:
	if _drum_frames != null:
		return _drum_frames
	var meta := _anim_meta("drummer_skeleton")
	var frames := SpriteFrames.new()
	frames.remove_animation("default")
	var size := Vector2(int(meta.frame_w),int(meta.frame_h))
	for clip: String in meta.clips:
		var info: Dictionary = meta.clips[clip]
		var tex := load(str(info.file)) as Texture2D
		var cols := int(info.get("cols",info.frames))
		if tex == null or tex.get_width() < size.x*cols or tex.get_height() < size.y*ceilf(float(info.frames)/cols):
			return null
		frames.add_animation(clip)
		frames.set_animation_speed(clip,info.fps)
		frames.set_animation_loop(clip,clip in ["walk","idle","win"])
		for i in int(info.frames):
			var frame := AtlasTexture.new()
			frame.atlas = tex
			frame.region = Rect2(Vector2(i%cols,i/cols)*size,size)
			frame.filter_clip = true
			frames.add_frame(clip,frame)
	_drum_frames = frames
	return frames

static var _live_strips := {}
static var _strip_strong := {}
static var _strip_lru: Array[String] = []
static var _strip_bytes := {}
static var _wave_pinned_strips := {}
static var _strip_strong_bytes := 0
const STRIP_CACHE_BUDGET_MOBILE := 256 * 1024 * 1024
const STRIP_CACHE_BUDGET_DESKTOP := 512 * 1024 * 1024

static func clear_strip_caches() -> void:
	_drum_frames = null
	_live_strips.clear()
	_strip_strong.clear()
	_strip_lru.clear()
	_strip_bytes.clear()
	_wave_pinned_strips.clear()
	_strip_strong_bytes = 0

static func set_wave_pinned_strips(keys: Dictionary) -> void:
	_wave_pinned_strips = keys.duplicate()
	trim_strip_cache()

static func trim_strip_cache() -> void:
	var budget := _strip_cache_budget()
	var i := 0
	while _strip_strong_bytes > budget and i < _strip_lru.size():
		var evict_key: String = _strip_lru[i]
		if _wave_pinned_strips.has(evict_key):
			i += 1
			continue
		_strip_lru.remove_at(i)
		if _strip_strong.has(evict_key):
			_strip_strong.erase(evict_key)
			_strip_strong_bytes = maxi(_strip_strong_bytes - int(_strip_bytes.get(evict_key, 0)), 0)
			_strip_bytes.erase(evict_key)

static func _strip_cache_budget() -> int:
	if OS.has_feature("web"):
		return 96 * 1024 * 1024
	if OS.get_name() == "iOS" or OS.get_name() == "Android" or Dbg.args.has("mobile-logic"):
		return STRIP_CACHE_BUDGET_MOBILE
	return STRIP_CACHE_BUDGET_DESKTOP

static func _estimate_strip_bytes(meta: Dictionary) -> int:
	var fw := maxi(int(meta.get("frame_w", 1)), 1)
	var fh := maxi(int(meta.get("frame_h", 1)), 1)
	var px := 0
	for ci: Dictionary in meta.get("clips", {}).values():
		var crop: Array = ci.get("crop", [0, 0, fw, fh])
		var cols := maxi(1, int(ci.get("cols", 1)))
		var rows := ceili(float(ci.get("frames", 1)) / cols)
		px += int(crop[2]) * int(crop[3]) * cols * rows
	# Compressed ETC2/ASTC on mobile averages ~1 byte/px; desktop RGBA/BPTC ~2 bytes/px.
	var bpp := 1 if (OS.get_name() == "iOS" or OS.get_name() == "Android" or Dbg.args.has("mobile-logic")) else 2
	return maxi(px * (4 if OS.has_feature("web") else bpp), 65536)

static func _touch_strip_lru(key: String, frames: SpriteFrames, est_bytes: int) -> void:
	_live_strips[key] = weakref(frames)
	if not _strip_strong.has(key):
		_strip_strong[key] = frames
		_strip_bytes[key] = est_bytes
		_strip_strong_bytes += est_bytes
	else:
		_strip_strong[key] = frames
		var old_idx := _strip_lru.find(key)
		if old_idx >= 0:
			_strip_lru.remove_at(old_idx)
	_strip_lru.append(key)
	trim_strip_cache()

static func _get_cached_strip(key: String) -> SpriteFrames:
	if _strip_strong.has(key):
		var sf: SpriteFrames = _strip_strong[key]
		if sf != null:
			var idx := _strip_lru.find(key)
			if idx >= 0 and idx != _strip_lru.size() - 1:
				_strip_lru.remove_at(idx)
				_strip_lru.append(key)
			return sf
	var cached: WeakRef = _live_strips.get(key)
	if cached != null:
		var shared: SpriteFrames = cached.get_ref()
		if shared != null:
			return shared
	return null

static func is_strip_cached(key: String) -> bool:
	return _get_cached_strip(key) != null

static func is_priority_3d_type(type_name: String) -> bool:
	return type_name in [
		"ash", "arthur", "henry", "wiseman", "evil_ash", "evil_sheila",
		"smithy", "deathcoaster", "flying_book", "inner_wall_archer", "catapults", "necronomicon"
	]

static func warm_strip_from_textures(key: String, meta: Dictionary, tex_by_clip: Dictionary, whole_die_meta: Dictionary = {}) -> SpriteFrames:
	var existing := _get_cached_strip(key)
	if existing != null:
		_touch_strip_lru(key, existing, _estimate_strip_bytes(meta))
		return existing
	var frames := SpriteFrames.new()
	frames.remove_animation("default")
	var fw := maxi(int(meta.get("frame_w", 1)), 1)
	var fh := maxi(int(meta.get("frame_h", 1)), 1)
	var clips: Dictionary = meta.get("clips", {})
	for clip: String in clips:
		var pre_tex: Texture2D = tex_by_clip.get(clip, null) as Texture2D
		_add_clip_frames_static(frames, clip, clips[clip], fw, fh, pre_tex)
	if not whole_die_meta.is_empty():
		var dinfo: Dictionary = whole_die_meta.get("clips", {}).get("die", {})
		if not dinfo.is_empty():
			var pre_die: Texture2D = tex_by_clip.get("__whole_die__", null) as Texture2D
			_add_clip_frames_static(frames, "die", dinfo,
				maxi(int(whole_die_meta.get("frame_w", 1)), 1),
				maxi(int(whole_die_meta.get("frame_h", 1)), 1), pre_die)
	_touch_strip_lru(key, frames, _estimate_strip_bytes(meta))
	return frames

func _strip_uses_half_res(_meta: Dictionary) -> bool:
	## Never runtime-resize VRAM-compressed (ETC2/ASTC/BPTC) strip textures: Image.resize() fails on compressed
	## images, leaving tex full-size while draw_ss=ss*0.5 doubles anim.scale to 2x giant and crops frames.
	return false

func _strip_frames(key: String, meta: Dictionary) -> SpriteFrames:
	var cached := _get_cached_strip(key)
	if cached != null:
		if not _strip_strong.has(key):
			_touch_strip_lru(key, cached, _estimate_strip_bytes(meta))
		return cached
	return warm_strip_from_textures(key, meta, {})

func _is_priority_3d_unit() -> bool:
	## Hero, wall defenses, props, unique heroes, bosses, and special actors always keep live 3D SubViewports.
	return is_hero or is_wall_archer or is_catapult or is_prop or is_priority_3d_type(unit_type)

func _setup_body() -> void:
	## body pick order: sprite-animated table, live .glb actor (within platform 3D SubViewport budget), baked-strip fallback; equipment slots recorded on every path
	var model_uri := str(DB.entry("units", unit_type).get("model", ""))
	var vtype := _variant_type()
	var allow_3d := _is_priority_3d_unit() or GrannyActor3D.live_actor_count() < GrannyActor3D.max_3d_budget()
	# The live actor animates the billboard as well as the UV frames. Sprites are a fallback.
	var sa: Dictionary = DB.load_json("res://data/sprite_anims.json").get(unit_type, {})
	if not sa.is_empty() and allow_3d and GrannyActor3D.supports_model(model_uri) and _setup_body_3d(model_uri):
		return
	if not sa.is_empty():
		if _setup_sprite_body(vtype, sa):
			return
	if allow_3d and GrannyActor3D.supports_model(model_uri) and _setup_body_3d(model_uri):
		_load_equipment()
		return
	if is_hero and melee_weapon_name != "":
		var wvar := "ash__saw" if melee_weapon_name == "chainsaw" else "ash__fist"
		if DB.load_json("res://data/unit_anims.json").has(wvar):
			vtype = wvar
	var forced_peasant_tex := ""
	if unit_type == "peasant":
		forced_peasant_tex = _pick_peasant_weapon_leaf(level)
		var pv := _peasant_strip_key_for_tex(forced_peasant_tex)
		if not _anim_meta(pv).is_empty():
			vtype = pv
	var meta := _anim_meta(vtype)
	if meta.is_empty() or not ResourceLoader.exists(str(meta.get("atlas", ""))):
		meta = _anim_meta(unit_type)
		if meta.is_empty() or not ResourceLoader.exists(str(meta.get("atlas", ""))):
			return
		vtype = unit_type
	debris_key = vtype  # resolved bake key — T38 debris uses the same table
	_authored_facing = _facing_meta(unit_type)
	var frames := _strip_frames(vtype,meta)
	var fh := maxi(int(meta.get("frame_h", 1)), 1)
	var ss: float = float(meta.get("ss", 2.0))
	var draw_ss: float = ss * 0.5 if _strip_uses_half_res(meta) else ss
	if frames.get_animation_names().is_empty():
		return
	anim = AnimatedSprite2D.new()
	anim.sprite_frames = frames
	anim.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR if GrannyActor3D.is_hq_3d_active() else CanvasItem.TEXTURE_FILTER_NEAREST
	anim.scale = Vector2(1.0 / draw_ss, 1.0 / draw_ss)
	var is_y_mirror := GrannyActor3D._is_y_mirror_model(
		GrannyActor3D.glb_stem_for_model(model_uri))
	# scale around the baked AABB center so body_scale stays visual only
	var ab0: Dictionary = meta.get("aabb", {})
	var anchor := Vector2(0, -fh / (2.0 * ss) + 2.0)
	if ab0.has("pos") and ab0.has("size"):
		var cx0: float = float(ab0["pos"][0]) + float(ab0["size"][0]) * 0.5
		var cy0: float = float(ab0["pos"][1]) + float(ab0["size"][1]) * 0.5
		if is_y_mirror:
			# Strips come from UN-mirrored glbs (y inverted around 0): flip_v mirrors [pos.y, end.y] -> [-end.y, -pos.y], so negate cy0 to match live 3D framing.
			cy0 = -cy0
		_anim_ground = Vector2(cx0, cy0)
		anchor = Vector2(cx0, -cy0)
	else:
		_anim_ground = Vector2(0, fh / (2.0 * ss))
	anim.scale *= body_scale
	anim.position = anchor * body_scale
	anim.set_meta("base_anim_scale", anim.scale)
	# strips from UN-mirrored glbs -- flip_v matches the corrected live 3D actor
	anim.flip_v = is_y_mirror
	_attach_body(anim)
	_play_clip(_idle_clip_name())
	_load_equipment(forced_peasant_tex)  # record weapon/helmet/shield slots on the sprite path too

func _resolve_body_atlas() -> String:
	## 3D body texture = the unit's bake atlas; baked item art is unreferenced by body UVs, so live equipment never doubles against it
	var key := GrannyActor3D.glb_stem_for_model(str(DB.entry("units", unit_type).get("model", "")))
	if is_hero and melee_weapon_name != "":
		var wvar := "ash__saw" if melee_weapon_name == "chainsaw" else "ash__fist"
		if DB.load_json("res://data/unit_anims.json").has(wvar):
			key = wvar
	return key

func _setup_body_3d(model_uri: String) -> bool:
	## a variant with its own staged .glb + atlas swaps BOTH model and texture (same routing as _variant_type)
	_body_atlas_key = _resolve_body_atlas()
	var tex_path := "res://assets/units/%s.webp" % _body_atlas_key
	var use_stem := ""
	var vtype := _variant_type()
	if vtype != unit_type and GrannyActor3D.variant_glb_exists(vtype) \
			and ResourceLoader.exists("res://assets/units/%s.webp" % vtype):
		use_stem = vtype
		_body_atlas_key = vtype
		tex_path = "res://assets/units/%s.webp" % vtype
	if not ResourceLoader.exists(tex_path):
		_body_atlas_key = GrannyActor3D.glb_stem_for_model(model_uri)
		tex_path = "res://assets/units/%s.webp" % _body_atlas_key
		if not ResourceLoader.exists(tex_path):
			return false
	var tex: Texture2D = load(tex_path)
	var a := GrannyActor3D.new()
	if not a.setup(model_uri, tex, use_stem):
		a.free()
		return false
	if speed > 0.0 and not a.has_clip("walk"):
		a.free()
		return false
	if OS.has_feature("web") and not _is_priority_3d_unit():
		a.enable_web_crowd_pacing()
	actor3d = a
	_orig_body_tex = tex
	if is_hero and FEATURE_ASH_DAMAGE_TEXTURE_FLASH \
			and ResourceLoader.exists("res://assets/units/ash_damage.png"):
		_damage_body_tex = load("res://assets/units/ash_damage.png")
	a.scale = Vector2.ONE * body_scale  # units.lua model-uniform scale
	_authored_facing = _facing_meta(unit_type)
	_attach_body(a)
	a.set_facing_flip(facing * _authored_facing < 0.0)
	if state == State.WALK_IN and intro_jogging and a.has_clip("walk"):
		a.play_clip("walk", true, 0.0)
	else:
		a.play_clip(_idle_clip_name(), true)
	return true

const BOOK_LIFT := 7.0

func _attach_body(body: Node2D) -> void:
	# Raise both book skins visually. Keep the authored bob and ground hit position.
	if unit_type == "flying_book":
		body.position.y -= BOOK_LIFT
	add_child(body)

func _stat_pick(stat: Variant) -> String:
	var s := str(stat) if stat != null else ""
	if s == "" or s == "<null>":
		return ""
	var parts := s.split(";")
	return parts[randi() % parts.size()]

func _item_file(leaf: String, folder := "items") -> String:
	var leaf_only := leaf.get_file()
	var path := "res://assets/%s/%s.webp" % [folder, leaf_only]
	return path if ResourceLoader.exists(path) else ""

func _pick_peasant_weapon_leaf(lvl: int) -> String:
	## Peasant Lv 11-21 never rolls broom or hoe (pitch_fork only); Lv 1-10 preserves original farm-tool odds.
	if lvl >= 11:
		return "pitch_fork"
	var leaf := _stat_pick(DB.get_stat("weapons", "peasant_weapon", "texture", lvl)).get_file()
	return leaf if leaf != "" else "broom"

static func _peasant_strip_key_for_tex(tex_leaf: String) -> String:
	match tex_leaf.get_file():
		"peasant_sword":
			return "peasant__sword"
		"pitch_fork":
			return "peasant__pitch_fork"
		"hoe":
			return "peasant__hoe"
		_:
			return "peasant"

func _load_equipment(forced_weapon_tex := "") -> void:
	## weapon/helmet/shield resolved to model .obj + texture (semicolon lists pick one); recorded for pop-off, attached live
	equipped_slots.clear()
	var weapon_spec: String
	if is_hero and melee_weapon_name != "":
		weapon_spec = melee_weapon_name
	else:
		weapon_spec = _stat_pick(DB.get_stat("units", unit_type, "weapon", level))
	var specs := [
		["weapon", "weapons", weapon_spec, "bone_weapon", 4.0],
		["helmet", "items", _stat_pick(DB.get_stat("units", unit_type, "helmet", level)), "bone_head", 5.0],
		["shield", "items", _stat_pick(DB.get_stat("units", unit_type, "shield", level)), "bone_shield", 6.0],
	]
	for spec: Array in specs:
		var slot := str(spec[0])
		var table := str(spec[1])
		var item_name := str(spec[2])
		if item_name == "" or item_name == "<null>":
			continue
		var entry: Dictionary = DB.entry(table, item_name)
		if entry.is_empty():
			continue
		var obj_uri := str(entry.get("model", ""))
		if not obj_uri.ends_with(".obj"):
			# texture-only items still attach: torchboy_fire_shield is a textured prop riding bone_shield
			if item_name == "torchboy_fire_shield":
				_attach_fire_shield(entry, float(spec[4]))
			continue
		var obj_name := obj_uri.get_file().trim_suffix(".obj")
			# level-resolved texture: weapons swap art per level; items keep type-level art
		var tex_leaf := ""
		if slot == "weapon" and forced_weapon_tex != "":
			tex_leaf = forced_weapon_tex
		elif slot == "weapon" and unit_type == "peasant" and item_name == "peasant_weapon":
			tex_leaf = _pick_peasant_weapon_leaf(level)
		else:
			tex_leaf = _stat_pick(DB.get_stat(table, item_name, "texture", level))
		var tex_file := _item_file(tex_leaf)
		if tex_file == "":
			tex_leaf = _stat_pick(str(entry.get("texture", "")))
			tex_file = _item_file(tex_leaf)
			if tex_file == "":
				continue
		equipped_slots[slot] = {"name": item_name, "tex": tex_leaf.get_file(), "obj": obj_name}
		if actor3d != null:
			var scale_v: Variant = entry.get("scale", 1.0)
			actor3d.equip_slot(slot, str(spec[3]), obj_name, tex_leaf.get_file(),
				float(spec[4]), float(scale_v) if scale_v != null else 1.0)

var _fire_shield: Node = null  # torchboy's animated fire_sprite shield prop

func _attach_fire_shield(entry: Dictionary, z_offset: float) -> void:
	## texture-only shield: the torch flipbook animates on bone_shield
	equipped_slots["shield"] = {"name": "torchboy_fire_shield",
		"tex": "fire_sprite.webp", "obj": ""}
	if actor3d == null:
		return  # sprite path: slot recorded, no bone prop (like other slots)
	var skel: Skeleton3D = actor3d._skeleton
	if skel == null or skel.find_bone("bone_shield") < 0:
		return
	var scale_v: Variant = entry.get("scale", 1.0)
	var s := float(scale_v) if scale_v != null else 1.0
	var frames := fire_frames(true)
	var ba := BoneAttachment3D.new()
	ba.bone_name = "bone_shield"
	skel.add_child(ba)
	var spr := AnimatedSprite3D.new()
	spr.sprite_frames = frames
	spr.pixel_size = (480.0 / 1024.0) * s  # assets.lua ratio x item scale
	spr.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	spr.shaded = false
		# a raw +6 z-offset lands BEHIND the ortho camera on torchboy -- clamp to the frame AABB
	spr.position = Vector3(0.0, 0.0,
		minf(z_offset, actor3d._frame_aabb.end.z))
	ba.add_child(spr)
	spr.play("default")
	_fire_shield = ba

func _swap_strip_variant(vkey: String) -> bool:
	## Swap a 2D baked-strip AnimatedSprite2D to another baked weapon/variant strip (e.g. peasant -> peasant__sword).
	if anim == null or not is_instance_valid(anim):
		return false
	var meta := _anim_meta(vkey)
	if meta.is_empty() or not ResourceLoader.exists(str(meta.get("atlas", ""))):
		return false
	var nf := _strip_frames(vkey, meta)
	if nf == null or nf.get_animation_names().is_empty():
		return false
	var cur := anim.animation
	var fr := anim.frame
	var ss: float = float(meta.get("ss", 2.0))
	var draw_ss: float = ss * 0.5 if _strip_uses_half_res(meta) else ss
	var fh := maxi(int(meta.get("frame_h", 1)), 1)
	anim.sprite_frames = nf
	anim.scale = Vector2(1.0 / draw_ss, 1.0 / draw_ss) * body_scale
	anim.set_meta("base_anim_scale", anim.scale)
	var ab0: Dictionary = meta.get("aabb", {})
	var anchor := Vector2(0, -fh / (2.0 * ss) + 2.0)
	if ab0.has("pos") and ab0.has("size"):
		var cx0: float = float(ab0["pos"][0]) + float(ab0["size"][0]) * 0.5
		var cy0: float = float(ab0["pos"][1]) + float(ab0["size"][1]) * 0.5
		if anim.flip_v:
			cy0 = -cy0
		_anim_ground = Vector2(cx0, cy0)
		anchor = Vector2(cx0, -cy0)
	anim.position = anchor * body_scale
	debris_key = vkey
	if nf.has_animation(cur):
		anim.play(cur)
		anim.frame = clampi(fr, 0, nf.get_frame_count(cur) - 1)
	return true

func on_weapon_swapped(wname: String) -> void:
	## re-equip swaps the weapon's data AND its item art -- re-record the slot, re-attach the mesh (or swap 2D strip)
	var entry: Dictionary = DB.entry("weapons", wname)
	if entry.is_empty():
		return
	var obj_uri := str(entry.get("model", ""))
	var tex_leaf := _stat_pick(entry.get("texture"))
	if obj_uri.ends_with(".obj") and tex_leaf != "":
		equipped_slots["weapon"] = {"name": wname, "tex": tex_leaf.get_file(),
			"obj": obj_uri.get_file().trim_suffix(".obj")}
		if actor3d != null:
			actor3d.equip_slot("weapon", "bone_weapon",
				obj_uri.get_file().trim_suffix(".obj"), tex_leaf.get_file(), 4.0)
		elif anim != null and unit_type == "peasant":
			_swap_strip_variant(_peasant_strip_key_for_tex(tex_leaf))

func _setup_sprite_body(vtype: String, sa: Dictionary) -> bool:
	var tex: Texture2D = null
	for cand: String in [vtype, unit_type]:
		var path := "res://assets/units/%s.webp" % cand
		if ResourceLoader.exists(path):
			tex = load(path)
			break
	if tex == null:
		return false
	var rects: Array = sa.get("rects", [])
	var keys: Array = sa.get("keys", [])
	if rects.is_empty() or keys.is_empty():
		return false
	var s: float = 1.0 / float(sa.get("px_per_world", 1.0))
	var fps: float = float(sa.get("fps", 30.0))
	var frames := SpriteFrames.new()
	for clip: String in ["idle", "walk", "win", "attack_a", "attack_b", "attack_c", "damage"]:
		frames.add_animation(clip)
		frames.set_animation_speed(clip, fps)
		frames.set_animation_loop(clip, true)
		for k: int in keys:
			var at := AtlasTexture.new()
			at.atlas = tex
			var r: Array = rects[k]
			at.region = Rect2(float(r[0]), float(r[1]), float(r[2]), float(r[3]))
			frames.add_frame(clip, at)
	frames.add_animation("die")
	frames.set_animation_speed("die", 4.0)
	frames.set_animation_loop("die", false)
	var d0: Array = rects[0]
	var dat := AtlasTexture.new()
	dat.atlas = tex
	dat.region = Rect2(float(d0[0]), float(d0[1]), float(d0[2]), float(d0[3]))
	frames.add_frame("die", dat)
	anim = AnimatedSprite2D.new()
	anim.sprite_frames = frames
	anim.scale = Vector2(s, s) * body_scale
	var ab: Dictionary = sa.get("aabb", {})
	if ab.has("pos") and ab.has("size"):
		var cx: float = float(ab["pos"][0]) + float(ab["size"][0]) * 0.5
		var cy: float = float(ab["pos"][1]) + float(ab["size"][1]) * 0.5
		_anim_ground = Vector2(cx, cy)
		anim.position = Vector2(cx, -cy) * body_scale
	_authored_facing = _facing_meta(unit_type)
	_attach_body(anim)
	_play_clip(_idle_clip_name())
	return true

func _clip_or_fallback(names: Array) -> StringName:
	for n: String in names:
		if _has_clip(n):
			return StringName(n)
	return _idle_clip_name()

func _has_clip(n: String) -> bool:
	if actor3d != null:
		return actor3d.has_clip(n)
	if anim == null:
		return false
	return anim.sprite_frames.has_animation(n)

func _clip_len(n: String) -> float:
	if actor3d != null:
		return actor3d.get_clip_length(n)
	if anim == null or not anim.sprite_frames.has_animation(n):
		return 0.0
	# The longer visual brace must not extend the old two-frame combat timer.
	if unit_type == "shield_skeleton" and n == "attack_a":
		return 2.0 / 18.0
	return anim.sprite_frames.get_frame_count(n) \
		/ maxf(anim.sprite_frames.get_animation_speed(n), 1.0)

func _idle_clip_name() -> StringName:
	for n in ["idle", "bind", "idel", "walk"]:
		if _has_clip(str(n)):
			return StringName(n)
	return &""

func _play_clip(clip: StringName, force_restart := false) -> void:
	if clip == &"":
		return
	if actor3d != null:
		var blend := 0.06 if is_hero and (clip in [&"attack_a",&"attack_b",&"attack_c",&"walk"] or actor3d.current_clip().begins_with("attack_")) else 0.15
		if unit_type == "flying_book":
			blend = 0.065 if clip == &"attack_b" else (0.14 if clip == &"attack_a" else 0.24)
		actor3d.play_clip(str(clip), clip in [&"idle", &"walk", &"win", &"idel", &"bind"], blend, force_restart)
		return
	if anim != null:
		if not force_restart and unit_type == "shield_skeleton" and clip == &"idle" and anim.animation == &"attack_a" and anim.is_playing():
			return # let the shield settle, but allow walk, damage and death
		if not force_restart and unit_type == "flying_book" and clip in [&"idle",&"walk"] and anim.animation in [&"idle",&"walk"] and anim.is_playing():
			return # shared atlas phase survives idle/walk switches
		if force_restart or anim.animation != clip or (clip == &"walk" and not anim.is_playing()):
			anim.stop()
			anim.play(clip)
			anim.frame = 0

func _play_clip_len(clip: StringName, force_restart := false) -> float:
	if clip == &"" or not _has_clip(str(clip)):
		return 0.0
	_play_clip(clip, force_restart)
	return _clip_len(str(clip))

# Resolve Ash's strike against the displayed pose, including sprite fallbacks.
func _attack_clock(clip: StringName) -> float:
	if actor3d != null:
		if actor3d.current_clip() != str(clip):
			return -1.0
		return actor3d.anim_clock()
	if anim == null or anim.animation != clip:
		return -1.0
	return (float(anim.frame) + anim.frame_progress) / maxf(1.0,anim.sprite_frames.get_animation_speed(clip))

func celebrate() -> void:
	_cancel_strike()
	target = null
	is_moving = false
	anim_lock = str(_clip_or_fallback(["win","idle"]))
	_play_clip(StringName(anim_lock),true)

func _process(dt: float) -> void:
	if actor3d != null and main != null and main.camera != null and not is_prop:
		var cam_cx: float = float(main._cam_center_x) if main._cam_half_w > 0.0 else main.camera.get_screen_center_position().x
		var cam_half: float = float(main._cam_half_w) if main._cam_half_w > 0.0 else (get_viewport_rect().size.x * 0.5 / maxf(main.camera.zoom.x, 0.01) + 180.0)
		var on_screen := absf(position.x - cam_cx) <= cam_half
		if state != State.DEAD:
			actor3d.set_render_active(on_screen)
	if state == State.DEAD or vortex_taken:
		return
	if team == Team.ENEMY and main != null and main.enemy_celebrating:
		if anim_lock == "":
			celebrate()
		return
	if _hp_display > 0.0:
		_hp_display = maxf(0.0, _hp_display - dt)
		if _hp_display == 0.0:
			queue_redraw()
	# The original 35 Hz atlas already encodes lift and roll. Its source UV
	# origin is bottom-left, converted to top-left once in sprite_anims.json.
	# Do not superimpose a second oscillator on the authored 14-key motion.
	if freeze_left > 0.0:
		freeze_left = maxf(0.0, freeze_left - dt)
		if freeze_left <= 0.0:
			_sync_slow_anim_scale()
			_sync_debuff_icons()
			queue_redraw()
		if _flash_time <= 0.0 and burn_left <= 0.0 and scorch_burn_left <= 0.0:
			var want_tint_f := _base_visual_tint()
			if modulate != want_tint_f:
				modulate = want_tint_f
	if boss_chill_left > 0.0:
		boss_chill_left = maxf(0.0, boss_chill_left - dt)
		if boss_chill_left <= 0.0:
			_sync_slow_anim_scale()
			_sync_debuff_icons()
			queue_redraw()
		if _flash_time <= 0.0 and burn_left <= 0.0 and scorch_burn_left <= 0.0:
			var want_tint_bc := _base_visual_tint()
			if modulate != want_tint_bc:
				modulate = want_tint_bc
	if _slow_ash_left > 0.0 or _slow_tower_left > 0.0 or _slow_cart_left > 0.0 or slow_left > 0.0:
		var prev_pct := slow_pct
		_slow_ash_left = maxf(0.0, _slow_ash_left - dt)
		if _slow_ash_left <= 0.0:
			_slow_ash_pct = 0.0
		_slow_tower_left = maxf(0.0, _slow_tower_left - dt)
		if _slow_tower_left <= 0.0:
			_slow_tower_pct = 0.0
		_slow_cart_left = maxf(0.0, _slow_cart_left - dt)
		if _slow_cart_left <= 0.0:
			_slow_cart_pct = 0.0
		_refresh_slow_state()
		if not is_equal_approx(prev_pct, slow_pct):
			_sync_slow_anim_scale()
			_sync_debuff_icons()
		if _flash_time <= 0.0 and burn_left <= 0.0:
			var want_tint := _base_visual_tint()
			if modulate != want_tint:
				modulate = want_tint
	if _vuln_spell_left > 0.0 or _vuln_unit_left > 0.0 or vuln_left > 0.0:
		var prev_vp := vuln_pct
		_vuln_spell_left = maxf(0.0, _vuln_spell_left - dt)
		if _vuln_spell_left <= 0.0:
			_vuln_spell_pct = 0.0
		_vuln_unit_left = maxf(0.0, _vuln_unit_left - dt)
		if _vuln_unit_left <= 0.0:
			_vuln_unit_pct = 0.0
		_refresh_vuln_state()
		if not is_equal_approx(prev_vp, vuln_pct):
			_sync_debuff_icons()
			queue_redraw()
	if _flash_time > 0.0:
		_flash_time -= dt
		modulate = Color(1, 0.35, 0.35) if int(_flash_time * 20.0) % 2 == 0 else _base_visual_tint()
		if _flash_time <= 0.0:
			modulate = _base_visual_tint()
	var any_burn := burn_left > 0.0 or scorch_burn_left > 0.0
	if burn_left > 0.0:
		# Retail baseunit.luc: burning persists continuously until death (batched at 5 Hz to avoid 60 FPS take_damage/redraw storms in swarms).
		_burn_acc += burn_dps * dt
		_burn_tick_t += dt
		if _burn_tick_t >= 0.20 and _burn_acc >= 1.0:
			_burn_tick_t = 0.0
			var d := int(_burn_acc)
			_burn_acc -= float(d)
			take_damage(d, burn_source, 0.0, false)
	if scorch_burn_left > 0.0 and state != State.DEAD:
		scorch_burn_left = maxf(0.0, scorch_burn_left - dt)
		_scorch_acc += scorch_burn_dps * dt
		_scorch_tick_t += dt
		if (_scorch_tick_t >= 0.20 or scorch_burn_left <= 0.0) and _scorch_acc >= 1.0:
			_scorch_tick_t = 0.0
			var sd := int(_scorch_acc)
			_scorch_acc -= float(sd)
			take_damage(sd, scorch_burn_source, 0.0, false)
		if scorch_burn_left <= 0.0:
			scorch_burn_dps = 0.0
			_scorch_acc = 0.0
			_scorch_tick_t = 0.0
			if burn_left <= 0.0:
				if _flame != null and is_instance_valid(_flame):
					_flame.queue_free()
					_flame = null
				if _flash_time <= 0.0 and state != State.DEAD:
					modulate = _base_visual_tint()
	if any_burn and state != State.DEAD and (burn_left > 0.0 or scorch_burn_left > 0.0):
		_burn_pulse += dt
		if _flash_time <= 0.0:
			var want_burn := Color(1.0, 0.58, 0.25) if int(_burn_pulse * 12.0) % 2 == 0 else _base_visual_tint()
			if modulate != want_burn:
				modulate = want_burn
		if _flame == null:
			_spawn_flame()
	if _gift_time > 0.0:
		_gift_time = maxf(0.0,_gift_time-dt)
	if _attack_anim_time > 0.0:
		_attack_anim_time -= dt
	if regen_rate > 0.0 and not main.wave_over:
		var hp_before := health
		_regen_time += dt
		while _regen_time >= 1.0:
			_regen_time -= 1.0
			health = minf(health + regen_rate, max_health)
		if health != hp_before:
			if hp_before < max_health and health >= max_health:
				_hp_display = 0.0
			queue_redraw()

	# Steering keeps updating WALK_IN / COMBAT while the clip is playing.
	# Wait for both clocks, including a missing clip or an unusually slow frame.
	if super_aiming and super_fired and _attack_anim_pending <= 0.0:
		super_aiming = false
	if cast_locking and _attack_anim_pending <= 0.0:
		cast_locking = false
	var atk_dt := dt * _attack_speed_mult()
	attack_cooldown = maxf(attack_cooldown - atk_dt, 0.0)
	if is_hero and _attack_anim_pending > 0.0 and ((state == State.WALK_IN and not super_aiming and not cast_locking) or anim_lock != "" or stumble_time > 0.0 or main.wave_over):
		# Movement interrupts an unreleased swing. A hit already delivered keeps its recovery.
		if not _strikes_pending.is_empty():
			attack_cooldown = 0.0
		_cancel_strike()
	_attack_anim_pending = maxf(0.0, _attack_anim_pending - atk_dt)
	if not _strikes_pending.is_empty():
		for i in range(_strikes_pending.size() - 1, -1, -1):
			var strike: Dictionary = _strikes_pending[i]
			if is_hero and strike.has("clip"):
				var elapsed := _attack_clock(strike["clip"])
				if elapsed < 0.0:
					_strikes_pending.remove_at(i)
					continue
				if elapsed + 0.0001 < float(strike["t"]):
					_attack_anim_pending = maxf(_attack_anim_pending,dt)
					continue
			else:
				strike["t"] -= atk_dt
				if float(strike["t"]) > 0.0:
					continue
			_strikes_pending.remove_at(i)
			_deliver_strike(strike)

	# while the order runs the unit cannot act; y-down mirrors the C++ y-up -- the step adds +250*dt^2 and vy grows by +500*dt
	if stumble_time > 0.0:
		stumble_time -= dt
		if knock_flying:
			position.x += knock_vx * dt
			position.y += knock_vy * dt + 250.0 * dt * dt
			knock_vy += 500.0 * dt
			main.try_pit_scoop(self)
		_play_clip(_clip_or_fallback(["damage"]))
		if stumble_time <= 0.0 and knock_flying:
			knock_flying = false
			position.x = knock_dest_x
			position.y = knock_dest_y
		# Retail torch_sword_boy.luc:85-91 (blockedPartLogic): helpers keep scanning & buffing peers while knocked back.
		if helper_kind != "" and not (main != null and main.wave_over and main.wave_won):
			_tick_helper(dt)
		return  # no combat action while stumbling

	# DLC Super Boomstick solid freeze: after any knockback flight lands, halt all movement, attacks, and animation.
	if freeze_left > 0.0:
		if not is_gate and not is_wall_archer and not is_catapult:
			position.y = -main.ground_y(position.x) + lane_offset
		is_moving = false
		_sync_slow_anim_scale()
		return

	# ground_y is y-up (negate for Godot); catapults stand on mapdata posts -- snapping them onto the road dragged the machines up
	if not is_gate and not is_wall_archer and not is_catapult:
		position.y = -main.ground_y(position.x) + lane_offset

	# set by the advance branches below, read by the clip machine and the healer's is_moving gate
	is_moving = false
	# On victory, survivors pose only; on defeat, enemies and surviving allies keep marching and fighting in the background behind the defeat banner.
	var wave_done: bool = main != null and main.wave_over and main.wave_won
	if super_aiming or cast_locking:
		facing = 1.0
	elif wave_done and not (is_hero and main.can_steer() and state == State.WALK_IN):
		_strikes_pending.clear()
	else:
		match state:
			State.WALK_IN:
				if is_hero and target != null:
					# Original ash.luc: moving Ash clears PartOrders and releases the previous target lock.
					target = null
					_retarget_t = 0.0
				var dx := walk_in_x - position.x
				# Enemies pulled past their walk_in_x (e.g. by Vortex) enter COMBAT immediately instead of turning right.
				if team == Team.ENEMY and position.x <= walk_in_x + 2.0:
					state = State.COMBAT
					facing = -1.0
				elif absf(dx) < 2.0:
					position.x = walk_in_x
					if is_hero and not intro_jogging and (main._kb_running or main._field_hold):
						is_moving = false
						facing = 1.0
					else:
						state = State.COMBAT
						if is_hero:
							facing = 1.0
						if intro_jogging:
							intro_jogging = false
							main.finish_ash_intro()
							if state == State.WALK_IN:
								is_moving = true
								facing = signf(walk_in_x - position.x)
				elif not _walk_paused:
					var move_speed := _move_speed()
					if intro_jogging and not FEATURE_ASH_RETAIL_INTRO_WALK:
						# Brisk, natural short jog out of the fortress with a soft ease-out on arrival.
						var ease_t := clampf(absf(dx) / 36.0, 0.0, 1.0)
						move_speed = _move_speed() * lerpf(0.38, 0.85, ease_t)
					# Do not spend the visible run-in underneath the loading overlay.
					var step_dt := dt
					if is_hero and intro_jogging:
						if main.menus != null and main.menus.loading:
							step_dt = 0.0
						else:
							step_dt = minf(dt, 1.0 / 24.0)
					position.x += signf(dx) * minf(absf(dx), move_speed * step_dt)
					# Non-hero allies always face right (+1) and enemies always face left (-1) while entering the field.
					facing = 1.0 if (team == Team.ALLY and not is_hero) else (-1.0 if team == Team.ENEMY else signf(dx))
					is_moving = true
			State.COMBAT:
				_combat_tick(dt)

	if is_hero:
		if not intro_jogging:
			position.x = clampf(position.x, main.ash_left_limit(), main.human_path[-1].x)
		position.y = -main.ground_y(position.x) + lane_offset
	elif is_moving and not is_gate and not is_wall_archer and not is_catapult:
		# Sample the new foot position on slopes, including after a slow browser frame.
		position.y = -main.ground_y(position.x) + lane_offset

	# clip state machine (runs after the advance so is_moving is this frame's)

	if anim != null or actor3d != null:
		_sync_facing()
		if (super_aiming or cast_locking or (_gift_time > 0.0 and _attack_anim_pending <= 0.0)) and anim_lock == "":
			pass # Keep the current pose until the full clip has finished.
		elif unit_type in ["flying_book","drummer_skeleton"] and _attack_anim_pending > 0.0 and anim_lock == "":
			pass # Finish both variants' attack even if the target moves.
		elif anim_lock != "":
			_play_clip(StringName(anim_lock))
		elif state == State.WALK_IN and is_moving:
			# Movement supersedes recovery. Ash has already cancelled any unreleased strike.
			_attack_anim_pending = 0.0
			_play_clip(_clip_or_fallback(["walk"]))
		elif _attack_anim_pending <= 0.0:
			match state:
				State.WALK_IN:
					_play_clip(_clip_or_fallback(["walk"]))
				State.COMBAT:
					_play_clip(_clip_or_fallback(["walk", "idle"]) if is_moving \
						else _clip_or_fallback(["idle"]))
				State.DEAD:
					pass

	if not wave_done:
		_tick_special(dt)

func _tick_special(dt: float) -> void:
	if unit_type == "evil_ash":
		_tick_scheduled_stops(dt)
	if is_healer:
		_tick_healer(dt)
	if helper_kind != "":
		_tick_helper(dt)

func _tick_scheduled_stops(dt: float) -> void:
	## paused = speed 0 + orders cleared (in-range combat still runs); all stop/resume pairs are queued up front
	if _stops_left <= 0 and not _walk_paused:
		return
	_stop_timer -= dt
	if _stop_timer > 0.0:
		return
	_walk_paused = not _walk_paused
	if _walk_paused:
		_stops_left -= 1
		_stop_timer = 18.0
	else:
		_stop_timer = 5.0

func _ally_right_stop() -> float:
	## Keep all advancing allies (including Sword Boy and Torch Boy) back at their weapon's max range
	## from the enemy entrance so they never hug the right border when no enemies are present.
	if main == null or main.human_path.is_empty():
		return main.enemy_spawn_x if main != null else 1860.0
	var stop: float = main.human_path[-1].x
	if team == Team.ALLY and not is_hero and not is_wall_archer and not is_catapult and weapon_range > 0.0:
		stop = minf(stop, maxf(main.ally_spawn_x + 60.0, main.enemy_spawn_x - weapon_range + 4.0))
	return stop

func _combat_tick(dt: float) -> void:
	if not ai_enabled or is_gate or is_prop:
		return
	if is_healer:
		# the staff's heal_magic ammo carries negative damage; the combat "target" is the heal patient
		_combat_tick_healer(dt)
		return
	if is_hero:
		if _attack_anim_pending > 0.0 or anim_lock != "" or main.wave_over:
			return
		# Original ash.luc target-lock rule (Item 1): once Ash acquires a valid target within max weapon reach,
		# keep attacking that same target until it dies, is vortex_taken, moves behind Ash, exits max reach, or Ash walks.
		var max_reach := maxf(weapon_range, melee_range)
		if target != null and (not is_instance_valid(target) or target.state == State.DEAD or target.vortex_taken or target.position.x < position.x - 8.0 or absf(target.position.x - position.x) > max_reach):
			target = null
			_retarget_t = 0.0
		if target == null:
			_retarget_t -= dt
			if _retarget_t <= 0.0:
				_retarget_t = 0.1
				var cand: Unit = main.get_closest_opposing(self)
				if cand != null and absf(cand.position.x - position.x) <= max_reach:
					target = cand
		if target == null:
			facing = 1.0
			return  # nothing to fight; face right and hold position until enemies arrive
	else:
		# Continuously re-poll closest opposing target every 0.2 s (and immediately on target death or pass-behind)
		# so Evil Ash and all enemies ALWAYS engage living frontline allies blocking their path instead of walking past them.
		if target != null:
			if not is_instance_valid(target) or target.state == State.DEAD or target.vortex_taken or (is_catapult and target.position.x < position.x):
				target = null
			elif team == Team.ENEMY and not target.is_gate and target.position.x > position.x + 8.0:
				target = null
			elif team == Team.ALLY and not is_wall_archer and not is_catapult and target.position.x < position.x - 8.0:
				target = null
		_retarget_t -= dt
		if target == null or _retarget_t <= 0.0:
			_retarget_t = 0.2 + randf_range(0.0, 0.05)
			target = main.get_closest_opposing(self)
		if target == null:
			if team == Team.ALLY and not is_wall_archer and not is_catapult and not _walk_paused and _attack_anim_pending <= 0.0 and _gift_time <= 0.0:
				facing = 1.0
				var stop: float = _ally_right_stop()
				if position.x < stop:
					position.x = minf(stop, position.x + _move_speed() * dt)
					is_moving = true
			return

	var dx: float = target.position.x - position.x
	var adx := absf(dx)
	if team == Team.ENEMY:
		# Original game rule: enemies NEVER turn around to chase/attack Ash behind them.
		facing = -1.0
	else:
		# Original game rule: allies and Ash always face forward (right) in combat — never spin around to swing backward.
		facing = 1.0

	if is_wall_archer or is_catapult:
		if adx <= weapon_range and adx >= weapon_min_range and attack_cooldown <= 0.0:
			attack_cooldown = _attack()
		return

	if is_hero:
		# Ash holds position (the player kites); the melee slot swings inside ITS reach, the gun covers the rest
		_active_melee = melee_weapon_name != "" and adx <= melee_range
		if not _active_melee and adx > weapon_range:
			return
	elif adx > weapon_range:
		# Hold ground while finishing an attack or helper-gift clip so no ally or enemy slides mid-swing.
		if not _walk_paused and _attack_anim_pending <= 0.0 and _gift_time <= 0.0:
			var next_x := position.x + facing * _move_speed() * dt
			if team == Team.ALLY and not main.human_path.is_empty():
				var right_limit: float = _ally_right_stop()
				if position.x >= right_limit:
					return
				next_x = minf(next_x, right_limit)
			position.x = next_x
			is_moving = true
		return

	if attack_cooldown <= 0.0:
		_check_damage_buff_expired()  # FUN_00114220 lazy buff clear on attack
		attack_cooldown = _attack()

# ------------------------------------------------- wiseman heal support

func _tick_healer(dt: float) -> void:
	## Original wiseman.luc:51-85: 0.2 s process loop. While MOVING, once m_time_since_last_heal >= m_reload_delay (0.7 s),
	## fire m_weapon:fire(patient, true) directly without interrupting the walk clip; when stationary attacking, clear patient memory.
	_time_since_last_heal += dt
	_heal_scan_t -= dt
	if _heal_scan_t > 0.0:
		return
	_heal_scan_t = 0.2
	if GameState.original_wiseman_heal:
		if is_moving and _attack_anim_pending <= 0.0:
			if _time_since_last_heal >= attack_interval:
				var patient := _find_original_healer_walkby_patient()
				if patient != null:
					_previous_patients[patient.get_instance_id()] = true
					_time_since_last_heal = 0.0
					main.spawn_projectile(self, patient, patient.position)
		elif state == State.COMBAT and not is_moving and not _orig_heal_moving and stumble_time <= 0.0 and not _walk_paused:
			# wiseman.luc:82-83: clear m_previous_patients only when orders:isAttacking() and not orders:isMoving()
			_previous_patients.clear()
		return
	if is_moving and _attack_anim_pending <= 0.0:
		if _time_since_last_heal >= attack_interval:
			var patient: Unit = null
			if team == Team.ENEMY and unit_type == "witch":
				patient = _find_witch_walkby_patient()
			else:
				patient = _find_patient()
			if patient != null:
				_previous_patients[patient.get_instance_id()] = true
				_time_since_last_heal = 0.0
				main.spawn_projectile(self, patient, patient.position)
	else:
		_previous_patients.clear()

func _find_original_healer_walkby_patient() -> Unit:
	## Exact 2011 Payload wiseman.luc:65-77 + UnitSpatialMgr::getObjectsInRange (0x268e74):
	## Iterate living movable same-team units within [x - range, x + range] in spatial X order
	## (Ally: descending X / rightmost first; Enemy: ascending X / leftmost first), INCLUDING self and full-HP units,
	## returning the first unit not yet in _previous_patients.
	var front := 1.0 if team == Team.ALLY else -1.0
	var best: Unit = null
	var best_key := -INF
	for u: Unit in main._team_objects(team):
		if u.vortex_taken or u.state == State.DEAD or u.is_gate or u.is_prop or u.is_wall_archer or u.is_catapult:
			continue
		if _previous_patients.has(u.get_instance_id()):
			continue
		if absf(u.position.x - position.x) > weapon_range:
			continue
		var key := u.position.x * front
		if best == null or key > best_key:
			best = u
			best_key = key
	return best

func _find_witch_walkby_patient() -> Unit:
	## Enemy Witch walk-by heal: returns the first living movable enemy in range not yet in _previous_patients,
	## strictly excluding self and other Witches to prevent self-healing / mutual witch healing loops.
	for u: Unit in main._team_objects(Team.ENEMY):
		if u == self or u.unit_type == "witch" or u.vortex_taken or u.state == State.DEAD or u.is_gate or u.is_prop or u.is_wall_archer or u.is_catapult:
			continue
		if _previous_patients.has(u.get_instance_id()):
			continue
		if absf(u.position.x - position.x) <= weapon_range:
			return u
	return null

func _find_patient() -> Unit:
	var ash: Unit = main.ash if team == Team.ALLY else null
	if ash != null and is_instance_valid(ash) and ash.state != State.DEAD \
			and not _previous_patients.has(ash.get_instance_id()) \
			and absf(ash.position.x - position.x) <= weapon_range \
			and ash.max_health > 0.0 and (ash.health / ash.max_health) < 0.625:
		return ash
	var best: Unit = null
	var best_ratio := 2.0
	for u: Unit in main._team_objects(team):
		if u == self or u.vortex_taken or u.state == State.DEAD or u.is_gate or u.is_prop or u.is_wall_archer or u.is_catapult:
			continue
		if _previous_patients.has(u.get_instance_id()):
			continue
		if u.health >= u.max_health or u.max_health <= 0.0:
			continue
		if absf(u.position.x - position.x) > weapon_range:
			continue
		var ratio := u.health / u.max_health
		if best == null or ratio < best_ratio - 0.0001:
			best = u
			best_ratio = ratio
	return best

func _fire_heal(t: Unit) -> float:
	var clip := _clip_or_fallback(["attack_a", "attack_b"])
	if _has_clip("attack_a") and _has_clip("attack_b"):
		clip = &"attack_b" if randi() % 2 == 0 else &"attack_a"
	_attack_anim_pending = _play_clip_len(clip, true)
	var strike_t := _strike_delay(clip)
	var strike := {"t": strike_t, "melee": false, "ranged": true, "target": t,
		"target_pos": t.position}
	if strike_t <= 0.0:
		_deliver_strike(strike)
	else:
		_strikes_pending.append(strike)
	return maxf(_attack_anim_pending, strike_t + attack_interval)

func _combat_tick_witch(dt: float) -> void:
	## Exact original Payload wiseman.luc:88-99 (LuaWiseman on TEAM_ENEMY):
	## 1) Keep current AttackOrder target until it dies/vanishes (or knockback clears orders); taking damage NEVER interrupts movement.
	## 2) When no active order, call getClosestObjectToAttack(TEAM_ENEMY, ally_spawn_x) = frontmost living enemy (smallest x, including self).
	## 3) Walk toward target until abs(dx) <= weapon_range (performing walk-by heals via _tick_healer without stopping);
	##    once within weapon_range, stop and heal target repeatedly on cooldown.
	if _walk_paused or _attack_anim_pending > 0.0:
		return
	if target != null and (not is_instance_valid(target) or target.state == State.DEAD or target.vortex_taken):
		target = null
	if target == null:
		target = _witch_closest_to_ally_side()
	if target == null:
		return
	var dx: float = target.position.x - position.x
	facing = -1.0
	if absf(dx) > weapon_range:
		var dir := signf(dx)
		var next_x := position.x + dir * _move_speed() * dt
		next_x = clampf(next_x, float(main.ally_spawn_x) + 30.0, float(main.enemy_spawn_x))
		if absf(next_x - position.x) > 0.001:
			position.x = next_x
			is_moving = true
		return
	if attack_cooldown <= 0.0:
		attack_cooldown = _fire_heal(target)

func _witch_closest_to_ally_side() -> Unit:
	## Frontmost living non-witch enemy (smallest x); excludes self & other Witches to prevent self/mutual healing.
	var best: Unit = null
	var best_dist := INF
	var otherside := float(main.ally_spawn_x)
	for u: Unit in main._team_objects(Team.ENEMY):
		if u == self or u.unit_type == "witch" or u.vortex_taken or u.state == State.DEAD or u.is_gate or u.is_prop or u.is_wall_archer or u.is_catapult:
			continue
		var d := absf(u.position.x - otherside)
		if best == null or d < best_dist:
			best = u
			best_dist = d
	return best

func _original_healer_frontmost() -> Unit:
	## Exact 2011 Payload UnitSpatialMgr::getClosestObjectToAttack(team, opposite_spawn_x, 0.0) (0x268b24):
	## Ally: rightmost living movable ally with x <= enemy_spawn_x (INCLUDING self if frontmost).
	## Enemy: leftmost living movable enemy with x >= ally_spawn_x (INCLUDING self if frontmost).
	var front := 1.0 if team == Team.ALLY else -1.0
	var otherside := float(main.enemy_spawn_x) if team == Team.ALLY else float(main.ally_spawn_x)
	var best_in_bounds: Unit = null
	var best_in_key := -INF
	var best_any: Unit = null
	var best_any_key := -INF
	for u: Unit in main._team_objects(team):
		if u.vortex_taken or u.state == State.DEAD or u.is_gate or u.is_prop or u.is_wall_archer or u.is_catapult:
			continue
		var key := u.position.x * front
		var in_bounds := (u.position.x <= otherside) if team == Team.ALLY else (u.position.x >= otherside)
		if in_bounds and (best_in_bounds == null or key > best_in_key):
			best_in_bounds = u
			best_in_key = key
		if best_any == null or key > best_any_key:
			best_any = u
			best_any_key = key
	return best_in_bounds if best_in_bounds != null else best_any

func _step_original_healer_move(dt: float, dest_target: Unit, stop_dist: float) -> void:
	## Exact 2011 Payload MoveToObjectOrder step: walk along path (forward OR backward) toward dest_target until abs(dx) <= stop_dist.
	var dx: float = dest_target.position.x - position.x
	var dir := signf(dx)
	var step := minf(maxf(absf(dx) - stop_dist, 0.0), _move_speed() * dt)
	var next_x := position.x + dir * step
	if team == Team.ALLY:
		var max_x := float(main.human_path[-1].x) if not main.human_path.is_empty() else float(main.enemy_spawn_x)
		next_x = clampf(next_x, float(main.ally_spawn_x), max_x)
	else:
		next_x = clampf(next_x, float(main.ally_spawn_x) + 30.0, float(main.enemy_spawn_x))
	if absf(next_x - position.x) > 0.001:
		position.x = next_x
		is_moving = true
	else:
		_orig_heal_moving = false

func _combat_tick_healer_original(dt: float) -> void:
	## Exact 2011 Payload LuaWiseman (wiseman.luc) + C++ AttackOrder (0x2bde64) & MoveToObjectOrder (0x2bfc60):
	## 1) While MoveToObjectOrder is active (_orig_heal_moving): re-query live frontmost same-team unit every tick (0x2bfd0e -> 0x244f20),
	##    do NOT call getCustomTargeting(), and move forward/backward until abs(dx) <= weapon_range - 1.0 (199 px).
	## 2) In AttackOrder::update:
	##    - Priority 1 (Ally only, wiseman.luc:135-163 getCustomTargeting): Ash within weapon_range (200 px) and < 62.5% HP.
	##    - Priority 2 (0x244f20 -> 0x268b24): live frontmost same-team unit closest to opposite spawn (INCLUDING self if frontmost).
	## 3) If abs(dx) > weapon_range (200 px), start MoveToObjectOrder(stop_dist = weapon_range - 1.0); else heal target on cooldown.
	if _walk_paused or _attack_anim_pending > 0.0:
		return
	var forward := 1.0 if team == Team.ALLY else -1.0
	facing = forward
	var stop_dist := maxf(weapon_range - 1.0, 0.0)
	if _orig_heal_moving:
		target = _original_healer_frontmost()
		if target == null:
			_orig_heal_moving = false
			return
		if absf(target.position.x - position.x) > stop_dist:
			_step_original_healer_move(dt, target, stop_dist)
			return
		_orig_heal_moving = false
	var chosen: Unit = null
	if team == Team.ALLY:
		var ash: Unit = main.ash
		if ash != null and is_instance_valid(ash) and ash.state != State.DEAD and not ash.vortex_taken \
				and absf(ash.position.x - position.x) <= weapon_range \
				and ash.max_health > 0.0 and (ash.health / ash.max_health) < 0.625:
			chosen = ash
	if chosen == null:
		chosen = _original_healer_frontmost()
	target = chosen
	if target == null:
		return
	if absf(target.position.x - position.x) > weapon_range:
		_orig_heal_moving = true
		_step_original_healer_move(dt, target, stop_dist)
		return
	if attack_cooldown <= 0.0:
		attack_cooldown = _fire_heal(target)

func _combat_tick_healer(dt: float) -> void:
	if GameState.original_wiseman_heal:
		_combat_tick_healer_original(dt)
		return
	if team == Team.ENEMY and unit_type == "witch":
		_combat_tick_witch(dt)
		return
	## Ally Wiseman:
	## 1) Injured priority (kept intact): hurt Ash (<62.5%) in range -> lowest-HP% injured ally in range -> walk to lowest-HP% injured ally ahead.
	## 2) When all allies are full HP: hold 200 px (weapon_range) behind the frontmost ally ahead and continuously pre-heal them (never rush to enemy spawn);
	##    if no ally is ahead but an ally is behind within 200 px, hold and heal the rear ally;
	##    only self-heal in place when no other living ally exists on the field (or if self is injured while waiting for rear allies).
	var forward := 1.0 if team == Team.ALLY else -1.0
	if _walk_paused or _attack_anim_pending > 0.0:
		return
	var t := _heal_target()
	if t != null:
		var dx: float = t.position.x - position.x
		if absf(dx) > weapon_range:
			facing = forward
			if dx * forward <= 0.0:
				return
			var desired_stop := t.position.x - forward * weapon_range
			var next_x := position.x + facing * _move_speed() * dt
			if team == Team.ALLY:
				var stop := minf(_ally_right_stop(), desired_stop)
				if position.x >= stop:
					return
				next_x = minf(next_x, stop)
			position.x = next_x
			is_moving = true
			return
		# Original Wiseman rule: when healing a patient behind (to the left of) him, keep facing forward
		# and let the heal orb float backward to the patient.
		facing = forward
		if attack_cooldown <= 0.0:
			if team == Team.ALLY and t != main.ash and t != self and t.health < t.max_health:
				_previous_patients[t.get_instance_id()] = true
			attack_cooldown = _fire_heal(t)
		return
	# All allies are behind beyond weapon_range (none ahead, none in range): hold ground and never march into enemy spawn.
	facing = forward
	if health < max_health and attack_cooldown <= 0.0:
		attack_cooldown = _fire_heal(self)

func _heal_target() -> Unit:
	## Priority:
	## 1) Ash < 62.5% HP in range
	## 2) Lowest-HP% injured ally in range (ahead or behind)
	## 3) Lowest-HP% injured ally ahead (outside range)
	## 4) Frontmost living ally ahead (walk up to weapon_range=200 behind them, then pre-heal continuously)
	## 5) Rear living ally within weapon_range=200 when no ally is ahead
	## 6) Self-heal in place ONLY when no other living ally exists on the field
	var front := 1.0 if team == Team.ALLY else -1.0  # toward the opposing team
	var ash: Unit = main.ash if team == Team.ALLY else null
	var ash_alive := ash != null and is_instance_valid(ash) and ash.state != State.DEAD and not ash.vortex_taken
	var ash_in_range := ash_alive and absf(ash.position.x - position.x) <= weapon_range
	if ash_in_range and ash.max_health > 0.0 and (ash.health / ash.max_health) < 0.625:
		return ash
	var best_in_range: Unit = null
	var best_in_range_ratio := 2.0
	var fallback: Unit = null
	var fallback_ratio := 2.0
	var has_other_ally := ash_alive
	var front_ahead: Unit = null
	var front_ahead_wiseman: Unit = null
	var rear_in_range: Unit = null
	var rear_in_range_wiseman: Unit = null
	if ash_alive:
		var ash_rel := (ash.position.x - position.x) * front
		if ash_rel > 0.5:
			front_ahead = ash
		elif ash_in_range:
			rear_in_range = ash
	for u: Unit in main._team_objects(team):
		if u == self or u.vortex_taken or u.state == State.DEAD or u.is_gate or u.is_prop or u.is_wall_archer or u.is_catapult:
			continue
		has_other_ally = true
		var rel := (u.position.x - position.x) * front
		var in_rng := absf(u.position.x - position.x) <= weapon_range
		if rel > 0.5:
			if u.unit_type == "wiseman":
				if front_ahead_wiseman == null or u.position.x * front > front_ahead_wiseman.position.x * front:
					front_ahead_wiseman = u
			else:
				if front_ahead == null or u.position.x * front > front_ahead.position.x * front:
					front_ahead = u
		elif in_rng:
			if u.unit_type == "wiseman":
				if rear_in_range_wiseman == null or u.position.x * front > rear_in_range_wiseman.position.x * front:
					rear_in_range_wiseman = u
			else:
				if rear_in_range == null or u.position.x * front > rear_in_range.position.x * front:
					rear_in_range = u
		if u.health >= u.max_health or u.max_health <= 0.0:
			continue
		var ratio := u.health / u.max_health
		if in_rng and not _previous_patients.has(u.get_instance_id()):
			if best_in_range == null or ratio < best_in_range_ratio - 0.0001 \
					or (absf(ratio - best_in_range_ratio) <= 0.0001 and u.position.x * front > best_in_range.position.x * front):
				best_in_range = u
				best_in_range_ratio = ratio
			continue
		if u == ash:
			continue
		if rel < -weapon_range:
			continue
		if fallback == null or ratio < fallback_ratio - 0.0001 \
				or (absf(ratio - fallback_ratio) <= 0.0001 and u.position.x * front > fallback.position.x * front):
			fallback = u
			fallback_ratio = ratio
	if best_in_range != null:
		return best_in_range
	if fallback != null:
		return fallback
	var anchor_ahead := front_ahead if front_ahead != null else front_ahead_wiseman
	if anchor_ahead != null:
		return anchor_ahead
	var rear_target := rear_in_range if rear_in_range != null else rear_in_range_wiseman
	if rear_target != null:
		return rear_target
	if not has_other_ally:
		return self
	return null

func heal(amount: int) -> void:
	if state == State.DEAD or amount <= 0:
		return
	var was_full := health >= max_health
	health = minf(health + float(amount), max_health)
	if was_full:
		# Heal animation triggered on full-HP unit: display HP bar for 3.0 seconds.
		_hp_display = 3.0
	elif health >= max_health:
		# Injured unit reached full HP: hide HP bar immediately.
		_hp_display = 0.0
	queue_redraw()

func _tick_helper(dt: float) -> void:
	## Scan team peers in range not yet in m_previous_victims and apply this unit's help (0.10 s cadence).
	_scan_t -= dt
	if _scan_t <= 0.0:
		_scan_t = 0.10 + randf_range(0.0, 0.02)
		_scan_helper_targets()
	if helper_kind == "flute":
		_note_t -= dt
		if _note_t <= 0.0:
			_note_t = 5.0
			main.spawn_sign(self, "res://assets/fx/note.webp", 4.0)

func _scan_helper_targets() -> void:
	if main == null:
		return
	for u: Unit in main._team_objects(team):
		if u == self or u.state == State.DEAD or u.vortex_taken or u.is_gate or u.is_prop or u.is_wall_archer or u.is_catapult:
			continue
		if _previous_victims.has(u.get_instance_id()):
			continue
		if absf(u.position.x - position.x) > weapon_range:
			continue
		_previous_victims[u.get_instance_id()] = true
		match helper_kind:
			"sword":
				_helper_swordboy(u)
			"torch":
				_helper_torchboy(u)
			"flute":
				_helper_flute(u)

func _helper_swordboy(target: Unit) -> void:
	var new_weapon: Variant = DB.get_stat("units", target.unit_type, "sword_boy_weapon", target.level)
	if new_weapon == null or str(new_weapon) == "":
		return
	if target.weapon_name == str(new_weapon):
		return
	var base_pw_v: Variant = DB.get_stat("weapons", "peasant_weapon", "damage", target.level)
	var base_pw := float(base_pw_v) if base_pw_v != null else float(target._base_attack_damage)
	target.equip_weapon(str(new_weapon))
	if GameState.dlc_upgrades_unlocked():
		var pct := GameState.swordboy_bonus_pct(level)
		var boosted := int(round(base_pw * (1.0 + pct)))
		if boosted > target._base_attack_damage:
			target._base_attack_damage = boosted
			target.attack_damage = int(round(float(target._base_attack_damage) * target._buff_factor))
	target.on_weapon_swapped(str(new_weapon))
	print("[helper] swordboy L%d gives %s to %s (dmg=%d)" % [level, str(new_weapon), target.unit_type, target.attack_damage])
	main.spawn_bubble(target, "res://assets/fx/buff_sword_good.webp", 60.0)

func _helper_torchboy(target: Unit) -> void:
	var old := target.weapon_name
	if old == "":
		return
	var new_weapon := "flaming_" + old
	if DB.entry("weapons", new_weapon).is_empty():
		return
	var prev_base_dmg := float(target._base_attack_damage)
	target.equip_weapon(new_weapon)
	if GameState.dlc_upgrades_unlocked():
		# DLC Torch-boy Lv 1-5: adds +10%..+50% attack multiplier to the archer's arrow damage; flame burn DPS stays unchanged.
		var pct := GameState.torchboy_bonus_pct(level)
		if pct > 0.0 and prev_base_dmg > 0.0:
			var boosted := int(round(prev_base_dmg * (1.0 + pct)))
			if boosted > target._base_attack_damage:
				target._base_attack_damage = boosted
				target.attack_damage = int(round(float(target._base_attack_damage) * target._buff_factor))
	target.on_weapon_swapped(new_weapon)
	print("[helper] torchboy L%d enflames %s's %s (dmg=%d)" % [level, target.unit_type, new_weapon, target.attack_damage])
	main.ignite_archer(target)
	if _attack_anim_pending <= 0.0 and anim_lock == "" and stumble_time <= 0.0:
		_gift_time = _play_clip_len(_clip_or_fallback(["attack_b","attack_a"]),true)

func _helper_flute(target: Unit) -> void:
	if target.weapon_name == "":
		return
	var factor: Variant = DB.get_stat("units", unit_type, "damage_buff_factor", level)
	if factor == null or float(factor) == 1.0:
		return
	target.apply_damage_buff(float(factor), self)

func apply_damage_buff(factor: float, source: Unit) -> void:
	if state == State.DEAD or factor <= 0.0 or factor == 1.0:
		return
	var sid := source.get_instance_id() if source != null and is_instance_valid(source) else 0
	if _buff_sources.has(sid):
		return
	_buff_sources[sid] = {"source": source, "factor": factor}
	_recalc_buffed_damage()
	print("[buff] %s buffs %s x%.2f -> dmg %d" % [
		source.unit_type if source != null and is_instance_valid(source) else "?",
		unit_type, _buff_factor, attack_damage])
	_spawn_buff_sprite()

func _recalc_buffed_damage() -> void:
	var dead_ids: Array = []
	var total := 1.0
	for sid: int in _buff_sources.keys():
		var entry: Dictionary = _buff_sources[sid]
		var src: Variant = entry.get("source")
		if src == null or not is_instance_valid(src) or (src is Unit and (src as Unit).state == State.DEAD):
			dead_ids.append(sid)
		else:
			total *= float(entry.get("factor", 1.0))
	for sid: int in dead_ids:
		_buff_sources.erase(sid)
	_buff_factor = total
	attack_damage = maxi(int(round(float(_base_attack_damage) * _buff_factor)), 0)
	if _buff_sources.is_empty() and _buff_sprite != null and is_instance_valid(_buff_sprite):
		var s := _buff_sprite
		_buff_sprite = null
		var tw := s.create_tween()
		tw.tween_property(s, "scale", Vector2.ZERO, 0.4)
		tw.tween_callback(s.queue_free)
		_sync_debuff_icons()

func _check_damage_buff_expired() -> void:
	## lazy clear: any dead flute/drummer drops its buff independently
	if _buff_sources.is_empty():
		return
	_recalc_buffed_damage()

func clear_damage_buff_from(source: Unit) -> void:
	if source == null:
		return
	var sid := source.get_instance_id()
	if _buff_sources.has(sid):
		_buff_sources.erase(sid)
		_recalc_buffed_damage()

func _spawn_buff_sprite() -> void:
	if _buff_sprite != null and is_instance_valid(_buff_sprite):
		return
	var tex: Texture2D = load("res://assets/fx/buff_sword_evil.webp")
	if tex == null:
		return
	_buff_sprite = Sprite2D.new()
	_buff_sprite.texture = tex
	_buff_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_buff_sprite.scale = Vector2.ONE * 0.5  # engine draws textures at half px size
	_buff_sprite.position = Vector2(0.0, -tex.get_height() * 0.25)
	add_child(_buff_sprite)
	var top := -(height * body_scale + 10.0)
	var tw := _buff_sprite.create_tween()
	tw.tween_property(_buff_sprite, "position:y", top, 0.65) \
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)  # InterpAction.Fall
	tw.parallel().tween_property(_buff_sprite, "scale", Vector2.ONE, 0.325) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(_buff_sprite, "scale", Vector2.ONE * 0.5, 0.325) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	var pulse := _buff_sprite.create_tween()
	pulse.set_loops()
	pulse.tween_property(_buff_sprite, "scale", Vector2.ONE * 0.625, 0.325) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	pulse.tween_property(_buff_sprite, "scale", Vector2.ONE * 0.375, 0.325) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_sync_debuff_icons()

func _debuff_icon_y() -> float:
	var head_top := (-104.0 * body_scale - BOOK_LIFT) if unit_type == "flying_book" else (-height * body_scale)
	var y := head_top - 14.0
	if _buff_sprite != null and is_instance_valid(_buff_sprite):
		y -= 18.0
	return y

func _make_debuff_sprite(tex: Texture2D, target_pos: Vector2, base_scale: float) -> Sprite2D:
	var spr := Sprite2D.new()
	spr.texture = tex
	spr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	spr.z_index = 4
	spr.scale = Vector2.ONE * base_scale
	spr.position = target_pos
	add_child(spr)
	if is_inside_tree():
		spr.position = target_pos + Vector2(0.0, 8.0)
		spr.scale = Vector2.ONE * (base_scale * 0.5)
		var intro := spr.create_tween()
		intro.tween_property(spr, "position:y", target_pos.y, 0.24) \
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
		intro.parallel().tween_property(spr, "scale", Vector2.ONE * (base_scale * 1.15), 0.16) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		intro.tween_property(spr, "scale", Vector2.ONE * base_scale, 0.14) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		var pulse := spr.create_tween()
		pulse.set_loops()
		pulse.tween_property(spr, "scale", Vector2.ONE * (base_scale * 1.12), 0.42) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		pulse.tween_property(spr, "scale", Vector2.ONE * (base_scale * 0.90), 0.42) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	return spr

func _dismiss_debuff_sprite(spr: Sprite2D) -> void:
	if spr == null or not is_instance_valid(spr):
		return
	if is_inside_tree():
		var tw := spr.create_tween()
		tw.tween_property(spr, "scale", Vector2.ZERO, 0.22)
		tw.tween_callback(spr.queue_free)
	else:
		spr.queue_free()

func clear_debuff_icons() -> void:
	if _debuff_vuln_sprite != null:
		if is_instance_valid(_debuff_vuln_sprite):
			_debuff_vuln_sprite.queue_free()
		_debuff_vuln_sprite = null

func _sync_debuff_icons() -> void:
	## Overhead status badge on enemies (styled like flute/drummer _buff_sprite):
	## displays vuln_icon.webp for Vulnerability ONLY; Slow/Freeze use pure body color tint with no overhead icon.
	if team != Team.ENEMY or state == State.DEAD or vortex_taken or is_gate or is_prop:
		clear_debuff_icons()
		return
	var show_vuln := vuln_left > 0.0 and vuln_pct > 0.0
	var y := _debuff_icon_y()
	if show_vuln:
		if _debuff_vuln_tex == null and ResourceLoader.exists("res://assets/ui/menu/vuln_icon.webp"):
			_debuff_vuln_tex = load("res://assets/ui/menu/vuln_icon.webp")
		if _debuff_vuln_tex != null:
			if _debuff_vuln_sprite == null or not is_instance_valid(_debuff_vuln_sprite):
				_debuff_vuln_sprite = _make_debuff_sprite(_debuff_vuln_tex, Vector2(0.0, y), 0.56)
			else:
				_debuff_vuln_sprite.position = Vector2(0.0, y)
			_debuff_vuln_sprite.modulate = Color(1.0, 0.96, 0.88, 1.0)
	elif _debuff_vuln_sprite != null:
		var s2 := _debuff_vuln_sprite
		_debuff_vuln_sprite = null
		_dismiss_debuff_sprite(s2)

func _attack() -> float:
	var clip := &"attack_a"
	if _active_melee:
		# ash.glb: attack_b = forward Iron Fist punch, attack_c = overhead top-down Chainsaw slash
		clip = &"attack_c" if melee_weapon_name == "chainsaw" else &"attack_b"
	elif not is_hero:
		if _has_clip("attack_a") and _has_clip("attack_b"):
			clip = &"attack_b" if randi() % 2 == 0 else &"attack_a"
	_attack_anim_pending = _play_clip_len(clip, true)
	var ssnd: Variant = DB.get_stat("weapons",
		melee_weapon_name if _active_melee else weapon_name, "on_animation_start_sound", level)
	if ssnd != null and str(ssnd) != "":
		main.play_uri_list(str(ssnd))
	var strike_t := _strike_delay(clip)
	var strike := {"t": strike_t, "clip": clip, "melee": _active_melee,
		"ranged": not _active_melee and ammo_name != "", "target": target,
		# where the enemy stood at swing start -- a late release still flies to this spot
		"target_pos": target.position if target != null else Vector2.ZERO}
	if strike_t <= 0.0:
		_deliver_strike(strike)
	else:
		_strikes_pending.append(strike)
	# Original PartWeapon cadence: reload_delay counts from the strike/fire keyframe and never cuts off the active attack clip.
	var reload := melee_interval if _active_melee else attack_interval
	return maxf(_attack_anim_pending, strike_t + reload)

func _deliver_strike(s: Dictionary) -> void:
	## the target can be corpse-freed mid-swing: resolve through a Variant first -- binding a freed instance to a typed Unit var is a runtime error
	var tv: Variant = s["target"]
	var t: Unit = tv if is_instance_valid(tv) and tv is Unit else null
	if is_hero and s["melee"]:
		# Original Payload PartWeapon rule (Item 5): once a melee swing is committed, do not whiff if teammates push the target slightly out of melee_range mid-swing.
		if t == null or t.state == State.DEAD or t.vortex_taken:
			return
	if is_catapult and t != null and t.position.x < position.x:
		return
	if s["ranged"]:
		# the projectile aims at the CAPTURED strike position (fixed at spawn); a vanished patient takes the heal shot with him
		var tp: Vector2 = s.get("target_pos", Vector2.ZERO)
		if t != null:
			main.spawn_projectile(self, t, tp)
		elif tp != Vector2.ZERO and not is_healer:
			main.spawn_projectile(self, null, tp)
		else:
			return
		if is_hero:
			var rsnd: Variant = DB.get_stat("weapons", weapon_name,
				"on_deal_damage_sound", level)
			if rsnd != null and str(rsnd) != "":
				main.play_uri_list(str(rsnd), "boomstick_hit")
			else:
				main.play_sfx("boomstick_hit", -3.0)
		return
	if t == null:
		return  # target gone mid-swing: a dead ref fizzles the attack
	if s["melee"]:
		var m_flame := _stat_f("weapons", "flame_dps", level, 0.0, melee_weapon_name)
		var m_slow := GameState.ash_slow_pct(level) if is_hero else 0.0
		var m_slow_dur := GameState.ash_slow_duration(level) if m_slow > 0.0 else 0.0
		t.take_damage(melee_damage, self, melee_knockback, true, m_flame, melee_weapon_name == "iron_fist")
		if m_slow > 0.0 and t.team == Team.ENEMY:
			t.apply_slow(m_slow, m_slow_dur)
		if melee_splash > 0.0:
			main.splash_damage(t.position.x, melee_splash, melee_damage, self, t, m_flame, m_slow, m_slow_dur)
		# the invented keys below stay as fallback for weapons with no data field
		var dsnd: Variant = DB.get_stat("weapons", melee_weapon_name,
			"on_deal_damage_sound", level)
		if melee_weapon_name == "iron_fist":
			var pick: String = main._pick_even("iron_impact", ["fx_generic_hit_1", "fx_generic_hit_2", "fx_generic_hit_3", "fx_generic_hit_4"])
			main.play_priority(pick, "impact_" + str(pick))
		elif dsnd != null and str(dsnd) != "":
			main.play_uri_list(str(dsnd), "chainsaw_hit_" if melee_weapon_name == "chainsaw" else "fx_generic_hit_")
		elif melee_weapon_name == "chainsaw":
			main.play_sfx_like("chainsaw_hit_", -3.0)
		else:
			main.play_sfx_like("fx_generic_hit_", -3.0)
		return
	var w_slow := GameState.ash_slow_pct(level) if is_hero else 0.0
	var w_slow_dur := GameState.ash_slow_duration(level) if w_slow > 0.0 else 0.0
	var dealt_dmg := _effective_outgoing_damage(attack_damage)
	t.take_damage(dealt_dmg, self, weapon_knockback, true, weapon_flame_dps)
	if w_slow > 0.0 and t.team == Team.ENEMY:
		t.apply_slow(w_slow, w_slow_dur)
	var u_vuln_pct := 0.0
	var u_vuln_dur := 0.0
	if team == Team.ALLY and unit_type in ["spearman", "horseman"] and GameState.FEATURE_DLC_VULNERABILITY and GameState.dlc_upgrades_unlocked() and t.team == Team.ENEMY:
		var v_lvl := level
		u_vuln_pct = GameState.unit_vuln_pct(unit_type, v_lvl)
		if u_vuln_pct > 0.0:
			u_vuln_dur = 4.0
			t.apply_vulnerability(u_vuln_pct, u_vuln_dur, false)
	if splash_range > 0.0:
		main.splash_damage(t.position.x, splash_range, dealt_dmg, self, t, weapon_flame_dps, w_slow, w_slow_dur, false, u_vuln_pct, u_vuln_dur, false)
	if team == Team.ALLY and unit_type == "henry" and GameState.FEATURE_HENRY_LIFESTEAL and GameState.dlc_upgrades_unlocked():
		var ls_pct := GameState.henry_lifesteal_pct(level)
		if ls_pct > 0.0 and attack_damage > 0 and state != State.DEAD:
			var ls_heal := maxi(int(round(float(attack_damage) * ls_pct)), 1)
			var hp_before := health
			heal(ls_heal)
			if health > hp_before and main != null and main.allow_fx("henry_ls_" + str(get_instance_id()), 650):
				main.spawn_sign(self, "res://assets/fx/heal_effect.webp", 1.0)
	elif team == Team.ENEMY and unit_type == "evil_sheila" and sheila_lifesteal_pct > 0.0 and GameState.FEATURE_DLC_SHEILA_LIFESTEAL:
		if dealt_dmg > 0 and state != State.DEAD:
			var s_heal := maxi(int(round(float(dealt_dmg) * sheila_lifesteal_pct)), 1)
			var hp_before_s := health
			heal(s_heal)
			if health > hp_before_s and main != null and main.allow_fx("sheila_ls_" + str(get_instance_id()), 750):
				main.spawn_sign(self, "res://assets/fx/heal_effect.webp", 1.0)
	var wsnd: Variant = DB.get_stat("weapons", weapon_name, "on_deal_damage_sound", level)
	if wsnd != null and str(wsnd) != "":
		main.play_uri_list(str(wsnd), "boomstick_hit" if is_hero else "fx_generic_hit_")
	elif is_hero:
		main.play_sfx("boomstick_hit", -3.0)
	if is_hero:
		var mp: Vector2 = main._muzzle_pos(self)
		main._spawn_muzzle_flash(mp)
		main._spawn_smoke_puff(mp)

func _cancel_strike() -> void:
	_strikes_pending.clear()
	_attack_anim_pending = 0.0

func _glb_stem() -> String:
	if actor3d != null:
		return actor3d.glb_stem
	return GrannyActor3D.glb_stem_for_model(str(DB.entry("units", unit_type).get("model", "")))

func _strike_delay(clip: StringName) -> float:
	var stem := _glb_stem()
	var per_model: Dictionary = STRIKE_TIMES.get(stem, STRIKE_TIMES.get(stem.split("__")[0], {}))
	var v: Variant = per_model.get(str(clip))
	return float(v) if v != null else 0.0

func apply_knockback(distance: float, time := 0.0) -> void:
	## Every displacement uses the same travel and time. A zero-distance hold keeps its own duration.
	if state == State.DEAD or not can_be_knocked_back or is_gate \
			or is_wall_archer or is_catapult:
		return
	_cancel_strike()
	if (team == Team.ENEMY and unit_type == "witch") or (is_healer and GameState.original_wiseman_heal):
		target = null  # Retail KnockbackOrder clears PartOrders so Witch/Original Healer re-acquires frontmost target after landing.
		_orig_heal_moving = false
	var t := time
	if distance != 0.0:
		distance = signf(distance) * PUSH_RANGE
		t = PUSH_SECONDS
	stumble_time = t if distance != 0.0 else maxf(stumble_time, t)
	if distance == 0.0:
		return
	var dest_x := clampf(position.x + distance, main.ally_spawn_x, main.enemy_spawn_x)
	if is_hero:
		dest_x = clampf(position.x + distance, main.ash_left_limit(), main.human_path[-1].x)
	knock_dest_x = dest_x
	knock_dest_y = -main.ground_y(dest_x) + lane_offset
	knock_vx = (dest_x - position.x) / t
	knock_vy = (knock_dest_y - position.y) / t - 250.0 * t  # Godot y-down launch
	knock_flying = true

func play_cast_anim() -> void:
	_cancel_strike()  # Original CastOrder clears existing orders before casting
	_attack_anim_pending = _play_clip_len(_clip_or_fallback(["cast", "attack_a"]), true)

func begin_spell_cast() -> void:
	## Stand still facing right, raise & lower hand through the full "cast" clip before Ash can move again.
	cast_locking = true
	is_moving = false
	facing = 1.0
	_sync_facing()
	_cancel_strike()
	_attack_anim_pending = _play_clip_len(_clip_or_fallback(["cast", "attack_a"]), true)

func _sync_facing() -> void:
	var flip := facing * _authored_facing < 0.0
	if anim != null:
		anim.flip_h = flip
	elif actor3d != null:
		actor3d.set_facing_flip(flip)

func begin_super_boomstick() -> void:
	super_aiming = true
	super_fired = false
	is_moving = false
	facing = 1.0
	_sync_facing()
	_cancel_strike()  # Original CastOrder (super_boomstick_blast) clears pending normal shot before attack_a
	_attack_anim_pending = _play_clip_len(&"attack_a", true)

var _necktie: Node = null  # the live tie prop (Sprite3D on bone_tie / 2D fallback)
var _necktie_tween: Tween = null

func prepare_necktie() -> void:
	if _necktie != null and is_instance_valid(_necktie):
		return
	var tex: Texture2D = load("res://assets/items/necktie.webp")
	if tex == null:
		return
	if actor3d != null:
		_necktie = actor3d.attach_sprite_to_bone("bone_tie", tex, 2.0,
			0.5 * (480.0 / 1024.0))
	if _necktie == null:
		var spr := Sprite2D.new()
		spr.texture = tex
		spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		spr.scale = Vector2.ONE * 0.5 * (480.0 / 1024.0) * body_scale
		spr.position = Vector2(0.0, -height * body_scale * 0.62)
		add_child(spr)
		_necktie = spr
	_necktie.visible = false
	_necktie.modulate.a = 0.0

func show_necktie() -> void:
	prepare_necktie()
	if _necktie == null or not is_instance_valid(_necktie):
		return
	if _necktie_tween != null and _necktie_tween.is_valid():
		_necktie_tween.kill()
	_necktie.visible = true
	_necktie.modulate.a = 0.0
	var tw := _necktie.create_tween()
	_necktie_tween = tw
	tw.tween_property(_necktie, "modulate:a", 1.0, 0.25)
	tw.tween_interval(2.25)
	tw.tween_property(_necktie, "modulate:a", 0.0, 0.5)
	tw.tween_callback(func() -> void:
		if _necktie != null and is_instance_valid(_necktie):
			_necktie.visible = false)

func _drop_necktie() -> void:
	if _necktie_tween != null and _necktie_tween.is_valid():
		_necktie_tween.kill()
	_necktie_tween = null
	if _necktie == null or not is_instance_valid(_necktie):
		_necktie = null
		return
	# a 3D tie rides its own BoneAttachment3D — free the attachment with it
	var parent := _necktie.get_parent()
	_necktie.queue_free()
	_necktie = null
	if parent is BoneAttachment3D:
		parent.queue_free()

func _trigger_ash_damage_texture_flash() -> void:
	## Retail objects/custom/ash.luc:123-135: 4-step texture swap at 0.0s / 0.1s / 0.2s / 0.3s.
	if actor3d == null or not is_instance_valid(actor3d) \
			or _orig_body_tex == null or _damage_body_tex == null:
		return
	if _damage_tex_tween != null and _damage_tex_tween.is_valid():
		_damage_tex_tween.kill()
	actor3d.set_body_texture(_damage_body_tex)
	_damage_tex_tween = create_tween()
	_damage_tex_tween.tween_interval(0.1)
	_damage_tex_tween.tween_callback(func() -> void:
		if actor3d != null and is_instance_valid(actor3d):
			actor3d.set_body_texture(_orig_body_tex))
	_damage_tex_tween.tween_interval(0.1)
	_damage_tex_tween.tween_callback(func() -> void:
		if actor3d != null and is_instance_valid(actor3d) and state != State.DEAD:
			actor3d.set_body_texture(_damage_body_tex))
	_damage_tex_tween.tween_interval(0.1)
	_damage_tex_tween.tween_callback(func() -> void:
		if actor3d != null and is_instance_valid(actor3d):
			actor3d.set_body_texture(_orig_body_tex))

func _restore_ash_body_texture() -> void:
	## Retail objects/custom/ash.luc:264-267: restore original texture immediately on death.
	if _damage_tex_tween != null and _damage_tex_tween.is_valid():
		_damage_tex_tween.kill()
		_damage_tex_tween = null
	if actor3d != null and is_instance_valid(actor3d) and _orig_body_tex != null:
		actor3d.set_body_texture(_orig_body_tex)

func _effective_outgoing_damage(raw_dmg: int) -> int:
	if boss_chill_left > 0.0 and raw_dmg > 0:
		return maxi(int(round(float(raw_dmg) * 0.5)), 1)
	return raw_dmg

func _refresh_slow_state() -> void:
	var a_pct := _slow_ash_pct if _slow_ash_left > 0.0 else 0.0
	var t_pct := _slow_tower_pct if _slow_tower_left > 0.0 else 0.0
	var c_pct := _slow_cart_pct if _slow_cart_left > 0.0 else 0.0
	# Ash, Wall Archer, and Deathcoaster slows strictly never stack — highest active slow wins.
	slow_pct = maxf(maxf(a_pct, t_pct), c_pct)
	slow_left = maxf(maxf(_slow_ash_left, _slow_tower_left), _slow_cart_left)

func _refresh_vuln_state() -> void:
	var sp := _vuln_spell_pct if _vuln_spell_left > 0.0 else 0.0
	var un := _vuln_unit_pct if _vuln_unit_left > 0.0 else 0.0
	# Vulnerability sources (Arrow Volley, Horseman, Spearman) never stack — strongest active debuff wins.
	vuln_pct = maxf(sp, un)
	vuln_left = maxf(_vuln_spell_left, _vuln_unit_left)

func _move_speed() -> float:
	if slow_left > 0.0 and slow_pct > 0.0:
		return speed * (1.0 - slow_pct)
	return speed

func _attack_speed_mult() -> float:
	## Evil Ash & Evil Sheila ignore basic Ash/Tower attack-speed slow, but Super Boomstick frost-chill cuts their attack speed by 50%.
	if unit_type in ["evil_ash", "evil_sheila"]:
		return 0.5 if boss_chill_left > 0.0 else 1.0
	if slow_left > 0.0 and slow_pct > 0.0:
		return clampf(1.0 - slow_pct, 0.25, 1.0)
	return 1.0

func _sync_slow_anim_scale() -> void:
	var sc := 0.0 if freeze_left > 0.0 else _attack_speed_mult()
	if actor3d != null:
		actor3d.set_anim_speed_scale(sc)
	if anim != null:
		anim.speed_scale = sc

func _base_visual_tint() -> Color:
	if freeze_left > 0.0:
		# Crisp glacial ice-cyan tint while frozen solid by DLC Super Boomstick Lv 11-15 (strictly clamped <= 1.0).
		return Color(base_tint.r * 0.48, base_tint.g * 0.84, minf(base_tint.b * 1.0, 1.0), base_tint.a)
	if boss_chill_left > 0.0:
		# Frosted cyan-blue tint on bosses hit by DLC Super Boomstick (-50% dmg & atk speed).
		return Color(base_tint.r * 0.56, base_tint.g * 0.78, minf(base_tint.b * 1.0, 1.0), base_tint.a)
	if slow_left > 0.0 and slow_pct > 0.0:
		# Magic-Words-style cool blue tint while slowed by DLC Ash Lv 11-20 or Wall Archers Lv 9-12.
		return Color(base_tint.r * 0.65, base_tint.g * 0.74, base_tint.b * 1.0, base_tint.a)
	return base_tint

func apply_freeze(duration: float) -> void:
	if state == State.DEAD or vortex_taken or is_gate or is_prop or is_wall_archer or is_catapult:
		return
	if duration <= 0.0:
		return
	# Bosses (Evil Ash & Evil Sheila) CANNOT be frozen; instead they suffer -50% outgoing damage & -50% attack speed for half duration.
	if unit_type in ["evil_ash", "evil_sheila"]:
		boss_chill_left = maxf(boss_chill_left, duration * 0.5)
		_sync_slow_anim_scale()
		_sync_debuff_icons()
		if _flash_time <= 0.0 and burn_left <= 0.0:
			modulate = _base_visual_tint()
		queue_redraw()
		return
	freeze_left = maxf(freeze_left, duration)
	_cancel_strike()
	_sync_slow_anim_scale()
	_sync_debuff_icons()
	if _flash_time <= 0.0 and burn_left <= 0.0:
		modulate = _base_visual_tint()
	queue_redraw()

func apply_slow(pct: float, duration: float, from_tower := false, from_cart := false) -> void:
	if state == State.DEAD or vortex_taken or is_gate or is_prop or is_wall_archer or is_catapult:
		return
	if pct <= 0.0 or duration <= 0.0:
		return
	var clamped := clampf(pct, 0.0, 0.75)
	if from_cart:
		_slow_cart_pct = maxf(_slow_cart_pct, clamped)
		_slow_cart_left = maxf(_slow_cart_left, duration)
	elif from_tower:
		_slow_tower_pct = maxf(_slow_tower_pct, clamped)
		_slow_tower_left = maxf(_slow_tower_left, duration)
	else:
		_slow_ash_pct = maxf(_slow_ash_pct, clamped)
		_slow_ash_left = maxf(_slow_ash_left, duration)
	_refresh_slow_state()
	_sync_slow_anim_scale()
	_sync_debuff_icons()
	if _flash_time <= 0.0 and burn_left <= 0.0:
		modulate = _base_visual_tint()

func apply_vulnerability(pct: float, duration: float, from_spell := false) -> void:
	if state == State.DEAD or vortex_taken or is_gate or is_prop or is_wall_archer or is_catapult:
		return
	if pct <= 0.0 or duration <= 0.0:
		return
	var clamped := clampf(pct, 0.0, 1.0)
	if from_spell:
		_vuln_spell_pct = maxf(_vuln_spell_pct, clamped)
		_vuln_spell_left = maxf(_vuln_spell_left, duration)
	else:
		if clamped >= _vuln_unit_pct - 0.0001 or _vuln_unit_left <= 0.0:
			_vuln_unit_pct = clamped
			_vuln_unit_left = maxf(_vuln_unit_left, duration)
	_refresh_vuln_state()
	_sync_debuff_icons()
	queue_redraw()

func take_damage(amount: int, source, knockback_mult := 0.0, fx := true,
		flame_dps := 0.0, _iron_direct := false, is_reflect := false,
		use_payload_kb := false) -> void:
	## `source` deliberately untyped: a corpse-freed igniter bound to a typed Unit param is itself a runtime error; flame_dps rides every packet
	if state == State.DEAD or vortex_taken:
		return
	# wall defenses and props carry health=nil -- untargetable/undamageable
	if is_wall_archer or is_catapult or is_prop:
		return
	last_hit_by = source if source != null and is_instance_valid(source) else null
	if fx:
		var tds: Variant = DB.get_stat("units", unit_type, "on_take_damage_sound", level)
		if tds != null and str(tds) != "":
			main.play_uri_list(str(tds))
	# DLC Armored Guard (5%..50%) and Swordsman (3%..30%) damage reduction (also inherited by Magic Words summons).
	if amount > 0 and team == Team.ALLY and unit_type in ["armored_guard", "swordsman"] and GameState.dlc_upgrades_unlocked():
		var dr_lvl := level
		var dr_pct := GameState.unit_dr_pct(unit_type, dr_lvl)
		if dr_pct > 0.0:
			amount = maxi(int(round(float(amount) * (1.0 - dr_pct))), 1)
	# DLC Vulnerability (Arrow Volley up to +60%, Horseman up to +30%, Spearman up to +12%; non-stacking max wins).
	if amount > 0 and team == Team.ENEMY and vuln_left > 0.0 and vuln_pct > 0.0:
		amount = maxi(int(round(float(amount) * (1.0 + vuln_pct))), 1)
	health -= float(amount)
	if amount > 0:
		_hp_display = 1.5
	if FEATURE_ASH_DAMAGE_TEXTURE_FLASH and is_hero and actor3d != null and _damage_body_tex != null:
		if amount > 0:
			_trigger_ash_damage_texture_flash()
	elif fx:
		_flash_time = 0.25
	if flame_dps > 0.0:
		ignite(flame_dps, source if source != null and is_instance_valid(source) else null)
	# DLC Arthur Lv 11-15 damage reflection (7%..35%): reflect incoming enemy attack damage back to the attacker.
	if not is_reflect and amount > 0 and team == Team.ALLY and unit_type == "arthur" and GameState.dlc_upgrades_unlocked():
		var ref_pct := GameState.arthur_reflect_pct(level)
		if ref_pct > 0.0 and source != null and is_instance_valid(source) and source is Unit:
			var attacker := source as Unit
			if attacker.team == Team.ENEMY and attacker.state != State.DEAD and not attacker.vortex_taken \
					and not attacker.is_prop and not attacker.is_gate:
				var ref_dmg := maxi(int(round(float(amount) * ref_pct)), 1)
				attacker.take_damage(ref_dmg, self, 0.0, false, 0.0, false, true)
	# Knockback: default OFF uses modern heavy-only knockback for melee/other hits, EXCEPT catapult ammo
	# (use_payload_kb = true) which always follows 2011 Payload parity (rocks/flaming_rocks kb=5, volley_rocks kb=1).
	# When optional Original Knockback is enabled in Game Settings, all hits use the exact 2011 Payload
	# PartHealth::takeDamage formula: chance = (amount * eff_kb) / max_health (allies pushed left, enemies right).
	if GameState.original_knockback or use_payload_kb:
		if not is_reflect and amount > 0 and can_be_knocked_back and not is_gate \
				and not is_wall_archer and not is_catapult and not is_hero \
				and stumble_time <= 0.0 and max_health > 0.0:
			var eff_kb := 1.0 if knockback_mult < 0.0 else knockback_mult
			if eff_kb > 0.0:
				var kb_chance := (float(amount) * eff_kb) / max_health
				if randf() < kb_chance:
					var kb_dir := 1.0 if team == Team.ENEMY else -1.0
					apply_knockback(kb_dir * PUSH_RANGE, PUSH_SECONDS)
	elif team == Team.ENEMY and knockback_mult >= 10.0 and can_be_knocked_back and not is_gate \
			and not is_wall_archer and not is_catapult and not is_hero:
		# Enemies always advance right-to-left toward the castle; knockback must always push them
		# backward (+x, away from the gate), even when Ash overlaps or stands slightly past them.
		apply_knockback(PUSH_RANGE, PUSH_SECONDS)
	damaged.emit(self, amount)
	# enemies only, unconditionally -- the killing blow pops too; allies never pop
	if team == Team.ENEMY:
		_try_pop_off_equipment()
	queue_redraw()
	if health <= 0.0:
		die()

# The fall of the stronghold uses the same terminal state and animation as
# lethal damage, without inventing a hit, pain sound or damage flash for Ash.
func die() -> void:
	if state == State.DEAD:
		return
	# One final pass so low-HP Sword-boy / Torch-boy dying right after entering range still buffs peers within reach.
	if helper_kind in ["sword", "torch"] and main != null and not main.wave_over:
		_scan_helper_targets()
	health = 0.0
	_hp_display = 0.0
	state = State.DEAD
	super_aiming = false
	cast_locking = false
	_cancel_strike()  # the dying unit's orders clear — no pending strike lands
	_restore_ash_body_texture()
	burn_left = 0.0
	burn_dps = 0.0
	_burn_acc = 0.0
	_burn_tick_t = 0.0
	scorch_burn_left = 0.0
	scorch_burn_dps = 0.0
	_scorch_acc = 0.0
	_scorch_tick_t = 0.0
	if actor3d != null and is_instance_valid(actor3d):
		actor3d.mark_dying()
	clear_debuff_icons()
	modulate = base_tint  # clear any hit-flash tint before the fade
	queue_redraw()
	if anim != null and anim.has_meta("base_anim_scale"):
		anim.scale = anim.get_meta("base_anim_scale")
	_play_clip(_clip_or_fallback(["die"]))
	if _flame != null:
		_flame.queue_free()  # onDeath destroys the enflamed effect
		_flame = null
	died.emit(self)
	_start_corpse_fade()

func _start_corpse_fade() -> void:
	## the gate and Ash never fade -- their deaths ARE the defeat screen
	if is_gate or is_hero or is_prop:
		return
	var die_dur := _clip_len("die")
	var tw := create_tween()
	if unit_type == "flying_book":
		var duration := maxf(die_dur, 0.32)
		var art: Node2D = actor3d if actor3d != null else anim
		if art != null:
			tw.tween_property(art, "rotation", facing*0.24, duration).set_trans(Tween.TRANS_SINE)
			tw.parallel().tween_property(art, "position:y", art.position.y + 8.0, duration).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		else:
			tw.tween_interval(duration)
		tw.tween_property(self, "modulate:a", 0.0, 0.36).set_trans(Tween.TRANS_SINE)
		tw.tween_callback(func() -> void:
			corpse_destroyed.emit(self)
			queue_free())
		return
	tw.tween_interval(maxf(die_dur, 0.05))
	# Freeze 3D SubViewport updates once the death animation finishes so corpses cost zero GPU work.
	tw.tween_callback(func() -> void:
		if actor3d != null and is_instance_valid(actor3d):
			actor3d.set_render_active(false))
	var is_unique_unit: bool = bool(DB.entry("units", unit_type).get("unique", false))
	var unit_count: int = int(main.units_layer.get_child_count()) if (main != null and main.units_layer != null) else 0
	var swarm_crowd: bool = not is_unique_unit and unit_count > (24 if (OS.get_name() == "iOS" or OS.get_name() == "Android") else 36)
	var hold_t := 0.25 if swarm_crowd else (0.35 if OS.get_name() == "Windows" else CORPSE_HOLD)
	var fade_t := 0.25 if swarm_crowd else CORPSE_FADE
	tw.tween_interval(hold_t)
	tw.tween_property(self, "modulate:a", 0.0, fade_t)
	tw.tween_callback(func() -> void:
		corpse_destroyed.emit(self)
		queue_free())

# ------------------------------------------------ shield/helmet pop-off

func _try_pop_off_equipment() -> void:
	if equipped_slots.is_empty() or max_health <= 0.0:
		return
	var damage_percent := health / max_health
	if damage_percent < 0.666667 and equipped_slots.has("shield"):
		_pop_equipment("shield")
	if damage_percent < 0.333333 and equipped_slots.has("helmet"):
		_pop_equipment("helmet")

func _pop_equipment(slot: String) -> void:
	var info: Dictionary = equipped_slots.get(slot, {})
	equipped_slots.erase(slot)
	if slot == "shield" and _fire_shield != null:
		_fire_shield.queue_free()  # the animated fire-shield prop dies with the slot
		_fire_shield = null
	# read the bone world position BEFORE unequip_slot tears it down -- after, slot_world_pos always returns INF
	var pop_pos := position + Vector2(0.0, -height * body_scale * 0.6)
	if actor3d != null:
		var p := actor3d.slot_world_pos(slot)
		if p != Vector2.INF:
			pop_pos = p
		actor3d.unequip_slot(slot)
	elif slot == "helmet" and anim != null:
		_swap_to_headless()  # T42 twin bake — the popped skull leaves the body art
	print("[pop] %s L%d loses its %s at %.0f%% health" % [
		unit_type, level, slot, 100.0 * health / max_health])
	var tex: String = str(info.get("tex", ""))
	if tex == "" or not ResourceLoader.exists("res://assets/items/%s.webp" % tex):
		return  # nothing staged to draw — the slot is still spent
	main.spawn_popped_item(pop_pos, position.y, "res://assets/items/%s.webp" % tex,
		str(info.get("obj", "")), body_scale)

# ------------------------------------------------------------------ drawing

# the HUD's occupied top-left corner (canvas px); the gate bar skips drawing when its screen rect lands inside
const HUD_TOPLEFT_RECT := Rect2(0, 0, 255, 150)

# gate HP bar: 3 layered lifebar textures (opaque recess body, fill stripe, steel bevel) drawn left-anchored, centred on the cage
const GATE_BAR := Rect2(-50.0, -118.3, 50.0, 8.0)
const GATE_BAR_FILL_COLOR := Color(0.0, 0.7, 0.0)
var _gate_bar_tex: Texture2D
var _gate_bar_frame_tex: Texture2D

func _gate_bar_under_hud() -> bool:
	var xform := get_global_transform_with_canvas()
	var tl: Vector2 = xform * GATE_BAR.position
	var br: Vector2 = xform * (GATE_BAR.position + GATE_BAR.size)
	return Rect2(tl, br - tl).intersects(HUD_TOPLEFT_RECT)

func _draw() -> void:
	if vortex_taken:
		return
	if is_gate:
		if health > 0.0 and not _gate_bar_under_hud():
			var fw := (GATE_BAR.size.x - 4.0) * clampf(health / max_health, 0.0, 1.0)
			# dark recess body -> green fill stripe -> steel bevel frame
			if _gate_bar_tex == null:
				_gate_bar_tex = load("res://assets/ui/hud/ash_lifebar_back.webp")
				_gate_bar_frame_tex = load("res://assets/ui/hud/ash_lifebar.webp")
			if _gate_bar_tex != null:
				draw_texture_rect(_gate_bar_tex, GATE_BAR, false)
			draw_rect(Rect2(GATE_BAR.position.x + 2.0, GATE_BAR.position.y + 1.6,
				fw, 4.8), GATE_BAR_FILL_COLOR)
			if _gate_bar_frame_tex != null:
				draw_texture_rect(_gate_bar_frame_tex, GATE_BAR, false)
		return  # gate uses a Sprite2D child, no procedural body

	if (health < max_health or _hp_display > 0.0) and not is_hero and not is_prop and not is_wall_archer and not is_catapult and state != State.DEAD and not vortex_taken:
		var bw := 25.0
		var frac := clampf(health / maxf(max_health, 1.0), 0.0, 1.0)
		var top := -height * body_scale
		if unit_type == "flying_book":
			# Lower HP bar cleanly above both grey (0.9x) and red (1.1x) flying book models without colliding.
			top = -104.0 * body_scale - BOOK_LIFT
		var by := top - 3.0
		draw_rect(Rect2(-bw * 0.5, by, bw, 4.0), Color(0, 0, 0, 0.65))
		var col := Color(0, 0.7, 0) if team == Team.ALLY else Color.RED
		draw_rect(Rect2(-bw * 0.5, by, bw * frac, 4.0), col)

	if anim != null or actor3d != null:
		return  # real paper-doll body renders the figure

	var h := height * body_scale
	var w := h * 0.38
	var body := Color(0.35, 0.28, 0.2)
	var head := Color(0.82, 0.76, 0.65)
	if team == Team.ENEMY:
		body = Color(0.62, 0.66, 0.55)  # bone
		head = Color(0.9, 0.9, 0.8)
	if is_hero:
		body = Color(0.2, 0.3, 0.45)
		head = Color(0.8, 0.68, 0.55)

	var reach := w * (2.2 if _attack_anim_time > 0.0 else 0.9) * facing
	draw_line(Vector2(0, -h * 0.62), Vector2(reach, -h * 0.62), Color(0.25, 0.22, 0.18), 3.0)
	draw_rect(Rect2(-w * 0.5, -h * 0.62, w, h * 0.62), body)
	draw_rect(Rect2(-w * 0.42, -h * 0.28, w * 0.3, h * 0.28), body.darkened(0.25))
	draw_rect(Rect2(w * 0.12, -h * 0.28, w * 0.3, h * 0.28), body.darkened(0.25))
	draw_circle(Vector2(0, -h * 0.78), h * 0.16, head)
