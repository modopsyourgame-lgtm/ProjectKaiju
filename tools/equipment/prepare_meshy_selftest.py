"""포신 자르기(prepare_meshy.barrel_remnant) 자체 시험. 사용: lune run scripts/prepare_meshy --selftest

한 덩어리 메시 안에 '상자 포탑 + 앞으로 튀어나온 원기둥 포신'을 만들어 포신만 정확히 잘리는지,
점점 가늘어지는 모양(경계가 흐릿함)은 자르지 않고 '애매' 로 보고하는지, 포신이 없는 상자는 '없음' 인지 확인한다.
"""

import importlib.util
import json
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector

spec = importlib.util.spec_from_file_location("prepare_meshy", Path("tools/equipment/prepare_meshy.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)  # __name__ 이 prepare_meshy 라서 main() 은 돌지 않는다

settings = json.loads(Path("build/meshy-preparation.json").read_text(encoding="utf-8"))["Settings"]


def build(kind):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mesh = bpy.data.meshes.new(kind)
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix_scale(2.0, 2.0, 1.0))
    if kind == "barrel":
        # 앞(+Y)으로 길게 튀어나온 가는 원기둥(포탑과 이어지지 않은 별도 면들 — 같은 메시 안)
        bmesh.ops.create_cone(
            bm, cap_ends=True, segments=12, radius1=0.15, radius2=0.15, depth=2.0,
            matrix=Matrix_rotate_x_translate(2.0),
        )
    elif kind == "taper":
        # 포탑 앞면에서 점점 가늘어지는 원뿔(경계가 흐릿한 모양)
        bmesh.ops.create_cone(
            bm, cap_ends=True, segments=12, radius1=0.9, radius2=0.1, depth=2.5,
            matrix=Matrix_rotate_x_translate(2.25),
        )
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(kind, mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def Matrix_scale(x, y, z):
    from mathutils import Matrix

    return Matrix.Diagonal((x, y, z, 1.0))


def Matrix_rotate_x_translate(y):
    from mathutils import Matrix

    # 원뿔의 축(Z)을 앞(+Y)으로 눕히고 y 위치로 옮긴다
    return Matrix.Translation(Vector((0.0, y, 0.0))) @ Matrix.Rotation(-1.5707963267948966, 4, "X")


def run(kind):
    obj = build(kind)
    points = [v.co for v in obj.data.vertices]
    low = Vector(min(p[i] for p in points) for i in range(3))
    high = Vector(max(p[i] for p in points) for i in range(3))
    before = len(obj.data.vertices), len(obj.data.polygons)
    moved, status = module.barrel_remnant(obj, {p.index for p in obj.data.polygons}, low, high, settings)
    after = len(obj.data.vertices), len(obj.data.polygons)
    assert before == after, f"{kind}: 자르기만 해야 한다(정점·면 수가 달라짐 {before} -> {after})"
    return obj, moved, status


# 1) 포신이 같이 들어 있는 포탑: 포신 원기둥 면만 잘린다
obj, moved, status = run("barrel")
cylinder_faces = {p.index for p in obj.data.polygons if p.center.y > 1.05}
assert status.startswith("잘라냄"), f"barrel: 잘라야 한다 -> {status}"
assert moved == cylinder_faces, f"barrel: 포신 면만 잘려야 한다 (잘림 {len(moved)}, 포신 {len(cylinder_faces)})"
turret_faces = {p.index for p in obj.data.polygons} - moved
assert all(abs(obj.data.polygons[i].center.y) <= 1.05 for i in turret_faces), "barrel: 포탑 쪽 면이 남아야 한다"
print("barrel", status)

# 2) 경계가 흐릿한 원뿔: 자르지 않고 보고한다
obj, moved, status = run("taper")
assert not moved and (status.startswith("애매") or status == "없음"), f"taper: 자르면 안 된다 -> {status} {len(moved)}"
print("taper", status)

# 3) 포신이 없는 상자: 아무것도 자르지 않는다
obj, moved, status = run("plain")
assert not moved and status == "없음", f"plain: {status}"
print("plain", status)
print("SELFTEST OK")
