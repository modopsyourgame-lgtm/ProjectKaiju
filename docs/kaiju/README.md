# 괴수 몸 구조 템플릿·절단·관절 (D-384)

현재 괴수 외형 14종(기본형 8 + 변이체 6)을 몸 구조 템플릿으로 분류하고, 하나로 이어진 메시를 템플릿 비율 구역으로 잘라 머리·턱·목·몸통·다리·날개·꼬리 조각으로 나눕니다. 자르기만 하고 새 형상은 만들지 않습니다(열린 절단면만 평평한 뚜껑으로 닫습니다).

| 파일 | 역할 |
| --- | --- |
| `src/shared/Config/KaijuTemplates.luau` | 템플릿별 구역 규칙(길이 T·높이 H·옆 S 비율), 애매한 분류 목록 |
| `src/shared/Data/KaijuDesign.luau` | 괴수 외형 → `Template`(새 괴수도 한 줄만 정하면 같은 체계 사용) |
| `tools/equipment/prepare_kaiju.py` | Blender 절단(`lune run scripts/prepare_meshy --kaiju`) |
| `src/shared/Data/KaijuPieces.luau` | 절단 결과(조각 이름·삼각형 수·확인 필요 조각). 위 명령이 자동 생성 |
| `src/shared/Data/KaijuJoints.luau`, `KaijuCutOverrides.luau` | F8 "관절 보정" 반영 결과(관절 위치·절단 비율). `collectJoints --apply` 가 생성 |
| `src/server/Monster/MonsterBody.luau` | 조각 이름대로 Motor6D(`KaijuSegment`) 연결, 보정 관절 위치 사용 |

## 분류 (몸 구조 템플릿)

| 외형 | 템플릿 | 조각 | 비고 |
| --- | --- | --- | --- |
| Bio_Land T1/T2 | 사족 | Body, Head, Jaw, Neck, 다리 8(앞뒤·좌우 × 2마디), Tail_1~2 | 악어형 |
| Mech_Land T1/T2 | 사족 | Body, Head, Neck, 다리 8, Tail_1~2 | **애매**: 등을 굽힌 고릴라형이라 이족일 수도 있음 |
| Bio_Mimic T1 | 사족 | Body, Head, Jaw, Neck, 다리 4, Tail_1~2 | **애매**: 웅크려 기는 자세라 턱·다리 구역이 어긋남 |
| Bio_Sea T1/T2 | 뱀형 | Body, Head, Jaw, Neck, Tail_1~6 | 꼬리 사슬 6마디 |
| Bio_Air T1/T2 | 비행형 | Body, Head, Neck, Wing_L1/R1(+ 바깥 `_2`), Tail_1~2 | |
| Mech_Sea T1/T2 | 기타 | Body 하나(절단 안 함) | 가시 덩어리 게. 템플릿에 맞지 않아 추측하지 않고 확인 목록에 둠 |
| Mech_Air T1/T2 | 기타 | 고리·수정·추 등 연결이 끊긴 덩어리(기존 방식) | 고리 `Ring_n` 이름은 F8 "괴수 부위 지정"으로 확정 |
| Mech_Veil T1 | 기타 | Body + 미지정 1 | 망토·뿌리 촉수. 미지정 조각 확인 필요 |

- 이족 템플릿은 정의해 두었으나(`Biped`) 지금 쓰는 괴수는 없습니다. 새 괴수 8종은 `Data/KaijuDesign` 에 `Template` 한 줄과 GLB 를 넣고 `prepare_meshy --kaiju` 를 돌리면 같은 절단·관절·모션을 씁니다.
- 절단 미리보기: `docs/kaiju/cut-preview.png` (구역별 색, 옆·위에서 본 모습).

## 반영 순서 (사람이 하는 부분)

1. `lune run scripts/prepare_meshy --kaiju` — 이미 실행해 `assets_raw/meshy/kaiju/prepared/*.glb` 와 `Data/KaijuPieces` 를 만들었습니다.
2. **Studio 에서 조각난 GLB 를 업로드(3D 가져오기)하고** `lune run scripts/import_kaiju <Studio.rbxl>` 로 `models/*.rbxm` 에 등록합니다 — 계정 권한이 필요해 이번에는 하지 못했습니다(PROGRESS "Studio 필요 항목").
3. F8 → "괴수 관절 보정" 으로 관절 위치를 눈으로 조정하고 저장하면 `[JOINT]` 로그가 남습니다. "관절 반영해" 라고 요청하면 `lune run tools/equipment/collectJoints --apply` 로 반영합니다.

## 2026-11-19 Studio 등록 결과

14종을 Roblox에 업로드하고 `build/KaijuImport.rbxl`에서 등록했다. `kaiju_imported_pieces.spec`이 RBXM의 조각 이름·개수, 메시·텍스처 ID와 시각 전용 설정을 `Data/KaijuPieces`에 대조한다. 프리즘의 고리·본체 이름을 바꾸는 기존 등록 규칙도 반영한다.

| 외형 | T1 조각 | T2 조각 | 누락 |
| --- | ---: | ---: | --- |
| Bio_Land | 14 | 14 | 없음 |
| Bio_Sea | 10 | 10 | 없음 |
| Bio_Air | 9 | 9 | 없음 |
| Mech_Land | 13 | 13 | 없음 |
| Mech_Sea | 1 | 1 | 없음 |
| Mech_Air | 6 | 7 | 없음 |
| Bio_Mimic | 10 | 해당 없음 | 없음 |
| Mech_Veil | 2 | 해당 없음 | 없음 |

합계 129개다. Mech_Sea는 준비 결과부터 Body 한 조각이며, Mech_Air·Mech_Veil의 미지정 조각과 Mech_Land·Bio_Mimic의 관절 위치는 화면 확인이 필요하다.

## 모션·스킬 이펙트 (D-385·D-386)

| 상태 | 설명 | 코드 |
| --- | --- | --- |
| 대기·걷기·달리기·헤엄·날기·기본 공격 | 기존 절차 모션(이동 속도와 동기화) | `Logic/KaijuMotion`, `KaijuRigController` |
| 물속 걷기 | 서버 `MonsterWade` 속성(D-379)을 보고 가라앉고 숙이며 무릎을 높이 든다 | `Motion.wadeTarget` |
| 활공·착륙·이륙 | 속도·상승·비행 전환으로 날개를 펴거나 모은다 | `Motion.glideTarget`·`flightPhases` |
| 피격 반응 | 체력이 줄면 뒤로 젖히고 머리·꼬리가 휘둘린다 | `Motion.flinch` |
| 사망 | 쓰러져 마지막 자세에 머문다 | `Motion.death` |
| 스킬 동작 | 스킬마다 `Style`(팔 들기·날개 접기·꼬리 감기 등) | `Config.KaijuAbilities.Animation.Profiles` |
| 스킬 이펙트 | 입자·고리·충격파·가시, 괴수 색조를 따름 | `Logic/KaijuSkillFx`, `KaijuSkillFxController` |
| 거리별 갱신 | 가까움 매 프레임 → 멀수록 15·5·2 Hz | `Animation.Lod` |

새 괴수는 `Data/KaijuDesign` 한 줄(`Template`, `Ability`, `Tint`)과 GLB 를 넣으면 같은 절단·관절·모션·이펙트 체계를 그대로 씁니다. 스킬 이름이 새로 생기면 `Config.KaijuAbilities.Animation.Profiles` 와 `Config.KaijuSkillFx.Skills` 에 같은 이름을 더하면 됩니다(시험이 빠진 곳을 잡습니다).
