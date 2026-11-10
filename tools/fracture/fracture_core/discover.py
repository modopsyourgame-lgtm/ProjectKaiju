"""입력 탐색(assets_raw/buildings). 파일 시스템만 읽는다(수정·삭제 금지)."""
from __future__ import annotations

import json
import math
import os
import re

_NAME_RE = re.compile(r"[A-Za-z0-9_#\-]+")  # re.fullmatch 로만 쓴다(끝 줄바꿈도 거부)


def _is_number(value) -> bool:
    """bool 은 수가 아니다. 유한한 int/float 만."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return False
    try:
        return math.isfinite(value)
    except OverflowError:
        return False


def _reject_constant(token: str):
    raise ValueError(f"JSON 에 허용되지 않는 값: {token}")


def check_building_name(name: str, cfg: dict) -> list[str]:
    """건물명 규칙: [A-Za-z0-9_#-] 만, 1 ~ Manifest.MaxNameLength - Input.NameReserve 글자. 위반 문구 목록(비면 정상)."""
    if not isinstance(name, str):
        return ["건물명이 문자열이 아니다"]
    limit = cfg["Manifest"]["MaxNameLength"] - cfg["Input"]["NameReserve"]
    problems: list[str] = []
    if len(name) < 1 or len(name) > limit:
        problems.append(f"건물명 길이가 1~{limit} 글자가 아니다(현재 {len(name)} 글자)")
    if name != "" and _NAME_RE.fullmatch(name) is None:
        problems.append("건물명에 허용되지 않는 문자가 있다(A-Z a-z 0-9 _ # - 만)")
    return problems


def parse_input_json(text: str, cfg: dict) -> tuple[dict | None, list[str]]:
    """<건물명>.json 본문 → ({ HeightStuds: float, Floors: int, FloorsDerived: bool }, []) 또는 (None, 오류 문구들).
    HeightStuds 필수(유한한 수, Input.MinHeightStuds..MaxHeightStuds, bool 불가). Floors 선택(정수, MinFloors..MaxFloors, bool 불가) —
    없으면 max(1, round(HeightStuds / Input.DefaultFloorHeight)) 를 채우고 FloorsDerived = True. 모르는 키는 무시(경고는 호출자).

    정수 판정: 6 과 6.0 은 정수, 6.5 는 아니다. round 는 반올림(0.5 는 올림). 값이 null 이면 '없음'이 아니라 형식 오류다."""
    inp = cfg["Input"]
    try:
        data = json.loads(text, parse_constant=_reject_constant)
    except (ValueError, RecursionError) as exc:
        return None, [f"JSON 문법 오류: {exc}"]
    if not isinstance(data, dict):
        return None, ["JSON 최상위가 객체({...})가 아니다"]

    errors: list[str] = []
    height = data.get("HeightStuds")
    if "HeightStuds" not in data:
        errors.append("HeightStuds 가 없다(필수)")
    elif not _is_number(height):
        errors.append("HeightStuds 는 유한한 수여야 한다")
    elif not (inp["MinHeightStuds"] <= height <= inp["MaxHeightStuds"]):
        errors.append(f"HeightStuds {height} 가 {inp['MinHeightStuds']}~{inp['MaxHeightStuds']} 범위가 아니다")

    floors = None
    derived = False
    if "Floors" in data:
        raw = data["Floors"]
        if not _is_number(raw) or raw != math.floor(raw):
            errors.append("Floors 는 정수여야 한다")
        elif not (inp["MinFloors"] <= raw <= inp["MaxFloors"]):
            errors.append(f"Floors {raw} 가 {inp['MinFloors']}~{inp['MaxFloors']} 범위가 아니다")
        else:
            floors = int(raw)
    elif not errors:
        derived = True
        floors = max(inp["MinFloors"], 1, int(math.floor(height / inp["DefaultFloorHeight"] + 0.5)))
        floors = min(floors, inp["MaxFloors"])

    if errors:
        return None, errors
    return {"HeightStuds": float(height), "Floors": floors, "FloorsDerived": derived}, []


def discover_inputs(cfg: dict, input_dir: str, only: list[str] | None = None) -> dict:
    """input_dir 의 *.glb 를 이름순으로 훑는다. 반환:
    { NoInput: bool(폴더가 없거나 *.glb 가 0개),
      Buildings: [ { Name, GlbPath, JsonPath, HeightStuds, Floors, FloorsDerived } ]   # 처리 대상(이름순)
      Skipped:  [ { Name, Reason: "NoJson" } ]                                          # 같은 이름 .json 이 없음 — 처리하지 않고 목록으로 보고
      Errors:   [ { Name, Reason: "BadJson"|"BadName"|"TooBig"|"NotFound", Messages: [str] } ] }   # 처리하지 않고 오류로 보고(결과 Status = Error)
    only 가 있으면 그 이름만(없는 이름은 Errors 에 Reason "NotFound"). 대소문자만 다른 이름 충돌은 BadName.

    판정 순서(건물마다): 이름 규칙(BadName) → .json 없음(Skipped NoJson) → GLB 크기(TooBig) → .json 해석(BadJson).
    only 로 거른 건물은 Skipped·Errors 에도 나오지 않는다. NoInput 은 only 와 무관하게 폴더 전체 기준이다."""
    result: dict = {"NoInput": True, "Buildings": [], "Skipped": [], "Errors": []}
    glb_names: list[tuple[str, str]] = []  # (건물명, 파일 이름)
    if os.path.isdir(input_dir):
        for entry in sorted(os.listdir(input_dir)):
            if entry.lower().endswith(".glb") and os.path.isfile(os.path.join(input_dir, entry)):
                glb_names.append((entry[: -len(".glb")], entry))
    result["NoInput"] = len(glb_names) == 0

    lowered: dict[str, int] = {}
    for name, _ in glb_names:
        lowered[name.lower()] = lowered.get(name.lower(), 0) + 1

    wanted = None if only is None else set(only)
    for name, entry in sorted(glb_names):
        if wanted is not None and name not in wanted:
            continue
        glb_path = os.path.join(input_dir, entry)
        json_path = os.path.join(input_dir, name + ".json")

        name_problems = check_building_name(name, cfg)
        if lowered[name.lower()] > 1:
            name_problems.append("대소문자만 다른 같은 이름의 GLB 가 더 있다(이름이 충돌한다)")
        if name_problems:
            result["Errors"].append({"Name": name, "Reason": "BadName", "Messages": name_problems})
            continue
        if not os.path.isfile(json_path):
            result["Skipped"].append({"Name": name, "Reason": "NoJson"})
            continue
        try:
            size = os.path.getsize(glb_path)
        except OSError as exc:
            result["Errors"].append({"Name": name, "Reason": "NotFound", "Messages": [f"GLB 를 읽을 수 없다: {exc}"]})
            continue
        if size > cfg["Input"]["MaxGlbBytes"]:
            result["Errors"].append(
                {"Name": name, "Reason": "TooBig", "Messages": [f"GLB 가 {size} 바이트로 상한 {cfg['Input']['MaxGlbBytes']} 바이트를 넘는다"]}
            )
            continue
        try:
            with open(json_path, "r", encoding="utf-8-sig") as handle:
                text = handle.read()
        except (OSError, UnicodeDecodeError) as exc:
            result["Errors"].append({"Name": name, "Reason": "BadJson", "Messages": [f"JSON 파일을 읽을 수 없다: {exc}"]})
            continue
        spec, problems = parse_input_json(text, cfg)
        if spec is None:
            result["Errors"].append({"Name": name, "Reason": "BadJson", "Messages": problems})
            continue
        result["Buildings"].append(
            {
                "Name": name,
                "GlbPath": glb_path,
                "JsonPath": json_path,
                "HeightStuds": spec["HeightStuds"],
                "Floors": spec["Floors"],
                "FloorsDerived": spec["FloorsDerived"],
            }
        )

    if wanted is not None:
        present = {name for name, _ in glb_names}
        for name in sorted(wanted - present):
            result["Errors"].append({"Name": name, "Reason": "NotFound", "Messages": [f"입력 폴더에 {name}.glb 가 없다: {input_dir}"]})
        result["Errors"].sort(key=lambda item: item["Name"])
    return result
