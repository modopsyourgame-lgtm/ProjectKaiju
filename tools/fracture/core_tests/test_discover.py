"""입력 탐색 시험. 사양: "json 이 없으면 처리하지 말고 목록으로 보고한다."(D-234)"""
import json
import os
import tempfile
import unittest

from fracture_core import discover

from test_config import make_cfg


class CheckNameTests(unittest.TestCase):
    def test_valid_names(self):
        cfg = make_cfg()  # 최대 길이 = MaxNameLength - NameReserve = 24
        for name in ("A", "Sample_Box-1", "City#2", "a" * 24):
            self.assertEqual(discover.check_building_name(name, cfg), [], name)

    def test_invalid_names(self):
        cfg = make_cfg()
        for name in ("", "a" * 25, "has space", "한글", "dot.name", "a/b", "line\n", "a\\b"):
            self.assertNotEqual(discover.check_building_name(name, cfg), [], repr(name))

    def test_length_limit_follows_config(self):
        cfg = make_cfg(Manifest__MaxNameLength=20, Input__NameReserve=8)
        self.assertEqual(discover.check_building_name("a" * 12, cfg), [])
        self.assertNotEqual(discover.check_building_name("a" * 13, cfg), [])


class ParseJsonTests(unittest.TestCase):
    def setUp(self):
        self.cfg = make_cfg()  # 높이 4..600, 층 1..60, 기본 층 높이 12

    def parse(self, value):
        return discover.parse_input_json(value if isinstance(value, str) else json.dumps(value), self.cfg)

    def test_height_and_floors(self):
        spec, errors = self.parse({"HeightStuds": 72, "Floors": 6})
        self.assertEqual(errors, [])
        self.assertEqual(spec, {"HeightStuds": 72.0, "Floors": 6, "FloorsDerived": False})
        self.assertIsInstance(spec["HeightStuds"], float)

    def test_missing_floors_is_derived(self):
        cases = {72: 6, 66: 6, 65.9: 5, 5: 1, 4: 1, 600: 50, 18: 2, 17.9: 1}  # 반올림(0.5 는 올림), 최소 1 — 18/12 = 1.5 → 2
        for height, expected in cases.items():
            spec, errors = self.parse({"HeightStuds": height})
            self.assertEqual(errors, [], height)
            self.assertEqual(spec["Floors"], expected, height)
            self.assertTrue(spec["FloorsDerived"])

    def test_floors_derived_never_below_one_even_with_tall_floor_default(self):
        spec, _ = discover.parse_input_json('{"HeightStuds": 4}', make_cfg(Input__DefaultFloorHeight=100))
        self.assertEqual(spec["Floors"], 1)

    def test_integer_valued_float_floors_is_accepted_fraction_is_not(self):
        spec, errors = self.parse('{"HeightStuds": 72, "Floors": 6.0}')
        self.assertEqual(errors, [])
        self.assertEqual(spec["Floors"], 6)
        self.assertIsInstance(spec["Floors"], int)
        self.assertIsNone(self.parse('{"HeightStuds": 72, "Floors": 2.5}')[0])

    def test_height_range_boundaries(self):
        self.assertEqual(self.parse({"HeightStuds": 4})[1], [])
        self.assertEqual(self.parse({"HeightStuds": 600})[1], [])
        self.assertNotEqual(self.parse({"HeightStuds": 3.999})[1], [])
        self.assertNotEqual(self.parse({"HeightStuds": 600.001})[1], [])

    def test_floors_range_boundaries(self):
        self.assertEqual(self.parse({"HeightStuds": 72, "Floors": 1})[1], [])
        self.assertEqual(self.parse({"HeightStuds": 72, "Floors": 60})[1], [])
        self.assertNotEqual(self.parse({"HeightStuds": 72, "Floors": 0})[1], [])
        self.assertNotEqual(self.parse({"HeightStuds": 72, "Floors": 61})[1], [])

    def test_rejections(self):
        cases = {
            "negative height": {"HeightStuds": -5},
            "zero height": {"HeightStuds": 0},
            "string height": {"HeightStuds": "72"},
            "bool height": {"HeightStuds": True},
            "null height": {"HeightStuds": None},
            "missing height": {"Floors": 3},
            "bool floors": {"HeightStuds": 72, "Floors": True},
            "string floors": {"HeightStuds": 72, "Floors": "6"},
            "null floors": {"HeightStuds": 72, "Floors": None},
            "negative floors": {"HeightStuds": 72, "Floors": -1},
            "huge height": {"HeightStuds": 10**400},
            "not an object": [1, 2],
            "bare number": 5,
        }
        for label, value in cases.items():
            spec, errors = self.parse(value)
            self.assertIsNone(spec, label)
            self.assertGreater(len(errors), 0, label)

    def test_syntax_errors_and_non_finite_numbers(self):
        for text in ("", "{", '{"HeightStuds": 72,}', "{'HeightStuds': 72}", '{"HeightStuds": NaN}', '{"HeightStuds": Infinity}', '{"HeightStuds": -Infinity}'):
            spec, errors = self.parse(text)
            self.assertIsNone(spec, text)
            self.assertGreater(len(errors), 0, text)

    def test_both_problems_are_reported_together(self):
        spec, errors = self.parse({"HeightStuds": -1, "Floors": 2.5})
        self.assertIsNone(spec)
        self.assertEqual(len(errors), 2)

    def test_unknown_keys_are_ignored(self):
        spec, errors = self.parse({"HeightStuds": 72, "Floors": 6, "Note": "x"})
        self.assertEqual(errors, [])
        self.assertEqual(sorted(spec), ["Floors", "FloorsDerived", "HeightStuds"])


class DiscoverInputsTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.dir = self._tmp.name
        self.cfg = make_cfg()

    def glb(self, name, size=4):
        with open(os.path.join(self.dir, name + ".glb"), "wb") as handle:
            handle.write(b"x" * size)

    def meta(self, name, value=None, raw=None):
        with open(os.path.join(self.dir, name + ".json"), "w", encoding="utf-8") as handle:
            handle.write(raw if raw is not None else json.dumps(value if value is not None else {"HeightStuds": 72, "Floors": 6}))

    def test_missing_folder_and_empty_folder_are_no_input(self):
        missing = discover.discover_inputs(self.cfg, os.path.join(self.dir, "nope"))
        self.assertEqual(missing, {"NoInput": True, "Buildings": [], "Skipped": [], "Errors": []})
        self.assertEqual(discover.discover_inputs(self.cfg, self.dir), missing)

    def test_folder_with_only_json_or_other_files_is_no_input(self):
        self.meta("Lonely")
        with open(os.path.join(self.dir, "notes.txt"), "w") as handle:
            handle.write("x")
        os.mkdir(os.path.join(self.dir, "Dir.glb"))  # 폴더는 파일이 아니다
        self.assertTrue(discover.discover_inputs(self.cfg, self.dir)["NoInput"])

    def test_glb_without_json_is_skipped_not_processed(self):
        self.glb("NoMeta")
        result = discover.discover_inputs(self.cfg, self.dir)
        self.assertFalse(result["NoInput"])
        self.assertEqual(result["Buildings"], [])
        self.assertEqual(result["Errors"], [])
        self.assertEqual(result["Skipped"], [{"Name": "NoMeta", "Reason": "NoJson"}])

    def test_building_with_json_is_listed_with_paths_and_values(self):
        self.glb("Tower")
        self.meta("Tower", {"HeightStuds": 36})
        result = discover.discover_inputs(self.cfg, self.dir)
        self.assertEqual(len(result["Buildings"]), 1)
        building = result["Buildings"][0]
        self.assertEqual(building["Name"], "Tower")
        self.assertEqual(building["GlbPath"], os.path.join(self.dir, "Tower.glb"))
        self.assertEqual(building["JsonPath"], os.path.join(self.dir, "Tower.json"))
        self.assertEqual((building["HeightStuds"], building["Floors"], building["FloorsDerived"]), (36.0, 3, True))

    def test_results_are_sorted_by_name_in_every_list(self):
        for name in ("Zed", "Alpha", "Mid"):
            self.glb(name)
            self.meta(name)
        for name in ("Zskip", "Askip"):
            self.glb(name)
        for name in ("Zbad", "Abad"):
            self.glb(name)
            self.meta(name, raw="{")
        result = discover.discover_inputs(self.cfg, self.dir)
        self.assertEqual([b["Name"] for b in result["Buildings"]], ["Alpha", "Mid", "Zed"])
        self.assertEqual([s["Name"] for s in result["Skipped"]], ["Askip", "Zskip"])
        self.assertEqual([e["Name"] for e in result["Errors"]], ["Abad", "Zbad"])

    def test_bad_json_is_an_error_and_others_continue(self):
        self.glb("Bad")
        self.meta("Bad", {"HeightStuds": -3, "Floors": 2.5})
        self.glb("Good")
        self.meta("Good")
        result = discover.discover_inputs(self.cfg, self.dir)
        self.assertEqual([b["Name"] for b in result["Buildings"]], ["Good"])
        self.assertEqual(len(result["Errors"]), 1)
        self.assertEqual((result["Errors"][0]["Name"], result["Errors"][0]["Reason"]), ("Bad", "BadJson"))
        self.assertEqual(len(result["Errors"][0]["Messages"]), 2)

    def test_unreadable_json_encoding_is_bad_json(self):
        self.glb("Enc")
        with open(os.path.join(self.dir, "Enc.json"), "wb") as handle:
            handle.write(b"\xff\xfe\x00bad")
        result = discover.discover_inputs(self.cfg, self.dir)
        self.assertEqual([(e["Name"], e["Reason"]) for e in result["Errors"]], [("Enc", "BadJson")])

    def test_json_with_bom_is_read(self):
        self.glb("Bom")
        with open(os.path.join(self.dir, "Bom.json"), "w", encoding="utf-8-sig") as handle:
            handle.write('{"HeightStuds": 24}')
        self.assertEqual([b["Name"] for b in discover.discover_inputs(self.cfg, self.dir)["Buildings"]], ["Bom"])

    def test_bad_name_is_an_error_even_with_json(self):
        for name in ("has space", "a" * 25):
            self.glb(name)
            self.meta(name)
        result = discover.discover_inputs(self.cfg, self.dir)
        self.assertEqual(result["Buildings"], [])
        self.assertEqual(sorted(e["Reason"] for e in result["Errors"]), ["BadName", "BadName"])

    def test_too_big_glb_boundary(self):
        limit = self.cfg["Input"]["MaxGlbBytes"]
        self.glb("Exact", limit)
        self.meta("Exact")
        self.glb("Over", limit + 1)
        self.meta("Over")
        result = discover.discover_inputs(self.cfg, self.dir)
        self.assertEqual([b["Name"] for b in result["Buildings"]], ["Exact"])
        self.assertEqual([(e["Name"], e["Reason"]) for e in result["Errors"]], [("Over", "TooBig")])

    def test_only_filters_and_reports_not_found(self):
        for name in ("A", "B", "C"):
            self.glb(name)
            self.meta(name)
        self.glb("Skipme")
        result = discover.discover_inputs(self.cfg, self.dir, ["B", "Ghost"])
        self.assertEqual([b["Name"] for b in result["Buildings"]], ["B"])
        self.assertEqual(result["Skipped"], [])  # only 밖의 건너뜀은 나오지 않는다
        self.assertEqual([(e["Name"], e["Reason"]) for e in result["Errors"]], [("Ghost", "NotFound")])
        self.assertFalse(result["NoInput"])

    def test_only_with_nonexistent_folder_still_reports_not_found(self):
        result = discover.discover_inputs(self.cfg, os.path.join(self.dir, "nope"), ["X"])
        self.assertTrue(result["NoInput"])
        self.assertEqual([(e["Name"], e["Reason"]) for e in result["Errors"]], [("X", "NotFound")])

    def test_only_matches_names_exactly(self):
        self.glb("Tower")
        self.meta("Tower")
        result = discover.discover_inputs(self.cfg, self.dir, ["tower"])
        self.assertEqual(result["Buildings"], [])
        self.assertEqual([e["Reason"] for e in result["Errors"]], ["NotFound"])

    def test_extension_case_is_ignored_for_glb(self):
        with open(os.path.join(self.dir, "Up.GLB"), "wb") as handle:
            handle.write(b"x")
        self.meta("Up")
        self.assertEqual([b["Name"] for b in discover.discover_inputs(self.cfg, self.dir)["Buildings"]], ["Up"])

    def test_case_only_name_collision_is_bad_name(self):
        self.glb("Tower")
        self.meta("Tower")
        path = os.path.join(self.dir, "TOWER.glb")
        with open(path, "wb") as handle:
            handle.write(b"x")
        if len([n for n in os.listdir(self.dir) if n.lower() == "tower.glb"]) < 2:
            self.skipTest("대소문자를 구분하지 않는 파일 시스템")
        result = discover.discover_inputs(self.cfg, self.dir)
        self.assertEqual(sorted((e["Name"], e["Reason"]) for e in result["Errors"]), [("TOWER", "BadName"), ("Tower", "BadName")])

    def test_inputs_are_not_modified(self):
        self.glb("Keep")
        self.meta("Keep")
        before = {n: os.stat(os.path.join(self.dir, n)).st_mtime_ns for n in os.listdir(self.dir)}
        discover.discover_inputs(self.cfg, self.dir)
        after = {n: os.stat(os.path.join(self.dir, n)).st_mtime_ns for n in os.listdir(self.dir)}
        self.assertEqual(before, after)
        self.assertEqual(sorted(os.listdir(self.dir)), ["Keep.glb", "Keep.json"])


if __name__ == "__main__":
    unittest.main()
