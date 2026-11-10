# 건물 조각 분할 도구 사용법 (`tools/fracture`)

3D AI 로 만든 **건물 GLB 를 파괴용 조각으로 자동 분할**하는 도구입니다. Blender 를 화면 없이(헤드리스) 돌려서 건물을 층·벽 구간 격자로 자르고, 조각마다 이름·위치·지지 관계가 적힌 `manifest.json` 과 조각 FBX 를 만듭니다. 이 manifest 는 게임이 이미 쓰는 형식(`docs/MANIFEST_FORMAT.md`)과 같아서, 결과를 Studio 에서 모델로 묶어 넣으면 코드 수정 없이 플레이스홀더 건물과 바뀝니다.

원칙: **원본 모양을 고치거나 새 디테일을 만들지 않습니다.** 하는 일은 자르기와 잘린 단면 막기뿐입니다(단면에는 `Interior` 재질, 원래 텍스처·UV 는 그대로).

## 1. 준비물

- **Blender 5.3** — 이미 이 PC 에 설치돼 있습니다(`C:\Program Files\Blender Foundation\Blender 5.3\blender.exe`). 다시 설치할 필요 없습니다.
- 프로젝트 루트(`C:\roblox\ProjectKaiju`)에서 명령을 실행합니다.
- 상태 확인(아무것도 설치·변경하지 않음):
  ```
  lune run scripts/fracture check
  ```
  Blender 경로·버전, 입력 폴더의 GLB 개수(.json 이 없는 건물 목록 포함), 샘플 manifest 유무, 일반 Python 유무를 보여 줍니다.

## 2. 건물 넣기 — GLB + 같은 이름의 .json

`assets_raw/buildings/` 폴더에 두 파일을 같은 이름으로 넣습니다(자세한 예는 `assets_raw/buildings/README.md`).

```
assets_raw/buildings/CityMid_A.glb
assets_raw/buildings/CityMid_A.json     { "HeightStuds": 72, "Floors": 6 }
```

- `HeightStuds`(필수): 건물의 목표 높이(stud). 도구가 건물 전체를 **균등하게** 확대·축소해 이 높이로 맞춥니다(1 stud = 0.28 m). 범위 4~600.
- `Floors`(선택, 정수 1~60): 층 수. 없으면 `높이 ÷ 12` 를 반올림해서 정하고 리포트에 "층 수는 추정"이라고 남깁니다.
- 건물 이름 = 파일 이름. 영문·숫자·`_`·`#`·`-` 만, 56자 이하(조각 이름 뒤에 `_층_구간` 이 붙기 때문).
- **.json 이 없는 GLB 는 처리하지 않고** 결과의 "건너뜀 목록"에 올립니다(오류가 아니라 안내입니다).

## 3. 실행

| 명령 | 하는 일 |
|---|---|
| `lune run scripts/fracture run` | `assets_raw/buildings` 의 GLB 를 전부 분할 |
| `lune run scripts/fracture run --only CityMid_A,House_B` | 이름을 지정한 건물만 |
| `lune run scripts/fracture run --input 다른폴더` | 입력 폴더를 바꿔서 |
| `lune run scripts/fracture selftest` | 샘플 박스 건물 2종으로 도구 전체를 자체 시험(Blender 필요, 약 30~40초, 케이스 22개) |
| `lune run scripts/fracture selftest --update-samples` | 위 시험 + 커밋용 샘플 manifest·미리보기 PNG 갱신(도구를 바꿨을 때만) |
| `lune run scripts/fracture check` | 환경 점검(설치 안 함) |
| `lune run scripts/fracture install` | Blender 설치만(`winget`, 이미 있으면 아무것도 안 함) |

`run`/`selftest` 는 Blender 가 없으면 먼저 `winget` 으로 설치하려고 합니다(Windows 권한 확인 창이 뜰 수 있음). `winget` 이 안 되면 화면에 안내되는 대로 공식 포터블 zip 을 `%LOCALAPPDATA%\Programs\BlenderPortable\` 에 풀면 도구가 찾아 씁니다.

모든 Blender 실행에는 **시간 제한**이 있습니다(`Config.Fracture.Timeouts`: run 900초, selftest 1200초, 건물 하나 300초). 넘으면 강제 종료하고 실패로 보고합니다.

### 결과 읽는 법

건물마다 한 줄이 나옵니다.

- `[통과]` — 자체 검증 9개를 모두 통과했고 FBX·manifest 가 만들어졌습니다.
- `[실패]` — 분할은 됐지만 검증에 걸렸습니다. **FBX·manifest 는 만들지 않습니다**(불량 manifest 가 게임에 들어가지 않게). 어느 검사가 왜 실패했는지 줄 아래에 나옵니다.
- `[오류]` — 입력 문제(깨진 GLB·잘못된 .json·이름 규칙 위반·크기 초과·격자 상한 초과 등)나 처리 중 오류. 사유가 함께 나옵니다. 다른 건물은 계속 처리됩니다.
- `건너뜀` — .json 이 없는 GLB 목록.
- `입력 없음` — GLB 가 하나도 없음(정상 종료).

종료 코드: `0` 성공(건너뜀·입력 없음 포함) / `1` 실패·오류 / `2` 사용법·환경 오류(Blender 못 찾음·설치 실패).

## 4. 결과물 위치

건물마다 `tools/fracture/out/<건물명>/` (git 에 올라가지 않는 폴더):

| 파일 | 내용 |
|---|---|
| `<건물명>.fbx` | 조각마다 개별 오브젝트(이름 = manifest 조각 이름 `건물명_층_구간`). Y 위, 숫자 = stud |
| `manifest.json` | 조각 이름·경계 상자·부피·층·이웃·지지 관계 |
| `report.json` / `report.md` | 자체 검증 리포트(조각 수, 조각별·전체 삼각형, 검사 결과 등). `report.md` 가 읽기 쉬운 한국어 표 |

미리보기 PNG 는 `tools/fracture/preview/<건물명>_original.png`(원본)과 `_exploded.png`(분해도)입니다. 샘플 건물의 manifest 는 `tools/fracture/samples/` 에 커밋돼 있습니다.

### 자체 검증 9개

`ManifestValid`(게임과 같은 규칙으로 manifest 검증) · `PieceCount`(조각 수 1~4000) · `NoEmptyPieces`(빈 조각 0개) · `PieceTriangleCap`(조각당 삼각형 2000 이하) · `TriangleTarget`(감소 후 전체 삼각형이 목표 이하) · `BoundsMatch`(조각 경계 합집합이 원본과 1% 이내) · `CapsClosed`(단면이 막힘) · `VolumeConserved`(조각 부피 합 ≈ 원본 부피, 원본이 막힌 메시일 때만) · `FbxRoundTrip`(FBX 를 다시 읽어 개수·이름·치수 확인).

원본 GLB 가 원래 구멍 뚫린(열린) 메시이면 3D AI 결과에 흔한 일이라 경고(`SourceOpenEdges`)만 남기고 진행합니다. 리포트 `Warnings` 에는 이런 것도 나올 수 있습니다: `MergeFallback`(작은 조각을 합치려 했지만 단면이 이어지지 않아 칸마다 따로 둠) · `PieceDisconnected`(합친 조각이 한 덩어리가 아님) · `VolumeEstimated`(원본이 열려 있어 부피를 추정함). 이들은 실패가 아니라 알림입니다. 원본이 열려 있어 구멍이 지나간 단면을 막지 못하면 `CapsClosed` 는 실패가 아니라 경고(`SourceOpenCaps`, 열린 단면이 있는 조각 수)로 남고 건물은 그대로 진행합니다(구멍을 지나지 않는 단면은 평소처럼 막습니다). 바닥이나 한 면이 통째로 없는 원본처럼 단면이 U 자 모양의 열린 줄이 되면, 도구가 그 줄의 두 끝을 곧은 선으로 이어 닫은 뒤 채웁니다(이어 붙인 선은 원래 없던 면 자리라 열린 가장자리로 남아 `SourceOpenCaps` 로 셉니다). 속에 아무 표면도 없는 칸(단면만 남은 칸)은 빈 칸으로 빼고, 합칠 이웃이 없는 두께 0 의 납작한 조각은 manifest 에 넣을 수 없어 버리며 `ThinPieceDropped` 로 알립니다(열린 원본에서만). 원본이 막힌 메시인데 단면이 안 막히면 `CapsClosed` 는 실패입니다.

## 5. Studio 에서 손으로 하는 단계 (도구가 대신할 수 없음)

도구는 `tools/fracture/out/<건물명>/` 까지만 만듭니다. 게임에 넣으려면 Studio 에서 아래를 합니다. (Claude 에게 "이 건물 Studio 단계 도와줘"라고 해도 되지만 Studio 조작은 직접 하셔야 합니다.)

1. **FBX 임포트, 크기 1:1 확인** — Studio 의 3D 임포터(Avatar → 3D 임포터 또는 Asset Manager 의 Bulk Import)로 `<건물명>.fbx` 를 가져옵니다. 단위 변환·크기 조정 옵션이 있으면 **변환 없이 1:1** 로 둡니다. 가져온 뒤 건물 전체 높이가 `manifest.json` 의 `Size.y`(= `HeightStuds`)와 같은지 확인합니다.
2. **조각 MeshPart 이름 확인** — 가져온 파트 이름이 manifest 의 `Pieces[].Name` 과 글자까지 같아야 합니다(`건물명_층_구간`). 개수도 같아야 합니다.
3. **폴더 피벗 = 원점** — 파트들을 하나의 Model(또는 Folder)에 담고, 그 **피벗이 건물 바닥 중심**(manifest 의 원점)에 오도록 합니다. 파트 하나의 경계 상자 중심이 manifest `Center` 와 1 stud 안으로 맞는지 몇 개 확인합니다.
4. **`Manifest` StringValue 추가** — 같은 Model 안에 StringValue 를 만들고 이름을 `Manifest`, 값을 `manifest.json` 파일 내용 **전체**로 붙여 넣습니다.
5. **내보내기** — Model 이름을 건물 이름으로 하고 우클릭 → Export Selection → `ProjectKaiju/models/Buildings/<건물명>.rbxm` 로 저장합니다(`rojo serve` 중이면 `ServerStorage/Models/Buildings/<건물명>` 으로 들어갑니다).
6. **`Data/BuildingModels` 값 변경** — `src/shared/Data/BuildingModels.luau` 에서 이 모델을 쓸 건물 종류를 `{ Source = "Model", ModelName = "<건물명>" }` 로 바꿉니다(Claude 에게 요청하면 대신 고칩니다). 모델을 읽거나 검증하는 데 실패하면 게임이 경고를 내고 플레이스홀더 박스 건물로 되돌아갑니다.
7. **`Interior` 재질 확인** — 조각의 잘린 단면이 Studio 에서 어떻게 보이는지 확인합니다. Blender FBX 의 여러 재질(`Interior` + 원래 재질)이 Studio 에서 MeshPart 하나로 어떻게 읽히는지(재질이 나뉘는지, 텍스처가 하나만 쓰이는지)는 실제로 가져와 봐야 압니다. 이상하면 알려 주세요.

## 6. 설정 값 바꾸기

모든 수치는 `src/shared/Config/Fracture.luau` 한 곳에 있고 전부 임시값입니다(실제 건물로 돌려 보며 조정). 도구가 이 표를 그대로 JSON 으로 만들어 Blender 에 넘기므로 Python 쪽에는 숫자가 없습니다. 자주 만지는 값:

| 키 | 뜻 | 임시값 |
|---|---|---|
| `Grid.PieceWidth` | 벽 구간 폭(studs). 게임의 `Destruction.Grid.PieceWidth` 와 같아야 함 | 8 |
| `Piece.MaxTriangles` | 조각당 삼각형 상한(사양: 임시 2000) | 2000 |
| `Decimate.TargetTriangles` | 자르기 전 전체 삼각형 목표 | 24000 |
| `Merge.MinVolumeRatio` | 이 비율보다 작은 조각은 이웃에 합침 | 0.1 |
| `Input.DefaultFloorHeight` | .json 에 Floors 가 없을 때 층 높이(studs) | 12 |
| `Timeouts.*` | 시간 제한(초) | 위 참고 |

게임과 공유하는 값(`Manifest`, `Grid.PieceWidth`, `Support.SupportSpread`)은 게임 쪽을 바꾸면 여기도 같이 바꿔야 하고, 어긋나면 `lune run scripts/check` 의 테스트가 알려 줍니다.

## 7. 문제가 생기면

| 증상 | 확인 |
|---|---|
| "Blender 를 찾지 못했다" | `lune run scripts/fracture check`. 없으면 `install`, 그래도 안 되면 포터블 zip 안내를 따릅니다 |
| 건물이 "건너뜀" | 같은 이름의 `.json` 이 없습니다 |
| `[오류] BadJson` / `BadName` / `TooBig` | .json 내용(높이 양수·`Floors` 정수)·파일 이름 규칙·GLB 크기(200 MB 이하)를 고칩니다 |
| `[오류] GridTooLarge` | 격자 칸이 너무 많음 — `Grid.PieceWidth` 를 키우거나 건물 높이/크기를 확인합니다 |
| `[실패] PieceTriangleCap` | 조각 하나가 삼각형 상한을 못 맞춤 — 원본이 너무 촘촘함. `Decimate.TargetTriangles` 를 낮추거나 `PieceWidth` 를 줄여 조각을 작게 만듭니다 |
| `[실패] CapsClosed` | 막힌(구멍 없는) 원본인데 단면이 안 막힘 — 껍질이 서로 닫히지 않고 맞물리는 등 비정상 입력일 수 있습니다. 서로 파고든 닫힌 껍질(겹친 부품)은 껍질별로 채워 통과합니다. 열린 GLB 는 이 검사가 경고(`SourceOpenCaps`)로 낮아집니다. `report.md` 의 해당 조각을 확인합니다 |
| 결과 파일이 없다고 나옴 | Blender 가 중간에 죽었습니다. 같은 화면 위쪽의 Blender 출력(오류 줄)을 확인합니다 |
| 시간 제한 초과 | 건물이 매우 큼 — `Timeouts` 를 늘리거나 `Decimate.TargetTriangles` 를 낮춥니다 |

도구를 직접 시험하려면:
```
lune run scripts/fracture selftest                      # Blender 필요
python -I tools/fracture/core_tests/run_core_tests.py   # 순수 Python 시험(일반 Python 3.10+)
lune run tests/run fracture                             # 게이트에 들어가는 Lune 시험(Blender 불필요)
```
`lune run scripts/check` 는 Blender 없이 통과하도록 만들어져 있어 `selftest` 는 포함하지 않습니다. 대신 커밋된 샘플 manifest 를 게임의 진짜 검증 코드로 확인합니다.

## 8. 하지 않는 것 / 알려진 한계

- 실제 건물 GLB 는 아직 없어서 샘플 박스 건물(`SampleBox`, `SampleLTower`)로만 시험했습니다. 실제 GLB 가 생기면 한 번 돌려 리포트가 `Passed` 인지 확인해야 합니다.
- Studio 임포트·모델 묶기는 수동입니다(위 5번).
- 창문·문 개구부가 있는 건물의 조각 모양, 건물 하나를 GLB 여러 개로 나눠 받는 경우, 조각 LOD 는 다루지 않습니다.
- 조각 수는 13단계의 파트 예산(`MaxLivePieces`)과 비교해야 합니다. 리포트의 `Totals.PieceCount` 를 쓰세요.
- 샘플 건물은 도구 시험용 입력일 뿐 건물 디자인이 아닙니다.
