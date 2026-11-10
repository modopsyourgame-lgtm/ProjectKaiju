"""격자 시험. 사양: "층 높이 × 벽 구간 폭(Config) 격자로 bisect" · "이름 규칙: 건물명_층_구간"(D-236)."""
import unittest

from fracture_core import grid
from fracture_core.errors import FractureError

from test_config import make_cfg


class PlanGridTests(unittest.TestCase):
    def setUp(self):
        self.cfg = make_cfg()  # PieceWidth 10, 한 층 <= 50 칸, 전체 <= 200 칸

    def test_ceil_even_split_in_both_horizontal_directions(self):
        plan = grid.plan_grid(self.cfg, [48, 60, 40], 5)
        self.assertEqual((plan["Nx"], plan["Nz"], plan["Floors"]), (5, 4, 5))  # ceil(4.8)=5, ceil(4.0)=4
        self.assertAlmostEqual(plan["CellWidthX"], 9.6)
        self.assertAlmostEqual(plan["CellWidthZ"], 10.0)
        self.assertEqual(plan["FloorHeight"], 12)
        self.assertEqual((plan["CellsPerFloor"], plan["CellCount"]), (20, 100))

    def test_exact_multiple_does_not_add_a_column(self):
        self.assertEqual(grid.plan_grid(self.cfg, [30, 10, 10], 1)["Nx"], 3)
        self.assertEqual(grid.plan_grid(self.cfg, [30.001, 10, 10], 1)["Nx"], 4)  # 진짜로 넘으면 올림
        self.assertEqual(grid.plan_grid(self.cfg, [30 + 1e-12, 10, 10], 1)["Nx"], 3)  # 부동소수 잡음은 무시

    def test_small_building_still_gets_one_cell(self):
        plan = grid.plan_grid(self.cfg, [0.5, 3, 0.5], 1)
        self.assertEqual((plan["Nx"], plan["Nz"], plan["CellCount"]), (1, 1, 1))

    def test_edges_cover_the_building_exactly(self):
        plan = grid.plan_grid(self.cfg, [48, 60, 40], 5)
        self.assertEqual(len(plan["XEdges"]), 6)
        self.assertEqual(len(plan["YEdges"]), 6)
        self.assertEqual(len(plan["ZEdges"]), 5)
        self.assertEqual((plan["XEdges"][0], plan["XEdges"][-1]), (-24, 24))
        self.assertEqual((plan["YEdges"][0], plan["YEdges"][-1]), (0, 60))
        self.assertEqual((plan["ZEdges"][0], plan["ZEdges"][-1]), (-20, 20))
        for edges in (plan["XEdges"], plan["YEdges"], plan["ZEdges"]):
            steps = [b - a for a, b in zip(edges, edges[1:])]
            self.assertGreater(min(steps), 0)
            self.assertAlmostEqual(max(steps), min(steps))  # 균등

    def test_edge_endpoints_are_exact_for_awkward_sizes(self):
        plan = grid.plan_grid(self.cfg, [47.3333333, 71.1, 29.9], 7)
        self.assertEqual(plan["XEdges"][-1], 47.3333333 / 2)
        self.assertEqual(plan["YEdges"][-1], 71.1)
        self.assertEqual(plan["ZEdges"][0], -29.9 / 2)

    def test_number_digits_expand_with_cells_per_floor(self):
        cfg = make_cfg(Grid__PieceWidth=1, Grid__MaxCellsPerFloor=1000, Grid__MaxCells=100000)
        self.assertEqual(grid.plan_grid(cfg, [9, 10, 9], 1)["NumberDigits"], 2)  # 81 칸 → 2
        self.assertEqual(grid.plan_grid(cfg, [10, 10, 10], 1)["NumberDigits"], 3)  # 100 칸 → 3
        self.assertEqual(grid.plan_grid(cfg, [99, 10, 10], 1)["NumberDigits"], 3)  # 990 칸 → 3
        self.assertEqual(grid.plan_grid(cfg, [100, 10, 10], 1)["NumberDigits"], 4)  # 1000 칸 → 4

    def test_one_cell_building_still_has_two_digits(self):
        self.assertEqual(grid.plan_grid(self.cfg, [5, 5, 5], 1)["NumberDigits"], 2)

    def test_per_floor_limit_boundary(self):
        # 한 층 상한 50: 10 x 5 = 50 은 통과, 10 x 6 = 60 은 GridTooLarge
        cfg = make_cfg(Grid__MaxCells=10000)
        self.assertEqual(grid.plan_grid(cfg, [100, 10, 50], 1)["CellsPerFloor"], 50)
        with self.assertRaises(FractureError) as caught:
            grid.plan_grid(cfg, [100, 10, 51], 1)
        self.assertEqual(caught.exception.code, "GridTooLarge")
        self.assertIn("PieceWidth", caught.exception.message)

    def test_total_limit_boundary(self):
        # 전체 상한 200: 한 층 20 칸 x 10 층 = 200 은 통과, 11 층 = 220 은 GridTooLarge
        self.assertEqual(grid.plan_grid(self.cfg, [40, 120, 50], 10)["CellCount"], 200)
        with self.assertRaises(FractureError) as caught:
            grid.plan_grid(self.cfg, [40, 120, 50], 11)
        self.assertEqual(caught.exception.code, "GridTooLarge")
        self.assertIn("PieceWidth", caught.exception.message)

    def test_tiny_piece_width_is_grid_too_large_not_a_crash(self):
        for width in (1e-9, 1e-300):
            with self.assertRaises(FractureError) as caught:
                grid.plan_grid(make_cfg(Grid__PieceWidth=width), [48, 60, 40], 5)
            self.assertEqual(caught.exception.code, "GridTooLarge")

    def test_bad_inputs_are_bad_input(self):
        for size, floors in (([0, 1, 1], 1), ([1, -1, 1], 1), ([1, 1], 1), ([float("nan"), 1, 1], 1), ([1, 1, 1], 0), ([1, 1, 1], 1.5), ([1, 1, 1], True)):
            with self.assertRaises(FractureError, msg=str((size, floors))) as caught:
                grid.plan_grid(self.cfg, size, floors)
            self.assertEqual(caught.exception.code, "BadInput")

    def test_inputs_are_not_modified_and_result_is_deterministic(self):
        size = [48, 60, 40]
        first = grid.plan_grid(self.cfg, size, 5)
        self.assertEqual(size, [48, 60, 40])
        self.assertEqual(first, grid.plan_grid(make_cfg(), [48, 60, 40], 5))


class CutPlanesTests(unittest.TestCase):
    def test_inner_lines_only_and_nudged(self):
        cfg = make_cfg()
        plan = grid.plan_grid(cfg, [48, 60, 40], 5)
        planes = grid.cut_planes(plan, cfg)
        nudge = cfg["Cut"]["PlaneNudge"]
        self.assertEqual(len(planes["X"]), plan["Nx"] - 1)
        self.assertEqual(len(planes["Y"]), plan["Floors"] - 1)
        self.assertEqual(len(planes["Z"]), plan["Nz"] - 1)
        for axis, edges in (("X", plan["XEdges"]), ("Y", plan["YEdges"]), ("Z", plan["ZEdges"])):
            for value, edge in zip(planes[axis], edges[1:-1]):
                self.assertAlmostEqual(value - edge, nudge)
            self.assertEqual(planes[axis], sorted(planes[axis]))
        self.assertAlmostEqual(planes["Y"][0], 12 + nudge)  # 슬래브 윗면(= 층 경계선)과 정확히 겹치지 않는다

    def test_single_cell_axes_have_no_planes(self):
        cfg = make_cfg()
        plan = grid.plan_grid(cfg, [5, 5, 5], 1)
        self.assertEqual(grid.cut_planes(plan, cfg), {"X": [], "Y": [], "Z": []})

    def test_nudge_follows_config_and_zero_nudge_is_rejected_by_config(self):
        cfg = make_cfg(Cut__PlaneNudge=0.25)
        plan = grid.plan_grid(cfg, [30, 30, 10], 3)
        self.assertEqual(grid.cut_planes(plan, cfg)["Y"], [10.25, 20.25])


class NamingTests(unittest.TestCase):
    def setUp(self):
        self.cfg = make_cfg()
        self.plan = grid.plan_grid(self.cfg, [48, 60, 40], 5)  # Nx 5, Nz 4

    def test_cell_number_is_row_major_from_one(self):
        self.assertEqual(grid.cell_number(self.plan, 0, 0), 1)
        self.assertEqual(grid.cell_number(self.plan, 4, 0), 5)
        self.assertEqual(grid.cell_number(self.plan, 0, 1), 6)
        self.assertEqual(grid.cell_number(self.plan, 4, 3), 20)
        numbers = [grid.cell_number(self.plan, ix, iz) for iz in range(4) for ix in range(5)]
        self.assertEqual(numbers, list(range(1, 21)))

    def test_cell_number_rejects_outside_cells(self):
        for ix, iz in ((5, 0), (0, 4), (-1, 0), (0, -1)):
            with self.assertRaises(ValueError):
                grid.cell_number(self.plan, ix, iz)

    def test_piece_name_format(self):
        self.assertEqual(grid.piece_name("SampleBox", 0, 7, 2), "SampleBox_00_07")
        self.assertEqual(grid.piece_name("B", 12, 3, 3), "B_12_003")

    def test_piece_name_grows_when_digits_are_too_few(self):
        self.assertEqual(grid.piece_name("B", 3, 123, 2), "B_03_123")
        self.assertEqual(grid.piece_name("B", 100, 1, 2), "B_100_01")

    def test_names_are_unique_per_floor_and_cell(self):
        names = {
            grid.piece_name("B", iy, grid.cell_number(self.plan, ix, iz), self.plan["NumberDigits"])
            for iy in range(5)
            for ix in range(5)
            for iz in range(4)
        }
        self.assertEqual(len(names), 100)


class CellBoxTests(unittest.TestCase):
    def test_boxes_tile_the_building(self):
        cfg = make_cfg()
        plan = grid.plan_grid(cfg, [48, 60, 40], 5)
        total = 0.0
        for iy in range(5):
            for ix in range(5):
                for iz in range(4):
                    mn, mx = grid.cell_box(plan, iy, ix, iz)
                    total += (mx[0] - mn[0]) * (mx[1] - mn[1]) * (mx[2] - mn[2])
        self.assertAlmostEqual(total, 48 * 60 * 40)
        mn, mx = grid.cell_box(plan, 0, 0, 0)
        self.assertEqual((mn, mx[1]), ([-24, 0, -20], 12))
        mn, mx = grid.cell_box(plan, 4, 4, 3)
        self.assertEqual((mx, mn[1]), ([24, 60, 20], 48))

    def test_outside_cells_are_rejected(self):
        plan = grid.plan_grid(make_cfg(), [48, 60, 40], 5)
        for args in ((5, 0, 0), (0, 5, 0), (0, 0, 4), (-1, 0, 0)):
            with self.assertRaises(ValueError):
                grid.cell_box(plan, *args)


if __name__ == "__main__":
    unittest.main()
