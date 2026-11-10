"""격자 계획(처리 3단계)과 이름 규칙. BuildingManifest.generateBox 와 같은 방식: 가로·세로 = PieceWidth 로 올림 균등 분할, 층 = Floors 균등."""
from __future__ import annotations

import math

from .errors import FractureError

# 올림 직전에 빼는 부동소수 잡음 허용치(비율). 48.00000000000001 / 8 처럼 정규화 뒤 생기는 1e-14 수준 오차가 칸을 한 줄 더 만들지 않게 한다. 게임플레이 값이 아니다.
_CEIL_NOISE = 1e-9


def _count(length: float, width: float, limit: int, what: str) -> int:
    """ceil(length / width), 최소 1. 한 줄 칸 수가 limit 을 넘을 만큼 크면 올림 계산 전에 GridTooLarge."""
    ratio = length / width
    if not math.isfinite(ratio) or ratio > limit + 1:
        raise FractureError("GridTooLarge", f"{what} 방향 칸 수가 한 층 상한 {limit} 을 넘는다(Grid.PieceWidth 를 키울 것)")
    return max(1, int(math.ceil(ratio - _CEIL_NOISE)))


def _edges(low: float, high: float, count: int) -> list[float]:
    """low..high 를 count 등분한 count+1 개 경계(양 끝은 정확히 low·high)."""
    edges = [low + (high - low) * i / count for i in range(count + 1)]
    edges[0] = low
    edges[count] = high
    return edges


def plan_grid(cfg: dict, size: list[float], floors: int) -> dict:
    """size = 건물 경계 [w, h, d]. 반환 GridPlan:
    { Nx, Nz, Floors, FloorHeight(= h / floors), CellWidthX(= w / Nx), CellWidthZ(= d / Nz), CellsPerFloor, CellCount, NumberDigits(= max(2, len(str(Nx*Nz)))),
      XEdges: [Nx+1] (건물 로컬 -w/2..w/2), YEdges: [floors+1] (0..h), ZEdges: [Nz+1] (-d/2..d/2) }.
    Nx*Nz > Grid.MaxCellsPerFloor 또는 전체 칸 > Grid.MaxCells 이면 FractureError("GridTooLarge", PieceWidth 를 키우라는 안내 포함)."""
    if len(size) != 3 or not all(isinstance(v, (int, float)) and math.isfinite(v) and v > 0 for v in size):
        raise FractureError("BadInput", f"건물 크기는 유한한 양수 [w, h, d] 여야 한다: {size}")
    if isinstance(floors, bool) or not isinstance(floors, int) or floors < 1:
        raise FractureError("BadInput", f"층 수는 1 이상의 정수여야 한다: {floors}")
    grid = cfg["Grid"]
    width = grid["PieceWidth"]
    per_floor_limit = grid["MaxCellsPerFloor"]
    w, h, d = float(size[0]), float(size[1]), float(size[2])
    nx = _count(w, width, per_floor_limit, "X")
    nz = _count(d, width, per_floor_limit, "Z")
    per_floor = nx * nz
    total = per_floor * floors
    if per_floor > per_floor_limit:
        raise FractureError(
            "GridTooLarge", f"한 층 칸 수 {nx}x{nz}={per_floor} 가 상한 {per_floor_limit} 을 넘는다(Grid.PieceWidth {width} 를 키울 것)"
        )
    if total > grid["MaxCells"]:
        raise FractureError(
            "GridTooLarge", f"전체 칸 수 {floors}x{per_floor}={total} 가 상한 {grid['MaxCells']} 을 넘는다(Grid.PieceWidth {width} 를 키울 것)"
        )
    return {
        "Nx": nx,
        "Nz": nz,
        "Floors": floors,
        "FloorHeight": h / floors,
        "CellWidthX": w / nx,
        "CellWidthZ": d / nz,
        "CellsPerFloor": per_floor,
        "CellCount": total,
        "NumberDigits": max(2, len(str(per_floor))),
        "XEdges": _edges(-w / 2, w / 2, nx),
        "YEdges": _edges(0.0, h, floors),
        "ZEdges": _edges(-d / 2, d / 2, nz),
    }


def cut_planes(plan: dict, cfg: dict) -> dict:
    """자르는 평면 좌표(바깥 경계 제외, 안쪽 격자선 + Cut.PlaneNudge): { X: [Nx-1 개], Y: [floors-1 개], Z: [Nz-1 개] } (manifest 축 좌표, 오름차순)."""
    nudge = cfg["Cut"]["PlaneNudge"]
    return {
        "X": [edge + nudge for edge in plan["XEdges"][1:-1]],
        "Y": [edge + nudge for edge in plan["YEdges"][1:-1]],
        "Z": [edge + nudge for edge in plan["ZEdges"][1:-1]],
    }


def cell_number(plan: dict, ix: int, iz: int) -> int:
    """구간 번호(1부터, z 행 우선): iz * Nx + ix + 1. 빈 칸이 있어도 번호는 그대로(조각 이름에 구멍이 생겨도 된다)."""
    if not (0 <= ix < plan["Nx"] and 0 <= iz < plan["Nz"]):
        raise ValueError(f"격자 밖의 칸: ix={ix} iz={iz} (Nx={plan['Nx']} Nz={plan['Nz']})")
    return iz * plan["Nx"] + ix + 1


def piece_name(building: str, floor: int, number: int, digits: int) -> str:
    """'<건물명>_<층 2자리>_<구간 digits 자리>'. 예: SampleBox_00_07. 자리가 모자라면 늘어난다."""
    return f"{building}_{floor:02d}_{number:0{digits}d}"


def cell_box(plan: dict, iy: int, ix: int, iz: int) -> tuple[list[float], list[float]]:
    """칸의 이론 상자(nudge 미적용). 병합 임계값(칸 부피) 계산에 쓴다."""
    if not (0 <= iy < plan["Floors"] and 0 <= ix < plan["Nx"] and 0 <= iz < plan["Nz"]):
        raise ValueError(f"격자 밖의 칸: iy={iy} ix={ix} iz={iz}")
    return (
        [plan["XEdges"][ix], plan["YEdges"][iy], plan["ZEdges"][iz]],
        [plan["XEdges"][ix + 1], plan["YEdges"][iy + 1], plan["ZEdges"][iz + 1]],
    )
