"""작은 기하 도우미(벡터 = 길이 3 리스트, 상자 = (min, max) 쌍). manifest 축 기준."""
from __future__ import annotations


def box_union(boxes: list[tuple[list[float], list[float]]]) -> tuple[list[float], list[float]]:
    """상자들의 합집합 경계(비면 ValueError)."""
    if len(boxes) == 0:
        raise ValueError("box_union: 상자가 하나도 없다")
    mins = [min(box[0][axis] for box in boxes) for axis in range(3)]
    maxs = [max(box[1][axis] for box in boxes) for axis in range(3)]
    return mins, maxs


def box_volume(mn: list[float], mx: list[float]) -> float:
    """상자 부피(한 변이 뒤집혀 있으면 그 변은 0 으로 본다)."""
    volume = 1.0
    for axis in range(3):
        volume *= max(0.0, mx[axis] - mn[axis])
    return volume


def overlap_area_xz(a: tuple[list[float], list[float]], b: tuple[list[float], list[float]]) -> float:
    """두 상자의 XZ 평면 겹침 면적(겹치지 않으면 0). 닿기만 하면(겹침 폭 0) 0."""
    dx = min(a[1][0], b[1][0]) - max(a[0][0], b[0][0])
    dz = min(a[1][2], b[1][2]) - max(a[0][2], b[0][2])
    if dx <= 0 or dz <= 0:
        return 0.0
    return dx * dz


def axis_error_ratio(a: tuple[list[float], list[float]], b: tuple[list[float], list[float]]) -> float:
    """두 경계 상자의 축별 min·max 차이 중 최댓값 / 해당 축의 b 길이(0 이면 절대 차이). '경계 일치 오차(1% 이내)' 검사에 쓴다."""
    worst = 0.0
    for axis in range(3):
        length = b[1][axis] - b[0][axis]
        for diff in (abs(a[0][axis] - b[0][axis]), abs(a[1][axis] - b[1][axis])):
            ratio = diff / length if length > 0 else diff
            worst = max(worst, ratio)
    return worst
