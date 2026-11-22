--!nonstrict
-- D-403 정제소 서버 변이 시험: BuildService·RefineryService 의 핵심 줄을 일부러 망가뜨린 사본이 같은 시나리오에서 원본과 달라지는지 확인한다(원본은 기대값과 같아야 한다).
--   1 건설비를 내지 않는다                              → 건설 뒤 포인트가 그대로다
--   2 설치자가 나가면 정제소도 지운다                   → 정제소가 사라진다
--   3 철거 금지(Protected)를 안 본다                    → 설치자가 철거할 수 있다
--   4 부지 점검을 안 한다                               → 가까운 두 번째 정제소가 지어진다
--   5 개수 상한 훅을 안 본다                            → 상한을 넘겨도 설치가 성공으로 보인다
--   6 파괴돼도 장부를 정리하지 않는다                   → 해금·북마크가 남는다
--   7 진영을 바꿔도 북마크를 지우지 않는다             → 북마크가 남는다
--   8 서버 전체 개수 검사를 안 한다(RefineryService)    → 상한을 넘겨도 설치가 성공한다
local ServiceWorld = require("../../support/ServiceWorld")
local Mutate = require("../../support/Mutate")
local BuildWorld = require("../../support/BuildWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local BuildCfg = t.load("shared/Config/Build")
	local Cfg = t.load("shared/Config/Refinery")
	local Refinery = t.load("shared/Logic/Refinery")
	local SX, SZ = BuildWorld.SITE[1], BuildWorld.SITE[2]
	local COST = Cfg.Build.Cost
	local FRONT = 15

	local SOURCE = {
		BuildService = "src/server/Services/BuildService.luau",
		RefineryService = "src/server/Services/RefineryService.luau",
	}
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"BuildService",
		"RefineryService",
	}

	local function newWorld(mutations)
		local world = ServiceWorld.new({
			services = SERVICES,
			build = true,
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
		})
		expect(world.init()).toBeNil()
		world.start()
		world.installBases({ BuildWorld.simpleBase("Far", SX + 20000, SZ + 20000, { w = 20, d = 20 }) })
		return world
	end

	local function build(world, player, x, z)
		world.standAt(player, x, z + FRONT)
		return world.buildPlace(player, Names.BuildKind.Refinery, x, z, 0)
	end

	local scenarios = {
		-- 건설비를 내고 남은 포인트가 500 인가
		charge = function(world)
			local owner = world.addBuilder("A")
			world.setSummonPoints(owner, COST + 500)
			build(world, owner, SX, SZ)
			return world.getSummonPoints(owner) == 500
		end,
		-- 설치자가 나간 뒤에도 정제소가 남는가
		ownerLeaves = function(world)
			local owner = world.addBuilder("A")
			local _, _, id = build(world, owner, SX, SZ)
			world.removePlayer(owner)
			return world.buildService().getStructure(id) ~= nil
		end,
		-- 설치자의 철거 요청이 막히는가
		protected = function(world)
			local owner = world.addBuilder("A")
			local _, _, id = build(world, owner, SX, SZ)
			world.standAt(owner, SX + 5, SZ)
			local ok = world.buildRemove(owner, id)
			return ok == false
		end,
		-- 가까운(간격 한계의 절반) 두 번째 정제소가 거절되는가
		spacing = function(world)
			local a, b = world.addBuilder("A"), world.addBuilder("B", 60, 60)
			build(world, a, SX, SZ)
			local ok = build(world, b, SX + Cfg.Build.MinRefinerySpacing / 2, SZ)
			return ok == false
		end,
		-- 서버 전체 상한을 넘긴 설치가 거절되는가
		limit = function(world)
			local last = false
			for index = 1, Cfg.Build.MaxCount + 1 do
				local builder = world.addBuilder("B" .. index, 60 * index, 60)
				last = build(world, builder, SX + (index - 1) * (Cfg.Build.MinRefinerySpacing + 100), SZ)
			end
			return last == false
		end,
		-- 부서진 뒤 해금과 북마크가 사라지는가
		destroyed = function(world)
			local owner = world.addBuilder("A")
			local _, _, id = build(world, owner, SX, SZ)
			local ledger = world.Services.RefineryService.getLedger()
			Refinery.donate(Cfg, ledger, {
				RefineryId = id,
				VehicleId = "Eq_Tank_05",
				UserKey = "1",
				Amount = 5000,
				Target = 5000,
				Eligible = true,
			})
			Refinery.bookmark(Cfg, ledger, "1", id)
			local monster = world.addBuildMonster(SX, SZ + 40)
			world.monsterAttack(monster, {
				Origin = Vector3.new(SX, world.buildGroundY() + 15, SZ + 8),
				Range = 30,
				AttackDamage = BuildCfg.Structures.Refinery.Hp / BuildCfg.Melee.DamageMultiplier,
			})
			return not Refinery.isUnlocked(ledger, id, "Eq_Tank_05") and not Refinery.isBookmarked(ledger, "1", id)
		end,
		-- 멀리 있는 사람의 기부가 거절되는가
		donateFar = function(world)
			local owner = world.addBuilder("A")
			local _, _, id = build(world, owner, SX, SZ)
			local far = world.addBuilder("F", 400, 400)
			local ok = world.invoke(far, "Refinery.Donate", id, "Eq_Tank_01", 1000)
			return ok == false
		end,
		-- 북마크도 아니고 멀리 있는 사람의 소환이 거절되는가
		summonAccess = function(world)
			local owner = world.addBuilder("A")
			local _, _, id = build(world, owner, SX, SZ)
			local ledger = world.Services.RefineryService.getLedger()
			Refinery.donate(Cfg, ledger, {
				RefineryId = id,
				VehicleId = "Eq_Tank_01",
				UserKey = "1",
				Amount = 12000,
				Target = 12000,
				Eligible = true,
			})
			local far = world.addBuilder("F", 400, 400)
			local ok = world.invoke(far, "Refinery.Summon", id, "Eq_Tank_01")
			return ok == false
		end,
		-- 정제소 앞 소환 뒤 소환비를 내고 마지막 사용 북마크가 생기는가
		summonFeeAndLast = function(world)
			local owner = world.addBuilder("A")
			local _, _, id = build(world, owner, SX, SZ)
			local ledger = world.Services.RefineryService.getLedger()
			Refinery.donate(Cfg, ledger, {
				RefineryId = id,
				VehicleId = "Eq_Tank_01",
				UserKey = "1",
				Amount = 12000,
				Target = 12000,
				Eligible = true,
			})
			local player = world.addBuilder("P", 400, 400)
			world.standAt(player, SX + 20, SZ + 20)
			local before = world.getSummonPoints(player)
			local ok = world.invoke(player, "Refinery.Summon", id, "Eq_Tank_01")
			local paid = before - world.getSummonPoints(player)
			return ok == true
				and paid == Refinery.summonFee(Cfg, 1200)
				and Refinery.isBookmarked(ledger, tostring(player.UserId), id)
		end,
		-- 진영을 바꾼 사람의 북마크가 지워지는가
		factionBookmarks = function(world)
			local owner = world.addBuilder("A")
			local _, _, id = build(world, owner, SX, SZ)
			local ledger = world.Services.RefineryService.getLedger()
			Refinery.bookmark(Cfg, ledger, tostring(owner.UserId), id)
			world.Services.FactionService.FactionChanged:Fire(owner, "Military", "Civilian", "Switch")
			return not Refinery.isBookmarked(ledger, tostring(owner.UserId), id)
		end,
	}

	-- { 이름, 시나리오, 원본 기대값, 변이 목록 }
	local mutants = {
		{
			"건설비를 내지 않는다",
			"charge",
			true,
			{
				{
					Service = "RefineryService",
					Edits = { { "return ProfileSchema.spendPoints(profile, amount)", "return true" } },
				},
			},
		},
		{
			"설치자가 나가면 정제소도 지운다",
			"ownerLeaves",
			true,
			{
				{
					Service = "BuildService",
					Edits = {
						{
							"if record ~= nil and BuildKinds.Info[record.Kind].Class == CLASS_FACILITY then",
							"if false then",
						},
					},
				},
			},
		},
		{
			"철거 금지를 안 본다",
			"protected",
			true,
			{
				{
					Service = "BuildService",
					Edits = {
						{
							"Protected = structure ~= nil and BuildKinds.Info[structure.Kind].Class == CLASS_FACILITY,",
							"Protected = false,",
						},
					},
				},
			},
		},
		{
			"부지 점검을 안 한다",
			"spacing",
			true,
			{
				{
					Service = "BuildService",
					Edits = { { "if evaluated == CODE.Ok and info.Class == CLASS_FACILITY then", "if false then" } },
				},
			},
		},
		{
			"개수 상한 훅을 안 본다",
			"limit",
			true,
			{
				{
					Service = "BuildService",
					Edits = {
						{
							"if code ~= BuildLedger.Code.Ok or info == nil or info.Class ~= CLASS_FACILITY then",
							"if true then",
						},
					},
				},
			},
		},
		{
			"서버 전체 개수 검사를 안 한다",
			"limit",
			true,
			{
				{
					Service = "RefineryService",
					Edits = {
						{ "if Refinery.canAdd(Config.Refinery, ledger) ~= Refinery.Code.Ok then", "if false then" },
					},
				},
			},
		},
		{
			"파괴돼도 장부를 정리하지 않는다",
			"destroyed",
			true,
			{
				{
					Service = "RefineryService",
					Edits = { { "local removal = Refinery.remove(ledger, id)", "local removal = nil" } },
				},
			},
		},
		{
			"멀리서도 기부할 수 있다",
			"donateFar",
			true,
			{
				{
					Service = "RefineryService",
					Edits = {
						{
							"if not isNear(player, record) then\n\t\tlocal _, code = reject(CODE_TOO_FAR)",
							"if false then\n\t\tlocal _, code = reject(CODE_TOO_FAR)",
						},
					},
				},
			},
		},
		{
			"소환이 북마크·정제소 앞 규칙을 안 본다",
			"summonAccess",
			true,
			{
				{
					Service = "RefineryService",
					Edits = { { "AtRefinery = near,", "AtRefinery = true," } },
				},
			},
		},
		{
			"소환비를 안 낸다",
			"summonFeeAndLast",
			true,
			{
				{
					Service = "RefineryService",
					Edits = {
						{
							"vehicleService.summonRefinery(player, vehicleId, fee)",
							"vehicleService.summonRefinery(player, vehicleId, 0)",
						},
					},
				},
			},
		},
		{
			"직접 소환이 마지막 사용 북마크를 안 만든다",
			"summonFeeAndLast",
			true,
			{
				{
					Service = "RefineryService",
					Edits = { { "Refinery.touchLastUsed(ledger, userKey(player), refineryId)", "local _ = 0" } },
				},
			},
		},
		{
			"진영을 바꿔도 북마크를 지우지 않는다",
			"factionBookmarks",
			true,
			{
				{
					Service = "RefineryService",
					Edits = { { "if newFaction ~= FACTION_CIVILIAN then", "if false then" } },
				},
			},
		},
	}

	t.describe("원본: 모든 시나리오가 기대값과 같다", function()
		for _, case in mutants do
			t.test(case[1] .. " — 원본", function()
				local world = newWorld(nil)
				expect(scenarios[case[2]](world)).toBe(case[3])
			end)
		end
	end)

	t.describe("변이체: 같은 시나리오에서 원본과 달라진다", function()
		for _, case in mutants do
			t.test("변이를 잡는다: " .. case[1], function()
				local world = newWorld(case[4])
				expect(scenarios[case[2]](world) ~= case[3]).toBe(true)
			end)
		end
	end)
end
