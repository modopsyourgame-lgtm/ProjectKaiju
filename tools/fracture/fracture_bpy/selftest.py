"""selftest 명령의 시험 케이스들(bpy 전용). 계약: docs/stages/stage-9b.md §9 의 케이스 ID 표가 정본이다.

샘플 건물 2종(SampleBox·SampleLTower)을 Blender 안에서 만들어 GLB·json 으로 내보내고(assets_raw/buildings 와 같은 구조의 임시 입력 폴더), 실제 입력과 같은 경로(pipeline.run_inputs)로 돌려 확인한다.
설정 덮어쓰기는 메모리에서 cfg 를 복사·수정해 넘긴다(Config 파일은 건드리지 않는다). 입력 GLB·json 은 읽기만 한다(해시로 확인).
--update-samples 이면 samples-match-committed 케이스가 비교 대신 샘플 manifest(--samples-dir)와 미리보기(--preview-dir)를 새로 쓴다.
각 케이스는 예외가 나도 그 케이스만 실패로 기록하고 다음 케이스로 간다. 결과 = [{ Id, Ok, Detail }].
계약 §9 의 16개 케이스 뒤에 계약 밖 추가 시험을 돌린다: `decimate-heavy`(고밀도 샘플로 전체 감소·조각 상한 감소), `fbx-units`(FBX 파일 안 숫자 = stud),
`fbx-texture`(포장 이미지 텍스처가 FBX 에 들어간다), `preview-oserror`(미리보기 OSError 는 경고로만).
"""
from __future__ import annotations

import copy
import hashlib
import io
import json
import os
import shutil
import time
import unittest

from fracture_core import grid

from . import cutter, exporter, pipeline, samples, scene

TOOLS_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))  # tools/fracture
CORE_TESTS_DIR = os.path.join(TOOLS_DIR, "core_tests")
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
NUMBER_TOLERANCE = 1e-3  # 커밋된 샘플과 다시 만든 manifest 의 숫자 허용 오차(계약 §9, 큰 값은 상대 오차 — _compare_manifests)
AREA_TOLERANCE = 0.01  # 단면 면적 해석해 허용 오차(1%)
UV_TOLERANCE = 1e-3
SMALL_TRIANGLE_CAP = 4  # neg-triangle-cap: 닫힌 메시는 삼각형이 4개 미만일 수 없으므로 어떤 조각도 맞출 수 없는 상한
TINY_PIECE_WIDTH = 0.05  # neg-grid-too-large: 칸 수가 상한을 넘는 아주 작은 구간 폭
HEAVY_NAME = "SampleHeavy"  # decimate-heavy: 고밀도 샘플 이름(커밋하지 않는다)
HEAVY_PIECE_CAP = 1000  # decimate-heavy: 조각마다 감소가 필요하도록 낮춘 조각 삼각형 상한(고밀도 샘플의 조각은 이보다 많다)


class Context:
    def __init__(self, cfg: dict, args: dict) -> None:
        self.cfg = cfg
        self.work = os.path.abspath(args["WorkDir"])
        self.samples_dir = os.path.abspath(args["SamplesDir"])
        self.preview_committed = os.path.abspath(args["PreviewDir"])
        self.update = bool(args.get("UpdateSamples"))
        self.inputs = os.path.join(self.work, "inputs")
        self.out = os.path.join(self.work, "out")
        self.preview = os.path.join(self.work, "preview")
        self.specs: dict = {}  # 샘플 키 → write_sample 결과
        self.hashes: dict = {}  # 입력 파일 → 해시
        self.reports: dict = {}  # 샘플 이름 → 리포트

    def spec_of(self, key: str) -> dict:
        return self.specs[key]

    def name_of(self, key: str) -> str:
        return self.specs[key]["Name"]


def _sha256(path: str) -> str:
    with open(path, "rb") as handle:
        return hashlib.sha256(handle.read()).hexdigest()


def _read_json(path: str) -> dict:
    with open(path, "r", encoding="utf-8") as handle:
        return json.load(handle)


def _png_size(path: str):
    """PNG 서명이 맞으면 (가로, 세로), 아니면 None."""
    with open(path, "rb") as handle:
        head = handle.read(24)
    if len(head) < 24 or head[:8] != PNG_SIGNATURE:
        return None
    return int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")


def _fresh_dir(path: str) -> str:
    shutil.rmtree(path, ignore_errors=True)
    os.makedirs(path, exist_ok=True)
    return path


def _prepare(ctx: Context) -> None:
    """작업 폴더를 비우고 샘플 GLB·json 을 만든다(해시 기록)."""
    shutil.rmtree(ctx.work, ignore_errors=True)
    os.makedirs(ctx.inputs)
    for spec in samples.sample_specs(ctx.cfg):
        ctx.specs[spec["Key"]] = samples.write_sample(ctx.cfg, spec["Key"], ctx.inputs)
    for spec in ctx.specs.values():
        for path in (spec["GlbPath"], spec["JsonPath"]):
            ctx.hashes[path] = _sha256(path)


def _process_sample(ctx: Context, key: str) -> dict:
    spec = ctx.spec_of(key)
    report = pipeline.process_building(spec, ctx.cfg, {"OutDir": ctx.out, "PreviewDir": ctx.preview})
    ctx.reports[spec["Name"]] = report
    return report


# ---------------------------------------------------------------------------
# 케이스
# ---------------------------------------------------------------------------


def case_core_tests(ctx: Context):
    if not os.path.isdir(CORE_TESTS_DIR):
        return False, f"core_tests 폴더가 없다: {CORE_TESTS_DIR}"
    suite = unittest.defaultTestLoader.discover(CORE_TESTS_DIR, pattern="test_*.py", top_level_dir=CORE_TESTS_DIR)
    stream = io.StringIO()
    result = unittest.TextTestRunner(stream=stream, verbosity=0).run(suite)
    detail = f"{result.testsRun}개 시험, 실패 {len(result.failures)}, 오류 {len(result.errors)}"
    if not result.wasSuccessful():
        problems = [text.strip().splitlines()[-1] for _, text in (result.failures + result.errors)[:3]]
        detail += " - " + " | ".join(problems)
    elif result.testsRun == 0:
        return False, "시험이 하나도 발견되지 않았다"
    return result.wasSuccessful(), detail


def _check_sample(ctx: Context, key: str, report: dict):
    """공통: Status = Passed · 검사 9개 전부 Ok · 조각 수 >= 2 · Interior 재질·원래 재질 존재 · FBX 개체 수 = 조각 수 · 정규화 경계."""
    name = ctx.name_of(key)
    if report["Status"] != "Passed":
        failing = [f"{c['Id']}: {c['Detail']}" for c in report["Checks"] if not c["Ok"]]
        return False, f"Status = {report['Status']} 오류 {report['Errors']} 실패 검사 {failing}"
    if len(report["Checks"]) != 9 or not all(c["Ok"] for c in report["Checks"]):
        return False, f"검사 9개가 전부 통과하지 않았다: {[(c['Id'], c['Ok']) for c in report['Checks']]}"
    pieces = report["Totals"]["PieceCount"]
    if pieces < 2:
        return False, f"조각 수가 {pieces} 개(2 이상이어야 한다)"
    fbx = os.path.join(ctx.out, name, name + ".fbx")
    if not os.path.isfile(fbx) or not os.path.isfile(os.path.join(ctx.out, name, "manifest.json")):
        return False, "FBX 또는 manifest.json 이 없다"
    boxes = exporter.import_fbx_boxes(fbx)
    if len(boxes) != pieces:
        return False, f"FBX 개체 수 {len(boxes)} != 조각 수 {pieces}"
    names = {material for box in boxes.values() for material in box[3]}
    cap_name = ctx.cfg["Cut"]["CapMaterialName"]
    if not any(material.startswith(cap_name) for material in names):
        return False, f"FBX 에 '{cap_name}' 재질이 없다(재질: {sorted(names)})"
    if not any(material.startswith(samples.WALL_MATERIAL) for material in names):
        return False, f"FBX 에 원래 재질 {samples.WALL_MATERIAL} 이 없다(재질: {sorted(names)})"
    section = ctx.cfg["Samples"][key]
    footprint = _expected_bounds(ctx.cfg, key)
    source = report["Source"]
    for index in range(3):
        if abs(source["BoundsMin"][index] - footprint[0][index]) > NUMBER_TOLERANCE or abs(source["BoundsMax"][index] - footprint[1][index]) > NUMBER_TOLERANCE:
            return False, f"정규화 경계가 다르다: {source['BoundsMin']} {source['BoundsMax']} (기대 {footprint})"
    if abs(source["BoundsMax"][1] - section["HeightStuds"]) > NUMBER_TOLERANCE:
        return False, "높이가 HeightStuds 와 다르다"
    return True, f"Passed, 조각 {pieces}개(합친 {report['Totals']['MergedPieces']}), 삼각형 {report['Totals']['Triangles']}, FBX 개체 {len(boxes)}개, 재질 {sorted(names)}"


def _expected_bounds(cfg: dict, key: str) -> tuple:
    section = cfg["Samples"][key]
    if key == "Box":
        w, d = section["Width"], section["Depth"]
    else:
        w, d = section["WingAWidth"], section["WingBDepth"]
    return [-w / 2, 0.0, -d / 2], [w / 2, section["HeightStuds"], d / 2]


def case_sample_box(ctx: Context):
    return _check_sample(ctx, "Box", _process_sample(ctx, "Box"))


def case_sample_ltower(ctx: Context):
    return _check_sample(ctx, "LTower", _process_sample(ctx, "LTower"))


def _load_normalized(ctx: Context, key: str):
    """샘플 GLB 를 파이프라인 1~3단계와 같게 임포트·병합·정규화해 (bm, materials, plan, planes) 를 돌려준다."""
    spec = ctx.spec_of(key)
    scene.reset_scene()
    bm, materials = scene.import_glb(spec["GlbPath"])
    scene.weld_duplicates(bm, ctx.cfg)
    scene.normalize(bm, spec["HeightStuds"], ctx.cfg)
    scene.triangulate_all(bm)
    mn, mx = scene.manifest_bounds(bm)
    places = int(ctx.cfg["Output"]["DecimalPlaces"])
    plan = grid.plan_grid(ctx.cfg, [round(mx[i] - mn[i], places) for i in range(3)], spec["Floors"])
    return bm, materials, plan, grid.cut_planes(plan, ctx.cfg)


def case_cap_area_box(ctx: Context):
    """속 빈 박스의 단면 면적 = 해석해(고리·구멍 보존) 1% 이내, 원본 면의 UV 유지, 퇴화 면 없음."""
    bm, materials, plan, planes = _load_normalized(ctx, "Box")
    cap_slot = len(materials)
    origin, extent = _uv_frame(bm)  # cut_cells 가 bm 를 소비하므로 자르기 전에 잡아 둔다
    cells = cutter.cut_cells(bm, planes, ctx.cfg, cap_slot, scene.Budget(ctx.cfg["Timeouts"]["BuildingSeconds"]))
    stats = {key: cutter.cell_stat(key, cell, plan, planes, ctx.cfg, cap_slot) for key, cell in cells.items()}
    problems: list = []

    ring = sum(stat["Contacts"]["+y"] for key, stat in stats.items() if key[0] == 0)  # 층 0/1 경계 평면
    ring_expected = samples.box_floor_plane_area(ctx.cfg)
    disc = ctx.cfg["Samples"]["Box"]["Width"] * ctx.cfg["Samples"]["Box"]["Depth"]
    if abs(ring - ring_expected) > ring_expected * AREA_TOLERANCE:
        problems.append(f"층 평면 단면 면적 {ring:.2f} != 해석해(고리) {ring_expected:.2f}" + (" (원판으로 채워졌다)" if abs(ring - disc) < disc * AREA_TOLERANCE else ""))
    column = plan["Nx"] // 2 - 1  # 안쪽 벽 사이를 지나는 x 평면(+x 접촉)
    holes = sum(stat["Contacts"]["+x"] for key, stat in stats.items() if key[1] == column)
    holes_expected = samples.box_x_plane_area(ctx.cfg)
    if abs(holes - holes_expected) > holes_expected * AREA_TOLERANCE:
        problems.append(f"x 평면 단면 면적 {holes:.2f} != 해석해(구멍 {ctx.cfg['Samples']['Box']['Floors']}개) {holes_expected:.2f}")

    uv_error = 0.0
    degenerate = 0
    for key, cell in cells.items():
        layer = cell.loops.layers.uv.active
        if layer is None:
            problems.append("UV 레이어가 사라졌다")
            break
        cell.normal_update()
        for face in cell.faces:
            if face.calc_area() < 1e-9:
                degenerate += 1
            if face.material_index == cap_slot:
                continue
            normal = face.normal
            axis = max(range(3), key=lambda i: abs(normal[i]))
            a, b = [i for i in range(3) if i != axis]
            for loop in face.loops:
                co = loop.vert.co
                expected = ((co[a] - origin[a]) / extent[a], (co[b] - origin[b]) / extent[b])
                uv = loop[layer].uv
                uv_error = max(uv_error, abs(uv[0] - expected[0]), abs(uv[1] - expected[1]))
    if uv_error > UV_TOLERANCE:
        problems.append(f"원본 면의 UV 가 바뀌었다(최대 편차 {uv_error:.5f})")
    if degenerate:
        problems.append(f"넓이 0 인 퇴화 면 {degenerate}개")
    for cell in cells.values():
        cell.free()
    if problems:
        return False, "; ".join(problems)
    return True, f"층 평면 {ring:.2f}/{ring_expected:.2f}(고리, 원판 {disc:.0f} 아님), x 평면 {holes:.2f}/{holes_expected:.2f}, 원본 UV 최대 편차 {uv_error:.6f}, 퇴화 면 0"


def _uv_frame(bm) -> tuple:
    """샘플 UV 가 쓴 투영 기준(정규화된 메시의 Blender 축 경계): (최소 모서리, 길이)."""
    xs = [v.co.x for v in bm.verts]
    ys = [v.co.y for v in bm.verts]
    zs = [v.co.z for v in bm.verts]
    origin = (min(xs), min(ys), min(zs))
    return origin, (max(xs) - origin[0], max(ys) - origin[1], max(zs) - origin[2])


def case_coplanar_planes(ctx: Context):
    """슬래브 윗면(방 바닥)이 층 경계선에 정확히 놓인 입력이 퇴화 없이 처리된다."""
    report = ctx.reports.get(ctx.name_of("Box"))
    if report is None:
        return False, "sample-box 결과가 없다"
    bm, _materials, _plan, planes = _load_normalized(ctx, "Box")
    problems: list = []
    on_levels = []
    for level in samples.box_slab_levels(ctx.cfg):
        faces = [face for face in bm.faces if all(abs(scene.to_manifest(v.co)[1] - level) < NUMBER_TOLERANCE for v in face.verts)]
        on_levels.append(len(faces))
        if not faces:
            problems.append(f"입력에 층 경계선 y={level:g} 위의 면이 없다(시험이 공허하다)")
    bm.free()
    nudge = ctx.cfg["Cut"]["PlaneNudge"]
    for level, plane in zip(samples.box_slab_levels(ctx.cfg), planes["Y"]):
        if abs(plane - (level + nudge)) > 1e-6:
            problems.append(f"자르는 평면 {plane} 이 층 경계선 {level} + PlaneNudge 가 아니다")
    by_id = {check["Id"]: check for check in report["Checks"]}
    for check_id in ("CapsClosed", "NoEmptyPieces"):
        if not by_id.get(check_id, {}).get("Ok"):
            problems.append(f"{check_id} 검사가 통과하지 않았다")
    if problems:
        return False, "; ".join(problems)
    return True, f"층 경계선 {len(on_levels)}곳에 정확히 놓인 면 {on_levels}개씩, 평면은 +{nudge:g} 비켜 CapsClosed·NoEmptyPieces 통과"


def case_fbx_roundtrip(ctx: Context):
    tolerance = float(ctx.cfg["Checks"]["CenterTolerance"])
    details: list = []
    for key in ("Box", "LTower"):
        name = ctx.name_of(key)
        directory = os.path.join(ctx.out, name)
        manifest = _read_json(os.path.join(directory, "manifest.json"))
        boxes = exporter.import_fbx_boxes(os.path.join(directory, name + ".fbx"))
        ok, detail, worst = exporter.roundtrip_compare(boxes, manifest, tolerance)
        if not ok:
            return False, f"{name}: {detail}"
        details.append(f"{name} {len(boxes)}개 최대 오차 {worst:.5f}")
    return True, "; ".join(details) + f" (허용 {tolerance:g} studs)"


def case_determinism(ctx: Context):
    name = ctx.name_of("Box")
    first = os.path.join(ctx.out, name, "manifest.json")
    second_out = _fresh_dir(os.path.join(ctx.work, "out_determinism"))
    report = pipeline.process_building(ctx.spec_of("Box"), ctx.cfg, {"OutDir": second_out, "PreviewDir": None})
    if report["Status"] != "Passed":
        return False, f"두 번째 실행이 Passed 가 아니다: {report['Status']} {report['Errors']}"
    with open(first, "rb") as one, open(os.path.join(second_out, name, "manifest.json"), "rb") as two:
        a, b = one.read(), two.read()
    if a != b:
        return False, f"manifest.json 이 두 번 실행에서 다르다({len(a)} / {len(b)} 바이트)"
    return True, f"manifest.json {len(a)} 바이트가 두 번 실행에서 같다"


def _compare_manifests(fresh: dict, committed: dict) -> list:
    problems: list = []
    for field in ("Version", "Name", "Floors"):
        if fresh.get(field) != committed.get(field):
            problems.append(f"{field}: {fresh.get(field)} != {committed.get(field)}")

    def near(a, b) -> bool:
        # 1e-3 이내: 1 이하의 값은 절대 오차, 그보다 큰 값(부피 수백 등)은 상대 오차(float32 메시의 삼각분할이 바뀌면 부피가 1e-6 비율로 흔들린다)
        return abs(a - b) <= NUMBER_TOLERANCE * max(1.0, abs(b))

    for field in ("FloorHeight",):
        if not near(fresh[field], committed[field]):
            problems.append(f"{field}: {fresh[field]} != {committed[field]}")
    for axis in "xyz":
        if not near(fresh["Size"][axis], committed["Size"][axis]):
            problems.append(f"Size.{axis}: {fresh['Size'][axis]} != {committed['Size'][axis]}")
    fresh_names = [piece["Name"] for piece in fresh["Pieces"]]
    committed_names = [piece["Name"] for piece in committed["Pieces"]]
    if fresh_names != committed_names:
        only_fresh = sorted(set(fresh_names) - set(committed_names))[:3]
        only_old = sorted(set(committed_names) - set(fresh_names))[:3]
        problems.append(f"조각 이름·순서가 다르다(새로만 {only_fresh}, 커밋본에만 {only_old})")
        return problems
    for new, old in zip(fresh["Pieces"], committed["Pieces"]):
        for field in ("Floor", "Neighbors", "SupportedBy"):
            if new[field] != old[field]:
                problems.append(f"{new['Name']}.{field} 가 다르다")
        for group in ("Center", "Size"):
            for axis in "xyz":
                if not near(new[group][axis], old[group][axis]):
                    problems.append(f"{new['Name']}.{group}.{axis}: {new[group][axis]} != {old[group][axis]}")
        if not near(new["Volume"], old["Volume"]):
            problems.append(f"{new['Name']}.Volume: {new['Volume']} != {old['Volume']}")
        if len(problems) >= 5:
            break
    return problems


def case_samples_match_committed(ctx: Context):
    names = [ctx.name_of("Box"), ctx.name_of("LTower")]
    if ctx.update:
        os.makedirs(ctx.samples_dir, exist_ok=True)
        os.makedirs(ctx.preview_committed, exist_ok=True)
        for name in names:
            shutil.copyfile(os.path.join(ctx.out, name, "manifest.json"), os.path.join(ctx.samples_dir, name + ".manifest.json"))
            for suffix in ("_original.png", "_exploded.png"):
                source = os.path.join(ctx.preview, name + suffix)
                if not os.path.isfile(source):
                    return False, f"갱신할 미리보기가 없다: {source}"
                shutil.copyfile(source, os.path.join(ctx.preview_committed, name + suffix))
        return True, f"--update-samples: 샘플 manifest {len(names)}개와 미리보기 {2 * len(names)}장을 새로 썼다"
    problems: list = []
    for name in names:
        committed_path = os.path.join(ctx.samples_dir, name + ".manifest.json")
        if not os.path.isfile(committed_path):
            problems.append(f"{name}: 커밋된 샘플 manifest 가 없다(selftest --update-samples 로 만든다)")
            continue
        fresh = _read_json(os.path.join(ctx.out, name, "manifest.json"))
        for problem in _compare_manifests(fresh, _read_json(committed_path)):
            problems.append(f"{name}: {problem}")
    if problems:
        return False, "; ".join(problems[:5])
    return True, f"다시 만든 manifest {len(names)}개가 커밋본과 구조 정확 일치·숫자 {NUMBER_TOLERANCE:g} 이내"


def case_preview_files(ctx: Context):
    width, height = int(ctx.cfg["Preview"]["Width"]), int(ctx.cfg["Preview"]["Height"])
    problems: list = []
    folders = [("새로 렌더", ctx.preview), ("커밋본", ctx.preview_committed)]
    checked = 0
    for label, folder in folders:
        for name in (ctx.name_of("Box"), ctx.name_of("LTower")):
            paths = [os.path.join(folder, name + suffix) for suffix in ("_original.png", "_exploded.png")]
            for path in paths:
                if not os.path.isfile(path):
                    problems.append(f"{label}: 파일이 없다 {os.path.basename(path)}")
                    continue
                size = _png_size(path)
                if size is None:
                    problems.append(f"{label}: PNG 서명이 아니다 {os.path.basename(path)}")
                elif size != (width, height):
                    problems.append(f"{label}: {os.path.basename(path)} 크기 {size} != {(width, height)}(설정이 바뀌었다면 selftest --update-samples)")
                else:
                    checked += 1
            if all(os.path.isfile(path) for path in paths) and _sha256(paths[0]) == _sha256(paths[1]):
                problems.append(f"{label}: {name} 의 원본과 분해도가 같은 그림이다")
    if problems:
        return False, "; ".join(problems[:5])
    return True, f"PNG {checked}장 모두 서명·크기 {width}x{height} 확인, 샘플마다 원본과 분해도가 다르다"


def case_input_untouched(ctx: Context):
    changed = [os.path.basename(path) for path, digest in ctx.hashes.items() if _sha256(path) != digest]
    if changed:
        return False, f"입력 파일이 바뀌었다: {changed}"
    return True, f"입력 {len(ctx.hashes)}개 파일의 해시가 실행 전후 같다"


def _make_inputs(directory: str, files: dict) -> str:
    """{ 파일 이름: 바이트 또는 문자열 } 로 입력 폴더를 새로 만든다."""
    _fresh_dir(directory)
    for filename, content in files.items():
        mode = "wb" if isinstance(content, bytes) else "w"
        with open(os.path.join(directory, filename), mode) as handle:
            handle.write(content)
    return directory


def _read_bytes(path: str) -> bytes:
    with open(path, "rb") as handle:
        return handle.read()


def _run(ctx: Context, cfg: dict, input_dir: str, out_name: str, only=None) -> tuple:
    out_dir = _fresh_dir(os.path.join(ctx.work, out_name))
    result = pipeline.run_inputs(cfg, input_dir, out_dir, None, only)
    return result, out_dir


def _entry(result: dict, name: str):
    return next((entry for entry in result["Buildings"] if entry["Name"] == name), None)


def case_neg_no_json(ctx: Context):
    glb = _read_bytes(ctx.spec_of("Box")["GlbPath"])
    directory = _make_inputs(os.path.join(ctx.work, "neg_no_json"), {"NoJson.glb": glb})
    result, out_dir = _run(ctx, ctx.cfg, directory, "out_neg_no_json")
    problems: list = []
    if [item for item in result["Skipped"] if item["Name"] == "NoJson" and item["Reason"] == "NoJson"] == []:
        problems.append(f"Skipped(NoJson) 에 없다: {result['Skipped']}")
    if result["Buildings"]:
        problems.append(f"처리된 건물이 있다: {[b['Name'] for b in result['Buildings']]}")
    if os.path.exists(os.path.join(out_dir, "NoJson")):
        problems.append("출력 폴더가 만들어졌다")
    if not result["Ok"]:
        problems.append("Ok 가 False(종료 코드 0 이어야 한다)")
    if problems:
        return False, "; ".join(problems)
    return True, "json 없는 GLB 는 Skipped(NoJson), 처리·출력 없음, Ok = True(종료 코드 0)"


def case_neg_bad_json(ctx: Context):
    box = ctx.spec_of("LTower")
    good = _read_bytes(box["GlbPath"])
    files = {
        box["Name"] + ".glb": good,
        box["Name"] + ".json": _read_bytes(box["JsonPath"]),
        "BadNegative.glb": good,
        "BadNegative.json": '{ "HeightStuds": -5 }',
        "BadFloors.glb": good,
        "BadFloors.json": '{ "HeightStuds": 60, "Floors": 2.5 }',
        "BadSyntax.glb": good,
        "BadSyntax.json": '{ "HeightStuds": ',
    }
    directory = _make_inputs(os.path.join(ctx.work, "neg_bad_json"), files)
    result, _out = _run(ctx, ctx.cfg, directory, "out_neg_bad_json")
    problems: list = []
    for name in ("BadNegative", "BadFloors", "BadSyntax"):
        entry = _entry(result, name)
        if entry is None or entry["Status"] != "Error" or not any("BadJson" in text for text in entry["Errors"]):
            problems.append(f"{name} 이 BadJson 오류가 아니다: {entry}")
    other = _entry(result, box["Name"])
    if other is None or other["Status"] != "Passed":
        problems.append(f"다른 건물이 계속 처리되지 않았다: {other and other['Status']}")
    if result["Ok"]:
        problems.append("오류가 있는데 Ok = True")
    if problems:
        return False, "; ".join(problems)
    return True, "깨진 json 3종(높이 음수·Floors 소수·문법 오류)은 Error(BadJson), 다른 건물은 Passed 로 계속 처리"


def case_neg_broken_glb(ctx: Context):
    spec = ctx.spec_of("LTower")
    good = _read_bytes(spec["GlbPath"])
    files = {
        spec["Name"] + ".glb": good,
        spec["Name"] + ".json": _read_bytes(spec["JsonPath"]),
        "BrokenZero.glb": b"",
        "BrokenZero.json": '{ "HeightStuds": 60 }',
        "BrokenTruncated.glb": good[: len(good) // 2],
        "BrokenTruncated.json": '{ "HeightStuds": 60 }',
    }
    directory = _make_inputs(os.path.join(ctx.work, "neg_broken_glb"), files)
    result, _out = _run(ctx, ctx.cfg, directory, "out_neg_broken_glb")
    problems: list = []
    for name in ("BrokenZero", "BrokenTruncated"):
        entry = _entry(result, name)
        if entry is None or entry["Status"] != "Error" or not any(text.startswith("BadInput") for text in entry["Errors"]):
            problems.append(f"{name} 이 BadInput 오류가 아니다: {entry}")
    other = _entry(result, spec["Name"])
    if other is None or other["Status"] != "Passed":
        problems.append(f"다음 건물이 계속 처리되지 않았다: {other and other['Status']}")
    if problems:
        return False, "; ".join(problems)
    return True, "0바이트·잘린 GLB 는 Error(BadInput), Blender 는 죽지 않고 다음 건물을 Passed 로 처리"


def case_neg_triangle_cap(ctx: Context):
    cfg = copy.deepcopy(ctx.cfg)
    cfg["Piece"]["MaxTriangles"] = SMALL_TRIANGLE_CAP
    spec = ctx.spec_of("Box")
    out_dir = _fresh_dir(os.path.join(ctx.work, "out_neg_triangle_cap"))
    report = pipeline.process_building(spec, cfg, {"OutDir": out_dir, "PreviewDir": None})
    name = spec["Name"]
    by_id = {check["Id"]: check for check in report["Checks"]}
    problems: list = []
    if report["Status"] != "Failed":
        problems.append(f"Status = {report['Status']} (Failed 여야 한다) 오류 {report['Errors']}")
    if by_id.get("PieceTriangleCap", {}).get("Ok", True):
        problems.append("PieceTriangleCap 검사가 실패하지 않았다")
    for forbidden in (os.path.join(out_dir, name, name + ".fbx"), os.path.join(out_dir, name, "manifest.json")):
        if os.path.exists(forbidden):
            problems.append(f"실패한 건물인데 {os.path.basename(forbidden)} 가 출력됐다")
    if not os.path.isfile(os.path.join(out_dir, name, "report.json")):
        problems.append("report.json 이 없다")
    if problems:
        return False, "; ".join(problems)
    return True, f"상한 {SMALL_TRIANGLE_CAP}: PieceTriangleCap 실패, Status = Failed, FBX·manifest 미출력, 리포트만 남음"


def case_neg_grid_too_large(ctx: Context):
    cfg = copy.deepcopy(ctx.cfg)
    cfg["Grid"]["PieceWidth"] = TINY_PIECE_WIDTH
    out_dir = _fresh_dir(os.path.join(ctx.work, "out_neg_grid"))
    report = pipeline.process_building(ctx.spec_of("Box"), cfg, {"OutDir": out_dir, "PreviewDir": None})
    problems: list = []
    if report["Status"] != "Error" or not any(text.startswith("GridTooLarge") for text in report["Errors"]):
        problems.append(f"GridTooLarge 오류가 아니다: {report['Status']} {report['Errors']}")
    if os.path.exists(os.path.join(out_dir, ctx.name_of("Box"), ctx.name_of("Box") + ".fbx")):
        problems.append("FBX 가 출력됐다")
    if problems:
        return False, "; ".join(problems)
    return True, f"PieceWidth {TINY_PIECE_WIDTH:g}: {report['Errors'][0][:80]}"


def case_no_input(ctx: Context):
    problems: list = []
    missing = os.path.join(ctx.work, "no_such_input_folder")
    empty = _make_inputs(os.path.join(ctx.work, "empty_inputs"), {})
    for label, directory in (("없는 폴더", missing), ("빈 폴더", empty)):
        result, _out = _run(ctx, ctx.cfg, directory, "out_no_input")
        if not result["NoInput"] or not result["Ok"] or result["Buildings"] or result["Skipped"]:
            problems.append(f"{label}: NoInput={result['NoInput']} Ok={result['Ok']} 건물={len(result['Buildings'])}")
    if problems:
        return False, "; ".join(problems)
    return True, "입력 폴더가 없거나 비면 NoInput = True, Ok = True"


def case_decimate_heavy(ctx: Context):
    """(계약 밖 추가 시험) 고밀도 샘플: 전체 감소가 목표에 맞고, 조각 상한을 넘는 조각은 모양을 지키며 줄어든다."""
    spec = samples.write_heavy(ctx.cfg, ctx.inputs, HEAVY_NAME)
    box = ctx.cfg["Samples"]["Box"]
    cfg = copy.deepcopy(ctx.cfg)
    cfg["Grid"]["PieceWidth"] = max(box["Width"], box["Depth"]) / 2  # 조각 수를 줄여 조각마다 삼각형이 많게
    cfg["Piece"]["MaxTriangles"] = HEAVY_PIECE_CAP
    out_dir = _fresh_dir(os.path.join(ctx.work, "out_decimate_heavy"))
    report = pipeline.process_building(spec, cfg, {"OutDir": out_dir, "PreviewDir": None})
    problems: list = []
    if report["Status"] != "Passed":
        failing = [f"{c['Id']}: {c['Detail']}" for c in report["Checks"] if not c["Ok"]]
        problems.append(f"Status = {report['Status']} 오류 {report['Errors']} 실패 검사 {failing}")
    target = cfg["Decimate"]["TargetTriangles"]
    decimate = report["Decimate"]
    if decimate.get("Before", 0) <= target:
        problems.append(f"고밀도 샘플이 목표보다 가볍다({decimate.get('Before')} <= {target})")
    elif decimate["After"] > target * (1 + cfg["Decimate"]["TargetTolerance"]):
        problems.append(f"감소가 목표를 못 맞췄다({decimate['After']} > {target})")
    totals = report.get("Totals", {})
    if totals.get("MaxPieceTriangles", HEAVY_PIECE_CAP + 1) > HEAVY_PIECE_CAP:
        problems.append(f"조각 최대 삼각형 {totals.get('MaxPieceTriangles')} > 상한 {HEAVY_PIECE_CAP}")
    if problems:
        return False, "; ".join(problems)
    return True, f"{decimate['Before']} → {decimate['After']} 삼각형(목표 {target}), 조각 {totals['PieceCount']}개 최대 {totals['MaxPieceTriangles']} <= {HEAVY_PIECE_CAP}, 검사 9개 통과"


def _manifest_extent(manifest: dict) -> float:
    """manifest 조각 상자들의 좌표 절댓값 최댓값(stud). 조각 정점은 건물 로컬 좌표라 FBX 정점 절댓값 최댓값이 이 값과 같아야 한다."""
    worst = 0.0
    for piece in manifest["Pieces"]:
        for axis in "xyz":
            half = piece["Size"][axis] / 2
            worst = max(worst, abs(piece["Center"][axis]) + half)
    return worst


def case_fbx_units(ctx: Context):
    """FBX 파일 안의 정점 숫자가 stud 다(UnitScaleFactor 로 곱해 읽지 않은 원시 숫자). 왕복 검사가 가리지 못하는 100 배 오류를 잡는다."""
    facts_list: list = []
    for key in ("Box", "LTower"):
        name = ctx.name_of(key)
        directory = os.path.join(ctx.out, name)
        manifest = _read_json(os.path.join(directory, "manifest.json"))
        facts = exporter.read_fbx_facts(os.path.join(directory, name + ".fbx"))
        if facts is None:
            return False, "Blender 의 FBX 파서(io_scene_fbx.parse_fbx)를 쓸 수 없어 파일 안 숫자를 확인하지 못했다"
        expected = _manifest_extent(manifest)
        scale = float(ctx.cfg["Output"]["Fbx"]["GlobalScale"])
        if abs(facts["MaxAbsVertex"] - expected * scale) > NUMBER_TOLERANCE * max(1.0, expected):
            return False, f"{name}: FBX 정점 절댓값 최댓값 {facts['MaxAbsVertex']:.4f} != manifest 기대 {expected * scale:.4f} (stud × GlobalScale {scale:g}, UnitScaleFactor {facts['UnitScaleFactor']:g})"
        facts_list.append(f"{name} 최댓값 {facts['MaxAbsVertex']:.3f} = 기대 {expected * scale:.3f}")
    return True, "; ".join(facts_list) + f" (UnitScaleFactor {facts['UnitScaleFactor']:g}, 파일 안 숫자 = stud)"


def _write_textured_sample(ctx: Context, name: str) -> dict:
    """SampleBox 모양에 '포장된 이미지 텍스처'(Principled Base Color 에 연결)를 입힌 GLB·json 을 쓴다(실제 3D AI GLB 와 같은 구조). 회귀 시험용(커밋하지 않는다)."""
    import bpy

    box = ctx.cfg["Samples"]["Box"]
    scene.reset_scene()
    bm = samples.build_sample_bmesh(ctx.cfg, "Box")
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    image = bpy.data.images.new("TexturePacked", 64, 64)
    image.pixels = [0.2, 0.6, 0.3, 1.0] * (64 * 64)
    image.pack()
    wall = samples._make_material(samples.WALL_MATERIAL)  # noqa: SLF001 - 시험 전용 재사용
    node = wall.node_tree.nodes.new("ShaderNodeTexImage")
    node.image = image
    principled = wall.node_tree.nodes.get("Principled BSDF")
    wall.node_tree.links.new(node.outputs["Color"], principled.inputs["Base Color"])
    mesh.materials.append(wall)
    mesh.materials.append(samples._make_material(samples.ROOM_MATERIAL))  # noqa: SLF001
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    for other in bpy.context.scene.objects:
        other.select_set(other is obj)
    bpy.context.view_layer.objects.active = obj
    glb_path = os.path.join(ctx.inputs, name + ".glb")
    json_path = os.path.join(ctx.inputs, name + ".json")
    bpy.ops.export_scene.gltf(filepath=glb_path, export_format="GLB", use_selection=True, export_yup=True, export_apply=False, export_materials="EXPORT")
    scene.reset_scene()
    with open(json_path, "w", encoding="utf-8", newline="\n") as handle:
        json.dump({"HeightStuds": box["HeightStuds"], "Floors": box["Floors"]}, handle)
        handle.write("\n")
    return {"Name": name, "GlbPath": glb_path, "JsonPath": json_path, "HeightStuds": float(box["HeightStuds"]), "Floors": int(box["Floors"]), "FloorsDerived": False}


def case_fbx_texture(ctx: Context):
    """텍스처가 있는 GLB(포장 이미지 + Base Color)를 돌린 FBX 에 텍스처 내용이 들어 있다(원래 텍스처 유지). 텍스처가 없는 샘플로는 잡히지 않는 결함의 회귀 시험."""
    name = "SampleTextured"
    spec = _write_textured_sample(ctx, name)
    out_dir = _fresh_dir(os.path.join(ctx.work, "out_fbx_texture"))
    report = pipeline.process_building(spec, ctx.cfg, {"OutDir": out_dir, "PreviewDir": None})
    if report["Status"] != "Passed":
        return False, f"Status = {report['Status']} 오류 {report['Errors']} 실패 검사 {[c['Id'] for c in report['Checks'] if not c['Ok']]}"
    facts = exporter.read_fbx_facts(os.path.join(out_dir, name, name + ".fbx"))
    if facts is None:
        return False, "Blender 의 FBX 파서를 쓸 수 없어 텍스처를 확인하지 못했다"
    problems = exporter.check_fbx_textures(facts, 1)
    if not facts["Videos"]:
        problems.append("FBX 에 텍스처(Video) 노드가 없다")
    leftovers = [entry for entry in os.listdir(os.path.join(out_dir, name)) if entry.endswith(".fbm") or entry == "_tmp"]
    if leftovers:
        problems.append(f"출력 폴더에 임시 폴더가 남았다: {leftovers}")
    if problems:
        return False, "; ".join(problems)
    video = facts["Videos"][0]
    return True, f"Passed, FBX 텍스처 {len(facts['Videos'])}개(내용 {video['ContentBytes']} 바이트, 이름 {os.path.basename(video['Filename'].replace(chr(92), '/'))})"


def case_preview_oserror(ctx: Context):
    """미리보기 폴더를 만들 수 없어도(OSError) 건물 결과는 Passed 로 남고 PreviewFailed 경고만 생긴다(FBX·manifest 는 그대로 출력)."""
    blocker = os.path.join(ctx.work, "preview_blocker")
    with open(blocker, "w", encoding="utf-8") as handle:
        handle.write("폴더가 있어야 할 자리에 파일이 있다")
    out_dir = _fresh_dir(os.path.join(ctx.work, "out_preview_oserror"))
    spec = ctx.spec_of("Box")
    name = spec["Name"]
    report = pipeline.process_building(spec, ctx.cfg, {"OutDir": out_dir, "PreviewDir": os.path.join(blocker, "sub")})
    problems: list = []
    if report["Status"] != "Passed":
        problems.append(f"Status = {report['Status']} (Passed 여야 한다) 오류 {report['Errors']}")
    if not any(text.startswith("PreviewFailed") for text in report["Warnings"]):
        problems.append(f"PreviewFailed 경고가 없다: {report['Warnings'][:3]}")
    for required in (os.path.join(out_dir, name, name + ".fbx"), os.path.join(out_dir, name, "manifest.json")):
        if not os.path.isfile(required):
            problems.append(f"{os.path.basename(required)} 가 없다")
    if problems:
        return False, "; ".join(problems)
    return True, "미리보기 OSError → Status = Passed, 경고 PreviewFailed, FBX·manifest 출력 유지"


def case_open_source(ctx: Context):
    """원본 GLB 가 조금 열려 있어도(바깥 벽 삼각형 하나 삭제) SourceOpenEdges 경고만 남고 Passed 로 끝난다 — CapsClosed 는 열린 원본에서는 경고로 낮아진다(계약 §10 위험 ③)."""
    name = "SampleOpenBox"
    spec = samples.write_variant(ctx.cfg, ctx.inputs, name, "open")
    out_dir = _fresh_dir(os.path.join(ctx.work, "out_open_source"))
    report = pipeline.process_building(spec, ctx.cfg, {"OutDir": out_dir, "PreviewDir": None})
    by_id = {check["Id"]: check for check in report["Checks"]}
    problems: list = []
    if report["Status"] != "Passed":
        problems.append(f"Status = {report['Status']} (Passed 여야 한다) 오류 {report['Errors']} 실패 검사 {[c['Id'] for c in report['Checks'] if not c['Ok']]}")
    if not any(text.startswith("SourceOpenEdges") for text in report["Warnings"]):
        problems.append(f"SourceOpenEdges 경고가 없다(시험이 공허하다): {report['Warnings'][:3]}")
    if report.get("Source", {}).get("Watertight", True):
        problems.append("원본이 막힌 메시로 읽혔다")
    if not by_id.get("CapsClosed", {}).get("Ok"):
        problems.append("CapsClosed 가 실패했다(열린 원본에서는 경고여야 한다)")
    for required in (os.path.join(out_dir, name, name + ".fbx"), os.path.join(out_dir, name, "manifest.json")):
        if not os.path.isfile(required):
            problems.append(f"{os.path.basename(required)} 가 출력되지 않았다")
    pieces = report.get("Pieces", [])
    closed = sum(1 for piece in pieces if piece["OpenCapEdges"] == 0)
    if pieces and closed == 0:
        problems.append("모든 조각의 단면이 열려 있다(막을 수 있는 고리까지 못 채웠다)")
    if problems:
        return False, "; ".join(problems)
    return True, f"삼각형 1개 삭제(SourceOpenEdges): Status = Passed, CapsClosed 경고, 단면이 막힌 조각 {closed}/{len(pieces)}개, FBX·manifest 출력"


def case_overlap_shells(ctx: Context):
    """서로 파고든 닫힌 정육면체 둘(껍질 교차)도 단면을 껍질별로 채워 Passed 로 끝난다(검사 9개 전부, 열린 단면 0)."""
    name = "SampleOverlap"
    spec = samples.write_variant(ctx.cfg, ctx.inputs, name, "overlap")
    out_dir = _fresh_dir(os.path.join(ctx.work, "out_overlap_shells"))
    report = pipeline.process_building(spec, ctx.cfg, {"OutDir": out_dir, "PreviewDir": None})
    problems: list = []
    if report["Status"] != "Passed":
        failing = [f"{c['Id']}: {c['Detail']}" for c in report["Checks"] if not c["Ok"]]
        problems.append(f"Status = {report['Status']} (Passed 여야 한다) 오류 {report['Errors']} 실패 검사 {failing}")
    if not report.get("Source", {}).get("Watertight", False):
        problems.append("원본이 막힌 메시로 읽히지 않았다(각 정육면체는 막힌 다양체여야 한다)")
    open_pieces = [piece["Name"] for piece in report.get("Pieces", []) if piece["OpenCapEdges"] > 0]
    if open_pieces:
        problems.append(f"열린 단면 조각 {len(open_pieces)}개: {open_pieces[:3]}")
    if not os.path.isfile(os.path.join(out_dir, name, "manifest.json")):
        problems.append("manifest.json 이 출력되지 않았다")
    if problems:
        return False, "; ".join(problems)
    return True, f"겹친 정육면체 둘(오프셋 {samples.OVERLAP_OFFSET_STUDS}): Status = Passed, 조각 {report['Totals']['PieceCount']}개, 열린 단면 0, 검사 9개 통과"


CASES = (
    ("core-tests", case_core_tests),
    ("sample-box", case_sample_box),
    ("sample-ltower", case_sample_ltower),
    ("cap-area-box", case_cap_area_box),
    ("coplanar-planes", case_coplanar_planes),
    ("fbx-roundtrip", case_fbx_roundtrip),
    ("determinism", case_determinism),
    ("samples-match-committed", case_samples_match_committed),
    ("preview-files", case_preview_files),
    ("input-untouched", case_input_untouched),
    ("neg-no-json", case_neg_no_json),
    ("neg-bad-json", case_neg_bad_json),
    ("neg-broken-glb", case_neg_broken_glb),
    ("neg-triangle-cap", case_neg_triangle_cap),
    ("neg-grid-too-large", case_neg_grid_too_large),
    ("no-input", case_no_input),
    ("decimate-heavy", case_decimate_heavy),
    ("fbx-units", case_fbx_units),
    ("fbx-texture", case_fbx_texture),
    ("preview-oserror", case_preview_oserror),
    ("open-source", case_open_source),
    ("overlap-shells", case_overlap_shells),
)


def run_all(cfg: dict, args: dict) -> list:
    """모든 케이스를 차례로 실행해 [{ Id, Ok, Detail }] 를 돌려준다."""
    ctx = Context(cfg, args)
    results: list = []
    try:
        _prepare(ctx)
        prepared = True
    except Exception as exc:  # noqa: BLE001 - 준비가 실패하면 케이스를 돌릴 수 없다
        results.append({"Id": "prepare", "Ok": False, "Detail": f"샘플 만들기 실패: {type(exc).__name__}: {exc}"})
        prepared = False
    for case_id, function in CASES:
        started = time.perf_counter()
        if not prepared and case_id != "core-tests":
            results.append({"Id": case_id, "Ok": False, "Detail": "샘플을 만들지 못해 건너뛰었다"})
            continue
        try:
            ok, detail = function(ctx)
        except Exception as exc:  # noqa: BLE001 - 케이스 하나의 예외가 나머지를 막지 않게
            import traceback

            traceback.print_exc()
            ok, detail = False, f"예외 {type(exc).__name__}: {exc}"
        finally:
            scene.reset_scene()
        results.append({"Id": case_id, "Ok": bool(ok), "Detail": str(detail)})
        print(f"[selftest] {'통과' if ok else '실패'} {case_id} ({time.perf_counter() - started:.1f}초) {detail}", flush=True)
    return results

