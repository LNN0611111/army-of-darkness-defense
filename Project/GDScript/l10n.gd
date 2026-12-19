extends Node
const LANGS := ["en","zh_TW","zh_CN"]
const NAMES := ["English","繁體中文","简体中文"]
const WORDS = preload("res://scripts/strings.gd").WORDS
var _droid_serif: Font = null
var _cjk_font: Font = null
var index := 0
var serif: Font = null
var ui_font: Font = null
var _families := {}
signal changed

func _get_droid_serif() -> Font:
	if _droid_serif == null and ResourceLoader.exists("res://assets/fonts/DroidSerif-Bold.ttf"):
		_droid_serif = load("res://assets/fonts/DroidSerif-Bold.ttf") as Font
	if _droid_serif == null:
		_droid_serif = ThemeDB.fallback_font
	return _droid_serif

func _get_cjk_font() -> Font:
	if _cjk_font == null and ResourceLoader.exists("res://assets/fonts/CJK-Bold.ttf"):
		_cjk_font = load("res://assets/fonts/CJK-Bold.ttf") as Font
	if _cjk_font == null:
		_cjk_font = _get_droid_serif()
	return _cjk_font

func _ready() -> void:
	_apply_early_mac_fullscreen()
	PauseMenu.apply_boot_orientation()
	var pref := ConfigFile.new()
	pref.load("user://language.cfg")
	for i in [1,2]:
		var pack := Translation.new()
		pack.locale = LANGS[i]
		for key: String in WORDS:
			pack.add_message(key, WORDS[key][i-1])
		TranslationServer.add_translation(pack)
	select(clampi(int(pref.get_value("ui","language",0)),0,2), false)

func _apply_early_mac_fullscreen() -> void:
	if OS.get_name() != "macOS" or DisplayServer.get_name() == "headless":
		return
	for a in OS.get_cmdline_args():
		if a == "--windowed":
			return
	for a in OS.get_cmdline_user_args():
		if a in ["--smoke-test", "--sandbox"]:
			return
	var want_fs := true
	var custom_w := 0
	var custom_h := 0
	if FileAccess.file_exists("user://settings.json"):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://settings.json"))
		if d is Dictionary:
			if d.has("fullscreen"):
				want_fs = bool(d["fullscreen"])
			custom_w = int(d.get("res_w", 0))
			custom_h = int(d.get("res_h", 0))
	var scr := DisplayServer.window_get_current_screen()
	if want_fs:
		var sz := DisplayServer.screen_get_size(scr)
		var orig := DisplayServer.screen_get_position(scr)
		if sz.x > 0 and sz.y > 0:
			if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			if not DisplayServer.window_get_flag(DisplayServer.WINDOW_FLAG_BORDERLESS):
				DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
			if DisplayServer.window_get_size() != sz:
				DisplayServer.window_set_size(sz)
			if DisplayServer.window_get_position() != orig:
				DisplayServer.window_set_position(orig)
	else:
		if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		if DisplayServer.window_get_flag(DisplayServer.WINDOW_FLAG_BORDERLESS):
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
		var usable := DisplayServer.screen_get_usable_rect(scr)
		var max_w := usable.size.x if usable.size.x >= 640 else 1280
		var max_h := usable.size.y if usable.size.y >= 480 else 800
		var tw := clampi(custom_w if custom_w > 0 else mini(1440, max_w), 640, maxi(max_w, 640))
		var th := clampi(custom_h if custom_h > 0 else mini(960, max_h), 480, maxi(max_h, 480))
		var wsz := Vector2i(tw, th)
		DisplayServer.window_set_size(wsz)
		if usable.size.x >= wsz.x and usable.size.y >= wsz.y:
			DisplayServer.window_set_position(usable.position + (usable.size - wsz) / 2)

func select(i: int, save := true) -> void:
	index = i
	if not _families.has(i):
		var droid := _get_droid_serif()
		var cjk_bundled := _get_cjk_font()
		var is_mob := OS.get_name() in ["iOS", "Android"]
		if is_mob:
			# On iOS/Android, SystemFont CJK resolution can fail at runtime and drop all text.
			# Use bundled fonts directly with guaranteed cross-script fallbacks.
			var primary := FontVariation.new()
			primary.base_font = droid if i == 0 else cjk_bundled
			primary.fallbacks = [cjk_bundled] if i == 0 else [droid]
			_families[i] = [primary, primary]
		else:
			var font: Font = null
			var cjk: Font = null
			if i == 0:
				var sf := SystemFont.new()
				sf.font_names = PackedStringArray(["Georgia", "Times New Roman"])
				sf.font_weight = 700
				sf.fallbacks = [droid, cjk_bundled]
				font = sf
				cjk = sf
			else:
				var sample := "等級繼續設定關卡A0" if i == 1 else "等级继续设置关卡A0"
				var sf_serif := SystemFont.new()
				sf_serif.font_names = PackedStringArray(["Songti TC", "PingFang TC", "Heiti TC"] if i == 1 else ["Songti SC", "PingFang SC", "Heiti SC"])
				sf_serif.font_weight = 700
				var sf_cjk := SystemFont.new()
				sf_cjk.font_names = PackedStringArray(["Heiti TC", "PingFang TC"] if i == 1 else ["Heiti SC", "PingFang SC"])
				sf_cjk.font_weight = 700
				var serif_ok := true
				var cjk_ok := true
				for ch in sample:
					var u := ch.unicode_at(0)
					if not sf_serif.has_char(u):
						serif_ok = false
					if not sf_cjk.has_char(u):
						cjk_ok = false
				if cjk_ok:
					sf_cjk.fallbacks = [cjk_bundled, droid]
					cjk = sf_cjk
				else:
					var fv_cjk := FontVariation.new()
					fv_cjk.base_font = cjk_bundled
					fv_cjk.fallbacks = [droid]
					cjk = fv_cjk
				if serif_ok:
					sf_serif.fallbacks = [cjk, cjk_bundled, droid]
					font = sf_serif
				else:
					font = cjk
			_families[i] = [font, cjk]
	serif = _families[i][0]
	ui_font = _families[i][1]
	TranslationServer.set_locale(LANGS[index])
	if save:
		var pref := ConfigFile.new()
		pref.set_value("ui","language",index)
		pref.save("user://language.cfg")
	changed.emit()

func t(txt: String) -> String:
	if index > 0 and WORDS.has(txt):
		return WORDS[txt][index-1]
	return txt

const CAPTIONS := {"play_button":"Play","options_button":"Options","endless_button":"Endless","insane_button":"Insane","menu_button":"Menu","back_button":"Back","continue_button":"Continue","credits_button":"Credits","reset_game_button":"Reset Game","intro_button":"Intro","sound_button":"Sound","music_button":"Music","resume_button":"Resume","quit_button":"Quit","paused":"Paused","victory":"Victory","defeat":"Defeat"}
const BARE_TITLES := ["paused", "victory", "defeat"]

func relief(control: Control, ink := Color("fff5d6")) -> void:
	control.add_theme_color_override("font_color",ink)
	control.add_theme_color_override("font_outline_color",Color("150f0c"))
	control.add_theme_constant_override("outline_size",4)
	if control is Label:
		control.add_theme_color_override("font_shadow_color",Color("100b08ea"))
		control.add_theme_constant_override("shadow_offset_x",1)
		control.add_theme_constant_override("shadow_offset_y",2)

func stone_button(txt: String, sz: Vector2, gold := false) -> Button:
	var b := Button.new()
	b.text = t(txt)
	b.add_theme_font_override("font",ui_font)
	b.custom_minimum_size = sz
	b.size = sz
	b.add_theme_font_size_override("font_size",14)
	b.add_theme_color_override("font_color",Color("fff1cb"))
	b.add_theme_color_override("font_hover_color",Color("ffdb58"))
	b.add_theme_color_override("font_disabled_color",Color("c5bfb6"))
	var stone := StyleBoxTexture.new()
	stone.texture = preload("res://assets/ui/menu/upgrade_button_blank.webp")
	var margin := clampf(minf(sz.x, sz.y) * 0.24, 6.0, 13.0)
	stone.set_texture_margin_all(margin)
	stone.content_margin_left = maxf(6.0, margin * 0.65)
	stone.content_margin_right = maxf(6.0, margin * 0.65)
	stone.content_margin_top = 2.0
	stone.content_margin_bottom = 2.0
	b.clip_text = true
	for mode in ["normal","hover","pressed","disabled"]:
		var face := stone.duplicate() as StyleBoxTexture
		var tint := Color(1.33,1.07,0.56) if gold else Color.WHITE
		var light := 1.14 if mode == "hover" else (1.0 if mode == "normal" else 0.70)
		face.modulate_color = Color(tint.r*light,tint.g*light,tint.b*light)
		b.add_theme_stylebox_override(mode,face)
	return b

func plate(control: Control, art: String) -> void:
	if not CAPTIONS.has(art):
		return
	if not control.has_meta("original_plate"):
		control.set_meta("original_plate",control.get("texture_normal" if control is TextureButton else "texture"))
	var title := control.get_node_or_null("Caption") as Label
	if title != null:
		title.visible = index > 0
	var is_bare_title := art in BARE_TITLES
	var blank_tex: Texture2D = preload("res://assets/ui/menu/insane_button_blank.webp") if art == "insane_button" else preload("res://assets/ui/menu/upgrade_button_blank.webp")
	var tex: Texture2D = control.get_meta("original_plate") if index == 0 else (null if is_bare_title else blank_tex)
	control.set("texture_normal" if control is TextureButton else "texture",tex)
	if index == 0:
		return
	if title == null:
		title = Label.new()
		title.name = "Caption"
		title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		var ink := Color("fff8ee")
		if art == "insane_button":
			ink = Color(1.0, 0.22, 0.18)
		elif art in ["paused", "defeat"]:
			ink = Color(0.95, 0.14, 0.12)
		elif art in ["play_button","continue_button","resume_button","victory"]:
			ink = Color("ffda6b")
		relief(title, ink)
		if is_bare_title or art == "insane_button":
			title.add_theme_constant_override("outline_size", 8)
		control.add_child(title)
		title.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	title.text = t(CAPTIONS[art])
	title.add_theme_font_override("font",serif)
	var inset := 0.30 if art in ["sound_button","music_button"] else 0.0
	title.offset_right = -control.size.x * inset
	var room := control.size.x * (0.94 if is_bare_title else (0.79 - inset))
	var px := clampi(roundi(control.size.y * (0.68 if is_bare_title else 0.49)), 14, 72 if is_bare_title else 56)
	while px > 12 and serif.get_string_size(title.text,HORIZONTAL_ALIGNMENT_LEFT,-1,px).x > room:
		px -= 1
	title.add_theme_font_size_override("font_size",px)
