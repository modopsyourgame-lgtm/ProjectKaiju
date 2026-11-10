"""리포트·결과 JSON 시험. 사양: "자체 검증: 건물마다 조각 수, 조각별·전체 삼각형 수, 빈 조각 0개, 조각 경계 합집합이 원본 경계와 일치, 단면이 막혔는지 검사한 리포트"."""
import copy
import json
import unittest

from fracture_core import report


def full_report():
    rep = report.new_report("Tiny", {"File": "Tiny.glb", "Triangles": 100})
    rep["Input"] = {"HeightStuds": 20, "Floors": 2, "FloorsDerived": True}
    rep["Scale"] = {"Factor": 1.5, "MetersPerStud": 0.28, "HeightMeters": 5.6}
    rep["Decimate"] = {"Before": 100, "After": 80, "Target": 90, "Ratio": 0.8}
    rep["Grid"] = {"Nx": 2, "Nz": 1, "Floors": 2, "FloorHeight": 10, "PieceWidth": 10, "CellCount": 4, "EmptyCells": 0}
    rep["Pieces"] = [{"Name": "Tiny_00_01", "Floor": 0, "Triangles": 30, "Volume": 12.5, "BoxVolume": 20, "Cells": 2, "OpenCapEdges": 0, "BoundsMin": [0, 0, 0], "BoundsMax": [1, 1, 1]}]
    rep["Totals"] = {"PieceCount": 1, "Triangles": 30, "MaxPieceTriangles": 30, "MergedPieces": 1, "Volume": 12.5, "SourceVolume": 12.6}
    rep["Bounds"] = {"MaxErrorRatio": 0.0003}
    return rep


class NewReportTests(unittest.TestCase):
    def test_skeleton_has_every_section_and_starts_as_error(self):
        rep = report.new_report("Tiny", {"File": "x.glb"})
        self.assertEqual(
            list(rep),
            ["Schema", "Name", "Status", "Errors", "Warnings", "Source", "Input", "Scale", "Decimate", "Grid", "Pieces", "Totals", "Bounds", "Checks", "Manifest", "Files", "Timings"],
        )
        self.assertEqual((rep["Schema"], rep["Name"], rep["Status"]), (1, "Tiny", "Error"))
        self.assertEqual((rep["Errors"], rep["Warnings"], rep["Checks"], rep["Pieces"]), ([], [], [], []))
        self.assertEqual(rep["Manifest"], {"Valid": False, "Errors": []})
        json.dumps(rep)  # JSON 으로 쓸 수 있다

    def test_source_is_copied_not_shared(self):
        source = {"File": "x.glb"}
        rep = report.new_report("T", source)
        source["File"] = "changed"
        self.assertEqual(rep["Source"]["File"], "x.glb")


class ChecksTests(unittest.TestCase):
    def test_check_ids_are_the_nine_fixed_ids_in_order(self):
        self.assertEqual(
            report.CHECK_IDS,
            ("ManifestValid", "PieceCount", "NoEmptyPieces", "PieceTriangleCap", "TriangleTarget", "BoundsMatch", "CapsClosed", "VolumeConserved", "FbxRoundTrip"),
        )
        self.assertEqual(set(report.CHECK_LABELS), set(report.CHECK_IDS))

    def test_add_check_appends_entry_with_default_detail(self):
        rep = report.new_report("T", {})
        report.add_check(rep, "PieceCount", True)
        report.add_check(rep, "CapsClosed", False, "열린 가장자리 3")
        self.assertEqual(rep["Checks"], [{"Id": "PieceCount", "Ok": True, "Detail": ""}, {"Id": "CapsClosed", "Ok": False, "Detail": "열린 가장자리 3"}])

    def test_checks_stay_in_fixed_order_whatever_order_they_are_added(self):
        rep = report.new_report("T", {})
        for check_id in reversed(report.CHECK_IDS):
            report.add_check(rep, check_id, True)
        self.assertEqual([c["Id"] for c in rep["Checks"]], list(report.CHECK_IDS))

    def test_adding_the_same_check_again_replaces_it(self):
        rep = report.new_report("T", {})
        report.add_check(rep, "PieceCount", True)
        report.add_check(rep, "PieceCount", False, "다시")
        self.assertEqual(rep["Checks"], [{"Id": "PieceCount", "Ok": False, "Detail": "다시"}])

    def test_unknown_id_is_rejected_and_ok_is_a_bool(self):
        rep = report.new_report("T", {})
        with self.assertRaises(ValueError):
            report.add_check(rep, "Nope", True)
        self.assertEqual(rep["Checks"], [])
        report.add_check(rep, "PieceCount", 1)
        self.assertIs(rep["Checks"][0]["Ok"], True)


class FinalizeTests(unittest.TestCase):
    def make(self, errors=(), failing=(), passing=()):
        rep = report.new_report("T", {})
        rep["Errors"] = list(errors)
        for check_id in passing:
            report.add_check(rep, check_id, True)
        for check_id in failing:
            report.add_check(rep, check_id, False, "x")
        return rep

    def test_passed_when_no_errors_and_every_check_ok(self):
        rep = self.make(passing=report.CHECK_IDS)
        self.assertEqual(report.finalize(rep), "Passed")
        self.assertEqual(rep["Status"], "Passed")

    def test_failed_when_any_check_fails(self):
        rep = self.make(failing=["CapsClosed"], passing=["PieceCount"])
        self.assertEqual(report.finalize(rep), "Failed")
        self.assertEqual(rep["Status"], "Failed")

    def test_error_beats_failed_and_passed(self):
        self.assertEqual(report.finalize(self.make(errors=["GridTooLarge: x"], failing=["CapsClosed"])), "Error")
        self.assertEqual(report.finalize(self.make(errors=["GridTooLarge: x"], passing=["PieceCount"])), "Error")
        self.assertEqual(report.finalize(self.make(errors=["GridTooLarge: x"])), "Error")

    def test_status_is_recomputed_each_time(self):
        rep = self.make(passing=["PieceCount"])
        self.assertEqual(report.finalize(rep), "Passed")
        rep["Errors"].append("late")
        self.assertEqual(report.finalize(rep), "Error")
        rep["Errors"].clear()
        report.add_check(rep, "PieceCount", False)
        self.assertEqual(report.finalize(rep), "Failed")

    def test_statuses_constant(self):
        self.assertEqual(report.STATUSES, ("Passed", "Failed", "Error", "Skipped"))


class MarkdownTests(unittest.TestCase):
    def render(self, rep):
        return report.render_markdown(rep)

    def test_contains_summary_checks_pieces_in_korean(self):
        rep = full_report()
        for check_id in report.CHECK_IDS:
            report.add_check(rep, check_id, check_id != "CapsClosed", "상세" if check_id == "CapsClosed" else "")
        rep["Warnings"] = ["SourceOpenEdges: 12"]
        report.finalize(rep)
        text = self.render(rep)
        self.assertTrue(text.startswith("# 분할 리포트: Tiny\n"))
        for heading in ("## 요약", "## 검사", "## 조각", "## 경고", "## 오류"):
            self.assertIn(heading, text)
        for check_id in report.CHECK_IDS:
            self.assertIn(f"| {check_id} |", text)
        self.assertIn("| CapsClosed | 실패 |", text)
        self.assertIn("| ManifestValid | 통과 |", text)
        self.assertIn("| Tiny_00_01 | 0 | 30 | 12.50 | 2 |", text)
        self.assertIn("| 조각 수 | 1 |", text)
        self.assertIn("- SourceOpenEdges: 12", text)
        self.assertIn("검사 실패", text)
        self.assertIn("만들지 않았다", text)  # 실패한 건물은 FBX·manifest 를 만들지 않는다는 안내
        self.assertTrue(text.endswith("\n"))

    def test_passed_report_has_no_not_written_notice(self):
        rep = full_report()
        for check_id in report.CHECK_IDS:
            report.add_check(rep, check_id, True)
        report.finalize(rep)
        text = self.render(rep)
        self.assertIn("통과 (Passed)", text)
        self.assertNotIn("만들지 않았다", text)
        self.assertEqual(text.count("\n없음\n"), 2)  # 경고·오류 '없음' 줄

    def test_errors_are_listed_and_empty_report_renders(self):
        rep = report.new_report("Broken", {})
        rep["Errors"] = ["GridTooLarge: PieceWidth 를 키울 것"]
        report.finalize(rep)
        text = self.render(rep)
        self.assertIn("- GridTooLarge: PieceWidth 를 키울 것", text)
        self.assertIn("오류 (Error)", text)
        self.assertIn("(없음)", text)

    def test_pipes_and_newlines_do_not_break_tables(self):
        rep = full_report()
        report.add_check(rep, "PieceCount", True, "a|b\nc")
        text = self.render(rep)
        row = [line for line in text.split("\n") if line.startswith("| PieceCount |")][0]
        self.assertIn("a\\|b c", row)

    def test_rendering_does_not_modify_and_is_deterministic(self):
        rep = full_report()
        snapshot = copy.deepcopy(rep)
        first = self.render(rep)
        self.assertEqual(rep, snapshot)
        self.assertEqual(first, self.render(rep))

    def test_manifest_validation_errors_are_shown(self):
        rep = full_report()
        rep["Manifest"] = {"Valid": False, "Errors": ["조각 X: Volume 이 Size 상자 부피보다 크다"]}
        self.assertIn("- 조각 X: Volume 이 Size 상자 부피보다 크다", self.render(rep))


class RunResultTests(unittest.TestCase):
    def test_skeleton(self):
        result = report.new_run_result("run", "5.3.0")
        self.assertEqual((result["Schema"], result["Command"], result["BlenderVersion"], result["Ok"]), (1, "run", "5.3.0", True))
        self.assertEqual((result["Buildings"], result["Skipped"], result["Cases"]), ([], [], []))
        self.assertIs(result["NoInput"], False)
        self.assertEqual(result["Elapsed"], 0.0)
        json.dumps(result)

    def test_finalize_run_result_for_run_and_selftest(self):
        run = report.new_run_result("run", "5.3.0")
        run["Skipped"].append({"Name": "A", "Reason": "NoJson"})
        self.assertTrue(report.finalize_run_result(run))  # 건너뜀·입력 없음은 영향 없음
        run["Buildings"] = [{"Status": "Passed"}, {"Status": "Passed"}]
        self.assertTrue(report.finalize_run_result(run))
        for bad in ("Failed", "Error"):
            run["Buildings"].append({"Status": bad})
            self.assertFalse(report.finalize_run_result(run))
            self.assertIs(run["Ok"], False)
            run["Buildings"].pop()
        test = report.new_run_result("selftest", "5.3.0")
        test["Cases"] = [{"Id": "a", "Ok": True}, {"Id": "b", "Ok": True}]
        self.assertTrue(report.finalize_run_result(test))
        test["Cases"].append({"Id": "c", "Ok": False})
        self.assertFalse(report.finalize_run_result(test))


class SummarizeBuildingTests(unittest.TestCase):
    def test_fields(self):
        rep = full_report()
        report.add_check(rep, "PieceCount", True)
        rep["Errors"] = ["x: y"]
        report.finalize(rep)
        summary = report.summarize_building(rep, "C:/out/Tiny")
        self.assertEqual(
            summary,
            {
                "Name": "Tiny",
                "Status": "Error",
                "Pieces": 1,
                "TotalTriangles": 30,
                "MaxPieceTriangles": 30,
                "Errors": ["x: y"],
                "Checks": [{"Id": "PieceCount", "Ok": True, "Detail": ""}],
                "OutDir": "C:/out/Tiny",
            },
        )

    def test_empty_report_gives_zeroes_and_copies(self):
        rep = report.new_report("Empty", {})
        summary = report.summarize_building(rep)
        self.assertEqual((summary["Pieces"], summary["TotalTriangles"], summary["MaxPieceTriangles"], summary["OutDir"]), (0, 0, 0, ""))
        summary["Errors"].append("later")
        summary["Checks"].append({})
        self.assertEqual((rep["Errors"], rep["Checks"]), ([], []))

    def test_out_dir_falls_back_to_the_report(self):
        rep = report.new_report("T", {})
        rep["OutDir"] = "D:/x"
        self.assertEqual(report.summarize_building(rep)["OutDir"], "D:/x")


if __name__ == "__main__":
    unittest.main()
