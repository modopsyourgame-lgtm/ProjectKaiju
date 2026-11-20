"""통짜 메시 발사 차량에서 발사관(레일·발사관 묶음)을 차체에서 잘라 두 메시(Body, Launcher)로 나눈다(D-391 후속).

사용: lune run scripts/split_barrel --launcher
입력: assets_raw/meshy/prepared/<모델ID>.glb  (원본에서 준비한 GLB — 등록된 외형과 같은 좌표)
출력: assets_raw/meshy/reupload/<모델ID>.glb  (Body·Launcher 두 메시가 든 GLB 하나 — Studio 에 올릴 파일)
      assets_raw/meshy/reupload/launcher_report.json  (조각별 삼각형 수·크기·위치, 잘린 면 비율, 자른 결과 또는 '애매' 사유)

자르기만 한다: 면 중심이 "발사관 구역"(앞뒤 비율 f <= FMax 이고 높이 비율 h >= H0 + Slope * f 인 경사 평면 위)에 있으면 Launcher, 아니면 Body.
정점·면은 새로 만들거나 옮기지 않는다. 구역은 Config.EquipmentMeshyPreparation.LauncherSplit 이 모델별로 정한다.
애매하면 자르지 않고 보고한다: 발사관 면 비율이 [MinFraction, MaxFraction] 밖이거나, 경계를 가로지르는 면(양쪽에 정점이 있는 면)이 발사관 면의 MaxSeamFraction 을 넘는 경우.
"""

import json
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

ROOT = Path("assets_raw/meshy").resolve()


def region_of(face_center, low, high, zone):
    f = (face_center.y - low.y) / (high.y - low.y)
    h = (face_center.z - low.z) / (high.z - low.z)
    return f <= zone["FMax"] and h >= zone["H0"] + zone["Slope"] * f


def classify(obj, zone):
    """(발사관 면 번호 집합, 상태). 상태가 '잘라냄' 으로 시작하지 않으면 자르지 않는다."""
    mesh = obj.data
    points = [v.co for v in mesh.vertices]
    low = Vector(min(p[i] for p in points) for i in range(3))
    high = Vector(max(p[i] for p in points) for i in range(3))
    inside = {p.index for p in mesh.polygons if region_of(p.center, low, high, zone)}
    total = len(mesh.polygons)
    if not inside:
        return set(), "없음: 발사관 구역에 면이 없음"
    fraction = len(inside) / total
    if fraction < zone["MinFraction"] or fraction > zone["MaxFraction"]:
        return set(), f"애매: 발사관 면 비율 {fraction:.1%} 가 허용 범위 [{zone['MinFraction']:.0%}, {zone['MaxFraction']:.0%}] 밖"
    # 경계를 가로지르는 면: 정점 중 일부만 구역 안에 있다(면 중심 기준으로 나누므로 이 면들이 잘린 자리가 된다)
    seam = 0
    for p in mesh.polygons:
        flags = {region_of(mesh.vertices[v].co, low, high, zone) for v in p.vertices}
        if len(flags) > 1:
            seam += 1
    seam_ratio = seam / max(len(inside), 1)
    if seam_ratio > zone["MaxSeamFraction"]:
        return set(), f"애매: 경계를 가로지르는 면이 발사관 면의 {seam_ratio:.1%} (허용 {zone['MaxSeamFraction']:.0%})"
    return inside, f"잘라냄: 발사관 면 {len(inside)}개({fraction:.1%}), 경계를 가로지르는 면 {seam}개({seam_ratio:.1%})"


def piece(source, name, faces):
    region = bmesh.new()
    region.from_mesh(source.data)
    bmesh.ops.delete(region, geom=[f for f in region.faces if f.index not in faces], context="FACES")
    mesh = bpy.data.meshes.new(name)
    for material in source.data.materials:
        mesh.materials.append(material)
    region.to_mesh(mesh)
    region.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def triangles(obj):
    return sum(len(p.vertices) - 2 for p in obj.data.polygons)


def bounds(obj):
    pts = [v.co for v in obj.data.vertices]
    return Vector(min(p[i] for p in pts) for i in range(3)), Vector(max(p[i] for p in pts) for i in range(3))


def to_part(v):
    """Blender 좌표 → Roblox 부품 좌표. glTF = (x, z, -y), Studio 가 GLB 를 180도(Y) 돌려 가져오므로 부품 좌표 = (-x, z, y)."""
    return [-v.x, v.z, v.y]


def run_target(name, zone, out_dir, source_dir=None):
    path = (source_dir or ROOT / "prepared") / f"{name}.glb"
    if not path.is_file():
        return {"Status": "준비 GLB 없음", "Path": str(path)}
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(path))
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    if len(meshes) != 1:
        return {"Status": f"메시가 {len(meshes)}개(통짜 1개여야 함)"}
    source = meshes[0]
    source.data.transform(source.matrix_world)
    source.matrix_world = Matrix.Identity(4)
    source.data.update()
    inside, status = classify(source, zone)
    low, high = bounds(source)
    center = (low + high) / 2
    result = {
        "Status": status,
        "Triangles": triangles(source),
        "Center": to_part(center),
        "Size": [abs(a) for a in (high.x - low.x, high.z - low.z, high.y - low.y)],
    }
    if not inside:
        return result
    everything = {p.index for p in source.data.polygons}
    made = {"Body": piece(source, "Body", everything - inside), "Launcher": piece(source, "Launcher", inside)}
    bpy.data.objects.remove(source, do_unlink=True)
    result["Pieces"] = {}
    for key, obj in made.items():
        lo, hi = bounds(obj)
        c = (lo + hi) / 2
        result["Pieces"][key] = {
            "Triangles": triangles(obj),
            "Offset": [a - b for a, b in zip(to_part(c), result["Center"])],
            "Size": [abs(a) for a in (hi.x - lo.x, hi.z - lo.z, hi.y - lo.y)],
        }
    assert sum(p["Triangles"] for p in result["Pieces"].values()) == result["Triangles"], f"{name}: 삼각형 수가 달라짐"
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=str(out_dir / f"{name}.glb"), export_format="GLB", export_yup=True, use_selection=True)
    result["Glb"] = f"{name}.glb"
    return result


def main():
    config = json.loads(Path("build/split-launcher.json").read_text(encoding="utf-8"))
    out_dir = ROOT / "reupload"
    out_dir.mkdir(parents=True, exist_ok=True)
    report = {}
    for name, zone in sorted(config["Zones"].items()):
        report[name] = run_target(name, zone, out_dir)
        print(name, report[name]["Status"], flush=True)
    (out_dir / "launcher_report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")


if __name__ == "__main__":
    main()
