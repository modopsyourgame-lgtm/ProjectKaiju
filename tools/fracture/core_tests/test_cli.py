import unittest

from fracture_core import cli
from fracture_core.errors import FractureError


class SplitArgvTests(unittest.TestCase):
    def test_takes_only_what_follows_the_first_double_dash(self):
        argv = ["blender", "-b", "-P", "x.py", "--", "--command", "run", "--", "--only"]
        self.assertEqual(cli.split_blender_argv(argv), ["--command", "run", "--", "--only"])

    def test_no_double_dash_gives_empty_list(self):
        self.assertEqual(cli.split_blender_argv(["blender", "-b"]), [])
        self.assertEqual(cli.split_blender_argv([]), [])

    def test_trailing_double_dash_gives_empty_list(self):
        self.assertEqual(cli.split_blender_argv(["blender", "--"]), [])

    def test_input_is_not_modified(self):
        argv = ["a", "--", "b"]
        cli.split_blender_argv(argv)
        self.assertEqual(argv, ["a", "--", "b"])


class ParseArgsTests(unittest.TestCase):
    BASE = ["--command", "run", "--config", "C:/c.json", "--result", "C:/r.json"]

    def test_minimum_arguments(self):
        parsed = cli.parse_args(self.BASE)
        self.assertEqual(
            parsed, {"Command": "run", "Config": "C:/c.json", "Result": "C:/r.json", "Only": None, "UpdateSamples": False}
        )

    def test_all_options(self):
        args = self.BASE + [
            "--input-dir", "I", "--out-dir", "O", "--preview-dir", "P", "--samples-dir", "S", "--work-dir", "W",
            "--only", "A, B,,A", "--update-samples",
        ]  # fmt: skip
        parsed = cli.parse_args(args)
        self.assertEqual(parsed["InputDir"], "I")
        self.assertEqual(parsed["OutDir"], "O")
        self.assertEqual(parsed["PreviewDir"], "P")
        self.assertEqual(parsed["SamplesDir"], "S")
        self.assertEqual(parsed["WorkDir"], "W")
        self.assertEqual(parsed["Only"], ["A", "B"])  # 공백 제거·빈 칸 제거·중복 제거(순서 유지)
        self.assertIs(parsed["UpdateSamples"], True)

    def test_selftest_command_and_order_independence(self):
        parsed = cli.parse_args(["--update-samples", "--result", "r", "--config", "c", "--command", "selftest"])
        self.assertEqual(parsed["Command"], "selftest")
        self.assertTrue(parsed["UpdateSamples"])

    def test_paths_with_spaces_and_dashes_are_kept(self):
        parsed = cli.parse_args(["--command", "run", "--config", "C:/Program Files/a b/-c.json", "--result", "r"])
        self.assertEqual(parsed["Config"], "C:/Program Files/a b/-c.json")

    def test_errors_are_bad_input(self):
        cases = {
            "missing command": ["--config", "c", "--result", "r"],
            "missing config": ["--command", "run", "--result", "r"],
            "missing result": ["--command", "run", "--config", "c"],
            "unknown command": ["--command", "build", "--config", "c", "--result", "r"],
            "unknown option": self.BASE + ["--bogus"],
            "stray value": self.BASE + ["oops"],
            "option without value": self.BASE + ["--only"],
            "empty value": self.BASE + ["--out-dir", ""],
            "duplicate option": self.BASE + ["--config", "d"],
            "empty only": self.BASE + ["--only", " , "],
            "empty args": [],
        }
        for label, args in cases.items():
            with self.assertRaises(FractureError, msg=label) as caught:
                cli.parse_args(args)
            self.assertEqual(caught.exception.code, "BadInput", label)

    def test_input_list_is_not_modified(self):
        args = list(self.BASE)
        cli.parse_args(args)
        self.assertEqual(args, self.BASE)


if __name__ == "__main__":
    unittest.main()
