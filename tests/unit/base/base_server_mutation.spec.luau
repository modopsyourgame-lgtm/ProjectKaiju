--!nonstrict
-- 8단계 서버 연결부 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 BaseService·AntiAirService·ProjectileService·순수 규칙(BaseStatus·BaseLedger) 사본이 "잡히는지" 확인한다.
-- 서비스는 Roblox 연결부라서 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행하고(나머지는 원본), 순수 규칙은 opts.patches 로 변이 사본의 함수를 얹는다(projectile_server_mutation 과 같은 방식).
-- 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다.
--    1 반파 경계(<=)를 <  로                                  → 정확히 50% 가 반파가 아니다
--    2 반파 재진입 허용(타이머 연장)                          → 반파 중 추가 피해가 RebuildAt 을 늘리고 신호가 또 나온다
--    3 재건 경계(>=)를 >  로                                  → 정확히 30분에 재건되지 않는다
--    4 재건 때 장부 복구 삭제                                  → 재건됐다는데 구조물 HP 가 0 그대로
--    5 소총(Bullet) 종류 거름 삭제                             → 소총이 구조물을 깎는다
--    6 HP 클램프 삭제                                          → 구조물 HP 가 0 아래로 내려간다
--    7 표적에서 "MonsterService 가 괴수로 인정" 검사 삭제      → 괴수 아닌 Model 을 쏜다
--    8 ProjectileService 의 진영 필터(victimAllowed) 삭제      → 포탑 폭발이 군인을 맞힌다(아군 오사)
--    9 AntiAirService 가 포탄 요청에서 TargetFactions 삭제     → 포탑 폭발이 군인을 맞힌다(아군 오사)
--   10 반파 중 포탑 꺼짐 조건 삭제                             → 반파된 기지의 포탑이 쏜다
--   11 알림 대상 진영 거름 삭제                                → 민간인도 알림을 받는다
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BaseWorld = require("../../support/BaseWorld")
	local Mutate = require("../../support/Mutate")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BaseCfg = t.load("shared/Config/Base")
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"BaseService",
		"AntiAirService",
	}
	local SOURCE = {
		BaseService = "src/server/Services/BaseService.luau",
		AntiAirService = "src/server/Services/AntiAirService.luau",
		ProjectileService = "src/server/Services/ProjectileService.luau",
	}
	local LOGIC = {
		BaseStatus = "src/shared/Logic/BaseStatus.luau",
		BaseLedger = "src/shared/Logic/BaseLedger.luau",
	}
	local MELEE = { Kind = "Melee" }
	local REBUILD = BaseCfg.RebuildSeconds
	local PIVOT_Y = 26 -- 한 포탑 기지 "Solo" 의 포신 회전 중심 높이

	-- mutation = { Service = 이름 | Logic = 이름, Edits = { { 찾을 문자열, 바꿀 문자열 }, ... } } (없으면 원본). bases = 기지 목록(기본 defaultBases)
	local function newWorld(mutation, bases)
		local patches = nil
		if mutation ~= nil and mutation.Logic ~= nil then
			patches = {
				["Shared/Logic/" .. mutation.Logic] = function(module)
					local source = t.readFile(LOGIC[mutation.Logic])
					for _, edit in mutation.Edits do
						source = Mutate.source(source, edit[1], edit[2])
					end
					local luau = require("@lune/luau")
					local mutant = luau.load(source, { debugName = "@mutant:" .. mutation.Logic })()
					for key, value in mutant do
						module[key] = value
					end
				end,
			}
		end
		local world = ServiceWorld.new({
			services = SERVICES,
			base = { bases = bases or BaseWorld.defaultBases(), queryable = false },
			patches = patches,
			overrides = function(w)
				local overrides = {}
				if mutation ~= nil and mutation.Service ~= nil then
					local source = t.readFile(SOURCE[mutation.Service])
					for _, edit in mutation.Edits do
						source = Mutate.source(source, edit[1], edit[2])
					end
					overrides[mutation.Service] = w.runSource(source, w.servicesFolder)
				end
				return overrides
			end,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.addGround(20)
		world.Base = world.Services.BaseService
		world.AntiAir = world.Services.AntiAirService
		world.Projectile = world.Services.ProjectileService
		return world
	end

	local function soloBase()
		return BaseWorld.base("Solo", "Ground", 0, 0, 0, {
			{ Id = "Hq", Kind = "Hq", X = 300, Z = 0, W = 10, D = 10, H = 4, Hp = 1000 },
		}, { { X = 0, Z = 0 } })
	end

	-- 기지 A 합계를 정확히 절반(6150/12300)까지 깎는다
	local function halfDestroyA(world)
		world.Base.damageStructure("BaseA/Hq", 4000, MELEE)
		world.Base.damageStructure("BaseA/BarracksA", 2000, MELEE)
		world.Base.damageStructure("BaseA/Garage", 150, MELEE)
	end

	local function person(world, name, faction, position)
		local player = world.addPlayer(name)
		local model, humanoid = world.addHuman(player, { faction = faction, position = position })
		return { Player = player, Model = model, Humanoid = humanoid }
	end

	-- 포탑이 괴수 쪽으로 쏘고 포탄이 터진 뒤, 괴수 곁(반경 안)에 선 군인이 멀쩡한가
	local function soldierUnharmedAfterBlast(world)
		world.addGround(20)
		local soldier = person(world, "Soldier", "Military", Vector3.new(143, PIVOT_Y - 2, 7))
		local halfWidth = world.load("Shared/Assets").get("Bio_Land_T1").Size[1] / 2
		world.addMonster({
			Position = Vector3.new(143 + halfWidth, PIVOT_Y, 0),
			MonsterId = "Bio_Land_T1",
			Health = 60000,
		})
		world.stepAntiAir()
		world.stepFrames(40, 0.05)
		expect(world.Projectile.getCounters().Exploded).toBeGreaterThan(0) -- 폭발은 났다(괴수에게)
		return soldier.Humanoid.Health == soldier.Humanoid.MaxHealth
	end

	-- cases: 시나리오(world → 비교할 값)·기대값(원본)·변이
	local CASES = {
		{
			Name = "반파 경계(<=)를 <  로 바꾸면 정확히 50% 가 반파가 아니다",
			Mutation = {
				Logic = "BaseStatus",
				Edits = { { "if ratio <= cfg.HalfDestroyedRatio then", "if ratio < cfg.HalfDestroyedRatio then" } },
			},
			Expected = "HalfDestroyed",
			Run = function(world)
				halfDestroyA(world)
				return world.Base.getBaseStatus("BaseA").State
			end,
		},
		{
			Name = "반파 재진입을 허용하면 반파 중 추가 피해가 RebuildAt 을 늘리고 신호가 또 나온다",
			Mutation = {
				Logic = "BaseStatus",
				Edits = { { "if status.State ~= BaseStatus.State.Intact then", "if false then" } },
			},
			Expected = { true, 1 },
			Run = function(world)
				local halves = 0
				world.Base.BaseHalfDestroyed:Connect(function()
					halves += 1
				end)
				halfDestroyA(world)
				local first = world.Base.getBaseStatus("BaseA").RebuildAt
				world.advance(100)
				world.Base.damageStructure("BaseA/Depot", 1800, MELEE)
				return { world.Base.getBaseStatus("BaseA").RebuildAt == first, halves }
			end,
		},
		{
			Name = "재건 경계(>=)를 >  로 바꾸면 정확히 30분(RebuildAt)에 재건되지 않는다",
			Mutation = { Logic = "BaseStatus", Edits = { { "if now >= rebuildAt then", "if now > rebuildAt then" } } },
			Expected = "Intact",
			Run = function(world)
				halfDestroyA(world)
				world.fastForward(REBUILD) -- 마지막 틱이 정확히 RebuildAt
				return world.Base.getBaseStatus("BaseA").State
			end,
		},
		{
			Name = "재건 때 장부 복구(restoreBase)를 지우면 재건 뒤에도 HP 가 0 이다",
			Mutation = {
				Service = "BaseService",
				Edits = { { "BaseLedger.restoreBase(ledgerNow, baseId)", "-- (변이) 복구 삭제" } },
			},
			Expected = 4000,
			Run = function(world)
				halfDestroyA(world)
				world.fastForward(REBUILD)
				return (world.Base.getStructureHp("BaseA/Hq"))
			end,
		},
		{
			Name = "소총(Bullet) 종류 거름을 지우면 소총이 구조물을 깎는다",
			Mutation = {
				Service = "BaseService",
				Edits = {
					{
						'if type(source) ~= "table" or not BaseLedger.kindAllowed(Config.Base.DamageKinds, source.Kind) then',
						'if type(source) ~= "table" then',
					},
				},
			},
			Expected = { 0, 4000 },
			Run = function(world)
				local applied = world.Base.damageStructure("BaseA/Hq", 100, { Kind = "Bullet" })
				return { applied, (world.Base.getStructureHp("BaseA/Hq")) }
			end,
		},
		{
			Name = "HP 클램프를 지우면 구조물 HP 가 0 아래로 내려간다",
			Mutation = {
				Logic = "BaseLedger",
				Edits = { { "local applied = math.min(amount, before)", "local applied = amount" } },
			},
			Expected = { 1800, 0 },
			Run = function(world)
				local applied = world.Base.damageStructure("BaseA/Depot", 5000, MELEE)
				return { applied, (world.Base.getStructureHp("BaseA/Depot")) }
			end,
		},
		{
			Name = "표적 검사에서 MonsterService 의 괴수 인정(isMonster)을 지우면 괴수가 아닌 Model 을 쏜다",
			Mutation = {
				Service = "AntiAirService",
				Edits = {
					{ "if monsterService ~= nil and monsterService.isMonster(instance) ~= true then", "if false then" },
				},
			},
			Expected = 0,
			Bases = "solo",
			Run = function(world)
				local impostor = world.addTarget({
					Kind = "Character",
					Faction = "Civilian",
					Position = Vector3.new(100, PIVOT_Y, 0),
				})
				world.CollectionService:AddTag(impostor.Model, Names.Tag.Monster)
				world.fakes.MonsterService.isMonster = function()
					return false -- 태그만 있고 괴수는 아니다
				end
				world.stepAntiAir(4)
				return #world.shots()
			end,
		},
		{
			Name = "ProjectileService 의 진영 필터(victimAllowed)를 지우면 포탑 폭발이 군인을 맞힌다",
			Mutation = {
				Service = "ProjectileService",
				Edits = { { "return Projectile.victimAllowed(allowed, victimFactionOf(victim))", "return true" } },
			},
			Expected = true,
			Bases = "solo",
			Run = soldierUnharmedAfterBlast,
		},
		{
			Name = "AntiAirService 가 포탄 요청에서 TargetFactions 를 빼면 포탑 폭발이 군인을 맞힌다",
			Mutation = {
				Service = "AntiAirService",
				Edits = { { "TargetFactions = spec.TargetFactions,", "-- (변이) TargetFactions 삭제" } },
			},
			Expected = true,
			Bases = "solo",
			Run = soldierUnharmedAfterBlast,
		},
		{
			Name = "반파 중 포탑 꺼짐 조건을 지우면 반파된 기지의 포탑이 쏜다",
			Mutation = {
				Service = "AntiAirService",
				Edits = {
					{
						"local enabled = AntiAir.isEnabled(cfg, baseState, Config.Debug.AntiAir.Disabled)",
						"local enabled = true",
					},
				},
			},
			Expected = 0,
			Run = function(world)
				world.addMonster({ Position = Vector3.new(1000, 40, 800), MonsterId = "Bio_Land_T1", Health = 60000 })
				halfDestroyA(world)
				world.stepAntiAir(4)
				return #world.shots()
			end,
		},
		{
			Name = "알림 대상 진영 거름을 지우면 민간인도 반파 알림을 받는다",
			Mutation = {
				Service = "BaseService",
				Edits = {
					{
						"if faction ~= nil and Config.Base.Notify.Factions[faction] == true then",
						"if faction ~= nil then",
					},
				},
			},
			Expected = 1,
			Run = function(world)
				for _, spec in { { "Soldier", "Military" }, { "Civ", "Civilian" } } do
					local player = world.addPlayer(spec[1])
					expect(world.select(player, spec[2])).toBe(true)
				end
				halfDestroyA(world)
				return #world.statusEvents()[1].Players
			end,
		},
	}

	t.describe("원본은 기대값과 같고 변이체는 달라진다", function()
		for _, case in CASES do
			t.test(case.Name, function()
				local bases = if case.Bases == "solo" then { soloBase() } else nil
				local original = case.Run(newWorld(nil, bases))
				expect(original).toEqual(case.Expected)
				local mutant = case.Run(newWorld(case.Mutation, bases))
				expect(mutant).never.toEqual(case.Expected)
			end)
		end
	end)

	t.describe("변이 도구 점검: 바꿀 문자열이 소스에 정확히 한 번 있어야 한다", function()
		t.test(
			"모든 변이의 찾을 문자열이 원본 소스에 그대로 있다(소스가 바뀌어도 조용히 무뎌지지 않는다)",
			function()
				for _, case in CASES do
					local mutation = case.Mutation
					local path = if mutation.Service ~= nil then SOURCE[mutation.Service] else LOGIC[mutation.Logic]
					local source = t.readFile(path)
					for _, edit in mutation.Edits do
						expect(function()
							Mutate.source(source, edit[1], edit[2])
						end).never.toThrow()
					end
				end
			end
		)
	end)
end
