extends Label
## The troop portraits already include a silver-rimmed black tab. Its inner
## edges in the original 121px icon are x=65..112 and y=84..112.
const DIGITS := preload("res://assets/fonts/DroidSans-Bold.ttf")

func _init(icon: Control, amount: int) -> void:
	name = "IronCost"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	text = str(amount)
	horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_theme_font_override("font", DIGITS)
	add_theme_color_override("font_color", Color.WHITE)
	icon.add_child(self)

func _ready() -> void:
	get_parent().resized.connect(_fit_tab)
	_fit_tab()

func _fit_tab() -> void:
	var extent: Vector2 = get_parent().size
	var unit := minf(extent.x, extent.y) / 121.0
	var px := maxi(1, roundi(29 * unit))
	while px > 1 and DIGITS.get_string_size(text,HORIZONTAL_ALIGNMENT_CENTER,-1,px).x > 46 * unit:
		px -= 1
	add_theme_font_size_override("font_size",px)
	# Centre the whole line including its ascent and descent, even if Godot
	# increases the minimum label height. Only the visible digits fill the tab.
	size = Vector2(47,38) * unit
	position = (extent * 0.5 + Vector2(28,38) * unit - size * 0.5).round()
