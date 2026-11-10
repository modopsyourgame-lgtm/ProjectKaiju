"""fracture_bpy: Blender 안에서만 도는 건물 조각 분할 파이프라인(bpy·bmesh 를 쓴다). 순수 규칙(격자·병합 계획·manifest 조립·검증·리포트)은 fracture_core 에 있다.

계약: docs/stages/stage-9b.md §3.5. 모듈 구성:
  scene      장면 정리·GLB 임포트·정점 병합·정규화·삼각형 감소·좌표 변환(to_manifest / from_manifest 가 유일한 변환 지점)·시간 제한
  cutter     평면 bisect + 구멍을 보존하는 단면 막기('Interior' 재질) + 칸 통계(Contacts·OpenCapEdges)
  pieces     병합 실행(맞닿은 단면 쌍 제거 → 정점 병합)·조각 삼각형 상한·PieceIn 만들기
  exporter   FBX 내보내기·왕복 검사·manifest/리포트 파일 쓰기
  preview    원본·분해도 PNG 렌더(Preview.EngineOrder 에서 되는 첫 엔진)
  samples    시험용 샘플 건물(SampleBox·SampleLTower)을 만들어 GLB·json 으로 내보내기
  pipeline   건물 하나를 처리하는 전체 순서(process_building)와 입력 폴더 처리(run_inputs)
  selftest   selftest 명령의 시험 케이스들
이 패키지는 Blender 밖(일반 Python)에서는 import 되지 않는다(bpy 가 없다).
"""
