"""병합 실행·조각 삼각형 상한·PieceIn 만들기(bpy 전용). 계약: docs/stages/stage-9b.md §3.5.

- merge.plan_merges 가 정한 그룹마다: 그룹 안에서 서로 맞닿은 칸 쌍이 공유한 평면 위의 'Interior' 면을 양쪽 모두 지우고(`remove_shared_caps`),
  메시를 이어 붙인 뒤 지워진 면의 가장자리 정점만 병합한다(그래서 합친 조각도 막힌 덩어리 = OpenCapEdges 0). 합칠 칸이 없는(단독) 그룹은 칸 메시를 그대로 쓴다.
- 조각 삼각형이 Piece.MaxTriangles 를 넘으면 그 조각만 Decimate 를 다시 한다(재시도마다 ratio × Piece.RetryRatioStep, 최대 Piece.MaxDecimateRetries 번). 못 맞추면 그대로 두고 PieceTriangleCap 검사가 실패로 보고한다(임의로 모양을 깎지 않는다).
- PieceIn = { Name, Floor, Cells, Min, Max, Volume, Triangles, OpenCapEdges } + 내부용 Bm(조각 bmesh). 이름 = grid.piece_name(건물, Primary 칸의 층, 구간 번호, 자리 수).
"""
from __future__ import annotations

import bmesh
import bpy
from fracture_core import grid

from . import cutter
from .scene import bm_to_mesh, collapse_decimate, component_count, manifest_bounds, remove_loose, signed_volume, triangle_count

# 방향 이름 → (iy, ix, iz) 변화량(merge.py 의 +y = 위층, +x = ix + 1, +z = iz + 1)
_DELTAS = {"+x": (0, 1, 0), "-x": (0, -1, 0), "+y": (1, 0, 0), "-y": (-1, 0, 0), "+z": (0, 0, 1), "-z": (0, 0, -1)}


def remove_shared_caps(bm, key: tuple, members: set, plan: dict, planes: dict, cfg: dict, cap_slot: int) -> None:
    """칸 key 의 메시에서, 같은 그룹(members)의 이웃과 공유한 평면 위 Interior 면을 지운다. 지운 면의 가장자리에 남은 정점에 tag 를 단다(병합 후보).
    (tag 는 다른 정점을 지워도 유지된다 — 정점 번호는 삭제하면 바뀌므로 번호로 기억하지 않는다.)"""
    eps = float(cfg["Cut"]["CoplanarEpsilon"])
    own = cutter.cell_planes(key, plan, planes)
    for vert in bm.verts:
        vert.tag = False
    for name, (axis, coord) in own.items():
        delta = _DELTAS[name]
        neighbor = (key[0] + delta[0], key[1] + delta[1], key[2] + delta[2])
        if neighbor not in members:
            continue
        faces = [face for face in bm.faces if face.material_index == cap_slot and cutter.face_on_plane(face, axis, coord, eps)]
        if not faces:
            continue
        touched = {vert for face in faces for vert in face.verts}
        bmesh.ops.delete(bm, geom=faces, context="FACES")
        for vert in touched:
            if vert.is_valid:
                vert.tag = True


def merge_group(members: list, cells: dict, plan: dict, planes: dict, cfg: dict, cap_slot: int) -> tuple:
    """그룹의 칸 메시들(cells 에서 꺼내 소유권을 가져온다)을 하나의 bmesh 로 합친다. 반환 (bmesh, 합치기 전 칸들의 덩어리 수 최댓값)."""
    if len(members) == 1:
        return cells.pop(members[0]), 0
    eps = float(cfg["Cut"]["CoplanarEpsilon"])
    member_set = set(members)
    merged = bmesh.new()
    candidates: list = []  # 합친 bmesh 에서의 정점 번호
    most_components = 0
    for key in sorted(members):
        part = cells.pop(key)
        most_components = max(most_components, component_count(part))
        remove_shared_caps(part, key, member_set, plan, planes, cfg, cap_slot)
        part.verts.index_update()
        local_indices = [vert.index for vert in part.verts if vert.tag]
        offset = len(merged.verts)
        temp = bm_to_mesh(part, "FractureMergeTmp", [])
        part.free()
        merged.from_mesh(temp)
        bpy.data.meshes.remove(temp)
        candidates.extend(offset + index for index in local_indices)
    merged.verts.ensure_lookup_table()
    weld = [merged.verts[index] for index in sorted(set(candidates))]
    if weld:
        bmesh.ops.remove_doubles(merged, verts=weld, dist=eps * cutter.WELD_FRACTION)
        cutter.stitch_open_edges(merged, eps, {vert for vert in weld if vert.is_valid})
    remove_loose(merged)
    merged.verts.ensure_lookup_table()
    merged.faces.ensure_lookup_table()
    return merged, most_components


def _keeps_shape(before: dict, after_bm, table: dict, cfg: dict, watertight: bool) -> bool:
    """감소 결과가 조각의 모양을 지켰는가: 열린 단면 가장자리가 늘지 않고, 경계 상자가 Checks.BoundsErrorRatio 이내이며,
    (원본이 막힌 메시면) 부피 변화가 Checks.VolumeTolerance 이내. 못 지키면 그 감소는 버린다(임의로 모양을 깎지 않는다)."""
    if len(after_bm.faces) == 0:
        return False
    eps = float(cfg["Cut"]["CoplanarEpsilon"])
    if cutter.count_open_cap_edges(after_bm, table, eps) > before["OpenCapEdges"]:
        return False
    mn, mx = manifest_bounds(after_bm)
    ratio = float(cfg["Checks"]["BoundsErrorRatio"])
    for axis in range(3):
        extent = max(before["Max"][axis] - before["Min"][axis], 1e-9)
        if abs(mn[axis] - before["Min"][axis]) > extent * ratio or abs(mx[axis] - before["Max"][axis]) > extent * ratio:
            return False
    if watertight and before["Volume"] > 0:
        if abs(abs(signed_volume(after_bm)) - before["Volume"]) > before["Volume"] * float(cfg["Checks"]["VolumeTolerance"]):
            return False
    return True


def reduce_to_cap(bm, cfg: dict, table: dict, watertight: bool):
    """조각 삼각형이 상한(Piece.MaxTriangles)을 넘으면 Decimate 를 반복해 줄인다(재시도마다 ratio × Piece.RetryRatioStep, 최대 Piece.MaxDecimateRetries 번).
    모양을 지키지 못하는 감소(_keeps_shape)는 버리고 멈춘다 → 상한을 못 맞추면 그대로 돌려주고 PieceTriangleCap 검사가 실패로 보고한다. 반환: bm(감소했으면 새 bm, 원래 bm 은 해제)."""
    cap = int(cfg["Piece"]["MaxTriangles"])
    count = triangle_count(bm)
    if count <= cap:
        return bm
    step = float(cfg["Piece"]["RetryRatioStep"])
    mn, mx = manifest_bounds(bm)
    before = {
        "Min": mn,
        "Max": mx,
        "Volume": abs(signed_volume(bm)),
        "OpenCapEdges": cutter.count_open_cap_edges(bm, table, float(cfg["Cut"]["CoplanarEpsilon"])),
    }
    current = bm
    for attempt in range(int(cfg["Piece"]["MaxDecimateRetries"]) + 1):
        ratio = min(1.0, (cap / count) * (step**attempt))
        reduced = collapse_decimate(current, [], ratio)
        if reduced is None:
            break
        if not _keeps_shape(before, reduced, table, cfg, watertight):
            reduced.free()
            break
        if current is not bm:
            current.free()
        current = reduced
        count = triangle_count(current)
        if count <= cap:
            break
    if current is not bm:
        bm.free()
    return current


def _make_piece(bm, members: list, primary: tuple, plan: dict, cfg: dict, table: dict, building: str, watertight: bool, warnings: list) -> dict:
    """조각 bmesh(이미 합치고 상한까지 줄인 것) → PieceIn(+ 내부용 Bm·ExtentOk)."""
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    name = grid.piece_name(building, primary[0], grid.cell_number(plan, primary[1], primary[2]), plan["NumberDigits"])
    mn, mx = manifest_bounds(bm)
    volume = abs(signed_volume(bm))
    box = max(0.0, mx[0] - mn[0]) * max(0.0, mx[1] - mn[1]) * max(0.0, mx[2] - mn[2])
    min_extent = float(cfg["Piece"]["MinExtent"])
    extent_ok = all(mx[i] - mn[i] >= min_extent for i in range(3))
    if volume <= 0.0 and not watertight and extent_ok:  # 열린 원본의 조각은 부피가 의미 없을 수 있다 → 상자 부피로 대신하고 경고(막힌 원본에서 0 이면 그대로 0 → NoEmptyPieces 가 잡는다)
        volume = box
        warnings.append(f"VolumeEstimated: {name}")
    return {
        "Name": name,
        "Floor": primary[0],
        "Cells": [list(member) for member in sorted(members)],
        "Min": mn,
        "Max": mx,
        "Volume": volume,
        "Triangles": triangle_count(bm),
        "OpenCapEdges": cutter.count_open_cap_edges(bm, table, float(cfg["Cut"]["CoplanarEpsilon"])),
        "ExtentOk": extent_ok,
        "Bm": bm,
    }


def build_pieces(groups: list, cells: dict, plan: dict, planes: dict, cfg: dict, cap_slot: int, building: str, budget, watertight: bool) -> tuple:
    """병합 그룹 → (PieceIn 목록(그룹 Primary 순), 경고 목록). cells 의 bmesh 는 조각으로 넘어가 비워진다.
    합친 조각의 단면이 틈 없이 이어지지 않으면(OpenCapEdges > 0 — 열린 원본은 칸들의 합보다 늘었을 때: 두 칸의 단면 정점이 어긋난 극단적인 경우) 그 그룹은 합치지 않고 칸마다 따로 둔다(경고 MergeFallback).
    불량 manifest 보다 작은 조각이 낫다 — 부피 기준 미만 조각이 남는 것은 경고로 알린다."""
    table = cutter.plane_table(planes)
    warnings: list = []
    pieces: list = []
    for group in groups:
        budget.check("Merge")
        members = [tuple(int(v) for v in member) for member in group["Members"]]
        primary = tuple(int(v) for v in group["Primary"])
        backups = {key: cells[key].copy() for key in members} if len(members) > 1 else {}
        # 열린 원본이면 칸 자체에 원래부터 열린 단면 가장자리가 있다(바닥·한 면이 없는 원본) → 합쳐서 그보다 늘었을 때만 '이어지지 않음'으로 본다. 막힌 원본의 허용치는 0.
        allowed_open = 0 if watertight else sum(cutter.count_open_cap_edges(cells[key], table, float(cfg["Cut"]["CoplanarEpsilon"])) for key in members)
        bm, most_components = merge_group(members, cells, plan, planes, cfg, cap_slot)
        bm = reduce_to_cap(bm, cfg, table, watertight)
        piece = _make_piece(bm, members, primary, plan, cfg, table, building, watertight, warnings)
        if len(members) > 1 and piece["OpenCapEdges"] > allowed_open:
            warnings.append(f"MergeFallback: {piece['Name']} (칸 {len(members)}개의 단면이 이어지지 않아 합치지 않고 칸마다 따로 둔다)")
            bm.free()
            for key in sorted(backups):
                single = reduce_to_cap(backups[key], cfg, table, watertight)
                _add_piece(pieces, _make_piece(single, [key], key, plan, cfg, table, building, watertight, warnings), watertight, warnings)
            continue
        for backup in backups.values():
            backup.free()
        if len(members) > 1 and component_count(bm) > most_components:  # 합친 칸들이 이어지지 않아 덩어리가 늘었다(떨어진 부분은 허용하되 경고)
            warnings.append(f"PieceDisconnected: {piece['Name']}")
        _add_piece(pieces, piece, watertight, warnings)
    return pieces, warnings


def _add_piece(pieces: list, piece: dict, watertight: bool, warnings: list) -> None:
    """조각을 목록에 넣는다. 열린 원본에서 두께가 없는 납작한 조각(한 변 < Piece.MinExtent — 바닥·지붕처럼 한 장짜리 면만 있는 칸이고 합칠 이웃도 없다)은 manifest 에 넣을 수 없어 버리고 경고한다.
    막힌 원본에서는 그런 조각이 나오면 버그이므로 그대로 두어 NoEmptyPieces 가 실패로 잡는다."""
    if not watertight and not piece["ExtentOk"]:
        warnings.append(f"ThinPieceDropped: {piece['Name']}")
        piece["Bm"].free()
        return
    pieces.append(piece)


def piece_mesh(piece: dict, materials: list, cap_material) -> object:
    """조각 bmesh → 새 Mesh 데이터(bmesh 는 건드리지 않는다). 실제로 쓰이는 재질 슬롯만 남긴다(원래 재질 순서 유지, 'Interior' 는 마지막). 이름 = 조각 이름.
    cap_material = Interior 재질(= 슬롯 len(materials))."""
    work = piece["Bm"].copy()
    all_materials = list(materials) + [cap_material]
    used = sorted({face.material_index for face in work.faces})
    remap = {old: new for new, old in enumerate(used)}
    for face in work.faces:
        face.material_index = remap[face.material_index]
    mesh = bm_to_mesh(work, piece["Name"], [all_materials[index] for index in used])
    work.free()
    return mesh
