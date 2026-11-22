--!nonstrict
-- D-403 2단계: 정제소 건설·파괴·장부 연동 서버 시뮬레이션(진짜 BuildService·RefineryService·FactionService·RelationService 를 ServiceWorld 의 가짜 세계에서 실행).
-- 확인하는 것: 건설 메뉴 종류(정제소)·건설비 차감(모자라면 거절·되돌림)·서버 전체 개수 상한·한 사람 1개·기지/다른 정제소와의 거리·평탄한 부지·철거 불가·설치자가 나가거나 진영을 바꿔도 남음·
--   괴수 근접으로 부서짐(해금·모금·북마크 정리)·같은 클랜 피해 무시·북마크는 진영 변경 때 정리·RefineryService 가 없으면 못 짓는다·기존 건설물(벽)은 영향 없음.
-- 확인하지 못하는 것: 실제 모델·ProximityPrompt·화면 → PROGRESS.md 의 사용자 직접 확인 목록.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local BuildWorld = require("../../support/BuildWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BuildCfg = t.load("shared/Config/Build")
	local Cfg = t.load("shared/Config/Refinery")
	local Refinery = t.load("shared/Logic/Refinery")
	local SX, SZ = BuildWorld.SITE[1], BuildWorld.SITE[2]
	local KIND = Names.BuildKind.Refinery
	local COST = Cfg.Build.Cost

	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"BuildService",
		"RefineryService",
	}

	local function newWorld(extra, services)
		local opts = { services = services or SERVICES, build = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		-- 시험 편의: 기지를 아주 멀리 둔다(기지 거리 시험이 따로 있다)
		world.installBases({ BuildWorld.simpleBase("Far", SX + 20000, SZ + 20000, { w = 20, d = 20 }) })
		return world
	end

	local function wait(world)
		world.stepBuildTime(BuildCfg.Place.Cooldown + 0.5)
	end

	-- 설치자는 정제소 자리에서 FRONT 만큼 떨어진 곳에 선다(벽처럼 캐릭터가 자리 안에 있으면 Blocked)
	local FRONT = 15
	local function build(world, player, x, z, yaw)
		world.standAt(player, x, z + FRONT)
		return world.buildPlace(player, KIND, x, z, yaw or 0)
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	t.describe("건설: 건설비·개수·거리·부지", function()
		t.test("정제소를 지으면 건설비가 빠지고 모델·장부·건설물 개수가 생긴다", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			world.setSummonPoints(owner, COST + 500)
			local service = world.Services.RefineryService
			local added = record(service.Added)
			local ok, code, id = build(world, owner, SX, SZ)
			expect({ ok, code }).toEqual({ true, "Ok" })
			expect(world.getSummonPoints(owner)).toBe(500)
			expect(service.has(id)).toBe(true)
			expect(service.getCount()).toBe(1)
			expect(#added).toBe(1)
			expect(added[1][1]).toBe(id)
			expect(added[1][2]).toBe(owner.UserId)
			local model = world.buildModel(id)
			expect(model).never.toBeNil()
			expect(model:GetAttribute(Names.Attr.BuildKind)).toBe(KIND)
			expect(model:GetAttribute(Names.Attr.BuildHpRatio)).toBe(1)
			expect(world.buildService().getStructure(id).MaxHp).toBe(BuildCfg.Structures.Refinery.Hp)
			expect(world.buildGetState(owner).Counts.Refinery).toBe(1)
		end)

		t.test("모양: 본관 + 원통 탱크 2개 + 굴뚝 1개(기본 파트만)", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			local _, _, id = build(world, owner, SX, SZ)
			local model = world.buildModel(id)
			local cylinders = 0
			for _, name in { "TankA", "TankB", "Chimney" } do
				local part = model:FindFirstChild(name)
				expect(part).never.toBeNil()
				if part.Shape ~= model.PrimaryPart.Shape then
					cylinders += 1 -- 본관(Body)은 상자라 모양이 다르면 원통
				end
			end
			expect(cylinders).toBe(3)
			expect(model.PrimaryPart.Name).toBe("Body")
		end)

		t.test("포인트가 모자라면 거절되고 모델·장부·포인트가 그대로다", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			world.setSummonPoints(owner, COST - 1)
			local ok, code = build(world, owner, SX, SZ)
			expect({ ok, code }).toEqual({ false, "NotEnoughPoints" })
			expect(world.getSummonPoints(owner)).toBe(COST - 1)
			expect(world.Services.RefineryService.getCount()).toBe(0)
			expect(#world.buildModels()).toBe(0)
			world.setSummonPoints(owner, COST) -- 딱 건설비만큼이면 지을 수 있다(경계 포함)
			wait(world)
			expect((build(world, owner, SX, SZ))).toBe(true)
			expect(world.getSummonPoints(owner)).toBe(0)
		end)

		t.test("한 사람은 정제소를 1개만 둘 수 있다(KindLimit)", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			expect((build(world, owner, SX, SZ))).toBe(true)
			wait(world)
			local ok, code = build(world, owner, SX + Cfg.Build.MinRefinerySpacing + 100, SZ)
			expect({ ok, code }).toEqual({ false, "KindLimit" })
		end)

		t.test("서버 전체 상한(4)에서 RefineryLimit", function()
			local world = newWorld()
			local builders = {}
			for index = 1, Cfg.Build.MaxCount + 1 do
				builders[index] = world.addBuilder("B" .. index, 60 * index, 60)
			end
			for index = 1, Cfg.Build.MaxCount do
				local ok = build(world, builders[index], SX + (index - 1) * (Cfg.Build.MinRefinerySpacing + 100), SZ)
				expect({ index, ok }).toEqual({ index, true })
			end
			expect(world.Services.RefineryService.getCount()).toBe(Cfg.Build.MaxCount)
			local last = builders[Cfg.Build.MaxCount + 1]
			local ok, code = build(world, last, SX + Cfg.Build.MaxCount * (Cfg.Build.MinRefinerySpacing + 100), SZ)
			expect({ ok, code }).toEqual({ false, "RefineryLimit" })
			expect(world.getSummonPoints(last)).toBe(100000) -- 거절되면 포인트가 빠지지 않는다
		end)

		t.test(
			"다른 정제소와의 간격: 한계보다 가까우면 TooCloseRefinery, 딱 한계면 통과",
			function()
				local world = newWorld()
				local a, b = world.addBuilder("A"), world.addBuilder("B", 60, 60)
				expect((build(world, a, SX, SZ))).toBe(true)
				local ok, code = build(world, b, SX + Cfg.Build.MinRefinerySpacing - 1, SZ)
				expect({ ok, code }).toEqual({ false, "TooCloseRefinery" })
				wait(world)
				ok = build(world, b, SX + Cfg.Build.MinRefinerySpacing, SZ)
				expect(ok).toBe(true)
			end
		)

		t.test("군사기지에서 가까우면 TooCloseBase(경계 포함 통과)", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			world.installBases({ BuildWorld.simpleBase("BaseA", SX, SZ - 3000, { w = 100, d = 80 }) })
			local nearX, nearZ = world.baseEdge("BaseA", Cfg.Build.MinBaseDistance - 5)
			local ok, code = build(world, owner, nearX, nearZ)
			expect({ ok, code }).toEqual({ false, "TooCloseBase" })
			wait(world)
			local farX, farZ = world.baseEdge("BaseA", Cfg.Build.MinBaseDistance + 5)
			expect((build(world, owner, farX, farZ))).toBe(true)
		end)

		t.test("평탄하지 않은 부지(표본 지면 높이 차가 한계 초과)는 NotFlat", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			local base = world.buildGroundAt(SX, SZ)
			world.setBuildGround(function(x, _z)
				return base + (if x > SX + 6 then Cfg.Build.MaxHeightDelta + 1 else 0)
			end)
			local ok, code = build(world, owner, SX, SZ)
			expect({ ok, code }).toEqual({ false, "NotFlat" })
			world.setBuildGround(function(x, _z)
				return base + (if x > SX + 6 then Cfg.Build.MaxHeightDelta else 0)
			end)
			wait(world)
			expect((build(world, owner, SX, SZ))).toBe(true) -- 높이 차가 정확히 한계면 통과
		end)

		t.test(
			"RefineryService 가 없으면 정제소는 지을 수 없다(Invalid)·벽은 지을 수 있다",
			function()
				local world = newWorld(nil, {
					"FactionService",
					"RelationService",
					"CombatService",
					"VehicleService",
					"ProjectileService",
					"BuildService",
				})
				local owner = world.addBuilder("A")
				local ok, code = build(world, owner, SX, SZ)
				expect({ ok, code }).toEqual({ false, "Invalid" })
				wait(world)
				expect((world.buildPlace(owner, "Wall", SX + 6, SZ, 0))).toBe(true)
			end
		)

		t.test("군인은 지을 수 없다(WrongFaction)·건설비는 빠지지 않는다", function()
			local world = newWorld()
			local soldier = world.addSoldier("S")
			local ok, code = world.buildPlace(soldier, KIND, SX, SZ, 0)
			expect({ ok, code }).toEqual({ false, "WrongFaction" })
			expect(world.getSummonPoints(soldier)).toBe(100000)
		end)
	end)

	t.describe("철거 불가·설치자가 나가도 남음", function()
		t.test("설치자도 철거할 수 없다(Protected)", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			local _, _, id = build(world, owner, SX, SZ)
			world.standAt(owner, SX + 5, SZ)
			expect({ world.buildRemove(owner, id) }).toEqual({ false, "Protected" })
			expect(world.Services.RefineryService.has(id)).toBe(true)
		end)

		t.test(
			"설치자가 서버를 나가거나 진영을 바꿔도 남고, 나간 사람의 북마크만 지워진다",
			function()
				local world = newWorld()
				local owner = world.addBuilder("A")
				local other = world.addBuilder("B", 40, 0)
				local _, _, id = build(world, owner, SX, SZ)
				local service = world.Services.RefineryService
				local ledger = service.getLedger()
				Refinery.bookmark(Cfg, ledger, tostring(owner.UserId), id)
				Refinery.bookmark(Cfg, ledger, tostring(other.UserId), id)
				world.Services.FactionService.FactionChanged:Fire(owner, "Military", "Civilian", "Switch")
				expect(world.Services.RefineryService.has(id)).toBe(true)
				expect(Refinery.isBookmarked(ledger, tostring(owner.UserId), id)).toBe(false) -- 진영을 바꾼 사람의 북마크
				expect(Refinery.isBookmarked(ledger, tostring(other.UserId), id)).toBe(true)
				world.removePlayer(owner)
				expect(service.has(id)).toBe(true)
				expect(world.buildModel(id)).never.toBeNil()
				world.removePlayer(other)
				expect(Refinery.isBookmarked(ledger, tostring(other.UserId), id)).toBe(false)
			end
		)

		t.test("다른 건설물(벽)은 설치자가 나가면 예전처럼 사라진다", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			local _, _, refineryId = build(world, owner, SX, SZ)
			wait(world)
			local _, _, wallId = world.buildPlace(owner, "Wall", SX + 20, SZ + 20, 0)
			expect(wallId).never.toBeNil()
			world.removePlayer(owner)
			expect(world.buildService().getStructure(wallId)).toBeNil()
			expect(world.buildService().getStructure(refineryId)).never.toBeNil()
		end)
	end)

	t.describe("체력과 파괴(기존 건설물 규칙 재사용)", function()
		local function destroy(world, id, monster, structureHp)
			world.monsterAttack(monster, {
				Origin = Vector3.new(SX, world.buildGroundY() + 15, SZ + 8),
				Range = 30,
				AttackDamage = structureHp / BuildCfg.Melee.DamageMultiplier,
			})
			return world.buildService().getStructure(id) == nil
		end

		t.test(
			"괴수 근접으로 부서지면 해금·모금·북마크가 모두 사라지고 같은 자리에 재건되지 않는다",
			function()
				local world = newWorld()
				local owner = world.addBuilder("A")
				local donor = world.addBuilder("D", 40, 0)
				local _, _, id = build(world, owner, SX, SZ)
				local service = world.Services.RefineryService
				local ledger = service.getLedger()
				local removed = record(service.Removed)
				-- 해금 1대, 모금 중 1대, 북마크 2명
				Refinery.donate(Cfg, ledger, {
					RefineryId = id,
					VehicleId = "Eq_Tank_05",
					UserKey = "1",
					Amount = 5000,
					Target = 5000,
					Eligible = true,
				})
				Refinery.donate(Cfg, ledger, {
					RefineryId = id,
					VehicleId = "Eq_Tank_06",
					UserKey = tostring(donor.UserId),
					Amount = 700,
					Target = 9000,
					Eligible = true,
				})
				Refinery.bookmark(Cfg, ledger, tostring(owner.UserId), id)
				Refinery.touchLastUsed(ledger, tostring(donor.UserId), id)
				local monster = world.addBuildMonster(SX, SZ + 40)
				-- 한 번에 HP 의 절반: 아직 서 있다
				expect(destroy(world, id, monster, BuildCfg.Structures.Refinery.Hp / 2)).toBe(false)
				expect(service.has(id)).toBe(true)
				expect(Refinery.isUnlocked(ledger, id, "Eq_Tank_05")).toBe(true)
				-- 남은 절반: 부서진다
				expect(destroy(world, id, monster, BuildCfg.Structures.Refinery.Hp / 2)).toBe(true)
				expect(service.has(id)).toBe(false)
				expect(Refinery.isUnlocked(ledger, id, "Eq_Tank_05")).toBe(false)
				expect(Refinery.progress(ledger, id, "Eq_Tank_06")).toBeNil()
				expect(Refinery.isBookmarked(ledger, tostring(owner.UserId), id)).toBe(false)
				expect(Refinery.isBookmarked(ledger, tostring(donor.UserId), id)).toBe(false)
				expect(#removed).toBe(1)
				expect(removed[1][1]).toBe(id)
				expect(removed[1][3]).toBe("Destroyed")
				expect(removed[1][2].Unlocked).toEqual({ "Eq_Tank_05" })
				expect(removed[1][2].Funding[1].Total).toBe(700)
				expect(#removed[1][2].Bookmarkers).toBe(2)
				-- 재건되지 않는다: 시간이 흘러도 모델이 없고, 새로 지으면 새 Id·빈 장부
				world.step(3600)
				expect(world.buildModel(id)).toBeNil()
				wait(world)
				local ok, _, newId = build(world, owner, SX, SZ)
				expect(ok).toBe(true)
				expect(newId ~= id).toBe(true)
				expect(Refinery.unlockedCount(ledger, newId)).toBe(0)
			end
		)

		t.test(
			"설치자와 같은 클랜원의 공격은 무시하고 다른 사람의 중화기 폭발은 HP 를 깎는다",
			function()
				local world = newWorld()
				local owner = world.addBuilder("A")
				local friend = world.addBuilder("F", 40, 0)
				world.setClan(owner, "ClanA")
				world.setClan(friend, "ClanA")
				local _, _, id = build(world, owner, SX, SZ)
				local service = world.buildService()
				local before = service.getStructure(id).Hp
				expect(service.damageStructure(id, 500, { Kind = Names.DamageKind.Heavy, Attacker = friend })).toBe(0)
				expect(service.damageStructure(id, 500, { Kind = Names.DamageKind.Heavy, Attacker = owner })).toBe(0)
				expect(service.damageStructure(id, 500, { Kind = Names.DamageKind.Bullet, Attacker = nil })).toBe(0) -- 소총은 무피해
				expect(service.getStructure(id).Hp).toBe(before)
				local stranger = world.addSoldier("S", 80, 0)
				expect(service.damageStructure(id, 500, { Kind = Names.DamageKind.Heavy, Attacker = stranger })).toBe(
					500
				)
				expect(service.getStructure(id).Hp).toBe(before - 500)
				expect(service.damageStructure(id, 1e9, { Kind = Names.DamageKind.Heavy, Attacker = stranger })).toBe(
					before - 500
				)
				expect(service.getStructure(id)).toBeNil()
				expect(world.Services.RefineryService.has(id)).toBe(false)
			end
		)

		t.test("맵이 다시 만들어지면(Map) 정제소도 장부에서 사라진다", function()
			local world = newWorld()
			local owner = world.addBuilder("A")
			local _, _, id = build(world, owner, SX, SZ)
			local removed = record(world.Services.RefineryService.Removed)
			world.buildService().removeStructure(id, "Map")
			expect(world.Services.RefineryService.has(id)).toBe(false)
			expect(removed[1][3]).toBe("Map")
		end)
	end)
end
