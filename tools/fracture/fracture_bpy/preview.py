"""미리보기 PNG 렌더(bpy 전용). 건물마다 원본 1장 + 분해도 1장(같은 카메라 방향). 계약: docs/stages/stage-9b.md §3.5~§3.6.

- 렌더 엔진은 Preview.EngineOrder 를 앞에서부터 시도한다(Blender 버전마다 열거 이름이 다르다: 열거에 없는 이름(TypeError)·렌더 실패(RuntimeError)·파일이 안 생김 → 다음 엔진). 모두 실패하면 FractureError("BlenderApi").
- 카메라·분해도 이동량은 fracture_core.preview_plan 이 계산한다(manifest 축) → from_manifest 로 Blender 축에 둔다.
- 재질 표시색은 glTF 재질의 Principled BSDF 기본색에서 가져온다(Workbench 가 재질 표시색을 쓴다). 'Interior' 는 눈에 띄는 한 색(진단용 표시색, 디자인이 아니다).
"""
from __future__ import annotations

import math
import os

import bpy
from fracture_core import preview_plan
from fracture_core.errors import FractureError
from mathutils import Vector

from .exporter import link_objects
from .pieces import piece_mesh
from .scene import bm_to_mesh, from_manifest

CAP_VIEWPORT_COLOR = (0.9, 0.5, 0.2, 1.0)  # 단면('Interior') 표시색(진단용)
BACKGROUND_COLOR = (0.2, 0.22, 0.25)
SUN_ENERGY = 3.0  # EEVEE/Cycles 용 해 조명 세기(Workbench 는 쓰지 않는다)


def sync_viewport_colors(materials: list, cap_material=None) -> None:
    """재질 표시색(diffuse_color)을 Principled BSDF 기본색으로 맞춘다(이미지가 연결돼 있으면 그대로 둔다). 단면 재질은 CAP_VIEWPORT_COLOR."""
    for material in materials:
        if material is None or material.node_tree is None:
            continue
        node = material.node_tree.nodes.get("Principled BSDF")
        if node is None:
            continue
        socket = node.inputs.get("Base Color")
        if socket is not None and not socket.is_linked:
            try:
                material.diffuse_color = tuple(socket.default_value)
            except (TypeError, ValueError):
                pass
    if cap_material is not None:
        cap_material.diffuse_color = CAP_VIEWPORT_COLOR


def _make_camera(plan: dict):
    scene = bpy.context.scene
    data = bpy.data.cameras.new("FractureCamera")
    data.angle = math.radians(plan["FieldOfView"])
    data.sensor_fit = "AUTO"
    data.clip_start = max(0.001, plan["Distance"] * 0.01)
    data.clip_end = plan["Distance"] + plan["Radius"] * 4.0
    obj = bpy.data.objects.new("FractureCamera", data)
    scene.collection.objects.link(obj)
    position = Vector(from_manifest(plan["Position"]))
    target = Vector(from_manifest(plan["Target"]))
    obj.location = position
    obj.rotation_euler = (target - position).to_track_quat("-Z", "Y").to_euler()
    scene.camera = obj
    return obj


def _make_light():
    scene = bpy.context.scene
    data = bpy.data.lights.new("FractureSun", "SUN")
    data.energy = SUN_ENERGY
    obj = bpy.data.objects.new("FractureSun", data)
    scene.collection.objects.link(obj)
    obj.rotation_euler = (math.radians(50), math.radians(10), math.radians(30))
    return obj


def _make_world():
    scene = bpy.context.scene
    world = bpy.data.worlds.new("FractureWorld")
    world.color = BACKGROUND_COLOR
    tree = getattr(world, "node_tree", None)
    if tree is not None:
        node = tree.nodes.get("Background")
        if node is not None:
            node.inputs["Color"].default_value = (*BACKGROUND_COLOR, 1.0)
    scene.world = world
    return world


def _configure_engine(engine: str, cfg: dict) -> None:
    scene = bpy.context.scene
    preview = cfg["Preview"]
    if engine == "BLENDER_WORKBENCH":
        shading = scene.display.shading
        shading.light = "STUDIO"
        shading.color_type = "MATERIAL"
        try:
            scene.display.render_aa = "8"
        except TypeError:
            pass
    elif engine == "CYCLES":
        scene.cycles.device = "CPU"
        scene.cycles.samples = int(preview["Samples"])
    else:  # EEVEE 계열(열거 이름은 버전마다 다르다)
        eevee = getattr(scene, "eevee", None)
        if eevee is not None and hasattr(eevee, "taa_render_samples"):
            eevee.taa_render_samples = int(preview["Samples"])


def render_to_png(path: str, cfg: dict) -> str:
    """현재 장면(카메라·개체가 놓여 있어야 한다)을 path 로 렌더한다. 성공한 엔진 이름을 돌려준다."""
    scene = bpy.context.scene
    preview = cfg["Preview"]
    render = scene.render
    render.resolution_x = int(preview["Width"])
    render.resolution_y = int(preview["Height"])
    render.resolution_percentage = 100
    render.image_settings.file_format = "PNG"
    render.image_settings.color_mode = "RGB"
    render.film_transparent = False
    try:
        scene.view_settings.view_transform = "Standard"
    except TypeError:
        pass
    try:
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    except OSError as exc:  # 폴더를 못 만든다(권한 등) → 파이프라인이 경고(PreviewFailed)로만 처리하게 FractureError 로 올린다
        raise FractureError("BlenderApi", f"미리보기 폴더를 만들지 못했다: {exc}") from None
    problems: list = []
    for engine in preview["EngineOrder"]:
        try:
            render.engine = engine
        except TypeError:
            problems.append(f"{engine}: 이 Blender 에 없는 엔진")
            continue
        try:
            _configure_engine(engine, cfg)
            if os.path.isfile(path):
                os.remove(path)  # 지난 PNG 가 남아 새 렌더 성공으로 착각하지 않게 먼저 지운다(잠겨 있으면 OSError)
            render.filepath = path
            bpy.ops.render.render(write_still=True)
        except (RuntimeError, AttributeError, TypeError, OSError) as exc:
            problems.append(f"{engine}: {str(exc).strip()[:120]}")
            continue
        if os.path.isfile(path) and os.path.getsize(path) > 0:
            return engine
        problems.append(f"{engine}: 파일이 만들어지지 않았다")
    raise FractureError("BlenderApi", "미리보기를 렌더하지 못했다 - " + "; ".join(problems))


def _clear(objects: list) -> None:
    for obj in list(objects):
        data = obj.data
        kind = obj.type
        bpy.data.objects.remove(obj, do_unlink=True)
        if data is not None and data.users == 0:
            if kind == "MESH":
                bpy.data.meshes.remove(data)
            elif kind == "CAMERA":
                bpy.data.cameras.remove(data)
            elif kind == "LIGHT":
                bpy.data.lights.remove(data)


def render_original(bm, materials: list, size: list, cfg: dict, path: str) -> str:
    """정규화된 원본(감소 전) 메시 1장."""
    mesh = bm_to_mesh(bm, "FractureOriginalPreview", materials)
    objects = link_objects([mesh])
    objects.append(_make_light())
    plan = preview_plan.camera_plan(size, [0.0, 0.0, 0.0], cfg)
    objects.append(_make_camera(plan))
    world = _make_world()
    try:
        return render_to_png(path, cfg)
    finally:
        _clear(objects)
        bpy.data.worlds.remove(world)


def render_exploded(pieces: list, materials: list, cap_material, manifest: dict, size: list, cfg: dict, path: str) -> str:
    """분해도 1장: 조각마다 explode_offsets 만큼 옮긴다(원본과 같은 카메라 방향)."""
    offsets = preview_plan.explode_offsets(manifest, cfg)
    meshes = [piece_mesh(piece, materials, cap_material) for piece in pieces]
    objects = link_objects(meshes)
    extent = [0.0, 0.0, 0.0]
    for obj in objects:
        offset = offsets[obj.name]
        obj.location = from_manifest(offset)
        for axis in range(3):
            extent[axis] = max(extent[axis], abs(offset[axis]))
    objects.append(_make_light())
    plan = preview_plan.camera_plan(size, extent, cfg)
    objects.append(_make_camera(plan))
    world = _make_world()
    try:
        return render_to_png(path, cfg)
    finally:
        _clear(objects)
        bpy.data.worlds.remove(world)


def render_building_previews(original_bm, materials: list, cap_material, pieces: list, manifest: dict, size: list, cfg: dict, directory: str, name: str) -> dict:
    """<directory>/<name>_original.png 와 _exploded.png. 반환 { Original, Exploded, Engine }.
    실패는 전부 FractureError 로 올린다(파이프라인은 FractureError 만 PreviewFailed 경고로 바꾼다. 미리보기 실패가 이미 쓴 FBX·manifest 를 가진 건물을 Error 로 만들면 안 된다)."""
    original_path = os.path.join(directory, name + "_original.png")
    exploded_path = os.path.join(directory, name + "_exploded.png")
    try:
        sync_viewport_colors(materials, cap_material)
        engine = render_original(original_bm, materials, size, cfg, original_path)
        render_exploded(pieces, materials, cap_material, manifest, size, cfg, exploded_path)
    except FractureError:
        raise
    except (OSError, RuntimeError, AttributeError, TypeError, ValueError, KeyError, ReferenceError) as exc:
        raise FractureError("BlenderApi", f"미리보기를 만들지 못했다 - {type(exc).__name__}: {str(exc).strip()[:200]}") from None
    return {"Original": original_path, "Exploded": exploded_path, "Engine": engine}

