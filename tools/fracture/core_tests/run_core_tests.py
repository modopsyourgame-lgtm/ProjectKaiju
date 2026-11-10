"""순수 핵심 시험 실행기: python -I tools/fracture/core_tests/run_core_tests.py (일반 Python 3.10+) 또는 Blender 안(selftest 가 호출).
tools/fracture/core_tests/test_*.py 를 unittest 로 모두 돌리고 실패가 있으면 종료 코드 1. 구현 = fracture-core 패키지."""
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))  # tools/fracture (fracture_core 를 찾는다)


def run() -> int:
    suite = unittest.defaultTestLoader.discover(HERE, pattern="test_*.py", top_level_dir=HERE)
    result = unittest.TextTestRunner(verbosity=1).run(suite)
    return 0 if result.wasSuccessful() else 1


if __name__ == "__main__":
    sys.exit(run())
