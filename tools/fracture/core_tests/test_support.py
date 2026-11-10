"""Neighbors(대칭)·SupportedBy 시험. 규칙 출처: docs/MANIFEST_FORMAT.md §3, D-237."""
import copy
import unittest

from fracture_core import support
from fracture_core.errors import FractureError

from test_config import make_cfg

DIRECTIONS = ("+x", "-x", "+y", "-y", "+z", "-z")


def cell(iy, ix, iz, contacts=None):
    stat = {"Key": [iy, ix, iz], "Triangles": 10, "Volume": 1000.0, "Min": [0, 0, 0], "Max": [10, 10, 10], "Contacts": {d: 100.0 for d in DIRECTIONS}, "OpenCapEdges": 0}
    stat["Contacts"].update(contacts or {})
    return stat


def piece(name, floor, x0, x1, z0=0.0, z1=10.0, cells=None):
    return {
        "Name": name,
        "Floor": floor,
        "Cells": cells if cells is not None else [],
        "Min": [x0, floor * 10.0, z0],
        "Max": [x1, floor * 10.0 + 10.0, z1],
        "Volume": 100.0,
        "Triangles": 10,
        "OpenCapEdges": 0,
    }


class NeighborsTests(unittest.TestCase):
    def setUp(self):
        self.cfg = make_cfg()  # ContactMinArea 0.5

    def test_adjacent_cells_of_different_pieces_are_neighbors_and_symmetric(self):
        pieces = [piece("A", 0, 0, 10, cells=[[0, 0, 0]]), piece("B", 0, 10, 20, cells=[[0, 1, 0]]), piece("C", 1, 0, 10, cells=[[1, 0, 0]])]
        cells = [cell(0, 0, 0), cell(0, 1, 0), cell(1, 0, 0)]
        result = support.build_neighbors(pieces, cells, self.cfg)
        self.assertEqual(result, {"A": ["B", "C"], "B": ["A"], "C": ["A"]})

    def test_every_piece_is_a_key_even_without_neighbors(self):
        pieces = [piece("A", 0, 0, 10, cells=[[0, 0, 0]]), piece("Far", 0, 50, 60, cells=[[0, 5, 0]])]
        result = support.build_neighbors(pieces, [cell(0, 0, 0), cell(0, 5, 0)], self.cfg)
        self.assertEqual(result, {"A": [], "Far": []})

    def test_contact_area_boundary(self):
        pieces = [piece("A", 0, 0, 10, cells=[[0, 0, 0]]), piece("B", 0, 10, 20, cells=[[0, 1, 0]])]
        for area, expected in ((0.5, ["B"]), (0.4999, []), (0.0, [])):
            cells = [cell(0, 0, 0, {"+x": area}), cell(0, 1, 0)]
            self.assertEqual(support.build_neighbors(pieces, cells, self.cfg)["A"], expected, area)

    def test_contact_area_uses_the_smaller_side(self):
        pieces = [piece("A", 0, 0, 10, cells=[[0, 0, 0]]), piece("B", 0, 10, 20, cells=[[0, 1, 0]])]
        cells = [cell(0, 0, 0), cell(0, 1, 0, {"-x": 0.1})]
        result = support.build_neighbors(pieces, cells, self.cfg)
        self.assertEqual(result, {"A": [], "B": []})

    def test_min_area_follows_config(self):
        pieces = [piece("A", 0, 0, 10, cells=[[0, 0, 0]]), piece("B", 0, 10, 20, cells=[[0, 1, 0]])]
        cells = [cell(0, 0, 0, {"+x": 3.0}), cell(0, 1, 0, {"-x": 3.0})]
        self.assertEqual(support.build_neighbors(pieces, cells, make_cfg(Cut__ContactMinArea=3.0))["A"], ["B"])
        self.assertEqual(support.build_neighbors(pieces, cells, make_cfg(Cut__ContactMinArea=3.01))["A"], [])

    def test_cells_inside_one_merged_piece_are_not_neighbors_of_themselves(self):
        pieces = [piece("M", 0, 0, 20, cells=[[0, 0, 0], [0, 1, 0]]), piece("N", 0, 20, 30, cells=[[0, 2, 0]])]
        cells = [cell(0, 0, 0), cell(0, 1, 0), cell(0, 2, 0)]
        self.assertEqual(support.build_neighbors(pieces, cells, self.cfg), {"M": ["N"], "N": ["M"]})

    def test_many_cell_pairs_between_two_pieces_give_one_entry(self):
        pieces = [piece("M", 0, 0, 20, cells=[[0, 0, 0], [0, 1, 0]]), piece("N", 1, 0, 20, cells=[[1, 0, 0], [1, 1, 0]])]
        cells = [cell(0, 0, 0), cell(0, 1, 0), cell(1, 0, 0), cell(1, 1, 0)]
        self.assertEqual(support.build_neighbors(pieces, cells, self.cfg), {"M": ["N"], "N": ["M"]})

    def test_diagonal_cells_are_not_neighbors(self):
        pieces = [piece("A", 0, 0, 10, cells=[[0, 0, 0]]), piece("B", 0, 10, 20, cells=[[0, 1, 1]])]
        self.assertEqual(support.build_neighbors(pieces, [cell(0, 0, 0), cell(0, 1, 1)], self.cfg), {"A": [], "B": []})

    def test_z_and_y_directions_are_used(self):
        pieces = [piece("A", 0, 0, 10, cells=[[0, 0, 0]]), piece("B", 0, 0, 10, cells=[[0, 0, 1]]), piece("C", 1, 0, 10, cells=[[1, 0, 0]])]
        cells = [cell(0, 0, 0, {"+z": 5.0, "+y": 0.0}), cell(0, 0, 1), cell(1, 0, 0)]
        result = support.build_neighbors(pieces, cells, self.cfg)
        self.assertEqual(result["A"], ["B"])  # +y 접촉은 0 → C 는 이웃이 아니다
        self.assertEqual(result["C"], [])

    def test_cells_without_an_owner_are_ignored(self):
        pieces = [piece("A", 0, 0, 10, cells=[[0, 0, 0]])]
        self.assertEqual(support.build_neighbors(pieces, [cell(0, 0, 0), cell(0, 1, 0)], self.cfg), {"A": []})

    def test_inputs_are_not_modified(self):
        pieces = [piece("A", 0, 0, 10, cells=[[0, 0, 0]]), piece("B", 0, 10, 20, cells=[[0, 1, 0]])]
        cells = [cell(0, 0, 0), cell(0, 1, 0)]
        snapshot = copy.deepcopy((pieces, cells))
        support.build_neighbors(pieces, cells, self.cfg)
        self.assertEqual((pieces, cells), snapshot)


def row_neighbors(names):
    """한 줄로 늘어선 이름들의 이웃 관계(앞뒤)."""
    return {n: sorted(x for x in (names[i - 1] if i > 0 else None, names[i + 1] if i + 1 < len(names) else None) if x) for i, n in enumerate(names)}


class SupportedByTests(unittest.TestCase):
    def setUp(self):
        self.cfg = make_cfg()  # SupportSpread 1, FootprintOverlapMin 0.01
        self.floor0 = [piece("A0", 0, 0, 10), piece("A1", 0, 10, 20), piece("A2", 0, 20, 30), piece("A3", 0, 30, 40)]
        self.neighbors = row_neighbors(["A0", "A1", "A2", "A3"])

    def build(self, pieces, neighbors=None, cfg=None):
        return support.build_supported_by(pieces, neighbors if neighbors is not None else self.neighbors, cfg or self.cfg)

    def test_floor_zero_is_grounded(self):
        result, warnings = self.build(self.floor0)
        self.assertEqual(result, {"A0": [], "A1": [], "A2": [], "A3": []})
        self.assertEqual(warnings, [])

    def test_footprint_overlap_plus_same_floor_neighbors_within_spread(self):
        pieces = self.floor0 + [piece("B1", 1, 10, 20)]
        result, warnings = self.build(pieces)
        self.assertEqual(result["B1"], ["A0", "A1", "A2"])  # 바로 아래 A1 + 좌우 이웃 1칸
        self.assertEqual(warnings, [])

    def test_spread_zero_is_footprint_only_and_spread_two_reaches_further(self):
        pieces = self.floor0 + [piece("B1", 1, 10, 20)]
        self.assertEqual(self.build(pieces, cfg=make_cfg(Support__SupportSpread=0))[0]["B1"], ["A1"])
        self.assertEqual(self.build(pieces, cfg=make_cfg(Support__SupportSpread=2))[0]["B1"], ["A0", "A1", "A2", "A3"])

    def test_support_is_only_from_the_floor_directly_below_plus_spread_on_that_floor(self):
        floor1 = [piece("B0", 1, 0, 10), piece("B1", 1, 10, 20), piece("B2", 1, 20, 30), piece("B3", 1, 30, 40)]
        neighbors = {**self.neighbors, **row_neighbors(["B0", "B1", "B2", "B3"])}
        pieces = self.floor0 + floor1 + [piece("C1", 2, 10, 20)]
        result, _ = self.build(pieces, neighbors)
        self.assertEqual(result["C1"], ["B0", "B1", "B2"])  # 같은 층(C) 이웃이나 두 층 아래(A)는 들어가지 않는다
        self.assertEqual(result["B1"], ["A0", "A1", "A2"])

    def test_overlap_boundary(self):
        # 발자국 겹침 면적이 FootprintOverlapMin(여기서는 1)과 같으면 받친다, 모자라면 탈락(대체 규칙이 경고와 함께 받친다)
        cfg = make_cfg(Support__SupportSpread=0, Support__FootprintOverlapMin=1)
        base = [piece("A0", 0, 0, 10, 0, 10)]
        exact, warnings = self.build(base + [piece("B", 1, 9, 20, 9, 20)], {"A0": [], "B": []}, cfg)  # 겹침 1 x 1 = 1
        self.assertEqual((exact["B"], warnings), (["A0"], []))
        under, warnings = self.build(base + [piece("B", 1, 9.5, 20, 9, 20)], {"A0": [], "B": []}, cfg)  # 겹침 0.5 x 1
        self.assertEqual(under["B"], ["A0"])
        self.assertEqual(warnings, ["SupportFallback: B"])

    def test_edge_touching_footprint_is_not_overlap(self):
        pieces = [piece("A0", 0, 0, 10), piece("B", 1, 10, 20)]
        result, warnings = self.build(pieces, {"A0": [], "B": []}, make_cfg(Support__FootprintOverlapMin=0))
        self.assertEqual(warnings, ["SupportFallback: B"])
        self.assertEqual(result["B"], ["A0"])

    def test_overhang_uses_touching_neighbor_below_with_warning(self):
        pieces = [piece("A0", 0, 0, 10), piece("A1", 0, 40, 50), piece("B", 1, 20, 30)]
        neighbors = {"A0": ["B"], "A1": [], "B": ["A0"]}  # B 는 발자국이 아래와 안 겹치지만 A0 와 단면으로 맞닿았다
        result, warnings = self.build(pieces, neighbors)
        self.assertEqual(result["B"], ["A0"])
        self.assertEqual(warnings, ["SupportFallback: B"])

    def test_overhang_without_touching_picks_the_closest_lower_piece(self):
        pieces = [piece("A0", 0, 0, 10), piece("A1", 0, 40, 50), piece("B", 1, 30, 39)]
        result, warnings = self.build(pieces, {"A0": [], "A1": [], "B": []})
        self.assertEqual(result["B"], ["A1"])  # XZ 중심 거리: A1(45) 이 A0(5) 보다 B(34.5) 에 가깝다
        self.assertEqual(warnings, ["SupportFallback: B"])

    def test_gap_floor_falls_back_to_floors_further_down(self):
        pieces = [piece("A0", 0, 0, 10), piece("A1", 0, 40, 50), piece("C", 2, 41, 49)]  # 1층이 비어 있다
        result, warnings = self.build(pieces, {"A0": [], "A1": [], "C": []})
        self.assertEqual(result["C"], ["A1"])
        self.assertEqual(warnings, ["SupportFallback: C"])

    def test_fallback_ties_prefer_the_higher_floor_then_the_name(self):
        flat = {"A": [], "B": [], "C": [], "Z": []}
        pieces = [piece("A", 0, 0, 10), piece("B", 1, 0, 10), piece("C", 3, 0, 10)]  # 2층이 비어 있다: 0·1층의 같은 위치 조각 중 높은 층
        result, warnings = self.build(pieces, flat)
        self.assertEqual(result["C"], ["B"])
        self.assertEqual(warnings, ["SupportFallback: C"])
        pieces = [piece("Z", 0, 0, 10), piece("A", 0, 0, 10), piece("C", 2, 0, 10)]  # 같은 층·같은 거리: 이름순
        self.assertEqual(self.build(pieces, flat)[0]["C"], ["A"])

    def test_no_piece_below_is_an_error(self):
        pieces = [piece("B", 1, 0, 10)]
        with self.assertRaises(FractureError) as caught:
            self.build(pieces, {"B": []})
        self.assertEqual(caught.exception.code, "BadInput")

    def test_supports_are_always_lower_floors_sorted_and_deterministic(self):
        pieces = self.floor0 + [piece("B2", 1, 20, 30), piece("B1", 1, 10, 20)]
        neighbors = {**self.neighbors, **row_neighbors(["B1", "B2"])}
        first, _ = self.build(pieces, neighbors)
        by_floor = {p["Name"]: p["Floor"] for p in pieces}
        for name, supports in first.items():
            self.assertEqual(supports, sorted(supports))
            self.assertEqual(len(supports), len(set(supports)))
            for other in supports:
                self.assertLess(by_floor[other], by_floor[name])
        self.assertEqual(first, self.build(list(reversed(pieces)), neighbors)[0])

    def test_all_pieces_get_an_entry_and_inputs_are_untouched(self):
        pieces = self.floor0 + [piece("B1", 1, 10, 20)]
        snapshot = copy.deepcopy((pieces, self.neighbors))
        result, _ = self.build(pieces)
        self.assertEqual(sorted(result), sorted(p["Name"] for p in pieces))
        self.assertEqual((pieces, self.neighbors), snapshot)

    def test_result_passes_the_manifest_validator_when_assembled(self):
        from fracture_core import manifest

        pieces = self.floor0 + [piece("B1", 1, 10, 20), piece("B3", 1, 30, 40)]
        neighbors = {**self.neighbors, **row_neighbors(["B1", "B3"])}
        supported, _ = self.build(pieces, neighbors)
        built = manifest.assemble_manifest("T", [80, 20, 20], 2, 10, pieces, neighbors, supported, self.cfg)
        self.assertEqual(manifest.validate_manifest(self.cfg["Manifest"], built), [])


if __name__ == "__main__":
    unittest.main()
