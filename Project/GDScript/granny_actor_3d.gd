class_name GrannyActor3D
extends Node2D
## Live 3D paper-doll from a staged .glb: skin-bind rebuild by name, per-mesh z bias, ortho SubViewport mapped to 2D as (p.x, -p.y) * 1/PX_PER_WORLD, feet on the node origin.

const PX_PER_WORLD := 2.0   # the engine's texture convention: 2 px per world unit
const Z_SQUASH := 0.001     # util.lua:877 render_actor.scale z (paper-doll flatten)

const MODEL_RENAMES := {
	"skeleton_warrior": "sword_skeleton",
	"skeleton_spearman": "spear_skeleton",
	"skeleton_archer": "crossbow_skeleton",
	"skeleton_knight": "horseback_skeleton",
	"skeleton_siege_shield": "shield_skeleton",
	"duke_henry": "henry",
	"wise_man": "wiseman",
	"blacksmith": "smithy",
	"mini_ashes": "mini_ash",
	"heavy_swordsman": "armored_guard",
	"catapult": "catapults",
	"evil_book": "flying_book",
	"knight": "horseman",
	"sword_boy": "swordboy",
	"torch_boy": "torchboy",
}

const SLOT_DEFAULTS := {
	"weapon": {"bone": "bone_weapon", "z": 4.0},
	"secondary_weapon": {"bone": "bone_secondary_weapon", "z": 4.0},
	"helmet": {"bone": "bone_head", "z": 5.0},
	"shield": {"bone": "bone_shield", "z": 6.0},
	"tie": {"bone": "bone_tie", "z": 2.0},
}

# staged glbs whose bones carry Granny Y-mirror ScaleShears (audited across all 38) — they render upside down without the global model-root Y-mirror; prefix match covers the per-level variant twins.
const Y_MIRROR_MODELS := ["horseback_skeleton", "dryad", "evil_ash"]

# soft-alpha smoke fx: the baker's ALPHA_SCISSOR @ 0.5 discards their feathering (poof renders EMPTY) — these use alpha-blend materials instead (see _make_item_material).
const SPELL_FX_MODELS := ["vortex_book", "magic_words", "poof"]

static var _loop_variants: Dictionary = {}
static var _scene_cache: Dictionary = {}   # glb stem -> PackedScene
static var _mesh_cache: Dictionary = {}    # obj name -> ArrayMesh
static var _aabb_cache: Dictionary = {}    # glb stem -> Dictionary
static var _grow_cache: Dictionary = {}    # glb stem -> float
static var _item_mat_cache: Dictionary = {} # tex_path -> StandardMaterial3D (shared across identical equipment)
static var _body_mat_cache: Dictionary = {} # tex_key -> StandardMaterial3D (shared across identical non-hero bodies)
static var _skin_cache: Dictionary = {}     # glb_stem:mesh_name -> Skin (immutable bone bind mapping)
static var _shared_metalfx_env: Environment = null
const HQ_PX_PER_WORLD_MAC := 3.0   # crisp supersampled 3D on macOS when MetalFX/HQ is active (single pass, zero alpha-halo)
const HQ_MAX_VP_DIM_MAC := 768.0   # generous FBO cap on macOS so HQ stays strictly sharper than AOD Final baseline
const HQ_PX_PER_WORLD_IOS := 2.6   # sharp Retina supersampled 3D on iOS in a single transparent pass
const HQ_MAX_VP_DIM_IOS := 576.0   # generous iOS FBO cap so HQ stays strictly sharper than AOD Final baseline
const OFF_MAX_VP_DIM := 1024.0     # AOD Final parity: keep full PX_PER_WORLD (2.0) when MetalFX is OFF without downscaling normal units
const MAX_3D_ACTORS_IOS := 20      # live 3D SubViewport budget on iOS before common swarm mobs overflow to shared 2D strips
const MAX_3D_ACTORS_DESKTOP := 40  # live 3D SubViewport budget on Desktop (macOS/Windows) for minimal memory & GPU load
static var _live_3d_count := 0
static var _phase_counter := 0
static var _flying_book_anim_cache: Dictionary = {}
static var _alpha_mask_shader: Shader = null
static var _metalfx_logged := false
var _counted_live := false
var _throttled_30hz := false
var _web_crowd_candidate := false
const WEB_REDRAW_STEP := 1.0 / 30.0

# Called before tree entry. Only ordinary Web troops share redraw slots.
# Never throttle movement, skeleton playback, combat events, or the hero.
func enable_web_crowd_pacing() -> void:
	_web_crowd_candidate = true
	_phase_counter = (_phase_counter + 1) % 12
	_render_accum = WEB_REDRAW_STEP * float(_phase_counter) / 12.0
	if is_inside_tree():
		set_process(true)

var _render_accum := 0.0
var _gpu_parked := false
var _cached_vp_size := Vector2i(1, 1)
var _vp_alpha: SubViewport       # legacy unused field kept for API compatibility
var _world_env: WorldEnvironment
var _alpha_mat: ShaderMaterial
var _cam_pos := Vector3.ZERO
var _render_px_per_world := PX_PER_WORLD
var _flipbook_mats: Array = []
var _flipbook_uvs: Array = []
var _flipbook_fps := 35.0
var _flipbook_t := 0.0
var _flipbook_idx := -1
static var metalfx_enabled := false
static var fsr_enabled := false

var glb_stem := ""
var _model: Node3D
var _skeleton: Skeleton3D
var _anim: AnimationPlayer
var _root: Node2D                # facing mirror wrapper
var _container: SubViewportContainer
var _vp: SubViewport
var _slots: Dictionary = {}      # slot -> {bone, obj, tex, node}
var _body_materials: Array[StandardMaterial3D] = []
var _frame_aabb := AABB()
var _render_active := true

static func clear_caches() -> void:
	_scene_cache.clear()
	_loop_variants.clear()
	_mesh_cache.clear()
	_aabb_cache.clear()
	_grow_cache.clear()
	_item_mat_cache.clear()
	_body_mat_cache.clear()
	_skin_cache.clear()
	_rigid_cache.clear()
	_shared_metalfx_env = null
	_alpha_mask_shader = null

static func is_metalfx_supported() -> bool:
	if OS.get_name() != "macOS" and OS.get_name() != "iOS":
		return false
	return DisplayServer.get_name() != "headless" and RenderingServer.get_current_rendering_driver_name().to_lower() == "metal"

static func is_fsr_supported() -> bool:
	return DisplayServer.get_name() != "headless" and (OS.get_name() == "Windows" or Dbg.args.has("fsr-test"))

static func is_hq_3d_active() -> bool:
	return (metalfx_enabled and is_metalfx_supported()) or (fsr_enabled and is_fsr_supported())

static func set_global_fsr(tree: SceneTree, enabled: bool) -> void:
	if not is_fsr_supported():
		fsr_enabled = false
		return
	fsr_enabled = enabled
	var item_filt := BaseMaterial3D.TEXTURE_FILTER_LINEAR if enabled else BaseMaterial3D.TEXTURE_FILTER_NEAREST
	for mat in _item_mat_cache.values():
		if mat is BaseMaterial3D:
			(mat as BaseMaterial3D).texture_filter = item_filt
	for mat in _body_mat_cache.values():
		if mat is BaseMaterial3D:
			(mat as BaseMaterial3D).texture_filter = item_filt
	if tree == null:
		return
	for node in tree.get_nodes_in_group("granny_actor_3d"):
		if node is GrannyActor3D:
			(node as GrannyActor3D).apply_metalfx(enabled)
	var sprite_filt := CanvasItem.TEXTURE_FILTER_LINEAR if enabled else CanvasItem.TEXTURE_FILTER_NEAREST
	for u in tree.get_nodes_in_group("units"):
		if u is Unit and (u as Unit).anim != null and is_instance_valid((u as Unit).anim):
			(u as Unit).anim.texture_filter = sprite_filt

static func live_actor_count() -> int:
	return maxi(_live_3d_count, 0)

static func max_3d_budget() -> int:
	if OS.get_name() == "iOS" or OS.get_name() == "Android":
		return MAX_3D_ACTORS_IOS
	return MAX_3D_ACTORS_DESKTOP

static func set_global_metalfx(tree: SceneTree, enabled: bool) -> void:
	if not is_metalfx_supported():
		metalfx_enabled = false
		return
	metalfx_enabled = enabled
	var item_filt := BaseMaterial3D.TEXTURE_FILTER_LINEAR \
		if (enabled and is_metalfx_supported()) else BaseMaterial3D.TEXTURE_FILTER_NEAREST
	for mat in _item_mat_cache.values():
		if mat is BaseMaterial3D:
			(mat as BaseMaterial3D).texture_filter = item_filt
	for mat in _body_mat_cache.values():
		if mat is BaseMaterial3D:
			(mat as BaseMaterial3D).texture_filter = item_filt
	if tree == null:
		return
	for node in tree.get_nodes_in_group("granny_actor_3d"):
		if node is GrannyActor3D:
			(node as GrannyActor3D).apply_metalfx(enabled)
	var sprite_filt := CanvasItem.TEXTURE_FILTER_LINEAR if enabled else CanvasItem.TEXTURE_FILTER_NEAREST
	for u in tree.get_nodes_in_group("units"):
		if u is Unit and (u as Unit).anim != null and is_instance_valid((u as Unit).anim):
			(u as Unit).anim.texture_filter = sprite_filt

static func _get_alpha_mask_shader() -> Shader:
	if _alpha_mask_shader == null:
		_alpha_mask_shader = Shader.new()
		_alpha_mask_shader.code = """
shader_type canvas_item;
uniform sampler2D alpha_tex : filter_linear;
varying vec4 v_mod;
void vertex() {
	v_mod = COLOR;
}
void fragment() {
	vec3 rgb = texture(TEXTURE, UV).rgb;
	float a = texture(alpha_tex, UV).a;
	vec3 straight = a > 0.02 ? clamp(rgb / a, 0.0, 1.0) : vec3(0.0);
	COLOR = vec4(straight * v_mod.rgb, a * v_mod.a);
}
"""
	return _alpha_mask_shader

static func glb_stem_for_model(model_uri: String) -> String:
	var leaf := model_uri.get_file()
	if leaf.ends_with(".gr2"):
		leaf = leaf.trim_suffix(".gr2")
	if MODEL_RENAMES.has(leaf):
		leaf = MODEL_RENAMES[leaf]
	return leaf

static func _is_y_mirror_model(stem: String) -> bool:
	## prefix-matched so per-level variant twins ("<stem>__<variant>") get the same correction.
	for m: String in Y_MIRROR_MODELS:
		if stem == m or stem.begins_with(m + "__"):
			return true
	return false

static func _is_spell_fx_model(stem: String) -> bool:
	for m: String in SPELL_FX_MODELS:
		if stem == m or stem.begins_with(m + "__"):
			return true
	return false

static func supports_model(model_uri: String) -> bool:
	## true only for staged .glb models on a real renderer — headless falls back to sprites.
	if DisplayServer.get_name() == "headless":
		return false
	if not model_uri.ends_with(".gr2"):
		return false
	return ResourceLoader.exists("res://assets/models/%s.glb" % glb_stem_for_model(model_uri))

static func variant_glb_exists(variant_key: String) -> bool:
	## true when a per-level variant key has its own staged .glb + frame AABB — the 3D body swaps model AND part atlas.
	return variant_key != "" \
		and ResourceLoader.exists("res://assets/models/%s.glb" % variant_key) \
		and FileAccess.file_exists("res://assets/models/%s.aabb.json" % variant_key)

static func load_item_mesh(obj_name: String) -> ArrayMesh:
	if _mesh_cache.has(obj_name):
		return _mesh_cache[obj_name]
	var txt := FileAccess.get_file_as_string("res://assets/items/%s.obj.txt" % obj_name)
	if txt.is_empty():
		return null
	var vpos := PackedVector3Array()
	var vuv := PackedVector2Array()
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var uniq := {}
	for line: String in txt.split("\n"):
		var p := line.strip_edges().split(" ", false)
		if p.is_empty():
			continue
		if p[0] == "v" and p.size() >= 4:
			vpos.append(Vector3(p[1].to_float(), p[2].to_float(), p[3].to_float()))
		elif p[0] == "vt" and p.size() >= 3:
			vuv.append(Vector2(p[1].to_float(), 1.0 - p[2].to_float()))  # V flip
		elif p[0] == "f" and p.size() >= 4:
			var fi := PackedInt32Array()
			for tok: String in p.slice(1):
				var c := tok.split("/")
				if c[0].is_empty():
					continue
				var vi := int(c[0]) - 1
				var ti := vi
				if c.size() > 1 and not c[1].is_empty():
					ti = int(c[1]) - 1
				var k := vi * 1000000 + ti
				if not uniq.has(k):
					uniq[k] = verts.size()
					verts.append(vpos[vi])
					uvs.append(vuv[ti] if ti >= 0 and ti < vuv.size() else Vector2.ZERO)
				fi.append(int(uniq[k]))
			for k2 in range(1, fi.size() - 1):
				idx.append(fi[0])
				idx.append(fi[k2])
				idx.append(fi[k2 + 1])
	if idx.is_empty():
		return null
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_mesh_cache[obj_name] = am
	return am

static func _make_item_material(tex: Texture2D, spell_fx := false) -> StandardMaterial3D:
	## spell_fx swaps ALPHA_SCISSOR for true alpha-blend (the fx atlases carry wide soft-alpha skirts scissor shreds — poof renders empty); DEPTH_DRAW_OPAQUE_ONLY keeps the paper-doll planes depth-sorting while blended.
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = tex
	if spell_fx:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	else:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		mat.alpha_scissor_threshold = 0.5
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat

func _find_skeleton(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var r := _find_skeleton(c)
		if r != null:
			return r
	return null

func _find_anim_player(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n
	for c in n.get_children():
		var r := _find_anim_player(c)
		if r != null:
			return r
	return null

func _find_meshes(n: Node, out: Array) -> void:
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		_find_meshes(c, out)

func setup(model_uri: String, tex: Texture2D, stem_override := "") -> bool:
	## returns false when the model/aabb is unavailable so the caller can fall back to sprites; stem_override swaps to a per-level variant glb stem.
	glb_stem = glb_stem_for_model(model_uri)
	if stem_override != "" and variant_glb_exists(stem_override):
		glb_stem = stem_override
	var scene_path := "res://assets/models/%s.glb" % glb_stem
	if not ResourceLoader.exists(scene_path) or tex == null:
		return false
	var packed: PackedScene = _scene_cache.get(glb_stem)
	if packed == null:
		packed = load(scene_path)
		if packed == null:
			return false
		_scene_cache[glb_stem] = packed
	var aabb_path := "res://assets/models/%s.aabb.json" % glb_stem
	var side: Variant = _aabb_cache.get(glb_stem)
	if side == null:
		if not FileAccess.file_exists(aabb_path):
			return false
		side = JSON.parse_string(FileAccess.get_file_as_string(aabb_path))
		if side is Dictionary:
			_aabb_cache[glb_stem] = side
	if not (side is Dictionary) or not (side as Dictionary).has("min"):
		return false
	var mn: Array = side["min"]
	var mx: Array = side["max"]
	_frame_aabb = AABB(Vector3(float(mn[0]), float(mn[1]), float(mn[2])),
		Vector3(float(mx[0]) - float(mn[0]), float(mx[1]) - float(mn[1]),
			float(mx[2]) - float(mn[2])))
	# grow the frame by the baker's item-radius margin (attachments.json "grow") so equipped items stay in frame.
	var grow := 0.0
	if _grow_cache.has(glb_stem):
		grow = float(_grow_cache[glb_stem])
	else:
		var attach: Dictionary = DB.load_json("res://data/attachments.json")
		if not attach.is_empty():
			for k: String in attach:
				if k == glb_stem or k.begins_with(glb_stem + "__"):
					grow = maxf(grow, float(attach[k].get("grow", 0.0)))
		_grow_cache[glb_stem] = grow
	if grow > 0.0:
		_frame_aabb = _frame_aabb.grow(grow)

	_model = (packed as PackedScene).instantiate()
	_skeleton = _find_skeleton(_model)
	_anim = _find_anim_player(_model)
	# A loaded scene alone does not guarantee a moving actor.
	if _skeleton == null or _anim == null or _anim.get_animation_list().is_empty():
		_model.free()
		return false
	_localize_animations()
	_apply_skin_and_materials(tex)
	if OS.has_feature("web") and not _attach_rigid_parts():
		_model.free()
		return false

	_root = Node2D.new()
	add_child(_root)
	_vp = SubViewport.new()
	_vp.transparent_bg = true
	_vp.world_3d = World3D.new()
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	_vp.use_taa = false
	_vp.use_debanding = false
	_vp.use_occlusion_culling = false
	_vp.mesh_lod_threshold = 0.0
	_vp.use_hdr_2d = false
	_vp.positional_shadow_atlas_size = 0
	_vp.gui_disable_input = true
	_vp.audio_listener_enable_2d = false
	_vp.audio_listener_enable_3d = false
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.size = _frame_aabb.size.y
	cam.near = 0.05
	cam.far = 500.0
	# camera looks down -Z; place camera well clear of front-offset attachments (iron_fist z=27.6, saw z=9.6).
	cam.position = Vector3(_frame_aabb.get_center().x, _frame_aabb.get_center().y,
		maxf(_frame_aabb.end.z, 35.0) + 20.0)
	_cam_pos = cam.position
	_vp.add_child(cam)
	# All actor materials are SHADING_MODE_UNSHADED, so no DirectionalLight3D is needed.
	_vp.add_child(_model)
	_container = SubViewportContainer.new()
	_container.position = Vector2(_frame_aabb.position.x, -_frame_aabb.end.y)
	_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_container.add_child(_vp)
	_root.add_child(_container)
	_throttled_30hz = false
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	apply_metalfx(metalfx_enabled or fsr_enabled)
	add_to_group("granny_actor_3d")
	if not _counted_live:
		_counted_live = true
		_live_3d_count += 1
	return true

func add_effect_copy(offset: Vector2) -> void:
	# Use the live viewport, including its original pivot, scale and alpha.
	# Parenting the copies here also removes them on wave teardown or clip end.
	var replica := Sprite2D.new()
	replica.centered = false
	replica.texture = _vp.get_texture()
	replica.texture_filter = _container.texture_filter
	replica.transform = _container.get_transform()
	replica.position += offset
	_root.add_child(replica)

func park_gpu(parked: bool) -> void:
	## Shrink idle pre-allocated spell SubViewports (e.g. vortex/magic_words) to 1x1 so they consume zero VRAM between casts.
	if _vp == null or not is_instance_valid(_vp) or _gpu_parked == parked:
		return
	_gpu_parked = parked
	if parked:
		_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_vp.size = Vector2i(1, 1)
	else:
		_vp.size = _cached_vp_size
		_vp.render_target_update_mode = SubViewport.UPDATE_ONCE if _throttled_30hz else (SubViewport.UPDATE_ALWAYS if _render_active else SubViewport.UPDATE_DISABLED)

func mark_dying() -> void:
	## Release our live 3D budget slot immediately when a unit dies so corpses do not block living spawns.
	if _counted_live:
		_counted_live = false
		_live_3d_count = maxi(_live_3d_count - 1, 0)

func _exit_tree() -> void:
	mark_dying()
	if _vp != null and is_instance_valid(_vp):
		_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_vp.size = Vector2i(1, 1)
	if _vp_alpha != null and is_instance_valid(_vp_alpha):
		_vp_alpha.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_vp_alpha.size = Vector2i(1, 1)

# The rolling shield exports a two-key, identical contact pose. Keep the
# original contact duration for combat. The visual follow-through may
# continue during idle, but must never block walking, damage or death.
var _shield_contact_time := -1.0

func _shield_contact(source: Animation) -> Animation:
	if not glb_stem.begins_with("shield_skeleton") or source.length > 0.04:
		return source
	var clip := source.duplicate(true) as Animation
	clip.length = 0.32
	var changed := 0
	for i in clip.get_track_count():
		var bone := str(clip.track_get_path(i)).get_slice(":", 1)
		var panel := bone in ["point_siege_shield_right", "point_siege_shield_left"]
		if not panel and bone not in ["bone_head", "bone_bicep_left", "torso"]:
			continue
		var kind := clip.track_get_type(i)
		if kind != Animation.TYPE_POSITION_3D and kind != Animation.TYPE_ROTATION_3D:
			continue
		if clip.track_get_key_count(i) == 0:
			continue
		var start: Variant = clip.track_get_key_value(i, 0)
		var peak: Variant
		if kind == Animation.TYPE_POSITION_3D:
			var shift := Vector3(-3.2, -0.45, 0.0) if panel else Vector3(-1.8, -1.35, 0.0)
			peak = start + shift
		else:
			var angle := 0.069 if panel else (0.16 if bone == "bone_bicep_left" else 0.10)
			peak = Quaternion(Vector3.BACK, angle) * start
		while clip.track_get_key_count(i)>0:
			clip.track_remove_key(i, 0)
		clip.track_insert_key(i, 0.0, start)
		clip.track_insert_key(i, 0.095, peak)
		clip.track_insert_key(i, 0.15, peak)
		clip.track_insert_key(i, 0.32, start)
		changed += 1
	if changed == 0:
		return source
	_shield_contact_time = source.length
	return clip

func _localize_animations() -> void:
	## Isolate the library, sharing immutable tracks between instances of the same model.
	if _anim == null:
		return
	for lib_name: StringName in _anim.get_animation_library_list():
		var src_lib := _anim.get_animation_library(lib_name)
		if src_lib == null:
			continue
		var dst_lib := AnimationLibrary.new()
		for anim_name: StringName in src_lib.get_animation_list():
			var anim_res := src_lib.get_animation(anim_name)
			if anim_res != null:
				if anim_name == &"attack_a":
					anim_res = _shield_contact(anim_res)
				dst_lib.add_animation(anim_name, anim_res)
		_anim.remove_animation_library(lib_name)
		_anim.add_animation_library(lib_name, dst_lib)

func _compute_vp_size(use_hq: bool) -> Vector2i:
	var is_ios := OS.get_name() == "iOS" or OS.get_name() == "Android"
	var max_extent := maxf(_frame_aabb.size.x, _frame_aabb.size.y)
	if _is_spell_fx_model(glb_stem):
		_render_px_per_world = minf(3.5, 768.0 / maxf(max_extent, 1.0))
	elif use_hq:
		var target_px := HQ_PX_PER_WORLD_IOS if is_ios else HQ_PX_PER_WORLD_MAC
		var max_dim := HQ_MAX_VP_DIM_IOS if is_ios else HQ_MAX_VP_DIM_MAC
		_render_px_per_world = maxf(PX_PER_WORLD, minf(target_px, max_dim / maxf(max_extent, 1.0)))
		if not _metalfx_logged:
			_metalfx_logged = true
			print("[metalfx] Single-pass HQ supersampling enabled (target=%.1f px/world, max_dim=%.0f)" % [target_px, max_dim])
	else:
		# AOD Final baseline: always full PX_PER_WORLD (2.0 px/world) when MetalFX is OFF.
		_render_px_per_world = minf(PX_PER_WORLD, OFF_MAX_VP_DIM / maxf(max_extent, 1.0))
	return Vector2i(maxi(1, ceili(_frame_aabb.size.x * _render_px_per_world)),
		maxi(1, ceili(_frame_aabb.size.y * _render_px_per_world)))

func _update_node_texture_filters(n: Node, smooth: bool) -> void:
	# Avoid mipmap biasing on orthographic paper-doll sprite atlases so MetalFX stays sharp without softening textures.
	var filt := BaseMaterial3D.TEXTURE_FILTER_LINEAR \
		if smooth else BaseMaterial3D.TEXTURE_FILTER_NEAREST
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if mi.material_override is BaseMaterial3D:
			(mi.material_override as BaseMaterial3D).texture_filter = filt
		if mi.mesh != null:
			for i in mi.mesh.get_surface_count():
				var sm := mi.get_surface_override_material(i)
				if sm is BaseMaterial3D:
					(sm as BaseMaterial3D).texture_filter = filt
	elif n is SpriteBase3D:
		(n as SpriteBase3D).texture_filter = filt
	for c in n.get_children():
		_update_node_texture_filters(c, smooth)

func apply_metalfx(enabled: bool) -> void:
	if _vp == null or _container == null or _root == null:
		return
	# Single-pass transparent supersampled rendering: sharper & cleaner than dual-viewport MetalFX Spatial
	# (eliminates the redundant _vp_alpha SubViewport & per-unit MTLFXSpatialScaler that caused 27MB/unit VRAM & iOS swarm freezes).
	var use_hq := ((enabled and is_metalfx_supported()) or (fsr_enabled and is_fsr_supported())) and not _is_spell_fx_model(glb_stem)
	var vp_size := _compute_vp_size(use_hq)
	_cached_vp_size = vp_size
	_vp.size = Vector2i(1, 1) if _gpu_parked else vp_size
	_vp.transparent_bg = true
	_container.scale = Vector2.ONE / _render_px_per_world
	if is_metalfx_supported():
		_vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		_vp.scaling_3d_scale = 1.0
	if _world_env != null and is_instance_valid(_world_env):
		_vp.remove_child(_world_env)
		_world_env.queue_free()
		_world_env = null
	if _vp_alpha != null and is_instance_valid(_vp_alpha):
		_vp_alpha.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_vp_alpha.size = Vector2i(1, 1)
		_vp_alpha.queue_free()
		_vp_alpha = null
	_alpha_mat = null
	_container.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR if (use_hq or _is_spell_fx_model(glb_stem)) else CanvasItem.TEXTURE_FILTER_NEAREST
	_container.material = null
	if _model != null:
		_update_node_texture_filters(_model, use_hq or _is_spell_fx_model(glb_stem))

func _setup_flipbook_uvs(tex: Texture2D) -> Vector3:
	_flipbook_uvs.clear()
	_flipbook_mats.clear()
	_flipbook_t = 0.0
	_flipbook_idx = -1
	if not glb_stem.begins_with("flying_book") or tex == null:
		return Vector3.ONE
	if _flying_book_anim_cache.is_empty():
		_flying_book_anim_cache = DB.load_json("res://data/sprite_anims.json").get("flying_book", {})
	var sa: Dictionary = _flying_book_anim_cache
	var rects: Array = sa.get("rects", [])
	var keys: Array = sa.get("keys", [])
	if rects.is_empty() or keys.is_empty():
		return Vector3.ONE
	var tw := maxf(float(tex.get_width()), 1.0)
	var th := maxf(float(tex.get_height()), 1.0)
	var r0: Array = rects[0]
	var uv_scale := Vector3(float(r0[2]) / tw, float(r0[3]) / th, 1.0)
	_flipbook_fps = maxf(float(sa.get("fps", 35.0)), 1.0)
	for k in keys:
		var r: Array = rects[int(k)]
		_flipbook_uvs.append(Vector3(float(r[0]) / tw, float(r[1]) / th, 0.0))
	return uv_scale

func set_render_active(active: bool) -> void:
	if _vp == null:
		return
	if _render_active == active:
		# A container visibility change or a one-shot update can leave the
		# viewport disabled while the unit and its skeleton keep moving.
		if active and not _gpu_parked and _web_crowd_candidate and not is_processing():
			_throttled_30hz = false
			set_process(true)
		if active and not _gpu_parked and not _throttled_30hz and _vp.render_target_update_mode != SubViewport.UPDATE_ALWAYS:
			_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		return
	_render_active = active
	if _gpu_parked:
		_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		return
	if active:
		_vp.render_target_update_mode = SubViewport.UPDATE_ONCE if _throttled_30hz else SubViewport.UPDATE_ALWAYS
	else:
		_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if _vp_alpha != null and _container.material == _alpha_mat:
		_vp_alpha.render_target_update_mode = _vp.render_target_update_mode

func _apply_skin_and_materials(tex: Texture2D) -> void:
	_body_materials.clear()
	var fb_scale := _setup_flipbook_uvs(tex)
	var meshes: Array = []
	_find_meshes(_model, meshes)
	# Share ONE StandardMaterial3D globally across all identical non-hero actors (eliminates per-unit material & shader churn).
	var is_spell := _is_spell_fx_model(glb_stem)
	var needs_unique_mat := glb_stem.begins_with("ash") or not _flipbook_uvs.is_empty()
	var shared_body_mat: StandardMaterial3D = null
	if not needs_unique_mat and tex.resource_path != "":
		var mkey := "%s|%d" % [tex.resource_path, 1 if is_spell else 0]
		shared_body_mat = _body_mat_cache.get(mkey)
		if shared_body_mat == null:
			shared_body_mat = _make_item_material(tex, is_spell)
			if is_spell or is_hq_3d_active():
				shared_body_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
			_body_mat_cache[mkey] = shared_body_mat
	if shared_body_mat == null:
		shared_body_mat = _make_item_material(tex, is_spell)
	if not _flipbook_uvs.is_empty():
		shared_body_mat.uv1_scale = fb_scale
		shared_body_mat.uv1_offset = _flipbook_uvs[0]
		_flipbook_mats.append(shared_body_mat)
	_body_materials.append(shared_body_mat)
	for m: MeshInstance3D in meshes:
		if m.mesh == null:
			continue
		for i in m.mesh.get_surface_count():
			m.set_surface_override_material(i, shared_body_mat)
		# engine z-bias: translate the mesh along its own local Z by half its bbox depth, through the engine's z-squash.
		var ab := m.get_aabb()
		m.position.z += (ab.position.z + ab.end.z) * 0.5 * Z_SQUASH
	# the staged binds carry Y-mirror shears the glTF quaternions dropped — the assembled doll renders upside down; the measured fix is one GLOBAL model-root Y-mirror (frame AABB mirrored to match).
	if _is_y_mirror_model(glb_stem):
		_model.scale = Vector3(1.0, -1.0, 1.0)
		_frame_aabb.position.y = -_frame_aabb.end.y
	# Godot's GLTF importer leaves every skin bind bone=-1 (the index fallback reads wrong bones and the doll explodes) — rebuild binds by NAME and cache per glb+mesh so spawning swarms allocates zero Skin objects.
	if _skeleton != null:
		for mi_idx in meshes.size():
			var m: MeshInstance3D = meshes[mi_idx]
			if m.skin == null:
				continue
			var skey := "%s|%d|%s" % [glb_stem, mi_idx, m.name]
			var skin: Skin = _skin_cache.get(skey)
			if skin == null:
				var src := m.skin
				skin = Skin.new()
				for i in src.get_bind_count():
					var bname := src.get_bind_name(i)
					var bone := _skeleton.find_bone(bname)
					if bone < 0:
						bone = i  # unnamed bind: keep the index==bind fallback
					skin.add_bind(bone, src.get_bind_pose(i))
					skin.set_bind_name(i, bname)
				_skin_cache[skey] = skin
			m.skin = skin

# Each authored surface is weighted entirely to one bone. Keep the original
# AnimationPlayer, inverse binds, material and equipment, but bypass GPU
# skinning for WebGL. Cache only geometry. Bone transforms belong to the actor.
static var _rigid_cache: Dictionary = {}

func _rigid_parts(m: MeshInstance3D) -> Array:
	var src := m.mesh
	if src == null or m.skin == null:
		return []
	if _rigid_cache.has(src):
		return _rigid_cache[src]
	var parts: Array = []
	for i in src.get_surface_count():
		var arrays := src.surface_get_arrays(i)
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var count: int = arrays[Mesh.ARRAY_VERTEX].size()
		if count == 0 or bones.size() != count * 4 or weights.size() != bones.size():
			return []
		var bind := bones[0]
		for j in count:
			if bones[4*j] != bind or weights[4*j] < 0.9999:
				return []
		var piece := ArrayMesh.new()
		arrays[Mesh.ARRAY_BONES] = null
		arrays[Mesh.ARRAY_WEIGHTS] = null
		piece.add_surface_from_arrays(src.surface_get_primitive_type(i), arrays)
		parts.append([bind, piece])
	_rigid_cache[src] = parts
	return parts

func _attach_rigid_parts() -> bool:
	var meshes: Array = []
	_find_meshes(_model, meshes)
	if meshes.is_empty():
		return false
	for m: MeshInstance3D in meshes:
		var parts := _rigid_parts(m)
		if parts.is_empty():
			return false
		for i in parts.size():
			var bind: int = parts[i][0]
			if bind < 0 or bind >= m.skin.get_bind_count():
				return false
			var bone := m.skin.get_bind_bone(bind)
			if bone < 0 or bone >= _skeleton.get_bone_count():
				return false
			var joint := BoneAttachment3D.new()
			joint.bone_name = _skeleton.get_bone_name(bone)
			_skeleton.add_child(joint)
			var part := MeshInstance3D.new()
			part.skeleton = NodePath("")
			part.mesh = parts[i][1]
			part.material_override = m.get_surface_override_material(i)
			part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			part.transform = m.skin.get_bind_pose(bind)
			joint.add_child(part)
		m.free()
	return true

var _flipped := false

func set_facing_flip(flip: bool) -> void:
	if _root != null and _flipped != flip:
		_flipped = flip
		_root.scale.x = -1.0 if flip else 1.0

func set_body_texture(tex: Texture2D) -> void:
	## Swap the body albedo texture in-place without disturbing equipped item slots (ash.luc damage flash).
	if tex == null:
		return
	for mat: StandardMaterial3D in _body_materials:
		if mat != null:
			mat.albedo_texture = tex

# ------------------------------------------------------------- animation API

func has_clip(clip_name: String) -> bool:
	return _anim != null and _anim.has_animation(clip_name)

func get_clip_length(clip_name: String) -> float:
	if _anim == null or not _anim.has_animation(clip_name):
		return 0.0
	if _shield_contact_time >= 0.0 and clip_name == "attack_a":
		return _shield_contact_time
	return _anim.get_animation(clip_name).length

var _last_loop := false

func play_clip(clip_name: String, loop := false, blend := 0.15, force_restart := false) -> bool:
	if _shield_contact_time >= 0.0 and _anim != null:
		if not force_restart and clip_name == "idle" and _anim.current_animation == "attack_a" and _anim.is_playing():
			return true
		if clip_name == "attack_a":
			blend = minf(blend, 0.04)
	if _anim != null and not force_restart and _anim.current_animation == clip_name and _anim.is_playing() and _last_loop == loop:
		return true
	## gr2 clips import without a loop flag — `loop` forces LOOP_LINEAR; returns false when the clip is missing.
	if _anim == null or not _anim.has_animation(clip_name):
		return false
	var anim_res := _anim.get_animation(clip_name)
	_last_loop = loop
	var desired := Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
	if anim_res.loop_mode != desired:
		# Copy only the first time a track needs a different loop flag.
		if not _loop_variants.has(anim_res):
			var alt := anim_res.duplicate() as Animation
			alt.loop_mode = desired
			_loop_variants[anim_res] = alt
			_loop_variants[alt] = anim_res
		var lib := _anim.get_animation_library(_anim.find_animation_library(anim_res))
		var key := StringName(clip_name.get_file())
		lib.remove_animation(key)
		lib.add_animation(key, _loop_variants[anim_res])
	if _anim.current_animation == clip_name and _anim.is_playing():
		if not force_restart:
			return true
		_anim.stop()
		_anim.play(clip_name, 0.05)
		return true
	_anim.play(clip_name, blend)
	return true

func set_anim_speed_scale(scale: float) -> void:
	if _anim != null:
		_anim.speed_scale = 0.0 if scale <= 0.001 else clampf(scale, 0.25, 2.0)

func current_clip() -> String:
	return _anim.current_animation if _anim != null else ""

func anim_clock() -> float:
	## -1.0 when nothing plays: the LOOP_NONE gap before a finished clip's re-play must read as a distinct state, never 0.
	return _anim.current_animation_position \
		if _anim != null and _anim.is_playing() else -1.0

var _dbg_once := false

func _ready() -> void:
	# Non-hero actors drive staggered 30Hz SubViewport UPDATE_ONCE to slash GPU render passes by 50-75% on 60/120Hz displays.
	set_process(_web_crowd_candidate or _throttled_30hz or not _flipbook_uvs.is_empty() or Dbg.args.has("g3dlog"))

func _process(_dt: float) -> void:
	if _web_crowd_candidate and _render_active and not _gpu_parked and _vp != null:
		# When the crowd clears or a strike starts, resume continuous
		# rendering immediately. One-shot draws always have a live scheduler.
		var paced := _live_3d_count >= 12 and _anim != null and _anim.current_animation in [&"walk", &"idle", &"idel"]
		if paced != _throttled_30hz:
			_throttled_30hz = paced
			_vp.render_target_update_mode = SubViewport.UPDATE_ONCE if paced else SubViewport.UPDATE_ALWAYS
		if paced:
			_render_accum += _dt
			if _render_accum + 0.000001 >= WEB_REDRAW_STEP:
				_render_accum = fmod(_render_accum + 0.000001, WEB_REDRAW_STEP)
				_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	if not _dbg_once and _anim != null and Dbg.args.has("g3dlog"):
		_dbg_once = true
		print("[g3d] %s anim=%s playing=%s pos=%.2f len=%.2f bones=%d" % [
			glb_stem, _anim.current_animation, _anim.is_playing(),
			_anim.current_animation_position,
			get_clip_length(_anim.current_animation),
			_skeleton.get_bone_count() if _skeleton != null else -1])

	if _render_active and not _flipbook_uvs.is_empty() and not _flipbook_mats.is_empty():
		var idx := maxi(0, _flipbook_idx)
		var dying_settled := _anim != null and _anim.current_animation == "die" \
			and not _anim.is_playing()
		if not dying_settled:
			_flipbook_t += _dt * (_anim.speed_scale if _anim != null else 1.0)
			idx = int(floor(_flipbook_t * _flipbook_fps)) % _flipbook_uvs.size()
		if idx != _flipbook_idx:
			_flipbook_idx = idx
			var off: Vector3 = _flipbook_uvs[idx]
			for mat: StandardMaterial3D in _flipbook_mats:
				mat.uv1_offset = off

# -------------------------------------------------------------- equipment

func equip_slot(slot: String, bone_name: String, obj_name: String, tex_name: String,
		z_offset: float, item_scale := 1.0) -> bool:
	unequip_slot(slot)
	if _skeleton == null or _model == null:
		return false
	var bone_idx := _skeleton.find_bone(bone_name)
	if bone_idx < 0:
		print("[attach] FAIL no bone %s on %s" % [bone_name, glb_stem])
		return false
	var mesh := load_item_mesh(obj_name)
	if mesh == null:
		print("[attach] FAIL no mesh %s" % obj_name)
		return false
	var tex_path := "res://assets/items/%s.webp" % tex_name
	if not ResourceLoader.exists(tex_path):
		print("[attach] FAIL no tex %s" % tex_path)
		return false
	var ba := BoneAttachment3D.new()
	ba.bone_name = bone_name
	ba.bone_idx = bone_idx
	_skeleton.add_child(ba)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.extra_cull_margin = 500.0
	# the model-root Y-flip does NOT reach BoneAttachment3D children (bone poses carry no mirror sign) — flip the item quad's Y; re-seat off-center art so the flip pivots on its own center (mirroring about y=0 maps [y0,y1] to [-y1,-y0]; adding scale*(y0+y1) restores it).
	var flip_item := _is_y_mirror_model(glb_stem)
	mi.scale = Vector3(item_scale, -item_scale if flip_item else item_scale, 1.0)
	mi.position = Vector3(0.0, 0.0, z_offset)
	var ab := mesh.get_aabb()
	if flip_item and absf(ab.position.y + ab.end.y) > 0.001:
		mi.position.y = item_scale * (ab.position.y + ab.end.y)
	# horseback bone_shield mounts at the rider's NECK — drop 15 glb units so the shield clears his head.
	if slot == "shield" and glb_stem.begins_with("horseback_skeleton"):
		mi.position.y += 15.0
	# probe: --shieldy=<glb units> nudges the shield further (screenshot aid)
	if slot == "shield" and Dbg.args.has("shieldy"):
		mi.position.y += float(str(Dbg.args["shieldy"]))
	var item_mat: StandardMaterial3D = _item_mat_cache.get(tex_path)
	if item_mat == null:
		item_mat = _make_item_material(load(tex_path))
		if is_hq_3d_active():
			item_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
		_item_mat_cache[tex_path] = item_mat
	mi.material_override = item_mat
	ba.add_child(mi)
	_slots[slot] = {"bone": bone_name, "obj": obj_name, "tex": tex_name, "node": mi}
	# Changing an item must not freeze the actor after one render.
	# Only the throttled path schedules future single-frame redraws.
	if _vp != null and _render_active and not _gpu_parked:
		_vp.render_target_update_mode = SubViewport.UPDATE_ONCE if _throttled_30hz else SubViewport.UPDATE_ALWAYS
	if Dbg.args.has("g3dlog"):
		print("[attach] %s slot=%s obj=%s tex=%s bone=%s idx=%d" % [
			glb_stem, slot, obj_name, tex_name, bone_name, bone_idx])
	return true

func unequip_slot(slot: String) -> Dictionary:
	var info: Dictionary = _slots.get(slot, {})
	if info.has("node") and is_instance_valid(info["node"]):
		(info["node"].get_parent() as Node).queue_free()
	_slots.erase(slot)
	return info

func attach_sprite_to_bone(bone_name: String, tex: Texture2D, z_offset: float,
		world_per_px := 1.0 / PX_PER_WORLD) -> Sprite3D:
	## Sprite3D riding the bone's live pose inside the SubViewport; null when the model has no such bone (caller falls back to a flat sprite).
	if _skeleton == null or tex == null or _skeleton.find_bone(bone_name) < 0:
		return null
	var ba := BoneAttachment3D.new()
	ba.bone_name = bone_name
	_skeleton.add_child(ba)
	var spr := Sprite3D.new()
	spr.texture = tex
	spr.pixel_size = world_per_px
	spr.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	spr.shaded = false
	# the tie hangs by its TOP: its center sits half a height below the bone.
	spr.position = Vector3(0.0, -tex.get_height() * world_per_px * 0.5, z_offset)
	ba.add_child(spr)
	return spr

func has_slot(slot: String) -> bool:
	return _slots.has(slot)

func slot_world_pos(slot: String) -> Vector2:
	if not _slots.has(slot):
		return Vector2.INF
	var mi: MeshInstance3D = _slots[slot]["node"]
	if mi == null or not is_instance_valid(mi):
		return Vector2.INF
	var p := mi.global_transform.origin
	var local := Vector2(p.x, -p.y)
	if _root != null and _root.scale.x < 0.0:
		local.x = -local.x
	return to_global(local)

func slot_texture(slot: String) -> String:
	return str(_slots.get(slot, {}).get("tex", ""))
