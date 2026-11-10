"""manifest 조립·자체 검증(순수). 형식 정본 = src/shared/Logic/BuildingManifest.luau 머리말·docs/MANIFEST_FORMAT.md."""
from __future__ import annotations

import json
import math
import re

_NAME_RE = re.compile(r"[A-Za-z0-9_#\-]+")  # BuildingManifest 의 NAME_PATTERN 과 같다. re.fullmatch 로만 쓴다
_VERSION_KEYS = ("Version", "Name", "Size", "Floors", "FloorHeight", "Pieces")
_PIECE_KEYS = ("Name", "Center", "Size", "Volume", "Floor", "Neighbors", "SupportedBy")


def _round(value: float, places: int) -> float:
    """반올림(-0.0 은 0.0 으로)."""
    return round(float(value), places) + 0.0


def _box_volume(size: dict) -> float:
    return size["x"] * size["y"] * size["z"]


def assemble_manifest(
    name: str,
    size: list[float],
    floors: int,
    floor_height: float,
    pieces: list[dict],
    neighbors: dict,
    supported_by: dict,
    cfg: dict,
) -> dict:
    """PieceIn 목록 → manifest dict(Version, Name, Size{x,y,z}, Floors, FloorHeight, Pieces[순서 = 조각 번호]).
    조각: Name, Center = 상자 중심, Size = 상자 크기(PieceIn Min/Max), Volume = min(PieceIn.Volume, Size 상자 부피)(**Output.DecimalPlaces 로 반올림한 뒤** 다시 min — validate 의 상자 부피 상한을 넘지 않게),
    Floor, Neighbors, SupportedBy. 순서: Floor 오름차순 → 조각 이름순. Size/Center/Volume 은 Output.DecimalPlaces 로 반올림.

    Volume 은 (반올림 전 상자 부피와의 min) → 반올림 → (반올림한 Size 의 상자 부피와의 min; 그 값으로 줄어들 때는 자리 수 아래로 내림)."""
    places = int(cfg["Output"]["DecimalPlaces"])
    scale = 10**places
    out_pieces = []
    for piece in sorted(pieces, key=lambda p: (p["Floor"], p["Name"])):
        mn, mx = piece["Min"], piece["Max"]
        raw_size = [mx[i] - mn[i] for i in range(3)]
        center = {k: _round((mn[i] + mx[i]) / 2, places) for i, k in enumerate("xyz")}
        box_size = {k: _round(raw_size[i], places) for i, k in enumerate("xyz")}
        raw_box = raw_size[0] * raw_size[1] * raw_size[2]
        volume = _round(min(float(piece["Volume"]), raw_box), places)
        rounded_box = _box_volume(box_size)
        if volume > rounded_box:
            volume = math.floor(rounded_box * scale) / scale
        out_pieces.append(
            {
                "Name": piece["Name"],
                "Center": center,
                "Size": box_size,
                "Volume": volume,
                "Floor": int(piece["Floor"]),
                "Neighbors": sorted(neighbors.get(piece["Name"], [])),
                "SupportedBy": sorted(supported_by.get(piece["Name"], [])),
            }
        )
    return {
        "Version": int(cfg["Manifest"]["Version"]),
        "Name": name,
        "Size": {k: _round(size[i], places) for i, k in enumerate("xyz")},
        "Floors": int(floors),
        "FloorHeight": _round(floor_height, places),
        "Pieces": out_pieces,
    }


# ---------------------------------------------------------------------------
# validate_manifest — Logic/BuildingManifest.validate 의 Python 판(같은 규칙·같은 순서)
# ---------------------------------------------------------------------------


def _is_finite(value) -> bool:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return False
    try:
        return math.isfinite(value)
    except OverflowError:
        return False


def _is_integer(value) -> bool:
    return _is_finite(value) and value == math.floor(value)


def _as_array(value):
    """연속 배열이면 리스트, 아니면 None. Lua 와 같게: 빈 표는 배열이므로 비어 있는 dict 도 빈 배열로 보고,
    JSON null 은 Lua 의 nil 이다: 끝쪽 null 은 그냥 없는 것으로 보고, 가운데 null 은 구멍이라 배열이 아니다."""
    if isinstance(value, (list, tuple)):
        items = list(value)
        while items and items[-1] is None:
            items.pop()
        return None if any(item is None for item in items) else items
    if isinstance(value, dict) and len(value) == 0:
        return []
    return None


def _table(value):
    """Lua 에서는 JSON 배열도 표다(필드가 모두 nil). 필드를 읽는 자리에서는 배열을 빈 dict 로 본다. 표가 아닌 값은 그대로."""
    if isinstance(value, (list, tuple)):
        return {}
    return value


def _is_vec3(value) -> bool:
    return isinstance(value, dict) and all(_is_finite(value.get(k)) for k in "xyz")


def _name_problem(name, max_name_length: int):
    if not isinstance(name, str):
        return "이름이 문자열이 아니다"
    if len(name.encode("utf-8")) < 1 or len(name.encode("utf-8")) > max_name_length:
        return f"이름 길이가 1~{max_name_length} 글자가 아니다"
    if _NAME_RE.fullmatch(name) is None:
        return "이름에 허용되지 않는 문자가 있다(A-Z a-z 0-9 _ # - 만)"
    return None


def _cfg_number(cfg: dict, key: str) -> float:
    value = cfg.get(key) if isinstance(cfg, dict) else None
    if not _is_finite(value):
        raise ValueError(f"Config.Fracture.Manifest.{key} 는 유한한 수여야 한다")
    return value


def validate_manifest(cfg_manifest: dict, manifest: dict) -> list[str]:
    """Logic/BuildingManifest.validate 와 **같은 규칙**의 Python 판(오류 문구 목록, 비면 통과, 최대 MaxErrors 개). cfg_manifest = Config.Fracture.Manifest.
    Version == cfg.Version / Name 1~MaxNameLength 글자 [A-Za-z0-9_#-] / Size 유한 양수 / Floors 정수 >= 1 / FloorHeight 유한 양수 / 조각 수 1..MaxPieces / 조각 이름 유일·같은 문자 규칙 /
    Center·Size 유한, Size > 0 / Volume 유한 > 0 이고 상자 부피 × (1 + VolumeTolerance) 이하 / Floor 정수 0..Floors-1 / 상자가 건물 경계 안(BoundsTolerance 여유) /
    Neighbors·SupportedBy 는 존재하는 조각 이름·자기 자신 없음·중복 없음 / Neighbors 대칭 / SupportedBy 는 모두 더 낮은 Floor / Floor 0 이면 SupportedBy 비어야 하고 Floor >= 1 이면 1개 이상 / Σ Volume > 0.

    JSON 으로 읽은 dict/list 를 그대로 받는다(bool 은 수가 아니다). 문구가 MaxErrors 개를 넘으면 잘라내며, MaxErrors < 1 이어도 실패 시 최소 1개는 돌려준다(통과로 오해되지 않게)."""
    max_errors = max(1, int(_cfg_number(cfg_manifest, "MaxErrors")))
    max_pieces = _cfg_number(cfg_manifest, "MaxPieces")
    max_name_length = int(_cfg_number(cfg_manifest, "MaxNameLength"))
    bounds_tolerance = _cfg_number(cfg_manifest, "BoundsTolerance")
    volume_tolerance = _cfg_number(cfg_manifest, "VolumeTolerance")
    version = _cfg_number(cfg_manifest, "Version")

    errors: list = []

    def add(message: str) -> None:
        if len(errors) < max_errors:
            errors.append(message)

    manifest = _table(manifest)
    if not isinstance(manifest, dict):
        add("manifest 가 표가 아니다")
        return errors
    if not (_is_finite(manifest.get("Version")) and manifest["Version"] == version):
        add(f"Version 이 {version:g} 이 아니다")
    issue = _name_problem(manifest.get("Name"), max_name_length)
    if issue is not None:
        add(f"Name: {issue}")
    size = manifest.get("Size")
    size_ok = _is_vec3(size) and size["x"] > 0 and size["y"] > 0 and size["z"] > 0
    if not size_ok:
        add("Size 는 세 값이 유한한 양수인 {x,y,z} 여야 한다")
    floors = manifest.get("Floors")
    floors_ok = _is_integer(floors) and floors >= 1
    if not floors_ok:
        add("Floors 는 1 이상의 정수여야 한다")
    floor_height = manifest.get("FloorHeight")
    if not (_is_finite(floor_height) and floor_height > 0):
        add("FloorHeight 는 유한한 양수여야 한다")
    raw_pieces = manifest.get("Pieces")
    if not isinstance(raw_pieces, (list, tuple, dict)):
        add("Pieces 가 표가 아니다")
        return errors
    pieces = _as_array(raw_pieces)
    if pieces is None:
        add("Pieces 가 연속 배열이 아니다(JSON 객체이거나 번호에 구멍이 있다)")
        return errors
    pieces = [_table(piece) for piece in pieces]
    count = len(pieces)
    if count < 1 or count > max_pieces:
        add(f"조각 수 {count} 가 1~{max_pieces:g} 범위가 아니다")
    if count > max_pieces:
        return errors  # 너무 많은 조각은 더 훑지 않는다

    # 1단계: 조각별 필드와 이름 → 번호(1부터)
    by_name: dict = {}
    total_volume = 0.0
    for i, piece in enumerate(pieces, start=1):
        label = f"조각 #{i}"
        if not isinstance(piece, dict):
            add(f"{label}: 표가 아니다")
            continue
        piece_issue = _name_problem(piece.get("Name"), max_name_length)
        if piece_issue is not None:
            add(f"{label} Name: {piece_issue}")
        else:
            label = f"조각 {piece['Name']}"
            if piece["Name"] in by_name:
                add(f"{label}: 이름이 중복이다(#{by_name[piece['Name']]})")
            else:
                by_name[piece["Name"]] = i
        center, psize = piece.get("Center"), piece.get("Size")
        box_ok = _is_vec3(center) and _is_vec3(psize)
        if not box_ok:
            add(f"{label}: Center·Size 는 유한한 {{x,y,z}} 여야 한다")
        elif not (psize["x"] > 0 and psize["y"] > 0 and psize["z"] > 0):
            add(f"{label}: Size 는 0 보다 커야 한다")
            box_ok = False
        volume = piece.get("Volume")
        if not (_is_finite(volume) and volume > 0):
            add(f"{label}: Volume 은 유한한 양수여야 한다")
        else:
            total_volume += volume
            if box_ok and volume > _box_volume(psize) * (1 + volume_tolerance):
                add(f"{label}: Volume 이 Size 상자 부피보다 크다")
        floor = piece.get("Floor")
        if not _is_integer(floor) or floor < 0 or (floors_ok and floor > floors - 1):
            add(f"{label}: Floor 는 0..Floors-1 의 정수여야 한다")
        if box_ok and size_ok:
            outside = (
                center["x"] - psize["x"] / 2 < -size["x"] / 2 - bounds_tolerance
                or center["x"] + psize["x"] / 2 > size["x"] / 2 + bounds_tolerance
                or center["y"] - psize["y"] / 2 < -bounds_tolerance
                or center["y"] + psize["y"] / 2 > size["y"] + bounds_tolerance
                or center["z"] - psize["z"] / 2 < -size["z"] / 2 - bounds_tolerance
                or center["z"] + psize["z"] / 2 > size["z"] / 2 + bounds_tolerance
            )
            if outside:
                add(f"{label}: 경계 상자가 건물 경계 밖이다")
        for field in ("Neighbors", "SupportedBy"):
            value = piece.get(field)
            if not isinstance(value, (list, tuple, dict)):
                add(f"{label}: {field} 가 표가 아니다")
            elif _as_array(value) is None:
                add(f"{label}: {field} 가 연속 배열이 아니다(이름 문자열의 배열이어야 한다)")
    if not (total_volume > 0 and math.isfinite(total_volume)):
        add("Volume 합이 0 보다 커야 한다")

    # 2단계: 이웃·받침 참조(이름 → 존재, 자기 자신·중복 없음, 대칭, 층 순서)
    neighbor_sets: dict = {}
    for i, piece in enumerate(pieces, start=1):
        if not isinstance(piece, dict) or _as_array(piece.get("Neighbors")) is None or not isinstance(piece.get("Name"), str):
            continue
        label = f"조각 {piece['Name']}"
        found: set = set()
        for ref in _as_array(piece["Neighbors"]):
            j = by_name.get(ref) if isinstance(ref, str) else None
            if j is None:
                add(f"{label}: Neighbors 에 존재하지 않는 조각 {ref}")
            elif j == i:
                add(f"{label}: Neighbors 에 자기 자신이 있다")
            elif j in found:
                add(f"{label}: Neighbors 에 중복 {ref}")
            else:
                found.add(j)
        neighbor_sets[i] = found
    for i in sorted(neighbor_sets):
        for j in sorted(neighbor_sets[i]):
            other = neighbor_sets.get(j)
            if other is not None and i not in other:
                add(f"조각 {pieces[i - 1]['Name']} ↔ {pieces[j - 1]['Name']}: Neighbors 가 대칭이 아니다")
    for i, piece in enumerate(pieces, start=1):
        if not isinstance(piece, dict) or _as_array(piece.get("SupportedBy")) is None or not isinstance(piece.get("Name"), str):
            continue
        label = f"조각 {piece['Name']}"
        seen: set = set()
        refs = _as_array(piece["SupportedBy"])
        floor = piece.get("Floor")
        for ref in refs:
            j = by_name.get(ref) if isinstance(ref, str) else None
            if j is None:
                add(f"{label}: SupportedBy 에 존재하지 않는 조각 {ref}")
            elif j == i:
                add(f"{label}: SupportedBy 에 자기 자신이 있다")
            elif j in seen:
                add(f"{label}: SupportedBy 에 중복 {ref}")
            else:
                seen.add(j)
                other = pieces[j - 1]
                if _is_integer(floor) and isinstance(other, dict) and _is_integer(other.get("Floor")) and other["Floor"] >= floor:
                    add(f"{label}: SupportedBy {ref} 는 더 낮은 층이 아니다")
        if _is_integer(floor):
            if floor == 0 and len(refs) > 0:
                add(f"{label}: 바닥 층(Floor 0)의 SupportedBy 는 비어 있어야 한다")
            elif floor >= 1 and len(refs) < 1:
                add(f"{label}: 받침 없이 떠 있는 조각이다(Floor >= 1 은 SupportedBy 1개 이상)")
    return errors


# ---------------------------------------------------------------------------
# 직렬화
# ---------------------------------------------------------------------------


def _plain(value):
    """직렬화 전 정리: 정수 값 float 는 정수로(48.0 → 48), -0.0 은 0, 비유한 수는 ValueError, 키는 고정 순서."""
    if isinstance(value, bool) or value is None or isinstance(value, str):
        return value
    if isinstance(value, int):
        return value
    if isinstance(value, float):
        if not math.isfinite(value):
            raise ValueError("manifest 에 유한하지 않은 수가 있다")
        return int(value) if value == math.floor(value) and abs(value) < 1e15 else value
    if isinstance(value, (list, tuple)):
        return [_plain(v) for v in value]
    if isinstance(value, dict):
        return {k: _plain(v) for k, v in value.items()}
    raise ValueError(f"직렬화할 수 없는 값: {type(value).__name__}")


def _ordered(data: dict, keys: tuple) -> dict:
    result = {k: data[k] for k in keys if k in data}
    for extra in sorted(k for k in data if k not in keys):
        result[extra] = data[extra]
    return result


def dumps_manifest(manifest: dict) -> str:
    """키 순서 고정(Version, Name, Size, Floors, FloorHeight, Pieces — 조각은 Name Center Size Volume Floor Neighbors SupportedBy), 들여쓰기 2칸, 끝 줄바꿈 1개. 같은 입력이면 바이트까지 같다(샘플 커밋 비교용).

    값이 정수인 float 는 정수로 적는다(48.0 → 48). Neighbors·SupportedBy 는 입력 순서를 그대로 둔다(assemble_manifest 가 정렬해 준다)."""
    plain = _plain(manifest)
    ordered = _ordered(plain, _VERSION_KEYS)
    if isinstance(ordered.get("Pieces"), list):
        ordered["Pieces"] = [_ordered(p, _PIECE_KEYS) if isinstance(p, dict) else p for p in ordered["Pieces"]]
    return json.dumps(ordered, indent=2, ensure_ascii=True, allow_nan=False) + "\n"
