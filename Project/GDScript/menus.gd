extends CanvasLayer
class_name Menus
## Between-wave menu flow reskinned to the original's screens, plus the boot screens (main menu, You Unlocked, select troops/skills, upgrade shop)

const IronCost := preload("res://scripts/iron_cost.gd")
var main: Node2D
var state := ""  # "", "main_menu", "options", "upgrades", "unlocked", "troops", "spells", "credits"

const MENU_ART := "res://assets/ui/menu/"
const HUD_ART := "res://assets/ui/hud/"
# assets.lua ratio x2: native texture px -> our 960x640 screen px (the 480x320 world drawn 2x)
const ART_PX := 480.0 / 1024.0 * 2.0
# Global top z-index base for ALL modal popups/dialogs so buttons like SelectContinue (z=20) never overlap any modal.
const Z_MODAL := 200

var _backdrop: ColorRect
var _portrait_ambient_bg: TextureRect
var _portrait_ambient_mat: ShaderMaterial
var _bg_bleed: TextureRect
var _bg_bleed_feather_mat: ShaderMaterial
var _portrait_mist_top: TextureRect
var _portrait_mist_bot: TextureRect
var _art_layer: Control
var _safe_frame: Control
var _stage_holder: Control  # persistent background + wave-preview stage shared across Select Troops / Select Skills
var _select_stage: Control = null
var _select_stage_wave := -1
var _root: Control
var _select_ui: Control = null  # in-place refreshed panel + tray for Select Troops / Select Skills (preserves enemy preview)
var _detail: Control = null  # T21 upgrade detail popup
var _shop_trial: Control
var _selection_notice: Control
var _popups: Dictionary = {}

# Each card has one active scale tween. Reversing it starts at its current scale.
func _card_motion(card: Control, opening: bool, duration: float, target_scale := Vector2.ONE) -> Tween:
	var previous: Tween = _popups.get(card)
	if previous != null and previous.is_valid():
		previous.kill()
	if not _popups.has(card):
		card.tree_exiting.connect(func() -> void: _popups.erase(card), CONNECT_ONE_SHOT)
	_popups[card] = card.create_tween()
	var tw: Tween = _popups[card]
	tw.tween_property(card, "scale", target_scale if opening else Vector2.ZERO, duration).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	return tw

var _detail_busy := false
var _detail_id := ""
var _detail_tab := ""

# set by main on a wave win: open_upgrades() chains You Unlocked before the shop
var _from_win := false
var _pending_vanilla_dlc_prompt := false
var _pending_dlc_cap_prompt := false
var _pending_dlc_complete_prompt := false
var _pending_unlocks: Array = []
var _unlock_idx := 0

var _horse: AnimatedSprite2D = null
var _horse_state := ""
var _horse_t := 0.0
var _horse_x := Vector2.ZERO  # x [left_offscreen, right_offscreen] patrol endpoints
var _gallop_player: AudioStreamPlayer = null
var _menu_t := 0.0
var _opt_fs_btn: Button = null
var _title_logo: TextureRect = null
var _last_portrait := false
var _select_slide_from_loading := false
var _troops_scroll: ScrollContainer = null
var _troops_thumb: TextureRect = null
var _troops_scroll_y := 0
var _troops_touch := -1
var _troops_touch_start := Vector2.ZERO
var _troops_touch_scroll := 0
var _troops_touch_scrolled := false
var _troops_touch_thumb := false
var _troops_thumb_grab_dy := 0.0
var _troops_thumb_dragging := false
var _troops_cell_geom := {}
var _shop_pressed_row: Control = null
var _troops_pressed_cell: Control = null

# the original's globals.ally_units troop pool, sorted by unlock_wave
const TROOP_POOL := ["peasant", "swordsman", "spearman", "archer", "swordboy",
	"armored_guard", "wiseman", "arthur", "horseman", "henry", "torchboy"]

func _ready() -> void:
	layer = 20
	_backdrop = ColorRect.new()
	_backdrop.color = Color(0.05, 0.04, 0.03, 1.0)
	_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_backdrop.visible = false
	add_child(_backdrop)

	# Portrait V2 Option A: full-screen blurred & darkened atmospheric backdrop (non-battle menus only)
	var amb_shader := Shader.new()
	amb_shader.code = """shader_type canvas_item;
uniform vec2 vp_size = vec2(390.0, 844.0);
uniform vec2 tex_size = vec2(1440.0, 810.0);
uniform float uv_offset_x = 0.0;
uniform float brightness = 0.56;
uniform float mask_upgrades_text = 0.0;

void fragment() {
	float vp_aspect = max(vp_size.x, 1.0) / max(vp_size.y, 1.0);
	float tex_aspect = max(tex_size.x, 1.0) / max(tex_size.y, 1.0);
	vec2 cover_scale = vec2(1.0);
	if (vp_aspect < tex_aspect) {
		cover_scale.x = vp_aspect / tex_aspect;
	} else {
		cover_scale.y = tex_aspect / vp_aspect;
	}
	vec2 base_uv = (UV - vec2(0.5)) * (cover_scale / 1.12) + vec2(0.5 + uv_offset_x, 0.5);
	vec2 aspect_corr = vec2(1.0 / max(tex_aspect, 0.5), 1.0);
	// 36-tap Vogel-spiral Gaussian disk blur: eliminates concentric ring ghosting for buttery smooth ambient fill.
	vec3 acc = vec3(0.0);
	float w_sum = 0.0;
	const int TAPS = 36;
	const float GOLDEN_ANGLE = 2.39996323;
	const float MAX_R = 0.095;
	for (int i = 0; i < TAPS; i++) {
		float frac = (float(i) + 0.5) / float(TAPS);
		float r = sqrt(frac) * MAX_R;
		float ang = float(i) * GOLDEN_ANGLE;
		float w = exp(-2.6 * frac);
		vec2 clamped = clamp(base_uv + vec2(cos(ang), sin(ang)) * r * aspect_corr, vec2(0.035), vec2(0.965));
		vec3 s = texture(TEXTURE, clamped).rgb;
		if (mask_upgrades_text > 0.5) {
			float mx = smoothstep(0.47, 0.50, clamped.x) * smoothstep(0.76, 0.73, clamped.x);
			float my = smoothstep(0.08, 0.11, clamped.y) * smoothstep(0.21, 0.18, clamped.y);
			s = mix(s, vec3(0.012, 0.012, 0.016), mx * my);
		}
		acc += s * w;
		w_sum += w;
	}
	acc /= max(w_sum, 0.0001);
	float luma = dot(acc, vec3(0.299, 0.587, 0.114));
	vec3 graded = mix(vec3(luma), acc, 0.88) * brightness;
	float edge_v = smoothstep(0.0, 0.28, UV.y) * smoothstep(1.0, 0.72, UV.y);
	graded *= mix(0.58, 1.0, edge_v);
	COLOR = vec4(graded, 1.0);
}"""
	_portrait_ambient_mat = ShaderMaterial.new()
	_portrait_ambient_mat.shader = amb_shader
	_portrait_ambient_bg = TextureRect.new()
	_portrait_ambient_bg.name = "PortraitAmbientBg"
	_portrait_ambient_bg.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_portrait_ambient_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_portrait_ambient_bg.stretch_mode = TextureRect.STRETCH_SCALE
	_portrait_ambient_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_ambient_bg.material = _portrait_ambient_mat
	_portrait_ambient_bg.visible = false
	add_child(_portrait_ambient_bg)

	# Portrait V2 vertical alpha-feather shader for _bg_bleed so top/bottom texture edges are 100% invisible (alpha=0 before edge)
	var bleed_shader := Shader.new()
	bleed_shader.code = """shader_type canvas_item;
uniform float fade_top_start = 0.035;
uniform float fade_top_end = 0.21;
uniform float fade_bot_start = 0.965;
uniform float fade_bot_end = 0.80;
uniform float mask_upgrades_text = 0.0;

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	if (mask_upgrades_text > 0.5) {
		float mx = smoothstep(0.490, 0.505, UV.x) * smoothstep(0.745, 0.730, UV.x);
		float my = smoothstep(0.095, 0.112, UV.y) * smoothstep(0.200, 0.185, UV.y);
		c.rgb = mix(c.rgb, vec3(0.0), mx * my);
	}
	float top_a = smoothstep(fade_top_start, fade_top_end, UV.y);
	float bot_a = smoothstep(fade_bot_start, fade_bot_end, UV.y);
	float a = pow(top_a * bot_a, 1.15);
	COLOR = vec4(c.rgb, c.a * a);
}"""
	_bg_bleed_feather_mat = ShaderMaterial.new()
	_bg_bleed_feather_mat.shader = bleed_shader

	_bg_bleed = TextureRect.new()
	_bg_bleed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_bg_bleed.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg_bleed.stretch_mode = TextureRect.STRETCH_SCALE
	_bg_bleed.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_bleed.visible = false
	add_child(_bg_bleed)

	# Portrait V2 gothic black-mist vertical fade overlays (blend non-stretched menu artwork smoothly into dark night above & below)
	var top_grad := Gradient.new()
	top_grad.offsets = PackedFloat32Array([0.0, 0.72, 0.86, 0.95, 1.0])
	top_grad.colors = PackedColorArray([
		Color(0.015, 0.014, 0.018, 1.0),
		Color(0.015, 0.014, 0.018, 0.98),
		Color(0.015, 0.014, 0.018, 0.65),
		Color(0.015, 0.014, 0.018, 0.20),
		Color(0.015, 0.014, 0.018, 0.0),
	])
	var top_tex := GradientTexture2D.new()
	top_tex.width = 16
	top_tex.height = 256
	top_tex.fill = GradientTexture2D.FILL_LINEAR
	top_tex.fill_from = Vector2(0.5, 0.0)
	top_tex.fill_to = Vector2(0.5, 1.0)
	top_tex.gradient = top_grad
	_portrait_mist_top = TextureRect.new()
	_portrait_mist_top.texture = top_tex
	_portrait_mist_top.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_portrait_mist_top.stretch_mode = TextureRect.STRETCH_SCALE
	_portrait_mist_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_mist_top.visible = false
	add_child(_portrait_mist_top)

	var bot_grad := Gradient.new()
	bot_grad.offsets = PackedFloat32Array([0.0, 0.05, 0.14, 0.28, 1.0])
	bot_grad.colors = PackedColorArray([
		Color(0.015, 0.014, 0.018, 0.0),
		Color(0.015, 0.014, 0.018, 0.20),
		Color(0.015, 0.014, 0.018, 0.65),
		Color(0.015, 0.014, 0.018, 0.98),
		Color(0.015, 0.014, 0.018, 1.0),
	])
	var bot_tex := GradientTexture2D.new()
	bot_tex.width = 16
	bot_tex.height = 256
	bot_tex.fill = GradientTexture2D.FILL_LINEAR
	bot_tex.fill_from = Vector2(0.5, 0.0)
	bot_tex.fill_to = Vector2(0.5, 1.0)
	bot_tex.gradient = bot_grad
	_portrait_mist_bot = TextureRect.new()
	_portrait_mist_bot.texture = bot_tex
	_portrait_mist_bot.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_portrait_mist_bot.stretch_mode = TextureRect.STRETCH_SCALE
	_portrait_mist_bot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_mist_bot.visible = false
	add_child(_portrait_mist_bot)

	_safe_frame = Control.new()
	_safe_frame.size = Vector2(960, 640)
	_safe_frame.visible = false
	add_child(_safe_frame)

	_stage_holder = Control.new()
	_stage_holder.size = Vector2(960, 640)
	_stage_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_safe_frame.add_child(_stage_holder)

	_root = Control.new()
	_root.size = Vector2(960, 640)
	_root.visible = false
	_safe_frame.add_child(_root)

	if get_viewport() != null:
		get_viewport().size_changed.connect(_update_safe_frame)
	call_deferred("_update_safe_frame")

func _is_portrait_v2() -> bool:
	return GameState.FEATURE_PORTRAIT_UI_V2 and get_viewport() != null and PauseMenu.is_portrait(get_viewport())

func _portrait_root_y(y_pct: float) -> float:
	## Maps a full portrait screen vertical percentage (0..100) into _root local Y coordinates.
	if _safe_frame == null or _root == null or get_viewport() == null:
		return 640.0 * (y_pct / 100.0)
	var vp := get_viewport().get_visible_rect().size
	var sc := maxf(_safe_frame.scale.y, 0.01)
	var full_h := vp.y / sc
	var top_off := _safe_frame.position.y / sc
	var sf_y := clampf(full_h * (y_pct / 100.0) - top_off, 16.0, maxf(_safe_frame.size.y - 16.0, 640.0))
	return sf_y - _root.position.y

func _fit_continue(button: TextureButton) -> void:
	if button == null:
		return
	if _is_portrait_v2():
		button.custom_minimum_size = Vector2.ZERO
		button.size = Vector2(292.0, 102.0)
		button.position = Vector2(960.0 - button.size.x - 14.0, 542.0)
		return
	if PauseMenu.is_mobile():
		var original := _tex(HUD_ART + "continue_button.webp").get_size()
		button.custom_minimum_size = Vector2.ZERO
		button.size = Vector2(80.0 * original.aspect() * _safe_frame.scale.y / _safe_frame.scale.x, 80)
		button.position = Vector2(960.0 - button.size.x, 546)

func _update_safe_frame() -> void:
	PauseMenu.fit_safe_frame(get_viewport(), _safe_frame, true)
	var portrait := PauseMenu.is_portrait(get_viewport())
	if _safe_frame != null and _root != null and _stage_holder != null:
		if portrait:
			var y_off := maxf((_safe_frame.size.y - 640.0) * 0.5, 0.0)
			_root.position = Vector2(0.0, y_off)
			_stage_holder.position = Vector2(0.0, y_off)
		else:
			_root.position = Vector2.ZERO
			_stage_holder.position = Vector2.ZERO
	_fit_edges()
	if _root != null and state == "upgrades":
		_fit_continue(_root.get_node_or_null("ShopContinue") as TextureButton)
		var menu := _root.get_node_or_null("ShopMenu") as TextureButton
		if menu != null:
			_fit_shop_menu(menu)
	elif _root != null and (state == "troops" or state == "spells") and _is_portrait_v2():
		_fit_continue(_root.get_node_or_null("SelectContinue") as TextureButton)
	if _opt_fs_btn != null and is_instance_valid(_opt_fs_btn) and main != null and main.pause_menu != null:
		_opt_fs_btn.text = L10n.t("Fullscreen" if main.pause_menu.fullscreen_on else "Windowed")
	if _title_logo != null and is_instance_valid(_title_logo):
		if portrait:
			if GameState.FEATURE_PORTRAIT_UI_V2:
				_title_logo.size = Vector2(760.0, 366.0)
				_title_logo.position = Vector2((960.0 - _title_logo.size.x) * 0.5, _portrait_root_y(17.5) - _title_logo.size.y * 0.5)
			else:
				_title_logo.position = Vector2((960.0 - _title_logo.size.x) * 0.5, -180.0)
		else:
			var logo_y := 10.0
			if OS.get_name() == "macOS" and PauseMenu.get_safe_top_canvas(get_viewport()) > 0.0:
				logo_y = 28.0
			_title_logo.position.y = logo_y
	if portrait != _last_portrait:
		_last_portrait = portrait
		if state != "" and _root != null and _root.visible:
			call_deferred("_rebuild")

func _set_menus_visible(vis: bool) -> void:
	if _backdrop != null:
		_backdrop.visible = vis
	if _bg_bleed != null:
		_bg_bleed.visible = vis and _bg_bleed.texture != null
	var show_amb := vis and _bg_bleed != null and _bg_bleed.texture != null and _is_portrait_v2()
	if _portrait_ambient_bg != null:
		_portrait_ambient_bg.visible = show_amb
	if _portrait_mist_top != null:
		_portrait_mist_top.visible = false
	if _portrait_mist_bot != null:
		_portrait_mist_bot.visible = false
	if _safe_frame != null:
		_safe_frame.visible = vis
	if _root != null:
		_root.visible = vis
	if vis:
		_update_safe_frame()

func _fit_edges() -> void:
	if _bg_bleed == null or _bg_bleed.texture == null or _safe_frame == null:
		if _portrait_ambient_bg != null:
			_portrait_ambient_bg.visible = false
		if _portrait_mist_top != null:
			_portrait_mist_top.visible = false
		if _portrait_mist_bot != null:
			_portrait_mist_bot.visible = false
		return
	# The original 960x640 artwork sits inside a 1440x810 painted canvas.
	# Use one uniform scale across the entire image. UI respects the safe area separately.
	var vp := get_viewport().get_visible_rect().size
	if PauseMenu.is_portrait(get_viewport()):
		if GameState.FEATURE_PORTRAIT_UI_V2:
			# Option A (non-battle portrait menus only): keep center artwork unstretched with smooth vertical
			# alpha feathering (alpha=0 before top/bottom borders so no asset edge ever shows), backed by a
			# full-screen blurred & darkened atmospheric version of the scene.
			var tex_sz := _bg_bleed.texture.get_size()
			if tex_sz.x <= 0.0 or tex_sz.y <= 0.0:
				tex_sz = Vector2(1440.0, 810.0)
			var is_wide := tex_sz.x >= 1300.0
			var sc_frame := maxf(_safe_frame.scale.x, 0.01)
			var sc_p := sc_frame if is_wide else (vp.x / tex_sz.x)
			var root_center := _safe_frame.position + (_root.position + Vector2(480.0, 320.0)) * _safe_frame.scale
			_bg_bleed.size = tex_sz * sc_p
			_bg_bleed.position = root_center - _bg_bleed.size * 0.5
			if _bg_bleed_feather_mat != null:
				_bg_bleed.material = _bg_bleed_feather_mat
				_bg_bleed_feather_mat.set_shader_parameter("fade_top_start", 0.04 if is_wide else 0.03)
				_bg_bleed_feather_mat.set_shader_parameter("fade_top_end", 0.24 if is_wide else 0.17)
				_bg_bleed_feather_mat.set_shader_parameter("fade_bot_start", 0.96 if is_wide else 0.97)
				_bg_bleed_feather_mat.set_shader_parameter("fade_bot_end", 0.78 if is_wide else 0.83)
				_bg_bleed_feather_mat.set_shader_parameter("mask_upgrades_text", 1.0 if (state == "upgrades" and is_wide) else 0.0)
			if is_instance_valid(_art_layer):
				_art_layer.scale = Vector2.ONE
				_art_layer.position = Vector2.ZERO
			var vis_amb := _root != null and _root.visible
			if _portrait_ambient_bg != null and _portrait_ambient_mat != null:
				var amb_tex: Texture2D = _bg_bleed.texture
				if state == "options":
					var clean_opt := _tex(MENU_ART + "options_screen_bg_clean.webp")
					if clean_opt != null:
						amb_tex = clean_opt
				_portrait_ambient_bg.texture = amb_tex
				_portrait_ambient_bg.position = Vector2.ZERO
				_portrait_ambient_bg.size = vp
				var amb_sz := amb_tex.get_size()
				if amb_sz.x <= 0.0 or amb_sz.y <= 0.0:
					amb_sz = tex_sz
				var amb_wide := amb_sz.x >= 1300.0
				_portrait_ambient_mat.set_shader_parameter("vp_size", vp)
				_portrait_ambient_mat.set_shader_parameter("tex_size", amb_sz)
				_portrait_ambient_mat.set_shader_parameter("uv_offset_x", -0.02 if (state == "upgrades" and amb_wide) else 0.0)
				_portrait_ambient_mat.set_shader_parameter("brightness", 0.54)
				_portrait_ambient_mat.set_shader_parameter("mask_upgrades_text", 1.0 if (state == "upgrades" and amb_wide) else 0.0)
				_portrait_ambient_bg.visible = vis_amb
			if _portrait_mist_top != null:
				_portrait_mist_top.visible = false
			if _portrait_mist_bot != null:
				_portrait_mist_bot.visible = false
			if _backdrop != null:
				_backdrop.color = Color(0.015, 0.014, 0.018, 1.0)
			return
		var sc_p := maxf(vp.y / 810.0, vp.x / 960.0)
		var c_p := vp * 0.5
		_bg_bleed.material = null
		_bg_bleed.size = Vector2(1440, 810) * sc_p
		_bg_bleed.position = c_p - _bg_bleed.size * 0.5
		if _portrait_ambient_bg != null:
			_portrait_ambient_bg.visible = false
		if _portrait_mist_top != null:
			_portrait_mist_top.visible = false
		if _portrait_mist_bot != null:
			_portrait_mist_bot.visible = false
		if is_instance_valid(_art_layer):
			_art_layer.scale = Vector2.ONE
			_art_layer.position = Vector2.ZERO
		return
	_bg_bleed.material = null
	if _portrait_ambient_bg != null:
		_portrait_ambient_bg.visible = false
	if _portrait_mist_top != null:
		_portrait_mist_top.visible = false
	if _portrait_mist_bot != null:
		_portrait_mist_bot.visible = false
	if _backdrop != null:
		_backdrop.color = Color(0.05, 0.04, 0.03, 1.0)
	var center := _safe_frame.position + Vector2(480,320) * _safe_frame.scale
	var sc := maxf(_safe_frame.scale.y, maxf(maxf(center.x, vp.x-center.x) / 720.0,
		maxf(center.y, vp.y-center.y) / 405.0))
	var top := center.y - sc * 320.0
	if state in ["options","upgrades"] and top < _safe_frame.position.y:
		center.y = minf(sc * 405.0, _safe_frame.position.y + sc * 320.0)
	_bg_bleed.size = Vector2(1440,810) * sc
	_bg_bleed.position = center - _bg_bleed.size * 0.5
	if is_instance_valid(_art_layer):
		var factor := Vector2.ONE
		_art_layer.scale = factor * sc / _safe_frame.scale
		_art_layer.position = (center - _safe_frame.position) / _safe_frame.scale - Vector2(480,320) * _art_layer.scale

func _set_bleed_bg(tex: Texture2D) -> void:
	if _bg_bleed == null:
		return
	_bg_bleed.texture = tex
	_fit_edges()
	_bg_bleed.visible = tex != null and _root != null and _root.visible

func _painted_stage(name_key: String) -> void:
	_art_layer = Control.new()
	_art_layer.name = "Artwork"
	_art_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_art_layer)
	_set_bleed_bg(_tex(MENU_ART + "retail/" + name_key + "_wide.png"))

func is_open() -> bool:
	return state != ""

func is_intro_playing() -> bool:
	return _intro_playing

func open_main_menu_on_boot() -> bool:
	## normal boot shows the title screen; harness/screenshot flags skip it and boot straight into the wave
	for flag in ["smoke-test", "wave", "sandbox", "menupreview", "banner", "menu"]:
		if Dbg.args.has(flag):
			return false
	transition(open_main_menu, true)
	return true

var loading := false
var _loading_tween: Tween = null
var _unlock_tween: Tween = null
var _select_sliding_out := false
const LOADING_ART := preload("res://assets/ui/menu/loading.png")

func register_continue_click() -> void:
	## Original animation.mov behavior: never speed-warp loading fades or slide tweens on rapid clicks;
	## keep transitions calm and smooth with InterpAction.Smooth (TRANS_SINE / EASE_IN_OUT).
	pass


func transition(next: Callable, boot := false) -> void:
	if loading:
		return
	loading = true
	var cover := CanvasLayer.new()
	cover.name = "Loading"
	cover.layer = 110
	cover.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(cover)
	var shade := ColorRect.new()
	shade.color = Color.BLACK
	shade.mouse_filter = Control.MOUSE_FILTER_STOP
	cover.add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var badge := TextureRect.new()
	badge.texture = LOADING_ART
	badge.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	badge.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shade.add_child(badge)
	var loading_lbl: Label = null
	if L10n.index != 0 and not boot:
		badge.texture = null
		loading_lbl = _serif("Loading", 38, Color("ffdf93"))
		loading_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		loading_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		badge.add_child(loading_lbl)
		loading_lbl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Keep a rock-solid physical size derived from min(vp.x, vp.y) across landscape, portrait, and boot rotation.
	var layout_loading := func() -> void:
		if not is_instance_valid(badge):
			return
		var vp := get_viewport()
		if vp == null:
			return
		var vs := vp.get_visible_rect().size
		if vs.x <= 0.0 or vs.y <= 0.0:
			return
		var short_side := minf(vs.x, vs.y)
		var bw := short_side * 0.40
		var bh := bw / 2.56
		badge.size = Vector2(bw, bh)
		badge.position = (vs - badge.size) * 0.5
		if loading_lbl != null and is_instance_valid(loading_lbl):
			loading_lbl.add_theme_font_size_override("font_size", clampi(roundi(short_side * 0.062), 28, 72))
	layout_loading.call()
	var vp0 := get_viewport()
	if vp0 != null:
		vp0.size_changed.connect(layout_loading)
		cover.tree_exiting.connect(func() -> void:
			if vp0 != null and vp0.size_changed.is_connected(layout_loading):
				vp0.size_changed.disconnect(layout_loading))
	var tw := shade.create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_loading_tween = tw
	if boot:
		# Hold black loading curtain cleanly while saved mobile Portrait orientation settles so menus never jump aspect.
		var need_portrait_wait := PauseMenu.is_mobile() and PauseMenu.portrait_enabled and (vp0 == null or vp0.get_visible_rect().size.y <= vp0.get_visible_rect().size.x)
		# Android can spend the first frame recreating its surface after rotation.
		# Draw the Loading badge before building the title and starting its audio.
		var delay := 0.32 if need_portrait_wait else 0.08
		if OS.get_name() == "Android" and DisplayServer.get_name() != "headless":
			delay = 0.45
		tw.tween_interval(delay)
	else:
		shade.modulate.a = 0.0
		tw.tween_property(shade, "modulate:a", 1.0, 0.20)
		tw.tween_interval(0.06)
	tw.tween_callback(next)
	tw.tween_interval(0.08 if boot else 0.14)
	tw.tween_property(shade, "modulate:a", 0.0, 0.18 if boot else 0.20)
	tw.tween_callback(func() -> void:
		if _loading_tween == tw:
			_loading_tween = null
		cover.queue_free()
		loading = false)

func open_main_menu() -> void:
	if main.bridge_first_wave:
		main.bridge_first_wave = false
		main.play_menu_music()
	state = "main_menu"
	_clear_select_stage()
	_set_menus_visible(true)
	_rebuild()
	if _pending_dlc_complete_prompt:
		_pending_dlc_complete_prompt = false
		_show_dlc_complete_insane_prompt()
	if main.music_player == null or not main.music_player.playing:
		main.play_menu_music()

func on_wave_won() -> void:
	_from_win = true

func queue_vanilla_complete_dlc_prompt() -> void:
	_pending_vanilla_dlc_prompt = true

func queue_dlc_cap_unlocked_prompt() -> void:
	_pending_dlc_cap_prompt = true

func queue_dlc_complete_insane_prompt() -> void:
	_pending_dlc_complete_prompt = true

func open_upgrades() -> void:
	GameState.apply_trial_levels()
	state = "upgrades"
	_clear_select_stage()
	_set_menus_visible(true)
	if _from_win:
		_from_win = false
		_pending_unlocks = _get_unlocked_set()
		_unlock_idx = 0
		if not _pending_unlocks.is_empty():
			state = "unlocked"
			_rebuild()
			return
	_pending_unlocks = []
	main.play_menu_music()
	_rebuild()
	if _pending_vanilla_dlc_prompt and not GameState.dlc_content:
		_pending_vanilla_dlc_prompt = false
		_show_vanilla_dlc_prompt()
	elif _pending_dlc_cap_prompt and GameState.dlc_content:
		_pending_dlc_cap_prompt = false
		_show_dlc_cap_unlocked_prompt()

func _get_unlocked_set() -> Array:
	var out: Array = []
	for cat: String in ["units", "weapons", "spells"]:
		for id: String in DB.table(cat).keys():
			var uw: Variant = DB.entry(cat, id).get("unlock_wave", null)
			if uw != null and int(uw) == GameState.current_wave:
				out.append({"name": id, "cat": cat, "is_spell": cat == "spells"})
	return out

var _select_panel: Control = null
var _select_slide_tween: Tween = null
var _animate_select_in := false

func open_troops(from_loading := false) -> void:
	GameState.filter_loadout()
	state = "troops"
	_troops_scroll_y = 0
	_animate_select_in = true
	_select_slide_from_loading = from_loading
	_set_menus_visible(true)
	GameState.try_auto_select_objects()
	_rebuild()

func open_spells() -> void:
	GameState.filter_loadout()
	state = "spells"
	_animate_select_in = true
	_select_slide_from_loading = false
	_set_menus_visible(true)
	_rebuild()

func open_credits(from := "") -> void:
	## `from` remembers the spawning screen -- credits quit lands back there (the engine pops its spawn stack)
	state = "credits"
	_credits_from = from
	_from_win = false
	_clear_select_stage()
	_set_menus_visible(true)
	_rebuild()
	main.play_menu_music()

# where open_credits() was called from ("" = not from a menu screen)
var _credits_from := ""

func open_options() -> void:
	state = "options"
	_clear_select_stage()
	_set_menus_visible(true)
	_rebuild()

func _slide_in_select_panel(panel: Control) -> void:
	## Match anime.mov: ONLY the Select panel glides in cleanly from the left edge (0.24s Cubic-Out,
	## starting immediately while the loading curtain fades out; bottom selected-slot tray stays anchored).
	if panel == null or not is_instance_valid(panel):
		return
	var target_x := panel.position.x
	if not Dbg.args.is_empty():
		return
	var slide_dist := maxf(panel.size.x * panel.scale.x + 28.0, 672.0)
	panel.position.x = target_x - slide_dist
	if _select_slide_tween != null and _select_slide_tween.is_valid():
		_select_slide_tween.kill()
	_select_sliding_out = false
	_select_slide_from_loading = false
	_select_slide_tween = panel.create_tween()
	_select_slide_tween.tween_property(panel, "position:x", target_x, 0.24) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

func _slide_out_select_panel(on_done: Callable) -> void:
	## Match anime.mov: ONLY the Select panel slides swiftly off to the left (0.20s Cubic-In,
	## proportional if interrupted mid-slide-in) and immediately hands off to on_done with zero dead pause.
	if _select_slide_tween != null and _select_slide_tween.is_valid():
		_select_slide_tween.kill()
		_select_slide_tween = null
	var target_panel: Control = _select_panel
	if target_panel == null or not is_instance_valid(target_panel) or not Dbg.args.is_empty():
		_select_sliding_out = false
		on_done.call()
		return
	_select_panel = null
	_select_sliding_out = true
	var off_x := -maxf(target_panel.size.x * target_panel.scale.x + 28.0, 672.0)
	var span := maxf(absf(off_x), 1.0)
	var progress := clampf((target_panel.position.x - off_x) / span, 0.25, 1.0)
	var out_dur := clampf(0.20 * progress, 0.08, 0.20)
	_select_slide_tween = target_panel.create_tween()
	_select_slide_tween.tween_property(target_panel, "position:x", off_x, out_dur) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_select_slide_tween.tween_callback(func() -> void:
		_select_slide_tween = null
		_select_sliding_out = false
		on_done.call())

func _slide_in() -> void:
	_root.position = Vector2(960, 0)
	var tw := create_tween()
	tw.tween_property(_root, "position:x", 0.0, 0.5) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)

func close() -> void:
	state = ""
	_stop_gallop()
	_kill_credits_roll()
	_close_detail()
	_clear_select_stage()
	_clear_root()
	_set_menus_visible(false)
	if _bg_bleed != null:
		_bg_bleed.texture = null
		_bg_bleed.material = null
	if _portrait_ambient_bg != null:
		_portrait_ambient_bg.texture = null
		_portrait_ambient_bg.visible = false
	_art_cache.clear()
	_root.position = Vector2.ZERO  # cancel any pending slide-in offset

func _launch_wave() -> void:
	transition(_launch_now)

func _launch_now() -> void:
	close()
	main.start_wave(GameState.current_wave)

func _show_selection_notice(troops: bool) -> void:
	if is_instance_valid(_selection_notice):
		return
	var dim := ColorRect.new()
	dim.name = "SelectionNotice"
	dim.color = Color(0,0,0,0.56)
	dim.position = Vector2(-960, -960)
	dim.size = Vector2(2880, 2560)
	dim.z_index = Z_MODAL
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(dim)
	_selection_notice = dim
	var card := TextureRect.new()
	card.texture = _tex(HUD_ART + "selection_box.webp")
	card.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	card.size = Vector2(404,354)
	card.position = -dim.position + (Vector2(960, 640) - card.size) * 0.5
	card.pivot_offset = card.size * 0.5
	card.scale = Vector2.ZERO
	dim.add_child(card)
	var title := _bold_label("Select A Unit" if troops else "Select An Ability", 40, Color.WHITE)
	var body := _bold_label("Select at least one unit." if troops else "Select at least one ability.", 24, Color.WHITE)
	for label: Label in [title,body]:
		label.position = Vector2(16,20 if label == title else 78)
		label.size = Vector2(372,52)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(label)
	_popup_plate(card, Vector2.ZERO, "OK", _dismiss_selection_notice)
	var notice_sc := Vector2.ONE * 1.56 if _is_portrait_v2() else (Vector2.ONE * 1.14 if PauseMenu.is_mobile() else Vector2.ONE)
	_card_motion(card, true, 0.22, notice_sc)

func _dismiss_selection_notice() -> void:
	var dim := _selection_notice
	if not is_instance_valid(dim) or dim.has_meta("closing"):
		return
	dim.set_meta("closing",true)
	main.play_sfx("ui_button_02")
	var tw := _card_motion(dim.get_child(0),false,0.17)
	tw.tween_callback(func() -> void:
		if _selection_notice == dim:
			_selection_notice = null
		dim.queue_free())

func _on_continue() -> void:
	register_continue_click()
	GameState.filter_loadout()
	if loading or _select_sliding_out or is_instance_valid(_selection_notice) or is_instance_valid(_detail) or is_instance_valid(_shop_trial):
		return
	match state:
		"upgrades":
			main.play_sfx("ui_button_02")
			var min_troop_wave := int(DB.table("globals").get("min_wave_to_show_select_unit_menu", 4))
			if GameState.hasAnyUnitsUnlocked() and GameState.current_wave >= min_troop_wave:
				transition(func() -> void: open_troops(true))
			else:
				GameState.try_auto_select_objects()
				_launch_wave()
		"troops":
			if GameState.selected_units.is_empty():
				main.play_sfx("ui_button_02")
				_show_selection_notice(true)
				return
			main.play_sfx("ui_button_02")
			# CONTINUE slides Select Troops panel out to the left, then slides Select Skills panel in from the left.
			_slide_out_select_panel(open_spells)
		"spells":
			if GameState.selected_spells.is_empty():
				main.play_sfx("ui_button_02")
				_show_selection_notice(false)
				return
			main.play_sfx("ui_button_02")
			_launch_wave()

func _clear_select_stage() -> void:
	if _select_stage != null and is_instance_valid(_select_stage):
		_select_stage.queue_free()
	_select_stage = null
	_select_stage_wave = -1

func _clear_root() -> void:
	_art_layer = null
	_stop_gallop()
	if _select_slide_tween != null and _select_slide_tween.is_valid():
		_select_slide_tween.kill()
	_select_slide_tween = null
	_select_sliding_out = false
	for c in _root.get_children():
		if c.name in ["ShopRail","ShopGoldFrame","ShopContinue","TrialActions","ShopMenu","Artwork"]:
			c.name = "Retired_%s" % c.get_instance_id()
		if c is CanvasItem:
			c.hide()
		c.queue_free()
	_set_bleed_bg(null)
	_detail = null
	_detail_busy = false
	_select_panel = null
	_select_ui = null
	_card = null
	_horse = null
	_horse_unit = null
	_reset_popup = null
	_selection_notice = null
	_shop_trial = null
	_opt_fs_btn = null
	_title_logo = null
	_shop_scroll = null
	_shop_thumb = null
	_shop_touch = -1
	_shop_press_active = false
	_shop_press_scrolled = false
	_thumb_dragging = false
	_troops_scroll = null
	_troops_thumb = null
	_troops_touch = -1
	_troops_touch_scrolled = false
	_troops_touch_thumb = false
	_troops_thumb_dragging = false
	_troops_cell_geom = {}
	_shop_pressed_row = null
	_troops_pressed_cell = null

var _art_cache: Dictionary = {}

func _tex(path: String) -> Texture2D:
	if not _art_cache.has(path):
		_art_cache[path] = load(path) if ResourceLoader.exists(path) else null
	return _art_cache[path]

func prime_shop() -> void:
	# Warm the common textures during loading. Keep them for subsequent rounds.
	for leaf in ["upgrade_background","gold_box","coin","tab_active","tab_inactive","scroll_region","scroll_bar","scroll_controll","upgrade_box","locked_icon","attack_icon","health_icon","upgrade_button_blank","menu_button","back_button","boomstick_icon","chainsaw_icon","iron_fist_icon"]:
		_tex(MENU_ART + leaf + ".webp")
	for leaf in ["selection_box","continue_button","ash_life_icon"]:
		_tex(HUD_ART + leaf + ".webp")

# Arrows have full-sized hit areas even when there is no glyph for the current locale.
func _wave_step(direction: int, side: float) -> Button:
	var b := _opt_btn("", Vector2.ONE*side)
	b.name = "PreviousWave" if direction == -1 else "NextWave"
	b.accessibility_name = L10n.t("Previous wave" if direction == -1 else "Next wave")
	b.draw.connect(func() -> void:
		var mid := b.size*0.5
		var tip := mid + Vector2(direction*side*0.09,0)
		var tail := mid - Vector2(direction*side*0.085,0)
		var arm := Vector2(0,side*0.18)
		var points := PackedVector2Array([tail-arm,tip,tail+arm])
		b.draw_polyline(points,Color("211b18"),side*0.13,true)
		b.draw_polyline(points,Color("ffcc55") if b.is_pressed() else Color("fff2c8"),side*0.073,true))
	return b

func _portrait_upgrades_header_y() -> float:
	## Rollback-guarded Portrait V2 Upgrades header Y: -242.0 for 4-row expanded panel, -58.0 for legacy 3-row panel.
	return -242.0 if GameState.FEATURE_PORTRAIT_UPGRADES_4ROW else -58.0

func _menu_bg(title2: String) -> void:
	## the shop art has "UPGRADES" baked into its header band -- no title strip for the shop; other callers get a strip
	_painted_stage("upgrade")
	var pv2 := _is_portrait_v2() and state == "upgrades"
	if pv2:
		# Baked "UPGRADES" lettering inside upgrade_wide.png is erased softly inside _bg_bleed_feather_mat
		# before vertical feathering so no opaque black box ever floats over the blurred ambient sky.
		pass
	elif L10n.index > 0 and state == "upgrades":
		var heading := ColorRect.new()
		heading.color = Color.BLACK
		heading.position = Vector2(490,6)
		heading.size = Vector2(325,56)
		_art_layer.add_child(heading)
		var text := _serif("Upgrades",46,Color.WHITE)
		L10n.relief(text,Color("fff9eb"))
		text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		heading.add_child(text)
		text.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if state != "upgrades":
		var strip := ColorRect.new()
		strip.color = Color(0.02, 0.02, 0.04, 0.92)
		strip.size = Vector2(960, 54)
		_root.add_child(strip)

	var wave_row := HBoxContainer.new()
	# End just before the baked title at x=500. Fit even wave 50 and endless.
	wave_row.name = "WaveChooser"
	var pv2_hdr_y := _portrait_upgrades_header_y()
	wave_row.position = Vector2(14, pv2_hdr_y) if pv2 else Vector2(208, 2)
	wave_row.size = Vector2(414, 74) if pv2 else Vector2(280, 68)
	wave_row.alignment = BoxContainer.ALIGNMENT_CENTER
	wave_row.add_theme_constant_override("separation", 6 if pv2 else 3)
	if pv2:
		_root.add_child(wave_row)
	else:
		_art_layer.add_child(wave_row)

	var show_wave_picker: bool = state == "upgrades" and main != null and main.pause_menu != null and bool(main.pause_menu.level_select_on)
	if show_wave_picker:
		var prev_w := _wave_step(-1, 58 if pv2 else 52)
		prev_w.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		prev_w.pressed.connect(func() -> void:
			_jump_to_wave(wrapi(GameState.current_wave - 1, 1, GameState.active_final_wave() + 2), false))
		wave_row.add_child(prev_w)

	var wl := Label.new()
	wl.text = GameState.wave_label()
	wl.add_theme_font_override("font", L10n.serif)
	var available := (280 if show_wave_picker else 404) if pv2 else (170 if show_wave_picker else 266)
	var px := (48 if show_wave_picker else 52) if pv2 else (43 if show_wave_picker else 47)
	while px > 24 and L10n.serif.get_string_size(wl.text,HORIZONTAL_ALIGNMENT_LEFT,-1,px).x > available - 4:
		px -= 1
	wl.name = "WaveNumber"
	wl.custom_minimum_size.x = available
	wl.add_theme_font_size_override("font_size",px)
	L10n.relief(wl,Color("ffd15b"))
	wl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	wl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	wl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if show_wave_picker:
		_attach_wave_input_trigger(wl, func(w: int) -> void: _jump_to_wave(w, false))
	wave_row.add_child(wl)

	if show_wave_picker:
		var next_w := _wave_step(1, 58 if pv2 else 52)
		next_w.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		next_w.pressed.connect(func() -> void:
			_jump_to_wave(wrapi(GameState.current_wave + 1, 1, GameState.active_final_wave() + 2), false))
		wave_row.add_child(next_w)

	if pv2:
		# Mobile Portrait V2: render "UPGRADES" cleanly beside "Wave X" on the upper artwork header row.
		var upg_title := _serif("UPGRADES" if L10n.index == 0 else "Upgrades", 48, Color.WHITE)
		upg_title.name = "PortraitUpgradesTitle"
		L10n.relief(upg_title, Color("fff9eb"))
		upg_title.add_theme_constant_override("outline_size", 6)
		upg_title.add_theme_color_override("font_outline_color", Color(0.04, 0.03, 0.03, 1.0))
		upg_title.position = Vector2(436, pv2_hdr_y)
		upg_title.size = Vector2(318, 74)
		upg_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		upg_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		upg_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_fit_label_font(upg_title, 48, 310.0, 24)
		_root.add_child(upg_title)
	if title2 != "":
		var tl := Label.new()
		tl.text = L10n.t(title2)
		tl.add_theme_font_override("font", L10n.serif)
		tl.add_theme_font_size_override("font_size", 30)
		tl.add_theme_color_override("font_color", Color.WHITE)
		tl.position = Vector2(520, 6)
		tl.size = Vector2(330, 42)
		_root.add_child(tl)

	# Money bar: expand/stretch MUST be set BEFORE size so the 293x88 texture doesn't clamp & clip off-screen.
	var gb := TextureRect.new()
	gb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	gb.texture = _tex(MENU_ART + "gold_box.webp")
	gb.stretch_mode = TextureRect.STRETCH_SCALE
	gb.position = Vector2(14, 546) if pv2 else (Vector2(0, 552) if PauseMenu.is_mobile() else Vector2(115 if GameState.trial_active() else 202, 556))
	gb.size = Vector2(360, 92) if pv2 else Vector2(270, 68)
	gb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(gb)
	var coin := TextureRect.new()
	coin.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	coin.texture = _tex(MENU_ART + "coin.webp")
	coin.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	coin.position = Vector2(18, 19) if pv2 else Vector2(14, 14)
	coin.size = Vector2(54, 54) if pv2 else Vector2(40, 40)
	coin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gb.add_child(coin)
	var gold_l := _bold_label("%d" % GameState.gold, 44 if pv2 else 36, Color(1.0, 0.86, 0.22))
	gold_l.name = "Gold"
	gold_l.add_theme_constant_override("outline_size", 4)
	gold_l.add_theme_color_override("font_outline_color", Color(0.05, 0.04, 0.02))
	gold_l.position = Vector2(82, 14) if pv2 else Vector2(62, 12)
	gold_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	gold_l.size = Vector2(264, 62) if pv2 else Vector2(196, 44)
	gold_l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	gold_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gb.add_child(gold_l)

	var cont := _plate_btn("continue_button", HUD_ART, Vector2(218, 68))
	cont.name = "ShopContinue"
	cont.position = Vector2(735, 556)
	_fit_continue(cont)
	cont.pressed.connect(_on_continue)
	_root.add_child(cont)

func _press_node_down(tgt: CanvasItem) -> void:
	if tgt == null or not is_instance_valid(tgt):
		return
	if not tgt.has_meta("_press_base_mod"):
		tgt.set_meta("_press_base_mod", tgt.modulate)
	var base: Color = tgt.get_meta("_press_base_mod")
	tgt.modulate = Color(base.r * 0.70, base.g * 0.70, base.b * 0.70, base.a)
	if tgt is Control:
		var ctrl := tgt as Control
		if not ctrl.has_meta("_press_base_scale"):
			ctrl.set_meta("_press_base_scale", ctrl.scale)
			ctrl.set_meta("_press_base_pivot", ctrl.pivot_offset)
			ctrl.set_meta("_press_base_pos", ctrl.position)
		var bs: Vector2 = ctrl.get_meta("_press_base_scale")
		var old_piv: Vector2 = ctrl.get_meta("_press_base_pivot")
		var old_pos: Vector2 = ctrl.get_meta("_press_base_pos")
		var new_piv := ctrl.size * 0.5
		ctrl.pivot_offset = new_piv
		ctrl.position = old_pos + (new_piv - old_piv) * (bs - Vector2.ONE)
		ctrl.scale = bs * 0.96

func _press_node_up(tgt: CanvasItem, delayed := false) -> void:
	if tgt == null or not is_instance_valid(tgt) or not tgt.has_meta("_press_base_mod"):
		return
	var base: Color = tgt.get_meta("_press_base_mod")
	var has_bs := tgt is Control and tgt.has_meta("_press_base_scale")
	var bs: Vector2 = tgt.get_meta("_press_base_scale") if has_bs else Vector2.ONE
	var bp: Vector2 = tgt.get_meta("_press_base_pivot") if (has_bs and tgt.has_meta("_press_base_pivot")) else Vector2.ZERO
	var bpos: Vector2 = tgt.get_meta("_press_base_pos") if (has_bs and tgt.has_meta("_press_base_pos")) else Vector2.ZERO
	var has_bpos := has_bs and tgt.has_meta("_press_base_pos")
	if delayed:
		var tw := tgt.create_tween()
		tw.tween_interval(0.065)
		tw.tween_callback(func() -> void:
			if is_instance_valid(tgt) and tgt.has_meta("_press_base_mod"):
				tgt.modulate = base
				tgt.remove_meta("_press_base_mod")
				if has_bs and tgt is Control:
					var c := tgt as Control
					c.scale = bs
					c.pivot_offset = bp
					if has_bpos:
						c.position = bpos
					tgt.remove_meta("_press_base_scale")
					tgt.remove_meta("_press_base_pivot")
					tgt.remove_meta("_press_base_pos"))
	else:
		tgt.modulate = base
		tgt.remove_meta("_press_base_mod")
		if has_bs and tgt is Control:
			var c := tgt as Control
			c.scale = bs
			c.pivot_offset = bp
			if has_bpos:
				c.position = bpos
			tgt.remove_meta("_press_base_scale")
			tgt.remove_meta("_press_base_pivot")
			tgt.remove_meta("_press_base_pos")

func _bind_press_tint(btn: BaseButton, target: CanvasItem = null) -> void:
	## Original util.luc:173 button/box press darkening (0.7x brightness + crisp tactile micro-press while held).
	var tgt: CanvasItem = target if target != null else btn
	btn.button_down.connect(func() -> void:
		if btn.disabled or not is_instance_valid(tgt):
			return
		_press_node_down(tgt))
	var restore := func(delayed: bool) -> void:
		if not is_instance_valid(tgt) or not tgt.has_meta("_press_base_mod"):
			return
		if delayed:
			var tw := tgt.create_tween()
			tw.tween_interval(0.065)
			tw.tween_callback(func() -> void:
				if is_instance_valid(tgt) and (not is_instance_valid(btn) or not btn.is_pressed()):
					_press_node_up(tgt, false))
		else:
			_press_node_up(tgt, false)
	btn.button_up.connect(restore.bind(true))
	btn.mouse_exited.connect(func() -> void:
		if is_instance_valid(btn) and not btn.is_pressed():
			restore.call(false))

func _plate_btn(art: String, base: String, sz: Vector2) -> TextureButton:
	var b := TextureButton.new()
	b.texture_normal = _tex(base + art + ".webp")
	b.ignore_texture_size = true
	b.stretch_mode = TextureButton.STRETCH_SCALE
	b.custom_minimum_size = sz
	b.size = sz
	L10n.plate(b,art)
	_bind_press_tint(b)
	return b

func _mk_label(text: String, sz: int, col: Color) -> Label:
	var l := Label.new()
	l.text = L10n.t(text)
	l.add_theme_font_override("font", L10n.serif)
	l.add_theme_font_size_override("font_size", sz)
	l.add_theme_color_override("font_color", col)
	return l

# Retail troopcell.luc uses Georgia Bold for names and Helvetica Bold for numeric labels.
var _shop_sans: Font
var _shop_lang := -1

func _bold_label(text: String, sz: int, col: Color) -> Label:
	var l := _mk_label(text, sz, col)
	if _shop_sans == null or _shop_lang != L10n.index:
		_shop_lang = L10n.index
		if L10n.index > 0:
			_shop_sans = L10n.ui_font
		else:
			var latin := SystemFont.new()
			latin.font_names = PackedStringArray(["Helvetica Neue","Helvetica","Arial"])
			latin.font_weight = 700
			latin.fallbacks = [preload("res://assets/fonts/DroidSans-Bold.ttf"),L10n.serif]
			_shop_sans = latin
			# Apple may expose only the regular face of a Helvetica collection.
			if latin.get_font_style_name().to_lower() in ["regular","normal","book"]:
				var bold := FontVariation.new()
				bold.base_font = latin
				bold.variation_embolden = 0.62
				_shop_sans = bold
	l.add_theme_font_override("font",_shop_sans)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

func _shop_text(host: Control, value: String, rect: Rect2, px: int, color: Color, wrap := false) -> Label:
	var label := _serif(value,px,color)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.clip_text = true
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.add_theme_constant_override("line_spacing",-3)
	label.position = rect.position
	label.size = rect.size
	host.add_child(label)
	return label


# Retail 18/24 point Georgia and Helvetica use a common left edge for
# the shop list. The separate detail card keeps its centered text.
func _shop_line(row: Control, txt: String, top: float, px: int, numeric := false, col := Color.WHITE) -> Label:
	var label := _bold_label(txt,px,col) if numeric else _serif(txt,px,col)
	var line_w := maxf(row.size.x - 370.0, 320.0)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.position = Vector2(216,top)
	label.size = Vector2(line_w,50)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var font := label.get_theme_font("font")
	var w := font.get_string_size(label.text,HORIZONTAL_ALIGNMENT_LEFT,-1,px).x
	if w > line_w:
		# Long display names wrap as a block, never compress individual letters.
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.add_theme_constant_override("line_spacing",-3)
		label.add_theme_font_size_override("font_size",23)
		label.size.y = 54
	row.add_child(label)
	return label

func _shop_level(row: Control, level: int) -> void:
	var caption := L10n.t("LEVEL %d").replace("%d","").strip_edges()
	var word := _shop_line(row,caption,56,31)
	var n := _bold_label(str(level),42,Color.WHITE)
	# Rows have not entered the scene tree yet. Measure the actual typeface,
	# since the Control minimum can still be zero at this point.
	var text_width := L10n.serif.get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,31).x
	n.position = Vector2(228 + ceilf(text_width),51)
	n.size = Vector2(62,55)
	n.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	row.add_child(n)

func _entry_icon(uri: String, sz: Vector2) -> TextureRect:
	var tr := TextureRect.new()
	tr.custom_minimum_size = sz
	tr.size = sz
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var leaf := uri.rsplit("/", 1)[-1]
	for base in [MENU_ART, HUD_ART, "res://assets/ui/"]:
		var t := _tex(base + leaf + ".webp")
		if t != null:
			tr.texture = t
			break
	return tr

var _tab := ""  # active upgrades tab
var _shop_scroll: ScrollContainer = null
var _active_modals: Array[Control] = []
var _shop_thumb: TextureRect = null
# drag-scroll state: a press + >40 px drag pages the list (past buttons too) and the release is consumed so the dragged-over plate never clicks; sub-40 px presses stay vanilla
var _shop_touch := -1
var _shop_touch_start := Vector2.ZERO
var _shop_touch_scroll := 0
var _shop_touch_thumb := false
var _shop_press_active := false
var _shop_press_last := Vector2.ZERO
var _shop_press_scrolled := false
var _thumb_dragging := false
var _thumb_grab_dy := 0.0
# scroll offset carried across a purchase rebuild (the original refreshes cells in place; only a tab switch resets it)
var _shop_scroll_offset := 0

func _rebuild() -> void:
	_clear_root()
	match state:
		"main_menu":
			_build_main_menu()
		"unlocked":
			_build_unlocked()
		"troops":
			_build_troops()
		"spells":
			_build_spells()
		"credits":
			_build_credits()
		"options":
			_build_options()
		_:
			if _tab == "":
				_tab = "ash"
			_build_upgrades()

const SHOP_FONT := preload("res://assets/fonts/DroidSerif-Bold.ttf")
const ROW_STEP := 120.0
const LIST_TOP := 110.0
const LIST_HEIGHT := 402.0
const TRACK_X := 934.0
const TRACK_TOP := LIST_TOP
const TRACK_SPAN := LIST_HEIGHT - 75.0

var _shop_list_x := 238.0
var _shop_list_top := LIST_TOP
var _shop_list_w := 722.0
var _shop_list_h := LIST_HEIGHT
var _shop_row_step := ROW_STEP
var _shop_track_x := TRACK_X
var _shop_thumb_h := 75.0

func _rail_slice(leaf: String, bounds: Rect2) -> AtlasTexture:
	var piece := AtlasTexture.new()
	piece.atlas = _tex(MENU_ART + leaf + ".webp")
	piece.region = bounds
	piece.filter_clip = true
	return piece

func _serif(text: String, sz: int, col: Color) -> Label:
	var label := _mk_label(text, sz, col)
	label.add_theme_font_override("font", L10n.serif)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

func _preview_button(host: Control, item: String, tab: String) -> void:
	var hit := Button.new()
	hit.name = "Preview_" + item
	hit.flat = true
	hit.modulate.a = 0.0
	hit.mouse_filter = Control.MOUSE_FILTER_PASS
	host.add_child(hit)
	hit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_bind_press_tint(hit, host)
	hit.pressed.connect(func() -> void:
		_pulse_select_feedback(host)
		_open_detail(item, tab))

func _ribbon(icon: TextureRect) -> void:
	var tag := TextureRect.new()
	tag.name = "New"
	tag.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tag.texture = _tex(MENU_ART + "new_plaque.webp")
	tag.stretch_mode = TextureRect.STRETCH_SCALE
	tag.size = Vector2.ONE * minf(icon.size.x, icon.size.y) * 0.53
	if icon.texture != null:
		var raw := icon.texture.get_size()
		var actual := raw * minf(icon.size.x / raw.x, icon.size.y / raw.y)
		# The painted bevel starts seven texels inside the 121-pixel portrait.
		tag.position = ((icon.size - actual) * 0.5 + actual * (7.0 / 121.0)).round()
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.add_child(tag)
	if L10n.index > 0:
		tag.texture = null
		var seal := _serif("NEW",maxi(15,roundi(tag.size.y*0.52)),Color("ffdf93"))
		seal.add_theme_color_override("font_outline_color",Color("731509"))
		seal.add_theme_constant_override("outline_size",6)
		tag.add_child(seal)

func _fit_shop_menu(menu: TextureButton) -> void:
	if _is_portrait_v2():
		menu.custom_minimum_size = Vector2.ZERO
		menu.size = Vector2(182.0, 74.0)
		menu.position = Vector2(960.0 - menu.size.x - 14.0, _portrait_upgrades_header_y())
		L10n.plate(menu, "menu_button")
		return
	# On 4:3 displays the painted title takes up more of the safe frame.
	var edge := _art_layer.position.x + 815.0 * _art_layer.scale.x
	menu.custom_minimum_size = Vector2.ZERO
	menu.size.x = clampf(950.0 - edge,94,128)
	menu.position = Vector2(956 - menu.size.x,4)
	L10n.plate(menu,"menu_button")

func _build_upgrades() -> void:
	_menu_bg("")  # the shop art has "UPGRADES" baked into its header
	_build_trial_actions()
	var pv2 := _is_portrait_v2()
	var menu_btn := _plate_btn("menu_button", MENU_ART, Vector2(184, 86) if pv2 else Vector2(128, 66))
	menu_btn.name = "ShopMenu"
	_fit_shop_menu(menu_btn)
	menu_btn.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		open_main_menu())
	_root.add_child(menu_btn)

	var tabs := [["ash", "Ash"], ["troops", "Troops"], ["castle", "Castle"]]
	var selected := ["ash","troops","castle"].find(_tab)
	if pv2:
		# Portrait V2: full-width top horizontal tab bar & shop frame.
		# FEATURE_PORTRAIT_UPGRADES_4ROW expands the list upward (box_h=620, list_h=600 -> 4 full 148.8px rows)
		# while keeping the bottom anchored at y=532 and keeping all buttons, row sizes, and detail popups unchanged.
		var expand_4row := GameState.FEATURE_PORTRAIT_UPGRADES_4ROW
		var tab_y := -162.0 if expand_4row else 22.0
		var tab_h := 76.0
		var box_x := 12.0
		var box_w := 936.0
		var tab_w := box_w / 3.0  # 312.0 x 3 = 936.0 exact (zero missing borders on Ash / Troops / Castle)
		var box_y := tab_y + tab_h - 2.0
		var box_h := 620.0 if expand_4row else 436.0
		for i in tabs.size():
			var active: bool = _tab == tabs[i][0]
			var b := Button.new()
			b.flat = true
			b.focus_mode = Control.FOCUS_NONE
			b.position = Vector2(box_x + float(i) * tab_w, tab_y)
			b.size = Vector2(tab_w, tab_h)
			b.draw.connect(func() -> void:
				var w := b.size.x
				var h := b.size.y
				if active:
					b.draw_rect(Rect2(2, 2, w - 4, h), Color(0.03, 0.027, 0.03, 0.86))
					var trim := PackedVector2Array([Vector2(2, h), Vector2(2, 2), Vector2(w - 2, 2), Vector2(w - 2, h)])
					b.draw_polyline(trim, Color("987239"), 5.0)
					b.draw_polyline(trim, Color("f2d783"), 2.5)
				else:
					b.draw_rect(Rect2(1, 2, w - 2, h - 2), Color(0.09, 0.085, 0.082, 0.78))
					var trim_in := PackedVector2Array([Vector2(1.5, h - 1), Vector2(1.5, 2), Vector2(w - 1.5, 2), Vector2(w - 1.5, h - 1)])
					b.draw_polyline(trim_in, Color(0.42, 0.40, 0.37, 0.88), 3.0))
			_bind_press_tint(b)
			b.pressed.connect(_set_tab.bind(tabs[i][0]))
			_root.add_child(b)
			var lb := _serif(tabs[i][1], 40,
				Color(1.0, 0.85, 0.2) if active else Color(0.78, 0.78, 0.78))
			if L10n.index > 0:
				L10n.relief(lb, Color("ffda5a") if active else Color("ded5c7"))
			lb.add_theme_constant_override("outline_size", 4)
			lb.add_theme_color_override("font_outline_color", Color(0.05, 0.05, 0.05))
			lb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			lb.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			lb.mouse_filter = Control.MOUSE_FILTER_IGNORE
			b.add_child(lb)
		var region := Control.new()
		region.name = "ShopGoldFrame"
		region.position = Vector2(box_x, box_y)
		region.size = Vector2(box_w, box_h)
		region.mouse_filter = Control.MOUSE_FILTER_IGNORE
		region.draw.connect(func() -> void:
			var sel_x0 := float(selected) * tab_w + 2.0
			var sel_x1 := float(selected + 1) * tab_w - 2.0
			region.draw_rect(Rect2(Vector2.ZERO, region.size), Color(0.025, 0.022, 0.025, 0.82))
			var rim := PackedVector2Array([
				Vector2(sel_x0, 2), Vector2(2, 2), Vector2(2, box_h - 2),
				Vector2(box_w - 2, box_h - 2), Vector2(box_w - 2, 2), Vector2(sel_x1, 2)
			])
			region.draw_polyline(rim, Color("987239"), 5.0)
			region.draw_polyline(rim, Color("f2d783"), 2.5))
		_root.add_child(region)
		_shop_list_x = box_x + 10.0
		_shop_list_top = box_y + 10.0
		_shop_list_w = box_w - 20.0
		_shop_list_h = box_h - 20.0
		_shop_track_x = box_x + box_w - 30.0
		_shop_thumb_h = 84.0
		var row_sc := 1.24
		_shop_row_step = ROW_STEP * row_sc
		var sbar := TextureRect.new()
		sbar.name = "ShopRail"
		sbar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		sbar.texture = _rail_slice("scroll_bar", Rect2(5, 5, 25, 437))
		sbar.position = Vector2(_shop_track_x, _shop_list_top)
		sbar.size = Vector2(22, _shop_list_h)
		sbar.stretch_mode = TextureRect.STRETCH_SCALE
		sbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_root.add_child(sbar)
		var scroll := ScrollContainer.new()
		scroll.position = Vector2(_shop_list_x, _shop_list_top)
		scroll.size = Vector2(_shop_track_x - _shop_list_x - 2.0, _shop_list_h)
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
		_root.add_child(scroll)
		var entries := _tab_entries()
		var rows := Control.new()
		rows.custom_minimum_size = Vector2(scroll.size.x, entries.size() * _shop_row_step)
		scroll.add_child(rows)
		var pv2_row_w := scroll.size.x / row_sc
		for i in entries.size():
			var row := _make_row(entries[i], _tab, pv2_row_w)
			row.scale = Vector2.ONE * row_sc
			row.position = Vector2(0, i * _shop_row_step)
			rows.add_child(row)
		var thumb := TextureRect.new()
		thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		thumb.texture = _rail_slice("scroll_controll", Rect2(0, 1, 23, 71))
		thumb.stretch_mode = TextureRect.STRETCH_SCALE
		thumb.size = Vector2(22, _shop_thumb_h)
		thumb.mouse_filter = Control.MOUSE_FILTER_STOP
		thumb.gui_input.connect(_on_shop_thumb_input)
		_root.add_child(thumb)
		_shop_scroll = scroll
		_shop_thumb = thumb
		scroll.get_v_scroll_bar().value_changed.connect(_update_shop_thumb)
		call_deferred("_update_shop_thumb")
		return

	_shop_list_x = 238.0
	_shop_list_top = LIST_TOP
	_shop_list_w = 722.0
	_shop_list_h = LIST_HEIGHT
	_shop_row_step = ROW_STEP
	_shop_track_x = TRACK_X
	_shop_thumb_h = 75.0
	for i in tabs.size():
		var active: bool = _tab == tabs[i][0]
		var b := TextureButton.new()
		b.texture_normal = _tex(MENU_ART + ("tab_active.webp" if active else "tab_inactive.webp"))
		b.ignore_texture_size = true
		b.stretch_mode = TextureButton.STRETCH_SCALE
		b.position = Vector2(0, 106 + i * 136)
		b.size = Vector2(227, 138)
		_bind_press_tint(b)
		b.pressed.connect(_set_tab.bind(tabs[i][0]))
		_root.add_child(b)
		var lb := _serif(tabs[i][1], 46,
			Color(1.0, 0.85, 0.2) if active else Color(0.75, 0.75, 0.75))
		if L10n.index > 0:
			L10n.relief(lb,Color("ffda5a") if active else Color("ded5c7"))
		lb.add_theme_constant_override("outline_size", 4)
		lb.add_theme_color_override("font_outline_color", Color(0.05, 0.05, 0.05))
		lb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lb.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(lb)

	# Use the tab edges as the frame endpoints. The active tab opens into the list.
	var region := Control.new()
	region.name = "ShopGoldFrame"
	region.position = Vector2(225,106)
	region.size = Vector2(735,410)
	region.mouse_filter = Control.MOUSE_FILTER_IGNORE
	region.draw.connect(func() -> void:
		var top := float(selected * 136)
		var rim := PackedVector2Array([Vector2(2,top),Vector2(2,2),Vector2(733,2),
			Vector2(733,408),Vector2(2,408),Vector2(2,top+138)])
		region.draw_rect(Rect2(Vector2.ZERO,region.size),Color(0.025,0.02,0.02,0.22))
		region.draw_polyline(rim,Color("987239"),4.0)
		region.draw_polyline(rim,Color("f2d783"),2.0))
	_root.add_child(region)
	var sbar := TextureRect.new()
	sbar.name = "ShopRail"
	sbar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	sbar.texture = _rail_slice("scroll_bar",Rect2(5,5,25,437))
	sbar.position = Vector2(TRACK_X,TRACK_TOP)
	sbar.size = Vector2(22,LIST_HEIGHT)
	sbar.stretch_mode = TextureRect.STRETCH_SCALE
	sbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(sbar)
	var scroll := ScrollContainer.new()
	scroll.position = Vector2(238, LIST_TOP)
	scroll.size = Vector2(690, LIST_HEIGHT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# hide Godot's default grabber -- the original's scrollbar is a pure indicator; the bar stays functional for wheel + the thumb wiring
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_root.add_child(scroll)
	var rows := Control.new()
	rows.custom_minimum_size = Vector2(690, _tab_entries().size() * ROW_STEP)
	scroll.add_child(rows)
	var entries := _tab_entries()
	for i in entries.size():
		var row := _make_row(entries[i], _tab)
		row.position = Vector2(0, i * ROW_STEP)
		rows.add_child(row)
	# added after the ScrollContainer so the thumb never draws under the rows
	var thumb := TextureRect.new()
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.texture = _rail_slice("scroll_controll",Rect2(0,1,23,71))
	thumb.stretch_mode = TextureRect.STRETCH_SCALE
	thumb.size = Vector2(22, 75)
	thumb.mouse_filter = Control.MOUSE_FILTER_STOP
	thumb.gui_input.connect(_on_shop_thumb_input)
	_root.add_child(thumb)
	_shop_scroll = scroll
	_shop_thumb = thumb
	scroll.get_v_scroll_bar().value_changed.connect(_update_shop_thumb)
	# deferred: the bar's limits exist only after the container's deferred sort -- an immediate call reads span 0
	call_deferred("_update_shop_thumb")

func _update_shop_thumb(_value: float = 0.0) -> void:
	## Track the actual visible height of the list.
	if _shop_thumb == null or _shop_scroll == null:
		return
	var vbar := _shop_scroll.get_v_scroll_bar()
	var span := vbar.max_value - vbar.page
	var frac := 0.0 if span <= 0.0 else clampf(vbar.value / span, 0.0, 1.0)
	var track_span := maxf(_shop_list_h - _shop_thumb_h, 1.0)
	_shop_thumb.position = Vector2(_shop_track_x, _shop_list_top + frac * track_span)
	_shop_thumb.visible = span > 0.0

# Capture the list with one finger. Releases elsewhere cannot open a row or
# leave a pressed Button holding focus. Keep native controls for the other UI.
func _route_shop_touch(event: InputEvent) -> bool:
	var list_rect := Rect2(_shop_list_x, _shop_list_top, _shop_list_w, _shop_list_h)
	var track_span := maxf(_shop_list_h - _shop_thumb_h, 1.0)
	if event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION:
		var at: Vector2 = _root.get_global_transform_with_canvas().affine_inverse() * event.position
		# A button outside the list still needs its release if the finger
		# finishes over a row. An unmatched release cannot activate a row.
		if event is InputEventMouseButton and not event.pressed:
			return false
		return _shop_touch >= 0 or list_rect.has_point(at)
	if not (event is InputEventScreenTouch or event is InputEventScreenDrag):
		return false
	var point: Vector2 = _root.get_global_transform_with_canvas().affine_inverse() * event.position
	var vbar := _shop_scroll.get_v_scroll_bar()
	if event is InputEventScreenTouch and event.pressed and not event.canceled:
		if _shop_touch >= 0:
			return true
		if not list_rect.has_point(point):
			return false
		_shop_touch = event.index
		_shop_touch_start = point
		_shop_touch_scroll = _shop_scroll.scroll_vertical
		_shop_touch_thumb = point.x >= (_shop_track_x - 6.0)
		_shop_press_scrolled = false
		_shop_press_active = false
		if _shop_touch_thumb:
			_thumb_grab_dy = point.y - _shop_thumb.position.y
			if _thumb_grab_dy < 0.0 or _thumb_grab_dy > _shop_thumb.size.y:
				_thumb_grab_dy = _shop_thumb.size.y * 0.5
				vbar.value = (point.y - _shop_list_top - _thumb_grab_dy) / track_span * maxf(vbar.max_value-vbar.page,0)
		else:
			# Give immediate desktop-parity press darken/scale feedback on mobile touch down.
			var p_idx := floori((point.y - _shop_list_top + _shop_touch_scroll) / _shop_row_step)
			if _shop_scroll.get_child_count() > 0:
				var rows_node := _shop_scroll.get_child(0)
				if p_idx >= 0 and p_idx < rows_node.get_child_count():
					var rn := rows_node.get_child(p_idx) as Control
					if rn != null:
						_shop_pressed_row = rn
						_press_node_down(rn)
		return true
	if _shop_touch != event.index:
		return false
	var dy := point.y - _shop_touch_start.y
	if absf(dy) >= 10.0:
		_shop_press_scrolled = true
		if _shop_pressed_row != null:
			_press_node_up(_shop_pressed_row, false)
			_shop_pressed_row = null
	if _shop_touch_thumb:
		vbar.value = (point.y - _shop_list_top - _thumb_grab_dy) / track_span * maxf(vbar.max_value-vbar.page,0)
	elif _shop_press_scrolled:
		vbar.value = _shop_touch_scroll - dy
	if event is InputEventScreenTouch:
		_shop_touch = -1
		var tap: bool = not _shop_press_scrolled and not _shop_touch_thumb and not event.canceled and _shop_touch_start.distance_to(point) < 14.0
		_shop_press_scrolled = false
		if _shop_pressed_row != null:
			_press_node_up(_shop_pressed_row, tap)
			_shop_pressed_row = null
		if tap and _shop_scroll.get_rect().has_point(point):
			var idx := floori((_shop_touch_start.y - _shop_list_top + _shop_touch_scroll) / _shop_row_step)
			var entries := _tab_entries()
			if idx >= 0 and idx < entries.size():
				_open_detail(entries[idx],_tab)
	return true

func _on_shop_thumb_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_thumb_dragging = event.pressed
		if event.pressed:
			_thumb_grab_dy = event.position.y  # thumb-local grab point

func _input(event: InputEvent) -> void:
	if loading:
		if not is_open() and not _intro_playing:
			main.track_covered_intro(event)
		get_viewport().set_input_as_handled()
		return
	if is_instance_valid(_shop_trial):
		if event.is_action_pressed("ui_cancel"):
			_dismiss_trial(_shop_trial)
			get_viewport().set_input_as_handled()
		return # Native modal controls own these touches, including drags over the list.
	if is_instance_valid(_selection_notice):
		if event.is_action_pressed("ui_cancel"):
			_dismiss_selection_notice()
			get_viewport().set_input_as_handled()
		return
	if is_instance_valid(_detail):
		return
	if _has_active_modal():
		if event.is_action_pressed("ui_cancel"):
			_dismiss_top_modal()
			get_viewport().set_input_as_handled()
		return
	if state == "troops" and _troops_scroll != null and is_instance_valid(_troops_scroll) and (PauseMenu.is_mobile() or _is_portrait_v2()):
		if _route_troops_touch(event):
			get_viewport().set_input_as_handled()
			return
		if _troops_thumb_dragging and is_instance_valid(_troops_thumb):
			if event is InputEventMouseMotion:
				var le_t: InputEventMouseMotion = _troops_thumb.make_input_local(event)
				var track_h := maxf(_troops_scroll.size.y - _troops_thumb.size.y, 1.0)
				var top_y := _troops_scroll.position.y
				var new_y := _troops_thumb.position.y + le_t.position.y - _troops_thumb_grab_dy
				var vbar_t := _troops_scroll.get_v_scroll_bar()
				var span_t := vbar_t.max_value - vbar_t.page
				if span_t > 0.0:
					vbar_t.value = clampf((new_y - top_y) / track_h, 0.0, 1.0) * span_t
					_troops_scroll_y = int(vbar_t.value)
			elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
				_troops_thumb_dragging = false
			return
	if _shop_scroll != null and PauseMenu.is_mobile() and _route_shop_touch(event):
		get_viewport().set_input_as_handled()
		return
	## global jobs while the shop is open: steer the thumb drag past its own edge, and press-drag page the list (a scrolled release is consumed so plates never mis-fire)
	if _thumb_dragging:
		if event is InputEventMouseMotion:
			var le: InputEventMouseMotion = _shop_thumb.make_input_local(event)
			var root_y: float = _shop_thumb.position.y + le.position.y - _thumb_grab_dy
			var vbar := _shop_scroll.get_v_scroll_bar()
			var span := vbar.max_value - vbar.page
			var track_span := maxf(_shop_list_h - _shop_thumb_h, 1.0)
			if span > 0.0:
				vbar.value = clampf((root_y - _shop_list_top) / track_span, 0.0, 1.0) * span
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT \
				and not event.pressed:
			_thumb_dragging = false
		return
	if _shop_scroll == null:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var le: InputEventMouseButton = _shop_scroll.make_input_local(event)
		if event.pressed:
			_shop_press_active = le.position.x >= 0.0 and le.position.y >= 0.0 \
				and le.position.x <= _shop_scroll.size.x and le.position.y <= _shop_scroll.size.y
			_shop_press_last = le.position
			_shop_press_scrolled = false
		elif _shop_press_active:
			_shop_press_active = false
			if _shop_press_scrolled or _shop_press_last.distance_to(le.position) > 9.0:
				# Let the GUI release capture. Only this gesture is a drag.
				_shop_press_scrolled = true
	elif _shop_press_active and event is InputEventMouseMotion \
			and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		var lm: InputEventMouseMotion = _shop_scroll.make_input_local(event)
		if not _shop_press_scrolled and _shop_press_last.distance_to(lm.position) > 9.0:
			_shop_press_scrolled = true
		if _shop_press_scrolled:
			var vbar := _shop_scroll.get_v_scroll_bar()
			vbar.value -= (lm.position.y - _shop_press_last.y)
			_shop_press_last = lm.position
			get_viewport().set_input_as_handled()

func _set_tab(t: String) -> void:
	main.play_sfx("ui_button_02")
	_tab = t
	_rebuild()

func _tab_entries() -> Array:
	match _tab:
		"ash":
			var entries: Array = ["ash"]
			if GameState.weapon_locked("iron_fist"):
				entries.append("iron_fist")
			elif GameState.weapon_locked("chainsaw"):
				entries.append("chainsaw")
			else:
				# Both melee weapons owned: display whichever weapon is currently equipped so icon & title match.
				var active_mw := GameState.get_active_melee_weapon()
				entries.append(active_mw if active_mw != "" else "chainsaw")
			for s: Dictionary in GameState.get_valid_spells():
				entries.append(str(s["name"]))
			return entries
		"castle":
			var castle: Array = ["necronomicon", "smithy", "inner_wall_archer",
				"catapults", "the_pit"]
			castle.sort_custom(func(a, b): return _unlock_wave(a) < _unlock_wave(b))
			return castle
		_:
			var out: Array = []
			for u: Dictionary in GameState.get_valid_units():
				out.append(str(u["name"]))
			return out

func _row_stat(entry: Dictionary, lvl: int, cat := "", id := "") -> Array:
	## info_text checks FIRST (magic_words carries "50%".."95%" and no damage/health of its own)
	var levels: Array = DB.get_levels(cat, id) if (cat != "" and id != "") else entry.get("level_stat", [])
	if levels.is_empty() or lvl < 1 or lvl > levels.size():
		return ["", 0]
	var st: Dictionary = levels[lvl - 1]
	if st.has("info_text"):
		return ["info", st["info_text"]]
	if st.has("health"):
		return ["heart", int(st["health"])]
	if st.has("damage"):
		return ["sword", int(st["damage"])]
	var ammo: String = str(st.get("ammo", ""))
	if ammo != "":
		var d: Variant = DB.get_stat("ammo", ammo, "damage", lvl)
		if d != null:
			return ["sword", int(d)]
	return ["", 0]

func _info_icon_tex(entry: Dictionary) -> String:
	var uri: String = str(entry.get("info_icon", ""))
	return (uri.rsplit("/", 1)[-1] + ".webp") if uri != "" else "attack_icon.webp"

func _unit_damage(id: String, lvl: int) -> int:
	## weapon dps, else ammo damage, else weapon damage -- negative-damage healers get the heal icon
	var wn: Variant = DB.get_stat("units", id, "weapon", lvl)
	var weapon := str(wn) if wn != null else ""
	if weapon == "" or weapon == "<null>":
		return 0
	var dps: Variant = DB.get_stat("weapons", weapon, "dps", lvl)
	if dps != null:
		return int(dps)
	var ammo: Variant = DB.get_stat("weapons", weapon, "ammo", lvl)
	if ammo != null and str(ammo) != "":
		var ad: Variant = DB.get_stat("ammo", str(ammo), "damage", lvl)
		if ad != null:
			return int(ad)
	var wd: Variant = DB.get_stat("weapons", weapon, "damage", lvl)
	return int(wd) if wd != null else 0

func _price_row(cost: int) -> HBoxContainer:
	## the HBox keeps coin and price centred TOGETHER so they never drift apart
	var box := HBoxContainer.new()
	box.position = Vector2(13, 44)
	box.size = Vector2(104, 32)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 5)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# SIZE_FILL stretched the square coin into an oval -- SHRINK_CENTER keeps the drawn rect 22x22
	var ci := TextureRect.new()
	ci.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ci.texture = _tex(MENU_ART + "coin.webp")
	ci.custom_minimum_size = Vector2(22, 22)
	ci.size = Vector2(22, 22)
	ci.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ci.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ci.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(ci)
	var cl := _bold_label(str(cost), 20 if cost >= 100000 else 25, Color.WHITE)
	cl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(cl)
	return box

func _unlock_wave(id: String) -> int:
	var v: Variant = DB.entry("units", id).get("unlock_wave", 1)
	return int(v) if v != null else 1

func _category_for(id: String) -> String:
	if id == "boomstick" or id == "iron_fist" or id == "chainsaw":
		return "weapons"
	if DB.table("spells").has(id):
		return "spells"
	return "units"

func _cell_icon_uri(entry: Dictionary, id: String) -> String:
	var uri: String = str(entry.get("upgrade_icon_texture", ""))
	if uri == "":
		uri = str(entry.get("icon_texture", id))
	return uri

func _ash_boom_damage(lvl: int) -> int:
	var weapon: String = str(DB.entry("units", "ash").get("secondary_weapon", "boomstick"))
	var ammo: Variant = DB.get_stat("weapons", weapon, "ammo", lvl)
	if ammo != null and str(ammo) != "":
		var d: Variant = DB.get_stat("ammo", str(ammo), "damage", lvl)
		if d != null:
			return int(d)
	var wd: Variant = DB.get_stat("weapons", weapon, "damage", lvl)
	return int(wd) if wd != null else 0

func _make_row(id: String, tab: String, row_w := 690.0) -> Control:
	var row := Control.new()
	row.custom_minimum_size = Vector2(row_w, 119)
	row.size = Vector2(row_w, 119)
	var box := TextureRect.new()
	box.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	box.texture = _tex(MENU_ART + "upgrade_box.webp")
	box.size = Vector2(row_w, 117)
	box.stretch_mode = TextureRect.STRETCH_SCALE
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.modulate.a = 0.80
	row.add_child(box)

	var cat := _category_for(id)
	var is_spell := cat == "spells"
	var is_melee_weapon := cat == "weapons" and id != "boomstick"
	var is_ash := tab == "ash" and id == "ash"
	var is_castle := tab == "castle"
	var entry: Dictionary = DB.entry(cat, id)
	if entry.is_empty():
		return row

	var title: String = str(entry.get("title", id))
	var lvl := GameState.get_type_level(id)
	if is_castle:
		# unbought castle upgrades sit at level 0 (leveled separately from the lock)
		lvl = GameState.get_castle_level(id)
	var locked := false
	var unlock := 0
	if tab == "troops" or is_castle or is_spell:
		unlock = int(entry.get("unlock_wave", 1))
		locked = GameState.current_wave < unlock

	var icon := _entry_icon(_cell_icon_uri(entry, id), Vector2(102, 102))
	icon.position = Vector2(11, 8)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)

	_shop_line(row,title,6,32)
	if locked:
		icon.texture = _tex(MENU_ART + "locked_icon.webp")
		_shop_line(row,L10n.t("Unlocked At Wave %d") % unlock,56,23,true,Color("dddddd"))
		_preview_button(row, id, tab)
		return row

	var iron_cost: Variant = entry.get("iron_cost", null)
	if iron_cost != null:
		IronCost.new(icon,int(iron_cost))

	var levels: Array = DB.get_levels(cat, id)
	var next := lvl + 1
	if is_ash:
		# boomstick upgrades level ASH — costs and the cap live in ash's table
		levels = DB.get_levels("units", "ash")
		next = int(GameState.get_type_level("ash")) + 1

	# heart / sword stat next to the icon
	if is_ash:
		# Ash cell: one stat per line at Ash's level; value labels x=134 = deliberate +4 px off the original's 130 (R10-06)
		var ash_lvl := int(GameState.get_type_level("ash"))
		var ash_stats: Array = [["boomstick_icon.webp", str(_ash_boom_damage(ash_lvl))]]
		var active_mw := GameState.get_active_melee_weapon()
		if active_mw != "":
			var md: Variant = DB.get_stat("weapons", active_mw, "damage", ash_lvl)
			ash_stats.append([active_mw + "_icon.webp", str(int(md) if md != null else 0)])
		var hp: Variant = DB.get_stat("units", "ash", "health", ash_lvl)
		ash_stats.append(["health_icon.webp", str(int(hp) if hp != null else 0)])
		for li in ash_stats.size():
			var icon_file := str(ash_stats[li][0])
			var si := TextureRect.new()
			si.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			si.texture = _tex(MENU_ART + icon_file)
			si.position = Vector2(118, 12 + li * 30)
			si.size = Vector2(26, 26)
			si.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			si.mouse_filter = Control.MOUSE_FILTER_IGNORE
			row.add_child(si)
			if GameState.dlc_upgrades_unlocked() and ash_lvl >= 10 and icon_file in ["boomstick_icon.webp", "chainsaw_icon.webp", "iron_fist_icon.webp"]:
				_add_frost_badge(si, 14.0)
			var s_txt := str(ash_stats[li][1])
			var sv := _bold_label(s_txt, 17 if s_txt.length() >= 6 else 22, Color.WHITE)
			sv.position = Vector2(148, (15 if s_txt.length() >= 6 else 12) + li * 30)  # R10-06 nudge (see above)
			sv.size = Vector2(92, 26)
			sv.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			row.add_child(sv)
	elif tab == "troops":
		# attack (heal icon for healers) over health beside the icon; labels x=134 = R10-06 nudge (see Ash note)
		# DLC Wiseman (max summons), Arthur (damage reflect %), and Henry (lifesteal %) unlock visual row at Lv 10+.
		var dmg := _unit_damage(id, maxi(lvl, 1))
		var has_weapon: bool = str(DB.entry("units", id).get("weapon", "")) != ""
		var third_icon := ""
		var third_val := ""
		var third_icon_name := ""
		var third_val_name := ""
		var third_col := Color("ffe27a")
		if GameState.dlc_upgrades_unlocked() and lvl >= 10:
			if id == "wiseman":
				third_icon = "wiseman_cap_icon.webp"
				third_val = str(GameState.max_alive_for_unit("wiseman"))
				third_icon_name = "WisemanCapIcon"
				third_val_name = "WisemanCapValue"
			elif id == "arthur":
				third_icon = "reflect_icon.webp"
				var ref_pct := GameState.arthur_reflect_pct(maxi(lvl, 1))
				third_val = "%d%%" % int(round(ref_pct * 100.0))
				third_icon_name = "ArthurReflectIcon"
				third_val_name = "ArthurReflectValue"
				third_col = Color("ffd86b") if ref_pct > 0.0 else Color("cfc7ba")
			elif id == "henry" and GameState.FEATURE_HENRY_LIFESTEAL:
				third_icon = "lifesteal_icon.webp"
				third_val = "%d%%" % int(round(GameState.henry_lifesteal_pct(maxi(lvl, 1)) * 100.0))
				third_icon_name = "HenryLifestealIcon"
				third_val_name = "HenryLifestealValue"
				third_col = Color("ff7a7a") if GameState.henry_lifesteal_pct(maxi(lvl, 1)) > 0.0 else Color("cfc7ba")
			elif id == "armored_guard":
				third_icon = "dr_icon.webp"
				var dr_pct := GameState.armored_guard_dr_pct(maxi(lvl, 1))
				third_val = "%d%%" % int(round(dr_pct * 100.0))
				third_icon_name = "ArmoredGuardDRIcon"
				third_val_name = "ArmoredGuardDRValue"
				third_col = Color("8cd4ff") if dr_pct > 0.0 else Color("cfc7ba")
			elif id == "swordsman":
				third_icon = "dr_icon.webp"
				var dr_pct := GameState.swordsman_dr_pct(maxi(lvl, 1))
				third_val = "%d%%" % int(round(dr_pct * 100.0))
				third_icon_name = "SwordsmanDRIcon"
				third_val_name = "SwordsmanDRValue"
				third_col = Color("8cd4ff") if dr_pct > 0.0 else Color("cfc7ba")
			elif id in ["spearman", "horseman"] and GameState.FEATURE_DLC_VULNERABILITY:
				third_icon = "vuln_icon.webp"
				var v_pct := GameState.unit_vuln_pct(id, maxi(lvl, 1))
				third_val = _fmt_pct(v_pct * 100.0, "+")
				third_icon_name = "TroopVulnIcon"
				third_val_name = "TroopVulnValue"
				third_col = Color("ff9e52") if v_pct > 0.0 else Color("cfc7ba")
		var has_third := third_icon != ""
		var is_dlc_helper := (GameState.dlc_upgrades_unlocked() and id in ["swordboy", "torchboy"])
		if has_weapon:
			var ai2 := TextureRect.new()
			ai2.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			ai2.texture = _tex(MENU_ART + ("heal_icon.webp" if dmg < 0 else "attack_icon.webp"))
			ai2.position = Vector2(118, 12 if has_third else 20)
			ai2.size = Vector2(26, 26)
			ai2.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			ai2.mouse_filter = Control.MOUSE_FILTER_IGNORE
			row.add_child(ai2)
			var a_txt := str(absi(dmg))
			if is_dlc_helper:
				var hpct := GameState.swordboy_bonus_pct(maxi(lvl, 1)) if id == "swordboy" else GameState.torchboy_bonus_pct(maxi(lvl, 1))
				a_txt = "+%d%%" % int(round(hpct * 100.0))
			var av2 := _bold_label(a_txt, 17 if a_txt.length() >= 6 else 22, Color("ffe27a") if is_dlc_helper else Color.WHITE)
			av2.position = Vector2(148, (15 if a_txt.length() >= 6 else 12) if has_third else (23 if a_txt.length() >= 6 else 20))  # R10-06 nudge (see Ash note)
			av2.size = Vector2(92, 26)
			av2.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			row.add_child(av2)
		var hp2: Variant = DB.get_stat("units", id, "health", maxi(lvl, 1))
		if hp2 != null:
			var hi2 := TextureRect.new()
			hi2.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			hi2.texture = _tex(MENU_ART + "health_icon.webp")
			hi2.position = Vector2(118, 42 if has_third else (58 if has_weapon else 38))
			hi2.size = Vector2(26, 26)
			hi2.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			hi2.mouse_filter = Control.MOUSE_FILTER_IGNORE
			row.add_child(hi2)
			var h_txt := str(int(hp2))
			var hv2 := _bold_label(h_txt, 17 if h_txt.length() >= 6 else 22, Color.WHITE)
			var hy_base := 42 if has_third else (58 if has_weapon else 38)
			hv2.position = Vector2(148, hy_base + (3 if h_txt.length() >= 6 else 0))  # R10-06 nudge
			hv2.size = Vector2(92, 26)
			hv2.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			row.add_child(hv2)
		if has_third:
			var wi := TextureRect.new()
			wi.name = third_icon_name
			wi.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			wi.texture = _tex(MENU_ART + third_icon)
			wi.position = Vector2(118, 72)
			wi.size = Vector2(26, 26)
			wi.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			wi.mouse_filter = Control.MOUSE_FILTER_IGNORE
			row.add_child(wi)
			var wv := _bold_label(third_val, 22, third_col)
			wv.name = third_val_name
			wv.position = Vector2(148, 72)
			wv.size = Vector2(92, 26)
			wv.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			row.add_child(wv)
	else:
		# single-stat rows: info_text as info art; melee weapons scale with Ash's level; castle `weapon` rows show damage at max(level, 1); the_pit has no weapon -> no attack row
		var stat_lvl := lvl
		if is_melee_weapon:
			stat_lvl = clampi(int(GameState.get_type_level("ash")), 1, maxi(levels.size(), 1))
		var stat := _row_stat(entry, stat_lvl, cat, id)
		if is_castle and str(entry.get("weapon", "")) != "":
			stat = ["sword", _unit_damage(id, maxi(lvl, 1))]
		var mw_heal_v: Variant = DB.get_stat(cat, id, "ally_heal_percent", stat_lvl) if id == "magic_words" else null
		var mw_heal_pct := int(round(float(mw_heal_v) * 100.0)) if mw_heal_v != null else 0
		var sub_icon := ""
		var sub_val := ""
		var sub_col := Color("adffad")
		var sub_icon_name := ""
		var sub_val_name := ""
		if mw_heal_pct > 0:
			sub_icon = "heal_icon.webp"
			sub_val = "+%d%%" % mw_heal_pct
			sub_col = Color("adffad")
		elif GameState.dlc_upgrades_unlocked():
			if id == "super_boomstick_blast" and GameState.FEATURE_DLC_BOOMSTICK_FREEZE and stat_lvl >= 10:
				var fsec := GameState.super_boomstick_freeze_sec(stat_lvl)
				sub_icon = "frost_icon.webp"
				sub_val = _fmt_sec(fsec)
				sub_col = Color("8be4ff") if fsec > 0.0 else Color("cfc7ba")
				sub_icon_name = "BoomstickFrostIcon"
				sub_val_name = "BoomstickFrostValue"
			elif id == "vortex" and GameState.FEATURE_DLC_VORTEX_PULL and stat_lvl >= 10:
				var psec := GameState.vortex_pull_sec(stat_lvl)
				sub_icon = "vortex_pull_icon.webp"
				sub_val = _fmt_sec(psec)
				sub_col = Color("d89eff") if psec > 0.0 else Color("cfc7ba")
				sub_icon_name = "VortexPullIcon"
				sub_val_name = "VortexPullValue"
			elif id == "arrow_volley" and GameState.FEATURE_DLC_VULNERABILITY and stat_lvl >= 10:
				var avp := GameState.arrow_volley_vuln_pct(stat_lvl)
				sub_icon = "vuln_icon.webp"
				sub_val = "+%d%%" % int(round(avp * 100.0))
				sub_col = Color("ff9e52") if avp > 0.0 else Color("cfc7ba")
				sub_icon_name = "ArrowVolleyVulnIcon"
				sub_val_name = "ArrowVolleyVulnValue"
			elif id == "inner_wall_archer" and GameState.FEATURE_DLC_TOWER_SLOW and stat_lvl >= 8:
				var wsp := GameState.wall_archer_slow_pct(stat_lvl)
				sub_icon = "frost_icon.webp"
				sub_val = _fmt_pct(wsp * 100.0, "-")
				sub_col = Color("8be4ff") if wsp > 0.0 else Color("cfc7ba")
				sub_icon_name = "WallArcherFrostIcon"
				sub_val_name = "WallArcherFrostValue"
			elif id == "deathcoaster_spell" and GameState.FEATURE_DLC_DEATHCOASTER_DRIVE_SLOW and stat_lvl >= 5:
				var dcp := GameState.deathcoaster_slow_pct(stat_lvl)
				sub_icon = "frost_icon.webp"
				sub_val = "-%d%%" % int(round(dcp * 100.0))
				sub_col = Color("8be4ff") if dcp > 0.0 else Color("cfc7ba")
				sub_icon_name = "DeathcoasterFrostIcon"
				sub_val_name = "DeathcoasterFrostValue"
			elif id == "catapults_spell" and GameState.FEATURE_DLC_CATAPULT_BURN and stat_lvl >= 10:
				var cbd := GameState.catapult_burn_dps(stat_lvl)
				sub_icon = "burn_ground_icon.webp"
				sub_val = "%d/s" % int(round(cbd))
				sub_col = Color("ff9e4a") if cbd > 0.0 else Color("cfc7ba")
				sub_icon_name = "CatapultBurnIcon"
				sub_val_name = "CatapultBurnValue"
		if stat[0] != "":
			var tex2 := "attack_icon.webp"
			if stat[0] == "heart":
				tex2 = "health_icon.webp"
			elif stat[0] == "info":
				tex2 = _info_icon_tex(entry)
			var row_y := 20 if sub_icon != "" else 38
			var si2 := TextureRect.new()
			si2.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			si2.texture = _tex(MENU_ART + tex2)
			si2.position = Vector2(118, row_y)
			si2.size = Vector2(26, 26)
			si2.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			si2.mouse_filter = Control.MOUSE_FILTER_IGNORE
			row.add_child(si2)
			var txt2: String = str(stat[1])
			if stat[1] is float and is_equal_approx(stat[1],roundf(stat[1])):
				txt2 = str(int(stat[1]))
			if stat[0] == "sword":
				txt2 = str(absi(int(stat[1])))  # healers show |damage|
			var sv2 := _bold_label(txt2, 17 if txt2.length() >= 6 else 22, Color.WHITE)
			sv2.position = Vector2(148, row_y + (3 if txt2.length() >= 6 else 0))  # R10-06 nudge (see Ash note)
			sv2.size = Vector2(92, 26)
			sv2.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			row.add_child(sv2)
			if sub_icon != "":
				var mhi := TextureRect.new()
				if sub_icon_name != "":
					mhi.name = sub_icon_name
				mhi.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				mhi.texture = _tex(MENU_ART + sub_icon)
				mhi.position = Vector2(118, 58)
				mhi.size = Vector2(26, 26)
				mhi.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				mhi.mouse_filter = Control.MOUSE_FILTER_IGNORE
				row.add_child(mhi)
				var mhv := _bold_label(sub_val, 22, sub_col)
				if sub_val_name != "":
					mhv.name = sub_val_name
				mhv.position = Vector2(148, 58)
				mhv.size = Vector2(92, 26)
				mhv.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
				row.add_child(mhv)


	var melee_switchable := is_melee_weapon and not GameState.weapon_locked("chainsaw")
	# an unbought castle upgrade (level 0) shows NO level label
	if not (is_castle and lvl < 1):
		if is_melee_weapon:
			if melee_switchable:
				_shop_line(row,"EQUIPPED",56,26,true,Color("adffad"))
			elif id == "chainsaw":
				_shop_line(row,"Replaces Iron Fist",56,29,true)
			else:
				_shop_line(row,"- Weapon -",56,26,true)
		elif next > levels.size():
			_shop_line(row,"MAX",56,30)
		else:
			_shop_level(row,lvl)

	# Full-row click target: tapping anywhere on the upgrade card opens its detail modal.
	var row_btn := Button.new()
	row_btn.flat = true
	row_btn.modulate = Color(1, 1, 1, 0.0)
	row_btn.position = Vector2.ZERO
	row_btn.size = Vector2(row_w, 119)
	row_btn.mouse_filter = Control.MOUSE_FILTER_PASS
	_bind_press_tint(row_btn, row)
	row_btn.pressed.connect(_open_detail.bind(id, tab))
	row.add_child(row_btn)

	var btn_x := row_w - 144.0
	# melee weapons buy with the weapon table's top-level `cost` (not a level) -- once Chainsaw is owned, allow switching freely between Chainsaw and Iron Fist
	if is_melee_weapon:
		if melee_switchable:
			var using_saw := GameState.get_active_melee_weapon() == "chainsaw"
			var wb := _plate_btn("upgrade_button_blank", MENU_ART, Vector2(130, 94))
			wb.position = Vector2(btn_x, 13)
			var wl := _mk_label("USE FIST" if using_saw else "USE SAW", 15, Color(1.0, 0.92, 0.55))
			wl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			wl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			wl.position = Vector2(4, 14)
			wl.size = Vector2(122, 56)
			wl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			wb.add_child(wl)
			wb.mouse_filter = Control.MOUSE_FILTER_PASS
			wb.pressed.connect(_open_detail.bind(id, tab))
			row.add_child(wb)
			return row
		var wcost := int(entry.get("cost", 0))
		var wb := _plate_btn("upgrade_button_blank", MENU_ART, Vector2(130, 94))
		wb.position = Vector2(btn_x, 13)
		var wl := _bold_label("BUY", 24, Color.WHITE)
		wl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		wl.position = Vector2(0, 12)
		wl.size = Vector2(130, 26)
		wl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		wb.add_child(wl)
		wb.add_child(_price_row(wcost))
		wb.mouse_filter = Control.MOUSE_FILTER_PASS
		wb.pressed.connect(_open_detail.bind(id, tab))
		row.add_child(wb)
		return row

	# BUY while castle level 0, UPGRADE after, none at the cap; full-row button above covers all areas
	if next <= levels.size():
		var cost := int(levels[next - 1].get("cost", 0))
		var buy := _plate_btn("upgrade_button_blank", MENU_ART, Vector2(130, 94))
		buy.position = Vector2(btn_x, 13)
		var bl := _bold_label("BUY" if lvl < 1 else "UPGRADE", 16 if L10n.index == 0 else 18, Color.WHITE)
		bl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		bl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		bl.position = Vector2(8, 16)
		bl.size = Vector2(114, 24)
		bl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		buy.add_child(bl)
		buy.add_child(_price_row(cost))
		buy.mouse_filter = Control.MOUSE_FILTER_PASS
		buy.pressed.connect(_open_detail.bind(id, tab))
		row.add_child(buy)

	return row

func _detail_subtitle(entry: Dictionary, id: String, tab: String, cat: String) -> String:
	## the locale renders the subtitle dash-wrapped ("- Skill -"); the original never says "Unit"
	if cat == "spells":
		return "- Skill -"
	if cat == "weapons":
		return "- Weapon -"
	var fallback := "Castle Upgrade" if tab == "castle" else "Troop"
	return "- %s -" % L10n.t(str(entry.get("unit_type", fallback)))

func _add_frost_badge(parent_icon: Control, badge_px: float) -> void:
	## Overlay a small vintage snowflake in the bottom-right corner of Ash's weapon icons at DLC Lv 10+.
	var badge := TextureRect.new()
	badge.name = "FrostBadge"
	badge.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	badge.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	badge.texture = _tex(MENU_ART + "frost_icon.webp")
	badge.size = Vector2(badge_px, badge_px)
	badge.position = Vector2(parent_icon.size.x - badge_px + 2.0, parent_icon.size.y - badge_px + 2.0)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent_icon.add_child(badge)

static func _fmt_sec(sec: float) -> String:
	if absf(sec - roundf(sec)) < 0.005:
		return "%ds" % int(roundf(sec))
	if absf(sec * 10.0 - roundf(sec * 10.0)) < 0.01:
		return "%.1fs" % sec
	return "%.2fs" % sec

static func _fmt_pct(pct_val: float, prefix := "") -> String:
	if absf(pct_val - roundf(pct_val)) < 0.01:
		return "%s%d%%" % [prefix, int(roundf(pct_val))]
	return "%s%.1f%%" % [prefix, pct_val]

func _detail_rows(entry: Dictionary, id: String, lvl: int, show_hero_dlc := true, show_troop_cdr := false) -> Array:
	## stat rows top->bottom: info_text alone, else damage (heal icon + |value| for healers) -> ash-only melee weapon -> health
	var rows: Array = []
	var cat := _category_for(id)
	var levels: Array = DB.get_levels(cat, id)
	var st: Dictionary = {}
	if lvl >= 1 and lvl <= levels.size():
		st = levels[lvl - 1]
	if st.has("info_text"):
		rows.append([_info_icon_tex(entry), str(st["info_text"])])
		if id == "magic_words" and st.has("ally_heal_percent"):
			var hpct := int(round(float(st["ally_heal_percent"]) * 100.0))
			if hpct > 0 or lvl >= 11:
				rows.append(["heal_icon.webp", "+%d%%" % hpct])
		elif id == "super_boomstick_blast" and GameState.dlc_upgrades_unlocked() and GameState.FEATURE_DLC_BOOMSTICK_FREEZE and show_hero_dlc:
			rows.append(["frost_icon.webp", _fmt_sec(GameState.super_boomstick_freeze_sec(lvl))])
		return rows
	var is_ash := id == "ash"
	var dmg: Variant = null
	if is_ash:
		dmg = _ash_boom_damage(lvl)
		rows.append(["boomstick_icon.webp", absi(int(dmg))])
	elif GameState.dlc_upgrades_unlocked() and id in ["swordboy", "torchboy"]:
		var bpct := GameState.swordboy_bonus_pct(lvl) if id == "swordboy" else GameState.torchboy_bonus_pct(lvl)
		rows.append(["attack_icon.webp", "+%d%%" % int(round(bpct * 100.0))])
	else:
		var wv: Variant = DB.get_stat(cat, id, "weapon", lvl)
		var weapon := str(wv) if wv != null else ""
		dmg = st.get("damage", null)
		if dmg == null and weapon != "" and weapon != "<null>":
			dmg = DB.get_stat("weapons", weapon, "dps", lvl)
			if dmg == null:
				var am: Variant = DB.get_stat("weapons", weapon, "ammo", lvl)
				if am != null and str(am) != "":
					dmg = DB.get_stat("ammo", str(am), "damage", lvl)
			if dmg == null:
				dmg = DB.get_stat("weapons", weapon, "damage", lvl)
		if dmg == null:
			var am2: Variant = DB.get_stat(cat, id, "ammo", lvl)
			if am2 != null and str(am2) != "":
				dmg = DB.get_stat("ammo", str(am2), "damage", lvl)
		if dmg != null:
			rows.append(["heal_icon.webp" if int(dmg) < 0 else "attack_icon.webp",
				absi(int(dmg))])
	# the ACTIVE melee weapon -- reflects Chainsaw / Iron Fist switch immediately; damage stat, not dps
	if is_ash:
		var mw := GameState.get_active_melee_weapon()
		if mw != "":
			var md: Variant = DB.get_stat("weapons", mw, "damage", lvl)
			if md != null:
				rows.append([mw + "_icon.webp", int(md)])
	var hp: Variant = DB.get_stat(cat, id, "health", lvl)
	if hp != null:
		rows.append(["health_icon.webp", int(hp)])
	if GameState.dlc_upgrades_unlocked() and show_hero_dlc:
		if id == "ash":
			rows.append(["frost_icon.webp", "-%d%%" % int(round(GameState.ash_slow_pct(lvl) * 100.0))])
		elif id == "wiseman":
			rows.append(["wiseman_cap_icon.webp", GameState.max_alive_for_unit("wiseman", lvl)])
		elif id == "arthur":
			rows.append(["reflect_icon.webp", "%d%%" % int(round(GameState.arthur_reflect_pct(lvl) * 100.0))])
		elif id == "henry" and GameState.FEATURE_HENRY_LIFESTEAL:
			rows.append(["lifesteal_icon.webp", "%d%%" % int(round(GameState.henry_lifesteal_pct(lvl) * 100.0))])
		elif id == "armored_guard":
			rows.append(["dr_icon.webp", "%d%%" % int(round(GameState.armored_guard_dr_pct(lvl) * 100.0))])
		elif id == "swordsman":
			rows.append(["dr_icon.webp", "%d%%" % int(round(GameState.swordsman_dr_pct(lvl) * 100.0))])
		elif id in ["spearman", "horseman"] and GameState.FEATURE_DLC_VULNERABILITY:
			rows.append(["vuln_icon.webp", _fmt_pct(GameState.unit_vuln_pct(id, lvl) * 100.0, "+")])
		elif id == "vortex" and GameState.FEATURE_DLC_VORTEX_PULL:
			rows.append(["vortex_pull_icon.webp", _fmt_sec(GameState.vortex_pull_sec(lvl))])
		elif id == "arrow_volley" and GameState.FEATURE_DLC_VULNERABILITY:
			rows.append(["vuln_icon.webp", "+%d%%" % int(round(GameState.arrow_volley_vuln_pct(lvl) * 100.0))])
		elif id == "inner_wall_archer" and GameState.FEATURE_DLC_TOWER_SLOW:
			rows.append(["frost_icon.webp", _fmt_pct(GameState.wall_archer_slow_pct(lvl) * 100.0, "-")])
		elif id == "deathcoaster_spell" and GameState.FEATURE_DLC_DEATHCOASTER_DRIVE_SLOW:
			rows.append(["frost_icon.webp", "-%d%%" % int(round(GameState.deathcoaster_slow_pct(lvl) * 100.0))])
		elif id == "catapults_spell" and GameState.FEATURE_DLC_CATAPULT_BURN:
			rows.append(["burn_ground_icon.webp", "%d/s" % int(round(GameState.catapult_burn_dps(lvl)))])
	if GameState.dlc_upgrades_unlocked() and GameState.FEATURE_DLC_TROOP_CDR and show_troop_cdr and id in GameState.TROOP_CDR_UNITS:
		rows.append(["hourglass_icon.webp", "-%d%%" % int(round(GameState.troop_cooldown_reduction_pct(id, lvl) * 100.0))])
	return rows

func _dlc_desc_line(id: String, lvl: int) -> String:
	## Concise current-level DLC line ("DLC: ...") without redundant cap/range spoilers.
	## DLC upgrade bonuses unlock after Wave 50; hero/guard DLC skills stay hidden until Lv 10+.
	if not GameState.dlc_upgrades_unlocked():
		return ""
	var l := maxi(lvl, 1)
	match id:
		"torchboy":
			return L10n.t("DLC: +%d%% Archer Attack Bonus") % int(round(GameState.torchboy_bonus_pct(l) * 100.0))
		"swordboy":
			return L10n.t("DLC: +%d%% Peasant Attack Bonus") % int(round(GameState.swordboy_bonus_pct(l) * 100.0))
		"wiseman":
			if l < 10:
				return ""
			return L10n.t("DLC: Max %d Active, 12s Cooldown") % GameState.max_alive_for_unit("wiseman", l)
		"arthur":
			if l < 10:
				return ""
			return L10n.t("DLC: %d%% Damage Reflect") % int(round(GameState.arthur_reflect_pct(l) * 100.0))
		"henry":
			if l < 10:
				return ""
			if GameState.FEATURE_HENRY_LIFESTEAL:
				return L10n.t("DLC: %d%% Lifesteal") % int(round(GameState.henry_lifesteal_pct(l) * 100.0))
		"armored_guard", "swordsman":
			if l < 10:
				return ""
			var dr_i := int(round(GameState.unit_dr_pct(id, l) * 100.0))
			if GameState.FEATURE_DLC_TROOP_CDR:
				var cdr_i := int(round(GameState.troop_cooldown_reduction_pct(id, l) * 100.0))
				return L10n.t("DLC: %d%% Damage Reduction, -%d%% Cooldown") % [dr_i, cdr_i]
			return L10n.t("DLC: %d%% Damage Reduction") % dr_i
		"peasant", "archer":
			if not GameState.FEATURE_DLC_TROOP_CDR:
				return ""
			var vmin := DB.get_vanilla_level_count("units", id)
			if l < vmin:
				return ""
			return L10n.t("DLC: -%d%% Cooldown") % int(round(GameState.troop_cooldown_reduction_pct(id, l) * 100.0))
		"spearman", "horseman":
			if l < 10:
				return ""
			var vp_str := _fmt_pct(GameState.unit_vuln_pct(id, l) * 100.0, "+")
			if GameState.FEATURE_DLC_VULNERABILITY and GameState.FEATURE_DLC_TROOP_CDR:
				var cdr_i2 := int(round(GameState.troop_cooldown_reduction_pct(id, l) * 100.0))
				return L10n.t("DLC: %s Vulnerability, -%d%% Cooldown") % [vp_str, cdr_i2]
			elif GameState.FEATURE_DLC_VULNERABILITY:
				return L10n.t("DLC: %s Enemy Vulnerability") % vp_str
			elif GameState.FEATURE_DLC_TROOP_CDR:
				return L10n.t("DLC: -%d%% Cooldown") % int(round(GameState.troop_cooldown_reduction_pct(id, l) * 100.0))
		"ash":
			if l < 10:
				return ""
			return L10n.t("DLC: Reduce enemy move and attack speed by %d%%") % int(round(GameState.ash_slow_pct(l) * 100.0))
		"super_boomstick_blast":
			if not GameState.FEATURE_DLC_BOOMSTICK_FREEZE or l < 10:
				return ""
			return L10n.t("DLC: Freezes enemies %s (Bosses: -50%% dmg/atk spd)") % _fmt_sec(GameState.super_boomstick_freeze_sec(l))
		"vortex":
			if not GameState.FEATURE_DLC_VORTEX_PULL or l < 10:
				return ""
			return L10n.t("DLC: Pulls enemies together for %s") % _fmt_sec(GameState.vortex_pull_sec(l))
		"arrow_volley":
			if not GameState.FEATURE_DLC_VULNERABILITY or l < 10:
				return ""
			return L10n.t("DLC: +%d%% Enemy Vulnerability for 5s") % int(round(GameState.arrow_volley_vuln_pct(l) * 100.0))
		"inner_wall_archer":
			if not GameState.FEATURE_DLC_TOWER_SLOW or l < 8:
				return ""
			return L10n.t("DLC: %s Enemy Move & Attack Speed (non-stacking)") % _fmt_pct(GameState.wall_archer_slow_pct(l) * 100.0, "-")
		"deathcoaster_spell":
			if not GameState.FEATURE_DLC_DEATHCOASTER_DRIVE_SLOW or l < 5:
				return ""
			return L10n.t("DLC: Drive-through and slows remaining enemies -%d%% (10s)") % int(round(GameState.deathcoaster_slow_pct(l) * 100.0))
		"catapults_spell":
			if not GameState.FEATURE_DLC_CATAPULT_BURN or l < 10:
				return ""
			return L10n.t("DLC: Scorches ground, burning passing enemies %d/s (%s)") % [int(round(GameState.catapult_burn_dps(l))), _fmt_sec(GameState.catapult_burn_duration(l))]
		"magic_words":
			var sum_lvl := 10 + (l - 10) * 2 if l >= 11 else l
			var hp_v: Variant = DB.get_stat("spells", "magic_words", "ally_heal_percent", l)
			var hp_pct := int(round(float(hp_v) * 100.0)) if hp_v != null else 0
			if l >= 11:
				if hp_pct > 0:
					return L10n.t("DLC: Summons Lv %d Allies, Heals +%d%%") % [sum_lvl, hp_pct]
				return L10n.t("DLC: Summons Lv %d Allies") % sum_lvl
			return L10n.t("DLC: Heals Allies +%d%%") % hp_pct
		"smithy":
			var caps := DB.iron_level_caps()
			var slvl := clampi(l, 1, maxi(caps.size(), 1))
			var cap_val := int(caps[slvl - 1]) if slvl - 1 < caps.size() else 50
			return L10n.t("DLC: Starts at L%d (%d Iron Cap)") % [slvl, cap_val]
	return ""

func _fit_detail_copy(label: Label, box: Rect2, px: int) -> void:
	label.position = box.position
	label.size = box.size
	# Respect explicit line breaks and the locale's actual glyph widths.
	for size_px in range(px,11,-1):
		label.add_theme_font_size_override("font_size",size_px)
		var h := label.get_line_count() * (label.get_line_height() + label.get_theme_constant("line_spacing"))
		if h + 4 <= box.size.y:
			break

func _open_detail(id: String, tab: String) -> void:
	if state == "upgrades" and _shop_press_scrolled:
		return
	main.play_sfx("ui_button_02")
	_detail_id = id
	_detail_tab = tab
	_detail_busy = false
	_close_detail()
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.0)
	dim.z_index = Z_MODAL
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(dim)
	# Overscan in frame coordinates keeps the dimmer continuous through the safe insets (including tall 19.5:9 portrait).
	var margin := Vector2(960, 960)
	dim.position = -margin
	dim.size = Vector2(2880, 2560)
	_detail = dim

	var card := TextureRect.new()
	card.name = "DetailCard"
	card.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	card.texture = _tex("res://assets/ui/hud/selection_box.webp")
	# expand/stretch BEFORE size or the 648x569 texture minimum clamps the assignment
	card.stretch_mode = TextureRect.STRETCH_SCALE
	card.position = margin + Vector2(200, 64)
	card.size = Vector2(560, 482)
	card.pivot_offset = card.size * 0.5
	card.scale = Vector2(0.08, 0.08)
	dim.add_child(card)
	var detail_sc := Vector2.ONE * 1.46 if _is_portrait_v2() else Vector2.ONE
	var pop_tw := _card_motion(card, true, 0.22, detail_sc)
	pop_tw.parallel().tween_property(dim, "color:a", 0.74, 0.14)

	var cat := _category_for(id)
	var entry: Dictionary = DB.entry(cat, id)
	if entry.is_empty():
		return
	var title: String = str(entry.get("title", id))

	var icon := _entry_icon(_cell_icon_uri(entry, id), Vector2(88, 88))
	icon.position = Vector2(29, 52)
	card.add_child(icon)

	var iron_cost: Variant = entry.get("iron_cost", null)
	if iron_cost != null:
		IronCost.new(icon,int(iron_cost))

	var title_label := _shop_text(card,title,Rect2(122,37,316,62),36,Color.WHITE)
	var title_font := title_label.get_theme_font("font")
	for px in range(36,11,-1):
		var w := title_font.get_string_size(title_label.text,HORIZONTAL_ALIGNMENT_LEFT,-1,px).x
		if w <= 404:
			title_label.position.x = 122
			title_label.size.x = minf(532-title_label.position.x,maxf(316,w+6))
			title_label.add_theme_font_size_override("font_size",px)
			break
	_shop_text(card,_detail_subtitle(entry,id,tab,cat),Rect2(110,97,340,35),23,Color.WHITE)

	var lvl := GameState.get_type_level(id) if id != "boomstick" else 1
	if tab == "castle":
		lvl = GameState.get_castle_level(id)  # unbought upgrades sit at 0
	var levels: Array = DB.get_levels(cat, id)
	var unlock := int(entry.get("unlock_wave", 1))
	var locked := GameState.current_wave < unlock
	if locked:
		lvl = 1
	var has_stats := false
	var dense_stats := false
	if not locked and cat != "weapons" and lvl >= 1 \
			and lvl + 1 <= levels.size():
		has_stats = true
		var show_hero_dlc := lvl >= (5 if id == "deathcoaster_spell" else (8 if id == "inner_wall_archer" else 10))
		var show_troop_cdr := cat == "units" and id in GameState.TROOP_CDR_UNITS and lvl >= DB.get_vanilla_level_count("units", id)
		var cur_rows := _detail_rows(entry, id, lvl, show_hero_dlc, show_troop_cdr)
		var nxt_rows := _detail_rows(entry, id, lvl + 1, show_hero_dlc, show_troop_cdr)
		if id == "magic_words" and cur_rows.size() == 1 and nxt_rows.size() == 2 and nxt_rows[1][1] == "+0%":
			# Comparing Lv 10 -> Lv 11: keep clean 95% -> 100% single-row view until Lv 11 -> Lv 12 introduces heal %
			nxt_rows.resize(1)
		dense_stats = cur_rows.size() >= 4
		var hdr_y := 136 if dense_stats else 143
		var hdr_h := 38 if dense_stats else 46
		var hdr_px := 27 if dense_stats else 29
		var row_y0 := 178 if dense_stats else 193
		var row_step := 33 if dense_stats else 39
		var row_h := 30 if dense_stats else 34
		var val_px := 23 if dense_stats else 26
		var ico_sz := 28 if dense_stats else 32
		var col_colors := [Color.WHITE, Color(0, 1, 0)]  # next level pure green (:279)
		var col_rows := [cur_rows, nxt_rows]
		for ci in 2:
			var lv2 := _serif(L10n.t("Lvl %d") % (lvl + ci), hdr_px, col_colors[ci])
			lv2.position = Vector2(128 + ci * 180, hdr_y)
			lv2.size = Vector2(124, hdr_h)
			lv2.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			lv2.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			card.add_child(lv2)
			for ri in col_rows[ci].size():
				var row: Array = col_rows[ci][ri]
				var vv := _bold_label(str(row[1]), val_px, col_colors[ci])
				vv.position = Vector2(128 + ci * 180, row_y0 + row_step * ri)
				vv.size = Vector2(124, row_h)
				vv.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				vv.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				card.add_child(vv)
		# stat icons on the CURRENT column only (the Lua parents every icon to the current lvl label), centred on the value row
		# expand/stretch BEFORE size: size-then-expand clamps the box and skews the row centring
		for ri in cur_rows.size():
			var icon_file := str(cur_rows[ri][0])
			var ii := TextureRect.new()
			ii.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			ii.texture = _tex(MENU_ART + icon_file)
			ii.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			ii.position = Vector2(100 if dense_stats else 98, row_y0 + row_step * ri + 1)
			ii.size = Vector2(ico_sz, ico_sz)
			card.add_child(ii)
			if id == "ash" and GameState.dlc_upgrades_unlocked() and lvl >= 10 and icon_file in ["boomstick_icon.webp", "chainsaw_icon.webp", "iron_fist_icon.webp"]:
				_add_frost_badge(ii, 15.0 if dense_stats else 17.0)

	var desc: String = L10n.t(str(entry.get("description", "")))
	var dlc_note := _dlc_desc_line(id, lvl)
	if not dlc_note.is_empty():
		desc += "\n" + dlc_note
	var flavor: String = L10n.t(str(entry.get("flavor_text", "")))
	# fix/info: comparison rows before cap, description above bottom-aligned lore at cap.
	if not desc.is_empty():
		var area := (Rect2(24,316,512,110) if dense_stats else Rect2(24,322,512,105)) if has_stats else Rect2(24,148,512,112)
		var summary := _shop_text(card,desc.strip_edges(),area,25,Color("ffda58"),true)
		summary.name = "Description"
		summary.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		_fit_detail_copy(summary,area,25)
	if not has_stats and not flavor.is_empty():
		var lore := _bold_label(flavor.strip_edges(),19,Color.WHITE)
		lore.name = "Lore"
		lore.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lore.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		lore.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		lore.add_theme_constant_override("line_spacing",-2)
		lore.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lore.clip_text = true
		card.add_child(lore)
		_fit_detail_copy(lore,Rect2(27,264,506,169),19)

	# weapons get their own BUY plate (the weapon table's top-level `cost`); other tabs upgrade with level_stat[next].cost
	var eff_id := "ash" if id == "boomstick" else id
	var eff_lvl := GameState.get_type_level("ash") if id == "boomstick" else lvl
	var eff_levels: Array = DB.get_levels("units", "ash") if id == "boomstick" else levels
	var next := eff_lvl + 1
	var can_downgrade := not locked and cat != "weapons" and eff_lvl > 1 and eff_lvl <= eff_levels.size()
	var needed := -1
	if cat == "weapons" and GameState.weapon_locked("chainsaw"):
		needed = int(entry.get("cost", 0))
	elif cat != "weapons" and next <= eff_levels.size():
		needed = int(eff_levels[next - 1].get("cost", 0))
	var short_gold := not locked and needed >= 0 and needed > GameState.gold
	if locked:
		pass # A locked item is a read-only preview. The list still shows the unlock wave.
	elif short_gold:
		var msg := _mk_label("Insufficient\nGold", 25, Color("ffe083"))
		msg.add_theme_font_override("font", L10n.serif)
		msg.add_theme_color_override("font_outline_color", Color("1d1006"))
		msg.add_theme_constant_override("outline_size", 5)
		msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		msg.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		msg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var notice := NinePatchRect.new()
		notice.name = "PriceNotice"
		notice.texture = _tex(MENU_ART + "notice_rim.png")
		# Only sample the gold bevel. The original centre contains the purchase caption.
		notice.draw_center = false
		for side in [SIDE_LEFT,SIDE_TOP,SIDE_RIGHT,SIDE_BOTTOM]:
			notice.set_patch_margin(side, 12)
		var text_size := msg.get_combined_minimum_size()
		notice.size = Vector2(maxf(182,text_size.x+56),maxf(90,text_size.y+34))
		notice.position = Vector2((card.size.x-notice.size.x)*0.5,card.size.y-notice.size.y*0.40).round()
		notice.mouse_filter = Control.MOUSE_FILTER_STOP
		card.add_child(notice)
		var fill := ColorRect.new()
		fill.color = Color("4c3e28")
		fill.position = Vector2(12,12)
		fill.size = notice.size - Vector2(24,24)
		fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		notice.add_child(fill)
		notice.add_child(msg)
		msg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var hit := Button.new()
		hit.name = "Denied"
		hit.flat = true
		hit.focus_mode = Control.FOCUS_NONE
		hit.pressed.connect(_denied.bind(notice))
		notice.add_child(hit)
		hit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	elif cat == "weapons":
		if id != "boomstick" and not GameState.weapon_locked("chainsaw"):
			var using_saw := GameState.get_active_melee_weapon() == "chainsaw"
			var wsw := _plate_btn("upgrade_button_blank", MENU_ART, Vector2(180, 90))
			wsw.position = Vector2(190, 435)
			var wsl := _mk_label("SWITCH TO\nIRON FIST" if using_saw else "SWITCH TO\nCHAINSAW", 16, Color(1.0, 0.92, 0.55))
			wsl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			wsl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			wsl.position = Vector2(6, 12)
			wsl.size = Vector2(168, 66)
			wsl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			wsw.add_child(wsl)
			wsw.pressed.connect(_switch_melee_weapon.bind("iron_fist" if using_saw else "chainsaw"))
			card.add_child(wsw)
		else:
			var wcost := int(entry.get("cost", 0))
			var wbuy := _plate_btn("upgrade_button_blank", MENU_ART, Vector2(140, 90))
			wbuy.position = Vector2(210, 435)
			var wul := _bold_label("BUY", 15 if L10n.index == 0 else 17, Color.WHITE)
			wul.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			wul.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			wul.position = Vector2(12, 16)
			wul.size = Vector2(116, 22)
			wul.mouse_filter = Control.MOUSE_FILTER_IGNORE
			wbuy.add_child(wul)
			var wprow := _price_row(wcost)
			wprow.position = Vector2(10, 44)
			wprow.size = Vector2(120, 30)
			wbuy.add_child(wprow)
			wbuy.disabled = GameState.gold < wcost
			wbuy.pressed.connect(_buy_weapon.bind(id))
			card.add_child(wbuy)
	elif tab != "spells" and next <= eff_levels.size():
		var cost := int(eff_levels[next - 1].get("cost", 0))
		var up := _plate_btn("upgrade_button_blank", MENU_ART, Vector2(140, 90))
		up.name = "Upgrade"
		up.position = Vector2(210, 435)
		var ul := _bold_label("BUY" if eff_lvl < 1 else "UPGRADE", 15 if L10n.index == 0 else 17, Color.WHITE)
		ul.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		ul.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		ul.position = Vector2(12, 16)
		ul.size = Vector2(116, 22)
		ul.mouse_filter = Control.MOUSE_FILTER_IGNORE
		up.add_child(ul)
		var prow := _price_row(cost)
		prow.position = Vector2(10, 44)
		prow.size = Vector2(120, 30)
		up.add_child(prow)
		up.disabled = GameState.gold < cost
		up.pressed.connect(_buy.bind(id, tab))
		card.add_child(up)
	if can_downgrade and tab != "spells":
		var prev_cost := int(eff_levels[eff_lvl - 1].get("cost", 0))
		var ret_rate := float(DB.table("globals").get("downgrade_gold_return", 0.8))
		var refund := int(floor(float(prev_cost) * ret_rate))
		if refund > 0:
			var sell := _plate_btn("upgrade_button_blank", MENU_ART, Vector2(140, 90))
			sell.name = "Downgrade"
			sell.position = Vector2(418 if next <= eff_levels.size() else 210, 435)
			sell.modulate = Color(1.0, 0.85, 0.78)
			var dlbl := _bold_label("DOWNGRADE", 12 if L10n.index == 0 else 17, Color(1.0, 0.9, 0.65))
			dlbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			dlbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			dlbl.position = Vector2(12, 16)
			dlbl.size = Vector2(116, 22)
			dlbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			sell.add_child(dlbl)
			var rrow := _price_row(refund)
			rrow.position = Vector2(10, 44)
			rrow.size = Vector2(120, 30)
			sell.add_child(rrow)
			sell.pressed.connect(_downgrade.bind(eff_id, tab, refund))
			card.add_child(sell)

	var back := _plate_btn("back_button", MENU_ART, Vector2(110, 59))
	back.position = Vector2(450, -10)
	back.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		_close_detail_animated())
	card.add_child(back)

func _close_detail() -> void:
	if _detail != null and is_instance_valid(_detail):
		_detail.queue_free()
	_detail = null

func _close_detail_animated(on_done := Callable()) -> void:
	if _detail == null or not is_instance_valid(_detail):
		_detail = null
		if on_done.is_valid():
			on_done.call()
		return
	var d := _detail
	_detail = null
	var card: Control = d.get_node_or_null("DetailCard")
	if card == null:
		d.queue_free()
		if on_done.is_valid():
			on_done.call()
		return
	card.pivot_offset = card.size * 0.5
	var tw := _card_motion(card,false,0.16)
	tw.parallel().tween_property(d, "color:a", 0.0, 0.14)
	tw.chain().tween_callback(func() -> void:
		if is_instance_valid(d):
			d.queue_free()
		if on_done.is_valid():
			on_done.call())

# ------------------------------------------------------------------ buy/sell

func _buy(id: String, tab: String) -> void:
	if _detail_busy:
		return
	var cat := _category_for(id)
	if GameState.current_wave < int(DB.entry(cat, id).get("unlock_wave", 1)):
		return
	var entry: Dictionary = DB.entry(cat, id)
	var levels: Array = DB.get_levels(cat, id)
	var lvl := GameState.get_type_level(id)
	if tab == "castle":
		# unbought castle upgrades sit at level 0: BUY charges cost(level 1) and lifts it to 1
		lvl = GameState.get_castle_level(id)
	var next := lvl + 1
	if id == "boomstick":
		# boomstick upgrades level ASH — cost and cap come from ash's table
		entry = DB.entry("units", "ash")
		levels = DB.get_levels("units", "ash")
		lvl = int(GameState.get_type_level("ash"))
		next = lvl + 1
	if next > levels.size():
		return
	var cost := int(levels[next - 1].get("cost", 0))
	if GameState.gold < cost:
		return
	_detail_busy = true
	GameState.add_gold(-cost)
	GameState.set_type_level("ash" if id == "boomstick" else id, next)
	GameState.save()
	main.play_sfx("ui_upgrade_05")
	_shop_scroll_offset = _shop_scroll.scroll_vertical if _shop_scroll != null else 0
	_close_detail_animated(func() -> void:
		_rebuild()
		if _shop_scroll != null:
			_shop_scroll.set_deferred("scroll_vertical", _shop_scroll_offset))

func _downgrade(id: String, tab: String, refund: int) -> void:
	if _detail_busy:
		return
	var lvl := GameState.get_type_level(id)
	if tab == "castle":
		lvl = GameState.get_castle_level(id)
	if lvl <= 1:
		return
	_detail_busy = true
	GameState.add_gold(refund)
	GameState.set_type_level(id, lvl - 1)
	GameState.save()
	main.play_sfx("ui_upgrade_01")
	_shop_scroll_offset = _shop_scroll.scroll_vertical if _shop_scroll != null else 0
	_close_detail_animated(func() -> void:
		_rebuild()
		if _shop_scroll != null:
			_shop_scroll.set_deferred("scroll_vertical", _shop_scroll_offset))

func _buy_weapon(id: String) -> void:
	if _detail_busy:
		return
	var cost := int(DB.entry("weapons", id).get("cost", 0))
	if GameState.gold < cost:
		return
	_detail_busy = true
	GameState.add_gold(-cost)
	GameState.purchase_weapon(id)
	GameState.save()
	main.play_sfx("ui_upgrade_05")
	_shop_scroll_offset = _shop_scroll.scroll_vertical if _shop_scroll != null else 0
	_close_detail_animated(func() -> void:
		_rebuild()
		if _shop_scroll != null:
			_shop_scroll.set_deferred("scroll_vertical", _shop_scroll_offset))

func _switch_melee_weapon(wname: String) -> void:
	if _detail_busy:
		return
	_detail_busy = true
	GameState.set_active_melee_weapon(wname)
	GameState.save()
	main.play_sfx("ui_button_02")
	_shop_scroll_offset = _shop_scroll.scroll_vertical if _shop_scroll != null else 0
	_close_detail_animated(func() -> void:
		_rebuild()
		if _shop_scroll != null:
			_shop_scroll.set_deferred("scroll_vertical", _shop_scroll_offset))

var _last_toggled_troop := ""
var _last_toggled_spell := ""

func _pulse_select_feedback(node: Control) -> void:
	if node == null or not is_instance_valid(node) or not Dbg.args.is_empty():
		return
	node.pivot_offset = node.size * 0.5
	node.modulate = Color(0.70, 0.70, 0.70, 1.0)
	node.scale = Vector2.ONE * 0.94
	var tw := node.create_tween().set_parallel().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(node, "modulate", Color.WHITE, 0.14)
	tw.tween_property(node, "scale", Vector2.ONE, 0.14)

func _build_troops() -> void:
	_select_bg("Select Troops", func() -> void: transition(open_upgrades))
	_rebuild_troops_ui()

func _rebuild_troops_ui() -> void:
	if _troops_scroll != null and is_instance_valid(_troops_scroll):
		_troops_scroll_y = _troops_scroll.scroll_vertical
	_troops_scroll = null
	_troops_thumb = null
	_troops_touch = -1
	_troops_touch_scrolled = false
	_troops_touch_thumb = false
	_troops_thumb_dragging = false
	_troops_cell_geom = {}
	_shop_pressed_row = null
	_troops_pressed_cell = null
	if _select_ui != null and is_instance_valid(_select_ui):
		_select_ui.queue_free()
	_select_ui = Control.new()
	_select_ui.size = Vector2(960, 640)
	_select_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_select_ui)

	# side fix: expand/stretch BEFORE size (texture minimum clamp)
	var panel := TextureRect.new()
	panel.texture = _tex("res://assets/ui/hud/selection_box.webp")
	panel.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	panel.stretch_mode = TextureRect.STRETCH_SCALE
	var portrait := PauseMenu.is_portrait(get_viewport())
	var pv2 := _is_portrait_v2()
	var use_pv2_v3 := pv2 and GameState.FEATURE_PORTRAIT_TROOPS_V3
	var use_pv2_legacy_scroll := pv2 and not GameState.FEATURE_PORTRAIT_TROOPS_V3
	if pv2:
		# Mobile Portrait V2: enlarged thumb-friendly panel (x=8..656, y=-4..500) matching Select Skills 1:1 while keeping enemy wave preview (x=740..910) unobstructed.
		panel.size = Vector2(648.0, 504.0)
		panel.position = Vector2(8.0, -4.0)
		panel.clip_contents = true
	else:
		# Desktop & Mobile Landscape: identical 3x4 no-scroll Select Troops panel (x=4..648, y=4..520).
		panel.position = Vector2((960.0 - 644.0) * 0.5, 4.0) if portrait else Vector2(4.0, 4.0)
		panel.size = Vector2(644, 516)
		panel.clip_contents = true
	_select_ui.add_child(panel)
	_select_panel = panel
	if _animate_select_in:
		_animate_select_in = false
		_slide_in_select_panel(panel)
	var header := _mk_label("Select Troops", 34 if pv2 else 26, Color.WHITE)
	header.add_theme_constant_override("outline_size", 4)
	header.add_theme_color_override("font_outline_color", Color(0.05, 0.05, 0.05))
	header.position = Vector2(22, 6)
	header.size = Vector2(panel.size.x - 44.0, 44 if pv2 else 36)
	header.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	panel.add_child(header)

	if use_pv2_legacy_scroll:
		# Rollback branch (FEATURE_PORTRAIT_TROOPS_V3 == false): legacy Portrait V2 scrollable 2-column troop list,
		# keeping bottom clip margin safe (26px) so locked icons never cross the lower frame border.
		var cw := 282.0
		var ch := 96.0
		var gx := 12.0
		var gy := 8.0
		var icon_sz := 76.0
		var stat_ico := 22.0
		var stat_px := 21
		var scroll_x := 14.0
		var scroll_y := 54.0
		var scroll_w := panel.size.x - 56.0
		var scroll_h := panel.size.y - scroll_y - 26.0
		var ox := maxf((scroll_w - (2.0 * cw + gx)) * 0.5, 2.0)
		var oy := 2.0
		var num_rows := int(ceili(float(TROOP_POOL.size()) / 2.0))
		var content_h := oy + float(num_rows) * ch + float(maxi(num_rows - 1, 0)) * gy + 10.0
		var track_x := scroll_x + scroll_w + 8.0
		var rail := TextureRect.new()
		rail.name = "MobileTroopsRail"
		rail.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		rail.texture = _rail_slice("scroll_bar", Rect2(5, 5, 25, 437))
		rail.position = Vector2(track_x, scroll_y)
		rail.size = Vector2(20.0, scroll_h)
		rail.stretch_mode = TextureRect.STRETCH_SCALE
		rail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(rail)

		var scroll := ScrollContainer.new()
		scroll.name = "MobileTroopsScroll"
		scroll.position = Vector2(scroll_x, scroll_y)
		scroll.size = Vector2(scroll_w, scroll_h)
		scroll.clip_contents = true
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
		scroll.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		panel.add_child(scroll)

		var grid_host := Control.new()
		grid_host.name = "MobileTroopsGrid"
		grid_host.custom_minimum_size = Vector2(scroll_w, content_h)
		grid_host.mouse_filter = Control.MOUSE_FILTER_PASS
		scroll.add_child(grid_host)

		_troops_cell_geom = {"cw": cw, "ch": ch, "gx": gx, "gy": gy, "ox": ox, "oy": oy, "track_x": track_x}

		for i in TROOP_POOL.size():
			var t: String = TROOP_POOL[i]
			var r := i / 2
			var c := i % 2
			var cell := Control.new()
			cell.name = "TroopCell_%s" % t
			cell.position = Vector2(ox + c * (cw + gx), oy + r * (ch + gy))
			cell.size = Vector2(cw, ch)
			cell.mouse_filter = Control.MOUSE_FILTER_PASS
			grid_host.add_child(cell)

			var entry := DB.entry("units", t)
			if entry.is_empty():
				continue
			var unlock := _unlock_wave(t)
			var lvl := GameState.get_type_level(t)
			var ico_y := (ch - icon_sz) * 0.5
			if GameState.current_wave < unlock:
				var pad := TextureRect.new()
				pad.texture = _tex(MENU_ART + "locked_icon.webp")
				pad.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				pad.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				pad.position = Vector2(10.0, ico_y)
				pad.size = Vector2(icon_sz, icon_sz)
				pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
				cell.add_child(pad)
				_preview_button(cell, t, "troops")
				continue

			var icon := _entry_icon(str(entry.get("icon_texture", t)), Vector2(icon_sz, icon_sz))
			icon.position = Vector2(10.0, ico_y)
			icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
			cell.add_child(icon)
			if unlock == GameState.current_wave:
				_ribbon(icon)
			var dmg := _unit_damage(t, maxi(lvl, 1))
			var stat_x := 10.0 + icon_sz + 10.0
			var stat_val_x := stat_x + stat_ico + 6.0
			var stat_val_w := maxf(cw - stat_val_x - 4.0, 72.0)
			var row1_y := ch * 0.28 - stat_ico * 0.5
			var row2_y := ch * 0.72 - stat_ico * 0.5
			var ai := TextureRect.new()
			ai.texture = _tex(MENU_ART + ("heal_icon.webp" if dmg < 0 else "attack_icon.webp"))
			ai.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			ai.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			ai.position = Vector2(stat_x, row1_y)
			ai.size = Vector2(stat_ico, stat_ico)
			ai.mouse_filter = Control.MOUSE_FILTER_IGNORE
			cell.add_child(ai)
			var av := _bold_label(str(absi(dmg)), stat_px, Color.WHITE)
			av.position = Vector2(stat_val_x, row1_y - 2.0)
			av.size = Vector2(stat_val_w, stat_ico + 4.0)
			av.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			av.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			av.mouse_filter = Control.MOUSE_FILTER_IGNORE
			cell.add_child(av)
			var hp: Variant = DB.get_stat("units", t, "health", maxi(lvl, 1))
			if hp != null:
				var hi := TextureRect.new()
				hi.texture = _tex(MENU_ART + "health_icon.webp")
				hi.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				hi.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				hi.position = Vector2(stat_x, row2_y)
				hi.size = Vector2(stat_ico, stat_ico)
				hi.mouse_filter = Control.MOUSE_FILTER_IGNORE
				cell.add_child(hi)
				var hv := _bold_label(str(int(hp)), stat_px, Color.WHITE)
				hv.position = Vector2(stat_val_x, row2_y - 2.0)
				hv.size = Vector2(stat_val_w, stat_ico + 4.0)
				hv.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
				hv.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				hv.mouse_filter = Control.MOUSE_FILTER_IGNORE
				cell.add_child(hv)
			IronCost.new(icon, int(DB.get_stat("units", t, "iron_cost", 1)))

			var selected: bool = t in GameState.selected_units
			if selected:
				var edge := ColorRect.new()
				edge.color = Color(1.0, 0.85, 0.2)
				edge.position = Vector2(-2, -2)
				edge.size = Vector2(cw + 4, ch + 4)
				edge.z_index = -1
				edge.mouse_filter = Control.MOUSE_FILTER_IGNORE
				cell.add_child(edge)
				icon.self_modulate = Color(0.5, 0.5, 0.5)
			var pick := Button.new()
			pick.flat = true
			pick.modulate = Color(1, 1, 1, 0.0)
			pick.size = Vector2(cw, ch)
			pick.mouse_filter = Control.MOUSE_FILTER_PASS
			_bind_press_tint(pick, cell)
			pick.pressed.connect(_toggle_troop.bind(t))
			cell.add_child(pick)
			if t == _last_toggled_troop:
				_pulse_select_feedback(cell)

		var thumb := TextureRect.new()
		thumb.name = "MobileTroopsThumb"
		thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		thumb.texture = _rail_slice("scroll_controll", Rect2(0, 1, 23, 71))
		thumb.stretch_mode = TextureRect.STRETCH_SCALE
		thumb.size = Vector2(20.0, 88.0)
		thumb.position = Vector2(track_x, scroll_y)
		thumb.mouse_filter = Control.MOUSE_FILTER_STOP
		thumb.gui_input.connect(func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT:
				_troops_thumb_dragging = ev.pressed
				if ev.pressed:
					_troops_thumb_grab_dy = ev.position.y)
		panel.add_child(thumb)
		_troops_scroll = scroll
		_troops_thumb = thumb
		scroll.get_v_scroll_bar().value_changed.connect(_update_troops_thumb)
		if _troops_scroll_y > 0:
			scroll.set_deferred("scroll_vertical", _troops_scroll_y)
		call_deferred("_update_troops_thumb")
	else:
		# Symmetric 3x4 no-scroll grid showing all 11 troops inside selection_box.webp's dark inner rect:
		# - Mobile Portrait V3 (FEATURE_PORTRAIT_TROOPS_V3): larger 88x88 icons & tight left-aligned stats inside x=15..633, y=57..475 (29px clear of bottom stone bevel).
		# - Desktop & Mobile Landscape: identical 3x4 grid (cw=192, ch=98, icon=78x78) inside x=24..620, y=59..481.
		var cw := 202.0 if use_pv2_v3 else 192.0
		var ch := 100.0 if use_pv2_v3 else 98.0
		var gx := 6.0 if use_pv2_v3 else 10.0
		var gy := 6.0 if use_pv2_v3 else 10.0
		var icon_sz := 88.0 if use_pv2_v3 else 78.0
		var icon_x := 6.0 if use_pv2_v3 else 8.0
		var icon_y := (ch - icon_sz) * 0.5
		var stat_ico := 24.0
		var stat_x := (icon_x + icon_sz + 6.0) if use_pv2_v3 else 94.0
		var stat_val_x := (stat_x + stat_ico + 4.0) if use_pv2_v3 else 122.0
		var stat_val_w := cw - stat_val_x - 4.0
		var stat_px := 21 if use_pv2_v3 else 20
		var row1_y := 17.0 if use_pv2_v3 else 18.0
		var row2_y := 59.0 if use_pv2_v3 else 56.0
		var origin_x := (panel.size.x - (3.0 * cw + 2.0 * gx)) * 0.5
		var inner_top := 54.0 if use_pv2_v3 else 45.0
		var inner_h := (panel.size.y - inner_top - 26.0) if use_pv2_v3 else 450.0
		var origin_y := inner_top + (inner_h - (4.0 * ch + 3.0 * gy)) * 0.5
		for i in TROOP_POOL.size():
			var t: String = TROOP_POOL[i]
			var r := i / 3
			var c := i % 3
			var cell := Control.new()
			cell.name = "TroopCell_%s" % t
			cell.position = Vector2(origin_x + c * (cw + gx), origin_y + r * (ch + gy))
			cell.size = Vector2(cw, ch)
			panel.add_child(cell)

			var entry := DB.entry("units", t)
			if entry.is_empty():
				continue
			var unlock := _unlock_wave(t)
			var lvl := GameState.get_type_level(t)
			if GameState.current_wave < unlock:
				var pad := TextureRect.new()
				pad.texture = _tex(MENU_ART + "locked_icon.webp")
				# expand/stretch BEFORE size: size-first gets clamped to the texture minimum and never re-shrinks
				pad.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				pad.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				pad.position = Vector2(icon_x, icon_y)
				pad.size = Vector2(icon_sz, icon_sz)
				pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
				cell.add_child(pad)
				_preview_button(cell, t, "troops")
				continue

			var icon := _entry_icon(str(entry.get("icon_texture", t)), Vector2(icon_sz, icon_sz))
			icon.position = Vector2(icon_x, icon_y)
			icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
			cell.add_child(icon)
			if unlock == GameState.current_wave:
				_ribbon(icon)
			var dmg := _unit_damage(t, maxi(lvl, 1))
			var ai := TextureRect.new()
			ai.texture = _tex(MENU_ART + ("heal_icon.webp" if dmg < 0 else "attack_icon.webp"))
			ai.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			ai.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			ai.position = Vector2(stat_x, row1_y)
			ai.size = Vector2(stat_ico, stat_ico)
			ai.mouse_filter = Control.MOUSE_FILTER_IGNORE
			cell.add_child(ai)
			var av := _bold_label(str(absi(dmg)), stat_px, Color.WHITE)
			av.position = Vector2(stat_val_x, row1_y - 1.0)
			av.size = Vector2(stat_val_w, stat_ico + 2.0)
			av.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			av.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			av.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_fit_label_font(av, stat_px, stat_val_w, 14)
			cell.add_child(av)
			var hp: Variant = DB.get_stat("units", t, "health", maxi(lvl, 1))
			if hp != null:
				var hi := TextureRect.new()
				hi.texture = _tex(MENU_ART + "health_icon.webp")
				hi.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				hi.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				hi.position = Vector2(stat_x, row2_y)
				hi.size = Vector2(stat_ico, stat_ico)
				hi.mouse_filter = Control.MOUSE_FILTER_IGNORE
				cell.add_child(hi)
				var hv := _bold_label(str(int(hp)), stat_px, Color.WHITE)
				hv.position = Vector2(stat_val_x, row2_y - 1.0)
				hv.size = Vector2(stat_val_w, stat_ico + 2.0)
				hv.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
				hv.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				hv.mouse_filter = Control.MOUSE_FILTER_IGNORE
				_fit_label_font(hv, stat_px, stat_val_w, 14)
				cell.add_child(hv)
			IronCost.new(icon, int(DB.get_stat("units", t, "iron_cost", 1)))

			# picked: gold edge + dimmed icon (no red X inside the panel); click toggles
			var selected: bool = t in GameState.selected_units
			if selected:
				var edge := ColorRect.new()
				edge.color = Color(1.0, 0.85, 0.2)
				edge.position = Vector2(-2, -2)
				edge.size = Vector2(cw + 4, ch + 4)
				edge.z_index = -1
				edge.mouse_filter = Control.MOUSE_FILTER_IGNORE
				cell.add_child(edge)
				icon.self_modulate = Color(0.5, 0.5, 0.5)
			var pick := Button.new()
			pick.flat = true
			pick.modulate = Color(1, 1, 1, 0.0)
			pick.size = Vector2(cw, ch)
			_bind_press_tint(pick, cell)
			pick.pressed.connect(_toggle_troop.bind(t))
			cell.add_child(pick)
			if t == _last_toggled_troop:
				_pulse_select_feedback(cell)

	# blank AND picked icons share the EXACT same rect so they sit flush; the x_button badge removes a picked troop.
	# On Mobile Portrait V2 (FEATURE_PORTRAIT_TROOPS_V3), use larger 148x148 3+2 tray slots cleanly left of continue;
	# on Mobile Landscape & Desktop, use the identical 84x84 single-row tray clear of the 516px tall panel.
	var slot := (148.0 if use_pv2_v3 else 108.0) if pv2 else 84.0
	var tray_gap := (22.0 if use_pv2_v3 else 14.0) if pv2 else 12.0
	var x_sz := (54.0 if use_pv2_v3 else 46.0) if pv2 else 44.0
	var tray_n := _max_selected()
	var tray_x0 := (960.0 - (float(tray_n) * slot + float(maxi(tray_n - 1, 0)) * tray_gap)) * 0.5 if portrait else 18.0
	var tray_y := (524.0 if use_pv2_v3 else 514.0) if pv2 else (548.0 if portrait else (628.0 - slot))
	var pv2_cx := 326.0 if use_pv2_v3 else 332.0
	var pv2_r1_cnt := mini(tray_n, 3)
	var pv2_r2_cnt := maxi(tray_n - 3, 0)
	var pv2_r1_x0 := pv2_cx - (float(pv2_r1_cnt) * slot + float(maxi(pv2_r1_cnt - 1, 0)) * tray_gap) * 0.5
	var pv2_r2_x0 := pv2_cx - (float(pv2_r2_cnt) * slot + float(maxi(pv2_r2_cnt - 1, 0)) * tray_gap) * 0.5
	var pv2_row_gap := 26.0 if use_pv2_v3 else 12.0
	var slot_pos_for := func(idx: int) -> Vector2:
		if pv2:
			if idx < 3:
				return Vector2(pv2_r1_x0 + float(idx) * (slot + tray_gap), tray_y)
			return Vector2(pv2_r2_x0 + float(idx - 3) * (slot + tray_gap), tray_y + slot + pv2_row_gap)
		return Vector2(tray_x0 + float(idx) * (slot + tray_gap), tray_y)
	for i in tray_n:
		if i < GameState.selected_units.size():
			continue
		var blank := _plate_btn("icon_blank", HUD_ART, Vector2(slot,slot))
		blank.name = "EmptySlot%d" % i
		blank.position = slot_pos_for.call(i)
		blank.pivot_offset = blank.size * 0.5
		blank.focus_mode = Control.FOCUS_NONE
		blank.pressed.connect(_empty_troop_slot.bind(blank))
		_select_ui.add_child(blank)
	for i in GameState.selected_units.size():
		var t: String = GameState.selected_units[i]
		var slot_pos: Vector2 = slot_pos_for.call(i)
		var icon := _entry_icon(str(DB.entry("units", t).get("icon_texture", t)), Vector2(slot,slot))
		icon.name = "PickedTroopSlot%d" % i
		icon.position = slot_pos
		_select_ui.add_child(icon)
		IronCost.new(icon,int(DB.get_stat("units",t,"iron_cost",1)))
		var icon_hit := Button.new()
		icon_hit.flat = true
		icon_hit.focus_mode = Control.FOCUS_NONE
		icon_hit.modulate = Color(1, 1, 1, 0.0)
		icon_hit.size = Vector2(slot, slot)
		_bind_press_tint(icon_hit, icon)
		icon_hit.pressed.connect(_toggle_troop.bind(t))
		icon.add_child(icon_hit)
		var xb := _mk_x_button_tex()
		xb.size = Vector2.ONE * x_sz
		xb.position = slot_pos + Vector2((slot - xb.size.x) / 2.0, -xb.size.y * 0.5)
		_select_ui.add_child(xb)
		xb.pressed.connect(_toggle_troop.bind(t))
		if t == _last_toggled_troop:
			_pulse_select_feedback(icon)
	_last_toggled_troop = ""

func _update_troops_thumb(_value: float = 0.0) -> void:
	if _troops_thumb == null or not is_instance_valid(_troops_thumb) or _troops_scroll == null or not is_instance_valid(_troops_scroll):
		return
	var vbar := _troops_scroll.get_v_scroll_bar()
	var span := vbar.max_value - vbar.page
	var frac := 0.0 if span <= 0.0 else clampf(vbar.value / span, 0.0, 1.0)
	var track_span := maxf(_troops_scroll.size.y - _troops_thumb.size.y, 1.0)
	_troops_thumb.position.y = _troops_scroll.position.y + frac * track_span
	_troops_thumb.visible = span > 0.0
	_troops_scroll_y = int(vbar.value)

func _route_troops_touch(event: InputEvent) -> bool:
	if _troops_scroll == null or not is_instance_valid(_troops_scroll) or _select_panel == null or not is_instance_valid(_select_panel):
		return false
	var list_rect := Rect2(_troops_scroll.position, Vector2(_troops_scroll.size.x + 34.0, _troops_scroll.size.y))
	var track_span := maxf(_troops_scroll.size.y - (_troops_thumb.size.y if is_instance_valid(_troops_thumb) else 74.0), 1.0)
	if event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION:
		var at: Vector2 = _select_panel.get_global_transform_with_canvas().affine_inverse() * event.position
		if event is InputEventMouseButton and not event.pressed:
			return false
		return _troops_touch >= 0 or list_rect.has_point(at)
	if not (event is InputEventScreenTouch or event is InputEventScreenDrag):
		return false
	var pt: Vector2 = _select_panel.get_global_transform_with_canvas().affine_inverse() * event.position
	var vbar := _troops_scroll.get_v_scroll_bar()
	var track_x := float(_troops_cell_geom.get("track_x", _troops_scroll.position.x + _troops_scroll.size.x))
	if event is InputEventScreenTouch and event.pressed and not event.canceled:
		if _troops_touch >= 0:
			return true
		if not list_rect.has_point(pt):
			return false
		_troops_touch = event.index
		_troops_touch_start = pt
		_troops_touch_scroll = _troops_scroll.scroll_vertical
		_troops_touch_thumb = pt.x >= (track_x - 8.0)
		_troops_touch_scrolled = false
		if _troops_touch_thumb and is_instance_valid(_troops_thumb):
			_troops_thumb_grab_dy = pt.y - _troops_thumb.position.y
			if _troops_thumb_grab_dy < 0.0 or _troops_thumb_grab_dy > _troops_thumb.size.y:
				_troops_thumb_grab_dy = _troops_thumb.size.y * 0.5
				vbar.value = (pt.y - _troops_scroll.position.y - _troops_thumb_grab_dy) / track_span * maxf(vbar.max_value - vbar.page, 0.0)
		elif _troops_scroll.get_rect().has_point(pt):
			# Apply immediate desktop-parity press darken/scale feedback on both unlocked and locked troop cells.
			var dlx := pt.x - _troops_scroll.position.x - float(_troops_cell_geom.get("ox", 0.0))
			var dly := pt.y - _troops_scroll.position.y + float(_troops_scroll.scroll_vertical) - float(_troops_cell_geom.get("oy", 0.0))
			var dcw := float(_troops_cell_geom.get("cw", 252.0))
			var dch := float(_troops_cell_geom.get("ch", 96.0))
			var dgx := float(_troops_cell_geom.get("gx", 10.0))
			var dgy := float(_troops_cell_geom.get("gy", 8.0))
			var dcol := floori(dlx / (dcw + dgx))
			var drow := floori(dly / (dch + dgy))
			if dcol >= 0 and dcol < 2 and drow >= 0:
				var didx := drow * 2 + dcol
				if dlx - float(dcol) * (dcw + dgx) <= dcw and dly - float(drow) * (dch + dgy) <= dch and didx >= 0 and didx < TROOP_POOL.size():
					var gh := _troops_scroll.get_node_or_null("MobileTroopsGrid")
					if gh != null:
						var cn := gh.get_node_or_null("TroopCell_%s" % TROOP_POOL[didx]) as Control
						if cn != null:
							_troops_pressed_cell = cn
							_press_node_down(cn)
		return true
	if _troops_touch != event.index:
		return false
	var dy := pt.y - _troops_touch_start.y
	if absf(dy) >= 10.0:
		_troops_touch_scrolled = true
		if _troops_pressed_cell != null:
			_press_node_up(_troops_pressed_cell, false)
			_troops_pressed_cell = null
	if _troops_touch_thumb:
		vbar.value = (pt.y - _troops_scroll.position.y - _troops_thumb_grab_dy) / track_span * maxf(vbar.max_value - vbar.page, 0.0)
	elif _troops_touch_scrolled:
		vbar.value = _troops_touch_scroll - dy
	if event is InputEventScreenTouch:
		_troops_touch = -1
		var tap: bool = not _troops_touch_scrolled and not _troops_touch_thumb and not event.canceled and _troops_touch_start.distance_to(pt) < 14.0
		_troops_touch_scrolled = false
		var tapped_cell := _troops_pressed_cell
		if _troops_pressed_cell != null:
			_press_node_up(_troops_pressed_cell, tap)
			_troops_pressed_cell = null
		if tap and _troops_scroll.get_rect().has_point(pt):
			var lx := pt.x - _troops_scroll.position.x - float(_troops_cell_geom.get("ox", 0.0))
			var ly := pt.y - _troops_scroll.position.y + float(_troops_scroll.scroll_vertical) - float(_troops_cell_geom.get("oy", 0.0))
			var cw := float(_troops_cell_geom.get("cw", 252.0))
			var ch := float(_troops_cell_geom.get("ch", 96.0))
			var gx := float(_troops_cell_geom.get("gx", 10.0))
			var gy := float(_troops_cell_geom.get("gy", 8.0))
			var col := floori(lx / (cw + gx))
			var row := floori(ly / (ch + gy))
			if col >= 0 and col < 2 and row >= 0:
				var in_cell_x := lx - float(col) * (cw + gx)
				var in_cell_y := ly - float(row) * (ch + gy)
				var idx := row * 2 + col
				if in_cell_x >= 0.0 and in_cell_x <= cw and in_cell_y >= 0.0 and in_cell_y <= ch and idx >= 0 and idx < TROOP_POOL.size():
					var t: String = TROOP_POOL[idx]
					if GameState.current_wave < _unlock_wave(t):
						if tapped_cell != null:
							_pulse_select_feedback(tapped_cell)
						_open_detail(t, "troops")
					else:
						_toggle_troop(t)
	return true

func _empty_troop_slot(slot: TextureButton) -> void:
	if state != "troops" or slot.get_parent() != _select_ui:
		return
	_denied(slot)

func _denied(slot: Control) -> void:
	main.play_sfx("ui_disabled_click_02")
	slot.pivot_offset = slot.size * 0.5
	var old: Tween = slot.get_meta("feedback") if slot.has_meta("feedback") else null
	if old != null and old.is_valid():
		old.kill()
	slot.modulate = Color(0.42,0.42,0.42)
	slot.scale = Vector2.ONE * 0.94
	var pulse := slot.create_tween().set_parallel().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	slot.set_meta("feedback",pulse)
	pulse.tween_property(slot,"modulate",Color.WHITE,0.18).set_delay(0.055)
	pulse.tween_property(slot,"scale",Vector2.ONE,0.16).set_delay(0.055)

func _ensure_select_stage() -> void:
	## Build the castle-front background + enemy wave preview ONCE per wave in _stage_holder so adding/removing units
	## or switching between Select Troops and Select Skills NEVER restarts the enemy preview animation.
	if _select_stage != null and is_instance_valid(_select_stage) and _select_stage_wave == GameState.current_wave:
		return
	_clear_select_stage()
	_select_stage_wave = GameState.current_wave
	_select_stage = Control.new()
	_select_stage.size = Vector2(960, 640)
	_select_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_holder.add_child(_select_stage)


	_spawn_wave_preview_units(_select_stage)

func _select_bg(header: String, on_back: Callable) -> void:
	## castle-front chrome for the select screens; preview units live in _select_stage so they never restart on toggle
	_ensure_select_stage()
	_set_bleed_bg(_tex(MENU_ART + "retail/castle_front_wide.png"))

	var portrait_sel := PauseMenu.is_portrait(get_viewport())
	var pv2 := _is_portrait_v2()
	var back := _plate_btn("back_button", MENU_ART, Vector2(168, 74) if pv2 else Vector2(94, 48))
	back.position = Vector2(960.0 - back.size.x - 16.0, -64.0) if pv2 else (Vector2(842, -72) if portrait_sel else Vector2(856, 6))
	back.z_index = 20
	back.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		on_back.call())
	_root.add_child(back)
	var cont := _plate_btn("continue_button", HUD_ART, Vector2(210, 80))
	cont.name = "SelectContinue"
	cont.position = Vector2(375, 672) if portrait_sel else Vector2(736, 548)
	cont.z_index = 20
	if pv2:
		# Mobile Portrait V2 only: keep continue button at the EXACT same position & size as Upgrades (_fit_continue).
		_fit_continue(cont)
	if PauseMenu.is_mobile() and not portrait_sel:
		cont.size = Vector2(230, 88)
		cont.position = Vector2(720, 540)
		back.size = Vector2(110, 56)
		back.position = Vector2(840, 6)
	cont.pressed.connect(_on_continue)
	_root.add_child(cont)

	var show_wave_picker: bool = main != null and main.pause_menu != null and bool(main.pause_menu.level_select_on)
	# Mobile Landscape Select Troops matches Desktop's 644px-wide panel (x=4..648), so SelectWaveChooser starts at x=652;
	# Mobile Landscape Select Skills keeps its 568px-wide panel, starting at x=584.
	var mob_land_troops := PauseMenu.is_mobile() and not portrait_sel and state == "troops"
	var left_edge := 110.0 if pv2 else (220.0 if portrait_sel else (652.0 if mob_land_troops else (584.0 if PauseMenu.is_mobile() else 652.0)))
	var right_edge := (back.position.x - 16.0) if pv2 else (740.0 if portrait_sel else (back.position.x - 6.0))
	var row_w := maxf(right_edge - left_edge, 140.0)
	var btn_side := 58.0 if pv2 else (34.0 if row_w < 175.0 else 38.0)
	var sep := 8 if pv2 else (2 if row_w < 175.0 else 4)
	var wave_row := HBoxContainer.new()
	wave_row.name = "SelectWaveChooser"
	wave_row.position = Vector2(left_edge, back.position.y)
	wave_row.size = Vector2(row_w, back.size.y)
	wave_row.z_index = 20
	wave_row.alignment = BoxContainer.ALIGNMENT_CENTER
	wave_row.add_theme_constant_override("separation", sep)
	_root.add_child(wave_row)

	if show_wave_picker:
		var prev_w := _wave_step(-1, btn_side)
		prev_w.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		prev_w.pressed.connect(func() -> void:
			_jump_to_wave(wrapi(GameState.current_wave - 1, 1, GameState.active_final_wave() + 2), false))
		wave_row.add_child(prev_w)

	var label_w := int(row_w) - (int(btn_side) * 2 + sep * 2) if show_wave_picker else int(row_w)
	var wl := Label.new()
	wl.name = "WaveNumber"
	wl.text = GameState.wave_label()
	wl.add_theme_font_override("font", L10n.serif)
	var px := (48 if show_wave_picker else 52) if pv2 else ((28 if row_w < 175.0 else 30) if show_wave_picker else 32)
	while px > 16 and L10n.serif.get_string_size(wl.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x > label_w - 4:
		px -= 1
	wl.custom_minimum_size = Vector2(label_w, back.size.y)
	wl.add_theme_font_size_override("font_size", px)
	L10n.relief(wl, Color("ffd15b"))
	wl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	wl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	wl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if show_wave_picker:
		_attach_wave_input_trigger(wl, func(w: int) -> void: _jump_to_wave(w, false))
	wave_row.add_child(wl)

	if show_wave_picker:
		var next_w := _wave_step(1, btn_side)
		next_w.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		next_w.pressed.connect(func() -> void:
			_jump_to_wave(wrapi(GameState.current_wave + 1, 1, GameState.active_final_wave() + 2), false))
		wave_row.add_child(next_w)

func _mk_x_button_tex() -> TextureButton:
	var b := TextureButton.new()
	b.texture_normal = _tex(MENU_ART + "x_button.webp")
	b.ignore_texture_size = true
	b.stretch_mode = TextureButton.STRETCH_SCALE
	b.custom_minimum_size = Vector2(44, 44)
	b.size = Vector2(44, 44)
	_bind_press_tint(b)
	return b

func _spawn_wave_preview_units(host: Control = null) -> void:
	## the coming wave's enemies posed on the right-hand road as non-AI props looping their "win" emote
	if main == null:
		return
	var target_host: Control = host if host != null else _root
	# wave_51's waves.json row (the endless seed) carries unit_stat as a Dictionary, not an Array -- a save parked on wave 51 crashed here
	var stats_v: Variant = DB.get_wave_data(GameState.current_wave).get("unit_stat", [])
	var stats: Array = stats_v if stats_v is Array else []
	var unique_units := {}
	for v: Dictionary in stats:
		var lvv: Variant = v.get("level", null)
		if lvv == null:
			continue  # the Lua's `if v.level` gate (tally markers etc.)
		var un := str(v.get("unit", ""))
		if un == "" or DB.entry("units", un).is_empty():
			continue
		unique_units[un] = maxi(int(unique_units.get(un, 1)), int(lvv))
	var to_spawn: Array = []
	for un: String in unique_units.keys():
		var lv: int = int(unique_units[un])
		var uv: Variant = DB.get_stat("units", un, "unique", lv)
		var uwv: Variant = DB.get_stat("units", un, "unlock_wave", lv)
		to_spawn.append({"name": un, "level": lv,
			"unique": uv != null and bool(uv),
			"unlock_wave": int(uwv) if uwv != null else 1})
	to_spawn.sort_custom(func(a, b):
		if bool(a["unique"]) != bool(b["unique"]):
			return bool(a["unique"])
		return int(a["unlock_wave"]) < int(b["unlock_wave"]))
	# pad by repeating non-unique entries -- the Lua re-reads the array while appending, so copies breed copies until min is reached
	var min_n: int = int(DB.table("globals").get("min_units_in_wave_preview", 5))
	var max_n: int = int(DB.table("globals").get("max_units_in_wave_preview", 12))
	var num_insert := mini(min_n - to_spawn.size(), max_n - to_spawn.size())
	for i in range(maxi(num_insert, 0)):
		if i >= to_spawn.size():
			break
		var ud: Dictionary = to_spawn[i]
		if not bool(ud["unique"]):
			to_spawn.append(ud)
	# spawn in REVERSE index order: tree order keeps every preview unit behind the controls added after _select_bg while i=0 (nearest camera) draws last = on top
	var x_locs := [740.0, 825.0, 910.0]
	for ri in to_spawn.size():
		var i := to_spawn.size() - 1 - ri
		if i >= max_n:
			continue
		var ud2: Dictionary = to_spawn[i]
		var u := Unit.create(main, str(ud2["name"]), int(ud2["level"]), Unit.Team.ENEMY)
		u.ai_enabled = false
		u.is_prop = true  # menu prop: no health bar, no AI, no field queries
		u.facing = -1.0   # face the castle like the original's menu camera
		u.anim_lock = "win"
		u.position = Vector2(float(x_locs[i % 3]), 490.0 - i * 34.0)
		# no camera on this CanvasLayer: apply the menu camera's 2 screen-px-per-world scale manually
		u.scale = Vector2.ONE * 2.0
		target_host.add_child(u)
		# match the facing flip BEFORE set_process(false) freezes the per-tick flip (_ready ran at add_child, so _authored_facing is populated)
		if u.anim != null:
			u.anim.flip_h = u.facing * u._authored_facing < 0.0
		elif u.actor3d != null:
			u.actor3d.set_facing_flip(u.facing * u._authored_facing < 0.0)
		u.set_process(false)  # no _process ticks: no terrain snap, no movement
		if u.actor3d != null:
			if u.actor3d.has_clip("win"):
				u.actor3d.play_clip("win", true)
		elif u.anim != null and u.anim.sprite_frames.has_animation("win"):
			u.anim.play("win")

func _max_selected() -> int:
	var v: Variant = DB.table("globals").get("max_selected_units", 5)
	return int(v) if v != null else 5

func _toggle_troop(t: String) -> void:
	var sel: Array = GameState.selected_units.duplicate()
	if t in sel:
		sel.erase(t)
	elif GameState.current_wave < _unlock_wave(t):
		return
	elif sel.size() < _max_selected():
		sel.append(t)
	else:
		main.play_sfx("ui_disabled_click_02")
		return
	GameState.selected_units = sel
	_last_toggled_troop = t
	main.play_sfx("ui_button_02")
	_rebuild_troops_ui()

# ------------------------------------------------------------ select spells

var _card: Control = null  # unlocked-screen card

func _toggle_spell_pick(id: String) -> void:
	var sel: Array = GameState.selected_spells.duplicate()
	if id in sel:
		sel.erase(id)
	elif GameState.current_wave < int(DB.entry("spells", id).get("unlock_wave", 1)):
		return
	elif sel.size() < GameState.getNumSpellSlotsUnlocked():
		sel.append(id)
	else:
		main.play_sfx("ui_disabled_click_02")
		return
	GameState.selected_spells = sel
	_last_toggled_spell = id
	main.play_sfx("ui_button_02")
	_rebuild_spells_ui()

func _build_spells() -> void:
	_select_bg("Select Skills", func() -> void: _slide_out_select_panel(func() -> void: open_troops(false)))
	_rebuild_spells_ui()

func _rebuild_spells_ui() -> void:
	if _select_ui != null and is_instance_valid(_select_ui):
		_select_ui.queue_free()
	_select_ui = Control.new()
	_select_ui.size = Vector2(960, 640)
	_select_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_select_ui)

	var panel := TextureRect.new()
	panel.texture = _tex("res://assets/ui/hud/selection_box.webp")
	# side fix: expand/stretch BEFORE size (texture minimum clamp)
	panel.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	panel.stretch_mode = TextureRect.STRETCH_SCALE
	var portrait := PauseMenu.is_portrait(get_viewport())
	var pv2 := _is_portrait_v2()
	var is_mob_sel := PauseMenu.is_mobile() or pv2
	if pv2:
		# Mobile Portrait V2: match enlarged Select Troops panel 1:1 (x=8..656, y=-4..500), keeping enemy wave preview unobstructed.
		panel.size = Vector2(648.0, 504.0)
		panel.position = Vector2(8.0, -4.0)
	elif is_mob_sel:
		# Mobile Landscape: match Select Troops compact left panel (x=6..574) leaving enemy preview unobstructed.
		panel.size = Vector2(568.0, 514.0)
		panel.position = Vector2(6.0, 6.0)
	else:
		panel.position = Vector2((960.0 - 644.0) * 0.5, 4.0) if portrait else Vector2(4.0, 4.0)
		panel.size = Vector2(644, 516)
	_select_ui.add_child(panel)
	_select_panel = panel
	if _animate_select_in:
		_animate_select_in = false
		_slide_in_select_panel(panel)
	var header := _mk_label("Select Skills", 34 if pv2 else (28 if is_mob_sel else 26), Color.WHITE)
	header.add_theme_constant_override("outline_size", 4)
	header.add_theme_color_override("font_outline_color", Color(0.05, 0.05, 0.05))
	header.position = Vector2(22, 6)
	header.size = Vector2(panel.size.x - 44.0, 44 if pv2 else 36)
	header.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	panel.add_child(header)

	# Symmetric grid centred inside selection_box.webp's dark inner rect (2x3 on Portrait V2, 3x2 on Landscape/Desktop)
	var cols := 2 if pv2 else 3
	var rows_n := 3 if pv2 else 2
	var cw := 286.0 if pv2 else (172.0 if is_mob_sel else 188.0)
	var ch := 136.0 if pv2 else (196.0 if is_mob_sel else 186.0)
	var gx := 16.0 if pv2 else (10.0 if is_mob_sel else 14.0)
	var gy := 10.0 if pv2 else (18.0 if is_mob_sel else 24.0)
	var origin_x := (panel.size.x - (float(cols) * cw + float(cols - 1) * gx)) * 0.5
	var inner_top := 54.0 if pv2 else 46.0
	var inner_h := (panel.size.y - inner_top - 16.0) if is_mob_sel else 450.0
	var origin_y := inner_top + (inner_h - (float(rows_n) * ch + float(rows_n - 1) * gy)) * 0.5
	var icon_sz := 122.0 if pv2 else (136.0 if is_mob_sel else 138.0)
	var icon_off := Vector2((cw - icon_sz) * 0.5, (ch - icon_sz) * 0.5)
	var pool := GameState.get_valid_spells()
	for i in pool.size():
		var id: String = str(pool[i]["name"])
		var entry := DB.entry("spells", id)
		if entry.is_empty():
			continue
		var unlock := int(entry.get("unlock_wave", 1))
		var c := i % cols
		var r := i / cols
		var cell := Control.new()
		cell.position = Vector2(origin_x + c * (cw + gx), origin_y + r * (ch + gy))
		cell.size = Vector2(cw, ch)
		panel.add_child(cell)

		var available: bool = GameState.current_wave >= unlock
		if not available:
			var pad := TextureRect.new()
			pad.texture = _tex(MENU_ART + "locked_icon.webp")
			# expand/stretch BEFORE size (see the troops grid note)
			pad.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			pad.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			pad.position = icon_off
			pad.size = Vector2(icon_sz, icon_sz)
			pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
			cell.add_child(pad)
			_preview_button(cell, id, "spells")
			continue
		var icon := _entry_icon(_cell_icon_uri(entry, id), Vector2(icon_sz, icon_sz))
		icon.position = icon_off
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(icon)
		if unlock == GameState.current_wave:
			_ribbon(icon)

		# picked: gold edge + dimmed icon; click toggles
		var selected: bool = id in GameState.selected_spells
		if selected:
			var edge := ColorRect.new()
			edge.color = Color(1.0, 0.85, 0.2)
			edge.position = Vector2(-2, -2)
			edge.size = Vector2(cw + 4, ch + 4)
			edge.z_index = -1
			edge.mouse_filter = Control.MOUSE_FILTER_IGNORE
			cell.add_child(edge)
			icon.self_modulate = Color(0.5, 0.5, 0.5)
		var pick := Button.new()
		pick.flat = true
		pick.modulate = Color(1, 1, 1, 0.0)
		pick.size = Vector2(cw, ch)
		_bind_press_tint(pick, cell)
		pick.pressed.connect(_toggle_spell_pick.bind(id))
		cell.add_child(pick)
		if id == _last_toggled_spell:
			_pulse_select_feedback(cell)

	# blank AND picked icons share the EXACT same rect; empty slots play the same denied SFX + bounce as troops.
	# On Mobile Portrait V2, shift the 2 skill slots left (centred at x=322, aligned with the 3+2 troops tray & clear of continue at x=654..946).
	var slots := GameState.getNumSpellSlotsUnlocked()
	var s_slot := 136.0 if pv2 else (96.0 if PauseMenu.is_mobile() else 84.0)
	var s_gap := 24.0 if pv2 else 12.0
	var s_x_sz := 48.0 if pv2 else 44.0
	var s_total_w := float(slots) * s_slot + float(maxi(slots - 1, 0)) * s_gap
	var s_x0 := (332.0 - s_total_w * 0.5) if pv2 else ((960.0 - s_total_w) * 0.5 if portrait else (14.0 if PauseMenu.is_mobile() else 18.0))
	var s_y := 532.0 if pv2 else (548.0 if portrait else (628.0 - s_slot if PauseMenu.is_mobile() else 544.0))
	for i in slots:
		if i < GameState.selected_spells.size():
			continue
		var blank := _plate_btn("icon_blank", HUD_ART, Vector2(s_slot, s_slot))
		blank.name = "EmptySpellSlot%d" % i
		blank.position = Vector2(s_x0 + i * (s_slot + s_gap), s_y)
		blank.pivot_offset = blank.size * 0.5
		blank.focus_mode = Control.FOCUS_NONE
		blank.pressed.connect(_empty_spell_slot.bind(blank))
		_select_ui.add_child(blank)
	for i in GameState.selected_spells.size():
		var id2: String = GameState.selected_spells[i]
		var slot_pos2 := Vector2(s_x0 + i * (s_slot + s_gap), s_y)
		var icon2 := _entry_icon(_cell_icon_uri(DB.entry("spells", id2), id2),
			Vector2(s_slot, s_slot))
		icon2.name = "PickedSpellSlot%d" % i
		icon2.position = slot_pos2
		_select_ui.add_child(icon2)
		var icon_hit2 := Button.new()
		icon_hit2.flat = true
		icon_hit2.focus_mode = Control.FOCUS_NONE
		icon_hit2.modulate = Color(1, 1, 1, 0.0)
		icon_hit2.size = Vector2(s_slot, s_slot)
		_bind_press_tint(icon_hit2, icon2)
		icon_hit2.pressed.connect(_toggle_spell_pick.bind(id2))
		icon2.add_child(icon_hit2)
		var xb2 := _mk_x_button_tex()
		xb2.size = Vector2.ONE * s_x_sz
		xb2.position = slot_pos2 + Vector2((s_slot - xb2.size.x) / 2.0, -xb2.size.y * 0.5)
		_select_ui.add_child(xb2)
		xb2.pressed.connect(_toggle_spell_pick.bind(id2))
		if id2 == _last_toggled_spell:
			_pulse_select_feedback(icon2)
	_last_toggled_spell = ""

func _empty_spell_slot(slot: TextureButton) -> void:
	if state != "spells" or slot.get_parent() != _select_ui:
		return
	_denied(slot)

# ---------------------------------------------------------------- unlocked

func _build_unlocked() -> void:
	var pv2 := _is_portrait_v2()
	var dim := ColorRect.new()
	dim.color = Color.BLACK
	if pv2:
		dim.position = Vector2(-960, -960)
		dim.size = Vector2(2880, 2880)
	else:
		dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(dim)

	var header := _mk_label("You Unlocked", 54 if pv2 else 32, Color.WHITE)
	header.add_theme_constant_override("outline_size", 8 if pv2 else 6)
	header.add_theme_color_override("font_outline_color", Color(0.05, 0.05, 0.05))
	# NO anchor preset here -- PRESET_CENTER_TOP against the empty parent rect landed the label off-screen; (360,8) is already dead-centre
	header.position = Vector2(100, -130) if pv2 else Vector2(360, 8)
	header.size = Vector2(760, 74) if pv2 else Vector2(240, 44)
	header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header.modulate.a = 0.0
	_root.add_child(header)
	var tw := create_tween()
	tw.tween_property(header, "modulate:a", 1.0, 0.25)  # AlphaAction(0.25)
	_show_unlock_card()

func _show_unlock_card() -> void:
	if _unlock_idx >= _pending_unlocks.size():
		return
	var item: Dictionary = _pending_unlocks[_unlock_idx]
	var id: String = str(item["name"])
	var cat: String = str(item["cat"])
	var entry: Dictionary = DB.entry(cat, id)
	main.play_sfx("ui_upgrade_01")

	var pv2 := _is_portrait_v2()
	var card := TextureRect.new()
	card.texture = _tex("res://assets/ui/hud/selection_box.webp")
	# expand/stretch MUST precede size -- the texture minimum clamps a size-first assignment and never shrinks back
	card.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	card.stretch_mode = TextureRect.STRETCH_SCALE
	card.size = Vector2(608, 533)  # 648x569 * ratio 0.46875 * 2 px/world — assets-*.lua:182
	card.position = Vector2(176, 80 if pv2 else 50)  # x centred; 11px above the Lua's C,C+(0,4) (y=61) so the continue plate clears the 640 canvas
	card.pivot_offset = card.size / 2.0
	card.scale = Vector2.ZERO
	_root.add_child(card)
	_card = card
	var unlock_sc := Vector2.ONE * 1.44 if pv2 else Vector2.ONE
	_card_motion(card, true, 0.25, unlock_sc)

	var icon := _entry_icon(_cell_icon_uri(entry, id), Vector2(120, 120))
	icon.position = Vector2(28, 56)
	card.add_child(icon)
	if cat == "units" and entry.get("iron_cost") != null:
		IronCost.new(icon,int(entry.iron_cost))

	var tl := _mk_label(str(entry.get("title", id)), 30, Color.WHITE)
	tl.position = Vector2(162, 56)
	tl.size = Vector2(370, 40)
	tl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(tl)
	var sub: String = "Skill" if bool(item.get("is_spell", false)) \
		else str(entry.get("unit_type", ""))
	var sl := _mk_label(sub, 20, Color(0.75, 0.75, 0.75))
	sl.position = Vector2(162, 96)
	sl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(sl)

	var desc: String = L10n.t(str(entry.get("description", "")))
	var unlock_lvl := GameState.get_castle_level(id) if str(entry.get("unit_type", "")) == "Castle Upgrade" else GameState.get_type_level(id)
	var dlc_note := _dlc_desc_line(id, maxi(unlock_lvl, 1))
	if not dlc_note.is_empty():
		desc += "\n" + dlc_note
	if desc != "":
		var dl := _mk_label(desc, 21, Color(1.0, 0.92, 0.55))
		dl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		dl.position = Vector2(29, 190)
		dl.size = Vector2(550, 120)
		dl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		dl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(dl)
		if str(entry.get("unit_type", "")) == "Castle Upgrade":
			var mb := _mk_label("*Must buy to use", 19, Color(1.0, 0.25, 0.25))
			mb.position = Vector2(29, 316)
			mb.size = Vector2(550, 26)
			mb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			mb.mouse_filter = Control.MOUSE_FILTER_IGNORE
			card.add_child(mb)

	var flavor: String = L10n.t(str(entry.get("flavor_text", "")))
	if flavor != "":
		var fl := _mk_label('"%s"' % flavor, 17, Color.WHITE)
		fl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		fl.position = Vector2(29, 375)
		fl.size = Vector2(550, 88)
		fl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		fl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(fl)

	# the continue plate straddles the frame's bottom lip; a card child so the scale tween carries it
	var cont := _plate_btn("continue_button", HUD_ART, Vector2(236, 86))
	cont.position = Vector2(186, 501)  # x: (608-236)/2; y: 533 - 32
	cont.pressed.connect(_on_unlock_continue)
	card.add_child(cont)

func _on_unlock_continue() -> void:
	if _card == null:
		return
	main.play_sfx("ui_button_02")
	var card := _card
	_card = null
	var tw := _card_motion(card,false,0.22)
	_unlock_tween = tw
	tw.tween_callback(func() -> void:
		if _unlock_tween == tw:
			_unlock_tween = null
		_advance_unlock())

func _advance_unlock() -> void:
	_unlock_idx += 1
	if _unlock_idx >= _pending_unlocks.size():
		_pending_unlocks = []
		if main.bridge_first_wave or (GameState.current_wave <= 3 and GameState.gold <= 0):
			GameState.try_auto_select_objects()
			_launch_wave()
			return
		transition(_return_from_unlock)
	else:
		transition(_show_unlock_card)

func _return_from_unlock() -> void:
	main.play_menu_music()
	state = "upgrades"
	_rebuild()

const CREDITS_SCROLL_SPEED := 30.0  # credits.lua:14 scroll_speed (px/s)

# credits.lua data transcribed verbatim; format tiers map to h1 45 / h2 27 / n 18 / small 12
const CREDITS_DATA := [
	{"tex": "logo.webp", "sz": Vector2(597, 288)},  # assets.textures.logo
	{"h1": "Backflip Studios"},
	{"sp": true},
	{"h2": "Executive Producer"}, {"n": "Julian Farrior"}, {"sp": true},
	{"h2": "Technical Director"}, {"n": "Dale Thoms"}, {"sp": true},
	{"h2": "Lead Game Designer"}, {"n": "Tom Blind"}, {"sp": true},
	{"h2": "Art Director"}, {"n": "Ryan Drag"}, {"sp": true},
	{"h2": "Project Manager"}, {"n": "Bryan Mashinter"}, {"sp": true},
	{"h2": "Game Programming"},
	{"n": "Mike Lewandowski"}, {"n": "Zack Smith"}, {"sp": true},
	{"h2": "Engine Programming"},
	{"n": "Justin Larrabee"}, {"n": "Kevin Depue"}, {"n": "Ambrose Krapacs"},
	{"n": "Nic Foster"}, {"n": "Curtis Bennett"}, {"sp": true},
	{"h2": "Additional Programming"},
	{"n": "Tye Hooley"}, {"n": "Addison LeMessurier"}, {"n": "Ethan Pendergraft"},
	{"n": "Kyle Roucis"}, {"sp": true},
	{"h2": "Live Producer"}, {"n": "Jess Harpley"}, {"sp": true},
	{"h2": "Game Design"}, {"n": "Ben Scott Harper"}, {"sp": true},
	{"h2": "Art"}, {"n": "Adam Roark"}, {"n": "Tommy Zhou"}, {"sp": true},
	{"h2": "Additional Art"},
	{"n": "Annie Fodge"}, {"n": "James Larson"}, {"n": "Thomas Olson"},
	{"n": "Brian Vinton"}, {"sp": true},
	{"h2": "Sound & Music"}, {"n": "Aubrey Hodges"}, {"sp": true},
	{"h2": "Director of QA & CS"}, {"n": "Ron Clement"}, {"sp": true},
	{"h2": "QA Manager"}, {"n": "Blaine Loder"}, {"sp": true},
	{"h2": "Lead Product QA"}, {"n": "Jordan Sindelar"}, {"sp": true},
	{"h2": "QA"},
	{"n": "Colby Chavez"}, {"n": "Austin Childers"}, {"n": "Cameron Conrad"},
	{"n": "Lauren Cordani"}, {"n": "Martine Della Ruffa"}, {"n": "Adam Dyer"},
	{"n": "Max Esayev"}, {"n": "Omar Guzman"}, {"n": "Cyndi Jolley"},
	{"n": "Donny Long"}, {"n": "Igor Lobodyuk"}, {"n": "Bob McCabe"},
	{"n": "Aileen McCollum"}, {"n": "Aaron McCormick"}, {"n": "Greg McQueen"},
	{"n": "Nick Medlock"}, {"n": "Justin Mercier"}, {"n": "Tim Michaud"},
	{"n": "Jerry Moncrief"}, {"n": "Geoff Moyer"}, {"n": "Evan Newton"},
	{"n": "Kyle Oswald"}, {"n": "Sean Prahinski"}, {"n": "Jennifer Reed"},
	{"n": "Justin Seabourn"}, {"n": "Russ Slough"}, {"n": "Doug Summers"},
	{"n": "Patrick Tompkins"}, {"n": "William Voss"}, {"n": "Michael Walters"},
	{"n": "Erin Whitehorse"}, {"n": "Nick Wilcox"}, {"sp": true},
	{"h2": "CS Lead"}, {"n": "Mike McGovern"}, {"sp": true},
	{"h2": "Customer Service"},
	{"n": "Brandy Long"}, {"n": "Rachel Medrano"}, {"n": "Craig Neff"},
	{"sp": true},
	{"h2": "Special Thanks"},
	{"n": "Jim Packer"}, {"n": "Aaron Berndtson"}, {"n": "Juli Logemann"},
	{"n": "Lucy Lathan"}, {"n": "Linda Kim"}, {"sp": true},
	{"tex": "granny_logo.webp", "sz": Vector2(298, 179)},
	{"small": "Uses Granny Animation."},
	{"small": "Copyright (C) 1999-2010 by RAD Game Tools, Inc."},
	{"sp": true},
	{"tex": "mgm_logo_bw.webp", "sz": Vector2(480, 312)},
	{"small": "ARMY OF DARKNESS TM & (C) 1993 Orion Pictures Corporation."},
	{"small": "(C) 2012 Metro-Goldwyn-Mayer Studios Inc. All Rights Reserved."},
	{"sp": true},
]

var _credits_tween: Tween = null  # the scroll + end-sequence chain

func _build_credits() -> void:
	## full-screen black window (tap anywhere quits); the column scrolls up, stinger + 4 s hold at the end, then quit
	var bg := ColorRect.new()
	bg.color = Color.BLACK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_STOP
	bg.gui_input.connect(func(ev: InputEvent) -> void:
		if (ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and ev.pressed) \
				or (ev is InputEventScreenTouch and ev.pressed):
			_quit_credits())
	_root.add_child(bg)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.custom_minimum_size = Vector2(960, 0)
	for e: Dictionary in CREDITS_DATA:
		var child: Control
		if e.has("tex"):
			var tr := TextureRect.new()
			tr.texture = _tex(MENU_ART + str(e["tex"]))
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			tr.custom_minimum_size = e["sz"]
			tr.size = e["sz"]
			tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
			child = tr
		else:
			var sz := 18
			var text := ""
			if e.has("h1"):
				sz = 45
				text = str(e["h1"])
			elif e.has("h2"):
				sz = 27
				text = str(e["h2"])
			elif e.has("n"):
				sz = 18
				text = str(e["n"])
			else:  # "sp" / "small": heading3, 18 x 0.66 = 11.88 -> 12
				sz = 12
				text = " " if e.has("sp") else str(e["small"])
			var lbl := _bold_label(text, sz, Color.WHITE)
			lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			child = lbl
		child.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		col.add_child(child)
	_root.add_child(col)

	# starts below the screen, stops with the last line on the top edge; the duration is DERIVED, not hand-tuned
	var scroll_height := col.get_combined_minimum_size().y + 640.0
	var speed := CREDITS_SCROLL_SPEED
	if Dbg.args.has("creditsspeed"):
		speed = maxf(float(Dbg.args["creditsspeed"]), 1.0)  # screenshot aid
		print("[credits] content=%.0fpx scroll=%.0fs at %.0f px/s (dbg override)" % [
			scroll_height - 640.0, scroll_height / speed, speed])
	col.position = Vector2(0, 640.0)
	_credits_tween = create_tween()
	_credits_tween.tween_property(col, "position:y", 640.0 - scroll_height,
		scroll_height / speed).set_trans(Tween.TRANS_LINEAR)
	_credits_tween.tween_callback(func() -> void:
		main.play_sfx("objects_level_outros_ash_boomstick"))
	_credits_tween.tween_interval(4.0)  # creditsmenu.lua:191-194 hold
	_credits_tween.tween_callback(_quit_credits)

func _kill_credits_roll() -> void:
	## a tap-exit must stop the chain, or the dead roll would yank the flow back to the main menu mid-game
	if _credits_tween != null and _credits_tween.is_valid():
		_credits_tween.kill()
	_credits_tween = null

func _quit_credits() -> void:
	## wave-50 / wave-100 path routes to the title; the options re-watch routes BACK to options (both via Loading transition)
	if loading:
		return
	_kill_credits_roll()
	var from := _credits_from
	_credits_from = ""
	transition(func() -> void:
		_clear_root()
		if from == "options":
			open_options()
		else:
			open_main_menu())

# reset-confirm popup state; non-null only while it is up
var _reset_popup: Control = null

func reset_popup_open() -> bool:
	return _reset_popup != null

func _build_options() -> void:
	## the EN background art ships the "OPTIONS" header baked in
	_painted_stage("options")
	if L10n.index > 0:
		var clean_bg := _tex(MENU_ART + "options_screen_bg_clean.webp")
		if clean_bg != null and _bg_bleed != null:
			_set_bleed_bg(clean_bg)
		var panel := Control.new()
		panel.name = "OptionsHeading"
		panel.position = Vector2(0, 0)
		panel.size = Vector2(440, 150)
		panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_art_layer.add_child(panel)
		var title := _shop_text(panel, "Options", Rect2(20, 14, 380, 118), 78, Color("c45cff"))
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		L10n.relief(title, Color("c45cff"))
		title.add_theme_color_override("font_outline_color", Color(0.05, 0.02, 0.08, 1.0))
		title.add_theme_constant_override("outline_size", 12)
		title.add_theme_color_override("font_shadow_color", Color(0.06, 0.02, 0.10, 0.95))
		title.add_theme_constant_override("shadow_offset_x", 3)
		title.add_theme_constant_override("shadow_offset_y", 4)
	var pv2 := _is_portrait_v2()
	# TOP-RIGHT corner with clean breathing margin (clear of macOS notch / Dynamic Island and OPTIONS header)
	var back := _plate_btn("back_button", MENU_ART, Vector2(172, 80) if pv2 else (Vector2(139, 75) * ART_PX))
	back.position = Vector2(960.0 - back.size.x - 18.0, 16.0 if pv2 else 12.0)
	back.pressed.connect(_on_options_back)
	_root.add_child(back)

	var pm: PauseMenu = main.pause_menu
	pm.sync_from_buses()
	var col_x := 20.0
	var col_w := 540.0 if pv2 else 456.0
	var toggle_w := 262.0 if pv2 else 222.0
	var toggle_h := 100.0 if pv2 else 98.0
	var opt_top := 148.0
	_add_options_toggle_rect(MENU_ART + "music_button", Rect2(col_x, opt_top, toggle_w, toggle_h),
		pm.music_on, func() -> void: pm.set_music(not pm.music_on))
	_add_options_toggle_rect(MENU_ART + "sound_button", Rect2(col_x + toggle_w + (16.0 if pv2 else 12.0), opt_top, toggle_w, toggle_h),
		pm.sound_on, func() -> void: pm.set_sound(not pm.sound_on))

	var style_opt_main := func(b: Button) -> void:
		b.add_theme_font_override("font", L10n.serif)
		b.add_theme_font_size_override("font_size", (32 if L10n.index > 0 else 28) if pv2 else (28 if L10n.index > 0 else 25))
		L10n.relief(b, Color("fff6e2"))
		b.add_theme_color_override("font_hover_color", Color("ffdb58"))
		b.add_theme_constant_override("outline_size", 6)

	var btn_h := 74.0 if pv2 else 62.0
	var btn_step := 84.0 if pv2 else 74.0
	var btn_y0 := 262.0 if pv2 else 260.0
	var language := _opt_btn(L10n.t("Language") + "  •  " + L10n.NAMES[L10n.index], Vector2(col_w, btn_h))
	language.name = "Language"
	style_opt_main.call(language)
	language.position = Vector2(col_x, btn_y0)
	language.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		L10n.select((L10n.index+1)%3)
		_rebuild())
	_root.add_child(language)
	var settings := _opt_btn("Game Settings", Vector2(col_w, btn_h))
	style_opt_main.call(settings)
	settings.position = Vector2(col_x, btn_y0 + btn_step)
	settings.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		_build_display_options_panel(pm))
	_root.add_child(settings)
	var saves_btn := _opt_btn("Save Files", Vector2(col_w, btn_h))
	saves_btn.name = "SaveFiles"
	style_opt_main.call(saves_btn)
	saves_btn.position = Vector2(col_x, btn_y0 + btn_step * 2.0)
	saves_btn.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		_saves_panel())
	_root.add_child(saves_btn)

	var active_save_name := GameState.active_slot_name
	if active_save_name == "Default Save":
		active_save_name = L10n.t("Default Save")
	var save_pill := PanelContainer.new()
	save_pill.name = "ActiveSavePill"
	save_pill.position = Vector2(col_x, (btn_y0 + btn_step * 3.0) if pv2 else 482.0)
	save_pill.size = Vector2(col_w, 50 if pv2 else 40)
	save_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pill_style := StyleBoxFlat.new()
	pill_style.bg_color = Color(0.07, 0.07, 0.09, 0.80)
	pill_style.border_color = Color(0.58, 0.52, 0.36, 0.85)
	pill_style.set_border_width_all(2)
	pill_style.set_corner_radius_all(5)
	pill_style.set_content_margin_all(4)
	save_pill.add_theme_stylebox_override("panel", pill_style)
	_root.add_child(save_pill)
	var active_save_lbl := _mk_label("★  " + (L10n.t("Current Save: %s") % active_save_name), 24 if pv2 else 19, Color("ffe282"))
	active_save_lbl.name = "ActiveSaveLabel"
	active_save_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	active_save_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	active_save_lbl.clip_text = true
	L10n.relief(active_save_lbl, Color("ffe282"))
	save_pill.add_child(active_save_lbl)

	# Right column: uniform balanced stone plaques in Chinese, original painted proportions in English
	# In Portrait V2, keep right column at x>=584 so EndlessScore (x=20..560) is 100% unobstructed.
	var right_x := 940.0
	var is_cjk := L10n.index > 0
	var intro := TextureButton.new()
	intro.name = "ReplayIntro"
	intro.texture_normal = _tex(MENU_ART + "intro_button.webp")
	intro.ignore_texture_size = true
	intro.stretch_mode = TextureButton.STRETCH_SCALE
	intro.size = (Vector2(344, 84) if is_cjk else (Vector2(168, 89) * ART_PX * 1.12)) if pv2 else (Vector2(268, 78) if is_cjk else (Vector2(168, 89) * ART_PX))
	intro.position = Vector2(right_x - intro.size.x, (370.0 if is_cjk else (454.0 - intro.size.y)) if pv2 else (352.0 if is_cjk else (438.0 - intro.size.y)))
	# the plate ALWAYS replays (no has_seen_intro gate); the options screen never closes
	L10n.plate(intro,"intro_button")
	_bind_press_tint(intro)
	intro.pressed.connect(_play_intro.bind("options"))
	_root.add_child(intro)

	var credits := _plate_btn("credits_button", MENU_ART, (Vector2(344, 84) if is_cjk else (Vector2(220, 93) * ART_PX * 1.12)) if pv2 else (Vector2(268, 78) if is_cjk else (Vector2(220, 93) * ART_PX)))
	credits.position = Vector2(right_x - credits.size.x, (468.0 if is_cjk else (552.0 - credits.size.y)) if pv2 else (444.0 if is_cjk else (530.0 - credits.size.y)))
	credits.pressed.connect(_on_options_credits)
	_root.add_child(credits)

	var reset := _plate_btn("reset_game_button", MENU_ART,
		(Vector2(344, 84) if is_cjk else (Vector2(308, 96) * ART_PX * 1.10)) if pv2 else (Vector2(268, 78) if is_cjk else (Vector2(308, 96) * ART_PX)))  # :200-216 reset_data_button
	reset.name = "ResetGame"
	reset.position = Vector2(right_x - reset.size.x, (566.0 if is_cjk else (650.0 - reset.size.y)) if pv2 else (536.0 if is_cjk else (626.0 - reset.size.y)))
	reset.pressed.connect(_open_reset_popup)
	_root.add_child(reset)

	# only while endless or insane is unlocked; aligned cleanly with the left column and clear of right-side buttons
	if GameState.is_endless_unlocked() or GameState.is_insane_unlocked():
		var sw := TextureRect.new()
		sw.texture = _tex(HUD_ART + "coin_box.webp")
		sw.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		sw.stretch_mode = TextureRect.STRETCH_SCALE
		sw.name = "EndlessScore"
		sw.size = Vector2(col_w, 74 if pv2 else 62)
		sw.position = Vector2(col_x, (save_pill.position.y + save_pill.size.y + 12.0) if pv2 else 552.0)
		sw.z_index = 1
		sw.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_root.add_child(sw)
		var show_insane := GameState.is_insane_active()
		var best_val := GameState.insane_best if show_insane else GameState.endless_best
		var digits := "%09d" % best_val
		var grouped := digits
		var split_at := digits.length() - 3
		while split_at > 0:
			grouped = grouped.insert(split_at, " ")
			split_at -= 3
		var score_fmt := "Insane: %s" if show_insane else "Score: %s"
		var sc := _serif(L10n.t(score_fmt) % grouped, (32 if digits.length() <= 9 else 26) if pv2 else (26 if digits.length() <= 9 else 22), Color.WHITE)
		L10n.relief(sc, Color("ff7b72") if show_insane else Color("fff8e8"))
		sc.add_theme_constant_override("outline_size", 5)
		sc.position = Vector2(10, 0)
		sc.size = sw.size - Vector2(20, 0)
		sc.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		sc.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		sc.mouse_filter = Control.MOUSE_FILTER_IGNORE
		sw.add_child(sc)

func _add_options_toggle_rect(art: String, rect: Rect2, on_now: bool,
		press: Callable) -> void:
	var btn := TextureButton.new()
	btn.texture_normal = _tex(art + ".webp")
	btn.ignore_texture_size = true
	btn.stretch_mode = TextureButton.STRETCH_SCALE
	btn.size = rect.size
	btn.position = rect.position
	L10n.plate(btn,art.get_file())
	_bind_press_tint(btn)
	btn.pressed.connect(press)
	_root.add_child(btn)
	var ck := TextureRect.new()
	ck.texture = _tex(MENU_ART + "check.webp")  # textures.check_mark 84x82
	ck.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ck.stretch_mode = TextureRect.STRETCH_SCALE
	ck.size = Vector2(72, 70) * ART_PX
	ck.position = Vector2(btn.size.x - ck.size.x - 6.0, (btn.size.y - ck.size.y) / 2.0)
	ck.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ck.visible = on_now
	btn.add_child(ck)
	# re-sync THIS check mark after a flip -- the PauseMenu one is separate
	btn.pressed.connect(func() -> void:
		var pm: PauseMenu = main.pause_menu
		ck.visible = pm.music_on if art.contains("music") else pm.sound_on)

func _jump_to_wave(wave_num: int, open_shop := true) -> void:
	_thumb_dragging = false
	_shop_press_active = false
	_shop_press_scrolled = false
	_shop_touch = -1
	main.play_sfx("ui_button_02")
	var clamped := clampi(wave_num, 1, GameState.active_final_wave() + 1)
	GameState.current_wave = clamped
	GameState.apply_trial_levels()
	if clamped > GameState.FINAL_WAVE:
		GameState.unlock_endless()
	if GameState.dlc_content and clamped > GameState.DLC_FINAL_WAVE:
		GameState.unlock_insane()
	GameState.save()
	if open_shop:
		open_upgrades()
	else:
		_rebuild()

func _has_active_modal() -> bool:
	var kept: Array[Control] = []
	for m in _active_modals:
		if is_instance_valid(m) and not m.is_queued_for_deletion():
			kept.append(m)
	_active_modals = kept
	return not _active_modals.is_empty()

func _dismiss_top_modal() -> void:
	if not _has_active_modal():
		return
	var top: Control = _active_modals.pop_back()
	if is_instance_valid(top):
		DisplayServer.virtual_keyboard_hide()
		top.queue_free()

func _settings_card(height: float, width := 596.0) -> TextureRect:
	var dim := ColorRect.new()
	dim.position = Vector2(-960, -960)
	dim.size = Vector2(2880, 2560)
	dim.color = Color(0,0,0,0.72)
	dim.z_index = Z_MODAL + _active_modals.size() * 10
	dim.gui_input.connect(func(ev: InputEvent) -> void:
		if (ev is InputEventMouseButton and ev.pressed) or (ev is InputEventScreenTouch and ev.pressed):
			var vp := get_viewport()
			if vp != null and vp.gui_get_focus_owner() is LineEdit:
				vp.gui_release_focus()
				DisplayServer.virtual_keyboard_hide())
	_root.add_child(dim)
	_active_modals.append(dim)
	var frame := TextureRect.new()
	frame.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	frame.texture = _tex(HUD_ART+"selection_box.webp")
	frame.size = Vector2(width, height)
	frame.position = -dim.position + (Vector2(960,640)-frame.size)*0.5
	frame.pivot_offset = frame.size*0.5
	frame.scale = Vector2.ONE*0.08
	frame.gui_input.connect(func(ev: InputEvent) -> void:
		if (ev is InputEventMouseButton and ev.pressed) or (ev is InputEventScreenTouch and ev.pressed):
			var vp := get_viewport()
			if vp != null and vp.gui_get_focus_owner() is LineEdit:
				vp.gui_release_focus()
				DisplayServer.virtual_keyboard_hide())
	dim.add_child(frame)
	var card_sc := Vector2.ONE
	if _is_portrait_v2():
		var max_h := maxf(_safe_frame.size.y - 96.0, 960.0) if _safe_frame != null else 1400.0
		var s := minf(clampf(906.0 / maxf(width, 1.0), 1.0, 1.48), max_h / maxf(height, 1.0))
		card_sc = Vector2.ONE * s
	_card_motion(frame, true, 0.21, card_sc)
	return frame

func _trial_change(field: LineEdit, delta: int, low: int, high: int) -> void:
	var current := field.text.to_int() if field.text.is_valid_int() else int(field.placeholder_text)
	field.text = str(clampi(current + delta,low,high))
	if delta != 0:
		main.play_sfx("ui_button_02")

func _fit_btn_font(btn: Button, start_px: int, min_px := 11, pad_x := 22.0) -> void:
	## Fit button text cleanly inside its stone bevel so EN / TC / SC never clip or spill outside borders.
	if btn == null:
		return
	var f: Font = btn.get_theme_font("font")
	var avail := maxf(btn.custom_minimum_size.x - pad_x, 24.0)
	var px := start_px
	while px > min_px and f != null and f.get_string_size(btn.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x > avail:
		px -= 1
	btn.add_theme_font_size_override("font_size", px)

func _fit_label_font(lbl: Label, start_px: int, max_w: float, min_px := 11) -> void:
	if lbl == null:
		return
	var f: Font = lbl.get_theme_font("font")
	var px := start_px
	while px > min_px and f != null and f.get_string_size(lbl.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x > max_w:
		px -= 1
	lbl.add_theme_font_size_override("font_size", px)

func _trial_toggle(on: bool, caption: String) -> Button:
	var is_mob := PauseMenu.is_mobile() or _is_portrait_v2()
	var w := 204 if is_mob else 194
	var h := 62 if is_mob else 54
	var b := _opt_btn("", Vector2(w, h))
	b.toggle_mode = true
	b.button_pressed = on
	b.accessibility_name = L10n.t(caption)
	var txt_x := 52.0
	var txt_w := float(w) - txt_x - 8.0
	var label := _serif(caption, 19 if is_mob else 17, Color("ffe58a") if on else Color("e5ded2"))
	label.position = Vector2(txt_x, 0)
	label.size = Vector2(txt_w, h)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.clip_text = true
	_fit_label_font(label, 19 if is_mob else 17, txt_w, 13)
	b.add_child(label)
	b.draw.connect(func() -> void:
		var box_sz := 30.0 if is_mob else 28.0
		var box_y := (float(h) - box_sz) * 0.5
		var rect := Rect2(14, box_y, box_sz, box_sz)
		b.draw_rect(rect,Color("151311"))
		b.draw_rect(rect,Color("ffcf56") if b.button_pressed else Color("d1b378"),false,3.0)
		if b.button_pressed:
			b.draw_polyline(PackedVector2Array([Vector2(rect.position.x + 5, rect.position.y + box_sz * 0.5), Vector2(rect.position.x + box_sz * 0.43, rect.position.y + box_sz * 0.78), Vector2(rect.position.x + box_sz * 0.86, rect.position.y + box_sz * 0.21)]), Color("ffe074"), 4.5, true)
		else:
			b.draw_line(Vector2(rect.position.x + 6, rect.position.y + box_sz * 0.5), Vector2(rect.position.x + box_sz - 6.0, rect.position.y + box_sz * 0.5), Color("a89f90"), 3, true))
	b.toggled.connect(func(active: bool) -> void:
		label.add_theme_color_override("font_color", Color("ffe58a") if active else Color("e5ded2"))
		b.release_focus()
		b.queue_redraw()
		main.play_sfx("ui_button_02"))
	return b

func _trial_number(row: HBoxContainer, money: bool, initial: int, check: Button = null, wave_override := -1) -> LineEdit:
	var caption := "Custom gold" if money else "Upgrade level"
	var low := 0 if money else 1
	var high := 99999999 if money else GameState.max_custom_level(wave_override)
	var is_mob := PauseMenu.is_mobile() or _is_portrait_v2()
	var h := 62 if is_mob else 54
	var step_w := 54 if is_mob else 48
	var field := LineEdit.new()
	field.name = "Gold" if money else "Level"
	field.alignment = HORIZONTAL_ALIGNMENT_CENTER
	field.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	field.keep_editing_on_text_submit = false
	field.max_length = 8 if money else 2
	field.text = str(initial)
	field.placeholder_text = field.text
	field.accessibility_name = L10n.t(caption)
	var field_w := 214 if (money and is_mob) else (208 if money else (136 if is_mob else 136))
	field.custom_minimum_size = Vector2(field_w, h)
	field.add_theme_font_override("font", L10n.serif)
	field.add_theme_font_size_override("font_size", 22 if is_mob else 19)
	field.add_theme_color_override("font_color", Color("ffdf89"))
	field.select_all_on_focus = true
	if check:
		field.text_changed.connect(func(_text: String) -> void:
			check.set_pressed_no_signal(true)
			check.queue_redraw())
	field.text_submitted.connect(func(_text: String) -> void:
		main.play_sfx("ui_button_02")
		_trial_change(field, 0, low, high)
		field.release_focus()
		DisplayServer.virtual_keyboard_hide())
	field.focus_exited.connect(func() -> void:
		_trial_change(field, 0, low, high)
		DisplayServer.virtual_keyboard_hide())
	var step_unit := 1000 if money else 1
	for direction in [-1,1]:
		var step := _wave_step(direction, step_w)
		step.custom_minimum_size = Vector2(step_w, h)
		step.size = Vector2(step_w, h)
		step.name = "Decrease" if direction < 0 else "Increase"
		step.accessibility_name = L10n.t(caption) + (" −" if direction < 0 else " +")
		step.pressed.connect(func() -> void:
			DisplayServer.virtual_keyboard_hide()
			if check:
				check.set_pressed_no_signal(true)
				check.queue_redraw()
			_trial_change(field, direction * step_unit, low, high))
		row.add_child(step)
		if direction < 0:
			row.add_child(field)
	if not money:
		var max_btn := _opt_btn("Max", Vector2(72 if is_mob else 66, h))
		max_btn.name = "MaxLevel"
		_fit_btn_font(max_btn, 18 if is_mob else 16, 13, 14.0)
		max_btn.pressed.connect(func() -> void:
			DisplayServer.virtual_keyboard_hide()
			if check:
				check.set_pressed_no_signal(true)
				check.queue_redraw()
			field.text = str(high)
			main.play_sfx("ui_button_02"))
		row.add_child(max_btn)
	# Explicit "Done" (完成) button so iOS/Android numeric keypad users can always confirm & close the keyboard cleanly.
	var done_btn := _opt_btn("Done", Vector2(74 if is_mob else 58, h), true)
	done_btn.name = "DoneInput"
	_fit_btn_font(done_btn, 18 if is_mob else 15, 12, 14.0)
	done_btn.visible = is_mob
	field.focus_entered.connect(func() -> void:
		if is_mob:
			done_btn.visible = true)
	done_btn.pressed.connect(func() -> void:
		_trial_change(field, 0, low, high)
		field.release_focus()
		DisplayServer.virtual_keyboard_hide()
		main.play_sfx("ui_button_02"))
	row.add_child(done_btn)
	return field

func _build_trial_actions() -> void:
	if not GameState.trial_active():
		return
	var pv2 := _is_portrait_v2()
	var mobile := PauseMenu.is_mobile()
	var bar := HBoxContainer.new()
	bar.name = "TrialActions"
	bar.position = Vector2(130, 646) if pv2 else (Vector2(280,552) if mobile else Vector2(393,556))
	bar.size = Vector2(700, 68) if pv2 else Vector2(330,68)
	bar.alignment = BoxContainer.ALIGNMENT_CENTER
	bar.add_theme_constant_override("separation", 18 if pv2 else 8)
	_root.add_child(bar)
	for money in [true,false]:
		if not (GameState.trial_gold if money else GameState.trial_levels):
			continue
		var action := L10n.stone_button("Custom gold" if money else "All levels", Vector2(336, 68) if pv2 else Vector2(159,68), true)
		action.name = "EditGold" if money else "EditLevels"
		action.accessibility_name = L10n.t("Custom gold" if money else "Set all levels")
		action.add_theme_font_override("font",L10n.serif)
		action.add_theme_font_size_override("font_size", (28 if L10n.index > 0 else 24) if pv2 else (25 if L10n.index > 0 else 20))
		L10n.relief(action,Color("ffe282"))
		_bind_press_tint(action)
		action.pressed.connect(_open_shop_trial.bind(money))
		bar.add_child(action)

func _open_shop_trial(money: bool) -> void:
	if state != "upgrades" or is_instance_valid(_shop_trial) or is_instance_valid(_detail):
		return
	if not (GameState.trial_gold if money else GameState.trial_levels):
		return
	main.play_sfx("ui_button_02")
	_shop_touch = -1
	_thumb_dragging = false
	_shop_press_active = false
	var is_mob := PauseMenu.is_mobile() or _is_portrait_v2()
	var card_w := 660.0 if is_mob else 596.0
	var card := _settings_card(396.0 if is_mob else 360.0, card_w)
	_shop_trial = card
	var v := VBoxContainer.new()
	v.position = Vector2(44, 40 if is_mob else 44)
	v.size = Vector2(card_w - 88.0, 316 if is_mob else 272)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 14 if is_mob else 12)
	card.add_child(v)
	var heading := _serif("Custom gold" if money else "Set all levels", 32 if is_mob else 30, Color("ffda62"))
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(heading)
	var hint := _mk_label("Set the current gold balance." if money else "Applies to all unlocked upgrades up to each item's limit.", 19 if is_mob else 17, Color.WHITE)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(hint)
	var shop_safe_note := _mk_label("Enabling Custom Gold or Levels will not affect your original saved progress.", 14 if is_mob else 12, Color("cfc5b0"))
	shop_safe_note.name = "CustomSafeNote"
	shop_safe_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	shop_safe_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(shop_safe_note)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 10 if is_mob else 12)
	v.add_child(row)
	var field := _trial_number(row, money, GameState.gold if money else GameState.trial_level)
	field.custom_minimum_size.x = (224 if money else 156) if is_mob else (210 if money else 148)
	field.add_theme_font_size_override("font_size", 27 if is_mob else 25)
	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 16)
	v.add_child(actions)
	var act_w := 268 if is_mob else 242
	var act_h := 62 if is_mob else 56
	var cancel := _opt_btn(L10n.t("Cancel"), Vector2(act_w, act_h))
	cancel.name = "Cancel"
	cancel.add_theme_font_size_override("font_size", 23 if is_mob else 21)
	cancel.pressed.connect(_dismiss_trial.bind(card, "ui_button_02"))
	actions.add_child(cancel)
	var apply := _opt_btn(L10n.t("Apply"), Vector2(act_w, act_h))
	apply.name = "Apply"
	apply.add_theme_font_size_override("font_size", 23 if is_mob else 21)
	apply.pressed.connect(func() -> void:
		if _shop_trial != card:
			return
		DisplayServer.virtual_keyboard_hide()
		_trial_change(field,0,0 if money else 1,99999999 if money else GameState.max_custom_level())
		if money:
			GameState.edit_trial_gold(field.text.to_int())
		else:
			GameState.edit_trial_levels(field.text.to_int())
		var offset := _shop_scroll.scroll_vertical
		_dismiss_trial(card, "ui_upgrade_05")
		_rebuild()
		_shop_scroll.set_deferred("scroll_vertical",offset))
	actions.add_child(apply)

func _trial_panel(wave_override := -1) -> void:
	if is_instance_valid(_root.find_child("TrialSettings",true,false)):
		return
	main.play_sfx("ui_button_02")
	var is_mob := PauseMenu.is_mobile() or _is_portrait_v2()
	var card_w := 716.0 if is_mob else 596.0
	var card_h := 496.0 if is_mob else 454.0
	var shade := _settings_card(card_h, card_w)
	var v := VBoxContainer.new()
	v.name = "TrialSettings"
	v.position = Vector2(38, 36 if is_mob else 40)
	v.size = Vector2(card_w - 76.0, card_h - 72.0)
	v.add_theme_constant_override("separation", 16 if is_mob else 14)
	shade.add_child(v)
	var heading := _serif("CUSTOM SETTINGS", 28 if is_mob else 25, Color.GOLD)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(heading)
	var hint := _mk_label("Changes save to your current file. Turn both off to restore pre-custom progress.", 17 if is_mob else 15, Color.WHITE)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(hint)
	var eff_max_lvl := GameState.max_custom_level(wave_override)
	var init_lvl := clampi(GameState.trial_level, 1, eff_max_lvl)
	var switches: Array[Button] = []
	var values: Array[LineEdit] = []
	for i in 2:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		v.add_child(row)
		var caption := "Custom gold" if i == 0 else "Upgrade level"
		var check := _trial_toggle(GameState.trial_gold if i == 0 else GameState.trial_levels, caption)
		check.name = "EnableGold" if i == 0 else "EnableLevel"
		row.add_child(check)
		switches.append(check)
		values.append(_trial_number(row, i == 0, GameState.trial_amount if i == 0 else init_lvl, check, wave_override))
	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 14 if is_mob else 12)
	v.add_child(actions)
	var safe_note := _mk_label("Enabling Custom Gold or Levels will not affect your original saved progress.", 14 if is_mob else 12, Color("cfc5b0"))
	safe_note.name = "TrialSafeNote"
	safe_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	safe_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(safe_note)
	var has_backup := GameState.has_custom_backup()
	var btn_w := (200 if has_backup else 304) if is_mob else (164 if has_backup else 252)
	var btn_h := 60 if is_mob else 50
	var cancel := _opt_btn("Cancel", Vector2(btn_w, btn_h))
	_fit_btn_font(cancel, 22 if is_mob else 19, 14)
	cancel.pressed.connect(_dismiss_trial.bind(shade, "ui_button_02"))
	actions.add_child(cancel)
	var apply := _opt_btn("Apply", Vector2(btn_w, btn_h))
	_fit_btn_font(apply, 22 if is_mob else 19, 14)
	apply.pressed.connect(func() -> void:
		DisplayServer.virtual_keyboard_hide()
		_trial_change(values[0],0,0,99999999)
		_trial_change(values[1],0,1,GameState.max_custom_level(wave_override))
		var any_on := switches[0].button_pressed or switches[1].button_pressed
		GameState.configure_trial(switches[0].button_pressed,int(values[0].text),switches[1].button_pressed,int(values[1].text),wave_override)
		_dismiss_trial(shade, "ui_upgrade_05" if any_on else "ui_button_02"))
	actions.add_child(apply)
	if has_backup:
		var restore := _opt_btn("Restore", Vector2(btn_w, btn_h))
		restore.name = "RestoreBackup"
		_fit_btn_font(restore, 22 if is_mob else 19, 14)
		restore.pressed.connect(func() -> void:
			GameState.restore_custom_backup()
			main.play_sfx("ui_upgrade_01")
			_dismiss_trial(shade, ""))
		actions.add_child(restore)

func _saves_panel() -> void:
	if is_instance_valid(_root.find_child("SavesManager", true, false)):
		return
	var is_mob := PauseMenu.is_mobile() or _is_portrait_v2()
	var card_w := 696.0 if is_mob else 596.0
	var card_h := 604.0 if is_mob else 576.0
	var content_w := card_w - 88.0
	var shade := _settings_card(card_h, card_w)
	var v := VBoxContainer.new()
	v.name = "SavesManager"
	v.position = Vector2(44, 34 if is_mob else 38)
	v.size = Vector2(content_w, card_h - 68.0 if is_mob else 500.0)
	v.add_theme_constant_override("separation", 10 if is_mob else 9)
	shade.add_child(v)

	var heading := _serif("SAVE FILES", 28 if is_mob else 26, Color.GOLD)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(heading)

	var status_panel := PanelContainer.new()
	status_panel.name = "SaveStatusBanner"
	status_panel.custom_minimum_size = Vector2(content_w, 46 if is_mob else 42)
	var status_style := StyleBoxFlat.new()
	status_style.bg_color = Color(0.14, 0.12, 0.07, 0.90)
	status_style.border_color = Color("d8b24c")
	status_style.set_border_width_all(2)
	status_style.set_corner_radius_all(6)
	status_style.set_content_margin_all(6)
	status_panel.add_theme_stylebox_override("panel", status_style)
	v.add_child(status_panel)

	var status_row := HBoxContainer.new()
	status_row.alignment = BoxContainer.ALIGNMENT_CENTER
	status_row.add_theme_constant_override("separation", 8)
	status_panel.add_child(status_row)

	var status_icon := TextureRect.new()
	status_icon.name = "SaveStatusIcon"
	status_icon.texture = _tex(MENU_ART + "check.webp")
	status_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	status_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	status_icon.custom_minimum_size = Vector2(24, 24)
	status_icon.visible = false
	status_row.add_child(status_icon)

	var status_lbl := _mk_label("", 17, Color("ffe89a"))
	status_lbl.name = "SaveStatusLabel"
	status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	status_lbl.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	status_row.add_child(status_lbl)

	var format_save_name := func(raw_name: String) -> String:
		return L10n.t("Default Save") if raw_name == "Default Save" else raw_name

	var format_wave := func(w: int, is_insane := false) -> String:
		if is_insane:
			return L10n.t("Insane ∞")
		return L10n.t("Wave ∞") if w > GameState.active_final_wave() else (L10n.t("Wave %d") % maxi(w, 1))

	var active_is_insane := func() -> bool:
		return GameState.is_insane_active() and GameState.current_wave > GameState.active_final_wave()

	var set_status := func(msg: String, highlight: bool) -> void:
		status_lbl.text = msg
		status_icon.visible = highlight
		var sf := status_lbl.get_theme_font("font")
		var fsz := 17
		while fsz > 12 and sf != null and sf.get_string_size(msg, HORIZONTAL_ALIGNMENT_LEFT, -1, fsz).x > 446.0:
			fsz -= 1
		status_lbl.add_theme_font_size_override("font_size", fsz)
		var st := status_style.duplicate() as StyleBoxFlat
		if highlight:
			st.bg_color = Color(0.08, 0.30, 0.14, 0.96)
			st.border_color = Color("5dff84")
			status_lbl.add_theme_color_override("font_color", Color("d8ffe0"))
		else:
			st.bg_color = Color(0.14, 0.12, 0.07, 0.90)
			st.border_color = Color("d8b24c")
			status_lbl.add_theme_color_override("font_color", Color("ffe89a"))
		status_panel.add_theme_stylebox_override("panel", st)
		if highlight:
			status_panel.pivot_offset = status_panel.size * 0.5
			status_panel.scale = Vector2(1.05, 1.05)
			var tw := status_panel.create_tween()
			tw.tween_property(status_panel, "scale", Vector2.ONE, 0.24).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		var opt_lbl := _root.find_child("ActiveSaveLabel", true, false) as Label
		if opt_lbl != null:
			opt_lbl.text = "★  " + (L10n.t("Current Save: %s") % format_save_name.call(GameState.active_slot_name))

	set_status.call(L10n.t("Current Save: %s (%s)") % [format_save_name.call(GameState.active_slot_name), format_wave.call(GameState.current_wave, active_is_insane.call())], false)

	var create_row := HBoxContainer.new()
	create_row.add_theme_constant_override("separation", 8)
	v.add_child(create_row)
	var name_input := LineEdit.new()
	name_input.name = "SaveNameInput"
	name_input.placeholder_text = L10n.t("Enter save name")
	name_input.max_length = 24
	name_input.custom_minimum_size = Vector2(260 if is_mob else 236, 52 if is_mob else 44)
	name_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_input.add_theme_font_override("font", L10n.ui_font)
	name_input.add_theme_font_size_override("font_size", 20 if is_mob else 18)
	name_input.add_theme_color_override("font_color", Color("ffdf89"))
	name_input.text_submitted.connect(func(_t: String) -> void: name_input.release_focus())
	create_row.add_child(name_input)

	var new_btn := _opt_btn("New Save", Vector2(146 if is_mob else 124, 52 if is_mob else 44))
	new_btn.name = "NewSaveBtn"
	new_btn.add_theme_font_size_override("font_size", 18 if is_mob else 16)
	create_row.add_child(new_btn)

	var copy_btn := _opt_btn("Save Copy", Vector2(146 if is_mob else 124, 52 if is_mob else 44))
	copy_btn.name = "CopySaveBtn"
	copy_btn.add_theme_font_size_override("font_size", 18 if is_mob else 16)
	create_row.add_child(copy_btn)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(content_w, 294 if is_mob else 286)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)

	var list_box := VBoxContainer.new()
	list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_box.add_theme_constant_override("separation", 8)
	scroll.add_child(list_box)

	var save_ui := {}
	save_ui["refresh"] = func() -> void:
		for ch in list_box.get_children():
			ch.queue_free()
		for slot: Dictionary in GameState.list_save_slots():
			var sid := str(slot.get("id", ""))
			var sname: String = format_save_name.call(str(slot.get("name", "Default Save")))
			var swave := int(slot.get("wave", 1))
			var sgold := int(slot.get("gold", 0))
			var is_cur := sid == GameState.active_slot_id

			var item_panel := PanelContainer.new()
			var item_style := StyleBoxFlat.new()
			if is_cur:
				item_style.bg_color = Color(0.24, 0.19, 0.07, 0.92)
				item_style.border_color = Color("ffd858")
				item_style.set_border_width_all(2)
			else:
				item_style.bg_color = Color(0.08, 0.08, 0.09, 0.68)
				item_style.border_color = Color(0.32, 0.30, 0.26, 0.72)
				item_style.set_border_width_all(1)
			item_style.set_corner_radius_all(6)
			item_style.content_margin_left = 10
			item_style.content_margin_right = 8
			item_style.content_margin_top = 4
			item_style.content_margin_bottom = 4
			item_panel.add_theme_stylebox_override("panel", item_style)
			list_box.add_child(item_panel)

			var row := HBoxContainer.new()
			row.custom_minimum_size = Vector2(content_w - 30.0, 58 if is_mob else 52)
			row.add_theme_constant_override("separation", 8 if is_mob else 6)
			item_panel.add_child(row)

			var info_box := VBoxContainer.new()
			info_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			info_box.alignment = BoxContainer.ALIGNMENT_CENTER
			row.add_child(info_box)

			var title_lbl := _mk_label(("★ " if is_cur else "") + sname, 20 if is_mob else 18, Color("ffda62") if is_cur else Color.WHITE)
			title_lbl.clip_text = true
			info_box.add_child(title_lbl)

			var wave_txt: String = format_wave.call(swave, GameState.is_slot_insane(slot))
			var sub_lbl := _mk_label("%s  •  %s" % [wave_txt, L10n.t("Gold: %d") % sgold], 16 if is_mob else 14, Color(0.86, 0.84, 0.78) if is_cur else Color(0.76, 0.74, 0.68))
			sub_lbl.clip_text = true
			info_box.add_child(sub_lbl)

			var act_h_s := 52 if is_mob else 44
			var load_btn := _opt_btn("Loaded" if is_cur else "Load", Vector2(96 if is_mob else 82, act_h_s), is_cur)
			load_btn.disabled = is_cur
			_fit_btn_font(load_btn, (16 if is_cur else 17) if is_mob else (14 if is_cur else 15), 11, 14.0)
			if is_cur:
				load_btn.add_theme_color_override("font_disabled_color", Color("8aff9e"))
			load_btn.pressed.connect(func() -> void:
				if GameState.load_save_slot(sid):
					main.play_sfx("ui_upgrade_05")
					set_status.call(L10n.t("Loaded: %s (%s)") % [format_save_name.call(GameState.active_slot_name), format_wave.call(GameState.current_wave, active_is_insane.call())], true)
				else:
					main.play_sfx("ui_button_02")
					set_status.call(L10n.t("Could not switch saves. Current save kept."), false)
				(save_ui["refresh"] as Callable).call())
			row.add_child(load_btn)

			var ren_btn := _opt_btn("Rename", Vector2(96 if is_mob else 82, act_h_s))
			_fit_btn_font(ren_btn, 16 if is_mob else 14, 11, 14.0)
			ren_btn.pressed.connect(func() -> void:
				var typed := name_input.text.strip_edges()
				if typed.is_empty():
					name_input.text = sname
					name_input.grab_focus()
					name_input.select_all()
					main.play_sfx("ui_button_02")
				else:
					GameState.rename_save_slot(sid, typed)
					name_input.text = ""
					name_input.release_focus()
					main.play_sfx("ui_button_02")
					set_status.call(L10n.t("Renamed: %s") % typed, true)
					(save_ui["refresh"] as Callable).call())
			row.add_child(ren_btn)

			var del_btn := _opt_btn("Delete", Vector2(88 if is_mob else 74, act_h_s))
			_fit_btn_font(del_btn, 16 if is_mob else 14, 11, 14.0)
			del_btn.pressed.connect(func() -> void:
				main.play_sfx("ui_button_02")
				_open_delete_save_confirm(sname, func() -> void:
					if not GameState.delete_save_slot(sid):
						main.play_sfx("ui_button_02")
						set_status.call(L10n.t("Could not delete save. Current save kept."), false)
						return
					main.play_sfx("ui_upgrade_01")
					set_status.call(L10n.t("Current Save: %s (%s)") % [format_save_name.call(GameState.active_slot_name), format_wave.call(GameState.current_wave, active_is_insane.call())], false)
					(save_ui["refresh"] as Callable).call()))
			row.add_child(del_btn)

	new_btn.pressed.connect(func() -> void:
		main.play_sfx("ui_upgrade_05")
		if GameState.create_save_slot(name_input.text, false).is_empty():
			set_status.call(L10n.t("Could not switch saves. Current save kept."), false)
			return
		name_input.text = ""
		name_input.release_focus()
		set_status.call(L10n.t("Created & Loaded: %s") % format_save_name.call(GameState.active_slot_name), true)
		(save_ui["refresh"] as Callable).call())

	copy_btn.pressed.connect(func() -> void:
		main.play_sfx("ui_upgrade_05")
		if GameState.create_save_slot(name_input.text, true).is_empty():
			set_status.call(L10n.t("Could not switch saves. Current save kept."), false)
			return
		name_input.text = ""
		name_input.release_focus()
		set_status.call(L10n.t("Saved Copy: %s") % format_save_name.call(GameState.active_slot_name), true)
		(save_ui["refresh"] as Callable).call())

	(save_ui["refresh"] as Callable).call()

	var back := _opt_btn("Back", Vector2(236 if is_mob else 210, 56 if is_mob else 48))
	back.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	back.add_theme_font_size_override("font_size", 22 if is_mob else 20)
	back.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		var focus := get_viewport().gui_get_focus_owner()
		if focus and shade.is_ancestor_of(focus):
			focus.release_focus()
		if DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
			DisplayServer.virtual_keyboard_hide()
		shade.get_parent().queue_free()
		_rebuild())
	v.add_child(back)

func _dismiss_trial(shade: Control, sfx := "ui_button_02") -> void:
	if not sfx.is_empty():
		main.play_sfx(sfx)
	var focus := get_viewport().gui_get_focus_owner()
	if focus and shade.is_ancestor_of(focus):
		focus.release_focus()
	if DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		DisplayServer.virtual_keyboard_hide()
	shade.get_parent().hide()
	shade.get_parent().queue_free()
	if shade == _shop_trial:
		_shop_trial = null
		return
	var trial := _root.find_child("EditTrial",true,false) as Button
	if trial:
		trial.text = L10n.t("Custom active • Gold / Levels" if GameState.trial_active() else "Custom • Gold / Levels")
		_fit_btn_font(trial, 16, 12)
		trial.disabled = false


func _build_display_options_panel(pm: PauseMenu) -> void:
	## Display, Fullscreen, MetalFX, Custom Resolution, Level Select & DLC Content panel (desktop rows hidden on iOS/mobile).
	## Uses native 1:1 layout (no non-uniform panel.scale) and generous stone-button heights so text never clips or compresses.
	var is_mob := PauseMenu.is_mobile() or _is_portrait_v2()
	var show_mfx := PauseMenu.is_upscale_platform()
	var show_portrait_opt := PauseMenu.is_mobile_phone() or Dbg.args.has("portrait-test")
	var card_w := 688.0 if is_mob else 596.0
	var height := (628.0 if show_portrait_opt else 606.0) if is_mob else 634.0
	if not show_mfx:
		height -= (52.0 if is_mob else 43.0)
	var frame := _settings_card(height, card_w)
	var content_w := card_w - 76.0  # 612.0 on mobile, 520.0 on desktop
	var lbl_w := 206.0 if is_mob else 176.0
	var ctrl_w := content_w - lbl_w - 10.0  # 396.0 on mobile, 334.0 on desktop
	var row_h := 50.0 if is_mob else 36.0
	var tall_h := 52.0 if is_mob else 38.0
	var lbl_px := 19 if is_mob else 16
	var btn_px := 18 if is_mob else 15

	var panel := ScrollContainer.new()
	panel.position = Vector2(38, 28 if is_mob else 26)
	panel.size = Vector2(content_w, height - (108.0 if is_mob else 106.0))
	panel.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	frame.add_child(panel)
	var pick_state := {"w": clampi(GameState.current_wave, 1, GameState.active_final_wave() + 1), "dirty": false}
	var back_w := 236.0 if is_mob else 194.0
	var back_h := 54.0 if is_mob else 46.0
	var back := _opt_btn("Back", Vector2(back_w, back_h))
	back.name = "DisplayOptionsBack"
	back.position = Vector2((card_w - back_w) * 0.5, height - (72.0 if is_mob else 68.0))
	_fit_btn_font(back, 24 if is_mob else 22, 15)
	back.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		if pm.level_select_on and bool(pick_state.get("dirty", false)):
			var target_w := clampi(int(pick_state["w"]), 1, GameState.active_final_wave() + 1)
			GameState.current_wave = target_w
			GameState.apply_trial_levels()
			if target_w > GameState.FINAL_WAVE:
				GameState.unlock_endless()
			if GameState.dlc_content and target_w > GameState.DLC_FINAL_WAVE:
				GameState.unlock_insane()
			GameState.save()
		frame.get_parent().queue_free()
		_rebuild())
	frame.add_child(back)

	var vb := VBoxContainer.new()
	vb.custom_minimum_size = Vector2(content_w - 6.0, 0.0)
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 10 if is_mob else 6)
	panel.add_child(vb)

	var hdr := _bold_label("GRAPHICS & LEVELS" if is_mob else "DISPLAY, GRAPHICS & LEVELS", 23 if is_mob else 20, Color(1.0, 0.86, 0.30))
	hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_fit_label_font(hdr, 23 if is_mob else 20, content_w, 15)
	vb.add_child(hdr)

	var extra := HBoxContainer.new()
	extra.add_theme_constant_override("separation", 10)
	vb.add_child(extra)
	var fps := _opt_btn("FPS  %d" % pm.fps_limit, Vector2(150, tall_h))
	_fit_btn_font(fps, 16, 13)
	fps.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		pm.set_frame_limit(60 if pm.fps_limit == 30 else (120 if pm.fps_limit == 60 else 30))
		fps.text = "FPS  %d" % pm.fps_limit
		_fit_btn_font(fps, 16, 13))
	extra.add_child(fps)
	fps.visible = not is_mob
	var trial := _opt_btn("Custom active • Gold / Levels" if GameState.trial_active() else "Custom • Gold / Levels", Vector2(content_w if is_mob else 360.0, tall_h))
	trial.name = "EditTrial"
	_fit_btn_font(trial, 20 if is_mob else 16, 13)
	trial.pressed.connect(func() -> void:
		var eff_w := int(pick_state["w"]) if pm.level_select_on else GameState.current_wave
		_trial_panel(eff_w))
	extra.add_child(trial)
	trial.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	# Row 1: Fullscreen / Windowed toggle (desktop only)
	var r1 := HBoxContainer.new()
	r1.add_theme_constant_override("separation", 10)
	r1.visible = not is_mob
	vb.add_child(r1)
	var l1 := _mk_label("Display Mode:", lbl_px, Color(0.95, 0.92, 0.85))
	l1.custom_minimum_size = Vector2(lbl_w, row_h)
	l1.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_fit_label_font(l1, lbl_px, lbl_w, 13)
	r1.add_child(l1)
	var fs_btn := _opt_btn("Fullscreen" if pm.fullscreen_on else "Windowed", Vector2(ctrl_w, row_h))
	_fit_btn_font(fs_btn, 16, 12)
	_opt_fs_btn = fs_btn
	fs_btn.pressed.connect(func() -> void:
		pm.set_fullscreen(not pm.fullscreen_on)
		fs_btn.text = L10n.t("Fullscreen" if pm.fullscreen_on else "Windowed")
		_fit_btn_font(fs_btn, 16, 12)
		_update_safe_frame())
	r1.add_child(fs_btn)

	# Row 2: Upscale toggle (Metal FX Upscale on Apple macOS/iOS; FSR Upscale on Windows; hidden on Android)
	var r2 := HBoxContainer.new()
	r2.add_theme_constant_override("separation", 10)
	r2.visible = show_mfx
	vb.add_child(r2)
	var l2 := _mk_label(PauseMenu.upscale_title(), lbl_px, Color(0.95, 0.92, 0.85))
	l2.custom_minimum_size = Vector2(lbl_w, row_h)
	l2.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_fit_label_font(l2, lbl_px, lbl_w, 12)
	r2.add_child(l2)
	var mfx_sup := pm.upscale_supported()
	var mfx_btn := _opt_btn(pm.upscale_state(), Vector2(ctrl_w, row_h))
	_fit_btn_font(mfx_btn, btn_px + 1, 12)
	mfx_btn.disabled = not mfx_sup
	mfx_btn.pressed.connect(func() -> void:
		pm.toggle_upscale()
		mfx_btn.text = pm.upscale_state()
		_fit_btn_font(mfx_btn, btn_px + 1, 12))
	r2.add_child(mfx_btn)

	# Row 3: Resolution Presets (desktop only)
	var r3 := HBoxContainer.new()
	r3.add_theme_constant_override("separation", 10)
	r3.visible = not is_mob
	vb.add_child(r3)
	var l3 := _mk_label("Resolution:", 16, Color(0.95, 0.92, 0.85))
	l3.custom_minimum_size = Vector2(lbl_w, row_h)
	l3.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_fit_label_font(l3, 16, lbl_w, 13)
	r3.add_child(l3)
	var r3_ctrl := HBoxContainer.new()
	r3_ctrl.add_theme_constant_override("separation", 6)
	r3.add_child(r3_ctrl)
	var prev_btn := _opt_btn("<", Vector2(38, row_h))
	_fit_btn_font(prev_btn, 16, 12, 10.0)
	var res_lbl := _mk_label(pm.resolution_label(), 16, Color(1.0, 0.92, 0.65))
	res_lbl.custom_minimum_size = Vector2(246, row_h)
	res_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	res_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_fit_label_font(res_lbl, 16, 242.0, 12)
	var next_btn := _opt_btn(">", Vector2(38, row_h))
	_fit_btn_font(next_btn, 16, 12, 10.0)
	r3_ctrl.add_child(prev_btn)
	r3_ctrl.add_child(res_lbl)
	r3_ctrl.add_child(next_btn)

	# Row 4: Custom W x H resolution inputs + Apply (desktop only)
	var r4 := HBoxContainer.new()
	r4.add_theme_constant_override("separation", 10)
	r4.visible = not is_mob
	vb.add_child(r4)
	var l4 := _mk_label("Custom W x H:", 16, Color(0.95, 0.92, 0.85))
	l4.custom_minimum_size = Vector2(lbl_w, row_h)
	l4.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_fit_label_font(l4, 16, lbl_w, 12)
	r4.add_child(l4)
	var r4_ctrl := HBoxContainer.new()
	r4_ctrl.add_theme_constant_override("separation", 6)
	r4.add_child(r4_ctrl)
	var w_box := SpinBox.new()
	w_box.min_value = 640
	w_box.max_value = PauseMenu.MAX_SUPPORTED_RES_W
	w_box.step = 1
	w_box.value = clampi(pm.custom_res_w if pm.custom_res_w > 0 else DisplayServer.window_get_size().x, 640, PauseMenu.MAX_SUPPORTED_RES_W)
	w_box.custom_minimum_size = Vector2(106, row_h)
	r4_ctrl.add_child(w_box)
	var xl := _mk_label("x", 16, Color.WHITE)
	xl.custom_minimum_size = Vector2(16, row_h)
	xl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	xl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	r4_ctrl.add_child(xl)
	var h_box := SpinBox.new()
	h_box.min_value = 480
	h_box.max_value = PauseMenu.MAX_SUPPORTED_RES_H
	h_box.step = 1
	h_box.value = clampi(pm.custom_res_h if pm.custom_res_h > 0 else DisplayServer.window_get_size().y, 480, PauseMenu.MAX_SUPPORTED_RES_H)
	h_box.custom_minimum_size = Vector2(106, row_h)
	r4_ctrl.add_child(h_box)
	var apply_btn := _opt_btn("Apply", Vector2(88, row_h))
	_fit_btn_font(apply_btn, 16, 12, 16.0)
	r4_ctrl.add_child(apply_btn)

	var sync_res_lock := func() -> void:
		if not is_instance_valid(r3) or not is_instance_valid(r4):
			return
		var locked := pm.fullscreen_on
		prev_btn.disabled = locked
		next_btn.disabled = locked
		apply_btn.disabled = locked
		w_box.editable = not locked
		h_box.editable = not locked
		w_box.focus_mode = Control.FOCUS_NONE if locked else Control.FOCUS_ALL
		h_box.focus_mode = Control.FOCUS_NONE if locked else Control.FOCUS_ALL
		w_box.mouse_filter = Control.MOUSE_FILTER_IGNORE if locked else Control.MOUSE_FILTER_STOP
		h_box.mouse_filter = Control.MOUSE_FILTER_IGNORE if locked else Control.MOUSE_FILTER_STOP
		if w_box.get_line_edit() != null:
			w_box.get_line_edit().editable = not locked
			w_box.get_line_edit().focus_mode = Control.FOCUS_NONE if locked else Control.FOCUS_ALL
			w_box.get_line_edit().mouse_filter = Control.MOUSE_FILTER_IGNORE if locked else Control.MOUSE_FILTER_STOP
		if h_box.get_line_edit() != null:
			h_box.get_line_edit().editable = not locked
			h_box.get_line_edit().focus_mode = Control.FOCUS_NONE if locked else Control.FOCUS_ALL
			h_box.get_line_edit().mouse_filter = Control.MOUSE_FILTER_IGNORE if locked else Control.MOUSE_FILTER_STOP
		var dim_col := Color(0.38, 0.38, 0.38, 0.48) if locked else Color.WHITE
		r3.modulate = dim_col
		r4.modulate = dim_col
		res_lbl.text = L10n.t(pm.resolution_label())
		_fit_label_font(res_lbl, 16, 242.0, 12)
	sync_res_lock.call()
	pm.display_settings_changed.connect(sync_res_lock)
	frame.tree_exiting.connect(func() -> void:
		if pm != null and is_instance_valid(pm) and pm.display_settings_changed.is_connected(sync_res_lock):
			pm.display_settings_changed.disconnect(sync_res_lock))

	var step_preset := func(delta: int) -> void:
		if pm.fullscreen_on:
			return
		var presets: Array = PauseMenu.RESOLUTION_PRESETS
		var cur_i := 0
		for i in presets.size():
			if int(presets[i]["w"]) == pm.custom_res_w and int(presets[i]["h"]) == pm.custom_res_h:
				cur_i = i
				break
		var ni := posmod(cur_i + delta, presets.size())
		var p: Dictionary = presets[ni]
		pm.set_resolution(int(p["w"]), int(p["h"]))
		res_lbl.text = L10n.t(pm.resolution_label())
		_fit_label_font(res_lbl, 16, 242.0, 12)
		if int(p["w"]) > 0:
			w_box.value = int(p["w"])
			h_box.value = int(p["h"])
		_update_safe_frame()

	prev_btn.pressed.connect(step_preset.bind(-1))
	next_btn.pressed.connect(step_preset.bind(1))
	apply_btn.pressed.connect(func() -> void:
		if pm.fullscreen_on:
			return
		pm.set_resolution(int(w_box.value), int(h_box.value))
		res_lbl.text = L10n.t(pm.resolution_label())
		_fit_label_font(res_lbl, 16, 242.0, 12)
		_update_safe_frame())

	# Row 5: Level Select ON/OFF toggle
	var r5 := HBoxContainer.new()
	r5.add_theme_constant_override("separation", 10)
	vb.add_child(r5)
	var l5 := _mk_label("Level Select:", lbl_px, Color(0.95, 0.92, 0.85))
	l5.custom_minimum_size = Vector2(lbl_w, tall_h)
	l5.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_fit_label_font(l5, lbl_px, lbl_w, 13)
	r5.add_child(l5)
	var ls_btn := _opt_btn("ON (Wave Picker Enabled)" if pm.level_select_on else "OFF (Normal Progress)", Vector2(ctrl_w, tall_h))
	_fit_btn_font(ls_btn, btn_px, 12)
	r5.add_child(ls_btn)

	# Row 6: Wave picker (active only when Level Select is ON)
	var wp_h := 50.0 if is_mob else 40.0
	var r6 := HBoxContainer.new()
	r6.add_theme_constant_override("separation", 10)
	r6.name = "SettingsWaveChooser"
	r6.visible = pm.level_select_on
	vb.add_child(r6)
	var l6 := _mk_label("Choose Wave:", lbl_px, Color(0.95, 0.92, 0.85))
	l6.custom_minimum_size = Vector2(lbl_w, wp_h)
	l6.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_fit_label_font(l6, lbl_px, lbl_w, 13)
	r6.add_child(l6)
	var r6_ctrl := HBoxContainer.new()
	r6_ctrl.add_theme_constant_override("separation", 8 if is_mob else 6)
	r6.add_child(r6_ctrl)
	var w_prev := _wave_step(-1, wp_h)
	var w_lbl_w := 172.0 if is_mob else 152.0
	var w_lbl := _mk_label("Wave ∞" if int(pick_state["w"]) > GameState.active_final_wave() else L10n.t("Wave %d") % int(pick_state["w"]), 21 if is_mob else 18, Color(1.0, 0.88, 0.35))
	w_lbl.custom_minimum_size = Vector2(w_lbl_w, wp_h)
	w_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	w_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var w_next := _wave_step(1, wp_h)
	var w_go := _opt_btn("Go", Vector2(96 if is_mob else 84, wp_h))
	_fit_btn_font(w_go, 21 if is_mob else 18, 13, 16.0)
	r6_ctrl.add_child(w_prev)
	r6_ctrl.add_child(w_lbl)
	r6_ctrl.add_child(w_next)
	r6_ctrl.add_child(w_go)

	var update_pick_lbl := func() -> void:
		var cw := int(pick_state["w"])
		if cw > GameState.active_final_wave():
			w_lbl.text = L10n.t("Insane ∞" if GameState.is_insane_active() else "Wave ∞")
		else:
			w_lbl.text = L10n.t("Wave %d") % cw
		_fit_label_font(w_lbl, 21 if is_mob else 18, w_lbl_w - 4.0, 13)
	update_pick_lbl.call()
	_attach_wave_input_trigger(w_lbl, func(w: int) -> void:
		pick_state["w"] = clampi(w, 1, GameState.active_final_wave() + 1)
		pick_state["dirty"] = true
		update_pick_lbl.call())
	w_prev.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		pick_state["w"] = wrapi(int(pick_state["w"]) - 1, 1, GameState.active_final_wave() + 2)
		pick_state["dirty"] = true
		update_pick_lbl.call())
	w_next.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		pick_state["w"] = wrapi(int(pick_state["w"]) + 1, 1, GameState.active_final_wave() + 2)
		pick_state["dirty"] = true
		update_pick_lbl.call())
	w_go.pressed.connect(func() -> void:
		_jump_to_wave(int(pick_state["w"]), true))
	ls_btn.pressed.connect(func() -> void:
		pm.set_level_select(not pm.level_select_on)
		ls_btn.text = L10n.t("ON (Wave Picker Enabled)" if pm.level_select_on else "OFF (Normal Progress)")
		_fit_btn_font(ls_btn, btn_px, 12)
		r6.visible = pm.level_select_on)

	# Row 7: DLC Content toggle (Plan B: Waves 51-100 + Lv 20 caps; unchecking clamps cleanly to vanilla caps without harming saves)
	var r7 := HBoxContainer.new()
	r7.name = "DLCContentRow"
	r7.add_theme_constant_override("separation", 10)
	vb.add_child(r7)
	var l7 := _mk_label("DLC Content:", lbl_px, Color(1.0, 0.90, 0.52))
	l7.custom_minimum_size = Vector2(lbl_w, tall_h)
	l7.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_fit_label_font(l7, lbl_px, lbl_w, 13)
	r7.add_child(l7)
	var dlc_btn := _opt_btn("", Vector2(ctrl_w, tall_h))
	dlc_btn.name = "DLCToggle"
	dlc_btn.toggle_mode = true
	dlc_btn.button_pressed = pm.dlc_content_on
	dlc_btn.accessibility_name = L10n.t("DLC Content")
	var dlc_on_text := "ON (Waves 1-100 • Lv 20)" if GameState.dlc_upgrades_unlocked() else "ON (Waves 1-100)"
	var dlc_lbl := _serif(dlc_on_text if pm.dlc_content_on else "OFF (Original 1-50)", btn_px, Color("ffe58a") if pm.dlc_content_on else Color("e5ded2"))
	dlc_lbl.position = Vector2(46 if is_mob else 42, 0)
	dlc_lbl.size = Vector2(ctrl_w - (54.0 if is_mob else 50.0), tall_h)
	dlc_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	dlc_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	dlc_lbl.clip_text = true
	_fit_label_font(dlc_lbl, btn_px, ctrl_w - 58.0, 11)
	dlc_btn.add_child(dlc_lbl)
	dlc_btn.draw.connect(func() -> void:
		var box_sz := 26.0 if is_mob else 22.0
		var box_y := (tall_h - box_sz) * 0.5
		var rect := Rect2(12, box_y, box_sz, box_sz)
		dlc_btn.draw_rect(rect, Color("151311"))
		dlc_btn.draw_rect(rect, Color("ffcf56") if dlc_btn.button_pressed else Color("d1b378"), false, 2.5)
		if dlc_btn.button_pressed:
			dlc_btn.draw_polyline(PackedVector2Array([Vector2(16, box_y + box_sz * 0.5), Vector2(16 + box_sz * 0.25, box_y + box_sz * 0.78), Vector2(16 + box_sz * 0.72, box_y + box_sz * 0.18)]), Color("ffe074"), 3.5, true)
		else:
			dlc_btn.draw_line(Vector2(17, box_y + box_sz * 0.5), Vector2(12 + box_sz - 5.0, box_y + box_sz * 0.5), Color("a89f90"), 2.5, true))
	r7.add_child(dlc_btn)

	# Small non-destructive note directly underneath DLC Content toggle.
	var dlc_note_lbl := _mk_label("Toggling DLC ON or OFF will not affect your existing progress.", 15 if is_mob else 13, Color("cfc5b0"))
	dlc_note_lbl.name = "DLCProgressNote"
	dlc_note_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	dlc_note_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dlc_note_lbl.custom_minimum_size = Vector2(content_w, 22 if is_mob else 18)
	vb.add_child(dlc_note_lbl)

	# Row 8: Endless vs Insane mode switch (available when DLC Content is ON)
	var r8 := HBoxContainer.new()
	r8.name = "EndlessModeRow"
	r8.add_theme_constant_override("separation", 10)
	r8.visible = pm.dlc_content_on
	vb.add_child(r8)
	var l8 := _mk_label("Endless Mode:", lbl_px, Color(1.0, 0.56, 0.52))
	l8.custom_minimum_size = Vector2(lbl_w, tall_h)
	l8.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_fit_label_font(l8, lbl_px, lbl_w, 13)
	r8.add_child(l8)
	var em_btn := _opt_btn("Insane (DLC Max)" if GameState.is_insane_active() else "Endless (Classic)", Vector2(ctrl_w, tall_h))
	em_btn.name = "EndlessModeToggle"
	_fit_btn_font(em_btn, btn_px, 11)
	_set_btn_text_color(em_btn, Color("ff6e66") if GameState.is_insane_active() else Color("e5ded2"))
	em_btn.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		GameState.set_insane_mode(not GameState.insane_mode_selected, true)
		var ins := GameState.is_insane_active()
		em_btn.text = L10n.t("Insane (DLC Max)" if ins else "Endless (Classic)")
		_fit_btn_font(em_btn, btn_px, 11)
		_set_btn_text_color(em_btn, Color("ff6e66") if ins else Color("e5ded2"))
		em_btn.release_focus()
		update_pick_lbl.call())
	r8.add_child(em_btn)

	dlc_btn.toggled.connect(func(active: bool) -> void:
		var was_on := pm.dlc_content_on
		pm.set_dlc_content(active)
		dlc_btn.queue_redraw()
		dlc_lbl.text = L10n.t(("ON (Waves 1-100 • Lv 20)" if GameState.dlc_upgrades_unlocked() else "ON (Waves 1-100)") if active else "OFF (Original 1-50)")
		_fit_label_font(dlc_lbl, btn_px, ctrl_w - 58.0, 11)
		dlc_lbl.add_theme_color_override("font_color", Color("ffe58a") if active else Color("e5ded2"))
		r8.visible = active
		var ins := GameState.is_insane_active()
		em_btn.text = L10n.t("Insane (DLC Max)" if ins else "Endless (Classic)")
		_fit_btn_font(em_btn, btn_px, 11)
		_set_btn_text_color(em_btn, Color("ff6e66") if ins else Color("e5ded2"))
		dlc_btn.release_focus()
		pick_state["w"] = clampi(GameState.current_wave, 1, GameState.active_final_wave() + 1)
		update_pick_lbl.call()
		if was_on and not active:
			_show_dlc_disabled_popup())

	# Row 9: Mobile Portrait Mode (19.5:9) optional toggle (default Landscape)
	if show_portrait_opt:
		var r9 := HBoxContainer.new()
		r9.name = "PortraitModeRow"
		r9.add_theme_constant_override("separation", 10)
		vb.add_child(r9)
		var l9 := _mk_label("Portrait Mode:", lbl_px, Color(0.95, 0.92, 0.85))
		l9.custom_minimum_size = Vector2(lbl_w, tall_h)
		l9.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_fit_label_font(l9, lbl_px, lbl_w, 13)
		r9.add_child(l9)
		var pm_btn := _opt_btn("ON (Portrait 19.5:9)" if pm.portrait_mode_on else "OFF (Landscape)", Vector2(ctrl_w, tall_h))
		pm_btn.name = "PortraitModeToggle"
		_fit_btn_font(pm_btn, btn_px, 11)
		_set_btn_text_color(pm_btn, Color("ffe58a") if pm.portrait_mode_on else Color("e5ded2"))
		pm_btn.pressed.connect(func() -> void:
			pm.set_portrait_mode(not pm.portrait_mode_on)
			pm_btn.text = L10n.t("ON (Portrait 19.5:9)" if pm.portrait_mode_on else "OFF (Landscape)")
			_fit_btn_font(pm_btn, btn_px, 11)
			_set_btn_text_color(pm_btn, Color("ffe58a") if pm.portrait_mode_on else Color("e5ded2"))
			pm_btn.release_focus()
			_update_safe_frame())
		r9.add_child(pm_btn)

	# Row 9b: Portrait battle camera zoom slider (adjustable 80%..150%, default 120%)
	if show_portrait_opt:
		var r9z := HBoxContainer.new()
		r9z.name = "PortraitZoomRow"
		r9z.add_theme_constant_override("separation", 10)
		vb.add_child(r9z)
		var l9z := _mk_label("Portrait Zoom:", lbl_px, Color(0.95, 0.92, 0.85))
		l9z.custom_minimum_size = Vector2(lbl_w, tall_h)
		l9z.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_fit_label_font(l9z, lbl_px, lbl_w, 13)
		r9z.add_child(l9z)
		var z_val_w := 76.0 if is_mob else 66.0
		var z_slider := HSlider.new()
		z_slider.name = "PortraitZoomSlider"
		z_slider.min_value = 80
		z_slider.max_value = 150
		z_slider.step = 5
		z_slider.value = pm.portrait_zoom_pct
		z_slider.custom_minimum_size = Vector2(maxf(ctrl_w - z_val_w - 10.0, 120.0), tall_h)
		z_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		PauseMenu.style_aod_slider(z_slider, 32 if is_mob else 26)
		r9z.add_child(z_slider)
		var z_val := _mk_label("%d%%" % pm.portrait_zoom_pct, btn_px, Color("ffe58a"))
		z_val.name = "PortraitZoomValue"
		z_val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		z_val.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		z_val.custom_minimum_size = Vector2(z_val_w, tall_h)
		r9z.add_child(z_val)
		z_slider.value_changed.connect(func(v: float) -> void:
			var pct := int(round(v))
			pm.set_portrait_zoom(pct)
			z_val.text = "%d%%" % pm.portrait_zoom_pct)

	# Row 10: Original Mechanism popup trigger (groups Original Catapults, Original Knockback, and Original Wiseman Heal)
	var r10 := HBoxContainer.new()
	r10.name = "OriginalMechanismRow"
	r10.add_theme_constant_override("separation", 10)
	vb.add_child(r10)
	var l10 := _mk_label("Original Mechanism:", lbl_px, Color(0.95, 0.92, 0.85))
	l10.custom_minimum_size = Vector2(lbl_w, tall_h)
	l10.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_fit_label_font(l10, lbl_px, lbl_w, 12)
	r10.add_child(l10)
	var om_btn := _opt_btn("Adjust", Vector2(ctrl_w, tall_h))
	om_btn.name = "OriginalMechanismBtn"
	var refresh_om_btn := func() -> void:
		var active_cnt := (1 if pm.original_catapults_on else 0) \
			+ (1 if pm.original_knockback_on else 0) \
			+ (1 if pm.original_wiseman_heal_on else 0)
		om_btn.text = ("%s (%d/3)" % [L10n.t("Adjust"), active_cnt]) if active_cnt > 0 else L10n.t("Adjust")
		_fit_btn_font(om_btn, btn_px, 11)
		_set_btn_text_color(om_btn, Color("ffe58a") if active_cnt > 0 else Color("e5ded2"))
	refresh_om_btn.call()
	om_btn.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		om_btn.release_focus()
		_open_original_mechanism_popup(pm, refresh_om_btn))
	r10.add_child(om_btn)

func _open_original_mechanism_popup(pm: PauseMenu, on_changed: Callable) -> void:
	## Top-layer checkbox modal grouping original 2011 Payload gameplay mechanisms.
	if is_instance_valid(_root.find_child("OriginalMechanismPopup", true, false)):
		return
	var is_mob := PauseMenu.is_mobile() or _is_portrait_v2()
	var card_w := 652.0 if is_mob else 564.0
	var card_h := 468.0 if is_mob else 408.0
	var card := _settings_card(card_h, card_w)
	card.name = "OriginalMechanismPopup"
	var content_w := card_w - 76.0
	var row_h := 78.0 if is_mob else 64.0
	var title_px := 28 if is_mob else 24
	var lbl_px := 20 if is_mob else 17
	var sub_px := 14 if is_mob else 12

	var vb := VBoxContainer.new()
	vb.position = Vector2(38, 28 if is_mob else 24)
	vb.size = Vector2(content_w, card_h - (108.0 if is_mob else 96.0))
	vb.add_theme_constant_override("separation", 14 if is_mob else 11)
	card.add_child(vb)

	var hdr := _serif("Original Mechanism", title_px, Color("ffda62"))
	hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(hdr)

	var items := [
		{
			"name": "OriginalCatapultsCheck",
			"title": "Original Catapults",
			"desc": "Restore 2011 Catapult Volley multi-rock damage calculation",
			"get": func() -> bool: return pm.original_catapults_on,
			"set": func(v: bool) -> void: pm.set_original_catapults(v),
		},
		{
			"name": "OriginalKnockbackCheck",
			"title": "Original Knockback",
			"desc": "Restore 2011 probabilistic knockback on all melee hits",
			"get": func() -> bool: return pm.original_knockback_on,
			"set": func(v: bool) -> void: pm.set_original_knockback(v),
		},
		{
			"name": "OriginalWisemanCheck",
			"title": "Original Healer Logic",
			"desc": "Restore 2011 Payload heal priority, walk-by heal & positioning",
			"get": func() -> bool: return pm.original_wiseman_heal_on,
			"set": func(v: bool) -> void: pm.set_original_wiseman_heal(v),
		},
	]

	for it: Dictionary in items:
		var btn := _opt_btn("", Vector2(content_w, row_h))
		btn.name = str(it["name"])
		btn.toggle_mode = true
		var init_on: bool = bool((it["get"] as Callable).call())
		btn.button_pressed = init_on
		var text_x := 58.0 if is_mob else 50.0
		var text_w := content_w - text_x - 16.0
		var t_lbl := _serif(str(it["title"]), lbl_px, Color("ffe58a") if init_on else Color("f0e8dc"))
		t_lbl.position = Vector2(text_x, 12 if is_mob else 9)
		t_lbl.size = Vector2(text_w, 30 if is_mob else 26)
		t_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		t_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		t_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_fit_label_font(t_lbl, lbl_px, text_w, 13)
		btn.add_child(t_lbl)
		var d_lbl := _mk_label(str(it["desc"]), sub_px, Color("cfc5b0"))
		d_lbl.position = Vector2(text_x, 42 if is_mob else 35)
		d_lbl.size = Vector2(text_w, 24 if is_mob else 20)
		d_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		d_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		d_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_fit_label_font(d_lbl, sub_px, text_w, 10)
		btn.add_child(d_lbl)
		btn.draw.connect(func() -> void:
			var box_sz := 28.0 if is_mob else 24.0
			var box_y := (row_h - box_sz) * 0.5
			var rect := Rect2(14, box_y, box_sz, box_sz)
			btn.draw_rect(rect, Color("151311"))
			btn.draw_rect(rect, Color("ffcf56") if btn.button_pressed else Color("d1b378"), false, 2.5)
			if btn.button_pressed:
				btn.draw_polyline(PackedVector2Array([
					Vector2(18, box_y + box_sz * 0.52),
					Vector2(18 + box_sz * 0.25, box_y + box_sz * 0.78),
					Vector2(18 + box_sz * 0.72, box_y + box_sz * 0.18),
				]), Color("ffe074"), 3.5, true))
		var setter: Callable = it["set"]
		btn.toggled.connect(func(active: bool) -> void:
			setter.call(active)
			t_lbl.add_theme_color_override("font_color", Color("ffe58a") if active else Color("f0e8dc"))
			btn.queue_redraw()
			btn.release_focus()
			if on_changed.is_valid():
				on_changed.call())
		vb.add_child(btn)

	var back_w := 220.0 if is_mob else 184.0
	var back_h := 52.0 if is_mob else 44.0
	var back := _opt_btn("Back", Vector2(back_w, back_h))
	back.name = "OriginalMechanismBack"
	back.position = Vector2((card_w - back_w) * 0.5, card_h - (70.0 if is_mob else 62.0))
	_fit_btn_font(back, 23 if is_mob else 20, 14)
	back.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		card.get_parent().queue_free())
	card.add_child(back)

func _attach_wave_input_trigger(lbl: Label, on_apply: Callable) -> void:
	## Let clicking/tapping the Wave label when Level Select is ON open a direct keyboard Wave input popup.
	if lbl == null:
		return
	var hit := Button.new()
	hit.name = "WaveInputHit"
	hit.flat = true
	hit.focus_mode = Control.FOCUS_NONE
	hit.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	hit.modulate = Color(1, 1, 1, 0.0)
	hit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_bind_press_tint(hit, lbl)
	hit.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		_open_wave_input_popup(on_apply))
	lbl.add_child(hit)

func _open_wave_input_popup(on_apply: Callable) -> void:
	## Direct keyboard wave entry modal (1..active_final_wave + Endless/Insane) with explicit Done button for iOS.
	if is_instance_valid(_root.find_child("WaveInputPopup", true, false)):
		return
	_shop_touch = -1
	_troops_touch = -1
	_thumb_dragging = false
	_shop_press_active = false
	_troops_thumb_dragging = false
	var max_w := GameState.active_final_wave()
	var is_mob := PauseMenu.is_mobile() or _is_portrait_v2()
	var card_w := 660.0 if is_mob else 596.0
	var card_h := 336.0 if is_mob else 300.0
	var card := _settings_card(card_h, card_w)
	card.name = "WaveInputPopup"
	var vb := VBoxContainer.new()
	vb.position = Vector2(44, 34)
	vb.size = Vector2(card_w - 88.0, card_h - 68.0)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 16 if is_mob else 14)
	card.add_child(vb)

	var title := _serif("Enter Wave Number", 29 if is_mob else 26, Color("ffda62"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)

	var range_lbl := _mk_label(L10n.t("Wave 1 - %d (or ∞)") % max_w, 18 if is_mob else 16, Color("dfd8ca"))
	range_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(range_lbl)

	var input_row := HBoxContainer.new()
	input_row.alignment = BoxContainer.ALIGNMENT_CENTER
	input_row.add_theme_constant_override("separation", 10)
	vb.add_child(input_row)

	var field_h := 58 if is_mob else 52
	var field := LineEdit.new()
	field.name = "WaveInputField"
	field.alignment = HORIZONTAL_ALIGNMENT_CENTER
	field.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	field.keep_editing_on_text_submit = false
	field.max_length = 3
	field.text = str(mini(GameState.current_wave, max_w))
	field.placeholder_text = "1-%d" % max_w
	field.custom_minimum_size = Vector2(204 if is_mob else 180, field_h)
	field.add_theme_font_override("font", L10n.serif)
	field.add_theme_font_size_override("font_size", 25 if is_mob else 22)
	field.add_theme_color_override("font_color", Color("ffdf89"))
	field.select_all_on_focus = true
	input_row.add_child(field)

	var endless_btn := _opt_btn("Insane ∞" if GameState.is_insane_active() else "Wave ∞", Vector2(160 if is_mob else 140, field_h))
	endless_btn.name = "WaveInputEndless"
	_fit_btn_font(endless_btn, 20 if is_mob else 18, 12, 16.0)
	input_row.add_child(endless_btn)

	# Explicit Done button right beside the field so iOS virtual numeric keypad never traps the user.
	var kbd_done := _opt_btn("Done", Vector2(120 if is_mob else 104, field_h), true)
	kbd_done.name = "WaveInputKbdDone"
	_fit_btn_font(kbd_done, 20 if is_mob else 18, 12, 14.0)
	input_row.add_child(kbd_done)

	var btn_row := HBoxContainer.new()
	btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	btn_row.add_theme_constant_override("separation", 16)
	vb.add_child(btn_row)

	var cancel_btn := _opt_btn("Cancel", Vector2(216 if is_mob else 180, 56 if is_mob else 48))
	cancel_btn.name = "WaveInputCancel"
	_fit_btn_font(cancel_btn, 22 if is_mob else 20, 14)
	btn_row.add_child(cancel_btn)

	var apply_btn := _opt_btn("Done", Vector2(216 if is_mob else 180, 56 if is_mob else 48), true)
	apply_btn.name = "WaveInputApply"
	_fit_btn_font(apply_btn, 22 if is_mob else 20, 14)
	btn_row.add_child(apply_btn)

	var close_popup := func() -> void:
		field.release_focus()
		DisplayServer.virtual_keyboard_hide()
		if is_instance_valid(card) and is_instance_valid(card.get_parent()):
			card.get_parent().queue_free()

	var submit_wave := func() -> void:
		var digits := ""
		for i in field.text.length():
			var ch := field.text.substr(i, 1)
			if ch >= "0" and ch <= "9":
				digits += ch
		var target := clampi(int(digits) if digits != "" else GameState.current_wave, 1, max_w + 1)
		main.play_sfx("ui_button_02")
		close_popup.call()
		on_apply.call(target)

	field.text_submitted.connect(func(_t: String) -> void: submit_wave.call())
	kbd_done.pressed.connect(submit_wave)
	apply_btn.pressed.connect(submit_wave)
	endless_btn.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		close_popup.call()
		on_apply.call(max_w + 1))
	cancel_btn.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		close_popup.call())
	field.call_deferred("grab_focus")

func _set_btn_text_color(btn: Button, col: Color) -> void:
	## Update all interactive font color states together so hovered/focused/pressed option buttons refresh immediately.
	if btn == null or not is_instance_valid(btn):
		return
	btn.add_theme_color_override("font_color", col)
	btn.add_theme_color_override("font_hover_color", col.lightened(0.16))
	btn.add_theme_color_override("font_pressed_color", col.darkened(0.10))
	btn.add_theme_color_override("font_focus_color", col)
	btn.add_theme_color_override("font_hover_pressed_color", col.lightened(0.10))
	btn.queue_redraw()

func _show_dlc_disabled_popup() -> void:
	if is_instance_valid(_root.find_child("DLCDisabledPopup", true, false)):
		return
	var card := _settings_card(290.0)
	card.name = "DLCDisabledPopup"
	var vb := VBoxContainer.new()
	vb.position = Vector2(46, 40)
	vb.size = Vector2(504, 210)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 14)
	card.add_child(vb)
	var title := _serif("DLC Disabled", 26, Color("ffda62"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)
	var body := _mk_label("Your DLC progress and upgrades are safely kept and will not be deleted. Re-enable DLC Content anytime to continue.", 16, Color.WHITE)
	body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(body)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_child(row)
	var ok_btn := _opt_btn("OK", Vector2(180, 48), true)
	ok_btn.name = "DLCDisabledOK"
	ok_btn.add_theme_font_size_override("font_size", 20)
	ok_btn.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		card.get_parent().queue_free())
	row.add_child(ok_btn)

func _show_vanilla_dlc_prompt() -> void:
	if is_instance_valid(_root.find_child("VanillaCompleteDLCPrompt", true, false)):
		return
	var card := _settings_card(320.0)
	card.name = "VanillaCompleteDLCPrompt"
	var vb := VBoxContainer.new()
	vb.position = Vector2(44, 38)
	vb.size = Vector2(508, 244)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 14)
	card.add_child(vb)
	var title := _serif("Campaign Complete!", 28, Color("ffda62"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)
	var body := _mk_label("You completed all 50 waves! DLC Content (Waves 51-100, Insane Mode & raised upgrade level caps above Lv 10) is now unlocked in Options > Game Settings.", 16, Color.WHITE)
	body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(body)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 16)
	vb.add_child(row)
	var later_btn := _opt_btn("Later", Vector2(196, 48))
	later_btn.name = "DLCPromptLater"
	later_btn.add_theme_font_size_override("font_size", 19)
	later_btn.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		card.get_parent().queue_free())
	row.add_child(later_btn)
	var enable_btn := _opt_btn("Enable DLC", Vector2(196, 48), true)
	enable_btn.name = "DLCPromptEnable"
	enable_btn.add_theme_font_size_override("font_size", 19)
	enable_btn.pressed.connect(func() -> void:
		main.play_sfx("ui_upgrade_05")
		if main != null and main.pause_menu != null:
			main.pause_menu.set_dlc_content(true)
		else:
			GameState.set_dlc_content(true)
		card.get_parent().queue_free()
		_rebuild())
	row.add_child(enable_btn)

func _show_dlc_cap_unlocked_prompt() -> void:
	if is_instance_valid(_root.find_child("DLCCapUnlockedPrompt", true, false)):
		return
	var card := _settings_card(296.0)
	card.name = "DLCCapUnlockedPrompt"
	var vb := VBoxContainer.new()
	vb.position = Vector2(44, 38)
	vb.size = Vector2(508, 220)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 14)
	card.add_child(vb)
	var title := _serif("DLC Level Cap Unlocked!", 27, Color("ffda62"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)
	var body := _mk_label("You cleared Wave 50! DLC Waves 51-100 and higher upgrade level caps (Lv 11+) are now unlocked!", 16, Color.WHITE)
	body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(body)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_child(row)
	var ok_btn := _opt_btn("OK", Vector2(180, 48), true)
	ok_btn.name = "DLCCapUnlockedOK"
	ok_btn.add_theme_font_size_override("font_size", 20)
	ok_btn.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		card.get_parent().queue_free())
	row.add_child(ok_btn)

func _open_delete_save_confirm(sname: String, on_confirm: Callable) -> void:
	if is_instance_valid(_root.find_child("DeleteSaveConfirmPopup", true, false)):
		return
	var is_mob := PauseMenu.is_mobile() or _is_portrait_v2()
	var card_w := 600.0 if is_mob else 520.0
	var card_h := 290.0 if is_mob else 258.0
	var card := _settings_card(card_h, card_w)
	card.name = "DeleteSaveConfirmPopup"
	var vb := VBoxContainer.new()
	vb.position = Vector2(42, 34)
	vb.size = Vector2(card_w - 84.0, card_h - 68.0)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 16 if is_mob else 14)
	card.add_child(vb)
	var title := _serif("Delete Save?", 28 if is_mob else 25, Color("ff8078"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)
	var body := _mk_label(L10n.t("Are you sure you want to delete \"%s\"?") % sname, 19 if is_mob else 17, Color.WHITE)
	body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(body)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 18)
	vb.add_child(row)
	var bw := 206 if is_mob else 184
	var bh := 56 if is_mob else 48
	var cancel_btn := _opt_btn("Cancel", Vector2(bw, bh))
	cancel_btn.name = "DeleteSaveCancel"
	_fit_btn_font(cancel_btn, 21 if is_mob else 18, 13)
	cancel_btn.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		card.get_parent().queue_free())
	row.add_child(cancel_btn)
	var ok_btn := _opt_btn("Delete", Vector2(bw, bh), true)
	ok_btn.name = "DeleteSaveConfirm"
	_fit_btn_font(ok_btn, 21 if is_mob else 18, 13)
	_set_btn_text_color(ok_btn, Color("ff7870"))
	ok_btn.pressed.connect(func() -> void:
		card.get_parent().queue_free()
		on_confirm.call())
	row.add_child(ok_btn)

func _show_dlc_complete_insane_prompt() -> void:
	if is_instance_valid(_root.find_child("DLCCompleteInsanePrompt", true, false)):
		return
	var is_mob := PauseMenu.is_mobile() or _is_portrait_v2()
	var card_w := 630.0 if is_mob else 560.0
	var card_h := 316.0 if is_mob else 290.0
	var card := _settings_card(card_h, card_w)
	card.name = "DLCCompleteInsanePrompt"
	var vb := VBoxContainer.new()
	vb.position = Vector2(44, 38)
	vb.size = Vector2(card_w - 88.0, card_h - 76.0)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 16)
	card.add_child(vb)
	var title := _serif("Thank You for Playing!", 30 if is_mob else 27, Color("ff6e66"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)
	var body := _mk_label("You cleared all 100 waves! Insane Mode is now unlocked!", 20 if is_mob else 17, Color.WHITE)
	body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(body)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_child(row)
	var ok_btn := _opt_btn("OK", Vector2(210 if is_mob else 184, 56 if is_mob else 48), true)
	ok_btn.name = "DLCCompleteInsaneOK"
	ok_btn.add_theme_font_size_override("font_size", 22 if is_mob else 20)
	ok_btn.pressed.connect(func() -> void:
		main.play_sfx("ui_button_02")
		card.get_parent().queue_free())
	row.add_child(ok_btn)

func _opt_btn(txt: String, sz: Vector2, gold := false) -> Button:
	var b := L10n.stone_button(txt, sz, gold)
	_bind_press_tint(b)
	return b

func _on_options_back() -> void:
	main.play_sfx("ui_button_02")
	open_main_menu()

func _on_options_credits() -> void:
	main.play_sfx("ui_button_02")
	transition(open_credits.bind("options"))

func _open_reset_popup() -> void:
	## NOTHING is wiped here: the reset fires only from the popup's RESET plate, after its scale-out completes
	if _reset_popup != null:
		return
	main.play_sfx("ui_button_02")
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.5)
	dim.z_index = Z_MODAL
	if _is_portrait_v2():
		dim.position = Vector2(-960, -960)
		dim.size = Vector2(2880, 2560)
	else:
		dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(dim)
	_reset_popup = dim

	var card := TextureRect.new()
	card.texture = _tex("res://assets/ui/hud/selection_box.webp")  # :31
	# expand/stretch BEFORE size -- size-first left the card clamped at the texture minimum
	card.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	card.stretch_mode = TextureRect.STRETCH_SCALE
	card.size = Vector2(202, 177) * 2.0  # :32 popup.size 202x177 world
	var dim_off := -dim.position if _is_portrait_v2() else Vector2.ZERO
	card.position = dim_off + ((Vector2(960, 640) - card.size) / 2.0).round()
	card.pivot_offset = card.size / 2.0
	card.scale = Vector2.ZERO  # :127 popup.scale = (0,0,1)
	dim.add_child(card)
	var reset_sc := Vector2.ONE * 1.56 if _is_portrait_v2() else (Vector2.ONE * 1.14 if PauseMenu.is_mobile() else Vector2.ONE)
	_card_motion(card, true, 0.2, reset_sc)

	var tl := _bold_label("Reset Current Game", 40, Color.WHITE)
	tl.position = Vector2(22, 28)
	tl.size = Vector2(360, 44)
	tl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(tl)

	# font 24, not the faithful 32: the DroidSans stand-in wraps to ~8 lines that run under the bottom plates; 24 keeps the 6-line budget
	var ml := _bold_label("All awarded gold, item upgrades, and the current "
		+ "wave will be reset.\n\nAre you sure you want to continue?", 24,
		Color.WHITE)
	ml.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ml.position = Vector2(32, 86)
	ml.size = Vector2(340, 200)
	ml.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ml.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(ml)

	_popup_plate(card, Vector2(0.25 * 202.0 * 2.0, 0), "RESET", _on_reset_confirm)
	_popup_plate(card, Vector2(-0.25 * 202.0 * 2.0, 0), "Cancel", _on_reset_cancel)

func _popup_plate(card: Control, centre_off: Vector2, text: String,
		pressed: Callable) -> void:
	var plate := TextureButton.new()
	plate.texture_normal = _tex(MENU_ART + "upgrade_button_blank.webp")
	plate.ignore_texture_size = true
	plate.stretch_mode = TextureButton.STRETCH_SCALE
	plate.size = Vector2(152, 120) * ART_PX
	plate.position = Vector2(card.size.x / 2.0 - plate.size.x / 2.0 + centre_off.x,
		card.size.y - plate.size.y / 2.0 + centre_off.y)
	plate.pressed.connect(pressed)
	card.add_child(plate)
	var lbl := _bold_label(text, 32, Color.WHITE)
	lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 1))
	lbl.add_theme_constant_override("shadow_offset_x", 4)
	lbl.add_theme_constant_override("shadow_offset_y", -4)
	lbl.position = Vector2(0, -9)
	lbl.size = plate.size
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.add_child(lbl)

func _on_reset_cancel() -> void:
	main.play_sfx("ui_button_02")
	_close_reset_popup(func() -> void: pass)

func _on_reset_confirm() -> void:
	main.play_sfx("ui_button_02")
	_close_reset_popup(_do_reset_game)

func _close_reset_popup(done: Callable) -> void:
	if _reset_popup == null:
		done.call()
		return
	var popup := _reset_popup
	_reset_popup = null
	var card := popup.get_child(0) as TextureRect
	var tw := _card_motion(card,false,0.2)
	tw.tween_callback(func() -> void:
		popup.queue_free()
		done.call())

func _do_reset_game() -> void:
	## no IAP: the reset is a FULL wipe (intentional deviation), re-landing on a fresh main menu
	GameState.fresh_start()
	open_main_menu()

# --------------------------------------------------------------- main menu

# title menu editor (--menueditor, local-only tool: see menu_editor.gd); the
# overrides json it writes ships with the game and shifts these seats
const MENU_LAYOUT_PATH := "res://data/menu_layout_overrides.json"
var _menu_elements: Array = []      # [{leaf, node, size, feet, base}]
var _menu_overrides: Dictionary = {}
var _menu_editor: Node = null

func _desktop_quit_plate() -> TextureButton:
	# Match main-menu original raster button art in English (328x138 baked texture) and carved stone plaque in Chinese.
	var button := TextureButton.new()
	button.name = "DesktopQuit"
	button.texture_normal = _tex(MENU_ART + ("quit_plate.png" if L10n.index > 0 else "quit_button_en.webp"))
	button.ignore_texture_size = true
	button.stretch_mode = TextureButton.STRETCH_SCALE
	button.custom_minimum_size = Vector2(328,138)
	button.size = Vector2(328,138)
	button.position = Vector2(624,495)
	if L10n.index > 0:
		L10n.plate(button, "quit_button")
	_bind_press_tint(button)
	button.pressed.connect(func() -> void:
		button.disabled = true
		_press_node_down(button)
		if main != null:
			main.play_sfx("ui_button_02")
		GameState.save()
		if main != null and main.pause_menu != null:
			main.pause_menu.save_audio_settings()
		get_tree().create_timer(0.20, true, false, true).timeout.connect(func() -> void:
			get_tree().quit()))
	return button

func _build_main_menu() -> void:
	# background + gate mask; draw order reproduces the engine's absolute z (bg < far torch < horseman < mask < near torch): later children draw on top
	_menu_elements = []
	var otext := FileAccess.get_file_as_string(MENU_LAYOUT_PATH)
	var oparsed: Variant = JSON.parse_string(otext) if not otext.is_empty() else null
	if oparsed is Dictionary:
		_menu_overrides = oparsed
		_menu_overrides.erase("gate_mask") # legacy 1136-wide adjustment
	_painted_stage("castle_front")
	var torch_far: AnimatedSprite2D = _spawn_fire(Vector2(311,217),
		2.0 * ART_PX)
	_menu_reg("torch_far", torch_far, Vector2(80, 160))
	_spawn_menu_horse()
	# Duplicate the exact backing quad. Only the silhouette is read from the
	# legacy mask. Both the rider and its lance stay behind the extended wall.
	var mask := TextureRect.new()
	mask.name = "GateForeground"
	mask.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mask.stretch_mode = TextureRect.STRETCH_SCALE
	mask.texture = _bg_bleed.texture
	mask.position = Vector2(-240,-85)
	mask.size = Vector2(1440,810)
	mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shader := Shader.new()
	shader.code = """shader_type canvas_item;
uniform sampler2D gate_alpha : filter_linear, repeat_disable;
uniform float portrait_mist = 0.0;
void fragment() {
	vec2 p = UV * vec2(1440.0,810.0) - vec2(240.0,85.0);
	vec2 st = (p - vec2(0.0,224.0)) / vec2(538.125,346.875);
	float wall = 1.0 - smoothstep(145.0,146.0,p.x);
	float arch = 0.0;
	if (st.x >= 0.0 && st.x <= 1.0 && st.y >= 0.0 && st.y <= 1.0) {
		arch = texture(gate_alpha,st).a;
	}
	float mist = portrait_mist > 0.5 ? pow(smoothstep(0.04, 0.24, UV.y) * smoothstep(0.96, 0.78, UV.y), 1.15) : 1.0;
	COLOR.a *= max(wall,arch) * mist;
}"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("gate_alpha",_tex(MENU_ART + "castle_front_mask.webp"))
	mat.set_shader_parameter("portrait_mist", 1.0 if _is_portrait_v2() else 0.0)
	mask.material = mat
	_art_layer.add_child(mask)

	var torch_near: AnimatedSprite2D = _spawn_fire(Vector2(168,331),
		2.5 * ART_PX)
	_menu_reg("torch_near", torch_near, Vector2(100, 160))

	var logo := TextureRect.new()
	logo.texture = _tex(MENU_ART + "logo.webp")
	_title_logo = logo
	var logo_y := 10.0
	if OS.get_name() == "macOS" and PauseMenu.get_safe_top_canvas(get_viewport()) > 0.0:
		logo_y = 28.0
	logo.position = Vector2(4, logo_y)
	logo.size = Vector2(498, 240)
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(logo)
	_menu_reg("logo", logo, Vector2(498, 240))

	var desktop := not PauseMenu.is_mobile() and not OS.has_feature("web")
	var portrait_mm := PauseMenu.is_portrait(get_viewport())
	var pv2 := _is_portrait_v2()
	if portrait_mm:
		if pv2:
			logo.size = Vector2(760.0, 366.0)
			logo.position = Vector2((960.0 - logo.size.x) * 0.5, _portrait_root_y(17.5) - logo.size.y * 0.5)
		else:
			logo.size = Vector2(620, 298)
			logo.position = Vector2((960.0 - logo.size.x) * 0.5, -180.0)
	if desktop:
		var quit := _desktop_quit_plate()
		_root.add_child(quit)
		_menu_reg("quit_plate",quit,quit.size)
	# Mobile Portrait V2: place PLAY/ENDLESS/INSANE and OPTIONS squarely on the original castle/road artwork (y=224..558), never on black mist.
	var mm_btn_sz := Vector2(390.0, 158.0) if pv2 else Vector2(328.0, 138.0)
	var mm_right_x := 960.0 - mm_btn_sz.x - 16.0
	var mm_play_y := 224.0 if pv2 else (320.0 if portrait_mm else (243.0 if desktop else 378.0))
	var mm_opts_y := (mm_play_y + mm_btn_sz.y + 18.0) if pv2 else (480.0 if portrait_mm else (369.0 if desktop else 512.0))
	var opts := _plate_btn("options_button", MENU_ART, mm_btn_sz)
	opts.position = Vector2(mm_right_x, mm_opts_y) if pv2 else (Vector2(316, 480) if portrait_mm else Vector2(624,369 if desktop else 512))
	opts.pressed.connect(_on_menu_options)
	_root.add_child(opts)
	_menu_reg("options_plate", opts, mm_btn_sz)
	if GameState.current_wave > GameState.active_final_wave():
		var plate_art := "insane_button" if GameState.is_insane_active() else "endless_button"
		var eb := _plate_btn(plate_art, MENU_ART, mm_btn_sz)
		eb.name = "InsanePlate" if GameState.is_insane_active() else "EndlessPlate"
		eb.position = Vector2(mm_right_x, mm_play_y) if pv2 else (Vector2(316, 320) if portrait_mm else Vector2(624,243 if desktop else 378))
		eb.pivot_offset = eb.size / 2.0
		eb.pressed.connect(_on_menu_endless)
		_root.add_child(eb)
		_menu_reg("endless_plate", eb, mm_btn_sz)
		# tween bound to the BUTTON, not menus -- a menus-bound looper outlives the freed plate and Godot aborts teardown with "Infinite loop detected"
		var pt := eb.create_tween().set_loops()
		pt.tween_property(eb, "scale", Vector2.ONE * 1.05, 0.6) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		pt.tween_property(eb, "scale", Vector2.ONE, 0.6) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	else:
		var pb := _plate_btn("play_button", MENU_ART, mm_btn_sz)
		pb.position = Vector2(mm_right_x, mm_play_y) if pv2 else (Vector2(316, 320) if portrait_mm else Vector2(624,243 if desktop else 378))
		pb.pressed.connect(_on_menu_play)
		_root.add_child(pb)
		_menu_reg("play_plate", pb, mm_btn_sz)

	if OS.has_feature("web"):
		var nav: JavaScriptObject = JavaScriptBridge.get_interface("navigator")
		var ua := str(nav.userAgent)
		var standalone: bool = bool(nav.standalone)
		if (ua.contains("iPhone") or ua.contains("iPod")) and not standalone:
			var tip := Label.new()
			tip.text = "Tip: Share > Add to Home Screen plays fullscreen"
			tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			tip.position = Vector2(0, 4)
			tip.size = Vector2(960, 22)
			tip.add_theme_font_size_override("font_size", 13)
			tip.add_theme_color_override("font_color", Color(0.92, 0.9, 0.82, 0.95))
			tip.add_theme_color_override("font_outline_color", Color.BLACK)
			tip.add_theme_constant_override("outline_size", 6)
			tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_root.add_child(tip)
			var tip_tw := tip.create_tween()
			tip_tw.tween_interval(9.0)
			tip_tw.tween_property(tip, "modulate:a", 0.0, 1.2)
			tip_tw.tween_callback(tip.queue_free)

	# --menueditor: attach the title-menu editor overlay last (topmost);
	# E writes MENU_LAYOUT_PATH, applied on every boot above
	if Dbg.args.has("menueditor"):
		var ed_scr: GDScript = load("res://scripts/menu_editor.gd")
		if ed_scr != null:
			_menu_editor = ed_scr.new()
			_menu_editor.setup(_menu_elements)
			_root.add_child(_menu_editor)

func _menu_reg(leaf: String, node: Node, size: Vector2, feet := false) -> void:
	## Register a title-menu element for --menueditor and apply its saved
	## layout delta (menu_layout_overrides.json). Feet-anchored nodes (the
	## horseman) keep their y when the delta shifts the patrol track.
	var e := {"leaf": leaf, "node": node, "size": size, "feet": feet,
		"base": node.position, "delta": Vector2.ZERO,
		"base_dim": (node as Control).size if node is Control else (node as Node2D).scale}
	var d: Variant = _menu_overrides.get(leaf)
	if not PauseMenu.is_portrait(get_viewport()) and d is Array and d.size() >= 2:
		var dv := Vector2(float(d[0]), float(d[1]))
		node.position += dv
		e.delta = dv
		if d.size() >= 4:
			var f := Vector2(float(d[2]), float(d[3]))
			if node is Control:
				(node as Control).size *= f
			elif node is Node2D:
				(node as Node2D).scale *= f
		if leaf == "horseman":
			_horse_x += Vector2(dv.x, 0.0)
	_menu_elements.append(e)

func _spawn_fire(center: Vector2, scale_factor: float) -> AnimatedSprite2D:
	var tex: Texture2D = _tex("res://assets/map/fire_sprite.webp")
	if tex == null:
		return
	var frames := SpriteFrames.new()
	frames.set_animation_speed("default", 15.0)
	frames.set_animation_loop("default", true)
	for i in range(8):
		var at := AtlasTexture.new()
		at.atlas = tex
		at.region = Rect2(float(i % 4) * 32.0, (0.0 if i < 4 else 1.0) * 64.0, 32.0, 64.0)
		frames.add_frame("default", at)
	var f := AnimatedSprite2D.new()
	f.sprite_frames = frames
	f.position = center  # AnimatedSprite2D draws centred on position
	f.scale = Vector2.ONE * scale_factor
	f.modulate = Color(1, 1, 1, 0.75)
	f.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_art_layer.add_child(f)
	f.play("default")
	return f

func _on_menu_options() -> void:
	main.play_sfx("ui_button_02")
	open_options()

func _on_menu_play() -> void:
	## past wave 1 the upgrade menu opens; a fresh save plays the intro first (post-video target stays the wave -- kept deviation)
	main.play_sfx("ui_button_02")
	# PLAY clamps a save past active_final_wave back down -- only the ENDLESS plate enters the endless sentinel
	if GameState.current_wave > GameState.active_final_wave():
		GameState.current_wave = GameState.active_final_wave()
	if GameState.current_wave > 1:
		transition(open_upgrades)
	elif GameState.has_seen_intro:
		_launch_wave()
	else:
		_play_intro("play")

# ------------------------------------------------------------ intro video

var _intro_playing := false
var _intro_from := ""
var _intro_overlay: Control = null

func _play_intro(from: String) -> void:
	## pause music, fullscreen movie, resume music + set the flag -- tap, BACK, and natural end all converge here
	# harness runs must NEVER play the 66-second movie; GameState.save() no-ops under cmdline args, so the flag set here is memory-only
	# the original never stacked intro videos -- ignore re-entry
	if _intro_playing:
		return
	for flag in ["smoke-test", "wave", "sandbox", "menupreview", "banner", "menu"]:
		if Dbg.args.has(flag):
			GameState.has_seen_intro = true
			if from == "play":
				_launch_wave()
			return
	if main.music_player != null:
		main.music_player.stop()
	var overlay := Control.new()
	overlay.name = "IntroVideoOverlay"
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	var black := ColorRect.new()
	black.color = Color.BLACK
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(black)
	var vp := VideoStreamPlayer.new()
	vp.stream = load("res://assets/video/aod_intro.ogv")
	# a streamless player (Theora asset absent) no-ops play() and never fires `finished`, stranding the overlay -- route to the post-video path instead
	if vp.stream == null:
		GameState.has_seen_intro = true
		if from == "play":
			_launch_wave()
		return
	vp.expand = true
	vp.set_anchors_preset(Control.PRESET_FULL_RECT)
	vp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Both macOS and mobile render intro over solid black with 3:2 framing and hide the menu/battlefield behind it.
	var fit := AspectRatioContainer.new()
	fit.ratio = 1.5
	fit.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(fit)
	fit.add_child(vp)
	var catcher := Control.new()
	catcher.set_anchors_preset(Control.PRESET_FULL_RECT)
	catcher.mouse_filter = Control.MOUSE_FILTER_STOP
	catcher.gui_input.connect(func(ev: InputEvent) -> void:
		if (ev is InputEventMouseButton and ev.pressed) or (ev is InputEventScreenTouch and ev.pressed):
			_intro_finish()
	)
	overlay.add_child(catcher)
	vp.finished.connect(_intro_finish)
	_intro_playing = true
	_intro_from = from
	_intro_overlay = overlay
	_set_menus_visible(false)
	main.hide()
	add_child(overlay)
	vp.play()

func _unhandled_input(event: InputEvent) -> void:
	if _intro_playing and event.is_action_pressed("ui_cancel"):
		_intro_finish()

func _intro_finish() -> void:
	## the single completion path; `finished`/tap/Esc double-fires are swallowed by the _intro_playing guard
	if not _intro_playing:
		return
	_intro_playing = false
	main.show()
	_set_menus_visible(true)
	if _intro_overlay != null and is_instance_valid(_intro_overlay):
		_intro_overlay.queue_free()
	_intro_overlay = null
	var from := _intro_from
	_intro_from = ""
	main.play_menu_music()  # chunks.music.playSong() (guards null internally)
	GameState.has_seen_intro = true
	GameState.save()
	if from == "play":
		_launch_wave()
	# "options" replay: the options screen never closed -- stay put

func _on_menu_endless() -> void:
	main.play_sfx("ui_button_02")
	GameState.current_wave = GameState.endless_wave()
	transition(open_upgrades)

func _spawn_menu_horse() -> void:
	## the patrolling horseman -- live 3D actor when supported, baked strips as the headless/no-model fallback
	var meta: Dictionary = DB.load_json("res://data/unit_anims.json").get("horseman", {})
	var model_uri := str(DB.entry("units", "horseman").get("model", ""))
	if not meta.is_empty() and GrannyActor3D.supports_model(model_uri):
		var u := Unit.create(main, "horseman", 1, Unit.Team.ALLY)
		u.ai_enabled = false
		u.is_prop = true
		var bounds := _horse_bounds_x()
		u.scale = Vector2.ONE * 2.0 * 0.9
		u.position = Vector2(bounds.x, 530.0)
		_art_layer.add_child(u)
		# AFTER add_child -- set_process(false) before tree entry is reset on NOTIFICATION_ENTER_TREE and the Unit's own _process would terrain-snap the prop
		u.set_process(false)  # menus.gd drives position + clips (no terrain snap)
		_horse_unit = u
		_horse_x = bounds
		_horse_dist = bounds.y - bounds.x
		_horse_state = "wait_out"
		# randf() * 2.0 IS the authentic initial delay (SleepAction(math.random() * 2)) -- not a bug
		_horse_t = randf() * 2.0
		_menu_reg("horseman", u, Vector2(190, 260), true)
		return
	if meta.is_empty():
		return
	var fw: int = maxi(int(meta.get("frame_w", 1)), 1)
	var fh: int = maxi(int(meta.get("frame_h", 1)), 1)
	var frames := SpriteFrames.new()
	for clip: String in ["walk", "idle", "attack_b"]:
		var info: Dictionary = meta.get("clips", {}).get(clip, {})
		if info.is_empty() or not ResourceLoader.exists(str(info.get("file", ""))):
			continue
		var tex: Texture2D = load(str(info["file"]))
		frames.add_animation(clip)
		frames.set_animation_speed(clip, float(info.get("fps", 18)))
		frames.set_animation_loop(clip, clip == "walk")
		var cols: int = maxi(int(info.get("cols", int(info.get("frames", 1)))), 1)
		for i in int(info.get("frames", 1)):
			var at := AtlasTexture.new()
			at.atlas = tex
			at.region = Rect2((i % cols) * fw, (i / cols) * fh, fw, fh)
			frames.add_frame(clip, at)
	if not frames.has_animation("walk"):
		return
	var bounds2 := _horse_bounds_x()
	_horse = AnimatedSprite2D.new()
	_horse.sprite_frames = frames
	_horse.scale = Vector2(0.42, 0.42)  # lua horse.scale 0.9 at the menu camera
	_horse.position = Vector2(bounds2.x, 640 - 100 - fh * 0.21)
	_horse.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_art_layer.add_child(_horse)
	_horse_x = bounds2
	_horse_dist = bounds2.y - bounds2.x
	_horse_state = "wait_out"
	_horse_t = randf() * 2.0
	_menu_reg("horseman", _horse, Vector2(180, 120), true)

const HORSE_SPEED := 320.0       # consistent gallop speed in _root px/s

var _gallop_cd := 0.0
var _horse_dist := 1600.0        # one-way patrol distance in screen px
var _horse_unit: Unit = null     # FINAL-07: the live 3D horseman (windowed)

func _horse_bounds_x() -> Vector2:
	## Compute true off-screen left/right X endpoints in _root local coordinates (accounting for widescreen bleed).
	var vis_left := 0.0
	var vis_right := 960.0
	var vp := get_viewport()
	if vp != null and is_instance_valid(_art_layer):
		var tr := _art_layer.get_global_transform()
		var sx := maxf(tr.get_scale().x, 0.01)
		var vp_w := float(vp.get_visible_rect().size.x)
		vis_left = (0.0 - tr.origin.x) / sx
		vis_right = (vp_w - tr.origin.x) / sx
	var margin := 260.0
	return Vector2(minf(-300.0, vis_left - margin), maxf(1220.0, vis_right + margin))

func _horse_alive() -> bool:
	if _horse_unit != null:
		return is_instance_valid(_horse_unit)
	return _horse != null and is_instance_valid(_horse)

func _horse_pos() -> Vector2:
	return _horse_unit.position if _horse_unit != null else _horse.position

func _horse_set_x(x: float) -> void:
	if _horse_unit != null:
		_horse_unit.position.x = x
	else:
		_horse.position.x = x

func _horse_move_x(dx: float) -> void:
	if _horse_unit != null:
		_horse_unit.position.x += dx
	else:
		_horse.position.x += dx

func _set_horse_facing(dir: float) -> void:
	if _horse_unit != null and is_instance_valid(_horse_unit):
		if _horse_unit.actor3d != null:
			_horse_unit.actor3d.set_facing_flip(
				dir * _horse_unit._authored_facing < 0.0)
		elif _horse_unit.anim != null:
			_horse_unit.anim.flip_h = dir * _horse_unit._authored_facing < 0.0
	elif _horse != null:
		_horse.flip_h = dir < 0.0  # authored facing is right (model_facing)

func _horse_play(clip: String, loop := false) -> void:
	if _horse_unit != null and is_instance_valid(_horse_unit):
		if _horse_unit.actor3d != null and _horse_unit.actor3d.has_clip(clip):
			_horse_unit.actor3d.play_clip(clip, loop)
	elif _horse != null and _horse.sprite_frames.has_animation(clip):
		_horse.play(clip)

func _horse_clip_len(clip: String) -> float:
	if _horse_unit != null and is_instance_valid(_horse_unit) \
			and _horse_unit.actor3d != null:
		return _horse_unit.actor3d.get_clip_length(clip)
	if _horse != null and _horse.sprite_frames.has_animation(clip):
		return _horse.sprite_frames.get_frame_count(clip) \
			/ maxf(_horse.sprite_frames.get_animation_speed(clip), 1.0)
	return 0.0

func _play_gallop() -> void:
	## Dedicated single AudioStreamPlayer on the SFX bus for the menu scout gallop so clips never overlap.
	if _gallop_player == null or not is_instance_valid(_gallop_player):
		_gallop_player = AudioStreamPlayer.new()
		_gallop_player.bus = "SFX"
		var p := "res://assets/audio/fx_gallop_1.ogg"
		if ResourceLoader.exists(p):
			_gallop_player.stream = load(p)
		_gallop_player.volume_db = -8.0
		add_child(_gallop_player)
	if _gallop_player.stream != null and not _gallop_player.playing:
		_gallop_player.play()

func _stop_gallop() -> void:
	if _gallop_player != null and is_instance_valid(_gallop_player) and _gallop_player.playing:
		_gallop_player.stop()

func _play_sfx_safe(key: String, vol := 0.0) -> void:
	if main != null:
		main.play_sfx(key, vol)

func _tick_horse(dt: float) -> void:
	if not _horse_alive():
		_stop_gallop()
		return
	var bounds := _horse_bounds_x()
	_horse_x = bounds
	_horse_t -= dt
	match _horse_state:
		"wait_out":
			_stop_gallop()
			if _horse_t <= 0.0:
				_horse_set_x(bounds.x)
				_set_horse_facing(1.0)
				_horse_play("walk", true)
				_play_gallop()
				_horse_state = "walk_right"
		"walk_right":
			_horse_move_x(HORSE_SPEED * dt)
			_play_gallop()
			if _horse_pos().x >= bounds.y:
				_horse_set_x(bounds.y)
				_stop_gallop()
				_horse_state = "wait_back"
				_horse_t = 1.5 + randf() * 5.0
				if randf() <= 0.4:
					_play_sfx_safe("objects_effects_soldier_a_scout_approaches", -6.0)
					_horse_t = maxf(_horse_t, 1.5)
		"wait_back":
			_stop_gallop()
			if _horse_t <= 0.0:
				_set_horse_facing(-1.0)
				var roll := randf()
				if roll <= 0.3:
					_horse_play("idle", true)
					_horse_state = "look_a"
					_horse_t = 0.5
				elif roll <= 0.6:
					_horse_play("idle", true)
					_horse_state = "rear_a"
					_horse_t = randf() * 2.0
				else:
					_horse_play("walk", true)
					_play_gallop()
					_horse_state = "walk_left"
		"walk_left":
			_horse_move_x(-HORSE_SPEED * dt)
			_play_gallop()
			if _horse_pos().x <= bounds.x:
				_horse_set_x(bounds.x)
				_stop_gallop()
				_horse_state = "cooldown"
				_horse_t = 1.5 + randf() * 6.0
		"look_a":
			_stop_gallop()
			# no snort in the audio manifest -- a quiet whinny stands in
			if _horse_t <= 0.0:
				_play_sfx_safe("fx_whinny_3", -14.0)
				_horse_state = "look_b"
				_horse_t = 1.0 + randf() * 2.0
		"look_b":
			_stop_gallop()
			if _horse_t <= 0.0:
				_set_horse_facing(-1.0)
				_horse_play("walk", true)
				_play_gallop()
				_horse_state = "walk_left"
		"rear_a":
			_stop_gallop()
			if _horse_t <= 0.0:
				_play_sfx_safe("fx_whinny_5", -6.0)
				_horse_play("attack_b", false)
				_horse_state = "rear_b"
				_horse_t = _horse_clip_len("attack_b") + 0.4
		"rear_b":
			_stop_gallop()
			if _horse_t <= 0.0:
				_set_horse_facing(-1.0)
				_horse_play("walk", true)
				_play_gallop()
				_horse_state = "walk_left"
		"cooldown":
			_stop_gallop()
			if _horse_t <= 0.0:
				_horse_state = "wait_out"
				_horse_t = randf() * 2.0

func _process(dt: float) -> void:
	if _menu_editor != null:
		_stop_gallop()
		return  # the editor owns the menu: patrol and timers stand down
	if _intro_playing:
		_stop_gallop()
		return  # the intro movie owns the screen: no horse patrol or gallop
	if state != "main_menu":
		_stop_gallop()
		return
	_menu_t += dt
	_tick_horse(dt)
