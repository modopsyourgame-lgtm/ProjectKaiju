"""Blender 진입 스크립트: `blender -b --factory-startup --python-exit-code 3 -P blender_main.py -- --command run|selftest --config … --result … [옵션]`.

계약: docs/stages/stage-9b.md §3.2~§3.3. `--` 뒤 인자 → 설정(JSON) → run(입력 폴더 처리) 또는 selftest(샘플 시험) → 결과 JSON 쓰기 → 종료 코드(0 = 결과 Ok, 1 = 실패·오류).
처리 못 한 예외는 Blender 의 --python-exit-code(3)로 끝난다. 이 파일은 Blender 안에서만 실행된다(bpy 를 import 하는 fracture_bpy 를 쓴다).
"""
import json
import os
import sys
import time
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)  # tools/fracture: fracture_core·fracture_bpy 를 찾는다


def write_result(path: str, result: dict) -> None:
    """결과 JSON 을 쓴다(폴더가 없으면 만든다)."""
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        json.dump(result, handle, indent=2, ensure_ascii=False, allow_nan=False)
        handle.write("\n")


def failure_result(command: str, version: str, message: str, started: float) -> dict:
    """설정·인자 오류처럼 처리를 시작하지 못했을 때의 결과(Ok = False)."""
    from fracture_core import report

    result = report.new_run_result(command, version)
    result["Ok"] = False
    result["Elapsed"] = round(time.perf_counter() - started, 3)
    if command == "selftest":
        result["Cases"].append({"Id": "startup", "Ok": False, "Detail": message})
    else:
        result["Buildings"].append(
            {"Name": "(시작)", "Status": "Error", "Pieces": 0, "TotalTriangles": 0, "MaxPieceTriangles": 0, "Errors": [message], "Checks": [], "OutDir": ""}
        )
    return result


def main() -> int:
    started = time.perf_counter()
    import bpy  # noqa: F401  (Blender 밖에서 실수로 돌리면 여기서 바로 실패한다)

    from fracture_bpy import pipeline, scene, selftest
    from fracture_core import cli, config, report
    from fracture_core.errors import FractureError

    version = scene.blender_version()
    command = "run"
    result_path = None
    try:
        args = cli.parse_args(cli.split_blender_argv(sys.argv))
        command = args["Command"]
        result_path = args["Result"]
        cfg = config.load_config(args["Config"])
        problems = config.check_config(cfg)
        if problems:
            raise FractureError("BadInput", "설정이 올바르지 않다: " + "; ".join(problems[:5]))

        out_dir = args.get("OutDir") or os.path.abspath(cfg["Output"]["Directory"])
        if command == "run":
            input_dir = args.get("InputDir") or os.path.abspath(cfg["Input"]["Directory"])
            preview_dir = args.get("PreviewDir") or os.path.abspath(cfg["Preview"]["Directory"])
            result = pipeline.run_inputs(cfg, input_dir, out_dir, preview_dir, args["Only"])
        else:
            samples_dir = args.get("SamplesDir") or os.path.abspath(cfg["Samples"]["Directory"])
            preview_dir = args.get("PreviewDir") or os.path.abspath(cfg["Preview"]["Directory"])
            work_dir = args.get("WorkDir") or os.path.join(out_dir, "_selftest")
            result = report.new_run_result("selftest", version)
            result["Cases"] = selftest.run_all(cfg, {"WorkDir": work_dir, "SamplesDir": samples_dir, "PreviewDir": preview_dir, "UpdateSamples": args["UpdateSamples"]})
            result["Elapsed"] = round(time.perf_counter() - started, 3)
            report.finalize_run_result(result)
        result["Elapsed"] = round(time.perf_counter() - started, 3)
    except FractureError as exc:
        print(f"[fracture] 실패: {exc}", flush=True)
        result = failure_result(command, version, str(exc), started)
    except Exception as exc:  # noqa: BLE001 - 결과 파일은 반드시 남긴다
        traceback.print_exc()
        result = failure_result(command, version, f"{type(exc).__name__}: {exc}", started)

    if result_path is not None:
        write_result(result_path, result)
    print(f"[fracture] {command} 끝: Ok={result['Ok']} ({result['Elapsed']}초)", flush=True)
    return 0 if result["Ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
