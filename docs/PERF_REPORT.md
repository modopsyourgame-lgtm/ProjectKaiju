# 성능 보고 (13단계)

> 이 문서의 1~4절은 `lune run tools/perf/budget` 이 **설정(Config)과 맵 계획에서 계산한 상한·예상**을 쓴 것이다(측정값이 아니다). 같은 설정이면 같은 문서가 나온다(날짜 없음).
> 차량 파트 예상치는 월드에 배치되는 서버 차체와 클라이언트 한 명의 상세/간략 외형 상한을 합산한다. 보관용 Rojo 모델과 상점 미리보기는 월드 차량 합계와 별도로 존재한다. 도구를 다시 돌려도 5절의 Studio 실측 내용은 보존된다.

## 1. 요약: 상위 병목 순위

점수 = 예상 ÷ 예산(1.0 이상이면 예산 초과 가능). 최악·상한 가정이라 실제 플레이에서는 이보다 낮다.

| 순위 | 병목 | 점수 | 근거 | 권고 |
|---|---|---|---|---|
| 1 | 맵 파트(도로·나무·기지) | 1.32 | 예상 13223 / 예산 10000 — 도로 선분·다리·교각 273 + 나무 12888 + 기지 구조물·패드 62 (계획 통계) | 나무·도로 조각 수가 대부분이다. 모바일에서 문제면 나무 파트를 합치거나(MeshPart 하나로) 표시 거리 밖은 스트리밍에 맡기는 쪽을 검토한다(수치는 바꾸지 않았다). |
| 2 | 차량 파트 | 1.00 | 예상 3000 / 예산 3000 — 서버 차체 1500 파트(전체 100대 및 종류별 상한) + 클라이언트 상세/간략 외형 1500 파트 | 서버 소환 상한과 종류별 차체 파트 수, 클라이언트 한 명의 상세/간략 외형 파트 상한을 함께 확인한다. |
| 3 | 전체 파트 수 | 0.68 | 범주 예상 합 27234 / 예산 40000 | 전체 파트 수는 범주 합이다. 초과하면 가장 점수가 높은 범주부터 본다. |
| 4 | 분할 건물 조각 | 0.64 | 예상 7669 / 예산 12000 — 일반 건물 최대 6420 파트 + 기지 구조물 최대 1249 파트 (인접 층의 조각 쌍은 파트 하나를 공유) | 맞닿은 플레이스홀더 조각은 파트를 공유한다. 파괴가 집중되는 장면의 partsPieces 로 실제 파트 수를 확인한다. |
| 5 | 민간인 건설물 파트 | 0.60 | 예상 900 / 예산 1500 — 건설물 상한 300개 × 종류별 최대 3 파트 | 건설물 상한(Limits.MaxTotal)이 파트 수의 상한이다. 트립와이어는 기둥 파트가 더 붙는다. |
| 6 | 건물 프록시 파트 | 0.24 | 예상 2442 / 예산 10000 — 건물 2442채 × 프록시 1파트(평소). 전부 분할되면 309916 조각(MaxLivePieces 가 막는다). MapBuild.Budget.MaxParts 30000 | 건물은 평소 프록시 파트 하나라서 수가 적다. 늘리기 전에 PartsBuildings 예산과 MapBuild.Budget.MaxParts 를 함께 본다. |

## 2. 정적 예산: 파트 수

| 범주 | 예상(최악) | 예산 | 비율 | 근거 |
|---|---|---|---|---|
| 맵 파트(도로·나무·기지) | 13223 | 10000 | 132% | 도로 선분·다리·교각 273 + 나무 12888 + 기지 구조물·패드 62 (계획 통계) |
| 건물 프록시 파트 | 2442 | 10000 | 24% | 건물 2442채 × 프록시 1파트(평소). 전부 분할되면 309916 조각(MaxLivePieces 가 막는다). MapBuild.Budget.MaxParts 30000 |
| 분할 건물 조각 | 7669 | 12000 | 64% | 일반 건물 최대 6420 파트 + 기지 구조물 최대 1249 파트 (인접 층의 조각 쌍은 파트 하나를 공유) |
| 차량 파트 | 3000 | 3000 | 100% | 서버 차체 1500 파트(전체 100대 및 종류별 상한) + 클라이언트 상세/간략 외형 1500 파트 |
| 민간인 건설물 파트 | 900 | 1500 | 60% | 건설물 상한 300개 × 종류별 최대 3 파트 |
| 기타 파트 | 0 | 3000 | 0% | 정적으로 계산하지 않는다(캐릭터·방공 포탑·잔해 등) — Studio 실측으로 확인 |
| **전체** | 27234 | 40000 | 68% | 범주 예상의 합 |

- 건물이 전부 분할된다고 가정한 조각 수(3a 예상 파트 수): **309916**. 분할 건물 조각 상한(`Destruction.Fracture.MaxLivePieces`): **12000** (전체 분할 조각의 4%). 상한이 없으면 예산을 크게 넘으므로 이 상한은 필수다.
- 동시에 분할되는 일반 건물 수 상한(`MaxFracturedBuildings`): 30채. 조각이 가장 많은 건물부터 그만큼 분할돼도 합은 12000 조각이다.
- 기지 5곳의 구조물은 논리 조각 1456개, 파트 최대 1249개(기지 한 곳당 논리 조각 평균 약 292개)다. 기지 구조물은 `MaxLivePieces` 에 세지 않는다.
- 맵 파트 상한(`MapBuild.Budget.MaxParts`): 30000. 맵·건물 예상 합 15665.

## 3. 스크립트 부하

### Heartbeat 누적기(서버)

간격이 짧은 순서. 초당 실행 = 1 ÷ 간격. 한 누적기는 간격마다 한 번 일하고 나머지 프레임은 덧셈만 한다.

| 이름 | 간격(초) | 초당 실행 | 근거 |
|---|---|---|---|
| Combat.Weapon | 0.1 | 10 | Config.Combat.WeaponTickInterval — 무기 재장전 완료 감지·상태 전송 |
| Destruction.DebrisFlush | 0.1 | 10 | Config.Destruction.Debris.FlushInterval — 떼어낸 조각을 모아 잔해 이벤트로 보내기 |
| Projectile.Vehicle | 0.1 | 10 | Config.Projectile.Vehicle.TickInterval — 차량 무기 재장전 완료 감지·상태 전송 |
| Aircraft.Check | 0.25 | 4 | Config.Aircraft.Check.CheckInterval — 항공·함선 공용 점검·충돌 표본(같은 누적기) |
| AntiAir | 0.25 | 4 | Config.AntiAir.TickInterval — 방공 포탑 표적 선택·조준·발사 판단 |
| Build.Alarm | 0.25 | 4 | Config.Build.Alarm.CheckInterval — 건설 경보 장치 점검 |
| Destruction.Contact | 0.25 | 4 | Config.Destruction.Contact.TickInterval — 괴수 몸 접촉 점검(틱당 조각 상한 Contact.MaxPiecesPerTick) |
| Detection | 0.25 | 4 | Config.Detection.TickInterval — 괴수 × 인간 쌍 거리 비교(최대 약 900 쌍) |
| Monster.Regen | 0.25 | 4 | Config.Monster.Regen.TickInterval — 괴수 체력 회복 틱 |
| Combat.Regen | 0.5 | 2 | Config.Combat.RegenTickInterval — 체력 회복·피격 감지 |
| Mod.Camo | 0.5 | 2 | Config.Mod.Camo.TickInterval — 위장막 샘플링 틱(틱당 MaxPerTick 대) |
| Monster.Env | 0.5 | 2 | Config.Monster.EnvTickInterval — 괴수 환경(바다·육지) 점검 |
| Monster.Flight | 0.5 | 2 | Config.Monster.Flight.CheckInterval — 비행 괴수 속도·고도 점검 |
| Radio.Service | 0.5 | 2 | Config.Radio.Service.TickInterval — 송신 시간 초과·빈 채널 정리·자격 조회·상태 푸시 |
| Vehicle.Check | 0.5 | 2 | Config.Vehicle.Check.CheckInterval — 운전자 있는 차량 속도·위치 점검 |
| Base.Check | 1 | 1 | Config.Base.CheckInterval — 반파 기지 재건 시각 확인 |
| Carrier.Repair | 1 | 1 | Config.Carrier.Repair.Interval — 항공모함 주변 아군 함선 수리 틱(틱당 MaxCarriersPerTick·MaxRepairsPerTick 상한) |
| Data.Scheduler | 1 | 1 | Config.Data.SchedulerTick — 저장 스케줄러 점검 |
| Destruction.Check | 1 | 1 | Config.Destruction.CheckInterval — 건물·구조물 복구 시각 확인 |
| Farm.Refill | 2 | 0.5 | Config.Farm.Refill.CheckInterval — 파밍 지점 재충전 확인 |
| Vehicle.Default | 5 | 0.2 | Config.Vehicle.Default.CheckInterval — 기본 차량 방치·리스폰 타이머 |

### 리모트 호출 제한(플레이어 한 명이 한도까지 부를 때, 초당)

합계 **649** 회/초 (Names.Remote 전체 78개 — 서버→클라이언트 방송 리모트도 기본값으로 들어 있어 과대 추정이다. 개별 설정이 없으면 기본 20). 서버 전체 예산 `Perf.Budgets.RemoteCallsPerSecond` = 400 와 비교하려면 이 값에 접속 인원을 곱해 보아야 하지만, 실제 호출은 한도보다 훨씬 적다(실측 `remotePerSec` 로 확인).

| 리모트 | 초당 한도 |
|---|---|
| AirLock.Select | 3 |
| AirLock.State | 20 |
| AircraftWarning.Lock | 20 |
| AircraftWarning.Missile | 20 |
| Base.StatusChanged | 20 |
| Build.Alarm | 20 |
| Build.GetState | 1 |
| Build.Place | 2 |
| Build.Remove | 2 |
| Clan.AddChannel | 1 |
| Clan.Create | 1 |
| Clan.Delete | 1 |
| Clan.GetState | 1 |
| Clan.Join | 1 |
| Clan.JoinByName | 1 |
| Clan.Leave | 1 |
| Clan.Ping | 0.5 |
| Clan.Position | 20 |
| Clan.RemoveChannel | 1 |
| Clan.StateChanged | 20 |
| Combat.Equip | 6 |
| Combat.Fire | 24 |
| Combat.Fx | 20 |
| Combat.GetState | 1 |
| Combat.Hit | 20 |
| Combat.Reload | 2 |
| Combat.State | 20 |
| Data.GetProfile | 1 |
| Data.ProfileChanged | 20 |
| Destruction.Debris | 20 |
| Detection.State | 20 |
| Equipment.Preview | 3 |
| Equipment.SelectRifle | 2 |
| Faction.CountsChanged | 20 |
| Faction.GetState | 1 |
| Faction.Select | 1 |
| Farm.GetState | 1 |
| Farm.Result | 20 |
| Farm.State | 20 |
| Flare.Launch | 3 |
| Flare.Launched | 20 |
| Mod.GetState | 1 |
| Mod.Install | 1 |
| Monster.Ability | 3 |
| Monster.Attack | 4 |
| Monster.GetState | 1 |
| Monster.Select | 2 |
| Monster.State | 20 |
| Monster.ToggleFlight | 3 |
| Projectile.Ended | 20 |
| Projectile.Spawned | 20 |
| Radar.Lock | 2 |
| Radar.State | 20 |
| Radio.GetState | 1 |
| Radio.Grid | 20 |
| Radio.JoinClanChannel | 2 |
| Radio.SendGrid | 0.5 |
| Radio.SetTarget | 2 |
| Radio.State | 20 |
| Radio.Transmit | 6 |
| Radio.Tune | 2 |
| Ship.GetNavMask | 1 |
| Shop.Purchase | 2 |
| Shop.Upgrade | 2 |
| Spawn.ChoiceChanged | 20 |
| Spawn.GetChoices | 1 |
| Spawn.SetChoice | 2 |
| Vehicle.Aim | 20 |
| Vehicle.Board | 3 |
| Vehicle.Exit | 3 |
| Vehicle.Fire | 12 |
| Vehicle.Gear | 2 |
| Vehicle.GetState | 1 |
| Vehicle.Prepare | 4 |
| Vehicle.Reload | 2 |
| Vehicle.Summon | 1 |
| Vehicle.WeaponGetState | 1 |
| Vehicle.WeaponState | 20 |

## 4. 권고

- **맵 파트(도로·나무·기지)**: 나무·도로 조각 수가 대부분이다. 모바일에서 문제면 나무 파트를 합치거나(MeshPart 하나로) 표시 거리 밖은 스트리밍에 맡기는 쪽을 검토한다(수치는 바꾸지 않았다).
- **차량 파트**: 서버 소환 상한과 종류별 차체 파트 수, 클라이언트 한 명의 상세/간략 외형 파트 상한을 함께 확인한다.
- **전체 파트 수**: 전체 파트 수는 범주 합이다. 초과하면 가장 점수가 높은 범주부터 본다.
- **분할 건물 조각**: 맞닿은 플레이스홀더 조각은 파트를 공유한다. 파괴가 집중되는 장면의 partsPieces 로 실제 파트 수를 확인한다.
- **민간인 건설물 파트**: 건설물 상한(Limits.MaxTotal)이 파트 수의 상한이다. 트립와이어는 기둥 파트가 더 붙는다.
- **건물 프록시 파트**: 건물은 평소 프록시 파트 하나라서 수가 적다. 늘리기 전에 PartsBuildings 예산과 MapBuild.Budget.MaxParts 를 함께 본다.
- **Heartbeat 누적기 간격**: 간격이 0.25초 이하인 누적기가 여럿이면 같은 간격끼리 한 틱에 모으는 것을 검토한다(동작은 그대로, 틱 수만 줄인다). 실측에서 `hbAvgMs` 가 문제일 때만.
- **스트리밍·이름표 거리**: 스트리밍 반경은 클라이언트가 바꿀 수 없다(서버 설정). 이름표(BillboardGui)는 서버가 만드는 플레이스홀더라 거리 제한 대상이 없다 — 필요하면 서버 쪽 `StreamingTargetRadius` 조정을 검토한다.

## 5. Studio 실측 붙여넣기

Studio 에서 `Config.Debug.Perf.ServerLog`·`ClientLog` 를 `true` 로 켜고 플레이한 뒤 Output 에서 `[PERF]` 로 걸러 아래 표에 붙여 넣는다. Claude 가 `PerfReport.rank` 로 순위를 다시 계산한다.

<!-- PERF-PASTE-BEGIN -->

#### 미사일 연기 궤적 부하 (2026-11-19, D-383)

**측정 구분**: 아래 상한·인스턴스 수는 Config 와 코드에서 계산한 값이고 Lune 시험(`client_projectile_sim` 연기 시험 9개)이 상한이 지켜지는 것을 확인한다. 실제 **프레임 시간(FPS)** 은 Studio 가 필요해서 측정하지 못했고 "Studio 필요 항목"(PROGRESS.md)에 남겼다. 측정 방법: Studio 플레이에서 미사일 차량 여러 대로 40발을 동시에 쏘거나 `Projectile.Spawned` 를 40개 보내고 `[PERF] client` 의 프레임 시간을 연기 켬/끔(`Config.Projectile.Smoke.Enabled`)으로 비교한다.

| 항목 | 값 | 근거 |
| --- | --- | --- |
| 미사일 한 발의 인스턴스 | 파트 8 + 용접 8 + 어태치먼트 2 + Trail 1 + 입자 1 = 20개 | `Logic/ProjectileLook` 유도 미사일 계획 |
| 미사일 40발 동시 발사 | 처음 한 번만 풀에 20 x 40 = 800개를 만든다. 다음 발사부터는 새로 만들지 않고 풀에서 꺼낸다 | `Look.PoolMax` 24 이므로 반납 때 24개만 보관하고 초과분은 지운다 |
| 동시 연기(Trail + 입자) | 최대 24개(`Smoke.MaxActive` 24 x 품질 배율: 높음 1.0 = 24, 보통 0.75 = 18, 낮음 0.5 = 12). 나머지 16발은 연기 없이 난다 | `Config.Projectile.Smoke`, `Config.Platform.Quality` |
| 입자(낮은 품질 제외) | 한 발당 초당 18개 x 수명 1.4초 = 동시 약 25개, 24발이면 최대 약 600개 | 품질 배율이 `ParticleMinScale` 0.75 미만이면(낮음 0.5) 입자를 끄고 Trail 만 쓴다 |
| 거리 생략 | 카메라에서 900 studs 보다 멀면 연기를 끈다 | `Smoke.LodDistance` |
| 매 프레임 비용 | Move 1회 = 뿌리 파트 CFrame 대입 1번(용접된 파트는 엔진이 따라감) + 카메라 거리 계산 1번 | `ProjectileFx.Move` |
| 흔적 정리 | 연기 흔적은 2.5초(미사일)·1.2초(로켓) 뒤 풀로 돌아간다. 상한이 차면 가장 오래된 흔적부터 정리 | `ProjectileFx.Step` |

#### 깊이 60 → 40 비교 (2026-11-18, D-381)

| 항목 | 깊이 60 | 깊이 40 | 변화 |
|---|---:|---:|---:|
| Lune Voxels 칸 수 | 35,318,816 | 30,809,504 | -12.8% (경계 타일 20,471,296 → 15,961,984) |
| Lune 지형 연산 수 | 5480 | 5374 | -2% |
| Studio 지형 단계(초, 같은 부하) | 55.62 | 53.95 (첫 실행 59.24) | -3%, 측정 오차 안 |
| Studio 맵 준비 총 시간(초) | 68.09 | 67.13 (첫 실행 71.88) | -1% |
| Studio 계획 단계(초) | 11.70 | 12.41 | 같음(부하 때문에 조용한 때 값 5.2초의 2배 이상) |
| 맵 파트 수(교각 6개 포함) | 7318 | 7318 | 0 |

이 측정은 다른 프로그램(Unity 등)이 CPU 를 약 67% 쓰는 상태에서 연속으로 했다. **조용한 PC 의 기준값**(호수·내해 모양·교각 변경 전, 깊이 60): 지형 40.3초, 총 46.2초. 깊이를 줄여도 Studio 시간이 칸 수만큼 줄지 않았으므로(칸 -12.8%, 시간 -3%) 시간은 칸 수 외에 연산 수·계산 시간의 영향도 크다. 남은 선택지는 위 표의 (b) `ChunkColumns` 16, (c) 백그라운드 생성이다.

#### 맵 개편(D-377·D-378) 지형 생성 성능 비교 (2026-11-18)

개편 전 = git `4356768`(평지 맵), 개편 후 = 이 문서와 같은 작업 트리(높이 지형). 같은 PC·같은 Studio(0.748)·Studio 솔로 Play(F5)에서 `[Kaiju][Map]` 로그로 쟀고, 둘 다 다른 작업이 없는 조용한 상태다. Lune 값은 `lune run tools/map/terrainstats`(순수 계산, 같은 도구를 개편 전 트리에도 돌림).

| 항목 | 개편 전 | 개편 후 | 변화 |
|---|---:|---:|---:|
| Studio 맵 준비 총 시간(초) | 20.77 | 46.16 | ×2.2 |
| Studio 계획 단계(초) | 4.18 | 5.20 | +24% |
| Studio 지형 단계(초) | 15.78 | 40.32 | ×2.6 |
| Studio 인스턴스 단계(초) | 0.79 | 0.62 | -22% |
| 지형 연산 수(Block + Voxels) | 2025 (1385 + 640) | 5496 (3021 + 2475) | ×2.7 |
| Voxels 칸 수 | 10,128,640 | 35,147,808 (육지 밴드 14,965,280 + 경계 20,182,528) | ×3.5 |
| 지형 칸당 Studio 시간(µs) | 1.56 | 1.15 | -26% |
| 맵 파트 수(건물·도로·나무·기지) | 9494 | 7323 | -23% |
| 건물 수 | 3451 | 1163 | -66% |
| Lune 계획 생성(초) | 0.84~1.04 | 1.46~1.62 | +60% |
| Lune chunkData 전체 예상(초) | 0.8 | 3.0 | ×3.8 |
| 서버 메모리(맵 계획 + 지형 연산 목록) | 측정하지 못함 | 측정하지 못함 | 격자 높이 50만 바이트(칸 25만 × 2) 추가. Studio `Stats` 의 `memMb` 는 5절 표에서 별도 측정 필요 |

**원인**: 지형 시간은 Voxels 칸 수에 거의 비례한다(칸당 시간이 같다). 칸이 3.5배인 이유는 ① 물길·해안이 길어져(내해·호수·수로·섬 3개·불규칙 해안) 물가 경계 타일이 약 2배(경계 칸 약 2018만), ② 육지에 높이가 생겨 기복이 있는 타일이 밴드 Voxels 로 바뀐 것(약 1497만 칸)이다. 평평한 육지는 개편 전처럼 Block 1개다.

**이미 한 대응**: ① 육지 열은 물 격자(20 studs 칸) 둘레 5×5 칸이 전부 육지면 해안·강 깊이 계산을 건너뛴다(칸당 1.56 → 1.15µs, 출력은 바이트까지 같음을 시험이 확인). ② 강 깊이 상한을 닿을 수 있는 중심선 부분의 값으로 좁혀 경계 타일 칸을 줄였다. ③ 타일을 쪼갤지는 칸 수 + 연산 오버헤드(`OpOverheadCells`)의 비용으로 고른다. ④ 항구·내해 도시 평탄지를 낮춰(8) 평탄지 둘레 기복을 줄였다.

**더 줄이는 선택지**(어느 쪽으로 갈지는 사용자 결정; Studio 에서 다시 재야 한다): (a) 바다·강 최대 깊이 60 → 40(경계 칸 약 -22%, 함선 흘수와 겹치지 않는지 확인 필요), (b) `Config.MapBuild.Terrain.ChunkColumns` 32 → 16(칸 약 -20%, 연산 수 약 2.4배라 `MaxOps` 상향 필요), (c) 지형 생성을 서버 시작 뒤 백그라운드로 하고 플레이어는 기지·도시 근처부터 보이게 하는 구조 변경(별도 작업), (d) 굽기(D-070).

**Lune 검사 시간**: 새 시험 `map_invariants.spec`(시드 20개) 약 57초, `terrain_mutation.spec` 약 45초, `terrainplan_voxelsim.spec` 약 35초(`tests/run.luau` COST_HINTS 에 반영). 전체 게이트 시간은 아래 `검증` 기록 참고.

#### 맵 1.5배(D-382) 성능 비교 (2026-11-21)

맵 한 변 10000 → 15000. 이전 = 작업 시작 시점(HEAD `3665da7`, 시드 7340517), 이후 = 이 문서와 같은 작업 트리(시드 6). **Studio 에서는 재지 못했다**(Studio 조작 권한이 허락되지 않았다) — 지형 단계 시간은 Lune 이 계산한 칸 수와 D-378·D-381 의 Studio 칸당 시간으로 **추정**했고 실측은 사용자 확인 목록에 올렸다. Lune 값은 `lune run tools/map/terrainstats` · `tools/map/preview` · `tools/perf/budget` 출력이다.

| 항목 | 이전(10000) | 이후(15000) | 변화 |
|---|---:|---:|---:|
| Voxels 칸 수 | 30,809,504 (육지 밴드 14,847,520 + 경계 15,961,984) | 46,555,136 (육지 밴드 24,631,296 + 경계 21,923,840) | ×1.51 |
| 지형 연산 수(Block + Voxels) | 5374 (2890 + 2484) | 8657 (4938 + 3719) | ×1.61 (한도 8000 초과 → 12000 으로 올림) |
| 타일(평탄 육지 / 바다 / 기복 육지 / 경계) | 113 / 356 / 1154 / 1330 | 129 / 649 / 1870 / 1849 | 바다·기복 타일이 늘고 경계는 ×1.39 |
| **Studio 지형 단계(초) — 추정** | 53.95 (D-381 측정, CPU 67% 사용 중) / 40.3 (D-377 조용한 PC, 깊이 60) | **약 54~82** | 칸당 1.15~1.75 µs × 4656만 칸. **2분 미만으로 예상**(미측정) |
| Lune chunkData 전체 예상(초) | 3.0 | 4.5 | ×1.5 |
| Lune 계획 생성(초) | 1.44 | 4.6~5.0 | ×3.3 (숲 군집이 2.25배, 도시 건물 2.1배) |
| 건물 수(도시 건물 + 집) | 1162 | 2442 | ×2.1 |
| 나무 | 5667 | 12,888 | ×2.3 (밀도 유지: 군집 수 440 → 990) |
| 도로 선분 / 다리 | 209 / 5 | 260 / 5 (최장 330 ≤ 420) | ×1.2 |
| 맵 파트(도로·나무·기지) 예상 | 5949 (예산 10000 의 59%) | 13,223 (새 예산 15000 의 88%) | ×2.2 |
| 건물 프록시 파트 | 1162 | 2442 (새 예산 5000 의 49%) | ×2.1 |
| 맵 + 건물 예상 합(`MapBuild.Budget.MaxParts` 20000 → 30000) | 7111 | 15,665 | ×2.2 |
| 전부 분할 시 건물 조각 수(3a 예상 파트) | 137,132 | 309,916 (`MaxEstimatedParts` 500,000 안) | ×2.3 (`MaxLivePieces` 12000 이 막는다) |
| 높이 격자·물 격자 | 500 × 500 칸 | 750 × 750 칸 | ×2.25 (각각 약 0.5 MB → 1.1 MB) |
| 서버 메모리 | 측정하지 못함 | 측정하지 못함 | 격자 +1.2 MB, 맵 파트 인스턴스 약 +8,500개(×2.2). `memMb` 는 Studio 에서 따로 재야 한다 |

**원인과 해석**: 지형 시간은 Voxels 칸 수에 거의 비례한다(D-378). 맵 면적은 2.25배인데 칸 수는 1.51배인 이유는 물길 폭·해안 흔들림·섬 반지름이 **실제 크기라 늘지 않아서** 물가 경계 칸(약 +37%)이 면적만큼 늘지 않고, 육지 기복 밴드(+66%)와 바다 타일(큰 단위로 한 번에 채움)이 대부분을 차지하기 때문이다. 파트 수는 면적에 비례해 늘었고(도시 건물 ×2.1, 나무 ×2.3) 나무가 맵 파트의 97% 다.

**예산 조정(전부 임시값)**: `Config.MapBuild.Terrain.MaxOps` 8000 → 12000, `MaxVoxelCells` 4800만 → 5600만(실제 4656만 + 약 20% 여유), `MapBuild.Budget.MaxParts` 20000 → 30000, `Config.Perf.Budgets.PartsMap` 10000 → 15000 · `PartsBuildings` 10000 → 5000(범주 예산 합 39,500 ≤ 전체 40,000 유지). 맵 파트를 줄이고 싶으면 `Config.Map.Forest.ClusterCount`(현재 990 ≈ 나무 12,888그루)를 낮추면 된다: 660 이면 나무 약 8,600그루(맵 파트 약 8,900).

**지형 생성이 2분을 넘으면(Studio 실측에서 넘는 경우) 줄이는 방법**(D-378 의 선택지와 같고 효과는 칸 수에 비례): (a) `Config.MapBuild.Terrain.ChunkColumns` 32 → 16(경계 칸 감소), (b) 육지 기복 밴드를 얇게(`MaxBandCells` 16 → 8 이나 평야 기복 진폭 `Heights.PlainAmplitude` 10 → 6 — 기복이 작은 타일은 Block 으로 끝난다), (c) 시간 분할 예산(`MapBuild` 의 `SliceBudgetSeconds`)을 늘려 서버 프레임 영향만 줄이기(총 시간은 그대로). 칸 수가 원인이라 (a)(b) 가 효과적이다.

### 서버 `[PERF] server` 한 줄

| 측정 시각 | 장면 | 인원 | t | players | hbAvgMs | hbMaxMs | hbSlow | primitives | instances | memMb | partsMap | partsBuildings | partsPieces | partsVehicles | partsBuilds | partsOther | remotePerSec | c.* (상위 카운터) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| | | | | | | | | | | | | | | | | | | |

### 클라이언트 `[PERF] client` 한 줄

| 측정 시각 | 장면 | 인원 | t | quality | frameAvgMs | frameMaxMs | frameP95Ms | slow | primitives | instances | memMb | recvKbps | debrisParts | c.* (상위 카운터) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| | | | | | | | | | | | | | | |

### 서버 장기 실행 점검

| 수명 주기 | 정리 경로와 점검 결과 |
|---|---|
| 플레이어 퇴장 | 스폰 작업과 캐릭터 연결을 해제하고 진영·전투·무기·포인트·소환·리모트 상태를 지운다. 데이터 서비스는 마지막 저장이 끝나면 접속 레코드를 비운다. 서버 이벤트의 해제된 콜백을 즉시 제거하도록 `Signal`을 수정했다. |
| 차량 파괴·디스폰 | 차량·탑승·소유 상태와 좌석 연결, 모델 및 무기·개조 상태를 정리한다. 잔해가 일찍 제거되면 대기 중인 제거 작업도 즉시 취소하도록 수정했다. |
| 건물·기지 파괴와 복구 | 복구 때 옛 조각 모델을 월드에서 떼고 삭제 작업으로 넘긴다. 비워진 파괴 작업과 잔해 전송 대기열을 확인했다. 전투 대상에서 벗어난 괴수의 건물 접촉 캐시를 명시적으로 지우도록 수정했다. |
| 잔해 | 서버는 제한된 전송 대기열을 비운다. 클라이언트 잔해는 만료 시간과 동시 개수 상한에 따라 제거한다. |
| 괴수 사망·부활 | 캐릭터별 연결, 감지·비행·괴수 상태를 해제한다. 이전 캐릭터의 지연 스폰은 세대 번호로 무효화한다. |
| 건설물 제거 | 모델과 설치 장부, 공간 격자, 경보 장치 및 마지막 알림 상태를 정리한다. |
| 파밍 지점 | 재충전 완료 때 소진 목록에서 지우고 기존 프롬프트를 다시 켠다. 맵을 다시 생성할 때 기존 프롬프트와 연결·태그·장부를 함께 정리한다. |
| 클랜 삭제 | 현재 서버의 클랜 레코드와 하위 채널, 사용자 연결·텍스트 소스를 제거한다. |
| 레이더 포착·락온 | 탑승 해제와 탐지 종료 시 락온을 정리한다. 표적 또는 운용자가 퇴장하면 락온을 즉시 지우고, 발송 대상에 남은 접속 종료 항목도 정리하도록 수정했다. |
| 미사일 소멸 | 수명 만료·충돌·발사자 퇴장 때 활성 테이블·순서 목록·발사자별 개수를 정리한다. 비행 중의 표적과 시각 효과 수신자 참조도 해당 투사체 레코드의 수명과 함께 끝난다. |

운영 서버의 `[UPTIME]` 로그는 `Config.Debug.Uptime.Enabled`로 켠다. 기본은 꺼짐이고 켜면 `IntervalSeconds` 간격으로 서버 메모리, 인스턴스 수, 물리 파트 수를 출력한다. 기본 간격은 300초다. `TrackConnections`는 `Janitor`에 등록한 활성 연결 수를 추가한다. Roblox 내부 연결과 `Janitor` 밖에서 직접 연결한 이벤트는 이 집계 범위에서 제외된다. [Roblox Stats](https://create.roblox.com/docs/reference/engine/classes/Stats)

재실행하려면 저장소 루트에서 `python tools/uptime/build_place.py`를 실행하고 `build/UptimeSoak.rbxlx`를 Studio로 연다. 명령 모음에서 `task.spawn(function() game:GetService("StudioTestService"):ExecuteMultiplayerTestAsync(2, "UptimeSoak") end)`를 실행하면 서버가 반복을 시작한다. 전용 장소에서 건물 복구·기지 재건·파밍 재충전 타이머는 1/1,800로 줄이고, 부활·진영 전환·차량 소환·잔해 제거 대기도 단축한다. 출력의 `[SOAK]`에 작업 횟수와 측정값이 남는다. [Roblox StudioTestService](https://create.roblox.com/docs/reference/engine/classes/StudioTestService/AddPlayers)

#### Studio 서버 실측 (2026-11-12)

상주 클라이언트 2명과 임시 접속 클라이언트 1명으로 실행했다. 맵 생성과 예열 1회를 마친 후 측정을 시작했다. 중간은 24회, 종료는 48회 뒤다. 각 표본은 그 시점의 작업을 끝내고 4초 기다린 뒤 찍었다.

| 항목 | 시작 | 중간 | 종료 |
|---|---:|---:|---:|
| 실제 경과(초) | 0.00 | 181.41 | 342.60 |
| 가속 환산(시간) | 0.00 | 90.70 | 171.30 |
| 서버 메모리(MB) | 1,562.30 | 1,897.44 | 1,305.63 |
| 전체 인스턴스 | 70,653 | 71,466 | 72,279 |
| 물리 파트 | 14,280 | 14,280 | 14,280 |
| 활성 `Janitor` 연결 | 917 | 917 | 917 |
| 플레이어 / 기본 차량 | 2 / 60 | 2 / 60 | 2 / 60 |
| 분할 건물·처리 작업·잔해 전송 대기 | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 |
| 괴수 접촉 캐시·레이더 락온·미사일·건설물 | 0 / 0 / 0 / 0 | 0 / 0 / 0 / 0 | 0 / 0 / 0 / 0 |

| 반복 작업 | 성공 | 실패 |
|---|---:|---:|
| 건물 파괴·자동 복구, 기지 반파·자동 재건 | 각각 49 | 0 |
| 차량 소환·파괴·잔해 제거 | 49 | 0 |
| 괴수 사망·부활, 진영 전환(민간인 ↔ 괴수) | 각각 49회 / 왕복 49회 | 0 |
| 레이더 탑승·포착·락온, 서버 미사일 발사·소멸, 락온 해제 | 49 | 0 |
| 파밍 지점 소진·재충전, 건설물 설치·철거 | 각각 49 | 0 |
| 추가 클라이언트 접속·퇴장, 클랜과 하위 채널 생성·삭제 | 각각 6 | 0 |

서버 메모리는 중간에 올랐다가 종료 때 시작보다 256.67MB 낮아졌다. 물리 파트, 추적 연결, 위 서비스의 정리 대기 항목은 세 표본에서 같은 수치였다. 전체 인스턴스는 추가 클라이언트 한 명이 입장·퇴장할 때마다 271개씩 늘었다. ProjectKaiju의 스크립트와 에셋을 뺀 빈 Studio 장소에서도 같은 `AddPlayers`·`LeaveTest` 절차에서 53,173 → 53,444개 및 53,491 → 53,762 → 54,033개로 늘었다. 해당 비교 구간의 물리 파트와 DataModel 하위 인스턴스 수는 그대로였다. 이 증가가 ProjectKaiju 없이도 발생하는 것을 확인했다. Studio 내부에서 어떤 객체를 보관하는지는 확인하지 못했다.

서버 Output에서 프로젝트 실행 오류는 관찰되지 않았다. 로컬 장소에서 DataStore를 메모리로 대체했다는 안내와 Studio `CornerRadius`·에셋 형식(`203785492`) 경고, 클라이언트의 Roblox 기본 UI `CreatorType` 오류가 나왔다. 가속 시험은 타이머로 진행되는 정리 작업과 접속 반복을 검증했다. 실제 운영 서버에서 며칠간 실행했을 때의 메모리와 영구 저장 동작은 미측정이다.

### 피드백 2차 최종 외형 검사 (2026-11-13)

Studio 서버+2클라이언트, 142종 근/원거리 검사 통과. 두 클라이언트 각각 1,632개 메시/CSG 사전 로드 실패 0건. 원거리 외형은 원본의 큰 파트 최대 6개와 투명 고정점 1개이며 상세·간략 합산 1,500파트 제한을 확인했다. 차량 삭제 후 대응 로컬 외형도 제거됐다. 이는 개별 장비 순회 검사이며 100대 동시 실측이라고 해석하지 않는다. 정적 최악 예산은 3,000/3,000(100%), 전체 20,683/40,000(52%)로 유지된다.

<!-- PERF-PASTE-END -->
