"""건물 하나를 처리하는 전체 순서와 입력 폴더 처리(bpy 전용). 계약: docs/stages/stage-9b.md §3.5.

임포트 → 중복 정점 병합 → 정규화(바닥 중심 원점·균등 스케일) → 삼각형 감소 → 격자(grid.plan_grid) → bisect 자르기 + 단면 막기 → 빈 칸 제외 → 칸 통계
→ merge.plan_merges → 병합 실행 → 조각 삼각형 상한 → PieceIn → 이웃·받침 → manifest 조립·검증 → 검사 9개 → (통과 시) FBX·manifest.json·미리보기 → FBX 왕복 검사 → 리포트.
**Failed/Error 이면 FBX·manifest.json 을 쓰지 않는다**(리포트만). 같은 건물의 지난 FBX·manifest 는 시작할 때 지운다(실패한 실행 뒤에 낡은 출력이 남아 게임에 들어가지 않게). 낡은 미리보기 PNG 도 시작 때 지운다.
파일 지우기·리포트 쓰기의 OSError(파일 잠김 등)와 미리보기의 모든 예외는 건물 단위로 격리한다(run 전체를 멈추지 않는다. 미리보기는 경고만).
"""
from __future__ import annotations

import os
import shutil
import time
import traceback

import bpy
from fracture_core import discover, geom, grid, manifest as manifest_mod, merge, report as report_mod, support
from fracture_core.errors import FractureError

from . import cutter, exporter, pieces as pieces_mod, preview, scene

CAP_VIEWPORT_COLOR = preview.CAP_VIEWPORT_COLOR
_TEMP_DIR = "_tmp"


def _cap_material(cfg: dict):
    """'Interior' 재질(원본 재질과 별개). 이름이 이미 쓰이면 새 재질을 만든다(Blender 가 접미사를 붙인다)."""
    material = bpy.data.materials.new(str(cfg["Cut"]["CapMaterialName"]))
    material.diffuse_color = CAP_VIEWPORT_COLOR
    return material


def _vec(values) -> list:
    return [float(v) for v in values]


def _clear_stale_outputs(out_dir: str, name: str) -> None:
    for filename in (name + ".fbx", "manifest.json", "report.json", "report.md"):
        path = os.path.join(out_dir, filename)
        if os.path.isfile(path):
            os.remove(path)
    shutil.rmtree(os.path.join(out_dir, _TEMP_DIR), ignore_errors=True)


def _preview_paths(preview_dir: str, name: str) -> list:
    return [os.path.join(preview_dir, name + "_original.png"), os.path.join(preview_dir, name + "_exploded.png")]


def _clear_stale_previews(preview_dir: str | None, name: str, report: dict) -> None:
    """지난 실행의 미리보기 PNG 를 지운다(실패한 실행 뒤에 낡은 미리보기가 남지 않게). 못 지워도 건물 결과는 바꾸지 않고 경고만 남긴다."""
    if not preview_dir:
        return
    for path in _preview_paths(preview_dir, name):
        try:
            if os.path.isfile(path):
                os.remove(path)
        except OSError as exc:
            report["Warnings"].append(f"PreviewStaleNotCleared: {os.path.basename(path)}: {exc}")


def process_building(spec: dict, cfg: dict, dirs: dict) -> dict:
    """건물 하나를 처리해 리포트 dict 를 돌려준다(항상 report.json·report.md 를 쓴다). 예외는 리포트의 Errors 로 잡는다.
    spec = discover.discover_inputs 의 Buildings 항목(Name, GlbPath, HeightStuds, Floors, FloorsDerived). dirs = { OutDir(절대), PreviewDir(절대 또는 None) }."""
    name = spec["Name"]
    budget = scene.Budget(cfg["Timeouts"]["BuildingSeconds"])
    timings = scene.Timings(budget)
    report = report_mod.new_report(name, {})
    report["Timings"] = timings.values
    out_dir = os.path.join(dirs["OutDir"], name)
    try:
        # 낡은 출력을 못 지우면(Windows 에서 파일이 잠긴 경우 등) 이 건물만 Error 로 두고 처리하지 않는다 — 낡은 FBX 가 새 결과처럼 남을 수 있으므로.
        os.makedirs(out_dir, exist_ok=True)
        _clear_stale_outputs(out_dir, name)
        _clear_stale_previews(dirs.get("PreviewDir"), name, report)
        _process(spec, cfg, dirs, report, timings, out_dir)
    except FractureError as exc:
        report["Errors"].append(str(exc))
    except OSError as exc:
        traceback.print_exc()
        report["Errors"].append(f"FileSystem: {type(exc).__name__}: {exc}")
    except Exception as exc:  # noqa: BLE001 - 어떤 실패든 이 건물의 Error 로 잡고 다음 건물로 간다
        traceback.print_exc()
        report["Errors"].append(f"BlenderApi: {type(exc).__name__}: {exc}")
    finally:
        shutil.rmtree(os.path.join(out_dir, _TEMP_DIR), ignore_errors=True)
        scene.reset_scene()
    report["Timings"]["Total"] = round(budget.elapsed(), 3)
    report_mod.finalize(report)
    try:
        exporter.write_report(out_dir, report)
    except OSError as exc:  # 리포트 파일이 잠겨 못 써도 run 전체를 멈추지 않는다 — 이 건물을 Error 로 하고 다음 건물로 간다
        traceback.print_exc()
        report["Errors"].append(f"ReportWriteFailed: {type(exc).__name__}: {exc}")
        report_mod.finalize(report)
    return report


def _process(spec: dict, cfg: dict, dirs: dict, report: dict, timings, out_dir: str) -> None:
    name = spec["Name"]
    budget = timings.budget
    scene.reset_scene()
    scene.setup_scene_units(cfg)

    # 1) 임포트 → 중복 정점 병합 → 정규화
    with timings.stage("Import"):
        bm, materials = scene.import_glb(spec["GlbPath"])
        merged = scene.weld_duplicates(bm, cfg)
        scale = scene.normalize(bm, spec["HeightStuds"], cfg)
        flipped = scene.fix_orientation(bm)
        scene.triangulate_all(bm)
        scene.remove_loose(bm)
        edges = scene.edge_stats(bm)
        mn, mx = scene.manifest_bounds(bm)
    watertight = edges["Open"] == 0 and edges["NonManifold"] == 0
    places = int(cfg["Output"]["DecimalPlaces"])
    size = [round(mx[i] - mn[i], places) for i in range(3)]  # manifest Size 와 같은 자리로 반올림(float32 GLB 의 1e-6 잡음이 격자 칸을 한 줄 더 만들지 않게)
    report["Source"] = {
        "File": os.path.basename(spec["GlbPath"]),
        "Triangles": scene.triangle_count(bm),
        "Vertices": len(bm.verts),
        "MergedVertices": merged,
        "OpenEdges": edges["Open"],
        "Watertight": watertight,
        "BoundsMin": _vec(mn),
        "BoundsMax": _vec(mx),
    }
    report["Input"] = {"HeightStuds": spec["HeightStuds"], "Floors": spec["Floors"], "FloorsDerived": bool(spec.get("FloorsDerived", False))}
    report["Scale"] = scale
    if edges["Open"] > 0:
        report["Warnings"].append(f"SourceOpenEdges: {edges['Open']}")
    if edges["NonManifold"] > 0:
        report["Warnings"].append(f"SourceNonManifoldEdges: {edges['NonManifold']}")
    if flipped:
        report["Warnings"].append("SourceNormalsFlipped: 막힌 메시의 면 방향이 안쪽이라 뒤집었다")

    # 2) 삼각형 감소(원본 bm 은 미리보기용으로 남긴다)
    with timings.stage("Decimate"):
        work, decimated = scene.decimate(bm, materials, cfg)
        if work is bm:
            work = bm.copy()
        source_volume = abs(scene.signed_volume(work))
    report["Decimate"] = decimated

    # 3) 격자·자르기·칸 통계
    plan = grid.plan_grid(cfg, size, int(spec["Floors"]))
    planes = grid.cut_planes(plan, cfg)
    cutter.check_plane_count(planes)
    cap_material = _cap_material(cfg)
    cap_slot = len(materials)
    with timings.stage("Cut"):
        cells = cutter.cut_cells(work, planes, cfg, cap_slot, budget)
    with timings.stage("Stats"):
        stats = []
        for key in sorted(cells):
            stat = cutter.cell_stat(key, cells[key], plan, planes, cfg, cap_slot)
            if cutter.is_empty_cell(stat, cfg, watertight):
                cells.pop(key).free()
            else:
                stats.append(stat)
    report["Grid"] = {
        "Nx": plan["Nx"],
        "Nz": plan["Nz"],
        "Floors": plan["Floors"],
        "FloorHeight": plan["FloorHeight"],
        "PieceWidth": cfg["Grid"]["PieceWidth"],
        "CellCount": plan["CellCount"],
        "EmptyCells": plan["CellCount"] - len(stats),
    }
    if not stats:
        raise FractureError("NoGeometry", "자른 칸에 메시가 하나도 없다")

    # 4) 병합 계획 → 실행 → 조각
    with timings.stage("Merge"):
        merge_result = merge.plan_merges(stats, plan, cfg)
        report["Warnings"].extend(merge_result["Warnings"])
        pieces, piece_warnings = pieces_mod.build_pieces(merge_result["Groups"], cells, plan, planes, cfg, cap_slot, name, budget, watertight)
        report["Warnings"].extend(piece_warnings)
        for leftover in cells.values():
            leftover.free()
    try:
        _finish(spec, cfg, dirs, report, timings, out_dir, plan, size, pieces, stats, materials, cap_material, bm, decimated, source_volume, watertight, mn, mx)
    finally:
        for piece in pieces:
            piece["Bm"].free()
        bm.free()


def _finish(spec, cfg, dirs, report, timings, out_dir, plan, size, pieces, stats, materials, cap_material, original, decimated, source_volume, watertight, src_min, src_max) -> None:
    name = spec["Name"]
    checks_cfg = cfg["Checks"]
    manifest_cfg = cfg["Manifest"]
    if len(pieces) > int(manifest_cfg["MaxPieces"]):
        raise FractureError("TooManyPieces", f"조각 수 {len(pieces)} 가 상한 {manifest_cfg['MaxPieces']} 을 넘는다(Grid.PieceWidth 를 키울 것)")

    # 5) PieceIn → 이웃·받침 → manifest → 검증
    with timings.stage("Manifest"):
        piece_ins = [{key: value for key, value in piece.items() if key not in ("Bm", "ExtentOk")} for piece in pieces]
        neighbors = support.build_neighbors(piece_ins, stats, cfg)
        supported, support_warnings = support.build_supported_by(piece_ins, neighbors, cfg)
        report["Warnings"].extend(support_warnings)
        manifest = manifest_mod.assemble_manifest(spec["Name"], size, int(spec["Floors"]), plan["FloorHeight"], piece_ins, neighbors, supported, cfg)
        problems = manifest_mod.validate_manifest(manifest_cfg, manifest)
    report["Manifest"] = {"Valid": len(problems) == 0, "Errors": problems}

    by_name = {piece["Name"]: piece for piece in pieces}
    ordered = [by_name[entry["Name"]] for entry in manifest["Pieces"]]
    report["Pieces"] = [
        {
            "Name": piece["Name"],
            "Floor": piece["Floor"],
            "Triangles": piece["Triangles"],
            "Volume": piece["Volume"],
            "BoxVolume": geom.box_volume(piece["Min"], piece["Max"]),
            "Cells": len(piece["Cells"]),
            "OpenCapEdges": piece["OpenCapEdges"],
            "BoundsMin": _vec(piece["Min"]),
            "BoundsMax": _vec(piece["Max"]),
        }
        for piece in ordered
    ]
    union_min, union_max = geom.box_union([(piece["Min"], piece["Max"]) for piece in pieces])
    error_ratio = geom.axis_error_ratio((union_min, union_max), (src_min, src_max))
    triangle_sum = sum(piece["Triangles"] for piece in pieces)
    volume_sum = sum(piece["Volume"] for piece in pieces)
    report["Totals"] = {
        "PieceCount": len(pieces),
        "Triangles": triangle_sum,
        "MaxPieceTriangles": max(piece["Triangles"] for piece in pieces),
        "MergedPieces": sum(1 for piece in pieces if len(piece["Cells"]) > 1),
        "Volume": volume_sum,
        "SourceVolume": source_volume,
    }
    report["Bounds"] = {
        "SourceMin": _vec(src_min),
        "SourceMax": _vec(src_max),
        "UnionMin": _vec(union_min),
        "UnionMax": _vec(union_max),
        "MaxErrorRatio": error_ratio,
    }

    # 6) 검사 9개(FbxRoundTrip 은 FBX 를 만든 뒤)
    add = report_mod.add_check
    add(report, "ManifestValid", not problems, "; ".join(problems[:3]))
    count_ok = 1 <= len(pieces) <= int(manifest_cfg["MaxPieces"])
    add(report, "PieceCount", count_ok, f"조각 {len(pieces)}개(상한 {manifest_cfg['MaxPieces']})")
    empty = [p["Name"] for p in pieces if p["Triangles"] == 0 or (watertight and p["Volume"] <= 0) or not p["ExtentOk"]]
    add(report, "NoEmptyPieces", not empty, f"빈 조각: {', '.join(empty[:5])}" if empty else "빈 조각 없음")
    cap = int(cfg["Piece"]["MaxTriangles"])
    over = [f"{p['Name']}={p['Triangles']}" for p in pieces if p["Triangles"] > cap]
    add(report, "PieceTriangleCap", not over, f"상한 {cap} 초과: {', '.join(over[:5])}" if over else f"최대 {report['Totals']['MaxPieceTriangles']} <= {cap}")
    limit = decimated["Target"] * (1.0 + float(cfg["Decimate"]["TargetTolerance"]))
    add(report, "TriangleTarget", decimated["After"] <= limit, f"감소 후 {decimated['After']} (목표 {decimated['Target']}, 허용 {limit:.0f})")
    bounds_limit = float(checks_cfg["BoundsErrorRatio"])
    add(report, "BoundsMatch", error_ratio <= bounds_limit, f"최대 오차 비율 {error_ratio:.5f} (허용 {bounds_limit:g})")
    open_caps = [f"{p['Name']}={p['OpenCapEdges']}" for p in pieces if p["OpenCapEdges"] > 0]
    if open_caps and not watertight:
        # 계약 §10 위험③: 열린 원본(바닥·한 면 누락 등)을 평면으로 자르면 단면이 닫힌 고리가 아니라 열린 사슬이 되어 채울 수 없다 → 실패가 아니라 경고로 남기고 진행한다.
        add(report, "CapsClosed", True, f"경고: 원본이 열린 메시라 일부 단면이 열려 있다({', '.join(open_caps[:5])})")
        report["Warnings"].append(f"SourceOpenCaps: 열린 단면 가장자리가 있는 조각 {len(open_caps)}개")
    else:
        add(report, "CapsClosed", not open_caps, f"열린 단면 가장자리: {', '.join(open_caps[:5])}" if open_caps else "모든 단면이 막혔다")
    if watertight and source_volume > 0:
        relative = abs(volume_sum - source_volume) / source_volume
        add(report, "VolumeConserved", relative <= float(checks_cfg["VolumeTolerance"]), f"조각 부피 합 {volume_sum:.2f} vs 원본 {source_volume:.2f} (차이 {relative:.5f}, 허용 {checks_cfg['VolumeTolerance']:g})")
    else:
        add(report, "VolumeConserved", True, "해당 없음: 원본이 열린 메시라 부피를 비교하지 않는다")

    previous_ok = all(check["Ok"] for check in report["Checks"])
    if not previous_ok:
        add(report, "FbxRoundTrip", True, "해당 없음: 앞선 검사가 실패해 FBX 를 만들지 않았다")
        return

    # 7) FBX 내보내기 → 왕복 검사 → (통과 시) 출력 파일 확정
    temp_dir = os.path.join(out_dir, _TEMP_DIR)
    temp_fbx = os.path.join(temp_dir, name + ".fbx")
    with timings.stage("Export"):
        meshes = [pieces_mod.piece_mesh(piece, materials, cap_material) for piece in ordered]
        objects = exporter.link_objects(meshes)
        try:
            exporter.export_fbx(objects, temp_fbx, cfg)
        finally:
            exporter.remove_objects(objects)
        if checks_cfg["FbxRoundTrip"]:
            boxes = exporter.import_fbx_boxes(temp_fbx)
            ok, detail, _worst = exporter.roundtrip_compare(boxes, manifest, float(checks_cfg["CenterTolerance"]))
            add(report, "FbxRoundTrip", ok, detail)
        else:
            add(report, "FbxRoundTrip", True, "해당 없음: Checks.FbxRoundTrip 이 꺼져 있다")
    if not all(check["Ok"] for check in report["Checks"]):
        return
    for entry in sorted(os.listdir(temp_dir)):
        shutil.move(os.path.join(temp_dir, entry), os.path.join(out_dir, entry))
    exporter.write_manifest(os.path.join(out_dir, "manifest.json"), manifest)
    report["Files"] = {"Fbx": name + ".fbx", "Manifest": "manifest.json"}

    # 8) 미리보기(실패해도 건물 결과는 바꾸지 않고 경고만)
    if dirs.get("PreviewDir"):
        with timings.stage("Preview"):
            try:
                made = preview.render_building_previews(original, materials, cap_material, ordered, manifest, size, cfg, dirs["PreviewDir"], name)
                report["Files"]["PreviewOriginal"] = made["Original"].replace("\\", "/")
                report["Files"]["PreviewExploded"] = made["Exploded"].replace("\\", "/")
                report["Files"]["PreviewEngine"] = made["Engine"]
            except FractureError as exc:
                report["Warnings"].append(f"PreviewFailed: {exc}")
                for key in ("PreviewOriginal", "PreviewExploded", "PreviewEngine"):
                    report["Files"].pop(key, None)
            except Exception as exc:  # noqa: BLE001 - bpy 쪽 예외(OSError·AttributeError 등)도 미리보기는 경고로만(확정된 FBX·manifest 를 둔 채 Error 가 되지 않게)
                traceback.print_exc()
                report["Warnings"].append(f"PreviewFailed: {type(exc).__name__}: {exc}")
                for key in ("PreviewOriginal", "PreviewExploded", "PreviewEngine"):
                    report["Files"].pop(key, None)


# ---------------------------------------------------------------------------
# 입력 폴더 처리(run 명령)
# ---------------------------------------------------------------------------


def run_inputs(cfg: dict, input_dir: str, out_dir: str, preview_dir: str | None, only: list | None = None) -> dict:
    """input_dir 의 GLB 를 모두 처리해 run 결과 dict(계약 §3.3)를 돌려준다. 결과 JSON 은 호출자(blender_main)가 쓴다."""
    started = time.perf_counter()
    result = report_mod.new_run_result("run", scene.blender_version())
    inputs = discover.discover_inputs(cfg, input_dir, only)
    result["NoInput"] = bool(inputs["NoInput"])
    result["Skipped"] = list(inputs["Skipped"])
    entries: list = []
    for building in inputs["Buildings"]:
        print(f"[fracture] {building['Name']} 처리 시작", flush=True)
        report = process_building(building, cfg, {"OutDir": out_dir, "PreviewDir": preview_dir})
        entries.append(report_mod.summarize_building(report, os.path.join(out_dir, building["Name"])))
        print(f"[fracture] {building['Name']}: {report['Status']} (조각 {entries[-1]['Pieces']}개)", flush=True)
    for failure in inputs["Errors"]:
        entries.append(
            {
                "Name": failure["Name"],
                "Status": "Error",
                "Pieces": 0,
                "TotalTriangles": 0,
                "MaxPieceTriangles": 0,
                "Errors": [f"{failure['Reason']}: {message}" for message in failure["Messages"]],
                "Checks": [],
                "OutDir": "",
            }
        )
    entries.sort(key=lambda entry: entry["Name"])
    result["Buildings"] = entries
    result["Elapsed"] = round(time.perf_counter() - started, 3)
    report_mod.finalize_run_result(result)
    return result
