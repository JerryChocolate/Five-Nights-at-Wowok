extends RefCounted
## Utility ringan untuk membungkus material bawaan model .glb (StandardMaterial3D / ORMMaterial3D)
## dengan `prop_grime.gdshader` tanpa menghilangkan tekstur albedo, warna, vertex color, atau emisi asli.
## Material yang sama di-cache agar beberapa instance prop berbagi satu ShaderMaterial (hemat draw call).

const PROP_SHADER := preload("res://shaders/prop_grime.gdshader")


static func apply_to_subtree(root: Node, opts: Dictionary = {}) -> void:
	if root == null:
		return
	var cache: Dictionary = {}
	_walk(root, opts, cache)


static func _walk(node: Node, opts: Dictionary, cache: Dictionary) -> void:
	if node is MeshInstance3D:
		_apply_to_mesh(node as MeshInstance3D, opts, cache)
	for ch in node.get_children():
		_walk(ch, opts, cache)


static func _apply_to_mesh(mi: MeshInstance3D, opts: Dictionary, cache: Dictionary) -> void:
	if mi.mesh == null:
		return

	var name_is_glass := mi.name.to_lower().contains("glass")
	if mi.material_override != null:
		if mi.material_override is BaseMaterial3D:
			var bm := mi.material_override as BaseMaterial3D
			if bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or name_is_glass:
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				return
			var converted := _convert_material(bm, opts, cache)
			if converted != null:
				mi.material_override = converted
		return

	var surf_count := mi.mesh.get_surface_count()
	var all_transparent := surf_count > 0
	for s in surf_count:
		var mat := mi.get_active_material(s)
		if mat is ShaderMaterial:
			all_transparent = false
			continue
		if mat is BaseMaterial3D:
			var bm := mat as BaseMaterial3D
			if bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
				continue
			all_transparent = false
			var converted := _convert_material(bm, opts, cache)
			if converted != null:
				mi.set_surface_override_material(s, converted)
		else:
			all_transparent = false
	if all_transparent or name_is_glass:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


static func _convert_material(base: BaseMaterial3D, opts: Dictionary, cache: Dictionary) -> ShaderMaterial:
	# Jangan sentuh material transparan (kaca, stiker, efek cahaya) atau unshaded (lampu indikator/poster)
	if base.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		return null
	if base.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
		return null

	var key := base.get_instance_id()
	if cache.has(key):
		return cache[key] as ShaderMaterial

	var sm := ShaderMaterial.new()
	sm.shader = PROP_SHADER

	sm.set_shader_parameter("albedo_color", base.albedo_color)
	if base.albedo_texture != null:
		sm.set_shader_parameter("tex_albedo", base.albedo_texture)
	sm.set_shader_parameter("roughness_val", base.roughness)
	sm.set_shader_parameter("metallic_val", base.metallic)
	sm.set_shader_parameter("use_vertex_color", 1.0 if base.vertex_color_use_as_albedo else 0.0)

	if base.emission_enabled and base.emission_energy_multiplier > 0.001:
		sm.set_shader_parameter("emission_color", base.emission)
		sm.set_shader_parameter("emission_energy", base.emission_energy_multiplier)
		if base.emission_texture != null:
			sm.set_shader_parameter("tex_emission", base.emission_texture)
			sm.set_shader_parameter("use_emission_tex", 1.0)
		else:
			sm.set_shader_parameter("use_emission_tex", 0.0)
	else:
		sm.set_shader_parameter("emission_energy", 0.0)

	for param_name in opts.keys():
		sm.set_shader_parameter(String(param_name), opts[param_name])

	cache[key] = sm
	return sm
