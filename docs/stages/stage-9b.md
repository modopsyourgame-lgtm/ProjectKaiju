# 9b단계 설계 계약 — 건물 조각 분할 도구 `tools/fracture`(Blender 헤드리스) [9단계 2/2]

구현자들이 **서로 호환되는 코드**를 쓰기 위한 계약이다. 사양 `docs/SPEC.md`(수정 금지), 구조·규약 `docs/ARCHITECTURE.md`, manifest 형식 `docs/MANIFEST_FORMAT.md`(정본 `src/shared/Logic/BuildingManifest.luau` 머리말), 이전 계약 `stage-9a.md`(§3.1·§3.10·§8), 결정 `docs/DECISIONS.md`(**D-231~D-240**, 그리고 D-218~D-230).
구현자는 자기 소유 파일(§12)만 수정한다. **게임 런타임 코드(9a 서버·클라이언트·`Logic/BuildingManifest` 등)는 수정하지 않는다** — 버그를 발견하면 보고서 '요청 사항'에 적는다. 계약과 다르게 구현해야 하면 코드를 바꾸지 말고 보고서에 적는다.
**스캐폴딩(설계자가 이미 만듦)**: `src/shared/Config/Fracture.luau`(값까지 채움) · `tools/fracture/lib/FractureCli.luau`(순수 Luau 스텁 `error("미구현")`) · `tools/fracture/fracture_core/*.py`(순수 Python 스텁 `NotImplementedError("미구현")`) · `tools/fracture/core_tests/run_core_tests.py` · `tests/unit/tools/fracture_config.spec.luau`(통과 중, 읽기 전용) · `.gitignore`(`/tools/fracture/out/`·`__pycache__/`·`*.pyc`).
이 단계에는 새 Roblox API·리모트·Names·서비스가 없다(게임 런타임 변경 0). 결과물 = 도구 + 샘플 manifest·미리보기 + 사용 안내.
**오케스트레이터 정정(구현 시작 전, 이 문단이 아래 §3.1·§7·§10·§12 의 '먼저 설치·먼저/뒤' 표현보다 우선한다)**: Blender **5.3.0 은 이미 설치돼 있다**(오케스트레이터가 `winget install --id BlenderFoundation.Blender` 로 설치했고 사용자가 Windows 권한 확인 창을 승인했다, 2026-11-10). 경로 `C:/Program Files/Blender Foundation/Blender 5.3/blender.exe`(번들 Python = 같은 폴더 아래 `5.3/python/bin/python.exe`). **어떤 패키지도 Blender 를 다시 설치하지 않는다**(winget·포터블 zip 금지). `install` 명령과 `run`/`selftest` 의 자동 설치 경로는 구현하되 이 PC 에서는 실행하지 않는다(`FractureCli.wingetArgs` 같은 순수 함수·목 실행으로만 시험). `candidatePaths` 의 첫 후보는 위 경로다. Blender 5.3 은 2026-11-10 출시된 새 버전이므로 공식 5.x 문서를 먼저 확인하고, 불확실한 API 는 설치된 Blender 에서 직접 호출해 확인한다(`blender -b --factory-startup --python-expr "..."`). 이 PC 의 일반 Python 은 3.13(`python -I`)이다. **패키지 실행 순서**: 1차 fracture-lune ∥ fracture-core(병렬) → 2차 fracture-blender(둘이 끝난 뒤 시작 — 실제 `fracture_core` 구현과 `scripts/fracture.luau` 를 쓴다) → 통합.

## 1. 범위
### 사양 문장(원문)
- "내가 3D AI로 만든 건물 GLB를 파괴용 조각으로 자동 분할하는 도구다. **Blender가 없으면 winget으로 설치하고, 헤드리스(blender -b -P)로 실행한다.**"
- "입력: assets_raw/buildings/*.glb, 그리고 같은 이름의 .json(목표 높이 studs, 층수). **json이 없으면 처리하지 말고 목록으로 보고한다.**"
- 처리 1 "임포트 → 중복 정점 병합 → 바닥 중심을 원점으로, 위쪽 축 정렬 → 목표 높이에 맞춰 스케일(1 stud = 0.28m)" · 2 "전체 삼각형을 Config 목표치까지 줄인다(실루엣 유지)" · 3 "층 높이 × 벽 구간 폭(Config) 격자로 bisect해서 조각을 만들고, 잘린 단면은 막는다. **단면에는 'Interior' 재질**을 따로 지정하고, 원래 텍스처와 UV는 유지한다" · 4 "부피가 기준 미만인 조각은 인접 조각에 합친다. **조각당 삼각형은 Config 상한(임시 2000) 이하**" · 5 "조각들을 한 FBX에 개별 오브젝트로 내보낸다(이름 규칙: 건물명_층_구간). manifest.json도 함께 출력한다."
- "**원본 모양을 고치거나 새 디테일을 추가하지 마라. 자르기와 단면 막기만 한다.**"
- "자체 검증: 건물마다 조각 수, 조각별·전체 삼각형 수, 빈 조각 0개, 조각 경계 합집합이 원본 경계와 일치(오차 1% 이내), 단면이 막혔는지 검사한 리포트를 남긴다. 원본 1장과 분해도 1장을 PNG로 렌더링해 tools/fracture/preview에 저장한다. **실제 GLB가 아직 없으므로 샘플 박스 건물로 테스트를 만들어 통과시킨다.**"
- 9a 와의 연결: "같은 manifest 형식으로 생성해서 나중에 실제 모델 조각으로 그대로 교체되게 한다" → 출력 manifest 는 `docs/MANIFEST_FORMAT.md` 와 글자 그대로 같고 `BuildingManifest.validate` 를 통과해야 한다(D-218·D-220).
### 하는 것
(1) 순수 Python 핵심 `fracture_core`(2) bpy 파이프라인 `fracture_bpy` + 진입점 `blender_main.py` (3) Lune 진입점 `scripts/fracture.luau`(Blender 찾기·설치·실행·시간 제한·요약) (4) 샘플 박스 건물 2종 생성·selftest·커밋되는 샘플 manifest·미리보기 PNG (5) 게이트 스펙(샘플 manifest → 진짜 `validate`, Config 정합) (6) 사용 안내 `docs/FRACTURE.md`·`assets_raw` 안내.
### 하지 않는 것
실제 건물 GLB 처리(아직 없음) · Studio 임포트 자동화(사용자 수동 단계는 `docs/FRACTURE.md`) · 게임 런타임 코드 수정 · Blender 필요한 시험의 게이트 편입(D-232) · 3D 디자인 추측(샘플은 시험 입력일 뿐 디자인이 아니다) · 원본에 없는 디테일·창문 추가 · 비균등 스케일.

## 2. 모듈 표
| 경로 | 종류 | 책임 | 패키지 |
|---|---|---|---|
| `src/shared/Config/Fracture.luau` | 설정(순수 데이터) | 도구의 모든 수치·이름. `scripts/fracture` 가 JSON 으로 직렬화해 Blender 에 전달 | fracture-lune(값 조정). 키 **추가**는 세 패키지 모두 허용(§4) |
| `scripts/fracture.luau` | Lune 진입점 | 명령 해석·Blender 찾기/설치·config.json 쓰기·실행·시간 제한·결과 읽기·요약·종료 코드 | fracture-lune |
| `tools/fracture/lib/FractureCli.luau` | 순수 Luau | 명령 해석·Blender 후보 경로·버전 비교·인자 만들기·결과 요약(시험 대상) | fracture-lune |
| `tools/fracture/blender_main.py` | Blender 진입 | `--` 뒤 인자 → 설정 → `pipeline`/`selftest` → 결과 JSON → 종료 코드 | fracture-blender |
| `tools/fracture/fracture_bpy/*.py` | bpy 전용 | 임포트·정리·감소·자르기·단면·병합 실행·FBX·왕복·렌더·샘플·selftest | fracture-blender |
| `tools/fracture/fracture_core/*.py` | 순수 Python | 격자·이름·병합 계획·관계·manifest 조립/검증·리포트·입력 탐색·CLI·미리보기 계산 | fracture-core |
| `tools/fracture/core_tests/test_*.py` | 순수 Python 시험 | unittest(일반 Python 과 Blender Python 양쪽) | fracture-core |
| `tests/unit/tools/fracture_{samples,cli}.spec.luau` | Lune 스펙 | 샘플 manifest 검증·`FractureCli` 시험(게이트) | fracture-lune |
| `tools/fracture/samples/*.manifest.json`, `tools/fracture/preview/Sample*_{original,exploded}.png` | 커밋 산출물 | 진짜 파이프라인이 만든 샘플 | fracture-blender |
| `docs/FRACTURE.md`, `assets_raw/buildings/README.md`, `docs/ASSET_GUIDE.md` §4 | 문서 | 사용자 안내(수동 Studio 단계 포함) | fracture-lune |

## 3. 공개 API·형식
### 3.1 Lune 진입점 `scripts/fracture.luau` / `FractureCli`
```
lune run scripts/fracture run [--only 이름[,이름…]] [--input 폴더]     # assets_raw/buildings 의 GLB 를 분할(실제 건물)
lune run scripts/fracture selftest [--update-samples]                   # 샘플 건물 생성 → 파이프라인 → 모든 시험(Blender 필요)
lune run scripts/fracture check                                          # 환경 점검(설치하지 않음): Blender 경로·버전, 입력 폴더, 샘플 존재, 순수 Python 시험 가능 여부
lune run scripts/fracture install                                        # Blender 설치만(winget → 실패 시 포터블 안내)
```
`run`/`selftest` 는 Blender 가 없으면 먼저 설치한다(`winget install --id BlenderFoundation.Blender -e --accept-package-agreements --accept-source-agreements --silent`, `Timeouts.InstallSeconds`). 실패하면 포터블 zip 을 `%LOCALAPPDATA%/Programs/BlenderPortable` 에 풀어 쓰고 **결정으로 기록**(D-239). 찾는 순서·버전 비교·인자 생성은 `FractureCli`(시그니처는 스텁 머리말 정본). 종료 코드: 0 성공(건너뜀·입력 없음 포함) / 1 실패·오류 / 2 사용법·환경 오류(Blender 못 찾음·설치 실패).
실행 절차: ① `Config.Fracture` 를 `serde.encode("json", …)` 로 `tools/fracture/out/_run/config.json` 에 쓴다(절대 경로) ② `process.create(blender, args)` + `task.delay(Timeouts.*Seconds, child:kill)` 시간 제한(stdout/stderr 는 상속해 파이프가 막히지 않게 한다) ③ 결과 JSON 읽기 → `checkResultShape` → `summarizeRun`/`summarizeSelftest` 출력.
### 3.2 Blender 명령줄·`blender_main.py`
```
blender -b --factory-startup --python-exit-code 3 -P <절대>/tools/fracture/blender_main.py -- \
  --command run|selftest --config <절대>/config.json --result <절대>/result.json \
  [--input-dir D] [--out-dir D] [--preview-dir D] [--samples-dir D] [--work-dir D] [--only a,b] [--update-samples]
```
기본값(Lune 이 항상 명시한다): `--input-dir`=`Config.Input.Directory`, `--out-dir`=`Config.Output.Directory`, `--preview-dir`=`Config.Preview.Directory`, `--samples-dir`=`Config.Samples.Directory`, `--work-dir`=`<out>/_selftest`, 결과 = `<out>/_run/run_result.json`(run)·`selftest_result.json`(selftest). 모든 경로는 절대 경로(Blender 의 현재 폴더가 다르다). 종료 코드 0 = 결과 `Ok`, 1 = 실패·오류, 처리 못 한 예외는 `--python-exit-code 3`.
`blender_main.py` 가 하는 일: `fracture_core.cli.split_blender_argv/parse_args` → `config.load_config/check_config` → `run`: `discover.discover_inputs` → 건물마다 `fracture_bpy.pipeline.process_building`(예외는 그 건물 `Error` 로 잡고 계속) / `selftest`: `fracture_bpy.selftest.run_all` → 결과 JSON 쓰기 → `sys.exit`.
### 3.3 결과·리포트 JSON(정본)
**run 결과** `run_result.json`:
```
{ "Schema": 1, "Command": "run", "BlenderVersion": "4.5.1", "Ok": true, "NoInput": false, "Elapsed": 12.3,
  "Buildings": [ { "Name": "...", "Status": "Passed|Failed|Error", "Pieces": 128, "TotalTriangles": 9400, "MaxPieceTriangles": 612,
                   "Errors": ["code: 메시지"], "Checks": [ { "Id": "ManifestValid", "Ok": true, "Detail": "..." } ], "OutDir": "<절대>/tools/fracture/out/<이름>" } ],
  "Skipped": [ { "Name": "...", "Reason": "NoJson" } ] }
```
`Ok` = 모든 Buildings 가 `Passed`(Skipped 는 영향 없음). 입력 오류(BadJson·BadName·TooBig·NotFound)는 `Buildings` 에 `Status = "Error"`(Errors 에 사유)로 넣는다. **selftest 결과** `selftest_result.json`: `{ Schema: 1, Command: "selftest", Ok, BlenderVersion, Elapsed, Cases: [ { Id, Ok, Detail } ] }`.
**건물 리포트** `out/<이름>/report.json`(`fracture_core.report` 가 조립, `report.md` 는 같은 내용의 한국어 표):
```
{ "Schema": 1, "Name": "...", "Status": "Passed", "Errors": [], "Warnings": ["SourceOpenEdges: 12", "SupportFallback: X_02_03"],
  "Source": { "File": "...glb", "Triangles": 51234, "Vertices": 30112, "MergedVertices": 211, "OpenEdges": 0, "Watertight": true, "BoundsMin": [x,y,z], "BoundsMax": [x,y,z] },   // 정규화(스케일·원점) 뒤, 감소 전
  "Input": { "HeightStuds": 72, "Floors": 6, "FloorsDerived": false },
  "Scale": { "Factor": 12.5, "MetersPerStud": 0.28, "HeightMeters": 20.16 },
  "Decimate": { "Before": 51234, "After": 23800, "Target": 24000, "Ratio": 0.4645 },
  "Grid": { "Nx": 7, "Nz": 6, "Floors": 6, "FloorHeight": 12, "PieceWidth": 8, "CellCount": 252, "EmptyCells": 140 },
  "Pieces": [ { "Name": "...", "Floor": 0, "Triangles": 312, "Volume": 340.5, "BoxVolume": 384, "Cells": 1, "OpenCapEdges": 0, "BoundsMin": [..], "BoundsMax": [..] } ],
  "Totals": { "PieceCount": 128, "Triangles": 9400, "MaxPieceTriangles": 612, "MergedPieces": 9, "Volume": 41234.5, "SourceVolume": 41500.1 },
  "Bounds": { "SourceMin": [..], "SourceMax": [..], "UnionMin": [..], "UnionMax": [..], "MaxErrorRatio": 0.0003 },
  "Checks": [ { "Id": "ManifestValid", "Ok": true, "Detail": "" }, … CHECK_IDS 9개 전부 이 순서로 ],
  "Manifest": { "Valid": true, "Errors": [] }, "Files": { "Fbx": "<이름>.fbx", "Manifest": "manifest.json" }, "Timings": { "Import": 0.4, "Cut": 3.1, … } }
```
`Status` 규칙: `Errors` 가 있으면 `Error`, 아니면 `Checks` 에 실패가 있으면 `Failed`, 아니면 `Passed`. **`Failed`/`Error` 이면 FBX·manifest 를 쓰지 않는다**(리포트만; 게임에 불량 manifest 가 들어가지 않게). 검사 ID 9개·의미는 `fracture_core/report.py` 정본. 같은 건물의 지난 FBX·manifest·리포트·미리보기 PNG 는 처리 시작 때 지운다(실패 실행 뒤에 낡은 출력이 남지 않게). 파일 지우기·리포트 쓰기의 `OSError`(Windows 파일 잠김 등)는 그 건물만 `Error` 로 기록하고 다음 건물로 계속하며(run 전체 중단 없음), 미리보기 단계의 어떤 예외든 건물 결과를 바꾸지 않고 `PreviewFailed` 경고로만 남긴다.
### 3.4 순수 Python `fracture_core`(스텁 시그니처가 정본, 반환 dict 형식은 스텁 docstring)
| 모듈 | 함수 | 요약 |
|---|---|---|
| `errors` | `FractureError(code, message)` | code ∈ BadInput·GridTooLarge·TooManyPieces·NoGeometry·Timeout·BlenderApi |
| `config` | `load_config(path)`·`check_config(cfg)` | JSON → dict, 필수 섹션·키·범위 점검 |
| `cli` | `split_blender_argv`·`parse_args` | §3.2 의 인자 |
| `discover` | `check_building_name`·`parse_input_json`·`discover_inputs` | 입력 탐색·.json 해석·건너뜀/오류 분류 |
| `geom` | `box_union`·`box_volume`·`overlap_area_xz`·`axis_error_ratio` | 상자 계산(경계 오차 = 축별 차이 / 건물 크기) |
| `grid` | `plan_grid`·`cut_planes`·`cell_number`·`piece_name`·`cell_box` | 격자·자르는 평면(+PlaneNudge)·이름 |
| `merge` | `plan_merges(cells, plan, cfg)` | 칸 통계 → 병합 그룹(결정적) |
| `support` | `build_neighbors`·`build_supported_by` | 대칭 이웃·바로 아래 층 받침 |
| `manifest` | `assemble_manifest`·`validate_manifest`·`dumps_manifest` | 조립·`BuildingManifest.validate` 의 Python 판·안정 직렬화 |
| `report` | `CHECK_IDS`·`new_report`·`add_check`·`finalize`·`render_markdown`·`new_run_result`·`summarize_building` | 리포트·결과 |
| `preview_plan` | `explode_offsets`·`camera_plan` | 분해도 이동량·카메라 |
**순수 규칙**: `bpy`·`numpy` 금지, 표준 라이브러리만, 입력 불변, 결정적(같은 입력 → 같은 출력, dict 순회 순서에 의존하지 않고 정렬). 좌표는 manifest 축 리스트. 메시 계산은 하지 않는다(칸 통계 = Blender 가 계산해 넘긴다).
### 3.5 bpy 쪽 계약(`fracture_bpy`, 내부 함수 이름은 fracture-blender 가 정하되 아래 **바깥 약속**은 지킨다)
- `process_building(spec, cfg, dirs) -> report dict`: 파이프라인 = import_glb → 중복 정점 병합(`Scale.MergeDistanceRatio`) → 정규화(XZ 경계 중심 → 원점, 최소 Y → 0, **균등 스케일**로 높이 = `HeightStuds`) → 삼각형 감소(목표 초과 시만, Decimate COLLAPSE) → `grid.plan_grid` → 층 슬래브·칸으로 bisect(평면 = `grid.cut_planes`) + 단면 막기(`Interior` 재질 슬롯 1개, 원래 재질·UV 유지) → 빈 칸 제외 → 칸 통계(`CellStat`, `merge.py` 머리말 형식) → `merge.plan_merges` → 병합 실행(맞닿은 단면 쌍 제거 → 정점 병합) → 조각 삼각형 상한(`Piece.MaxTriangles`, 재시도 `MaxDecimateRetries`) → `PieceIn` 목록(이름 = `grid.piece_name`, 조각 번호 = Primary 칸) → `support.build_*` → `manifest.assemble_manifest` → `validate_manifest` → 검사 9개 → (통과 시) FBX·manifest.json·report·미리보기 2장 → 왕복 검사.
- **좌표 변환은 한 함수** `to_manifest((bx,by,bz)) = (bx, bz, -by)`(역 `from_manifest`) — 격자 칸 인덱스·`CellStat`·`PieceIn`·manifest 는 전부 manifest 축(D-235). 자르는 평면 z = zc(manifest) ↔ Blender y = -zc.
- **단면 막기 필수 조건**: 속이 빈 단면(예: 속 빈 벽 건물의 가운데 단면 = 고리)은 **구멍을 보존한 채** 채운다(고리 → 원판 금지). selftest `cap-area-box` 가 해석해와 비교한다. 단면 면 재질 = `Interior`, 원본 면은 원래 재질·UV 그대로(새 UV 를 만들지 않는다 — 단면은 임의 UV 허용, 원본 면의 UV 는 불변).
- `CellStat.Contacts[방향]` = 그 칸 메시에서 해당 방향 칸 경계 평면(+nudge) 위에 놓인 `Interior` 면 면적 합(§merge 머리말). `OpenCapEdges` = 그 평면들 위에 놓인(`Cut.CoplanarEpsilon` 이내) 열린 가장자리(경계 에지) 수.
- 합칠 때 두 칸이 공유한 평면 위의 `Interior` 면은 양쪽 모두 지우고 정점 병합으로 다시 잇는다(합친 조각도 `OpenCapEdges = 0`). 결과 조각이 한 덩어리가 아니어도(떨어진 부분) 허용하되 경고 `PieceDisconnected: 이름`.
- 삼각화: 모든 조각은 삼각형 메시(사각형 면 금지: 삼각형 수 = 면 수가 되게 내보내기 전에 triangulate).
- **Blender 4.x/5.x 호환**: `Mesh.use_auto_smooth`·`calc_normals_split`·`Mesh.vertices[].select` 류 제거 API·고정된 EEVEE 열거 이름을 쓰지 않는다. 렌더 엔진은 `Preview.EngineOrder` 를 앞에서부터 시도(열거에 없는 이름·렌더 실패는 다음 것으로). 모든 Blender 호출은 `bpy.ops` 보다 데이터 API(`bmesh`·`bpy.data`)를 우선(헤드리스 컨텍스트 문제 회피). FBX 내보내기 인자는 `Output.Fbx`(`axis_forward`·`axis_up`·`global_scale`, `apply_unit_scale=False`, 개체 전체 `use_selection`, 메시만, 재질 포함). **파일 안 좌표 숫자 = stud**: `apply_unit_scale=False` + `FBX_SCALE_NONE` 은 숫자에 100 을 곱해 쓰므로(FBX 기본 단위 cm) 내보낼 때 `global_scale = Output.Fbx.GlobalScale / 100` 을 넘긴다(Config 의 `GlobalScale = 1` 이면 숫자 = stud). 왕복 검사는 파일의 `UnitScaleFactor` 를 상쇄해 숫자를 그대로 읽는다. **텍스처**: GLB 의 포장(packed) 이미지는 확장자·디스크 파일이 없어 `path_mode=COPY` 만으론 FBX 에 담기지 않으므로 확장자가 붙은 이름을 정해 주고 `embed_textures=True` 로 FBX 안에 넣은 뒤, 내보낸 FBX 를 파싱해 텍스처 내용이 실제로 들어 있는지 확인한다(없으면 건물 Error). 미리보기 단계의 OSError 는 `FractureError` 로 올려 `PreviewFailed` 경고로만 처리한다(D-245).
- 건물 하나 처리 시간이 `Timeouts.BuildingSeconds` 를 넘으면 단계 사이에서 `FractureError("Timeout")`.
- 입력 파일은 읽기만(해시가 바뀌지 않는다, selftest `input-untouched`).
### 3.6 출력 파일(건물마다, `Config.Output.Directory/<건물명>/`)
`<건물명>.fbx`(조각 개체들, 이름 = manifest 조각 이름, Y-up, 좌표 숫자 = stud, 개체 원점 = 건물 로컬 원점) · `manifest.json`(`dumps_manifest`) · `report.json` · `report.md`. 미리보기는 `Config.Preview.Directory/<건물명>_original.png`·`_exploded.png`(원본 = 정규화된 감소 전 메시, 분해도 = 조각마다 `explode_offsets` 이동, 같은 카메라 방향). 샘플은 `tools/fracture/samples/<이름>.manifest.json` 도 `--update-samples` 일 때 쓴다.

## 4. Config 섹션과 키(`Config/Fracture.luau`, 값은 파일이 정본)
`Manifest{Version MaxPieces MaxNameLength BoundsTolerance VolumeTolerance MaxErrors}`(= `Destruction.Manifest` 와 같은 값, 스펙 검사) · `Input{Directory MinHeightStuds MaxHeightStuds MinFloors MaxFloors DefaultFloorHeight NameReserve MaxGlbBytes}` · `Scale{MetersPerStud MergeDistanceRatio}` · `Decimate{TargetTriangles TargetTolerance MinRatio}` · `Grid{PieceWidth MaxCellsPerFloor MaxCells}` · `Cut{CapMaterialName PlaneNudge CoplanarEpsilon EmptyMinTriangles EmptyVolume ContactMinArea}` · `Merge{MinVolumeRatio MaxIterations}` · `Piece{MaxTriangles MaxDecimateRetries RetryRatioStep MinExtent}` · `Support{SupportSpread FootprintOverlapMin}` · `Checks{BoundsErrorRatio VolumeTolerance CenterTolerance FbxRoundTrip}` · `Output{Directory DecimalPlaces Fbx{AxisForward AxisUp GlobalScale}}` · `Preview{Directory Width Height Samples EngineOrder AzimuthDegrees ElevationDegrees FitMargin ExplodeRadialRatio ExplodeFloorLiftRatio}` · `Timeouts{BlenderSeconds BuildingSeconds SelftestSeconds VersionSeconds InstallSeconds}` · `Samples{Directory Box{…} LTower{…}}`.
사양 고정값: `Scale.MetersPerStud = 0.28`, `Piece.MaxTriangles = 2000`, `Checks.BoundsErrorRatio = 0.01`, `Cut.CapMaterialName = "Interior"`. 공유 값(`Manifest`·`Grid.PieceWidth`·`Support.SupportSpread`)은 게임 쪽을 바꾸면 여기도 같이 바꾼다(스펙이 어긋남을 잡는다). **키 추가 규칙**: 구현자(세 패키지)는 새 키가 필요하면 기존 섹션 표 끝에 `Edit` 로 한 줄씩 **추가**할 수 있다(이름 변경·삭제·재정렬 금지, "임시값" 주석 필수, `tests/unit/project/config.spec` 통과, 보고서에 기록). 이 파일의 소유 패키지는 fracture-lune 하나다(값 조정).
## 5. Names(Attr/Tag/Remote/Folder)
없음(게임 런타임과 무관한 도구). 새 Roblox API 없음 — `tools/check/apinames_allow.txt` 변경 없음.
## 6. 리모트 프로토콜
없음.
## 7. 수명주기/Priority
서비스·컨트롤러 없음. 도구는 명령 실행 시에만 돈다. **작업 순서(패키지)**: ① fracture-lune(Blender 설치 포함, 가장 먼저) → ② fracture-core(순수 Python, 일반 Python 으로 시험) ∥ fracture-blender(Blender 설치 뒤, core 와 병렬 시작 가능하나 **`selftest` 최종 통과는 core 가 끝난 뒤**) → ③ 통합(샘플 manifest·미리보기 커밋, 전체 게이트).
## 8. 다음 단계가 의존하는 계약
| 단계 | 계약 |
|---|---|
| 9a 게임 런타임(이미 완료) | 9b 가 만든 `manifest.json` 은 `BuildingManifest.validate`·`index` 를 통과하고 `Data/BuildingModels` 훅(`{ Source = "Model", ModelName = "<건물명>" }`)에 그대로 꽂힌다. 이름·좌표·단위·지지 규칙은 `docs/MANIFEST_FORMAT.md` 와 같다 |
| 사용자 수동 단계(`docs/FRACTURE.md`) | Studio 에서 FBX 임포트(스케일 1:1 확인) → 조각 MeshPart 이름 = manifest 이름 확인 → 폴더 피벗 = 원점 → `Manifest` StringValue(값 = manifest.json 전문) → `models/Buildings/<건물명>.rbxm` 내보내기 → `Data/BuildingModels` 값 변경 → `Interior` 재질이 Studio 에서 어떻게 나오는지 확인(§10 위험) |
| 12·13 | 해당 없음(도구는 런타임 부하 없음). 13 은 모델 조각 수·삼각형(리포트의 `Totals`)을 `MaxLivePieces` 예산과 비교할 때 이 리포트를 쓴다 |
## 9. 테스트 계획(사양 문장 → 스펙/시험)
**게이트(Lune, Blender 불필요)**: `tests/unit/tools/`
| 사양 문장 / 불변식 | 스펙 |
|---|---|
| Config 정합: 공유 값 일치·"조각당 삼각형 임시 2000"·"1 stud = 0.28m"·1%·`Interior`·범위 관계(통과 중) | `fracture_config.spec`(설계자) |
| "manifest.json … 같은 manifest 형식": 커밋된 샘플(`tools/fracture/samples/*.manifest.json`)이 2개 이상이고 각각 `BuildingManifest.validate`(cfg=`Destruction.Manifest`)·`index` 통과, 이름 = 파일 이름·`<이름>_<층2>_<구간>` 규칙·`Floor 0` 접지·조각 수 <= `MaxPieces`·조각 상자가 `Size` 안·`Σ Volume` 양수·`Volume <= 상자` · 삼각형·재질은 manifest 에 없다 · 형식을 일부러 깬 복사본(이름 중복·비대칭 이웃·떠 있는 조각)을 `validate` 가 거부한다(스펙 하네스 점검) | `fracture_samples.spec`(lune) |
| 샘플 manifest 가 게임 훅과 맞는다: `index` 로 `Support.remove` 한 칸 제거 시 위층 연쇄 붕괴가 동작(조각 하나 제거 → `collapsed` 가 `SupportedBy` 역간선과 일치) | `fracture_samples.spec`(lune) |
| `FractureCli` 순수 규칙: `parseCommand`(명령·`--only`·`--input`·`--update-samples`·오류 문구)·`parseBlenderVersion`·`compareVersions`·`candidatePaths`(순서·중복 없음·버전 높은 순)·`buildBlenderArgs`(§3.2 형식, 경로 보존)·`wingetArgs`·`summarizeRun`(통과/실패/오류/건너뜀/입력 없음·종료 코드)·`summarizeSelftest`·`checkResultShape`(필드 누락·타입 오류) | `fracture_cli.spec`(lune) |
**순수 Python(일반 Python 과 Blender 양쪽)**: `tools/fracture/core_tests/` — `test_discover`("json 이 없으면 처리하지 말고 목록으로 보고": NoJson 건너뜀·입력 없음·BadJson/BadName/TooBig/NotFound·이름순·bool 거부) · `test_grid`(층 높이×벽 구간 폭 격자: 올림 균등·`PlaneNudge`·번호·이름 자리 확장·상한 초과 `GridTooLarge`) · `test_merge`("부피 기준 미만 병합": 임계값 경계·같은 층 우선·접촉 면적 최대·삼각형 상한·고립 경고·결정성·`Primary`) · `test_support`(이웃 대칭·`ContactMinArea` 경계·`SupportedBy` 규칙 ①②③·Floor 0 빈 배열·낮은 층만·`SupportFallback`) · `test_manifest`(`assemble`·`validate_manifest` 가 `BuildingManifest.validate` 와 **같은 규칙**을 거부/통과: 각 규칙 음성 시험·반올림 후 `Volume <= 상자`·`dumps` 바이트 동일·샘플이 있으면 샘플 통과) · `test_report`(검사 ID 9개 고정 순서·`finalize` 우선순위 Error > Failed > Passed·`render_markdown`) · `test_preview_plan` · `test_cli`·`test_config`.
**Blender `selftest`(별도 명령, 구현·마무리 담당이 직접 실행)**: 케이스 ID 고정 —
| ID | 확인 |
|---|---|
| `core-tests` | Blender 의 Python 으로 `core_tests` 전부 통과 |
| `sample-box` / `sample-ltower` | 샘플을 Blender 에서 만들어 GLB·json 으로 내보내고 `assets_raw` 와 같은 구조의 임시 입력 폴더에서 파이프라인 실행: `Status = Passed`·검사 9개 전부 Ok·조각 수 >= 2·`Interior` 재질 존재·FBX 개체 수 = 조각 수 |
| `cap-area-box` | 속 빈 박스 샘플에서 한 층 평면의 단면 면적 = 해석해(고리: 바깥 − 안, 벽 두께 기준)와 1% 이내(고리가 원판으로 채워지지 않았다) |
| `coplanar-planes` | 슬래브 윗면이 층 경계선에 정확히 놓인 샘플이 퇴화 없이 처리됨(`CapsClosed`·`NoEmptyPieces` 통과) |
| `fbx-roundtrip` | 다시 임포트: 개체 수·이름 = manifest, 상자 중심·크기 오차 <= `Checks.CenterTolerance`(= 위험 ⑨ 예방) |
| `determinism` | 같은 샘플을 두 번 돌리면 `manifest.json` 이 바이트까지 같다 |
| `samples-match-committed` | 다시 만든 manifest 가 커밋본과 구조(이름·Floor·Neighbors·SupportedBy) 정확 일치, 숫자 1e-3 이내(`--update-samples` 면 이 케이스 대신 갱신) |
| `preview-files` | 샘플마다 `_original.png`·`_exploded.png` 존재, PNG 서명·크기 `Preview.Width×Height`, 두 파일이 서로 다름 |
| `input-untouched` | 입력 GLB·json 의 해시가 실행 전후 같다 |
| `neg-no-json` | `.json` 없는 GLB → `Skipped(NoJson)`, 처리·출력 없음, 종료 코드 0 |
| `neg-bad-json` | 깨진 `.json`(높이 음수·Floors 소수·문법 오류) → `Error`, 다른 건물은 계속 |
| `neg-broken-glb` | 깨진 GLB(0바이트·잘린 파일) → `Error`(`BadInput`), Blender 가 죽지 않고 다음 건물 계속 |
| `neg-triangle-cap` | `Piece.MaxTriangles` 를 샘플보다 낮게 덮어쓴 설정 → `PieceTriangleCap` 실패, `Status = Failed`, FBX·manifest 미출력 |
| `neg-grid-too-large` | `PieceWidth` 를 아주 작게 덮어쓴 설정 → `GridTooLarge` 오류 |
| `no-input` | 입력 폴더가 없거나 비었을 때 `NoInput = true`, `Ok = true` |
설정 덮어쓰기는 selftest 가 메모리에서 `cfg` 를 복사·수정해 넘긴다(Config 파일은 건드리지 않는다). 샘플 지오메트리 상세는 `Config.Fracture.Samples` 주석(속 빈 박스 + 슬래브/지붕, L 자 본체 + 탑, 슬래브 윗면이 층 경계선에 정확히 놓임).
**통합 검증**: `lune run scripts/check fix`(Blender 없이 통과) + `lune run scripts/fracture selftest`(통과) + `python -I tools/fracture/core_tests/run_core_tests.py`(일반 Python 이 있으면).
## 10. 결정·위험·미결
- 결정: **D-231~D-240**(구조 / 게이트 / Config·JSON / 입력 규약 / 좌표·FBX / 격자·자르기·병합 / manifest 조립 / 자체 검증·시험 / Blender 설치·렌더 / 설계 기록). 사양에 없어 정한 것은 모두 '사용자가 바꿀 수 있음'.
- 위험(구현에서 확인할 것): ① `bmesh.ops.bisect_plane` + 단면 채우기가 **속 빈 단면(고리)·여러 고리·원본의 비다양체/열린 메시**에서 올바른지(`triangle_fill`/`holes_fill`/`edgenet_fill` 중 구멍을 보존하는 방법 선택 — `cap-area-box` 가 잡는다) ② 병합 시 두 칸의 단면이 정확히 겹치지 않아 맞닿은 단면 쌍 제거 뒤 틈이 남는 경우(정점 병합 허용치·`CoplanarEpsilon`) ③ 원본 GLB 가 열려 있으면 부피·`VolumeConserved`·`CapsClosed` 의미가 약해짐(경고로 처리 — 구현: 열린 원본이면 `CapsClosed` 는 경고 `SourceOpenCaps` 로 낮추고, 단면 채우기(`cutter.fill_cap`)는 평면 위 열린 에지를 연결 성분(고리)별로 나눠 닫힌 고리만 묶음별로 채운다. 서로 파고든 닫힌 껍질의 단면도 껍질별로 채운다. 바닥·한 면이 없어 단면이 양 끝이 있는 열린 줄(U 자)이 되면 `_close_open_chains` 가 두 끝점을 에지로 이어 닫은 뒤 채운다(이어 붙인 에지는 열린 에지로 남아 `SourceOpenCaps` 로 센다). 열린 원본에서 표면 면이 없는 단면 전용 칸은 `is_empty_cell` 이 빈 칸으로 빼고, 합칠 이웃이 없는 두께 0 조각은 `pieces._add_piece` 가 버리며 `ThinPieceDropped` 경고를 남긴다(합친 조각의 `MergeFallback` 은 칸들의 열린 가장자리 합보다 늘었을 때만). selftest `open-source`·`overlap-shells` 가 고정한다) ④ Blender 5.x 에서 FBX·glTF 입출력·`bmesh` 호출이 바뀌었을 가능성(설치된 버전에서 selftest 로 확인, 실패하면 결정으로 기록) ⑤ 헤드리스(GPU 없음)에서 Workbench/EEVEE 렌더가 실패 → Cycles CPU 폴백 시간 ⑥ 합친 조각의 `Floor`(Primary 칸 기준)와 상자가 여러 층에 걸치는 경우 지지 규칙이 9a `Support` 에서 의도대로 동작하는지(샘플 스펙이 확인) ⑦ `winget` 이 Windows 권한 확인 창을 띄움·설치 시간 ⑧ 큰 메시(수십만 삼각형)의 감소 시간 ⑨ **Roblox Studio 가 FBX 의 다중 재질(`Interior` + 원래 재질) 개체를 MeshPart 하나로 어떻게 읽는지**(재질별 분리·텍스처 하나만 사용 가능성 — 사용자가 Studio 로 확인, `docs/FRACTURE.md`) ⑩ Studio FBX 임포트 단위·피벗(manifest `Center` 와 오차 1 stud) — 왕복 검사는 Blender 안에서만 확인.
- 미결(이번에 결정하지 않음): 실제 건물 GLB 의 품질(열린 메시·여러 오브젝트·텍스처 크기), 창문·문 개구부가 있는 건물의 조각 모양, 조각 수가 `MaxLivePieces`(12000) 예산에서 차지하는 비율 판단(13단계), Studio 자동 임포트(Open Cloud Assets API), 건물 하나에 GLB 여러 개를 합치는 입력, 조각 LOD.
## 11. 사용자 직접 확인 목록(통합 단계가 `PROGRESS.md` 에 옮긴다)
Studio 에서만: 실제 건물 FBX 를 임포트했을 때 조각 이름·피벗·크기가 manifest 와 맞는지, `Interior` 재질이 조각 단면에서 어떻게 보이는지, 조각이 부서질 때 모양(건물이 무너지는 모습). 실제 GLB 를 `assets_raw/buildings/` 에 넣고 `lune run scripts/fracture run` 했을 때 리포트가 `Passed` 인지(GLB 가 생긴 뒤).
## 12. 작업 패키지와 파일 소유권(겹침 없음)
| 패키지 | 읽을 범위 | 소유 파일 |
|---|---|---|
| **fracture-lune**(**먼저**, Blender 설치) | 이 문서 §3.1~§3.3·§4·§9, `scripts/check.luau`·`tools/map/preview.luau`(Lune 스크립트 선례)·`tools/check/lib/*`(순수 Luau 도구 선례), `tests/framework.luau`·`tests/unit/tools/*.spec`(스펙 형식), `Config/Fracture.luau`·`Config/Destruction.luau`, `Logic/BuildingManifest`·`Support`(샘플 스펙이 실제 코드를 호출), `docs/{MANIFEST_FORMAT,ASSET_GUIDE,DECISIONS}.md`, D-231~D-240 | `scripts/fracture.luau`(새), `tools/fracture/lib/FractureCli.luau`(스텁 → 구현), `src/shared/Config/Fracture.luau`(값 조정·키 추가), `tests/unit/tools/{fracture_samples,fracture_cli}.spec.luau`(새), `docs/FRACTURE.md`(새), `assets_raw/buildings/README.md`(새), `docs/ASSET_GUIDE.md`(§4 만 수정) |
| **fracture-core**(lune 뒤) | §3.2~§3.4·§9(순수 Python), 스텁 `fracture_core/*.py` 머리말·docstring(정본), `src/shared/Logic/BuildingManifest.luau`(**`validate_manifest` 가 같은 규칙으로 구현**, 규칙을 Python 으로 옮기되 `Logic` 은 수정 금지), `docs/MANIFEST_FORMAT.md`, `Config/Fracture.luau`, D-231~D-238 | `tools/fracture/fracture_core/*.py`(스텁 → 구현), `tools/fracture/core_tests/test_*.py`(새, `run_core_tests.py` 는 설계자 스캐폴딩 읽기 전용) |
| **fracture-blender**(lune 뒤, core 와 병렬 시작) | §3.2~§3.6·§9(selftest 표), `fracture_core` 스텁 시그니처(**실제 구현이 올 때까지 계약대로 호출**), Blender 공식 Python API 문서(`bmesh.ops.bisect_plane`·`triangle_fill`·`holes_fill`·`bpy.ops.export_scene.fbx`·`bpy.ops.import_scene.gltf`)를 WebFetch 로 확인(추측 금지), D-235~D-239 | `tools/fracture/blender_main.py`(새), `tools/fracture/fracture_bpy/{__init__,scene,cutter,pieces,exporter,preview,samples,pipeline,selftest}.py`(새), `tools/fracture/samples/{SampleBox,SampleLTower}.manifest.json`, `tools/fracture/preview/{SampleBox,SampleLTower}_{original,exploded}.png` |
`Names.luau`·`Config/*` 는 §4 규칙(키 추가만 허용). `.gitignore`·`docs/DECISIONS.md` D-231~D-240 은 설계자 소유(구현 결정은 보고서 요청 사항으로 → 통합 단계가 D-241 부터 기록). 일반 Python 이 없는 환경이면 `core_tests` 는 Blender Python 으로(`blender -b -P tools/fracture/core_tests/run_core_tests.py`) 돌린다. 게이트(stylua·selene)는 Luau 에만 적용된다(Python 은 포맷터 없음: PEP8 공백 4칸·줄 길이는 자유).

## 결과 (마무리 단계)
### 최종 검증
- 전체 게이트 `lune run scripts/check fix` 통과(stylua-fix·stylua·selene·tests·requires·apinames·build 7단계, 약 150초). Lune 테스트 **8706개 통과·실패 0, 스펙 346개**(`lune run tests/run`, 약 140초). 이 중 9b 스펙 4개(`fracture_config`·`fracture_samples`·`fracture_cli` + 설계자 `fracture_config`)는 72개 시험.
- 순수 Python `python -I tools/fracture/core_tests/run_core_tests.py` **197개 통과(1 건너뜀)**.
- Blender 5.3.0 헤드리스 `lune run scripts/fracture selftest` **22/22 통과**(약 20초): 계약 §9 의 16개(`core-tests` 포함: Blender Python 으로 순수 시험 재실행) + 구현에서 추가한 `decimate-heavy` + 리뷰에서 추가한 `fbx-units`·`fbx-texture`·`preview-oserror`·`open-source`·`overlap-shells`. 다시 만든 샘플 manifest 2개는 커밋본과 구조 정확 일치·숫자 1e-3 이내, 입력 GLB·json 해시 불변.
- Blender 는 오케스트레이터가 `winget install --id BlenderFoundation.Blender` 로 설치했다(2026-11-10, 사용자가 Windows 권한 확인 창 승인). 버전 5.3.0, 경로 `C:/Program Files/Blender Foundation/Blender 5.3/blender.exe`. 이 단계에서 `install` 명령과 자동 설치 경로는 구현만 했고 이 PC 에서 실행하지 않았다(`FractureCli.wingetArgs` 는 순수 함수 시험).

### 실제 구현된 공개 API(요약)
- **명령**(`lune run scripts/fracture <명령>`): `run [--only 이름[,이름…]] [--input 폴더]`(실제 건물 GLB 분할) · `selftest [--update-samples]`(샘플 생성→파이프라인→22개 시험, 커밋 샘플 갱신) · `check`(환경 점검, 설치 안 함) · `install`(Blender 설치만). 종료 코드 0 성공(건너뜀·입력 없음 포함) / 1 실패·오류 / 2 사용법·환경 오류. Lune 이 `Config.Fracture` 를 `tools/fracture/out/_run/config.json` 으로 직렬화해 Blender 에 넘기고, 시간 제한(`Config.Fracture.Timeouts`)을 `task.delay` 로 건다.
- **순수 Luau** `tools/fracture/lib/FractureCli.luau`: `parseCommand`·`parseBlenderVersion`·`compareVersions`·`candidatePaths`·`buildBlenderArgs`·`wingetArgs`·`summarizeRun`·`summarizeSelftest`·`checkResultShape`.
- **순수 Python** `tools/fracture/fracture_core/`: `errors`·`config`·`cli`·`discover`·`geom`·`grid`·`merge`·`support`·`manifest`·`report`·`preview_plan`(계약 §3.4 시그니처 + 추가 공개 함수는 D-242).
- **bpy** `tools/fracture/fracture_bpy/` + `blender_main.py`: `pipeline.process_building`(임포트 → 정점 병합 → 정규화 → 감소 → 층×구간 bisect·단면 막기('Interior') → 병합 → 삼각형 상한 → 관계·manifest → 검사 9개 → FBX·manifest·리포트·PNG 2장 → 왕복 검사), `selftest.run_all`, 샘플 박스·L자 탑 생성.
- **출력**(`tools/fracture/out/<건물>/`, 커밋 안 함): `<건물>.fbx`(조각 개체, 이름 = manifest 조각 이름, 좌표 숫자 = stud) · `manifest.json` · `report.json` · `report.md`; 미리보기 `tools/fracture/preview/<건물>_{original,exploded}.png`. `Failed`/`Error` 건물은 리포트만 남기고 FBX·manifest 는 쓰지 않는다.
- **커밋 산출물**: `tools/fracture/samples/{SampleBox,SampleLTower}.manifest.json`(진짜 파이프라인 산출, 각각 150조각·136조각)·`tools/fracture/preview/Sample*_{original,exploded}.png` 4장(960x720). 게이트 스펙 `fracture_samples.spec` 가 이 manifest 를 진짜 `BuildingManifest.validate`·`index`·`Support` 에 통과시킨다.

### 알려진 한계
- 실제 건물 GLB 로는 아직 돌려 보지 않았다(GLB 없음). 샘플은 시험 입력이지 디자인이 아니다. 실제 GLB 의 품질(열린 메시·여러 오브젝트·큰 텍스처·창문 개구부 모양)은 미지수다. 열린 원본은 경고(`SourceOpenEdges`·`SourceOpenCaps`)로 처리한다.
- FBX 의 `UnitScaleFactor` 는 1(cm)이고 파일 안 좌표 숫자는 stud 다(D-245). Studio 가 이를 1:1 stud 로 읽는지·MeshPart 피벗이 manifest `Center` 와 맞는지는 Blender 왕복 검사로는 확인되지 않는다(위험 ⑨⑩).
- Studio 가 다중 재질(`Interior` + 원래 재질) 개체를 어떻게 읽는지(재질별 분리·텍스처 하나만 사용) 미확인(위험 ⑨).
- Blender 필요 시험(selftest 22개)은 게이트에 들어 있지 않다(D-232). 도구를 고치면 `lune run scripts/fracture selftest` 를 직접 돌려야 한다.
- 게이트의 Luau 스펙은 샘플 manifest 형식·Config 정합·`FractureCli` 순수 규칙만 본다. 한 건물에 GLB 여러 개를 합치는 입력, 조각 LOD, Studio 자동 임포트는 없다.
- 9a 보류(조각 최대 변 <= `MaxPieceSize` 확인)와 관련해, 실제 건물 조각 크기는 `PieceWidth` 격자로 제한되지만 병합된 조각은 더 커질 수 있다(서버 쪽 상한 적용이 있다).

### 다음 단계(10단계 이후)에 주는 인수인계
- 게임 런타임 코드 변경은 없다(9a 와 같은 manifest 형식). 실제 건물이 생기면 `assets_raw/buildings/<이름>.glb` + `<이름>.json`(`{ "HeightStuds": 숫자, "Floors": 정수(선택) }`)을 넣고 `lune run scripts/fracture run` → 리포트 `Passed` 확인 → `docs/FRACTURE.md` 의 Studio 수동 단계(FBX 임포트 → `Manifest` StringValue → `models/Buildings/<이름>.rbxm` → `Data/BuildingModels` 값 변경)를 따른다.
- 13단계는 리포트 `Totals`(조각 수·삼각형)를 `MaxLivePieces` 예산과 비교할 때 쓴다.
- 10단계는 이 도구와 무관하다. 다음은 민간인 파밍·해금·건설·경보 장치·민간 차량·차량 개조 5종이다.
