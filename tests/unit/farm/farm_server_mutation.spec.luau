--!nonstrict
-- 10a 서버 연결부 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 FarmService·VehicleService·FarmPlacement·VehicleBody 사본이 "잡히는지" 확인한다.
-- 서버 소스는 Roblox 연결부라서 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행한다(서비스는 overrides 로 갈아 끼우고, 서비스 폴더 밖 도우미 모듈은 patches 로 함수만 얹는다).
-- 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다(시나리오는 비교하기 쉬운 문자열·불리언 하나를 돌려준다). 순수 규칙(FarmSite·FarmLoot·FarmLedger·FarmSummon)의 변이는 farm_logic_mutation.
--  FarmService  1 지점 소모 삭제          2 소모 때 프롬프트 끄기 삭제   3 플레이어 쿨다운 기록 삭제      4 높이 차 측정 삭제          5 집 온전 판정 삭제
--               6 해금 상품 굴림 제외 삭제  7 보유 무기 제외 삭제          8 지급 실패 시 거절 삭제          9 생존 판정 삭제             10 준비 판정 삭제
--               11 거절 안내 간격 삭제      12 WrongFaction 안내 생략 삭제  13 재충전 때 온전 판정 삭제       14 복구 때 비운 지점도 켜기    15 사망 장부 정리 삭제
--               16 진영 전환 정리 삭제      17 이탈 이중 정리 방지 삭제    18 차량 권리 세대 비교 삭제       19 파밍 표식 확인 삭제        20 Farm.GetState 진영 판정 삭제
--               21 맵 재생성 때 새 지점 삭제 22 맵 생성 실패 분기 삭제      23 집 부서질 때 프롬프트 끄기 삭제
--  VehicleService 24 민간 분기 삭제        25 파밍 권리 입력 삭제          26 해금 우선(표식) 삭제           27 이전 차량 디스폰 삭제       28 쿨다운 시작 삭제
--               29 NoSpace 코드 변경        30 Farmed 옵션 전달 삭제        31 getSummonInfo 쿨다운 계산 삭제
--  FarmPlacement 32 IgnoreWater 를 true 로   33 CanCollide 아닌 파트도 막기 34 점검 상자에서 캐릭터 제외 삭제  35 점검 상자에서 대체될 이전 차량 제외 삭제
--               36 Raycast 에서 캐릭터 제외 삭제  37 발밑 높이 계산에서 RootToFoot 삭제
--  VehicleBody  38 Farmed 속성 삭제         39 Farmed 태그 삭제
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local FarmWorld = require("../../support/FarmWorld")
	local Mutate = require("../../support/Mutate")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local FarmCfg = t.load("shared/Config/Farm")
	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "WeaponService", "VehicleService", "FarmService" }
	local HOUSE_A, HOUSE_B = FarmWorld.IDS.A, FarmWorld.IDS.B
	local PISTOL, SMG = "Wpn_Pistol_T1", "Wpn_Smg_T1"
	local CAR1, HEALTH = "Civ_Vehicle_1", "Mod_Health"
	local CD = FarmCfg.Player.Cooldown

	-- 변이 대상: 서비스는 overrides 로 갈아 끼우고(kind = "service"), 도우미 모듈은 patches 로 함수만 얹는다(kind = "module")
	local TARGETS = {
		FarmService = { path = "src/server/Services/FarmService.luau", kind = "service" },
		VehicleService = { path = "src/server/Services/VehicleService.luau", kind = "service" },
		FarmPlacement = {
			path = "src/server/Farm/FarmPlacement.luau",
			kind = "module",
			folder = "serverFarmFolder",
			patch = "Server/Farm/FarmPlacement",
		},
		VehicleBody = {
			path = "src/server/Vehicle/VehicleBody.luau",
			kind = "module",
			folder = "serverVehicleFolder",
			patch = "Server/Vehicle/VehicleBody",
		},
	}

	-- mutation = { Target = 이름, Edits = { { 찾을 문자열, 바꿀 문자열 }... } } (없으면 원본)
	-- options = { Cooldown = 민간 소환 쿨다운(기본 0), Farm = Config.Farm 섹션 변경 함수 }
	local function newWorld(mutation, options)
		options = options or {}
		local target = mutation ~= nil and TARGETS[mutation.Target] or nil
		local pending = {}
		local patches = nil
		if target ~= nil and target.kind == "module" then
			patches = {
				[target.patch] = function(module)
					for key, value in pending do
						module[key] = value
					end
				end,
			}
		end
		local world = ServiceWorld.new({
			services = SERVICES,
			farm = true,
			patches = patches,
			config = {
				Vehicle = function(section)
					section.Summon.Cooldown = options.Cooldown or 0
				end,
				Farm = options.Farm or function() end,
			},
			overrides = function(w)
				if target == nil then
					return {}
				end
				local source = t.readFile(target.path)
				for _, edit in mutation.Edits do
					source = Mutate.source(source, edit[1], edit[2])
				end
				if target.kind == "service" then
					return { [mutation.Target] = w.runSource(source, w.servicesFolder) }
				end
				for key, value in w.runSource(source, w[target.folder]) do
					pending[key] = value
				end
				return {}
			end,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		return world
	end

	----------------------------------------------------------------------
	-- 시나리오 도우미
	----------------------------------------------------------------------
	local function emptyGroundY(world)
		return world.farmGroundY() + FarmCfg.Summon.RootToFoot
	end

	-- 집·기지와 먼 빈 평지(원점)의 민간인(차량 배치 시나리오용)
	local function openCivilian(world, name)
		local player, model = world.addCivilian(name or "A", Vector3.new(0, emptyGroundY(world), 0))
		world.unlock(player, CAR1)
		return player, model
	end

	local function farm(world, player, houseId, itemId)
		world.clearFarmSends()
		world.setFarmRandom({ world.farmRandomFor(itemId or PISTOL) })
		world.triggerFarm(player, houseId)
		local results = world.farmResultsTo(player)
		return results[#results]
	end

	local function lastCode(world, player)
		local results = world.farmResultsTo(player)
		return results[#results].Code
	end

	local function siteEnabled(world, id)
		for _, site in world.farmSites() do
			if site.Id == id then
				return site.Enabled
			end
		end
		return nil
	end

	local function kill(model)
		model:FindFirstChildOfClass("Humanoid").Health = 0
	end

	----------------------------------------------------------------------
	-- 변이 표: { 이름, Target, Edits, 시나리오(world) → 값, 원본 기대값 }
	----------------------------------------------------------------------
	local MUTANTS = {
		{
			"지점 소모 삭제 → 다른 사람이 같은 집을 또 뒤질 수 있다",
			"FarmService",
			{ { "site.State = FarmSite.take(Config.Farm, site.State, now, refillTimeScale())", "" } },
			function(world)
				local a = world.addCivilianAt("A", HOUSE_A)
				local b = world.addCivilianAt("B", HOUSE_A)
				farm(world, a, HOUSE_A, PISTOL)
				return farm(world, b, HOUSE_A, SMG).Kind
			end,
			"Empty",
		},
		{
			"소모 때 프롬프트 끄기 삭제 → 비운 집의 프롬프트가 켜져 있다",
			"FarmService",
			{ { "\tsite.Prompt.Enabled = false\n\trecord.LastFarmAt = now", "\trecord.LastFarmAt = now" } },
			function(world)
				farm(world, world.addCivilianAt("A", HOUSE_A), HOUSE_A)
				return siteEnabled(world, HOUSE_A)
			end,
			false,
		},
		{
			"플레이어 쿨다운 기록 삭제 → 연속으로 뒤질 수 있다",
			"FarmService",
			{ { "record.LastFarmAt = now", "" } },
			function(world)
				local player, model = world.addCivilianAt("A", HOUSE_A)
				farm(world, player, HOUSE_A)
				world.moveCharacter(model, world.nearHouse(HOUSE_B))
				return farm(world, player, HOUSE_B, SMG).Code
			end,
			"Cooldown",
		},
		{
			"높이 차 측정 삭제 → 높은 곳에서도 뒤진다",
			"FarmService",
			{ { "heightGap = math.abs(position.Y - center.Y)", "heightGap = 0" } },
			function(world)
				local player, model = world.addCivilianAt("A", HOUSE_A)
				local center = world.buildingCenter(HOUSE_A)
				world.moveCharacter(model, Vector3.new(center.X, center.Y + 100, center.Z))
				return farm(world, player, HOUSE_A).Code
			end,
			"TooFar",
		},
		{
			"집 온전 판정 삭제 → 부서진 집을 뒤진다",
			"FarmService",
			{ { "Intact = isIntact(siteId),", "Intact = true," } },
			function(world)
				local player = world.addCivilianAt("A", HOUSE_A)
				world.farmBreak(HOUSE_A)
				return farm(world, player, HOUSE_A).Code
			end,
			"Damaged",
		},
		{
			"해금 상품 굴림 제외 삭제 → 이미 해금한 차량이 파밍으로 나온다",
			"FarmService",
			{ { "if shopService.isUnlocked(player, entry.Id) == true then", "if false then" } },
			function(world)
				local player = world.addCivilianAt("A", HOUSE_A)
				local roll = world.farmRandomFor(CAR1)
				world.unlock(player, CAR1)
				world.setFarmRandom({ roll })
				world.triggerFarm(player, HOUSE_A)
				return world.farmInventory(player).Vehicles[CAR1] == 1
			end,
			false,
		},
		{
			"보유 무기 제외 삭제 → 가진 무기가 또 나와 Failed 로 거절된다",
			"FarmService",
			{ { "table.insert(weaponIds, slot.WeaponId)", "" } },
			function(world)
				local player, model = world.addCivilianAt("A", HOUSE_A)
				farm(world, player, HOUSE_A, PISTOL)
				world.moveCharacter(model, world.nearHouse(HOUSE_B))
				world.advance(CD)
				local roll = world.farmRandomFor(PISTOL)
				world.setFarmRandom({ roll })
				world.clearFarmSends()
				world.triggerFarm(player, HOUSE_B)
				return lastCode(world, player)
			end,
			"Ok",
		},
		{
			"지급 실패 시 거절 삭제 → 못 준 채 지점을 소모한다",
			"FarmService",
			{ { "\t\tif not given then", "\t\tif false then" } },
			function(world)
				local player = world.addCivilianAt("A", HOUSE_A)
				world.Services.WeaponService.giveWeapon = function()
					return false, "Full"
				end
				farm(world, player, HOUSE_A)
				return world.farmSites()[1].Phase
			end,
			"Ready",
		},
		{
			"생존 판정 삭제 → 죽은 사람이 뒤진다",
			"FarmService",
			{ { "Alive = isAlive(player, humanoid),", "Alive = true," } },
			function(world)
				local player = world.addCivilianAt("A", HOUSE_A)
				world.setPhase(player, "Dead")
				return farm(world, player, HOUSE_A).Code
			end,
			"NotAlive",
		},
		{
			"준비 판정 삭제 → 스폰 게이트가 닫혀도 뒤진다",
			"FarmService",
			{
				{
					"Ready = plan ~= nil and not (spawnService ~= nil and spawnService.isSpawnHeld() == true),",
					"Ready = true,",
				},
			},
			function(world)
				local player = world.addCivilianAt("A", HOUSE_A)
				world.setSpawnHeld(true)
				return farm(world, player, HOUSE_A).Code
			end,
			"NotReady",
		},
		{
			"거절 안내 간격 삭제 → 연타하면 안내가 쏟아진다",
			"FarmService",
			{ { "if FarmSite.shouldNotify(Config.Farm, now, record.LastNoticeAt) then", "if true then" } },
			function(world)
				local civilian = world.addCivilianAt("S", HOUSE_A)
				world.clearFarmSends()
				for _ = 1, 5 do
					world.triggerFarm(civilian, HOUSE_B) -- TooFar
				end
				return #world.farmResultsTo(civilian)
			end,
			1,
		},
		{
			"WrongFaction 안내 생략 삭제 → 군인의 집 프롬프트 거절이 토스트로 간다",
			"FarmService",
			{ { "\tif code == CODE.WrongFaction then", "\tif false then" } },
			function(world)
				local soldier = world.addPlayer("S")
				world.addHuman(soldier, { faction = "Military", position = world.nearHouse(HOUSE_A) })
				world.clearFarmSends()
				world.triggerFarm(soldier, HOUSE_A)
				return #world.farmResultsTo(soldier)
			end,
			0,
		},
		{
			"재충전 때 온전 판정 삭제 → 부서진 집의 프롬프트가 재충전으로 켜진다",
			"FarmService",
			{ { "site.Prompt.Enabled = isIntact(siteId)", "site.Prompt.Enabled = true" } },
			function(world)
				farm(world, world.addCivilianAt("A", HOUSE_A), HOUSE_A)
				world.farmBreak(HOUSE_A)
				world.stepFarm(FarmCfg.Refill.Seconds + FarmCfg.Refill.CheckInterval * 2)
				return siteEnabled(world, HOUSE_A)
			end,
			false,
		},
		{
			"복구 때 비운 지점도 켜기 → 비운 집의 프롬프트가 복구로 켜진다",
			"FarmService",
			{
				{
					"site.Prompt.Enabled = site.State.Phase == FarmSite.Phase.Ready",
					"site.Prompt.Enabled = true",
				},
			},
			function(world)
				farm(world, world.addCivilianAt("A", HOUSE_A), HOUSE_A)
				world.farmBreak(HOUSE_A)
				world.farmRestore(HOUSE_A)
				return siteEnabled(world, HOUSE_A)
			end,
			false,
		},
		{
			"사망 장부 정리 삭제 → 죽어도 권리가 남는다",
			"FarmService",
			{ { "local removed = FarmLedger.clear(record.Ledger)", "local removed = 0" } },
			function(world)
				local player, model = world.addCivilianAt("A", HOUSE_A)
				world.grantFarm(player, "Vehicle", CAR1)
				kill(model)
				return world.farmService().hasVehicleRight(player, CAR1)
			end,
			false,
		},
		{
			"진영 전환 정리 삭제 → 전환해도 권리가 남는다",
			"FarmService",
			{ { "\tif reason == FACTION_SWITCH_REASON then", "\tif false then" } },
			function(world)
				local player = world.addCivilianAt("A", HOUSE_A)
				world.grantFarm(player, "Mod", HEALTH)
				world.select(player, "Military")
				return world.farmService().getModCount(player, HEALTH)
			end,
			0,
		},
		{
			"이탈 이중 정리 방지 삭제 → 나갈 때 정리가 두 번 일어난다",
			"FarmService",
			{ { "\tif not record.Left then", "\tif true then" } },
			function(world)
				local player = world.addCivilianAt("A", HOUSE_A)
				local count = 0
				world.farmService().Cleared:Connect(function()
					count += 1
				end)
				world.removePlayer(player)
				return count
			end,
			1,
		},
		{
			"차량 권리 세대 비교 삭제 → 낡은 세대 차량 파괴가 새 권리를 지운다",
			"FarmService",
			{
				{
					"FarmLedger.consume(record.Ledger, FarmLedger.Kind.Vehicle, vehicleId, epoch)",
					"FarmLedger.consume(record.Ledger, FarmLedger.Kind.Vehicle, vehicleId, nil)",
				},
			},
			function(world)
				local player, model = openCivilian(world)
				world.lock(player, CAR1) -- 해금이 없어야 파밍 표식이 붙는다
				world.grantFarm(player, "Vehicle", CAR1)
				world.Vehicle.summon(player, CAR1)
				local old = world.Vehicle.getOwnedVehicles(player)[1]
				kill(model)
				world.addHuman(player, { faction = "Civilian", position = model.PrimaryPart.Position })
				world.grantFarm(player, "Vehicle", CAR1)
				world.Vehicle.damage(old, 1e9, { Kind = "Environment" })
				return world.farmService().hasVehicleRight(player, CAR1)
			end,
			true,
		},
		{
			"파밍 표식 확인 삭제 → 해금 소환 차량 파괴도 권리를 지운다",
			"FarmService",
			{ { '\tif type(epoch) ~= "number" then', "\tif false then" } },
			function(world)
				local player = openCivilian(world)
				world.grantFarm(player, "Vehicle", CAR1)
				world.Vehicle.summon(player, CAR1) -- 해금 우선: 표식 없는 차량
				world.Vehicle.damage(world.Vehicle.getOwnedVehicles(player)[1], 1e9, { Kind = "Environment" })
				return world.farmService().hasVehicleRight(player, CAR1)
			end,
			true,
		},
		{
			"Farm.GetState 진영 판정 삭제 → 군인에게도 응답한다",
			"FarmService",
			{ { "\tif factionService.getFaction(player) ~= FACTION_CIVILIAN then", "\tif false then" } },
			function(world)
				local soldier = world.addPlayer("S")
				world.addHuman(soldier, { faction = "Military", position = world.nearHouse(HOUSE_A) })
				return world.farmGetState(soldier) == nil
			end,
			true,
		},
		{
			"맵 재생성 때 새 지점 삭제 → 새 프록시에 프롬프트가 없다",
			"FarmService",
			{ { "buildSites(true) -- 맵이 (다시) 만들어졌다: 새 지점", "buildSites(false)" } },
			function(world)
				world.regenerateBuildings()
				return world.proxy(HOUSE_A):FindFirstChild("FarmPrompt") ~= nil
			end,
			true,
		},
		{
			"맵 생성 실패 분기 삭제 → 실패한 뒤에도 이전 지점이 남는다",
			"FarmService",
			{ { "\tif ok == false then", "\tif false then" } },
			function(world)
				world.fakes.MapService.Ready:Fire(false)
				return #world.farmSites()
			end,
			0,
		},
		{
			"집이 부서질 때 프롬프트 끄기 삭제 → 부서진 집의 프롬프트가 켜져 있다",
			"FarmService",
			{ { "\t\tsite.Prompt.Enabled = false", "" } },
			function(world)
				world.farmBreak(HOUSE_A)
				return siteEnabled(world, HOUSE_A)
			end,
			false,
		},
		{
			"민간 분기 삭제 → 민간인이 6a 경로(WrongFaction)로 간다",
			"VehicleService",
			{ { "\tif factionService.getFaction(player) == FACTION_CIVILIAN then", "\tif false then" } },
			function(world)
				local player = openCivilian(world)
				return select(2, world.Vehicle.summon(player, CAR1))
			end,
			"Ok",
		},
		{
			"파밍 권리 입력 삭제 → 권리만 있는 차량을 못 꺼낸다",
			"VehicleService",
			{ { "\t\tHasFarmRight = hasRight,", "\t\tHasFarmRight = false," } },
			function(world)
				local player = openCivilian(world)
				world.lock(player, CAR1)
				world.grantFarm(player, "Vehicle", CAR1)
				return select(2, world.Vehicle.summon(player, CAR1))
			end,
			"Ok",
		},
		{
			"해금 우선 삭제 → 해금 소환에도 파밍 표식이 붙는다(권리를 아끼지 않는다)",
			"VehicleService",
			{
				{
					"\tif source == FarmSummon.SourceKind.Farmed and farmService ~= nil then",
					"\tif farmService ~= nil then",
				},
			},
			function(world)
				local player = openCivilian(world)
				world.grantFarm(player, "Vehicle", CAR1)
				world.Vehicle.summon(player, CAR1)
				return tostring(world.Vehicle.getOwnedVehicles(player)[1]:GetAttribute("VehicleFarmed"))
			end,
			"nil",
		},
		{
			"이전 차량 디스폰 삭제 → 차량이 쌓인다",
			"VehicleService",
			{
				{
					"for _, key in replaced do\n\t\tdespawnVehicle(key, REASON_RESUMMON)\n\tend\n\tlocal startedAt = now",
					"local startedAt = now",
				},
			},
			function(world)
				local player = openCivilian(world)
				world.Vehicle.summon(player, CAR1)
				world.Vehicle.summon(player, CAR1)
				return #world.vehicles()
			end,
			1,
		},
		{
			"쿨다운 시작 삭제 → 연속으로 소환된다",
			"VehicleService",
			{ { "state.LastSummonAt = startedAt", "" } },
			function(world)
				local player = openCivilian(world)
				world.Vehicle.summon(player, CAR1)
				return select(2, world.Vehicle.summon(player, CAR1))
			end,
			"Cooldown",
			{ Cooldown = 10 },
		},
		{
			"NoSpace 코드 변경 → 자리가 없는데 다른 코드로 거절한다",
			"VehicleService",
			{ { "return rejectSummon(FarmSummon.Code.NoSpace)", "return rejectSummon(CODE.Failed)" } },
			function(world)
				local player, model = openCivilian(world)
				local at = model.PrimaryPart.Position
				local wall =
					world.addPart(Vector3.new(at.X, world.farmGroundY() + 5, at.Z), Vector3.new(400, 12, 400), "Wall")
				wall.CanCollide = true
				return select(2, world.Vehicle.summon(player, CAR1))
			end,
			"NoSpace",
		},
		{
			"Farmed 옵션 전달 삭제 → 파밍 차량에 세대 표식이 안 붙는다",
			"VehicleService",
			{ { "\t\tFarmed = opts.Farmed,", "" } },
			function(world)
				local player = openCivilian(world)
				world.lock(player, CAR1)
				world.grantFarm(player, "Vehicle", CAR1)
				world.Vehicle.summon(player, CAR1)
				return world.Vehicle.getOwnedVehicles(player)[1]:GetAttribute("VehicleFarmed")
			end,
			1,
		},
		{
			"getSummonInfo 쿨다운 계산 삭제 → 차고 창이 쿨다운을 모른다",
			"VehicleService",
			{ { "serverNow(), state.LastSummonAt) > 0", "serverNow(), state.LastSummonAt) > 1e9" } },
			function(world)
				local player = openCivilian(world)
				world.Vehicle.summon(player, CAR1)
				return world.Vehicle.getSummonInfo(player).CooldownEndsAt > 0
			end,
			true,
			{ Cooldown = 10 },
		},
		{
			"IgnoreWater 를 true 로 → 물 위를 지면으로 읽을 수 없다",
			"FarmPlacement",
			{ { "rayParams.IgnoreWater = false", "rayParams.IgnoreWater = true" } },
			function(world)
				local player = openCivilian(world)
				world.Vehicle.summon(player, CAR1)
				return world.raycastCalls[#world.raycastCalls].IgnoreWater
			end,
			false,
		},
		{
			"충돌하지 않는 파트도 막기 → 통과 가능한 파트가 자리를 막는다",
			"FarmPlacement",
			{ { "if part.CanCollide then", "if true then" } },
			function(world)
				local player, model = openCivilian(world)
				local at = model.PrimaryPart.Position
				local ghost =
					world.addPart(Vector3.new(at.X, world.farmGroundY() + 5, at.Z), Vector3.new(400, 12, 400), "Ghost")
				ghost.CanCollide = false
				return select(2, world.Vehicle.summon(player, CAR1))
			end,
			"Ok",
		},
		{
			"점검 상자에서 캐릭터 제외 삭제 → 자기 몸이 자기 차량 자리를 막는다",
			"FarmPlacement",
			{ { "table.insert(overlapExclude, request.Character)", "" } },
			function(world)
				local player, model = openCivilian(world)
				for _, part in model:GetDescendants() do
					if part.Size ~= nil then
						part.CanCollide = true
					end
				end
				return select(2, world.Vehicle.summon(player, CAR1))
			end,
			"Ok",
			{
				Farm = function(section)
					section.Summon.Candidates = { { Forward = 0, Right = 0 } } -- 자기 발밑 자리 하나
				end,
			},
		},
		{
			"점검 상자에서 대체될 이전 차량 제외 삭제 → 곧 디스폰될 옛 차량이 새 차량 자리를 막는다",
			"FarmPlacement",
			{ { "table.insert(overlapExclude, replacedModel)", "" } },
			function(world)
				local player = openCivilian(world)
				world.Vehicle.summon(player, CAR1) -- 유일한 후보 자리에 첫 차량
				return select(2, world.Vehicle.summon(player, CAR1)) -- 같은 차를 다시 꺼낸다(첫 차량이 대체된다)
			end,
			"Ok",
			{
				Vehicle = function(section)
					section.Summon.Cooldown = 0
				end,
				Farm = function(section)
					section.Summon.Candidates = { { Forward = FarmCfg.Summon.Candidates[1].Forward, Right = 0 } }
				end,
			},
		},
		{
			"Raycast 에서 캐릭터 제외 삭제 → 지면 질의가 자기 몸을 맞힌다",
			"FarmPlacement",
			{ { "table.insert(rayExclude, request.Character)", "" } },
			function(world)
				local player, model = openCivilian(world)
				world.Vehicle.summon(player, CAR1)
				return table.find(world.raycastCalls[#world.raycastCalls].Filter, model) ~= nil
			end,
			true,
		},
		{
			"발밑 높이 계산에서 RootToFoot 삭제 → 높은 지면도 계단으로 통과한다",
			"FarmPlacement",
			{ { "local footY = origin.Y - farm.RootToFoot", "local footY = origin.Y" } },
			function(world)
				local player = openCivilian(world)
				world.setFarmGround(world.farmGroundY() + FarmCfg.Summon.MaxStepUp + 1)
				return select(2, world.Vehicle.summon(player, CAR1))
			end,
			"NoSpace",
		},
		{
			"Farmed 속성 삭제 → 파밍 차량에 세대 속성이 없다",
			"VehicleBody",
			{ { "made:SetAttribute(Names.Attr.VehicleFarmed, options.Farmed)", "" } },
			function(world)
				local player = openCivilian(world)
				world.lock(player, CAR1)
				world.grantFarm(player, "Vehicle", CAR1)
				world.Vehicle.summon(player, CAR1)
				return world.Vehicle.getOwnedVehicles(player)[1]:GetAttribute("VehicleFarmed")
			end,
			1,
		},
		{
			"Farmed 태그 삭제 → 파밍 차량 태그가 없다",
			"VehicleBody",
			{ { "CollectionService:AddTag(made, Names.Tag.Farmed)", "" } },
			function(world)
				local player = openCivilian(world)
				world.lock(player, CAR1)
				world.grantFarm(player, "Vehicle", CAR1)
				world.Vehicle.summon(player, CAR1)
				return world.CollectionService:HasTag(world.Vehicle.getOwnedVehicles(player)[1], "Farmed")
			end,
			true,
		},
	}

	local function outcome(mutation, scenario, options)
		local ok, value = pcall(function()
			return scenario(newWorld(mutation, options))
		end)
		if not ok then
			return "ERROR: " .. tostring(value)
		end
		return value
	end

	t.describe(
		"원본은 시나리오 기대값과 같고 변이체는 달라진다(시험이 변이를 잡는다)",
		function()
			for index, row in MUTANTS do
				local name, target, edits, scenario, expected, options = row[1], row[2], row[3], row[4], row[5], row[6]
				t.test(string.format("변이 %d: %s", index, name), function()
					expect(outcome(nil, scenario, options)).toBe(expected)
					local mutated = outcome({ Target = target, Edits = edits }, scenario, options)
					expect(mutated ~= expected).toBe(true)
				end)
			end
		end
	)

	t.describe("변이 표 자체의 점검", function()
		t.test(
			"변이마다 바꿀 문자열이 소스에 정확히 한 번 있다(소스 변경에 조용히 무뎌지지 않는다)",
			function()
				for _, row in MUTANTS do
					local source = t.readFile(TARGETS[row[2]].path)
					for _, edit in row[3] do
						expect(function()
							Mutate.source(source, edit[1], edit[2])
						end).never.toThrow()
					end
				end
			end
		)

		t.test("변이는 39개다(주석의 번호 목록과 맞는다)", function()
			expect(#MUTANTS).toBe(39)
		end)
	end)
end
