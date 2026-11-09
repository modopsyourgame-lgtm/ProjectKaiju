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
- 건물은 조각 단위로 부서집니다. 실제 건물 GLB 는 `assets_raw/buildings/` 에 넣고 `tools/fracture` 도구로 조각으로 나눕니다(9단계에서 사용법 정리).
