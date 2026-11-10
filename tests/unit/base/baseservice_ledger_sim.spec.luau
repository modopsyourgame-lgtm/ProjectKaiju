--!nonstrict
-- BaseService 구조물 HP 장부·피해 시뮬레이션 스펙(실제 BaseService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-8.md §3.8·§9.2, 결정 D-203·D-206.
-- 사양 문장: "기지 구조물 HP 합계가 50% 이하가 되면 반파로 판정하고, 30분 뒤 기지 전체를 원상 재건한다"(합계의 정본 = 서버 메모리 장부) / "소총은 파괴하지 못한다."
--   맵 준비 후 계획의 MaxHp 로 장부를 만들고, damageStructure 한 곳으로만 깎는다: 0 아래로 안 내려감(클램프)·소총(Bullet)·환경 피해는 0·알 수 없는 구조물·준비 전은 0·
--   복제 Attribute 는 5% 단위·MinInterval 스로틀·인스턴스 없는 구조물도 장부 동작·Debug 배율·맵 재생성 시 새 장부.
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BaseCfg = t.load("shared/Config/Base")
	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "BaseService" }
	local SOURCE = { Kind = "Melee" }
	local BULLET = { Kind = "Bullet" }

	local function newWorld(opts, started)
		local options = { services = SERVICES, base = true }
		for key, value in opts or {} do
			options[key] = value
		end
		local world = ServiceWorld.new(options)
		expect(world.init()).toBeNil()
		if started ~= false then
			world.start()
		end
		world.Base = world.Services.BaseService
		return world
	end

	-- 장부의 기지 합계 비율(Σ현재 / Σ최대)
	local function ratioOf(world, baseId)
		local sum, max = 0, 0
		for _, structure in world.Base.getStructures(baseId) do
			sum += structure.Hp
			max += structure.MaxHp
		end
		return sum / max
	end

	t.describe("맵 준비 후 장부", function()
		t.test("계획의 MaxHp 로 장부를 만들고 기지 합계는 TotalMaxHp 와 같다", function()
			local world = newWorld()
			expect(world.Base.isReady()).toBe(true)
			for _, base in world.fakes.MapService.getPlan().Bases do
				local structures = world.Base.getStructures(base.Id)
				expect(#structures).toBe(#base.Structures)
				local sum = 0
				for index, structure in structures do
					expect(structure.Id).toBe(base.Structures[index].Id) -- 계획 순서
					expect(structure.MaxHp).toBe(base.Structures[index].MaxHp)
					expect(structure.Hp).toBe(structure.MaxHp)
					sum += structure.MaxHp
				end
				expect(sum).toBe(base.TotalMaxHp)
				local status = world.Base.getBaseStatus(base.Id)
				expect(status.Ratio).toBe(1)
				expect(status.State).toBe(Names.BaseState.Intact)
				expect(status.RebuildAt).toBeNil()
			end
			local hp, maxHp = world.Base.getStructureHp("BaseA/Hq")
			expect(hp).toBe(4000)
			expect(maxHp).toBe(4000)
		end)

		t.test("구조물 인스턴스가 Tag.BaseStructure + Attr.StructureId 로 연결된다", function()
			local world = newWorld()
			for _, structure in world.Base.getStructures("BaseB") do
				expect(structure.Instance).toBe(world.structurePart(structure.Id))
			end
		end)

		t.test(
			"처음 Attribute: 기지 폴더 BaseState·BaseHpRatio = 1·BaseRebuildAt = 0, 구조물 StructureHpRatio = 1",
			function()
				local world = newWorld()
				for _, id in { "BaseA", "BaseB", "BaseC" } do
					local attrs = world.baseFolderAttrs(id)
					expect(attrs[Names.Attr.BaseState]).toBe(Names.BaseState.Intact)
					expect(attrs[Names.Attr.BaseHpRatio]).toBe(1)
					expect(attrs[Names.Attr.BaseRebuildAt]).toBe(0)
				end
				expect(world.structureAttr("BaseA/Hq", Names.Attr.StructureHpRatio)).toBe(1)
				expect(world.structureAttr("BaseB/Runway", Names.Attr.StructureHpRatio)).toBe(1)
			end
		)

		t.test("모르는 기지·구조물은 nil 이고 조회 결과는 복사본이다", function()
			local world = newWorld()
			expect(world.Base.getBaseStatus("없는기지")).toBeNil()
			expect(world.Base.getStructures("없는기지")).toBeNil()
			local hp = world.Base.getStructureHp("BaseA/없음")
			expect(hp).toBeNil()
			local list = world.Base.getStructures("BaseA")
			list[1].Hp = 1
			table.clear(list)
			expect(world.Base.getStructures("BaseA")[1].Hp).toBe(4000)
			local status = world.Base.getBaseStatus("BaseA")
			status.Ratio = 0
			expect(world.Base.getBaseStatus("BaseA").Ratio).toBe(1)
		end)

		t.test("맵 준비 전에는 장부가 없다: isReady false·피해 0(NotReady)·조회 nil", function()
			local world = newWorld(nil, false) -- Init 만(Start 안 함 → 맵 준비 신호도 아직)
			expect(world.Base.isReady()).toBe(false)
			expect(world.Base.damageStructure("BaseA/Hq", 100, SOURCE)).toBe(0)
			expect(world.Base.getCounters().Ignored.NotReady).toBe(1)
			expect(world.Base.getBaseStatus("BaseA")).toBeNil()
			expect(world.Base.getStructureHp("BaseA/Hq")).toBeNil()
			expect(world.Base.getStructures("BaseA")).toBeNil()
		end)

		t.test("Start 를 다시 불러도 같은 계획이면 장부를 새로 만들지 않는다(멱등)", function()
			local world = newWorld()
			world.Base.damageStructure("BaseA/Depot", 500, SOURCE)
			world.Base.Start()
			expect(world.Base.getStructureHp("BaseA/Depot")).toBe(1300)
		end)
	end)

	t.describe("damageStructure: 실제 피해·클램프·신호", function()
		t.test("실제 피해를 돌려주고 장부·StructureDamaged 인자가 맞는다", function()
			local world = newWorld()
			local seen = {}
			world.Base.StructureDamaged:Connect(function(id, before, after, source)
				table.insert(seen, { id, before, after, source })
			end)
			local attacker = world.addPlayer("Hitter")
			local applied = world.Base.damageStructure(
				"BaseA/Depot",
				500,
				{ Kind = "Melee", Attacker = attacker, Detail = "Bio_Land_T1" }
			)
			expect(applied).toBe(500)
			expect(world.Base.getStructureHp("BaseA/Depot")).toBe(1300)
			expect(#seen).toBe(1)
			expect(seen[1][1]).toBe("BaseA/Depot")
			expect(seen[1][2]).toBe(1800)
			expect(seen[1][3]).toBe(1300)
			expect(seen[1][4].Kind).toBe("Melee")
			expect(seen[1][4].Attacker).toBe(attacker)
			expect(seen[1][4].Detail).toBe("Bio_Land_T1")
			local counters = world.Base.getCounters()
			expect(counters.Damaged).toBe(1)
			expect(counters.DamageTotal).toBe(500)
			expect(ratioOf(world, "BaseA")).toBeNear(world.Base.getBaseStatus("BaseA").Ratio, 1e-12)
		end)

		t.test(
			"HP 는 0 아래로 내려가지 않는다(클램프): 남은 HP 만큼만 깎고, 이미 0 이면 0(Dead)",
			function()
				local world = newWorld()
				local seen = {}
				world.Base.StructureDamaged:Connect(function(id, before, after)
					table.insert(seen, { id, before, after })
				end)
				world.Base.damageStructure("BaseA/Depot", 1500, SOURCE) -- 남은 300
				expect(world.Base.damageStructure("BaseA/Depot", 5000, SOURCE)).toBe(300)
				expect(world.Base.getStructureHp("BaseA/Depot")).toBe(0)
				expect(seen[2][3]).toBe(0)
				expect(world.Base.damageStructure("BaseA/Depot", 100, SOURCE)).toBe(0)
				expect(#seen).toBe(2) -- 신호는 HP 가 실제로 줄 때만
				local counters = world.Base.getCounters()
				expect(counters.Ignored.Dead).toBe(1)
				expect(counters.DamageTotal).toBe(1800)
			end
		)

		t.test("소수 피해도 그대로 깎는다(올림·내림 없음)", function()
			local world = newWorld()
			expect(world.Base.damageStructure("BaseA/Hq", 0.25, SOURCE)).toBe(0.25)
			expect(world.Base.getStructureHp("BaseA/Hq")).toBe(3999.75)
		end)

		t.test(
			"호출한 사람이 넘긴 source 표를 신호가 그대로 들고 다니지 않는다(사본)",
			function()
				local world = newWorld()
				local got
				world.Base.StructureDamaged:Connect(function(_, _, _, source)
					got = source
				end)
				local source = { Kind = "Melee", Detail = "A" }
				world.Base.damageStructure("BaseA/Hq", 10, source)
				expect(rawequal(got, source)).toBe(false)
				expect(got.Detail).toBe("A")
			end
		)
	end)

	t.describe("소총은 구조물을 파괴하지 못한다: 종류 거름", function()
		t.test(
			"Bullet·Environment·모르는 종류·종류 없음·source 가 표가 아님 → 0, HP 불변(Ignored.Kind)",
			function()
				local world = newWorld()
				local bad = {
					BULLET,
					{ Kind = "Environment" },
					{ Kind = "Laser" },
					{},
					{ Kind = 5 },
					"Melee",
					false,
				}
				for _, source in bad do
					expect(world.Base.damageStructure("BaseA/Hq", 1000, source)).toBe(0)
				end
				expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000)
				expect(world.Base.getCounters().Ignored.Kind).toBe(#bad)
				expect(world.Base.getCounters().Damaged).toBe(0)
			end
		)

		t.test("Melee·Heavy·Explosion 은 허용(Config.Base.DamageKinds)", function()
			local world = newWorld()
			for kind, allowed in BaseCfg.DamageKinds do
				local before = world.Base.getStructureHp("BaseA/Hq")
				local applied = world.Base.damageStructure("BaseA/Hq", 10, { Kind = kind })
				expect(applied > 0).toBe(allowed)
				expect(before - world.Base.getStructureHp("BaseA/Hq")).toBe(if allowed then 10 else 0)
			end
		end)

		t.test(
			"진짜 소총 사격(WeaponService)은 구조물에 닿지 않는다 — 이번 단계는 Bullet 호출자가 없다",
			function()
				local world = newWorld()
				expect(world.Base.damageStructure("BaseA/Hq", 1, BULLET)).toBe(0)
				local ratio = world.Base.getBaseStatus("BaseA").Ratio
				expect(ratio).toBe(1)
			end
		)
	end)

	t.describe("알 수 없는 구조물·이상한 피해량은 0", function()
		t.test("없는 구조물·비문자열 Id 는 Ignored.Unknown", function()
			local world = newWorld()
			for _, id in { "BaseA/없음", "", 5, false } do
				expect(world.Base.damageStructure(id, 100, SOURCE)).toBe(0)
			end
			expect(world.Base.getCounters().Ignored.Unknown).toBe(4)
		end)

		t.test("0·음수·NaN·무한대·숫자가 아닌 피해량은 Ignored.Invalid", function()
			local world = newWorld()
			for _, amount in { 0, -5, 0 / 0, math.huge, -math.huge, "100", false } do
				expect(world.Base.damageStructure("BaseA/Hq", amount, SOURCE)).toBe(0)
			end
			expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000)
			expect(world.Base.getCounters().Ignored.Invalid).toBe(7)
		end)
	end)

	t.describe("Debug.Base.StructureDamageMultiplier", function()
		t.test("모든 호출자에게 한 번 곱한다(2배면 100 → 200)", function()
			local world = newWorld({
				config = {
					Debug = function(section)
						section.Base.StructureDamageMultiplier = 2
					end,
				},
			})
			expect(world.Base.damageStructure("BaseA/Hq", 100, SOURCE)).toBe(200)
			expect(world.Base.getStructureHp("BaseA/Hq")).toBe(3800)
			expect(world.Base.getCounters().DamageTotal).toBe(200)
		end)

		t.test("라이브 값 1 이면 그대로", function()
			local world = newWorld()
			expect(world.Base.damageStructure("BaseA/Hq", 100, SOURCE)).toBe(100)
		end)
	end)

	t.describe("복제 Attribute: 5% 단위 반올림·MinInterval 스로틀(D-206)", function()
		local function quantizeOf(world, hp, maxHp)
			local BaseLedger = world.load("Shared/Logic/BaseLedger")
			return BaseLedger.quantize(hp / maxHp, BaseCfg.Publish.RatioStep)
		end

		t.test("맵이 준비된 직후 피해는 MinInterval 이 지난 틱이 마저 쓴다", function()
			local world = newWorld()
			world.Base.damageStructure("BaseA/Depot", 500, SOURCE) -- 1300/1800 = 0.722 → 0.70
			expect(world.structureAttr("BaseA/Depot", Names.Attr.StructureHpRatio)).toBe(1) -- 아직(직전 쓰기와 같은 시각)
			world.stepBase()
			expect(world.structureAttr("BaseA/Depot", Names.Attr.StructureHpRatio)).toBe(quantizeOf(world, 1300, 1800))
			expect(world.structureAttr("BaseA/Depot", Names.Attr.StructureHpRatio)).toBeNear(0.7, 1e-9)
			-- 합계 비율도 같은 길: (12300 - 500) / 12300 = 0.9593 → 0.95
			expect(world.baseFolderAttrs("BaseA")[Names.Attr.BaseHpRatio]).toBeNear(0.95, 1e-9)
		end)

		t.test("마지막 쓰기 뒤 MinInterval 이 지났으면 피해 즉시 쓴다", function()
			local world = newWorld()
			world.advance(BaseCfg.Publish.MinInterval * 3)
			world.Base.damageStructure("BaseA/Depot", 500, SOURCE)
			expect(world.structureAttr("BaseA/Depot", Names.Attr.StructureHpRatio)).toBeNear(0.7, 1e-9)
		end)

		t.test("같은 5% 칸 안의 변화는 다시 쓰지 않는다", function()
			local world = newWorld()
			world.advance(BaseCfg.Publish.MinInterval * 3)
			world.Base.damageStructure("BaseA/Hq", 100, SOURCE) -- 0.975 → 0.95(반올림 0.5 는 위로 → 0.975/0.05 = 19.5 → 20 → 1.0 → 1 - step)
			local writes = world.Base.getCounters().AttrWrites
			world.advance(BaseCfg.Publish.MinInterval * 3)
			world.Base.damageStructure("BaseA/Hq", 1, SOURCE) -- 여전히 같은 칸
			world.advance(BaseCfg.Publish.MinInterval * 3)
			expect(world.Base.getCounters().AttrWrites).toBe(writes)
		end)

		t.test(
			"스로틀 중의 변화는 쓰지 않다가 MinInterval 뒤 틱에서 마지막 값으로 쓴다",
			function()
				local world = newWorld()
				world.advance(BaseCfg.Publish.MinInterval * 3)
				world.Base.damageStructure("BaseA/Depot", 500, SOURCE) -- 즉시 0.70
				world.Base.damageStructure("BaseA/Depot", 400, SOURCE) -- 900/1800 = 0.5, 바로 뒤라 보류
				expect(world.structureAttr("BaseA/Depot", Names.Attr.StructureHpRatio)).toBeNear(0.7, 1e-9)
				world.stepBase()
				expect(world.structureAttr("BaseA/Depot", Names.Attr.StructureHpRatio)).toBeNear(0.5, 1e-9)
			end
		)

		t.test(
			"0 과 1 은 정말 0·1 일 때만 나온다(0 < 비율이면 최소 한 칸, 1 미만이면 1 - 한 칸)",
			function()
				local world = newWorld()
				world.advance(BaseCfg.Publish.MinInterval * 3)
				world.Base.damageStructure("BaseA/Depot", 1799, SOURCE) -- 1/1800: 0 으로 반올림되지만 0 이 아니다
				expect(world.structureAttr("BaseA/Depot", Names.Attr.StructureHpRatio)).toBe(BaseCfg.Publish.RatioStep)
				world.advance(BaseCfg.Publish.MinInterval * 3)
				world.Base.damageStructure("BaseA/Depot", 1, SOURCE)
				expect(world.structureAttr("BaseA/Depot", Names.Attr.StructureHpRatio)).toBe(0)
			end
		)

		t.test("피해가 없으면 아무것도 쓰지 않는다(틱을 돌려도)", function()
			local world = newWorld()
			local writes = world.Base.getCounters().AttrWrites
			world.fastForward(10)
			expect(world.Base.getCounters().AttrWrites).toBe(writes)
			expect(world.Base.getCounters().Ticks).toBeGreaterThan(0)
		end)
	end)

	t.describe("인스턴스 없는 구조물도 장부는 동작한다", function()
		t.test("파트가 없으면 경고 한 번, 피해·반파 규칙은 똑같다", function()
			local world = newWorld()
			world.structurePart("BaseA/Hq"):Destroy() -- 맵 인스턴스가 사라진 채로 맵이 다시 준비됐다
			world.fakes.MapService.setReady(true)
			expect(world.warned("구조물 인스턴스")).toBe(true)
			expect(world.Base.getStructures("BaseA")[1].Instance).toBeNil()
			expect(world.Base.damageStructure("BaseA/Hq", 1000, SOURCE)).toBe(1000)
			expect(world.Base.getStructureHp("BaseA/Hq")).toBe(3000)
			world.stepBase()
			expect(world.baseFolderAttrs("BaseA")[Names.Attr.BaseHpRatio]).toBeNear(0.90, 1e-9) -- 11300/12300 = 0.919 → 0.90
		end)
	end)

	t.describe("맵 재생성: 새 장부", function()
		t.test(
			"Ready(true) 가 다시 오면 이전 피해·반파·Attribute 를 버리고 새 인스턴스에 연결한다",
			function()
				local world = newWorld()
				local oldPart = world.structurePart("BaseA/Hq")
				world.Base.damageStructure("BaseA/Hq", 4000, SOURCE)
				world.Base.damageStructure("BaseA/BarracksA", 2000, SOURCE)
				world.Base.damageStructure("BaseA/BarracksB", 2000, SOURCE)
				expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.HalfDestroyed)
				world.regenerateMap()
				expect(world.Base.getStructureHp("BaseA/Hq")).toBe(4000)
				expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.Intact)
				expect(world.Base.getBaseStatus("BaseA").Ratio).toBe(1)
				local part = world.structurePart("BaseA/Hq")
				expect(part).never.toBe(oldPart)
				expect(world.Base.getStructures("BaseA")[1].Instance).toBe(part)
				expect(world.structureAttr("BaseA/Hq", Names.Attr.StructureHpRatio)).toBe(1)
				expect(world.baseFolderAttrs("BaseA")[Names.Attr.BaseState]).toBe(Names.BaseState.Intact)
				expect(world.baseFolderAttrs("BaseA")[Names.Attr.BaseRebuildAt]).toBe(0)
				-- 낡은 재건 타이머도 버렸다(재건 신호가 나오지 않는다)
				local rebuilt = 0
				world.Base.BaseRebuilt:Connect(function()
					rebuilt += 1
				end)
				world.fastForward(BaseCfg.RebuildSeconds + 10)
				expect(rebuilt).toBe(0)
			end
		)

		t.test("새 계획(다른 기지 목록)이면 새 구조물로 장부를 만든다", function()
			local world = newWorld()
			local BaseWorld = require("../../support/BaseWorld")
			local only = BaseWorld.base("Solo", "Ground", 0, 0, 0, {
				{ Id = "Hq", Kind = "Hq", X = 0, Z = 0, W = 10, D = 10, H = 4, Hp = 100 },
				{ Id = "Gate", Kind = "Garage", X = 30, Z = 0, W = 10, D = 10, H = 4, Hp = 300 },
			}, { { X = 50, Z = 0 } })
			world.regenerateMap({ only })
			expect(world.Base.getBaseStatus("BaseA")).toBeNil()
			expect(world.Base.getBaseStatus("Solo").Ratio).toBe(1)
			expect(world.Base.damageStructure("Solo/Hq", 1000, SOURCE)).toBe(100)
			expect(world.Base.damageStructure("BaseA/Hq", 1, SOURCE)).toBe(0)
		end)

		t.test("Ready(false)(맵 생성 실패)면 장부를 비운다", function()
			local world = newWorld()
			world.fakes.MapService.Ready:Fire(false)
			expect(world.Base.isReady()).toBe(false)
			expect(world.Base.damageStructure("BaseA/Hq", 100, SOURCE)).toBe(0)
		end)
	end)

	t.describe("수명주기: Init 재호출", function()
		t.test(
			"Init 을 다시 불러도 연결·Heartbeat 가 겹치지 않는다(틱은 한 번에 한 번)",
			function()
				local world = newWorld()
				world.Base.Init(world.ctx)
				world.Base.Init(world.ctx)
				local before = world.Base.getCounters().Ticks
				world.stepBase(3)
				expect(world.Base.getCounters().Ticks - before).toBe(3)
				-- Ready 연결도 하나: 재생성 한 번에 장부 한 번(로그·경고가 두 번 나오지 않는다)
				world.regenerateMap()
				expect(world.Base.isReady()).toBe(true)
			end
		)
	end)
end
