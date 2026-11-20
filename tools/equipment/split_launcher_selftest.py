"""split_launcher 자체 시험. 사용: lune run scripts/split_barrel --selftest-launcher

차체(상자) 위에 얹은 발사 레일(얇고 긴 판)을 한 메시로 만들어 (1) 레일 면만 Launcher 로 잘리고 (2) 정점·면이 새로 생기지 않으며 (3) GLB 에 Body·Launcher 두 메시가 들고
(4) 구역에 면이 없으면 '없음', 면 비율이 허용 밖이면 '애매' 로 자르지 않는지 확인한다.
"""

import importlib.util
import json
import struct
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

spec = importlib.util.spec_from_file_location("split_launcher", Path("tools/equipment/split_launcher.py"))
split = importlib.util.module_from_spec(spec)
spec.loader.exec_module(split)

work = Path("build/split-launcher-selftest").resolve()
(work / "prepared").mkdir(parents=True, exist_ok=True)
out_dir = work / "reupload"
out_dir.mkdir(exist_ok=True)
limits = {"MinFraction": 0.05, "MaxFraction": 0.3, "MaxSeamFraction": 0.2}


def make_glb(name, rail):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mesh = bpy.data.meshes.new(name)
    bm = bmesh.new()
    for i in range(6):  # 차체: 잘게 나뉜 상자(면이 많아야 비율을 잰다)
        bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Translation(Vector((0.0, -1.5 + i * 0.6, 0.0))) @ Matrix.Diagonal((2.0, 0.6, 1.0, 1.0)))
    if rail:  # 높이 +1.2 에 앞뒤로 긴 얇은 레일(차체와 떨어져 있어 경계 걸침 없음)
        bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Translation(Vector((0.0, -0.5, 1.2))) @ Matrix.Diagonal((0.3, 2.5, 0.15, 1.0)))
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=str(work / "prepared" / f"{name}.glb"), export_format="GLB", export_yup=True, use_selection=True)


make_glb("Eq_Test_rail", True)
make_glb("Eq_Test_plain", False)
zone = dict(limits, H0=0.8, Slope=0.0, FMax=1.0)
result = split.run_target("Eq_Test_rail", zone, out_dir, work / "prepared")
assert result["Status"].startswith("잘라냄"), result
launcher, body = result["Pieces"]["Launcher"], result["Pieces"]["Body"]
assert launcher["Triangles"] + body["Triangles"] == result["Triangles"] and launcher["Triangles"] == 12, result
assert launcher["Size"][2] > launcher["Size"][0] * 5, f"발사관은 앞뒤(부품 Z)로 길어야 함: {launcher}"
data = (out_dir / "Eq_Test_rail.glb").read_bytes()
doc = json.loads(data[20 : 20 + struct.unpack("<I", data[12:16])[0]])
assert sorted(m["name"] for m in doc["meshes"]) == ["Body", "Launcher"], doc["meshes"]
print("rail", result["Status"])
# 구역에 면이 없으면 '없음', 구역이 너무 크면(차체 전부) '애매'
none = split.run_target("Eq_Test_rail", dict(zone, H0=5.0), out_dir, work / "prepared")
assert "Pieces" not in none and none["Status"].startswith("없음"), none
wide = split.run_target("Eq_Test_rail", dict(zone, H0=-5.0), out_dir, work / "prepared")
assert "Pieces" not in wide and wide["Status"].startswith("애매"), wide
plain = split.run_target("Eq_Test_plain", zone, out_dir, work / "prepared")
assert "Pieces" not in plain, plain
missing = split.run_target("Eq_Test_none", zone, out_dir, work / "prepared")
assert missing["Status"] == "준비 GLB 없음", missing
print("SELFTEST OK")
