"""병합 계획 시험. 사양: "부피가 기준 미만인 조각은 인접 조각에 합친다. 조각당 삼각형은 Config 상한 이하"(D-236)."""
import copy
import random
import unittest

from fracture_core import grid, merge

from test_config import make_cfg

DIRECTIONS = ("+x", "-x", "+y", "-y", "+z", "-z")


def make_plan(cfg, floors=3, nx=3, nz=1):
    """칸 하나가 10 x 10 x 10(부피 1000)인 격자: PieceWidth 10 → 임계값 = MinVolumeRatio(0.1) × 1000 = 100."""
    return grid.plan_grid(cfg, [10 * nx, 10 * floors, 10 * nz], floors)


def cell(iy, ix, iz, volume=1000.0, triangles=10, contacts=None):
    stat = {
        "Key": [iy, ix, iz],
        "Triangles": triangles,
        "Volume": volume,
        "Min": [0, 0, 0],
        "Max": [10, 10, 10],
        "Contacts": {d: 100.0 for d in DIRECTIONS},
        "OpenCapEdges": 0,
    }
    stat["Contacts"].update(contacts or {})
    return stat


def group_of(result, key):
    for group in result["Groups"]:
        if list(key) in group["Members"]:
            return group
    raise AssertionError(f"칸 {key} 가 어느 그룹에도 없다")


class MergeTests(unittest.TestCase):
    def setUp(self):
        self.cfg = make_cfg()  # 상한 삼각형 100, ContactMinArea 0.5, MaxIterations 8
        self.plan = make_plan(self.cfg)

    def run_merge(self, cells, cfg=None, plan=None):
        return merge.plan_merges(cells, plan or self.plan, cfg or self.cfg)

    def test_nothing_small_means_one_group_per_cell_sorted_by_primary(self):
        cells = [cell(1, 0, 0), cell(0, 2, 0), cell(0, 0, 0)]
        result = self.run_merge(cells)
        self.assertEqual(result["Warnings"], [])
        self.assertEqual([g["Primary"] for g in result["Groups"]], [[0, 0, 0], [0, 2, 0], [1, 0, 0]])
        for group in result["Groups"]:
            self.assertEqual(group["Members"], [group["Primary"]])

    def test_empty_input(self):
        self.assertEqual(self.run_merge([]), {"Groups": [], "Warnings": []})

    def test_threshold_boundary_is_strictly_below_ratio_times_cell_volume(self):
        at_limit = self.run_merge([cell(0, 0, 0), cell(0, 1, 0, volume=100.0)])
        self.assertEqual(len(at_limit["Groups"]), 2)  # 100 은 임계값과 같다 → 작지 않다
        below = self.run_merge([cell(0, 0, 0), cell(0, 1, 0, volume=99.999)])
        self.assertEqual(len(below["Groups"]), 1)
        self.assertEqual(below["Groups"][0]["Members"], [[0, 0, 0], [0, 1, 0]])

    def test_threshold_follows_config_ratio(self):
        cfg = make_cfg(Merge__MinVolumeRatio=0.5)
        result = self.run_merge([cell(0, 0, 0), cell(0, 1, 0, volume=400.0)], cfg=cfg)
        self.assertEqual(len(result["Groups"]), 1)

    def test_merges_into_the_neighbor_with_the_largest_contact_area(self):
        small = cell(0, 1, 0, volume=10.0, contacts={"-x": 80.0, "+x": 30.0})
        result = self.run_merge([cell(0, 0, 0), small, cell(0, 2, 0)])
        self.assertEqual(group_of(result, [0, 1, 0])["Members"], [[0, 0, 0], [0, 1, 0]])
        self.assertEqual(len(result["Groups"]), 2)

    def test_contact_area_is_the_minimum_of_both_sides(self):
        # 작은 칸은 +x 쪽 면적이 100 이라고 하지만 맞은편 칸의 -x 는 20 → 접촉 20. -x 쪽 이웃은 접촉 50 → 이쪽이 이긴다.
        left = cell(0, 0, 0, contacts={"+x": 50.0})
        right = cell(0, 2, 0, contacts={"-x": 20.0})
        small = cell(0, 1, 0, volume=10.0)
        result = self.run_merge([left, small, right])
        self.assertEqual(group_of(result, [0, 1, 0])["Members"], [[0, 0, 0], [0, 1, 0]])

    def test_same_floor_beats_a_larger_contact_below_or_above(self):
        small = cell(1, 1, 0, volume=10.0, contacts={"-x": 5.0, "+x": 5.0})  # 같은 층 이웃과의 접촉은 작다
        cells = [cell(1, 0, 0), small, cell(0, 1, 0), cell(2, 1, 0)]  # 아래·위 접촉은 100
        result = self.run_merge(cells)
        self.assertEqual(group_of(result, [1, 1, 0])["Members"], [[1, 0, 0], [1, 1, 0]])

    def test_below_beats_above_even_with_a_smaller_contact(self):
        small = cell(1, 1, 0, volume=10.0, contacts={"-y": 10.0, "+y": 100.0})
        result = self.run_merge([small, cell(0, 1, 0), cell(2, 1, 0)])
        self.assertEqual(group_of(result, [1, 1, 0])["Members"], [[0, 1, 0], [1, 1, 0]])

    def test_above_is_used_when_it_is_the_only_neighbor(self):
        result = self.run_merge([cell(0, 1, 0, volume=10.0), cell(1, 1, 0)])
        self.assertEqual(len(result["Groups"]), 1)
        self.assertEqual(result["Groups"][0]["Primary"], [1, 1, 0])

    def test_contact_below_min_area_does_not_count_as_touching(self):
        cfg = self.cfg  # ContactMinArea 0.5
        touching = cell(0, 1, 0, volume=10.0, contacts={"-x": 0.5, "+x": 0.0})
        self.assertEqual(len(self.run_merge([cell(0, 0, 0), touching])["Groups"]), 1)  # 경계값 0.5 는 맞닿음
        barely = cell(0, 1, 0, volume=10.0, contacts={"-x": 0.4999, "+x": 0.0})
        result = self.run_merge([cell(0, 0, 0), barely])
        self.assertEqual(len(result["Groups"]), 2)
        self.assertEqual(result["Warnings"], ["MergeIsolated: iy=0,ix=1,iz=0"])
        self.assertEqual(cfg["Cut"]["ContactMinArea"], 0.5)

    def test_edge_adjacent_cells_are_not_neighbors(self):
        # 대각선(모서리) 칸은 면으로 맞닿지 않는다
        result = self.run_merge([cell(0, 0, 0), cell(0, 1, 0, volume=10.0)], plan=make_plan(self.cfg, nx=3, nz=2))
        self.assertEqual(len(result["Groups"]), 1)
        diagonal = self.run_merge([cell(0, 0, 0), cell(0, 1, 1, volume=10.0)], plan=make_plan(self.cfg, nx=3, nz=2))
        self.assertEqual(len(diagonal["Groups"]), 2)
        self.assertEqual(diagonal["Warnings"], ["MergeIsolated: iy=0,ix=1,iz=1"])

    def test_triangle_cap_boundary_and_next_candidate(self):
        small = cell(0, 1, 0, volume=10.0, triangles=40)
        exact = cell(0, 0, 0, triangles=60)  # 40 + 60 = 100 = 상한 → 합칠 수 있다
        self.assertEqual(len(self.run_merge([exact, small])["Groups"]), 1)
        over = cell(0, 0, 0, triangles=61)  # 101 > 상한 → 못 합친다
        result = self.run_merge([over, small])
        self.assertEqual(len(result["Groups"]), 2)
        self.assertEqual(result["Warnings"], ["MergeTriangleCap: iy=0,ix=1,iz=0"])
        # 첫 후보가 상한에 걸리면 다음 후보로 넘어간다
        result = self.run_merge([over, small, cell(0, 2, 0, triangles=10, contacts={"-x": 20.0})])
        self.assertEqual(group_of(result, [0, 1, 0])["Members"], [[0, 1, 0], [0, 2, 0]])
        self.assertEqual(result["Warnings"], [])

    def test_triangle_cap_follows_config(self):
        cfg = make_cfg(Piece__MaxTriangles=50)
        result = self.run_merge([cell(0, 0, 0, triangles=40), cell(0, 1, 0, volume=10.0, triangles=11)], cfg=cfg)
        self.assertEqual(len(result["Groups"]), 2)

    def test_ties_prefer_larger_volume_then_smaller_key(self):
        small = cell(0, 1, 0, volume=10.0)
        result = self.run_merge([cell(0, 0, 0, volume=900.0), small, cell(0, 2, 0, volume=1000.0)])
        self.assertEqual(group_of(result, [0, 1, 0])["Members"], [[0, 1, 0], [0, 2, 0]])  # 접촉 동률 → 부피 큰 쪽
        result = self.run_merge([cell(0, 0, 0), small, cell(0, 2, 0)])
        self.assertEqual(group_of(result, [0, 1, 0])["Members"], [[0, 0, 0], [0, 1, 0]])  # 부피도 동률 → Key 작은 쪽

    def test_isolated_small_cell_stays_with_a_warning(self):
        result = self.run_merge([cell(0, 0, 0, volume=1.0)])
        self.assertEqual(result["Groups"], [{"Primary": [0, 0, 0], "Members": [[0, 0, 0]]}])
        self.assertEqual(result["Warnings"], ["MergeIsolated: iy=0,ix=0,iz=0"])

    def test_chain_of_small_cells_collapses_into_the_big_one(self):
        cells = [cell(0, 0, 0, volume=10.0), cell(0, 1, 0, volume=20.0), cell(0, 2, 0)]
        result = self.run_merge(cells)
        self.assertEqual(result["Groups"], [{"Primary": [0, 2, 0], "Members": [[0, 0, 0], [0, 1, 0], [0, 2, 0]]}])
        self.assertEqual(result["Warnings"], [])

    def test_group_that_stays_small_after_merging_is_reported(self):
        result = self.run_merge([cell(0, 0, 0, volume=10.0), cell(0, 1, 0, volume=20.0)])  # 합쳐도 30 < 100
        self.assertEqual(len(result["Groups"]), 1)
        self.assertEqual(result["Warnings"], ["MergeIsolated: iy=0,ix=1,iz=0"])

    def test_primary_is_the_largest_cell_then_smallest_key(self):
        result = self.run_merge([cell(0, 0, 0, volume=500.0), cell(0, 1, 0, volume=10.0)])
        self.assertEqual(result["Groups"][0]["Primary"], [0, 0, 0])
        result = self.run_merge([cell(0, 1, 0, volume=500.0), cell(0, 2, 0, volume=500.0), cell(0, 0, 0, volume=10.0)])
        self.assertEqual(len(result["Groups"]), 2)  # 작은 칸 (0,0,0) 은 (0,1,0) 에 합쳐진다
        self.assertEqual(result["Groups"][0], {"Primary": [0, 1, 0], "Members": [[0, 0, 0], [0, 1, 0]]})

    def test_iteration_limit(self):
        cfg = make_cfg(Merge__MaxIterations=0)
        result = self.run_merge([cell(0, 0, 0), cell(0, 1, 0, volume=10.0)], cfg=cfg)
        self.assertEqual(len(result["Groups"]), 2)
        self.assertEqual(result["Warnings"], ["MergeIterationLimit: iy=0,ix=1,iz=0"])

    def test_result_does_not_depend_on_input_order(self):
        cells = [cell(iy, ix, 0, volume=v) for iy, row in enumerate([[10.0, 900.0, 30.0], [1000.0, 5.0, 1000.0], [40.0, 1000.0, 20.0]]) for ix, v in enumerate(row)]
        expected = self.run_merge(cells)
        rng = random.Random(7)
        for _ in range(10):
            shuffled = list(cells)
            rng.shuffle(shuffled)
            self.assertEqual(self.run_merge(shuffled), expected)

    def test_every_cell_is_in_exactly_one_group_and_inputs_are_untouched(self):
        cells = [cell(iy, ix, 0, volume=v) for iy, row in enumerate([[10.0, 900.0, 30.0], [1000.0, 5.0, 1000.0], [40.0, 1000.0, 20.0]]) for ix, v in enumerate(row)]
        snapshot = copy.deepcopy(cells)
        plan_snapshot = copy.deepcopy(self.plan)
        result = self.run_merge(cells)
        self.assertEqual(cells, snapshot)
        self.assertEqual(self.plan, plan_snapshot)
        members = [tuple(m) for g in result["Groups"] for m in g["Members"]]
        self.assertEqual(sorted(members), sorted(tuple(c["Key"]) for c in cells))
        self.assertEqual(len(members), len(set(members)))
        for group in result["Groups"]:
            self.assertIn(group["Primary"], group["Members"])
            self.assertEqual(group["Members"], sorted(group["Members"]))

    def test_duplicate_cells_are_rejected(self):
        with self.assertRaises(ValueError):
            self.run_merge([cell(0, 0, 0), cell(0, 0, 0)])

    def test_missing_contacts_count_as_zero(self):
        bare = cell(0, 1, 0, volume=10.0)
        del bare["Contacts"]
        result = self.run_merge([cell(0, 0, 0), bare])
        self.assertEqual(len(result["Groups"]), 2)

    def test_pair_contact_area_helper(self):
        a = cell(0, 0, 0, contacts={"+x": 7.0})
        b = cell(0, 1, 0, contacts={"-x": 9.0})
        self.assertEqual(merge.pair_contact_area(a, b), 7.0)
        self.assertEqual(merge.pair_contact_area(b, a), 7.0)  # 방향을 바꿔도 같다
        self.assertEqual(merge.pair_contact_area(a, cell(0, 2, 0)), 0.0)  # 이웃이 아님
        self.assertEqual(merge.pair_contact_area(a, a), 0.0)


if __name__ == "__main__":
    unittest.main()
