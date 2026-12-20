extends Node2D
## Main game controller. Map space is y-up — _g() flips to Godot coords: Vector2(x, -y).

const CAMERA_HALF := 240.0  # half the 480x320 base viewport
const DEFAULT_ZOOM := 1.78

const IRON_BASE_RATE := 1.15
const MAX_GROUND_ARROWS := 40  # Cap persistent ground arrows to keep 100-wave/Insane battles lean.
const COIN_PICKUP_RANGE := 37.5  # ash.lua checkForCoins vacuum range
const COIN_DROP_TIME := 0.5
const COIN_PULSE_TIME := 5.0
const COIN_FADE_TIME := 0.5
const COIN_DROP_HEIGHT := 50.0
const IRON_PER_BAR := 2  # ash.lua checkForCoins: incrementIron(2) per bar
const NON_USER_TARGETED_SPELL_OFFSET := 120.0  # globals.non_user_targeted_spell_offset
const EFFECT_TEXEL := 480.0 / 1024.0  # assets.lua ratio: texture px -> world units for effect sprites

# World draw widths: authored px * EFFECT_TEXEL for every entry except "arrow" (already world units).
const AMMO_WORLD_WIDTH := {
	"arrow": 52.5,
	"flaming_arrow": 128.0 * EFFECT_TEXEL,
	"bolt": 128.0 * EFFECT_TEXEL,
	"rock": 64.0 * EFFECT_TEXEL,
	"flaming_rock": 64.0 * EFFECT_TEXEL,
	"heal_shot": 128.0 * EFFECT_TEXEL,
	"blur_flaming_arrow": 512.0 * EFFECT_TEXEL,
	"blur_rock": 182.0 * EFFECT_TEXEL,
	"blur_flaming_rock": 182.0 * EFFECT_TEXEL,
}


# original-camera z ordering, roughly: bg -450, gate -400, units 0, fg +400
const Z_BG := -20
const Z_FG := 10

# Authored centers, already in _g() output space (Godot coords: mapdata (x, y) -> (x, -y)).
const BACKWALL_MASK_CENTERS := {
	"backwall_mask_01": Vector2(431.50, -364.75),
	"backwall_mask_02": Vector2(806.75, -252.00),
	"backwall_mask_03": Vector2(1013.75, -272.50),
}

# Matched (displaced from raw mapdata) centers, in _g() output space; keys are the tex.get_file() leaves.
const FG_MASK_CENTERS := {
	# These five RIDE bg_part1_bottom — a seat change must move them by the same delta or the stairs tear.
	"wall_mask_01": Vector2(858.50, -104.25),
	"wall_mask_02": Vector2(760.43, -143.00),
	"wall_mask_03": Vector2(614.68, -160.00),
	"wall_mask_04": Vector2(459.68, -178.75),
	"wall_mask_05": Vector2(162.43, -204.00),
	"front_gate_mask": Vector2(1896.10, -120.50),
}

# ENGINE FALLBACK for data/torch_overrides.json — ranks are the x-sorted 1-16 numbering; edit the JSON, never this.
const _TORCH_SHIPPED := {
	1: {"enabled": false, "offset": Vector2(-26.83, 1.16), "scale": 1.6},   # gate sconce L
	2: {"enabled": false, "offset": Vector2(-22.77, 3.84), "scale": 1.5},   # gate sconce R
	3: {"enabled": false, "offset": Vector2(0.28, 0.45), "scale": 1.0},
	4: {"enabled": false, "offset": Vector2(6.55, -2.15), "scale": 1.0},    # deliberate +4 down (R11-04 §D)
	5: {"enabled": false, "offset": Vector2(25.67, 4.42), "scale": 1.4},    # bigger + lower
	6: {"enabled": false, "offset": Vector2(-10.0, 3.0), "scale": 1.25},    # user-directed, footage-neutral (§E)
	7: {"enabled": true, "offset": Vector2(-0.85, 0.27), "scale": 1.0},
	8: {"enabled": true, "offset": Vector2(3.35, 0.56), "scale": 1.0},
	9: {"enabled": true, "offset": Vector2(4.25, -1.73), "scale": 1.0},
	10: {"enabled": true, "offset": Vector2(9.88, -6.27), "scale": 1.0},
	11: {"enabled": true, "offset": Vector2(10.90, -1.70), "scale": 1.0},
	12: {"enabled": true, "offset": Vector2(12.54, -8.56), "scale": 1.0},
	13: {"enabled": true, "offset": Vector2(17.44, -7.14), "scale": 1.0},
	14: {"enabled": true, "offset": Vector2(19.85, -4.16), "scale": 1.0},
	15: {"enabled": false, "offset": Vector2(21.34, 4.54), "scale": 1.0},   # slide left, z unchanged (§F)
	16: {"enabled": false, "offset": Vector2(27.41, 8.61), "scale": 1.0},   # FOREGROUND torch (z Z_FG)
}

# Measured per post; the seat includes our glb's render-anchor offset — do NOT edit map.json.
const CATAPULT_RENDER := {
	1: {"scale": 0.95, "seat": Vector2(12.8, 67.4)},
	2: {"scale": 0.79, "seat": Vector2(22.7, 59.7)},
	3: {"scale": 1.05, "seat": Vector2(0.0, 72.5)},
}

var units_layer: Node2D
var fx_layer: Node2D
var camera: Camera2D
var hud: CanvasLayer
var menus: CanvasLayer
var pause_menu: PauseMenu

var ash: Unit
var _field_screen_x := 0.0
var _field_hold := false  # a play-field hold is steering Ash (slides over the HUD)
var _steering_touches := {} # Ordered by press. Releasing the newest restores the previous finger.
var _field_touch_idx := -1  # active touch finger index steering Ash on iOS/iPadOS multi-touch
var gate: Unit
var spawner: WaveSpawner
var tutorial: TutorialController  # TUT-01 waves 1-3 + smithy prompt (nil in sandbox)

# --- map data (from map.json) ---
var map_data := {}
var human_path: Array = []   # [x, y] in original coords, x ascending
var deadite_path: Array = []
var cam_path: Array = []
var cam_min_x := 0.0
var cam_max_x := 0.0
var ally_spawn_x := 62.0
var enemy_spawn_x := 1818.0
var world_rect := Rect2(-400, -800, 3400, 1000)
var wall_archer_posts: Array = []      # godot-space positions of the 6 wall posts
var wall_archer_post_z: Array = []     # compressed Lua z_index per post (same order)
var catapult_post_meta: Array = []     # {idx, pos, scale, z, zi} per catapult post (spawn_index order)
var smithy_post := Vector2.ZERO
var pit_x := 1394.37
var pit_overlay_sprite: Sprite2D = null
var pit_closed_sprite: Sprite2D = null
var pit_open_sprite: Sprite2D = null
var pit_bodies := 0                    # >0 while a victim is in flight (pit open)
var fixture_positions := {}            # type -> [godot positions] (click-to-buy)
var wall_archers: Array = []
var catapults: Array = []

var iron := 0.0
var iron_cap := 50
var iron_rate := IRON_BASE_RATE
# Per-wave only: start_wave re-derives it from the Castle Smithy level, so the purchase never persists.
var iron_level := 1
var enemies_spawned_alive := 0
var enemies_killed := 0
var wave_gold_collected := 0  # in-wave coin pickups (victory tally)
var wave_over := false
var wave_won := false
var wave_push_count := 0

# waves.json wave_51 IS the endless entry; start_wave re-pins saves parked past 51 to it.
const ENDLESS_WAVE := 51
var endless_mode := false
var endless: EndlessDirector = null

# unit_type -> remaining cooldown seconds on its summon button
var button_cooldowns := {}
var button_cooldown_max := {}
# spell_id -> remaining cooldown (the HUD shows up to two equipped spells)
var spell_cooldowns := {}
var spell_cooldown_max := {}
# Alive copies per "unique" ally type: the button stays locked while one lives and re-arms on death.
var _unique_alive := {}

# ids MUST match the spells.json keys — a silent mismatch never equips or casts
const SPELL_PRIORITY := ["arrow_volley", "super_boomstick_blast", "vortex",
	"magic_words", "catapults_spell", "deathcoaster_spell"]

# --- Ash's voice (ash.lua / maingame.lua) -----------------------------------
const ASH_KILL_LINES := [
	"objects_skills_ash_bye_bye", "objects_skills_ash_come_get_some",
	"objects_skills_ash_come_to_papa", "objects_skills_ash_groovy",
	"objects_skills_ash_howd_you_like_the_taste_of_that",
	"objects_skills_ash_shoelace", "objects_skills_ash_that_will_teach_you",
	"objects_skills_ash_thats_gotta_hurt",
	"objects_skills_ash_whats_that_you_got_on_your_face",
	"objects_skills_ash_who_wants_some", "objects_skills_ash_whos_next",
]
const ASH_KILL_COOLDOWN_MS := 3000  # ash.lua time_between_ash_sounds
const ASH_GRUNT_COOLDOWN_MS := 750  # ash.lua time_between_grunt_sounds
const ASH_WIN_LINES := [
	"objects_level_outros_ash_boomstick", "objects_level_outros_ash_buckle_up_bonehead",
	"objects_level_outros_ash_cry_to_mama", "objects_level_outros_ash_give_me_some_sugar_baby",
	"objects_level_outros_ash_guy_with_the_gun", "objects_level_outros_ash_hail_to_the_king_baby",
	"objects_level_outros_ash_names_ash_housewares",
	"objects_level_outros_ash_next_one_of_you_primates",
	"objects_level_outros_ash_pillow_talk", "objects_level_outros_ash_thats_right_shop_smart",
	"objects_level_outros_ash_hello_mr_fancy_pants", "objects_level_outros_ash_london_bridge",
]
const ASH_DEATH_LINES := [
	"objects_level_loose_ash_lousy_little",
	"objects_level_loose_wiseman_doomed_us_all",
	"objects_level_loose_wiseman_now_wilt_thou_quest",
]
var _ash_next_grunt_ms := 0
var _ash_next_kill_ms := 0

var _coins: Array = []
var _projectiles: Array = []
var _sfx_pool: Array = []
var _voice_pool: Array = []
var _boss_voice_player: AudioStreamPlayer = null
var _shuffle_bags := {}
var _sfx_meta := {}
var _sfx_streams := {}
var music_player: AudioStreamPlayer
var bridge_first_wave := false
var _impact_times := {}
var _cam_center_x := 0.0
var _cam_half_w := 0.0

func allow_fx(group: String, interval_ms: int) -> bool:
	var now := Time.get_ticks_msec()
	if now - int(_impact_times.get(group, -10000)) < interval_ms:
		return false
	_impact_times[group] = now
	return true

var _spawn_slots: Array = []
var _slot_i := 0
var _kb_running := false
var _shake := 0.0

# --- sandbox mode (--sandbox): art-comparison stage, no waves
var sandbox := false
var sandbox_types: Array = []
var sandbox_i := 0
var sandbox_level := 1
var sandbox_flip := 1.0
var sandbox_clip := ""        # "" -> natural state clips
var sandbox_clip_i := -1
var sandbox_units: Array = []
var _sandbox_label: Label

# --- graphical bg-piece editor (--bgeditor, sandbox boots only) ---
# bg_pieces entry: {leaf, spr, authored, kind, follow} — authored is the pre-override seat; follow shares a parent's offset.
var bg_pieces: Array = []
var _bg_overrides := {}
var _bg_clones: Array = []
var bg_editor: Node = null
# gameplay_anchors_overrides.json rows applied to the PATH ENDS in _load_map; missing file = the mapdata ends.
var _anchor_overrides := {}
# the RAW mapdata ends (original coords, y up) the anchor gizmos measure from
var _anchor_data_ends := {}

const SANDBOX_CLIPS := ["idle", "walk", "attack_a", "attack_b", "attack_c", "damage", "die", "win"]

var _battlefield: Node2D
var arrow_floor: Node2D
var _battlefield_built := false

func _ensure_battlefield_built() -> void:
	if _battlefield_built:
		return
	_battlefield_built = true
	_build_background()
	_build_fixtures()
	_build_lighting()
	# Restore exact scene-tree draw order: bg/fixtures -> battlefield (units_layer + arrow_floor) -> fx_layer
	# so equal-z ties (courtyard catapults vs wall_mask_03/04) resolve machine-first and never tear.
	if _battlefield != null and _battlefield.get_parent() == self:
		move_child(_battlefield, get_child_count() - 1)
	if fx_layer != null and fx_layer.get_parent() == self:
		move_child(fx_layer, get_child_count() - 1)
	_update_camera_zoom()

func _ready() -> void:
	# Create Music/SFX buses BEFORE applying saved mute states so persisted mutes take effect immediately.
	if AudioServer.get_bus_index("Music") < 0:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, "Music")
	if AudioServer.get_bus_index("SFX") < 0:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, "SFX")
	PauseMenu.apply_saved_audio()  # before any hint/flash reads the bus state
	PauseMenu.apply_boot_orientation()  # lock mobile default landscape (or saved portrait) before menus/loading build
	_load_map()

	# Mouse filter IGNORE — with the default STOP this backdrop swallowed every field tap above the castle art.
	var sky := ColorRect.new()
	sky.color = Color(0.02, 0.02, 0.03)
	sky.position = world_rect.position + Vector2(-400.0, -900.0)
	sky.size = world_rect.size + Vector2(800.0, 1800.0)
	sky.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sky.z_index = Z_BG - 10
	add_child(sky)

	_build_portrait_extensions()

	camera = Camera2D.new()
	camera.zoom = Vector2(DEFAULT_ZOOM, DEFAULT_ZOOM)
	camera.position = Vector2(cam_min_x, _g(0.0, _cam_y(cam_min_x)).y)
	add_child(camera)
	get_tree().set_auto_accept_quit(false)
	if get_viewport() != null:
		get_viewport().size_changed.connect(_update_camera_zoom)
	call_deferred("_update_camera_zoom")

	units_layer = Node2D.new()
	units_layer.y_sort_enabled = true
	_battlefield = Node2D.new()
	_battlefield.y_sort_enabled = true
	add_child(_battlefield)
	_battlefield.add_child(units_layer)
	arrow_floor = Node2D.new()
	arrow_floor.y_sort_enabled = true
	_battlefield.add_child(arrow_floor)
	units_layer.child_order_changed.connect(_dirty_teams)

	fx_layer = Node2D.new()
	add_child(fx_layer)

	_sfx_meta = DB.load_json("res://data/audio_manifest.json")
	if DisplayServer.get_name() == "headless" and (Dbg.args.has("smoke-test") or Dbg.args.has("keyprobe")):
		# Fast-forward tests have no audio device. Keep them from queuing real-time Ogg voices.
		_sfx_meta = {}
	if not _sfx_meta.is_empty():
		for i in 32:
			var pl := AudioStreamPlayer.new()
			pl.bus = "SFX"
			add_child(pl)
			_sfx_pool.append(pl)
		for i in 6:
			var vpl := AudioStreamPlayer.new()
			vpl.bus = "SFX"
			add_child(vpl)
			_voice_pool.append(vpl)
		_boss_voice_player = AudioStreamPlayer.new()
		_boss_voice_player.bus = "SFX"
		add_child(_boss_voice_player)
		music_player = AudioStreamPlayer.new()
		music_player.bus = "Music"
		music_player.volume_db = -10.0
		add_child(music_player)

	spawner = WaveSpawner.new()
	spawner.main = self
	spawner.all_spawned.connect(_on_all_spawned)
	add_child(spawner)

	hud = load("res://scripts/hud.gd").new()
	hud.main = self
	add_child(hud)

	menus = load("res://scripts/menus.gd").new()
	menus.main = self
	add_child(menus)

	# ESC pause menu
	pause_menu = PauseMenu.new()
	pause_menu.main = self  # restart/quit click sounds route through play_sfx
	add_child(pause_menu)
	pause_menu.sync_from_buses()
	pause_menu.display_settings_changed.connect(hud._update_safe_frame)
	pause_menu.display_settings_changed.connect(menus._update_safe_frame)
	pause_menu.display_settings_changed.connect(_update_camera_zoom)

	# Skipped in sandbox; the smoke harness skips wave 1 too — its hurt modal pauses the tree awaiting a hover no bot can give.
	if not Dbg.args.has("sandbox") and not \
			(Dbg.args.has("smoke-test") and GameState.current_wave == 1):
		tutorial = TutorialController.new()
		tutorial.main = self
		add_child(tutorial)

	_shuffle_slots()
	sandbox = Dbg.args.has("sandbox")
	if sandbox:
		_ensure_battlefield_built()
		_start_sandbox()
	elif menus.open_main_menu_on_boot():
		pass  # UI-01: defer heavy battlefield map/fixture textures until first wave start for fast mobile boot
	else:
		_ensure_battlefield_built()
		start_wave(GameState.current_wave)

# ------------------------------------------------------------------ map data

func _load_map() -> void:
	map_data = DB.load_json("res://data/map.json")
	human_path = _path_points(map_data.get("paths", {}).get("human_path", []))
	deadite_path = _path_points(map_data.get("paths", {}).get("deadite_path", []))
	cam_path = _path_points(map_data.get("camera_path", []))
	if human_path.is_empty():
		push_error("map.json missing human_path")
		human_path = [Vector2(62, 235), Vector2(1782, 114)]
	if cam_path.is_empty():
		cam_path = [Vector2(257, 282), Vector2(1755, 182)]
	cam_min_x = cam_path[0].x
	cam_max_x = cam_path[-1].x
	_apply_gameplay_anchor_overrides()
	ally_spawn_x = human_path[0].x
	enemy_spawn_x = deadite_path[-1].x if not deadite_path.is_empty() else 1818.0
	# deadite_path is stored left-to-right for interpolation; spawn from its right end
	deadite_path.sort_custom(func(a, b): return a.x < b.x)

func _apply_gameplay_anchor_overrides() -> void:
	## dx moves the path END itself so every reader follows; dy is NOT applied (walk/spawn y interpolates along the path).
	_anchor_data_ends = {}
	if not human_path.is_empty():
		_anchor_data_ends["ally_walk_end"] = Vector2(human_path[-1].x, human_path[-1].y)
		_anchor_data_ends["ally_spawn"] = Vector2(human_path[0].x, human_path[0].y)
	if not deadite_path.is_empty():
		_anchor_data_ends["enemy_spawn"] = Vector2(deadite_path[-1].x, deadite_path[-1].y)
	_anchor_overrides = {}
	var text := FileAccess.get_file_as_string("res://data/gameplay_anchors_overrides.json")
	var parsed: Variant = JSON.parse_string(text) if not text.is_empty() else null
	if parsed is Dictionary:
		_anchor_overrides = parsed
	elif not text.is_empty():
		push_warning("[anchors] gameplay_anchors_overrides.json unparsable — using the mapdata ends")
	var moved := {}
	if _anchor_overrides.has("ally_spawn") and not human_path.is_empty():
		# Applied before ally_spawn_x derives; keep the dragged end left of the next path point or interpolation degrades.
		human_path[0].x += float((_anchor_overrides["ally_spawn"] as Dictionary).get("dx", 0.0))
		moved["ally_spawn"] = human_path[0].x
	if _anchor_overrides.has("ally_walk_end") and not human_path.is_empty():
		human_path[-1].x += float((_anchor_overrides["ally_walk_end"] as Dictionary).get("dx", 0.0))
		moved["ally_walk_end"] = human_path[-1].x
	if _anchor_overrides.has("enemy_spawn") and not deadite_path.is_empty():
		deadite_path[-1].x += float((_anchor_overrides["enemy_spawn"] as Dictionary).get("dx", 0.0))
		moved["enemy_spawn"] = deadite_path[-1].x
	print("[anchors] walk/spawn ends: ally_spawn x=%.2f, ally_walk_end x=%.2f, enemy_spawn x=%.2f (%d override row(s) applied)" % [
		human_path[0].x, human_path[-1].x,
		deadite_path[-1].x if not deadite_path.is_empty() else 0.0, moved.size()])

func _register_anchor_gizmos() -> void:
	## Registered LAST so the handles grab on top of the door paint they sit on.
	for leaf: String in ["ally_walk_end", "enemy_spawn", "ally_spawn"]:
		var endv: Vector2 = _anchor_data_ends[leaf]
		var m := Node2D.new()
		m.position = _g(endv.x, endv.y)
		if _anchor_overrides.has(leaf):
			m.position.x += float((_anchor_overrides[leaf] as Dictionary).get("dx", 0.0))
		add_child(m)
		bg_pieces.append({"leaf": leaf, "spr": m, "authored": _g(endv.x, endv.y),
			"kind": "anchor", "follow": "", "size": Vector2(46.0, 46.0)})

func _path_points(raw: Array) -> Array:
	## [[x,y,z], ...] -> sorted Vector2 list (original coords, x ascending)
	var out: Array = []
	for p: Variant in raw:
		out.append(Vector2(float(p[0]), float(p[1])))
	out.sort_custom(func(a, b): return a.x < b.x)
	return out

func _g(x: float, y: float) -> Vector2:
	## original map space (y up) -> Godot space (y down)
	return Vector2(x, -y)

func _interp_path(path: Array, x: float) -> float:
	## piecewise-linear y(x) along a path in original coords
	if path.is_empty():
		return 0.0
	if x <= path[0].x:
		return path[0].y
	for i in range(1, path.size()):
		if x <= path[i].x:
			var t: float = (x - path[i - 1].x) / maxf(path[i].x - path[i - 1].x, 0.001)
			return lerpf(path[i - 1].y, path[i].y, t)
	return path[-1].y

func ground_y(x: float) -> float:
	## walkable ground line (original coords) — the human path IS the ground
	return _interp_path(human_path, x)

func _cam_y(x: float) -> float:
	return _interp_path(cam_path, clampf(x, cam_min_x, cam_max_x))

# ---------------------------------------------------------------- background

func _sprite(tex_name: String, center: Vector2, scale_v: Vector2, z: int, pixel := true) -> Sprite2D:
	var s := Sprite2D.new()
	s.texture = load("res://assets/map/%s" % tex_name)
	s.position = center
	s.scale = scale_v
	s.z_index = z
	if pixel:
		s.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(s)
	return s

func _piece(tex_name: String, center: Vector2, world_size: Vector2, z: int) -> Sprite2D:
	## sgx piece: texture is drawn at half its pixel size (world_size is pre-halved)
	var s := _sprite(tex_name, center, Vector2(1, 1), z)
	var ts: Vector2 = s.texture.get_size()
	if ts != Vector2.ZERO:
		s.scale = world_size / ts
	_register_piece(s, tex_name.get_basename(), "bg")
	return s

func _build_background() -> void:
	## Bg parts 1+2 decompose into piece sprites (sizes pre-halved, offsets relative to the part location).
	_apply_bg_overrides()
	_piece("bg_part1_bottom.jpg", Vector2(413.25, -112.36), Vector2(1024, 256), Z_BG)
	var sl := _sprite("bg_part1_bottom.jpg", Vector2(926.75, -112.36), Vector2(0.5, 0.5), Z_BG)
	sl.region_enabled = true
	sl.region_rect = Rect2(2043, 0, 5, 512)
		# The seam strip has no key of its own — it always shares bg_part1_bottom's offset.
	_register_piece(sl, "bg_part1_bottom_seam", "bg", "bg_part1_bottom")
	for part in [["bg_part1", 479.82, 240.36, ""],
			["bg_part2", 1439.5, 240.0, "bg_part2_bottom.jpg"]]:
		var loc := _g(part[1], part[2])
		if part[3] != "":
			_piece(part[3], loc + Vector2(0, 128.0), Vector2(1024, 256), Z_BG)
		_piece(part[0] + "_middle.webp", loc + Vector2(0, -32.0), Vector2(1024, 64), Z_BG)
		_piece(part[0] + "_middle_alpha.webp", loc + Vector2(0, -80.0), Vector2(1024, 32), Z_BG)
	var p1 := _g(479.82, 240.36)
	var p1_tl := _piece("bg_part1_topleft.webp", p1 + Vector2(-415.25, -176.0), Vector2(193.5, 160.0), Z_BG)
	# Smoothly feather the right-edge baked yellow torch halo in bg_part1_topleft.webp so it never forms a vertical cutoff line against the night sky.
	var tl_sh := Shader.new()
	tl_sh.code = """
shader_type canvas_item;
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float edge_fade = 1.0 - smoothstep(0.80, 0.99, UV.x);
	float is_halo = 1.0 - smoothstep(0.55, 0.85, c.a);
	c.a *= mix(1.0, edge_fade, is_halo);
	COLOR = c;
}
"""
	var tl_mat := ShaderMaterial.new()
	tl_mat.shader = tl_sh
	p1_tl.material = tl_mat
	_piece("bg_part1_topright_left.webp", p1 + Vector2(-80.0, -176.0), Vector2(69.0, 160.0), Z_BG)
	_piece("bg_part1_topright_middle.webp", p1 + Vector2(18.5, -176.0), Vector2(128.0, 160.0), Z_BG)
	_piece("bg_part1_topright_right.webp", p1 + Vector2(116.25, -176.0), Vector2(67.5, 160.0), Z_BG)
	var p2 := _g(1439.5, 240.0)
	_piece("bg_part2_top_left.webp", p2 + Vector2(-137.75, -113.0), Vector2(284.5, 34.0), Z_BG)
	_piece("bg_part2_top_middle.webp", p2 + Vector2(212.0, -104.0), Vector2(128.0, 16.0), Z_BG)
	_piece("bg_part2_top_right.webp", p2 + Vector2(394.0, -154.0), Vector2(208.0, 116.0), Z_BG)
	if map_data.has("textures"):
		var t3: Dictionary = map_data["textures"].get("texture://objects/world/bg_part3", {})
		if not t3.is_empty():
			_piece(str(t3["file"]), _g(2010.0, 240.0), Vector2(195.5, 512.0), Z_BG + 1)

	# One continuous west strip for all four layers. Last 40 texels blend into the originals.
	var west := Sprite2D.new()
	west.texture = preload("res://assets/map/west_wall.png")
	west.name = "WestWall"
	west.centered = false
	west.scale = Vector2.ONE * 0.5
	west.position = Vector2(-224.18, -496.36)
	west.z_index = Z_BG
	west.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	add_child(west)

func _apply_bg_overrides() -> void:
	## Missing/unparsable file = the shipped seats exactly (a typo can never break the map).
	_bg_overrides = {}
	_bg_clones = []
	var text := FileAccess.get_file_as_string("res://data/bg_piece_overrides.json")
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary and parsed.get("pieces") is Dictionary:
		_bg_overrides = parsed["pieces"]
		var cl: Variant = parsed.get("clones")
		if cl == null:
			pass  # optional key absent
		elif cl is Array:
			_bg_clones = cl
		else:
			push_warning("[bgeditor] bg_piece_overrides.json: \"clones\" must be an array — ignored")
	elif not text.is_empty():
		push_warning("[bgeditor] bg_piece_overrides.json unparsable — using zero offsets")
	print("[bgeditor] %d overrides applied" % _bg_overrides.size())

func _register_piece(spr: Sprite2D, leaf: String, kind: String, follow := "") -> Sprite2D:
	## Follower offsets are ADDITIVE: the parent's offset plus the piece's own residual.
	var off := Vector2.ZERO
	if follow != "" and _bg_overrides.has(follow):
		off += Vector2(float(_bg_overrides[follow].get("dx", 0.0)),
			float(_bg_overrides[follow].get("dy", 0.0)))
	if _bg_overrides.has(leaf):
		off += Vector2(float(_bg_overrides[leaf].get("dx", 0.0)),
			float(_bg_overrides[leaf].get("dy", 0.0)))
	var authored := spr.position
	spr.position += off
	var entry := {"leaf": leaf, "spr": spr, "authored": authored,
		"kind": kind, "follow": follow}
		# Riders hide later in _finish_bg_overrides — they register after this piece, so the flag alone cannot reach them.
	if _bg_overrides.has(leaf) \
			and bool((_bg_overrides[leaf] as Dictionary).get("deleted", false)):
		spr.visible = false
		entry["deleted"] = true
	bg_pieces.append(entry)
	return spr

func _register_clone(spr: Sprite2D, leaf: String, kind: String,
		source_leaf: String, authored: Vector2) -> void:
	## authored = the source's seat, so dx/dy is already baked into position — clones never re-apply overrides.
	bg_pieces.append({"leaf": leaf, "spr": spr, "authored": authored,
		"kind": kind, "follow": "", "clone": true, "source": source_leaf})

func _register_torch_clone(flame: AnimatedSprite2D, leaf: String, rank: int,
		anchor: Vector2) -> void:
	## authored = the source rank's anchor (the dx/dy is anchor-relative).
	bg_pieces.append({"leaf": leaf, "spr": flame, "authored": anchor,
		"kind": "torch", "follow": "", "anchor": anchor,
		"size": Vector2(32.0, 64.0), "glows": [], "clone": true,
		"source": rank})

func _finish_bg_overrides() -> void:
	## Runs only once EVERY registry entry exists — hides deleted pieces' riders, then spawns the piece clones.
	var deleted_n := 0
	var rider_n := 0
	for e: Dictionary in bg_pieces:
		if not bool(e.get("deleted", false)):
			continue
		deleted_n += 1
		var leaf: String = e["leaf"]
		for r: Dictionary in bg_pieces:
			if str(r["follow"]) == leaf \
					and not bool(r.get("deleted", false)) \
					and (r["spr"] as CanvasItem).visible:
				(r["spr"] as CanvasItem).visible = false
				rider_n += 1
	print("[bgeditor] deleted pieces hidden: %d (+%d rider(s) with them)" % [
		deleted_n, rider_n])
	var spawned := 0
	for i in range(_bg_clones.size()):
		var c: Variant = _bg_clones[i]
		if not (c is Dictionary):
			push_warning("[bgeditor] bg_piece_overrides.json: clones[%d] is not an object — skipped" % i)
			continue
		var cd: Dictionary = c
		if bool(cd.get("deleted", false)):
			continue  # a deleted clone: accepted, not spawned
		var src_leaf := str(cd.get("source", ""))
		var src_i := -1
		for j in range(bg_pieces.size()):
			if str(bg_pieces[j]["leaf"]) == src_leaf:
				src_i = j
				break
		if src_i < 0:
			push_warning("[bgeditor] bg_piece_overrides.json: clone source \"%s\" is not a known piece — skipped" % src_leaf)
			continue
		var src: Dictionary = bg_pieces[src_i]
		if str(src["kind"]) == "torch":
			push_warning("[bgeditor] bg_piece_overrides.json: clone source \"%s\" is a torch — torch clones live in torch_overrides.json — skipped" % src_leaf)
			continue
		var dxv: Variant = cd.get("dx", 0.0)
		var dyv: Variant = cd.get("dy", 0.0)
		if not (dxv is float or dxv is int) or not (dyv is float or dyv is int):
			push_warning("[bgeditor] bg_piece_overrides.json: clone \"%s\" dx/dy must be numbers — skipped" % src_leaf)
			continue
		var src_spr := src["spr"] as Sprite2D
		var dup := Sprite2D.new()
		dup.texture = src_spr.texture
		dup.region_enabled = src_spr.region_enabled
		dup.region_rect = src_spr.region_rect
		dup.scale = src_spr.scale
		dup.z_index = src_spr.z_index
		dup.texture_filter = src_spr.texture_filter
		dup.position = (src["authored"] as Vector2) \
			+ Vector2(float(dxv), float(dyv))
		# the moon is a CAMERA child (camera-space seat) — its clone must be one too
		if src_spr.get_parent() == camera:
			camera.add_child(dup)
		else:
			add_child(dup)
		_register_clone(dup, "%s_clone%d" % [src_leaf, i + 1],
			str(src["kind"]), src_leaf, src["authored"])
		spawned += 1
	print("[bgeditor] piece clones spawned: %d/%d" % [spawned, _bg_clones.size()])

func _register_torch(flame: AnimatedSprite2D, rank: int, anchor: Vector2) -> void:
	## Editor fields: "anchor" (mapdata fire point; the JSON offset is FULL), "size" (one 32x64 frame px), "glows" (pool sprites attached by _add_glow).
	bg_pieces.append({"leaf": "torch_%d" % rank, "spr": flame,
		"authored": flame.position, "kind": "torch", "follow": "",
		"anchor": anchor, "size": Vector2(32.0, 64.0), "glows": []})

func _build_fixtures() -> void:
	## Textures are 2px/world, so fixture sprites draw at HALF pixel size.
	var objs: Array = map_data.get("objects", [])

	# moon is a CAMERA child — its seat is a camera-space offset (pinned on screen), not a world position.
	for o: Dictionary in objs:
		if str(o.get("attrs", {}).get("type", "")) == "moon":
			var s := _fix_sprite(o, Z_BG - 5, 1.0, 0.63)
			if s != null:
				s.get_parent().remove_child(s)
				s.position = Vector2(-172.0, -223.0)  # frame2: crescent peeks from behind the gate tower
				var moon_mat := CanvasItemMaterial.new()
				moon_mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
				s.material = moon_mat
				camera.add_child(s)
				_moon_spr = s
				_moon_base_scale = s.scale
				# Its seat is CAMERA-space, so bg_editor resolves its rect through global_position.
				_register_piece(s, "moon", "fixture")
	# gate is spawned as a Unit in start_wave; skip here

	# upgrade posts — click targets for buying (icons behind units)
	var archer_objs: Array = []   # {idx, pos, z} — spawn order comes from spawn_index
	var catapult_objs: Array = [] # {idx, pos, scale, z} — same spawn_index ordering
	for o: Dictionary in objs:
		var attrs: Dictionary = o.get("attrs", {})
		var otype := str(attrs.get("type", ""))
		if otype == "inner_wall_archer":
			var loc: Array = o.get("location", [0, 0, 0])
			# The mapdata array order is NOT the buy order — attrs.spawn_index is.
			archer_objs.append({
				"idx": int(float(attrs.get("spawn_index", 0.0))),
				"pos": _g(float(loc[0]), float(loc[1])),
				"z": float(loc[2]),
			})
		elif otype == "catapults":
			# Array order is idx2/idx1/idx3, NOT sorted; render constants come from CATAPULT_RENDER, not raw mapdata.
			var loc2: Array = o.get("location", [0, 0, 0])
			var size2: Array = o.get("size", [1.0, 1.0, 1.0])
			catapult_objs.append({
				"idx": int(float(attrs.get("spawn_index", 0.0))),
				"pos": _g(float(loc2[0]), float(loc2[1])),
				"scale": float(size2[0]),
				"size_y": float(size2[1]),
				"z": float(loc2[2]),
			})
		elif otype == "smithy":
			var loc3: Array = o.get("location", [0, 0, 0])
			smithy_post = _g(float(loc3[0]), float(loc3[1]))
			fixture_positions["smithy"] = [smithy_post]
	# buy order: post #1 first, so level N seats archers on posts #1..N
	archer_objs.sort_custom(func(a, b): return int(a["idx"]) < int(b["idx"]))
	catapult_objs.sort_custom(func(a, b): return int(a["idx"]) < int(b["idx"]))
	for cm: Dictionary in catapult_objs:
		catapult_post_meta.append(cm)
		fixture_positions["catapults"] = fixture_positions.get("catapults", []) + [cm["pos"]]
	# Raw Lua z's compress into Godot slots just above Z_BG — a raw-z pass-through would sink the wall fixtures behind the bg.
	var wall_zs: Array = []
	for ao: Dictionary in archer_objs:
		wall_zs.append(float(ao["z"]))
	for o: Dictionary in objs:
		if str(o.get("texture", "")).contains("backwall_mask"):
			var locz: Array = o.get("location", [0, 0, 0])
			wall_zs.append(float(locz[2]))
	# idx2 (raw z -409) sorts into the backwall band; the courtyard posts keep their field depth at spawn.
	for cm: Dictionary in catapult_objs:
		if float(cm["z"]) < 0.0:
			wall_zs.append(float(cm["z"]))
	wall_zs.sort()
	wall_zs.reverse()  # descending: closest (least negative raw z) first
	for ao: Dictionary in archer_objs:
		wall_archer_posts.append(ao["pos"])
		# Wall band starts at -10 (-10..-19 across 10 entries) so even the deepest archer stays strictly above Z_BG (-20).
		wall_archer_post_z.append(-10 - wall_zs.find(float(ao["z"])))
		fixture_positions["inner_wall_archer"] = fixture_positions.get("inner_wall_archer", []) + [ao["pos"]]
	for cm: Dictionary in catapult_post_meta:
		# Z_FG exactly — Z_FG+1 is the glow-halo slot; the equal-z tie resolves machine-first (units_layer moved after _build_fixtures).
		cm["zi"] = Z_FG if float(cm["z"]) > 0.0 \
			else -10 - wall_zs.find(float(cm["z"]))

	# pit_open boots hidden — the editor skips invisible sprites, so it can never be grabbed instead of pit_closed beneath it.
	for o: Dictionary in objs:
		var tex2 := str(o.get("texture", ""))
		if tex2.ends_with("pit_overlay"):
			pit_overlay_sprite = _fix_sprite(o, Z_BG + 2, 1.0)
			if pit_overlay_sprite != null:
				_register_piece(pit_overlay_sprite, "pit_overlay", "fixture")
		elif tex2.ends_with("pit_closed"):
			pit_closed_sprite = _fix_sprite(o, Z_BG + 2, 1.0)
			if pit_closed_sprite != null:
				_register_piece(pit_closed_sprite, "pit_closed", "fixture")
			var loc4: Array = o.get("location", [0, 0, 0])
			pit_x = float(loc4[0])
		elif tex2.ends_with("pit_open"):
			pit_open_sprite = _fix_sprite(o, Z_BG + 2, 1.0)
			if pit_open_sprite != null:
				pit_open_sprite.visible = false
				_register_piece(pit_open_sprite, "pit_open", "fixture")
	# The torch flame pass runs after the mask loop below, so equal-z ties resolve flame-over-mask.
	# Foreground masks render IN FRONT of units; backwall masks take the compressed slots computed above.
	var fg_masks := 0
	var fg_seated := 0
	for o: Dictionary in objs:
		var tex3 := str(o.get("texture", ""))
		if tex3.contains("_mask"):
			var loc5: Array = o.get("location", [0, 0, 0])
			if tex3.contains("backwall_mask"):
				# Pixel-exact tower paint copies at HALF-pixel scale 0.5, displaced per BACKWALL_MASK_CENTERS.
				var spr := _fix_sprite(o, -10 - wall_zs.find(float(loc5[2])),
					1.0, 0.5)
				var leaf := tex3.get_file()
				if spr != null and BACKWALL_MASK_CENTERS.has(leaf):
					spr.position = BACKWALL_MASK_CENTERS[leaf]
				if spr != null:
					# masks are editor-movable (--bgmasks toggle)
					_register_piece(spr, leaf, "mask")
			elif float(loc5[2]) > 0.0:
				fg_masks += 1
				var fg := _fix_sprite(o, Z_FG, 1.0)
				# Matched centers align the paint 1:1 with the bg beneath (raw mapdata centers cut a seam).
				var fgleaf := tex3.get_file()
				if fg != null and FG_MASK_CENTERS.has(fgleaf):
					fg.position = FG_MASK_CENTERS[fgleaf]
					fg_seated += 1
				if fg != null:
					# These ride bg_part1_bottom: an editor drag of the strip moves the flights instead of tearing them off.
					_register_piece(fg, fgleaf, "mask",
						"bg_part1_bottom" if fgleaf.begins_with("wall_mask_") else "")
	# Boot check: a key mismatch here means masks draw at raw mapdata centers.
	print("[r14] fg mask seats: %d/%d applied" % [fg_seated, fg_masks])

	# The mapdata fire_sprite objects ARE battle scenery: the live flipbook draws on top of the baked flame paint.
	var fire_tex: Texture2D = load("res://assets/map/fire_sprite.webp")
	if fire_tex != null:
		# Frame 0 is the TOP-left cell of the 4x2 grid.
		var fire_frames := SpriteFrames.new()
		fire_frames.set_animation_speed("default", 15.0)
		fire_frames.set_animation_loop("default", true)
		for i in range(8):
			var fat := AtlasTexture.new()
			fat.atlas = fire_tex
			fat.region = Rect2(float(i % 4) * 32.0, 0.0 if i < 4 else 64.0,
				32.0, 64.0)
			fire_frames.add_frame("default", fat)
		# distinct raw z's of the wall band (computed above, no fires in it)
		var band_zs: Array = []
		for wz: Variant in wall_zs:
			if not band_zs.has(wz):
				band_zs.append(wz)
		# Each flame's MIDDLE EMBER centers on the baked ember-core color #fdfd77.
		var tcfg := _torch_config(objs)
		var ranks := _fire_point_ranks(objs)
		# Spawn live flames ONLY at config-enabled ranks — disabled anchors revert to baked-paint-only.
		var flames_spawned := 0
		for o: Dictionary in objs:
			if not str(o.get("texture", "")).contains("fire_sprite"):
				continue
			var floc: Array = o.get("location", [0, 0, 0])
			var fz := float(floc[2])
			var fkey := "%.2f,%.2f" % [float(floc[0]), float(floc[1])]
			if not (tcfg["flames"] as Dictionary).has(fkey):
				continue
			var tw: Dictionary = tcfg["tweaks"][fkey]
			var flame := AnimatedSprite2D.new()
			flame.sprite_frames = fire_frames
			# The JSON "offset" seats the art's middle ember on the baked #fdfd77 core.
			flame.position = _g(float(floc[0]), float(floc[1])) \
				+ (tw["offset"] as Vector2)
			# The JSON "scale" multiplies about the sprite center so the ember seating scales with the art.
			flame.scale = Vector2.ONE * (EFFECT_TEXEL * float(tw["scale"]))
			flame.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			if fz > 0.0:
				# Rank 16 (culled today): units walk BEHIND it in the +400 band.
				flame.z_index = Z_FG
			else:
				# Clamp at -19 so no flame sinks behind the bg paint at Z_BG.
				var closer := 0
				for bz: Variant in band_zs:
					if float(bz) > fz:
						closer += 1
				flame.z_index = maxi(-11 - closer, -19)
			add_child(flame)
			flame.play("default")
			flames_spawned += 1
			_register_torch(flame, int(ranks[fkey]),
				_g(float(floc[0]), float(floc[1])))

		print("[r14] torch flames spawned: %d/16 mapdata points (config: %s)" % [
			flames_spawned,
			"torch_overrides.json" if tcfg["json"] \
				else "engine fallback (_TORCH_SHIPPED)"])

		# Per-rank facts for the clone pass; a disabled rank carries no "z" and its clone re-derives the slot.
		var flame_meta := {}
		for o: Dictionary in objs:
			if not str(o.get("texture", "")).contains("fire_sprite"):
				continue
			var mloc: Array = o.get("location", [0, 0, 0])
			var mkey := "%.2f,%.2f" % [float(mloc[0]), float(mloc[1])]
			if not ranks.has(mkey):
				continue
			var mrank := int(ranks[mkey])
			var mtw: Dictionary = (tcfg["tweaks"] as Dictionary)[mkey]
			var meta := {"anchor": _g(float(mloc[0]), float(mloc[1])),
				"fz": float(mloc[2]), "scale": float(mtw["scale"])}
			for e: Dictionary in bg_pieces:
				if str(e["kind"]) == "torch" and not bool(e.get("clone", false)) \
						and str(e["leaf"]) == "torch_%d" % mrank:
					meta["z"] = (e["spr"] as Node2D).z_index
					break
			flame_meta[mrank] = meta

		# A clone of a disabled rank spawns standalone — the rank needs no live flame.
		var clone_spawned := 0
		var clone_i := 0
		for c: Dictionary in (tcfg["clones"] as Array):
			clone_i += 1
			var crank: int = c["rank"]
			var cmeta: Dictionary = flame_meta.get(crank, {})
			if cmeta.is_empty():
				push_warning("[r14] torch_overrides.json: clones[%d] source rank %d is not a mapdata fire point — skipped" % [clone_i - 1, crank])
				continue
			var cflame := AnimatedSprite2D.new()
			cflame.sprite_frames = fire_frames
			cflame.position = (cmeta["anchor"] as Vector2) + (c["delta"] as Vector2)
			cflame.scale = Vector2.ONE * (EFFECT_TEXEL * float(cmeta["scale"]))
			cflame.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			if cmeta.has("z"):
				cflame.z_index = int(cmeta["z"])  # the source flame's resolved slot
			else:
				# source rank disabled (no live flame): recompute the band rule
				var ccloser := 0
				for cbz: Variant in band_zs:
					if float(cbz) > float(cmeta["fz"]):
						ccloser += 1
				cflame.z_index = maxi(-11 - ccloser, -19)
			add_child(cflame)
			cflame.play("default")
			clone_spawned += 1
			_register_torch_clone(cflame, "torch_%d_clone%d" % [crank, clone_i],
				crank, cmeta["anchor"])
		if clone_spawned > 0:
			print("[r14] torch clones spawned: %d" % clone_spawned)

	# rider hiding + piece clones — the whole registry must exist by now
	_finish_bg_overrides()
	_register_anchor_gizmos()

	_spawn_blacksmith()

## User #N = x-sorted rank N (map.json array order is NOT x-sorted).
func _fire_point_ranks(objs: Array) -> Dictionary:
	var entries: Array = []  # { "key": String, "x": float }
	for o: Dictionary in objs:
		if str(o.get("texture", "")).contains("fire_sprite"):
			var fl: Array = o.get("location", [0, 0, 0])
			entries.append({
				"key": "%.2f,%.2f" % [float(fl[0]), float(fl[1])],
				"x": float(fl[0]),
			})
	entries.sort_custom(func(a, b) -> bool: return a["x"] < b["x"])
	var ranks := {}
	for i in entries.size():
		ranks[entries[i]["key"]] = i + 1
	return ranks

# torch_overrides.json resolved once and cached — {"flames", "tweaks", "json", "clones"}; shared by flame + glow passes so they cull together.
var _torch_cfg := {}
var _torch_cfg_loaded := false
const TORCH_CFG_PATH := "res://data/torch_overrides.json"

func _torch_config(objs: Array) -> Dictionary:
	if _torch_cfg_loaded:
		return _torch_cfg
	_torch_cfg_loaded = true
	var by_rank := {}
	for r in range(1, 17):
		# a fresh row per rank: _TORCH_SHIPPED's rows are const (read-only)
		var shipped: Dictionary = _TORCH_SHIPPED[r]
		by_rank[r] = {"enabled": shipped["enabled"], "offset": shipped["offset"],
			"scale": shipped["scale"], "glow_offset": Vector2.ZERO}
	var from_json := false
	var fallback_warn := "[r14] %s missing/invalid — falling back to shipped torch placement (ranks 7-14); see work/tmp_final14/TORCH_HOWTO.md" % TORCH_CFG_PATH
	var parsed: Variant = null  # the raw JSON root (also read by the R14-20 clones block)
	if FileAccess.file_exists(TORCH_CFG_PATH):
		parsed = JSON.parse_string(
			FileAccess.get_file_as_string(TORCH_CFG_PATH))
		if parsed is Dictionary \
				and (parsed as Dictionary).get("torches") is Dictionary:
			# Ranks the JSON omits default to disabled + identity, not to the fallback.
			by_rank = {}
			for r in range(1, 17):
				by_rank[r] = {"enabled": false, "offset": Vector2.ZERO,
					"scale": 1.0, "glow_offset": Vector2.ZERO}
			var torches: Dictionary = (parsed as Dictionary)["torches"]
			for rank_s: String in torches:
				var rank := rank_s.to_int()
				if rank < 1 or rank > 16:
					push_warning("[r14] torch_overrides.json: ignoring unknown rank \"%s\" (valid: 1-16)" % rank_s)
					continue
				var row: Variant = torches[rank_s]
				if not (row is Dictionary):
					push_warning("[r14] torch_overrides.json: rank %d is not an object — ignored" % rank)
					continue
				var rd: Dictionary = row
				var tw := {"enabled": bool(rd.get("enabled", false)),
					"offset": Vector2.ZERO, "scale": 1.0,
					"glow_offset": Vector2.ZERO}
				var off: Variant = rd.get("offset", [0.0, 0.0])
				if off is Array and (off as Array).size() == 2:
					tw["offset"] = Vector2(float((off as Array)[0]),
						float((off as Array)[1]))
				else:
					push_warning("[r14] torch_overrides.json: rank %d offset must be [x, y] — using [0, 0]" % rank)
				var goff: Variant = rd.get("glow_offset", [0.0, 0.0])
				if goff is Array and (goff as Array).size() == 2:
					tw["glow_offset"] = Vector2(float((goff as Array)[0]),
						float((goff as Array)[1]))
				else:
					push_warning("[r14] torch_overrides.json: rank %d glow_offset must be [x, y] — using [0, 0]" % rank)
				var sc: Variant = rd.get("scale", 1.0)
				if (sc is float or sc is int) and float(sc) > 0.0:
					tw["scale"] = float(sc)
				else:
					push_warning("[r14] torch_overrides.json: rank %d scale must be a positive number — using 1.0" % rank)
				by_rank[rank] = tw
			from_json = true
		else:
			push_warning(fallback_warn)
	else:
		push_warning(fallback_warn)
	# Clones resolve to {rank, delta, glow_offset} — the source rank's glow seat rides along.
	var torch_clones: Array = []
	if from_json:
		var cl: Variant = parsed.get("clones")
		if cl == null:
			pass  # optional key absent
		elif cl is Array:
			var ci := -1
			for cv: Variant in cl:
				ci += 1
				if not (cv is Dictionary):
					push_warning("[r14] torch_overrides.json: clones[%d] is not an object — skipped" % ci)
					continue
				var cd: Dictionary = cv
				if bool(cd.get("deleted", false)):
					continue
				var crank := int(cd.get("source", 0))
				if crank < 1 or crank > 16:
					push_warning("[r14] torch_overrides.json: clones[%d] source must be a rank 1-16 — skipped" % ci)
					continue
				var cdx: Variant = cd.get("dx", 0.0)
				var cdy: Variant = cd.get("dy", 0.0)
				if not (cdx is float or cdx is int) \
						or not (cdy is float or cdy is int):
					push_warning("[r14] torch_overrides.json: clones[%d] dx/dy must be numbers — skipped" % ci)
					continue
				torch_clones.append({"rank": crank,
					"delta": Vector2(float(cdx), float(cdy)),
					"glow_offset": by_rank[crank]["glow_offset"]})
		else:
			push_warning("[r14] torch_overrides.json: \"clones\" must be an array — ignored")
	# resolve the per-rank decisions onto the x-sorted mapdata keys
	var ranks := _fire_point_ranks(objs)
	var flames := {}
	var tweaks := {}
	for fkey: String in ranks:
		var rank := int(ranks[fkey])
		var tw: Dictionary = by_rank[rank]
		tweaks[fkey] = {"offset": tw["offset"], "scale": tw["scale"],
			"glow_offset": tw["glow_offset"]}
		if tw["enabled"]:
			flames[fkey] = true
	_torch_cfg = {"flames": flames, "tweaks": tweaks, "json": from_json,
		"clones": torch_clones}
	return _torch_cfg

# ------------------------------------------------------------------ lighting

var _glows: Array = []
# anvil-spark phase-lock watchers, ticked every frame against the smithy's animation clock
var _anvil_watchers: Array = []

func _make_smooth_glow_tex(sz: int, peak_a: float, power: float, c_inner: Color, c_outer: Color) -> ImageTexture:
	## Procedural smooth radial glow with nonlinear exponential/power falloff (zero linear-gradient banding or hard quad edge).
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	var half := float(sz - 1) * 0.5
	var inv_r := 1.0 / maxf(half, 1.0)
	for py in range(sz):
		var dy := (float(py) - half) * inv_r
		for px in range(sz):
			var dx := (float(px) - half) * inv_r
			var r := sqrt(dx * dx + dy * dy)
			if r >= 0.98:
				img.set_pixel(px, py, Color(c_outer.r, c_outer.g, c_outer.b, 0.0))
				continue
			var t := clampf(1.0 - r / 0.98, 0.0, 1.0)
			# Smooth zero-derivative tail near boundary + soft power decay matching original AoD candlelight
			var edge := t * t * (3.0 - 2.0 * t)
			var falloff := pow(t, power) * clampf(edge * 4.0, 0.0, 1.0)
			var col := c_inner.lerp(c_outer, clampf(r, 0.0, 1.0))
			img.set_pixel(px, py, Color(col.r, col.g, col.b, peak_a * falloff))
	return ImageTexture.create_from_image(img)

func _build_lighting() -> void:
	## The flame sprites/modulate must NOT be tinted — only the glow constants below move.
	var pool_a := 0.14
	var core_a := 0.07
	var pool_r := 84.0
	var tex := _make_smooth_glow_tex(256, pool_a, 2.8, Color(1.0, 0.64, 0.24), Color(1.0, 0.42, 0.08))
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	# hot inner core — concentrated right at the flame without blooming the moon/sky
	var core := _make_smooth_glow_tex(128, core_a, 2.2, Color(1.0, 0.74, 0.34), Color(1.0, 0.48, 0.14))

	# These pools ARE per-torch and must cull with the flames or they'd halo empty baked-paint-only sconces.
	var objs: Array = map_data.get("objects", [])
	var tcfg := _torch_config(objs)
	var ranks := _fire_point_ranks(objs)
	var anchors: Array[Vector2] = []
	var anchor_ranks: Array[int] = []   # parallel: the torch rank (0 = forge)
	var anchor_tweaks: Array[Dictionary] = []  # parallel: the rank's cfg row
	for o: Dictionary in objs:
		if str(o.get("texture", "")).contains("fire_sprite"):
			var loc: Array = o.get("location", [0, 0, 0])
			var lk := "%.2f,%.2f" % [float(loc[0]), float(loc[1])]
			if not (tcfg["flames"] as Dictionary).has(lk):
				continue
			anchors.append(_g(float(loc[0]), float(loc[1])))
			anchor_ranks.append(int(ranks[lk]))
			anchor_tweaks.append((tcfg["tweaks"] as Dictionary)[lk])
	anchors.append(_g(1290.0, 250.0))
	anchor_ranks.append(0)  # the forge — not a torch, follows nothing
	anchor_tweaks.append({})
	if not Dbg.args.is_empty():
		print("[r12] glow pools: %d anchors (%d kept torches + 1 forge)" % [
			anchors.size(), anchors.size() - 1])
	# Overlap diminishing keeps clusters from merging into one wash.
	var dims: Array[float] = []
	for i in anchors.size():
		var w := 0.0
		for j in anchors.size():
			if j != i:
				w += clampf(1.0 - anchors[i].distance_to(anchors[j]) \
					/ (pool_r * 2.0), 0.0, 1.0)
		dims.append(1.0 / (1.0 + 0.9 * w))
	for i in anchors.size():
		var is_forge := anchor_ranks[i] == 0
		# The forge fire is a touch wider to light the shop front.
		var glow_off: Vector2 = anchor_tweaks[i].get("glow_offset", Vector2.ZERO)
		_add_glow(anchors[i] + glow_off, tex, mat,
			105.0 if is_forge else pool_r, dims[i], anchor_ranks[i])
		# A wider additive core bloomed the painted flame white — keep the core tight.
		_add_glow(anchors[i] + glow_off, core, mat,
			36.0 if is_forge else 15.0, dims[i], anchor_ranks[i])

	# Clone halos attach to the clone's registry entry so the editor drag moves them too.
	for c: Dictionary in (tcfg["clones"] as Array):
		var cleaf := "torch_%d_clone%d" % [int(c["rank"]),
			(tcfg["clones"] as Array).find(c) + 1]
		var centry: Dictionary
		var found := false
		for e: Dictionary in bg_pieces:
			if str(e["leaf"]) == cleaf:
				centry = e
				found = true
				break
		if not found:
			continue  # the fire pass warned and skipped this entry
		var cseat: Vector2 = (centry["spr"] as Node2D).position \
			+ (c["glow_offset"] as Vector2)
		var cw := 0.0
		for a: Vector2 in anchors:
			cw += clampf(1.0 - cseat.distance_to(a) / (pool_r * 2.0), 0.0, 1.0)
		var cdim := 1.0 / (1.0 + 0.9 * cw)
		_add_glow(cseat, tex, mat, pool_r, cdim, 0, cleaf)
		_add_glow(cseat, core, mat, 15.0, cdim, 0, cleaf)

	# soft vignette over the world, under the HUD
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.material = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
uniform float strength : hint_range(0.0, 1.0) = 0.30;
void fragment() {
	float d = distance(SCREEN_UV, vec2(0.5, 0.48));
	float v = smoothstep(0.32, 0.78, d) * strength;
	COLOR = vec4(0.0, 0.0, 0.02, v);
}
"""
	(rect.material as ShaderMaterial).shader = sh
	layer.add_child(rect)

func _add_glow(pos: Vector2, tex: Texture2D, mat: Material, radius := 90.0,
		dim := 1.0, rank := 0, leaf := "") -> void:
	var s := Sprite2D.new()
	s.texture = tex
	s.material = mat
	s.position = pos
	s.scale = Vector2.ONE * (radius * 2.0 / 256.0)
	# NOT Z_BG+3 — the mask_03 tower patch tree-order draws over the halo there and slices it.
	s.z_index = Z_FG + 1
	add_child(s)
	_glows.append({"spr": s, "dim": dim, "phase": randf() * TAU, "speed": randf_range(5.0, 8.0)})
	# `leaf` routes a torch CLONE's pools to the clone's own entry; the forge (rank 0) follows nothing.
	if rank > 0 or leaf != "":
		var want := leaf if leaf != "" else "torch_%d" % rank
		for e: Dictionary in bg_pieces:
			if str(e["kind"]) == "torch" and str(e["leaf"]) == want:
				if not e.has("glow_base"):
					e["glow_base"] = s.position  # both pools share the seat
				(e["glows"] as Array).append(s)
				break

## Sparks ride the npc seat — moving the smith moves the sparks.
const SMITHY_SEAT := Vector2(43.0, 58.0)
const SMITHY_SPARK_SEAT := Vector2(30.0, -20.0)

func _smithy_overrides() -> Dictionary:
	## Offsets ADDED to the shipped seats; missing file = shipped seats exactly.
	var out := {"smithy": {}, "sparks": {}}
	var text := FileAccess.get_file_as_string("res://data/smithy_overrides.json")
	var parsed: Variant = JSON.parse_string(text) if not text.is_empty() else null
	if parsed is Dictionary:
		for k: String in ["smithy", "sparks"]:
			if (parsed as Dictionary).get(k) is Dictionary:
				out[k] = (parsed as Dictionary)[k]
	elif not text.is_empty():
		push_warning("[smithy] smithy_overrides.json unparsable — using the shipped seats")
	return out

var smith_actor: Unit

func _reset_smith() -> void:
	if is_instance_valid(smith_actor):
		smith_actor.anim_lock = "hammertime"
	for watcher: Dictionary in _anvil_watchers:
		watcher["prev"] = -1.0

func _spawn_blacksmith() -> void:
	## A background prop: never moves, never targeted.
	if smithy_post == Vector2.ZERO or \
			not DB.load_json("res://data/unit_anims.json").has("smithy"):
		return
	var npc := _make_unit("smithy", 1, Unit.Team.ALLY)
	smith_actor = npc
	npc.is_wall_archer = true  # skips the terrain-line stick like other props
	npc.ai_enabled = false
	npc.is_prop = true
	npc.state = Unit.State.COMBAT
	npc.anim_lock = "hammertime"
	if GrannyActor3D.supports_model(str(DB.entry("units", "smithy").get("model", ""))):
		npc.facing = -1.0
	# The mapdata point projects onto the roof in our flat port; SMITHY_SEAT lands him on the shop floor.
	var smithy_ov := _smithy_overrides()
	var smithy_off := Vector2(float((smithy_ov["smithy"] as Dictionary).get("dx", 0.0)),
		float((smithy_ov["smithy"] as Dictionary).get("dy", 0.0)))
	var npc_seat := smithy_post + SMITHY_SEAT
	npc.body_scale = 0.72
	npc.position = npc_seat + smithy_off
	npc.z_index = Z_BG + 2
	add_child(npc)
	# The sparks entry FOLLOWS smithy_npc; its own row is a residual on top.
	bg_pieces.append({"leaf": "smithy_npc", "spr": npc, "authored": npc_seat,
		"kind": "smithy", "follow": "", "size": Vector2(60.0, 110.0)})
	_start_anvil_sparks(npc, npc_seat, smithy_off, smithy_ov)

func _start_anvil_sparks(npc: Unit, npc_seat: Vector2, smithy_off: Vector2,
		smithy_ov: Dictionary) -> void:
	## Phase-locked to the animation clock (see _tick_anvil_sparks), not a wall Timer.
	var burst := CPUParticles2D.new()
	burst.texture = load("res://assets/fx/spark.webp")
	burst.amount = 10
	burst.one_shot = true
	burst.explosiveness = 1.0
	burst.lifetime = 1.0
	burst.position = npc_seat + smithy_off + SMITHY_SPARK_SEAT \
		+ Vector2(float((smithy_ov["sparks"] as Dictionary).get("dx", 0.0)),
			float((smithy_ov["sparks"] as Dictionary).get("dy", 0.0)))
	burst.emission_shape = CPUParticles2D.EMISSION_SHAPE_SPHERE
	burst.emission_sphere_radius = 20.0
	burst.direction = Vector2(0.2, -1.0)
	burst.spread = 60.0
	burst.initial_velocity_min = 50.0
	burst.initial_velocity_max = 150.0
	burst.gravity = Vector2(0, 400)
	burst.angular_velocity_min = 360.0
	burst.angular_velocity_max = 720.0
	burst.scale_amount_min = 0.24
	burst.scale_amount_max = 0.24
	var shrink := Curve.new()
	shrink.add_point(Vector2(0.0, 1.0))
	shrink.add_point(Vector2(1.0, 0.0))
	burst.scale_amount_curve = shrink
	var grad := Gradient.new()
	grad.set_color(0, Color(1.0, 0.4, 0.0, 1.0))
	grad.set_color(1, Color(1.0, 1.0, 0.0, 0.0))
	burst.color_ramp = grad
	# At the npc's own z the shower rendered behind the shop front art.
	burst.z_index = 5
	add_child(burst)
	# authored = the DEFAULT burst seat (no gizmo rows applied).
	bg_pieces.append({"leaf": "smithy_sparks", "spr": burst,
		"authored": npc_seat + SMITHY_SPARK_SEAT, "kind": "smithy",
		"follow": "smithy_npc", "size": Vector2(56.0, 56.0)})
	# A wall-clock Timer drifted ~1 frame per loop (LOOP_NONE replay + cross-blend); the watcher reads the playhead instead.
	var strike_t := float(Unit.STRIKE_TIMES["smithy"]["hammertime"])
	if npc.actor3d != null:
		_anvil_watchers.append(
			{"npc": npc, "burst": burst, "prev": -1.0, "strike": strike_t})
	else:
		# Headless fallback: no AnimationPlayer playhead to read, so a phase timer stays.
		var t := Timer.new()
		t.wait_time = strike_t
		t.one_shot = true
		t.timeout.connect(func() -> void:
			burst.restart()
			t.one_shot = false  # a one_shot timer fired a second time would stop
			t.wait_time = 1.0
			t.start())
		add_child(t)
		t.start()

func _tick_anvil_sparks() -> void:
	## `c >= 0.0` guards the not-playing sentinel (-1.0) from masquerading as a LOOP_NONE wrap.
	for w: Dictionary in _anvil_watchers:
		var burst := w["burst"] as CPUParticles2D
		var npc := w["npc"] as Unit
		if not is_instance_valid(npc) or npc.anim_lock != "hammertime" or not is_instance_valid(burst):
			continue
		var c: float = npc.actor3d.anim_clock()
		var prev := float(w["prev"])
		w["prev"] = c
		if prev < float(w["strike"]) \
				and (c >= float(w["strike"]) or (c >= 0.0 and c < prev)):
			burst.restart()

func _fix_sprite(o: Dictionary, z: int, alpha: float, scale_f := 0.5) -> Sprite2D:
	## Archon textures are 2px/world, so fixtures draw at HALF pixel size.
	var uri := str(o.get("texture", ""))
	var info: Dictionary = map_data.get("textures", {}).get(uri, {})
	if info.is_empty():
		return null
	var loc: Array = o.get("location", [0, 0, 0])
	var s := _sprite(str(info["file"]), _g(float(loc[0]), float(loc[1])),
		Vector2(scale_f, scale_f), z)
	s.modulate.a = alpha
	return s

# ------------------------------------------------------------------- waves

var _rare_slots: Array = []
var _center_slots: Array = []
var victory_run := 0.0
var enemy_celebrating := false
var _priority_audio: Dictionary = {}
var _battle_generation := 0

func _shuffle_slots() -> void:
	# util.luc 13–24, 630–641. Render Y is inverted in Godot. Y-sort replaces the original depth bias.
	_spawn_slots.clear()
	_rare_slots.clear()
	_center_slots.clear()
	for i in range(-1800, 1876, 2):
		if abs(i) > 100 and abs(i + 900) > 10:
			_spawn_slots.append(-float(i) / 100.0)
	for i in range(-1875, -1804, 2):
		_rare_slots.append(-float(i) / 100.0)
	for i in range(-90, -9, 2):
		_center_slots.append(-float(i) / 100.0)
	_spawn_slots.shuffle()
	_rare_slots.shuffle()
	_slot_i = 0

func _next_slot(kind := "") -> float:
	var entry := DB.entry("units", kind)
	var slots: Array = _spawn_slots
	if entry.get("spawns_near_center", false):
		slots = _center_slots
	elif entry.get("unique", false):
		slots = _rare_slots
	var v := float(slots.pop_front())
	slots.append(v)
	return v

func can_steer() -> bool:
	return not wave_over or (wave_won and victory_run > 0.0)

func _advance_victory(dt: float) -> void:
	victory_run = maxf(0.0, victory_run - dt)
	if not is_instance_valid(ash):
		return
	if victory_run <= 0.0:
		_field_hold = false
		_field_touch_idx = -1
		_steering_touches.clear()
		ash.state = Unit.State.COMBAT
		_kb_running = false
		if not sandbox and not Dbg.args.has("smoke-test"):
			GameState.save()
		return
	_tick_keyboard_run()
	var x := clampf(ash.position.x, cam_min_x, cam_max_x)
	camera.position = Vector2(x, _g(0.0, _cam_y(x)).y + _portrait_cam_y_off)

# Keep wave-specific textures alive through gaps in the spawn timeline, then release.
var _wave_resources: Dictionary = {}

func _warm_gear(id: String, level: int, needed: Dictionary) -> void:
	# Resolve variants without rolling any gameplay RNG. Parse OBJ data under
	# the loading screen, before an enemy or ally first enters the battlefield.
	for slot: String in ["weapon","helmet","shield"]:
		var table := "weapons" if slot == "weapon" else "items"
		var picks: Variant = DB.get_stat("units",id,slot,level)
		if picks == null:
			continue
		for item in str(picks).split(";",false):
			var entry := DB.entry(table,item)
			var uri := str(entry.get("model",""))
			if not uri.ends_with(".obj"):
				continue
			var obj := uri.get_file().trim_suffix(".obj")
			if FileAccess.file_exists("res://assets/items/%s.obj.txt" % obj):
				GrannyActor3D.load_item_mesh(obj)
			var skins: Variant = DB.get_stat(table,item,"texture",level)
			if skins != null:
				for skin in str(skins).split(";",false):
					needed["res://assets/items/%s.webp" % skin.get_file()] = true

var _preload_gen := 0
var _preload_strip_tasks: Array = []   # [{key, meta, whole_meta, clips:[{clip, path}]}]
var _preload_res_queue: Array = []     # [path] for background .glb/.webp/item preloads (Endless/Insane)
var _preload_inflight: Dictionary = {} # path -> true
var _preload_ready_tex: Dictionary = {} # path -> Texture2D
const MAX_THREADED_INFLIGHT := 8

func _cancel_background_preloads() -> void:
	_preload_gen = _battle_generation
	_preload_strip_tasks.clear()
	_preload_res_queue.clear()
	_preload_inflight.clear()
	_preload_ready_tex.clear()

func _enqueue_strip_task(vkey: String, meta: Dictionary, seen: Dictionary, whole_meta: Dictionary = {}) -> void:
	if vkey == "" or seen.has(vkey) or meta.is_empty():
		return
	seen[vkey] = true
	if Unit.is_strip_cached(vkey):
		return
	var clips_arr: Array = []
	var clips_dict: Dictionary = meta.get("clips", {})
	for clip: String in clips_dict:
		var path := str((clips_dict[clip] as Dictionary).get("file", ""))
		if path != "" and ResourceLoader.exists(path):
			clips_arr.append({"clip": clip, "path": path})
	if not whole_meta.is_empty():
		var dinfo: Dictionary = whole_meta.get("clips", {}).get("die", {})
		var dpath := str(dinfo.get("file", ""))
		if dpath != "" and ResourceLoader.exists(dpath):
			clips_arr.append({"clip": "__whole_die__", "path": dpath})
	if not clips_arr.is_empty():
		_preload_strip_tasks.append({
			"key": vkey,
			"meta": meta,
			"whole_meta": whole_meta,
			"clips": clips_arr,
		})

func _queue_wave_background_preloads(ordered_keys: Array) -> void:
	_cancel_background_preloads()
	# Browser builds are single threaded. Eagerly decoding every overflow
	# sheet can allocate hundreds of MB before any overflow unit exists.
	if OS.has_feature("web"):
		Unit.set_wave_pinned_strips({})
		return
	var seen := {}
	var nohead_pending: Array = []
	for pair: Array in ordered_keys:
		var ut: String = str(pair[0])
		var lvl: int = int(pair[1])
		if Unit.is_priority_3d_type(ut):
			continue
		if ut == "peasant":
			var p_keys: Array[String] = []
			if lvl >= 11:
				p_keys.append("peasant__pitch_fork")
			else:
				var pw_tex := str(DB.get_stat("weapons", "peasant_weapon", "texture", lvl))
				for part: String in pw_tex.split(";"):
					var pk2 := Unit._peasant_strip_key_for_tex(part)
					if pk2 not in p_keys:
						p_keys.append(pk2)
				if p_keys.is_empty():
					p_keys.append("peasant")
			if "swordboy" in GameState.selected_units and "peasant__sword" not in p_keys:
				p_keys.append("peasant__sword")
			for pk2: String in p_keys:
				var pmeta := Unit._anim_meta(pk2)
				if not pmeta.is_empty() and ResourceLoader.exists(str(pmeta.get("atlas", ""))):
					_enqueue_strip_task(pk2, pmeta, seen)
			continue
		var probe := Unit.new()
		probe.unit_type = ut
		probe.level = lvl
		var variant := probe._variant_type()
		probe.free()
		var meta := Unit._anim_meta(variant)
		var vkey := variant
		if meta.is_empty() or not ResourceLoader.exists(str(meta.get("atlas", ""))):
			meta = Unit._anim_meta(ut)
			vkey = ut
		if meta.is_empty():
			continue
		_enqueue_strip_task(vkey, meta, seen)
		var nh_key := vkey + "__nohead"
		var nh_meta := Unit._anim_meta(nh_key)
		if not nh_meta.is_empty() and ResourceLoader.exists(str(nh_meta.get("atlas", ""))):
			nohead_pending.append([nh_key, nh_meta, meta])
	# Queue __nohead twins AFTER primary body strips so primary spawns are ready first.
	for nh: Array in nohead_pending:
		_enqueue_strip_task(str(nh[0]), nh[1] as Dictionary, seen, nh[2] as Dictionary)
	# Pin all variants belonging to the current wave so LRU trimming only evicts prior-wave strips.
	Unit.set_wave_pinned_strips(seen)
	_pump_background_preloads()

func _pump_background_preloads() -> void:
	# Submit non-blocking threaded load requests up to MAX_THREADED_INFLIGHT.
	if _preload_inflight.size() < MAX_THREADED_INFLIGHT and not _preload_res_queue.is_empty():
		var qi := 0
		while qi < _preload_res_queue.size() and _preload_inflight.size() < MAX_THREADED_INFLIGHT:
			var rpath: String = str(_preload_res_queue[qi])
			if _wave_resources.has(rpath) or _preload_inflight.has(rpath):
				_preload_res_queue.remove_at(qi)
				continue
			if ResourceLoader.exists(rpath):
				var st := ResourceLoader.load_threaded_get_status(rpath)
				if st == ResourceLoader.THREAD_LOAD_LOADED:
					_wave_resources[rpath] = ResourceLoader.load_threaded_get(rpath)
					_preload_res_queue.remove_at(qi)
					continue
				if st != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
					ResourceLoader.load_threaded_request(rpath, "", false, ResourceLoader.CACHE_MODE_REUSE)
				_preload_inflight[rpath] = "res"
				_preload_res_queue.remove_at(qi)
			else:
				_preload_res_queue.remove_at(qi)
	for task: Dictionary in _preload_strip_tasks:
		if _preload_inflight.size() >= MAX_THREADED_INFLIGHT:
			break
		if Unit.is_strip_cached(str(task["key"])):
			continue
		for cinfo: Dictionary in task["clips"]:
			if _preload_inflight.size() >= MAX_THREADED_INFLIGHT:
				break
			var path := str(cinfo["path"])
			if _preload_ready_tex.has(path) or _preload_inflight.has(path):
				continue
			var st := ResourceLoader.load_threaded_get_status(path)
			if st == ResourceLoader.THREAD_LOAD_LOADED:
				var loaded := ResourceLoader.load_threaded_get(path)
				if loaded is Texture2D:
					_preload_ready_tex[path] = loaded
				continue
			if st != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				ResourceLoader.load_threaded_request(path, "Texture2D", false, ResourceLoader.CACHE_MODE_REUSE)
			_preload_inflight[path] = "tex"

func _poll_background_preloads() -> void:
	if _preload_gen != _battle_generation:
		return
	if _preload_inflight.is_empty() and _preload_strip_tasks.is_empty() and _preload_res_queue.is_empty():
		return
	for path: String in _preload_inflight.keys():
		var st := ResourceLoader.load_threaded_get_status(path)
		if st == ResourceLoader.THREAD_LOAD_LOADED:
			var res := ResourceLoader.load_threaded_get(path)
			if _preload_inflight[path] == "tex":
				if res is Texture2D:
					_preload_ready_tex[path] = res
			elif res != null:
				_wave_resources[path] = res
			_preload_inflight.erase(path)
		elif st == ResourceLoader.THREAD_LOAD_FAILED or st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			_preload_inflight.erase(path)
	# Time-sliced: assemble at most ONE ready 2D SpriteFrames variant per frame on the main thread.
	var i := 0
	while i < _preload_strip_tasks.size():
		var task: Dictionary = _preload_strip_tasks[i]
		var vkey: String = str(task["key"])
		if Unit.is_strip_cached(vkey):
			for cinfo: Dictionary in task["clips"]:
				_preload_ready_tex.erase(str(cinfo["path"]))
			_preload_strip_tasks.remove_at(i)
			continue
		var all_ready := true
		for cinfo: Dictionary in task["clips"]:
			if not _preload_ready_tex.has(str(cinfo["path"])):
				all_ready = false
				break
		if all_ready:
			var tex_by_clip := {}
			for cinfo: Dictionary in task["clips"]:
				var p := str(cinfo["path"])
				tex_by_clip[str(cinfo["clip"])] = _preload_ready_tex[p]
			Unit.warm_strip_from_textures(vkey, task["meta"] as Dictionary, tex_by_clip, task["whole_meta"] as Dictionary)
			for cinfo: Dictionary in task["clips"]:
				_preload_ready_tex.erase(str(cinfo["path"]))
			_preload_strip_tasks.remove_at(i)
			break
		i += 1
	_pump_background_preloads()

func _warm_wave_art() -> void:
	var ordered_keys: Array = []
	var seen_pairs := {}
	if endless_mode and endless != null:
		# Endless / Insane mode has empty spawner._events; predict active enemy roster for background warming.
		var is_ins: bool = endless.insane_mode
		var e_roster := [
			["sword_skeleton", 6 if is_ins else 4],
			["spear_skeleton", 4 if is_ins else 3],
			["crossbow_skeleton", 3 if is_ins else 2],
			["shield_skeleton", 2 if is_ins else 1],
			["horseback_skeleton", 2 if is_ins else 1],
			["flute_skeleton", 1],
			["drummer_skeleton", 1],
			["dryad", 1],
			["mini_ash", 1],
			["pit_monster", 1],
			["witch", 1],
			["evil_ash", 5 if is_ins else 1],
			["evil_sheila", 5 if is_ins else 1],
		]
		for ep: Array in e_roster:
			if not DB.entry("units", str(ep[0])).is_empty():
				var pk := "%s:%d" % [ep[0], int(ep[1])]
				if not seen_pairs.has(pk):
					seen_pairs[pk] = true
					ordered_keys.append(ep)
	else:
		# Order by earliest spawn time in wave timeline so imminent swarm units preload first.
		var timed: Array = spawner._events.duplicate()
		timed.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.get("time", 0.0)) < float(b.get("time", 0.0)))
		for event: Dictionary in timed:
			var id := str(event["unit"])
			var lv := int(event["level"])
			var pk := "%s:%d" % [id, lv]
			if not seen_pairs.has(pk) and not DB.entry("units", id).is_empty():
				seen_pairs[pk] = true
				ordered_keys.append([id, lv])
	for id: String in GameState.selected_units:
		var lv := GameState.get_type_level(id)
		var pk := "%s:%d" % [id, lv]
		if not seen_pairs.has(pk):
			seen_pairs[pk] = true
			ordered_keys.append([id, lv])
		if id == "arthur":
			var apk := "archer:%d" % lv
			if not seen_pairs.has(apk):
				seen_pairs[apk] = true
				ordered_keys.append(["archer", lv])
	var needed := {}
	var bg_res := {}
	for key: Array in ordered_keys:
		var probe := Unit.new()
		probe.unit_type = key[0]
		probe.level = key[1]
		var variant := probe._variant_type()
		var model := str(DB.entry("units", key[0]).get("model", ""))
		if GrannyActor3D.supports_model(model):
			var target_map := bg_res if endless_mode and not OS.has_feature("web") else needed
			_warm_gear(key[0], key[1], target_map)
			var stem := GrannyActor3D.glb_stem_for_model(model)
			if variant != key[0] and GrannyActor3D.variant_glb_exists(variant):
				stem = variant
			target_map["res://assets/models/%s.glb" % stem] = true
			target_map["res://assets/units/%s.webp" % stem] = true
		else:
			var meta := Unit._anim_meta(variant)
			if meta.is_empty():
				meta = Unit._anim_meta(key[0])
			for clip: Dictionary in meta.get("clips", {}).values():
				needed[str(clip["file"])] = true
		probe.free()
	if GameState.unlocked("spells","vortex"):
		needed["res://assets/models/vortex_book.glb"] = true
		needed["res://assets/units/vortex_book.webp"] = true
		var clip: Dictionary = Unit._anim_meta("vortex_book").get("clips",{}).get("idle",{})
		if not GrannyActor3D.supports_model("mesh/objects/spells/vortex_book.gr2") and clip.has("file"):
			needed[clip["file"]] = true
	if GameState.unlocked("spells","magic_words"):
		needed["res://assets/models/magic_words.glb"] = true
		needed["res://assets/units/magic_words.webp"] = true
		needed["res://assets/models/poof.glb"] = true
		needed["res://assets/units/poof.webp"] = true
		needed["res://assets/items/necktie.webp"] = true
		needed["res://assets/fx/heal_effect.webp"] = true
	for file in ["ui/hud/coin.webp","ui/hud/iron_bar.webp","items/fire_sprite.webp","fx/arrow_ground.webp","fx/blur_flaming_arrow.webp","map/fire_sprite.webp","fx/note.webp","fx/heal_effect.webp"]:
		needed["res://assets/" + file] = true
	var next := {}
	for path: String in needed:
		if ResourceLoader.exists(path):
			next[path] = load(path)
	_wave_resources = next
	if "vortex" in equipped_spells():
		_prepare_vortex_actor()
	if "magic_words" in equipped_spells():
		_prepare_magic_words_actor()
		if ash != null and is_instance_valid(ash):
			ash.prepare_necktie()
	# Queue 2D overflow strip textures (and Endless/Insane 3D models) on background loader threads
	# so crossing the 3D budget never causes a synchronous main-thread I/O hitch.
	_queue_wave_background_preloads(ordered_keys)
	for rpath: String in bg_res:
		if ResourceLoader.exists(rpath):
			_preload_res_queue.append(rpath)
	_pump_background_preloads()

func start_wave(n: int) -> void:
	_ensure_battlefield_built()
	GameState.filter_loadout()
	_reset_smith()
	_battle_generation += 1
	victory_run = 0.0
	_shuffle_slots()
	enemy_celebrating = false
	wave_over = false
	wave_won = false
	_field_hold = false
	_field_touch_idx = -1
	_steering_touches.clear()
	_shake = 0.0
	if camera != null:
		camera.offset = Vector2.ZERO
		camera.position = Vector2(cam_min_x, _g(0.0, _cam_y(cam_min_x)).y + _portrait_cam_y_off)
		camera.reset_smoothing()
	wave_push_count = 0
	enemies_spawned_alive = 0
	enemies_killed = 0
	iron = 0.0
	wave_gold_collected = 0
	gate_last_hit_at = 0  # fresh wave: the protect-the-book window is closed
	_gate_warn_t = 0.0
	pit_bodies = 0
	# The iron-priced chip upgrade is per-wave; this re-boot from the Castle Smithy level resets it.
	var iron_caps := DB.iron_level_caps()
	var max_ilvl := maxi(iron_caps.size(), 1)
	iron_level = clampi(GameState.get_castle_level("smithy"), 1, max_ilvl)
	iron_cap = int(iron_caps[iron_level - 1])
	iron_rate = _iron_rate_for_level(iron_level)
	button_cooldowns.clear()
	button_cooldown_max.clear()
	spell_cooldowns.clear()
	spell_cooldown_max.clear()
	# Original game: equipped skills start on their normal cooldown at wave start.
	for sid: String in equipped_spells():
		var slvl := GameState.get_type_level(sid)
		var scd_v: Variant = DB.get_stat("spells", sid, "cooldown", slvl)
		var scd := float(scd_v) if scd_v != null else 20.0
		spell_cooldowns[sid] = scd
		spell_cooldown_max[sid] = scd
	_unique_alive.clear()

	for c in units_layer.get_children():
		c.queue_free()
	for c in arrow_floor.get_children():
		c.queue_free()
	for c in fx_layer.get_children():
		c.queue_free()
	_coins.clear()
	_projectiles.clear()

	_spawn_battlefield_actors()

	endless_mode = n > GameState.active_final_wave()
	if endless_mode:
		# Pins the save to the endless sentinel so labels read "Wave INF" / "Insane INF".
		GameState.current_wave = GameState.endless_wave()
		if endless != null:
			endless.queue_free()
		endless = EndlessDirector.new()
		endless.main = self
		endless.insane_mode = GameState.is_insane_active()
		add_child(endless)
		endless.start()
		# no timeline: empty events also keep the field-clear WIN check inert
		spawner.start({})
	else:
		spawner.start(DB.get_wave_data(n))
	_warm_wave_art()
	menus.prime_shop()
	for key in ["coin_pickup","iron_pickup","ui_disabled_click_02","fx_the_wrong_book_special_attack","fx_vortex_03","arrow_volley","music_loop","ui_button_02","fx_shotgun_normal_blast_01","fx_generic_hit_1","fx_generic_hit_2","fx_generic_hit_3","fx_generic_hit_4","objects_skills_ash_words_necktie_short","objects_skills_ash_words_cough","objects_skills_ash_catapults"]:
		if _sfx_meta.has(key):
			_sfx_stream(str(_sfx_meta[key]["path"]))
	hud.on_wave_started(n)
	if tutorial != null:
		tutorial.on_wave_started(n)  # TUT-01: wave_01/02/03 + default.lua actor
	_spawn_wall_archers()
	_spawn_catapults()
	_update_pit_visibility()  # the pit only stands on the field once the_pit is owned
	# Honor waves.json "song" field (11 special/boss waves specify "in_game_2", rest default to "in_game_1").
	var wave_song := str(DB.get_wave_data(n).get("song", ""))
	if not (bridge_first_wave and n == 2 and music_player != null and music_player.playing):
		play_music(wave_song == "in_game_2")
	bridge_first_wave = false
	# Play a random ally wave-intro voice line (excluding enemy witch line ash_on_spawn_13) shortly after wave launch.
	if not sandbox and not Dbg.args.has("smoke-test"):
		var wave_token := _battle_generation
		get_tree().create_timer(0.45).timeout.connect(func() -> void:
			if not wave_over and _battle_generation == wave_token:
				var intros: Array = []
				for k: String in _sfx_meta.keys():
					if k.begins_with("ash_on_spawn_") and k != "ash_on_spawn_13":
						intros.append(k)
				if not intros.is_empty():
					intros.sort()
					play_sfx(_pick_even("ash_wave_intro", intros), -2.0, true))

func ash_left_limit() -> float:
	return human_path[0].x

func _spawn_battlefield_actors() -> void:
	## Gate + Ash, shared by start_wave and the sandbox stage.
	gate = _make_unit("necronomicon", GameState.get_type_level("necronomicon"), Unit.Team.ALLY)
	gate.is_gate = true
	# The cage and its hit flash sit behind the Y-sorted combatants.
	gate.z_index = -2
	# gate_dx seats the WHOLE assembly (art, hit point, HP bar); dx ONLY — the baked book paint cannot move, so a dy would break the cage-book delta.
	var gate_dx := 0.0
	if _anchor_overrides.has("gate_dx"):
		gate_dx = float((_anchor_overrides["gate_dx"] as Dictionary).get("dx", 0.0))
	gate.position = _g(131.0 + gate_dx, ground_y(131.0))
	if absf(gate_dx) > 0.0001:
		print("[gate] Necronomicon assembly moved %+.1f world (gate_dx; enemies target the moved cage)" % gate_dx)
	var spr := Sprite2D.new()
	spr.texture = load("res://assets/map/gate.webp")
	spr.scale = Vector2(0.5, 0.5)  # 2px/world texture — verified vs footage
	spr.position = Vector2(-27.0, -66.8)
	gate.add_child(spr)
	# The gate art's white twin, hidden until _on_gate_damaged drives its alpha pulse.
	if ResourceLoader.exists("res://assets/map/gate_white_flash.webp"):
		_gate_flash = Sprite2D.new()
		_gate_flash.texture = load("res://assets/map/gate_white_flash.webp")
		_gate_flash.scale = Vector2(0.5, 0.5)
		_gate_flash.position = spr.position
		_gate_flash.z_index = 1
		_gate_flash.visible = false
		gate.add_child(_gate_flash)
	gate.died.connect(_on_gate_died)
	gate.damaged.connect(_on_gate_damaged)
	units_layer.add_child(gate)
	# LIMITATION: the BOOK is baked bg paint — keep editor drags within the alcove.
	for i in range(bg_pieces.size()):
		if str(bg_pieces[i].get("leaf")) == "gate":
			bg_pieces.remove_at(i)
			break
	bg_pieces.append({"leaf": "gate", "spr": gate,
		"authored": _g(131.0, ground_y(131.0)), "kind": "gate", "follow": "",
		"size": Vector2(46.0, 97.0), "center": Vector2(-27.0, -66.8)})

	# Ash runs in from the left edge of the courtyard at wave start (like the original),
	# Finish the authored jog before applying any held field order.
	ash = _make_unit("ash", GameState.get_type_level("ash"), Unit.Team.ALLY)
	ash.is_hero = true
	ash.equip_weapon("boomstick")  # the stump has 0 damage; boomstick is the gun
	# The bought melee weapon replaces the stump in the primary slot at wave start (supports switching Chainsaw <-> Iron Fist).
	var active_mw := GameState.get_active_melee_weapon()
	if active_mw != "":
		ash.equip_melee(active_mw)
	# Retail common/util.luc 824 and 850-852 use the authored path, before troop overrides.
	var first: Vector2 = _anchor_data_ends.get("ally_spawn", human_path[0])
	var start := ally_spawn_x + 30.0 if sandbox else first.x - 100.0
	if not sandbox:
		# Start off the actual left edge on both desktop and mobile.
		_update_camera_zoom()
		var half_width := get_viewport().get_visible_rect().size.x / (2.0 * camera.zoom.x)
		var edge := maxf(float(camera.limit_left),cam_min_x - half_width)
		start = minf(start,edge - 46.0)
	ash.position = _g(start, ground_y(start))
	ash.facing = 1.0
	# Keep Ash in the same foot-position Y sort as both armies.
	ash.walk_in_x = start if sandbox else first.x
	ash.intro_jogging = not sandbox
	ash.state = Unit.State.COMBAT if sandbox else Unit.State.WALK_IN
	ash.damaged.connect(_on_ash_damaged)
	ash.died.connect(_on_unit_died)  # _on_unit_died -> _finish_wave(false) on Ash
	units_layer.add_child(ash)

# ------------------------------------------------------- castle upgrades

func _spawn_catapults() -> void:
	## Level N owns posts idx 1..N (level 1 = the courtyard post).
	# UNTYPED loop on purpose: assigning a freed instance to a typed loop var is fatal and would abort before clear() purges the stale refs.
	for u in catapults:
		if is_instance_valid(u):
			u.queue_free()
	catapults.clear()
	var lvl := GameState.get_castle_level("catapults")
	if lvl <= 0:
		return
	var count: Variant = DB.get_stat("units", "catapults", "count", lvl)
	# The spawn-count default is ONE, not zero.
	var spawn_count := int(count) if count != null else 1
	var delay_v: Variant = DB.get_stat("units", "catapults", "delay", lvl)
	var stagger := float(delay_v) if delay_v != null else 2.0
	var idx_i := 0
	for cm: Dictionary in catapult_post_meta:
		if int(cm["idx"]) > spawn_count:
			continue  # the Lua spawn filter: unowned posts stay empty
		var post: Vector2 = cm["pos"]
		var u := _make_unit("catapults", lvl, Unit.Team.ALLY)
		u.is_catapult = true
		u.equip_weapon("catapults_weapon")
		u.attack_cooldown = float(idx_i) * stagger
		idx_i += 1
		# Render must NOT use the raw mapdata size — CATAPULT_RENDER re-derives it.
		var meta: Dictionary = CATAPULT_RENDER.get(int(cm["idx"]), {})
		u.body_scale = float(meta.get("scale", float(cm["scale"])))
		u.position = post + meta.get("seat", Vector2.ZERO)
		# Courtyard posts sort IN FRONT of the wall/curb masks; the tie resolves machine-first.
		u.z_index = int(cm["zi"])
		# Hold the SEATED spot, not the raw post — the x offset leaves a gap speed-0 machines can never close.
		u.walk_in_x = u.position.x
		u.died.connect(_on_unit_died)
		units_layer.add_child(u)
		catapults.append(u)

# ------------------------------------------------------------- the pit

func _inside_pit(x: float) -> bool:
	# Match the precision of Node2D.position at both exclusive endpoints.
	var bounds := Vector2(pit_x - 150.0, pit_x + 150.0)
	return x > bounds.x and x < bounds.y

func throw_into_pit(u: Unit) -> void:
	if is_instance_valid(u) and u.vortex_taken:
		return
	## Scoop radius 150 px; the lid opens while a body is in flight.
	if u == null or not is_instance_valid(u) or u.state == Unit.State.DEAD:
		return
	if not _inside_pit(u.position.x):
		return
	print("[pit] %s scooped at x=%.0f" % [u.unit_type, u.position.x])
	u.state = Unit.State.DEAD  # un-targetable for the flight (TEAM_NEUTRAL)
	enemies_killed += 1
	_drop_loot(u)
	award_enemy_death_gold(u, null)  # pit.lua: die() with no attacker -> 10% share
	play_unit_sound(u.unit_type, "death")
	if endless_mode and endless != null:
		endless.on_enemy_killed(u)
		endless.notify_died(u)
	pit_bodies += 1
	if pit_closed_sprite != null:
		pit_closed_sprite.visible = false
	if pit_open_sprite != null:
		pit_open_sprite.visible = true
	var t := PitThrow.new()
	t.main = self
	t.unit = u
	fx_layer.add_child(t)

func _pit_throw_done() -> void:
	# Death voice is played once on entry.
	pit_bodies = maxi(pit_bodies - 1, 0)
	if pit_bodies <= 0:
		if pit_closed_sprite != null:
			pit_closed_sprite.visible = true
		if pit_open_sprite != null:
			pit_open_sprite.visible = false

class PitThrow extends Node2D:
	## Drives the victim's own sprite; the Unit node is freed at the end.
	var main: Node2D
	var unit: Unit
	var _t := 0.0
	var _from := Vector2.ZERO
	var _dir := 1.0
	var _rot := 0.0
	var _initial_sprite_scale := Vector2.ONE
	const DUR := 0.9
	const UP_TIME := 0.55

	func _ready() -> void:
		if unit == null or not is_instance_valid(unit):
			_finish()
			return
		if unit.anim == null and unit.actor3d == null:
			_finish()
			return
		_from = unit.position
		_dir = signf(main.pit_x - _from.x)
		if _dir == 0.0:
			_dir = 1.0
		_rot = deg_to_rad(90.0 * (randi() % 3 + 1) * _dir)
		if unit.anim != null:
			_initial_sprite_scale = unit.anim.scale
			unit.anim.rotation = 0.0
			unit.anim.play(unit._idle_clip_name())
		else:
			unit.actor3d._root.rotation = 0.0
			unit._play_clip(unit._idle_clip_name())
		set_process(true)

	func _process(dt: float) -> void:
		_t += dt
		var unit_node := unit
		if unit_node == null or not is_instance_valid(unit_node):
			_finish()
			return
		var k := clampf(_t / DUR, 0.0, 1.0)
		# horizontal: smooth glide to the pit
		var x := lerpf(_from.x, main.pit_x, k)
		# vertical: rise 75px (0..0.55) then fall into the hole (0.55..0.9)
		var y := _from.y
		if k < UP_TIME / DUR:
			var ku := k * DUR / UP_TIME
			y = _from.y - 75.0 * sin(ku * PI * 0.5)
		else:
			var kd := (k * DUR - UP_TIME) / (DUR - UP_TIME)
			y = _from.y - 75.0 + 75.0 * kd * kd
		unit_node.position = Vector2(x, y)
		if unit_node.anim != null:
			unit_node.anim.rotation = _rot * k
			var kd2 := clampf((k * DUR - UP_TIME) / (DUR - UP_TIME), 0.0, 1.0)
			var s := 1.0 - 0.7 * kd2
			unit_node.anim.scale = _initial_sprite_scale * s
			unit_node.modulate = Color(1, 1, 1).lerp(Color(0, 0, 0), clampf((k - 0.8) / 0.2, 0.0, 1.0))
		elif unit_node.actor3d != null:
			unit_node.actor3d._root.rotation = _rot * k
			var kd3 := clampf((k * DUR - UP_TIME) / (DUR - UP_TIME), 0.0, 1.0)
			var s3 := 1.0 - 0.7 * kd3
			unit_node.actor3d.scale = Vector2.ONE * unit_node.body_scale * s3
			unit_node.modulate = Color(1, 1, 1).lerp(Color(0, 0, 0), clampf((k - 0.8) / 0.2, 0.0, 1.0))
		if _t >= DUR:
			unit_node.queue_free()
			_finish()

	func _finish() -> void:
		if unit != null and is_instance_valid(unit):
			unit.queue_free()
		main._pit_throw_done()
		queue_free()

func _spawn_wall_archers() -> void:
	# UNTYPED loop — same freed-instance trap as _spawn_catapults.
	for u in wall_archers:
		if is_instance_valid(u):
			u.queue_free()
	wall_archers.clear()
	var lvl := GameState.get_castle_level("inner_wall_archer")
	if lvl <= 0:
		return
	var count: Variant = DB.get_stat("units", "inner_wall_archer", "count", lvl)
	var delay_v: Variant = DB.get_stat("units", "inner_wall_archer", "delay", lvl)
	var stagger := float(delay_v) if delay_v != null else 1.0
	# Read live turret mask positions (including bg_piece_overrides such as backwall_mask_03 dx=+63)
	# so all 3 archers in BOTH towers stand squarely inside their stone battlements.
	var mask1_pos: Vector2 = BACKWALL_MASK_CENTERS.get("backwall_mask_01", Vector2(431.50, -364.75))
	var mask3_pos: Vector2 = BACKWALL_MASK_CENTERS.get("backwall_mask_03", Vector2(1013.75, -272.50))
	for bp: Dictionary in bg_pieces:
		var leaf := str(bp.get("leaf", ""))
		var spr: Node2D = bp.get("spr")
		if spr != null and is_instance_valid(spr):
			if leaf == "backwall_mask_01":
				mask1_pos = spr.position
			elif leaf == "backwall_mask_03":
				mask3_pos = spr.position
	for i in mini(int(count) if count != null else 0, wall_archer_posts.size()):
		var post: Vector2 = wall_archer_posts[i]
		var u := _make_unit("archer", lvl, Unit.Team.ALLY)
		u.is_wall_archer = true
		u.equip_weapon("wall_bow")
		u.attack_cooldown = float(i) * stagger
		u.body_scale = 1.0
		if post.x > 700.0:
			var rel_x := post.x - 1038.11
			var slot_dx := -26.0 if rel_x < -15.0 else (26.0 if rel_x > 15.0 else 0.0)
			u.position = Vector2(mask3_pos.x + slot_dx, mask3_pos.y + 16.0)
		else:
			var rel_x := post.x - 434.71
			var slot_dx := -28.0 if rel_x < -15.0 else (28.0 if rel_x > 15.0 else 0.0)
			u.position = Vector2(mask1_pos.x + slot_dx, mask1_pos.y + 18.0)
		u.z_index = wall_archer_post_z[i]
		# Hold the SEATED spot — a raw-post walk_in_x would let WALK_IN snap erase the offset.
		u.walk_in_x = u.position.x
		u.died.connect(_on_unit_died)
		units_layer.add_child(u)
		wall_archers.append(u)

func buy_castle_upgrade(type_name: String) -> bool:
	## Gold-buy the next level of a castle upgrade at its map fixture.
	var entry := DB.entry("units", type_name)
	if entry.is_empty():
		return false
	var unlock: Variant = entry.get("unlock_wave", 1)
	if GameState.current_wave < int(unlock):
		hud.flash_message("%s unlocks at wave %d" % [str(entry.get("title", type_name)), int(unlock)])
		return false
	var levels: Array = DB.get_levels("units", type_name)
	var next := GameState.get_castle_level(type_name) + 1
	if next > levels.size():
		hud.flash_message("Already maxed")
		return false
	var cost := int(levels[next - 1].get("cost", 0))
	if GameState.gold < cost:
		hud.flash_message("Need %d gold for %s" % [cost, str(entry.get("title", type_name))])
		return false
	GameState.add_gold(-cost)
	GameState.set_type_level(type_name, next)
	if type_name == "inner_wall_archer":
		_spawn_wall_archers()
	elif type_name == "catapults":
		_spawn_catapults()
	elif type_name == "the_pit":
		_update_pit_visibility()  # the pit art stands up the moment it is bought
	hud.flash_message("%s upgraded to level %d" % [str(entry.get("title", type_name)), next])
	return true

func _try_buy_fixture(screen: Vector2) -> bool:
	var world := _screen_to_world(screen)
	for t in ["inner_wall_archer", "catapults", "smithy"]:
		for pos: Vector2 in fixture_positions.get(t, []):
			if world.distance_to(pos) <= 45.0:
				return buy_castle_upgrade(t)
	return false

func _on_all_spawned() -> void:
	pass  # win check happens in _process once the field is clear

func on_wave_push() -> void:
	wave_push_count += 1
	hud.flash_push()
	# Retail assets.luc:317 push_sounds rotates all 3 big-wave Deadite shout lines evenly.
	play_sfx(_pick_even("wave_push_voice", [
		"objects_level_big_wave_deadite_death_to_the_mortals",
		"objects_level_big_wave_deadite_kill_the_mortals",
		"wave_push_stinger",
	]), 0.0, true)

func get_wave_unit_total(wave_num: int = 0) -> int:
	var w := DB.get_wave_data(wave_num if wave_num > 0 else GameState.current_wave)
	var n := 0
	for v: Dictionary in w.get("unit_stat", []):
		if not DB.entry("units", str(v.get("unit", ""))).is_empty():
			n += 1
	return n

func dlc_boss_w70_hp_scale(wave_num: int, is_insane: bool) -> float:
	## Wave 70..100 slight boss HP bump (+0% -> +15%; full +15% in Insane) applied to both Evil Ash and Evil Sheila.
	if is_insane:
		return 1.15
	if GameState.dlc_content and wave_num > 70:
		var t70 := clampf(float(wave_num - 70) / 30.0, 0.0, 1.0)
		return lerpf(1.00, 1.15, t70)
	return 1.0

func dlc_sheila_extra_scales(wave_num: int, is_insane: bool) -> Vector2:
	## Extra DLC Evil Sheila scaling stacked on top of wave/Insane scaling (and Insane Ch 10+ boss Lv 1-5):
	## - Wave 51..100 base: linearly up to +100% HP (2.0x) and +80% ATK (1.8x).
	## - Wave 70..100 extra: +0% -> +15% HP (1.15x -> 2.30x total) and +0% -> +40% ATK (1.40x -> 2.52x total,
	##   putting Evil Sheila per-hit damage slightly above Evil Ash: 3,780 vs 3,600 at W100; 6,048 vs 5,760 at Insane L5).
	## - Insane applies full max bonus.
	if is_insane:
		return Vector2(2.0 * 1.15, 1.8 * 1.40)
	if GameState.dlc_content and wave_num >= 51:
		var t50 := clampf(float(wave_num - 50) / 50.0, 0.0, 1.0)
		var t70 := clampf(float(wave_num - 70) / 30.0, 0.0, 1.0)
		return Vector2((1.0 + 1.0 * t50) * lerpf(1.00, 1.15, t70), (1.0 + 0.8 * t50) * lerpf(1.00, 1.40, t70))
	return Vector2.ONE

func spawn_enemy(type_name: String, lvl: int, silent_spawn_voice := false) -> Unit:
	var u := _make_unit(type_name, lvl, Unit.Team.ENEMY)
	var hp_sc := 1.0
	var dmg_sc := 1.0
	var is_insane := endless_mode and endless != null and endless.insane_mode
	if is_insane:
		var icfg := DB.insane_config()
		hp_sc = float(icfg.get("enemy_hp_scale", 3.606))
		dmg_sc = float(icfg.get("enemy_dmg_scale", 2.354))
	elif not endless_mode and GameState.dlc_content:
		var wd := DB.get_wave_data(GameState.current_wave)
		hp_sc = float(wd.get("enemy_hp_scale", 1.0))
		dmg_sc = float(wd.get("enemy_dmg_scale", 1.0))
	var is_boss: bool = type_name in ["evil_ash", "evil_sheila"]
	var trash_dmg_extra := 1.0
	if type_name == "evil_sheila" and (is_insane or (not endless_mode and GameState.dlc_content)):
		var sheila_extra := dlc_sheila_extra_scales(GameState.current_wave, is_insane)
		hp_sc *= sheila_extra.x
		dmg_sc *= sheila_extra.y
		u.sheila_lifesteal_pct = GameState.sheila_lifesteal_pct(GameState.current_wave, is_insane)
		if is_insane or GameState.current_wave >= 70:
			u.can_be_knocked_back = false
	elif type_name == "evil_ash" and (is_insane or (not endless_mode and GameState.dlc_content)):
		hp_sc *= dlc_boss_w70_hp_scale(GameState.current_wave, is_insane)
	elif not is_boss and GameState.dlc_content and (is_insane or (not endless_mode and GameState.current_wave >= 51)):
		# Proportional DLC scaling for non-boss enemy units:
		# - t50 ramps linearly W51..W100 (1/50..1.0; Insane = 1.0).
		# - t70 ramps linearly W70..W100 (0.0 through W70 -> 1.0 at W100; Insane = 1.0).
		# - Enemy shield skeletons: HP +0% -> +20% (W70..W100), Damage +0% -> +20% (W51..W100).
		# - Enemy archers (crossbow_skeleton): HP +0% -> +15% (W70..W100), Damage +0% -> +10% (W70..W100).
		# - Enemy support/spear durability (DLC W51..W100 / Insane):
		#   flute_skeleton x9.50 & drummer_skeleton x4.75 -> ~4 Ash Chainsaw hits across W51..W100 / Insane (4,752 HP at W100 vs 1,209 Chainsaw Lv20);
		#   spear_skeleton x1.5..3.5 on top of general +0%..+15% HP.
		# - General non-boss enemies: HP +0% -> +15% (W51..W100), Damage +0% -> +20% (W51..W100).
		var t50 := 1.0 if is_insane else clampf(float(GameState.current_wave - 50) / 50.0, 0.0, 1.0)
		var t70 := 1.0 if is_insane else clampf(float(GameState.current_wave - 70) / 30.0, 0.0, 1.0)
		if type_name == "crossbow_skeleton":
			hp_sc *= lerpf(1.00, 1.15, t70)
			trash_dmg_extra = lerpf(1.00, 1.10, t70)
		elif type_name == "shield_skeleton":
			hp_sc *= lerpf(1.00, 1.20, t70)
			trash_dmg_extra = lerpf(1.00, 1.20, t50)
		elif type_name == "flute_skeleton":
			hp_sc *= lerpf(1.00, 1.15, t50) * 9.50
			trash_dmg_extra = lerpf(1.00, 1.20, t50)
		elif type_name == "drummer_skeleton":
			hp_sc *= lerpf(1.00, 1.15, t50) * 4.75
			trash_dmg_extra = lerpf(1.00, 1.20, t50)
		elif type_name == "spear_skeleton":
			hp_sc *= lerpf(1.00, 1.15, t50) * lerpf(1.5, 3.5, t50)
			trash_dmg_extra = lerpf(1.00, 1.20, t50)
		elif type_name == "witch":
			# Enemy healer scales HP proportionally with enemy growth + support durability (350 -> 3,502 at W100/Insane),
			# and scales heal amount with enemy HP growth (50 -> 450 per cast) so witch healing stays meaningful without stalling.
			hp_sc *= lerpf(1.00, 1.15, t50) * lerpf(1.0, 2.0, t50)
			trash_dmg_extra = lerpf(1.00, 1.80, t50)
		else:
			hp_sc *= lerpf(1.00, 1.15, t50)
			trash_dmg_extra = lerpf(1.00, 1.20, t50)
	if hp_sc != 1.0:
		u.max_health = maxf(roundf(u.max_health * hp_sc), 1.0)
		u.health = u.max_health
	if (dmg_sc != 1.0 or trash_dmg_extra != 1.0 or (type_name == "witch" and hp_sc != 1.0)) and u._base_attack_damage != 0:
		if u._base_attack_damage < 0:
			# Scale enemy witch heal with enemy HP growth (base wave hp_sc * 1.15 * witch heal ramp -> 50..450 in DLC W51-100/Insane)
			# rather than lagging behind at base dmg_sc (50..150).
			var heal_sc := dmg_sc
			if type_name == "witch" and GameState.dlc_content and (is_insane or (not endless_mode and GameState.current_wave >= 51)):
				var t50_w := 1.0 if is_insane else clampf(float(GameState.current_wave - 50) / 50.0, 0.0, 1.0)
				var base_hp_sc := float(DB.insane_config().get("enemy_hp_scale", 4.35)) if is_insane else float(DB.get_wave_data(GameState.current_wave).get("enemy_hp_scale", 1.0))
				heal_sc = base_hp_sc * lerpf(1.00, 1.15, t50_w) * lerpf(1.00, 1.80, t50_w)
			u._base_attack_damage = mini(int(round(float(u._base_attack_damage) * heal_sc)), -1)
		else:
			u._base_attack_damage = maxi(int(round(float(u._base_attack_damage) * dmg_sc * trash_dmg_extra)), 1)
		u.attack_damage = int(round(float(u._base_attack_damage) * u._buff_factor))
	var near_center: bool = bool(DB.entry("units", type_name).get("spawns_near_center", false))
	var sx: float
	if near_center:
		sx = clampf((ally_spawn_x + enemy_spawn_x) * 0.5 + randf_range(-80.0, 80.0),
			ally_spawn_x + 120.0, enemy_spawn_x - 80.0)
	else:
		# Retail util.luc:826 createUnitOnPath: deadites spawn +75 inside the right archway and walk out cleanly past the arch pillar.
		sx = enemy_spawn_x + 75.0
	u.position = _g(sx, ground_y(sx))
	u.lane_offset = _next_slot(u.unit_type)
	u.position.y += u.lane_offset
	u.walk_in_x = sx if near_center else (enemy_spawn_x - randf_range(0.0, 22.0))
	u.died.connect(_on_unit_died)
	units_layer.add_child(u)
	if near_center:
		_spawn_poof(u)
	# Multi-boss simultaneous spawns play only once; separate spawns play again as soon as the previous boss voice finishes.
	if type_name == "evil_ash" or type_name == "evil_sheila":
		if not silent_spawn_voice and (_boss_voice_player == null or not _boss_voice_player.playing):
			play_boss_spawn_voice(type_name)
	else:
		play_unit_sound(type_name, "spawn")
	enemies_spawned_alive += 1
	if endless_mode:
		endless.on_enemy_spawned(type_name)
	return u

func unique_locked(type_name: String) -> bool:
	## True while the max allowed alive copies of this "unique" ally are on the field (DLC Wiseman scales 1->2->3).
	return int(_unique_alive.get(type_name, 0)) >= GameState.max_alive_for_unit(type_name)

func _mark_unique_spawned(type_name: String) -> void:
	if bool(DB.entry("units", type_name).get("unique", false)):
		_unique_alive[type_name] = int(_unique_alive.get(type_name, 0)) + 1

func _mark_unique_died(type_name: String) -> void:
	## Clear the button lock; the ordinary cooldown runs its own course from the cast.
	if _unique_alive.has(type_name):
		var left := int(_unique_alive[type_name]) - 1
		if left > 0:
			_unique_alive[type_name] = left
		else:
			_unique_alive.erase(type_name)

func summon_ally(type_name: String) -> bool:
	if wave_over or not GameState.unlocked("units",type_name) or not type_name in GameState.selected_units:
		return false
	if unique_locked(type_name):
		return false
	if button_cooldowns.get(type_name, 0.0) > 0.0:
		return false
	var cost := int(DB.get_stat("units", type_name, "iron_cost", 1))
	if iron < cost:
		return false
	iron -= cost
	var lvl := GameState.get_type_level(type_name)
	var u := _make_unit(type_name, lvl, Unit.Team.ALLY)
	var sx := float(_anchor_data_ends["ally_spawn"].x) - 100.0
	u.position = _g(sx, ground_y(sx))
	u.lane_offset = _next_slot(u.unit_type)
	u.position.y += u.lane_offset
	# Always walk strictly forward (right) on spawn so Henry & other allies never turn backward toward the gate.
	u.walk_in_x = sx + 100.0
	_mark_unique_spawned(type_name)
	u.died.connect(_on_unit_died)
	u.corpse_destroyed.connect(_on_unit_corpse_destroyed)
	units_layer.add_child(u)
	# Original cooldownbutton.luc:206 — units without a cooldown field (Arthur, Henry) have 0.0 s cooldown.
	# In DLC mode (post-Wave 50), Wiseman uses a 12 s cooldown; standard troops gain up to 40% CDR at max level.
	var cd: Variant = DB.get_stat("units", type_name, "cooldown", lvl)
	var cd_val := float(cd) if cd != null else 0.0
	if type_name == "wiseman" and GameState.dlc_upgrades_unlocked():
		cd_val = 12.0
	var cdr := GameState.troop_cooldown_reduction_pct(type_name, lvl)
	if cdr > 0.0 and cd_val > 0.0:
		cd_val *= (1.0 - cdr)
	button_cooldowns[type_name] = cd_val
	button_cooldown_max[type_name] = cd_val
	play_unit_sound(type_name, "spawn")
	_maybe_spawn_subordinates(u)
	if endless_mode:
		endless.on_ally_spawned(type_name)
	return true

func _make_unit(type_name: String, lvl: int, team: Unit.Team) -> Unit:
	return Unit.create(self, type_name, lvl, team)

# ------------------------------------------------------------- unit queries

# Per-frame 1D X-sorted spatial index of living combat targets (turns 300-unit O(N^2) scans into O(N log N)).
var _spatial_frame := -1
var _spatial_units := {Unit.Team.ALLY: [], Unit.Team.ENEMY: []}
var _spatial_xs := {Unit.Team.ALLY: PackedFloat32Array(), Unit.Team.ENEMY: PackedFloat32Array()}

func _ensure_spatial_index() -> void:
	var frame := Engine.get_process_frames()
	if _spatial_frame == frame and not _teams_dirty:
		return
	_spatial_frame = frame
	for t: int in [Unit.Team.ALLY, Unit.Team.ENEMY]:
		var list: Array = []
		for u: Unit in _team_objects(t as Unit.Team):
			if u.state == Unit.State.DEAD or u.vortex_taken or u.is_wall_archer or u.is_catapult or u.is_prop:
				continue
			if t == Unit.Team.ENEMY and u.state == Unit.State.WALK_IN and u.position.x > enemy_spawn_x + 12.0:
				continue
			list.append(u)
		# Insertion sort is O(N) on nearly-sorted battlefield arrays (faster than sort_custom closure overhead).
		var n := list.size()
		for i in range(1, n):
			var cur: Unit = list[i]
			var cx := cur.position.x
			var j := i - 1
			while j >= 0 and (list[j] as Unit).position.x > cx:
				list[j + 1] = list[j]
				j -= 1
			list[j + 1] = cur
		var xs := PackedFloat32Array()
		xs.resize(n)
		for i in n:
			xs[i] = (list[i] as Unit).position.x
		_spatial_units[t] = list
		_spatial_xs[t] = xs

func _lower_bound(xs: PackedFloat32Array, val: float) -> int:
	var lo := 0
	var hi := xs.size()
	while lo < hi:
		var mid := (lo + hi) >> 1
		if xs[mid] < val:
			lo = mid + 1
		else:
			hi = mid
	return lo

func _upper_bound(xs: PackedFloat32Array, val: float) -> int:
	var lo := 0
	var hi := xs.size()
	while lo < hi:
		var mid := (lo + hi) >> 1
		if xs[mid] <= val:
			lo = mid + 1
		else:
			hi = mid
	return lo

func get_closest_opposing(u: Unit) -> Unit:
	## Candidates closer than weapon_min_range must be SKIPPED or the wall defense softlocks (band check fails every frame).
	var statics: bool = u.is_wall_archer or u.is_catapult  # hold their post — never advance
	var opposing: Unit.Team = Unit.Team.ENEMY if u.team == Unit.Team.ALLY else Unit.Team.ALLY
	_ensure_spatial_index()
	var list: Array = _spatial_units[opposing]
	var xs: PackedFloat32Array = _spatial_xs[opposing]
	var n := list.size()
	if n == 0:
		return null
	var ux := u.position.x
	# Fast O(log N) binary search for standard frontline allies and enemies.
	if not statics and u.weapon_min_range <= 0.0:
		var best: Unit = null
		var best_d := INF
		if u.team == Unit.Team.ALLY:
			var start := _lower_bound(xs, ux - 8.0)
			for i in range(start, n):
				var other: Unit = list[i]
				if other.state == Unit.State.DEAD or other.vortex_taken:
					continue
				var ox := other.position.x
				if ox < ux - 8.0:
					continue
				var d := absf(ox - ux)
				if d < best_d:
					best_d = d
					best = other
				if ox >= ux and best != null:
					break  # further enemies are strictly farther right
		else:
			var hi := _upper_bound(xs, ux + 8.0) - 1
			for i in range(hi, -1, -1):
				var other: Unit = list[i]
				if other.state == Unit.State.DEAD or other.vortex_taken:
					continue
				var ox := other.position.x
				if not other.is_gate and ox > ux + 8.0:
					continue
				var d := absf(ox - ux)
				if d < best_d:
					best_d = d
					best = other
				if ox <= ux and best != null:
					break  # further allies are strictly farther left
			if best == null and gate != null and is_instance_valid(gate) and gate.state != Unit.State.DEAD and not gate.vortex_taken:
				best = gate
		return best
	# Static wall archers / catapults / min_range band queries.
	var best_s: Unit = null
	var best_sd := INF
	var lo_s := _lower_bound(xs, ux) if u.is_catapult else _lower_bound(xs, ux - u.weapon_range)
	var hi_s := _upper_bound(xs, ux + u.weapon_range) if statics else n
	for i in range(lo_s, mini(hi_s, n)):
		var other: Unit = list[i]
		if other.state == Unit.State.DEAD or other.vortex_taken:
			continue
		var ox := other.position.x
		if u.is_catapult and ox < ux:
			continue
		var d := absf(ox - ux)
		if u.weapon_min_range > 0.0 and d < u.weapon_min_range:
			continue
		if statics and d > u.weapon_range:
			continue
		if d < best_sd:
			best_sd = d
			best_s = other
	return best_s

# Units choose their team before insertion. Replace the arrays on roster changes
# so a spawn during damage resolution cannot mutate an in-flight iteration.
var _teams_dirty := true
var _teams := {}
func _dirty_teams() -> void:
	_teams_dirty = true
	_spatial_frame = -1

func _team_objects(team: Unit.Team) -> Array:
	if _teams_dirty:
		_teams = {Unit.Team.ALLY: [], Unit.Team.ENEMY: []}
		for child in units_layer.get_children():
			if child is Unit and not child.is_queued_for_deletion():
				_teams[child.team].append(child)
		_teams_dirty = false
	return _teams[team]

func enemies_alive() -> int:
	var n := 0
	for u: Unit in _team_objects(Unit.Team.ENEMY):
		if u.state != Unit.State.DEAD:
			n += 1
	return n

func get_front_line_ratio() -> float:
	## LuaMainGame.adjust_difficulty front-line math over ALLY path extents.
	var farthest := ally_spawn_x
	for u: Unit in _team_objects(Unit.Team.ALLY):
		if u.state == Unit.State.DEAD or u.is_gate or u.is_wall_archer or u.is_catapult:
			continue
		farthest = maxf(farthest, u.position.x)
	var closest := enemy_spawn_x
	for u: Unit in _team_objects(Unit.Team.ENEMY):
		if u.state == Unit.State.DEAD:
			continue
		closest = minf(closest, u.position.x)
	closest = minf(closest, human_path[-1].x)
	var front_line: float = maxf((farthest + closest) * 0.5, farthest)
	return clampf((front_line - ally_spawn_x) / (human_path[-1].x - ally_spawn_x), 0.0, 1.0)

# --------------------------------------------------------------- projectiles

func is_world_x_in_view(wx: float, margin := 24.0) -> bool:
	## True when world X lies within the player's current camera viewport (plus optional body margin).
	if camera == null or not is_instance_valid(camera):
		return true
	var vp := get_viewport()
	if vp == null:
		return true
	var half_w := vp.get_visible_rect().size.x * 0.5 / maxf(camera.zoom.x, 0.01)
	var cx := camera.get_screen_center_position().x
	return absf(wx - cx) <= half_w + margin

func spawn_projectile(shooter: Unit, target: Unit, target_pos := Vector2.ZERO) -> void:
	var ammo := shooter.ammo_name
	var p := Projectile.new()
	p.main = self
	p.from = shooter.position + Vector2(shooter.facing * 10.0, -shooter.height * shooter.body_scale * 0.62)
	p.target = target
	var speed: Variant = DB.get_stat("ammo", ammo, "speed", shooter.level)
	p.speed = float(speed) if speed != null else 400.0
	p.damage = shooter._effective_outgoing_damage(shooter.attack_damage)
	p.arching = str(DB.get_stat("ammo", ammo, "trajectory", shooter.level)) == "arching"
	var sr: Variant = DB.get_stat("ammo", ammo, "splash_range", shooter.level)
	p.splash_range = float(sr) if sr != null else 0.0
	p.hit_ground = DB.get_stat("ammo", ammo, "hit_ground", shooter.level) == true
	p.flaming = DB.get_stat("ammo", ammo, "flaming", shooter.level) == true
	p.explosive = DB.get_stat("ammo", ammo, "explosive", shooter.level) == true
	var fdps: Variant = DB.get_stat("ammo", ammo, "flame_dps", shooter.level)
	p.flame_dps = float(fdps) if fdps != null else 0.0
	p.team = shooter.team
	p.source = shooter
	if shooter.is_hero and GameState.dlc_content:
		p.slow_pct = GameState.ash_slow_pct(shooter.level)
		p.slow_dur = GameState.ash_slow_duration(shooter.level) if p.slow_pct > 0.0 else 0.0
		p.slow_from_tower = false
	elif shooter.is_wall_archer and GameState.FEATURE_DLC_TOWER_SLOW and GameState.dlc_upgrades_unlocked():
		p.slow_pct = GameState.wall_archer_slow_pct(shooter.level)
		p.slow_dur = GameState.wall_archer_slow_duration(shooter.level) if p.slow_pct > 0.0 else 0.0
		p.slow_from_tower = true
	p.tex = _ammo_texture(ammo, shooter.level)
	p.spr_scale = _ammo_sprite_scale(ammo, shooter.level, p.tex)
	# The ammo-part hooks load.lua sets on PartAmmo (knockback, fired/impact sounds, script).
	var kb: Variant = DB.get_stat("ammo", ammo, "knockback_multiplier", shooter.level)
	p.knockback_mult = float(kb) if kb != null else -1.0
	p.ammo_name = ammo
	p.ammo_script = str(DB.get_stat("ammo", ammo, "script", shooter.level))
	var suppress_enemy_healer_sfx: bool = shooter.team == Unit.Team.ENEMY \
		and (shooter.is_healer or p.damage < 0) \
		and not is_world_x_in_view(shooter.position.x)
	var dds: Variant = DB.get_stat("ammo", ammo, "on_deal_damage_sound", shooter.level)
	p.on_deal_damage_sounds = "" if suppress_enemy_healer_sfx else (str(dds) if dds != null else "")
	var fired: Variant = DB.get_stat("ammo", ammo, "on_fired_sound", shooter.level)
	if not suppress_enemy_healer_sfx and fired != null and str(fired) != "" and (p.ammo_script != "catapult_ammo" or allow_fx("launch", 100)):
		play_uri_list(str(fired))
	# Cache the destination at spawn (the engine's aim cache is write-once) — a mid-flight death must not fling the shot off-screen.
	var t_valid := target != null and is_instance_valid(target)
	var t_pos := target_pos if target_pos != Vector2.ZERO \
		else (target.position if t_valid else Vector2.ZERO)
	if p.hit_ground or not t_valid:
		p._cached_dest = Vector2(t_pos.x, -ground_y(t_pos.x))
	else:
		p._cached_dest = t_pos + Vector2(0, -target.height * target.body_scale * 0.6)
	p._has_dest = true
	fx_layer.add_child(p)
	_projectiles.append(p)

func _ammo_texture(ammo: String, lvl: int) -> Texture2D:
	var leaf := str(DB.get_stat("ammo", ammo, "texture", lvl)).get_file()
	for folder in ["ammo", "fx"]:
		if leaf != "" and ResourceLoader.exists("res://assets/%s/%s.webp" % [folder, leaf]):
			return load("res://assets/%s/%s.webp" % [folder, leaf])
	return null

func _ammo_sprite_scale(ammo: String, lvl: int, tex: Texture2D) -> float:
	## World draw width / diffuse width (AMMO_WORLD_WIDTH); unknown leaves keep EFFECT_TEXEL.
	if tex == null:
		return EFFECT_TEXEL
	var leaf := str(DB.get_stat("ammo", ammo, "texture", lvl)).get_file()
	var world_w: Variant = AMMO_WORLD_WIDTH.get(leaf)
	return float(world_w) / float(tex.get_width()) if world_w != null else EFFECT_TEXEL

func _pick_even(bucket: String, choices: Array) -> String:
	## Shuffle-bag picker: guarantees strictly equal frequency and avoids consecutive repeats.
	if choices.is_empty():
		return ""
	if choices.size() == 1:
		return str(choices[0])
	var bag: Array = _shuffle_bags.get(bucket, [])
	if bag.is_empty():
		bag = choices.duplicate()
		bag.shuffle()
		var last: String = str(_shuffle_bags.get(bucket + "__last", ""))
		if last != "" and str(bag[bag.size() - 1]) == last and bag.size() > 1:
			var tmp: Variant = bag[0]
			bag[0] = bag[bag.size() - 1]
			bag[bag.size() - 1] = tmp
	var picked := str(bag.pop_back())
	_shuffle_bags[bucket] = bag
	_shuffle_bags[bucket + "__last"] = picked
	return picked

func play_uri(uri: String, is_voice := false) -> bool:
	## Assets URI -> manifest key: trim "sound/", "/" -> "_", lowercased. Returns true if found.
	if uri == "":
		return false
	var key := uri.trim_prefix("sound/").replace("/", "_").to_lower()
	if _sfx_meta != null and _sfx_meta.has(key):
		play_sfx(key, 0.0, is_voice)
		return true
	var alt := key.replace("-", "_")
	if alt != key and _sfx_meta != null and _sfx_meta.has(alt):
		play_sfx(alt, 0.0, is_voice)
		return true
	return false

var _uri_split_cache := {}

func play_uri_list(uri_list: String, fallback_prefix := "", is_voice := false) -> void:
	## Semicolon list (often with a trailing ";"): plays evenly via shuffle bag, with optional fallback.
	var arr: Array = _uri_split_cache.get(uri_list, [])
	if arr.is_empty():
		var parts := uri_list.split(";", false)
		if parts.is_empty():
			return
		for p: String in parts:
			arr.append(p.strip_edges())
		_uri_split_cache[uri_list] = arr
	var picked := _pick_even("uri:" + uri_list, arr)
	if not play_uri(picked, is_voice) and fallback_prefix != "":
		if _sfx_meta != null and _sfx_meta.has(fallback_prefix):
			play_sfx(fallback_prefix, -3.0, is_voice)
		else:
			play_sfx_like(fallback_prefix, -3.0, is_voice)

func splash_damage(center_x: float, radius: float, damage: int, source: Unit,
		direct_target: Unit = null, flame_dps := 0.0, slow_pct := 0.0, slow_dur := 0.0,
		slow_from_tower := false, vuln_pct := 0.0, vuln_dur := 0.0, vuln_from_spell := false) -> void:
	## Splash packet: damage*0.6 floored, knockback zeroed, flame_dps KEPT — splash victims of flaming ammo ignite too.
	var splash := int(floor(float(damage) * 0.6))
	if splash == 0:
		return
	var opposing: Unit.Team = Unit.Team.ENEMY if source.team == Unit.Team.ALLY else Unit.Team.ALLY
	_ensure_spatial_index()
	var list: Array = _spatial_units[opposing]
	var xs: PackedFloat32Array = _spatial_xs[opposing]
	var n := list.size()
	var lo := _lower_bound(xs, center_x - radius - 24.0)
	var hi := _upper_bound(xs, center_x + radius + 24.0)
	for i in range(lo, mini(hi, n)):
		var u: Unit = list[i]
		if u == direct_target or not is_instance_valid(u) or u.vortex_taken or u.state == Unit.State.DEAD:
			continue
		if absf(u.position.x - center_x) <= radius:
			u.take_damage(splash, source, 0.0, true, flame_dps)
			if slow_pct > 0.0 and slow_dur > 0.0 and u.team == Unit.Team.ENEMY:
				u.apply_slow(slow_pct, slow_dur, slow_from_tower)
			if vuln_pct > 0.0 and vuln_dur > 0.0 and u.team == Unit.Team.ENEMY:
				u.apply_vulnerability(vuln_pct, vuln_dur, vuln_from_spell)

func try_pit_scoop(u: Unit) -> void:
	## The pit exists only once the_pit is owned; nothing can be scooped before that (--pitdemo forces it).
	if u.team == Unit.Team.ENEMY \
			and (GameState.get_castle_level("the_pit") > 0 or Dbg.args.has("pitdemo")):
		throw_into_pit(u)

func _update_pit_visibility() -> void:
	## The pit art stands only once the_pit is owned; open/closed follows the in-flight body.
	var shown := GameState.get_castle_level("the_pit") > 0 or Dbg.args.has("pitdemo")
	if pit_overlay_sprite != null:
		pit_overlay_sprite.visible = shown  # hide the whole pit contraption
	if pit_closed_sprite != null:
		pit_closed_sprite.visible = shown and pit_bodies <= 0
	if pit_open_sprite != null:
		pit_open_sprite.visible = shown and pit_bodies > 0

func _debris_log() -> bool:
	return Dbg.args.has("debrislog")

class PoppedItem extends Node2D:
	## Pops up 0.2 s, falls 0.4 s landing exactly on the ground line, fades 1.0 s.
	const HALF_ARC := 0.2
	const Y_LAUNCH := 25.0
	const X_LAUNCH := 15.0
	const FLIGHT := HALF_ARC + HALF_ARC * 2.0   # 0.6 s
	const FADE := 1.0
	var ground_y := 0.0
	var _start := Vector2.ZERO
	var _t := 0.0
	var _spr: Sprite2D

	func _ready() -> void:
		_start = position
		_spr = Sprite2D.new()
		_spr.texture = load("res://assets/items/%s" % str(get_meta("tex", "")))
		# Scale = OBJ aabb width / texture width * unit body_scale (clamped so unscaled OBJs never pop giant).
		var body_sc := float(get_meta("body_scale", 1.0))
		var item_scale := EFFECT_TEXEL * body_sc
		var mesh := GrannyActor3D.load_item_mesh(str(get_meta("obj", "")))
		if mesh != null and _spr.texture != null and mesh.get_aabb().size.x > 0.0:
			item_scale = minf(
				(mesh.get_aabb().size.x / float(_spr.texture.get_width())) * body_sc,
				EFFECT_TEXEL * 1.15 * maxf(body_sc, 0.5)
			)
		_spr.scale = Vector2.ONE * clampf(item_scale, 0.12, 0.85)
		_spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		add_child(_spr)

	func _process(dt: float) -> void:
		_t += dt
		if _t >= FLIGHT + FADE:
			queue_free()
			return
		if _t <= HALF_ARC:
			# fly up: Y by -y_launch_offset (Fall), X by +2*x_launch (Lerp)
			var k := _t / HALF_ARC
			var fall := 1.0 - (1.0 - k) * (1.0 - k)  # InterpAction.Fall
			position = _start + Vector2(2.0 * X_LAUNCH * k, -Y_LAUNCH * fall)
		elif _t <= FLIGHT:
			# fly down: to the ground line (Ramp), X by +x_launch more (Lerp)
			var k2 := (_t - HALF_ARC) / (HALF_ARC * 2.0)
			var ramp := k2 * k2  # InterpAction.Ramp
			var top := _start + Vector2(2.0 * X_LAUNCH, -Y_LAUNCH)
			position = top + Vector2(X_LAUNCH * k2, (ground_y - top.y) * ramp)
		else:
			position = Vector2(_start.x + 3.0 * X_LAUNCH, ground_y)
			modulate.a = 1.0 - (_t - FLIGHT) / FADE
		# RotateOffset(half_arc_time * 2, Lerp, -90 deg) runs through the flight
		_spr.rotation = deg_to_rad(-90.0) * clampf(_t / (HALF_ARC * 2.0), 0.0, 1.0)

func spawn_popped_item(pos: Vector2, ground_line_y: float, tex_path: String, obj_name := "", body_sc := 1.0) -> void:
	## obj_name sizes the sprite to the equipped mesh's world footprint.
	if fx_layer != null and fx_layer.get_child_count() >= 85:
		return
	var p := PoppedItem.new()
	p.position = pos
	p.ground_y = ground_line_y
	p.set_meta("tex", tex_path.get_file())
	p.set_meta("body_scale", body_sc)
	if obj_name != "":
		p.set_meta("obj", obj_name)
	fx_layer.add_child(p)

class Projectile extends Node2D:
	var main: Node2D
	var from: Vector2
	var target: Unit
	var speed := 400.0
	var damage := 0
	var arching := false
	var knockback_mult := 0.0  # DIRECT hit only (splash knockback is zeroed in splash_damage)
	var splash_range := 0.0
	var hit_ground := false   # lobbed (rocks): land at the target's ground spot
	var flaming := false
	var explosive := false
	var flame_dps := 0.0
	var slow_pct := 0.0
	var slow_dur := 0.0
	var slow_from_tower := false
	var team := 0
	var source: Unit
	var ammo_name := ""            # the firing weapon's ammo (data-driven fx hooks)
	var ammo_script := ""          # ammo.json script (catapult_ammo / explosive_arrow_ammo)
	var on_deal_damage_sounds := ""  # semicolon sound URI list, played at impact
	var lob_target_x := 0.0   # fixed ground impact point (catapult volley)
	var tex: Texture2D        # real extracted ammo art (assets/ammo)
	var spr_scale := EFFECT_TEXEL  # assets.lua draw size / diffuse width (FINAL-04b)
	var _spr: Sprite2D
	var _cached_dest := Vector2.ZERO  # PartAmmo cached aim point (+0x40)
	var _has_dest := false
	var _t := 0.0

	func _ready() -> void:
		position = from  # spawn at the shooter (the node defaults to Vector2.ZERO)
		if tex != null:
			_spr = Sprite2D.new()
			_spr.texture = tex
			_spr.scale = Vector2.ONE * spr_scale  # assets.lua ammo draw size
			_spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			add_child(_spr)

	func _process(dt: float) -> void:
		if arching or hit_ground:
			_ballistic_tick(dt)
			return
		if not _has_dest:
			position.x += speed * dt * (1 if position.x < main.world_rect.end.x else -1)
			if not main.world_rect.has_point(position):
				_die()
			return
		var dest := _aim_point()
		var to := dest - position
		var step := speed * dt
		if to.length() <= step + 2.0:
			_impact(dest.x)
			return
		position += to.normalized() * step
		rotation = to.angle()  # straight shots pitch along the flight vector
		_t += dt
		queue_redraw()

	func _ballistic_tick(dt: float) -> void:
		## Y-down port of the engine's per-tick ballistic solve (500 px/s^2 gravity).
		var dest := _aim_point()
		if not _has_dest:
			# target gone before any aim was cached: fly on a bit then fizzle
			position.x += speed * dt * (1 if position.x < main.world_rect.end.x else -1)
			if not main.world_rect.has_point(position):
				_die()
			return
		var dx := dest.x - position.x
		var t_flight := absf(dx) / maxf(speed, 1.0)
		if t_flight <= dt:
			_impact(dest.x)
			return
		var dir := signf(dx)
		# Y-down port of the Y-up solve (v0y_up = dy_up/T + 250T).
		var v0y := (dest.y - position.y) / t_flight - 250.0 * t_flight
		var vy := v0y + 500.0 * dt
		if _spr != null:
			rotation = Vector2(dir * speed, vy).angle()
		position += Vector2(dir * speed * dt, vy * dt + 250.0 * dt * dt)
		_t += dt

	func _aim_point() -> Vector2:
		## Re-aims while the target lives; holds the cached destination once dead/freed.
		if hit_ground:
			if lob_target_x != 0.0:
				_cached_dest = Vector2(lob_target_x, -main.ground_y(lob_target_x))
				_has_dest = true
			elif target != null and is_instance_valid(target) and target.state != Unit.State.DEAD:
				_cached_dest = Vector2(target.position.x, -main.ground_y(target.position.x))
				_has_dest = true
		elif target != null and is_instance_valid(target) and target.state != Unit.State.DEAD:
			_cached_dest = target.position + Vector2(0, -target.height * target.body_scale * 0.6)
			_has_dest = true
		return _cached_dest

	func _impact(land_x: float) -> void:
		if hit_ground:
			if on_deal_damage_sounds == "" and main.allow_fx("rock", 145):
				main.play_sfx_like("rocks_impact", -2.0)
			main._shake = 0.35
		var impact_y := position.y
		if damage < 0:
			# Negative damage HEALS its own team and must NEVER mend an opposing unit.
			if target != null and is_instance_valid(target) and target.state != Unit.State.DEAD \
					and target.team == team:
				target.heal(-damage)
				main._spawn_heal_signs(target)
			_die()
			return
		# Exact 2011 Payload parity (load.luc:305 + ammo.luc + catapult_ammo.luc:32-48):
		# - rocks & flaming_rocks: knockback_multiplier = 5.0 (probabilistic PartHealth::takeDamage KB), splash_range = 0.0
		# - explosive_rocks: knockback_multiplier = 0.0, splash_range = 25.0 (guaranteed 50 px splash KB in _catapult_ammo_impact)
		var is_catapult_ammo := ammo_script == "catapult_ammo"
		if target != null and is_instance_valid(target) and target.state != Unit.State.DEAD:
			target.take_damage(damage, source, knockback_mult, true, flame_dps, false, false, is_catapult_ammo)
			if slow_pct > 0.0 and slow_dur > 0.0 and target.team == Unit.Team.ENEMY:
				target.apply_slow(slow_pct, slow_dur, slow_from_tower)
		if ammo_script == "catapult_ammo":
			_catapult_ammo_impact(land_x, impact_y)
		elif ammo_script == "explosive_arrow_ammo" or explosive:
			_spawn_arrow_explode()
		# Catapult ammo bypasses the generic splash (its Lua loops its own victims).
		if splash_range > 0.0 and ammo_script != "catapult_ammo":
			main.splash_damage(land_x, splash_range, damage, source,
				target if target != null and is_instance_valid(target) else null,
				flame_dps, slow_pct, slow_dur, slow_from_tower)
		if on_deal_damage_sounds != "" and (ammo_script != "catapult_ammo" or main.allow_fx("rock", 145)):
			main.play_uri_list(on_deal_damage_sounds)
		_die()

	func _catapult_ammo_impact(land_x: float, impact_y: float) -> void:
		## Fixed 50 px punt — the ammo's knockback_multiplier is never consulted.
		if splash_range > 0.0:
			var opposing: Unit.Team = Unit.Team.ENEMY if team == Unit.Team.ALLY \
				else Unit.Team.ALLY
			for u: Unit in main._team_objects(opposing):
				if u.state == Unit.State.DEAD or not u.can_be_knocked_back \
						or u.stumble_time > 0.0:  # orders:isBeingKnockedBack()
					continue
				if absf(u.position.x - land_x) > splash_range:
					continue
				u.apply_knockback(Unit.PUSH_RANGE, Unit.PUSH_SECONDS)
		# Static texture pop stays as the headless/mobile/swarm fallback to avoid transient 3D SubViewport churn.
		var allow_3d_fx: bool = not PauseMenu.is_mobile() and GrannyActor3D.live_actor_count() < GrannyActor3D.max_3d_budget() and (main.fx_layer == null or int(main.fx_layer.get_child_count()) < 50)
		if allow_3d_fx and main._spawn_granny_effect(
				"mesh/objects/ammo/effects/catapult_explosion_effect.gr2",
				"explode", Vector2(land_x, impact_y), main.Z_FG,
				"res://assets/fx/catapult_explosion.webp") != null:
			return
		main._spawn_catapult_explosion_2d(Vector2(land_x, impact_y))

	static var _arrow_explode_frames: SpriteFrames = null

	func _spawn_arrow_explode() -> void:
		## Staged sheet: 12 frames of 90x90, frame 0 = TOP-left cell (cached statically across impacts).
		if main.fx_layer != null and main.fx_layer.get_child_count() >= 90:
			return
		if _arrow_explode_frames == null:
			if not ResourceLoader.exists("res://assets/fx/arrow_explode.webp"):
				return
			var tex: Texture2D = load("res://assets/fx/arrow_explode.webp")
			if tex == null:
				return
			var frames := SpriteFrames.new()
			frames.set_animation_speed("default", 20.0)  # 1 / 0.05 s
			frames.set_animation_loop("default", false)
			for i in 12:
				var at := AtlasTexture.new()
				at.atlas = tex
				at.region = Rect2(float(i % 3) * 90.0, float(i / 3) * 90.0, 90.0, 90.0)
				frames.add_frame("default", at)
			_arrow_explode_frames = frames
		var boom := AnimatedSprite2D.new()
		boom.sprite_frames = _arrow_explode_frames
		boom.scale = Vector2.ONE * EFFECT_TEXEL
		boom.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		boom.position = position  # the Lua's +2 z is draw-order: z_index covers it
		boom.z_index = main.Z_FG
		main.fx_layer.add_child(boom)
		boom.play("default")
		var tw := boom.create_tween()
		tw.tween_interval(0.6)  # DestroyAction(0.6)
		tw.tween_callback(boom.queue_free)

	func _die() -> void:
		main._projectiles.erase(self)
		queue_free()

	func _draw() -> void:
		if tex != null:
			return  # real ammo sprite renders the projectile
		if hit_ground:
			draw_circle(Vector2.ZERO, 5.0, Color(0.55, 0.5, 0.45))
			return
		# flaming arrows/rocks glow orange (ammo texture swaps arrow->flaming_arrow)
		draw_line(Vector2(-5, 0), Vector2(5, 0),
			Color(1.0, 0.5, 0.15) if flaming else Color(0.85, 0.75, 0.5), 2.0)

# --------------------------------------------------------------- spell fx

const VORTEX_SOUND_DELAY := 0.08

func queue_vortex_death(kind: String) -> void:
	# Keep rewards and removal on the absorption frame. Never retain the victim.
	var token := _battle_generation
	get_tree().create_timer(VORTEX_SOUND_DELAY, false).timeout.connect(func() -> void:
		if token == _battle_generation:
			play_unit_sound(kind, "death"))

# Allocate the book viewport once at wave loading, and suspend it between casts.
var _vortex_actor: GrannyActor3D
var _vortex_owner: Node

func _prepare_vortex_actor() -> void:
	if is_instance_valid(_vortex_actor) or not GrannyActor3D.supports_model("mesh/objects/spells/vortex_book.gr2"):
		return
	var actor := GrannyActor3D.new()
	if not actor.setup("mesh/objects/spells/vortex_book.gr2",load("res://assets/units/vortex_book.webp")):
		actor.free()
		return
	_vortex_actor = actor
	actor._root.position = Vector2.ZERO
	actor.hide()
	actor.set_render_active(false)
	actor.park_gpu(true)
	actor.process_mode = Node.PROCESS_MODE_DISABLED
	add_child(actor)

func acquire_vortex(owner: Node, at: Vector2) -> GrannyActor3D:
	_prepare_vortex_actor()
	if not is_instance_valid(_vortex_actor) or is_instance_valid(_vortex_owner):
		return null
	_vortex_owner = owner
	var actor := _vortex_actor
	actor.position = at
	actor.scale = Vector2.ONE
	actor.modulate = Color.WHITE
	actor.process_mode = Node.PROCESS_MODE_INHERIT
	actor.park_gpu(false)
	actor.set_render_active(true)
	actor.show()
	actor.play_clip("idle",false,0.0,true)
	owner.tree_exiting.connect(_release_vortex.bind(owner),CONNECT_ONE_SHOT)
	return actor

func _release_vortex(owner: Node) -> void:
	if _vortex_owner == owner:
		_vortex_owner = null
		if is_instance_valid(_vortex_actor):
			_vortex_actor.hide()
			_vortex_actor.set_render_active(false)
			_vortex_actor.park_gpu(true)
			_vortex_actor.process_mode = Node.PROCESS_MODE_DISABLED

# Pre-allocate the magic_words 3D viewport once at wave loading to eliminate fizzle/cast frame hitches.
var _magic_words_actor: GrannyActor3D
var _magic_words_tween: Tween

func _prepare_magic_words_actor() -> void:
	if DisplayServer.get_name() == "headless":
		return
	if is_instance_valid(_magic_words_actor) or not GrannyActor3D.supports_model("mesh/objects/spells/magic_words.gr2"):
		return
	var tex_path := "res://assets/units/magic_words.webp"
	if not ResourceLoader.exists(tex_path):
		return
	var actor := GrannyActor3D.new()
	if not actor.setup("mesh/objects/spells/magic_words.gr2", load(tex_path)):
		actor.free()
		return
	_magic_words_actor = actor
	actor.z_index = Z_FG
	actor.hide()
	actor.set_render_active(false)
	actor.park_gpu(true)
	actor.process_mode = Node.PROCESS_MODE_DISABLED
	add_child(actor)

func _play_magic_words_effect(clip: String) -> void:
	if DisplayServer.get_name() == "headless" or ash == null or not is_instance_valid(ash):
		return
	_prepare_magic_words_actor()
	if not is_instance_valid(_magic_words_actor):
		return
	if _magic_words_tween != null and _magic_words_tween.is_valid():
		_magic_words_tween.kill()
	var actor := _magic_words_actor
	if actor.get_parent() != ash:
		actor.reparent(ash, false)
	actor.position = Vector2.ZERO
	actor.z_index = Z_FG
	actor.process_mode = Node.PROCESS_MODE_INHERIT
	actor.park_gpu(false)
	actor.set_render_active(true)
	actor.show()
	actor.play_clip(clip, false, 0.0, true)
	var dur := maxf(actor.get_clip_length(clip), 0.1)
	var tw := actor.create_tween()
	_magic_words_tween = tw
	tw.tween_interval(dur)
	tw.tween_callback(_park_magic_words_actor)

func _park_magic_words_actor() -> void:
	if _magic_words_tween != null and _magic_words_tween.is_valid():
		_magic_words_tween.kill()
	_magic_words_tween = null
	if not is_instance_valid(_magic_words_actor):
		return
	if _magic_words_actor.get_parent() != self:
		_magic_words_actor.reparent(self, false)
	_magic_words_actor.hide()
	_magic_words_actor.set_render_active(false)
	_magic_words_actor.park_gpu(true)
	_magic_words_actor.process_mode = Node.PROCESS_MODE_DISABLED

class VortexSuck extends Node2D:
	## The suck clock starts only once the book strikes (0.667 s into idle).
	const STRIKE_AT := 0.667  # Unit.STRIKE_TIMES["vortex_book"]["idle"]
	var main: Node2D
	var book_x := 0.0
	var ground_y := 0.0
	var pull_duration := 0.0     # DLC Lv 11-15 continuous gather pull duration (2.0s..4.0s; 0.0 = vanilla)
	var victims: Array = []
	var origins := PackedVector2Array()
	var _t := 0.0
	var _book3d: GrannyActor3D  # the real book model (windowed runs)
	var _book: AnimatedSprite2D  # baked-strip fallback (headless/no model)
	var _ss := 2.0
	var _fade := 1.0

	func _ready() -> void:
		for u: Unit in victims:
			origins.append(u.position)
		_book3d = main.acquire_vortex(self,Vector2(book_x,ground_y))
		if _book3d == null:
			var meta: Dictionary = DB.load_json("res://data/unit_anims.json").get("vortex_book", {})
			var info: Dictionary = meta.get("clips", {}).get("idle", {})
			if not info.is_empty() and ResourceLoader.exists(str(info.get("file", ""))):
				var tex: Texture2D = load(str(info["file"]))
				var n: int = int(info.get("frames", 1))
				var fw: int = maxi(int(meta.get("frame_w", 1)), 1)
				var fh: int = maxi(int(meta.get("frame_h", 1)), 1)
				var cols: int = maxi(int(info.get("cols", n)), 1)
				var frames := SpriteFrames.new()
				frames.add_animation("idle")
				frames.set_animation_speed("idle", float(info.get("fps", 18)))
				frames.set_animation_loop("idle", false)
				for i in n:
					var at := AtlasTexture.new()
					at.atlas = tex
					at.region = Rect2((i % cols) * fw, (i / cols) * fh, fw, fh)
					frames.add_frame("idle", at)
				_book = AnimatedSprite2D.new()
				_book.sprite_frames = frames
				# /0.62 matches the original's footage footprint, not the strip's full width.
				_ss = float(meta.get("ss", 2.0)) / 0.62
				_book.scale = Vector2.ONE / _ss
				_book.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
				# strip bottom sits on the ground line, centered on book_x
				_book.position = Vector2(book_x, ground_y - fh / (2.0 * _ss) + 2.0)
				add_child(_book)
				_book.play("idle")
		queue_redraw()

	const PULL_RADIUS := 200.0  # Exact enemy crossbow archer attack range (weapons.crossbow.range = 200px)

	func _draw() -> void:
		# soft ground shadow under the book (visible in the original footage)
		draw_set_transform(Vector2(book_x, ground_y + 2.0), 0.0, Vector2(1.0, 0.3))
		draw_circle(Vector2.ZERO, 30.0, Color(0.0, 0.0, 0.0, 0.30 * _fade))
		# DLC Vortex gather-pull visual rings while actively pulling enemies together
		var ts := maxf(_t - STRIKE_AT, 0.0)
		if pull_duration > 0.0 and ts > 0.0 and ts < pull_duration:
			for ri in 3:
				var phase := fposmod(ts * 1.35 + float(ri) * 0.333, 1.0)
				var rad := lerpf(PULL_RADIUS, 18.0, phase)
				var alpha := sin(phase * PI) * 0.38 * _fade
				draw_arc(Vector2.ZERO, rad, 0.0, TAU, 36, Color(0.62, 0.28, 0.95, alpha), 3.0)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	func _process(dt: float) -> void:
		_t += dt
		# the suck timeline runs from the book's "strike" event (0.667 s in)
		var ts: float = maxf(_t - STRIKE_AT, 0.0)
		if ts <= 0.0:
			return  # the book has not struck yet — victims hold
		# DLC Vortex gather-pull (Lv 11-15: 2.0s..4.0s): pull nearby surviving enemies inward toward book_x.
		# Pull speed is 60 px/s normal, 6 px/s for Bosses & Witch (-90% pull strength).
		# When FEATURE_VORTEX_SHIELD_FRONT is enabled and a shield_skeleton is inside PULL_RADIUS,
		# shield skeletons are positioned slightly in front (left) of other pulled enemies so the shield wall stays in front.
		if pull_duration > 0.0 and ts < pull_duration and main != null:
			var min_x: float = main.ally_spawn_x + 40.0
			var max_x: float = main.enemy_spawn_x - 40.0
			var in_pull: Array = []
			for u: Unit in main._team_objects(Unit.Team.ENEMY):
				if not is_instance_valid(u) or u.state == Unit.State.DEAD or u.vortex_taken or u.is_prop or u.is_gate or u.knock_flying:
					continue
				if absf(book_x - u.position.x) <= PULL_RADIUS:
					in_pull.append(u)
			var has_shield := false
			var shield_line_x := INF
			if GameState.FEATURE_VORTEX_SHIELD_FRONT:
				var shield_target_x := clampf(book_x - 22.0, min_x, max_x)
				for u: Unit in in_pull:
					if u.unit_type != "shield_skeleton":
						continue
					has_shield = true
					var sdx := shield_target_x - u.position.x
					if absf(sdx) > 6.0:
						var sstep := signf(sdx) * minf(absf(sdx) - 4.0, 60.0 * dt)
						u.position.x = clampf(u.position.x + sstep, min_x, max_x)
						u.position.y = -main.ground_y(u.position.x) + u.lane_offset
					u.facing = -1.0
					if u.state == Unit.State.WALK_IN and u.position.x <= u.walk_in_x + 2.0:
						u.state = Unit.State.COMBAT
					shield_line_x = minf(shield_line_x, u.position.x)
			for u: Unit in in_pull:
				if has_shield and u.unit_type == "shield_skeleton":
					continue
				var target_x := clampf(maxf(book_x + 14.0, shield_line_x + 24.0), min_x, max_x) if has_shield else book_x
				var deadzone := 10.0 if has_shield else 16.0
				var stop_pad := 6.0 if has_shield else 12.0
				var dx := target_x - u.position.x
				if absf(dx) > deadzone:
					var pull_spd := 6.0 if u.unit_type in ["evil_ash", "evil_sheila", "witch"] else 60.0
					var step := signf(dx) * minf(absf(dx) - stop_pad, pull_spd * dt)
					u.position.x = clampf(u.position.x + step, min_x, max_x)
					u.position.y = -main.ground_y(u.position.x) + u.lane_offset
					# Keep pulled enemies facing allies and immediately engaging if pulled past walk_in_x.
					u.facing = -1.0
					if u.state == Unit.State.WALK_IN and u.position.x <= u.walk_in_x + 2.0:
						u.state = Unit.State.COMBAT
			queue_redraw()
		var k := clampf(ts / 1.4, 0.0, 1.0)
		var rise := clampf(ts / 0.8, 0.0, 1.0)
		var fall := clampf((ts - 0.8) / 0.6, 0.0, 1.0)
		for i in victims.size():
			if not is_instance_valid(victims[i]):
				continue
			var u: Unit = victims[i]
			if u.state == Unit.State.DEAD:
				continue
			if u.is_queued_for_deletion():
				continue
			var origin := origins[i]
			var peak := origin.y - 140.0
			u.position.x = lerpf(origin.x, book_x, smoothstep(0.0, 1.0, k))
			u.position.y = lerpf(lerpf(origin.y, peak, rise * (2.0 - rise)), ground_y, fall * fall)
			u.rotation = PI * smoothstep(0.0, 1.0, k) * signf(book_x - origin.x)
			u.scale = Vector2.ONE.lerp(Vector2(0.75, 0.75), rise)
			if ts >= 0.8:
				u.scale = u.scale.lerp(Vector2(0.4, 0.8), minf(1.0, (ts - 0.8) / 0.5))
			if ts >= 1.3:
				if u.actor3d != null:
					u.actor3d.set_render_active(false)
				u.scale = u.scale.lerp(Vector2(0.05, 0.05), clampf((ts - 1.3) * 10.0, 0.0, 1.0))
			if ts >= 1.4:
				u.state = Unit.State.DEAD
				main.enemies_killed += 1
				main._drop_loot(u)
				main.award_enemy_death_gold(u, null)
				main.queue_vortex_death(u.unit_type)
				if main.endless_mode and is_instance_valid(main.endless):
					main.endless.on_enemy_killed(u)
					main.endless.notify_died(u)
				u.queue_free()
		if ts >= 1.4 and not victims.is_empty():
			victims.clear()
		var end_t := maxf(1.4, pull_duration)
		if ts >= end_t:
			_fade = clampf(1.0 - (ts - end_t) / 0.5, 0.0, 1.0)
			if _book3d != null:
				_book3d.modulate.a = _fade
				_book3d.scale = Vector2.ONE * lerpf(0.2, 1.0, _fade)
			elif _book != null:
				_book.modulate.a = _fade
				_book.scale = Vector2.ONE * lerpf(0.2, 1.0, _fade) / _ss
			queue_redraw()
		if ts >= end_t + 0.5:
			queue_free()


class DeathcoasterRide extends Node2D:
	## Hits drain damage_remaining; in DLC (slow_pct > 0), continues driving to enemy spawn and slows remaining enemies for 10s.
	const SPEED := 250.0
	const RANGE := 150.0
	const END_EPS := 60.0
	var main: Node2D
	var damage_remaining := 4000.0
	var slow_pct := 0.0
	var slow_dur := 0.0
	var start_x := 0.0
	var end_x := 0.0
	var _actor3d: GrannyActor3D
	var _anim: AnimatedSprite2D
	var _hit := {}
	var _slowed := {}
	var _dying := false

	func _ready() -> void:
		# The art natively faces RIGHT — the left->right drive needs NO mirror.
		if GrannyActor3D.supports_model("mesh/objects/units/deathcoaster.gr2"):
			var tex: Texture2D = load("res://assets/units/deathcoaster.webp")
			var a := GrannyActor3D.new()
			if tex != null and a.setup("mesh/objects/units/deathcoaster.gr2", tex):
				_actor3d = a
				a.scale = Vector2.ONE * 0.8
				a.set_facing_flip(false)  # FINAL-09: art faces right (see above)
				add_child(a)
				a.play_clip("walk", true)
		if _actor3d == null:
			var meta: Dictionary = DB.load_json("res://data/unit_anims.json").get("deathcoaster", {})
			var frames := SpriteFrames.new()
			var fw: int = maxi(int(meta.get("frame_w", 1)), 1)
			var fh: int = maxi(int(meta.get("frame_h", 1)), 1)
			for clip: String in ["walk", "die"]:
				var info: Dictionary = meta.get("clips", {}).get(clip, {})
				if not info.is_empty() and ResourceLoader.exists(str(info.get("file", ""))):
					Unit._add_clip_frames_static(frames, clip, info, fw, fh)
			if frames.has_animation("walk"):
				_anim = AnimatedSprite2D.new()
				_anim.sprite_frames = frames
				_anim.scale = Vector2(0.5, 0.5) * 0.8  # units.lua deathcoaster scale 0.8
				add_child(_anim)
				_anim.play("walk")
		# The cart hangs 18 px lower than its seat (y-up -18 -> y-down +18).
		position = Vector2(start_x, -main.ground_y(start_x)) + Vector2(0.0, 18.0)
		z_index = 5

	func _process(dt: float) -> void:
		if _dying:
			return
		var past := position.x
		var x := position.x + SPEED * dt
		position = Vector2(x, -main.ground_y(x) + 18.0)
		for u: Unit in main._team_objects(Unit.Team.ENEMY):
			if u.state == Unit.State.DEAD or u.vortex_taken:
				continue
			if u.position.x < past - RANGE or u.position.x > x + RANGE:
				continue
			var uid := u.get_instance_id()
			if damage_remaining > 0.0 and not _hit.has(uid):
				# The false default matters: bool(null) throws — normals were marked hit but never damaged.
				var unique: bool = DB.entry("units", u.unit_type).get("unique", false)
				# The witch keeps her unique summon flag but takes a normal collision.
				var dealt := (0.20 * u.max_health) if unique and u.unit_type != "witch" else u.health
				var before := u.health
				u.take_damage(int(ceil(dealt)), null, 0.0)
				if u.health < before:
					_hit[uid] = true
					if u.unit_type == "witch":
						var spark: Node2D = main._spawn_granny_effect("mesh/objects/spells/poof.gr2", "poof", u.position, 5)
						if is_instance_valid(spark):
							spark.scale *= 0.48
					damage_remaining -= dealt
					if slow_pct > 0.0 and slow_dur > 0.0 and u.state != Unit.State.DEAD and not _slowed.has(uid):
						u.apply_slow(slow_pct, slow_dur, false, true)
						_slowed[uid] = true
					if damage_remaining <= 0.0 and slow_pct <= 0.0:
						_die()
						return
			elif damage_remaining <= 0.0 and slow_pct > 0.0 and slow_dur > 0.0 and not _slowed.has(uid):
				# DLC Deathcoaster keeps driving to enemy spawn even after damage budget ends, slowing remaining enemies for 10s.
				u.apply_slow(slow_pct, slow_dur, false, true)
				_slowed[uid] = true
		if x >= end_x - END_EPS:
			_die()

	func _die() -> void:
		_dying = true
		# Without this the drive loop lives until battle teardown stops the SFX pool.
		var loop_e: Variant = main._sfx_meta.get("fx_deathcoaster_special_attack_loop")
		if loop_e is Dictionary:
			var loop: AudioStream = main._sfx_stream(str(loop_e["path"]))
			for pl: AudioStreamPlayer in main._sfx_pool:
				if pl.playing and pl.stream == loop:
					pl.stop()
		if _actor3d != null:
			# object:die() -> the granny "die" clip, freed when it ends
			var dur := _actor3d.get_clip_length("die")
			_actor3d.play_clip("die", false)
			var tw := create_tween()
			tw.tween_interval(maxf(dur, 0.1))
			tw.tween_callback(queue_free)
			return
		if _anim != null and _anim.sprite_frames.has_animation("die"):
			_anim.play("die")
			var dur2: float = _anim.sprite_frames.get_frame_count("die") \
				/ maxf(_anim.sprite_frames.get_animation_speed("die"), 1.0)
			var tw2 := create_tween()
			tw2.tween_interval(dur2)
			tw2.tween_callback(queue_free)
		else:
			queue_free()

class VolleyArrow extends Node2D:
	## Hidden shots home on a victim; visible ones fly to a fixed ground point.
	const TEXEL := 480.0 / 1024.0  # assets.lua ratio (ammo blur art)
	var main: Node2D
	var victim: Unit              # set -> hidden damage shot
	var dest := Vector2.ZERO
	var speed := 1500.0
	var damage := 0
	var flaming := false
	var flame_dps := 0.0
	var explosive := false
	var splash_range := 0.0
	var vuln_pct := 0.0
	var vuln_dur := 0.0
	var tex: Texture2D
	var is_hidden := false
	var _spr: Sprite2D

	func _ready() -> void:
		if is_hidden:
			return  # the damage arrows spawn with hidden_recursive = true
		_spr = Sprite2D.new()
		_spr.texture = tex
		_spr.scale = Vector2.ONE * TEXEL
		_spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		add_child(_spr)

	func _process(dt: float) -> void:
		var to := dest
		if victim != null and is_instance_valid(victim) and victim.state != Unit.State.DEAD:
			to = victim.position
		var d := to - position
		rotation = d.angle()  # setDirectionNow: nose tracks the flight vector
		if d.length() <= speed * dt:
			position = to
			_impact()
			return
		position += d.normalized() * speed * dt

	func _impact() -> void:
		if victim != null and is_instance_valid(victim) and victim.state != Unit.State.DEAD:
			# The packet's flame_dps rides into take_damage and the explosive splash keeps it.
			victim.take_damage(damage, main.ash, 0.0, true, flame_dps)
			if vuln_pct > 0.0 and vuln_dur > 0.0 and victim.team == Unit.Team.ENEMY:
				victim.apply_vulnerability(vuln_pct, vuln_dur, true)
			if explosive and splash_range > 0.0:
				main.splash_damage(victim.position.x, splash_range, damage, main.ash,
					victim, flame_dps, 0.0, 0.0, false, vuln_pct, vuln_dur, true)
		elif not is_hidden:
			# arrow_volley_ammo.onAmmoHitTarget: only VISIBLE arrows stick
			var g := ArrowGround.new()
			g.position = dest
			g.rotation = rotation + deg_to_rad(float(randi() % 21 - 10))
			# Original arrow_volley_ammo uses depth based on height above the path.
			# Y-sort with the bodies at the actual point of impact.
			while main.arrow_floor.get_child_count() >= main.MAX_GROUND_ARROWS:
				var oldest: Node = main.arrow_floor.get_child(0)
				main.arrow_floor.remove_child(oldest)
				oldest.queue_free()
			main.arrow_floor.add_child(g)
		queue_free()

class ArrowGround extends Node2D:
	## Stuck arrow: sleeps 2.5 s, fades 0.25 s, dies.
	const TEXEL := 480.0 / 1024.0
	var _t := 0.0
	var _spr: Sprite2D

	func _ready() -> void:
		_spr = Sprite2D.new()
		_spr.texture = load("res://assets/fx/arrow_ground.webp")
		_spr.scale = Vector2.ONE * TEXEL
		_spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		add_child(_spr)

	func _process(dt: float) -> void:
		_t += dt
		if _t >= 2.75:
			queue_free()
		elif _t > 2.5:
			modulate.a = 1.0 - (_t - 2.5) / 0.25

class VolleyRock extends Node2D:
	## Fixed ground-spot impact: zone damage + fixed 50 px knockback inside splash_range.
	const TEXEL := 480.0 / 1024.0
	var main: Node2D
	var dest := Vector2.ZERO
	var speed := 1500.0
	var damage := 0.0
	var raw_damage := 0.0
	var num_rocks := 1
	var zone_from := 0.0
	var zone_to := 0.0
	var flaming := false
	var flame_dps := 0.0
	var splash_range := 0.0
	var knockback_mult := 1.0
	var scorch_dps := 0.0
	var scorch_dur := 0.0
	var spawn_scorch_ground := false
	var on_deal_damage_sounds := ""  # volley_rocks carries none today (seam)
	var tex: Texture2D
	var _spr: Sprite2D

	func _ready() -> void:
		_spr = Sprite2D.new()
		_spr.texture = tex
		_spr.scale = Vector2.ONE * TEXEL
		_spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		add_child(_spr)

	func _process(dt: float) -> void:
		var d := dest - position
		rotation = d.angle()
		if d.length() <= speed * dt:
			position = dest
			_impact()
			return
		position += d.normalized() * speed * dt

	func _impact() -> void:
		var victims: Array[Unit] = []
		for u: Unit in main._team_objects(Unit.Team.ENEMY):
			if u.state == Unit.State.DEAD:
				continue
			if u.position.x < zone_from or u.position.x > zone_to:
				continue
			victims.append(u)
		if GameState.original_catapults:
			# Original 2011 Payload catapult_spell.luc:21-27 exact logic:
			# starts at full volley_rocks.damage and divides by num_rocks per victim inside the loop.
			var cur_dmg := raw_damage if raw_damage > 0.0 else (damage * float(maxi(num_rocks, 1)))
			var div := maxf(float(num_rocks), 1.0)
			for u: Unit in victims:
				cur_dmg = cur_dmg / div
				var orig_dmg_i := int(round(cur_dmg))
				if orig_dmg_i > 0:
					u.take_damage(orig_dmg_i, main.ash, knockback_mult, true, flame_dps, false, false, true)
				elif flame_dps > 0.0:
					u.ignite(flame_dps, main.ash)
		else:
			# Plan B spread-damage pool ("damage is spread across enemies"):
			# Full 100% damage vs <= 5 targets (strong vs Bosses/elites); beyond 5 targets, total damage caps at a
			# 5.5x single-target pool with a 30% minimum floor per target.
			var eff_dmg := damage
			if victims.size() > 5:
				eff_dmg = maxf(damage * 0.30, (damage * 5.5) / float(victims.size()))
			var dmg_i := maxi(int(round(eff_dmg)), 1)
			for u: Unit in victims:
				u.take_damage(dmg_i, main.ash, knockback_mult, true, flame_dps, false, false, true)
		for u2: Unit in main._team_objects(Unit.Team.ENEMY):
			if u2.state == Unit.State.DEAD or not u2.can_be_knocked_back \
					or u2.stumble_time > 0.0:
				continue
			if absf(u2.position.x - dest.x) <= splash_range:
				u2.apply_knockback(Unit.PUSH_RANGE, Unit.PUSH_SECONDS)
		main.play_uri_list(on_deal_damage_sounds)
		if spawn_scorch_ground and scorch_dps > 0.0 and scorch_dur > 0.0:
			main._spawn_burning_ground(zone_from, zone_to, scorch_dps, scorch_dur)
		var allow_3d_fx_v: bool = not PauseMenu.is_mobile() and GrannyActor3D.live_actor_count() < GrannyActor3D.max_3d_budget() and (main.fx_layer == null or int(main.fx_layer.get_child_count()) < 50)
		if not allow_3d_fx_v or main._spawn_granny_effect(
				"mesh/objects/ammo/effects/catapult_explosion_effect.gr2",
				"explode", dest, main.Z_FG,
				"res://assets/fx/catapult_explosion.webp") == null:
			main._spawn_catapult_explosion_2d(dest)
		main._shake = 0.35  # doCameraShake(+/-2 X, -4 Y)
		queue_free()

class BurningGround extends Node2D:
	## DLC Catapult Volley Lv 11-15 burning ground zone: ignites enemies passing over it (max 5s burn, no slow).
	## Uses AoD's native painted fire sprites, radial scorch-ash & warm torchlight glow pools, dark smoke wisps, and soft glowing ember motes.
	static var _soot_tex: GradientTexture2D
	static var _glow_tex: GradientTexture2D
	static var _ember_tex: GradientTexture2D
	static var _add_mat: CanvasItemMaterial
	static var _smoke_tex: Texture2D

	var main: Node2D
	var x_from := 0.0
	var x_to := 0.0
	var burn_dps := 0.0
	var burn_dur := 5.0
	var _t := 0.0
	var _tick_t := 0.0
	var _glows: Array[Dictionary] = []
	var _smokes: Array[Dictionary] = []
	var _sparks: Array[Dictionary] = []

	static func _ensure_art() -> void:
		if _soot_tex == null:
			var g := Gradient.new()
			g.offsets = PackedFloat32Array([0.0, 0.35, 0.70, 1.0])
			g.colors = PackedColorArray([
				Color(0.04, 0.018, 0.012, 0.84),
				Color(0.09, 0.036, 0.018, 0.66),
				Color(0.14, 0.055, 0.025, 0.24),
				Color(0.14, 0.055, 0.025, 0.0),
			])
			_soot_tex = GradientTexture2D.new()
			_soot_tex.width = 128
			_soot_tex.height = 64
			_soot_tex.fill = GradientTexture2D.FILL_RADIAL
			_soot_tex.fill_from = Vector2(0.5, 0.5)
			_soot_tex.fill_to = Vector2(1.0, 0.5)
			_soot_tex.gradient = g
		if _glow_tex == null:
			var gg := Gradient.new()
			gg.offsets = PackedFloat32Array([0.0, 0.28, 0.62, 1.0])
			gg.colors = PackedColorArray([
				Color(1.0, 0.56, 0.14, 0.46),
				Color(0.95, 0.34, 0.05, 0.28),
				Color(0.68, 0.16, 0.02, 0.10),
				Color(0.50, 0.10, 0.01, 0.0),
			])
			_glow_tex = GradientTexture2D.new()
			_glow_tex.width = 128
			_glow_tex.height = 64
			_glow_tex.fill = GradientTexture2D.FILL_RADIAL
			_glow_tex.fill_from = Vector2(0.5, 0.5)
			_glow_tex.fill_to = Vector2(1.0, 0.5)
			_glow_tex.gradient = gg
		if _ember_tex == null:
			var eg := Gradient.new()
			eg.offsets = PackedFloat32Array([0.0, 0.42, 1.0])
			eg.colors = PackedColorArray([
				Color(1.0, 0.92, 0.55, 1.0),
				Color(1.0, 0.46, 0.08, 0.78),
				Color(0.9, 0.18, 0.02, 0.0),
			])
			_ember_tex = GradientTexture2D.new()
			_ember_tex.width = 16
			_ember_tex.height = 16
			_ember_tex.fill = GradientTexture2D.FILL_RADIAL
			_ember_tex.fill_from = Vector2(0.5, 0.5)
			_ember_tex.fill_to = Vector2(1.0, 0.5)
			_ember_tex.gradient = eg
		if _add_mat == null:
			_add_mat = CanvasItemMaterial.new()
			_add_mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		if _smoke_tex == null and ResourceLoader.exists("res://assets/fx/smoke_puff.webp"):
			_smoke_tex = load("res://assets/fx/smoke_puff.webp")

	func _ready() -> void:
		_ensure_art()
		z_index = main.Z_BG + 4
		var span := maxf(x_to - x_from, 60.0)
		var crater_n := clampi(int(round(span / 52.0)), 4, 11)
		var frames := Unit.fire_frames(false)
		var flame_mat := Unit._smooth_flame()

		# Layer 1 & 2: Overlapping organic charred-soot craters & warm torchlight ground glow pools scattered across road depth.
		for i in crater_n:
			var frac := (float(i) + 0.5) / float(crater_n)
			var cx := lerpf(x_from + 14.0, x_to - 14.0, frac) + randf_range(-10.0, 10.0)
			var depth_off := randf_range(-8.0, 10.0)
			var cy: float = -float(main.ground_y(cx)) + depth_off
			var cy_r: float = -float(main.ground_y(cx + 24.0)) + depth_off
			var slope := atan2(cy_r - cy, 24.0)

			var soot := Sprite2D.new()
			soot.texture = _soot_tex
			soot.position = Vector2(cx, cy + 4.0)
			soot.rotation = slope
			soot.scale = Vector2(randf_range(0.88, 1.32), randf_range(0.42, 0.64))
			soot.z_index = -2
			add_child(soot)

			var glow := Sprite2D.new()
			glow.texture = _glow_tex
			glow.material = _add_mat
			glow.position = Vector2(cx, cy + 1.0)
			glow.rotation = slope
			var gsx := randf_range(1.05, 1.50)
			var gsy := randf_range(0.48, 0.72)
			glow.scale = Vector2(gsx, gsy)
			glow.z_index = -1
			add_child(glow)
			_glows.append({"node": glow, "base": Vector2(gsx, gsy), "phase": randf() * TAU, "freq": randf_range(7.0, 12.0)})

			# Layer 3: Layered ground-hugging hand-painted AoD flame clusters (staggered depth & scale for natural burning-tar look)
			var cluster_sz := 3 if i % 2 == 0 else 2
			for k in cluster_sz:
				var fx := cx + randf_range(-20.0, 20.0)
				var fy_off := depth_off + randf_range(-6.0, 7.0)
				var fy: float = -float(main.ground_y(fx)) + fy_off
				var fl := AnimatedSprite2D.new()
				fl.sprite_frames = frames
				fl.material = flame_mat
				fl.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
				var is_main := k == 0
				var sc := randf_range(0.50, 0.74) if is_main else randf_range(0.28, 0.48)
				fl.scale = Vector2(sc * randf_range(0.95, 1.24), sc * randf_range(0.68, 0.88))
				fl.flip_h = randi() % 2 == 0
				fl.position = Vector2(fx, fy - 9.0 * sc)
				fl.modulate = Color(1.0, randf_range(0.78, 0.90), randf_range(0.54, 0.72), 0.90 if is_main else 0.76)
				fl.speed_scale = randf_range(0.84, 1.20)
				add_child(fl)
				fl.play("default")
				fl.frame = randi() % 8

		# Layer 4: Rising charcoal smoke wisps & tiny soft-glowing ember motes
		if _smoke_tex != null:
			var smoke_n := clampi(crater_n + 2, 5, 12)
			for s_i in smoke_n:
				var sp := Sprite2D.new()
				sp.texture = _smoke_tex
				sp.z_index = 1
				add_child(sp)
				_smokes.append({
					"node": sp,
					"x": randf_range(x_from + 8.0, x_to - 8.0),
					"y_off": randf_range(-6.0, 6.0),
					"phase": randf(),
					"spd": randf_range(0.42, 0.72),
					"rise": randf_range(28.0, 56.0),
					"drift": randf_range(-8.0, 14.0),
					"sc": randf_range(0.18, 0.30),
				})
		var spark_n := clampi(crater_n * 3, 12, 26)
		for e_i in spark_n:
			var ek := Sprite2D.new()
			ek.texture = _ember_tex
			ek.material = _add_mat
			ek.z_index = 2
			add_child(ek)
			_sparks.append({
				"node": ek,
				"x": randf_range(x_from + 4.0, x_to - 4.0),
				"y_off": randf_range(-6.0, 6.0),
				"phase": randf(),
				"spd": randf_range(0.55, 1.15),
				"rise": randf_range(24.0, 54.0),
				"sway": randf_range(4.0, 11.0),
				"sc": randf_range(0.24, 0.46),
			})
		_update_particles()
		_apply_burn_to_crossing()

	func _apply_burn_to_crossing() -> void:
		if main == null or burn_dps <= 0.0 or burn_dur <= 0.0:
			return
		for u: Unit in main._team_objects(Unit.Team.ENEMY):
			if u.state == Unit.State.DEAD or u.vortex_taken or u.is_gate or u.is_prop:
				continue
			if u.position.x >= x_from - 18.0 and u.position.x <= x_to + 18.0:
				u.apply_scorch_burn(burn_dps, burn_dur, main.ash)

	func _update_particles() -> void:
		if main == null:
			return
		for g: Dictionary in _glows:
			var n := g["node"] as Sprite2D
			var b := g["base"] as Vector2
			var ph := float(g["phase"])
			var fq := float(g["freq"])
			var pulse := 0.88 + 0.12 * sin(_t * fq + ph) + 0.05 * sin(_t * fq * 2.1 + ph * 1.7)
			n.scale = b * pulse
			n.modulate.a = clampf(pulse, 0.72, 1.0)
		for sm: Dictionary in _smokes:
			var sp := sm["node"] as Sprite2D
			var prog := fmod(float(sm["phase"]) + _t * float(sm["spd"]), 1.0)
			var sx := float(sm["x"]) + float(sm["drift"]) * prog
			var sy: float = -float(main.ground_y(sx)) + float(sm["y_off"]) - 6.0 - prog * float(sm["rise"])
			sp.position = Vector2(sx, sy)
			sp.scale = Vector2.ONE * float(sm["sc"]) * lerpf(0.55, 1.40, prog)
			var env := sin(prog * PI)
			sp.modulate = Color(0.14, 0.10, 0.08, 0.42 * env)
		for ekd: Dictionary in _sparks:
			var ek := ekd["node"] as Sprite2D
			var prog := fmod(float(ekd["phase"]) + _t * float(ekd["spd"]), 1.0)
			var ex := float(ekd["x"]) + sin(_t * 5.2 + float(ekd["phase"]) * 14.0) * float(ekd["sway"])
			var ey: float = -float(main.ground_y(ex)) + float(ekd["y_off"]) - 4.0 - prog * float(ekd["rise"])
			ek.position = Vector2(ex, ey)
			ek.scale = Vector2.ONE * float(ekd["sc"]) * (1.0 - prog * 0.45)
			ek.modulate = Color(1.0, 0.78 - prog * 0.36, 0.24, (1.0 - prog) * 0.90)

	func _process(dt: float) -> void:
		_t += dt
		if _t >= burn_dur:
			queue_free()
			return
		_tick_t += dt
		if _tick_t >= 0.2:
			_tick_t = 0.0
			_apply_burn_to_crossing()
		var fade_in := clampf(_t / 0.22, 0.0, 1.0)
		var fade_out := clampf((burn_dur - _t) / 0.65, 0.0, 1.0)
		modulate.a = minf(fade_in, fade_out)
		_update_particles()

func _spawn_burning_ground(zone_from: float, zone_to: float, dps: float, dur: float) -> void:
	var bg := BurningGround.new()
	bg.main = self
	bg.x_from = clampf(zone_from, ally_spawn_x, enemy_spawn_x)
	bg.x_to = clampf(zone_to, ally_spawn_x + 40.0, enemy_spawn_x)
	bg.burn_dps = dps
	bg.burn_dur = clampf(dur, 0.5, 5.0)
	fx_layer.add_child(bg)

# ------------------------------------------------------------------- coins

func _active_coin_gold_value(u: Unit = null) -> int:
	if endless_mode and endless != null and endless.insane_mode:
		var cfg := DB.insane_config()
		var base_val := int(cfg.get("base_gold_value", 280))
		var per_ch := int(cfg.get("gold_per_challenge", 40))
		var start_ch := int(cfg.get("start_challenge", 8))
		var val := base_val + maxi(endless.challenge - start_ch, 0) * per_ch
		if u != null and u.unit_type in ["evil_ash", "evil_sheila"]:
			val = int(round(float(val) * (1.5 + 0.25 * float(maxi(u.level - 1, 0)))))
		return maxi(val, 1)
	var value_v: Variant = DB.get_wave_data(mini(GameState.current_wave, GameState.endless_wave())).get("gold_value", 1)
	return int(value_v) if value_v != null else 1

func _drop_loot(u: Unit) -> void:
	## ONE iron_chance roll, then a 50/50 iron/gold split (Insane bosses always shower scaled gold coins).
	var chance: Variant = DB.get_stat("units", u.unit_type, "iron_chance", u.level)
	var is_insane_boss := endless_mode and endless != null and endless.insane_mode and u.unit_type in ["evil_ash", "evil_sheila"]
	if not is_insane_boss and (chance == null or not (randf() < float(chance))):
		return
	var far_right: float = human_path[-1].x  # Map.getLastPoint(TEAM_ALLY).x
	if is_insane_boss:
		var b_gold_v: Variant = DB.get_stat("units", u.unit_type, "gold_drop", u.level)
		var b_gold := maxi(int(b_gold_v) if b_gold_v != null else 5, 5)
		var b_val := _active_coin_gold_value(u)
		for i in b_gold:
			_spawn_drop(u, false, b_val, far_right, -40.0, 12.0, i)
		return
	if randf() < 0.50:
		var count_v: Variant = DB.get_stat("units", u.unit_type, "iron_drop", u.level)
		var count := int(count_v) if count_v != null else 0
		for i in count:
			_spawn_drop(u, true, 2, far_right, -60.0, 22.0, i)
	else:
		var count_v2: Variant = DB.get_stat("units", u.unit_type, "gold_drop", u.level)
		var count2 := int(count_v2) if count_v2 != null else 0
		var value := _active_coin_gold_value(u)
		for i in count2:
			_spawn_drop(u, false, value, far_right, -40.0, 12.0, i)

func _spawn_drop(u: Unit, is_iron: bool, value: int, far_right: float,
		base_offset: float, spacing: float, idx: int) -> void:
	# Cap live ground drops in heavy Endless swarms so hundreds of uncollected drops never accumulate.
	if _coins.size() >= 48:
		var oldest: Variant = _coins[0]
		if oldest != null and is_instance_valid(oldest):
			var oc := oldest as Coin
			_coins.remove_at(0)
			if not oc.is_iron and not oc._collected:
				GameState.add_gold(oc.value)
				wave_gold_collected += oc.value
			oc.queue_free()
		else:
			_coins.remove_at(0)
	# Keep every dropped coin/iron bar on the walkable road inside Ash's pickup reach (far_right + COIN_PICKUP_RANGE).
	# When enemies die near the right gate, spread multi-drops inward (left) rather than into the stone archway.
	var max_land_x: float = far_right + 16.0
	var min_land_x: float = maxf(ally_spawn_x + 12.0, ash_left_limit() - COIN_PICKUP_RANGE + 2.0)
	var raw_x: float = u.position.x + minf(base_offset, far_right - u.position.x) + float(idx) * spacing
	var land_x: float = raw_x
	if land_x > max_land_x:
		land_x = max_land_x - float(idx) * spacing
	land_x = clampf(land_x, min_land_x, max_land_x)
	var start_x: float = clampf(u.position.x, min_land_x, max_land_x + 12.0)
	var land_y: float = -ground_y(land_x)
	var c := Coin.new()
	c.main = self
	c.value = value
	c.is_iron = is_iron
	c._delay = float(idx) * 0.1
	c._start = Vector2(start_x, land_y - COIN_DROP_HEIGHT)
	c._land = Vector2(land_x, land_y)
	c.position = c._start
	fx_layer.add_child(c)
	_coins.append(c)

func spawn_coin_at(x: float, is_iron: bool, value: int) -> Coin:
	## A coin parked on the ground at x (the tutorial's fixed bars/coins).
	var land_y: float = -ground_y(x)
	var c := Coin.new()
	c.main = self
	c.value = value
	c.is_iron = is_iron
	c._start = Vector2(x, land_y)
	c._land = Vector2(x, land_y)
	c.tutorial_pickup = true
	c._delay = -1.0
	c.position = c._start
	fx_layer.add_child(c)
	_coins.append(c)
	return c

class Coin extends Node2D:
	## Ash vacuums coins within COIN_PICKUP_RANGE; iron flies to the smithy chip, gold banks on grab.
	const TEXEL := 480.0 / 1024.0  # assets.lua ratio (main.EFFECT_TEXEL): item art draws at ratio scale
	var main: Node2D
	var value := 1
	var is_iron := false
	var _delay := 0.0
	var _start := Vector2.ZERO
	var _land := Vector2.ZERO
	var _age := 0.0
	var _spr: Sprite2D
	var tutorial_pickup := false
	var _collected := false
	var _collect_t := 0.0
	var _collect_from := Vector2.ZERO

	func _ready() -> void:
		_spr = Sprite2D.new()
		_spr.texture = load("res://assets/ui/hud/iron_bar.webp" if is_iron \
			else "res://assets/ui/hud/coin.webp")
		_spr.scale = Vector2.ONE * TEXEL
		_spr.modulate.a = 0.0  # spawnCoin: color starts (1,1,1,0)
		_spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		add_child(_spr)

	func _process(dt: float) -> void:
		if _collected:
			_collect_tick(dt)
			return
		_age += dt
		var t := _age - _delay
		if t < 0.0:
			return  # SleepAction(i*0.1): parked invisible at the start point
		if t <= COIN_DROP_TIME:
			var k := t / COIN_DROP_TIME
			position = _start.lerp(_land, k * k)  # InterpAction.Ramp
			_spr.modulate.a = k * k
		elif tutorial_pickup or t <= COIN_DROP_TIME + COIN_PULSE_TIME:
			position = _land
			_spr.modulate.a = 1.0
			var pt := fposmod(t - COIN_DROP_TIME, 0.5)
			var sp := smoothstep(0.0, 0.25, pt) if pt < 0.25 \
				else 1.0 - smoothstep(0.0, 0.25, pt - 0.25)
			_spr.scale = Vector2.ONE * TEXEL * lerpf(0.9, 1.1, sp)
		elif t <= COIN_DROP_TIME + COIN_PULSE_TIME + COIN_FADE_TIME:
			position = _land
			_spr.scale = Vector2.ONE * TEXEL
			_spr.modulate.a = 1.0 - (t - COIN_DROP_TIME - COIN_PULSE_TIME) / COIN_FADE_TIME
		else:
			main._coins.erase(self)
			queue_free()
			return
		# LuaAshUnit.checkForCoins: vacuum TEAM_COIN objects in x +/- 37.5
		var ash: Unit = main.ash
		if ash != null and is_instance_valid(ash) and ash.state != Unit.State.DEAD \
				and absf(ash.position.x - position.x) < main.COIN_PICKUP_RANGE:
			_collected = true
			main._coins.erase(self)
			_collect_from = position
			_collect_t = 0.0
			main.play_sfx("iron_pickup" if is_iron else "coin_pickup")
			if not is_iron:
				# the coin banks its value the moment Ash grabs it
				GameState.add_gold(value)
				main.wave_gold_collected += value

	func _collect_tick(dt: float) -> void:
		_collect_t += dt
		if is_iron:
			# The chip is HUD-space, so chase its world point.
			var k := clampf(_collect_t / 0.7, 0.0, 1.0)
			var kk := k * k * (3.0 - 2.0 * k)  # InterpAction.Smooth
			var chip: TextureButton = main.hud.smith_chip
			var target := _collect_from
			if chip != null and is_instance_valid(chip):
				target = main._screen_to_world(chip.get_global_rect().get_center() \
					+ Vector2(13.5, 13.5))
			position = _collect_from.lerp(target, kk)
			if k >= 1.0:
				main.increment_iron(main.IRON_PER_BAR)
				queue_free()
		else:
			# MoveOffset(0.5, Fall, 100 up) + alpha fade + scale 2.0x->1.0x
			var k2 := clampf(_collect_t / 0.5, 0.0, 1.0)
			position.y = _collect_from.y - 100.0 * (1.0 - (1.0 - k2) * (1.0 - k2))
			_spr.modulate.a = 1.0 - k2
			var sc := smoothstep(0.0, 1.0, clampf(_collect_t / 0.25, 0.0, 1.0)) \
				if _collect_t < 0.25 \
				else 1.0 - smoothstep(0.0, 1.0, clampf((_collect_t - 0.25) / 0.25, 0.0, 1.0))
			_spr.scale = Vector2.ONE * TEXEL * lerpf(1.0, 2.0, sc)
			if k2 >= 1.0:
				queue_free()

# ---------------------------------------------------------------- economy

func _process(dt: float) -> void:
	# Torch glow flicker — runs even between waves.
	var t := Time.get_ticks_msec() / 1000.0
	for g: Dictionary in _glows:
		(g["spr"] as Sprite2D).modulate.a = float(g["dim"]) * (0.86 \
			+ 0.08 * sin(t * float(g["speed"]) + float(g["phase"])) \
			+ 0.06 * sin(t * float(g["speed"]) * 2.7 + float(g["phase"]) * 2.0))
	# Anvil sparks phase-lock tick — runs even between waves.
	_tick_anvil_sparks()
	if wave_over:
		if victory_run > 0.0:
			_advance_victory(dt)
		elif not wave_won and not enemy_celebrating and is_instance_valid(gate) and gate.state == Unit.State.DEAD:
			_check_enemy_victory()
		return
	increment_iron(iron_rate * dt)
	for k: String in button_cooldowns:
		button_cooldowns[k] = maxf(button_cooldowns[k] - dt, 0.0)
	for k: String in spell_cooldowns:
		spell_cooldowns[k] = maxf(spell_cooldowns[k] - dt, 0.0)

	# LuaMainGame.tick: last unit spawned and the field is clear -> wave won.
	if not spawner.active and enemies_alive() == 0 and spawner._events.size() > 0:
		_finish_wave(true)

	# Camera tracks Ash: X clamped to the camera path, Y from its elevation profile.
	if ash != null and is_instance_valid(ash):
		var cx := clampf(ash.position.x, cam_min_x, cam_max_x)
		camera.position = Vector2(cx, _g(0.0, _cam_y(cx)).y + _portrait_cam_y_off)
	if camera != null:
		_cam_center_x = camera.get_screen_center_position().x
		_cam_half_w = get_viewport_rect().size.x * 0.5 / maxf(camera.zoom.x, 0.01) + 180.0
	_gate_warn_t = maxf(_gate_warn_t - dt, 0.0)
	# catapult impacts shake the camera (doCameraShake +/-2, -4)
	if _shake > 0.0:
		_shake -= dt
		camera.offset = Vector2(randf_range(-2.0, 2.0), randf_range(-4.0, 0.0)) * (_shake / 0.35)
	else:
		camera.offset = Vector2.ZERO

	_poll_background_preloads()
	_tick_keyboard_run()

func _keyboard_dir() -> float:
	## A/D (or arrows) run Ash left/right, like doNormalInput's drag zones.
	var dir := 0.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		dir -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		dir += 1.0
	return dir

func _tick_keyboard_run() -> void:
	# bg_editor owns the keyboard while up — Ash must not walk out from under a drag.
	if bg_editor != null or not can_steer() or ash == null or not is_instance_valid(ash) or ash.state == Unit.State.DEAD or ash.intro_jogging:
		_kb_running = false
		return
	var dir := _keyboard_dir()
	if dir != 0.0:
		# Bound to the ally path's END POINTS — the original's walkable range.
		ash.walk_in_x = clampf(ash.position.x + dir * 500.0, ash_left_limit(), human_path[-1].x)
		ash.state = Unit.State.WALK_IN
		_kb_running = true
	elif _kb_running:
		_kb_running = false
		ash.walk_in_x = ash.position.x
		ash.state = Unit.State.COMBAT
		ash.facing = 1.0
		ash._sync_facing()

# -------------------------------------------------------------------- sfx

var _hint_layer: CanvasLayer = null
var _hint_tween: Tween = null

func _flash_hint(text: String) -> void:
	## ephemeral top-left notice (mute toggle etc.), replaces any active hint immediately so rapid M toggles never overlap
	if _hint_tween != null and _hint_tween.is_valid():
		_hint_tween.kill()
		_hint_tween = null
	if _hint_layer != null and is_instance_valid(_hint_layer):
		_hint_layer.hide()
		_hint_layer.queue_free()
		_hint_layer = null
	var layer := CanvasLayer.new()
	layer.name = "FlashHintLayer"
	layer.layer = 50
	add_child(layer)
	_hint_layer = layer
	var lb := Label.new()
	lb.name = "FlashHintLabel"
	lb.text = text
	lb.add_theme_font_size_override("font_size", 18)
	lb.modulate = Color(1.0, 0.95, 0.8, 0.95)
	lb.position = Vector2(16, 10)
	layer.add_child(lb)
	var tw := lb.create_tween()
	_hint_tween = tw
	tw.tween_interval(1.4)
	tw.tween_property(lb, "modulate:a", 0.0, 0.6)
	tw.tween_callback(func() -> void:
		if _hint_layer == layer:
			_hint_layer = null
			_hint_tween = null
		if is_instance_valid(layer):
			layer.queue_free())

func _sfx_stream(path: String) -> AudioStream:
	if not _sfx_streams.has(path):
		_sfx_streams[path] = load(path)
	return _sfx_streams[path]

func play_priority(key: String, channel: String, gain := 0.0) -> void:
	var item: Dictionary = _sfx_meta.get(key, {})
	if item.is_empty():
		return
	var sound := _sfx_stream(str(item["path"]))
	if sound == null:
		return
	if not _priority_audio.has(channel):
		var fresh := AudioStreamPlayer.new()
		fresh.bus = "SFX"
		fresh.max_polyphony = 4
		if channel == "pause_ui":
			fresh.process_mode = Node.PROCESS_MODE_ALWAYS
			fresh.max_polyphony = 1
		add_child(fresh)
		_priority_audio[channel] = fresh
	var player: AudioStreamPlayer = _priority_audio[channel]
	if player.stream != sound:
		player.stream = sound
	player.volume_db = gain
	player.play()

var _sfx_last_ms := {}

func play_sfx(key: String, volume_db := 0.0, is_voice := false) -> void:
	## exact manifest key; silently no-ops when audio is unavailable
	if key in ["fx_catapult_volley", "spell_catapults_spell_cast"] and not allow_fx("volley", 400):
		return
	if key == "ui_disabled_click_02":
		play_priority(key, "denied")
		return
	if _sfx_meta == null or _sfx_meta.is_empty():
		return
	var e: Variant = _sfx_meta.get(key)
	if e == null or not (e is Dictionary):
		return
	var use_voice := is_voice or key.begins_with("objects_") or str(e.get("category", "")) == "unit"
	if not use_voice:
		var now_ms := Time.get_ticks_msec()
		if now_ms - int(_sfx_last_ms.get(key, -1000)) < 40:
			return
		_sfx_last_ms[key] = now_ms
	var stream := _sfx_stream(str(e["path"]))
	if stream == null:
		return
	var pool: Array = _voice_pool if (use_voice and not _voice_pool.is_empty()) else _sfx_pool
	for pl: AudioStreamPlayer in pool:
		if not pl.playing:
			pl.stream = stream
			pl.volume_db = volume_db
			pl.play()
			return
	# If the dedicated voice pool is full, spill over into the general SFX pool so voices never drop.
	if use_voice:
		for pl: AudioStreamPlayer in _sfx_pool:
			if not pl.playing:
				pl.stream = stream
				pl.volume_db = volume_db
				pl.play()
				return

var _sfx_prefix_cache := {}

func _pick_prefix_key(prefix: String) -> String:
	if _sfx_meta == null or _sfx_meta.is_empty():
		return ""
	if not _sfx_prefix_cache.has(prefix):
		var found: Array = []
		for k: String in _sfx_meta:
			if k.begins_with(prefix):
				found.append(k)
		found.sort()
		_sfx_prefix_cache[prefix] = found
	var matches: Array = _sfx_prefix_cache[prefix]
	if matches.is_empty():
		return ""
	return _pick_even("prefix:" + prefix, matches)

func play_sfx_like(prefix: String, volume_db := 0.0, is_voice := false) -> void:
	## evenly distributed variant among manifest keys starting with the prefix (shuffle bag)
	var picked := _pick_prefix_key(prefix)
	if picked != "":
		play_sfx(picked, volume_db, is_voice)

func play_boss_spawn_voice(type_name: String) -> bool:
	## Dedicated boss voice channel: prevents overlapping simultaneous boss voices,
	## while letting separate boss spawns play immediately once the previous voice finishes.
	if _boss_voice_player == null or _boss_voice_player.playing:
		return false
	var key := _pick_prefix_key("%s_on_spawn" % type_name)
	if key == "":
		return false
	var e: Variant = _sfx_meta.get(key)
	if not (e is Dictionary):
		return false
	var stream := _sfx_stream(str(e["path"]))
	if stream == null:
		return false
	_boss_voice_player.stream = stream
	_boss_voice_player.volume_db = -2.0
	_boss_voice_player.play()
	return true

func play_unit_sound(unit_type: String, kind: String) -> void:
	play_sfx_like("%s_on_%s" % [unit_type, kind], -2.0, true)

func play_music(alternate: bool) -> void:
	if music_player == null:
		return
	var e: Variant = _sfx_meta.get("music_in_game_2" if alternate else "music_in_game_1")
	if e == null or not (e is Dictionary):
		return
	var stream := _sfx_stream(str(e["path"]))
	# Without .loop the song ends into silence.
	if stream is AudioStreamOggVorbis:
		stream.loop = true
	music_player.stream = stream
	music_player.play()

func play_menu_music() -> void:
	if bridge_first_wave and GameState.current_wave == 2:
		return
	## The menu flow's looping track; teardown_battle hands the Music bus over.
	if music_player == null:
		return
	var e: Variant = _sfx_meta.get("music_loop")
	if e == null or not (e is Dictionary):
		return
	var stream := _sfx_stream(str(e["path"]))
	if music_player.playing and music_player.stream == stream:
		return
	if stream is AudioStreamOggVorbis:
		stream.loop = true
	music_player.stream = stream
	music_player.play()

func play_defeat_music() -> void:
	## Dramatic defeat theme played when Ash or the Necronomicon falls.
	if music_player == null:
		return
	var e: Variant = _sfx_meta.get("music_prologue")
	if e == null or not (e is Dictionary):
		return
	var stream := _sfx_stream(str(e["path"]))
	if stream is AudioStreamOggVorbis:
		stream.loop = false
	music_player.stream = stream
	music_player.play()

var _moon_spr: Sprite2D = null
var _moon_base_scale := Vector2.ONE
var _portrait_ext_top: Control = null
var _portrait_top_shroud: Control = null
var _portrait_ext_bot: Control = null
var _portrait_cam_y_off := 0.0
var _portrait_top_fade_shader: Shader = null
var _portrait_top_fade_mats: Array[ShaderMaterial] = []

func _attach_portrait_top_fade(spr: Sprite2D, fade_uv: float) -> void:
	## Smoothly fades the top cut line of tall castle towers into alpha 0 ONLY in Portrait mode,
	## eliminating both the hard horizontal edge and any opaque shroud box that would clip the Moon.
	if spr == null:
		return
	if _portrait_top_fade_shader == null:
		_portrait_top_fade_shader = Shader.new()
		_portrait_top_fade_shader.code = """shader_type canvas_item;
uniform float enabled = 0.0;
uniform float fade_uv = 0.25;
void fragment() {
	vec4 c = texture(TEXTURE, UV) * COLOR;
	if (enabled > 0.5 && fade_uv > 0.001) {
		c.a *= smoothstep(0.0, fade_uv, UV.y);
	}
	COLOR = c;
}"""
	var mat := ShaderMaterial.new()
	mat.shader = _portrait_top_fade_shader
	mat.set_shader_parameter("enabled", 1.0 if (get_viewport() != null and PauseMenu.is_portrait(get_viewport())) else 0.0)
	mat.set_shader_parameter("fade_uv", fade_uv)
	spr.material = mat
	_portrait_top_fade_mats.append(mat)

func _make_feathered_mist_tex(w: int, h: int, col: Color, edge_fade_x: float) -> ImageTexture:
	## Soft gothic storm-mist veil that is opaque at the top cut line (y <= 0.30) and dissolves smoothly to alpha 0 at bottom (y = 1.0),
	## with optional horizontal edge feathering so the open night sky & Moon stay completely unobstructed.
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for py in h:
		var v := float(py) / float(maxi(h - 1, 1))
		var ay := 1.0 if v <= 0.28 else clampf(1.0 - (v - 0.28) / 0.72, 0.0, 1.0)
		# Smoothstep vertical fade with subtle organic cloud wave
		ay = ay * ay * (3.0 - 2.0 * ay)
		for px in w:
			var u := float(px) / float(maxi(w - 1, 1))
			var ax := 1.0
			if edge_fade_x > 0.0:
				var dl := clampf(u / edge_fade_x, 0.0, 1.0)
				var dr := clampf((1.0 - u) / edge_fade_x, 0.0, 1.0)
				ax = minf(dl, dr)
				ax = ax * ax * (3.0 - 2.0 * ax)
			var wave := 0.045 * sin(u * 19.0 + v * 5.0) + 0.03 * cos(u * 31.0 - v * 7.0)
			var a := clampf((ay + wave * (1.0 - absf(2.0 * ay - 1.0))) * ax, 0.0, 1.0)
			img.set_pixel(px, py, Color(col.r, col.g, col.b, a))
	return ImageTexture.create_from_image(img)

func _build_portrait_extensions() -> void:
	## Option 1 Portrait extensions:
	## 1) Gothic night sky + subtle drifting storm clouds above battlefield (Z_BG - 6)
	## 2) Anti-truncation feathered storm-mist shroud across top cut edges of bg_part1_topleft & bg_part1_topright_* (Z_BG + 1)
	## 3) Seamless cobblestone castle wall foundation extending below y=+16 into the medieval command dock (Z_BG - 1)
	var sky_zenith := Color(0.018, 0.022, 0.042, 1.0)
	var sky_mid := Color(0.032, 0.038, 0.068, 1.0)
	var sky_horizon := Color(0.048, 0.056, 0.092, 1.0)

	_portrait_ext_top = Control.new()
	_portrait_ext_top.name = "PortraitSkyExt"
	_portrait_ext_top.position = Vector2(-500.0, -1250.0)
	_portrait_ext_top.size = Vector2(3200.0, 1120.0)
	_portrait_ext_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_ext_top.z_index = Z_BG - 6
	_portrait_ext_top.visible = false
	add_child(_portrait_ext_top)

	var top_grad := Gradient.new()
	top_grad.offsets = PackedFloat32Array([0.0, 0.55, 0.85, 1.0])
	top_grad.colors = PackedColorArray([sky_zenith, sky_mid, sky_horizon, Color(0.035, 0.040, 0.065, 1.0)])
	var top_tex := GradientTexture2D.new()
	top_tex.width = 16
	top_tex.height = 256
	top_tex.fill = GradientTexture2D.FILL_LINEAR
	top_tex.fill_from = Vector2(0.5, 0.0)
	top_tex.fill_to = Vector2(0.5, 1.0)
	top_tex.gradient = top_grad
	var sky_rect := TextureRect.new()
	sky_rect.texture = top_tex
	sky_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	sky_rect.stretch_mode = TextureRect.STRETCH_SCALE
	sky_rect.size = _portrait_ext_top.size
	sky_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_ext_top.add_child(sky_rect)

	# Subtle atmospheric gothic storm clouds (horizontal strata, soft vertical fade, zero hard horizontal seams)
	var cw := 256
	var ch := 128
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.016
	noise.fractal_octaves = 3
	noise.seed = 1992
	var cloud_img := Image.create(cw, ch, false, Image.FORMAT_RGBA8)
	for py in ch:
		var v := float(py) / float(ch - 1)
		# Smoothly fade clouds to 0 near very top and near battlefield horizon so no hard edge ever shows
		var env := sin(clampf(v, 0.0, 1.0) * PI)
		env = env * env
		for px in cw:
			var u := float(px) / float(cw)
			# Seamless horizontal sampling via cylindrical projection (no tile seams!)
			var ang := u * TAU
			var n := noise.get_noise_3d(cos(ang) * 42.0, sin(ang) * 42.0, float(py) * 2.2)
			var d := clampf((n + 0.15) * 0.95, 0.0, 1.0)
			d = d * d * env
			cloud_img.set_pixel(px, py, Color(0.28, 0.33, 0.48, d * 0.22))
	var cloud_tex := ImageTexture.create_from_image(cloud_img)
	var cloud_band := TextureRect.new()
	cloud_band.texture = cloud_tex
	cloud_band.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	cloud_band.stretch_mode = TextureRect.STRETCH_TILE
	cloud_band.position = Vector2(0.0, 180.0)
	cloud_band.size = Vector2(3200.0, 740.0)
	cloud_band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_ext_top.add_child(cloud_band)

	# Portrait top & bottom black-mist shrouds (z_index = -4: above castle/archer-tower cut edges at y=-496 and bottom seam at y=+16, behind units & HUD).
	_portrait_top_shroud = Control.new()
	_portrait_top_shroud.name = "PortraitTopShroud"
	_portrait_top_shroud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_top_shroud.z_index = -4
	_portrait_top_shroud.visible = false
	add_child(_portrait_top_shroud)

	# Top gothic black-mist band: solid pure black from y=-1250 down past the castle & archer-tower top edge (y=-496 -> -458),
	# then smoothly feathering to transparent by y=-348 so no cut texture edges ever show near the castle or towers.
	var top_shroud_grad := Gradient.new()
	top_shroud_grad.offsets = PackedFloat32Array([0.0, 0.85, 0.92, 1.0])
	top_shroud_grad.colors = PackedColorArray([
		Color(0.0, 0.0, 0.0, 1.0),
		Color(0.0, 0.0, 0.0, 1.0),
		Color(0.0, 0.0, 0.0, 0.68),
		Color(0.0, 0.0, 0.0, 0.0),
	])
	var top_shroud_tex := GradientTexture2D.new()
	top_shroud_tex.width = 16
	top_shroud_tex.height = 256
	top_shroud_tex.fill = GradientTexture2D.FILL_LINEAR
	top_shroud_tex.fill_from = Vector2(0.5, 0.0)
	top_shroud_tex.fill_to = Vector2(0.5, 1.0)
	top_shroud_tex.gradient = top_shroud_grad
	var top_shroud_tr := TextureRect.new()
	top_shroud_tr.texture = top_shroud_tex
	top_shroud_tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	top_shroud_tr.stretch_mode = TextureRect.STRETCH_SCALE
	top_shroud_tr.position = Vector2(-600.0, -1250.0)
	top_shroud_tr.size = Vector2(3400.0, 902.0)  # y=-1250..-348
	top_shroud_tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_top_shroud.add_child(top_shroud_tr)

	# Bottom cobblestone castle wall foundation starting at world y=+10 (overlapping bg_part1_bottom/bg_part2_bottom at y=+16 with zero black gap)
	_portrait_ext_bot = Control.new()
	_portrait_ext_bot.name = "PortraitGroundExt"
	_portrait_ext_bot.position = Vector2(-500.0, 10.0)
	_portrait_ext_bot.size = Vector2(3200.0, 980.0)
	_portrait_ext_bot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_ext_bot.z_index = Z_BG - 1
	_portrait_ext_bot.visible = false
	add_child(_portrait_ext_bot)

	var bot_base := ColorRect.new()
	bot_base.color = Color(0.055, 0.052, 0.050, 1.0)
	bot_base.size = _portrait_ext_bot.size
	bot_base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_ext_bot.add_child(bot_base)

	var wall_src := load("res://assets/map/bg_part1_bottom.jpg") as Texture2D
	if wall_src != null:
		# Sample ONLY pure dark cobblestone masonry (x=60..680, y=310..506) — excludes right-side pale stairs!
		var stone_atlas := AtlasTexture.new()
		stone_atlas.atlas = wall_src
		stone_atlas.region = Rect2(60, 310, 620, 196)
		var y_cur := 0.0
		var flip_row := true
		while y_cur < 760.0:
			var row_tr := TextureRect.new()
			row_tr.texture = stone_atlas
			row_tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			row_tr.stretch_mode = TextureRect.STRETCH_TILE
			row_tr.flip_v = flip_row
			row_tr.position = Vector2(0.0, y_cur)
			row_tr.size = Vector2(3200.0, 98.0)
			row_tr.modulate = Color(0.72, 0.70, 0.68, 1.0) if y_cur < 110.0 else Color(0.50, 0.48, 0.48, 1.0)
			row_tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_portrait_ext_bot.add_child(row_tr)
			y_cur += 97.0
			flip_row = not flip_row

	var bot_grad := Gradient.new()
	bot_grad.offsets = PackedFloat32Array([0.0, 0.04, 0.25, 1.0])
	bot_grad.colors = PackedColorArray([
		Color(0.02, 0.018, 0.02, 0.82),
		Color(0.02, 0.02, 0.025, 0.28),
		Color(0.025, 0.024, 0.028, 0.62),
		Color(0.018, 0.018, 0.022, 0.94),
	])
	var bot_tex := GradientTexture2D.new()
	bot_tex.width = 16
	bot_tex.height = 256
	bot_tex.fill = GradientTexture2D.FILL_LINEAR
	bot_tex.fill_from = Vector2(0.5, 0.0)
	bot_tex.fill_to = Vector2(0.5, 1.0)
	bot_tex.gradient = bot_grad
	var bot_shade := TextureRect.new()
	bot_shade.texture = bot_tex
	bot_shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bot_shade.stretch_mode = TextureRect.STRETCH_SCALE
	bot_shade.size = _portrait_ext_bot.size
	bot_shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_ext_bot.add_child(bot_shade)

	# Bottom black-mist shroud across y=-58..+260 (z_index = -4) so the lower castle wall cut & pale right-side stairs dissolve smoothly into solid black above the command dock.
	var seam_grad := Gradient.new()
	seam_grad.offsets = PackedFloat32Array([0.0, 0.16, 0.26, 1.0])
	seam_grad.colors = PackedColorArray([
		Color(0.0, 0.0, 0.0, 0.0),
		Color(0.0, 0.0, 0.0, 0.72),
		Color(0.0, 0.0, 0.0, 1.0),
		Color(0.0, 0.0, 0.0, 1.0),
	])
	var seam_tex := GradientTexture2D.new()
	seam_tex.width = 16
	seam_tex.height = 128
	seam_tex.fill = GradientTexture2D.FILL_LINEAR
	seam_tex.fill_from = Vector2(0.5, 0.0)
	seam_tex.fill_to = Vector2(0.5, 1.0)
	seam_tex.gradient = seam_grad
	var seam_lip := TextureRect.new()
	seam_lip.texture = seam_tex
	seam_lip.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	seam_lip.stretch_mode = TextureRect.STRETCH_SCALE
	seam_lip.position = Vector2(-600.0, -58.0)
	seam_lip.size = Vector2(3400.0, 320.0)
	seam_lip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_top_shroud.add_child(seam_lip)

func _update_camera_zoom() -> void:
	## Keep the battlefield filling 100% of the viewport height and width on any display aspect ratio (including notched MacBook Pro & iPhone Portrait 19.5:9).
	if camera == null or get_viewport() == null:
		return
	var vp_sz := get_viewport().get_visible_rect().size
	if vp_sz.y <= 0.0 or vp_sz.x <= 0.0:
		return
	var portrait := PauseMenu.is_portrait(get_viewport())
	if _portrait_ext_top != null:
		_portrait_ext_top.visible = portrait
	if _portrait_top_shroud != null:
		_portrait_top_shroud.visible = portrait
	if _portrait_ext_bot != null:
		_portrait_ext_bot.visible = portrait
	for pmat: ShaderMaterial in _portrait_top_fade_mats:
		if pmat != null:
			pmat.set_shader_parameter("enabled", 1.0 if portrait else 0.0)
	if _moon_spr != null and is_instance_valid(_moon_spr):
		if portrait:
			# Frame the moon cleanly in the open night sky right below the upper black-mist shroud.
			_moon_spr.position = Vector2(-95.0, -182.0)
			_moon_spr.scale = _moon_base_scale * 0.74
		else:
			_moon_spr.position = Vector2(-172.0, -223.0)
			_moon_spr.scale = _moon_base_scale
	if portrait:
		# iPhone Portrait 19.5:9 camera: default portrait_zoom_pct = 120% (120% of previous 2.255 baseline); adjustable via slider 80..150%.
		var base_zoom := 2.255 * float(PauseMenu.portrait_zoom_pct) / 100.0 if GameState.FEATURE_PORTRAIT_UI_V2 else 1.90
		var zp := clampf(base_zoom * (vp_sz.x / 960.0), 1.60 if GameState.FEATURE_PORTRAIT_UI_V2 else 1.65, 4.40 if GameState.FEATURE_PORTRAIT_UI_V2 else 2.25)
		camera.zoom = Vector2(zp, zp)
		_portrait_cam_y_off = (0.50 - 0.44) * (vp_sz.y / zp)
		camera.limit_left = -186
		camera.limit_right = 2098
		return
	_portrait_cam_y_off = 0.0
	# Background painted height is ~340 world px; DEFAULT_ZOOM (1.78) at 640px height shows 359.5 world px.
	# Slightly boost zoom when needed so neither top/bottom sky nor wide sides expose black borders.
	var z_h := maxf(DEFAULT_ZOOM, DEFAULT_ZOOM * (vp_sz.y / 640.0))
	var z_w := vp_sz.x / 810.0
	# Mobile Landscape zoomed in +3% over v30 (1.065 * 1.03 = 1.097); Desktop stays 1.0.
	var z := maxf(z_h, z_w) * (1.118 if PauseMenu.is_mobile() else 1.0)
	camera.zoom = Vector2(z, z)
	# Keep both edges inside the continuous painted strip, including shake.
	camera.limit_left = -186
	camera.limit_right = 2098

func increment_iron(amount: float) -> void:
	var prev := int(iron)
	iron = minf(iron + amount, float(iron_cap))
	if int(iron) != prev:
		hud.on_iron_changed()

func can_afford_iron(cost: int) -> bool:
	return iron >= cost

func can_upgrade_iron_cap() -> bool:
	## Below the cap tier and affordable right now — drives the chip's glow.
	var caps: Array = DB.iron_level_caps()
	if iron_level >= caps.size():
		return false
	var prices: Array = DB.iron_level_upgrade_prices()
	if iron_level - 1 >= prices.size():
		return false
	return iron >= float(prices[iron_level - 1])

func _iron_rate_for_level(ilvl: int) -> float:
	## Vanilla L1..L4 scale by 1.5^(ilvl-1) up to L4 (125 cap = 3.88125/s);
	## DLC L5 = 1.25x vanilla max (4.8516/s), DLC max L6+ = 1.50x vanilla max (5.8219/s).
	var rate_factor := float(DB.table("globals").get("iron_rate_upgrade_factor", 1.5))
	const VANILLA_MAX_IRON_LVL := 4
	if ilvl <= VANILLA_MAX_IRON_LVL:
		return IRON_BASE_RATE * pow(rate_factor, float(maxi(ilvl - 1, 0)))
	var l4_rate := IRON_BASE_RATE * pow(rate_factor, float(VANILLA_MAX_IRON_LVL - 1))
	if ilvl == 5:
		return l4_rate * 1.25
	return l4_rate * 1.50

func upgrade_iron_cap() -> bool:
	## Spends IRON (never gold); per-wave only — NOT persisted.
	var caps: Array = DB.iron_level_caps()
	if iron_level >= caps.size():
		hud.flash_message("Iron cap is MAXED")
		return false
	var prices: Array = DB.iron_level_upgrade_prices()
	if iron_level - 1 >= prices.size():
		hud.flash_message("Iron cap is MAXED")
		return false
	var price := int(prices[iron_level - 1])
	if iron < price:
		hud.flash_message("Need %d iron to raise the cap" % price)
		return false
	iron -= price
	iron_level += 1
	iron_cap = int(caps[iron_level - 1])
	iron_rate = _iron_rate_for_level(iron_level)
	play_sfx("objects_units_spawn_blacksmith_ill_stand_by_ya")
	return true

# ------------------------------------------------------------------ spells

var _spell_wave := -1
var _spell_picks: Array = []
var _spell_list: Array = []

func equipped_spells() -> Array:
	if GameState.current_wave != _spell_wave or _spell_picks != GameState.selected_spells:
		_spell_wave = GameState.current_wave
		_spell_picks = GameState.selected_spells.duplicate()
		_spell_list = _resolve_spell_list()
	return _spell_list

func _resolve_spell_list() -> Array:
	## No player pick yet = auto-equip by unlock order.
	var unlocked: Array = []
	for id: String in SPELL_PRIORITY:
		var entry := DB.entry("spells", id)
		if entry.is_empty():
			continue
		if GameState.current_wave >= int(entry.get("unlock_wave", 1)):
			unlocked.append(id)
	if not GameState.selected_spells.is_empty():
		# the player's picks, filtered to what's unlocked this wave
		var picked: Array = []
		for id: String in GameState.selected_spells:
			if id in unlocked:
				picked.append(id)
		if not picked.is_empty():
			return picked
	var out: Array = []
	if unlocked.size() > 0 and GameState.getNumSpellSlotsUnlocked() > 0:
		out.append(unlocked[0])
	for id: String in unlocked:
		if not id in out and out.size() < GameState.getNumSpellSlotsUnlocked():
			out.append(id)
			break
	return out

func cast_spell(id: String, target_x := -1.0) -> bool:
	if not GameState.unlocked("spells",id) or spell_cooldowns.get(id, 0.0) > 0.0 or ash == null or ash.state == Unit.State.DEAD:
		return false
	var lvl := GameState.get_type_level(id)
	var cd: Variant = DB.get_stat("spells", id, "cooldown", lvl)
	var cd_val := float(cd) if cd != null else 20.0
	spell_cooldowns[id] = cd_val
	spell_cooldown_max[id] = cd_val
	# The press sound fires immediately; non-user-targeted spells land at ash + offset + auto_target_offset.
	var press: Variant = DB.entry("spells", id).get("on_button_press_sound")
	if press != null and str(press) != "":
		play_uri_list(str(press), "", true)
	var off: Variant = DB.get_stat("spells", id, "auto_target_offset", lvl)
	var cast_x: float = target_x if target_x >= 0.0 \
		else ash.position.x + NON_USER_TARGETED_SPELL_OFFSET + (float(off) if off != null else 0.0)
	# super_boomstick_blast already swings attack_a in _cast_super_boomstick — don't double-play.
	# arrow_volley, catapults_spell, deathcoaster_spell, and vortex use standing cast lock so Ash
	# stands still, raises and lowers his hand, and completes the full cast clip before moving.
	if id in ["arrow_volley", "catapults_spell", "deathcoaster_spell", "vortex"]:
		if not ash.super_aiming:
			ash.begin_spell_cast()
	elif id != "super_boomstick_blast" and not ash.super_aiming:
		ash.play_cast_anim()
	match id:
		"arrow_volley":
			_cast_arrow_volley(lvl, cast_x)
		"super_boomstick_blast":
			_cast_super_boomstick(lvl)
		"vortex":
			_cast_vortex(lvl, cast_x)
		"magic_words":
			_cast_magic_words(lvl)
		"catapults_spell":
			_cast_catapult_volley(lvl, cast_x)
		"deathcoaster_spell":
			_cast_deathcoaster(lvl)
	return true

func _cast_arrow_volley(lvl: int, start_x: float) -> void:
	## Hidden homing shots per living enemy, plus a visible rain of num_arrows.
	var range_v: Variant = DB.get_stat("spells", "arrow_volley", "range", lvl)
	var range_: float = float(range_v) if range_v != null else 80.0
	var ammo_v: Variant = DB.get_stat("spells", "arrow_volley", "ammo", lvl)
	var ammo := str(ammo_v) if ammo_v != null else "volley_arrows"
	var dmg_v: Variant = DB.get_stat("ammo", ammo, "damage", lvl)
	var damage := int(float(dmg_v) if dmg_v != null else 0.0)
	var speed_v: Variant = DB.get_stat("ammo", ammo, "speed", lvl)
	var speed := float(speed_v) if speed_v != null else 1500.0
	var flaming: bool = DB.get_stat("ammo", ammo, "flaming", lvl) == true
	var fdps_v: Variant = DB.get_stat("ammo", ammo, "flame_dps", lvl)
	var flame_dps := float(fdps_v) if fdps_v != null else 0.0
	var explosive: bool = DB.get_stat("ammo", ammo, "explosive", lvl) == true
	var sr_v: Variant = DB.get_stat("ammo", ammo, "splash_range", lvl)
	var splash_range := float(sr_v) if sr_v != null else 0.0
	var av_vuln := GameState.arrow_volley_vuln_pct(lvl)
	var av_vuln_dur := GameState.arrow_volley_vuln_dur(lvl)
	play_sfx("arrow_volley")  # spells.arrow_volley on_cast_event_sound

	var num_arrows := int(floor(range_ * 2.0 / 7.5))
	var damage_y := 100.0 * float(num_arrows) * 0.25
	for u: Unit in _team_objects(Unit.Team.ENEMY):
		if u.state == Unit.State.DEAD or u.vortex_taken:
			continue
		if u.position.x < start_x or u.position.x > start_x + range_ * 2.0:
			continue
		var a := VolleyArrow.new()
		a.main = self
		a.victim = u
		a.dest = u.position
		a.is_hidden = true
		a.speed = speed
		a.damage = damage
		a.flaming = flaming
		a.flame_dps = flame_dps
		a.explosive = explosive
		a.splash_range = splash_range
		a.vuln_pct = av_vuln
		a.vuln_dur = av_vuln_dur
		a.position = u.position + Vector2(-300.0, -(400.0 + damage_y))
		fx_layer.add_child(a)

	var arrow_tex: Texture2D = load("res://assets/fx/blur_flaming_arrow.webp")
	var y_locs: Array = []
	for i in num_arrows:
		y_locs.append(100.0 * float(i + 1))
	for i in num_arrows:
		var tx := start_x + float(i) * 7.5
		var ty := -ground_y(tx) - (float(randi() % 41 - 20) + 20.0)
		var pick := randi() % y_locs.size()
		var rise: float = y_locs[pick]
		y_locs.remove_at(pick)
		var a2 := VolleyArrow.new()
		a2.main = self
		a2.dest = Vector2(tx, ty)
		a2.speed = speed
		a2.tex = arrow_tex
		a2.position = a2.dest + Vector2(-300.0, -(400.0 + rise))
		fx_layer.add_child(a2)

func _cast_super_boomstick(lvl: int) -> void:
	## Retail spells.luc + super_boomstick_weapon.luc: plays Ash's attack_a, delivers blast at strike (0.333 s),
	## knockback x20, 3.5x muzzle flash scale + "BOOM!" cloud.
	if ash == null or not is_instance_valid(ash):
		return
	ash.begin_super_boomstick()
	var strike_t := float(Unit.STRIKE_TIMES["ash"]["attack_a"])
	# Hold Ash's next normal boomstick shot until the Super Boomstick recoil finishes.
	ash.attack_cooldown = maxf(ash.attack_cooldown, ash.attack_interval + strike_t)
	var dmg_v: Variant = DB.get_stat("weapons", "super_boomstick", "damage", lvl)
	var dmg := int(float(dmg_v) if dmg_v != null else 35.0)
	var shooter_ref := weakref(ash) as WeakRef
	var cast_generation := _battle_generation
	get_tree().create_timer(strike_t, false).timeout.connect(func() -> void:
		var ash_ref := shooter_ref.get_ref() as Unit
		if cast_generation != _battle_generation or not is_instance_valid(ash_ref) or ash_ref != ash:
			return
		if not ash_ref.super_aiming:
			return
		ash_ref.super_fired = true
		if ash_ref.state != Unit.State.DEAD and not wave_over:
			_fire_super_boomstick(ash_ref, dmg, lvl))

func _fire_super_boomstick(shooter: Unit, dmg: int, lvl: int) -> void:
	play_sfx("super_boomstick_hit")
	var muzzle := _muzzle_pos(shooter)
	_spawn_muzzle_flash(muzzle, 3.5)
	_spawn_boom_cloud(muzzle)
	# Original cast fires once at values[1]. Use the nearest forward unit for
	# range ordering, retaining roster order on ties. Splash has no impulse.
	var reach := float(DB.get_stat("weapons", "super_boomstick", "range", lvl))
	var radius := float(DB.get_stat("weapons", "super_boomstick", "splash_range", lvl))
	var victim: Unit = null
	for u: Unit in _team_objects(Unit.Team.ENEMY):
		if u.state == Unit.State.DEAD or u.vortex_taken or u.is_prop or u.is_queued_for_deletion():
			continue
		var dx := u.position.x - shooter.position.x
		if dx >= 0.0 and dx <= reach and (victim == null or dx < reach):
			victim = u
			reach = dx
	if victim != null:
		var impact := victim.position.x
		victim.take_damage(dmg, shooter, 20.0)
		var freeze_sec := GameState.super_boomstick_freeze_sec(lvl)
		if freeze_sec > 0.0 and is_instance_valid(victim) and victim.state != Unit.State.DEAD:
			victim.apply_freeze(freeze_sec)
		if radius > 0.0:
			splash_damage(impact, radius, dmg, shooter, victim)
			if freeze_sec > 0.0:
				for u2: Unit in _team_objects(Unit.Team.ENEMY):
					if u2 == victim or not is_instance_valid(u2) or u2.state == Unit.State.DEAD or u2.vortex_taken or u2.is_prop:
						continue
					if absf(u2.position.x - impact) <= radius:
						u2.apply_freeze(freeze_sec)

func _muzzle_pos(u: Unit) -> Vector2:
	## Boomstick muzzle world point.
	return Vector2(u.position.x + 35.0 * signf(u.facing if u.facing != 0.0 else 1.0),
		u.position.y - u.height * u.body_scale * 0.6)

func _spawn_muzzle_flash(pos: Vector2, mult := 1.0) -> void:
	## Pop 0 -> full sliding right, then collapse back and fade (super_boomstick uses 3.5x scale).
	var flash := Sprite2D.new()
	flash.texture = load("res://assets/fx/muzzle_flash.webp")
	flash.position = pos
	flash.scale = Vector2.ZERO
	flash.z_index = 50
	fx_layer.add_child(flash)
	var s := EFFECT_TEXEL * mult
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(flash, "scale", Vector2.ONE * s, 0.15)
	tw.tween_property(flash, "position:x", pos.x + 198.0 * s * 0.5, 0.15)
	tw.chain().tween_property(flash, "modulate:a", 0.0, 0.15)
	tw.parallel().tween_property(flash, "scale", Vector2.ZERO, 0.15)
	tw.parallel().tween_property(flash, "position:x", pos.x, 0.15)
	tw.chain().tween_callback(flash.queue_free)

func _spawn_smoke_puff(pos: Vector2) -> void:
	## Pop in, then drift up while fading over 1.2 s.
	var puff := Sprite2D.new()
	puff.texture = load("res://assets/fx/smoke_puff.webp")
	puff.position = pos
	puff.scale = Vector2.ZERO
	puff.z_index = 50
	fx_layer.add_child(puff)
	var s := EFFECT_TEXEL
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(puff, "scale", Vector2.ONE * s, 0.15)
	tw.tween_property(puff, "position:x", pos.x + 147.0 * s * 0.5, 0.15)
	tw.tween_property(puff, "modulate:a", 1.0, 0.15)
	tw.chain().tween_property(puff, "position:y", pos.y - 129.0 * s * 0.5, 1.2) \
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	tw.parallel().tween_property(puff, "modulate:a", 0.0, 1.2)
	tw.chain().tween_callback(puff.queue_free)

func _spawn_boom_cloud(pos: Vector2) -> void:
	## BOOM cloud pops in at the muzzle, then fades over 1.2 s.
	var cloud := Sprite2D.new()
	cloud.texture = load("res://assets/ui/hud/boom_blast.webp")
	cloud.position = pos
	cloud.scale = Vector2.ZERO
	cloud.z_index = 50
	fx_layer.add_child(cloud)
	var s := EFFECT_TEXEL
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(cloud, "scale", Vector2.ONE * s, 0.15)
	tw.tween_property(cloud, "position:x", pos.x + 403.0 * s * 0.5, 0.15)
	tw.tween_property(cloud, "modulate:a", 0.75, 0.15)
	tw.chain().tween_property(cloud, "modulate:a", 0.0, 1.2)
	tw.chain().tween_callback(cloud.queue_free)

func anim_has(u: Unit, clip: String) -> bool:
	## Clip presence on either render path (baked strips AND the live 3D actor).
	return u != null and u._has_clip(clip)

func _cast_vortex(lvl: int, target_x: float) -> void:
	## The fake book appears ahead and sucks non-unique enemies until the budget runs out.
	var dmg_v: Variant = DB.get_stat("spells", "vortex", "damage", lvl)
	var budget := float(dmg_v) if dmg_v != null else 55.0
	# Clamped onto the walkable field — past the path ends the book floats off-map.
	var book_x := clampf(target_x + 50.0, ally_spawn_x + 60.0, enemy_spawn_x - 60.0)
	var victims: Array = []
	for u: Unit in _team_objects(Unit.Team.ENEMY):
		if u.state == Unit.State.DEAD or u.vortex_taken:
			continue
		var uniq: Variant = DB.entry("units", u.unit_type).get("unique", false)
		if bool(uniq):
			continue
		if absf(u.position.x - book_x) <= 200.0:
			victims.append(u)
	# Frontline first (smallest x = closest to Ash / castle) so Vortex prioritizes eating frontline enemies before backline units.
	# Hard cap of 3 sucked/eaten units per cast; DLC Lv 11-15 gather-pull still pulls nearby survivors inward.
	const VORTEX_MAX_EATEN := 3
	victims.sort_custom(func(a, b): return a.position.x < b.position.x)
	var eaten: Array = []
	for u: Unit in victims:
		eaten.append(u)
		budget -= maxf(u.health, 1.0)
		if eaten.size() >= VORTEX_MAX_EATEN or budget < 0.0:
			break
	# Do NOT gate the book spawn on targets in range; victims go neutral now so nothing can kill them mid-suck and double-count.
	for u: Unit in eaten:
		u.vortex_taken = true
		u.set_process(false) # VortexSuck now owns the trajectory.
		u._cancel_strike()
		u.clear_debuff_icons()
		u.queue_redraw()
	play_sfx("fx_the_wrong_book_special_attack")
	play_sfx("fx_vortex_03", -3.0)
	var t := VortexSuck.new()
	t.main = self
	t.book_x = book_x
	t.ground_y = -ground_y(book_x)
	t.pull_duration = GameState.vortex_pull_sec(lvl)
	t.victims = eaten
	fx_layer.add_child(t)

func _cast_magic_words(lvl: int) -> void:
	var generation := _battle_generation
	## A fizzle heals later; a success summons later — both resolve at the 1.65 s timer.
	var necktie: Variant = DB.get_stat("spells", "magic_words", "necktie_chance", lvl)
	var necktie_p := float(necktie if necktie != null else 0.0)
	var fizzle := necktie_p > 0.0 and randf() < necktie_p
	if ash != null and is_instance_valid(ash):
		_play_magic_words_effect("necktie" if fizzle else "nicto")
	if fizzle:
		play_sfx("objects_skills_ash_words_necktie_short")  # assets.words_fail
		get_tree().create_timer(1.65).timeout.connect(func() -> void:
			if generation == _battle_generation and not wave_over:
				_magic_words_necktie(lvl))
	else:
		play_sfx("objects_skills_ash_words_cough")  # assets.words_success
		get_tree().create_timer(1.65).timeout.connect(func() -> void:
			if generation == _battle_generation and not wave_over:
				_magic_words_summon(lvl))

func _spawn_granny_effect(model_uri: String, clip: String, at: Vector2, z: int,
		tex_path := "") -> Node:
	## Headless runs return null — callers keep their sprite fallbacks.
	if DisplayServer.get_name() == "headless":
		return null
	if tex_path == "":
		tex_path = "res://assets/units/%s.webp" % GrannyActor3D.glb_stem_for_model(model_uri)
	if not ResourceLoader.exists(tex_path):
		return null
	var a := GrannyActor3D.new()
	if not a.setup(model_uri, load(tex_path)) or not a.has_clip(clip):
		a.free()
		return null
	a.position = at
	a.z_index = z
	fx_layer.add_child(a)
	a.play_clip(clip, false)
	var tw := a.create_tween()
	tw.tween_interval(maxf(a.get_clip_length(clip), 0.1))
	tw.tween_callback(a.queue_free)
	return a

func _magic_words_necktie(lvl: int) -> void:
	## Retail magic_words_spell.luc:66-76: heals living allies that have PartHealth (excludes wall archers, catapults, and props).
	if wave_over:
		return
	if ash != null and is_instance_valid(ash):
		ash.show_necktie()
	var heal_v: Variant = DB.get_stat("spells", "magic_words", "heal_percent", lvl)
	var heal := float(heal_v) if heal_v != null else 0.25
	for u: Unit in _team_objects(Unit.Team.ALLY):
		if u.state == Unit.State.DEAD or u.is_prop or u.is_wall_archer or u.is_catapult:
			continue
		var amount := int(floor(heal * u.max_health))
		if amount <= 0:
			continue
		u.heal(amount)
		_spawn_heal_signs(u)

func _spawn_heal_signs(u: Unit) -> void:
	## util.showHealSign defaults: heal_effect, clip length 1.1.
	spawn_sign(u)

func _magic_words_summon(lvl: int) -> void:
	## ONE random spawn_unit entry; units appear left of Ash, stunned and spell-blue.
	## DLC Lv 12+: in addition to summoning allies, also heals all living field allies by ally_heal_percent (8%..40%).
	if wave_over:
		return
	var bonus_heal_v: Variant = DB.get_stat("spells", "magic_words", "ally_heal_percent", lvl)
	var bonus_heal := float(bonus_heal_v) if bonus_heal_v != null else 0.0
	if bonus_heal > 0.0:
		for ally: Unit in _team_objects(Unit.Team.ALLY):
			if ally.state == Unit.State.DEAD or ally.is_prop or ally.is_wall_archer or ally.is_catapult:
				continue
			var amount := int(floor(bonus_heal * ally.max_health))
			if amount <= 0:
				continue
			ally.heal(amount)
			_spawn_heal_signs(ally)
	var units_v: Variant = DB.get_stat("spells", "magic_words", "spawn_unit", lvl)
	var nums_v: Variant = DB.get_stat("spells", "magic_words", "spawn_num", lvl)
	if units_v == null or ash == null or not is_instance_valid(ash):
		return
	var raw_units: PackedStringArray = str(units_v).split(";")
	var raw_nums: PackedStringArray = str(nums_v).split(";") if nums_v != null else PackedStringArray()
	var unit_list: Array = []
	var num_list: Array = []
	for ui in raw_units.size():
		var candidate := str(raw_units[ui]).strip_edges()
		if candidate == "" or candidate == "wiseman":
			continue  # Magic Words never summons Wiseman.
		unit_list.append(candidate)
		num_list.append(int(raw_nums[ui]) if ui < raw_nums.size() else 1)
	if unit_list.is_empty():
		return
	var idx := randi() % unit_list.size()
	var type_name := str(unit_list[idx])
	var n := int(num_list[idx]) if idx < num_list.size() else 1
	var sum_lvl_v: Variant = DB.get_stat("spells", "magic_words", "summon_level", lvl)
	var sum_lvl := int(sum_lvl_v) if sum_lvl_v != null else 1
	if GameState.dlc_upgrades_unlocked() and lvl >= 11:
		# DLC Magic Words (Lv 11-15): summon levels scale +2 per spell level (11->12, 12->14, 13->16, 14->18, 15->20).
		sum_lvl = 10 + (lvl - 10) * 2
	# All summoned allies appear on the same frame. Render the Mac poof once
	# per cast, even on phones or a busy field, and share it across the group.
	var summon_poof: GrannyActor3D = null
	for i in range(1, n + 1):
		var x := clampf(ash.position.x - 30.0 * float(i), ally_spawn_x, enemy_spawn_x - 40.0)
		var u := _make_unit(type_name, sum_lvl, Unit.Team.ALLY)
		u.is_magic_summon = true
		u.position = _g(x, ground_y(x))
		u.lane_offset = _next_slot(u.unit_type)
		u.position.y += u.lane_offset
		u.walk_in_x = x
		# A hold via knockback, not a direct stumble_time write.
		u.apply_knockback(0.0, float(i) * 0.065)
		# the spell's permanent light-blue tint, hidden until the fade_in_sequence runs
		# (SleepAction 0.25, then 0.5 s alpha lerp to full alpha)
		u.base_tint = Color(0.75, 0.75, 1.0, 1.0)
		u.modulate = Color(0.75, 0.75, 1.0, 0.0)
		_mark_unique_spawned(type_name)
		u.died.connect(_on_unit_died)
		u.corpse_destroyed.connect(_on_unit_corpse_destroyed)
		units_layer.add_child(u)
		var tw := u.create_tween()
		tw.tween_interval(0.25)
		tw.tween_property(u, "modulate:a", 1.0, 0.5)
		if i == 1:
			summon_poof = _spawn_granny_effect("mesh/objects/spells/poof.gr2", "poof", u.position, 5) as GrannyActor3D
		if summon_poof == null:
			_spawn_poof_sprite(u)
		elif i > 1:
			summon_poof.add_effect_copy(u.position - summon_poof.position)
		_maybe_spawn_subordinates(u)

static var _catapult_burst_atlas: AtlasTexture = null
static var _poof_puff_atlas: AtlasTexture = null

func _spawn_catapult_explosion_2d(at: Vector2) -> void:
	## Cropped 2D fallback using the single orange starburst region from catapult_explosion.webp (never the raw 8-part 3D atlas).
	if fx_layer == null:
		return
	if _catapult_burst_atlas == null:
		var sheet := load("res://assets/fx/catapult_explosion.webp") as Texture2D
		if sheet != null:
			var atlas_tex := AtlasTexture.new()
			atlas_tex.atlas = sheet
			atlas_tex.region = Rect2(138.0, 4.0, 114.0, 92.0)
			_catapult_burst_atlas = atlas_tex
	if _catapult_burst_atlas == null:
		return
	var ex := Sprite2D.new()
	ex.texture = _catapult_burst_atlas
	ex.position = at + Vector2(0.0, -18.0)
	ex.scale = Vector2.ONE * (EFFECT_TEXEL * 0.72)
	ex.z_index = Z_FG
	fx_layer.add_child(ex)
	var tw := ex.create_tween().set_parallel(true)
	tw.tween_property(ex, "scale", Vector2.ONE * (EFFECT_TEXEL * 1.10), 0.36).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	tw.tween_property(ex, "modulate:a", 0.0, 0.38)
	tw.chain().tween_callback(ex.queue_free)

func _spawn_poof(u: Unit) -> void:
	## Poof at the unit; cropped single smoke puff fallback (never dumps the full 256x96 multi-part 3D poof atlas).
	var allow_3d_fx: bool = not PauseMenu.is_mobile() and GrannyActor3D.live_actor_count() < GrannyActor3D.max_3d_budget() and (fx_layer == null or fx_layer.get_child_count() < 50)
	if allow_3d_fx and _spawn_granny_effect("mesh/objects/spells/poof.gr2", "poof", u.position, 5) != null:
		return
	_spawn_poof_sprite(u)

func _spawn_poof_sprite(u: Unit) -> void:
	if fx_layer == null:
		return
	if _poof_puff_atlas == null:
		var sheet := load("res://assets/ui/hud/poof.webp") as Texture2D
		if sheet != null:
			var at := AtlasTexture.new()
			at.atlas = sheet
			at.region = Rect2(54.0, 2.0, 78.0, 92.0)
			_poof_puff_atlas = at
	if _poof_puff_atlas == null:
		return
	var s := Sprite2D.new()
	s.texture = _poof_puff_atlas
	s.position = u.position + Vector2(0.0, -u.height * u.body_scale * 0.45)
	s.scale = Vector2.ONE * (EFFECT_TEXEL * 0.65)
	s.z_index = Z_FG
	fx_layer.add_child(s)
	var tw := s.create_tween().set_parallel(true)
	tw.tween_property(s, "scale", Vector2.ONE * (EFFECT_TEXEL * 1.05), 0.45).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	tw.tween_property(s, "modulate:a", 0.0, 0.48)
	tw.chain().tween_callback(s.queue_free)

func summon_at(type_name: String, lvl: int, x: float) -> Unit:
	var u := _make_unit(type_name, lvl, Unit.Team.ALLY)
	u.position = _g(x, ground_y(x))
	u.lane_offset = _next_slot(u.unit_type)
	u.position.y += u.lane_offset
	# Walk forward (right) from whichever is farther right (x or ally_spawn_x) so wave-hero Henry never runs backward.
	u.walk_in_x = maxf(x, ally_spawn_x) + randf_range(12.0, 36.0)
	_mark_unique_spawned(type_name)
	u.died.connect(_on_unit_died)
	u.corpse_destroyed.connect(_on_unit_corpse_destroyed)
	units_layer.add_child(u)
	_maybe_spawn_subordinates(u)
	return u

# ------------------------------------------------------- ally subordinates

func _maybe_spawn_subordinates(parent: Unit) -> void:
	## Subordinates spawn 1 s later, no spawn sound.
	if parent == null or not is_instance_valid(parent):
		return
	if str(DB.entry("units", parent.unit_type).get("script", "")) != "allyunit":
		return
	var sub: Variant = DB.get_stat("units", parent.unit_type, "subordinate", parent.level)
	var count: Variant = DB.get_stat("units", parent.unit_type, "subordinate_count", parent.level)
	if sub == null or count == null or int(count) <= 0 or str(sub) == "":
		return
	var sub_type := str(sub)
	if DB.entry("units", sub_type).is_empty():
		return
	var n := GameState.arthur_subordinate_count(parent.level) if parent.unit_type == "arthur" else int(count)
	var lvl := parent.level
	var home_x := parent.position.x
	var is_arthur := parent.unit_type == "arthur"
	var parent_ref: WeakRef = weakref(parent)
	var wave_token := _battle_generation
	print("[ally] %s summons %d x %s (L%d)" % [parent.unit_type, n, sub_type, lvl])
	get_tree().create_timer(1.0).timeout.connect(func() -> void:
		if wave_token != _battle_generation or parent_ref.get_ref() == null or wave_over:
			return
		for i in n:
			var idx := i
			var spawn_delay := 0.35 * float(idx)
			var voice_delay := 0.0 if idx == 0 else (0.95 * float(idx) + randf_range(0.0, 0.22))
			if spawn_delay <= 0.0:
				_spawn_ally_on_path(sub_type, lvl, home_x)
			else:
				get_tree().create_timer(spawn_delay).timeout.connect(func() -> void:
					if not wave_over and wave_token == _battle_generation:
						_spawn_ally_on_path(sub_type, lvl, home_x))
			# Keep the original 2-archer spawn voice cadence even when DLC Arthur summons 3 or 4 archers.
			if not is_arthur or idx < 2:
				if voice_delay <= 0.0:
					play_unit_sound(sub_type, "spawn")
				else:
					get_tree().create_timer(voice_delay).timeout.connect(func() -> void:
						if not wave_over and wave_token == _battle_generation:
							play_unit_sound(sub_type, "spawn")))

func _spawn_ally_on_path(type_name: String, lvl: int, near_x: float) -> Unit:
	var u := _make_unit(type_name, lvl, Unit.Team.ALLY)
	var sx := clampf(near_x, ally_spawn_x, enemy_spawn_x - 40.0)
	u.position = _g(sx, ground_y(sx))
	u.lane_offset = _next_slot(u.unit_type)
	u.position.y += u.lane_offset
	u.walk_in_x = sx + randf_range(12.0, 38.0)
	u.died.connect(_on_unit_died)
	u.corpse_destroyed.connect(_on_unit_corpse_destroyed)
	units_layer.add_child(u)
	return u

func on_wave_hero_spawn(hero_type: String) -> void:
	## Banner + level-1 hero spawn; he walks in like any summoned ally.
	if wave_over or DB.entry("units", hero_type).is_empty():
		return
	print("[wave] hero spawn tag -> ", hero_type)
	if tutorial != null:
		tutorial.show_hero_banner("A hero has appeared!")
	var spawn_x: float = maxf(ash.position.x - 300.0, ally_spawn_x - 100.0)
	var u := summon_at(hero_type, 1, spawn_x)
	play_unit_sound(hero_type, "spawn")  # createUnitOnPath plays it by default

# ------------------------------------------------------- buff bubbles / signs

func ignite_archer(archer: Unit) -> void:
	if archer == null or not is_instance_valid(archer) or archer.state == Unit.State.DEAD:
		return
	# Keep the eight-cell flame attached while the archer moves (parented to archer, not fx_layer).
	var flame := AnimatedSprite2D.new()
	flame.name = "TorchGift"
	flame.sprite_frames = Unit.fire_frames(true)
	flame.z_index = 1
	flame.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	var h := archer.height * archer.body_scale
	flame.position = Vector2(h * 0.24,-h * 0.54)
	archer.add_child(flame)
	flame.play()
	var tw := flame.create_tween().set_parallel()
	tw.tween_property(flame,"position:y",-h*1.55,0.72).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(flame,"scale",Vector2.ONE*0.86,0.18).from(Vector2.ONE*0.32)
	tw.tween_property(flame,"modulate:a",0.0,0.39).set_delay(0.33)
	tw.chain().tween_callback(flame.queue_free)

func spawn_bubble(u: Unit, tex_path: String, height := 100.0, tex_scale := 1.0) -> void:
	## Pops in at the unit's middle, rises while fading, pulses 2x -> 1x.
	var fx_cap := 220 if tex_path.contains("buff_sword") else 85
	if fx_layer != null and fx_layer.get_child_count() >= fx_cap:
		return
	var tex: Texture2D = load(tex_path)
	if tex == null or u == null or not is_instance_valid(u):
		return
	var s := Sprite2D.new()
	s.texture = tex
	s.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	s.scale = Vector2.ONE * 0.5 * tex_scale  # engine draws textures at half px size
	s.position = u.position + Vector2(0.0, -tex.get_height() * 0.25 * tex_scale)
	s.z_index = Z_FG
	fx_layer.add_child(s)
	var tw := s.create_tween()
	tw.set_parallel(true)
	tw.tween_property(s, "position:y", s.position.y - height, 0.65) \
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)  # InterpAction.Fall
	tw.tween_property(s, "modulate:a", 0.0, 0.65)
	tw.tween_property(s, "scale", Vector2.ONE * tex_scale, 0.325) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.chain().tween_property(s, "scale", Vector2.ONE * 0.5 * tex_scale, 0.325) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.chain().tween_callback(s.queue_free)

func spawn_sign(u: Unit, tex_path := "res://assets/fx/heal_effect.webp", length := 1.1) -> void:
	## Three rising copies {100,90,80} drift {0,10,-10}, staggered.
	if fx_layer != null and fx_layer.get_child_count() >= 85:
		return
	var heights := [100.0, 90.0, 80.0]
	var drifts := [0.0, 10.0, -10.0]
	for i in 3:
		var s := RisingSign.new()
		s.delay = float(i + 1) * length * 0.1
		s.rise = heights[i]
		s.drift = drifts[i]
		s.phase = length * 0.5
		s.tex_path = tex_path
		s.position = u.position + Vector2(0.0, -u.height * u.body_scale * 0.5)
		fx_layer.add_child(s)

class RisingSign extends Node2D:
	## One rising sprite; tex + phase configurable.
	var delay := 0.11
	var rise := 100.0
	var drift := 0.0
	var phase := 0.55
	var tex_path := "res://assets/fx/heal_effect.webp"
	var _t := 0.0
	var _from := Vector2.ZERO
	var _spr: Sprite2D

	func _ready() -> void:
		_from = position
		_spr = Sprite2D.new()
		_spr.texture = load(tex_path)
		_spr.scale = Vector2.ONE * EFFECT_TEXEL
		_spr.modulate.a = 0.0
		_spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		add_child(_spr)

	func _process(dt: float) -> void:
		_t += dt
		if _t < delay:
			return
		var t := _t - delay
		if t >= phase * 2.0:
			queue_free()
			return
		if t < phase:
			var k := t / phase
			var fall := 1.0 - (1.0 - k) * (1.0 - k)  # InterpAction.Fall
			position = _from + Vector2(drift * fall, -rise * fall)
			_spr.modulate.a = 1.0
			_spr.scale = Vector2.ONE * EFFECT_TEXEL
		else:
			var k2 := clampf((t - phase) / phase, 0.0, 1.0)
			position = _from + Vector2(drift, -rise)
			_spr.modulate.a = 1.0 - k2
			var sc := smoothstep(0.0, 1.0, clampf((t - phase) / (phase * 0.5), 0.0, 1.0)) \
				if t < phase * 1.5 \
				else 1.0 - smoothstep(0.0, 1.0, clampf((t - phase * 1.5) / (phase * 0.5), 0.0, 1.0))
			_spr.scale = Vector2.ONE * EFFECT_TEXEL * lerpf(1.0, 2.0, sc)

func _cast_catapult_volley(lvl: int, start_x: float) -> void:
	## num_rocks strafe the zone; each impact does zone damage, knockback, explosion, shake.
	var range_v: Variant = DB.get_stat("spells", "catapults_spell", "range", lvl)
	var range_: float = float(range_v) if range_v != null else 80.0
	var num_rocks := int(floor(range_ * 2.0 / 70.0))
	if num_rocks <= 0:
		return
	play_sfx("fx_catapult_volley")  # spells.catapults_spell on_cast_event_sound
	# Keep only Ash's own on_button_press_sound voice (objects_skills_ash_catapults); do not layer Arthur's voice.
	var dmg_v: Variant = DB.get_stat("ammo", "volley_rocks", "damage", lvl)
	var damage := float(dmg_v) if dmg_v != null else 180.0
	var flaming: bool = DB.get_stat("ammo", "volley_rocks", "flaming", lvl) == true
	var fdps_v: Variant = DB.get_stat("ammo", "volley_rocks", "flame_dps", lvl)
	var flame_dps := float(fdps_v) if fdps_v != null else 0.0
	var sr_v: Variant = DB.get_stat("ammo", "volley_rocks", "splash_range", lvl)
	var splash_range := float(sr_v) if sr_v != null else 0.0
	var kb_v: Variant = DB.get_stat("ammo", "volley_rocks", "knockback_multiplier", lvl)
	var knockback := float(kb_v) if kb_v != null else 0.0  # read for parity; the
	# ammo Lua punts a FIXED 50 px, it never consults this multiplier
	var dds_v: Variant = DB.get_stat("ammo", "volley_rocks", "on_deal_damage_sound", lvl)
	var rock_tex: Texture2D = load("res://assets/fx/blur_flaming_rock.webp" if flaming
		else "res://assets/fx/blur_rock.webp")
	var scorch_dps := GameState.catapult_burn_dps(lvl)
	var scorch_dur := GameState.catapult_burn_duration(lvl)
	var y_locs: Array = []
	for i in num_rocks:
		y_locs.append(75.0 * float(i + 1))
	for i in num_rocks:
		var tx := start_x + float(i) * 70.0
		var pick := randi() % y_locs.size()
		var rise: float = y_locs[pick]
		y_locs.remove_at(pick)
		var r := VolleyRock.new()
		r.main = self
		r.dest = Vector2(tx, -ground_y(tx))
		r.speed = 1500.0  # volley_rocks level speed
		r.damage = damage / float(num_rocks)
		r.raw_damage = damage
		r.num_rocks = num_rocks
		r.zone_from = start_x
		r.zone_to = start_x + range_ * 2.0
		r.flaming = flaming or scorch_dps > 0.0
		r.flame_dps = flame_dps
		r.splash_range = splash_range
		r.knockback_mult = knockback
		r.scorch_dps = scorch_dps
		r.scorch_dur = scorch_dur
		r.spawn_scorch_ground = (i == 0 and scorch_dps > 0.0 and scorch_dur > 0.0)
		r.on_deal_damage_sounds = str(dds_v) if dds_v != null else ""
		r.tex = load("res://assets/fx/blur_flaming_rock.webp") if r.flaming else rock_tex
		r.position = r.dest + Vector2(-300.0, -(400.0 + rise))
		fx_layer.add_child(r)

func _cast_deathcoaster(lvl: int) -> void:
	## Retail deathcoaster_spell.luc:18-26: spawn at Map.getFirstPoint(TEAM_ALLY) - 250 and drive right to Map.getLastPoint(TEAM_ALLY).
	var dmg_v: Variant = DB.get_stat("spells", "deathcoaster_spell", "damage", lvl)
	var t := DeathcoasterRide.new()
	t.main = self
	t.damage_remaining = float(dmg_v) if dmg_v != null else 4000.0
	t.slow_pct = GameState.deathcoaster_slow_pct(lvl)
	t.slow_dur = GameState.deathcoaster_slow_duration(lvl)
	var retail_first_x: float = (_anchor_data_ends.get("ally_spawn", Vector2(62.33, 234.87)) as Vector2).x
	t.start_x = retail_first_x - 250.0
	t.end_x = human_path[-1].x
	fx_layer.add_child(t)
	var loop_e: Variant = _sfx_meta.get("fx_deathcoaster_special_attack_loop")
	if loop_e is Dictionary:
		var loop_s := _sfx_stream(str(loop_e["path"]))
		if loop_s is AudioStreamOggVorbis:
			loop_s.loop = true
	play_sfx("fx_deathcoaster_special_attack_loop")

# -------------------------------------------------------------- end states

func _on_unit_died(u: Unit) -> void:
	# A dying flute/drummer divides its damage buffs back out of every victim.
	if u.helper_kind == "flute":
		for other: Unit in _team_objects(u.team):
			if other != u and is_instance_valid(other):
				other.clear_damage_buff_from(u)
	if u.team == Unit.Team.ALLY:
		# Retail allyunit.luc:destroy / wiseman.luc:destroy: unique button lock clears only after the death animation
		# and corpse fade-out finish (via _on_unit_corpse_destroyed), NOT instantly at hp <= 0.
		if u == ash:
			if is_instance_valid(gate) and gate.state == Unit.State.DEAD:
				play_sfx_like("objects_level_loose", -1.0, true)
			else:
				play_sfx(_pick_even("ash_death", ASH_DEATH_LINES), -1.0, true)
		elif not u.is_gate:
			play_unit_sound(u.unit_type, "death")
	if u.team == Unit.Team.ENEMY:
		if not wave_over:
			enemies_killed += 1
			_drop_loot(u)
			award_enemy_death_gold(u, u.last_hit_by)
			_maybe_ash_kill_line(u)
			if endless_mode and endless != null:
				endless.on_enemy_killed(u)
				endless.notify_died(u)
		play_unit_sound(u.unit_type, "death")
		_spawn_death_debris(u)
	if u == ash:
		_finish_wave(false)

func _on_unit_corpse_destroyed(u: Unit) -> void:
	## Retail allyunit.luc:47-53 / wiseman.luc:105-111: unique summon button re-arms when the corpse finishes disappearing.
	if u.team == Unit.Team.ALLY:
		_mark_unique_died(u.unit_type)

func _spawn_death_debris(u: Unit) -> void:
	## Shatter dead skeletons into a few flying bone/limb sprites from data/debris.json.
	if u == null or not is_instance_valid(u):
		return
	var fx_n := fx_layer.get_child_count() if fx_layer != null else 0
	if fx_n >= 90:
		return
	var deb_units: Dictionary = DB.load_json("res://data/debris.json").get("units", {})
	var entry: Dictionary = deb_units.get(u.debris_key, deb_units.get(u.unit_type, {}))
	var parts: Array = entry.get("parts", [])
	if parts.is_empty():
		return
	var max_parts := 2 if fx_n >= 45 else randi_range(3, 5)
	var count := mini(parts.size(), max_parts)
	var idxs: Array = range(parts.size())
	idxs.shuffle()
	var ground_y_val := u.position.y
	for i in count:
		var part: Dictionary = parts[idxs[i]]
		var fpath := str(part.get("file", ""))
		if fpath == "" or not ResourceLoader.exists(fpath):
			continue
		var tex: Texture2D = load(fpath)
		if tex == null:
			continue
		var spr := Sprite2D.new()
		spr.texture = tex
		spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var sc := (float(part.get("w", 14.0)) / maxf(float(tex.get_width()), 1.0)) * u.body_scale
		spr.scale = Vector2.ONE * clampf(sc, 0.10, 0.85)
		var hy := float(part.get("hy", 0.5))
		var start_p := u.position + Vector2(randf_range(-10.0, 10.0), -u.height * u.body_scale * hy)
		spr.position = start_p
		spr.z_index = Z_FG
		fx_layer.add_child(spr)
		var dx := randf_range(-55.0, 55.0)
		var peak_y := start_p.y - randf_range(25.0, 60.0)
		var land_x := start_p.x + dx
		var tw := spr.create_tween()
		tw.set_parallel(true)
		tw.tween_property(spr, "position:x", land_x, 0.55)
		tw.tween_property(spr, "rotation", randf_range(-PI * 2.5, PI * 2.5), 0.55)
		tw.tween_property(spr, "position:y", peak_y, 0.22).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
		tw.chain().tween_property(spr, "position:y", ground_y_val, 0.33).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
		tw.chain().tween_interval(0.8)
		tw.chain().tween_property(spr, "modulate:a", 0.0, 0.6)
		tw.chain().tween_callback(spr.queue_free)

func _maybe_ash_kill_line(u: Unit) -> void:
	## Wave-scaled chance 1.0 -> 0.25 by wave 50, under the kill-line cooldown.
	var killer: Unit = u.last_hit_by
	if killer == null or not is_instance_valid(killer) or killer != ash \
			or ash.state == Unit.State.DEAD:
		return
	if enemies_alive() == 0:
		return
	var now := Time.get_ticks_msec()
	if now < _ash_next_kill_ms:
		return
	var chance := 1.0 + (0.25 - 1.0) / 49.0 * float(maxi(GameState.current_wave - 1, 0))
	if randf() > clampf(chance, 0.25, 1.0):
		return
	_ash_next_kill_ms = now + ASH_KILL_COOLDOWN_MS
	play_sfx(_pick_even("ash_kill", ASH_KILL_LINES), -2.0, true)

func award_enemy_death_gold(u: Unit, killer: Unit) -> void:
	## 10% of ash_kill_bonus on any death, the remaining 90% when Ash landed the kill.
	if u == null or not is_instance_valid(u):
		return
	var bonus_v: Variant = DB.get_stat("units", u.unit_type, "ash_kill_bonus", u.level)
	var bonus := float(bonus_v) if bonus_v != null else 0.0
	_add_kill_gold(int(floor(bonus * 0.1 + 0.5)))
	if killer != null and is_instance_valid(killer) and killer == ash:
		_add_kill_gold(int(floor(bonus * 0.9 + 0.5)))

func _add_kill_gold(amount: int) -> void:
	if amount <= 0:
		return
	GameState.add_gold(amount)
	wave_gold_collected += amount

var _gate_warn_t := 0.0
# msec timestamp of the gate's last damaging hit (0 = never); the HUD warning shows while under 2.0 s old.
var gate_last_hit_at := 0
var _gate_flash: Sprite2D        # gate_white_flash overlay on the gate art
var _gate_flash_tween: Tween

func _on_ash_damaged(_u: Unit, amount: int) -> void:
	## Every hit tries a pain grunt (cooldown); under half health also re-flash the blood overlay.
	if amount <= 0 or ash == null or not is_instance_valid(ash) \
			or ash.state == Unit.State.DEAD:
		return
	var now := Time.get_ticks_msec()
	if now >= _ash_next_grunt_ms:
		_ash_next_grunt_ms = now + ASH_GRUNT_COOLDOWN_MS
		play_sfx_like("objects_units_take_damage_ash_pain", -2.0, true)
	if ash.max_health > 0.0 and ash.health / ash.max_health < 0.50:
		hud.flash_blood_overlay()

func _on_gate_damaged(_u: Unit, amount: int) -> void:
	# Only a POSITIVE damage packet records the hit and flashes the gate.
	if amount <= 0:
		return
	gate_last_hit_at = Time.get_ticks_msec()
	# Alpha 0 -> 1 -> 0 (0.1 s each), then hidden again.
	if _gate_flash != null and is_instance_valid(_gate_flash):
		if _gate_flash_tween != null and _gate_flash_tween.is_valid():
			_gate_flash_tween.kill()
		_gate_flash.visible = true
		_gate_flash.modulate = Color(1, 1, 1, 0.0)
		_gate_flash_tween = create_tween()
		_gate_flash_tween.tween_property(_gate_flash, "modulate:a", 1.0, 0.1) \
			.set_ease(Tween.EASE_IN)
		_gate_flash_tween.tween_property(_gate_flash, "modulate:a", 0.0, 0.1) \
			.set_ease(Tween.EASE_IN)
		_gate_flash_tween.tween_callback(func() -> void:
			_gate_flash.visible = false)
	# "Protect the book!" warning, throttled like the original's prompt
	if _gate_warn_t <= 0.0:
		_gate_warn_t = 6.0
		hud.flash_message("Protect the book!")

func _on_gate_died(fallen: Unit) -> void:
	if wave_over or fallen != gate:
		return
	reset_steering()
	_kb_running = false
	if is_instance_valid(ash) and ash.state != Unit.State.DEAD:
		# Ash's died signal runs the existing defeat flow exactly once.
		ash.die()
	else:
		_finish_wave(false)

func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED]:
		reset_steering()
		if not sandbox and not Dbg.args.has("smoke-test"):
			GameState.save()
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if not sandbox and not Dbg.args.has("smoke-test"):
			GameState.save()  # progress survives Quit, window X, and Cmd+Q
			if pause_menu != null:
				pause_menu.save_audio_settings()
		_wave_resources.clear()
		_sfx_streams.clear()
		GrannyActor3D.clear_caches()
		get_tree().quit()

func _exit_tree() -> void:
	_cancel_background_preloads()
	Unit.clear_strip_caches()
	_wave_resources.clear()
	_sfx_streams.clear()
	GrannyActor3D.clear_caches()

func teardown_battle() -> void:
	_park_magic_words_actor()
	_reset_smith()
	_wave_resources.clear()
	GrannyActor3D.clear_caches()
	Unit.clear_strip_caches()
	_uri_split_cache.clear()
	_sfx_last_ms.clear()
	_spatial_frame = -1
	_sfx_streams.clear()
	enemy_celebrating = false
	var entering_rewards := wave_won and GameState.current_wave <= GameState.active_final_wave()
	bridge_first_wave = wave_won and GameState.current_wave == 2 and not endless_mode
	_impact_times.clear()
	_battle_generation += 1
	victory_run = 0.0
	for k: String in _priority_audio.keys():
		if k == "continue_ui":
			continue  # Let Wave 50 Continue click SFX finish playing into Credits.
		(_priority_audio[k] as AudioStreamPlayer).stop()
	## Sets wave_over FIRST so no side effect can re-enter the end-of-wave flow during the sweep.
	wave_over = true
	wave_won = false
	_cancel_background_preloads()
	Unit.set_wave_pinned_strips({})
	_field_hold = false
	_field_touch_idx = -1
	_steering_touches.clear()
	_shake = 0.0
	if camera != null:
		camera.offset = Vector2.ZERO
	gate_last_hit_at = 0  # no protect-the-book warning over the menu screens
	_gate_warn_t = 0.0
	# endless_mode must drop with the director or a straggler death calls into the freed node.
	spawner.stop()
	if endless != null:
		endless.queue_free()
		endless = null
	endless_mode = false
	if tutorial != null:
		tutorial.cancel_all()  # wave_*Actor:gameOver — clear every tutorial screen
	if hud != null and hud.has_method("on_battle_teardown"):
		hud.on_battle_teardown()
	for c in units_layer.get_children():
		c.queue_free()
	for c in arrow_floor.get_children():
		c.queue_free()
	for c in fx_layer.get_children():
		c.queue_free()
	_coins.clear()
	_projectiles.clear()
	# Drop the freed defense refs so no later iterator sees a freed instance.
	wall_archers.clear()
	catapults.clear()
	# Every SFX & voice pool player stops with the battle.
	pit_bodies = 0
	_update_pit_visibility()
	for pl: AudioStreamPlayer in _sfx_pool:
		pl.stop()
		pl.stream = null
	for vpl: AudioStreamPlayer in _voice_pool:
		vpl.stop()
		vpl.stream = null
	if _boss_voice_player != null:
		_boss_voice_player.stop()
		_boss_voice_player.stream = null
	# Rewards keep the battle track. The shop starts its own music on entry.
	if not entering_rewards:
		play_menu_music()

func _finish_wave(won: bool) -> void:
	if wave_over:
		return
	# Endless never ends in victory; a loss falls through to the defeat flow.
	if endless_mode and won:
		return
	wave_over = true
	wave_won = won
	if hud != null:
		hud.refresh_wave_progress()
	victory_run = 3.0 if won else 0.0
	spawner.record_front()
	# On victory, clear in-flight projectiles and camera shake so victory camera never twitches; on defeat, let the battlefield keep running behind the banner.
	if won:
		_shake = 0.0
		if camera != null:
			camera.offset = Vector2.ZERO
		for p in _projectiles:
			if is_instance_valid(p):
				p.queue_free()
		_projectiles.clear()
	if tutorial != null:
		tutorial.cancel_all()  # wave_*Actor:gameOver — clear every tutorial screen
	if hud != null and hud.has_method("on_battle_teardown"):
		hud.on_battle_teardown()
	# The banner must show the wave just played — current_wave increments below on a win.
	hud.wave_num_override = GameState.current_wave
	var awarded := 0
	if won:
		# LuaMainGame.gameOver: award the completion bonus and advance.
		var beaten_wave := GameState.current_wave
		awarded = int(DB.get_wave_data(beaten_wave).get("completion_bonus", 0))
		GameState.add_gold(awarded)
		GameState.current_wave += 1
		if GameState.current_wave > GameState.FINAL_WAVE:
			GameState.unlock_endless()
		if beaten_wave == GameState.FINAL_WAVE and menus != null:
			if not GameState.dlc_content:
				menus.queue_vanilla_complete_dlc_prompt()
			else:
				menus.queue_dlc_cap_unlocked_prompt()
		if GameState.dlc_content and GameState.current_wave > GameState.DLC_FINAL_WAVE:
			GameState.unlock_insane()
			GameState.set_insane_mode(true, false)
			if beaten_wave == GameState.DLC_FINAL_WAVE and menus != null:
				menus.queue_dlc_complete_insane_prompt()
		var generation := _battle_generation
		play_sfx("victory_cheer")
		get_tree().create_timer(1.5).timeout.connect(func() -> void:
			if generation == _battle_generation:
				play_sfx(_pick_even("ash_win", ASH_WIN_LINES), -1.0, true))
		_set_win_animations()
		menus.on_wave_won()  # UI-01: victory CONTINUE chains You Unlocked -> upgrades
	else:
		play_defeat_music()
		if endless_mode:
			# Set dead BEFORE the persist and on either death path — endless._process early-returns on it for the whole banner.
			endless.dead = true
			if endless.insane_mode:
				GameState.record_insane_score(int(endless.score))
			else:
				GameState.record_endless_score(int(endless.score))
	# Never save from smoke/sandbox runs — they don't touch the real save.
	if not sandbox and not Dbg.args.has("smoke-test"):
		GameState.save()
	if won:
		# Banner over the field first; the upgrades menu opens on continue.
		hud.show_wave_over(true, awarded, wave_gold_collected)
	else:
		# Gold rows show for win AND defeat — an endless death shows the harvested tally.
		hud.show_wave_over(false, 0, wave_gold_collected)

func request_next_wave() -> void:
	if wave_over and wave_won:
		start_wave(GameState.current_wave)

func _check_enemy_victory() -> void:
	# Towers, wall archers and scenery cannot be targeted or killed.
	for ally: Unit in _team_objects(Unit.Team.ALLY):
		if not (ally.is_prop or ally.is_wall_archer or ally.is_catapult or ally.is_queued_for_deletion()) and ally.state != Unit.State.DEAD:
			return
	enemy_celebrating = true
	for foe: Unit in _team_objects(Unit.Team.ENEMY):
		if foe.state != Unit.State.DEAD and not foe.vortex_taken:
			foe.celebrate()

func _set_win_animations() -> void:
	# The smith lives on the castle layer, outside the combat roster.
	if is_instance_valid(smith_actor) and anim_has(smith_actor, "win"):
		var token := _battle_generation
		get_tree().create_timer(randf(), false).timeout.connect(func() -> void:
			if token == _battle_generation and wave_won and is_instance_valid(smith_actor):
				smith_actor.anim_lock = "win")
	## The win-anim lock holds until start_wave frees everyone.
	for u: Unit in _team_objects(Unit.Team.ALLY):
		if u == null or u == ash or u.is_gate or u.is_prop or u.state == Unit.State.DEAD:
			continue
		if not anim_has(u, "win"):
			continue
		var target := u
		target.create_tween().tween_interval(randf()).finished.connect(func() -> void:
			if is_instance_valid(target) and target.state != Unit.State.DEAD:
				target.anim_lock = "win")

func request_retry() -> void:
	if wave_over and not wave_won:
		start_wave(GameState.current_wave)

# ------------------------------------------------------------------ input

func _screen_to_world(screen: Vector2) -> Vector2:
	## Viewport px -> world coords, zoom-aware.
	var half := get_viewport_rect().size * 0.5
	return camera.get_screen_center_position() + (screen - half) / camera.zoom.x

func _toggle_mute() -> void:
	## Music/SFX buses muted explicitly alongside Master — muting only Master left menu audio audible in the Web export.
	var muted := not AudioServer.is_bus_mute(0)
	AudioServer.set_bus_mute(0, muted)
	var mus := AudioServer.get_bus_index("Music")
	var sfx := AudioServer.get_bus_index("SFX")
	if mus >= 0:
		AudioServer.set_bus_mute(mus, muted)
	if sfx >= 0:
		AudioServer.set_bus_mute(sfx, muted)
	if pause_menu != null:
		pause_menu.music_on = not muted
		pause_menu.sound_on = not muted
		pause_menu.save_audio_settings()
	_flash_hint("Muted — press M for sound" if muted else "Sound on")

func _unhandled_input(event: InputEvent) -> void:
	# Event-driven, before every other guard, so it works while dead and between waves.
	if event is InputEventKey and event.pressed and not event.echo \
			and (event.keycode == KEY_M or event.physical_keycode == KEY_M):
		_toggle_mute()
		get_viewport().set_input_as_handled()
		return
	if sandbox:
		_sandbox_input(event)
		return
	if not can_steer() or not is_instance_valid(ash) or ash.state == Unit.State.DEAD or menus.is_open() or menus.is_intro_playing() or menus.loading:
		return
	if event is InputEventScreenTouch:
		if event.pressed and not event.canceled:
			_press_field(event.index,event.position.x)
			get_viewport().set_input_as_handled()
		return
	if event is InputEventScreenDrag:
		return
	if _field_touch_idx >= 0:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			# In-field click-buy is gone: it hijacked "run Ash left" taps into accidental purchases.
			_ash_run_to_screen_x(event.position.x)
			_field_hold = true
		else:
			reset_steering()
	elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		_ash_run_to_screen_x(event.position.x)

func _input(event: InputEvent) -> void:
	if menus != null and menus.loading:
		return
	if PauseMenu.is_mobile() and can_steer() and is_instance_valid(ash) and not menus.is_open() and not menus.is_intro_playing() and not get_tree().paused:
		if event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION:
			get_viewport().set_input_as_handled()
			return
		if not wave_over:
			if event is InputEventScreenTouch:
				if event.pressed and not event.canceled:
					if is_instance_valid(tutorial) and tutorial.touch_prompt(event.position):
						get_viewport().set_input_as_handled()
						return
					var hud_res: String = hud.touch_press(event.index, event.position)
					if hud_res == "smith":
						# Smithy touch ALWAYS accepts move-left command (with upgrade prioritized first inside touch_press when affordable).
						_press_field_left(event.index, event.position.x)
						get_viewport().set_input_as_handled()
						return
					elif hud_res == "steer":
						# Portrait touch on unavailable troop/skill button prioritizes Ash movement steering.
						_press_field(event.index, event.position.x)
						get_viewport().set_input_as_handled()
						return
					elif hud_res == "ui":
						get_viewport().set_input_as_handled()
						return
				else:
					if hud.touch_release(event.index, event.position, event.canceled):
						get_viewport().set_input_as_handled()
						return
			elif event is InputEventScreenDrag:
				if hud.touch_drag(event.index, event.position):
					get_viewport().set_input_as_handled()
					return
	_track_field_hold(event)

# The menu consumes all input until its cover fades. Once the new Ash exists,
# remember field touches only, without activating controls under the cover.
func track_covered_intro(event: InputEvent) -> void:
	if not is_instance_valid(ash) or not ash.intro_jogging or wave_over or get_tree().paused:
		return
	if event is InputEventScreenTouch and event.pressed and not event.canceled:
		if not hud.touch_action(event.position,false):
			_press_field(event.index,event.position.x)
	elif event is InputEventScreenTouch or event is InputEventScreenDrag:
		_track_field_hold(event)

func _track_field_hold(event: InputEvent) -> void:
	## Runs before the GUI so HUD STOP filters can't eat the motion and strand the hold.
	if not _field_hold:
		return
	if not can_steer() or not is_instance_valid(ash) or ash.state == Unit.State.DEAD:
		_field_hold = false
		_field_touch_idx = -1
		_steering_touches.clear()
		return
	if _field_touch_idx >= 0:
		if event is InputEventScreenDrag and _steering_touches.has(event.index):
			_steering_touches[event.index] = event.position.x
			if event.index == _field_touch_idx:
				_ash_run_to_screen_x(event.position.x, true)
			get_viewport().set_input_as_handled()
		elif event is InputEventScreenTouch and (not event.pressed or event.canceled) and _steering_touches.has(event.index):
			_release_field(event.index)
			get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		_ash_run_to_screen_x(event.position.x, true)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT \
			and not event.pressed:
		reset_steering()
		get_viewport().set_input_as_handled()

func finish_ash_intro() -> void:
	# Decide left/right at the landing point, including the latest drag or restored finger.
	if _field_hold:
		_ash_run_to_screen_x(_field_screen_x, false)

const FEATURE_PORTRAIT_CENTERLINE_STEER := true  # Rollback switch for Item 5: fixed screen-center left/right steering split in Portrait mode

var _field_dir := 0
var _field_press_screen_x := 0.0

func has_active_steer_touch() -> bool:
	return _field_hold and not _steering_touches.is_empty()

func promote_hud_touch_to_steer(index: int, x: float) -> void:
	## Portrait hold/drag promotion from an available troop/skill button into active Ash movement steering.
	if can_steer() and is_instance_valid(ash) and ash.state != Unit.State.DEAD and not wave_over and not get_tree().paused:
		_press_field(index, x)

func promote_hud_touch_to_steer_left(index: int, x: float) -> void:
	## Portrait hold/drag promotion from an upgraded Smithy press into active Ash leftward steering.
	if can_steer() and is_instance_valid(ash) and ash.state != Unit.State.DEAD and not wave_over and not get_tree().paused:
		_press_field_left(index, x)

func _press_field(index: int, x: float) -> void:
	_steering_touches.erase(index)
	_steering_touches[index] = x
	_field_touch_idx = index
	_field_hold = true
	_field_dir = 0
	_field_press_screen_x = x
	_ash_run_to_screen_x(x, false)

func _press_field_left(index: int, x: float) -> void:
	## Explicit leftward steering (e.g. when pressing the Smithy UI on mobile).
	_steering_touches.erase(index)
	_steering_touches[index] = x
	_field_touch_idx = index
	_field_hold = true
	_field_screen_x = x
	_field_press_screen_x = x
	_field_dir = -1
	if not ash.intro_jogging:
		ash.walk_in_x = ash_left_limit()
		ash.state = Unit.State.WALK_IN

func _release_field(index: int) -> void:
	_steering_touches.erase(index)
	if _field_touch_idx != index:
		return
	if _steering_touches.is_empty():
		reset_steering()
	else:
		_field_touch_idx = int(_steering_touches.keys().back())
		_field_dir = 0
		_field_press_screen_x = float(_steering_touches[_field_touch_idx])
		_ash_run_to_screen_x(_field_press_screen_x, false)

func reset_steering() -> void:
	_steering_touches.clear()
	_field_touch_idx = -1
	_field_dir = 0
	if _field_hold and is_instance_valid(ash) and ash.state == Unit.State.WALK_IN and not ash.intro_jogging:
		ash.walk_in_x = ash.position.x
		ash.state = Unit.State.COMBAT
		ash.facing = 1.0
		ash._sync_facing()
	_field_hold = false

func _ash_run_to_screen_x(screen_x: float, is_drag := false) -> void:
	_field_screen_x = screen_x
	if ash.intro_jogging:
		return
	if FEATURE_PORTRAIT_CENTERLINE_STEER and get_viewport() != null and PauseMenu.is_portrait(get_viewport()):
		# Portrait fixed screen-center left/right split with drag hysteresis so wall/gate edges never shrink either half.
		var mid_x := get_viewport_rect().size.x * 0.5
		var dx_mid := screen_x - mid_x
		if is_drag and _field_dir != 0:
			var moved_px := absf(screen_x - _field_press_screen_x)
			if _field_dir < 0:
				if moved_px >= 18.0 and dx_mid > 20.0:
					_field_dir = 1
					_field_press_screen_x = screen_x
			else:
				if moved_px >= 18.0 and dx_mid < -20.0:
					_field_dir = -1
					_field_press_screen_x = screen_x
		else:
			_field_dir = -1 if dx_mid < 0.0 else 1
			_field_press_screen_x = screen_x
		ash.walk_in_x = ash_left_limit() if _field_dir < 0 else human_path[-1].x
		ash.state = Unit.State.WALK_IN
		return
	# Touch half -> the ally path's EXACT end points, with hysteresis on drag so holding near the castle
	# (where camera.limit_left freezes world_x under the thumb) NEVER causes Ash to twitch left/right.
	var world_x := _screen_to_world(Vector2(screen_x, 0.0)).x
	var diff := world_x - ash.position.x
	if is_drag and _field_dir != 0:
		# Only reverse direction when finger intentionally dragged far enough past Ash on the opposite side.
		var moved_px := absf(screen_x - _field_press_screen_x)
		if _field_dir < 0:
			if moved_px >= 18.0 and diff > 28.0:
				_field_dir = 1
				_field_press_screen_x = screen_x
		else:
			if moved_px >= 18.0 and diff < -28.0:
				_field_dir = -1
				_field_press_screen_x = screen_x
	else:
		if absf(diff) < 12.0:
			_field_dir = -1 if screen_x < get_viewport_rect().size.x * 0.5 else 1
		else:
			_field_dir = -1 if diff < 0.0 else 1
		_field_press_screen_x = screen_x
	ash.walk_in_x = ash_left_limit() if _field_dir < 0 else human_path[-1].x
	ash.state = Unit.State.WALK_IN

# ----------------------------------------------------------------- sandbox

func _start_sandbox() -> void:
	## No spawner and no win/lose path; units stand with ai_enabled=false.
	hud.visible = false
	menus.visible = false
	_spawn_battlefield_actors()
	ash.ai_enabled = false  # Ash must not gun down the specimens
	gate.ai_enabled = false
	for t: String in DB.table("units").keys():
		if t != "necronomicon":
			sandbox_types.append(t)
	sandbox_types.sort()
	if Dbg.args.has("sandbox-clip"):
		sandbox_clip = str(Dbg.args["sandbox-clip"])
		sandbox_clip_i = SANDBOX_CLIPS.find(sandbox_clip)
	if Dbg.args.has("sandbox-spawn"):
		# --sandbox-spawn=type,x,team(0=ally,1=enemy),level;... (screenshot aid)
		for spec: String in str(Dbg.args["sandbox-spawn"]).split(";", false):
			var p := spec.split(",")
			_sandbox_spawn_unit(p[0], float(p[1]),
				int(p[2]) if p.size() > 2 else 0,
				int(p[3]) if p.size() > 3 else 1)
	_build_sandbox_overlay()
	_sandbox_refresh()
	print("[sandbox] %d unit types; click spawns, shift-click enemy, [ ] cycle, -/= level, F flip, C clip, X clear" % sandbox_types.size())
	if Dbg.args.has("bgeditor"):
		# The editor script is local-only (gitignored) — missing in contributor clones, so the flag no-ops.
		var bge_scr: GDScript = load("res://scripts/bg_editor.gd")
		if bge_scr != null:
			bg_editor = bge_scr.new()
			bg_editor.main = self
			add_child(bg_editor)

func _build_sandbox_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 30
	add_child(layer)
	_sandbox_label = Label.new()
	_sandbox_label.add_theme_font_size_override("font_size", 13)
	_sandbox_label.add_theme_color_override("font_color", Color(0.95, 0.9, 0.75))
	_sandbox_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_sandbox_label.add_theme_constant_override("outline_size", 6)
	_sandbox_label.position = Vector2(12, 596)
	layer.add_child(_sandbox_label)

func _sandbox_refresh() -> void:
	if _sandbox_label == null or sandbox_types.is_empty():
		return
	var t: String = sandbox_types[sandbox_i]
	var title: String = str(DB.entry("units", t).get("title", t))
	_sandbox_label.text = "SANDBOX  [%d/%d] %s  L%d  clip=%s\n click: spawn ALLY   shift-click: ENEMY   [ ]: unit   -/=: level   F: flip   C: clip   X: clear   A/D: move Ash" % [
		sandbox_i + 1, sandbox_types.size(), title, sandbox_level,
		sandbox_clip if sandbox_clip != "" else "auto"]

func _sandbox_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_sandbox_spawn(_screen_to_world(event.position).x,
			Unit.Team.ENEMY if event.shift_pressed else Unit.Team.ALLY)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_BRACKETLEFT:
				sandbox_i = wrapi(sandbox_i - 1, 0, sandbox_types.size())
				sandbox_level = 1
				_sandbox_refresh()
			KEY_BRACKETRIGHT:
				sandbox_i = wrapi(sandbox_i + 1, 0, sandbox_types.size())
				sandbox_level = 1
				_sandbox_refresh()
			KEY_MINUS:
				sandbox_level = maxi(sandbox_level - 1, 1)
				_sandbox_refresh()
			KEY_EQUAL:
				sandbox_level = mini(sandbox_level + 1,
					maxi(DB.get_level_count("units", sandbox_types[sandbox_i]), 1))
				_sandbox_refresh()
			KEY_F:
				sandbox_flip = -sandbox_flip
				for u: Unit in sandbox_units:
					if is_instance_valid(u):
						u.facing = -u.facing
			KEY_C:
				sandbox_clip_i = wrapi(sandbox_clip_i + 1, 0, SANDBOX_CLIPS.size())
				sandbox_clip = SANDBOX_CLIPS[sandbox_clip_i]
				for u: Unit in sandbox_units:
					if is_instance_valid(u):
						u.anim_lock = sandbox_clip
						u._play_clip(StringName(sandbox_clip))
				_sandbox_refresh()
			KEY_X:
				for u: Unit in sandbox_units:
					if is_instance_valid(u):
						u.queue_free()
				sandbox_units.clear()

func _sandbox_spawn(x: float, team: int) -> void:
	_sandbox_spawn_unit(sandbox_types[sandbox_i], x, team, sandbox_level)

func _sandbox_spawn_unit(type_name: String, x: float, team: int, lvl: int) -> void:
	if DB.entry("units", type_name).is_empty():
		print("[sandbox] unknown unit type: ", type_name)
		return
	var u := _make_unit(type_name, lvl, team)
	u.position = _g(x, ground_y(x))
	u.lane_offset = _next_slot(u.unit_type)
	u.position.y += u.lane_offset
	u.ai_enabled = false
	u.anim_lock = sandbox_clip
	u.state = Unit.State.COMBAT
	units_layer.add_child(u)
	if sandbox_flip < 0.0:
		u.facing = -u.facing
	sandbox_units.append(u)
	print("[sandbox] spawned %s L%d team=%d at x=%.0f" % [type_name, lvl, team, x])
