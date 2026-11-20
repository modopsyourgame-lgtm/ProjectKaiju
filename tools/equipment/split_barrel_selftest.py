"""split_barrel 자체 시험. 사용: lune run scripts/split_barrel --selftest

가짜 OBJ(상자 포탑 + 가는 원기둥 포신을 한 메시로)를 build/split-selftest/obj/ 에 만들어 split_barrel.run_target 을 돌린다.
확인: (1) 포신이 앞 -Z 인 경우와 +Z 인 경우 모두 Barrel 면만 잘리고 Barrel 오프셋이 앞쪽으로 나온다 (2) 삼각형 합이 같다(자르기만)
      (3) GLB 가 만들어지고 두 메시(Turret, Barrel)가 든다 (4) 포신 없는 상자는 '없음' 으로 자르지 않는다 (5) 앞 방향이 축에 안 맞으면 자르지 않는다.
"""

import importlib.util
import json
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

spec = importlib.util.spec_from_file_location("split_barrel", Path("tools/equipment/split_barrel.py"))
split = importlib.util.module_from_spec(spec)
spec.loader.exec_module(split)
module = split.load_prepare()
settings = json.loads(Path("build/split-barrel.json").read_text(encoding="utf-8"))["Settings"]

work = Path("build/split-selftest").resolve()
(work / "obj").mkdir(parents=True, exist_ok=True)
split.ROOT = work
out_dir = work / "reupload"
out_dir.mkdir(exist_ok=True)


def write_obj(name, barrel_sign):
    """Blender 좌표에서 포탑 상자(폭 2, 앞뒤 2, 높이 1) + 포신(앞뒤로 길이 2.5, 반지름 0.15). barrel_sign=+1 이면 포신이 Blender +Y(= Roblox -Z)."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mesh = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Diagonal((2.0, 2.0, 1.0, 1.0)))
    if barrel_sign:
        bmesh.ops.create_cone(
            bm, cap_ends=True, segments=12, radius1=0.15, radius2=0.15, depth=2.5,
            matrix=Matrix.Translation(Vector((0.0, barrel_sign * 2.25, 0.2))) @ Matrix.Rotation(-1.5707963267948966, 4, "X"),
        )
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.wm.obj_export(filepath=str(work / "obj" / f"{name}.obj"), forward_axis="NEGATIVE_Z", up_axis="Y", export_selected_objects=True)


write_obj("Eq_Test_p001", +1)  # 포신이 Roblox -Z(앞)
write_obj("Eq_Test_p002", -1)  # 포신이 Roblox +Z
write_obj("Eq_Test_p003", 0)  # 포신 없음
write_obj("Eq_Test_p004", +1)  # 앞 방향이 축에 안 맞는 경우

front = split.run_target(module, {"Model": "Eq_Test", "PartId": "p001", "Forward": [0, 0, -1], "Size": [2.0, 1.0, 4.5]}, settings, out_dir)
assert front["Status"].startswith("잘라냄"), front
barrel, turret = front["Pieces"]["Barrel"], front["Pieces"]["Turret"]
assert barrel["Offset"][2] < -0.5 and abs(barrel["Offset"][0]) < 0.05, f"포신 오프셋이 앞(-Z)이어야 함: {barrel}"
assert barrel["Size"][2] > 2.0 and barrel["Size"][0] < 0.4, f"포신이 앞뒤로 길고 가늘어야 함: {barrel}"
assert turret["Size"][0] > 1.9, f"포탑은 상자 폭이 남아야 함: {turret}"
assert barrel["Triangles"] + turret["Triangles"] == front["Triangles"]
assert (out_dir / "Eq_Test_p001.glb").is_file()
print("front", front["Status"], barrel["Offset"])

back = split.run_target(module, {"Model": "Eq_Test", "PartId": "p002", "Forward": [0, 0, 1]}, settings, out_dir)
assert back["Status"].startswith("잘라냄"), back
assert back["Pieces"]["Barrel"]["Offset"][2] > 0.5, f"앞이 +Z 인 부품은 포신 오프셋이 +Z: {back['Pieces']['Barrel']}"
print("back", back["Status"], back["Pieces"]["Barrel"]["Offset"])

# 앞 방향을 틀리게(-Z 인데 +Z 로) 주면 포신이 '뒤'에 있어 앞쪽 가는 부분이 없다 → 자르지 않는다
wrong = split.run_target(module, {"Model": "Eq_Test", "PartId": "p001", "Forward": [0, 0, 1]}, settings, out_dir)
assert "Pieces" not in wrong, f"앞 방향이 반대면 자르면 안 된다: {wrong}"
print("wrong-forward", wrong["Status"])

none = split.run_target(module, {"Model": "Eq_Test", "PartId": "p003", "Forward": [0, 0, -1]}, settings, out_dir)
assert "Pieces" not in none and none["Status"] == "없음", none
print("none", none["Status"])

skew = split.run_target(module, {"Model": "Eq_Test", "PartId": "p004", "Forward": [0.7, 0, -0.7]}, settings, out_dir)
assert "Pieces" not in skew and "축" in skew["Status"], skew
print("skew", skew["Status"])

# OBJ 크기가 부품 크기와 다르면(회전·배율이 달라짐) 자르지 않는다
bad = split.run_target(module, {"Model": "Eq_Test", "PartId": "p001", "Forward": [0, 0, -1], "Size": [4.5, 1.0, 2.0]}, settings, out_dir)
assert "Pieces" not in bad and "크기" in bad["Status"], bad
print("bad-size", bad["Status"][:30])

missing = split.run_target(module, {"Model": "Eq_Test", "PartId": "p099", "Forward": [0, 0, -1]}, settings, out_dir)
assert missing["Status"] == "OBJ 없음", missing
print("SELFTEST OK")
