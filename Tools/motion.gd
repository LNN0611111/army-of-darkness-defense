extends SceneTree
# Exercise the Web rigid-body conversion using the same imported scenes as the game.
func _initialize():
	call_deferred("test")
func test():
	var total := 0
	var walks := 0
	var animated := 0
	var clips := 0
	var failures := []
	for f in DirAccess.get_files_at("res://assets/models"):
		if not f.ends_with(".glb"):
			continue
		var name := f.get_basename()
		var a = load("res://scripts/granny_actor_3d.gd").new()
		var tex = load("res://assets/units/ash.webp")
		if not a.setup(name+".gr2",tex) or not a._attach_rigid_parts():
			failures.append(name)
			a.free()
			continue
		root.add_child(a)
		var parts = a._skeleton.find_children("*","BoneAttachment3D",true,false)
		total += parts.size()
		if name == "ash":
			# Test equipment during live playback and after offscreen culling.
			a.play_clip("walk",true,0.0)
			for active in [true,false,true]:
				a.set_render_active(active)
				if not a.equip_slot("weapon","bone_weapon","saw","saw",4.0):
					failures.append("saw attachment")
				await process_frame
				var expected := SubViewport.UPDATE_ALWAYS if active else SubViewport.UPDATE_DISABLED
				if a._vp.render_target_update_mode != expected:
					failures.append("equipment changed viewport update mode")
			var start_clock = a.anim_clock()
			await process_frame
			await process_frame
			if a.anim_clock() == start_clock:
				failures.append("equipped walk clock stalled")
		for clip in a._anim.get_animation_list():
			clips += 1
			if not a.play_clip(clip, clip=="walk", 0.0, true):
				failures.append([name,clip])
				continue
			var poses := {}
			for step in [0.0,0.21,0.48,0.76]:
				a._anim.seek(a.get_clip_length(clip)*step,true)
				a._anim.pause()
				await process_frame
				await process_frame
				var pose := []
				for joint in parts:
					if joint.bone_idx<0:
						failures.append(name+" missing bone")
						break
					pose.append(joint.get_child(0).global_transform)
				poses[hash(pose)]=true
			if poses.size()>1: animated+=1
			else: print("Static ",name," ",clip)
			if clip=="walk":
				walks+=1
				if poses.size()<2 and not name.begins_with("flying_book"): failures.append(name+" frozen walk")
		a.free()
	print("Web motion parts=",total," walks=",walks," clips=",clips," changing=",animated," issues=",failures)
	quit(0 if failures.is_empty() and total==343 and walks>30 else 1)
