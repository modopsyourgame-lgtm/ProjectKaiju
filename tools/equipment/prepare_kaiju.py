"""Name disconnected GLB parts and leave uncertain regions for review."""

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


def prepare(source, model_id, design, settings):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    # glTF can repeat a vertex at UV or normal seams. Merge those copies before
    # separating components so seams do not become detached body segments.
    bpy.ops.import_scene.gltf(filepath=str(source), merge_vertices=True)
    imported = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    if not imported:
        raise ValueError(f"{source.name}: no mesh")
    for part in imported:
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
        if not NAME.fullmatch(part.name):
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
    return {"Triangles": counts, "Review": unassigned}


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
        report[model_id] = prepare(source, model_id, designs[model_id], config["KaijuSettings"])
    (ROOT / "prepared" / "verification.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(f"{len(report)} kaiju GLBs")


main()
