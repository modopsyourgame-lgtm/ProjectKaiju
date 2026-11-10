"""미리보기 계산(순수). 렌더는 fracture_bpy.preview 가 한다."""
from __future__ import annotations

import math

# 카메라 화각(도). 렌더 쪽이 같은 값으로 카메라를 만든다(camera_plan 이 FieldOfView 로도 돌려준다). 게임플레이 수치가 아니라 미리보기 구도 계산용 상수다.
FIELD_OF_VIEW_DEGREES = 50.0


def explode_offsets(manifest: dict, cfg: dict) -> dict:
    """{ 조각 이름: [dx, dy, dz] } 분해도 이동량(manifest 축, 결정적): 수평 = (조각 중심 - 건물 중심축) × Preview.ExplodeRadialRatio, 수직 = Floor × FloorHeight × Preview.ExplodeFloorLiftRatio.

    건물 중심축 = 건물 로컬 원점의 수직선(x = 0, z = 0, manifest 규약: 원점 = 바닥 중심)."""
    radial = cfg["Preview"]["ExplodeRadialRatio"]
    lift = cfg["Preview"]["ExplodeFloorLiftRatio"]
    floor_height = manifest["FloorHeight"]
    offsets: dict = {}
    for piece in manifest["Pieces"]:
        center = piece["Center"]
        offsets[piece["Name"]] = [
            center["x"] * radial + 0.0,
            piece["Floor"] * floor_height * lift + 0.0,
            center["z"] * radial + 0.0,
        ]
    return offsets


def camera_plan(size: list[float], offsets_extent: list[float], cfg: dict) -> dict:
    """{ Target: [x,y,z], Distance, Azimuth, Elevation }: 건물(분해도면 이동량까지 포함한 경계)이 화면에 들어오는 카메라 방향·거리(Preview.AzimuthDegrees/ElevationDegrees/FitMargin). 원본·분해도가 같은 방향을 쓴다.

    size = 건물 경계 [w, h, d]. offsets_extent = 분해도 이동량의 축별 최대 절대값 [ex, ey, ez](원본 그림이면 [0, 0, 0]):
    포함 경계 = x ∈ [-w/2-ex, w/2+ex], y ∈ [0, h+ey], z ∈ [-d/2-ez, d/2+ez]. Target = 그 경계의 중심.
    Distance = 경계 외접구 반지름 × FitMargin / sin(화면 짧은 쪽 반화각) — 화각은 가로·세로 중 긴 쪽 기준 FIELD_OF_VIEW_DEGREES, 짧은 쪽은 Preview.Width/Height 비율로 줄인다.
    Azimuth·Elevation 은 도(degree) 그대로, Direction = 대상에서 카메라로 향하는 단위 벡터(manifest 축): [sin(az)·cos(el), sin(el), -cos(az)·cos(el)] (방위각 0 = -z 쪽에서 +z 를 본다, +x 방향으로 돈다).
    추가 반환: Radius(외접구 반지름), FieldOfView(도, 긴 쪽), Position(= Target + Direction × Distance)."""
    preview = cfg["Preview"]
    w, h, d = (float(v) for v in size)
    ex, ey, ez = (abs(float(v)) for v in offsets_extent)
    mn = [-w / 2 - ex, 0.0, -d / 2 - ez]
    mx = [w / 2 + ex, h + ey, d / 2 + ez]
    target = [(mn[i] + mx[i]) / 2 for i in range(3)]
    radius = 0.5 * math.sqrt(sum((mx[i] - mn[i]) ** 2 for i in range(3)))
    ratio = min(preview["Width"], preview["Height"]) / max(preview["Width"], preview["Height"])
    half_long = math.radians(FIELD_OF_VIEW_DEGREES) / 2
    half_short = math.atan(math.tan(half_long) * ratio)
    distance = radius * preview["FitMargin"] / math.sin(half_short)
    azimuth = float(preview["AzimuthDegrees"])
    elevation = float(preview["ElevationDegrees"])
    az, el = math.radians(azimuth), math.radians(elevation)
    direction = [math.sin(az) * math.cos(el), math.sin(el), -math.cos(az) * math.cos(el)]
    return {
        "Target": target,
        "Distance": distance,
        "Azimuth": azimuth,
        "Elevation": elevation,
        "Direction": direction,
        "Position": [target[i] + direction[i] * distance for i in range(3)],
        "Radius": radius,
        "FieldOfView": FIELD_OF_VIEW_DEGREES,
    }
