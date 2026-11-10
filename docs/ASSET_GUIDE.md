# 실제 3D 모델로 교체하는 방법

지금 게임의 모든 물체는 **회색 박스/원기둥 + 이름표**(플레이스홀더)입니다. Meshy 같은 3D 전용 AI로 만든 실제 모델은 게임 코드를 고치지 않고 아래 방법으로 바꿀 수 있습니다.

## 1. 어떤 모델이 필요한지 찾기
- 모든 모델은 **에셋 ID**(예: `Vehicle_Tank`, `Bio_Land_T1`)로 구분됩니다.
- 목록과 대략적인 크기·필수 부품은 `src/shared/Assets/*.luau` 에 있습니다(플레이 중 이름표에도 ID가 표시됩니다).

## 2. 모델 준비 (Roblox Studio)
1. 3D AI에서 만든 파일(FBX/GLB)을 Studio 로 임포트합니다(Avatar → 3D 임포터).
2. 여러 조각이면 하나의 **Model** 로 묶고, 이름을 **에셋 ID와 똑같이** 바꿉니다.
3. 가장 큰 본체 파트의 이름을 `Body` 로 하고 모델의 PrimaryPart 로 지정합니다.
4. 에셋 표의 `Parts` 에 적힌 **이름과 종류가 같은 하위 파트**(좌석 Seat/VehicleSeat, 부착점 Attachment 등)를 만들어 둡니다. 게임 로직이 이 이름으로 찾습니다.
5. 크기는 에셋 표의 `Size` 를 참고하되, 필요하면 표의 숫자를 조정해도 됩니다(Claude 에게 요청).

## 3. 게임에 넣기
- Studio 에서 모델을 우클릭 → **Export Selection...** → `ProjectKaiju/models/<에셋ID>.rbxm` 로 저장합니다.
- `rojo serve` 로 동기화 중이면 자동으로 `ServerStorage/Models` 에 들어가고, 같은 이름의 플레이스홀더 대신 사용됩니다.
- 되돌리려면 그 `.rbxm` 파일을 지우면 됩니다.

## 4. 건물
건물은 조각 단위로 부서집니다. 지금은 회색 박스 조각 격자(플레이스홀더)이고, 3D AI 로 만든 실제 건물은 **분할 도구**로 조각으로 나눠 같은 형식으로 교체합니다. 도구 사용법 전체는 `docs/FRACTURE.md`, 조각 목록(manifest) 형식은 `docs/MANIFEST_FORMAT.md` 입니다.

1. **원본 넣기** — 건물 GLB 와 **같은 이름의 `.json`**(`{ "HeightStuds": 72, "Floors": 6 }`)을 `assets_raw/buildings/` 에 넣습니다. `.json` 이 없으면 처리하지 않고 목록으로 알려 줍니다(예시는 `assets_raw/buildings/README.md`).
2. **분할 실행** — 프로젝트 루트에서 `lune run scripts/fracture run`(Blender 5.3 이 설치돼 있습니다. 상태 확인은 `lune run scripts/fracture check`). 건물마다 `tools/fracture/out/<건물명>/` 에 조각 FBX·`manifest.json`·검증 리포트가 생기고, 원본·분해도 미리보기 PNG 는 `tools/fracture/preview/` 에 생깁니다. 리포트가 `Passed` 여야 합니다.
3. **Studio 에서 모델로 묶기(손으로)** — FBX 를 임포트(크기 1:1 확인) → 조각 파트 이름이 manifest 와 같은지 확인 → 폴더 피벗을 건물 바닥 중심으로 → `Manifest` StringValue 에 `manifest.json` 전문을 붙여 넣기 → **Export Selection** 으로 `ProjectKaiju/models/Buildings/<건물명>.rbxm` 저장 → 조각 단면 재질(`Interior`)이 Studio 에서 어떻게 보이는지 확인. 단계별 설명은 `docs/FRACTURE.md` 5번.
4. **게임에 연결** — `src/shared/Data/BuildingModels.luau` 에서 해당 건물 종류를 `{ Source = "Model", ModelName = "<건물명>" }` 로 바꿉니다(코드 수정 없이 값만, Claude 에게 요청하면 됩니다). 모델이 없거나 검증에 실패하면 게임이 경고를 내고 플레이스홀더로 되돌아갑니다.
5. **되돌리기** — `models/Buildings/<건물명>.rbxm` 을 지우고 `BuildingModels` 값을 `{ Source = "Generated" }` 로 되돌립니다.
