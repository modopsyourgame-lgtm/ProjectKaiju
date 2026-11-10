"""리포트·결과 JSON 조립(순수). 형식은 docs/stages/stage-9b.md §3.3 이 정본."""
from __future__ import annotations

import copy

STATUSES = ("Passed", "Failed", "Error", "Skipped")

# 검사 ID(고정). 건물 리포트의 Checks 는 이 순서로 전부 들어간다(적용 불가면 Ok = True, Detail = "해당 없음: 사유").
CHECK_IDS = (
    "ManifestValid",  # validate_manifest 오류 0
    "PieceCount",  # 1 <= 조각 수 <= Manifest.MaxPieces
    "NoEmptyPieces",  # 삼각형 0·부피 0·한 변 < Piece.MinExtent 인 조각 0개
    "PieceTriangleCap",  # 모든 조각 삼각형 <= Piece.MaxTriangles
    "TriangleTarget",  # 감소 직후 전체 삼각형 <= Decimate.TargetTriangles × (1 + TargetTolerance)
    "BoundsMatch",  # 조각 경계 합집합 vs 원본(정규화) 경계, 축마다 오차 <= Checks.BoundsErrorRatio
    "CapsClosed",  # 모든 조각의 OpenCapEdges == 0(단면 평면 위 열린 가장자리 없음)
    "VolumeConserved",  # 조각 부피 합 ≈ 감소 직후 메시 부피(원본이 막힌 메시일 때만, 아니면 해당 없음)
    "FbxRoundTrip",  # FBX 다시 읽기: 개체 수·이름 = manifest, 상자 중심·크기 오차 <= Checks.CenterTolerance
)

# 검사 ID → 한국어 설명(report.md 용)
CHECK_LABELS = {
    "ManifestValid": "manifest 형식 검증(BuildingManifest.validate 와 같은 규칙)",
    "PieceCount": "조각 수가 1 이상 상한 이하",
    "NoEmptyPieces": "빈 조각(삼각형 0·부피 0·너무 얇음) 없음",
    "PieceTriangleCap": "조각당 삼각형이 상한 이하",
    "TriangleTarget": "감소 뒤 전체 삼각형이 목표 이내",
    "BoundsMatch": "조각 경계 합집합 = 원본 경계(오차 이내)",
    "CapsClosed": "잘린 단면이 모두 막힘",
    "VolumeConserved": "조각 부피 합 = 원본 부피(오차 이내)",
    "FbxRoundTrip": "FBX 다시 읽기(개수·이름·치수)",
}

def new_report(name: str, source: dict) -> dict:
    """빈 건물 리포트(§3.3 의 필드 전부, Status = "Error", Checks = [], Warnings = [], Errors = [])."""
    return {
        "Schema": 1,
        "Name": name,
        "Status": "Error",
        "Errors": [],
        "Warnings": [],
        "Source": copy.deepcopy(source),
        "Input": {},
        "Scale": {},
        "Decimate": {},
        "Grid": {},
        "Pieces": [],
        "Totals": {},
        "Bounds": {},
        "Checks": [],
        "Manifest": {"Valid": False, "Errors": []},
        "Files": {},
        "Timings": {},
    }


def add_check(report: dict, check_id: str, ok: bool, detail: str = "") -> None:
    """Checks 에 { Id, Ok, Detail } 추가(CHECK_IDS 에 없는 ID 는 ValueError).

    Checks 는 항상 CHECK_IDS 순서로 정렬해 둔다. 같은 ID 를 다시 넣으면 앞의 것을 바꾼다."""
    if check_id not in CHECK_IDS:
        raise ValueError(f"알 수 없는 검사 ID: {check_id}")
    checks = [c for c in report["Checks"] if c["Id"] != check_id]
    checks.append({"Id": check_id, "Ok": bool(ok), "Detail": str(detail)})
    checks.sort(key=lambda c: CHECK_IDS.index(c["Id"]))
    report["Checks"] = checks


def finalize(report: dict) -> str:
    """Status 결정: Errors 가 있으면 "Error", 아니면 Checks 중 Ok 가 False 이면 "Failed", 아니면 "Passed". 결정한 Status 를 돌려주고 report 에도 넣는다."""
    if len(report["Errors"]) > 0:
        status = "Error"
    elif any(not check["Ok"] for check in report["Checks"]):
        status = "Failed"
    else:
        status = "Passed"
    report["Status"] = status
    return status


def _cell(value) -> str:
    """표 칸에 넣을 문자열(| 와 줄바꿈 제거)."""
    return str(value).replace("|", "\\|").replace("\r", " ").replace("\n", " ")


def _num(value, places: int = 2) -> str:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return "-" if value is None else str(value)
    if isinstance(value, int) or float(value).is_integer():
        return str(int(value))
    return f"{value:.{places}f}"


def _vec(value) -> str:
    if isinstance(value, (list, tuple)) and len(value) == 3:
        return "(" + ", ".join(_num(v) for v in value) + ")"
    return "-"


_STATUS_TEXT = {"Passed": "통과", "Failed": "검사 실패", "Error": "오류", "Skipped": "건너뜀"}


def render_markdown(report: dict) -> str:
    """사람이 읽는 report.md(한국어): 요약 표(조각 수·삼각형·부피), 검사 표(ID·통과·상세), 조각별 표(이름·층·삼각형·부피·합친 칸 수), 경고·오류."""
    totals = report.get("Totals") or {}
    source = report.get("Source") or {}
    inp = report.get("Input") or {}
    scale = report.get("Scale") or {}
    decimate = report.get("Decimate") or {}
    grid = report.get("Grid") or {}
    bounds = report.get("Bounds") or {}
    status = report.get("Status", "Error")
    lines = [f"# 분할 리포트: {_cell(report.get('Name', ''))}", ""]
    lines.append(f"**결과: {_STATUS_TEXT.get(status, status)} ({status})**")
    if status != "Passed":
        lines.append("")
        lines.append("> 통과하지 못했으므로 FBX 와 manifest.json 은 만들지 않았다.")
    lines += ["", "## 요약", "", "| 항목 | 값 |", "|---|---|"]
    summary = [
        ("조각 수", totals.get("PieceCount", len(report.get("Pieces") or []))),
        ("조각 삼각형 합", totals.get("Triangles")),
        ("조각 최대 삼각형", totals.get("MaxPieceTriangles")),
        ("합쳐진 조각 수", totals.get("MergedPieces")),
        ("조각 부피 합", totals.get("Volume")),
        ("원본 부피", totals.get("SourceVolume")),
        ("원본 삼각형(정규화 직후)", source.get("Triangles")),
        ("원본 열린 가장자리 수", source.get("OpenEdges")),
        ("원본이 막힌 메시", source.get("Watertight")),
        ("입력 높이(studs) / 층 수", f"{_num(inp.get('HeightStuds'))} / {_num(inp.get('Floors'))}" + (" (추정)" if inp.get("FloorsDerived") else "")),
        ("스케일 배율 / 높이(m)", f"{_num(scale.get('Factor'), 4)} / {_num(scale.get('HeightMeters'))}"),
        ("삼각형 감소(전 → 후 / 목표)", f"{_num(decimate.get('Before'))} → {_num(decimate.get('After'))} / {_num(decimate.get('Target'))}"),
        (
            "격자(Nx × Nz × 층 / 칸 / 빈 칸)",
            f"{_num(grid.get('Nx'))} × {_num(grid.get('Nz'))} × {_num(grid.get('Floors'))} / {_num(grid.get('CellCount'))} / {_num(grid.get('EmptyCells'))}",
        ),
        ("경계 일치 최대 오차 비율", _num(bounds.get("MaxErrorRatio"), 5)),
    ]
    for label, value in summary:
        if isinstance(value, bool):
            text = "예" if value else "아니오"
        elif isinstance(value, str):
            text = value
        else:
            text = _num(value)
        lines.append(f"| {label} | {_cell(text)} |")

    lines += ["", "## 검사", "", "| ID | 통과 | 설명 | 상세 |", "|---|---|---|---|"]
    checks = report.get("Checks") or []
    for check in checks:
        lines.append(
            f"| {_cell(check.get('Id'))} | {'통과' if check.get('Ok') else '실패'} | {_cell(CHECK_LABELS.get(check.get('Id'), ''))} | {_cell(check.get('Detail', ''))} |"
        )
    if not checks:
        lines.append("| (없음) | - | 검사를 실행하기 전에 멈췄다 | |")

    pieces = report.get("Pieces") or []
    lines += ["", "## 조각", "", "| 이름 | 층 | 삼각형 | 부피 | 합친 칸 수 |", "|---|---|---|---|---|"]
    for piece in pieces:
        lines.append(
            f"| {_cell(piece.get('Name'))} | {_num(piece.get('Floor'))} | {_num(piece.get('Triangles'))} | {_num(piece.get('Volume'))} | {_num(piece.get('Cells'))} |"
        )
    if not pieces:
        lines.append("| (없음) | - | - | - | - |")

    lines += ["", "## 경고", ""]
    warnings = report.get("Warnings") or []
    lines += [f"- {_cell(w)}" for w in warnings] if warnings else ["없음"]
    lines += ["", "## 오류", ""]
    errors = report.get("Errors") or []
    lines += [f"- {_cell(e)}" for e in errors] if errors else ["없음"]
    manifest = report.get("Manifest") or {}
    if manifest.get("Errors"):
        lines += ["", "## manifest 검증 오류", ""] + [f"- {_cell(e)}" for e in manifest["Errors"]]
    return "\n".join(lines) + "\n"


def new_run_result(command: str, blender_version: str) -> dict:
    """run/selftest 결과 JSON 뼈대(Schema 1, Command, BlenderVersion, Ok = True, Buildings/Skipped/Cases 빈 목록).

    run 에 쓰는 NoInput(False)·Elapsed(0.0)도 같이 들어 있다. 채운 뒤 finalize_run_result 로 Ok 를 정한다."""
    return {
        "Schema": 1,
        "Command": command,
        "BlenderVersion": blender_version,
        "Ok": True,
        "NoInput": False,
        "Elapsed": 0.0,
        "Buildings": [],
        "Skipped": [],
        "Cases": [],
    }


def finalize_run_result(result: dict) -> bool:
    """Ok 를 정해 넣고 돌려준다. run: 모든 Buildings 가 Passed(Skipped 는 영향 없음). selftest: 모든 Cases 가 Ok."""
    if result.get("Command") == "selftest":
        ok = all(bool(case.get("Ok")) for case in result.get("Cases", []))
    else:
        ok = all(building.get("Status") == "Passed" for building in result.get("Buildings", []))
    result["Ok"] = ok
    return ok


def summarize_building(report: dict, out_dir: str | None = None) -> dict:
    """건물 리포트 → run 결과의 Buildings[] 항목({ Name, Status, Pieces, TotalTriangles, MaxPieceTriangles, Errors, Checks, OutDir }).

    OutDir 은 out_dir 인자(절대 경로)를 쓰고, 없으면 report["OutDir"], 그것도 없으면 빈 문자열이다."""
    totals = report.get("Totals") or {}
    return {
        "Name": report.get("Name", ""),
        "Status": report.get("Status", "Error"),
        "Pieces": totals.get("PieceCount", len(report.get("Pieces") or [])),
        "TotalTriangles": totals.get("Triangles", 0),
        "MaxPieceTriangles": totals.get("MaxPieceTriangles", 0),
        "Errors": list(report.get("Errors") or []),
        "Checks": copy.deepcopy(report.get("Checks") or []),
        "OutDir": out_dir if out_dir is not None else report.get("OutDir", ""),
    }
