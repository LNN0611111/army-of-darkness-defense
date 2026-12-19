extends CanvasLayer
## HUD rebuilt to the original footage layout (all values /2 for the 960x640 viewport); the bottom-right corner stays empty like the original.

const IronCost := preload("res://scripts/iron_cost.gd")
var main: Node2D
var _safe_frame: Control

var ash_life_fill: ColorRect
var _ash_portrait: TextureRect
var _ash_bar_back: TextureRect
var _ash_bar_frame: TextureRect
var _pause_btn: TextureButton
var _unit_bar_is_portrait := false
var score_plate: TextureRect
var score_label: Label
var _last_score := -1
var _score_lang := -1
var _last_iron := -1
var wave_bar: Control
var wave_fill: TextureRect
var unit_buttons := {}
var smith_lvl_label: Label
var smith_bar_fill: ColorRect
var smith_bar_back: TextureRect   # full-width smith_bar_back art inside the clip
var smith_bar_frame: TextureRect  # full-width smith_bar frame inside the clip
var smith_recess: Control        # bar container, clip-revealed to level/4
var smith_iron_label: Label
var smith_popout: TextureRect  # UPGRADE plate shown while the chip is hovered
var smith_chip: TextureButton
var smith_fill_cur := 0.0      # animated bar reveal fraction, level/4
var _smith_pop_shown := false  # last known UPGRADE affordability
var _smith_pop_tween: Tween
var spell_buttons: Array = []
var _slot_allowed := [true,true]
var overlay: Control
var overlay_dim: ColorRect      # phase-2 black dimmer (Lua alpha 0.5)
var overlay_banner: TextureRect
var overlay_button: TextureButton
var _tally_nodes: Array = []    # rows + coin icons + coin_box plate (win and defeat)
var _over_tween: Tween          # the banner -> phase-2 sequence
var push_label: Label
var msg_label: Label
var push_art: TextureRect
var wave_num_override := 0  # banner screen: show the wave just played
var _danger_icons: Array = []  # per-push wave-bar skulls, in push order
var _push_anim := 0.0
var _push_icon: TextureRect
var _icon_time := 0.0
const PUSH_SECONDS := 3.0
var _msg_anim := 0.0
var _blood: Control            # screen-edge blood overlay (4 art strips)
var _blood_tween: Tween
var _held_touch_btns := {}     # mobile touch_index -> {"btn": BaseButton, "inside": bool, "is_pause": bool, ...}
var _last_unavail_btn: BaseButton = null
var _last_unavail_ms := 0
const FEATURE_PORTRAIT_TOUCH_V2 := true  # Rollback switch for Portrait touch V2 (multi-touch steer lock, drag-out steer, smith short-tap)
const PORTRAIT_HOLD_STEER_MS := 200
const PORTRAIT_DRAG_STEER_PX := 24.0
const PORTRAIT_SMITH_HOLD_LEFT_MS := 180
const PORTRAIT_SMITH_DRAG_LEFT_PX := 20.0
const PORTRAIT_REPEAT_FAIL_MS := 600
var protect_icon: TextureRect  # "Protect the book!" left-edge warning icon
var _protect_t := 0.0          # pulse clock (Lua alpha loop 0.5 <-> 1.0)

const HUD_ART := "res://assets/ui/hud/"
# unit_type -> icon art leaf, built from units.json icon_texture at ready
var UNIT_ICONS := {}
const SPELL_ICONS := {
	"arrow_volley": "arrow_volley_button", "super_boomstick_blast": "super_boomstick_button",
	"vortex": "vortex_button", "magic_words": "words_button",
	"catapults_spell": "catapult_volley_button", "deathcoaster_spell": "deathcoster_button",
}
# native spell button art sizes — the plates draw at real aspect x SPELL_BTN_SCALE; a square slot squashed the wider-than-tall art.
const SPELL_SIZES := {
	"super_boomstick_blast": Vector2(151, 119), "vortex": Vector2(151, 120),
	"arrow_volley": Vector2(151, 119), "magic_words": Vector2(151, 112),
	"catapults_spell": Vector2(151, 117), "deathcoaster_spell": Vector2(151, 109),
}
const SPELL_BTN_SCALE := 0.75

# --- footage-measured geometry at 960x640 ---
const WAVE_POS := Vector2(300, 9)  # wave bar slot (f3 victory frame, clean)
const WAVE_SIZE := Vector2(360, 58) # art 384x62

# --- smithy chip geometry: every art at ratio 480/1024, bars x0.95, doubled into the 2x screen ---
const SMITH_RATIO := 480.0 / 1024.0
const SMITH_CHIP_SIZE := Vector2(133.0, 128.0) * SMITH_RATIO * 2.0       # 124.7x120
const SMITH_BAR_SIZE := Vector2(299.0, 69.0) * SMITH_RATIO * 0.95 * 2.0  # 266.3x61.4
const SMITH_POP_SIZE := Vector2(257.0, 82.0) * SMITH_RATIO * 0.95 * 2.0  # 228.1x73.2

# --- ash life bar: art at ART_PX, anchor offsets in WORLD units (world * 2 = screen px, y-up flipped); z order back < fill < frame < icon ---
const ART_PX := SMITH_RATIO * 2.0   # native texture px -> screen px
const WORLD_PX := 2.0               # world unit -> screen px
const PORTRAIT_POS := Vector2(2.0, 0.0) * WORLD_PX
const PORTRAIT_SIZE := Vector2(109.0, 106.0) * ART_PX
const LB_POS := Vector2(PORTRAIT_POS.x + PORTRAIT_SIZE.x - 5.0 * WORLD_PX,
	PORTRAIT_POS.y + 2.0 * WORLD_PX)
const LB_SIZE := Vector2(181.0, 69.0) * ART_PX
# the fill deliberately over-runs UNDER the frame's stone caps at both ends — that masking is the authentic look and darkens the green through the frame's translucent core.
const LB_FILL_SIZE := Vector2(164.0, 38.0) * ART_PX
const LB_FILL_POS := LB_POS + Vector2(0.0, 14.0) * ART_PX

# --- win/lose overlay geometry, Lua-exact: world *2 with y flipped ---
const VICTORY_BANNER_SIZE := Vector2(621.0, 169.0) * ART_PX
const DEFEAT_BANNER_SIZE := Vector2(659.0, 162.0) * ART_PX
const BANNER_BOTTOM_Y := 230.0                 # 45 world above centre
const TALLY_ROW_PITCH := 84.0                  # 26 + 8 + 8 = 42 world
const TALLY_TOP_LEFT := Vector2(230.0, 242.0)  # gold_window TL
const TALLY_LABEL_W := 140.0 * WORLD_PX        # Lua max_width 140 world
const TALLY_AMOUNT_RIGHT := TALLY_TOP_LEFT.x + 250.0 * WORLD_PX \
	- 35.16 * WORLD_PX                         # window TR - coin width
const TALLY_FONT_PX := 52                      # Georgia/Helvetica-Bold 26 world
const COIN_BOX_POS := Vector2(205.3, 399.5)
const COIN_BOX_SIZE := Vector2(586.0, 88.0) * ART_PX
const CONTINUE_POS := Vector2(480.0 - 118.125, 542.0 - 43.125)
const CONTINUE_SIZE := Vector2(252.0, 92.0) * ART_PX
const TALLY_FADE_DELAY := 3.0                  # LuaAction(3.0) -> phase 2

# --- endless score plate: coin_box art minus (96, 6), flush to the screen top-centre; font em 40 px ---
const SCORE_PLATE_SIZE := Vector2(586.0, 88.0) * ART_PX - Vector2(96.0, 6.0) * WORLD_PX
const SCORE_PLATE_POS := Vector2((960.0 - SCORE_PLATE_SIZE.x) * 0.5, 0.0)
const SCORE_FONT_PX := 40

var _portrait_dock: Control = null

func _build_portrait_dock() -> void:
	## Option 1 Medieval Stone Command Dock (Portrait-only): anchors the 3+2 Troops grid
	## on weathered dark gothic castle masonry with a bevelled stone cornice trim.
	_portrait_dock = Control.new()
	_portrait_dock.name = "PortraitStoneDock"
	_portrait_dock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_dock.visible = false
	_safe_frame.add_child(_portrait_dock)
	_safe_frame.move_child(_portrait_dock, 0)

	# Dark slate textured body reusing native selection_box.webp (matches AoD UI stone grain)
	var body := TextureRect.new()
	body.name = "DockStoneBody"
	body.texture = load(HUD_ART + "selection_box.webp")
	body.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	body.stretch_mode = TextureRect.STRETCH_SCALE
	body.modulate = Color(0.46, 0.44, 0.44, 0.96)
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_dock.add_child(body)

	# Subtle inner top/bottom gothic vignette shadow
	var vig_grad := Gradient.new()
	vig_grad.offsets = PackedFloat32Array([0.0, 0.18, 0.80, 1.0])
	vig_grad.colors = PackedColorArray([
		Color(0.0, 0.0, 0.0, 0.42),
		Color(0.0, 0.0, 0.0, 0.08),
		Color(0.0, 0.0, 0.0, 0.16),
		Color(0.0, 0.0, 0.0, 0.65),
	])
	var vig_tex := GradientTexture2D.new()
	vig_tex.width = 16
	vig_tex.height = 128
	vig_tex.fill = GradientTexture2D.FILL_LINEAR
	vig_tex.fill_from = Vector2(0.5, 0.0)
	vig_tex.fill_to = Vector2(0.5, 1.0)
	vig_tex.gradient = vig_grad
	var vig := TextureRect.new()
	vig.name = "DockVignette"
	vig.texture = vig_tex
	vig.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	vig.stretch_mode = TextureRect.STRETCH_SCALE
	vig.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_dock.add_child(vig)

	# Medieval iron/stone cornice trim along the top edge of the command dock
	var trim_shadow := ColorRect.new()
	trim_shadow.name = "DockTrimShadow"
	trim_shadow.color = Color(0.02, 0.02, 0.025, 0.85)
	trim_shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_dock.add_child(trim_shadow)

	var trim_hi := ColorRect.new()
	trim_hi.name = "DockTrimHighlight"
	trim_hi.color = Color(0.42, 0.40, 0.37, 0.85)
	trim_hi.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_dock.add_child(trim_hi)

	var trim_lip := ColorRect.new()
	trim_lip.name = "DockTrimLip"
	trim_lip.color = Color(0.18, 0.17, 0.16, 0.96)
	trim_lip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_dock.add_child(trim_lip)

func _android_portrait_hud_scale() -> float:
	## Android-only Portrait HUD adaptive scale (1.0 on >=19.5:9, smoothly scales down to 0.80 on shorter 16:9/18:9 phones).
	if not PauseMenu.is_android_aspect_opt() or not GameState.FEATURE_PORTRAIT_UI_V2 or _safe_frame == null:
		return 1.0
	return clampf(_safe_frame.size.y / 1900.0, 0.80, 1.0)

func _android_portrait_y_pcts() -> Dictionary:
	## Android-only Portrait HUD vertical anchor adjustments (prevents overlap on 16:9 and reduces dead top space on 20:9/21:9).
	var out := {"ash": 14.2, "wb": 22.4, "sm": 55.6, "sp": 65.8, "dock": 73.2, "tr": 85.4}
	if not PauseMenu.is_android_aspect_opt() or not GameState.FEATURE_PORTRAIT_UI_V2 or _safe_frame == null:
		return out
	var fh := _safe_frame.size.y
	var tall_t := clampf((fh - 1940.0) / 180.0, 0.0, 1.0)
	var short_t := clampf((1900.0 - fh) / 280.0, 0.0, 1.0)
	out["ash"] = 14.2 - 2.4 * tall_t
	out["wb"] = 22.4 - 2.4 * tall_t
	out["sm"] = 55.6 - 1.2 * short_t
	out["sp"] = 65.8 - 0.4 * short_t
	out["dock"] = 73.2 - 0.8 * short_t
	out["tr"] = 85.4 - 0.4 * short_t
	return out

func _layout_portrait_dock(portrait: bool) -> void:
	if _portrait_dock == null:
		return
	_portrait_dock.visible = portrait
	if not portrait:
		return
	var y_pcts := _android_portrait_y_pcts()
	var top_pt := _portrait_pt(50.0, float(y_pcts["dock"]))
	var vp := get_viewport()
	var full_h := _safe_frame.size.y
	if vp != null and _safe_frame.scale.y > 0.01:
		full_h = vp.get_visible_rect().size.y / _safe_frame.scale.y - _safe_frame.position.y / _safe_frame.scale.y
	var dock_y := top_pt.y
	var dock_h := maxf(full_h - dock_y + 40.0, 420.0)
	_portrait_dock.position = Vector2(-24.0, dock_y)
	_portrait_dock.size = Vector2(1008.0, dock_h)
	var body := _portrait_dock.get_node_or_null("DockStoneBody") as Control
	if body != null:
		body.position = Vector2(0.0, 8.0)
		body.size = Vector2(1008.0, dock_h)
	var vig := _portrait_dock.get_node_or_null("DockVignette") as Control
	if vig != null:
		vig.position = Vector2(0.0, 8.0)
		vig.size = Vector2(1008.0, dock_h)
	var tsh := _portrait_dock.get_node_or_null("DockTrimShadow") as Control
	if tsh != null:
		tsh.position = Vector2(0.0, -4.0)
		tsh.size = Vector2(1008.0, 14.0)
	var thi := _portrait_dock.get_node_or_null("DockTrimHighlight") as Control
	if thi != null:
		thi.position = Vector2(0.0, 4.0)
		thi.size = Vector2(1008.0, 4.0)
	var tlip := _portrait_dock.get_node_or_null("DockTrimLip") as Control
	if tlip != null:
		tlip.position = Vector2(0.0, 8.0)
		tlip.size = Vector2(1008.0, 6.0)

func _ready() -> void:
	layer = 10
	_safe_frame = Control.new()
	_safe_frame.size = Vector2(960, 640)
	_safe_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_safe_frame)
	_build_portrait_dock()
	if get_viewport() != null:
		get_viewport().size_changed.connect(_update_safe_frame)
	L10n.changed.connect(_on_lang_changed)
	call_deferred("_update_safe_frame")

	for type_name: String in DB.table("units").keys():
		var uri: String = str(DB.entry("units", type_name).get("icon_texture", ""))
		if uri.begins_with("texture/UI/"):
			UNIT_ICONS[type_name] = uri.rsplit("/", 1)[-1]

	# top-left: opaque back -> flat green fill -> stone frame; the fill grows from the left via its width in _process.
	var portrait := TextureRect.new()
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.texture = load(HUD_ART + "ash_life_icon.webp")
	portrait.position = PORTRAIT_POS
	# Expand mode must precede texture assignment to match the fill and frame.
	portrait.stretch_mode = TextureRect.STRETCH_SCALE
	portrait.size = PORTRAIT_SIZE
	portrait.z_index = 1  # Lua ash_life_icon z=1: the ring covers the bar's cap
	_safe_frame.add_child(portrait)
	_ash_portrait = portrait

	var bar_back := TextureRect.new()
	bar_back.name = "LifeAnchor"
	bar_back.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bar_back.texture = load(HUD_ART + "ash_lifebar_back.webp")
	bar_back.position = LB_POS
	bar_back.stretch_mode = TextureRect.STRETCH_SCALE
	bar_back.size = LB_SIZE
	bar_back.z_index = -4  # Lua background z=-4: behind the icon
	_safe_frame.add_child(bar_back)
	_ash_bar_back = bar_back
	ash_life_fill = ColorRect.new()
	ash_life_fill.color = Color(0.0, 1.0, 0.0)
	ash_life_fill.position = LB_FILL_POS
	ash_life_fill.size = LB_FILL_SIZE
	ash_life_fill.z_index = -3  # child of the z=-4 back, under the icon
	_safe_frame.add_child(ash_life_fill)
	var bar_frame := TextureRect.new()
	bar_frame.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bar_frame.texture = load(HUD_ART + "ash_lifebar.webp")
	bar_frame.position = LB_POS
	bar_frame.stretch_mode = TextureRect.STRETCH_SCALE
	bar_frame.size = LB_SIZE
	bar_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar_frame.z_index = -2  # frame over fill, still under the icon ring
	_safe_frame.add_child(bar_frame)
	_ash_bar_frame = bar_frame

	var pause_btn := _tb("pause_button", Vector2(1.0, 45.0) * WORLD_PX,
		Vector2(87.0, 80.0) * ART_PX)
	pause_btn.pressed.connect(func() -> void: main.pause_menu.toggle())
	pause_btn.mouse_entered.connect(func() -> void:
		pause_btn.modulate = Color(0.7, 0.7, 0.7, 1.0))
	pause_btn.mouse_exited.connect(func() -> void: pause_btn.modulate = Color.WHITE)
	pause_btn.name = "PauseButton"
	if PauseMenu.is_mobile():
		pause_btn.scale = Vector2.ONE*1.12
	_safe_frame.add_child(pause_btn)
	_pause_btn = pause_btn

	# top-center: wave bar — purple fill RIGHT-ANCHORED growing left (native insets 18.5/17 of the 384x62 art), frame over.
	wave_bar = Control.new()
	wave_bar.position = WAVE_POS
	wave_bar.size = WAVE_SIZE
	_safe_frame.add_child(wave_bar)
	var ep_back := TextureRect.new()
	ep_back.texture = load(HUD_ART + "enemy_progress_back.webp")
	ep_back.stretch_mode = TextureRect.STRETCH_SCALE
	ep_back.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ep_back.set_anchors_preset(Control.PRESET_FULL_RECT)
	ep_back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wave_bar.add_child(ep_back)
	wave_fill = TextureRect.new()
	wave_fill.texture = load(HUD_ART + "enemy_progress_mid.webp")
	wave_fill.stretch_mode = TextureRect.STRETCH_SCALE
	wave_fill.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	wave_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wave_bar.add_child(wave_fill)
	var ep_front := TextureRect.new()
	ep_front.texture = load(HUD_ART + "enemy_progress_front.webp")
	ep_front.stretch_mode = TextureRect.STRETCH_SCALE
	ep_front.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ep_front.set_anchors_preset(Control.PRESET_FULL_RECT)
	ep_front.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wave_bar.add_child(ep_front)
	score_plate = TextureRect.new()
	score_plate.texture = load(HUD_ART + "coin_box.webp")
	# never preserve aspect — the art is stretched non-uniformly (shrunk more in x than y).
	score_plate.stretch_mode = TextureRect.STRETCH_SCALE
	score_plate.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	score_plate.position = SCORE_PLATE_POS
	score_plate.size = SCORE_PLATE_SIZE
	score_plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	score_plate.visible = false
	_safe_frame.add_child(score_plate)
	score_label = _num_label(SCORE_FONT_PX, Color.WHITE)
	score_label.position = SCORE_PLATE_POS + Vector2(0.0, -3.0)
	score_label.size = SCORE_PLATE_SIZE
	score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	score_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	score_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	score_label.visible = false
	_safe_frame.add_child(score_label)

	for i in 2:
		var sb := _tb("icon_blank", Vector2.ZERO,
			Vector2(151, 120) * ART_PX * SPELL_BTN_SCALE)
		sb.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
		sb.pressed.connect(_on_spell_button.bind(i))
		_safe_frame.add_child(sb)
		var cd_mask := ColorRect.new()
		cd_mask.color = Color(0.0, 0.0, 0.0, 0.65)
		cd_mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cd_mask.visible = false
		sb.add_child(cd_mask)
		var cd_label := _mk_label(roundi(15.0 * SPELL_BTN_SCALE), Color.WHITE)
		cd_label.set_anchors_preset(Control.PRESET_FULL_RECT)
		cd_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cd_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		cd_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cd_label.visible = false  # Original game: skill buttons use cooldown curtain sweep, no seconds text.
		sb.add_child(cd_label)
		spell_buttons.append({"btn": sb, "cd": cd_label, "mask": cd_mask, "icon": ""})
	_layout_spell_buttons()

	push_art = TextureRect.new()
	push_art.texture = load(HUD_ART + "danger_popup.webp")
	push_art.position = Vector2(165, 92)
	push_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	push_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	push_art.size = Vector2(630, 196)
	push_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	push_art.pivot_offset = push_art.size * 0.5
	push_art.modulate.a = 0.0
	_safe_frame.add_child(push_art)

	push_label = _mk_label(20, Color(1, 0.4, 0.3))
	push_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	push_label.position = Vector2(110, 190)
	push_label.modulate.a = 0.0
	_safe_frame.add_child(push_label)

	msg_label = _mk_label(13, Color(1, 0.95, 0.65))
	msg_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	msg_label.position = Vector2(60, 250)
	msg_label.modulate.a = 0.0
	_safe_frame.add_child(msg_label)

	# z_index 50 is load-bearing: _rebuild_unit_bar() runs later, making the tray plates later siblings that would draw over and steal CONTINUE clicks (the tray stays VISIBLE under the overlay, like the Lua).
	overlay = Control.new()
	overlay.size = Vector2(960, 640)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.z_index = 50
	overlay.visible = false
	_safe_frame.add_child(overlay)
	overlay_dim = ColorRect.new()
	overlay_dim.color = Color(0, 0, 0, 0.5)
	overlay_dim.modulate.a = 0.0
	overlay_dim.position = Vector2(-1200, -2400)
	overlay_dim.size = Vector2(3600, 6400)
	overlay_dim.mouse_filter = Control.MOUSE_FILTER_PASS
	overlay.add_child(overlay_dim)
	overlay_banner = TextureRect.new()
	overlay_banner.stretch_mode = TextureRect.STRETCH_SCALE
	overlay_banner.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	overlay_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(overlay_banner)
	overlay_button = _tb("continue_button", CONTINUE_POS, CONTINUE_SIZE)
	overlay_button.modulate.a = 0.0
	overlay_button.pressed.connect(_on_overlay_button)
	overlay.add_child(overlay_button)

	# blood overlay: 4 rotated screen-edge strips, shown when Ash takes a hit under half health.
	_build_blood_overlay()

	# --- Necro warning icon (maingamewindow.lua:377-436): the
	# protect_the_book_icon art at the window's left edge, v-centred,
	# z 2; pulsing alpha 0.5 -> 1.0 (0.5 s each way, looping); driven by
	# gate damage recency + off-screen-left check every frame in _process
	protect_icon = TextureRect.new()
	protect_icon.texture = load(HUD_ART + "protect_the_book_icon.webp")
	protect_icon.stretch_mode = TextureRect.STRETCH_SCALE
	protect_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	protect_icon.size = Vector2(153.0, 157.0) * ART_PX
	protect_icon.position = Vector2(0.0, 320.0 - protect_icon.size.y * 0.5)
	protect_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	protect_icon.visible = false
	_safe_frame.add_child(protect_icon)

	_rebuild_unit_bar()

func _update_safe_frame() -> void:
	PauseMenu.fit_safe_frame(get_viewport(), _safe_frame, true)
	_apply_hud_layout()
	_layout_blood_overlay()

func _portrait_pt(x_pct: float, y_pct: float) -> Vector2:
	## Maps full-screen portrait percentages (from user's visual layout) into _safe_frame local coordinates.
	var vp := get_viewport()
	var fh := _safe_frame.size.y
	if vp == null:
		return Vector2(960.0 * x_pct / 100.0, fh * y_pct / 100.0)
	var vp_sz := vp.get_visible_rect().size
	var sc := maxf(_safe_frame.scale.y, 0.01)
	var full_h := vp_sz.y / sc
	var top_off := _safe_frame.position.y / sc
	return Vector2(
		960.0 * (x_pct / 100.0),
		clampf(full_h * (y_pct / 100.0) - top_off, 8.0, fh - 8.0)
	)

func _apply_hud_layout() -> void:
	if _safe_frame == null or get_viewport() == null:
		return
	var portrait := PauseMenu.is_portrait(get_viewport())
	var fh := _safe_frame.size.y
	if _unit_bar != null and is_instance_valid(_unit_bar) and _unit_bar_is_portrait != portrait:
		_rebuild_unit_bar()
		return
	_layout_portrait_dock(portrait)
	if portrait:
		# Mobile Portrait 19.5:9 HUD layout (with FEATURE_PORTRAIT_UI_V2 rollback switch):
		const PORTRAIT_LEFT_X := 12.0
		if GameState.FEATURE_PORTRAIT_UI_V2:
			# V2: Enlarged Ash HP replaces Blacksmith's previous upper row (y=14.2%, flush-left),
			# Pause button aligns parallel on the right edge (y=14.2%),
			# Wave bar / Score plate sits cleanly below (y=22.4%),
			# Slightly enlarged Blacksmith iron counter sits directly above the Skills row (y=55.6%, sm_sc=1.44, flush-left),
			# Enlarged Skills row (y=65.8%, mult=2.16 — larger bump than Troops),
			# Enlarged Troops 3+2 grid inside stone dock (y=85.4%, tr_sc=2.02).
			var ak := _android_portrait_hud_scale()
			var y_pcts := _android_portrait_y_pcts()
			var ash_sc := 1.85 * ak
			var ash_c := _portrait_pt(32.5, float(y_pcts["ash"]))
			var ash_h := PORTRAIT_SIZE.y * ash_sc
			if PauseMenu.is_android_aspect_opt():
				ash_c.y = maxf(ash_c.y, ash_h * 0.5 + 16.0)
			var ash_org := Vector2(PORTRAIT_LEFT_X, ash_c.y - ash_h * 0.5)
			if _ash_portrait != null:
				_ash_portrait.scale = Vector2.ONE * ash_sc
				_ash_portrait.position = ash_org
			if _ash_bar_back != null:
				_ash_bar_back.scale = Vector2.ONE * ash_sc
				_ash_bar_back.position = ash_org + (LB_POS - PORTRAIT_POS) * ash_sc
			if ash_life_fill != null:
				ash_life_fill.scale = Vector2.ONE * ash_sc
				ash_life_fill.position = ash_org + (LB_FILL_POS - PORTRAIT_POS) * ash_sc
			if _ash_bar_frame != null:
				_ash_bar_frame.scale = Vector2.ONE * ash_sc
				_ash_bar_frame.position = ash_org + (LB_POS - PORTRAIT_POS) * ash_sc
			# Pause button horizontally parallel with Ash HP bar on the right edge
			if _pause_btn != null and is_instance_valid(_pause_btn):
				var p_sc := 1.48 * ak
				_pause_btn.pivot_offset = Vector2.ZERO
				_pause_btn.scale = Vector2.ONE * p_sc
				var pw := _pause_btn.size.x * p_sc
				var ph := _pause_btn.size.y * p_sc
				_pause_btn.position = Vector2(960.0 - PORTRAIT_LEFT_X - pw, ash_c.y - ph * 0.5)
			# Blacksmith + Iron bar moved directly above Skills row, flush-left (slightly enlarged: 1.32 -> 1.44)
			if smith_chip != null and is_instance_valid(smith_chip):
				var sm_sc := 1.44 * ak
				var sm_c := _portrait_pt(50.0, float(y_pcts["sm"]))
				smith_chip.pivot_offset = Vector2.ZERO
				smith_chip.scale = Vector2.ONE * sm_sc
				var sm_h := SMITH_CHIP_SIZE.y * sm_sc
				smith_chip.position = Vector2(PORTRAIT_LEFT_X, sm_c.y - sm_h * 0.5)
			# Wave bar & Endless/Insane score plate centered below Ash HP (slightly enlarged for portrait readability)
			var wb_sc := 1.24 * ak
			var wb_c := _portrait_pt(50.0, float(y_pcts["wb"]))
			if wave_bar != null:
				wave_bar.pivot_offset = Vector2.ZERO
				wave_bar.scale = Vector2.ONE * wb_sc
				wave_bar.position = Vector2(wb_c.x - WAVE_SIZE.x * wb_sc * 0.5, wb_c.y - WAVE_SIZE.y * wb_sc * 0.5)
			if score_plate != null:
				score_plate.pivot_offset = Vector2.ZERO
				score_plate.scale = Vector2.ONE * wb_sc
				score_plate.position = Vector2(wb_c.x - SCORE_PLATE_SIZE.x * wb_sc * 0.5, wb_c.y - SCORE_PLATE_SIZE.y * wb_sc * 0.5)
			if score_label != null:
				score_label.pivot_offset = Vector2.ZERO
				score_label.scale = Vector2.ONE * wb_sc
				score_label.position = Vector2(wb_c.x - SCORE_PLATE_SIZE.x * wb_sc * 0.5, wb_c.y - SCORE_PLATE_SIZE.y * wb_sc * 0.5 - 3.0)
			# Troops 3+2 grid centered inside the bottom stone command dock (enlarged: 1.82 -> 2.02)
			if _unit_bar != null and is_instance_valid(_unit_bar):
				var tr_sc := 2.02 * ak
				var tr_c := _portrait_pt(50.0, float(y_pcts["tr"]))
				_unit_bar.pivot_offset = Vector2.ZERO
				_unit_bar.scale = Vector2.ONE * tr_sc
				var gw := _unit_bar.size.x * tr_sc
				var gh := _unit_bar.size.y * tr_sc
				var tr_max_y := maxf(12.0, fh - gh - 12.0)
				var tr_min_y := 12.0
				if PauseMenu.is_android_aspect_opt():
					var dock_top_y := _portrait_pt(50.0, float(y_pcts["dock"])).y
					tr_min_y = minf(dock_top_y + 10.0, tr_max_y)
				_unit_bar.position = Vector2(
					clampf(tr_c.x - gw * 0.5, 12.0, 948.0 - gw),
					clampf(tr_c.y - gh * 0.5, tr_min_y, tr_max_y)
				)
		else:
			# Legacy Portrait V1 layout (rollback path when FEATURE_PORTRAIT_UI_V2 == false)
			var ash_sc := 1.54
			var ash_c := _portrait_pt(32.5, 8.0)
			var ash_h := PORTRAIT_SIZE.y * ash_sc
			var ash_org := Vector2(PORTRAIT_LEFT_X, ash_c.y - ash_h * 0.5)
			if _ash_portrait != null:
				_ash_portrait.scale = Vector2.ONE * ash_sc
				_ash_portrait.position = ash_org
			if _ash_bar_back != null:
				_ash_bar_back.scale = Vector2.ONE * ash_sc
				_ash_bar_back.position = ash_org + (LB_POS - PORTRAIT_POS) * ash_sc
			if ash_life_fill != null:
				ash_life_fill.scale = Vector2.ONE * ash_sc
				ash_life_fill.position = ash_org + (LB_FILL_POS - PORTRAIT_POS) * ash_sc
			if _ash_bar_frame != null:
				_ash_bar_frame.scale = Vector2.ONE * ash_sc
				_ash_bar_frame.position = ash_org + (LB_POS - PORTRAIT_POS) * ash_sc
			if _pause_btn != null and is_instance_valid(_pause_btn):
				var p_sc := 1.28
				var p_c := _portrait_pt(90.0, 8.0)
				_pause_btn.pivot_offset = Vector2.ZERO
				_pause_btn.scale = Vector2.ONE * p_sc
				var pw := _pause_btn.size.x * p_sc
				var ph := _pause_btn.size.y * p_sc
				_pause_btn.position = Vector2(960.0 - PORTRAIT_LEFT_X - pw, p_c.y - ph * 0.5)
			if smith_chip != null and is_instance_valid(smith_chip):
				var sm_sc := 1.26
				var sm_c := _portrait_pt(50.0, 15.8)
				smith_chip.pivot_offset = Vector2.ZERO
				smith_chip.scale = Vector2.ONE * sm_sc
				var sm_h := SMITH_CHIP_SIZE.y * sm_sc
				smith_chip.position = Vector2(PORTRAIT_LEFT_X, sm_c.y - sm_h * 0.5)
			var wb_sc := 0.98
			var wb_c := _portrait_pt(50.0, 21.8)
			if wave_bar != null:
				wave_bar.pivot_offset = Vector2.ZERO
				wave_bar.scale = Vector2.ONE * wb_sc
				wave_bar.position = Vector2(wb_c.x - WAVE_SIZE.x * wb_sc * 0.5, wb_c.y - WAVE_SIZE.y * wb_sc * 0.5)
			if score_plate != null:
				score_plate.pivot_offset = Vector2.ZERO
				score_plate.scale = Vector2.ONE * wb_sc
				score_plate.position = Vector2(wb_c.x - SCORE_PLATE_SIZE.x * wb_sc * 0.5, wb_c.y - SCORE_PLATE_SIZE.y * wb_sc * 0.5)
			if score_label != null:
				score_label.pivot_offset = Vector2.ZERO
				score_label.scale = Vector2.ONE * wb_sc
				score_label.position = Vector2(wb_c.x - SCORE_PLATE_SIZE.x * wb_sc * 0.5, wb_c.y - SCORE_PLATE_SIZE.y * wb_sc * 0.5 - 3.0)
			if _unit_bar != null and is_instance_valid(_unit_bar):
				var tr_sc := 1.82
				var tr_c := _portrait_pt(50.0, 84.5)
				_unit_bar.pivot_offset = Vector2.ZERO
				_unit_bar.scale = Vector2.ONE * tr_sc
				var gw := _unit_bar.size.x * tr_sc
				var gh := _unit_bar.size.y * tr_sc
				_unit_bar.position = Vector2(
					clampf(tr_c.x - gw * 0.5, 12.0, 948.0 - gw),
					clampf(tr_c.y - gh * 0.5, 12.0, fh - gh - 12.0)
				)
		# 6. Alerts & Overlays centered cleanly over the battlefield (battle_center_y_pct = 44%)
		var battle_c := _portrait_pt(50.0, 44.0)
		if push_art != null:
			push_art.position = Vector2(165.0, battle_c.y - 110.0)
		if push_label != null:
			push_label.position = Vector2(110.0, battle_c.y - 12.0)
		if msg_label != null:
			msg_label.position = Vector2(60.0, battle_c.y + 120.0)
		if overlay != null:
			overlay.pivot_offset = Vector2(480.0, 320.0)
			overlay.scale = Vector2.ONE * 1.24
			overlay.position = Vector2(0.0, clampf(battle_c.y - 320.0, 0.0, maxf(fh - 640.0, 0.0)))
		if protect_icon != null:
			protect_icon.position = Vector2(0.0, battle_c.y - protect_icon.size.y * 0.5)
	else:
		# Landscape: 100% original coordinates & scales
		if _ash_portrait != null:
			_ash_portrait.scale = Vector2.ONE
			_ash_portrait.position = PORTRAIT_POS
		if _ash_bar_back != null:
			_ash_bar_back.scale = Vector2.ONE
			_ash_bar_back.position = LB_POS
		if ash_life_fill != null:
			ash_life_fill.scale = Vector2.ONE
			ash_life_fill.position = LB_FILL_POS
		if _ash_bar_frame != null:
			_ash_bar_frame.scale = Vector2.ONE
			_ash_bar_frame.position = LB_POS
		if _pause_btn != null and is_instance_valid(_pause_btn):
			_pause_btn.pivot_offset = Vector2.ZERO
			_pause_btn.position = Vector2(1.0, 45.0) * WORLD_PX
			_pause_btn.scale = Vector2.ONE * (1.12 if PauseMenu.is_mobile() else 1.0)
		if wave_bar != null:
			var l_wb_sc := 1.12 if PauseMenu.is_mobile() else 1.0
			wave_bar.scale = Vector2.ONE * l_wb_sc
			wave_bar.position = Vector2(480.0 - WAVE_SIZE.x * l_wb_sc * 0.5, 6.0 if PauseMenu.is_mobile() else WAVE_POS.y)
		if score_plate != null:
			score_plate.scale = Vector2.ONE
			score_plate.position = SCORE_PLATE_POS
		if score_label != null:
			score_label.scale = Vector2.ONE
			score_label.position = SCORE_PLATE_POS + Vector2(0.0, -3.0)
		if push_art != null:
			push_art.position = Vector2(165.0, 92.0)
		if push_label != null:
			push_label.position = Vector2(110.0, 190.0)
		if msg_label != null:
			msg_label.position = Vector2(60.0, 250.0)
		if overlay != null:
			overlay.pivot_offset = Vector2.ZERO
			overlay.scale = Vector2.ONE
			overlay.position = Vector2.ZERO
		if protect_icon != null:
			protect_icon.position = Vector2(0.0, 320.0 - protect_icon.size.y * 0.5)
		if _unit_bar != null and is_instance_valid(_unit_bar):
			if PauseMenu.is_mobile():
				_unit_bar.scale = Vector2.ONE * 1.10
				_unit_bar.position = Vector2(10.0, 530.0)
			else:
				_unit_bar.scale = Vector2.ONE
				_unit_bar.position = Vector2(10.0, 640.0 - 100.0)
		if smith_chip != null and is_instance_valid(smith_chip):
			var chip_x := 10.0 + float(unit_buttons.size()) * 108.0
			if PauseMenu.is_mobile():
				smith_chip.position = Vector2(10.0 + (chip_x - 10.0) * 1.10, 640.0 - SMITH_CHIP_SIZE.y)
				smith_chip.pivot_offset = Vector2(0.0, SMITH_CHIP_SIZE.y)
				smith_chip.scale = Vector2.ONE * 1.08
			else:
				smith_chip.position = Vector2(chip_x, 640.0 - SMITH_CHIP_SIZE.y)
				smith_chip.pivot_offset = Vector2.ZERO
				smith_chip.scale = Vector2.ONE
	_layout_spell_buttons()

func _layout_blood_overlay() -> void:
	if _blood == null or get_viewport() == null:
		return
	var vp_sz := get_viewport().get_visible_rect().size
	if vp_sz.x <= 0.0 or vp_sz.y <= 0.0:
		return
	var bar_h := vp_sz.x / 1024.0 * 145.0
	var portrait := PauseMenu.is_portrait(get_viewport())
	var bar_h_tb := bar_h * 1.38 if portrait else bar_h
	var bar_h_lr := bar_h * 1.26 if portrait else bar_h
	var strips := [
		{"rot": 0.0, "pos": Vector2(0.0, vp_sz.y - bar_h_tb), "len": vp_sz.x, "h": bar_h_tb},
		{"rot": PI, "pos": Vector2(vp_sz.x, bar_h_tb), "len": vp_sz.x, "h": bar_h_tb},
		{"rot": PI * 0.5, "pos": Vector2(bar_h_lr, 0.0), "len": vp_sz.y, "h": bar_h_lr},
		{"rot": PI * 1.5, "pos": Vector2(vp_sz.x - bar_h_lr, vp_sz.y), "len": vp_sz.y, "h": bar_h_lr},
	]
	for i in mini(_blood.get_child_count(), strips.size()):
		var tr := _blood.get_child(i) as TextureRect
		if tr == null:
			continue
		var s: Dictionary = strips[i]
		tr.size = Vector2(float(s["len"]), float(s["h"]))
		tr.scale = Vector2.ONE
		tr.rotation = float(s["rot"])
		tr.position = s["pos"]

func on_battle_teardown() -> void:
	_stop_push()
	if _over_tween != null and _over_tween.is_valid():
		_over_tween.kill()
		_over_tween = null
	if _blood_tween != null and _blood_tween.is_valid():
		_blood_tween.kill()
		_blood_tween = null
	for c in _tally_nodes:
		if is_instance_valid(c):
			c.queue_free()
	_tally_nodes.clear()
	if overlay != null:
		overlay.visible = false
	if _blood != null:
		_blood.visible = false
	if protect_icon != null:
		protect_icon.visible = false
	_held_touch_btns.clear()
	_last_unavail_btn = null
	_last_unavail_ms = 0
	_set_tray_input(true)

func _build_blood_overlay() -> void:
	_blood = Control.new()
	_blood.set_anchors_preset(Control.PRESET_FULL_RECT)
	_blood.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_blood.visible = false
	add_child(_blood)
	var tex: Texture2D = load(HUD_ART + "ui_blood_overlay.webp")
	var bar_h := 960.0 / 1024.0 * 145.0  # art 1024x145 at our 960 design width
	# the art's solid red base is its BOTTOM edge — each strip's base must sit ON the screen edge with splatter inward (+90 CW maps base to pos.x - bar_h; +270 to pos.x + bar_h).
	var strips := [
		{"rot": 0.0, "pos": Vector2(0, 640 - bar_h)},
		{"rot": PI, "pos": Vector2(960, bar_h)},
		{"rot": PI * 0.5, "pos": Vector2(bar_h, 0)},
		{"rot": PI * 1.5, "pos": Vector2(960.0 - bar_h, 640)},
	]
	for s: Dictionary in strips:
		var rot: float = s["rot"]
		var tr := TextureRect.new()
		tr.texture = tex
		# expand/stretch BEFORE size (same native-minimum clamp as the portrait).
		tr.stretch_mode = TextureRect.STRETCH_SCALE
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.size = Vector2(960, bar_h)
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tr.rotation = rot
		tr.position = s["pos"]
		if absf(fposmod(rot, PI) - PI * 0.5) < 0.1:
			tr.scale = Vector2(640.0 / 960.0, 1.0)
		_blood.add_child(tr)

func flash_blood_overlay() -> void:
	if _blood == null:
		return
	if _blood_tween != null and _blood_tween.is_valid():
		_blood_tween.kill()
	_blood.visible = true
	_blood.modulate.a = 1.0
	_blood_tween = create_tween()
	_blood_tween.tween_property(_blood, "modulate:a", 0.0, 0.75)
	_blood_tween.tween_callback(func() -> void: _blood.visible = false)

func hold_blood_overlay(alpha := 0.7) -> void:
	## the defeat flow holds the strips at a fixed alpha — no fade-out.
	if _blood == null:
		return
	if _blood_tween != null and _blood_tween.is_valid():
		_blood_tween.kill()
	_blood.visible = true
	_blood.modulate.a = alpha

func _on_lang_changed() -> void:
	_score_lang = -1
	var hf := _get_hud_font()
	if hf != null:
		if score_label != null and is_instance_valid(score_label):
			score_label.add_theme_font_override("font", hf)
		if smith_lvl_label != null and is_instance_valid(smith_lvl_label):
			smith_lvl_label.add_theme_font_override("font", hf)
		if smith_iron_label != null and is_instance_valid(smith_iron_label):
			smith_iron_label.add_theme_font_override("font", hf)

func _tb(art: String, pos: Vector2, sz: Vector2, press_fx := true) -> TextureButton:
	## ignore_texture_size must be set — it defaults false and every plate then draws at its native px regardless of size.
	var b := TextureButton.new()
	b.texture_normal = load(HUD_ART + art + ".webp")
	b.ignore_texture_size = true
	b.stretch_mode = TextureButton.STRETCH_SCALE
	b.position = pos
	b.size = sz
	if press_fx:
		b.button_down.connect(func() -> void:
			if not b.disabled:
				b.set_meta("_press_hold_until", Time.get_ticks_msec() + 80)
				b.modulate = Color(0.7, 0.7, 0.7, 1.0))
		b.button_up.connect(func() -> void:
			if not b.disabled:
				b.modulate = Color.WHITE)
	return b

func _spell_btn_mult() -> float:
	if get_viewport() != null and PauseMenu.is_portrait(get_viewport()):
		return (2.16 * _android_portrait_hud_scale()) if GameState.FEATURE_PORTRAIT_UI_V2 else 1.52
	return 1.0

func _layout_spell_buttons() -> void:
	## Landscape: TR-anchored row at y=6 (original 1.0x scale on both Mobile Landscape & Desktop).
	## Portrait 19.5:9: centered horizontal row at x=50%, y=65.8% (V2 enlarged 2.16x; V1 1.52x at 66.5%).
	var portrait := get_viewport() != null and PauseMenu.is_portrait(get_viewport())
	var mult := _spell_btn_mult()
	var equipped: Array = main.equipped_spells()
	if portrait:
		var visible_btns: Array[TextureButton] = []
		for i in spell_buttons.size():
			var btn: TextureButton = spell_buttons[i]["btn"]
			if i >= equipped.size():
				btn.hide()
				continue
			var id: String = equipped[i]
			btn.size = (SPELL_SIZES.get(id, Vector2(151, 120)) as Vector2) * ART_PX * SPELL_BTN_SCALE * mult
			visible_btns.append(btn)
		if visible_btns.is_empty():
			return
		var gap := 28.0 if GameState.FEATURE_PORTRAIT_UI_V2 else 20.0
		var total_w := 0.0
		var max_h := 0.0
		for b: TextureButton in visible_btns:
			total_w += b.size.x
			max_h = maxf(max_h, b.size.y)
		total_w += gap * float(maxi(visible_btns.size() - 1, 0))
		if total_w > 936.0:
			var shrink := 936.0 / total_w
			total_w = 0.0
			for b: TextureButton in visible_btns:
				b.size *= shrink
				total_w += b.size.x
			gap *= shrink
			total_w += gap * float(maxi(visible_btns.size() - 1, 0))
		var y_pcts := _android_portrait_y_pcts()
		var c := _portrait_pt(50.0, float(y_pcts["sp"]) if GameState.FEATURE_PORTRAIT_UI_V2 else 66.5)
		var cur_x := c.x - total_w * 0.5
		for b: TextureButton in visible_btns:
			b.position = Vector2(cur_x, c.y - b.size.y * 0.5)
			cur_x += b.size.x + gap
		return
	var x_right := 960.0
	for i in range(spell_buttons.size() - 1, -1, -1):
		var btn: TextureButton = spell_buttons[i]["btn"]
		if i >= equipped.size():
			btn.hide()
			continue
		var id: String = equipped[i]
		btn.size = (SPELL_SIZES.get(id, Vector2(151, 120)) as Vector2) * ART_PX * SPELL_BTN_SCALE * mult
		x_right -= btn.size.x
		btn.position = Vector2(x_right, 6.0)

var _unit_bar: Control

func _rebuild_unit_bar() -> void:
	# free the chip too — a chip left behind kept rendering its stale labels under the new one.
	if _unit_bar != null:
		_unit_bar.queue_free()
	if smith_chip != null and is_instance_valid(smith_chip):
		smith_chip.queue_free()
	unit_buttons.clear()
	var portrait := get_viewport() != null and PauseMenu.is_portrait(get_viewport())
	_unit_bar_is_portrait = portrait
	var bar: Control
	if portrait:
		bar = Control.new()
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	else:
		var hbox := HBoxContainer.new()
		hbox.position = Vector2(10, 640 - 100)
		hbox.add_theme_constant_override("separation", 8)
		if PauseMenu.is_mobile():
			hbox.scale = Vector2.ONE * 1.10
			hbox.position.y = 530
		bar = hbox
	_unit_bar = bar
	_safe_frame.add_child(bar)
	# the tray re-gates the SELECTION per wave — an existing save can carry selected-but-locked troops, and this gate heals it on load; wave 1 legitimately shows ZERO unit buttons.
	var built_btns: Array[TextureButton] = []
	for type_name: String in GameState.selected_units:
		if GameState.current_wave < int(DB.entry("units", type_name).get("unlock_wave", 1)):
			continue
		var btn := _tb(UNIT_ICONS.get(type_name, "icon_blank"), Vector2.ZERO, Vector2(100, 100))
		btn.custom_minimum_size = Vector2(100, 100)
		btn.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
		btn.pressed.connect(_on_unit_button.bind(type_name))
		bar.add_child(btn)
		built_btns.append(btn)
		var cd_mask := ColorRect.new()
		cd_mask.color = Color(0.0, 0.0, 0.0, 0.65)
		cd_mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cd_mask.visible = false
		btn.add_child(cd_mask)
		var cost := IronCost.new(btn,int(DB.get_stat("units",type_name,"iron_cost",1)))
		unit_buttons[type_name] = {"btn": btn, "cost": cost, "mask": cd_mask,
			"price":int(cost.text), "unique":bool(DB.entry("units",type_name).get("unique",false))}
	if portrait:
		# Portrait grid32 layout: up to 3 troop buttons on top row, remaining (up to 2) centered on bottom row.
		var n := built_btns.size()
		var gap := 12.0
		var cell := 100.0
		var r1 := mini(n, 3)
		var r2 := maxi(n - 3, 0)
		var r1_w := float(r1) * cell + float(maxi(r1 - 1, 0)) * gap
		var r2_w := float(r2) * cell + float(maxi(r2 - 1, 0)) * gap
		var grid_w := maxf(r1_w, maxf(r2_w, cell))
		var grid_h := (cell * 2.0 + gap) if r2 > 0 else cell
		bar.size = Vector2(grid_w, grid_h)
		var r1_x0 := (grid_w - r1_w) * 0.5
		for i in r1:
			built_btns[i].position = Vector2(r1_x0 + float(i) * (cell + gap), 0.0)
		var r2_x0 := (grid_w - r2_w) * 0.5
		for j in r2:
			built_btns[3 + j].position = Vector2(r2_x0 + float(j) * (cell + gap), cell + gap)
	# the chip is pinned independently of the unit HBox (poking ~20px above the plate row is correct — never parented to the button row) and chip_x counts RENDERED buttons only — a gate-skipped locked entry must not push the chip right.
	# No press visual feedback on the Blacksmith chip in battle (press_fx = false).
	var chip_x := 10.0 + float(unit_buttons.size()) * 108.0
	var chip := _tb("smith_button", Vector2(chip_x, 640.0 - SMITH_CHIP_SIZE.y), SMITH_CHIP_SIZE, false)
	if PauseMenu.is_mobile():
		chip.position.x = 10.0 + (chip_x-10.0)*1.10
		chip.pivot_offset = Vector2(0,SMITH_CHIP_SIZE.y)
		chip.scale = Vector2.ONE*1.08
	chip.pressed.connect(_on_smith_chip)
	_safe_frame.add_child(chip)
	smith_chip = chip
	smith_lvl_label = _num_label(28, Color.WHITE)
	smith_lvl_label.name = "SmithLevel"
	smith_lvl_label.text = "L1"
	smith_lvl_label.add_theme_constant_override("outline_size", 5)
	smith_lvl_label.add_theme_color_override("font_outline_color", Color(0.05, 0.05, 0.05))
	smith_lvl_label.position = Vector2(SMITH_CHIP_SIZE.x * 0.5 - 2.0,
		SMITH_CHIP_SIZE.y * 0.5 - 4.0 - 14.0)
	smith_lvl_label.size = Vector2(50, 28)
	smith_lvl_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	smith_lvl_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	smith_lvl_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(smith_lvl_label)
	_last_iron = -1
	smith_iron_label = _num_label(36, Color.WHITE)
	smith_iron_label.name = "SmithIron"
	smith_iron_label.text = "0"
	smith_iron_label.add_theme_constant_override("outline_size", 5)
	smith_iron_label.add_theme_color_override("font_outline_color", Color(0.05, 0.05, 0.05))
	smith_iron_label.position = Vector2(SMITH_CHIP_SIZE.x - 18.0 - 90.0,
		SMITH_CHIP_SIZE.y - 16.0 - 40.0)
	smith_iron_label.size = Vector2(90, 40)
	smith_iron_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	smith_iron_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	smith_iron_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(smith_iron_label)
	# the reveal is a CLIP: the recess shrinks while the full-width art inside slides LEFT, so the art's right stone cap ALWAYS ends the revealed slot (the old left-pinned clip cut it off at levels 1-3).
	smith_recess = Control.new()
	smith_recess.position = Vector2(SMITH_CHIP_SIZE.x - 18.0,
		SMITH_CHIP_SIZE.y - SMITH_BAR_SIZE.y)
	smith_recess.size = SMITH_BAR_SIZE
	smith_recess.pivot_offset = Vector2.ZERO
	smith_recess.clip_contents = true       # left-pinned reveal region
	smith_recess.show_behind_parent = true  # draws UNDER the wedge chip art
	smith_recess.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(smith_recess)
	var bar_back := TextureRect.new()
	bar_back.texture = load(HUD_ART + "smith_bar_back.webp")
	# expand/stretch BEFORE size (portrait clamp trap).
	bar_back.stretch_mode = TextureRect.STRETCH_SCALE
	bar_back.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bar_back.size = smith_recess.size
	bar_back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	smith_recess.add_child(bar_back)
	smith_bar_back = bar_back
	smith_bar_fill = ColorRect.new()
	smith_bar_fill.color = Color(0.0, 0.0, 1.0)
	var fill_h := SMITH_BAR_SIZE.y * 0.48
	smith_bar_fill.position = Vector2(2.0 * WORLD_PX,
		SMITH_BAR_SIZE.y * 0.5 - 0.5 * WORLD_PX - fill_h * 0.5)
	var init_max_iron := maxi(GameState.max_iron_level(), 1)
	smith_fill_cur = clampf(float(main.iron_level) / float(init_max_iron), 0.0, 1.0)
	var init_fill_ratio := 0.79 + 0.15 * clampf(float(main.iron_level - 1) / float(maxi(init_max_iron - 1, 1)), 0.0, 1.0)
	smith_bar_fill.size = Vector2(SMITH_BAR_SIZE.x * smith_fill_cur \
		* init_fill_ratio \
		* clampf(main.iron / float(maxi(main.iron_cap, 1)), 0.0, 1.0), fill_h)
	smith_bar_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	smith_recess.add_child(smith_bar_fill)
	var bar_frame := TextureRect.new()
	bar_frame.texture = load(HUD_ART + "smith_bar.webp")
	# expand/stretch BEFORE size (portrait clamp trap).
	bar_frame.stretch_mode = TextureRect.STRETCH_SCALE
	bar_frame.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bar_frame.size = smith_recess.size
	bar_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	smith_recess.add_child(bar_frame)
	smith_bar_frame = bar_frame
	# UPGRADE pop-out: z=-2 keeps its smeared left half hidden UNDER the wedge chip; affordability drives the scale.x 0<->1 reveal over 0.25 s.
	smith_popout = TextureRect.new()
	smith_popout.texture = load(HUD_ART + "smith_upgrade_bar.webp")
	smith_popout.position = Vector2(11.0 * WORLD_PX,
		SMITH_CHIP_SIZE.y * 0.5 - 10.0 * WORLD_PX - SMITH_POP_SIZE.y * 0.5)
	# expand/stretch BEFORE size (same latent clamp as the bar art above)
	smith_popout.stretch_mode = TextureRect.STRETCH_SCALE
	smith_popout.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	smith_popout.size = SMITH_POP_SIZE
	smith_popout.pivot_offset = Vector2(0.0, SMITH_POP_SIZE.y * 0.5)
	smith_popout.scale = Vector2(0.0, 1.0)
	smith_popout.show_behind_parent = true
	smith_popout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	smith_popout.visible = false
	chip.add_child(smith_popout)

	_smith_pop_shown = false
	for area: Control in [smith_recess, smith_popout]:
		var hit := Button.new()
		hit.name = "SmithUpgrade"
		hit.flat = true
		hit.focus_mode = Control.FOCUS_NONE
		hit.modulate.a = 0.0
		area.add_child(hit)
		hit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		hit.pressed.connect(_on_smith_chip)
	_apply_hud_layout()

func _on_smith_chip() -> void:
	if main.can_upgrade_iron_cap():
		if main.upgrade_iron_cap() and smith_chip != null and is_instance_valid(smith_chip):
			# Subtle confirm pulse on successful upgrade ONLY (silent + zero animation when iron is insufficient).
			smith_chip.self_modulate = Color(0.76, 0.76, 0.76, 1.0)
			var tw := smith_chip.create_tween()
			tw.tween_property(smith_chip, "self_modulate", Color.WHITE, 0.11)

static func ash_fill(fraction: float) -> float:
	var visible_hp := clampf(float(DB.table("globals").get("ash_health_bar_show_percentage", 0.75)), 0.001, 1.0)
	return clampf((fraction - (1.0 - visible_hp)) / visible_hp, 0.0, 1.0)

func _mk_label(size: int, color: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l

# DroidSans-Bold (staged) stands in for the engine's font://Helvetica-Bold HUD numerals.
# DroidSans-Bold is a compact Latin subset (missing 'X' and all CJK glyphs), so wrap it in a
# FontVariation with cross-script fallbacks for "MAX", "Score: ...", and "Insane: ...".
const HUD_FONT_PATH := "res://assets/fonts/DroidSans-Bold.ttf"
var _hud_font_base: FontFile
var _hud_font_by_lang := {}

func _get_hud_font() -> Font:
	var lang_i := L10n.index
	if not _hud_font_by_lang.has(lang_i):
		if _hud_font_base == null and ResourceLoader.exists(HUD_FONT_PATH):
			_hud_font_base = load(HUD_FONT_PATH)
		var fv := FontVariation.new()
		fv.base_font = _hud_font_base if _hud_font_base != null else L10n.ui_font
		var cjk_f := L10n._get_cjk_font()
		var serif_f := L10n._get_droid_serif()
		if lang_i > 0:
			fv.fallbacks = [L10n.ui_font, cjk_f, serif_f]
		else:
			fv.fallbacks = [serif_f, cjk_f]
		_hud_font_by_lang[lang_i] = fv
	return _hud_font_by_lang[lang_i]

func _num_label(size: int, color: Color) -> Label:
	var l := _mk_label(size, color)
	var f := _get_hud_font()
	if f != null:
		l.add_theme_font_override("font", f)
	return l

func refresh_wave_progress() -> void:
	if main.endless_mode or wave_fill == null:
		return
	var planned: int = main.spawner.total_planned() if main.spawner != null else 0
	var p := clampf(float(main.enemies_killed) / maxi(planned, 1), 0.0, 1.0)
	if main.wave_over and main.wave_won:
		p = 1.0
	var fw := 347.0 * WAVE_SIZE.x / 384.0
	wave_fill.size = Vector2(fw * p, 28.0 * WAVE_SIZE.y / 62.0)
	wave_fill.position = Vector2(18.5 * WAVE_SIZE.x / 384.0 + fw * (1.0 - p),
		17.0 * WAVE_SIZE.y / 62.0)

func _process(dt: float) -> void:
	var in_endless: bool = main.endless_mode and main.endless != null
	var ratio := 1.0
	if main.ash != null and is_instance_valid(main.ash) and main.ash.max_health > 0.0:
		ratio = ash_fill(main.ash.health / main.ash.max_health)
	ash_life_fill.size.x = LB_FILL_SIZE.x * ratio
	var red := 1.0 - ratio
	var green := ratio
	var mult := 1.0 / maxf(red, green)
	ash_life_fill.color = Color(red * mult, green * mult, 0.0, 1.0)
	if smith_recess != null:
		var max_iron_lvl := maxi(GameState.max_iron_level(), 1)
		var reveal_target := clampf(float(main.iron_level) / float(max_iron_lvl), 0.0, 1.0)
		smith_fill_cur = move_toward(smith_fill_cur, reveal_target, dt * 2.0)
		smith_recess.size.x = SMITH_BAR_SIZE.x * smith_fill_cur
		var shift_x: float = -SMITH_BAR_SIZE.x * (1.0 - smith_fill_cur)
		if smith_bar_back != null and is_instance_valid(smith_bar_back):
			smith_bar_back.position.x = shift_x
		if smith_bar_frame != null and is_instance_valid(smith_bar_frame):
			smith_bar_frame.position.x = shift_x
		var fill_ratio := 0.79 + 0.15 * clampf(float(main.iron_level - 1) / float(maxi(max_iron_lvl - 1, 1)), 0.0, 1.0)
		smith_bar_fill.size = Vector2(
			SMITH_BAR_SIZE.x * smith_fill_cur \
			* fill_ratio \
			* clampf(main.iron / float(maxi(main.iron_cap, 1)), 0.0, 1.0),
			SMITH_BAR_SIZE.y * 0.48)
		if _last_iron != int(main.iron):
			_last_iron = int(main.iron)
			smith_iron_label.text = str(_last_iron)
		var lvl_text := "MAX" if main.iron_level >= max_iron_lvl else "L%d" % main.iron_level
		if smith_lvl_label.text != lvl_text:
			smith_lvl_label.text = lvl_text
			smith_lvl_label.add_theme_font_size_override("font_size",
				18 if main.iron_level >= max_iron_lvl else 28)
		var can_up: bool = main.can_upgrade_iron_cap()
		var chip_art := HUD_ART + ("smith_button_glow.webp" if can_up else "smith_button.webp")
		if smith_chip.texture_normal == null \
				or smith_chip.texture_normal.resource_path != chip_art:
			smith_chip.texture_normal = load(chip_art)
		if can_up != _smith_pop_shown:
			_smith_pop_shown = can_up
			if _smith_pop_tween != null and _smith_pop_tween.is_valid():
				_smith_pop_tween.kill()
			if can_up:
				smith_popout.visible = true
				_smith_pop_tween = create_tween()
				_smith_pop_tween.tween_property(smith_popout, "scale:x", 1.0, 0.25)
			else:
				_smith_pop_tween = create_tween()
				_smith_pop_tween.tween_property(smith_popout, "scale:x", 0.0, 0.25)
				_smith_pop_tween.tween_callback(func() -> void:
					smith_popout.visible = false)
	if in_endless:
		wave_bar.visible = false
		score_plate.visible = true
		score_label.visible = true
		if _last_score != int(main.endless.score) or _score_lang != L10n.index:
			_last_score = int(main.endless.score)
			_score_lang = L10n.index
			var hf := _get_hud_font()
			if hf != null:
				score_label.add_theme_font_override("font", hf)
				if smith_lvl_label != null and is_instance_valid(smith_lvl_label):
					smith_lvl_label.add_theme_font_override("font", hf)
			var s := "%09d" % int(main.endless.score)
			var grouped := ""
			for i in range(0, s.length(), 3):
				grouped += s.substr(i, 3) + " "
			var fmt := "Insane: %s" if main.endless.insane_mode else "Score: %s"
			score_label.text = L10n.t(fmt) % grouped.strip_edges()
			score_label.add_theme_color_override("font_color", Color("ff5b54") if main.endless.insane_mode else Color.WHITE)
			var sfont := score_label.get_theme_font("font")
			var max_w := SCORE_PLATE_SIZE.x - 28.0
			var fit_px := SCORE_FONT_PX
			if sfont != null:
				while fit_px > 20 and sfont.get_string_size(score_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fit_px).x > max_w:
					fit_px -= 1
			score_label.add_theme_font_size_override("font_size", fit_px)
	else:
		wave_bar.visible = true
		score_plate.visible = false
		score_label.visible = false
		refresh_wave_progress()

	var now_ms := Time.get_ticks_msec()
	if not _held_touch_btns.is_empty() and get_viewport() != null \
			and PauseMenu.is_portrait(get_viewport()) and main != null and not main.wave_over:
		for tid in _held_touch_btns.keys().duplicate():
			var hentry: Dictionary = _held_touch_btns[tid]
			var hkind: String = str(hentry.get("kind", ""))
			var elapsed := now_ms - int(hentry.get("press_ms", now_ms))
			if FEATURE_PORTRAIT_TOUCH_V2 and hkind == "smith_upgraded":
				if elapsed >= PORTRAIT_SMITH_HOLD_LEFT_MS:
					var spos: Vector2 = hentry.get("cur_pos", Vector2.ZERO)
					_held_touch_btns.erase(tid)
					main.promote_hud_touch_to_steer_left(int(tid), spos.x)
				continue
			if not bool(hentry.get("portrait_steer", false)):
				continue
			if elapsed >= PORTRAIT_HOLD_STEER_MS or not _is_held_entry_usable(hentry):
				var ppos: Vector2 = hentry.get("cur_pos", Vector2.ZERO)
				_held_touch_btns.erase(tid)
				main.promote_hud_touch_to_steer(int(tid), ppos.x)
	for type_name: String in unit_buttons:
		var b: Dictionary = unit_buttons[type_name]
		var btn: TextureButton = b["btn"]
		var mask: ColorRect = b["mask"]
		var cost: int = b.price
		var cd: float = main.button_cooldowns.get(type_name, 0.0)
		var cd_max: float = maxf(main.button_cooldown_max.get(type_name, 3.0), 0.01)
		var is_unique: bool = b.unique
		# stays grayed while its unique unit is alive on the field (the unique-lock, cleared by the unit's destroy).
		var locked_unique: bool = main.unique_locked(type_name)
		var usable: bool = cd <= 0.0 and not main.wave_over \
			and main.iron >= cost and not locked_unique
		var pressed_fx: bool = usable and (btn.is_pressed() or _is_btn_held(btn) or now_ms < int(btn.get_meta("_press_hold_until", 0)))
		var pop_active: bool = btn.has_meta("_pop_tw") and (btn.get_meta("_pop_tw") as Tween) != null and (btn.get_meta("_pop_tw") as Tween).is_valid()
		if cd > 0.0:
			var frac := clampf(cd / cd_max, 0.0, 1.0)
			mask.visible = true
			mask.position = Vector2(0.0, btn.size.y * (1.0 - frac))
			mask.size = Vector2(btn.size.x, btn.size.y * frac)
			# Stay fully opaque (alpha 1.0) and darkened while on cooldown, brightening only once cooldown completes and iron >= cost.
			btn.modulate = Color(0.50, 0.50, 0.50, 1.0)
			if not pop_active:
				btn.scale = Vector2.ONE
		else:
			mask.visible = false
			if pressed_fx:
				btn.modulate = Color(0.70, 0.70, 0.70, 1.0)
				if not pop_active:
					btn.pivot_offset = btn.size * 0.5
					btn.scale = Vector2.ONE * 0.94
			else:
				var tint := Color.WHITE if usable else Color(0.50, 0.50, 0.50, 1.0)
				btn.modulate = btn.modulate.lerp(tint, minf(dt * 10.0,1.0)) if is_unique else tint
				if not pop_active:
					btn.scale = Vector2.ONE

	var equipped: Array = main.equipped_spells()
	for i in 2:
		var sb: Dictionary = spell_buttons[i]
		var btn: TextureButton = sb["btn"]
		var smask: ColorRect = sb["mask"]
		btn.visible = _slot_allowed[i] and i < equipped.size()
		if i < equipped.size():
			var id: String = equipped[i]
			if sb["icon"] != id:
				sb["icon"] = id
				var leaf: String = SPELL_ICONS.get(id, "icon_blank")
				btn.texture_normal = load(HUD_ART + leaf + ".webp")
				btn.size = (SPELL_SIZES.get(id, Vector2(151, 120)) as Vector2) \
					* ART_PX * SPELL_BTN_SCALE * _spell_btn_mult()
				_layout_spell_buttons()
			var scd: float = main.spell_cooldowns.get(id, 0.0)
			var scd_max: float = maxf(main.spell_cooldown_max.get(id, 20.0), 0.01)
			var s_pop_active: bool = btn.has_meta("_pop_tw") and (btn.get_meta("_pop_tw") as Tween) != null and (btn.get_meta("_pop_tw") as Tween).is_valid()
			(sb["cd"] as Label).text = ""
			if scd > 0.0:
				var sfrac := clampf(scd / scd_max, 0.0, 1.0)
				smask.visible = true
				smask.position = Vector2(0.0, btn.size.y * (1.0 - sfrac))
				smask.size = Vector2(btn.size.x, btn.size.y * sfrac)
				btn.modulate = Color(0.50, 0.50, 0.50, 1.0)
				if not s_pop_active:
					btn.scale = Vector2.ONE
			else:
				smask.visible = false
				var s_ready: bool = not main.wave_over
				var s_pressed: bool = s_ready and (btn.is_pressed() or _is_btn_held(btn) or now_ms < int(btn.get_meta("_press_hold_until", 0)))
				if s_pressed:
					btn.modulate = Color(0.70, 0.70, 0.70, 1.0)
					if not s_pop_active:
						btn.pivot_offset = btn.size * 0.5
						btn.scale = Vector2.ONE * 0.94
				else:
					btn.modulate = Color(1, 1, 1, 1)
					if not s_pop_active:
						btn.scale = Vector2.ONE
		else:
			if sb["icon"] != "":
				sb["icon"] = ""
				_layout_spell_buttons()
			(sb["cd"] as Label).text = ""
			smask.visible = false
			btn.modulate = Color(1, 1, 1, 0.4)
			btn.scale = Vector2.ONE

	if _push_anim > 0.0 or _icon_time > 0.0:
		_tick_push(dt)
	if _msg_anim > 0.0:
		_msg_anim -= dt
		msg_label.modulate.a = clampf(_msg_anim / 0.6, 0.0, 1.0)

	# teardown_battle frees the gate while the HUD keeps processing — assign the typed local THROUGH the validity check, or assigning a freed instance to a typed Variable faults every frame.
	var gate_u: Unit = null
	if main.gate != null and is_instance_valid(main.gate):
		gate_u = main.gate
	var show_protect := false
	if gate_u != null and is_instance_valid(gate_u) \
			and gate_u.state != Unit.State.DEAD and main.gate_last_hit_at > 0:
		var since_hit := float(Time.get_ticks_msec() - main.gate_last_hit_at) / 1000.0
		if since_hit <= 2.0:
			var cam_left_x: float = main.camera.get_screen_center_position().x \
				- main.get_viewport_rect().size.x * 0.5 / main.camera.zoom.x
			show_protect = cam_left_x - gate_u.position.x > 60.0
	protect_icon.visible = show_protect
	if show_protect:
		_protect_t += dt
		var ph := fposmod(_protect_t, 1.0)
		protect_icon.modulate.a = 0.5 + 0.5 * ((ph / 0.5) if ph < 0.5 \
			else ((1.0 - ph) / 0.5))

func flash_message(text: String) -> void:
	msg_label.text = text
	_msg_anim = 2.2

func _pop_btn(btn: Control) -> void:
	if btn == null or not is_instance_valid(btn):
		return
	var old_tw: Tween = btn.get_meta("_pop_tw") if btn.has_meta("_pop_tw") else null
	if old_tw != null and old_tw.is_valid():
		old_tw.kill()
	btn.pivot_offset = btn.size * 0.5
	btn.scale = Vector2(0.92, 0.92)
	btn.set_meta("_press_hold_until", Time.get_ticks_msec() + 90)
	var tw := btn.create_tween()
	btn.set_meta("_pop_tw", tw)
	tw.tween_property(btn, "scale", Vector2(1.08, 1.08), 0.065).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(btn, "scale", Vector2.ONE, 0.085).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)

func _denied_btn(btn: Control) -> void:
	main.play_sfx("ui_disabled_click_02")
	if btn == null or not is_instance_valid(btn):
		return
	btn.pivot_offset = btn.size * 0.5
	var old: Tween = btn.get_meta("denied_tw") if btn.has_meta("denied_tw") else null
	if old != null and old.is_valid():
		old.kill()
	btn.modulate = Color(0.42, 0.42, 0.42)
	btn.scale = Vector2.ONE * 0.94
	var pulse := btn.create_tween().set_parallel().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	btn.set_meta("denied_tw", pulse)
	pulse.tween_property(btn, "modulate", Color.WHITE, 0.18).set_delay(0.055)
	pulse.tween_property(btn, "scale", Vector2.ONE, 0.16).set_delay(0.055)

func _show_iron_from_smithy_animation(target_btn: Control, num := 3) -> void:
	## Exact port of original cooldownbutton.luc:showIronFromSmithyAnimation (L282-323):
	## spawns 3 iron_bar icons at 0.15 s intervals flying from Smithy (-15, 0) to the summoned unit button at 300 world-units/s (Smooth).
	if num <= 0 or _safe_frame == null or not is_instance_valid(_safe_frame):
		return
	if smith_chip == null or not is_instance_valid(smith_chip):
		return
	if target_btn == null or not is_instance_valid(target_btn):
		return
	var tex: Texture2D = load(HUD_ART + "iron_bar.webp")
	if tex == null:
		return
	var icon_size := tex.get_size() * ART_PX
	var sf_pos := _safe_frame.global_position
	var start_center := (smith_chip.global_position - sf_pos) + smith_chip.size * 0.5 + Vector2(-15.0 * WORLD_PX, 0.0)
	var end_center := (target_btn.global_position - sf_pos) + target_btn.size * 0.5
	var start_pos := start_center - icon_size * 0.5
	var end_pos := end_center - icon_size * 0.5
	var delay_time := 0.15
	var move_speed := 300.0 * WORLD_PX
	var move_time := maxf(start_center.distance_to(end_center) / move_speed, 0.12)
	for i in num:
		var iron_spr := TextureRect.new()
		iron_spr.texture = tex
		iron_spr.stretch_mode = TextureRect.STRETCH_SCALE
		iron_spr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		iron_spr.size = icon_size
		iron_spr.position = start_pos
		iron_spr.z_index = 25
		iron_spr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		iron_spr.visible = (i == 0)
		_safe_frame.add_child(iron_spr)
		var tw := iron_spr.create_tween()
		if i > 0:
			tw.tween_interval(float(i) * delay_time)
			tw.tween_callback(func() -> void:
				if is_instance_valid(iron_spr):
					iron_spr.visible = true)
		tw.tween_property(iron_spr, "position", end_pos, move_time) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		tw.tween_callback(iron_spr.queue_free)

func _is_btn_held(btn: BaseButton) -> bool:
	for entry: Dictionary in _held_touch_btns.values():
		if entry.get("btn") == btn and bool(entry.get("inside", false)) and not bool(entry.get("consumed_fail", false)):
			return true
	return false

func _collect_touch_buttons() -> Dictionary:
	var pause_b: BaseButton = _safe_frame.get_node_or_null("PauseButton") as BaseButton
	var smith_btns: Array = []
	if is_instance_valid(smith_chip):
		smith_btns.append(smith_chip)
	for zone: Control in [smith_popout, smith_recess]:
		if is_instance_valid(zone):
			var su: Variant = zone.get_node_or_null("SmithUpgrade")
			if is_instance_valid(su):
				smith_btns.append(su)
	var buttons: Array = [pause_b]
	buttons.append_array(smith_btns)
	for entry: Dictionary in unit_buttons.values():
		buttons.append(entry.btn)
	for entry: Dictionary in spell_buttons:
		buttons.append(entry.btn)
	return {"pause": pause_b, "smith": smith_btns, "all": buttons}

func _is_unit_usable(type_name: String) -> bool:
	if main == null or main.wave_over or not unit_buttons.has(type_name):
		return false
	var b: Dictionary = unit_buttons[type_name]
	var btn: BaseButton = b.get("btn")
	if btn == null or not is_instance_valid(btn) or btn.disabled or not btn.is_visible_in_tree():
		return false
	var cd: float = main.button_cooldowns.get(type_name, 0.0)
	var cost: int = int(b.get("price", 0))
	return cd <= 0.0 and main.iron >= cost and not main.unique_locked(type_name)

func _is_spell_usable(slot: int) -> bool:
	if main == null or main.wave_over or slot < 0 or slot >= spell_buttons.size():
		return false
	var btn: BaseButton = spell_buttons[slot].get("btn")
	if btn == null or not is_instance_valid(btn) or btn.disabled or not btn.is_visible_in_tree():
		return false
	var equipped: Array = main.equipped_spells()
	if slot >= equipped.size():
		return false
	var id: String = equipped[slot]
	return float(main.spell_cooldowns.get(id, 0.0)) <= 0.0

func _touch_btn_info(btn: BaseButton) -> Dictionary:
	for type_name: String in unit_buttons:
		if unit_buttons[type_name].get("btn") == btn:
			return {"kind": "unit", "key": type_name}
	for i in spell_buttons.size():
		if spell_buttons[i].get("btn") == btn:
			return {"kind": "spell", "slot": i}
	return {"kind": "other"}

func _is_held_entry_usable(entry: Dictionary) -> bool:
	var kind: String = str(entry.get("kind", "other"))
	if kind == "unit":
		return _is_unit_usable(str(entry.get("key", "")))
	if kind == "spell":
		return _is_spell_usable(int(entry.get("slot", -1)))
	return true

func touch_press(index: int, point: Vector2) -> String:
	## Mobile press handler (iOS & Android):
	## - Smithy area: prioritizes iron upgrade if affordable, then returns "smith" so main ALSO starts Ash move-left.
	## - Portrait troop / spell buttons:
	##   * Usable: prioritizes summon/cast as "ui" (holding without lifting does NOT move Ash; fires on release).
	##   * Unavailable (cooldown / low iron / unique-locked):
	##     - Single tap: returns "steer" (interpreted as Ash movement, no fail SFX).
	##     - Consecutive rapid taps on the SAME unavailable button (<= PORTRAIT_REPEAT_FAIL_MS):
	##       plays fail SFX ui_disabled_click_02 immediately (no visual feedback) and returns "ui" (no movement).
	## - Landscape troop / spell buttons: always "ui" (fires on release).
	## - Pause button: desktop-parity press darken until release (fires on release if still inside).
	if not _safe_frame.is_visible_in_tree() or overlay.visible:
		return ""
	var grp := _collect_touch_buttons()
	var pause_b: BaseButton = grp["pause"]
	var smith_btns: Array = grp["smith"]
	var portrait: bool = get_viewport() != null and PauseMenu.is_portrait(get_viewport())
	var now_ms := Time.get_ticks_msec()
	for button in (grp["all"] as Array):
		if is_instance_valid(button) and button.is_visible_in_tree() and button.mouse_filter != Control.MOUSE_FILTER_IGNORE and button.get_global_rect().has_point(point):
			if button in smith_btns:
				_last_unavail_btn = null
				_last_unavail_ms = 0
				var can_up: bool = not button.disabled and main != null and main.can_upgrade_iron_cap()
				if can_up:
					button.pressed.emit()
					if portrait and FEATURE_PORTRAIT_TOUCH_V2:
						# Short tap upgrades without jerking Ash left; holding >= 180ms or dragging >= 16px promotes to move-left.
						_held_touch_btns[index] = {
							"btn": button, "inside": true, "is_pause": false,
							"kind": "smith_upgraded", "key": "", "slot": -1,
							"portrait_steer": false, "portrait_drag_steer": false,
							"consumed_fail": true, "press_ms": now_ms,
							"press_pos": point, "cur_pos": point,
						}
						return "ui"
				return "smith"
			var is_pause: bool = (button == pause_b)
			var info: Dictionary = {"kind": "pause"} if is_pause else _touch_btn_info(button)
			var kind: String = str(info.get("kind", "other"))
			if portrait and not is_pause and (kind == "unit" or kind == "spell"):
				var usable: bool = _is_unit_usable(str(info.get("key", ""))) if kind == "unit" else _is_spell_usable(int(info.get("slot", -1)))
				if not usable:
					var is_repeat: bool = is_instance_valid(_last_unavail_btn) and _last_unavail_btn == button and (now_ms - _last_unavail_ms) <= PORTRAIT_REPEAT_FAIL_MS
					if is_repeat:
						_last_unavail_ms = now_ms
						if main != null:
							main.play_sfx("ui_disabled_click_02")
						_held_touch_btns[index] = {
							"btn": button, "inside": true, "is_pause": false,
							"kind": kind, "key": str(info.get("key", "")), "slot": int(info.get("slot", -1)),
							"portrait_steer": false, "portrait_drag_steer": false, "consumed_fail": true,
							"press_ms": now_ms, "press_pos": point, "cur_pos": point,
						}
						return "ui"
					_last_unavail_btn = button
					_last_unavail_ms = now_ms
					if FEATURE_PORTRAIT_TOUCH_V2 and main != null and main.has_active_steer_touch():
						# Multi-touch protection: do NOT hijack Ash's active steering finger when a second finger hits an unavailable button.
						_held_touch_btns[index] = {
							"btn": button, "inside": true, "is_pause": false,
							"kind": kind, "key": str(info.get("key", "")), "slot": int(info.get("slot", -1)),
							"portrait_steer": false, "portrait_drag_steer": false, "consumed_fail": true,
							"press_ms": now_ms, "press_pos": point, "cur_pos": point,
						}
						return "ui"
					return "steer"
			_last_unavail_btn = null
			_last_unavail_ms = 0
			var allow_drag_steer: bool = portrait and FEATURE_PORTRAIT_TOUCH_V2 and not is_pause and (kind == "unit" or kind == "spell")
			_held_touch_btns[index] = {
				"btn": button, "inside": true, "is_pause": is_pause,
				"kind": kind, "key": str(info.get("key", "")), "slot": int(info.get("slot", -1)),
				"portrait_steer": false, "portrait_drag_steer": allow_drag_steer, "consumed_fail": false,
				"press_ms": now_ms, "press_pos": point, "cur_pos": point,
			}
			if is_pause and not button.disabled:
				button.modulate = Color(0.70, 0.70, 0.70, 1.0)
			elif allow_drag_steer and not button.disabled:
				# Immediate press visual feedback on the press frame (keep release-to-cast).
				button.modulate = Color(0.70, 0.70, 0.70, 1.0)
				button.pivot_offset = button.size * 0.5
				button.scale = Vector2.ONE * 0.94
			return "ui"
	_last_unavail_btn = null
	_last_unavail_ms = 0
	return ""

func touch_drag(index: int, point: Vector2) -> bool:
	if not _held_touch_btns.has(index):
		return false
	var entry: Dictionary = _held_touch_btns[index]
	var btn: BaseButton = entry.get("btn")
	if not is_instance_valid(btn):
		_held_touch_btns.erase(index)
		return false
	var inside := btn.is_visible_in_tree() and btn.get_global_rect().has_point(point)
	entry["inside"] = inside
	entry["cur_pos"] = point
	var kind: String = str(entry.get("kind", ""))
	if FEATURE_PORTRAIT_TOUCH_V2 and kind == "smith_upgraded" and main != null and not main.wave_over:
		var spress: Vector2 = entry.get("press_pos", point)
		if point.distance_to(spress) >= PORTRAIT_SMITH_DRAG_LEFT_PX:
			_held_touch_btns.erase(index)
			main.promote_hud_touch_to_steer_left(index, point.x)
		return true
	if bool(entry.get("portrait_drag_steer", false)) and main != null and not main.wave_over:
		var press_pos: Vector2 = entry.get("press_pos", point)
		if not inside or point.distance_to(press_pos) >= PORTRAIT_DRAG_STEER_PX:
			if not main.has_active_steer_touch():
				# Seamless cancel + promote to steering when no other finger is actively steering Ash.
				_held_touch_btns.erase(index)
				btn.modulate = Color.WHITE
				btn.scale = Vector2.ONE
				main.promote_hud_touch_to_steer(index, point.x)
				return true
			# Another finger is already steering: cancel this button cleanly without hijacking direction.
			entry["inside"] = false
			entry["portrait_drag_steer"] = false
			entry["consumed_fail"] = true
			btn.modulate = Color.WHITE
			btn.scale = Vector2.ONE
			return true
	if bool(entry.get("portrait_steer", false)) and main != null and not main.wave_over:
		var press_pos: Vector2 = entry.get("press_pos", point)
		if not inside or point.distance_to(press_pos) >= PORTRAIT_DRAG_STEER_PX or not _is_held_entry_usable(entry):
			_held_touch_btns.erase(index)
			main.promote_hud_touch_to_steer(index, point.x)
			return true
	if bool(entry.get("is_pause", false)) and not btn.disabled:
		btn.modulate = Color(0.70, 0.70, 0.70, 1.0) if inside else Color.WHITE
	return true

func touch_release(index: int, point: Vector2, canceled := false) -> bool:
	if not _held_touch_btns.has(index):
		return false
	var entry: Dictionary = _held_touch_btns[index]
	_held_touch_btns.erase(index)
	var btn: BaseButton = entry.get("btn")
	if not is_instance_valid(btn):
		return true
	if bool(entry.get("is_pause", false)):
		btn.modulate = Color.WHITE
	elif bool(entry.get("portrait_drag_steer", false)):
		btn.modulate = Color.WHITE
		btn.scale = Vector2.ONE
	if bool(entry.get("consumed_fail", false)):
		return true
	if not canceled and not btn.disabled and btn.is_visible_in_tree() and btn.get_global_rect().has_point(point):
		btn.pressed.emit()
	return true

# Handle each touch independently, before Godot maps the first finger to a mouse (used for hit-test during intro cover).
func touch_action(point: Vector2, activate := true) -> bool:
	if not _safe_frame.is_visible_in_tree() or overlay.visible:
		return false
	var grp := _collect_touch_buttons()
	var pause_b: BaseButton = grp["pause"]
	var smith_btns: Array = grp["smith"]
	var portrait: bool = get_viewport() != null and PauseMenu.is_portrait(get_viewport())
	for button in (grp["all"] as Array):
		if is_instance_valid(button) and button.is_visible_in_tree() and button.mouse_filter != Control.MOUSE_FILTER_IGNORE and button.get_global_rect().has_point(point):
			if button in smith_btns:
				if activate and not button.disabled and main.can_upgrade_iron_cap():
					button.pressed.emit()
				return false
			if portrait and button != pause_b:
				var info := _touch_btn_info(button)
				var kind: String = str(info.get("kind", "other"))
				if kind == "unit" and not _is_unit_usable(str(info.get("key", ""))):
					return false
				if kind == "spell" and not _is_spell_usable(int(info.get("slot", -1))):
					return false
			if activate and not button.disabled:
				button.pressed.emit()
			return true
	return false

func _on_unit_button(type_name: String) -> void:
	if main.summon_ally(type_name):
		main.play_sfx("ui_button_02")
		if unit_buttons.has(type_name):
			var btn: Control = unit_buttons[type_name]["btn"]
			_pop_btn(btn)
			_show_iron_from_smithy_animation(btn, 3)
	else:
		main.play_sfx("ui_disabled_click_02")

func _set_tray_input(enabled: bool) -> void:
	## Godot GUI input walks children in reverse tree order and ignores z_index — drop the tray plates, spell buttons, and smith buttons to MOUSE_FILTER_IGNORE while the banner shows or they swallow CONTINUE clicks (the tray stays VISIBLE).
	var mf := Control.MOUSE_FILTER_STOP if enabled else Control.MOUSE_FILTER_IGNORE
	for type_name: String in unit_buttons:
		(unit_buttons[type_name]["btn"] as TextureButton).mouse_filter = mf
	for sb: Dictionary in spell_buttons:
		var sbtn: TextureButton = sb.get("btn")
		if sbtn != null and is_instance_valid(sbtn):
			sbtn.mouse_filter = mf
	if smith_chip != null and is_instance_valid(smith_chip):
		smith_chip.mouse_filter = mf
	if smith_popout != null and is_instance_valid(smith_popout):
		smith_popout.mouse_filter = Control.MOUSE_FILTER_IGNORE
		for area: Control in [smith_popout, smith_recess]:
			area.get_node("SmithUpgrade").mouse_filter = mf

func _on_overlay_button() -> void:
	if main.menus.loading:
		return
	if main.menus != null:
		main.menus.register_continue_click()
	main.play_priority("ui_button_02","continue_ui")
	main.menus.transition(_finish_banner_action)

func _finish_banner_action() -> void:
	if _over_tween != null and _over_tween.is_valid():
		_over_tween.kill()
	if _blood_tween != null and _blood_tween.is_valid():
		_blood_tween.kill()
	if main.wave_won:
		main.teardown_battle()
		# gameOver already ran setCurrentWave(+1), so beating active_final_wave lands here exactly once; endless wins never reach the banner.
		if GameState.current_wave == GameState.active_final_wave() + 1:
			GameState.unlock_endless()  # util.setEndlessModeUnlocked
			# checkpoint the unlock like main._finish_wave does — harness runs
			# (sandbox/smoke) never touch the real save
			if not main.sandbox and not Dbg.args.has("smoke-test"):
				GameState.save()
			main.menus.open_credits()
			overlay.visible = false
		else:
			await get_tree().process_frame
			main.menus.open_upgrades()
			overlay.visible = false
	else:
		# wave 1 restarts in place; wave > 1 opens the upgrade shop (a loss never advanced current_wave, so the shop's PLAY re-enters start_wave(current_wave)).
		if GameState.current_wave == 1:
			main.request_retry()
			return
		main.teardown_battle()
		# a loss must never chain the unlock screens — drop any stale _from_win flag first.
		await get_tree().process_frame
		main.menus._from_win = false
		main.menus.open_upgrades()
		overlay.visible = false
		if _blood != null:
			_blood.visible = false  # the held defeat blood clears with the banner

func _on_spell_button(slot: int) -> void:
	# castCurrentSpell: main computes the non-user-targeted landing point
	# (ash + 120 + the spell's auto_target_offset)
	var equipped: Array = main.equipped_spells()
	var btn: Control = spell_buttons[slot]["btn"] if slot >= 0 and slot < spell_buttons.size() else null
	if slot < equipped.size():
		if main.cast_spell(equipped[slot]):
			main.play_sfx("ui_button_02")
			_pop_btn(btn)
		else:
			# On cooldown / unavailable in battle: play fail SFX only, with no visual bounce/darken feedback.
			main.play_sfx("ui_disabled_click_02")
	else:
		main.play_sfx("ui_disabled_click_02")

func _unhandled_input(event: InputEvent) -> void:
	## keys emit the same pressed signals as clicks, so the handlers' own gating applies; the extra guards cover what a click's environment provides (upgrade_iron_cap/cast_spell do NOT self-gate wave_over) — and _unhandled_input (not _input) so keys a focused Control eats never double-fire.
	if not visible or main == null:
		return
	if get_tree().paused or (main.menus != null and main.menus.is_open()) \
			or main.wave_over:
		return
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var key: int = event.keycode
	if key == KEY_NONE:
		key = event.physical_keycode  # synthetic events may only set physical
	match key:
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5:
			# unit_buttons fills in the HBox's add order, so values() IS the visible rendered order; later keys no-op on short trays.
			var slot := key - KEY_1
			var rendered := unit_buttons.values()
			if slot < rendered.size():
				var btn: TextureButton = rendered[slot]["btn"]
				if btn != null and is_instance_valid(btn) \
						and btn.is_visible_in_tree():
					btn.pressed.emit()
		KEY_6:
			if smith_chip != null and is_instance_valid(smith_chip) \
					and smith_chip.is_visible_in_tree():
				smith_chip.pressed.emit()
		KEY_Q:
			_press_spell_key(0)
		KEY_E:
			_press_spell_key(1)

func _press_spell_key(slot: int) -> void:
	## a hidden plate (the tutorial masks both at wave 1) is key-dead too; unequipped slots no-op in _on_spell_button.
	if slot < spell_buttons.size():
		var btn: TextureButton = spell_buttons[slot]["btn"]
		if btn != null and is_instance_valid(btn) and btn.is_visible_in_tree():
			btn.pressed.emit()

func on_wave_started(_n: int) -> void:
	if _over_tween != null and _over_tween.is_valid():
		_over_tween.kill()
	for c in _tally_nodes:
		c.queue_free()
	_tally_nodes.clear()
	overlay.visible = false
	if _blood != null:
		_blood.visible = false  # a held defeat overlay clears with the wave
	_held_touch_btns.clear()
	_last_unavail_btn = null
	_last_unavail_ms = 0
	_set_tray_input(true)  # FINAL-09: restore the tray after the banner
	wave_num_override = 0
	set_spells_visible(true)
	_rebuild_unit_bar()  # loadout may have changed in the between-wave menus
	_rebuild_danger_icons()

func on_iron_changed() -> void:
	pass  # readouts refresh every frame

func set_spells_visible(shown: bool) -> void:
	for i in spell_buttons.size():
		set_spell_button_visible(i, shown)

func set_spell_button_visible(slot: int, shown: bool) -> void:
	if slot < 0 or slot >= spell_buttons.size():
		return
	_slot_allowed[slot] = shown
	(spell_buttons[slot]["btn"] as TextureButton).visible = shown and slot < main.equipped_spells().size()

func _rebuild_danger_icons() -> void:
	_stop_push()
	## one skull per "push" entry; percent = the entry's 1-BASED index within the FULL unit_stat / the resolved-unit count; z = percent * 10 so later pushes draw on top.
	for c in _danger_icons:
		c.queue_free()
	_danger_icons.clear()
	# endless (wave_51) carries unit_stat as an empty DICT, not an array — a non-array (or missing) unit_stat just means no push skulls.
	var stats_v: Variant = DB.get_wave_data(GameState.current_wave).get("unit_stat", [])
	var stats: Array = stats_v if stats_v is Array else []
	var num_dudes: int = main.get_wave_unit_total(GameState.current_wave)
	for i in stats.size():
		if str(stats[i].get("tag", "")) != "push":
			continue
		var icon := TextureRect.new()
		icon.texture = load(HUD_ART + "enemy_progress_danger.webp")
		# expand/stretch BEFORE size (see the smith bar note above)
		icon.stretch_mode = TextureRect.STRETCH_SCALE
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.size = Vector2(75.0, 66.0) * ART_PX  # native * ratio * 2
		var percent := float(i + 1) / float(maxi(num_dudes, 1))
		icon.position = Vector2(WAVE_SIZE.x * (1.0 - percent), WAVE_SIZE.y * 0.5) \
			- icon.size * 0.5
		icon.pivot_offset = icon.size * 0.5
		icon.z_index = roundi(percent * 10.0)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		wave_bar.add_child(icon)
		_danger_icons.append(icon)

func _stop_push() -> void:
	_push_anim = 0.0
	_icon_time = 0.0
	if is_instance_valid(_push_icon):
		_push_icon.scale = Vector2.ONE
	_push_icon = null
	push_art.scale = Vector2.ONE
	push_art.modulate.a = 0.0
	push_label.modulate.a = 0.0

func flash_push() -> void:
	_stop_push()
	_push_anim = PUSH_SECONDS
	push_art.modulate.a = 1.0
	var k := maxi(int(main.wave_push_count) - 1, 0)
	if k < _danger_icons.size():
		_push_icon = _danger_icons[k]
		_icon_time = 6.0

# maingamewindow 946-964: each pulse has two smooth half-second actions.
func _tick_push(dt: float) -> void:
	_push_anim = maxf(0.0, _push_anim - dt)
	_icon_time = maxf(0.0, _icon_time - dt)
	var elapsed := 6.0 - _icon_time if is_instance_valid(_push_icon) else PUSH_SECONDS - _push_anim
	var phase := 1.0 - absf(fmod(elapsed, 1.0) * 2.0 - 1.0)
	var pulse := smoothstep(0.0, 1.0, phase)
	if _push_anim > 0.0:
		push_art.scale = Vector2.ONE * (1.0 + 0.4 * pulse)
	else:
		push_art.modulate.a = 0.0
	if is_instance_valid(_push_icon):
		_push_icon.scale = Vector2.ONE * (1.0 + 0.1 * pulse)
	if _push_anim == 0.0 and _icon_time == 0.0:
		_stop_push()

# DroidSerif-Bold (staged) stands in for the original's Georgia Bold UI serif.
const SERIF_FONT_PATH := "res://assets/fonts/DroidSerif-Bold.ttf"
var _serif_font: FontFile

func show_wave_over(won: bool, awarded := 0, collected := 0) -> void:
	if _over_tween != null and _over_tween.is_valid():
		_over_tween.kill()
	for c in _tally_nodes:
		c.queue_free()
	_tally_nodes.clear()
	overlay.visible = true
	overlay.modulate.a = 1.0
	overlay_dim.modulate.a = 0.0
	# Ensure overlay is the last sibling in _safe_frame so CONTINUE always wins GUI hit-testing above every HUD button.
	if _safe_frame != null and overlay.get_parent() == _safe_frame:
		_safe_frame.move_child(overlay, -1)
	_set_tray_input(false)  # FINAL-09: plates must not steal CONTINUE clicks
	var bsize := VICTORY_BANNER_SIZE if won else DEFEAT_BANNER_SIZE
	overlay_banner.texture = load("res://assets/ui/banner_victory.webp" if won
		else "res://assets/ui/banner_deadites_win.webp")
	overlay_banner.size = bsize
	overlay_banner.position = Vector2(480.0 - bsize.x * 0.5,
		BANNER_BOTTOM_Y - bsize.y)
	overlay_banner.modulate.a = 0.0
	overlay_button.texture_normal = load(HUD_ART + "continue_button.webp")
	overlay_banner.set_meta("original_plate",overlay_banner.texture)
	L10n.plate(overlay_banner,"victory" if won else "defeat")
	L10n.plate(overlay_button,"continue_button")
	overlay_button.modulate.a = 0.0
	overlay_button.visible = false
	if not won:
		hold_blood_overlay(0.7)
	_over_tween = create_tween()
	_over_tween.tween_property(overlay_banner, "modulate:a", 1.0, 0.25)
	_over_tween.tween_interval(TALLY_FADE_DELAY - 0.25)
	_over_tween.tween_callback(_overlay_phase_two.bind(won, awarded, collected))

func _overlay_phase_two(won: bool, awarded: int, collected: int) -> void:
	overlay_button.visible = true
	_over_tween = create_tween()
	_over_tween.tween_property(overlay_dim, "modulate:a", 1.0, 0.125)
	_over_tween.tween_property(overlay_button, "modulate:a", 1.0, 0.25)
	# no win gate on the tally — the defeat (endless) screen shows the collected row too.
	if awarded != 0 or collected != 0:
		_build_gold_tally(awarded, collected)

func _build_gold_tally(awarded: int, collected: int) -> void:
	## labels fade in WHITE (the Lua overwrites its gold), amounts right-aligned at TR-coin with the coin touching each amount's right edge.
	var rows := [
		["Awarded:", awarded],
		["Collected:", collected],
		["Total:", awarded + collected],
	]
	if _serif_font == null and ResourceLoader.exists(SERIF_FONT_PATH):
		_serif_font = load(SERIF_FONT_PATH)
	for i in rows.size():
		var row_top := TALLY_TOP_LEFT.y + TALLY_ROW_PITCH * float(i)
		var lab := Label.new()
		lab.text = L10n.t(str(rows[i][0]))
		if L10n.index > 0:
			lab.add_theme_font_override("font",L10n.serif)
		elif _serif_font != null:
			lab.add_theme_font_override("font", _serif_font)
		lab.add_theme_font_size_override("font_size", TALLY_FONT_PX)
		lab.add_theme_color_override("font_color", Color.WHITE)
		lab.position = Vector2(TALLY_TOP_LEFT.x, row_top - 6.0)
		lab.size = Vector2(TALLY_LABEL_W, TALLY_FONT_PX + 8.0)
		lab.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lab.z_index = 1  # anchor z=1: the tally text layers OVER the coin_box
		overlay.add_child(lab)
		_tally_nodes.append(lab)
		var amount := Label.new()
		amount.text = "%d" % int(rows[i][1])
		var hf2 := _get_hud_font()
		if hf2 != null:
			amount.add_theme_font_override("font", hf2)
		amount.add_theme_font_size_override("font_size", TALLY_FONT_PX)
		amount.add_theme_color_override("font_color", Color.WHITE)
		amount.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		amount.position = Vector2(TALLY_AMOUNT_RIGHT - 200.0, row_top - 6.0)
		amount.size = Vector2(200.0, TALLY_FONT_PX + 8.0)
		amount.mouse_filter = Control.MOUSE_FILTER_IGNORE
		amount.z_index = 1
		overlay.add_child(amount)
		_tally_nodes.append(amount)
		var coin := TextureRect.new()
		coin.texture = load("res://assets/ui/menu/upgrade_gold_coin.webp")
		coin.stretch_mode = TextureRect.STRETCH_SCALE
		coin.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		var csize := Vector2(75.0, 74.0) * ART_PX
		coin.size = csize
		coin.position = Vector2(TALLY_AMOUNT_RIGHT,
			row_top + TALLY_FONT_PX * 0.5 + 5.0 * WORLD_PX - csize.y * 0.5)
		coin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		coin.z_index = 1
		overlay.add_child(coin)
		_tally_nodes.append(coin)
	var box := TextureRect.new()
	box.texture = load(HUD_ART + "coin_box.webp")
	box.stretch_mode = TextureRect.STRETCH_SCALE
	box.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	box.position = COIN_BOX_POS
	box.size = COIN_BOX_SIZE
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(box)
	_tally_nodes.append(box)
	for n: Control in _tally_nodes:
		n.modulate.a = 0.0
		_over_tween.parallel().tween_property(n, "modulate:a", 1.0, 0.25)
