--!nonstrict
-- 6a 서버 연결부 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 VehicleService·CombatService 사본이 "잡히는지" 확인한다.
-- 서비스는 Roblox 연결부라서 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행한다(나머지 서비스·순수 모듈은 원본, detectflight_server_mutation 과 같은 방식).
-- 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다.
--    1 해금 확인(ShopService.isUnlocked)을 지운다          → 잠기지 않은 차량도 소환된다
--    2 패드 거리(플레이어 위치) 검사를 지운다              → 기지에서 먼 곳에서도 소환된다
--    3 플레이어당 1대 규칙(이전 차량 대체)을 지운다         → 소환할수록 차량이 쌓인다
--    4 소환 쿨다운 기록을 지운다                            → 연속 소환이 된다
--    5 교차 탑승을 막는다                                   → 민간인이 군 차량에 못 탄다
--    6 괴수 탑승을 허용한다                                 → 괴수가 차량에 탄다
--    7 속도 점검 결과(강제 정지)를 무시한다                 → 순간 이동해도 운전자가 그대로 앉아 있다
--    8 비어 있는 좌석 잠금(접촉 앉기 차단)을 지운다         → 내린 뒤 걸어가 닿으면 다시 앉는다
--    9 탑승 승인 표시 확인을 지운다                         → 승인 없이 앉아도 탑승이 확정된다
--   10 퇴장 정리를 지운다                                   → 진영이 없는 소유자가 나가도 차량이 남는다
--   11 진영 전환 정리를 지운다                              → 진영을 바꿔도 차량이 남는다
--   12 하차 때 서버 소유권 복귀를 지운다                    → 내린 뒤에도 운전자가 소유권을 쥔다
--   13 운전석 탑승 때 소유권 이전을 지운다                  → 운전자가 소유권을 못 받는다
--   14 재탑승 잠금 기록을 지운다                            → 내려놓은 직후 다시 앉는다
--   15 파괴 때 탑승자 Kill 을 지운다                        → 탑승자가 죽지 않는다
--   16 차량 피아 판정(CombatService)을 지운다               → 같은 클랜 운전자 차량도 맞는다
--   17 데미지 불가 차량 통과 규칙(CombatService)을 지운다   → 본인 차량이 탄을 막고 맞는다
--   18 탑승 중 소지품 무기 사격 거절(Seated)을 지운다       → 탑승한 채 쏜다
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local Mutate = require("../../support/Mutate")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local SOURCE = {
		VehicleService = "src/server/Services/VehicleService.luau",
		CombatService = "src/server/Services/CombatService.luau",
	}
	local NEAR_PADS = Vector3.new(125, 21, 125) -- BaseA 의 두 지상 패드(100,130)·(130,130) 모두 범위 안
	local TANK_AT = Vector3.new(50, 22, 0)
	local FORWARD = Vector3.new(0, 0, -1)

	-- mutation = { Service = "VehicleService"|"CombatService", Edits = { { 찾을 문자열, 바꿀 문자열 }, ... } } 를 소스에 적용한다(없으면 원본)
	local function newWorld(mutations, vehicleOpts, vehicleConfig)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "WeaponService", "CombatService", "VehicleService" },
			vehicle = vehicleOpts or true,
			overrides = function(w)
				local overrides = {}
				for _, mutation in mutations or {} do
					local source = t.readFile(SOURCE[mutation.Service])
					for _, edit in mutation.Edits do
						source = Mutate.source(source, edit[1], edit[2])
					end
					overrides[mutation.Service] = w.runSource(source, w.servicesFolder)
				end
				return overrides
			end,
			config = {
				Debug = function(section)
					section.Vehicle.SkipDefaultVehicles = true
				end,
				Vehicle = vehicleConfig,
				Weapons = function(section)
					for _, cfg in section do
						cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
					end
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.Combat = world.Services.CombatService
		world.cfg = world.Config.Vehicle
		return world
	end

	local function addPerson(world, name, faction, position)
		local player = world.addPlayer(name)
		local model, humanoid =
			world.addHuman(player, { faction = faction or "Military", position = position or NEAR_PADS })
		return player, model, humanoid
	end

	local function noCooldown(section)
		section.Summon.Cooldown = 0
	end

	local function tankAt(world, opts)
		return world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT), opts)
	end

	local function driverSeat(vehicle)
		return vehicle:FindFirstChild("SeatDriver")
	end

	local function board(world, player, vehicle, seatName)
		world.moveCharacter(player.Character, TANK_AT + Vector3.new(0, 2.5, 0))
		world.triggerSeat(player, vehicle:FindFirstChild(seatName or "SeatDriver"))
	end

	-- 시나리오들: 월드를 받아 관찰값 하나를 돌려준다. 원본의 관찰값 = expected, 변이체는 달라야 한다.
	local scenarios = {
		unlock = function(world)
			local player = addPerson(world, "A")
			local _, code = world.Vehicle.summon(player, "Mil_Tank_T1")
			return code
		end,
		far = function(world)
			local player = addPerson(world, "A", "Military", Vector3.new(2000, 21, 2000))
			world.unlock(player, "Mil_Tank_T1")
			local _, code = world.Vehicle.summon(player, "Mil_Tank_T1")
			return code
		end,
		onePerPlayer = function(world)
			local player = addPerson(world, "A")
			world.unlock(player, "Mil_Tank_T1")
			world.Vehicle.summon(player, "Mil_Tank_T1")
			world.Vehicle.summon(player, "Mil_Tank_T1")
			return #world.vehicles()
		end,
		cooldown = function(world)
			local player = addPerson(world, "A")
			world.unlock(player, "Mil_Tank_T1")
			world.Vehicle.summon(player, "Mil_Tank_T1")
			local _, code = world.Vehicle.summon(player, "Mil_Tank_T1")
			return code
		end,
		cross = function(world)
			local player = addPerson(world, "C", "Civilian", TANK_AT)
			board(world, player, tankAt(world))
			return world.seatOf(player) ~= nil
		end,
		monster = function(world)
			local monster = world.addPlayer("M")
			world.spawnMonster(monster, { monsterId = "Bio_Land_T1", position = TANK_AT })
			world.triggerSeat(monster, driverSeat(world.Vehicle.summonForTest("Civ_Vehicle_1", CFrame.new(TANK_AT))))
			return world.seatOf(monster) ~= nil
		end,
		speedCheck = function(world)
			local player = addPerson(world, "D")
			local vehicle = tankAt(world)
			board(world, player, vehicle)
			vehicle:PivotTo(CFrame.new(TANK_AT + Vector3.new(1e5, 0, 0)))
			for _ = 1, world.cfg.Check.ViolationTicks do
				world.step(world.cfg.Check.CheckInterval)
			end
			return world.seatOf(player) ~= nil
		end,
		touchAfterExit = function(world)
			local player = addPerson(world, "A")
			local vehicle = tankAt(world)
			board(world, player, vehicle)
			world.leaveSeat(player)
			return world.touchSit(player, driverSeat(vehicle))
		end,
		unauthorizedSit = function(world)
			local player, _, humanoid = addPerson(world, "A")
			local vehicle = tankAt(world)
			world.moveCharacter(player.Character, TANK_AT + Vector3.new(0, 2.5, 0))
			driverSeat(vehicle):Sit(humanoid)
			return world.seatOf(player) ~= nil
		end,
		quit = function(world)
			local owner = world.addPlayer("Unselected")
			tankAt(world, { Owner = owner })
			world.removePlayer(owner)
			return #world.vehicles()
		end,
		factionSwitch = function(world)
			local owner = addPerson(world, "Owner")
			world.unlock(owner, "Mil_Tank_T1")
			world.Vehicle.summon(owner, "Mil_Tank_T1")
			world.select(owner, "Monster")
			return #world.vehicles()
		end,
		ownerBack = function(world)
			local player = addPerson(world, "D")
			local vehicle = tankAt(world)
			board(world, player, vehicle)
			world.leaveSeat(player)
			return world.networkOwnerOf(vehicle.PrimaryPart) == nil
		end,
		ownerGiven = function(world)
			local player = addPerson(world, "D")
			local vehicle = tankAt(world)
			board(world, player, vehicle)
			return world.networkOwnerOf(vehicle.PrimaryPart) == player
		end,
		reseatLock = function(world)
			local player = addPerson(world, "D")
			local vehicle = tankAt(world)
			board(world, player, vehicle)
			world.exitVehicle(player)
			board(world, player, vehicle, "SeatP1")
			return world.seatOf(player) ~= nil
		end,
		killOccupants = function(world)
			local player, model = addPerson(world, "D")
			local vehicle = tankAt(world)
			board(world, player, vehicle)
			world.Vehicle.damage(vehicle, 1e9, { Kind = "Environment" })
			return world.healthOf(model) <= 0
		end,
		clanPair = function(world)
			world.Services.RelationService.setClanResolver(function()
				return true
			end)
			local shooter = addPerson(world, "Shooter")
			local driver = addPerson(world, "Driver")
			local vehicle = tankAt(world)
			board(world, driver, vehicle)
			return world.Combat.applyDamage({ Attacker = shooter, Victim = vehicle, Amount = 100, Kind = "Heavy" }).Applied
		end,
		ownShot = function(world)
			local shooter = addPerson(world, "Shooter", "Military", Vector3.new(0, 5, 0))
			world.advance(1)
			world.Vehicle.summonForTest("Civ_Vehicle_1", CFrame.new(Vector3.new(0, 6, -15)), { Owner = shooter })
			local behind = world.Vehicle.summonForTest("Civ_Vehicle_2", CFrame.new(Vector3.new(0, 6, -60)))
			world.seq = (world.seq or 0) + 1
			world.advance(2)
			world.fireEvent(shooter, "Combat.Fire", 1, FORWARD, world.serverTime, world.seq)
			return behind:GetAttribute("VehicleHealth") < behind:GetAttribute("VehicleMaxHealth") -- 본인 차량을 통과해 뒤 차량이 맞는다
		end,
		seatedShot = function(world)
			local shooter = addPerson(world, "Shooter", "Military", TANK_AT)
			world.advance(1)
			board(world, shooter, tankAt(world), "SeatP1")
			world.seq = (world.seq or 0) + 1
			world.advance(2)
			world.fireEvent(shooter, "Combat.Fire", 1, FORWARD, world.serverTime, world.seq)
			return world.Combat.getStats().Shots
		end,
	}

	local mutants = {
		{
			"해금 확인 삭제",
			"unlock",
			"NotUnlocked",
			{ { Service = "VehicleService", Edits = { { "Unlocked = unlocked,", "Unlocked = true," } } } },
		},
		{
			"패드 거리 검사 삭제",
			"far",
			"NoPad",
			{
				{
					Service = "VehicleService",
					Edits = { { "PlayerPos = playerPoint(character),", "PlayerPos = { x = 100, z = 130 }," } },
				},
			},
			nil,
		},
		{
			"플레이어당 1대 규칙 삭제",
			"onePerPlayer",
			1,
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"replaced = VehicleRules.planResummon(VehiclesData, ownedEntries(player.UserId), vehicleId)",
							"replaced = {}",
						},
					},
				},
			},
			noCooldown,
		},
		{
			"쿨다운 기록 삭제",
			"cooldown",
			"Cooldown",
			{ { Service = "VehicleService", Edits = { { "state.LastSummonAt = now", "local _ = 0" } } } },
		},
		{
			"교차 탑승 금지",
			"cross",
			true,
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"local code = VehicleRules.canBoard(Config.Vehicle, {",
							"if record.Info.Faction ~= factionService.getFaction(player) then\n\t\treturn\n\tend\n\tlocal code = VehicleRules.canBoard(Config.Vehicle, {",
						},
					},
				},
			},
		},
		{
			"괴수 탑승 허용",
			"monster",
			false,
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"\t\tHasBody = true,\n\t\tFaction = factionService.getFaction(player),",
							'\t\tHasBody = true,\n\t\tFaction = "Military",',
						},
					},
				},
			},
		},
		{
			"속도 점검 삭제",
			"speedCheck",
			false,
			{ { Service = "VehicleService", Edits = { { "if verdict.Stop then", "if false then" } } } },
		},
		{
			"접촉 앉기 차단 삭제(비어 있는 좌석 잠금)",
			"touchAfterExit",
			false,
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"\tseatRec.Humanoid = nil\n\tsetSeatDisabled(seatRec.Part, true)",
							"\tseatRec.Humanoid = nil\n\tsetSeatDisabled(seatRec.Part, false)",
						},
						{
							"\t-- 점유자 없음\n\tsetSeatDisabled(seat, true)",
							"\t-- 점유자 없음\n\tsetSeatDisabled(seat, false)",
						},
					},
				},
			},
		},
		{
			"탑승 승인 표시 확인 삭제",
			"unauthorizedSit",
			false,
			{ { Service = "VehicleService", Edits = { { "and pendingBoard[seat] == player", "and true" } } } },
			nil,
			{ sitIgnoresDisabled = true },
		},
		{
			"퇴장 정리 삭제",
			"quit",
			0,
			{
				{
					Service = "VehicleService",
					Edits = { { "despawnOwned(player.UserId, REASON_OWNER_LEFT)", "local _ = 0" } },
				},
			},
		},
		{
			"진영 전환 정리 삭제",
			"factionSwitch",
			0,
			{
				{
					Service = "VehicleService",
					Edits = { { "despawnOwned(player.UserId, REASON_FACTION)", "local _ = 0" } },
				},
			},
		},
		{
			"하차 때 서버 소유권 복귀 삭제",
			"ownerBack",
			true,
			{ { Service = "VehicleService", Edits = { { "record.Primary:SetNetworkOwner(nil)", "local _ = 0" } } } },
		},
		{
			"운전석 탑승 때 소유권 이전 삭제",
			"ownerGiven",
			true,
			{ { Service = "VehicleService", Edits = { { "record.Primary:SetNetworkOwner(player)", "local _ = 0" } } } },
		},
		{
			"재탑승 잠금 기록 삭제",
			"reseatLock",
			false,
			{
				{
					Service = "VehicleService",
					Edits = {
						{
							"ensurePlayerState(player).ReseatLockedUntil = serverNow() + Config.Vehicle.Board.ReseatLockSeconds",
							"local _ = 0",
						},
					},
				},
			},
		},
		{
			"파괴 때 탑승자 Kill 삭제",
			"killOccupants",
			true,
			{
				{
					Service = "VehicleService",
					Edits = { { 'if fate.Action == "Kill" and combatService ~= nil then', "if false then" } },
				},
			},
		},
		{
			"차량 피아 판정 삭제",
			"clanPair",
			false,
			{
				{
					Service = "CombatService",
					Edits = {
						{
							"return { Allowed = allowed, Code = code, Faction = ctx.Faction, AttackerFaction = attackerFaction }",
							"return { Allowed = true, Code = code, Faction = ctx.Faction, AttackerFaction = attackerFaction }",
						},
					},
				},
			},
		},
		{
			"데미지 불가 차량 통과 규칙 삭제",
			"ownShot",
			true,
			{
				{
					Service = "CombatService",
					Edits = { { "return decision ~= nil and decision.Allowed", "return decision ~= nil" } },
				},
			},
		},
		{
			"탑승 중 사격 거절(Seated) 삭제",
			"seatedShot",
			0,
			{
				{
					Service = "CombatService",
					Edits = { { "if (humanoid :: Humanoid).SeatPart ~= nil then", "if false then" } },
				},
			},
		},
	}

	t.describe("원본은 기대값을 만든다(변이 시험의 기준선)", function()
		for _, mutant in mutants do
			local name, scenario, expected, _, vehicleConfig, vehicleOpts = table.unpack(mutant, 1, 6)
			t.test(name .. ": " .. scenario, function()
				local world = newWorld(nil, vehicleOpts, vehicleConfig)
				expect(scenarios[scenario](world)).toBe(expected)
			end)
		end
	end)

	t.describe("핵심 줄을 망가뜨린 변이체는 다른 결과를 낸다(스펙이 잡는다)", function()
		for _, mutant in mutants do
			local name, scenario, expected, mutations, vehicleConfig, vehicleOpts = table.unpack(mutant, 1, 6)
			t.test(name, function()
				local world = newWorld(mutations, vehicleOpts, vehicleConfig)
				expect(scenarios[scenario](world)).never.toBe(expected)
			end)
		end
	end)
end
