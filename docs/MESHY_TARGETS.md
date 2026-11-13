# Meshy 제작 대상

외형이 없는 20개 단계의 대표 장비다. 길이는 기존 Config의 대표 형식 기준이며 육상 장비는 차체 기준을 우선한다. 레이더 3종은 대표 실물 구성의 길이를 확인한 다음 가져오기 JSON에 기록한다.

| 장비 ID | 장비 | 종류 | 단계 | 실제 길이(m) | 삼각형 상한 | 파트 상한 |
|---|---|---|---:|---:|---:|---:|
| `Eq_Tank_01` | Renault FT | 전차 | 1 | 5 | 40000 | 150 |
| `Eq_Tank_14` | Leopard 2A7 | 전차 | 5 | 10.97 | 40000 | 150 |
| `Eq_Artillery_06` | 2S1 Gvozdika | 자주포 | 2 | 7.26 | 40000 | 150 |
| `Eq_Artillery_15` | K9 Thunder | 자주포 | 5 | 12 | 40000 | 150 |
| `Eq_Helicopter_03` | UH-1 Huey | 헬기 | 1 | 12.69 | 40000 | 150 |
| `Eq_Helicopter_11` | Mi-28 Havoc | 헬기 | 3 | 17.01 | 40000 | 150 |
| `Eq_Helicopter_15` | Ka-52 | 헬기 | 5 | 13.53 | 40000 | 150 |
| `Eq_Launcher_01` | BM-13 Katyusha | 미사일·로켓 차량 | 1 | 6.1 | 40000 | 150 |
| `Eq_Launcher_02` | BM-21 Grad | 미사일·로켓 차량 | 2 | 7.35 | 40000 | 150 |
| `Eq_Radar_06` | SCR-270 | 레이더 차량 | 1 | 9.144 | 40000 | 150 |
| `Eq_Radar_02` | P-18 | 레이더 차량 | 2 | 미확인 | 40000 | 150 |
| `Eq_Radar_03` | Parol-4 IFF | 레이더 차량 | 3 | 미확인 | 40000 | 150 |
| `Eq_Radar_04` | Type 03 레이더차 | 레이더 차량 | 4 | 미확인 | 40000 | 150 |
| `Eq_Ship_02` | Akizuki | 구축함 | 1 | 134.2 | 80000 | 300 |
| `Eq_Ship_08` | Bismarck | 전함 | 3 | 251 | 80000 | 300 |
| `Eq_Ship_16` | USS Iowa | 전함 | 4 | 270.43 | 80000 | 300 |
| `Eq_Ship_11` | USS Enterprise CV-6 | 항공모함 | 5 | 251.4 | 80000 | 300 |
| `Eq_Bomber_17` | Il-28 | 폭격기 | 3 | 17.65 | 40000 | 150 |
| `Eq_Fighter_01` | Sopwith Camel | 전투기 | 1 | 5.72 | 40000 | 150 |
| `Eq_Fighter_11` | F-4 Phantom | 전투기 | 4 | 19.2 | 40000 | 150 |

## 외형 재사용

| 장비 ID | 장비 | 종류 | 단계 | 실제 길이(m) | 외형 |
|---|---|---|---:|---:|---|
| `Eq_Rifle_12` | M4A1 | 소총 | 4 | 0.838 | M16A1 외형 재사용 |

M4A1의 길이는 0.838m에 맞추고 손잡이 보정은 M16A1 값을 그대로 쓴다.

## 길이 기준 참고

- SCR-270은 복수 차량으로 운반되는 레이더다. 이 표는 30피트 K-22-B 안테나 트레일러 길이를 기준으로 삼았다. [미 해병대 장비 표](https://www.ibiblio.org/hyperwar/USMC/ref/Amphibious/Amphibious-5.html)
- USS Iowa는 미 해군 기록의 887피트 3인치, Il-28은 박물관 제원의 17.65m를 사용한다. [미 해군 USS Iowa 기록](https://www.history.navy.mil/content/history/nhhc/research/histories/ship-histories/danfs/i/iowa-iii.html), [폴란드 항공박물관 Il-28 제원](https://muzeumlotnictwa.pl/en/eksponaty/iljuszyn-sil-28-2/)
- P-18과 Parol-4 IFF는 차량과 안테나 구성에 따라 길이 기준을 확인해야 한다. 일본 방위성의 Type 03 레이더 장비 소개에서도 차체 길이는 확인하지 못했다. [미 육군 P-18 자료](https://odin.t2com.army.mil/WEG/Asset/defb10279a30330d7b2a72f1c1e242bd), [육상자위대 Type 03 레이더](https://www.mod.go.jp/gsdf/iizuka/IIZUKAHP/butai/3aagp.html)
