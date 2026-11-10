"""fracture_core: 건물 조각 분할 도구의 순수 Python 핵심(bpy 를 import 하지 않는다, 표준 라이브러리만, Python 3.10+ 호환).

계약: docs/stages/stage-9b.md §3.2. 이 패키지는 Blender 안(bpy 파이프라인이 import)에서도, 일반 Python(`python -I tools/fracture/core_tests/run_core_tests.py`)에서도 돌아야 한다.
좌표는 전부 **manifest 축**(x 가로, y 위, z 세로, 건물 바닥 중심 원점, 단위 stud)의 [x, y, z] 리스트다. Blender 축(Z 위)과의 변환은 fracture_bpy 한 곳(to_manifest)에서만 한다.
"""
