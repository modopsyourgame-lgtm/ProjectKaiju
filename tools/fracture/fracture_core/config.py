"""설정 읽기. 설정 정본은 src/shared/Config/Fracture.luau 이고 scripts/fracture.luau 가 그 표를 그대로 JSON 으로 쓴다(키 이름·구조 동일). 여기에 숫자를 복제하지 않는다.

이 모듈이 아는 것은 '어떤 키가 어떤 종류(양의 정수·양수·문자열…)여야 하는가'뿐이다(스키마). 값 자체는 JSON 이 정한다.
"""
from __future__ import annotations

import json
import math

from .errors import FractureError

# 종류: posint(1 이상 정수) · nonnegint(0 이상 정수) · pos(0 보다 큰 유한 수) · nonneg(0 이상 유한 수) · num(유한 수) · str(비어 있지 않은 문자열) · bool · strlist(비어 있지 않은 문자열 목록)
_SCHEMA: dict = {
    "Manifest": {
        "Version": "posint",
        "MaxPieces": "posint",
        "MaxNameLength": "posint",
        "BoundsTolerance": "nonneg",
        "VolumeTolerance": "nonneg",
        "MaxErrors": "posint",
    },
    "Input": {
        "Directory": "str",
        "MinHeightStuds": "pos",
        "MaxHeightStuds": "pos",
        "MinFloors": "posint",
        "MaxFloors": "posint",
        "DefaultFloorHeight": "pos",
        "NameReserve": "nonnegint",
        "MaxGlbBytes": "posint",
    },
    "Scale": {"MetersPerStud": "pos", "MergeDistanceRatio": "pos"},
    "Decimate": {"TargetTriangles": "posint", "TargetTolerance": "nonneg", "MinRatio": "pos"},
    "Grid": {"PieceWidth": "pos", "MaxCellsPerFloor": "posint", "MaxCells": "posint"},
    "Cut": {
        "CapMaterialName": "str",
        "PlaneNudge": "pos",
        "CoplanarEpsilon": "pos",
        "EmptyMinTriangles": "nonnegint",
        "EmptyVolume": "nonneg",
        "ContactMinArea": "nonneg",
    },
    "Merge": {"MinVolumeRatio": "nonneg", "MaxIterations": "nonnegint"},
    "Piece": {"MaxTriangles": "posint", "MaxDecimateRetries": "nonnegint", "RetryRatioStep": "pos", "MinExtent": "nonneg"},
    "Support": {"SupportSpread": "nonnegint", "FootprintOverlapMin": "nonneg"},
    "Checks": {"BoundsErrorRatio": "pos", "VolumeTolerance": "nonneg", "CenterTolerance": "pos", "FbxRoundTrip": "bool"},
    "Output": {
        "Directory": "str",
        "DecimalPlaces": "nonnegint",
        "Fbx": {"AxisForward": "str", "AxisUp": "str", "GlobalScale": "pos"},
    },
    "Preview": {
        "Directory": "str",
        "Width": "posint",
        "Height": "posint",
        "Samples": "posint",
        "EngineOrder": "strlist",
        "AzimuthDegrees": "num",
        "ElevationDegrees": "num",
        "FitMargin": "pos",
        "ExplodeRadialRatio": "nonneg",
        "ExplodeFloorLiftRatio": "nonneg",
    },
    "Timeouts": {
        "BlenderSeconds": "pos",
        "BuildingSeconds": "pos",
        "SelftestSeconds": "pos",
        "VersionSeconds": "pos",
        "InstallSeconds": "pos",
    },
    "Samples": {
        "Directory": "str",
        "Box": {
            "Name": "str",
            "HeightStuds": "pos",
            "Floors": "posint",
            "Width": "pos",
            "Depth": "pos",
            "WallThickness": "pos",
            "SlabThickness": "pos",
        },
        "LTower": {
            "Name": "str",
            "HeightStuds": "pos",
            "Floors": "posint",
            "WingAWidth": "pos",
            "WingADepth": "pos",
            "WingBWidth": "pos",
            "WingBDepth": "pos",
            "BodyFloors": "posint",
            "TowerSize": "pos",
            "WallThickness": "pos",
            "SlabThickness": "pos",
        },
    },
}

_MAX_DECIMAL_PLACES = 12  # 반올림 자리 상한(float 정밀도 한계 안쪽)


def load_config(path: str) -> dict:
    """JSON 파일 → dict. 파일이 없거나 깨졌으면 FractureError("BadInput", ...)."""
    try:
        with open(path, "r", encoding="utf-8-sig") as handle:
            data = json.load(handle)
    except FileNotFoundError:
        raise FractureError("BadInput", f"설정 파일이 없다: {path}") from None
    except (OSError, UnicodeDecodeError) as exc:
        raise FractureError("BadInput", f"설정 파일을 읽을 수 없다: {path} ({exc})") from None
    except ValueError as exc:  # json.JSONDecodeError
        raise FractureError("BadInput", f"설정 파일이 JSON 이 아니다: {path} ({exc})") from None
    if not isinstance(data, dict):
        raise FractureError("BadInput", f"설정 파일의 최상위가 객체가 아니다: {path}")
    return data


def _is_num(value) -> bool:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return False
    try:
        return math.isfinite(value)
    except OverflowError:
        return False


def _is_int(value) -> bool:
    return _is_num(value) and value == math.floor(value)


def _kind_problem(kind: str, value):
    """값이 종류에 맞지 않으면 사유 문구, 맞으면 None."""
    if kind == "str":
        return None if isinstance(value, str) and value != "" else "비어 있지 않은 문자열이어야 한다"
    if kind == "bool":
        return None if isinstance(value, bool) else "불리언이어야 한다"
    if kind == "strlist":
        ok = isinstance(value, list) and len(value) > 0 and all(isinstance(v, str) and v != "" for v in value)
        return None if ok else "비어 있지 않은 문자열 목록이어야 한다"
    if kind == "num":
        return None if _is_num(value) else "유한한 수여야 한다"
    if kind == "pos":
        return None if _is_num(value) and value > 0 else "0 보다 큰 유한한 수여야 한다"
    if kind == "nonneg":
        return None if _is_num(value) and value >= 0 else "0 이상의 유한한 수여야 한다"
    if kind == "posint":
        return None if _is_int(value) and value >= 1 else "1 이상의 정수여야 한다"
    if kind == "nonnegint":
        return None if _is_int(value) and value >= 0 else "0 이상의 정수여야 한다"
    raise ValueError(f"알 수 없는 종류: {kind}")


def _walk(schema: dict, data, path: str, problems: list) -> None:
    if not isinstance(data, dict):
        problems.append(f"{path}: 섹션(객체)이 없다")
        return
    for key, kind in schema.items():
        where = f"{path}.{key}"
        if key not in data:
            problems.append(f"{where}: 키가 없다")
        elif isinstance(kind, dict):
            _walk(kind, data[key], where, problems)
        else:
            reason = _kind_problem(kind, data[key])
            if reason is not None:
                problems.append(f"{where}: {reason}")


def check_config(cfg: dict) -> list[str]:
    """필수 섹션(Manifest Input Scale Decimate Grid Cut Merge Piece Support Checks Output Preview Timeouts Samples)·키·타입·범위(양수 등)를 확인한다. 문제 문구 목록(비면 정상).

    종류 점검이 모두 통과해야 키 사이 관계(최소 <= 최대 등)를 본다."""
    if not isinstance(cfg, dict):
        return ["설정이 객체가 아니다"]
    problems: list = []
    for section, schema in _SCHEMA.items():
        if section in cfg:
            _walk(schema, cfg[section], section, problems)
        else:
            problems.append(f"{section}: 섹션이 없다")
    if problems:
        return problems

    def relation(ok: bool, text: str) -> None:
        if not ok:
            problems.append(text)

    inp, dec, cut = cfg["Input"], cfg["Decimate"], cfg["Cut"]
    relation(inp["MinHeightStuds"] <= inp["MaxHeightStuds"], "Input.MinHeightStuds 는 MaxHeightStuds 이하여야 한다")
    relation(inp["MinFloors"] <= inp["MaxFloors"], "Input.MinFloors 는 MaxFloors 이하여야 한다")
    relation(inp["NameReserve"] < cfg["Manifest"]["MaxNameLength"], "Input.NameReserve 는 Manifest.MaxNameLength 보다 작아야 한다")
    relation(dec["MinRatio"] <= 1, "Decimate.MinRatio 는 1 이하여야 한다")
    relation(cfg["Merge"]["MinVolumeRatio"] <= 1, "Merge.MinVolumeRatio 는 1 이하여야 한다")
    relation(cfg["Piece"]["RetryRatioStep"] < 1, "Piece.RetryRatioStep 는 1 보다 작아야 한다")
    relation(cfg["Output"]["DecimalPlaces"] <= _MAX_DECIMAL_PLACES, f"Output.DecimalPlaces 는 {_MAX_DECIMAL_PLACES} 이하여야 한다")
    relation(cfg["Checks"]["BoundsErrorRatio"] < 1, "Checks.BoundsErrorRatio 는 1 보다 작아야 한다")
    relation(cut["PlaneNudge"] > cut["CoplanarEpsilon"], "Cut.PlaneNudge 는 Cut.CoplanarEpsilon 보다 커야 한다(평면 판정이 구분되지 않는다)")
    relation(-90 < cfg["Preview"]["ElevationDegrees"] < 90, "Preview.ElevationDegrees 는 -90 ~ 90 사이(열린 구간)여야 한다")
    relation(
        cfg["Samples"]["LTower"]["BodyFloors"] < cfg["Samples"]["LTower"]["Floors"],
        "Samples.LTower.BodyFloors 는 Floors 보다 작아야 한다(탑 층이 있어야 한다)",
    )
    return problems
