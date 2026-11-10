"""격자 자르기와 단면 막기(bpy 전용). 계약: docs/stages/stage-9b.md §3.5.

- 메시를 manifest 축의 평면(grid.cut_planes: 격자선 + PlaneNudge)으로 층 → 가로 → 세로 순서로 차례로 자른다(bisect). 평면마다 두 조각이 나오고 양쪽 단면을 막는다.
- 단면 막기 = 평면 위에 놓인 '열린 에지(면이 1개뿐인 에지)'를 모아 bmesh.ops.triangle_fill 로 채운다. triangle_fill 은 중첩된 고리(구멍)를 보존한다
  (속 빈 벽의 단면 = 바깥 고리 + 안쪽 구멍 → 채워진 영역은 고리, 원판이 아니다). 단면 면 재질 = 'Interior' 슬롯, 면 방향은 조각 바깥(자른 평면 쪽).
  **한 평면의 열린 에지를 한꺼번에 넣지 않는다**(`_cap_groups`): 연결 성분(고리)으로 나눠 ① 닫히지 않은 폴리라인(원본 구멍이 끊은 단면)은 건너뛰고 ② 서로 교차·포함하는 별개 껍질(겹친 메시)의 고리는
  각각 따로 채우며 ③ 구멍 고리는 그것을 품은 바깥 고리와 한 묶음으로 채운다. 그래서 원본이 열려 있거나 껍질이 겹쳐도 채울 수 있는 고리는 채워진다.
- 원래 면은 재질·UV 를 그대로 둔다(bisect 가 자르며 보간). 단면 면의 UV 는 평면 투영(임의값 허용).
- **이웃한 두 칸의 단면이 병합 때 틈 없이 이어지도록**(계약 §10 위험 ②): ① 한 평면의 낮은 쪽·높은 쪽 단면은 같은 삼각분할(`_mirror_cap`) ② 자른 뒤 남는 사각형은 방향과 무관한 규칙으로 삼각화
  (`_triangulate_cut_faces`) ③ scanfill 이 퇴화로 보고 빼먹는 얇은 조각은 채우는 동안만 좌표를 키워서 채운다(`fill_cap`) ④ 그래도 남는 T 접합(일직선 위 정점을 건너뛴 긴 에지)은 `stitch_open_edges` 가 잇는다.
- 칸 통계(CellStat, fracture_core/merge.py 머리말 형식): Triangles·Volume·Min/Max·Contacts(방향별 Interior 면적 합)·OpenCapEdges.
"""
from __future__ import annotations

import bisect as _bisect

import bmesh
from fracture_core.errors import FractureError
from mathutils import Vector, kdtree

from .scene import from_manifest, remove_loose, signed_volume, to_manifest

# 정점 병합 거리 = Cut.CoplanarEpsilon × 이 비율(1 = 평면 소속 판정 허용치와 같은 거리). 알고리즘 상수이며 게임플레이 수치가 아니다.
WELD_FRACTION = 1.0
# 방향 이름(merge.py 와 같다) → (manifest 축 번호, 부호). 축 0 = x, 1 = y(위), 2 = z.
DIRECTIONS = (("+x", 0, 1), ("-x", 0, -1), ("+y", 1, 1), ("-y", 1, -1), ("+z", 2, 1), ("-z", 2, -1))


def _unit(axis: int) -> tuple:
    return tuple(1.0 if index == axis else 0.0 for index in range(3))


def plane_geometry(axis: int, coord: float) -> tuple:
    """manifest 축 axis 의 평면 coord 를 Blender 축의 (평면 위 한 점, 법선(+manifest 방향))으로."""
    normal = Vector(from_manifest(_unit(axis)))
    return normal * coord, normal


def _geom(bm) -> list:
    return bm.verts[:] + bm.edges[:] + bm.faces[:]


def _values(bm, axis: int) -> list:
    return [to_manifest(vert.co)[axis] for vert in bm.verts]


# ---------------------------------------------------------------------------
# 한 평면으로 자르기
# ---------------------------------------------------------------------------


def split_plane(bm, axis: int, coord: float, cfg: dict, cap_slot: int):
    """bm 를 manifest 축 axis 의 평면 coord 에서 자른다. 반환 (낮은 쪽, 높은 쪽) — 한쪽이 비면 None. 입력 bm 는 높은 쪽으로 재사용되거나 해제된다(호출자는 더 쓰지 않는다)."""
    eps = float(cfg["Cut"]["CoplanarEpsilon"])
    values = _values(bm, axis)
    if not values:
        bm.free()
        return None, None
    if max(values) <= coord - eps:  # 전부 낮은 쪽: 자를 것이 없다
        return bm, None
    if min(values) >= coord + eps:
        return None, bm
    point, normal = plane_geometry(axis, coord)
    low = bm.copy()
    bmesh.ops.bisect_plane(low, geom=_geom(low), dist=eps, plane_co=point, plane_no=normal, clear_outer=True, clear_inner=False)
    bmesh.ops.bisect_plane(bm, geom=_geom(bm), dist=eps, plane_co=point, plane_no=normal, clear_outer=False, clear_inner=True)
    halves = []
    for half in (low, bm):
        remove_loose(half)
        if len(half.faces) == 0:
            half.free()
            halves.append(None)
            continue
        _triangulate_cut_faces(half, axis, coord, eps)
        _clean_cut(half, axis, coord, eps)
        halves.append(half)
    below, above = halves
    # 두 쪽의 단면은 **같은 삼각분할**이어야 한다: 이후 다른 평면이 단면을 자를 때 양쪽에 같은 위치의 교차 정점이 생겨, 병합할 때 정점 병합만으로 틈 없이 이어진다.
    low_faces = fill_cap(below, axis, coord, 1.0, eps, cap_slot) if below is not None else []
    if below is not None and low_faces:
        stitch_open_edges(below, eps)
        low_faces = [face for face in below.faces if face.material_index == cap_slot and face_on_plane(face, axis, coord, eps)]
    if above is not None:
        if not (low_faces and _mirror_cap(above, low_faces, axis, coord, -1.0, eps, cap_slot)):
            fill_cap(above, axis, coord, -1.0, eps, cap_slot)
        stitch_open_edges(above, eps)  # 두 쪽 표면의 정점이 조금 달라 같은 삼각분할이 남는 열린 에지가 있으면 여기서 잇는다
    for half in halves:
        if half is not None:
            half.verts.ensure_lookup_table()
            half.faces.ensure_lookup_table()
    return below, above


def _triangulate_cut_faces(bm, axis: int, coord: float, eps: float) -> None:
    """bisect 가 삼각형을 자르고 남긴 사각형(평면 위 정점 둘 + 평면 밖 정점 둘)을 **감는 방향·정점 순서와 무관한 규칙**으로 삼각형 둘로 나눈다.
    규칙: 평면 위 두 정점 중 두 점이 가장 많이 벌어진 축에서 더 작은 쪽 정점을 맞은편 정점과 잇는다.
    낮은 쪽·높은 쪽 조각(그리고 이웃한 두 칸)이 같은 단면 삼각형을 각자 자르므로, 기본 삼각화(감는 방향에 따라 대각선이 달라진다)를 쓰면 같은 사각형이 쪽마다 다르게 나뉘어
    다음 평면이 자를 때 교차 정점이 달라지고 병합 때 틈(T 접합)이 생긴다."""
    others: list = []
    for face in [face for face in bm.faces if len(face.verts) > 3]:
        verts = list(face.verts)
        on_plane = [vert for vert in verts if abs(to_manifest(vert.co)[axis] - coord) <= eps]
        if len(verts) != 4 or len(on_plane) != 2:
            others.append(face)
            continue
        a, b = on_plane
        pa, pb = to_manifest(a.co), to_manifest(b.co)
        spread = max(range(3), key=lambda index: abs(pa[index] - pb[index]))
        first = a if pa[spread] <= pb[spread] else b
        opposite = verts[(verts.index(first) + 2) % 4]
        bmesh.utils.face_split(face, first, opposite)
    if others:
        bmesh.ops.triangulate(bm, faces=others)


def _clean_cut(bm, axis: int, coord: float, eps: float) -> None:
    """자른 평면 위 정점 중 서로 eps 이내인 것(같은 자리에 겹친 정점·길이 0 에지)을 합친다.
    감소로 생긴 아주 얇은 삼각형 근처에서 단면 고리가 스스로 닿아 triangle_fill 이 실패하는 것을 막는다(모양은 eps 이하만 바뀐다).
    (dissolve_degenerate 는 쓰지 않는다: 얇은 삼각형을 면째로 지워 구멍을 낸다.)"""
    on_plane = [vert for vert in bm.verts if abs(to_manifest(vert.co)[axis] - coord) <= eps]
    if len(on_plane) > 1:
        bmesh.ops.remove_doubles(bm, verts=on_plane, dist=eps * WELD_FRACTION)
    remove_loose(bm)


CAP_GROUP_MAX_COMPONENTS = 400  # 평면 위 단면 고리(연결 성분)가 이보다 많으면 포함 관계 계산(O(n²))을 건너뛰고 닫힌 고리 전부를 한 번에 채운다. 알고리즘 상수


def _directed_ends(edge, forced=None) -> tuple:
    """열린 에지(면 1개)를 그 면이 감는 방향의 (시작 정점, 끝 정점)으로. forced = { 에지: (시작, 끝) } — 면이 없는 '닫기 에지'(`_close_open_chains`)의 방향."""
    if forced and edge in forced:
        return forced[edge]
    face = edge.link_faces[0]
    for loop in face.loops:
        if loop.edge is edge:
            return loop.vert, loop.link_loop_next.vert
    return edge.verts[0], edge.verts[1]


def _components(edges: list) -> list:
    """에지 목록을 정점을 공유하는 것끼리 묶는다(묶음 안에서 원래 순서 유지). [[edge, ...], ...]"""
    parent: dict = {}

    def find(vert):
        while parent[vert] is not vert:
            parent[vert] = parent[parent[vert]]
            vert = parent[vert]
        return vert

    for edge in edges:
        for vert in edge.verts:
            parent.setdefault(vert, vert)
        root_a, root_b = find(edge.verts[0]), find(edge.verts[1])
        if root_a is not root_b:
            parent[root_a] = root_b
    groups: dict = {}
    for edge in edges:
        groups.setdefault(find(edge.verts[0]), []).append(edge)
    return list(groups.values())


def _component_info(edges: list, axis: int, normal: Vector, forced=None) -> dict:
    """한 단면 고리 묶음의 정보: Closed(모든 정점의 에지 수가 짝수 = 닫힌 고리) · Area2(자른 평면 법선 기준 부호 있는 넓이 x2, 에지 방향은 붙은 면이 감는 방향) · 평면 투영 좌표·경계 상자.
    면 법선이 바깥을 향할 때 바깥 경계 고리의 Area2 는 음수, 구멍 고리는 양수다(단면 면은 이웃한 면과 반대 방향으로 에지를 지나므로)."""
    degree: dict = {}
    area2 = 0.0
    for edge in edges:
        for vert in edge.verts:
            degree[vert] = degree.get(vert, 0) + 1
        a, b = _directed_ends(edge, forced)
        area2 += a.co.cross(b.co).dot(normal)
    a_axis, b_axis = [index for index in range(3) if index != axis]
    flat = {vert: (to_manifest(vert.co)[a_axis], to_manifest(vert.co)[b_axis]) for vert in degree}
    points = list(flat.values())
    return {
        "Edges": edges,
        "Closed": all(count % 2 == 0 for count in degree.values()),
        "Area2": area2,
        "Points": points,
        "Segments": [(flat[edge.verts[0]], flat[edge.verts[1]]) for edge in edges],
        "Min": (min(p[0] for p in points), min(p[1] for p in points)),
        "Max": (max(p[0] for p in points), max(p[1] for p in points)),
    }


def _inside_polygon(point: tuple, segments: list) -> bool:
    """짝-홀 규칙(+u 방향 광선)으로 점이 선분 집합이 이루는 다각형 안인가."""
    pu, pv = point
    inside = False
    for (u0, v0), (u1, v1) in segments:
        if (v0 > pv) != (v1 > pv) and pu < u0 + (pv - v0) / (v1 - v0) * (u1 - u0):
            inside = not inside
    return inside


def _near_segments(point: tuple, segments: list, eps: float) -> bool:
    for (u0, v0), (u1, v1) in segments:
        du, dv = u1 - u0, v1 - v0
        length_sq = du * du + dv * dv
        t = 0.0 if length_sq <= 0.0 else max(0.0, min(1.0, ((point[0] - u0) * du + (point[1] - v0) * dv) / length_sq))
        if (point[0] - (u0 + du * t)) ** 2 + (point[1] - (v0 + dv * t)) ** 2 <= eps * eps:
            return True
    return False


def _contains(outer: dict, inner: dict, eps: float) -> bool:
    """고리 묶음 inner 가 outer 안에 통째로 들어 있는가(경계에 eps 이내로 닿는 점은 허용, 안쪽 점이 하나는 있어야 한다)."""
    if inner["Min"][0] < outer["Min"][0] - eps or inner["Min"][1] < outer["Min"][1] - eps or inner["Max"][0] > outer["Max"][0] + eps or inner["Max"][1] > outer["Max"][1] + eps:
        return False
    any_inside = False
    for point in inner["Points"]:
        if _inside_polygon(point, outer["Segments"]):
            any_inside = True
        elif not _near_segments(point, outer["Segments"], eps):
            return False
    return any_inside


def _cap_groups(edges: list, axis: int, normal: Vector, eps: float, forced=None) -> list:
    """평면 위 열린 에지를 **한 번에 채울 묶음**들로 나눈다. 묶음 = 바깥 경계 고리 하나 + 그 안의 구멍 고리들(속 빈 벽의 단면).
    - 닫히지 않은 폴리라인(원본 구멍이 단면을 끊은 것)은 건너뛴다: 막을 수 없고, 같이 넣으면 평면의 다른 고리 채우기까지 망가진다(열린 GLB).
    - 서로 교차하거나 안에 들어앉은 별개의 껍질(바깥 경계 방향이 같은 고리)의 단면은 각각 따로 채운다(겹친 메시): 한꺼번에 넣으면 겹친 고리를 scanfill 이 채우지 못한다.
    - 닫힌 고리가 하나뿐이거나 너무 많으면 포함 관계를 따지지 않고 한 묶음이다."""
    infos = [_component_info(group, axis, normal, forced) for group in _components(edges)]
    closed = [info for info in infos if info["Closed"]]
    if not closed:
        return []
    order = {id(edge): index for index, edge in enumerate(edges)}

    def merged(parts: list) -> list:
        return sorted((edge for info in parts for edge in info["Edges"]), key=lambda edge: order[id(edge)])

    if len(closed) == 1 or len(closed) > CAP_GROUP_MAX_COMPONENTS:
        return [merged(closed)]
    roots: list = []
    for outer_sign in (-1.0, 1.0):  # outer_sign * Area2 > 0 이 바깥 고리. 면 법선이 바깥을 향하면 바깥 고리의 Area2 < 0 이므로 -1 을 먼저 보고, 통째로 뒤집힌 열린 메시면 +1 로 한 번 더 본다
        roots = [info for info in closed if info["Area2"] * outer_sign > 0.0]
        if roots:
            break
    if not roots:
        return [merged(closed)]
    members: dict = {id(root): [root] for root in roots}
    by_area = sorted(roots, key=lambda info: abs(info["Area2"]))
    root_ids = {id(root) for root in roots}
    for info in closed:
        if id(info) in root_ids:
            continue
        parent = next((root for root in by_area if abs(root["Area2"]) > abs(info["Area2"]) and _contains(root, info, eps)), None)
        if parent is not None:  # 어느 바깥 고리에도 안 든 구멍 고리는 채우지 않는다(채우면 원판이 된다)
            members[id(parent)].append(info)
    return [merged(members[id(root)]) for root in roots]


def _fill_group(bm, edges: list, normal: Vector, eps: float):
    """한 묶음을 triangle_fill 로 채운다. 만든 면 목록(실패하면 None)."""
    # triangle_fill(scanfill)는 아주 작은 길이·넓이를 퇴화로 보고 삼각형을 빼먹는다. 칸 경계 가까이의 얇은 조각(층 경계선에서 PlaneNudge 만 떨어진 띠 등)이 그렇게 구멍으로 남으므로,
    # 채우는 동안만 경계 정점을 무게중심 기준으로 1 / CoplanarEpsilon 배 키워 eps 크기 지형이 1 단위가 되게 한다(채운 뒤 원래 좌표를 그대로 되돌린다).
    verts = list(dict.fromkeys(vert for edge in edges for vert in edge.verts))  # 순서를 고정한다(집합 순회는 실행마다 달라 무게중심 합의 반올림이 달라진다)
    saved = [(vert, vert.co.copy()) for vert in verts]
    center = sum((co for _vert, co in saved), Vector((0.0, 0.0, 0.0))) / len(saved)
    factor = max(1.0, 1.0 / eps)
    for vert, co in saved:
        vert.co = center + (co - center) * factor
    try:
        result = bmesh.ops.triangle_fill(bm, edges=edges, use_beauty=True, use_dissolve=False, normal=normal)
    except (RuntimeError, ValueError):
        result = None
    finally:
        for vert, co in saved:
            vert.co = co
    if result is None:
        return None
    return [item for item in result["geom"] if isinstance(item, bmesh.types.BMFace)]


def fill_cap(bm, axis: int, coord: float, outward: float, eps: float, cap_slot: int) -> list:
    """평면 위의 닫힌 단면 고리를 묶음별로 triangle_fill 해 'Interior' 재질 단면을 만든다(묶음 나누기는 `_cap_groups`). 만든 면 목록을 돌려준다(채우지 못한 고리의 열린 에지는 남아 CapsClosed 가 잡는다)."""
    edges = [edge for edge in bm.edges if len(edge.link_faces) == 1 and _edge_on_plane(edge, axis, coord, eps)]
    if not edges:
        return []
    normal = Vector(from_manifest(_unit(axis))) * outward
    forced: dict = {}
    closing = _close_open_chains(bm, edges, forced)
    faces: list = []
    for group in _cap_groups(edges + closing, axis, normal, eps, forced):
        made = _fill_group(bm, group, normal, eps)
        if made:
            faces.extend(made)
    _drop_loose_edges(bm, closing)  # 채우지 못한 묶음의 닫기 에지는 되돌린다(채운 묶음의 닫기 에지는 면이 붙어 남는다)
    _finish_cap_faces(bm, faces, normal, axis, cap_slot)
    return faces


def _close_open_chains(bm, edges: list, forced: dict) -> list:
    """열린 사슬 닫기: 평면 위 열린 에지가 고리가 아니라 **양 끝이 있는 한 줄(사슬)**이면(원본에 바닥·한 면이 없어 단면이 U 자 모양이 된 경우) 두 끝점을 에지로 이어 닫는다.
    닫아 두면 단면이 속 찬 영역으로 채워져 조각이 두께를 가진다(안 닫으면 채울 수 없어 납작한 조각만 남고 CapsClosed 가 실패한다).
    이어 붙인 에지는 원본에 없던 '구멍 자리'라 채운 뒤에도 열린 에지(면 1개)로 남는다 → CapsClosed 는 원본이 열린 메시일 때 이를 경고로 센다(pipeline).
    사슬의 방향이 일정하지 않거나(끝점 둘이 서로 '시작'·'끝'이 아님) 가지가 있으면 건드리지 않는다. 닫기 에지의 방향(끝 → 시작)은 forced 에 적는다. 새 에지 목록을 돌려준다."""
    adjacency: dict = {}
    for edge in edges:
        for vert in edge.verts:
            adjacency.setdefault(vert, []).append(edge)
    seen: set = set()
    created: list = []
    for start in adjacency:
        if start in seen:
            continue
        stack = [start]
        component: list = []
        seen.add(start)
        while stack:
            vert = stack.pop()
            component.append(vert)
            for edge in adjacency[vert]:
                other = edge.other_vert(vert)
                if other not in seen:
                    seen.add(other)
                    stack.append(other)
        ends = [vert for vert in component if len(adjacency[vert]) == 1]
        if len(ends) != 2 or len(component) < 3 or any(len(adjacency[vert]) > 2 for vert in component):
            continue
        tails = [vert for vert in ends if _directed_ends(adjacency[vert][0])[0] is vert]
        if len(tails) != 1:
            continue
        tail = tails[0]
        head = ends[0] if ends[1] is tail else ends[1]
        if bm.edges.get((head, tail)) is not None:
            continue
        closing = bm.edges.new((head, tail))
        forced[closing] = (head, tail)
        created.append(closing)
    return created


def _drop_loose_edges(bm, edges: list) -> None:
    loose = [edge for edge in edges if edge.is_valid and len(edge.link_faces) == 0]
    if loose:
        bmesh.ops.delete(bm, geom=loose, context="EDGES")


STITCH_MAX_BOUNDARY = 2000  # 열린 에지가 이보다 많으면(원본이 많이 열려 있다) T 접합 수리를 건너뛴다(O(n²) 비용 보호). 알고리즘 상수


def stitch_open_edges(bm, eps: float, allowed=None) -> int:
    """T 접합 수리: 열린 에지(면 1개) e 위(eps 이내)에 다른 열린 에지의 끝점 v 가 놓여 있으면, e 에 붙은 삼각형을 v 에서 나눠 v 를 쓰는 삼각형들로 바꾼다.
    (scanfill 이 일직선 위의 정점을 건너뛰고 긴 에지를 만들거나, 병합한 두 칸이 같은 선을 다른 정점 수로 나눠 가졌을 때 긴 에지 하나와 짧은 에지 여럿이 열린 채 남는다.)
    allowed 가 주어지면 그 집합에 든 정점끼리의 에지·그 집합의 정점만 다룬다. 나눈 정점 수를 돌려준다. 면의 재질·UV 는 이어받는다(UV 는 에지를 따라 선형 보간)."""
    total = 0
    for _round in range(8):
        boundary = [edge for edge in bm.edges if len(edge.link_faces) == 1 and (allowed is None or all(vert in allowed for vert in edge.verts))]
        if len(boundary) < 3 or len(boundary) > STITCH_MAX_BOUNDARY:
            return total
        verts = list(dict.fromkeys(vert for edge in boundary for vert in edge.verts))
        changed = False
        for edge in boundary:
            if not edge.is_valid or len(edge.link_faces) != 1 or len(edge.link_faces[0].verts) != 3:
                continue
            a, b = edge.verts
            direction = b.co - a.co
            length_sq = direction.length_squared
            if length_sq <= 0.0:
                continue
            hits = []
            for vert in verts:
                if not vert.is_valid or vert is a or vert is b:
                    continue
                t = (vert.co - a.co).dot(direction) / length_sq
                if 0.0 < t < 1.0 and (vert.co - (a.co + direction * t)).length <= eps:
                    hits.append((t, vert))
            if hits and _split_triangle_edge(bm, edge, a, b, sorted(hits, key=lambda item: item[0])):
                total += len(hits)
                changed = True
        if not changed:
            break
    return total


def _split_triangle_edge(bm, edge, a, b, hits: list) -> bool:
    """열린 에지 edge(a→b)가 붙은 삼각형 (a, b, c)을 에지 위 정점들(hits = [(t, 정점)], t 오름차순)에서 나눠 (a,h1,c) (h1,h2,c) … (hk,b,c) 로 바꾼다. 성공하면 True."""
    face = edge.link_faces[0]
    apex = next(vert for vert in face.verts if vert is not a and vert is not b)
    forward = any(loop.vert is a and loop.link_loop_next.vert is b for loop in face.loops)  # 면의 감는 방향이 a→b 인가
    chain = [(0.0, a)] + hits + [(1.0, b)]
    layers = list(bm.loops.layers.uv.values())
    uvs = [{loop.vert: loop[layer].uv.copy() for loop in face.loops} for layer in layers]
    created: list = []
    try:
        for (t0, p), (t1, q) in zip(chain, chain[1:]):
            corners = (p, q, apex) if forward else (q, p, apex)
            new_face = bm.faces.new(corners, face)
            created.append((new_face, (t0, p), (t1, q)))
    except ValueError:
        if created:
            bmesh.ops.delete(bm, geom=[item[0] for item in created], context="FACES_ONLY")
        return False
    for new_face, (_t0, _p), (_t1, _q) in created:
        for index, layer in enumerate(layers):
            known = uvs[index]
            for loop in new_face.loops:
                vert = loop.vert
                if vert in known:
                    loop[layer].uv = known[vert]
                else:  # 에지 위에 새로 쓰이는 정점: a 와 b 의 UV 를 t 로 보간
                    t = next(position for position, hit in hits if hit is vert)
                    loop[layer].uv = known[a].lerp(known[b], t)
    bmesh.ops.delete(bm, geom=[face], context="FACES_ONLY")
    if edge.is_valid and len(edge.link_faces) == 0:
        bmesh.ops.delete(bm, geom=[edge], context="EDGES")
    return True


def _finish_cap_faces(bm, faces: list, normal: Vector, axis: int, cap_slot: int) -> None:
    """단면 면의 재질·면 방향(자른 평면 쪽 = normal)·UV 를 정리한다."""
    if not faces:
        return
    for face in faces:
        face.material_index = cap_slot
        face.smooth = False
        if face.normal.dot(normal) < 0:
            face.normal_flip()
    _project_uv(bm, faces, axis)


def _mirror_cap(bm, source_faces: list, axis: int, coord: float, outward: float, eps: float, cap_slot: int) -> bool:
    """source_faces(반대쪽 메시에 만든 단면 삼각형들)와 **같은 삼각분할**의 단면을 bm 에 만든다(정점은 평면 위에서 eps 이내 가장 가까운 것). 못 하면 False(아무것도 만들지 않는다)."""
    bm.verts.ensure_lookup_table()
    on_plane = [vert for vert in bm.verts if abs(to_manifest(vert.co)[axis] - coord) <= eps]
    if not on_plane:
        return False
    tree = kdtree.KDTree(len(on_plane))
    for index, vert in enumerate(on_plane):
        tree.insert(vert.co, index)
    tree.balance()
    triples: list = []
    for face in source_faces:
        picked = []
        for vert in face.verts:
            _co, index, distance = tree.find(vert.co)
            if index is None or distance > eps:
                return False
            picked.append(on_plane[index])
        if len(set(picked)) != 3:
            return False
        triples.append(picked)
    created: list = []
    try:
        for picked in triples:
            created.append(bm.faces.new((picked[0], picked[2], picked[1])))  # 반대쪽이므로 감는 방향을 뒤집는다
    except ValueError:
        if created:
            bmesh.ops.delete(bm, geom=created, context="FACES_ONLY")
        return False
    normal = Vector(from_manifest(_unit(axis))) * outward
    _finish_cap_faces(bm, created, normal, axis, cap_slot)
    return True


def _edge_on_plane(edge, axis: int, coord: float, eps: float) -> bool:
    return all(abs(to_manifest(vert.co)[axis] - coord) <= eps for vert in edge.verts)


def _project_uv(bm, faces: list, axis: int) -> None:
    """단면 면의 UV = 평면 위 두 축의 경계 상자 안 비율(0~1). 원본 면의 UV 는 건드리지 않는다."""
    layers = list(bm.loops.layers.uv.values())
    if not layers:
        return
    a, b = [index for index in range(3) if index != axis]
    points = [to_manifest(vert.co) for face in faces for vert in face.verts]
    lo_a, hi_a = min(p[a] for p in points), max(p[a] for p in points)
    lo_b, hi_b = min(p[b] for p in points), max(p[b] for p in points)
    span_a = (hi_a - lo_a) or 1.0
    span_b = (hi_b - lo_b) or 1.0
    for face in faces:
        for loop in face.loops:
            point = to_manifest(loop.vert.co)
            for layer in layers:
                loop[layer].uv = ((point[a] - lo_a) / span_a, (point[b] - lo_b) / span_b)


# ---------------------------------------------------------------------------
# 격자 전체 자르기
# ---------------------------------------------------------------------------


def _split_axis(bm, axis: int, coords: list, cfg: dict, cap_slot: int, budget) -> list:
    """평면 coords(오름차순)로 차례로 잘라 len(coords)+1 개 조각 리스트(빈 칸은 None)."""
    pieces: list = []
    remaining = bm
    for coord in coords:
        if remaining is None:
            pieces.append(None)
            continue
        budget.check("Cut")
        low, remaining = split_plane(remaining, axis, coord, cfg, cap_slot)
        pieces.append(low)
    pieces.append(remaining)
    return pieces


def cut_cells(bm, planes: dict, cfg: dict, cap_slot: int, budget) -> dict:
    """bm(소유권을 넘긴다)를 층(y) → 가로(x) → 세로(z) 평면으로 잘라 { (iy, ix, iz): bmesh } 를 돌려준다(면이 있는 칸만)."""
    cells: dict = {}
    for iy, floor_bm in enumerate(_split_axis(bm, 1, planes["Y"], cfg, cap_slot, budget)):
        if floor_bm is None:
            continue
        for ix, column_bm in enumerate(_split_axis(floor_bm, 0, planes["X"], cfg, cap_slot, budget)):
            if column_bm is None:
                continue
            for iz, cell_bm in enumerate(_split_axis(column_bm, 2, planes["Z"], cfg, cap_slot, budget)):
                if cell_bm is not None:
                    cells[(iy, ix, iz)] = cell_bm
    return cells


# ---------------------------------------------------------------------------
# 칸 통계
# ---------------------------------------------------------------------------


def cell_planes(key: tuple, plan: dict, planes: dict) -> dict:
    """칸 (iy, ix, iz) 의 안쪽 경계 평면 { 방향 이름: (축, 좌표) }. 건물 바깥 경계에는 평면이 없다(그 방향 접촉 = 0)."""
    iy, ix, iz = key
    result: dict = {}
    for index, count, axis, name_hi, name_lo, coords in (
        (ix, plan["Nx"], 0, "+x", "-x", planes["X"]),
        (iy, plan["Floors"], 1, "+y", "-y", planes["Y"]),
        (iz, plan["Nz"], 2, "+z", "-z", planes["Z"]),
    ):
        if index < count - 1:
            result[name_hi] = (axis, coords[index])
        if index > 0:
            result[name_lo] = (axis, coords[index - 1])
    return result


def plane_table(planes: dict) -> dict:
    """{ 축 번호: 정렬된 평면 좌표 리스트 } (열린 에지 판정용)."""
    return {0: sorted(planes["X"]), 1: sorted(planes["Y"]), 2: sorted(planes["Z"])}


def count_open_cap_edges(bm, table: dict, eps: float) -> int:
    """열린 에지(면 1개)이면서 두 끝점이 table 의 같은 평면 위에 있는 에지 수."""
    total = 0
    for edge in bm.edges:
        if len(edge.link_faces) != 1:
            continue
        p0 = to_manifest(edge.verts[0].co)
        p1 = to_manifest(edge.verts[1].co)
        for axis, coords in table.items():
            if not coords:
                continue
            pos = _bisect.bisect_left(coords, p0[axis])
            near = [coords[i] for i in (pos - 1, pos) if 0 <= i < len(coords)]
            if any(abs(p0[axis] - c) <= eps and abs(p1[axis] - c) <= eps for c in near):
                total += 1
                break
    return total


def face_on_plane(face, axis: int, coord: float, eps: float) -> bool:
    return all(abs(to_manifest(vert.co)[axis] - coord) <= eps for vert in face.verts)


def cell_stat(key: tuple, bm, plan: dict, planes: dict, cfg: dict, cap_slot: int) -> dict:
    """CellStat(merge.py 머리말): { Key, Triangles, Volume, Min, Max, Contacts, OpenCapEdges } + 이 도구 안에서만 쓰는 SurfaceTriangles(단면이 아닌 원래 면의 수)."""
    eps = float(cfg["Cut"]["CoplanarEpsilon"])
    own = cell_planes(key, plan, planes)
    contacts = {name: 0.0 for name, _, _ in DIRECTIONS}
    for face in bm.faces:
        if face.material_index != cap_slot:
            continue
        for name, (axis, coord) in own.items():
            if face_on_plane(face, axis, coord, eps):
                contacts[name] += face.calc_area()
                break
    table: dict = {0: [], 1: [], 2: []}
    for axis, coord in own.values():
        table[axis].append(coord)
    for axis in table:
        table[axis].sort()
    mn = [float("inf")] * 3
    mx = [float("-inf")] * 3
    for vert in bm.verts:
        point = to_manifest(vert.co)
        for axis in range(3):
            mn[axis] = min(mn[axis], point[axis])
            mx[axis] = max(mx[axis], point[axis])
    return {
        "Key": [int(key[0]), int(key[1]), int(key[2])],
        "Triangles": len(bm.faces),
        "SurfaceTriangles": sum(1 for face in bm.faces if face.material_index != cap_slot),
        "Volume": signed_volume(bm),
        "Min": mn,
        "Max": mx,
        "Contacts": contacts,
        "OpenCapEdges": count_open_cap_edges(bm, table, eps),
    }


def is_empty_cell(stat: dict, cfg: dict, watertight: bool) -> bool:
    """빈 칸 판정: 삼각형이 Cut.EmptyMinTriangles 미만이거나, (원본이 열린 메시일 때) 원래 표면 면이 하나도 없고 단면 면만 남았거나(열린 원본을 자를 때 속이 빈 칸에 납작한 단면 조각만 생긴다 — 두께 0),
    (원본이 막힌 메시일 때) 부피가 Cut.EmptyVolume 미만. (막힌 원본의 속 찬 칸은 단면 면만으로 이뤄진 정상 칸이다 → 단면만 있다는 이유로 빼지 않는다.)"""
    if stat["Triangles"] < int(cfg["Cut"]["EmptyMinTriangles"]):
        return True
    if not watertight and int(stat.get("SurfaceTriangles", 1)) <= 0:
        return True
    return watertight and abs(stat["Volume"]) < float(cfg["Cut"]["EmptyVolume"])


def check_plane_count(planes: dict) -> None:
    """방어: 평면 좌표가 오름차순이 아니면(격자 계획 오류) 오류."""
    for axis_name in ("X", "Y", "Z"):
        coords = planes[axis_name]
        if any(coords[i] >= coords[i + 1] for i in range(len(coords) - 1)):
            raise FractureError("BadInput", f"자르는 평면 {axis_name} 가 오름차순이 아니다: {coords}")
