"""manifest 조립·검증·직렬화 시험. validate_manifest 는 src/shared/Logic/BuildingManifest.luau 의 validate 와 같은 규칙이어야 한다(규칙마다 음성 시험)."""
import copy
import glob
import json
import os
import random
import unittest

from fracture_core import manifest

from test_config import HERE, make_cfg, real_config

NAN = float("nan")

INF = float("inf")


def good():
    """통과하는 작은 manifest(2층 x 2칸, 건물 20 x 20 x 10)."""

    def piece(name, cx, cy, floor, neighbors, supported):
        return {
            "Name": name,
            "Center": {"x": cx, "y": cy, "z": 0},
            "Size": {"x": 10, "y": 10, "z": 10},
            "Volume": 1000,
            "Floor": floor,
            "Neighbors": neighbors,
            "SupportedBy": supported,
        }

    return {
        "Version": 1,
        "Name": "Tiny",
        "Size": {"x": 20, "y": 20, "z": 10},
        "Floors": 2,
        "FloorHeight": 10,
        "Pieces": [
            piece("Tiny_00_01", -5, 5, 0, ["Tiny_00_02", "Tiny_01_01"], []),
            piece("Tiny_00_02", 5, 5, 0, ["Tiny_00_01", "Tiny_01_02"], []),
            piece("Tiny_01_01", -5, 15, 1, ["Tiny_00_01", "Tiny_01_02"], ["Tiny_00_01"]),
            piece("Tiny_01_02", 5, 15, 1, ["Tiny_00_02", "Tiny_01_01"], ["Tiny_00_02", "Tiny_00_01"]),
        ],
    }


def mutated(fn):
    data = good()
    fn(data)
    return data


class AssembleTests(unittest.TestCase):
    def setUp(self):
        self.cfg = make_cfg()  # DecimalPlaces 4

    def piece_in(self, name, floor, mn, mx, volume):
        return {"Name": name, "Floor": floor, "Cells": [], "Min": mn, "Max": mx, "Volume": volume, "Triangles": 10, "OpenCapEdges": 0}

    def test_fields_order_and_rounding(self):
        pieces = [
            self.piece_in("T_01_01", 1, [-5, 10, -5], [5, 20, 5], 900.0),
            self.piece_in("T_00_02", 0, [0, 0, -5.123456], [10.000049, 10, 5], 2000.0),
            self.piece_in("T_00_01", 0, [-10, 0, -5], [0, 10, 5], 1000.0),
        ]
        neighbors = {"T_00_01": ["T_01_01", "T_00_02"], "T_00_02": ["T_00_01"], "T_01_01": ["T_00_01"]}
        supported = {"T_01_01": ["T_00_01"]}
        built = manifest.assemble_manifest("T", [20.00004, 20, 10], 2, 10, pieces, neighbors, supported, self.cfg)
        self.assertEqual([k for k in built], ["Version", "Name", "Size", "Floors", "FloorHeight", "Pieces"])
        self.assertEqual((built["Version"], built["Name"], built["Floors"], built["FloorHeight"]), (1, "T", 2, 10))
        self.assertEqual(built["Size"], {"x": 20.0, "y": 20, "z": 10})
        self.assertEqual([p["Name"] for p in built["Pieces"]], ["T_00_01", "T_00_02", "T_01_01"])  # Floor → 이름순
        first = built["Pieces"][0]
        self.assertEqual(list(first), ["Name", "Center", "Size", "Volume", "Floor", "Neighbors", "SupportedBy"])
        self.assertEqual(first["Center"], {"x": -5, "y": 5, "z": 0})
        self.assertEqual(first["Size"], {"x": 10, "y": 10, "z": 10})
        self.assertEqual(first["Neighbors"], ["T_00_02", "T_01_01"])  # 정렬
        self.assertEqual(first["SupportedBy"], [])
        second = built["Pieces"][1]
        self.assertEqual(second["Size"]["x"], 10.0)  # 10.000049 → 10.0
        self.assertEqual(second["Size"]["z"], 10.1235)  # 10.123456 → 소수 4자리
        self.assertEqual(built["Pieces"][2]["SupportedBy"], ["T_00_01"])

    def test_volume_is_limited_by_the_box_volume(self):
        pieces = [self.piece_in("T_00_01", 0, [0, 0, 0], [10, 10, 10], 5000.0), self.piece_in("T_00_02", 0, [10, 0, 0], [20, 10, 10], 250.5)]
        built = manifest.assemble_manifest("T", [20, 10, 10], 1, 10, pieces, {}, {}, self.cfg)
        self.assertEqual([p["Volume"] for p in built["Pieces"]], [1000, 250.5])

    def test_volume_never_exceeds_the_rounded_box_after_rounding(self):
        # 크기가 반올림으로 작아지는 얇은 조각: 반올림한 Size 로 상자 부피를 다시 계산해 그 이하로 맞춘다
        rng = random.Random(11)
        pieces = []
        for i in range(200):
            x0, y0, z0 = (rng.uniform(-5, 5) for _ in range(3))
            dx, dy, dz = (rng.uniform(0.0001, 3) for _ in range(3))
            box = dx * dy * dz
            pieces.append(self.piece_in(f"P_00_{i:03d}", 0, [x0, y0, z0], [x0 + dx, y0 + dy, z0 + dz], box * rng.choice([1.0, 1.5, 0.99999999])))
        built = manifest.assemble_manifest("P", [100, 100, 100], 1, 100, pieces, {}, {}, self.cfg)
        for p in built["Pieces"]:
            s = p["Size"]
            self.assertLessEqual(p["Volume"], s["x"] * s["y"] * s["z"] * (1 + self.cfg["Manifest"]["VolumeTolerance"]), p["Name"])

    def test_decimal_places_follow_config(self):
        pieces = [self.piece_in("T_00_01", 0, [0, 0, 0], [1.23456, 1, 1], 1.0)]
        built = manifest.assemble_manifest("T", [1.23456, 1, 1], 1, 1, pieces, {}, {}, make_cfg(Output__DecimalPlaces=2))
        self.assertEqual(built["Pieces"][0]["Size"]["x"], 1.23)
        self.assertEqual(built["Size"]["x"], 1.23)

    def test_negative_zero_is_normalized(self):
        pieces = [self.piece_in("T_00_01", 0, [-1, 0, -1], [1, 1, 1], 1.0)]
        built = manifest.assemble_manifest("T", [2, 1, 2], 1, 1, pieces, {}, {}, self.cfg)
        self.assertEqual(manifest.dumps_manifest(built).count("-0"), 0)

    def test_inputs_are_not_modified_and_result_is_independent_of_input_order(self):
        pieces = [self.piece_in("T_00_02", 0, [0, 0, 0], [5, 5, 5], 100.0), self.piece_in("T_00_01", 0, [5, 0, 0], [10, 5, 5], 100.0)]
        neighbors = {"T_00_01": ["T_00_02"], "T_00_02": ["T_00_01"]}
        snapshot = copy.deepcopy((pieces, neighbors))
        one = manifest.assemble_manifest("T", [10, 5, 5], 1, 5, pieces, neighbors, {}, self.cfg)
        self.assertEqual((pieces, neighbors), snapshot)
        two = manifest.assemble_manifest("T", [10, 5, 5], 1, 5, list(reversed(pieces)), neighbors, {}, self.cfg)
        self.assertEqual(manifest.dumps_manifest(one), manifest.dumps_manifest(two))

    def test_assembled_manifest_passes_validation(self):
        pieces = [self.piece_in("T_00_01", 0, [-10, 0, -5], [0, 10, 5], 800.0), self.piece_in("T_00_02", 0, [0, 0, -5], [10, 10, 5], 900.0)]
        neighbors = {"T_00_01": ["T_00_02"], "T_00_02": ["T_00_01"]}
        built = manifest.assemble_manifest("T", [20, 10, 10], 1, 10, pieces, neighbors, {}, self.cfg)
        self.assertEqual(manifest.validate_manifest(self.cfg["Manifest"], built), [])


class ValidateTests(unittest.TestCase):
    def setUp(self):
        self.cfg = make_cfg()["Manifest"]  # MaxPieces 100, MaxNameLength 32, BoundsTolerance 0.5, VolumeTolerance 1e-6, MaxErrors 20

    def check(self, data):
        return manifest.validate_manifest(self.cfg, data)

    def assertRejected(self, label, fn, fragment):
        errors = self.check(mutated(fn))
        self.assertGreater(len(errors), 0, label)
        self.assertTrue(any(fragment in e for e in errors), f"{label}: {fragment!r} 가 {errors} 에 없다")

    def test_valid_manifest_passes(self):
        self.assertEqual(self.check(good()), [])

    def test_header_field_rules(self):
        def setter(*path_and_value):
            *path, value = path_and_value

            def apply(data):
                node = data
                for key in path[:-1]:
                    node = node[key]
                node[path[-1]] = value

            return apply

        cases = [
            ("version", setter("Version", 2), "Version"),
            ("version bool", setter("Version", True), "Version"),
            ("name empty", setter("Name", ""), "Name"),
            ("name too long", setter("Name", "a" * 33), "Name"),
            ("name bad chars", setter("Name", "has space"), "Name"),
            ("name dot", setter("Name", "a.b"), "Name"),
            ("name not string", setter("Name", 5), "Name"),
            ("size zero", setter("Size", "x", 0), "Size"),
            ("size negative", setter("Size", "y", -1), "Size"),
            ("size nan", setter("Size", "z", NAN), "Size"),
            ("size inf", setter("Size", "z", INF), "Size"),
            ("size bool", setter("Size", "x", True), "Size"),
            ("size missing axis", lambda d: d["Size"].pop("x"), "Size"),
            ("size not table", setter("Size", 5), "Size"),
            ("floors zero", setter("Floors", 0), "Floors"),
            ("floors fraction", setter("Floors", 1.5), "Floors"),
            ("floors bool", setter("Floors", True), "Floors"),
            ("floors string", setter("Floors", "2"), "Floors"),
            ("floor height zero", setter("FloorHeight", 0), "FloorHeight"),
            ("floor height nan", setter("FloorHeight", NAN), "FloorHeight"),
            ("floor height missing", lambda d: d.pop("FloorHeight"), "FloorHeight"),
        ]
        for label, fn, fragment in cases:
            self.assertRejected(label, fn, fragment)

    def test_float_valued_integers_are_integers(self):
        data = good()
        data["Floors"] = 2.0
        data["Pieces"][0]["Floor"] = 0.0
        data["Version"] = 1.0
        self.assertEqual(self.check(data), [])

    def test_piece_list_rules(self):
        self.assertRejected("pieces not table", lambda d: d.__setitem__("Pieces", 5), "Pieces")
        self.assertRejected("pieces object", lambda d: d.__setitem__("Pieces", {"a": 1}), "Pieces")
        self.assertRejected("pieces empty", lambda d: d.__setitem__("Pieces", []), "조각 수")
        self.assertRejected("pieces missing", lambda d: d.pop("Pieces"), "Pieces")
        self.assertRejected("piece not table", lambda d: d["Pieces"].__setitem__(0, 5), "표가 아니다")

    def test_piece_count_upper_boundary(self):
        def many(count):
            def apply(data):
                template = data["Pieces"][0]
                data["Pieces"] = [dict(copy.deepcopy(template), Name=f"P{i}", Neighbors=[]) for i in range(count)]

            return apply

        self.assertEqual(self.check(mutated(many(100))), [])
        errors = self.check(mutated(many(101)))
        self.assertEqual(len(errors), 1)
        self.assertIn("조각 수", errors[0])

    def test_piece_name_rules(self):
        self.assertRejected("duplicate", lambda d: d["Pieces"][1].__setitem__("Name", "Tiny_00_01"), "중복")
        self.assertRejected("bad chars", lambda d: d["Pieces"][1].__setitem__("Name", "Tiny 00"), "Name")
        self.assertRejected("empty", lambda d: d["Pieces"][1].__setitem__("Name", ""), "Name")
        self.assertRejected("too long", lambda d: d["Pieces"][1].__setitem__("Name", "x" * 33), "Name")
        self.assertRejected("not string", lambda d: d["Pieces"][1].__setitem__("Name", None), "Name")
        self.assertEqual(self.check(mutated(lambda d: d.__setitem__("Name", "x" * 32))), [])  # 길이 경계: 32 글자는 통과

    def test_piece_box_rules(self):
        def piece_set(index, *path_and_value):
            *path, value = path_and_value

            def apply(data):
                node = data["Pieces"][index]
                for key in path[:-1]:
                    node = node[key]
                node[path[-1]] = value

            return apply

        cases = [
            ("center missing", lambda d: d["Pieces"][0].pop("Center"), "Center"),
            ("center nan", piece_set(0, "Center", "x", NAN), "Center"),
            ("size zero", piece_set(0, "Size", "x", 0), "Size"),
            ("size negative", piece_set(0, "Size", "z", -1), "Size"),
            ("size inf", piece_set(0, "Size", "y", INF), "Size"),
            ("size bool", piece_set(0, "Size", "y", True), "Size"),
        ]
        for label, fn, fragment in cases:
            self.assertRejected(label, fn, fragment)

    def test_volume_rules(self):
        def volume(value):
            return lambda d: d["Pieces"][0].__setitem__("Volume", value)

        for label, value in (("zero", 0), ("negative", -5), ("nan", NAN), ("inf", INF), ("string", "1000"), ("bool", True), ("none", None)):
            self.assertRejected(label, volume(value), "Volume")
        self.assertRejected("above box", volume(1000.001), "Volume")
        self.assertEqual(self.check(mutated(volume(999))), [])  # 상자보다 작은 부피는 정상(자르고 합친 조각)
        self.assertEqual(self.check(mutated(volume(1000))), [])
        self.assertEqual(self.check(mutated(volume(1000 * (1 + 0.9e-6)))), [])  # 허용 오차(1e-6) 이내
        self.assertRejected("just above tolerance", volume(1000 * (1 + 1.1e-6)), "Volume")

    def test_volume_tolerance_follows_config(self):
        self.cfg = dict(self.cfg, VolumeTolerance=0.1)
        self.assertEqual(self.check(mutated(lambda d: d["Pieces"][0].__setitem__("Volume", 1099))), [])
        self.assertNotEqual(self.check(mutated(lambda d: d["Pieces"][0].__setitem__("Volume", 1101))), [])

    def test_floor_rules(self):
        def floor(value):
            return lambda d: d["Pieces"][0].__setitem__("Floor", value)

        for label, value in (("negative", -1), ("too high", 2), ("fraction", 0.5), ("bool", False), ("string", "0"), ("none", None)):
            self.assertRejected(label, floor(value), "Floor")

    def test_bounds_rule_and_tolerance_boundary(self):
        def shift(axis, delta):
            return lambda d: d["Pieces"][3]["Center"].__setitem__(axis, d["Pieces"][3]["Center"][axis] + delta)

        # 조각 3 의 경계: x 0..10, y 10..20, z -5..5. 허용 오차 0.5
        self.assertEqual(self.check(mutated(shift("x", 0.5))), [])
        self.assertEqual(self.check(mutated(shift("y", 0.5))), [])
        self.assertEqual(self.check(mutated(shift("z", 0.5))), [])
        for axis in "xyz":
            self.assertRejected(f"{axis} out", shift(axis, 0.51), "경계")
        # 아래·왼쪽 쪽
        low = lambda axis: (lambda d: d["Pieces"][0]["Center"].__setitem__(axis, d["Pieces"][0]["Center"][axis] - 0.51))
        for axis in "xyz":
            self.assertRejected(f"{axis} out low", low(axis), "경계")

    def test_bounds_tolerance_follows_config(self):
        self.cfg = dict(self.cfg, BoundsTolerance=2)
        self.assertEqual(self.check(mutated(lambda d: d["Pieces"][3]["Center"].__setitem__("x", 7))), [])
        self.assertNotEqual(self.check(mutated(lambda d: d["Pieces"][3]["Center"].__setitem__("x", 7.1))), [])

    def test_neighbors_rules(self):
        self.assertRejected("missing", lambda d: d["Pieces"][0].pop("Neighbors"), "Neighbors")
        self.assertRejected("string", lambda d: d["Pieces"][0].__setitem__("Neighbors", "Tiny_00_02"), "Neighbors")
        self.assertRejected("object", lambda d: d["Pieces"][0].__setitem__("Neighbors", {"a": "Tiny_00_02"}), "연속 배열")
        self.assertRejected("unknown", lambda d: d["Pieces"][0]["Neighbors"].append("Ghost"), "존재하지 않는")
        self.assertRejected("non string entry", lambda d: d["Pieces"][0]["Neighbors"].append(7), "존재하지 않는")
        self.assertRejected("self", lambda d: d["Pieces"][0]["Neighbors"].append("Tiny_00_01"), "자기 자신")
        self.assertRejected("duplicate", lambda d: d["Pieces"][0]["Neighbors"].append("Tiny_00_02"), "중복")
        self.assertRejected("asymmetric", lambda d: d["Pieces"][0]["Neighbors"].append("Tiny_01_02"), "대칭")
        self.assertRejected("asymmetric removal", lambda d: d["Pieces"][1]["Neighbors"].remove("Tiny_00_01"), "대칭")

    def test_supported_by_rules(self):
        self.assertRejected("missing", lambda d: d["Pieces"][2].pop("SupportedBy"), "SupportedBy")
        self.assertRejected("string", lambda d: d["Pieces"][2].__setitem__("SupportedBy", "Tiny_00_01"), "SupportedBy")
        self.assertRejected("object", lambda d: d["Pieces"][2].__setitem__("SupportedBy", {"a": "Tiny_00_01"}), "연속 배열")
        self.assertRejected("unknown", lambda d: d["Pieces"][2]["SupportedBy"].append("Ghost"), "존재하지 않는")
        self.assertRejected("self", lambda d: d["Pieces"][2]["SupportedBy"].append("Tiny_01_01"), "자기 자신")
        self.assertRejected("duplicate", lambda d: d["Pieces"][2]["SupportedBy"].append("Tiny_00_01"), "중복")
        self.assertRejected("same floor", lambda d: d["Pieces"][2]["SupportedBy"].append("Tiny_01_02"), "더 낮은 층")
        self.assertRejected("higher floor", lambda d: d["Pieces"][0]["SupportedBy"].append("Tiny_01_01"), "더 낮은 층")
        self.assertRejected("floor zero with support", lambda d: d["Pieces"][0]["SupportedBy"].append("Tiny_00_02"), "Floor 0")
        self.assertRejected("floating piece", lambda d: d["Pieces"][2].__setitem__("SupportedBy", []), "떠 있는")

    def test_floor_ordering_rule_uses_floors_not_list_order(self):
        # 목록 앞쪽에 있어도 층이 같거나 높으면 거부, 뒤쪽에 있어도 층이 낮으면 통과
        data = good()
        data["Pieces"].reverse()
        self.assertEqual(self.check(data), [])

    def test_floor_check_does_not_cascade_when_floor_is_invalid(self):
        errors = self.check(mutated(lambda d: d["Pieces"][2].__setitem__("Floor", "x")))
        self.assertTrue(any("Floor" in e for e in errors))
        self.assertFalse(any("떠 있는" in e or "Floor 0" in e for e in errors))

    def test_not_a_table_manifest(self):
        for value in (None, 5, "x", True):
            errors = self.check(value)
            self.assertEqual(len(errors), 1, repr(value))
        self.assertGreater(len(self.check([])), 1)  # Lua 에서는 배열도 표라서 필드가 없다는 오류들이 나온다(BuildingManifest.validate 와 같다)

    def test_null_in_arrays_makes_them_non_arrays_like_lua_holes(self):
        self.assertRejected("null piece", lambda d: d["Pieces"].__setitem__(0, None), "연속 배열")
        self.assertRejected("null neighbor", lambda d: d["Pieces"][0]["Neighbors"].insert(1, None), "연속 배열")
        self.assertEqual(self.check(mutated(lambda d: d["Pieces"][0]["Neighbors"].append(None))), [])  # 끝쪽 null 은 Lua 에서 그냥 없는 것
        self.assertRejected("array piece", lambda d: d["Pieces"].__setitem__(0, [1]), "Name")

    def test_error_list_is_capped_by_max_errors(self):
        def wreck(data):
            for p in data["Pieces"]:
                p["Volume"] = -1
                p["Floor"] = 99
                p["Name"] = "bad name"

        errors = self.check(mutated(wreck))
        self.assertEqual(len(errors), 20)
        self.cfg = dict(self.cfg, MaxErrors=3)
        self.assertEqual(len(self.check(mutated(wreck))), 3)
        self.cfg = dict(self.cfg, MaxErrors=0)  # 0 이어도 실패는 최소 1개 문구로 드러난다
        self.assertEqual(len(self.check(mutated(wreck))), 1)

    def test_validation_does_not_modify_the_manifest(self):
        data = mutated(lambda d: d["Pieces"][0]["Neighbors"].append("Ghost"))
        snapshot = copy.deepcopy(data)
        self.check(data)
        self.assertEqual(data, snapshot)

    def test_cfg_without_numbers_is_a_programming_error(self):
        with self.assertRaises(ValueError):
            manifest.validate_manifest({"Version": 1}, good())

    def test_json_round_trip_still_validates(self):
        self.assertEqual(self.check(json.loads(manifest.dumps_manifest(good()))), [])


class DumpsTests(unittest.TestCase):
    def test_trailing_newline_indent_and_key_order(self):
        text = manifest.dumps_manifest(good())
        self.assertTrue(text.endswith("}\n"))
        self.assertFalse(text.endswith("\n\n"))
        lines = text.split("\n")
        self.assertEqual(lines[0], "{")
        self.assertEqual(lines[1], '  "Version": 1,')
        header = [line.strip().split(":")[0] for line in lines if line.startswith('  "')]
        self.assertEqual(header, ['"Version"', '"Name"', '"Size"', '"Floors"', '"FloorHeight"', '"Pieces"'])
        piece_keys = [line.strip().split(":")[0] for line in lines if line.startswith('      "')][:7]
        self.assertEqual(piece_keys, ['"Name"', '"Center"', '"Size"', '"Volume"', '"Floor"', '"Neighbors"', '"SupportedBy"'])

    def test_key_order_does_not_depend_on_input_order(self):
        data = good()
        shuffled = {k: data[k] for k in reversed(list(data))}
        shuffled["Pieces"] = [{k: p[k] for k in reversed(list(p))} for p in data["Pieces"]]
        self.assertEqual(manifest.dumps_manifest(shuffled), manifest.dumps_manifest(data))

    def test_same_input_gives_identical_bytes(self):
        first = manifest.dumps_manifest(good()).encode("utf-8")
        self.assertEqual(first, manifest.dumps_manifest(copy.deepcopy(good())).encode("utf-8"))

    def test_integral_floats_are_written_as_integers(self):
        data = good()
        data["Size"]["x"] = 20.0
        data["Pieces"][0]["Volume"] = 1000.0
        data["Pieces"][0]["Center"]["z"] = -0.0
        text = manifest.dumps_manifest(data)
        self.assertIn('"x": 20,', text)
        self.assertNotIn("20.0", text)
        self.assertNotIn("-0", text)
        data["Pieces"][0]["Volume"] = 1000.5
        self.assertIn("1000.5", manifest.dumps_manifest(data))

    def test_loading_gives_the_same_data(self):
        data = good()
        self.assertEqual(json.loads(manifest.dumps_manifest(data)), data)

    def test_non_finite_numbers_are_refused(self):
        for bad in (NAN, INF, float("-inf")):
            data = good()
            data["Pieces"][0]["Volume"] = bad
            with self.assertRaises(ValueError):
                manifest.dumps_manifest(data)

    def test_unknown_keys_are_kept_after_the_known_ones(self):
        data = good()
        data["Extra"] = 1
        text = manifest.dumps_manifest(data)
        self.assertLess(text.index('"Pieces"'), text.index('"Extra"'))

    def test_input_is_not_modified(self):
        data = good()
        data["Size"]["x"] = 20.0
        snapshot = copy.deepcopy(data)
        manifest.dumps_manifest(data)
        self.assertEqual(data, snapshot)
        self.assertIsInstance(data["Size"]["x"], float)


class CommittedSamplesTests(unittest.TestCase):
    """커밋된 샘플 manifest(있을 때만)가 Python 판 검증을 통과하고 dumps_manifest 로 다시 써도 글자가 같다."""

    def test_samples_validate_and_round_trip(self):
        paths = sorted(glob.glob(os.path.join(HERE, "..", "samples", "*.manifest.json")))
        if not paths:
            self.skipTest("커밋된 샘플 manifest 가 아직 없다")
        cfg_manifest = real_config()["Manifest"]
        for path in paths:
            with open(path, "r", encoding="utf-8") as handle:
                text = handle.read()
            data = json.loads(text)
            self.assertEqual(manifest.validate_manifest(cfg_manifest, data), [], path)
            self.assertEqual(manifest.dumps_manifest(data), text, path)


if __name__ == "__main__":
    unittest.main()
