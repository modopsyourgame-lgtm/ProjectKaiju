"""config 시험 + 다른 시험이 함께 쓰는 설정 시험용 값(make_cfg).

make_cfg 는 '시험 전용 값'이다(프로젝트 설정 값의 복제가 아니다: 시험이 계산하기 쉬운 둥근 수). 실제 Config/Fracture.luau 가 이 구조·종류를 지키는지는
test_real_config_* 가 Luau 파일을 직접 읽어 확인한다(키가 늘거나 종류가 바뀌면 여기서 걸린다).
"""
import copy
import json
import os
import re
import tempfile
import unittest

from fracture_core import config
from fracture_core.errors import FractureError

HERE = os.path.dirname(os.path.abspath(__file__))
REAL_CONFIG_PATH = os.path.normpath(os.path.join(HERE, "..", "..", "..", "src", "shared", "Config", "Fracture.luau"))

_BASE_CFG = {
    "Manifest": {"Version": 1, "MaxPieces": 100, "MaxNameLength": 32, "BoundsTolerance": 0.5, "VolumeTolerance": 1e-6, "MaxErrors": 20},
    "Input": {
        "Directory": "in",
        "MinHeightStuds": 4,
        "MaxHeightStuds": 600,
        "MinFloors": 1,
        "MaxFloors": 60,
        "DefaultFloorHeight": 12,
        "NameReserve": 8,
        "MaxGlbBytes": 1000,
    },
    "Scale": {"MetersPerStud": 0.28, "MergeDistanceRatio": 0.00001},
    "Decimate": {"TargetTriangles": 1000, "TargetTolerance": 0.05, "MinRatio": 0.02},
    "Grid": {"PieceWidth": 10, "MaxCellsPerFloor": 50, "MaxCells": 200},
    "Cut": {
        "CapMaterialName": "Interior",
        "PlaneNudge": 0.01,
        "CoplanarEpsilon": 0.001,
        "EmptyMinTriangles": 4,
        "EmptyVolume": 0.01,
        "ContactMinArea": 0.5,
    },
    "Merge": {"MinVolumeRatio": 0.1, "MaxIterations": 8},
    "Piece": {"MaxTriangles": 100, "MaxDecimateRetries": 4, "RetryRatioStep": 0.7, "MinExtent": 0.001},
    "Support": {"SupportSpread": 1, "FootprintOverlapMin": 0.01},
    "Checks": {"BoundsErrorRatio": 0.01, "VolumeTolerance": 0.05, "CenterTolerance": 1, "FbxRoundTrip": True},
    "Output": {"Directory": "out", "DecimalPlaces": 4, "Fbx": {"AxisForward": "-Z", "AxisUp": "Y", "GlobalScale": 1}},
    "Preview": {
        "Directory": "prev",
        "Width": 800,
        "Height": 600,
        "Samples": 16,
        "EngineOrder": ["A", "B"],
        "AzimuthDegrees": 30,
        "ElevationDegrees": 20,
        "FitMargin": 1.2,
        "ExplodeRadialRatio": 0.5,
        "ExplodeFloorLiftRatio": 0.25,
    },
    "Timeouts": {"BlenderSeconds": 900, "BuildingSeconds": 300, "SelftestSeconds": 1200, "VersionSeconds": 30, "InstallSeconds": 1200},
    "Samples": {
        "Directory": "samples",
        "Box": {"Name": "B", "HeightStuds": 60, "Floors": 5, "Width": 48, "Depth": 40, "WallThickness": 4, "SlabThickness": 1.5},
        "LTower": {
            "Name": "L",
            "HeightStuds": 72,
            "Floors": 6,
            "WingAWidth": 56,
            "WingADepth": 20,
            "WingBWidth": 20,
            "WingBDepth": 48,
            "BodyFloors": 4,
            "TowerSize": 16,
            "WallThickness": 3,
            "SlabThickness": 1.5,
        },
    },
}


def make_cfg(**overrides):
    """시험용 설정 사본. 덮어쓰기는 '섹션__키' 형태: make_cfg(Grid__PieceWidth=8, Output__Fbx__GlobalScale=2)."""
    cfg = copy.deepcopy(_BASE_CFG)
    for path, value in overrides.items():
        keys = path.split("__")
        node = cfg
        for key in keys[:-1]:
            node = node[key]
        if keys[-1] not in node:
            raise KeyError(path)
        node[keys[-1]] = value
    return cfg


# --- Luau 표 리터럴 → dict (Config/Fracture.luau 전용 최소 해석기) ---
_TOKEN = re.compile(r'\s*(?:(--[^\n]*)|("(?:[^"\\]|\\.)*")|([A-Za-z_][A-Za-z0-9_]*)|(-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)|([{}=,]))')


def parse_luau_table(text):
    tokens = []
    position = 0
    while position < len(text):
        if text[position:].strip() == "":
            break
        match = _TOKEN.match(text, position)
        if match is None:
            raise ValueError("해석 불가: " + text[position : position + 40])
        position = match.end()
        comment, string, ident, number, punct = match.groups()
        if comment is not None:
            continue
        if string is not None:
            tokens.append(("str", json.loads(string)))
        elif ident is not None:
            tokens.append(("id", ident))
        elif number is not None:
            tokens.append(("num", float(number) if re.search(r"[.eE]", number) else int(number)))
        else:
            tokens.append((punct, punct))
    index = 0

    def value():
        nonlocal index
        kind, item = tokens[index]
        if kind == "{":
            index += 1
            return table()
        index += 1
        if kind in ("str", "num"):
            return item
        if kind == "id" and item in ("true", "false"):
            return item == "true"
        raise ValueError(f"값이 아님: {item}")

    def table():
        nonlocal index
        mapping, array = {}, []
        while tokens[index][0] != "}":
            if tokens[index][0] == "id" and tokens[index + 1][0] == "=":
                key = tokens[index][1]
                index += 2
                mapping[key] = value()
            else:
                array.append(value())
            if tokens[index][0] == ",":
                index += 1
        index += 1
        return mapping if mapping or not array else array

    assert tokens[0] == ("id", "return")
    index = 1
    index += 1  # '{'
    return table()


def real_config():
    with open(REAL_CONFIG_PATH, "r", encoding="utf-8") as handle:
        return parse_luau_table(handle.read())


def _shape(node):
    """키 구조(값은 버리고 종류만)."""
    if isinstance(node, dict):
        return {k: _shape(v) for k, v in node.items()}
    if isinstance(node, list):
        return "list"
    if isinstance(node, bool):
        return "bool"
    if isinstance(node, (int, float)):
        return "number"
    return "str"


class CheckConfigTests(unittest.TestCase):
    def test_fixture_is_valid(self):
        self.assertEqual(config.check_config(make_cfg()), [])

    def test_missing_section_is_reported_by_name(self):
        for section in make_cfg():
            cfg = make_cfg()
            del cfg[section]
            problems = config.check_config(cfg)
            self.assertTrue(any(p.startswith(section) for p in problems), (section, problems))

    def test_missing_key_and_wrong_kind_name_the_path(self):
        cfg = make_cfg()
        del cfg["Grid"]["PieceWidth"]
        self.assertEqual(config.check_config(cfg), ["Grid.PieceWidth: 키가 없다"])
        cases = {
            "Grid__PieceWidth": ["8", 0, -1, True, None, float("nan"), float("inf")],
            "Grid__MaxCells": [1.5, 0, True, "1"],
            "Piece__MaxDecimateRetries": [-1, 1.5],
            "Checks__FbxRoundTrip": [1, "true"],
            "Preview__EngineOrder": [[], "A", [1], [""]],
            "Cut__CapMaterialName": ["", 3],
            "Output__Fbx__GlobalScale": [0, "1"],
            "Samples__Box__Floors": [0, 2.5],
        }
        for path, bad_values in cases.items():
            for bad in bad_values:
                problems = config.check_config(make_cfg(**{path: bad}))
                self.assertEqual(len(problems), 1, (path, bad, problems))
                self.assertTrue(problems[0].startswith(path.replace("__", ".") + ":"), problems)

    def test_integer_valued_floats_are_accepted_for_integers(self):
        # Lune 의 JSON 직렬화는 정수를 8.0 으로 쓸 수 있다.
        self.assertEqual(config.check_config(make_cfg(Manifest__MaxPieces=100.0, Grid__MaxCells=200.0)), [])

    def test_zero_is_allowed_where_the_rule_says_nonnegative(self):
        cfg = make_cfg(Support__SupportSpread=0, Merge__MaxIterations=0, Cut__ContactMinArea=0, Manifest__VolumeTolerance=0)
        self.assertEqual(config.check_config(cfg), [])

    def test_relations_between_keys(self):
        cases = {
            "min height above max": {"Input__MinHeightStuds": 700},
            "min floors above max": {"Input__MinFloors": 61},
            "name reserve eats the whole name": {"Input__NameReserve": 32},
            "decimate min ratio above one": {"Decimate__MinRatio": 1.5},
            "merge ratio above one": {"Merge__MinVolumeRatio": 1.5},
            "retry step not shrinking": {"Piece__RetryRatioStep": 1},
            "too many decimal places": {"Output__DecimalPlaces": 13},
            "bounds ratio one": {"Checks__BoundsErrorRatio": 1},
            "nudge not above epsilon": {"Cut__PlaneNudge": 0.001},
            "elevation straight up": {"Preview__ElevationDegrees": 90},
            "ltower without tower floors": {"Samples__LTower__BodyFloors": 6},
        }
        for label, overrides in cases.items():
            self.assertEqual(len(config.check_config(make_cfg(**overrides))), 1, label)

    def test_relation_boundaries_pass(self):
        cfg = make_cfg(Input__MinHeightStuds=600, Decimate__MinRatio=1, Merge__MinVolumeRatio=1, Output__DecimalPlaces=12, Preview__ElevationDegrees=-89.9)
        self.assertEqual(config.check_config(cfg), [])

    def test_non_object_config(self):
        self.assertNotEqual(config.check_config([]), [])
        self.assertNotEqual(config.check_config({"Grid": []}), [])


class LoadConfigTests(unittest.TestCase):
    def _write(self, directory, text, encoding="utf-8"):
        path = os.path.join(directory, "config.json")
        with open(path, "w", encoding=encoding) as handle:
            handle.write(text)
        return path

    def test_round_trip_and_bom(self):
        with tempfile.TemporaryDirectory() as directory:
            cfg = make_cfg()
            self.assertEqual(config.load_config(self._write(directory, json.dumps(cfg))), cfg)
            self.assertEqual(config.load_config(self._write(directory, json.dumps(cfg), "utf-8-sig")), cfg)

    def test_bad_files_raise_bad_input(self):
        with tempfile.TemporaryDirectory() as directory:
            bad_paths = [
                os.path.join(directory, "missing.json"),
                self._write(directory, "{not json"),
                self._write(directory, "[1, 2]"),
                directory,  # 폴더
            ]
            for path in bad_paths:
                with self.assertRaises(FractureError) as caught:
                    config.load_config(path)
                self.assertEqual(caught.exception.code, "BadInput")


class RealConfigTests(unittest.TestCase):
    def test_real_config_passes_check_config(self):
        self.assertEqual(config.check_config(real_config()), [])

    def test_real_config_has_every_key_of_the_fixture_with_the_same_kind(self):
        # 설정에 키가 추가되는 것은 허용한다(계약 §4). 시험 값에 있는 키가 설정에서 사라지거나 종류가 바뀌면 걸린다.
        def differences(fixture, real, path):
            found = []
            for key, shape in fixture.items():
                where = f"{path}.{key}" if path else key
                if key not in real:
                    found.append(f"{where}: 설정에 없다")
                elif isinstance(shape, dict):
                    found += differences(shape, real[key], where) if isinstance(real[key], dict) else [f"{where}: 표가 아니다"]
                elif _shape(real[key]) != shape:
                    found.append(f"{where}: 종류가 다르다")
            return found

        self.assertEqual(differences(_shape(make_cfg()), real_config(), ""), [])

    def test_real_config_fixed_values_from_the_spec(self):
        real = real_config()
        self.assertEqual(real["Scale"]["MetersPerStud"], 0.28)
        self.assertEqual(real["Piece"]["MaxTriangles"], 2000)
        self.assertEqual(real["Checks"]["BoundsErrorRatio"], 0.01)
        self.assertEqual(real["Cut"]["CapMaterialName"], "Interior")


if __name__ == "__main__":
    unittest.main()
