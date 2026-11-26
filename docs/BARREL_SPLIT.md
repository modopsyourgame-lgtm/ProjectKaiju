# 포탑·포신이 한 메시로 붙은 부품 나누기 (D-389)

BTR-80(`Eq_Apc_09`)과 LAV-25(`Eq_Apc_11`, 같은 외형을 쓰는 Stryker `Eq_Apc_12` 포함)는 포탑 메시 하나에 포신이 붙어 있어서 F8 포탑 지정에서 둘이 같이 칠해진다.
이 두 모델은 Meshy 가 아니라 Roblox 에 올라간 기존 메시(`rbxassetid://…`)라서 **원본 파일(GLB·OBJ·툴박스 원본)이 저장소에 없다**(`assets_raw/` 전체 검색). 그래서 Studio 에서 OBJ 로 내려받아 자른다.

| 장비 | 외형 모델 | 합쳐진 부품(`EquipmentPartId`) | 부품 크기 | 같은 외형을 쓰는 장비 |
| --- | --- | --- | --- | --- |
| BTR-80 `Eq_Apc_09` | `Eq_Apc_09` | `p006` (MeshPart) | 3.69 × 1.47 × 5.60 | 없음 |
| LAV-25 `Eq_Apc_11` | `Eq_Apc_11` | `p002` (MeshPart) | 4.98 × 2.48 × 12.08 | Stryker `Eq_Apc_12` |

두 모델 모두 방향 보정 Yaw 180(부품 좌표에서 차량 앞은 +Z)이다. 포탑 부품의 회전은 0 이다.

## A. 사람이 할 일 (Studio, 약 5분)

1. Studio 에서 이 프로젝트를 연다(Rojo 로 접속). Explorer 에서 `ReplicatedStorage › EquipmentVisuals › Apc › Eq_Apc_09` 를 펼친다.
2. 안의 MeshPart 중 **Properties 맨 아래 Attributes 의 `EquipmentPartId` 가 `p006`** 인 것을 찾는다(Size 가 3.69, 1.47, 5.60 인 것).
3. 그 부품을 **Ctrl+C / Ctrl+V 로 복사**해 `Workspace` 에 붙이고, 복사본의 **Position 을 0, 0, 0, Orientation 을 0, 0, 0** 으로 바꾼다(원본은 건드리지 않는다).
4. 복사본만 선택하고 우클릭 → **Export Selection…** → 형식 **OBJ** → 파일 이름 `Eq_Apc_09_p006.obj`, 저장 위치 `D:\roblox\ProjectKaiju\assets_raw\meshy\obj\` (폴더가 없으면 만든다).
5. 같은 방식으로 `Eq_Apc_11` 의 `p002`(Size 4.98, 2.48, 12.08)를 `Eq_Apc_11_p002.obj` 로 저장한다.
6. Claude 에게 "OBJ 받았어"라고 알린다. (Studio 의 복사본은 저장하지 말고 지워도 된다.)

## B. Claude 가 하는 일 (OBJ 를 받은 뒤)

```powershell
lune run scripts/split_barrel
```

- 각 OBJ 의 크기가 부품 크기와 같은지 확인한다(다르면 회전·배율이 달라진 것이므로 자르지 않고 이유를 보고).
- `prepare_meshy.barrel_remnant` 로 포탑 면 묶음 안에서 **앞으로 길게 튀어나온 가는 부분**을 포탑 앞면 위치에서 잘라 `Barrel`, 나머지를 `Turret` 으로 나눈다(자르기만, 정점·면 새로 만들지 않음).
  경계가 흐리면 자르지 않고 `애매` 로 보고한다.
- 결과: `assets_raw/meshy/reupload/<모델>_<부품>.glb`(Turret·Barrel 두 메시가 든 GLB 하나)와 `split_report.json`(조각별 삼각형 수·크기·위치, 자른 결과).

## C. 다시 업로드하고 등록 (사람 + Claude)

1. Studio 의 3D Importer(또는 Asset Manager → Bulk Import)로 `assets_raw/meshy/reupload/` 의 GLB 를 올린다(계정 권한 필요). 가져온 모델 이름을 파일 이름 그대로(`Eq_Apc_09_p006`, `Eq_Apc_11_p002`) 둔다.
2. 가져온 모델 두 개를 `Workspace` 에 두고 `build/BarrelSplitImport.rbxl` 로 저장한 뒤 Claude 에게 "등록해"라고 알린다.
3. Claude:

```powershell
lune run scripts/split_barrel --register build/BarrelSplitImport.rbxl --dry-run   # 먼저 확인(저장 안 함)
lune run scripts/split_barrel --register build/BarrelSplitImport.rbxl
lune run scripts/check
```

   원래 부품은 `Turret_1`(같은 부품 ID 유지), 포신은 `Barrel_1`(새 부품 ID = 가장 큰 번호 + 1)이 된다. 색·재질·표면 속성은 원래 부품에서 그대로 온다. 올린 메시 크기가 보고의 조각 크기와 다르면 등록하지 않는다.
4. 사람: F8 → 포탑 지정에서 `Turret_1`(파랑)·`Barrel_1`(빨강)을 지정하고 저장한다. 지정 로그는 Claude 가 반영한다(`collectCalibration --apply`).

## 확인할 것 / 알려진 가정

- Studio 3D Importer 가 GLB 를 `Config.EquipmentMeshyPreparation.StudioYaw`(180°)만큼 돌려 가져온다는 기존 Meshy 규칙을 그대로 쓴다. 등록 뒤 F8 미리보기에서 포탑·포신이 원래 자리에 보이는지 눈으로 확인한다. 뒤집혀 있으면 `StudioYaw` 를 0 으로 바꿔 다시 등록한다.
- 합쳐진 부품이 하나뿐이고 포신이 앞(부품 좌표 +Z)으로 곧게 뻗은 모델만 자동으로 자른다. 포신이 비스듬하거나 경계가 흐리면 자르지 않는다.
- 다른 차량의 같은 문제는 `lune run tools/vehicle/auditModels` 3절("포탑·포신 한 메시 의심")이 목록으로 낸다. 메시 안쪽은 offline 으로 읽을 수 없어 경계 상자로만 판정한 '의심'이다.

## D. 발사 차량(Eq_Launcher_01·02)의 발사관 분리 — 원본 GLB 로 (OBJ 내보내기 없음)

BM-13(`Eq_Launcher_01`)·BM-21(`Eq_Launcher_02`)은 외형이 통짜 메시 1개(`p001`)라 F8 에서 발사관만 지정할 수 없다. 이 둘은 `assets_raw/meshy/prepared/<ID>.glb` 원본이 있어 Studio 에서 내려받을 필요가 없다.

1. **자르기(Claude)**: `lune run scripts/split_barrel --launcher` — 준비 GLB 에서 발사관 구역(`Config.EquipmentMeshyPreparation.LauncherSplit`: 앞뒤 비율 f ≤ FMax 이고 높이 비율 h ≥ H0 + Slope·f 인 경사 평면 위)의 면을 `Launcher`, 나머지를 `Body` 로 나눈다. 자르기만 하고 정점·면은 새로 만들지 않는다. 발사관 면 비율·경계를 가로지르는 면 비율이 허용(`LauncherSplitLimits`) 밖이면 자르지 않고 '애매'로 보고한다. 결과: `assets_raw/meshy/reupload/Eq_Launcher_01.glb`, `Eq_Launcher_02.glb`(Body·Launcher 두 메시)와 `launcher_report.json`.
   - 자체 시험: `lune run scripts/split_barrel --selftest-launcher`(Blender).
2. **업로드(사람)**: Studio 3D Importer 로 두 GLB 를 올린다(계정 권한). 가져온 모델 이름은 파일 이름 그대로(`Eq_Launcher_01`, `Eq_Launcher_02`)로 두고 `Workspace` 에 둔 채 `build/LauncherSplitImport.rbxl` 로 저장 → "등록해".
3. **등록(Claude)**:

```powershell
lune run scripts/split_barrel --register-launcher build/LauncherSplitImport.rbxl --dry-run   # 먼저 확인(저장 안 함)
lune run scripts/split_barrel --register-launcher build/LauncherSplitImport.rbxl
lune run scripts/check
```

   차체는 `Body_1`(부품 `p001` 유지), 발사관은 `Launcher_1`(새 부품 ID `p002`)이 된다. 크기는 원래 부품 크기에 맞춘 한 배율이고, 올린 메시의 크기 비율이 보고와 다르면 등록하지 않는다.
4. **지정(사람)**: F8 → 포탑 지정(발사관 모드)에서 `Launcher_1`(`p002`)을 빨갛게 지정하고 저장 → "포탑 반영해".

주의: 이 두 외형은 레일·발사관 묶음이 **이미 위로 들린 채**(BM-13 약 6°, BM-21 약 30°)로 모델링되어 있다. 발사관만 분리하면 전개 동작(H 길게, 경사 발사대 45°)이 그 위에 45° 를 더 돌린다 — 눈으로 확인하고 어색하면 알려 달라(전개 각도는 `Config.FirePreparation`·F8 저장값 `LauncherPitch` 한 곳).

