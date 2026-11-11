# 성능 보고 (13단계)

> 이 문서의 1~4절은 `lune run tools/perf/budget` 이 **설정(Config)과 맵 계획에서 계산한 상한·예상**을 쓴 것이다(측정값이 아니다). 같은 설정이면 같은 문서가 나온다(날짜 없음).
> 수치는 하나도 바꾸지 않았다. 5절은 Studio 실측을 붙여 넣는 칸이며, 도구를 다시 돌려도 5절의 붙여 넣은 내용은 보존된다.

## 1. 요약: 상위 병목 순위

점수 = 예상 ÷ 예산(1.0 이상이면 예산 초과 가능). 최악·상한 가정이라 실제 플레이에서는 이보다 낮다.

| 순위 | 병목 | 점수 | 근거 | 권고 |
|---|---|---|---|---|
| 1 | 분할 건물 조각 | 1.10 | 예상 13150 / 예산 12000 — 일반 건물 최악 12000 (조각 많은 30채 합과 MaxLivePieces 12000 중 작은 값) + 기지 구조물 전부 분할 1150 (MaxLivePieces 에 세지 않는다) | 분할 건물 조각이 가장 큰 변동 요인이다. MaxLivePieces·MaxFracturedBuildings 를 낮추거나, 거치 무기 개조(Mod)의 피해 배율을 낮춰 한 번에 부서지는 건물 수를 줄이는 것을 검토한다(밸런스라서 권고만). |
| 2 | 차량 파트 | 0.69 | 예상 2080 / 예산 3000 — 차량 상한 160대 × 최대 13 파트 | 차량 상한(Summon.MaxTotalVehicles)과 기본 차량 수(Default.MaxVehicles)가 파트 수를 정한다. 모바일은 원거리 차량이 스트리밍으로 빠지는지 Studio 에서 확인한다. |
| 3 | 전체 파트 수 | 0.64 | 범주 예상 합 25532 / 예산 40000 | 전체 파트 수는 범주 합이다. 초과하면 가장 점수가 높은 범주부터 본다. |
| 4 | 민간인 건설물 파트 | 0.60 | 예상 900 / 예산 1500 — 건설물 상한 300개 × 종류별 최대 3 파트 | 건설물 상한(Limits.MaxTotal)이 파트 수의 상한이다. 트립와이어는 기둥 파트가 더 붙는다. |
| 5 | 맵 파트(도로·나무·기지) | 0.60 | 예상 5951 / 예산 10000 — 도로 선분·다리 227 + 나무 5661 + 기지 구조물·패드 63 (계획 통계) | 나무·도로 조각 수가 대부분이다. 모바일에서 문제면 나무 파트를 합치거나(MeshPart 하나로) 표시 거리 밖은 스트리밍에 맡기는 쪽을 검토한다(수치는 바꾸지 않았다). |
| 6 | 건물 프록시 파트 | 0.35 | 예상 3451 / 예산 10000 — 건물 3451채 × 프록시 1파트(평소). 전부 분할되면 436895 조각(MaxLivePieces 가 막는다). MapBuild.Budget.MaxParts 20000 | 건물은 평소 프록시 파트 하나라서 수가 적다. 늘리기 전에 PartsBuildings 예산과 MapBuild.Budget.MaxParts 를 함께 본다. |

## 2. 정적 예산: 파트 수

| 범주 | 예상(최악) | 예산 | 비율 | 근거 |
|---|---|---|---|---|
| 맵 파트(도로·나무·기지) | 5951 | 10000 | 60% | 도로 선분·다리 227 + 나무 5661 + 기지 구조물·패드 63 (계획 통계) |
| 건물 프록시 파트 | 3451 | 10000 | 35% | 건물 3451채 × 프록시 1파트(평소). 전부 분할되면 436895 조각(MaxLivePieces 가 막는다). MapBuild.Budget.MaxParts 20000 |
| 분할 건물 조각 | 13150 | 12000 | 110% | 일반 건물 최악 12000 (조각 많은 30채 합과 MaxLivePieces 12000 중 작은 값) + 기지 구조물 전부 분할 1150 (MaxLivePieces 에 세지 않는다) |
| 차량 파트 | 2080 | 3000 | 69% | 차량 상한 160대 × 최대 13 파트 |
| 민간인 건설물 파트 | 900 | 1500 | 60% | 건설물 상한 300개 × 종류별 최대 3 파트 |
| 기타 파트 | 0 | 3000 | 0% | 정적으로 계산하지 않는다(캐릭터·방공 포탑·잔해 등) — Studio 실측으로 확인 |
| **전체** | 25532 | 40000 | 64% | 범주 예상의 합 |

- 건물이 전부 분할된다고 가정한 조각 수(3a 예상 파트 수): **436895**. 분할 건물 조각 상한(`Destruction.Fracture.MaxLivePieces`): **12000** (전체 분할 조각의 3%). 상한이 없으면 예산을 크게 넘으므로 이 상한은 필수다.
- 동시에 분할되는 일반 건물 수 상한(`MaxFracturedBuildings`): 30채. 조각이 가장 많은 건물부터 그만큼 분할돼도 합은 12000 조각이다.
- 기지 구조물 조각 수 추정: 기지 5곳 합계 1150, 기지 한 곳 평균 약 230 (구조물 크기·`Grid.StructureFloorHeight`·`Grid.PieceWidth` 로 BuildingManifest 격자를 가정). 기지 구조물은 `MaxLivePieces` 에 세지 않는다.
- 맵 파트 상한(`MapBuild.Budget.MaxParts`): 20000. 맵·건물 예상 합 9402.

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
| Clan.Tick | 1 | 1 | Config.Clan.TickInterval — 클랜 재조회·발행·복제 점검 |
| Data.Scheduler | 1 | 1 | Config.Data.SchedulerTick — 저장 스케줄러 점검 |
| Destruction.Check | 1 | 1 | Config.Destruction.CheckInterval — 건물·구조물 복구 시각 확인 |
| Farm.Refill | 2 | 0.5 | Config.Farm.Refill.CheckInterval — 파밍 지점 재충전 확인 |
| Vehicle.Default | 5 | 0.2 | Config.Vehicle.Default.CheckInterval — 기본 차량 방치·리스폰 타이머 |

### 리모트 호출 제한(플레이어 한 명이 한도까지 부를 때, 초당)

합계 **483** 회/초 (Names.Remote 전체 60개 — 서버→클라이언트 방송 리모트도 기본값으로 들어 있어 과대 추정이다. 개별 설정이 없으면 기본 20). 서버 전체 예산 `Perf.Budgets.RemoteCallsPerSecond` = 400 와 비교하려면 이 값에 접속 인원을 곱해 보아야 하지만, 실제 호출은 한도보다 훨씬 적다(실측 `remotePerSec` 로 확인).

| 리모트 | 초당 한도 |
|---|---|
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
| Faction.CountsChanged | 20 |
| Faction.GetState | 1 |
| Faction.Select | 1 |
| Farm.GetState | 1 |
| Farm.Result | 20 |
| Farm.State | 20 |
| Mod.GetState | 1 |
| Mod.Install | 1 |
| Monster.Attack | 4 |
| Monster.GetState | 1 |
| Monster.Select | 2 |
| Monster.State | 20 |
| Monster.ToggleFlight | 3 |
| Projectile.Ended | 20 |
| Projectile.Spawned | 20 |
| Radio.GetState | 1 |
| Radio.JoinClanChannel | 2 |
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
| Vehicle.Exit | 3 |
| Vehicle.Fire | 12 |
| Vehicle.GetState | 1 |
| Vehicle.Reload | 2 |
| Vehicle.Summon | 1 |
| Vehicle.WeaponGetState | 1 |
| Vehicle.WeaponState | 20 |

## 4. 권고 (수치는 바꾸지 않았다)

- **분할 건물 조각**: 분할 건물 조각이 가장 큰 변동 요인이다. MaxLivePieces·MaxFracturedBuildings 를 낮추거나, 거치 무기 개조(Mod)의 피해 배율을 낮춰 한 번에 부서지는 건물 수를 줄이는 것을 검토한다(밸런스라서 권고만).
- **차량 파트**: 차량 상한(Summon.MaxTotalVehicles)과 기본 차량 수(Default.MaxVehicles)가 파트 수를 정한다. 모바일은 원거리 차량이 스트리밍으로 빠지는지 Studio 에서 확인한다.
- **전체 파트 수**: 전체 파트 수는 범주 합이다. 초과하면 가장 점수가 높은 범주부터 본다.
- **민간인 건설물 파트**: 건설물 상한(Limits.MaxTotal)이 파트 수의 상한이다. 트립와이어는 기둥 파트가 더 붙는다.
- **맵 파트(도로·나무·기지)**: 나무·도로 조각 수가 대부분이다. 모바일에서 문제면 나무 파트를 합치거나(MeshPart 하나로) 표시 거리 밖은 스트리밍에 맡기는 쪽을 검토한다(수치는 바꾸지 않았다).
- **건물 프록시 파트**: 건물은 평소 프록시 파트 하나라서 수가 적다. 늘리기 전에 PartsBuildings 예산과 MapBuild.Budget.MaxParts 를 함께 본다.
- **Heartbeat 누적기 간격**: 간격이 0.25초 이하인 누적기가 여럿이면 같은 간격끼리 한 틱에 모으는 것을 검토한다(동작은 그대로, 틱 수만 줄인다). 실측에서 `hbAvgMs` 가 문제일 때만.
- **거치 무기(차량 무기 개조) 피해 배율**: 건물 피해가 크면 한 번에 분할되는 건물 수가 늘어 조각 수가 급증한다. 배율을 낮추는 것은 밸런스 결정이라 여기서는 권고만 한다.
- **스트리밍·이름표 거리**: 스트리밍 반경은 클라이언트가 바꿀 수 없다(서버 설정). 이름표(BillboardGui)는 서버가 만드는 플레이스홀더라 거리 제한 대상이 없다 — 필요하면 서버 쪽 `StreamingTargetRadius` 조정을 검토한다.

## 5. Studio 실측 붙여넣기

Studio 에서 `Config.Debug.Perf.ServerLog`·`ClientLog` 를 `true` 로 켜고 플레이한 뒤 Output 에서 `[PERF]` 로 걸러 아래 표에 붙여 넣는다. Claude 가 `PerfReport.rank` 로 순위를 다시 계산한다.

<!-- PERF-PASTE-BEGIN -->

### 서버 `[PERF] server` 한 줄

| 측정 시각 | 장면 | 인원 | t | players | hbAvgMs | hbMaxMs | hbSlow | primitives | instances | memMb | partsMap | partsBuildings | partsPieces | partsVehicles | partsBuilds | partsOther | remotePerSec | c.* (상위 카운터) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| | | | | | | | | | | | | | | | | | | |

### 클라이언트 `[PERF] client` 한 줄

| 측정 시각 | 장면 | 인원 | t | quality | frameAvgMs | frameMaxMs | frameP95Ms | slow | primitives | instances | memMb | recvKbps | debrisParts | c.* (상위 카운터) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| | | | | | | | | | | | | | | |

<!-- PERF-PASTE-END -->
