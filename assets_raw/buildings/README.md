# assets_raw/buildings — 건물 원본(GLB) 넣는 곳

3D AI 로 만든 건물 GLB 를 여기에 넣고 `lune run scripts/fracture run` 하면 파괴용 조각으로 나뉩니다. 전체 사용법은 `docs/FRACTURE.md`.

## 파일 규칙

건물 하나 = **같은 이름의 파일 두 개**:

```
assets_raw/buildings/CityMid_A.glb      ← 3D 모델
assets_raw/buildings/CityMid_A.json     ← 목표 높이·층수
```

`CityMid_A.json` 예시(층수까지 지정):

```json
{ "HeightStuds": 72, "Floors": 6 }
```

층수를 생략한 예시(도구가 `높이 ÷ 12` 를 반올림해 6층으로 추정하고 리포트에 "추정"이라고 남김):

```json
{ "HeightStuds": 72 }
```

| 필드 | 필수 | 뜻 |
|---|---|---|
| `HeightStuds` | 필수 | 목표 높이(stud, 1 stud = 0.28 m). 숫자, 4 ~ 600. 건물 전체를 균등하게 이 높이로 맞춤 |
| `Floors` | 선택 | 층 수. 정수, 1 ~ 60 |

- 건물 이름 = 파일 이름(확장자 제외). 영문·숫자·`_`·`#`·`-` 만, 56자 이하.
- **`.json` 이 없는 GLB 는 처리하지 않고** 실행 결과의 "건너뜀 목록"에 나옵니다.
- GLB 는 200 MB 이하. 도구는 이 폴더의 파일을 **읽기만** 합니다(수정·삭제하지 않음).
- 이 폴더가 비어 있으면 실행해도 "입력 없음"으로 정상 종료합니다.

## 결과는 어디에?

`tools/fracture/out/<건물명>/` 에 `<건물명>.fbx`, `manifest.json`, `report.json`, `report.md` 가 생기고, 미리보기 PNG 는 `tools/fracture/preview/` 에 생깁니다. 이후 Studio 에서 하는 단계는 `docs/FRACTURE.md` 5번을 보세요.
