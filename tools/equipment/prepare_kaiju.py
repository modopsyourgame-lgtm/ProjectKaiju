"""Cut kaiju GLBs into named body pieces (D-384).

Template models (Data/KaijuDesign Template, zones in Config/KaijuTemplates) are cut by ratio zones; other models keep the
older way: name disconnected GLB parts and leave uncertain regions for review.
"""

import json
import re
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector

ROOT = Path("assets_raw/meshy/kaiju").resolve()
NAME = re.compile(r"^(Body|Neck|Head|Jaw|(Leg|Arm|Wing)_[LR]\d*(_\d+)?|(Tail|Tendril|Ring|Cloth)_\d+)$")


def bounds(objects):
    points = [p.matrix_world @ Vector(v) for p in objects for v in p.bound_box]
    return [Vector(f(p[i] for p in points) for i in range(3)) for f in (min, max)]


def detect(body_kind, part, center, size, settings):
    lo, hi = bounds([part])
    center_point = ((lo + hi) / 2 - center)
    x, y, z = [center_point[i] / max(size[i], 1e-6) for i in range(3)]
    side = "L" if x < 0 else "R"
    if body_kind == "Air" and abs(x) >= settings["CenterLane"]:
        return "Wing_" + side
    if body_kind == "Land" and abs(x) >= settings["CenterLane"] / 2 and (z + 0.5) < settings["Low"]:
        return "Leg_" + side
    if body_kind == "Sea" and y < settings["Behind"]:
        return "Tail_"
    return None


def in_range(value, bounds):
    return bounds[0] <= value and (value < bounds[1] or (bounds[1] >= 1 and value <= 1))


def zone_of(template, t, h, s):
    """Zone name of a face centre: first matching zone wins, otherwise Body. See Config/KaijuTemplates for the axes."""
    for zone in template["Zones"]:
        if zone.get("T") and not in_range(t, zone["T"]):
            continue
        if zone.get("H") and not in_range(h, zone["H"]):
            continue
        if zone.get("S") and not (zone["S"][0] <= abs(s) <= zone["S"][1]):
            continue
        name = zone["Name"].replace("{side}", "L" if s < 0 else "R")
        split = zone.get("Split")
        if split:
            value = {"T": t, "H": h, "S": abs(s)}[split["Axis"]]
            name = name.replace("{n}", str(1 + sum(1 for edge in split["Edges"] if value >= edge)))
        return name
    return "Body"


def cut_by_template(part, template, cap):
    """Split one connected mesh into named pieces by template zones. Only cuts: faces keep their geometry and UV."""
    mesh = bmesh.new()
    mesh.from_mesh(part.data)
    bmesh.ops.triangulate(mesh, faces=list(mesh.faces))
    mesh.faces.ensure_lookup_table()
    points = [part.matrix_world @ v.co for v in mesh.verts]
    lo = Vector(min(p[i] for p in points) for i in range(3))
    hi = Vector(max(p[i] for p in points) for i in range(3))
    size, center = hi - lo, (lo + hi) / 2
    groups = {}
    for face in mesh.faces:
        c = part.matrix_world @ face.calc_center_median()
        t = (c[1] - lo[1]) / max(size[1], 1e-9)  # head end = smallest Y
        h = (c[2] - lo[2]) / max(size[2], 1e-9)
        s = (c[0] - center[0]) / max(size[0] / 2, 1e-9)
        groups.setdefault(zone_of(template, t, h, s), set()).add(face.index)
    mesh.free()
    pieces = []
    for name, keep in sorted(groups.items()):
        piece_mesh = bmesh.new()
        piece_mesh.from_mesh(part.data)
        bmesh.ops.triangulate(piece_mesh, faces=list(piece_mesh.faces))
        piece_mesh.faces.ensure_lookup_table()
        bmesh.ops.delete(piece_mesh, geom=[f for f in piece_mesh.faces if f.index not in keep], context="FACES")
        bmesh.ops.delete(piece_mesh, geom=[v for v in piece_mesh.verts if not v.link_faces], context="VERTS")
        if cap:
            boundary = [e for e in piece_mesh.edges if e.is_boundary]
            if boundary:
                bmesh.ops.holes_fill(piece_mesh, edges=boundary, sides=2000)
        data = bpy.data.meshes.new(name)
        piece_mesh.to_mesh(data)
        piece_mesh.free()
        for slot in part.material_slots:
            data.materials.append(slot.material)
        obj = bpy.data.objects.new(name, data)
        obj.matrix_world = part.matrix_world.copy()
        bpy.context.scene.collection.objects.link(obj)
        pieces.append(obj)
    bpy.data.objects.remove(part, do_unlink=True)
    return pieces


def triangulate(part, maximum):
    mesh = bmesh.new()
    mesh.from_mesh(part.data)
    bmesh.ops.triangulate(mesh, faces=list(mesh.faces))
    mesh.to_mesh(part.data)
    count = len(mesh.faces)
    mesh.free()
    if count > maximum:
        modifier = part.modifiers.new("Triangle budget", "DECIMATE")
        modifier.ratio = maximum / count
        bpy.context.view_layer.objects.active = part
        bpy.ops.object.modifier_apply(modifier=modifier.name)
    return len(part.data.polygons)


def separate_connected(part, tolerance):
    # UV coordinates live on face corners and survive welding of glTF seam vertices.
    mesh = bmesh.new()
    mesh.from_mesh(part.data)
    distance = max(part.dimensions) * tolerance
    bmesh.ops.remove_doubles(mesh, verts=list(mesh.verts), dist=distance)
    mesh.to_mesh(part.data)
    mesh.free()
    bpy.ops.object.select_all(action="DESELECT")
    part.select_set(True)
    bpy.context.view_layer.objects.active = part
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.separate(type="LOOSE")
    bpy.ops.object.mode_set(mode="OBJECT")


def prepare(source, model_id, design, settings, templates):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    # glTF can repeat a vertex at UV or normal seams. Merge those copies before
    # separating components so seams do not become detached body segments.
    bpy.ops.import_scene.gltf(filepath=str(source), merge_vertices=True)
    imported = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    if not imported:
        raise ValueError(f"{source.name}: no mesh")
    template = templates["Templates"].get(design.get("Template", "Other"), {"Zones": []})
    zones = json.loads(json.dumps(template.get("Zones", [])))
    cut_changes = templates.get("CutOverrides")
    cut_changes = cut_changes.get(model_id, []) if isinstance(cut_changes, dict) else []
    for change in cut_changes:
        for zone in zones:
            if zone["Name"] == change["Zone"]:
                for axis in ("T", "H", "S"):
                    if axis in change:
                        zone[axis] = change[axis]
    template_name = design.get("Template", "Other")
    cut_done = False
    if zones and len(imported) == 1 and not NAME.fullmatch(imported[0].name.split(".")[0]):
        # one connected mesh: cut it by the template zones (only cuts, no new shapes)
        cut_by_template(imported[0], {"Zones": zones}, templates.get("Cap", True))
        cut_done = True
    for part in ([] if cut_done else imported):
        part.name = part.name.split(".")[0]
        if NAME.fullmatch(part.name):
            continue
        separate_connected(part, settings["SeamTolerance"])
    parts = [part for part in bpy.context.scene.objects if part.type == "MESH"]
    lo, hi = bounds(parts)
    center, size = (lo + hi) / 2, hi - lo
    parts.sort(key=lambda p: (-len(p.data.polygons), p.name))
    core = len(parts[0].data.polygons)
    used = {part.name for part in parts if NAME.fullmatch(part.name)}
    unassigned, counts = [], {}
    for i, part in enumerate(parts, 1):
        if cut_done:
            pass  # pieces already carry their template names
        elif not NAME.fullmatch(part.name):
            prefix = detect(design["Size"], part, center, size, settings)
            if i == 1 and "Body" not in used:
                prefix = None
                part.name = "Body"
                if len(parts) == 1:
                    unassigned.append("Body")
            elif prefix and len(part.data.polygons) < core * settings["CoreFraction"]:
                index = 1
                while f"{prefix}{index}" in used:
                    index += 1
                part.name = f"{prefix}{index}"
            else:
                part.name = f"Unassigned_{i}"
                unassigned.append(part.name)
        used.add(part.name)
        counts[part.name] = triangulate(part, settings["MaxTriangles"])
        if not (0 < counts[part.name] <= settings["MaxTriangles"]):
            raise ValueError(f"{source.name}: triangle budget in {part.name}")
    bpy.context.scene.name = model_id
    bpy.ops.export_scene.gltf(filepath=str(ROOT / "prepared" / f"{model_id}.glb"), export_format="GLB")
    return {"Template": template_name, "Cut": cut_done, "Triangles": counts, "Review": unassigned}


def main():
    config = json.loads(Path("build/meshy-preparation.json").read_text(encoding="utf-8"))
    designs = {row["Asset"]: row for row in config["Kaiju"].values()}
    designs.update({row["Texture"]: row for row in config["Kaiju"].values() if "Texture" in row})
    (ROOT / "prepared").mkdir(parents=True, exist_ok=True)
    report = {}
    for source in sorted(ROOT.glob("*.glb")):
        model_id = source.stem if source.stem in designs else f"{source.stem}_T1"
        if model_id not in designs:
            raise ValueError(f"{source.name}: unknown kaiju ID")
        if model_id in report:
            raise ValueError(f"{source.name}: more than one input for {model_id}")
        report[model_id] = prepare(source, model_id, designs[model_id], config["KaijuSettings"], config["KaijuTemplates"])
    (ROOT / "prepared" / "verification.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(f"{len(report)} kaiju GLBs")


main()
