# 건물 조각 manifest 형식 (9a 확정, 9b 도구가 같은 형식을 출력한다)

사양: "모든 건물과 기지 구조물은 조각 단위로 구성되고, 조각 정보는 manifest.json(조각별 이름, 경계 상자, 부피, 층 번호, 인접·지지 관계)으로 관리한다." / "플레이스홀더 건물을 박스 조각 격자로 만들되, **같은 manifest 형식으로 생성**해서 나중에 실제 모델 조각으로 그대로 교체되게 한다."
규칙의 정본은 `src/shared/Logic/BuildingManifest.luau` 머리말(검증 `validate`)이고, 이 문서는 9b 도구(`tools/fracture`)가 읽는 요약이다. 결정: `docs/DECISIONS.md` D-218·D-220. 파일 하나 = 건물(모델) 하나.

## 1. 좌표계
- 단위 studs(1 stud = 0.28 m). 원점 = **건물 바닥 중심**(발자국 중심, 높이 0). +X = 가로(w), +Y = 위, +Z = 세로(d). 회전 없음(게임이 Yaw 로 돌려 놓는다).
- 건물 경계 = x∈[-w/2, w/2], y∈[0, h], z∈[-d/2, d/2]. 9b 처리 1단계("바닥 중심을 원점으로, 위쪽 축 정렬")의 결과와 같다.

## 2. JSON 형식 (`manifest.json`)
```json
{
  "Version": 1,
  "Name": "CityMid_A",
  "Size": { "x": 40, "y": 72, "z": 40 },
  "Floors": 6,
  "FloorHeight": 12,
  "Pieces": [
    {
      "Name": "CityMid_A_00_01",
      "Center": { "x": 0, "y": 6, "z": -18 },
      "Size": { "x": 8, "y": 12, "z": 4 },
      "Volume": 384,
      "Floor": 0,
      "Neighbors": ["CityMid_A_00_02", "CityMid_A_01_01"],
      "SupportedBy": []
    }
  ]
}
```
| 필드 | 형식 | 의미 |
|---|---|---|
| `Version` | 정수 | 항상 1 |
| `Name` | 문자열 | 건물(모델) 이름. 1~64 글자, `[A-Za-z0-9_#-]`. 실제 모델 폴더 이름과 같다 |
| `Size` | {x,y,z} | 건물 전체 경계 상자 크기(w, h, d) |
| `Floors` / `FloorHeight` | 정수 ≥ 1 / 양수 | 층 수 / 평균 층 높이(참고용) |
| `Pieces` | 배열 | 순서 = 조각 번호(1부터). 1~4000개. **연속 배열**(JSON 객체·구멍 있는 표는 거부) |
| `Pieces[].Name` | 문자열 | **유일**. 권장 규칙 `<건물명>_<층 2자리>_<구간 2자리>`(코어 = `_Core`). FBX 개별 오브젝트 이름과 같아야 한다 |
| `Center`, `Size` | {x,y,z} | 조각의 로컬 경계 상자(축 정렬). Size > 0. 건물 경계 안(오차 0.5 studs) |
| `Volume` | 양수 | **실제 부피**(자르고 합친 조각은 상자보다 작다). 상자 부피 이하. 기지 구조물 HP 비율 ↔ 남은 부피 비율 계산에 쓴다 |
| `Floor` | 정수 0..Floors-1 | 층 번호. 0 = 바닥 층 |
| `Neighbors` | 이름 배열 | 맞닿은 조각(연속 배열 — JSON 객체 `{"a":"X"}` 는 거부). **대칭**(a 가 b 를 가지면 b 도 a 를 가진다), 자기 자신·중복 없음 |
| `SupportedBy` | 이름 배열(연속 배열) | 바로 아래 층에서 받쳐 주는 조각(Floor 가 더 낮은 조각만). **바닥 층(Floor 0)은 빈 배열 = 접지**, Floor ≥ 1 이면 1개 이상 |

## 3. 지지 규칙(게임이 쓰는 방식)
조각은 **접지에서 이어지는 서 있는 받침이 하나라도 있으면 선다**(OR). 조각을 떼어낸 뒤 접지(SupportedBy 가 빈 조각)에서 `SupportedBy` 역간선을 따라 도달하지 못하는 조각은 함께 무너진다. 그래서 9b 는 위층 조각의 `SupportedBy` 에 **바로 아래와 그 좌우 이웃**을 넣는 것을 권장한다(구멍 하나로 위가 전부 무너지지 않는다). `Neighbors` 는 병합·표시용이고 붕괴 판정에는 쓰지 않는다.

## 4. 실제 모델 연결(9b → 게임)
- 모델 폴더: `models/Buildings/<건물명>/`(Studio 에서 `ServerStorage.Models.Buildings.<건물명>`). 안에 **조각 파트**(MeshPart, 이름 = manifest 의 `Pieces[].Name`)와 **`Manifest`(StringValue, 값 = manifest.json 전문)** 를 둔다.
- 조각 파트 배치: 폴더(Model 이든 Folder 든)의 **피벗 = 건물 로컬 원점**이어야 하고 각 파트는 건물 로컬 위치에 놓여 있다(FBX 를 한 번에 임포트하면 상대 배치가 보존된다). 게임은 `폴더 피벗 → 파트` 상대 CFrame 에 건물의 월드 자세를 곱해 놓는다. 파트의 경계 상자 중심이 manifest `Center` 와 오차 1 stud 안이어야 한다(9b 리포트가 검사).
- 연결 지점은 **`src/shared/Data/BuildingModels.luau`** 한 곳: 종류(`CityMid` 등)를 `{ Source = "Model", ModelName = "<건물명>" }` 로 바꾸면 끝(코드 수정 없음). 읽기·검증에 실패하면 경고하고 플레이스홀더 격자로 되돌아간다.
- 실제 모델은 **크기를 계획에 맞추지 않는다**: 건물의 월드 크기 = manifest `Size`(3b 단일 프록시와 다를 수 있다 — 프록시는 조각으로 바뀌는 순간 숨겨진다).
- 9b 가 `Manifest` 를 만들 때 `Version`, 이름 규칙, 대칭, 지지 규칙을 스스로 검증해 리포트에 남긴다(같은 규칙을 `Logic/BuildingManifest.validate` 가 게임 쪽에서 다시 검사한다).

## 5. 플레이스홀더 격자(게임이 직접 생성, `BuildingManifest.generateBox`)
층마다 둘레 벽 조각 + 가운데 코어 1개(두께 `Config.Destruction.Grid.WallThickness`, 구간 폭 `PieceWidth`). 같은 형식이라 위 규칙을 그대로 따른다. 크기·층수가 같은 건물은 manifest 를 공유한다.
