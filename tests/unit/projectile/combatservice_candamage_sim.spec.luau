--!nonstrict
-- CombatService.canDamage 시뮬레이션 스펙(실제 CombatService·VehicleService·WeaponService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6b.md §3.6, D-144.
-- 규칙: canDamage 는 applyDamage ①~③(형식·차량 분기·피해자 조회·DamageRules.decide: 피아·클랜·자해·종류·생존)의 예행 판정이다. 상태를 바꾸지 않고(체력·킬 크레딧·시그널·포인트 없음)
--   Applied 가 될 수 있으면 true. 같은 입력에서 canDamage == true ⇔ applyDamage 의 Code 가 Invalid/NoHumanoid/VictimDead/SelfBlocked/NoAttacker/NotAllowed(InvalidKind) 가 아니다.
--   (투사체가 데미지 불가 대상을 통과할지 정하는 데 쓰인다. 피해량 0 의 NoEffect 는 보지 않는다.)
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "WeaponService", "CombatService", "VehicleService" }
	local REJECTED = {
		Invalid = true,
		NoHumanoid = true,
		VictimDead = true,
		SelfBlocked = true,
		NoAttacker = true,
		NotAllowed = true,
		InvalidKind = true,
	}
	local FAR = Vector3.new(500, 5, 500)
	local TANK_AT = Vector3.new(0, 22, 0)

	local function newWorld()
		local world = ServiceWorld.new({ services = SERVICES, projectile = true })
		expect(world.init()).toBeNil()
		world.start()
		world.Combat = world.Services.CombatService
		world.damaged, world.killed = {}, {}
		world.Combat.Damaged:Connect(function(...)
			table.insert(world.damaged, { ... })
		end)
		world.Combat.Killed:Connect(function(...)
			table.insert(world.killed, { ... })
		end)
		return world
	end

	local function addPerson(world, name, faction, position)
		local player = world.addPlayer(name)
		local model, humanoid = world.addHuman(player, { faction = faction, position = position or FAR })
		return player, model, humanoid
	end

	local function sameClan(world, value)
		world.Services.RelationService.setClanResolver(function()
			return value
		end)
	end

	-- 사례 = { 이름, 준비(world) → 요청 req, 기대 canDamage }
	local CASES = {
		{
			"플레이어 → 적 진영 플레이어(Player 를 피해자로)",
			function(world)
				local attacker = addPerson(world, "A", "Military")
				local victim = addPerson(world, "V", "Civilian", Vector3.new(0, 5, 0))
				return { Attacker = attacker, Victim = victim, Kind = "Heavy" }
			end,
			true,
		},
		{
			"캐릭터 Model 을 피해자로 줘도 같은 길을 탄다",
			function(world)
				local attacker = addPerson(world, "A", "Military")
				local _, model = addPerson(world, "V", "Civilian", Vector3.new(0, 5, 0))
				return { Attacker = attacker, Victim = model, Kind = "Heavy" }
			end,
			true,
		},
		{
			"같은 클랜 플레이어는 불가(NotAllowed)",
			function(world)
				local attacker = addPerson(world, "A", "Military")
				local victim = addPerson(world, "V", "Civilian", Vector3.new(0, 5, 0))
				sameClan(world, true)
				return { Attacker = attacker, Victim = victim, Kind = "Heavy" }
			end,
			false,
		},
		{
			"같은 진영 인간끼리는 가능(사양: 인간끼리 공격 가능)",
			function(world)
				local attacker = addPerson(world, "A", "Military")
				local victim = addPerson(world, "V", "Military", Vector3.new(0, 5, 0))
				return { Attacker = attacker, Victim = victim, Kind = "Heavy" }
			end,
			true,
		},
		{
			"더미 표적은 항상 가능",
			function(world)
				local attacker = addPerson(world, "A", "Military")
				local dummy = world.addTarget({ Kind = "Dummy", Position = Vector3.new(0, 5, 0), Health = 500 })
				sameClan(world, true)
				return { Attacker = attacker, Victim = dummy.Model, Kind = "Heavy" }
			end,
			true,
		},
		{
			"괴수 → 괴수는 불가, 진영만 아는 호출도 같다",
			function(world)
				local monster = world.addTarget({ Kind = "Monster", Position = Vector3.new(0, 5, 0), Health = 5000 })
				return { AttackerFaction = "Monster", Victim = monster.Model, Kind = "Melee" }
			end,
			false,
		},
		{
			"괴수 진영 → 인간은 가능(공격자 플레이어 없이 진영만)",
			function(world)
				local victim = addPerson(world, "V", "Military", Vector3.new(0, 5, 0))
				return { AttackerFaction = "Monster", Victim = victim, Kind = "Heavy" }
			end,
			true,
		},
		{
			"군대 플레이어 → 괴수 Model 은 가능",
			function(world)
				local attacker = addPerson(world, "A", "Military")
				local monster = world.addTarget({ Kind = "Monster", Position = Vector3.new(0, 5, 0), Health = 5000 })
				return { Attacker = attacker, Victim = monster.Model, Kind = "Heavy" }
			end,
			true,
		},
		{
			"자해: Heavy 는 불가(SelfBlocked)",
			function(world)
				local attacker = addPerson(world, "A", "Military")
				return { Attacker = attacker, Victim = attacker, Kind = "Heavy" }
			end,
			false,
		},
		{
			"자해: Explosion 은 가능(SelfDamageKinds)",
			function(world)
				local attacker = addPerson(world, "A", "Military")
				return { Attacker = attacker, Victim = attacker, Kind = "Explosion" }
			end,
			true,
		},
		{
			"죽은 대상은 불가(VictimDead)",
			function(world)
				local attacker = addPerson(world, "A", "Military")
				local victim, _, humanoid = addPerson(world, "V", "Civilian", Vector3.new(0, 5, 0))
				humanoid.Health = 0
				return { Attacker = attacker, Victim = victim, Kind = "Heavy" }
			end,
			false,
		},
		{
			"공격자도 진영도 없으면 Heavy 는 불가(NoAttacker)",
			function(world)
				local victim = addPerson(world, "V", "Civilian", Vector3.new(0, 5, 0))
				return { Victim = victim, Kind = "Heavy" }
			end,
			false,
		},
		{
			"공격자 없이 Environment 는 가능(AllowNoAttacker)",
			function(world)
				local victim = addPerson(world, "V", "Civilian", Vector3.new(0, 5, 0))
				return { Victim = victim, Kind = "Environment" }
			end,
			true,
		},
		{
			"모르는 종류는 불가",
			function(world)
				local attacker = addPerson(world, "A", "Military")
				local victim = addPerson(world, "V", "Civilian", Vector3.new(0, 5, 0))
				return { Attacker = attacker, Victim = victim, Kind = "Laser" }
			end,
			false,
		},
		{
			"캐릭터가 없는 Player 는 불가(NoHumanoid)",
			function(world)
				local attacker = addPerson(world, "A", "Military")
				return { Attacker = attacker, Victim = world.addPlayer("Ghost"), Kind = "Heavy" }
			end,
			false,
		},
		{
			"Humanoid 도 차량도 아닌 Model 은 불가(Invalid)",
			function(world)
				local attacker = addPerson(world, "A", "Military")
				local model = world.newInstance("Model", "Crate")
				model.Parent = world.workspace
				return { Attacker = attacker, Victim = model, Kind = "Heavy" }
			end,
			false,
		},
		{
			"Instance 가 아닌 피해자·Player 가 아닌 공격자는 불가(Invalid)",
			function(world)
				local victim = addPerson(world, "V", "Civilian", Vector3.new(0, 5, 0))
				return { Attacker = world.workspace, Victim = victim, Kind = "Heavy" }
			end,
			false,
		},
		{
			"차량: 적 진영 공격자(진영만)는 가능",
			function(world)
				local tank = world.addTarget({ Kind = "Vehicle", Position = TANK_AT })
				return { AttackerFaction = "Monster", Victim = tank.Model, Kind = "Heavy" }
			end,
			true,
		},
		{
			"차량: 운전자와 같은 클랜인 공격자 플레이어는 불가(운전자 우선)",
			function(world)
				local attacker = addPerson(world, "A", "Civilian")
				local driven = world.addDrivenVehicle({ Position = TANK_AT })
				sameClan(world, true)
				return { Attacker = attacker, Victim = driven.Vehicle, Kind = "Heavy" }
			end,
			false,
		},
		{
			"차량: 운전자가 있고 클랜이 아니면 가능",
			function(world)
				local attacker = addPerson(world, "A", "Civilian")
				local driven = world.addDrivenVehicle({ Position = TANK_AT })
				sameClan(world, false)
				return { Attacker = attacker, Victim = driven.Vehicle, Kind = "Heavy" }
			end,
			true,
		},
		{
			"차량: 파괴된 잔해는 불가(VictimDead)",
			function(world)
				local tank = world.addTarget({ Kind = "Vehicle", Position = TANK_AT })
				world.Services.VehicleService.damage(tank.Model, 1e6, { Kind = "Heavy", AttackerFaction = "Monster" })
				return { AttackerFaction = "Monster", Victim = tank.Model, Kind = "Heavy" }
			end,
			false,
		},
		{
			"차량: 공격자도 진영도 없으면 Heavy 는 불가(NoAttacker)",
			function(world)
				local tank = world.addTarget({ Kind = "Vehicle", Position = TANK_AT })
				return { Victim = tank.Model, Kind = "Heavy" }
			end,
			false,
		},
	}

	t.describe("canDamage == applyDamage 가 거절하지 않는다", function()
		for _, case in CASES do
			t.test(case[1], function()
				local world = newWorld()
				local req = case[2](world)
				local allowed = world.Combat.canDamage(req)
				expect(allowed).toBe(case[3])
				local apply = table.clone(req)
				apply.Amount = 10
				local result = world.Combat.applyDamage(apply)
				expect(REJECTED[result.Code] == nil).toBe(allowed)
				expect(result.Applied).toBe(allowed)
			end)
		end
	end)

	t.describe("예행 판정은 상태를 바꾸지 않는다", function()
		t.test(
			"체력·Damaged·Killed·킬 크레딧이 그대로이고 몇 번을 불러도 같은 답이다",
			function()
				local world = newWorld()
				local attacker = addPerson(world, "A", "Military")
				local victim, _, humanoid = addPerson(world, "V", "Civilian", Vector3.new(0, 5, 0))
				humanoid.Health = 5
				local req = { Attacker = attacker, Victim = victim, Kind = "Heavy", Amount = 1000 }
				for _ = 1, 3 do
					expect(world.Combat.canDamage(req)).toBe(true)
				end
				expect(humanoid.Health).toBe(5)
				expect(#world.damaged).toBe(0)
				expect(#world.killed).toBe(0)
				expect(world.Combat.getStats().Kills).toBe(0)
				-- applyDamage 는 이전과 같이 일하고(킬·킬 크레딧 귀속) 사망 처리는 한 번이다
				local result = world.Combat.applyDamage(req)
				expect(result.Applied).toBe(true)
				expect(result.Killed).toBe(true)
				expect(#world.killed).toBe(1)
				expect(world.killed[1][1]).toBe(attacker)
			end
		)

		t.test("차량 예행 판정도 내구도를 깎지 않는다", function()
			local world = newWorld()
			local tank = world.addTarget({ Kind = "Vehicle", Position = TANK_AT })
			expect(world.Combat.canDamage({ AttackerFaction = "Monster", Victim = tank.Model, Kind = "Heavy" })).toBe(
				true
			)
			expect(tank.lost()).toBe(0)
			expect(#world.damaged).toBe(0)
		end)

		t.test("Amount 가 없어도 판정한다(피해량은 보지 않는다)", function()
			local world = newWorld()
			local attacker = addPerson(world, "A", "Military")
			local victim = addPerson(world, "V", "Civilian", Vector3.new(0, 5, 0))
			expect(world.Combat.canDamage({ Attacker = attacker, Victim = victim, Kind = "Heavy" })).toBe(true)
			expect(world.Combat.canDamage({ Attacker = attacker, Victim = victim, Kind = "Heavy", Amount = 0 })).toBe(
				true
			)
			expect(world.Combat.canDamage("nope")).toBe(false)
			expect(world.Combat.canDamage(nil)).toBe(false)
		end)

		t.test("Init 전에 부르면 applyDamage 처럼 오류(프로그래밍 실수를 드러낸다)", function()
			local world = ServiceWorld.new({ services = SERVICES, projectile = true })
			expect(function()
				world.Services.CombatService.canDamage({ Kind = "Heavy" })
			end).toThrow("Init")
		end)
	end)
end
