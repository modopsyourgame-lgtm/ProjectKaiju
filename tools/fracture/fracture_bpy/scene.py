"""Blender 장면·메시 도우미(bpy 전용). 임포트·정점 병합·정규화·삼각형 감소·좌표 변환·시간 제한.

좌표 규칙(D-235): Blender 장면은 Z 위 축 그대로 쓰고, manifest 축(x 가로, y 위, z 세로)으로 바꾸는 곳은 **to_manifest 한 함수**뿐이다.
    to_manifest((bx, by, bz)) = (bx, bz, -by)   (= FBX axis_up=Y, axis_forward=-Z 내보내기와 같은 변환)
    from_manifest((mx, my, mz)) = (mx, -mz, my)
자르는 평면·칸 통계·조각 상자·manifest 는 전부 manifest 축이다(평면 z = zc 는 Blender y = -zc).
단위: Blender 장면 단위 1 = 1 stud(정규화 뒤). 임포트 직후(GLB 는 미터)에는 정규화가 스케일을 맞춘다.
"""
from __future__ import annotations

import math
import os
import time

import bmesh
import bpy
from fracture_core.errors import FractureError

# ---------------------------------------------------------------------------
# 좌표 변환(유일한 지점)
# ---------------------------------------------------------------------------


def to_manifest(point) -> tuple:
    """Blender (bx, by, bz) → manifest (bx, bz, -by)."""
    return (float(point[0]), float(point[2]), -float(point[1]))


def from_manifest(point) -> tuple:
    """manifest (mx, my, mz) → Blender (mx, -mz, my). to_manifest 의 역."""
    return (float(point[0]), -float(point[2]), float(point[1]))


def manifest_bounds(bm) -> tuple[list[float], list[float]]:
    """bmesh 정점의 manifest 축 경계 상자(정점이 없으면 FractureError NoGeometry)."""
    if len(bm.verts) == 0:
        raise FractureError("NoGeometry", "메시에 정점이 없다")
    xs: list = []
    ys: list = []
    zs: list = []
    for vert in bm.verts:
        mx, my, mz = to_manifest(vert.co)
        xs.append(mx)
        ys.append(my)
        zs.append(mz)
    return [min(xs), min(ys), min(zs)], [max(xs), max(ys), max(zs)]


# ---------------------------------------------------------------------------
# 시간 제한·단계 시간
# ---------------------------------------------------------------------------


class Budget:
    """건물 하나의 시간 제한(Timeouts.BuildingSeconds). 단계 사이에서 check 를 부르면 넘었을 때 FractureError("Timeout")."""

    def __init__(self, limit_seconds: float, clock=time.perf_counter) -> None:
        self._clock = clock
        self._start = clock()
        self.limit = float(limit_seconds)

    def elapsed(self) -> float:
        return self._clock() - self._start

    def check(self, stage: str) -> None:
        used = self.elapsed()
        if used > self.limit:
            raise FractureError("Timeout", f"'{stage}' 단계에서 건물 처리 시간 제한 {self.limit:g}초를 넘었다(현재 {used:.1f}초)")


class Timings:
    """단계별 걸린 시간(초, 소수 셋째 자리) 기록. `with timings.stage("Cut"): …` 가 끝나면 시간 제한도 확인한다."""

    def __init__(self, budget: Budget) -> None:
        self.budget = budget
        self.values: dict = {}

    def stage(self, name: str):
        return _Stage(self, name)


class _Stage:
    def __init__(self, timings: Timings, name: str) -> None:
        self._timings = timings
        self._name = name
        self._begin = 0.0

    def __enter__(self):
        self._begin = time.perf_counter()
        return self

    def __exit__(self, exc_type, exc, tb) -> bool:
        spent = time.perf_counter() - self._begin
        self._timings.values[self._name] = round(self._timings.values.get(self._name, 0.0) + spent, 3)
        if exc_type is None:
            self._timings.budget.check(self._name)
        return False


# ---------------------------------------------------------------------------
# 장면 정리
# ---------------------------------------------------------------------------


def reset_scene() -> None:
    """현재 장면의 개체와 거기 딸린 데이터(메시·재질·이미지·카메라·조명·월드)를 모두 지운다. 이 함수 뒤에는 이전 데이터 참조를 쓰지 않는다."""
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for collection in (bpy.data.meshes, bpy.data.materials, bpy.data.cameras, bpy.data.lights, bpy.data.worlds):
        for item in list(collection):
            try:
                collection.remove(item)
            except (RuntimeError, ReferenceError):
                pass
    for image in list(bpy.data.images):
        if image.type == "RENDER_RESULT":
            continue
        try:
            bpy.data.images.remove(image)
        except (RuntimeError, ReferenceError):
            pass


def setup_scene_units(cfg: dict) -> None:
    """장면 단위: 1 Blender 단위 = 1 stud, scale_length = MetersPerStud(표시용). FBX 는 apply_unit_scale=False 라서 내보낸 숫자에 영향이 없다."""
    units = bpy.context.scene.unit_settings
    units.system = "METRIC"
    units.scale_length = float(cfg["Scale"]["MetersPerStud"])


def blender_version() -> str:
    return bpy.app.version_string


# ---------------------------------------------------------------------------
# bmesh 도우미
# ---------------------------------------------------------------------------


def triangle_count(bm) -> int:
    """삼각형 수(사각형 이상은 삼각형으로 쪼갰을 때의 수)."""
    return sum(len(face.verts) - 2 for face in bm.faces)


def triangulate_all(bm) -> None:
    """삼각형이 아닌 면만 삼각형으로 쪼갠다(UV·재질 유지)."""
    big = [face for face in bm.faces if len(face.verts) > 3]
    if big:
        bmesh.ops.triangulate(bm, faces=big)


def remove_loose(bm) -> None:
    """면에 속하지 않은 떠돌이 에지·정점을 지운다."""
    loose_edges = [edge for edge in bm.edges if len(edge.link_faces) == 0]
    if loose_edges:
        bmesh.ops.delete(bm, geom=loose_edges, context="EDGES")
    loose_verts = [vert for vert in bm.verts if len(vert.link_edges) == 0]
    if loose_verts:
        bmesh.ops.delete(bm, geom=loose_verts, context="VERTS")


def signed_volume(bm) -> float:
    """부호 있는 부피(막힌 메시에서 법선이 바깥이면 양수). 속 빈 껍질(안쪽을 향한 법선)은 빼진다."""
    if len(bm.faces) == 0:
        return 0.0
    return float(bm.calc_volume(signed=True))


def edge_stats(bm) -> dict:
    """{ Open: 열린(면이 0~1개인) 에지 수, NonManifold: 면이 3개 이상인 에지 수 }."""
    open_edges = 0
    non_manifold = 0
    for edge in bm.edges:
        faces = len(edge.link_faces)
        if faces < 2:
            open_edges += 1
        elif faces > 2:
            non_manifold += 1
    return {"Open": open_edges, "NonManifold": non_manifold}


def component_count(bm) -> int:
    """면으로 이어진 덩어리 수(정점 기준 union-find)."""
    parent = list(range(len(bm.verts)))
    bm.verts.index_update()

    def find(i: int) -> int:
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    used = set()
    for face in bm.faces:
        indices = [vert.index for vert in face.verts]
        used.update(indices)
        root = find(indices[0])
        for other in indices[1:]:
            other_root = find(other)
            if other_root != root:
                parent[other_root] = root
    return len({find(i) for i in used})


def bm_to_mesh(bm, name: str, materials: list):
    """bmesh → 새 Mesh(재질 슬롯 = materials 순서). bm 은 그대로 둔다."""
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    for material in materials:
        mesh.materials.append(material)
    return mesh


# ---------------------------------------------------------------------------
# GLB 임포트
# ---------------------------------------------------------------------------

_GLB_MAGIC = b"glTF"


def check_glb_header(path: str) -> None:
    """GLB 가 눈에 띄게 깨졌으면(0바이트·매직 불일치·잘림) FractureError("BadInput"). 임포터를 부르기 전에 싼 검사로 거른다."""
    try:
        size = os.path.getsize(path)
        with open(path, "rb") as handle:
            head = handle.read(12)
    except OSError as exc:
        raise FractureError("BadInput", f"GLB 를 읽을 수 없다: {exc}") from None
    if size == 0:
        raise FractureError("BadInput", "GLB 가 0바이트다(깨진 파일)")
    if len(head) < 12 or head[:4] != _GLB_MAGIC:
        raise FractureError("BadInput", "GLB 머리말이 올바르지 않다(깨졌거나 GLB 가 아니다)")
    version = int.from_bytes(head[4:8], "little")
    declared = int.from_bytes(head[8:12], "little")
    if version != 2:
        raise FractureError("BadInput", f"지원하지 않는 glTF 버전이다: {version}")
    if declared != size:
        raise FractureError("BadInput", f"GLB 길이가 머리말({declared} 바이트)과 실제 파일({size} 바이트)이 다르다(잘렸거나 깨졌다)")


def _drop_custom_normals(mesh) -> None:
    """glTF 임포터가 만든 사용자 지정 법선 속성을 지운다(자른 뒤의 새 면과 어긋나므로. 모양은 그대로, 음영만 다시 계산된다)."""
    for name in ("custom_normal", ".custom_normal"):
        if name in mesh.attributes:
            try:
                mesh.attributes.remove(mesh.attributes[name])
            except (RuntimeError, ReferenceError):
                pass


def import_glb(path: str):
    """GLB 를 임포트해 모든 메시 개체를 월드 변환까지 적용해 bmesh 하나로 합친다.
    반환: (bm, materials) — materials 는 재질 슬롯 목록(None 포함 가능), 면의 material_index 가 이 목록을 가리킨다. 임포트한 개체·메시는 지우고 재질만 남긴다."""
    check_glb_header(path)
    before = set(bpy.data.objects.keys())
    try:
        result = bpy.ops.import_scene.gltf(filepath=path)
    except Exception as exc:  # 임포터는 깨진 파일에 RuntimeError 를 던진다
        raise FractureError("BadInput", f"GLB 를 임포트하지 못했다: {str(exc).strip()[:300]}") from None
    if "FINISHED" not in result:
        raise FractureError("BadInput", "GLB 임포트가 취소됐다(파일이 깨졌을 수 있다)")
    imported = [obj for obj in bpy.data.objects if obj.name not in before]
    mesh_objects = [obj for obj in imported if obj.type == "MESH" and len(obj.data.polygons) > 0]
    if not mesh_objects:
        raise FractureError("NoGeometry", "GLB 에 면이 있는 메시가 없다")
    mesh_objects.sort(key=lambda obj: obj.name)

    bm = bmesh.new()
    materials: list = []

    def slot_of(material) -> int:
        for index, known in enumerate(materials):
            if known is material:
                return index
        materials.append(material)
        return len(materials) - 1

    for obj in mesh_objects:
        mesh = obj.data
        _drop_custom_normals(mesh)
        first_vert = len(bm.verts)
        first_face = len(bm.faces)
        bm.from_mesh(mesh)
        bm.verts.ensure_lookup_table()
        bm.faces.ensure_lookup_table()
        mapping = [slot_of(slot.material) for slot in obj.material_slots]
        if not mapping:
            mapping = [slot_of(None)]
        matrix = obj.matrix_world.copy()
        new_faces = list(bm.faces[first_face:])
        for face in new_faces:
            face.material_index = mapping[min(face.material_index, len(mapping) - 1)]
        for vert in bm.verts[first_vert:]:
            vert.co = matrix @ vert.co
        if matrix.determinant() < 0:
            bmesh.ops.reverse_faces(bm, faces=new_faces)
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()

    for obj in imported:  # 개체·메시는 지우고 재질은 유지한다
        mesh = obj.data if obj.type == "MESH" else None
        bpy.data.objects.remove(obj, do_unlink=True)
        if mesh is not None and mesh.users == 0:
            bpy.data.meshes.remove(mesh)
    return bm, materials


# ---------------------------------------------------------------------------
# 정리·정규화·감소
# ---------------------------------------------------------------------------


def weld_duplicates(bm, cfg: dict) -> int:
    """중복 정점 병합(거리 = 원본 경계 상자 대각선 × Scale.MergeDistanceRatio). 줄어든 정점 수를 돌려준다."""
    if len(bm.verts) == 0:
        raise FractureError("NoGeometry", "메시에 정점이 없다")
    xs = [vert.co.x for vert in bm.verts]
    ys = [vert.co.y for vert in bm.verts]
    zs = [vert.co.z for vert in bm.verts]
    diagonal = math.sqrt((max(xs) - min(xs)) ** 2 + (max(ys) - min(ys)) ** 2 + (max(zs) - min(zs)) ** 2)
    distance = diagonal * float(cfg["Scale"]["MergeDistanceRatio"])
    before = len(bm.verts)
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=distance)
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    return before - len(bm.verts)


def normalize(bm, height_studs: float, cfg: dict) -> dict:
    """XZ(manifest) 경계 중심 → 원점, 최소 Y → 0, **균등 스케일**로 높이 = height_studs. { Factor, MetersPerStud, HeightMeters } 를 돌려준다."""
    min_p, max_p = manifest_bounds(bm)
    height = max_p[1] - min_p[1]
    if not math.isfinite(height) or height <= 1e-9:
        raise FractureError("NoGeometry", "메시의 높이가 0 이라 목표 높이로 스케일할 수 없다")
    factor = float(height_studs) / height
    center_x = (min_p[0] + max_p[0]) / 2
    center_z = (min_p[2] + max_p[2]) / 2
    shift = from_manifest((center_x, min_p[1], center_z))  # 정점에서 빼서 원점으로 보낼 manifest 점(Blender 축)
    for vert in bm.verts:
        co = vert.co
        vert.co = ((co.x - shift[0]) * factor, (co.y - shift[1]) * factor, (co.z - shift[2]) * factor)
    meters = float(cfg["Scale"]["MetersPerStud"])
    return {"Factor": factor, "MetersPerStud": meters, "HeightMeters": float(height_studs) * meters}


def fix_orientation(bm) -> bool:
    """막힌 메시인데 부피가 음수(법선이 전부 안쪽)면 면 방향만 뒤집는다(모양은 그대로). 뒤집었으면 True."""
    stats = edge_stats(bm)
    if stats["Open"] == 0 and stats["NonManifold"] == 0 and signed_volume(bm) < 0:
        bmesh.ops.reverse_faces(bm, faces=bm.faces[:])
        return True
    return False


def decimate(bm, materials: list, cfg: dict) -> tuple:
    """전체 삼각형이 Decimate.TargetTriangles 를 넘을 때만 COLLAPSE 로 줄인다. (새 bm, 정보 dict)를 돌려준다(줄이지 않으면 같은 bm).
    정보: { Before, After, Target, Ratio }. 한 번에 목표를 못 맞추면 남은 비율로 다시 시도한다(최대 Piece.MaxDecimateRetries 번 더)."""
    target = int(cfg["Decimate"]["TargetTriangles"])
    before = triangle_count(bm)
    info = {"Before": before, "After": before, "Target": target, "Ratio": 1.0}
    if before <= target:
        return bm, info
    min_ratio = float(cfg["Decimate"]["MinRatio"])
    tolerance = float(cfg["Decimate"]["TargetTolerance"])
    current = bm
    count = before
    attempts = int(cfg["Piece"]["MaxDecimateRetries"]) + 1
    for _ in range(attempts):
        if count <= target * (1.0 + tolerance) and current is not bm:
            break
        ratio = max(min_ratio, target / count)
        reduced = collapse_decimate(current, materials, ratio)
        if reduced is None:
            break
        if current is not bm:
            current.free()
        current = reduced
        count = triangle_count(current)
        if ratio <= min_ratio:
            break
    info["After"] = count
    info["Ratio"] = count / before if before > 0 else 1.0
    return current, info


def collapse_decimate(bm, materials: list, ratio: float):
    """Decimate(COLLAPSE) 한 번(데이터 API 만: 임시 개체에 수정자를 달아 평가). 결과 bmesh, 실패하면 None."""
    scene = bpy.context.scene
    mesh = bm_to_mesh(bm, "FractureDecimateTmp", materials)
    obj = bpy.data.objects.new("FractureDecimateTmp", mesh)
    scene.collection.objects.link(obj)
    result_mesh = None
    try:
        modifier = obj.modifiers.new("Decimate", "DECIMATE")
        modifier.decimate_type = "COLLAPSE"
        modifier.ratio = float(ratio)
        modifier.use_collapse_triangulate = True
        graph = bpy.context.evaluated_depsgraph_get()
        evaluated = obj.evaluated_get(graph)
        result_mesh = bpy.data.meshes.new_from_object(evaluated, preserve_all_data_layers=True, depsgraph=graph)
        if len(result_mesh.polygons) == 0:
            return None
        reduced = bmesh.new()
        reduced.from_mesh(result_mesh)
        reduced.verts.ensure_lookup_table()
        reduced.faces.ensure_lookup_table()
        return reduced
    except (RuntimeError, TypeError, ValueError):
        return None
    finally:
        bpy.data.objects.remove(obj, do_unlink=True)
        bpy.data.meshes.remove(mesh)
        if result_mesh is not None:
            bpy.data.meshes.remove(result_mesh)
