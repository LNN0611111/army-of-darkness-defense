extends CanvasLayer
class_name PauseMenu
## ESC pause overlay & unified audio/display/MetalFX settings manager.
## Runs while the tree is paused; RESTART re-enters the CURRENT wave (save intact), QUIT returns to the menu flow.

const SETTINGS_PATH := "user://settings.json"
const MENU_ART := "res://assets/ui/menu/"
const HUD_ART := "res://assets/ui/hud/"
# native texture px -> screen px at the 960x640 design size (ratio 480/1024, world drawn 2x)
const ART_PX := (480.0 / 1024.0) * 2.0

const MAX_SUPPORTED_RES_W := 3840
const MAX_SUPPORTED_RES_H := 2160

const RESOLUTION_PRESETS := [
	{"label": "Auto (Native)", "w": 0, "h": 0},
	{"label": "960 x 640", "w": 960, "h": 640},
	{"label": "1280 x 800", "w": 1280, "h": 800},
	{"label": "1440 x 960", "w": 1440, "h": 960},
	{"label": "1680 x 1050", "w": 1680, "h": 1050},
	{"label": "1920 x 1080", "w": 1920, "h": 1080},
	{"label": "1920 x 1200", "w": 1920, "h": 1200},
	{"label": "2560 x 1440", "w": 2560, "h": 1440},
	{"label": "2560 x 1600", "w": 2560, "h": 1600},
	{"label": "3024 x 1986", "w": 3024, "h": 1986},
	{"label": "3840 x 2160", "w": 3840, "h": 2160},
]

signal display_settings_changed

var main: Node2D

var _root: Control
var _safe_frame: Control
var _pause_base_y: Dictionary = {}
var _wave_label: Label
var _paused_plate: TextureRect
var _resume_btn: TextureButton
var _restart_btn: TextureButton
var _quit_btn: TextureButton
var _sound_btn: TextureButton
var _music_btn: TextureButton
var _sound_check: TextureRect
var _music_check: TextureRect
var _mfx_btn: Button
var _zoom_box: Control
var _zoom_lbl: Label
var _zoom_slider: HSlider
var _zoom_val_lbl: Label

static var portrait_enabled := false
static var _last_applied_orientation := -1
static var _aod_slider_knob_cache: Dictionary = {}

var sound_on := true
var music_on := true
var fullscreen_on := true
var fps_limit := 60
var metalfx_on := true
var fsr_on := true
var _fsr_layer: CanvasLayer = null
var _fsr_rect: ColorRect = null
var level_select_on := false
var dlc_content_on := false
var portrait_mode_on := false
var original_knockback_on := false
var original_catapults_on := false
var original_wiseman_heal_on := false
static var portrait_zoom_pct := 120  # player portrait battle-camera zoom factor (80..150, step 5, default 120%)
var custom_res_w := 0
var custom_res_h := 0

func _ready() -> void:
	layer = 40
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load_saved_prefs()

	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.visible = false
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.58)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)

	_safe_frame = Control.new()
	_safe_frame.size = Vector2(960, 640)
	_root.add_child(_safe_frame)

	# Clean, aligned vertical layout: clear of the top HUD wave bar (y=14..66) and bottom unit tray (y=540..640).
	var wave := Label.new()
	wave.text = GameState.wave_label()
	wave.add_theme_font_size_override("font_size", 50)
	wave.add_theme_color_override("font_color", Color(0.96, 0.76, 0.28))
	wave.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 1))
	wave.add_theme_constant_override("shadow_offset_x", 3)
	wave.add_theme_constant_override("shadow_offset_y", 3)
	wave.add_theme_constant_override("shadow_outline_size", 7)
	wave.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	wave.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	wave.position = Vector2(0, 72)
	wave.size = Vector2(960, 52)
	_safe_frame.add_child(wave)
	_wave_label = wave  # toggle() re-bakes the text on every pause-open
	wave.add_theme_font_override("font", L10n.serif)

	_paused_plate = _plate(HUD_ART + "paused", Vector2(480.0 - 130.0, 120.0),
		Vector2(260.0, 102.0))
	_safe_frame.add_child(_paused_plate)

	# Upper action block (228px wide, centered x=366..594): natural aspect UNPAUSE on top, equal-height RESTART + QUIT flush underneath.
	_resume_btn = _button(HUD_ART + "resume_button", Vector2(228.0, 86.0),
		Vector2(366.0, 228.0))
	_resume_btn.pressed.connect(_on_resume)
	_safe_frame.add_child(_resume_btn)

	_restart_btn = _button(HUD_ART + "restart", Vector2(108.0, 70.0),
		Vector2(366.0, 324.0))
	_restart_btn.pressed.connect(_on_restart)
	_safe_frame.add_child(_restart_btn)

	_quit_btn = _button(HUD_ART + "quit_button", Vector2(108.0, 70.0),
		Vector2(486.0, 324.0))
	_quit_btn.pressed.connect(_on_quit)
	_safe_frame.add_child(_quit_btn)

	# Lower toggle block (408px wide, centered x=276..684): symmetric MUSIC + SOUND, Metal FX bar flush underneath.
	_music_btn = _button(MENU_ART + "music_button", Vector2(196.0, 70.0),
		Vector2(276.0, 404.0))
	_music_btn.pressed.connect(_on_music)
	_safe_frame.add_child(_music_btn)
	_sound_btn = _button(MENU_ART + "sound_button", Vector2(196.0, 70.0),
		Vector2(488.0, 404.0))
	_sound_btn.pressed.connect(_on_sound)
	_safe_frame.add_child(_sound_btn)
	_music_check = _check_mark(_music_btn)
	_sound_check = _check_mark(_sound_btn)

	_mfx_btn = L10n.stone_button("", Vector2(408, 48))
	_mfx_btn.name = "Upscale"
	_mfx_btn.focus_mode = Control.FOCUS_NONE
	_mfx_btn.position = Vector2(276, 486)
	_mfx_btn.add_theme_font_size_override("font_size", 21)
	L10n.relief(_mfx_btn)
	_mfx_btn.pressed.connect(func() -> void: toggle_upscale())
	_safe_frame.add_child(_mfx_btn)

	# Portrait-only live Camera Zoom slider inside Pause Menu (AoD carved stone plaque matching L10n.stone_button; no Button child so desktop QA counts remain unchanged).
	_zoom_box = PanelContainer.new()
	_zoom_box.name = "PortraitZoomPanel"
	var zst := StyleBoxTexture.new()
	zst.texture = load(MENU_ART + "upgrade_button_blank.webp")
	zst.set_texture_margin_all(14.0)
	zst.content_margin_left = 22.0
	zst.content_margin_right = 22.0
	zst.content_margin_top = 10.0
	zst.content_margin_bottom = 10.0
	zst.modulate_color = Color(0.92, 0.90, 0.88, 1.0)
	_zoom_box.add_theme_stylebox_override("panel", zst)
	_zoom_box.visible = false
	_safe_frame.add_child(_zoom_box)
	var zhb := HBoxContainer.new()
	zhb.alignment = BoxContainer.ALIGNMENT_CENTER
	zhb.add_theme_constant_override("separation", 16)
	_zoom_box.add_child(zhb)
	_zoom_lbl = Label.new()
	_zoom_lbl.text = L10n.t("Camera Zoom:")
	_zoom_lbl.add_theme_font_override("font", L10n.serif)
	_zoom_lbl.add_theme_font_size_override("font_size", 30)
	L10n.relief(_zoom_lbl, Color("fff5e8"))
	_zoom_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	zhb.add_child(_zoom_lbl)
	_zoom_slider = HSlider.new()
	_zoom_slider.name = "PortraitZoomSlider"
	_zoom_slider.min_value = 80
	_zoom_slider.max_value = 150
	_zoom_slider.step = 5
	_zoom_slider.value = portrait_zoom_pct
	_zoom_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_zoom_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_zoom_slider.custom_minimum_size = Vector2(280.0, 52.0)
	style_aod_slider(_zoom_slider, 44)
	_zoom_slider.value_changed.connect(func(val: float) -> void:
		var pct := int(round(val))
		if _zoom_val_lbl != null:
			_zoom_val_lbl.text = "%d%%" % pct
		set_portrait_zoom(pct))
	zhb.add_child(_zoom_slider)
	_zoom_val_lbl = Label.new()
	_zoom_val_lbl.text = "%d%%" % portrait_zoom_pct
	_zoom_val_lbl.add_theme_font_override("font", L10n.serif)
	_zoom_val_lbl.add_theme_font_size_override("font_size", 30)
	L10n.relief(_zoom_val_lbl, Color("ffdb64"))
	_zoom_val_lbl.custom_minimum_size = Vector2(96.0, 44.0)
	_zoom_val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_zoom_val_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	zhb.add_child(_zoom_val_lbl)

	for c in _safe_frame.get_children():
		if c is Control:
			_pause_base_y[c] = (c as Control).position.y
	L10n.changed.connect(_refresh_display_buttons)
	_refresh_display_buttons()
	if get_viewport() != null:
		get_viewport().size_changed.connect(_display_resized)
	_apply_initial_display()

var _display_epoch := 0

func _cover_mac_screen() -> void:
	var screen := DisplayServer.window_get_current_screen()
	var size := DisplayServer.screen_get_size(screen)
	var origin := DisplayServer.screen_get_position(screen)
	if size.x <= 0 or size.y <= 0:
		return
	if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	if not DisplayServer.window_get_flag(DisplayServer.WINDOW_FLAG_BORDERLESS):
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS,true)
	if DisplayServer.window_get_size() != size:
		DisplayServer.window_set_size(size)
	if DisplayServer.window_get_position() != origin:
		DisplayServer.window_set_position(origin)

func _cover_windows_screen() -> void:
	## Ensure Windows fullscreen truly fills the entire physical monitor edge-to-edge (no right/bottom gap under DPI scaling or DWM).
	var screen := DisplayServer.window_get_current_screen()
	var size := DisplayServer.screen_get_size(screen)
	var origin := DisplayServer.screen_get_position(screen)
	if size.x > 0 and size.y > 0:
		var cur_sz0 := DisplayServer.window_get_size()
		var cur_pos0 := DisplayServer.window_get_position()
		var is_covering: bool = cur_sz0.x >= size.x - 2 and cur_sz0.y >= size.y - 2 and absi(cur_pos0.x - origin.x) <= 2 and absi(cur_pos0.y - origin.y) <= 2
		if is_covering and (DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN or DisplayServer.window_get_flag(DisplayServer.WINDOW_FLAG_BORDERLESS)):
			return
	if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	if size.x <= 0 or size.y <= 0:
		return
	var cur_sz := DisplayServer.window_get_size()
	if cur_sz.x < size.x - 2 or cur_sz.y < size.y - 2:
		# Fallback to borderless monitor-spanning window when Windows DWM/VM caps WINDOW_MODE_FULLSCREEN smaller than the display.
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
		DisplayServer.window_set_position(origin)
		DisplayServer.window_set_size(size)

func _settle_display(retry_fullscreen: bool) -> void:
	# AppKit, Win32 DWM, and UIKit publish the final frame and safe area after the first resize.
	_display_epoch += 1
	var epoch := _display_epoch
	for delay in [0.12,0.64]:
		await get_tree().create_timer(delay,true).timeout
		if epoch != _display_epoch:
			return
		if retry_fullscreen and fullscreen_on and OS.get_name() == "macOS":
			_cover_mac_screen()
			var monitor := DisplayServer.window_get_current_screen()
			print("[Display] screen=",DisplayServer.screen_get_size(monitor)," position=",DisplayServer.window_get_position()," window=",DisplayServer.window_get_size()," top=",get_safe_top_canvas(get_viewport()))
		elif retry_fullscreen and fullscreen_on and OS.get_name() == "Windows":
			_cover_windows_screen()
		elif retry_fullscreen and delay > 0.6 and fullscreen_on and DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_WINDOWED:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		_emit_display_refit()

func _display_resized() -> void:
	_update_safe_frame()
	if is_mobile():
		_settle_display(false)
	elif OS.get_name() == "macOS" and fullscreen_on and DisplayServer.get_name() != "headless" and not Dbg.args.has("sandbox"):
		_settle_display(true)
	elif OS.get_name() == "Windows" and fullscreen_on and DisplayServer.get_name() != "headless" and not Dbg.args.has("sandbox"):
		var scr := DisplayServer.window_get_current_screen()
		var scr_sz := DisplayServer.screen_get_size(scr)
		var win_sz := DisplayServer.window_get_size()
		if scr_sz.x > 0 and scr_sz.y > 0 and (win_sz.x < scr_sz.x - 2 or win_sz.y < scr_sz.y - 2):
			_settle_display(true)

func _apply_initial_display() -> void:
	apply_display_settings(false)
	_update_safe_frame()

func _plate(art_path: String, pos: Vector2, sz: Vector2) -> TextureRect:
	var tr := TextureRect.new()
	tr.texture = load(art_path + ".webp")
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.position = pos
	tr.size = sz
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	L10n.plate(tr,art_path.get_file())
	L10n.changed.connect(func() -> void: _refresh_plate(tr,art_path.get_file()))
	return tr

func _refresh_plate(button: Control, key: String) -> void:
	if is_instance_valid(button):
		L10n.plate(button,key)

func _button(art_path: String, sz: Vector2, pos: Vector2) -> TextureButton:
	var b := TextureButton.new()
	b.texture_normal = load(art_path + ".webp")
	b.ignore_texture_size = true
	b.stretch_mode = TextureButton.STRETCH_SCALE
	b.position = pos
	b.size = sz
	L10n.plate(b,art_path.get_file())
	L10n.changed.connect(func() -> void: _refresh_plate(b,art_path.get_file()))
	b.mouse_entered.connect(func() -> void:
		b.modulate = Color(0.7, 0.7, 0.7, 1.0))
	b.mouse_exited.connect(func() -> void:
		if not b.button_pressed:
			b.modulate = Color.WHITE)
	b.button_down.connect(func() -> void:
		b.modulate = Color(0.7, 0.7, 0.7, 1.0))
	b.button_up.connect(func() -> void:
		b.modulate = Color.WHITE)
	return b

func _check_mark(btn: TextureButton) -> TextureRect:
	var c := TextureRect.new()
	c.texture = load(MENU_ART + "check.webp")
	c.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	c.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	c.size = Vector2(54.0, 52.0)
	c.position = Vector2(btn.size.x - c.size.x - 4.0, btn.size.y - c.size.y - 2.0)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(c)
	return c

func _click() -> void:
	if main != null:
		main.play_priority("ui_button_02", "pause_ui")

func _on_resume() -> void:
	toggle()

func _on_restart() -> void:
	# re-enter the CURRENT wave with the save intact — NOT new-game, nothing is wiped.
	_click()
	GameState.save()
	_root.visible = false
	get_tree().paused = false
	if main != null:
		main.menus.transition(main.start_wave.bind(GameState.current_wave))

func _on_quit() -> void:
	_click()
	if main != null:
		main.menus.transition(_exit_to_shop)

func _exit_to_shop() -> void:
	# leave for the menu flow — teardown_battle() strips the abandoned wave; never get_tree().quit().
	GameState.save()
	_root.visible = false
	get_tree().paused = false
	if main != null:
		main.teardown_battle()
	if main != null and main.menus != null:
		if main.menus.is_open():
			main.menus.close()
		main.menus._from_win = false
		if GameState.current_wave <= 2:
			# Before Wave 2 is completed (cannot formally enter Upgrades yet): quit battle back to Main Menu (all platforms).
			main.menus.open_main_menu()
		else:
			main.menus.open_upgrades()

func _can_open_pause() -> bool:
	if _root.visible:
		return true
	if main == null:
		return false
	if main.wave_over:
		return false
	if main.menus != null and (main.menus.is_open() or main.menus.is_intro_playing()):
		return false
	if main.tutorial != null and main.tutorial.is_hurt_modal_open():
		return false
	return true

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F11 and not is_mobile():
		set_fullscreen(not fullscreen_on)
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo \
			and event.keycode == KEY_ESCAPE:
		if not _can_open_pause():
			return
		toggle()
		get_viewport().set_input_as_handled()

func is_open() -> bool:
	return _root.visible

func sync_from_buses() -> void:
	var sfx := AudioServer.get_bus_index("SFX")
	if sfx >= 0:
		sound_on = not AudioServer.is_bus_mute(sfx)
	var mus := AudioServer.get_bus_index("Music")
	if mus >= 0:
		music_on = not AudioServer.is_bus_mute(mus)
	if _sound_check != null:
		_sound_check.visible = sound_on
	if _music_check != null:
		_music_check.visible = music_on

func toggle() -> void:
	var opening := not _root.visible
	if opening and not _can_open_pause():
		return
	_click()
	_root.visible = opening
	if opening and main != null:
		main.reset_steering()
	get_tree().paused = opening
	if opening:
		_wave_label.text = GameState.wave_label()
		sync_from_buses()
		_refresh_display_buttons()
		_update_safe_frame()

func _on_sound() -> void:
	set_sound(not sound_on)

func _on_music() -> void:
	set_music(not music_on)

## shared with the main-menu options screen — one settings writer for both entry points.
func set_sound(on: bool) -> void:
	sound_on = on
	var idx := AudioServer.get_bus_index("SFX")
	if idx >= 0:
		AudioServer.set_bus_mute(idx, not sound_on)
	if _sound_check != null:
		_sound_check.visible = sound_on
	_click()
	_save_settings()

func set_music(on: bool) -> void:
	music_on = on
	var idx := AudioServer.get_bus_index("Music")
	if idx >= 0:
		AudioServer.set_bus_mute(idx, not music_on)
	if _music_check != null:
		_music_check.visible = music_on
	_click()
	_save_settings()

# ------------------------------------------------------- display / MetalFX

func set_fullscreen(on: bool) -> void:
	fullscreen_on = on
	_click()
	apply_display_settings(true)

func set_frame_limit(limit: int) -> void:
	if limit in [30, 60, 120]:
		fps_limit = limit
		Engine.max_fps = limit
		_save_settings()

func set_metalfx(on: bool) -> void:
	if not is_metalfx_platform():
		metalfx_on = false
		return
	metalfx_on = on
	_click()
	apply_display_settings(true)

func set_fsr(on: bool) -> void:
	if not is_fsr_platform():
		fsr_on = false
		return
	fsr_on = on
	_click()
	apply_display_settings(true)

func toggle_upscale() -> void:
	if is_fsr_platform():
		set_fsr(not fsr_on)
	else:
		set_metalfx(not metalfx_on)

func set_level_select(on: bool) -> void:
	level_select_on = on
	_click()
	_save_settings()
	display_settings_changed.emit()

func set_dlc_content(on: bool) -> void:
	dlc_content_on = on
	_click()
	GameState.set_dlc_content(on, true)
	_save_settings()
	display_settings_changed.emit()

func set_portrait_zoom(pct: int) -> void:
	portrait_zoom_pct = clampi(int(round(float(pct) / 5.0)) * 5, 80, 150)
	if _zoom_slider != null and is_instance_valid(_zoom_slider) and int(_zoom_slider.value) != portrait_zoom_pct:
		_zoom_slider.set_value_no_signal(float(portrait_zoom_pct))
	if _zoom_val_lbl != null and is_instance_valid(_zoom_val_lbl):
		_zoom_val_lbl.text = "%d%%" % portrait_zoom_pct
	_save_settings()
	display_settings_changed.emit()

func set_original_knockback(on: bool) -> void:
	original_knockback_on = on
	_click()
	GameState.set_original_knockback(on)
	_save_settings()
	display_settings_changed.emit()

func set_original_catapults(on: bool) -> void:
	original_catapults_on = on
	_click()
	GameState.set_original_catapults(on)
	_save_settings()
	display_settings_changed.emit()

func set_original_wiseman_heal(on: bool) -> void:
	original_wiseman_heal_on = on
	_click()
	GameState.set_original_wiseman_heal(on)
	_save_settings()
	display_settings_changed.emit()

func set_portrait_mode(on: bool) -> void:
	portrait_mode_on = on
	portrait_enabled = on
	_click()
	_apply_ios_orientation()
	_save_settings()
	_update_safe_frame()
	display_settings_changed.emit()
	if not DisplayServer.get_name() == "headless":
		_settle_display(false)

func _apply_ios_orientation() -> void:
	portrait_enabled = portrait_mode_on and is_mobile_phone()
	_set_mobile_screen_orientation(portrait_enabled)

static func _set_mobile_screen_orientation(portrait: bool) -> void:
	if DisplayServer.get_name() == "headless":
		return
	if not is_mobile():
		return
	var target := DisplayServer.SCREEN_PORTRAIT if (portrait and is_mobile_phone()) else DisplayServer.SCREEN_SENSOR_LANDSCAPE
	if _last_applied_orientation == target:
		return
	_last_applied_orientation = target
	DisplayServer.screen_set_orientation(target)

static func apply_boot_orientation() -> void:
	## Runs at earliest boot before menus/loading build: defaults strictly to Landscape on mobile,
	## and only enables Portrait display logic when saved portrait_mode == true on a phone.
	var parsed := _read_settings_dict()
	var saved_portrait := bool(parsed.get("portrait_mode", false)) if not parsed.is_empty() else false
	portrait_enabled = saved_portrait and is_mobile_phone()
	_set_mobile_screen_orientation(portrait_enabled)

func set_resolution(w: int, h: int) -> void:
	if fullscreen_on:
		return
	if w <= 0 or h <= 0:
		custom_res_w = 0
		custom_res_h = 0
	else:
		custom_res_w = clampi(w, 640, MAX_SUPPORTED_RES_W)
		custom_res_h = clampi(h, 480, MAX_SUPPORTED_RES_H)
	_click()
	apply_display_settings(true)

func resolution_label() -> String:
	if fullscreen_on:
		return "Auto (Fullscreen)"
	if custom_res_w <= 0 or custom_res_h <= 0:
		return "Auto (Native)"
	return "%d x %d" % [custom_res_w, custom_res_h]

const UPSCALE_TITLE := "Metal FX Upscale"
const FSR_TITLE := "FSR Upscale"
const FEATURE_WINDOWS_FSR := true  # Rollback switch for Windows Scheme A (FSR 1.0 RCAS sharpening + 3.0x 3D actor supersampling)

static func is_fsr_platform() -> bool:
	return FEATURE_WINDOWS_FSR and (OS.get_name() == "Windows" or Dbg.args.has("fsr-test"))

static func is_upscale_platform() -> bool:
	return is_metalfx_platform() or is_fsr_platform()

static func upscale_title() -> String:
	return FSR_TITLE if is_fsr_platform() else UPSCALE_TITLE

func upscale_supported() -> bool:
	if is_fsr_platform():
		return GrannyActor3D.is_fsr_supported()
	return GrannyActor3D.is_metalfx_supported()

func upscale_enabled() -> bool:
	return fsr_on if is_fsr_platform() else metalfx_on

func upscale_state() -> String:
	if not upscale_supported():
		return L10n.t("Unavailable")
	return L10n.t("ON" if upscale_enabled() else "OFF")

func _ensure_fsr_overlay() -> void:
	if _fsr_layer != null and is_instance_valid(_fsr_layer):
		return
	_fsr_layer = CanvasLayer.new()
	_fsr_layer.name = "WindowsFSROverlay"
	_fsr_layer.layer = 9  # Above battlefield & 3D actors (layer 0), below HUD (layer 10) and Menus (layer 20)
	_fsr_layer.visible = false
	_fsr_rect = ColorRect.new()
	_fsr_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fsr_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fsr_rect.color = Color.WHITE
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform float sharpness : hint_range(0.0, 1.0) = 0.42;
void fragment() {
	vec2 px = SCREEN_PIXEL_SIZE;
	vec3 c = texture(screen_tex, SCREEN_UV).rgb;
	vec3 n = texture(screen_tex, SCREEN_UV + vec2(0.0, -px.y)).rgb;
	vec3 s = texture(screen_tex, SCREEN_UV + vec2(0.0,  px.y)).rgb;
	vec3 w = texture(screen_tex, SCREEN_UV + vec2(-px.x, 0.0)).rgb;
	vec3 e = texture(screen_tex, SCREEN_UV + vec2( px.x, 0.0)).rgb;
	vec3 mn = min(min(n, s), min(w, e));
	vec3 mx = max(max(n, s), max(w, e));
	vec3 mn2 = min(mn, c);
	vec3 mx2 = max(mx, c);
	vec3 hit_min = mn2 / max(4.0 * mx, vec3(0.0001));
	vec3 hit_max = (vec3(1.0) - mx2) / max(4.0 * (vec3(1.0) - mn), vec3(0.0001));
	vec3 lobe3 = min(hit_min, hit_max);
	float lobe = -min(min(min(lobe3.r, lobe3.g), lobe3.b), 0.1875) * sharpness;
	vec3 sharp = (lobe * (n + s + w + e) + c) / (4.0 * lobe + 1.0);
	COLOR = vec4(clamp(sharp, vec3(0.0), vec3(1.0)), 1.0);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	_fsr_rect.material = mat
	_fsr_layer.add_child(_fsr_rect)
	add_child(_fsr_layer)

func _sync_fsr_overlay() -> void:
	var active := is_fsr_platform() and fsr_on and DisplayServer.get_name() != "headless"
	if active:
		_ensure_fsr_overlay()
		if _fsr_layer != null:
			_fsr_layer.visible = true
	elif _fsr_layer != null and is_instance_valid(_fsr_layer):
		_fsr_layer.visible = false

func _refresh_display_buttons() -> void:
	_wave_label.add_theme_font_override("font",L10n.serif)
	_wave_label.text = GameState.wave_label()
	var show_up := is_upscale_platform()
	_mfx_btn.visible = show_up
	_mfx_btn.disabled = not (show_up and upscale_supported())
	_mfx_btn.text = upscale_title() + "   •   " + upscale_state()
	_mfx_btn.add_theme_font_override("font",L10n.serif)
	_mfx_btn.add_theme_color_override("font_color",Color("ffdb64") if upscale_enabled() else Color("fff5e8"))
	if _zoom_lbl != null and is_instance_valid(_zoom_lbl):
		_zoom_lbl.text = L10n.t("Camera Zoom:")
		_zoom_lbl.add_theme_font_override("font", L10n.serif)
	if _zoom_slider != null and is_instance_valid(_zoom_slider):
		_zoom_slider.set_value_no_signal(float(portrait_zoom_pct))
	if _zoom_val_lbl != null and is_instance_valid(_zoom_val_lbl):
		_zoom_val_lbl.text = "%d%%" % portrait_zoom_pct
		_zoom_val_lbl.add_theme_font_override("font", L10n.serif)

func apply_display_settings(save := true) -> void:
	var headless := DisplayServer.get_name() == "headless"
	var skip_win_resize := headless or OS.has_feature("web") or is_mobile() or Dbg.args.has("smoke-test") or Dbg.args.has("sandbox")
	# Cap framerate at 60 FPS with VSync for optimal Apple Silicon battery, thermals & memory bandwidth
	if not headless:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
		Engine.max_fps = fps_limit

	if not skip_win_resize:
		var scr := DisplayServer.window_get_current_screen()
		var scr_size := DisplayServer.screen_get_size(scr)
		var usable := DisplayServer.screen_get_usable_rect(scr)
		if fullscreen_on and OS.get_name() == "macOS":
			_cover_mac_screen()
		elif fullscreen_on and OS.get_name() == "Windows":
			_cover_windows_screen()
		elif fullscreen_on:
			var target_mode := DisplayServer.WINDOW_MODE_FULLSCREEN
			if DisplayServer.window_get_mode() != target_mode:
				DisplayServer.window_set_mode(target_mode)
		else:
			if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
			var max_w := mini(usable.size.x if usable.size.x >= 640 else 1280, MAX_SUPPORTED_RES_W)
			var max_h := mini(usable.size.y if usable.size.y >= 480 else 800, MAX_SUPPORTED_RES_H)
			var def_w := 1200 if OS.get_name() == "Windows" else 1440
			var def_h := 800 if OS.get_name() == "Windows" else 960
			var target_w := custom_res_w if custom_res_w > 0 else mini(def_w, max_w)
			var target_h := custom_res_h if custom_res_h > 0 else mini(def_h, max_h)
			target_w = clampi(target_w, 640, maxi(max_w, 640))
			target_h = clampi(target_h, 480, maxi(max_h, 480))
			var sz := Vector2i(target_w, target_h)
			DisplayServer.window_set_size(sz)
			if usable.size.x >= sz.x and usable.size.y >= sz.y:
				var centered := usable.position + (usable.size - sz) / 2
				DisplayServer.window_set_position(centered)

		# Keep root viewport on alpha-safe Bilinear 1.0x on Apple Metal (2D canvas + transparent 3D SubViewports);
		# Fullscreen always renders at native 1.0x (custom resolution is disabled in fullscreen).
		var win := get_window()
		if win != null and is_metalfx_platform():
			win.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
			win.scaling_3d_scale = 1.0

	# Apply efficiency scaling cleanly across all 3D character SubViewports (MetalFX on Apple, FSR Scheme A on Windows)
	_apply_ios_orientation()
	if is_fsr_platform():
		metalfx_on = false
		GrannyActor3D.metalfx_enabled = false
		GrannyActor3D.set_global_fsr(get_tree(), fsr_on)
		_sync_fsr_overlay()
	elif is_metalfx_platform():
		GrannyActor3D.set_global_metalfx(get_tree(), metalfx_on)
		fsr_on = false
		GrannyActor3D.fsr_enabled = false
		_sync_fsr_overlay()
	else:
		metalfx_on = false
		fsr_on = false
		GrannyActor3D.metalfx_enabled = false
		GrannyActor3D.fsr_enabled = false
		_sync_fsr_overlay()
	_refresh_display_buttons()
	if save:
		_save_settings()
	display_settings_changed.emit()
	call_deferred("_emit_display_refit")
	if not headless and (is_mobile() or (OS.get_name() in ["macOS", "Windows"] and not skip_win_resize)):
		_settle_display(not is_mobile() and fullscreen_on)

func _emit_display_refit() -> void:
	_update_safe_frame()
	display_settings_changed.emit()

# ------------------------------------------------------- safe-area helper

static func _make_aod_slider_knob(sz: int, highlight: bool) -> ImageTexture:
	var key := "%d_%d" % [sz, 1 if highlight else 0]
	if _aod_slider_knob_cache.has(key):
		return _aod_slider_knob_cache[key]
	var w := maxi(sz, 20)
	var h := maxi(int(round(float(sz) * 1.08)), 22)
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var cx := float(w - 1) * 0.5
	var cy := float(h - 1) * 0.5
	var rx := float(w) * 0.44
	var ry := float(h) * 0.44
	var bevel := maxf(float(w) * 0.14, 3.0)
	var inner_pad := maxf(float(w) * 0.23, 5.0)
	for py in range(h):
		for px in range(w):
			# Chamfered gothic octagon distance in normalized box space
			var dx := absf(float(px) - cx)
			var dy := absf(float(py) - cy)
			var oct := maxf(maxf(dx / rx, dy / ry), (dx / rx + dy / ry) * 0.76)
			if oct > 1.08:
				continue
			if oct > 1.0:
				# Subtle outer dark shadow feather
				var sa := clampf((1.08 - oct) / 0.08, 0.0, 1.0) * 0.55
				img.set_pixel(px, py, Color(0.03, 0.025, 0.02, sa))
				continue
			# Dark iron outline
			if oct > 0.91:
				img.set_pixel(px, py, Color(0.08, 0.07, 0.06, 1.0))
				continue
			# Directional lighting factor from top-left (-1..+1)
			var lit := clampf(((cx - float(px)) / rx * 0.55 + (cy - float(py)) / ry * 0.75), -1.0, 1.0)
			# Subtle stone micro-grain deterministic hash
			var n := float(((px * 73856093) ^ (py * 19349663)) & 255) / 255.0 - 0.5
			# Chiseled weathered stone/iron outer bezel
			if dx > rx - bevel or dy > ry - bevel or (dx / rx + dy / ry) * 0.76 > 0.72:
				var base := 0.34 + lit * 0.17 + n * 0.045
				if highlight:
					base += 0.07
				img.set_pixel(px, py, Color(clampf(base * 1.04, 0.0, 1.0), clampf(base * 0.98, 0.0, 1.0), clampf(base * 0.90, 0.0, 1.0), 1.0))
				continue
			# Recessed dark iron groove surrounding central gold crest
			if dx > rx - inner_pad or dy > ry - inner_pad:
				img.set_pixel(px, py, Color(0.11, 0.095, 0.085, 1.0))
				continue
			# Forged antique gold inner medallion with vertical center grip ridge
			var g_mul := 1.15 if highlight else 1.0
			var ridge := 0.12 if absf(float(px) - cx) <= 1.25 and dy < ry * 0.42 else 0.0
			var gr := clampf((0.78 + lit * 0.22 + ridge + n * 0.04) * g_mul, 0.0, 1.0)
			var gg := clampf((0.58 + lit * 0.20 + ridge * 0.9 + n * 0.035) * g_mul, 0.0, 1.0)
			var gb := clampf((0.18 + lit * 0.10 + ridge * 0.5 + n * 0.02) * g_mul, 0.0, 1.0)
			img.set_pixel(px, py, Color(gr, gg, gb, 1.0))
	var tex := ImageTexture.create_from_image(img)
	_aod_slider_knob_cache[key] = tex
	return tex

static func style_aod_slider(slider: HSlider, knob_sz := 34) -> void:
	## Styles an HSlider to match Army of Darkness's carved stone, dark iron, and antique gold UI language.
	if slider == null:
		return
	slider.focus_mode = Control.FOCUS_NONE
	var track_half := clampf(float(knob_sz) * 0.20, 5.0, 9.0)
	var track := StyleBoxFlat.new()
	track.bg_color = Color(0.05, 0.045, 0.04, 0.96)
	track.border_color = Color(0.36, 0.33, 0.29, 0.95)
	track.border_width_top = 3
	track.border_width_left = 3
	track.border_width_bottom = 2
	track.border_width_right = 2
	track.set_corner_radius_all(3)
	track.content_margin_top = track_half
	track.content_margin_bottom = track_half
	track.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
	track.shadow_size = 2
	slider.add_theme_stylebox_override("slider", track)

	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.74, 0.52, 0.15, 0.96)
	fill.border_color = Color(0.95, 0.78, 0.36, 0.94)
	fill.border_width_top = 2
	fill.border_width_left = 2
	fill.border_width_bottom = 2
	fill.border_width_right = 0
	fill.corner_radius_top_left = 2
	fill.corner_radius_bottom_left = 2
	fill.content_margin_top = track_half
	fill.content_margin_bottom = track_half
	slider.add_theme_stylebox_override("grabber_area", fill)

	var fill_hi := fill.duplicate() as StyleBoxFlat
	fill_hi.bg_color = Color(0.90, 0.68, 0.22, 1.0)
	fill_hi.border_color = Color(1.0, 0.89, 0.50, 1.0)
	slider.add_theme_stylebox_override("grabber_area_highlight", fill_hi)

	var knob_norm := _make_aod_slider_knob(knob_sz, false)
	var knob_hi := _make_aod_slider_knob(knob_sz, true)
	slider.add_theme_icon_override("grabber", knob_norm)
	slider.add_theme_icon_override("grabber_highlight", knob_hi)
	slider.add_theme_icon_override("grabber_disabled", knob_norm)

static func is_mobile() -> bool:
	return OS.get_name() in ["iOS", "Android"]

const FEATURE_ANDROID_ASPECT_OPT := true  # Rollback switch for Android-only aspect ratio opts (Portrait adaptive scale/top-lift + Landscape symmetric safe-area)

static func is_android_aspect_opt() -> bool:
	return FEATURE_ANDROID_ASPECT_OPT and (OS.get_name() == "Android" or Dbg.args.has("android-aspect-test"))

static func is_metalfx_platform() -> bool:
	## MetalFX is Apple-only (macOS / iOS); hidden and disabled on Windows, Android, Linux and Web.
	return OS.get_name() in ["macOS", "iOS"]

static func is_iphone() -> bool:
	## True on iPhone form-factor devices (19.5:9 / 16:9 iOS phones, excluding 4:3 iPads), plus --portrait test mode.
	if Dbg.args.has("portrait"):
		return true
	if OS.get_name() != "iOS":
		return false
	var model := OS.get_model_name().to_lower()
	if model.contains("ipad"):
		return false
	if model.contains("iphone") or model.contains("ipod"):
		return true
	var scr := DisplayServer.window_get_current_screen()
	var sz := Vector2(DisplayServer.screen_get_size(scr))
	if sz.x > 0.0 and sz.y > 0.0:
		var aspect := maxf(sz.x, sz.y) / minf(sz.x, sz.y)
		return aspect >= 1.65
	return false

static func is_mobile_phone() -> bool:
	## True on iPhone or Android phone form-factor devices (excluding tablets/iPads), plus --portrait test mode.
	if is_iphone():
		return true
	if OS.get_name() == "Android":
		var scr := DisplayServer.window_get_current_screen()
		var sz := Vector2(DisplayServer.screen_get_size(scr))
		if sz.x > 0.0 and sz.y > 0.0:
			var aspect := maxf(sz.x, sz.y) / minf(sz.x, sz.y)
			return aspect >= 1.55
		return true
	return false

static func is_portrait(vp: Viewport) -> bool:
	if vp == null:
		return false
	if is_mobile() and not portrait_enabled and not Dbg.args.has("portrait"):
		return false
	var sz := vp.get_visible_rect().size
	return sz.y > sz.x + 1.0

static func get_safe_insets_canvas(vp: Viewport) -> Dictionary:
	## Returns {left, right, top, bottom} safe-area insets in 960x640-expanded canvas coordinates.
	var out := {"left": 0.0, "right": 0.0, "top": 0.0, "bottom": 0.0}
	if vp == null or DisplayServer.get_name() == "headless":
		return out
	var vp_size := vp.get_visible_rect().size
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return out
	if is_mobile() or is_portrait(vp):
		var win_size := Vector2(DisplayServer.window_get_size())
		if win_size.x <= 0.0 or win_size.y <= 0.0:
			var scr0 := DisplayServer.window_get_current_screen()
			win_size = Vector2(DisplayServer.screen_get_size(scr0))
		if win_size.x <= 0.0 or win_size.y <= 0.0:
			return out
		var safe := DisplayServer.get_display_safe_area()
		if safe.size.x > 0 and safe.size.y > 0:
			var sx := vp_size.x / win_size.x
			var sy := vp_size.y / win_size.y
			out["left"] = clampf(float(safe.position.x) * sx, 0.0, vp_size.x * 0.14)
			out["right"] = clampf((win_size.x - float(safe.position.x + safe.size.x)) * sx, 0.0, vp_size.x * 0.14)
			out["top"] = clampf(float(safe.position.y) * sy, 0.0, vp_size.y * 0.12)
			out["bottom"] = clampf((win_size.y - float(safe.position.y + safe.size.y)) * sy, 0.0, vp_size.y * 0.10)
		if OS.get_name() == "iOS":
			if is_portrait(vp) and (vp_size.y / maxf(vp_size.x, 1.0)) >= 1.95:
				# Reserve Dynamic Island top & Home Indicator bottom on 19.5:9 iPhones even on first rotation frame.
				out["top"] = maxf(out["top"], vp_size.y * 0.056)
				out["bottom"] = maxf(out["bottom"], vp_size.y * 0.032)
			elif vp_size.aspect() >= 2.0:
				# Reserve both ends even during the first landscape frame or a 180° flip.
				var side := maxf(maxf(out["left"],out["right"]),vp_size.x*0.069)
				out["left"] = side
				out["right"] = side
		elif is_android_aspect_opt() and not is_portrait(vp) and vp_size.aspect() >= 1.9:
			# Mirror single-side punch-hole / notch safe inset symmetrically on Android Landscape.
			var side := maxf(float(out["left"]), float(out["right"]))
			if side > 0.0:
				out["left"] = side
				out["right"] = side
		return out
	out["top"] = get_safe_top_canvas(vp)
	return out

static func get_safe_top_canvas(vp: Viewport) -> float:
	## Computes the top Dynamic Island / notch safe-area inset in 960x640-expanded canvas coordinates (macOS & mobile).
	if vp == null or DisplayServer.get_name() == "headless":
		return 0.0
	if is_mobile():
		return float(get_safe_insets_canvas(vp)["top"])
	if OS.get_name() != "macOS":
		return 0.0
	var mode := DisplayServer.window_get_mode()
	var is_fs_win := (
		mode == DisplayServer.WINDOW_MODE_FULLSCREEN
		or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
		or DisplayServer.window_get_flag(DisplayServer.WINDOW_FLAG_BORDERLESS)
	)
	if not is_fs_win:
		return 0.0
	var win_size := Vector2(DisplayServer.window_get_size())
	if win_size.y <= 0.0:
		return 0.0
	var vp_size := vp.get_visible_rect().size
	var scr := DisplayServer.window_get_current_screen()
	var scr_pos := DisplayServer.screen_get_position(scr)
	var scr_size := DisplayServer.screen_get_size(scr)
	var win_pos := DisplayServer.window_get_position()
	# Only shift center-top UI when the fullscreen window physically covers the top camera/Dynamic-Island strip.
	if win_pos.y > scr_pos.y + 4 or win_size.y < float(scr_size.y) - 8.0:
		return 0.0
	var top_px := 0.0
	var safe := DisplayServer.get_display_safe_area()
	if safe.size.y > 0:
		top_px = maxf(top_px, float(safe.position.y - scr_pos.y))
	var usable := DisplayServer.screen_get_usable_rect(scr)
	var notch_h := float(usable.position.y - scr_pos.y)
	if notch_h > 0.0:
		top_px = maxf(top_px, notch_h)
	if top_px <= 0.0 and scr_size.x > 0 and float(scr_size.x) / maxf(1.0,scr_size.y) < 1.58 and scr_size.x >= 1400:
		# Notched MacBooks have additional pixels above the standard 16:10 area.
		top_px = clampf(float(scr_size.y) - float(scr_size.x)*0.625,0.0,scr_size.y*0.045)
	if top_px <= 0.0:
		return 0.0
	return clampf(top_px * (vp_size.y / win_size.y) + 4.0, 0.0, vp_size.y * 0.16)

static func fit_safe_frame(vp: Viewport, frame: Control, apply_top_inset := false) -> void:
	## Fits a 960x640 UI container edge-to-edge across MacBook Pro / desktop / iPad displays,
	## honors landscape safe-area insets on iPhones, and expands cleanly to 960 x portrait_h (uniform 1:1 scale) in iPhone Portrait 19.5:9.
	if vp == null or frame == null:
		return
	var vp_size := vp.get_visible_rect().size
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return
	var insets := get_safe_insets_canvas(vp)
	var left_in := float(insets["left"])
	var right_in := float(insets["right"])
	var top_in := float(insets["top"]) if apply_top_inset else 0.0
	var bottom_in := float(insets["bottom"]) if (is_mobile() or is_portrait(vp)) else 0.0
	var usable_w := maxf(vp_size.x - left_in - right_in, 320.0)
	var usable_h := maxf(vp_size.y - top_in - bottom_in, 320.0)
	if is_portrait(vp):
		var sc := usable_w / 960.0
		var frame_h := maxf(usable_h / maxf(sc, 0.01), 640.0)
		frame.size = Vector2(960.0, frame_h)
		frame.scale = Vector2(sc, sc)
		frame.position = Vector2(left_in, top_in)
		return
	var sc_y := usable_h / 640.0
	var sc_x := usable_w / 960.0
	# Fill 3:2 (MacBook Pro 3024x1986), 16:10, 16:9, and iPad 4:3 edge-to-edge cleanly without black bars,
	# while capping extreme ultrawide distortion.
	var final_sc_x := minf(sc_x, sc_y * 1.25)
	var final_sc_y := minf(sc_y, final_sc_x * 1.15)
	frame.size = Vector2(960.0, 640.0)
	frame.scale = Vector2(final_sc_x, final_sc_y)
	frame.position = Vector2(
		left_in + (usable_w - 960.0 * final_sc_x) * 0.5,
		top_in + (usable_h - 640.0 * final_sc_y) * 0.5
	)

func _layout_pause_controls() -> void:
	if _wave_label == null or not is_instance_valid(_wave_label):
		return
	var portrait := is_portrait(get_viewport())
	var mob := is_mobile() or portrait
	if not mob:
		# Desktop layout remains 100% untouched (except symmetric equal-size Restart & Quit)
		for c in _pause_base_y.keys():
			if is_instance_valid(c):
				(c as Control).position.y = float(_pause_base_y[c])
		if _zoom_box != null:
			_zoom_box.visible = false
		return
	var show_mfx := _mfx_btn != null and _mfx_btn.visible
	if portrait:
		# Mobile Portrait: generous, thumb-friendly pause menu centered inside _safe_frame (+ live Camera Zoom slider)
		var stack_h := 88.0 + 18.0 + 172.0 + 22.0 + 168.0 + 24.0 + 136.0 + 24.0 + 130.0 + (24.0 + 98.0 if show_mfx else 0.0) + 24.0 + 96.0
		var y := maxf((_safe_frame.size.y - stack_h) * 0.5, 48.0)
		_wave_label.position = Vector2(0.0, y)
		_wave_label.size = Vector2(960.0, 88.0)
		_wave_label.add_theme_font_size_override("font_size", 74)
		y += 88.0 + 18.0
		_paused_plate.size = Vector2(456.0, 172.0)
		_paused_plate.position = Vector2((960.0 - _paused_plate.size.x) * 0.5, y)
		y += 172.0 + 22.0
		_resume_btn.size = Vector2(476.0, 168.0)
		_resume_btn.position = Vector2((960.0 - _resume_btn.size.x) * 0.5, y)
		y += 168.0 + 24.0
		var rq_gap := 26.0
		var rq_w := 252.0
		var rq_x := (960.0 - (rq_w * 2.0 + rq_gap)) * 0.5
		_restart_btn.size = Vector2(rq_w, 136.0)
		_restart_btn.position = Vector2(rq_x, y)
		_quit_btn.size = Vector2(rq_w, 136.0)
		_quit_btn.position = Vector2(rq_x + rq_w + rq_gap, y)
		y += 136.0 + 24.0
		var ms_gap := 28.0
		var ms_w := 342.0
		var ms_x := (960.0 - (ms_w * 2.0 + ms_gap)) * 0.5
		_music_btn.size = Vector2(ms_w, 130.0)
		_music_btn.position = Vector2(ms_x, y)
		_sound_btn.size = Vector2(ms_w, 130.0)
		_sound_btn.position = Vector2(ms_x + ms_w + ms_gap, y)
		for pair in [[_music_btn, _music_check], [_sound_btn, _sound_check]]:
			var b: TextureButton = pair[0]
			var ck: TextureRect = pair[1]
			ck.size = Vector2(86.0, 82.0)
			ck.position = Vector2(b.size.x - ck.size.x - 10.0, (b.size.y - ck.size.y) * 0.5)
		if show_mfx:
			y += 130.0 + 24.0
			_mfx_btn.custom_minimum_size = Vector2(ms_w * 2.0 + ms_gap, 98.0)
			_mfx_btn.size = Vector2(ms_w * 2.0 + ms_gap, 98.0)
			_mfx_btn.position = Vector2(ms_x, y)
			_mfx_btn.add_theme_font_size_override("font_size", 34)
			y += 98.0 + 24.0
		else:
			y += 130.0 + 24.0
		if _zoom_box != null:
			_zoom_box.visible = true
			_zoom_box.position = Vector2(ms_x, y)
			_zoom_box.size = Vector2(ms_w * 2.0 + ms_gap, 96.0)
	else:
		if _zoom_box != null:
			_zoom_box.visible = false
		# Mobile Landscape: enlarged touch-friendly pause buttons (>= 44pt) filling y=18..612 cleanly
		var y := 22.0 if show_mfx else 52.0
		_wave_label.position = Vector2(0.0, y)
		_wave_label.size = Vector2(960.0, 56.0)
		_wave_label.add_theme_font_size_override("font_size", 52)
		y += 56.0 + 6.0
		_paused_plate.size = Vector2(304.0, 110.0)
		_paused_plate.position = Vector2((960.0 - _paused_plate.size.x) * 0.5, y)
		y += 110.0 + 10.0
		_resume_btn.size = Vector2(326.0, 108.0)
		_resume_btn.position = Vector2((960.0 - _resume_btn.size.x) * 0.5, y)
		y += 108.0 + 12.0
		var rq_gap := 20.0
		var rq_w := 164.0
		var rq_x := (960.0 - (rq_w * 2.0 + rq_gap)) * 0.5
		_restart_btn.size = Vector2(rq_w, 92.0)
		_restart_btn.position = Vector2(rq_x, y)
		_quit_btn.size = Vector2(rq_w, 92.0)
		_quit_btn.position = Vector2(rq_x + rq_w + rq_gap, y)
		y += 92.0 + 12.0
		var ms_gap := 24.0
		var ms_w := 262.0
		var ms_x := (960.0 - (ms_w * 2.0 + ms_gap)) * 0.5
		_music_btn.size = Vector2(ms_w, 92.0)
		_music_btn.position = Vector2(ms_x, y)
		_sound_btn.size = Vector2(ms_w, 92.0)
		_sound_btn.position = Vector2(ms_x + ms_w + ms_gap, y)
		for pair in [[_music_btn, _music_check], [_sound_btn, _sound_check]]:
			var b: TextureButton = pair[0]
			var ck: TextureRect = pair[1]
			ck.size = Vector2(66.0, 64.0)
			ck.position = Vector2(b.size.x - ck.size.x - 6.0, (b.size.y - ck.size.y) * 0.5)
		y += 92.0 + 12.0
		_mfx_btn.custom_minimum_size = Vector2(ms_w * 2.0 + ms_gap, 70.0)
		_mfx_btn.size = Vector2(ms_w * 2.0 + ms_gap, 70.0)
		_mfx_btn.position = Vector2(ms_x, y)
		_mfx_btn.add_theme_font_size_override("font_size", 26)
	# Re-apply localized plate text sizing for the updated mobile dimensions
	L10n.plate(_paused_plate, "paused")
	L10n.plate(_resume_btn, "resume_button")
	L10n.plate(_restart_btn, "restart")
	L10n.plate(_quit_btn, "quit_button")
	L10n.plate(_music_btn, "music_button")
	L10n.plate(_sound_btn, "sound_button")

func _update_safe_frame() -> void:
	fit_safe_frame(get_viewport(), _safe_frame, true)
	_layout_pause_controls()

# ------------------------------------------------------- persistence

func _load_saved_prefs() -> void:
	# Default to fullscreen + MetalFX ON for macOS native experience
	fullscreen_on = OS.get_name() == "macOS" and DisplayServer.get_name() != "headless"
	metalfx_on = OS.get_name() == "macOS"
	fsr_on = is_fsr_platform()
	level_select_on = false
	dlc_content_on = false
	portrait_mode_on = false
	original_knockback_on = false
	original_catapults_on = false
	original_wiseman_heal_on = false
	custom_res_w = 0
	custom_res_h = 0
	var parsed := _read_settings_dict()
	if not parsed.is_empty():
		sound_on = bool(parsed.get("sound_on", true))
		music_on = bool(parsed.get("music_on", true))
		var limit := int(parsed.get("fps_limit", 60))
		fps_limit = limit if limit in [30,60,120] else 60
		if parsed.has("fullscreen"):
			fullscreen_on = bool(parsed.get("fullscreen", fullscreen_on))
		if parsed.has("metalfx"):
			metalfx_on = bool(parsed.get("metalfx", metalfx_on))
		if parsed.has("fsr"):
			fsr_on = bool(parsed.get("fsr", fsr_on))
		if parsed.has("level_select"):
			level_select_on = bool(parsed.get("level_select", false))
		if parsed.has("dlc_content"):
			dlc_content_on = bool(parsed.get("dlc_content", false))
		if parsed.has("portrait_mode"):
			portrait_mode_on = bool(parsed.get("portrait_mode", false))
		if int(parsed.get("version", 0)) >= 5 and parsed.has("portrait_zoom"):
			portrait_zoom_pct = clampi(int(parsed.get("portrait_zoom", 120)), 80, 150)
		else:
			portrait_zoom_pct = 120
		if parsed.has("original_knockback"):
			original_knockback_on = bool(parsed.get("original_knockback", false))
		if parsed.has("original_catapults"):
			original_catapults_on = bool(parsed.get("original_catapults", false))
		if parsed.has("original_wiseman_heal"):
			original_wiseman_heal_on = bool(parsed.get("original_wiseman_heal", false))
		custom_res_w = int(parsed.get("res_w", 0))
		custom_res_h = int(parsed.get("res_h", 0))
	if not is_metalfx_platform():
		metalfx_on = false
	if not is_fsr_platform():
		fsr_on = false
	portrait_enabled = portrait_mode_on and is_mobile_phone()
	GameState.set_dlc_content(dlc_content_on, false)
	GameState.set_original_knockback(original_knockback_on)
	GameState.set_original_catapults(original_catapults_on)
	GameState.set_original_wiseman_heal(original_wiseman_heal_on)

func _save_settings() -> void:
	var text := JSON.stringify({
		"version": 5,
		"volume": db_to_linear(AudioServer.get_bus_volume_db(0)),
		"muted": AudioServer.is_bus_mute(0),
		"sound_on": sound_on,
		"music_on": music_on,
		"fullscreen": fullscreen_on,
		"metalfx": metalfx_on,
		"fsr": fsr_on,
		"fps_limit": fps_limit,
		"level_select": level_select_on,
		"dlc_content": dlc_content_on,
		"portrait_mode": portrait_mode_on,
		"original_knockback": original_knockback_on,
		"original_catapults": original_catapults_on,
		"original_wiseman_heal": original_wiseman_heal_on,
		"portrait_zoom": portrait_zoom_pct,
		"res_w": custom_res_w,
		"res_h": custom_res_h,
	})
	var f := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()
	# Web: user:// flush is unreliable there — localStorage is the durable copy (see WebStore).
	WebStore.put("settings", text)

## external persistence hook — the M-key global mute writes through this so it survives a restart.
func save_audio_settings() -> void:
	_save_settings()

static func _read_settings_dict() -> Dictionary:
	var text := WebStore.get_item("settings")
	if text.is_empty() and FileAccess.file_exists(SETTINGS_PATH):
		text = FileAccess.get_file_as_string(SETTINGS_PATH)
		if not text.is_empty():
			WebStore.put("settings", text)
	var parsed: Variant = JSON.parse_string(text) if not text.is_empty() else null
	if parsed is Dictionary and int(parsed.get("version", 0)) >= 1:
		return parsed
	return {}

## boot-time audio restore: fresh installs default sound/music ON; player-set mutes persist and are honored.
static func apply_saved_audio() -> void:
	var vol := 0.8
	var muted := false
	var s_on := true
	var m_on := true
	var parsed := _read_settings_dict()
	if not parsed.is_empty():
		vol = clampf(float(parsed.get("volume", 0.8)), 0.0, 1.0)
		muted = bool(parsed.get("muted", false))
		s_on = bool(parsed.get("sound_on", true))
		m_on = bool(parsed.get("music_on", true))
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(vol, 0.0001)))
	AudioServer.set_bus_mute(0, muted)
	var sfx := AudioServer.get_bus_index("SFX")
	if sfx >= 0:
		AudioServer.set_bus_mute(sfx, not s_on)
	var mus := AudioServer.get_bus_index("Music")
	if mus >= 0:
		AudioServer.set_bus_mute(mus, not m_on)
