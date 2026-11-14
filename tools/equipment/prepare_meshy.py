"""Prepare audited Meshy meshes for Studio without changing their UV coordinates."""

import json
import math
import struct
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

ROOT = Path("assets_raw/meshy").resolve()


def split(obj, buckets):
    if len(buckets) <= 1:
        return
    for name, indices in buckets.items():
        if not indices:
            continue
        region = bmesh.new()
        region.from_mesh(obj.data)
        bmesh.ops.delete(
            region, geom=[face for face in region.faces if face.index not in indices], context="FACES"
        )
        mesh = bpy.data.meshes.new(name)
        for material in obj.data.materials:
            mesh.materials.append(material)
        region.to_mesh(mesh)
        region.free()
        part = bpy.data.objects.new(name, mesh)
        obj.users_collection[0].objects.link(part)
    bpy.data.objects.remove(obj, do_unlink=True)


def turret_buckets(obj, low, high, sections):
    buckets = {"Hull": set()}
    for face in obj.data.polygons:
        x, y, z = face.center
        fore = (y - low.y) / (high.y - low.y)
        height = (z - low.z) / (high.z - low.z)
        width = abs(x) / (high.x - low.x)
        name = "Hull"
        for index, (rear, front, half_width, deck, start, end, gun_width, gun_height) in enumerate(sections, 1):
            if start <= fore <= end and width <= gun_width and height >= gun_height:
                name = f"Barrel_{index}"
                break
            if rear <= fore <= front and width <= half_width and height >= deck:
                name = f"Turret_{index}"
                break
        buckets.setdefault(name, set()).add(face.index)
    return buckets


def measure(path):
    with path.open("rb") as handle:
        magic, version, size, length, tag = struct.unpack("<4sIIII", handle.read(20))
        assert magic == b"glTF" and version == 2 and size == path.stat().st_size and tag == 0x4E4F534A
        model = json.loads(handle.read(length))
    counts = []
    for node in model["nodes"]:
        if "mesh" in node:
            for primitive in model["meshes"][node["mesh"]]["primitives"]:
                assert primitive.get("mode", 4) == 4
                count = model["accessors"][primitive["indices"]]["count"]
                assert count > 0 and count % 3 == 0
                counts.append(count // 3)
    assert counts and model.get("images"), path.name
    return counts


def prepare(asset_id, settings):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    source = ROOT / "optimized" / f"{asset_id}.glb"
    original = measure(source)
    bpy.ops.import_scene.gltf(filepath=str(source))
    meshes = [obj for obj in bpy.context.scene.objects if obj.type == "MESH"]
    angle = math.pi / 2 if asset_id in settings["ForwardPositiveX"] else -math.pi / 2
    turn = Matrix.Rotation(angle, 4, "Z")
    matrices = [(obj, turn @ obj.matrix_world) for obj in meshes]
    for obj, matrix in matrices:
        obj.parent = None
        obj.data = obj.data.copy()
        obj.data.transform(matrix)
        obj.matrix_world = Matrix.Identity(4)
        obj.data.update()
    points = [vertex.co for obj in meshes for vertex in obj.data.vertices]
    low = Vector(min(p[i] for p in points) for i in range(3))
    high = Vector(max(p[i] for p in points) for i in range(3))
    origin = Vector(((low.x + high.x) / 2, (low.y + high.y) / 2, low.z))
    shift = Matrix.Translation(-origin)
    for obj in meshes:
        obj.data.transform(shift)
        obj.data.update()
    low -= origin
    high -= origin
    sections = settings["Turrets"].get(asset_id)
    if sections:
        regions = [(obj, turret_buckets(obj, low, high, sections)) for obj in meshes]
        if all(any(buckets.get(name) for _, buckets in regions) for name in ("Turret_1", "Barrel_1")):
            for obj, buckets in regions:
                split(obj, buckets)
        else:
            print(f"{asset_id}: 포탑·포신 경계 확인 필요", flush=True)
            sections = None
    bpy.context.scene.name = asset_id
    path = ROOT / "prepared" / source.name
    bpy.ops.export_scene.gltf(filepath=str(path), export_format="GLB", export_yup=True)
    counts = measure(path)
    cap = settings["MaxTriangles"]["Ship" if asset_id.startswith("Eq_Ship_") else "Vehicle"]
    assert sum(counts) == sum(original) <= cap and max(counts) <= settings["MaxTrianglesPerMesh"], (asset_id, counts)
    print(f"{asset_id}: {sum(counts)} triangles, {len(counts)} meshes, max {max(counts)}", flush=True)
    return {"Triangles": sum(counts), "MaxMeshTriangles": max(counts), "Meshes": len(counts),
            "Forward": "-Z", "FloorY": 0, "TurretParts": bool(sections)}


def main():
    config = json.loads(Path("build/meshy-preparation.json").read_text(encoding="utf-8"))
    (ROOT / "prepared").mkdir(exist_ok=True)
    report = {asset_id: prepare(asset_id, config["Settings"]) for asset_id in sorted(config["Targets"])}
    (ROOT / "prepared" / "verification.json").write_text(json.dumps(report, indent=2), encoding="utf-8")


main()
