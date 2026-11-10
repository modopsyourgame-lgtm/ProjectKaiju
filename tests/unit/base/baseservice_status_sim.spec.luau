--!nonstrict
-- BaseService 반파·30분 재건 시뮬레이션 스펙(실제 BaseService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-8.md §3.8·§9.2, 결정 D-205.
-- 사양 문장: "기지 구조물 HP 합계가 50% 이하가 되면 반파로 판정하고, 30분 뒤 기지 전체를 원상 재건한다."
--   합계가 정확히 50% 가 되는 피해로 반파(경계 포함·50% 초과는 아님)·BaseHalfDestroyed 한 번(StructureDamaged 뒤)·getBaseStatus 의 RebuildAt = 서버시각 + 1800·
--   반파 중 추가 피해는 RebuildAt 을 늘리지 않는다·29분 59초에는 반파 유지·1800초에 전부 원상 재건(모든 구조물 HP 최대·상태 Intact·BaseRebuilt 한 번·Attribute)·
--   다른 기지 무영향·재건 뒤 다시 반파 가능·Debug.RebuildTimeScale·서버 시계가 뒤로 가도 대기는 30분을 넘지 않는다.
-- 기지 A = Hq 4000·BarracksA 2000·BarracksB 2000·Garage 2500·Depot 1800 (합계 12300, 절반 6150).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BaseCfg = t.load("shared/Config/Base")
	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "BaseService" }
	local SOURCE = { Kind = "Melee" }
	local REBUILD = BaseCfg.RebuildSeconds -- 1800(고정값)

	local function newWorld(config)
		local world = ServiceWorld.new({ services = SERVICES, base = true, config = config })
		expect(world.init()).toBeNil()
		world.start()
		world.Base = world.Services.BaseService
		world.log = {}
		world.Base.StructureDamaged:Connect(function(id)
			table.insert(world.log, "Damaged:" .. id)
		end)
		world.Base.BaseHalfDestroyed:Connect(function(baseId)
			table.insert(world.log, "Half:" .. baseId)
		end)
		world.Base.BaseRebuilt:Connect(function(baseId)
			table.insert(world.log, "Rebuilt:" .. baseId)
		end)
		return world
	end

	local function hit(world, id, amount)
		return world.Base.damageStructure(id, amount, SOURCE)
	end

	-- 기지 A 합계를 절반 바로 위(6151)까지 깎는다: Hq 전부·BarracksA 전부·Garage 149
	local function justAboveHalf(world)
		hit(world, "BaseA/Hq", 4000)
		hit(world, "BaseA/BarracksA", 2000)
		hit(world, "BaseA/Garage", 149)
	end

	local function count(list, value)
		local n = 0
		for _, entry in list do
			if entry == value then
				n += 1
			end
		end
		return n
	end

	t.describe("반파: 합계 50% 이하", function()
		t.test(
			"50% 바로 위(6151/12300)는 반파가 아니고 정확히 50% 가 되면 반파(경계 포함)",
			function()
				local world = newWorld()
				justAboveHalf(world)
				expect(world.Base.getBaseStatus("BaseA").Ratio).toBeGreaterThan(0.5)
				expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.Intact)
				expect(count(world.log, "Half:BaseA")).toBe(0)
				hit(world, "BaseA/Garage", 1) -- 6150/12300 = 정확히 0.5
				local status = world.Base.getBaseStatus("BaseA")
				expect(status.Ratio).toBe(0.5)
				expect(status.State).toBe(Names.BaseState.HalfDestroyed)
				expect(count(world.log, "Half:BaseA")).toBe(1)
				expect(world.Base.getCounters().HalfDestroyed).toBe(1)
			end
		)

		t.test(
			"진입 순간 RebuildAt = 서버시각 + 1800 이고 BaseHalfDestroyed 는 StructureDamaged 뒤에 나온다",
			function()
				local world = newWorld()
				justAboveHalf(world)
				world.advance(3)
				world.log = {}
				local at = world.serverTime
				hit(world, "BaseA/Garage", 1)
				expect(world.log).toEqual({ "Damaged:BaseA/Garage", "Half:BaseA" })
				expect(world.Base.getBaseStatus("BaseA").RebuildAt).toBe(at + REBUILD)
			end
		)

		t.test("반파 Attribute 는 스로틀 없이 즉시 쓴다(BaseState·BaseRebuildAt)", function()
			local world = newWorld()
			justAboveHalf(world) -- 막 시작한 직후라 비율 Attribute 스로틀에 걸리는 시각
			hit(world, "BaseA/Garage", 1)
			local attrs = world.baseFolderAttrs("BaseA")
			expect(attrs[Names.Attr.BaseState]).toBe(Names.BaseState.HalfDestroyed)
			expect(attrs[Names.Attr.BaseRebuildAt]).toBe(world.Base.getBaseStatus("BaseA").RebuildAt)
		end)

		t.test("반파는 그 기지만: 다른 기지는 상태·HP 가 그대로", function()
			local world = newWorld()
			hit(world, "BaseB/Hq", 100)
			justAboveHalf(world)
			hit(world, "BaseA/Garage", 1)
			expect(world.Base.getBaseStatus("BaseB").State).toBe(Names.BaseState.Intact)
			expect(world.Base.getBaseStatus("BaseC").State).toBe(Names.BaseState.Intact)
			expect(world.Base.getStructureHp("BaseB/Hq")).toBe(3900)
			expect(world.baseFolderAttrs("BaseB")[Names.Attr.BaseState]).toBe(Names.BaseState.Intact)
		end)

		t.test("한 번에 큰 피해로 절반을 훌쩍 넘겨도 반파 한 번", function()
			local world = newWorld()
			hit(world, "BaseA/Hq", 4000)
			hit(world, "BaseA/BarracksA", 2000)
			hit(world, "BaseA/BarracksB", 2000)
			hit(world, "BaseA/Garage", 2500)
			hit(world, "BaseA/Depot", 1800)
			expect(world.Base.getBaseStatus("BaseA").Ratio).toBe(0)
			expect(count(world.log, "Half:BaseA")).toBe(1)
			expect(world.Base.getCounters().HalfDestroyed).toBe(1)
		end)
	end)

	t.describe("반파 중 추가 피해는 타이머를 늘리지 않는다", function()
		t.test("RebuildAt 불변·BaseHalfDestroyed 다시 나오지 않음(HP 가 0 까지 내려가도)", function()
			local world = newWorld()
			justAboveHalf(world)
			hit(world, "BaseA/Garage", 1)
			local rebuildAt = world.Base.getBaseStatus("BaseA").RebuildAt
			world.advance(100)
			hit(world, "BaseA/BarracksB", 2000)
			hit(world, "BaseA/Depot", 1800)
			hit(world, "BaseA/Garage", 2500)
			expect(world.Base.getBaseStatus("BaseA").Ratio).toBeLessThan(0.5)
			expect(world.Base.getBaseStatus("BaseA").RebuildAt).toBe(rebuildAt)
			expect(world.baseFolderAttrs("BaseA")[Names.Attr.BaseRebuildAt]).toBe(rebuildAt)
			expect(count(world.log, "Half:BaseA")).toBe(1)
		end)
	end)

	t.describe("30분 뒤 기지 전체를 원상 재건", function()
		t.test("29분 59초에는 반파 유지, 1800초에 재건(경계 포함)", function()
			local world = newWorld()
			justAboveHalf(world)
			hit(world, "BaseA/Garage", 1)
			world.fastForward(REBUILD - 1)
			expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.HalfDestroyed)
			expect(count(world.log, "Rebuilt:BaseA")).toBe(0)
			world.stepBase() -- 정확히 RebuildAt
			expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.Intact)
			expect(count(world.log, "Rebuilt:BaseA")).toBe(1)
			expect(world.Base.getCounters().Rebuilt).toBe(1)
		end)

		t.test(
			"재건하면 모든 구조물 HP 가 최대(0 이던 것 포함)·Attribute 가 즉시 원상",
			function()
				local world = newWorld()
				hit(world, "BaseA/Hq", 4000)
				hit(world, "BaseA/BarracksA", 2000)
				hit(world, "BaseA/BarracksB", 2000) -- 반파
				world.fastForward(REBUILD)
				for _, structure in world.Base.getStructures("BaseA") do
					expect(structure.Hp).toBe(structure.MaxHp)
				end
				local status = world.Base.getBaseStatus("BaseA")
				expect(status.Ratio).toBe(1)
				expect(status.State).toBe(Names.BaseState.Intact)
				expect(status.RebuildAt).toBeNil()
				local attrs = world.baseFolderAttrs("BaseA")
				expect(attrs[Names.Attr.BaseState]).toBe(Names.BaseState.Intact)
				expect(attrs[Names.Attr.BaseRebuildAt]).toBe(0)
				expect(attrs[Names.Attr.BaseHpRatio]).toBe(1)
				for _, structure in world.Base.getStructures("BaseA") do
					expect(world.structureAttr(structure.Id, Names.Attr.StructureHpRatio)).toBe(1)
				end
			end
		)

		t.test(
			"BaseRebuilt 는 장부를 전부 복구한 뒤 한 번 나온다(핸들러가 본 HP 가 최대)",
			function()
				local world = newWorld()
				hit(world, "BaseA/Hq", 4000)
				hit(world, "BaseA/BarracksA", 2000)
				hit(world, "BaseA/BarracksB", 2000)
				local seen = {}
				world.Base.BaseRebuilt:Connect(function(baseId)
					seen[#seen + 1] =
						{ baseId, world.Base.getStructureHp("BaseA/Hq"), world.Base.getBaseStatus("BaseA").State }
				end)
				world.fastForward(REBUILD + 30)
				expect(#seen).toBe(1)
				expect(seen[1][1]).toBe("BaseA")
				expect(seen[1][2]).toBe(4000)
				expect(seen[1][3]).toBe(Names.BaseState.Intact)
			end
		)

		t.test(
			"재건 신호·로그는 기지마다: 다른 기지의 HP·상태는 건드리지 않는다",
			function()
				local world = newWorld()
				hit(world, "BaseB/Hq", 700)
				hit(world, "BaseC/Hq", 4000)
				hit(world, "BaseC/Barracks", 2000)
				hit(world, "BaseC/Depot", 1800) -- BaseC 12800 중 7800 → 반파
				expect(world.Base.getBaseStatus("BaseC").State).toBe(Names.BaseState.HalfDestroyed)
				world.fastForward(REBUILD)
				expect(world.Base.getStructureHp("BaseB/Hq")).toBe(3300) -- 반파 아닌 기지는 재건 대상이 아니다
				expect(count(world.log, "Rebuilt:BaseB")).toBe(0)
				expect(count(world.log, "Rebuilt:BaseC")).toBe(1)
				expect(world.Base.getStructureHp("BaseC/Hq")).toBe(4000)
			end
		)

		t.test("재건 뒤에 다시 반파가 될 수 있고 그때 새 30분이 시작된다", function()
			local world = newWorld()
			justAboveHalf(world)
			hit(world, "BaseA/Garage", 1)
			world.fastForward(REBUILD)
			expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.Intact)
			world.advance(50)
			justAboveHalf(world)
			local at = world.serverTime
			hit(world, "BaseA/Garage", 1)
			expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.HalfDestroyed)
			expect(world.Base.getBaseStatus("BaseA").RebuildAt).toBe(at + REBUILD)
			expect(count(world.log, "Half:BaseA")).toBe(2)
			world.fastForward(REBUILD)
			expect(count(world.log, "Rebuilt:BaseA")).toBe(2)
		end)

		t.test("재건이 끝난 기지는 다시 틱이 돌아도 재건 신호가 더 나오지 않는다", function()
			local world = newWorld()
			justAboveHalf(world)
			hit(world, "BaseA/Garage", 1)
			world.fastForward(REBUILD + 100)
			expect(count(world.log, "Rebuilt:BaseA")).toBe(1)
		end)
	end)

	t.describe("Debug.Base.RebuildTimeScale", function()
		t.test("재건 시간에 곱한다(0.01 → 18초): RebuildAt 은 진입 시각 + 18", function()
			local world = newWorld({
				Debug = function(section)
					section.Base.RebuildTimeScale = 0.01
				end,
			})
			justAboveHalf(world)
			local at = world.serverTime
			hit(world, "BaseA/Garage", 1)
			expect(world.Base.getBaseStatus("BaseA").RebuildAt).toBeNear(at + REBUILD * 0.01, 1e-9)
			world.fastForward(17)
			expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.HalfDestroyed)
			world.stepBase()
			expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.Intact)
		end)
	end)

	t.describe("서버 시계가 뒤로 가도 재건 대기는 30분을 넘지 않는다", function()
		t.test("RebuildAt 을 now + 1800 으로 줄이고 BaseRebuildAt Attribute 도 갱신한다", function()
			local world = newWorld()
			justAboveHalf(world)
			hit(world, "BaseA/Garage", 1)
			local first = world.Base.getBaseStatus("BaseA").RebuildAt
			world.timeline.shift(-600) -- 시계가 10분 뒤로
			world.stepBase()
			local status = world.Base.getBaseStatus("BaseA")
			expect(status.State).toBe(Names.BaseState.HalfDestroyed)
			expect(status.RebuildAt).toBe(world.serverTime + REBUILD)
			expect(status.RebuildAt).toBeLessThan(first)
			expect(world.baseFolderAttrs("BaseA")[Names.Attr.BaseRebuildAt]).toBe(status.RebuildAt)
			expect(count(world.log, "Rebuilt:BaseA")).toBe(0)
		end)
	end)
	t.describe("Debug.Base.VerboseLog", function()
		t.test(
			"켜면 장부 생성·피해·반파·재건을 로그로 남기고(오류 없이), 꺼져 있으면 아무것도 남기지 않는다",
			function()
				for _, on in { true, false } do
					local world = newWorld({
						Debug = function(section)
							section.Base.VerboseLog = on
						end,
					})
					local Log = world.load("Shared/Util/Log")
					Log.setLevel("Debug")
					local lines = {}
					Log.setSink(function(_, message)
						table.insert(lines, message)
					end)
					world.regenerateMap() -- 장부 생성 로그
					justAboveHalf(world)
					hit(world, "BaseA/Garage", 1)
					world.fastForward(REBUILD)
					local joined = table.concat(lines, "\n")
					expect(string.find(joined, "[Base]", 1, true) ~= nil).toBe(on)
					if on then
						for _, word in { "장부 생성", "구조물 피해", "반파", "재건" } do
							expect(string.find(joined, word, 1, true)).never.toBeNil()
						end
					end
				end
			end
		)
	end)
end
