"""포탑과 포신이 한 메시로 붙은 부품을 Studio 에서 내려받은 OBJ 로 잘라 두 조각(Turret, Barrel)으로 만든다(D-389).

사용: lune run scripts/split_barrel            (Blender 가 이 파일을 돌린다)
입력: assets_raw/meshy/obj/<모델ID>_<부품ID>.obj  (예: Eq_Apc_09_p006.obj — Studio "Export Selection" 으로 내려받은 것)
      build/split-barrel.json  (scripts/split_barrel.luau 가 만든다: 대상 모델·부품과 부품 기준 앞 방향, 포신 자르기 설정)
출력: assets_raw/meshy/reupload/<모델ID>_<부품ID>.glb  (Turret·Barrel 두 메시가 든 GLB 하나 — Studio 에 올릴 파일)
      assets_raw/meshy/reupload/split_report.json  (조각별 삼각형 수·크기·위치, 자른 결과 또는 '애매'·'없음' 사유)

자르기만 한다: prepare_meshy.barrel_remnant 가 앞뒤 구간별 단면 폭·높이로 '앞으로 길게 튀어나온 가는 부분'을 찾고 포탑 앞면 위치에서 면 묶음을 둘로 나눈다.
정점·면은 새로 만들거나 옮기지 않는다. 경계가 흐리면 자르지 않고 '애매' 로 보고한다.
"""

import importlib.util
import json
import math
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

ROOT = Path("assets_raw/meshy").resolve()


def load_prepare():
    spec = importlib.util.spec_from_file_location("prepare_meshy", Path("tools/equipment/prepare_meshy.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)  # __name__ 이 prepare_meshy 라서 main() 은 돌지 않는다
    return module


def to_roblox(v):
    """Blender(Z 위, OBJ 가져오기 앞 -Z → +Y) 좌표를 Roblox 부품 좌표로: (x, y, z) = (xb, zb, -yb)."""
    return [v.x, v.z, -v.y]


def bounds(mesh, faces):
    points = [mesh.vertices[i].co for f in faces for i in mesh.polygons[f].vertices]
    low = Vector(min(p[i] for p in points) for i in range(3))
    high = Vector(max(p[i] for p in points) for i in range(3))
    return low, high


def forward_rotation(forward):
    """부품 좌표의 앞 방향(Roblox 단위벡터 [x,y,z])을 Blender +Y 로 돌리는 회전. 축에 맞지 않으면 None."""
    fb = Vector((forward[0], -forward[2], forward[1]))  # Roblox → Blender
    for axis, angle in ((Vector((0, 1, 0)), 0.0), (Vector((0, -1, 0)), math.pi), (Vector((1, 0, 0)), math.pi / 2), (Vector((-1, 0, 0)), -math.pi / 2)):
        if fb.dot(axis) > 0.99:
            return Matrix.Rotation(angle, 4, "Z")
    return None


def make_piece(source, name, faces, material_slots):
    """원본 메시에서 faces(면 번호 집합)만 남긴 새 객체. 정점·면은 그대로 복사한다."""
    import bmesh

    region = bmesh.new()
    region.from_mesh(source.data)
    bmesh.ops.delete(region, geom=[f for f in region.faces if f.index not in faces], context="FACES")
    mesh = bpy.data.meshes.new(name)
    for material in material_slots:
        mesh.materials.append(material)
    region.to_mesh(mesh)
    region.free()
    piece = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(piece)
    return piece


def triangles(obj):
    return sum(len(p.vertices) - 2 for p in obj.data.polygons)


def run_target(module, target, settings, out_dir):
    """대상 하나를 처리해 보고 한 줄(dict)을 돌려준다."""
    obj_path = ROOT / "obj" / f"{target['Model']}_{target['PartId']}.obj"
    key = f"{target['Model']}_{target['PartId']}"
    if not obj_path.is_file():
        return {"Status": "OBJ 없음", "Path": str(obj_path)}
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.wm.obj_import(filepath=str(obj_path), forward_axis="NEGATIVE_Z", up_axis="Y")
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    if len(meshes) != 1:
        return {"Status": f"메시가 {len(meshes)}개(1개여야 함)"}
    source = meshes[0]
    # Blender 5 의 OBJ 가져오기는 축 변환을 객체 회전에 넣는다. 정점에 적용해 (x, -z, y) 좌표로 만든다.
    source.data.transform(source.matrix_world)
    source.matrix_world = Matrix.Identity(4)
    source.data.update()
    rotation = forward_rotation(target["Forward"])
    if rotation is None:
        return {"Status": "앞 방향이 부품 축에 맞지 않음(자르지 않음)", "Forward": target["Forward"]}
    # 앞이 +Y 인 작업 사본으로 포신을 찾고, 자르는 건 원본(부품 좌표) 메시에서 같은 면 번호로 한다
    work = source.copy()
    work.data = source.data.copy()
    work.data.transform(rotation)
    face_ids = {p.index for p in work.data.polygons}
    points = [v.co for v in work.data.vertices]
    low = Vector(min(p[i] for p in points) for i in range(3))
    high = Vector(max(p[i] for p in points) for i in range(3))
    moved, status = module.barrel_remnant(work, face_ids, low, high, settings)
    whole_low, whole_high = bounds(source.data, face_ids)
    center = (whole_low + whole_high) / 2
    result = {"Status": status, "Triangles": triangles(source), "Center": to_roblox(center), "Size": to_roblox(whole_high - whole_low)}
    result["Size"] = [abs(v) for v in result["Size"]]
    expected = target.get("Size")
    if expected:
        # OBJ 가 부품 좌표·배율로 내려왔는지 확인(회전·배율이 다르면 앞 방향·위치가 틀어지므로 자르지 않는다)
        tolerance = settings.get("BarrelSplitSizeTolerance", 0.05)
        for axis in range(3):
            if abs(result["Size"][axis] - expected[axis]) > tolerance * max(result["Size"][axis], expected[axis], 1e-6):
                result["Status"] = f"OBJ 크기·축이 부품과 다름(부품 {expected}, OBJ {result['Size']}) — 부품 방향을 0,0,0 으로 두고 다시 내보내세요"
                return result
    if not moved:
        return result
    pieces = {"Barrel": set(moved), "Turret": face_ids - set(moved)}
    slots = list(source.data.materials)
    made = {}
    for name, faces in pieces.items():
        made[name] = make_piece(source, name, faces, slots)
    bpy.data.objects.remove(work, do_unlink=True)
    bpy.data.objects.remove(source, do_unlink=True)
    result["Pieces"] = {}
    for name, piece in made.items():
        lo, hi = bounds(piece.data, {p.index for p in piece.data.polygons})
        c = (lo + hi) / 2
        offset = [a - b for a, b in zip(to_roblox(c), result["Center"])]
        result["Pieces"][name] = {
            "Triangles": triangles(piece),
            "Offset": offset,
            "Size": [abs(v) for v in to_roblox(hi - lo)],
        }
    assert sum(p["Triangles"] for p in result["Pieces"].values()) == result["Triangles"], f"{key}: 삼각형 수가 달라짐"
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=str(out_dir / f"{key}.glb"), export_format="GLB", export_yup=True, use_selection=True)
    result["Glb"] = f"{key}.glb"
    return result


def main():
    config = json.loads(Path("build/split-barrel.json").read_text(encoding="utf-8"))
    module = load_prepare()
    out_dir = ROOT / "reupload"
    out_dir.mkdir(parents=True, exist_ok=True)
    report = {}
    for target in config["Targets"]:
        key = f"{target['Model']}_{target['PartId']}"
        report[key] = run_target(module, target, config["Settings"], out_dir)
        print(key, report[key]["Status"], flush=True)
    (out_dir / "split_report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")


if __name__ == "__main__":
    main()
