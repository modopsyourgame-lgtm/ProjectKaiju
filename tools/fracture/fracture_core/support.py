"""조각 사이 관계(순수): Neighbors(대칭)·SupportedBy(바로 아래 층 규칙, docs/MANIFEST_FORMAT.md §3)."""
from __future__ import annotations

from .errors import FractureError
from .geom import overlap_area_xz
from .merge import adjacent_pairs, key_of

# PieceIn = { Name: str, Floor: int, Cells: [[iy,ix,iz]…], Min: [x,y,z], Max: [x,y,z], Volume: float, Triangles: int, OpenCapEdges: int }


def build_neighbors(pieces: list[dict], cells: list[dict], cfg: dict) -> dict:
    """{ 조각 이름: 정렬된 이웃 이름 리스트 }. 서로 다른 조각의 칸 쌍이 격자에서 면으로 맞닿고 접촉 면적(merge.py 머리말) >= Cut.ContactMinArea 이면 이웃. 대칭·자기 자신 없음·중복 없음.

    모든 조각이 키로 들어간다(이웃이 없으면 빈 리스트). 어느 조각에도 속하지 않은 칸(cells 에는 있고 pieces 의 Cells 에는 없는)은 무시한다."""
    min_area = cfg["Cut"]["ContactMinArea"]
    owner: dict = {}
    for piece in pieces:
        for cell in piece["Cells"]:
            owner[(int(cell[0]), int(cell[1]), int(cell[2]))] = piece["Name"]
    found: dict = {piece["Name"]: set() for piece in pieces}
    known = [cell for cell in cells if key_of(cell) in owner]
    for key_a, key_b, area in adjacent_pairs(known):
        if area < min_area or area <= 0:
            continue
        name_a, name_b = owner[key_a], owner[key_b]
        if name_a != name_b:
            found[name_a].add(name_b)
            found[name_b].add(name_a)
    return {name: sorted(names) for name, names in found.items()}


def _box(piece: dict) -> tuple:
    return piece["Min"], piece["Max"]


def _center_xz(piece: dict) -> tuple:
    return ((piece["Min"][0] + piece["Max"][0]) / 2, (piece["Min"][2] + piece["Max"][2]) / 2)


def build_supported_by(pieces: list[dict], neighbors: dict, cfg: dict) -> tuple[dict, list[str]]:
    """({ 조각 이름: 받침 이름 리스트 }, 경고들). Floor 0 → []. Floor f >= 1 →
    ① base = Floor f-1 조각 중 XZ 발자국이 Support.FootprintOverlapMin 이상 겹치는 것 ② 같은 Floor(f-1) 이웃(neighbors)을 Support.SupportSpread 번까지 넓혀 추가(권장 규칙)
    ③ ①②가 비면(아래가 비어 있는 돌출) Floor f-1 이웃 중 맞닿은 것 → 없으면 더 아래 층의 XZ 중심이 가장 가까운 조각 1개(경고 'SupportFallback: 이름').
    받침은 항상 더 낮은 Floor 만. 이름순 정렬. 그래도 못 찾으면(아래 조각이 하나도 없음) FractureError("BadInput", ...).

    세부: ③ 의 마지막 단계는 Floor < f-1 의 조각 중 XZ 중심 거리가 가장 가까운 것(동률은 더 높은 Floor → 이름순)이고, 그런 조각이 없으면 Floor f-1 의 가장 가까운 것을 쓴다.
    경고 순서 = 조각 처리 순서(Floor 오름차순 → 이름순). 입력은 바꾸지 않는다."""
    overlap_min = cfg["Support"]["FootprintOverlapMin"]
    spread = int(cfg["Support"]["SupportSpread"])
    ordered = sorted(pieces, key=lambda p: (p["Floor"], p["Name"]))
    by_name = {piece["Name"]: piece for piece in ordered}
    by_floor: dict = {}
    for piece in ordered:
        by_floor.setdefault(piece["Floor"], []).append(piece)

    result: dict = {}
    warnings: list = []
    for piece in ordered:
        floor = piece["Floor"]
        name = piece["Name"]
        if floor <= 0:
            result[name] = []
            continue
        below = by_floor.get(floor - 1, [])
        chosen = set()
        for candidate in below:
            area = overlap_area_xz(_box(piece), _box(candidate))
            if area > 0 and area >= overlap_min:  # 닿기만 한 것(면적 0)은 겹침이 아니다
                chosen.add(candidate["Name"])
        if chosen:
            frontier = set(chosen)
            for _ in range(spread):
                grown = set()
                for support_name in frontier:
                    for other in neighbors.get(support_name, []):
                        if other in by_name and by_name[other]["Floor"] == floor - 1 and other not in chosen:
                            grown.add(other)
                chosen |= grown
                frontier = grown
                if not frontier:
                    break
        else:
            touching = [other for other in neighbors.get(name, []) if other in by_name and by_name[other]["Floor"] == floor - 1]
            if touching:
                chosen = set(touching)
                warnings.append(f"SupportFallback: {name}")
            else:
                lower = [p for f, group in by_floor.items() if f < floor - 1 for p in group]
                if not lower:
                    lower = list(below)
                if not lower:
                    raise FractureError("BadInput", f"조각 {name} (Floor {floor}) 아래에 받칠 수 있는 조각이 하나도 없다")
                cx, cz = _center_xz(piece)

                def distance_key(p: dict):
                    px, pz = _center_xz(p)
                    return ((px - cx) ** 2 + (pz - cz) ** 2, -p["Floor"], p["Name"])

                chosen = {min(lower, key=distance_key)["Name"]}
                warnings.append(f"SupportFallback: {name}")
        result[name] = sorted(chosen)
    return result, warnings
