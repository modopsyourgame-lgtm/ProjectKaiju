"""병합 계획(처리 4단계, 순수). Blender 가 칸마다 자른 결과(CellStat)를 받아 '어느 칸들을 한 조각으로 합칠지'만 정한다. 메시 합치기는 fracture_bpy.pieces."""
from __future__ import annotations

# CellStat = { Key: [iy, ix, iz], Triangles: int, Volume: float, Min: [x,y,z], Max: [x,y,z],
#              Contacts: { "+x": 면적, "-x": …, "+y": …, "-y": …, "+z": …, "-z": … },  # 그 칸 메시의 단면(Interior 면)이 각 방향 칸 경계 평면 위에 만든 면적
#              OpenCapEdges: int }                                                       # 단면 평면 위에서 열려 있는 가장자리 수(0 이어야 막힌 것)
# 두 이웃 칸 사이 접촉 면적 = min(한 칸의 해당 방향 Contacts, 맞은편 칸의 반대 방향 Contacts). Cut.ContactMinArea 이상이면 '맞닿았다'.

# 방향 이름 → (축 번호 0=iy 1=ix 2=iz 가 아니라 Key 의 자리, 부호). Key = (iy, ix, iz). +y = 위층(iy+1), +x = ix+1, +z = iz+1.
_AXES = (("x", 1), ("y", 0), ("z", 2))  # (방향 글자, Key 안의 자리)
_OPPOSITE = {"+": "-", "-": "+"}


def key_of(cell: dict) -> tuple[int, int, int]:
    iy, ix, iz = cell["Key"]
    return int(iy), int(ix), int(iz)


def pair_contact_area(a: dict, b: dict) -> float:
    """격자에서 면으로 이웃한 두 칸의 접촉 면적 = min(a 의 해당 방향 Contacts, b 의 반대 방향 Contacts). 이웃이 아니면 0."""
    ka, kb = key_of(a), key_of(b)
    diff = [kb[i] - ka[i] for i in range(3)]
    if sorted(abs(v) for v in diff) != [0, 0, 1]:
        return 0.0
    for letter, slot in _AXES:
        if diff[slot] != 0:
            sign = "+" if diff[slot] > 0 else "-"
            area_a = float((a.get("Contacts") or {}).get(sign + letter, 0.0))
            area_b = float((b.get("Contacts") or {}).get(_OPPOSITE[sign] + letter, 0.0))
            return min(area_a, area_b)
    return 0.0


def adjacent_pairs(cells: list[dict]) -> list[tuple[tuple, tuple, float]]:
    """칸 목록에서 면으로 이웃한 쌍 (키 A, 키 B, 접촉 면적)을 키 순으로(각 쌍은 A < B 한 번만). 접촉 면적이 0 인 쌍도 포함한다."""
    by_key = {key_of(cell): cell for cell in cells}
    pairs = []
    for key in sorted(by_key):
        for _, slot in _AXES:
            other = list(key)
            other[slot] += 1
            other_key = tuple(other)
            if other_key in by_key:
                pairs.append((key, other_key, pair_contact_area(by_key[key], by_key[other_key])))
    return pairs


def plan_merges(cells: list[dict], plan: dict, cfg: dict) -> dict:
    """cells = 빈 칸을 뺀 CellStat 목록. 반환 { Groups: [ { Primary: [iy,ix,iz], Members: [[iy,ix,iz], …] } ], Warnings: [str] }.
    규칙(결정적): 임계값 = Merge.MinVolumeRatio × 칸 부피 미만인 그룹을 부피 오름차순(동률은 Key 순)으로 처리, 맞닿은 그룹 중 접촉 면적 합이 가장 큰 곳으로 합친다
    (후보 우선순위: 같은 층 → 아래층 → 위층, 동률은 부피 큰 쪽 → Key 순). 합친 결과가 Piece.MaxTriangles 를 넘으면 다음 후보. 후보가 없으면(고립) 그대로 두고 경고.
    Merge.MaxIterations 번까지 반복. Primary = 그룹에서 부피가 가장 큰 칸(동률은 Key 가 작은 쪽) — 조각 이름·Floor 는 Primary 칸의 것.

    세부 해석(문서화된 선택):
    - 후보 정렬 키 = (층 등급, -접촉 면적 합, -후보 부피, 후보 Primary Key). 층 등급: 후보의 Floor(= Primary 의 iy)가 작은 그룹의 Floor 와 같으면 0, 낮으면 1, 높으면 2.
      즉 같은 층 후보가 있으면 접촉 면적이 더 큰 아래·위층 후보가 있어도 같은 층이 먼저다.
    - 그룹 사이 접촉 면적 합 = 두 그룹의 칸 쌍 중 접촉 면적 >= Cut.ContactMinArea 인 쌍의 면적을 더한 값(그 값이 0 보다 크면 '맞닿았다').
    - 한 회전(iteration)에서는 시작 시점의 작은 그룹들을 정해진 순서로 한 번씩 보고(이미 다른 그룹에 흡수됐거나 커져서 작지 않으면 건너뜀), 합친 일이 없으면 끝낸다.
    - 경고: MergeIsolated(맞닿은 그룹이 없음) · MergeTriangleCap(후보가 모두 삼각형 상한을 넘김) · MergeIterationLimit(회전 상한에 걸려 못 끝냄), 형식 'Code: iy=1,ix=2,iz=3'(그룹 Primary)."""
    merge_cfg = cfg["Merge"]
    min_area = cfg["Cut"]["ContactMinArea"]
    max_triangles = cfg["Piece"]["MaxTriangles"]
    threshold = merge_cfg["MinVolumeRatio"] * plan["CellWidthX"] * plan["FloorHeight"] * plan["CellWidthZ"]

    cell_by_key: dict = {}
    for cell in cells:
        key = key_of(cell)
        if key in cell_by_key:
            raise ValueError(f"plan_merges: 같은 칸이 두 번 들어왔다: {key}")
        cell_by_key[key] = cell

    # 그룹 = { Members: set(key), Volume, Triangles, Primary(key) }; group id = 처음 Primary key(안정적인 식별자)
    groups: dict = {}
    group_of: dict = {}
    for key, cell in cell_by_key.items():
        groups[key] = {"Members": {key}, "Volume": float(cell["Volume"]), "Triangles": int(cell["Triangles"]), "Primary": key}
        group_of[key] = key

    # 접촉하는 칸 쌍(면적 >= ContactMinArea 만)을 칸별 인접 목록으로
    adjacency: dict = {key: [] for key in cell_by_key}
    for a, b, area in adjacent_pairs(cells):
        if area >= min_area and area > 0:
            adjacency[a].append((b, area))
            adjacency[b].append((a, area))

    def candidates(gid, respect_cap: bool) -> list:
        """gid 그룹과 맞닿은 그룹들의 정렬된 후보 목록 [(정렬 키, 후보 gid)]."""
        mine = groups[gid]
        sums: dict = {}
        for member in sorted(mine["Members"]):
            for other_key, area in adjacency[member]:
                other_gid = group_of[other_key]
                if other_gid != gid:
                    sums[other_gid] = sums.get(other_gid, 0.0) + area
        ranked = []
        for other_id, area_sum in sums.items():
            other = groups[other_id]
            if respect_cap and mine["Triangles"] + other["Triangles"] > max_triangles:
                continue
            my_floor, other_floor = mine["Primary"][0], other["Primary"][0]
            grade = 0 if other_floor == my_floor else (1 if other_floor < my_floor else 2)
            ranked.append(((grade, -area_sum, -other["Volume"], other["Primary"]), other_id))
        ranked.sort(key=lambda item: item[0])
        return ranked

    def small_groups() -> list:
        return sorted((gid for gid, g in groups.items() if g["Volume"] < threshold), key=lambda gid: (groups[gid]["Volume"], groups[gid]["Primary"]))

    def absorb(into_id, gid) -> None:
        target, source = groups[into_id], groups.pop(gid)
        target["Members"] |= source["Members"]
        target["Volume"] += source["Volume"]
        target["Triangles"] += source["Triangles"]
        for key in source["Members"]:
            group_of[key] = into_id
        # Primary: 부피가 가장 큰 칸(동률 = Key 작은 쪽)
        target["Primary"] = min(target["Members"], key=lambda k: (-float(cell_by_key[k]["Volume"]), k))

    for _ in range(int(merge_cfg["MaxIterations"])):
        merged_any = False
        for gid in small_groups():
            if gid not in groups or groups[gid]["Volume"] >= threshold:
                continue
            ranked = candidates(gid, True)
            if ranked:
                absorb(ranked[0][1], gid)
                merged_any = True
        if not merged_any:
            break

    warnings: list = []
    for gid in small_groups():
        primary = groups[gid]["Primary"]
        label = f"iy={primary[0]},ix={primary[1]},iz={primary[2]}"
        if candidates(gid, False) == []:
            warnings.append(f"MergeIsolated: {label}")
        elif candidates(gid, True) == []:
            warnings.append(f"MergeTriangleCap: {label}")
        else:
            warnings.append(f"MergeIterationLimit: {label}")

    result_groups = [
        {"Primary": list(g["Primary"]), "Members": [list(k) for k in sorted(g["Members"])]}
        for g in sorted(groups.values(), key=lambda g: g["Primary"])
    ]
    return {"Groups": result_groups, "Warnings": warnings}
