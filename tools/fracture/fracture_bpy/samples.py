"""시험용 샘플 건물(bpy 전용). 새 디자인이 아니라 파이프라인 시험 입력이다(Config.Fracture.Samples 가 치수 정본).

- SampleBox: 속 빈 박스(둘레 벽 + 층 슬래브 + 지붕). 겉 껍질 하나 + 층마다 방(구멍) 껍질 하나(법선이 안쪽). 껍질들은 서로 닿지 않아 각각 막힌 다양체다.
  방 k 의 바닥 = 슬래브 윗면: k = 0 은 SlabThickness, k >= 1 은 정확히 k × 층 높이(= 층 경계선 — 평면 겹침 시험). 방 k 의 천장 = (k + 1) × 층 높이 - SlabThickness.
- SampleLTower: L 자 본체(아래 BodyFloors 층, 방도 L 자) + 그 위에 올라앉은 정사각 탑(남은 층). 겉 껍질은 본체 윗면(탑 자리가 뚫린 고리) + 탑 벽이 이어진 하나의 다양체.
- (selftest 전용) 고밀도판 SampleHeavy: SampleBox 의 모든 면을 잘게 쪼개 삼각형이 Decimate.TargetTriangles 의 두 배 이상 — 전체 감소·조각 상한 감소 시험(커밋하지 않는다).
- 지오메트리는 GLB 로 내보내 같은 입력 경로로 파이프라인을 돌린다: **미터 단위**(1 stud = MetersPerStud m), 원점에서 벗어난 위치(정규화 시험), 재질 2개(바깥 'SampleWall', 방 'SampleRoom'), UV 있음.
"""
from __future__ import annotations

import json
import math
import os
import warnings

import bmesh
import bpy
from mathutils import Vector

from .scene import from_manifest, reset_scene

# 시험 입력의 배치(게임플레이 수치가 아니다): 건물 발자국 중심을 이만큼(stud) 원점에서 비켜 놓고(manifest 축 x, 바닥 높이 y, z), 바닥도 띄워서 정규화(바닥 중심 → 원점)를 시험한다.
PLACEMENT_STUDS = (3.5, 1.25, -2.0)

WALL_MATERIAL = "SampleWall"
ROOM_MATERIAL = "SampleRoom"
_MATERIAL_COLORS = {WALL_MATERIAL: (0.62, 0.62, 0.64, 1.0), ROOM_MATERIAL: (0.85, 0.78, 0.62, 1.0)}
_WALL_SLOT = 0
_ROOM_SLOT = 1


# ---------------------------------------------------------------------------
# 지오메트리 조각(manifest 축에서 만들고 from_manifest 로 Blender 축에 둔다)
# ---------------------------------------------------------------------------


def _vert(bm, x: float, y: float, z: float, scale: float):
    shifted = (x + PLACEMENT_STUDS[0], y + PLACEMENT_STUDS[1], z + PLACEMENT_STUDS[2])
    return bm.verts.new(from_manifest((shifted[0] * scale, shifted[1] * scale, shifted[2] * scale)))


def _prism(bm, polygon: list, y0: float, y1: float, scale: float, slot: int, inward: bool) -> list:
    """다각형(x, z 목록) 기둥 껍질. inward 면 법선이 안쪽(방/구멍 껍질). 만든 면 목록."""
    bottom = [_vert(bm, x, y0, z, scale) for x, z in polygon]
    top = [_vert(bm, x, y1, z, scale) for x, z in polygon]
    faces = [bm.faces.new(bottom), bm.faces.new(top)]
    count = len(polygon)
    for i in range(count):
        j = (i + 1) % count
        faces.append(bm.faces.new((bottom[i], bottom[j], top[j], top[i])))
    _finish_shell(bm, faces, slot, inward)
    return faces


def _finish_shell(bm, faces: list, slot: int, inward: bool) -> None:
    bmesh.ops.recalc_face_normals(bm, faces=faces)  # 바깥 방향으로 맞춘다
    if inward:
        bmesh.ops.reverse_faces(bm, faces=faces)
    for face in faces:
        face.material_index = slot


def _rect(x0: float, z0: float, x1: float, z1: float) -> list:
    return [(x0, z0), (x1, z0), (x1, z1), (x0, z1)]


def _assign_uv(bm, extent: tuple, origin: tuple) -> None:
    """면마다 가장 가까운 축 방향 박스 투영 UV(0~1). 시험용이다."""
    layer = bm.loops.layers.uv.verify()
    bm.normal_update()
    for face in bm.faces:
        normal = face.normal
        axis = max(range(3), key=lambda i: abs(normal[i]))
        a, b = [i for i in range(3) if i != axis]
        for loop in face.loops:
            co = loop.vert.co
            loop[layer].uv = ((co[a] - origin[a]) / extent[a], (co[b] - origin[b]) / extent[b])


def _rooms(bm, polygon: list, first_floor: int, last_floor: int, floor_height: float, slab: float, scale: float) -> None:
    """층 first_floor..last_floor 의 방(구멍 껍질). 바닥 = 슬래브 윗면(맨 아래 층은 SlabThickness, 나머지는 정확히 층 경계선), 천장 = 다음 층 경계선 - 슬래브 두께."""
    for floor in range(first_floor, last_floor + 1):
        low = slab if floor == 0 else floor * floor_height
        high = (floor + 1) * floor_height - slab
        _prism(bm, polygon, low, high, scale, _ROOM_SLOT, True)


def _build_box(box: dict, scale: float):
    width, depth, height = box["Width"], box["Depth"], box["HeightStuds"]
    wall, slab = box["WallThickness"], box["SlabThickness"]
    floor_height = height / box["Floors"]
    bm = bmesh.new()
    _prism(bm, _rect(-width / 2, -depth / 2, width / 2, depth / 2), 0.0, height, scale, _WALL_SLOT, False)
    inner = _rect(-width / 2 + wall, -depth / 2 + wall, width / 2 - wall, depth / 2 - wall)
    _rooms(bm, inner, 0, box["Floors"] - 1, floor_height, slab, scale)
    return bm


def _l_polygon(a_width: float, a_depth: float, b_width: float, b_depth: float, inset: float) -> list:
    """L 자 발자국(긴 날개 A: x 0..a_width, z 0..a_depth / 짧은 날개 B: x 0..b_width, z 0..b_depth)을 inset 만큼 안쪽으로 줄인 다각형. 원점 = 날개 모서리."""
    return [
        (inset, inset),
        (a_width - inset, inset),
        (a_width - inset, a_depth - inset),
        (b_width - inset, a_depth - inset),
        (b_width - inset, b_depth - inset),
        (inset, b_depth - inset),
    ]


def _build_ltower(tower: dict, scale: float):
    a_w, a_d, b_w, b_d = tower["WingAWidth"], tower["WingADepth"], tower["WingBWidth"], tower["WingBDepth"]
    wall, slab = tower["WallThickness"], tower["SlabThickness"]
    height = tower["HeightStuds"]
    floors, body_floors, size = tower["Floors"], tower["BodyFloors"], tower["TowerSize"]
    floor_height = height / floors
    body_height = body_floors * floor_height
    # 발자국 중심을 원점으로(정규화 전 단계의 편의일 뿐 결과는 같다)
    cx, cz = a_w / 2, b_d / 2

    def shift(points: list) -> list:
        return [(x - cx, z - cz) for x, z in points]

    outer_l = shift(_l_polygon(a_w, a_d, b_w, b_d, 0.0))
    inner_l = shift(_l_polygon(a_w, a_d, b_w, b_d, wall))
    tx0 = (b_w - size) / 2  # 탑은 짧은 날개 폭 가운데, 긴 날개와 겹치지 않는 남쪽 구간 가운데에 올라앉는다
    tz0 = a_d + (b_d - a_d - size) / 2
    tower_rect = shift(_rect(tx0, tz0, tx0 + size, tz0 + size))
    tower_inner = shift(_rect(tx0 + wall, tz0 + wall, tx0 + size - wall, tz0 + size - wall))

    bm = bmesh.new()
    # 겉 껍질 = L 자 본체 옆면·바닥 + (탑 자리가 뚫린) 본체 윗면 고리 + 탑 옆면·윗면
    count = len(outer_l)
    base = [_vert(bm, x, 0.0, z, scale) for x, z in outer_l]
    body_top = [_vert(bm, x, body_height, z, scale) for x, z in outer_l]
    faces = [bm.faces.new(base)]
    for i in range(count):
        j = (i + 1) % count
        faces.append(bm.faces.new((base[i], base[j], body_top[j], body_top[i])))
    hole = [_vert(bm, x, body_height, z, scale) for x, z in tower_rect]
    top_edges = [bm.edges.get((body_top[i], body_top[(i + 1) % count])) for i in range(count)]  # 옆면 사각형이 이미 만든 윗 에지
    hole_edges = [bm.edges.new((hole[i], hole[(i + 1) % 4])) for i in range(4)]
    ring = bmesh.ops.triangle_fill(bm, edges=top_edges + hole_edges, use_beauty=True, use_dissolve=False, normal=Vector((0.0, 0.0, 1.0)))
    faces += [item for item in ring["geom"] if isinstance(item, bmesh.types.BMFace)]
    tower_top = [_vert(bm, x, height, z, scale) for x, z in tower_rect]
    faces.append(bm.faces.new(tower_top))
    for i in range(4):
        j = (i + 1) % 4
        faces.append(bm.faces.new((hole[i], hole[j], tower_top[j], tower_top[i])))
    _finish_shell(bm, faces, _WALL_SLOT, False)
    _rooms(bm, inner_l, 0, body_floors - 1, floor_height, slab, scale)
    _rooms(bm, tower_inner, body_floors, floors - 1, floor_height, slab, scale)
    return bm


# ---------------------------------------------------------------------------
# 재질·내보내기
# ---------------------------------------------------------------------------


def _make_material(name: str):
    material = bpy.data.materials.new(name)
    color = _MATERIAL_COLORS[name]
    material.diffuse_color = color
    if material.node_tree is None:
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", DeprecationWarning)
            material.use_nodes = True
    node = material.node_tree.nodes.get("Principled BSDF") if material.node_tree is not None else None
    if node is not None:
        node.inputs["Base Color"].default_value = color
    return material


def sample_specs(cfg: dict) -> list:
    """샘플 정의 목록(Box, LTower 순): [{ Key, Name, HeightStuds, Floors, Section }]."""
    samples = cfg["Samples"]
    return [
        {"Key": "Box", "Name": samples["Box"]["Name"], "HeightStuds": samples["Box"]["HeightStuds"], "Floors": samples["Box"]["Floors"], "Section": samples["Box"]},
        {
            "Key": "LTower",
            "Name": samples["LTower"]["Name"],
            "HeightStuds": samples["LTower"]["HeightStuds"],
            "Floors": samples["LTower"]["Floors"],
            "Section": samples["LTower"],
        },
    ]


def build_sample_bmesh(cfg: dict, key: str):
    """샘플의 bmesh(미터 단위, Blender 축). key = "Box" | "LTower"."""
    scale = float(cfg["Scale"]["MetersPerStud"])
    section = cfg["Samples"][key]
    bm = _build_box(section, scale) if key == "Box" else _build_ltower(section, scale)
    bm.verts.ensure_lookup_table()
    xs = [v.co.x for v in bm.verts]
    ys = [v.co.y for v in bm.verts]
    zs = [v.co.z for v in bm.verts]
    origin = (min(xs), min(ys), min(zs))
    extent = (max(xs) - origin[0], max(ys) - origin[1], max(zs) - origin[2])
    _assign_uv(bm, extent, origin)
    return bm


def write_sample(cfg: dict, key: str, directory: str) -> dict:
    """샘플을 <directory>/<이름>.glb 와 .json 으로 쓴다(assets_raw/buildings 와 같은 구조). { Name, GlbPath, JsonPath, HeightStuds, Floors } 를 돌려준다."""
    spec = next(item for item in sample_specs(cfg) if item["Key"] == key)
    os.makedirs(directory, exist_ok=True)
    glb_path = os.path.join(directory, spec["Name"] + ".glb")
    json_path = os.path.join(directory, spec["Name"] + ".json")

    reset_scene()
    bm = build_sample_bmesh(cfg, key)
    mesh = bpy.data.meshes.new(spec["Name"])
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(_make_material(WALL_MATERIAL))
    mesh.materials.append(_make_material(ROOM_MATERIAL))
    obj = bpy.data.objects.new(spec["Name"], mesh)
    scene = bpy.context.scene
    scene.collection.objects.link(obj)
    for other in scene.objects:
        other.select_set(other is obj)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(filepath=glb_path, export_format="GLB", use_selection=True, export_yup=True, export_apply=False, export_materials="EXPORT")
    reset_scene()

    with open(json_path, "w", encoding="utf-8", newline="\n") as handle:
        json.dump({"HeightStuds": spec["HeightStuds"], "Floors": spec["Floors"]}, handle)
        handle.write("\n")
    return {"Name": spec["Name"], "GlbPath": glb_path, "JsonPath": json_path, "HeightStuds": float(spec["HeightStuds"]), "Floors": int(spec["Floors"]), "FloorsDerived": False}


def write_all_samples(cfg: dict, directory: str) -> list:
    return [write_sample(cfg, item["Key"], directory) for item in sample_specs(cfg)]


# ---------------------------------------------------------------------------
# 해석해(selftest 가 비교한다)
# ---------------------------------------------------------------------------


def build_heavy_bmesh(cfg: dict):
    """SampleBox 의 모든 면을 잘게 쪼갠 고밀도판(모양은 같고 삼각형만 Decimate.TargetTriangles 의 두 배 이상). 감소·조각 상한 시험용(selftest 의 decimate-heavy)."""
    bm = build_sample_bmesh(cfg, "Box")
    base = sum(len(face.verts) - 2 for face in bm.faces)
    side = math.ceil(math.sqrt(2.0 * cfg["Decimate"]["TargetTriangles"] / base))  # 면 하나를 side × side 로 쪼개면 삼각형이 base × side² 개가 된다
    bmesh.ops.subdivide_edges(bm, edges=bm.edges[:], cuts=max(1, side - 1), use_grid_fill=True)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    return bm


def write_heavy(cfg: dict, directory: str, name: str) -> dict:
    """고밀도 샘플을 <directory>/<name>.glb·.json 으로 쓴다(SampleBox 와 같은 높이·층 수)."""
    box = cfg["Samples"]["Box"]
    os.makedirs(directory, exist_ok=True)
    glb_path = os.path.join(directory, name + ".glb")
    json_path = os.path.join(directory, name + ".json")
    reset_scene()
    bm = build_heavy_bmesh(cfg)
    triangles = len(bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(_make_material(WALL_MATERIAL))
    mesh.materials.append(_make_material(ROOM_MATERIAL))
    obj = bpy.data.objects.new(name, mesh)
    scene = bpy.context.scene
    scene.collection.objects.link(obj)
    for other in scene.objects:
        other.select_set(other is obj)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(filepath=glb_path, export_format="GLB", use_selection=True, export_yup=True, export_apply=False, export_materials="EXPORT")
    reset_scene()
    with open(json_path, "w", encoding="utf-8", newline="\n") as handle:
        json.dump({"HeightStuds": box["HeightStuds"], "Floors": box["Floors"]}, handle)
        handle.write("\n")
    return {"Name": name, "GlbPath": glb_path, "JsonPath": json_path, "HeightStuds": float(box["HeightStuds"]), "Floors": int(box["Floors"]), "FloorsDerived": False, "Triangles": triangles}


# (selftest 전용) 열린 원본·겹친 껍질 샘플의 치수(stud). 시험 입력의 모양이며 게임플레이 수치가 아니다.
OVERLAP_CUBE_STUDS = 20.0  # 겹친 정육면체 둘의 한 변
OVERLAP_OFFSET_STUDS = (8.0, 5.0, 6.0)  # 둘째 정육면체를 첫째에서 비켜 놓는 양(x, y, z): 서로 파고들어 단면 고리가 교차한다
OVERLAP_FLOORS = 3


def _uv_for(bm) -> None:
    """build_sample_bmesh 와 같은 방식으로 경계 상자 기준 박스 투영 UV 를 준다."""
    bm.verts.ensure_lookup_table()
    origin = tuple(min(v.co[i] for v in bm.verts) for i in range(3))
    extent = tuple(max(v.co[i] for v in bm.verts) - origin[i] for i in range(3))
    _assign_uv(bm, extent, origin)


def build_open_box_bmesh(cfg: dict):
    """SampleBox 에서 바깥 벽 삼각형 하나를 지운 열린 메시(원본 열림 시험). 바깥 껍질에 구멍이 생기고 방 껍질은 그대로 막혀 있다."""
    bm = build_sample_bmesh(cfg, "Box")
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.normal_update()
    wall_faces = [face for face in bm.faces if face.material_index == _WALL_SLOT and abs(face.normal[2]) < 0.5]  # 바깥 껍질의 옆면(Blender 축 z 가 위)
    bmesh.ops.delete(bm, geom=[wall_faces[len(wall_faces) // 2]], context="FACES_ONLY")
    return bm


def build_overlap_bmesh(cfg: dict):
    """서로 파고든 닫힌 정육면체 둘(각각 막힌 다양체, 합쳐서는 껍질이 교차). 겹친 메시 시험."""
    scale = float(cfg["Scale"]["MetersPerStud"])
    size = OVERLAP_CUBE_STUDS
    dx, dy, dz = OVERLAP_OFFSET_STUDS
    bm = bmesh.new()
    _prism(bm, _rect(-size / 2, -size / 2, size / 2, size / 2), 0.0, size, scale, _WALL_SLOT, False)
    _prism(bm, _rect(-size / 2 + dx, -size / 2 + dz, size / 2 + dx, size / 2 + dz), dy, size + dy, scale, _WALL_SLOT, False)
    _uv_for(bm)
    return bm


def write_variant(cfg: dict, directory: str, name: str, kind: str) -> dict:
    """selftest 용 변형 샘플을 <directory>/<name>.glb·.json 으로 쓴다. kind = "open"(SampleBox 에서 바깥 벽 삼각형 하나 삭제) | "overlap"(겹친 정육면체 둘)."""
    if kind == "open":
        bm = build_open_box_bmesh(cfg)
        height, floors = float(cfg["Samples"]["Box"]["HeightStuds"]), int(cfg["Samples"]["Box"]["Floors"])
    else:
        bm = build_overlap_bmesh(cfg)
        height, floors = OVERLAP_CUBE_STUDS + OVERLAP_OFFSET_STUDS[1], OVERLAP_FLOORS
    os.makedirs(directory, exist_ok=True)
    glb_path = os.path.join(directory, name + ".glb")
    json_path = os.path.join(directory, name + ".json")
    reset_scene()
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(_make_material(WALL_MATERIAL))
    mesh.materials.append(_make_material(ROOM_MATERIAL))
    obj = bpy.data.objects.new(name, mesh)
    scene = bpy.context.scene
    scene.collection.objects.link(obj)
    for other in scene.objects:
        other.select_set(other is obj)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(filepath=glb_path, export_format="GLB", use_selection=True, export_yup=True, export_apply=False, export_materials="EXPORT")
    reset_scene()
    with open(json_path, "w", encoding="utf-8", newline="\n") as handle:
        json.dump({"HeightStuds": height, "Floors": floors}, handle)
        handle.write("\n")
    return {"Name": name, "GlbPath": glb_path, "JsonPath": json_path, "HeightStuds": height, "Floors": floors, "FloorsDerived": False}


def box_floor_plane_area(cfg: dict) -> float:
    """SampleBox 에서 층 경계 평면(방 안쪽을 지나는 y 평면)의 단면 면적 = 바깥 직사각형 - 안쪽 직사각형(벽 두께 기준 고리)."""
    box = cfg["Samples"]["Box"]
    wall = box["WallThickness"]
    return box["Width"] * box["Depth"] - (box["Width"] - 2 * wall) * (box["Depth"] - 2 * wall)


def box_x_plane_area(cfg: dict) -> float:
    """SampleBox 에서 안쪽 벽 사이를 지나는 x 평면의 단면 면적 = 세로 × 높이 - (안쪽 세로 × 방 높이 합)(구멍이 층마다 하나씩 있는 단면)."""
    box = cfg["Samples"]["Box"]
    wall, slab = box["WallThickness"], box["SlabThickness"]
    floor_height = box["HeightStuds"] / box["Floors"]
    rooms = (floor_height - 2 * slab) + (box["Floors"] - 1) * (floor_height - slab)
    return box["Depth"] * box["HeightStuds"] - (box["Depth"] - 2 * wall) * rooms


def box_slab_levels(cfg: dict) -> list:
    """SampleBox 에서 방 바닥(슬래브 윗면)이 정확히 놓이는 층 경계선 높이 목록(k × 층 높이, k = 1..Floors-1)."""
    box = cfg["Samples"]["Box"]
    floor_height = box["HeightStuds"] / box["Floors"]
    return [k * floor_height for k in range(1, box["Floors"])]
