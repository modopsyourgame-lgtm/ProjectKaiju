"""Prepare audited Meshy meshes for Studio without changing their UV coordinates."""

import json
import math
import os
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


def barrel_remnant(obj, face_ids, low, high, settings):
    """포탑 면 묶음 안에서 '앞으로 길게 튀어나온 가는 부분'(포신)을 찾는다(D-388).

    자르기만 한다: 면을 새로 만들거나 정점을 옮기지 않고, 포탑 앞면 위치(앞뒤 구간 경계)로 면 묶음을 둘로 나눌 뿐이다.
    앞뒤(Blender +Y)를 구간으로 쪼개 구간마다 반폭·높이를 잰다. 앞쪽 끝에서부터 이어지는 '가는 구간'(반폭·높이가 최대의 일정 비율 이하)이
    충분히 길고(MinLength), 그 바로 뒤 차체 폭이 가는 구간보다 뚜렷이 굵으면(MinStep) 그 경계 앞을 포신으로 본다.
    가는 구간은 있는데 경계가 흐릿하면 자르지 않고 '애매' 로 돌려준다.
    돌려주는 값: (포신으로 옮길 면 번호 집합, 상태 문자열)
    """
    cfg = settings["BarrelCut"]
    mesh = obj.data
    faces = [mesh.polygons[i] for i in face_ids]
    if len(faces) < 4:
        return set(), "면이 너무 적음"
    ys = [mesh.vertices[v].co.y for face in faces for v in face.vertices]
    y0, y1 = min(ys), max(ys)
    if y1 - y0 <= 1e-6:
        return set(), "앞뒤 길이 없음"
    bins = cfg["Bins"]
    width = [0.0] * bins
    top = [-1e9] * bins
    bottom = [1e9] * bins
    for face in faces:
        # 긴 면이 여러 구간에 걸치면 걸친 모든 구간의 폭·높이에 넣는다(긴 면의 가운데만 보면 폭을 잘못 잰다)
        coords = [mesh.vertices[v].co for v in face.vertices]
        first = min(bins - 1, int((min(co.y for co in coords) - y0) / (y1 - y0) * bins))
        last = min(bins - 1, int((max(co.y for co in coords) - y0) / (y1 - y0) * bins))
        for index in range(first, last + 1):
            for co in coords:
                width[index] = max(width[index], abs(co.x))
                top[index] = max(top[index], co.z)
                bottom[index] = min(bottom[index], co.z)
    height = [max(0.0, top[i] - bottom[i]) if top[i] > -1e8 else 0.0 for i in range(bins)]
    wmax, hmax = max(width), max(height)
    if wmax <= 0 or hmax <= 0:
        return set(), "크기 없음"
    thin = [width[i] <= cfg["WidthRatio"] * wmax and height[i] <= cfg["HeightRatio"] * hmax for i in range(bins)]
    start = bins
    while start > 0 and thin[start - 1]:
        start -= 1
    run = bins - start
    if run == 0 or start == 0:
        return set(), "없음"
    if run < cfg["MinLength"] * bins:
        return set(), f"애매: 가는 부분이 짧음({run}/{bins}구간)"
    body = max(width[max(0, start - 3):start])
    barrel = max(width[start:]) or 1e-9
    if body < cfg["MinStep"] * barrel:
        return set(), f"애매: 포탑과 가는 부분의 폭 차이가 작음({body / barrel:.2f}배)"
    cut = y0 + (y1 - y0) * start / bins
    moved = {face.index for face in faces if face.center.y >= cut}
    return moved, f"잘라냄: 앞쪽 {run}/{bins}구간, 면 {len(moved)}개"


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
    cuts = {}
    if sections:
        regions = [(obj, turret_buckets(obj, low, high, sections)) for obj in meshes]
        # 포탑 면 묶음 안에 포신이 같이 들어 있으면(앞으로 길게 튀어나온 부분) 그 부분만 떼어 포신 묶음으로 보낸다.
        for obj, buckets in regions:
            for index in range(1, len(sections) + 1):
                turret = buckets.get(f"Turret_{index}")
                if turret:
                    moved, status = barrel_remnant(obj, turret, low, high, settings)
                    cuts[f"{obj.name}/Turret_{index}"] = status
                    if moved:
                        buckets[f"Turret_{index}"] = turret - moved
                        buckets.setdefault(f"Barrel_{index}", set()).update(moved)
        if os.environ.get("MESHY_BARREL_DRY") == "1":
            print(f"{asset_id}: 포신 확인(저장 안 함) {cuts}", flush=True)
            return {"BarrelCuts": cuts}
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
            "Forward": "-Z", "FloorY": 0, "TurretParts": bool(sections), "BarrelCuts": cuts}


def main():
    config = json.loads(Path("build/meshy-preparation.json").read_text(encoding="utf-8"))
    (ROOT / "prepared").mkdir(exist_ok=True)
    dry = os.environ.get("MESHY_BARREL_DRY") == "1"
    only = os.environ.get("MESHY_ONLY")
    targets = sorted(config["Targets"])
    if dry:
        targets = [asset_id for asset_id in targets if asset_id in config["Settings"]["Turrets"]]
    if only:
        targets = [asset_id for asset_id in targets if asset_id in only.split(",")]
    report = {asset_id: prepare(asset_id, config["Settings"]) for asset_id in targets}
    if dry:
        Path("build/meshy-barrel-dry.json").write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
        return
    (ROOT / "prepared" / "verification.json").write_text(json.dumps(report, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
