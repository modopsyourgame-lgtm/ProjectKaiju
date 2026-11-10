"""미리보기 계산 시험(분해도 이동량·카메라)."""
import copy
import math
import unittest

from fracture_core import preview_plan

from test_config import make_cfg


def tiny_manifest():
    def piece(name, cx, cy, cz, floor):
        return {"Name": name, "Center": {"x": cx, "y": cy, "z": cz}, "Size": {"x": 10, "y": 10, "z": 10}, "Volume": 1000, "Floor": floor, "Neighbors": [], "SupportedBy": []}

    return {
        "Version": 1,
        "Name": "T",
        "Size": {"x": 40, "y": 30, "z": 20},
        "Floors": 3,
        "FloorHeight": 10,
        "Pieces": [piece("T_00_01", -15, 5, 5, 0), piece("T_01_01", 5, 15, -5, 1), piece("T_02_01", 0, 25, 0, 2)],
    }


class ExplodeOffsetsTests(unittest.TestCase):
    def setUp(self):
        self.cfg = make_cfg()  # 수평 비율 0.5, 층 띄움 비율 0.25

    def test_radial_plus_floor_lift(self):
        offsets = preview_plan.explode_offsets(tiny_manifest(), self.cfg)
        self.assertEqual(offsets["T_00_01"], [-7.5, 0.0, 2.5])  # 수평 = 중심 × 0.5, Floor 0 은 띄우지 않는다
        self.assertEqual(offsets["T_01_01"], [2.5, 2.5, -2.5])  # 수직 = 1 × 10 × 0.25
        self.assertEqual(offsets["T_02_01"], [0.0, 5.0, 0.0])  # 중심축 위의 조각은 수평 이동 없음

    def test_every_piece_has_an_offset_and_vertical_is_never_negative(self):
        offsets = preview_plan.explode_offsets(tiny_manifest(), self.cfg)
        self.assertEqual(sorted(offsets), ["T_00_01", "T_01_01", "T_02_01"])
        self.assertTrue(all(dy >= 0 for _, dy, _ in offsets.values()))

    def test_ratios_follow_config_and_zero_means_no_movement(self):
        offsets = preview_plan.explode_offsets(tiny_manifest(), make_cfg(Preview__ExplodeRadialRatio=0, Preview__ExplodeFloorLiftRatio=0))
        self.assertTrue(all(v == [0.0, 0.0, 0.0] for v in offsets.values()))
        offsets = preview_plan.explode_offsets(tiny_manifest(), make_cfg(Preview__ExplodeRadialRatio=1, Preview__ExplodeFloorLiftRatio=1))
        self.assertEqual(offsets["T_01_01"], [5.0, 10.0, -5.0])

    def test_no_negative_zero(self):
        offsets = preview_plan.explode_offsets(tiny_manifest(), make_cfg(Preview__ExplodeRadialRatio=0.5))
        self.assertEqual(repr(offsets["T_02_01"]), "[0.0, 5.0, 0.0]")

    def test_deterministic_and_input_untouched(self):
        data = tiny_manifest()
        snapshot = copy.deepcopy(data)
        first = preview_plan.explode_offsets(data, self.cfg)
        self.assertEqual(data, snapshot)
        self.assertEqual(first, preview_plan.explode_offsets(tiny_manifest(), self.cfg))


class CameraPlanTests(unittest.TestCase):
    def setUp(self):
        self.cfg = make_cfg()  # 800 x 600, 방위각 30, 고도 20, 여유 1.2

    def test_target_is_the_center_of_the_included_bounds(self):
        plan = preview_plan.camera_plan([40, 30, 20], [0, 0, 0], self.cfg)
        self.assertEqual(plan["Target"], [0.0, 15.0, 0.0])
        plan = preview_plan.camera_plan([40, 30, 20], [4, 10, 6], self.cfg)
        self.assertEqual(plan["Target"], [0.0, 20.0, 0.0])  # y 는 0..h+ey

    def test_angles_are_passed_through_in_degrees(self):
        plan = preview_plan.camera_plan([40, 30, 20], [0, 0, 0], self.cfg)
        self.assertEqual((plan["Azimuth"], plan["Elevation"]), (30.0, 20.0))
        plan = preview_plan.camera_plan([40, 30, 20], [0, 0, 0], make_cfg(Preview__AzimuthDegrees=-45, Preview__ElevationDegrees=5))
        self.assertEqual((plan["Azimuth"], plan["Elevation"]), (-45.0, 5.0))

    def test_direction_is_a_unit_vector_looking_down_from_above(self):
        plan = preview_plan.camera_plan([40, 30, 20], [0, 0, 0], self.cfg)
        self.assertAlmostEqual(math.sqrt(sum(v * v for v in plan["Direction"])), 1.0)
        self.assertGreater(plan["Direction"][1], 0)
        self.assertAlmostEqual(math.degrees(math.asin(plan["Direction"][1])), 20.0)
        zero_az = preview_plan.camera_plan([40, 30, 20], [0, 0, 0], make_cfg(Preview__AzimuthDegrees=0))
        self.assertAlmostEqual(zero_az["Direction"][0], 0.0)
        self.assertLess(zero_az["Direction"][2], 0)  # 방위각 0 = -z 쪽에서 본다
        east = preview_plan.camera_plan([40, 30, 20], [0, 0, 0], make_cfg(Preview__AzimuthDegrees=90, Preview__ElevationDegrees=0))
        self.assertAlmostEqual(east["Direction"][0], 1.0)

    def test_position_is_target_plus_direction_times_distance(self):
        plan = preview_plan.camera_plan([40, 30, 20], [0, 0, 0], self.cfg)
        for axis in range(3):
            self.assertAlmostEqual(plan["Position"][axis], plan["Target"][axis] + plan["Direction"][axis] * plan["Distance"])

    def test_the_bounding_sphere_fits_in_the_view_with_the_margin(self):
        for size, extent in (([40, 30, 20], [0, 0, 0]), ([40, 30, 20], [6, 9, 3]), ([10, 100, 10], [0, 0, 0])):
            plan = preview_plan.camera_plan(size, extent, self.cfg)
            half_short = math.atan(math.tan(math.radians(plan["FieldOfView"]) / 2) * 600 / 800)  # 세로가 짧은 쪽
            self.assertAlmostEqual(plan["Radius"] * 1.2, plan["Distance"] * math.sin(half_short))
            self.assertGreater(plan["Distance"], plan["Radius"])  # 카메라는 경계 밖에 있다

    def test_exploded_extent_pulls_the_camera_back_and_original_is_tighter(self):
        original = preview_plan.camera_plan([40, 30, 20], [0, 0, 0], self.cfg)
        exploded = preview_plan.camera_plan([40, 30, 20], [10, 15, 5], self.cfg)
        self.assertGreater(exploded["Distance"], original["Distance"])
        self.assertEqual((exploded["Azimuth"], exploded["Elevation"]), (original["Azimuth"], original["Elevation"]))  # 같은 방향
        self.assertEqual(exploded["Direction"], original["Direction"])

    def test_margin_and_aspect_follow_config(self):
        base = preview_plan.camera_plan([40, 30, 20], [0, 0, 0], self.cfg)["Distance"]
        wider = preview_plan.camera_plan([40, 30, 20], [0, 0, 0], make_cfg(Preview__FitMargin=2.4))["Distance"]
        self.assertAlmostEqual(wider, base * 2)
        square = preview_plan.camera_plan([40, 30, 20], [0, 0, 0], make_cfg(Preview__Width=600, Preview__Height=600))["Distance"]
        self.assertLess(square, base)  # 정사각형이면 짧은 쪽 화각이 커져 가까이 올 수 있다
        tall = preview_plan.camera_plan([40, 30, 20], [0, 0, 0], make_cfg(Preview__Width=600, Preview__Height=800))["Distance"]
        self.assertAlmostEqual(tall, base)  # 가로·세로를 바꿔도 같다(짧은 쪽 / 긴 쪽 비율만 쓴다)

    def test_negative_extent_is_treated_as_its_magnitude_and_inputs_untouched(self):
        size, extent = [40, 30, 20], [-4, -10, -6]
        plan = preview_plan.camera_plan(size, extent, self.cfg)
        self.assertEqual(plan, preview_plan.camera_plan([40, 30, 20], [4, 10, 6], self.cfg))
        self.assertEqual((size, extent), ([40, 30, 20], [-4, -10, -6]))


if __name__ == "__main__":
    unittest.main()
