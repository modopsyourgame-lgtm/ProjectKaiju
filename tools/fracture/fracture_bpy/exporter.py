"""FBX 내보내기·왕복 검사·출력 파일 쓰기(bpy 전용). 계약: docs/stages/stage-9b.md §3.5~§3.6.

FBX: 개체 이름 = manifest 조각 이름, 개체 원점 = 건물 로컬 원점(정점이 건물 로컬 좌표), 파일 안 좌표 숫자 = stud(Config.Output.Fbx: axis_forward·axis_up·global_scale), 메시만·선택한 개체만·재질 포함·삼각형.
좌표 단위: Blender FBX 내보내기는 apply_unit_scale = False + FBX_SCALE_NONE 이면 숫자에 100 을 곱해 쓴다(FBX 기본 단위 cm, UnitScaleFactor = 1). 그대로 두면 숫자가 stud 의 100 배가 되므로 global_scale 에 1/100 을 곱해 파일 안 숫자가 stud 가 되게 한다(Config GlobalScale = 1 이면 숫자 = stud). 왕복 검사는 파일의 UnitScaleFactor 를 상쇄해 숫자를 있는 그대로 읽는다.
텍스처: 원본 GLB 의 이미지는 '포장(packed) 이미지'(디스크 파일·확장자 없음)라 path_mode = COPY 만으로는 FBX 에 담기지 않는다. 확장자가 붙은 이름을 정해 주고 embed_textures = True 로 FBX 안에 넣은 뒤, 내보낸 FBX 를 읽어 텍스처 내용이 실제로 들어 있는지 확인한다(없으면 RuntimeError → 건물 Error).
bake_space_transform = True: 축 변환(Z 위 → Y 위)을 개체 회전이 아니라 정점에 구워 넣어 FBX 의 개체 변환이 단위(회전 0)가 되게 한다(Roblox 가 노드 회전을 따로 해석하지 않아도 조각이 제 위치에 선다).
왕복 검사: 내보낸 FBX 를 다시 임포트해 개체 수·이름 = manifest, 월드 경계 상자의 중심·크기가 manifest Center·Size 와 Checks.CenterTolerance 이내인지 확인한다.
"""
from __future__ import annotations

import json
import os
import shutil

import bpy
from fracture_core.manifest import dumps_manifest
from fracture_core.report import render_markdown

from .scene import to_manifest

FBX_UNITS_PER_BLENDER_UNIT = 100.0  # Blender FBX 내보내기(FBX_SCALE_NONE, apply_unit_scale = False)가 숫자에 곱하는 값 — FBX 기본 단위가 cm 라서(형식 상수, 게임플레이 수치가 아니다)
_IMAGE_EXTENSIONS = {"PNG": ".png", "JPEG": ".jpg", "JPEG2000": ".jp2", "BMP": ".bmp", "TARGA": ".tga", "TARGA_RAW": ".tga", "TIFF": ".tif", "WEBP": ".webp", "OPEN_EXR": ".exr", "HDR": ".hdr"}
_TEXTURE_DIR = "textures"


def link_objects(meshes: list) -> list:
    """Mesh 데이터들을 같은 이름의 개체로 만들어 현재 장면에 연결한다(개체 위치 = 0)."""
    scene = bpy.context.scene
    objects = []
    for mesh in meshes:
        obj = bpy.data.objects.new(mesh.name, mesh)
        scene.collection.objects.link(obj)
        objects.append(obj)
    return objects


def remove_objects(objects: list, remove_meshes: bool = True) -> None:
    for obj in list(objects):
        mesh = obj.data if obj.type == "MESH" else None
        bpy.data.objects.remove(obj, do_unlink=True)
        if remove_meshes and mesh is not None and mesh.users == 0:
            bpy.data.meshes.remove(mesh)


def _material_images(objects: list) -> list:
    """개체들의 재질 노드 트리에서 쓰이는(출력이 연결된) 이미지 텍스처의 이미지들(중복 없이)."""
    images: list = []
    for obj in objects:
        if obj.type != "MESH":
            continue
        for slot in obj.material_slots:
            tree = slot.material.node_tree if slot.material is not None else None
            if tree is None:
                continue
            for node in tree.nodes:
                image = getattr(node, "image", None)
                if node.bl_idname == "ShaderNodeTexImage" and image is not None and any(output.is_linked for output in node.outputs):
                    if not any(image is known for known in images):
                        images.append(image)
    return images


def prepare_images(objects: list) -> list:
    """FBX 에 담을 이미지마다 확장자가 붙은 파일 이름을 정해 준다(포장 이미지는 파일 경로가 비어 있어 확장자 없는 이름이 FBX 에 박힌다). 이미지 목록을 돌려준다."""
    images = _material_images(objects)
    used: set = set()
    for image in images:
        if image.size[0] == 0 or image.size[1] == 0:
            raise RuntimeError(f"텍스처 이미지 '{image.name}' 에 픽셀 데이터가 없다")
        if image.packed_file is None and image.filepath:
            continue  # 디스크 파일이 있는 이미지는 그 경로 그대로 둔다(내보낼 때 파일 내용을 읽어 넣는다)
        extension = _IMAGE_EXTENSIONS.get(image.file_format, ".png")
        stem = bpy.path.clean_name(os.path.splitext(image.name)[0]) or "texture"
        candidate = stem
        number = 1
        while candidate.lower() in used:
            number += 1
            candidate = f"{stem}_{number}"
        used.add(candidate.lower())
        image.filepath_raw = f"//{_TEXTURE_DIR}/{candidate}{extension}"
    return images


def export_fbx(objects: list, path: str, cfg: dict) -> None:
    """objects(현재 장면의 메시 개체들)만 선택해 FBX 로 내보낸다. 재질의 이미지는 FBX 안에 넣고, 내보낸 뒤 실제로 들어갔는지 확인한다."""
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    scene = bpy.context.scene
    for other in scene.objects:
        other.select_set(other in objects)
    bpy.context.view_layer.objects.active = objects[0]
    fbx = cfg["Output"]["Fbx"]
    images = prepare_images(objects)
    result = bpy.ops.export_scene.fbx(
        filepath=path,
        use_selection=True,
        object_types={"MESH"},
        axis_forward=str(fbx["AxisForward"]),
        axis_up=str(fbx["AxisUp"]),
        global_scale=float(fbx["GlobalScale"]) / FBX_UNITS_PER_BLENDER_UNIT,  # 파일 안 숫자 = stud × GlobalScale (머리말 참고)
        apply_unit_scale=False,
        apply_scale_options="FBX_SCALE_NONE",
        use_space_transform=True,
        bake_space_transform=True,
        use_mesh_modifiers=False,
        use_triangles=True,
        mesh_smooth_type="OFF",
        add_leaf_bones=False,
        bake_anim=False,
        use_custom_props=False,
        path_mode="COPY",
        embed_textures=True,
    )
    if "FINISHED" not in result or not os.path.isfile(path):
        raise RuntimeError("FBX 내보내기가 끝나지 않았다")
    problems = check_fbx_textures(read_fbx_facts(path), len(images))
    if problems:
        raise RuntimeError("FBX 에 텍스처가 제대로 담기지 않았다: " + "; ".join(problems))


def _fbx_parser():
    """Blender 에 들어 있는 FBX 바이너리 파서 모듈(없으면 None)."""
    try:
        from io_scene_fbx import parse_fbx  # type: ignore[import-not-found]

        return parse_fbx
    except ImportError:
        return None


def _children(elem, name: bytes) -> list:
    return [child for child in elem.elems if child.id == name]


def read_fbx_facts(path: str):
    """FBX 파일을 직접 읽어 { UnitScaleFactor, MaxAbsVertex, Videos: [{ Filename, ContentBytes }] } 를 돌려준다(파서를 못 쓰면 None)."""
    parser = _fbx_parser()
    if parser is None:
        return None
    root, _version = parser.parse(path)
    unit_scale = 1.0
    for settings in _children(root, b"GlobalSettings"):
        for props in _children(settings, b"Properties70"):
            for prop in _children(props, b"P"):
                if prop.props and prop.props[0] == b"UnitScaleFactor":
                    unit_scale = float(prop.props[4])
    max_abs = 0.0
    videos: list = []
    for objects in _children(root, b"Objects"):
        for geometry in _children(objects, b"Geometry"):
            for vertices in _children(geometry, b"Vertices"):
                values = vertices.props[0]
                if len(values) > 0:
                    max_abs = max(max_abs, max(abs(value) for value in values))
        for video in _children(objects, b"Video"):
            content = _children(video, b"Content")
            size = len(content[0].props[0]) if content and content[0].props else 0
            filename = _children(video, b"Filename")
            name = filename[0].props[0] if filename and filename[0].props else ""
            if isinstance(name, bytes):
                name = name.decode("utf-8", "replace")
            videos.append({"Filename": str(name), "ContentBytes": size})
    return {"UnitScaleFactor": unit_scale, "MaxAbsVertex": max_abs, "Videos": videos}


def check_fbx_textures(facts, expected_images: int) -> list:
    """FBX 의 텍스처 노드(Video)마다 내용이 들어 있고 확장자가 있는 이름이며, 쓰인 이미지 수만큼 있는지 확인한다. 문제 문구 목록(없으면 빈 목록). 파서를 못 쓰면(facts = None) 확인을 건너뛴다."""
    if facts is None:
        return []
    problems: list = []
    videos = facts["Videos"]
    if len(videos) < expected_images:
        problems.append(f"재질이 쓰는 이미지 {expected_images}개 중 FBX 에는 {len(videos)}개만 있다")
    for video in videos:
        name = os.path.basename(video["Filename"].replace("\\", "/"))
        if video["ContentBytes"] <= 0:
            problems.append(f"텍스처 '{name}' 의 내용이 FBX 에 없다")
        if not os.path.splitext(name)[1]:
            problems.append(f"텍스처 '{name}' 에 확장자가 없다")
    return problems


def import_fbx_boxes(path: str) -> dict:
    """FBX 를 다시 임포트해 { 개체 이름: (manifest 축 min, max, 삼각형 수, 재질 이름 목록) } 를 돌려준다. 임포트한 개체·메시·재질은 지운다."""
    before_objects = set(bpy.data.objects.keys())
    before_materials = set(bpy.data.materials.keys())
    before_images = set(bpy.data.images.keys())
    # FBX 안의 숫자 = stud 이므로 숫자를 있는 그대로 읽는다: 장면 단위 배율(MetersPerStud)은 1 로 두고(끝나면 되돌린다), 임포터가 파일의 UnitScaleFactor 로
    # 곱하는 배율은 global_scale 로 상쇄한다(임포터 배율 = global_scale × UnitScaleFactor / (100 × scale_length)). 그래서 파일 안 숫자가 stud 가 아니면 왕복 검사가 실패한다.
    facts = read_fbx_facts(path)
    unit_scale = float(facts["UnitScaleFactor"]) if facts is not None and facts["UnitScaleFactor"] > 0 else 1.0
    import_scale = FBX_UNITS_PER_BLENDER_UNIT / unit_scale
    fbm_dir = os.path.splitext(path)[0] + ".fbm"  # 임포터가 내장 텍스처를 풀어 놓는 폴더(이 검사가 만든 것이면 지운다)
    had_fbm = os.path.isdir(fbm_dir)
    units = bpy.context.scene.unit_settings
    previous_scale = units.scale_length
    units.scale_length = 1.0
    try:
        importer = getattr(bpy.ops.import_scene, "fbx", None)
        if importer is not None:
            importer(filepath=path, global_scale=import_scale)
        else:  # Blender 5.x 이후 파이썬 임포터가 빠지면 새 임포터(wm.fbx_import)로 읽는다(5.3 에는 둘 다 있어 이 경로는 아직 시험되지 않았다)
            bpy.ops.wm.fbx_import(filepath=path, global_scale=import_scale)
    finally:
        units.scale_length = previous_scale
        if not had_fbm:
            shutil.rmtree(fbm_dir, ignore_errors=True)
    imported = [obj for obj in bpy.data.objects if obj.name not in before_objects]
    boxes: dict = {}
    for obj in imported:
        if obj.type != "MESH":
            continue
        matrix = obj.matrix_world
        points = [to_manifest(matrix @ vert.co) for vert in obj.data.vertices]
        if not points:
            continue
        mn = [min(p[axis] for p in points) for axis in range(3)]
        mx = [max(p[axis] for p in points) for axis in range(3)]
        mesh = obj.data
        triangles = sum(len(poly.vertices) - 2 for poly in mesh.polygons)
        boxes[obj.name] = (mn, mx, triangles, [slot.material.name for slot in obj.material_slots if slot.material is not None])
    remove_objects(imported)
    for material in list(bpy.data.materials):
        if material.name not in before_materials:
            bpy.data.materials.remove(material)
    for image in list(bpy.data.images):
        if image.name not in before_images and image.type != "RENDER_RESULT":
            bpy.data.images.remove(image)
    return boxes


def roundtrip_compare(boxes: dict, manifest: dict, tolerance: float) -> tuple:
    """다시 읽은 상자와 manifest 를 비교한다. 반환 (통과 여부, 상세 문구, 최대 오차)."""
    expected = {piece["Name"]: piece for piece in manifest["Pieces"]}
    if len(boxes) != len(expected):
        return False, f"개체 수가 다르다: FBX {len(boxes)}개, manifest {len(expected)}개", float("inf")
    missing = sorted(set(expected) - set(boxes))
    extra = sorted(set(boxes) - set(expected))
    if missing or extra:
        return False, f"개체 이름이 다르다(manifest 에만 있음: {missing[:3]}, FBX 에만 있음: {extra[:3]})", float("inf")
    worst = 0.0
    worst_name = ""
    for name, piece in expected.items():
        mn, mx, _triangles, _materials = boxes[name]
        for index, key in enumerate("xyz"):
            center = (mn[index] + mx[index]) / 2
            size = mx[index] - mn[index]
            error = max(abs(center - piece["Center"][key]), abs(size - piece["Size"][key]))
            if error > worst:
                worst = error
                worst_name = name
    detail = f"조각 {len(expected)}개 이름 일치, 중심·크기 최대 오차 {worst:.5f} studs"
    if worst > tolerance:
        return False, f"{detail} > 허용 {tolerance:g} ({worst_name})", worst
    return True, detail, worst


def write_text(path: str, text: str) -> None:
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(text)


def write_manifest(path: str, manifest: dict) -> None:
    write_text(path, dumps_manifest(manifest))


def _finite(value):
    """JSON 에 쓸 수 없는 값(NaN·무한대)을 None 으로, 튜플은 리스트로 바꾼 복사본."""
    if isinstance(value, float):
        return value if value == value and value not in (float("inf"), float("-inf")) else None
    if isinstance(value, dict):
        return {key: _finite(item) for key, item in value.items()}
    if isinstance(value, (list, tuple)):
        return [_finite(item) for item in value]
    return value


def write_report(out_dir: str, report: dict) -> None:
    """report.json 과 report.md 를 쓴다."""
    write_text(os.path.join(out_dir, "report.json"), json.dumps(_finite(report), indent=2, ensure_ascii=False, allow_nan=False) + "\n")
    write_text(os.path.join(out_dir, "report.md"), render_markdown(report))
