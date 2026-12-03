class_name PartMeshes
extends RefCounted
## Helpers that turn user-supplied parts (DungeonThemeParts slots) into meshes
## the MultiMesh renderer can draw.


## Copy of `mesh` as an ArrayMesh in which every surface has a material:
## surfaces that already have one keep it, the rest get `fallback`.
static func with_fallback_materials(mesh: Mesh, fallback: Material) -> ArrayMesh:
	var out := ArrayMesh.new()
	for i in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(i)
		out.add_surface_from_arrays(_primitive(mesh, i), arrays)
		var m := mesh.surface_get_material(i)
		out.surface_set_material(i, m if m != null else fallback)
	return out


## Merge every MeshInstance3D in a PackedScene into one ArrayMesh, baking each
## node's transform (relative to the scene root) and active surface materials.
static func flatten_scene(scene: PackedScene) -> ArrayMesh:
	var root := scene.instantiate()
	var out := ArrayMesh.new()
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.visible:
			continue
		var xf := _to_root(mi, root)
		for i in mi.mesh.get_surface_count():
			var arrays := _transform_arrays(mi.mesh.surface_get_arrays(i), xf)
			out.add_surface_from_arrays(_primitive(mi.mesh, i), arrays)
			out.surface_set_material(out.get_surface_count() - 1, mi.get_active_material(i))
	root.free()
	if out.get_surface_count() == 0:
		push_warning("DungeonThemeParts: scene %s has no MeshInstance3D; nothing to draw." % scene.resource_path)
	return out


static func _primitive(mesh: Mesh, surface: int) -> Mesh.PrimitiveType:
	if mesh is ArrayMesh:
		return (mesh as ArrayMesh).surface_get_primitive_type(surface)
	return Mesh.PRIMITIVE_TRIANGLES


static func _to_root(n: Node, root: Node) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur := n
	while cur != null and cur != root:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


static func _transform_arrays(arrays: Array, xf: Transform3D) -> Array:
	var out := arrays.duplicate()
	var nb := xf.basis.inverse().transposed()
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var tv := PackedVector3Array(); tv.resize(v.size())
	for i in v.size():
		tv[i] = xf * v[i]
	out[Mesh.ARRAY_VERTEX] = tv
	if arrays[Mesh.ARRAY_NORMAL] != null:
		var n: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var tn := PackedVector3Array(); tn.resize(n.size())
		for i in n.size():
			tn[i] = (nb * n[i]).normalized()
		out[Mesh.ARRAY_NORMAL] = tn
	if arrays[Mesh.ARRAY_TANGENT] != null:
		var t: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
		var tt := t.duplicate()
		for i in range(0, t.size(), 4):
			var d := (xf.basis * Vector3(t[i], t[i + 1], t[i + 2])).normalized()
			tt[i] = d.x; tt[i + 1] = d.y; tt[i + 2] = d.z
		out[Mesh.ARRAY_TANGENT] = tt
	if xf.basis.determinant() < 0.0 and arrays[Mesh.ARRAY_INDEX] != null:
		# mirrored transform: flip winding so faces stay front-facing
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var fi := idx.duplicate()
		for i in range(0, fi.size() - 2, 3):
			var tmp := fi[i + 1]; fi[i + 1] = fi[i + 2]; fi[i + 2] = tmp
		out[Mesh.ARRAY_INDEX] = fi
	return out
