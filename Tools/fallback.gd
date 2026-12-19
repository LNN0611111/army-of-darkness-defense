extends SceneTree
func _initialize():
	call_deferred("test")
func test():
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/unit_anims.json"))
	var u = load("res://scripts/unit.gd")
	var n := 0
	var count := 0
	var issues := []
	for stem in data:
		var meta: Dictionary = data[stem]
		var frames: SpriteFrames = u.warm_strip_from_textures(stem, meta, {})
		for k in meta.clips:
			var info: Dictionary = meta.clips[k]
			if not frames.has_animation(k) or frames.get_frame_count(k)!=int(info.frames):
				issues.append([stem,k])
				continue
			if k=="walk":count+=1
			for i in int(info.frames):
				var at: AtlasTexture = frames.get_frame_texture(k,i)
				if at.get_size()!=Vector2(meta.frame_w,meta.frame_h) or not Rect2(Vector2.ZERO,at.atlas.get_size()).encloses(at.region):
					issues.append([stem,k,i])
				n+=1
		u.clear_strip_caches()
	print("Fallback frames=",n," walk sets=",count," issues=",issues.slice(0,8))
	quit(0 if issues.is_empty() and n==6077 else 1)
