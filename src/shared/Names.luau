--!strict
-- [순수 데이터] 서버/클라이언트가 같이 쓰는 이름 상수. 문자열 오타를 막으려고 한 곳에 모은다.
-- 새 이름은 해당 섹션에 추가한다. 같은 섹션 안에서 값이 중복되면 tests/unit/names.spec 가 실패한다.

return {
	Child = { HeldWeapon = "HeldWeapon" },
	-- 진영 식별자. Config/Logic 의 표 키와 같은 문자열을 쓴다.
	Faction = {
		Monster = "Monster",
		Military = "Military",
		Civilian = "Civilian",
	},

	-- Player / Character / Instance 에 설정하는 Attribute 이름
	-- (포인트·해금·업그레이드는 Attribute 로 복제하지 않는다: 다른 플레이어에게도 보인다. 2a단계 D-035)
	Attr = {
		DevToolsInputActive = "DevToolsInputActive", -- 로컬 Player: F8 조작 중 게임 무기 입력 보류
		DesktopScoped = "DesktopScoped", -- 로컬 Player: 정밀 조준 상태
		BinocularInUse = "BinocularInUse", -- 로컬 플레이어: 망원경 조작 중
		EquipmentAppearance = "EquipmentAppearance", -- 차량 차체에 적용할 외형 ID
		EquipmentMuzzle = "EquipmentMuzzle", -- 외형 좌표계 포신/발사관 끝
		EquipmentMuzzleHull = "EquipmentMuzzleHull", -- 포신이 합쳐진 외형의 발사 원점 보정에 쓰는 경계 크기
		EquipmentMuzzleYaw = "EquipmentMuzzleYaw", -- 차체 기준 포탑 회전축
		EquipmentMuzzlePitch = "EquipmentMuzzlePitch", -- 차체 기준 포신 회전축
		EquipmentPartCount = "EquipmentPartCount", -- 저장된 외형 사본의 BasePart 수
		Faction = "Faction", -- Player, Character: 현재 진영(string). 진영 미선택이면 Player 에는 설정되지 않는다(nil)
		SpawnPhase = "SpawnPhase", -- Player: 스폰 단계(string, Logic/SpawnFlow.Phase 값). 서버만 설정, 클라이언트는 읽기만
		SpawnAt = "SpawnAt", -- Player: 스폰 가능 시각(number, workspace:GetServerTimeNow() 기준). 대기 중이 아니면 0
		OwnerUserId = "OwnerUserId", -- 플레이어 소유 Instance(차량·건설물 등)의 소유자 UserId(number). 10단계 파밍 정리가 사용
		ClanId = "ClanId", -- Player: 활성 클랜 ID(string, 현재 진영의 슬롯 클랜 — 검증된 것만). 없으면 설정되지 않는다(nil). 서버만 설정(2b, 공개 정보)
		ClanName = "ClanName", -- Player: 활성 클랜 이름(string, 필터 통과본). ClanId 와 함께 설정·삭제된다(2b, 공개 정보)
		MapReady = "MapReady", -- Workspace: 맵 생성이 끝났고 스폰 공급자가 등록되었는가(boolean). 3b 가 서버 시작 시 설정(준비 완료 게이트)
		MapPlanHash = "MapPlanHash", -- Workspace: 사용한 맵 계획의 Hash(string, 3a MapPlan). 3b 가 설정
		TerrainBakeKey = "TerrainBakeKey", -- Workspace: 지형을 만들 때 쓴 계획 Hash + 지형 설정의 열쇠(string, D-406). 구운 지형이 든 장소 파일에 저장되고, 서버가 이번 열쇠와 같으면 지형 쓰기를 건너뛴다
		BuildingId = "BuildingId", -- 맵 건물 인스턴스: 계획의 Building.Id(string). 9단계 manifest 의 건물 이름과 연결(3b 가 설정)
		BaseId = "BaseId", -- 기지 구조물·패드 인스턴스: 계획의 Base.Id(string). 8단계가 기지별 HP·방공을 묶는 키(3b 가 설정)
		PadId = "PadId", -- 기지 패드 인스턴스: 계획의 패드 Id(string)(3b 가 설정)
		MapProgress = "MapProgress", -- Workspace: 맵 생성 진행률(number 0~1). 서버가 Config.MapBuild.Run.ProgressPublishInterval 이상 간격으로 갱신, 클라이언트는 읽기만(3b)
		MapFailed = "MapFailed", -- Workspace: 맵 생성이 실패한 단계 이름(string: "Plan"|"Terrain"|"Instances"|"Timeout"|"Finish"). 성공이면 설정되지 않는다(nil). 이때 임시 패드가 유지된다(3b)
		AntiAirHealth = "AntiAirHealth",
		AntiAirMaxHealth = "AntiAirMaxHealth",
		StructureId = "StructureId", -- 기지 구조물 인스턴스: 계획의 Structure.Id("<BaseId>/<이름>", string). 8단계가 구조물 HP 를 이 키로 묶는다(3b 가 설정)
		EquippedWeapon = "EquippedWeapon", -- Character: 지금 손에 든 무기 ID(string, 4단계 WeaponService 가 설정). 들고 있지 않으면 설정되지 않는다(nil). 모든 클라이언트가 읽을 수 있다
		-- 5a단계 괴수(MonsterService 가 괴수 캐릭터에 설정, 모든 클라이언트가 읽을 수 있다. 인간 캐릭터에는 없다). 5b 감지·9단계 건물 파괴가 의존한다.
		MonsterId = "MonsterId", -- Character: 괴수 ID(string, 예 "Bio_Land_T1" = Names.Item)
		MonsterBodySize = "MonsterBodySize", -- Character: 실제 괴수 외형의 경계 크기(Vector3)
		KaijuAbilityEndsAt = "KaijuAbilityEndsAt",
		KaijuAbilitySeq = "KaijuAbilitySeq",
		KaijuMotionLocked = "KaijuMotionLocked",
		KaijuSubmerged = "KaijuSubmerged",
		KaijuPhased = "KaijuPhased",
		KaijuDisguised = "KaijuDisguised",
		KaijuBodySwap = "KaijuBodySwap",
		KaijuMimicVehicle = "KaijuMimicVehicle",
		KaijuEmpUntil = "KaijuEmpUntil",
		MonsterFamily = "MonsterFamily", -- Character: 계열(string "Bio" | "NonBio")
		MonsterHabitat = "MonsterHabitat", -- Character: 서식지(string "Land" | "Sea" | "Air")
		MonsterTier = "MonsterTier", -- Character: 단계(number, 1~)
		DetectionRange = "DetectionRange", -- Character: 지금 감지 범위(number, studs. 업그레이드·서식지 반영. 5b 감지 공유가 읽는다)
		MonsterAttackCooldown = "MonsterAttackCooldown", -- Character: 지금 공격 간격(number, 초. 환경·업그레이드 반영. 클라이언트 쿨다운 표시용)
		MonsterWade = "MonsterWade", -- Character: 육지형 물 건너기 상태(string "Dry" | "River" | "Shallow" | "Deep", Logic/Wading.State). 서버(MonsterService)가 바뀔 때만 쓴다. 클라이언트 괴수 모션(KaijuRigController)이 물속 걷기에 쓴다(표시 전용)
		MonsterOffWater = "MonsterOffWater", -- Character: 바다형이 육지에 올라와 불이익 중인가(boolean). 아니면 false
		MonsterAttackSeq = "MonsterAttackSeq", -- Character: 서버가 받아들인 공격 횟수(number, 증가만). 바뀌면 모든 클라이언트가 공격 이펙트를 보여 준다
		-- 5b단계 감지 공유·항공형 비행(docs/stages/stage-5b.md §5)
		MonsterFlying = "MonsterFlying", -- Character: 괴수가 지금 비행 중인가(boolean). 서버(FlightService)만 설정한다. 항공형이 아니거나 한 번도 뜨지 않았으면 nil/false. 클라이언트 FlightController 가 이 값에 반응해 제약을 만들고 지운다
		MonsterFlightSpeed = "MonsterFlightSpeed", -- Character: 비행 수평 최고 속도(number, studs/초). 서버가 이륙 때 MonsterFlying 보다 먼저 설정(= Flight.limits(cfg, 능력치 WalkSpeed).Horizontal). 클라이언트 FlightController 가 목표 속도에 쓴다(지상 속도 배율의 영향을 받지 않는다)
		MonsterFlightBaseY = "MonsterFlightBaseY", -- Character: 비행 고도의 기준 높이(number, studs). 서버가 이륙 때 MonsterFlying 보다 먼저 설정(이륙 자리의 계획 지면 높이 getGroundYAt, 베일만 평지 GroundY, 계획이 없으면 이륙 순간 루트 높이). 고도 = 루트 Y - 이 값. 서버 점검·클라이언트 HUD·고도 제한이 같은 값을 쓴다
		DetectionScale = "DetectionScale", -- 차량 Model 또는 캐릭터 Model: 괴수 감지 거리 배율(number, 없으면 1). 10단계 반사판 개조가 1 미만 값을 설정한다(5b 는 읽기만). 서버가 쓰고 서버만 읽는다
		-- 6a단계 차량 공통(docs/stages/stage-6a.md §5). 차량 Model 의 Attribute 는 VehicleService 만 쓴다(모든 클라이언트가 읽을 수 있다). OwnerUserId(위)도 차량 Model 에 쓴다(소유자 있는 소환 차량만, 맵 기본 차량은 nil)
		VehicleHideOccupants = "VehicleHideOccupants",
		VehicleId = "VehicleId", -- 차량 Model: 차량 ID(string, Names.Item 값 = Data/Vehicles 의 키 = 에셋 ID)
		VehicleHealth = "VehicleHealth", -- 차량 Model: 지금 내구도(number, 0 이상 VehicleMaxHealth 이하). 서버(VehicleService)만 쓴다. 0 이면 파괴됨(잔해 제거 전)
		VehicleMaxHealth = "VehicleMaxHealth", -- 차량 Model: 최대 내구도(number, > 0). 10단계 체력 개조는 VehicleService.setHealthScale 로 바꾼다
		VehicleDefault = "VehicleDefault", -- 차량 Model: 맵 기본 스폰 차량인가(boolean, 소환 규칙과 무관). 소환 차량에는 설정되지 않는다(nil)
		VehicleDriver = "VehicleDriver", -- 차량 Model: 지금 운전석에 앉은 플레이어의 UserId(number). 운전자가 없으면 설정되지 않는다(nil)
		VehicleSpeedScale = "VehicleSpeedScale", -- 차량 Model: 최고 속도 배율(number, 없으면 1). 서버 속도 점검·클라이언트 주행이 곱한다. 10단계 속도 개조가 VehicleService.setSpeedScale 로 바꾼다
		VehicleSeatRole = "VehicleSeatRole", -- 좌석 파트(Seat/VehicleSeat): 역할(string "Driver" | "Passenger"). VehicleService 가 차량을 만들 때 설정
		FlareCount = "FlareCount", -- 차량 Model: 남은 플레어 개수(number, D-394). FlareService 만 쓴다(운전자가 앉을 때·쏠 때·재보급 때). 대상 기종이 아니면 설정되지 않는다(nil)
		FlareReadyAt = "FlareReadyAt", -- 차량 Model: 다음 플레어를 쏠 수 있는 서버 시각(number, workspace:GetServerTimeNow 기준, D-394). FlareCount 와 함께 쓰인다
		-- 6b단계 차량 무기(docs/stages/stage-6b.md §5). 차량 Model 의 포탑 방향(시각 전용, VehicleWeaponService 만 쓴다, 모든 클라이언트가 읽는다). 차체 기준 도(degree)
		TurretYaw = "TurretYaw", -- 차량 Model: 포탑 방위(number, 0 = 차체 앞, 양수 = 오른쪽). 포탑이 없는 차량에는 설정되지 않는다(nil)
		TurretPitch = "TurretPitch", -- 차량 Model: 포탑 고각(number, 0 = 수평, 양수 = 위쪽). TurretYaw 와 함께 설정된다
		-- 8단계 기지 구조물 HP·반파·재건(docs/stages/stage-8.md §5). BaseService 만 쓴다(모든 클라이언트가 읽을 수 있다). 값은 서버 메모리가 정본이고 Attribute 는 표시용(스로틀: Config.Base.Publish)
		StructureHpRatio = "StructureHpRatio", -- 기지 구조물 인스턴스(Tag.BaseStructure): 지금 HP / 최대 HP(number 0~1, Config.Base.Publish.RatioStep 단위로 반올림). 구조물이 0 이어도 인스턴스는 남는다(조각 파괴는 9단계)
		BaseState = "BaseState", -- 기지 폴더(Workspace.Map.Bases.<BaseId>): 기지 상태(string, Names.BaseState 값). 상태가 바뀔 때 즉시 쓴다. 접속 늦은 군인이 읽는다
		BaseHpRatio = "BaseHpRatio", -- 기지 폴더: 구조물 HP 합계 / 최대 합계(number 0~1, RatioStep 단위·MinInterval 스로틀)
		BaseRebuildAt = "BaseRebuildAt", -- 기지 폴더: 재건 시각(number, workspace:GetServerTimeNow() 기준). 반파가 아니면 0
		-- 10a단계 파밍(docs/stages/stage-10a.md §5). 서버(VehicleService)만 쓴다
		VehicleFarmed = "VehicleFarmed", -- 차량 Model: 파밍 권리로 소환한 차량이면 소유자 장부의 세대 번호(number, 1 이상). 포인트 해금으로 소환했거나 맵 기본 차량이면 설정되지 않는다(nil). 파괴되면 FarmService 가 그 권리 1개를 지운다
		-- 10b단계 건설·개조(docs/stages/stage-10b.md §5). 서버(BuildService·ModService)만 쓴다(모든 클라이언트가 읽을 수 있다)
		BuildId = "BuildId", -- 건설물 Model: 건설물 식별자(string, "B<번호>" 서버 전역 유일). 철거 요청·피해 입력이 이 키로 장부를 찾는다
		BuildKind = "BuildKind", -- 건설물 Model: 종류(string, Names.BuildKind 값)
		RefineryVehicle = "RefineryVehicle", -- 차량 Model: 정제소에서 소환한 군 차량이면 true(D-403). 개조 대상 판정(ModService)이 민간인이 소환한 차량으로 본다
		BuildHpRatio = "BuildHpRatio", -- 건설물 Model: 지금 HP / 최대 HP(number 0~1, Config.Build.Publish.RatioStep 단위로 반올림). 서버 메모리 장부가 정본이고 이것은 표시용
		VehicleMods = "VehicleMods", -- 차량 Model: 설치된 개조 부품 ID 목록(string, 쉼표로 이은 Names.Item Mod_* 값, Data/Mods.List 순서. 없으면 설정되지 않는다 = nil). 클라이언트 차고 창 '개조' 탭·위장막 칠하기가 읽는다
		MountedWeapon = "MountedWeapon", -- 차량 Model: 거치한 차량 무기 ID(string, Names.VehicleWeapon 의 민간 거치 무기). Mod_WeaponMount 가 설치된 차량에만. 6b VehicleWeaponService·클라이언트 VehicleWeaponController 가 무기 없는 차량의 슬롯 1 로 읽는다
		CamoColor = "CamoColor", -- 차량 Model: 위장막 색(Color3). Mod_Camo 가 설치된 차량에만, ModService 가 지면 샘플링 결과로 쓴다. 클라이언트가 로컬로만 차체를 칠한다(서버 파트·게임 효과 변경 없음)
		CamoMaterial = "CamoMaterial", -- 차량 Model: 위장막 재질(string, Enum.Material 항목 이름. Config.Mod.Camo.Materials 의 키만). CamoColor 와 함께 쓴다
	},

	-- CollectionService 태그
	Tag = {
		PlaceholderNameplate = "PlaceholderNameplate", -- 플레이스홀더 이름표의 모바일 표시 조정
		Window = "Window", -- 차량의 총기 관통 영역
		Farmed = "Farmed", -- 파밍으로 얻은 아이템/차량/부품. 진영 전환·사망 시 10단계가 정리한다(docs/stages/stage-1.md §8)
		MapBuilding = "MapBuilding", -- 맵 건물(도시 건물·집) 인스턴스(3b 가 부여, 9단계 파괴 대상 수집용)
		BaseStructure = "BaseStructure", -- 기지 구조물 인스턴스(3b 가 부여, 8단계 HP 합계·9단계 파괴 대상 수집용)
		BasePad = "BasePad", -- 기지 패드·함선 소환 표식·방공 자리 인스턴스(3b 가 부여, 6·7·8단계 수집용)
		CombatDummy = "CombatDummy", -- Studio 확인용 더미 표적 Model(4단계 CombatDummyService 가 부여). 모든 진영의 적이고 포인트를 주지 않는다(피아 판정 우회)
		Monster = "Monster", -- 괴수 캐릭터 Model(5a MonsterService 가 부여). 5b 감지 공유·9단계 건물 파괴가 CollectionService:GetTagged 로 수집한다
		MonsterBody = "MonsterBody", -- 괴수 몸 파트(BasePart, 5a 가 모든 몸 파트에 부여). 9단계 건물 파괴가 접촉 감지에 쓴다
		Vehicle = "Vehicle", -- 차량 Model(6단계가 맵 기본 차량·소환 차량에 부여, 7단계 함선·항공기도 같다). 5b 감지 공유가 "좌석의 조상 Model 에 이 태그가 있으면 차량 전체가 감지 대상"으로 쓴다
		BuildingPiece = "BuildingPiece", -- 건물·기지 구조물 조각 파트(9a DestructionService 가 분할 때 부여. Attr.BuildingId 또는 Attr.StructureId 가 소속을 알려 준다). 프록시 파트의 Tag.MapBuilding·Tag.BaseStructure 는 그대로 둔다
		FarmSite = "FarmSite", -- 파밍 지점(마을 집 프록시 파트, 10a FarmService 가 부여). Tag.MapBuilding·Attr.BuildingId 는 그대로 둔다
		PlayerBuild = "PlayerBuild", -- 민간인 건설물 Model(벽·감압판·트립와이어, 10b BuildService 가 부여). Attr.BuildId·BuildKind·OwnerUserId 가 붙는다. 9a 건물 파괴 대상이 아니다(Tag.MapBuilding·BaseStructure 아님)
		AntiAirTurret = "AntiAirTurret", -- 기지 방공 포탑 Model(8단계 AntiAirService 가 부여). HP 가 없고 구조물이 아니다(Tag.BaseStructure 아님) — 9단계 건물 파괴·괴수 근접이 이 태그를 대상에서 뺀다
	},

	-- 리모트 이름(Net.event / Net.func 에 사용). "영역.동작" 형식.
	Remote = {
		FactionSelect = "Faction.Select", -- RemoteFunction, 클라이언트→서버: 진영 선택/전환 요청
		FactionGetState = "Faction.GetState", -- RemoteFunction, 클라이언트→서버: 인원 집계 초기 상태 조회
		FactionCountsChanged = "Faction.CountsChanged", -- RemoteEvent, 서버→모든 클라이언트: 인원 집계 방송
		ShopPurchase = "Shop.Purchase", -- RemoteFunction, 클라이언트→서버: 상품 구매 요청 (itemId) → (ok, code)
		ShopUpgrade = "Shop.Upgrade", -- RemoteFunction, 클라이언트→서버: 괴수 업그레이드 요청 (monsterId, upgradeId) → (ok, code)
		DataGetProfile = "Data.GetProfile", -- RemoteFunction, 클라이언트→서버: 내 프로필 보기(ClientView) 조회. 로드 전이면 nil
		DataProfileChanged = "Data.ProfileChanged", -- RemoteEvent, 서버→해당 본인 클라이언트만: 프로필 보기 갱신(ClientView)
		ClanGetState = "Clan.GetState", -- RemoteFunction, 클라이언트→서버: 내 클랜 상태(ClanState) 조회. 로드 전이면 nil
		ClanStateChanged = "Clan.StateChanged", -- RemoteEvent, 서버→해당 본인 클라이언트만: 클랜 상태 갱신(ClanState, Seq)
		ClanCreate = "Clan.Create", -- RemoteFunction, 클라이언트→서버: (faction, name) → (ok, code)
		ClanJoin = "Clan.Join", -- RemoteFunction, 클라이언트→서버: (faction, clanId) → (ok, code)
		ClanJoinByName = "Clan.JoinByName", -- RemoteFunction, 클라이언트→서버: (faction, name) → (ok, code)
		ClanLeave = "Clan.Leave", -- RemoteFunction, 클라이언트→서버: (faction) → (ok, code)
		ClanDelete = "Clan.Delete", -- RemoteFunction, 클라이언트→서버: (faction) → (ok, code). 클랜장만
		ClanAddChannel = "Clan.AddChannel", -- RemoteFunction, 클라이언트→서버: (faction, name) → (ok, code)
		ClanRemoveChannel = "Clan.RemoveChannel", -- RemoteFunction, 클라이언트→서버: (faction, channelId) → (ok, code)
		CombatFire = "Combat.Fire", -- RemoteEvent, 클라이언트→서버: 발사 의도 (slot: integer, direction: Vector3 단위벡터, clientTime: number, seq: integer). 응답 없음
		CombatReload = "Combat.Reload", -- RemoteEvent, 클라이언트→서버: 재장전 요청 (slot: integer)
		CombatEquip = "Combat.Equip", -- RemoteEvent, 클라이언트→서버: 무기 장착 요청 (slot: integer)
		CombatGetState = "Combat.GetState", -- RemoteFunction, 클라이언트→서버: 내 무기 상태 스냅샷 조회 → Snapshot?
		CombatState = "Combat.State", -- RemoteEvent, 서버→해당 본인 클라이언트만: 무기 상태 스냅샷(Seq 로 순서 보장)
		CombatFx = "Combat.Fx", -- RemoteEvent, 서버→사격자 주변(FxRadius 안) 클라이언트만(사격자 본인 제외): 총구 섬광·탄도 선 표시용
		CombatHit = "Combat.Hit", -- RemoteEvent, 서버→사격자 본인만: 피격 확인(히트 마커)
		MonsterSelect = "Monster.Select", -- RemoteFunction, 클라이언트→서버: 다음 스폰에 쓸 괴수 선택·확정 (monsterId) → (ok, code)
		MonsterGetState = "Monster.GetState", -- RemoteFunction, 클라이언트→서버: 내 괴수 선택 상태 스냅샷 조회 → Snapshot?
		MonsterState = "Monster.State", -- RemoteEvent, 서버→해당 본인 클라이언트만: 괴수 선택 상태 스냅샷(Seq 로 순서 보장)
		MonsterAttack = "Monster.Attack", -- RemoteEvent, 클라이언트→서버: 근접 공격 의도 (direction: Vector3 단위벡터). 응답 없음
		MonsterToggleFlight = "Monster.ToggleFlight", -- RemoteEvent, 클라이언트→서버: 비행/착륙 전환 요청(인자 없음). 응답 없음(결과는 Character Attribute MonsterFlying)
		KaijuAbility = "Monster.Ability",
		DetectionState = "Detection.State", -- RemoteEvent, 서버→괴수 진영 클라이언트만: 감지된 인간 대상 전체 ({ Seq, Targets = { { Id, Instance, IsVehicle } } }, Seq 로 순서 보장)
		VehicleSummon = "Vehicle.Summon", -- RemoteFunction, 클라이언트→서버: 차량 소환 요청 (itemId) → (ok, code). 6a
		VehicleGear = "Vehicle.Gear", -- RemoteEvent: 헬기·전투기 운전자의 착륙장치 전환
		VehicleBoard = "Vehicle.Board", -- RemoteFunction: 모델·역할·조준점, 서버 거리·진영·시선·점유 검증
		VehicleExit = "Vehicle.Exit", -- RemoteEvent, 클라이언트→서버: 하차 요청(인자 없음, 터치 하차 버튼). 응답 없음(결과 = Humanoid.SeatPart 가 nil 이 됨). 6a
		VehicleGetState = "Vehicle.GetState", -- RemoteFunction, 클라이언트→서버: 소환 창용 상태 스냅샷(패드 상태·쿨다운·현재 소환 차량) 조회 → Snapshot?. 6a
		-- 6b단계 차량 무기·투사체(docs/stages/stage-6b.md §6)
		EquipmentRifle = "Equipment.SelectRifle", -- RemoteFunction: 해금한 군 소총 장착
		EquipmentPreview = "Equipment.Preview", -- RemoteFunction: 현재 플레이어에게 외형 복제 한 개 제공
		VehicleFire = "Vehicle.Fire", -- RemoteEvent, 클라이언트→서버: 차량 무기 발사 의도 (slot: integer, direction: Vector3 단위벡터, clientTime: number, seq: integer). 응답 없음
		VehicleReload = "Vehicle.Reload", -- RemoteEvent, 클라이언트→서버: 차량 무기 재장전 요청 (slot: integer)
		VehicleAim = "Vehicle.Aim", -- RemoteEvent, 클라이언트→서버: 포탑 조준 방향(시각용) (direction: Vector3 단위벡터). 서버가 한계 안으로 잘라 Attr TurretYaw/TurretPitch 에 쓴다
		VehicleWeaponGetState = "Vehicle.WeaponGetState", -- RemoteFunction, 클라이언트→서버: 내가 운전 중인 차량의 무기 상태 스냅샷 조회 → WeaponSnapshot?
		VehicleWeaponState = "Vehicle.WeaponState", -- RemoteEvent, 서버→현재 운전자 본인만: 차량 무기 상태 스냅샷(Seq 로 순서 보장)
		ProjectileSpawned = "Projectile.Spawned", -- RemoteEvent, 서버→투사체 궤적 주변(FxRadius 안) 클라이언트만(발사자 본인 제외): 투사체 발사 (Id, WeaponId, 원점, 속도, 중력, 수명, 서버 시각)
		ProjectileEnded = "Projectile.Ended", -- RemoteEvent, 서버→Spawned 를 받은 사람 + 폭발 지점 주변 + 발사자 본인: 투사체 끝(폭발) (Id, 위치, 폭발 반경, WeaponId, FireSeq?)
		-- 7a단계 함선(docs/stages/stage-7a.md §6)
		ShipGetNavMask = "Ship.GetNavMask", -- RemoteFunction, 클라이언트→서버: 항행 마스크(Logic/NavPack.Packed, 1비트/셀) 조회 → Packed? (인자 없음. 서버가 한 번 만들어 캐시. 맵 계획이 없으면 nil)
		-- 7b단계 항모 스폰 지점 선택(docs/stages/stage-7b.md §6)
		SpawnGetChoices = "Spawn.GetChoices", -- RemoteFunction, 클라이언트→서버: 스폰 선택 상태(Seq·현재 선택·선택 가능한 아군 항모 목록) 조회 → ChoicesSnapshot?. 군대가 아니면 nil. 인자 없음(있어도 무시)
		SpawnSetChoice = "Spawn.SetChoice", -- RemoteFunction, 클라이언트→서버: 부활 위치 선택 (choice: string? — nil = 기지(자동), 문자열 = 항모 식별자) → (ok, code, current?). 서버가 검증·확정
		SpawnChoiceChanged = "Spawn.ChoiceChanged", -- RemoteEvent, 서버→해당 본인 클라이언트만: 서버가 선택을 바꿨음을 알림 ({ Seq, Current = nil, Reason }). 선택한 항모가 사라져 기지로 되돌렸을 때만
		-- 8단계 기지 반파·재건 알림(docs/stages/stage-8.md §6)
		DestructionDebris = "Destruction.Debris", -- RemoteEvent, 서버→조각이 떨어진 자리 주변(Config.Destruction.Debris.RecipientRadius 안) 클라이언트만: 잔해 연출 ({ Seq, Yaw, GroundY, Color = { r, g, b }(배열 [1]~[3], 0~255), Dir = { x, y, z }(이름 키), Total, Pieces = { x, y, z, sx, sy, sz, ... 6개씩 평평한 배열 } }). 응답 없음, 클라이언트는 아무것도 확정하지 않는다(9a)
		-- 10a단계 파밍(docs/stages/stage-10a.md §6). 파밍 지점 상호작용은 리모트가 아니라 ProximityPrompt.Triggered(서버 이벤트)이고, 민간 차량 소환은 기존 Vehicle.Summon 을 쓴다
		FarmGetState = "Farm.GetState", -- RemoteFunction, 클라이언트→서버: 차고 창용 스냅샷(내 파밍 장부·소환 쿨다운·현재 소환 차량) 조회 → Snapshot?. 민간인·살아 있음이 아니면 nil
		FarmState = "Farm.State", -- RemoteEvent, 서버→해당 본인 클라이언트만: 파밍 장부가 바뀌었음(Snapshot, Seq 로 순서 보장)
		FarmResult = "Farm.Result", -- RemoteEvent, 서버→해당 본인 클라이언트만: 파밍 결과 토스트 ({ Kind: Names.FarmResult 값, ItemId: string?, Code: string }). 응답 없음
		-- 10b단계 건설·경보·개조(docs/stages/stage-10b.md §6)
		BuildGetState = "Build.GetState", -- RemoteFunction, 클라이언트→서버: 건설 메뉴용 스냅샷(내 종류별 개수·설치 쿨다운) 조회 → Snapshot?. 민간인·살아 있음이 아니면 nil. 인자 없음(있어도 무시)
		BuildPlace = "Build.Place", -- RemoteFunction, 클라이언트→서버: 설치 요청 (kind: string, x: number, z: number, yaw: number) → (ok, code, id?). y 는 받지 않는다(서버가 지면 Raycast)
		BuildRemove = "Build.Remove", -- RemoteFunction, 클라이언트→서버: 철거 요청 (id: string) → (ok, code). 설치자만
		BuildAlarm = "Build.Alarm", -- RemoteEvent, 서버→경보 수신자(설치자 + 같은 클랜 온라인 멤버)만: 경보 알림 ({ DeviceId: string, Kind: string, X: number, Z: number, ServerTime: number }). 응답 없음
		-- D-403 민간인 정제소(Services/RefineryService). 모든 판정(거리·진영·해금·포인트·북마크 상한)은 서버가 한다 — 클라이언트는 정제소 Id·차량 Id·금액·북마크 여부만 보낸다.
		RefineryGetState = "Refinery.GetState", -- RemoteFunction, 클라이언트→서버: 정제소 창·소환 탭용 스냅샷 조회 (refineryId: string?(상세를 볼 정제소)) → Snapshot?. 민간인이 아니면 nil
		RefineryDonate = "Refinery.Donate", -- RemoteFunction, 클라이언트→서버: 해금 모금 기부 (refineryId: string, vehicleId: string, amount: number) → (ok, code, accepted?)
		RefineryBookmark = "Refinery.Bookmark", -- RemoteFunction, 클라이언트→서버: 북마크 설정·해제 (refineryId: string, on: boolean) → (ok, code)
		RefinerySummon = "Refinery.Summon", -- RemoteFunction, 클라이언트→서버: 정제소 소환 (refineryId: string, vehicleId: string) → (ok, code)
		RefineryOpen = "Refinery.Open", -- RemoteEvent, 서버→해당 본인 클라이언트만: 정제소 상호작용(ProximityPrompt)이 통과했으니 창을 열어라 ({ Id: string })
		RefineryChanged = "Refinery.Changed", -- RemoteEvent, 서버→모든 민간인: 정제소 변화 ({ Kind: "Added"|"Funding"|"Unlocked"|"Removed", Id, VehicleId?, Total?, Target?, Donor?, Amount?, Affected? }). 응답 없음
		ModGetState = "Mod.GetState", -- RemoteFunction, 클라이언트→서버: 차고 창 '개조' 탭용 스냅샷(가장 가까운 개조 가능 차량·설치된 부품) 조회 → Snapshot?. 민간인·살아 있음이 아니면 nil. 인자 없음
		ModInstall = "Mod.Install", -- RemoteFunction, 클라이언트→서버: 개조 설치 요청 (vehicle: Instance(차량 Model), modId: string, option: string?(무기 거치만: 거치할 무기 상품 ID)) → (ok, code)
		-- 11단계 무전(docs/stages/stage-11.md §6). 송신 상태·대상·멤버는 서버가 정하고 클라이언트는 의도(주파수 번호·채널 ID·대상 종류·키 눌림)만 보낸다
		RadioGetState = "Radio.GetState", -- RemoteFunction, 클라이언트→서버: 무전 스냅샷(내 주파수·클랜 채널 목록·대상·음성 자격·송신 중) 조회 → Snapshot?. 괴수·진영 미선택이면 nil. 인자 없음(있어도 무시)
		ClanPing = "Clan.Ping", -- RemoteFunction: 좌표 X,Y,Z 또는 인자 없이 내 위치 공유
		VehiclePrepare = "Vehicle.Prepare", -- RemoteEvent: H 누름/뗌, 준비 시간은 서버가 측정
		FlareLaunch = "Flare.Launch", -- RemoteEvent, 클라이언트→서버: 플레어 발사 요청(D-394). 인자 없음(개수·재사용 대기·효과는 서버가 정한다)
		FlareLaunched = "Flare.Launched", -- RemoteEvent, 서버→기체 주변 클라이언트: 플레어 연출 ({ Position: Vector3, Velocity: Vector3, ServerTime: number }, D-394). 표시 전용
		AircraftWarningMissile = "AircraftWarning.Missile", -- RemoteEvent, 서버→그 항공기 운전자 본인만: 기체를 쫓는 유도 미사일 경고 ({ Count: number(0 = 해제), Nearest: number?, ServerTime: number }, D-395). 표시 전용
		AirLockSelect = "AirLock.Select", -- RemoteEvent, 클라이언트→서버: 공중 표적 유도탄을 골랐다/해제했다(boolean 하나, D-400). 표적·위치·시간은 보낼 수 없다 — 고정은 서버가 계산한다(Config.AirLock.Ui.SendInterval 마다 다시 보낸다)
		AirLockState = "AirLock.State", -- RemoteEvent, 서버→그 조종사 본인만: 고정 상태({ Phase: "None"|"Acquiring"|"Locked", Target: Model?, Since: number(서버 시각), LockSeconds: number, ServerTime: number }, D-400)
		AircraftWarningLock = "AircraftWarning.Lock", -- RemoteEvent, 서버→표적이 된 항공기 운전자 본인만: 고정 경고({ Count: number(0 = 해제), ServerTime: number }, D-400). 고정한 상대가 누구인지는 알리지 않는다
		ClanPosition = "Clan.Position", -- RemoteEvent: 같은 활성 클랜의 위치 표시
		RadioState = "Radio.State", -- RemoteEvent, 서버→해당 본인 클라이언트만: 무전 스냅샷 갱신(Snapshot, Seq 로 순서 보장)
		RadarState = "Radar.State", -- RemoteEvent, 서버→진영별 레이더 화면
		RadarLock = "Radar.Lock", -- RemoteEvent, 클라이언트→서버: 포착한 괴수의 UserId
		RadioSendGrid = "Radio.SendGrid", -- RemoteFunction, 클라이언트→서버: 망원경 격자 X, Z
		RadioGrid = "Radio.Grid", -- RemoteEvent, 서버→수신 허용된 무전 멤버: 격자 X, Z
		RadioTune = "Radio.Tune", -- RemoteFunction, 클라이언트→서버: 주파수 맞추기 (frequency: number?) nil = 끊기 → (ok, code). 민간인만(군인 Fixed·괴수 거절)
		RadioJoinClan = "Radio.JoinClanChannel", -- RemoteFunction, 클라이언트→서버: 내 활성 클랜의 하위 채널 참가 (channelId: string?) nil = 나가기 → (ok, code)
		RadioSetTarget = "Radio.SetTarget", -- RemoteFunction, 클라이언트→서버: 송신·무전 채팅 대상 종류 (target: Names.RadioTarget 값) → (ok, code)
		RadioTransmit = "Radio.Transmit", -- RemoteEvent, 클라이언트→서버: 송신 키 의도 (active: boolean). 응답 없음(결과는 Radio.State 의 Transmitting·Notice)
		BaseStatusChanged = "Base.StatusChanged", -- RemoteEvent, 서버→군인(Config.Base.Notify.Factions) 클라이언트만: 기지가 반파되었거나 재건되었음 ({ BaseId: string, Event: "HalfDestroyed"|"Rebuilt"(Names.BaseEvent), RebuildAt: number(Rebuilt 면 0), ServerTime: number }). 응답 없음
	},

	-- Workspace 등에 만드는 폴더 이름
	Folder = {
		SpawnPads = "SpawnPads", -- Workspace: 임시 스폰 패드(SpawnService 가 생성)
		Map = "Map", -- Workspace: 맵 루트 폴더(3b). 아래 폴더들이 이 안에 생긴다
		MapBuildings = "Buildings", -- Workspace.Map: 도시 건물·집(3b)
		MapRoads = "Roads", -- Workspace.Map: 도로 조각·다리(3b)
		MapTrees = "Trees", -- Workspace.Map: 나무(3b)
		MapBases = "Bases", -- Workspace.Map: 기지 구조물·패드(기지마다 하위 폴더, 3b)
		CombatDummies = "CombatDummies", -- Workspace: Studio 확인용 더미 표적 폴더(4단계 CombatDummyService)
		CombatFx = "CombatFx", -- Workspace: 클라이언트가 로컬로 만드는 총구 섬광·탄도 선 파트 폴더(복제되지 않는다, 4단계 CombatFx)
		Vehicles = "Vehicles", -- Workspace: 모든 차량 Model(소환·맵 기본)의 부모 폴더(6a VehicleService 가 처음 필요할 때 만든다)
		ProjectileFx = "ProjectileFx", -- Workspace: 클라이언트가 로컬로 만드는 투사체·폭발 표시 파트 폴더(복제되지 않는다, 6b ProjectileFx)
		FlareFx = "FlareFx", -- Workspace: 클라이언트가 로컬로 만드는 플레어 빛 점 파트 폴더(복제되지 않는다, D-394 FlareFx)
		DebrisFx = "DebrisFx", -- Workspace: 클라이언트가 로컬로 만드는 건물 잔해 연출 파트 폴더(복제되지 않는다, 9a DebrisFx)
		BuildingPieces = "BuildingPieces", -- Workspace: 분할된 건물·기지 구조물의 조각 폴더들의 부모(9a DestructionService 가 만든다. 건물마다 하위 폴더 = 건물 Id/구조물 Id. Workspace.Map 밖이라 MapBuilder.clear 에 지워지지 않는다)
		PlayerBuilds = "PlayerBuilds", -- Workspace: 민간인 건설물 Model 들의 부모 폴더(10b BuildService 가 처음 필요할 때 만든다. Workspace.Map 밖이라 MapBuilder.clear 에 지워지지 않는다)
		RadioAudio = "RadioAudio", -- Workspace: 무전 음성 연결 객체(청취자별 AudioDeviceOutput·송신 중 AudioEqualizer·Wire)의 부모 폴더(11단계 RadioService 가 처음 필요할 때 만든다. Workspace.Map 밖이라 MapBuilder.clear 에 지워지지 않는다)
		AntiAir = "AntiAirTurrets", -- Workspace: 기지 방공 포탑 Model 들의 부모 폴더(8단계 AntiAirService 가 맵 준비 때 만들고, 맵을 다시 만들면 비운다. Workspace.Map 밖이라 MapBuilder.clear 에 지워지지 않는다)
	},

	-- 기지 상태(8단계, Logic/BaseStatus.State 와 같은 문자열). 기지 폴더 Attr.BaseState 의 값.
	BaseState = {
		Intact = "Intact", -- 온전(반파 아님)
		HalfDestroyed = "HalfDestroyed", -- 반파: 구조물 HP 합계 비율이 Config.Base.HalfDestroyedRatio 이하로 내려가 재건 시각을 기다리는 중
	},

	-- 기지 알림 이벤트 종류(8단계). Remote BaseStatusChanged 의 Event 값.
	BaseEvent = {
		HalfDestroyed = "HalfDestroyed", -- 반파로 들어갔다(RebuildAt = 재건 시각)
		Rebuilt = "Rebuilt", -- 30분이 지나 기지 전체가 원상 재건되었다
	},

	-- 차량 무기 ID(6b단계, docs/stages/stage-6b.md §4). Data/VehicleWeapons 의 키 = Config.VehicleWeapons 의 키.
	-- 상점 상품이 아니므로 Names.Item(= Data/Unlocks)에 넣지 않는다: 차량 무기는 차량에 달려 있고 따로 해금하지 않는다.
	-- 기존 작품 연상 금지: 일반 명사 + Tier. 6c(항공 무장)·7(함포)이 같은 섹션에 추가한다.
	VehicleWeapon = {
		MachineGun = "VWpn_MachineGun_T1",
		Artillery = "VWpn_Artillery_T1",
		Bomb = "VWpn_Bomb_T1",
		TankCannon = "VWpn_TankCannon_T1", -- 전차 포: 느린 단발 고피해 포탄, 직선(중력 0, D-397), 큰 폭발 반경
		MissileLauncher = "VWpn_Missile_T1", -- 미사일 발사기: 로켓 연발, 포물선(D-397), 중간 폭발 반경
		-- 6c 항공 무장(고정 무기)
		AutoCannon = "VWpn_AutoCannon_T1", -- 전투기 기관포: 빠른 직진 연발, 작은 폭발
		AirMissile = "VWpn_AirMissile_T1", -- 전투기 미사일: 장약 큰 로켓, 느린 연사, 포물선(D-397)
		AirToAir = "VWpn_AirToAir_T1", -- 전투기 공중 표적 유도탄(D-400): 조준 원뿔 안의 적 항공기·항공형 괴수를 고정(Logic/AirLock)하고 쏘면 고정된 표적 쪽으로 방향을 튼다. 기종별 탑재 수량은 Data/EquipmentRoster 의 AirToAir
		SurfaceToAir = "VWpn_SurfaceToAir_T1", -- 지상 발사차의 공중 표적 유도탄(D-401): Patriot·S-400 슬롯 2. 포탑(발사관) 조준 원뿔 안의 적 항공기·항공형 괴수를 고정(Logic/AirLock)하고 쏘면 고정된 표적 쪽으로 방향을 튼다
		RocketPod = "VWpn_RocketPod_T1", -- 헬기 로켓 포드: 로켓 연발
		ChainGun = "VWpn_ChainGun_T1", -- 헬기 기관포: 아래로 기울어진 넓은 조준 원뿔
		-- 7a 함포(포탑 무기)
		NavalGun = "VWpn_NavalGun_T1", -- 함포: 중력 있는 연발 포탄, 중간 폭발 반경(구축함 슬롯 1·전함 슬롯 2)
		HeavyNavalGun = "VWpn_HeavyNavalGun_T1", -- 주포: 느린 대구경 단발, 큰 폭발 반경(전함 슬롯 1)
		ShipMissile = "VWpn_ShipMissile_T1", -- 함대지 미사일: 포물선 로켓(D-397, 구축함 슬롯 2)
		-- 10b 민간 차량 거치 무기(Mod_WeaponMount, 차량 인스턴스에만 붙는다 — Data/Vehicles 의 슬롯 목록에는 없다). Kind Explosion(ProjectileService 가 Bullet 을 받지 않고, Heavy 는 건물을 부순다)
		MountPistol = "VWpn_MountPistol_T1", -- 거치 권총
		MountSmg = "VWpn_MountSmg_T1", -- 거치 기관단총
		MountShotgun = "VWpn_MountShotgun_T1", -- 거치 산탄총
		MountRifle = "VWpn_MountRifle_T1", -- 거치 소총
	},

	-- 상품 ID(2a단계 D-034). 후속 단계의 Assets/Data/소환 게이트가 이 문자열을 그대로 쓴다. Data/Unlocks 섹션의 키와 같아야 한다
	-- (tests/unit/data/stage2a_consistency.spec 가 검사). 괴수 ID 는 임시 ID 만(기존 작품 이름 금지).
	Item = {
		Bio_Land_T1 = "Bio_Land_T1", -- 괴수 생물형 육지 Tier1 (기본 해금)
		Bio_Sea_T1 = "Bio_Sea_T1", -- 괴수 생물형 바다 Tier1 (기본 해금)
		Bio_Air_T1 = "Bio_Air_T1", -- 괴수 생물형 항공 Tier1 (기본 해금)
		NonBio_Land_T1 = "NonBio_Land_T1", -- 괴수 비생물형 육지 Tier1 (포인트 구매)
		NonBio_Sea_T1 = "NonBio_Sea_T1", -- 괴수 비생물형 바다 Tier1 (포인트 구매)
		NonBio_Air_T1 = "NonBio_Air_T1", -- 괴수 비생물형 항공 Tier1 (포인트 구매)
		Bio_Land_T2 = "Bio_Land_T2",
		Bio_Sea_T2 = "Bio_Sea_T2",
		Bio_Air_T2 = "Bio_Air_T2",
		Mech_Land_T2 = "Mech_Land_T2",
		Mech_Sea_T2 = "Mech_Sea_T2",
		Mech_Air_T2 = "Mech_Air_T2",
		Mech_Veil_T1 = "Mech_Veil_T1",
		Bio_Mimic_T1 = "Bio_Mimic_T1",
		Mil_Tank_T1 = "Mil_Tank_T1", -- 군: 전차
		Mil_Fighter_T1 = "Mil_Fighter_T1", -- 군: 전투기
		Mil_Heli_T1 = "Mil_Heli_T1", -- 군: 헬리콥터
		Mil_MissileLauncher_T1 = "Mil_MissileLauncher_T1", -- 군: 미사일 수송차량
		Mil_Destroyer_T1 = "Mil_Destroyer_T1", -- 군: 구축함
		Mil_Battleship_T1 = "Mil_Battleship_T1", -- 군: 전함
		Mil_Carrier_T1 = "Mil_Carrier_T1", -- 군: 항공모함
		Mil_Apc_T1 = "Mil_Apc_T1", -- 군: 장갑차
		Mil_Binoculars_T1 = "Mil_Binoculars_T1", -- 군: 망원경
		Mil_Artillery_T1 = "Mil_Artillery_T1", -- 군: 자주포
		Mil_RadarTruck_T1 = "Mil_RadarTruck_T1", -- 군: 레이더 차량
		Mil_PatrolPlane_T1 = "Mil_PatrolPlane_T1", -- 군: 초계기
		Mil_Bomber_T1 = "Mil_Bomber_T1", -- 군: 폭격기
		Civ_Vehicle_1 = "Civ_Vehicle_1", -- 민간 차량(임시 2종) 1
		Civ_Vehicle_2 = "Civ_Vehicle_2", -- 민간 차량(임시 2종) 2
		Mod_Health = "Mod_Health", -- 개조 부품: 체력 증가
		Mod_Speed = "Mod_Speed", -- 개조 부품: 속도 증가
		Mod_WeaponMount = "Mod_WeaponMount", -- 개조 부품: 차량 위 무기 거치
		Mod_Reflector = "Mod_Reflector", -- 개조 부품: 반사판
		Mod_Camo = "Mod_Camo", -- 개조 부품: 위장막
		Wpn_Pistol_T1 = "Wpn_Pistol_T1", -- 무기(4단계, 민간인 상품 Kind=Weapon): 권총. 무기 ID = 상품 ID = 에셋 ID
		Wpn_Smg_T1 = "Wpn_Smg_T1", -- 무기: 기관단총
		Wpn_Shotgun_T1 = "Wpn_Shotgun_T1", -- 무기: 산탄총
		Wpn_Rifle_T1 = "Wpn_Rifle_T1", -- 무기: 소총(군대 기본 지급. 민간인은 포인트로 해금)
		Wpn_Rocket_T1 = "Wpn_Rocket_T1", -- 무기: 로켓 발사기(D-399, 군인 상점 상품. 직선 투사체·단발 장전·폭발 피해)
	},

	-- 괴수 업그레이드 3종의 식별자(종류·최대 레벨·비용 곡선은 Config.Shop.Upgrades)
	Upgrade = {
		MaxHealth = "MaxHealth", -- 최대 체력
		DetectionRange = "DetectionRange", -- 감지 범위
		Regen = "Regen", -- 재생력
	},

	-- 무전 송신·채팅 대상 종류(11단계, Data/RadioAccess.Targets 와 같다). Remote RadioSetTarget 의 인자·Snapshot.Target 의 값
	RadioTarget = {
		Frequency = "Frequency", -- 내가 맞춘 주파수(군인은 군 공용 주파수)
		Clan = "Clan", -- 내가 참가한 클랜 하위 채널
	},

	-- 음성 자격 상태(11단계). Snapshot.Voice 의 값. Unknown = 서버가 아직 확인 중이거나 조회에 실패해 재시도 대기 중
	RadioVoice = {
		Yes = "Yes",
		No = "No",
		Unknown = "Unknown",
	},

	-- 데미지 종류(4단계). CombatService.applyDamage 의 req.Kind. 5~9단계가 같은 경로를 쓰고 Kind 로 구분한다.
	DamageKind = {
		Bullet = "Bullet", -- 소총·권총 등 일반 탄(건물을 파괴하지 못한다)
		Heavy = "Heavy", -- 중화기(전차·미사일·함포·항공 무장 — 건물 파괴 가능, 9단계)
		Melee = "Melee", -- 괴수 근접(5단계)
		Explosion = "Explosion", -- 폭발
		Environment = "Environment", -- 환경(낙하·구역 등, 공격자 없음 가능)
	},

	-- 건설물 종류(10b, Data/BuildKinds 의 키 = Config.Build.Structures 의 키 = Assets/Build 의 에셋 ID 의 접미어와 대응). 3D 디자인 추측 금지: 전부 회색 박스 플레이스홀더
	BuildKind = {
		Wall = "Wall", -- 벽(HP 있음, 충돌 있음)
		PressurePlate = "PressurePlate", -- 감압판: 밟으면 울리는 경보 장치(HP 있음, 충돌 없음)
		Tripwire = "Tripwire", -- 레이저 트립와이어: 두 기둥 사이를 지나가면 울리는 경보 장치(HP 있음, 충돌 없음)
		Refinery = "Refinery", -- 정제소(D-403): 민간인이 포인트를 모아 군 차량을 해금·소환하는 시설(HP 있음, 충돌 있음, 철거 불가 — 부서져야만 사라진다)
	},

	-- 파밍 결과 종류(10a). Remote FarmResult 의 Kind 값(Logic/FarmUiState 가 같은 문자열을 쓴다 — farm_config.spec 가 일치를 검사)
	FarmResult = {
		Weapon = "Weapon", -- 무기를 얻었다(WeaponService.giveWeapon Farmed)
		Vehicle = "Vehicle", -- 민간 차량 권리(열쇠)를 얻었다
		Mod = "Mod", -- 개조 부품을 얻었다(장부에만 쌓인다 — 설치는 10b)
		Empty = "Empty", -- 이미 비어 있는 지점
		Rejected = "Rejected", -- 거절(Code = FarmSite.Code 값)
	},

	-- 무기 소지품의 출처(4단계 Loadout). 사양: 파밍한 것은 잃으면(사망·진영 전환·차량 파괴) 사라지고, 포인트로 해금한 것은 언제든 다시 꺼내 쓴다.
	WeaponSource = {
		Default = "Default", -- 진영 기본 지급(군대 소총)
		Unlocked = "Unlocked", -- 포인트로 해금한 상품(영구, 스폰마다 다시 지급)
		Farmed = "Farmed", -- 맵에서 파밍(10단계). 사망·진영 전환 때 4단계 WeaponService 가 제거한다
	},
}
