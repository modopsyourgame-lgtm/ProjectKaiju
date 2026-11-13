--!nonstrict
-- VehicleService 내구도·파괴 시뮬레이션 스펙(실제 VehicleService·CombatService 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-6a.md §3.6 내구도·파괴, §9.2.
-- 사양 문장: "서버 권한: 데미지는 서버에서만 확정한다." 차량 피해는 VehicleService.damage(이미 최종 배율이 적용된 피해량)가 내구도·파괴 처리의 유일한 입구다(피아·배율은 CombatService 몫 → combatservice_vehicle_sim.spec).
-- 파괴 순서: Destroyed 시그널 → 프롬프트 끄기 → 탑승자 처리(Kill 은 킬 크레딧, 거절되면 안전 하차) → 폭발 이펙트(보기만) → WreckSeconds 뒤 잔해 제거.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local TANK_AT = Vector3.new(50, 22, 0)
	local NEAR_SEAT = Vector3.new(50, 24.5, 0)

	local function newWorld(vehicleMutate)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "VehicleService" },
			vehicle = true,
			config = {
				Debug = function(section)
					section.Vehicle.SkipDefaultVehicles = true
				end,
				Vehicle = vehicleMutate,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.Combat = world.Services.CombatService
		world.cfg = world.Config.Vehicle
		return world
	end

	local function addPerson(world, name, faction)
		local player = world.addPlayer(name)
		local model, humanoid = world.addHuman(player, { faction = faction or "Military", position = NEAR_SEAT })
		return player, model, humanoid
	end

	local function newTank(world, opts)
		return world.Vehicle.summonForTest("Mil_Tank_T1", CFrame.new(TANK_AT), opts)
	end

	local function seatOf(vehicle, name)
		return vehicle:FindFirstChild(name)
	end

	local function health(vehicle)
		return vehicle:GetAttribute("VehicleHealth")
	end

	local function record(signal)
		local list = {}
		signal:Connect(function(...)
			table.insert(list, { ... })
		end)
		return list
	end

	t.describe("내구도(VehicleService.damage)", function()
		t.test(
			"받은 피해량만큼 VehicleHealth 가 줄고 Effective 를 돌려준다(배율은 CombatService 몫이라 여기서는 곱하지 않는다)",
			function()
				local world = newWorld()
				local vehicle = newTank(world)
				local max = world.cfg.Stats.Mil_Tank_T1.MaxHealth
				local result = world.Vehicle.damage(vehicle, 100, { Kind = "Bullet" })
				expect(result).toEqual({ Applied = true, Effective = 100, Destroyed = false })
				expect(health(vehicle)).toBe(max - 100)
				expect(world.Vehicle.getVehicleInfo(vehicle).Health).toBe(max - 100)
				expect(world.Vehicle.getVehicleInfo(vehicle).MaxHealth).toBe(max)
			end
		)

		t.test(
			"비정상 피해량(0·음수·NaN·숫자 아님)은 효과 0 이고 내구도가 그대로다",
			function()
				local world = newWorld()
				local vehicle = newTank(world)
				local max = world.cfg.Stats.Mil_Tank_T1.MaxHealth
				for _, bad in { 0, -50, 0 / 0, math.huge * -1, "10" } do
					local result = world.Vehicle.damage(vehicle, bad, { Kind = "Bullet" })
					expect(result.Effective).toBe(0)
					expect(result.Destroyed).toBe(false)
				end
				expect(health(vehicle)).toBe(max)
			end
		)

		t.test("차량이 아닌 인스턴스·이미 파괴된 차량은 { Applied = false }", function()
			local world = newWorld()
			local vehicle = newTank(world)
			expect(world.Vehicle.damage(world.newInstance("Model", "Plain"), 10, { Kind = "Heavy" })).toEqual({
				Applied = false,
				Effective = 0,
				Destroyed = false,
			})
			world.Vehicle.damage(vehicle, 1e9, { Kind = "Heavy" })
			expect(world.Vehicle.damage(vehicle, 10, { Kind = "Heavy" })).toEqual({
				Applied = false,
				Effective = 0,
				Destroyed = false,
			})
		end)
	end)

	t.describe("파괴", function()
		t.test(
			"내구도 0 이 되는 순간 한 번: Destroyed 시그널(공격자·소유자), 과잉 피해는 잘린다, 프롬프트 꺼짐·좌석 잠김",
			function()
				local world = newWorld()
				local owner = addPerson(world, "Owner")
				local attacker = addPerson(world, "Attacker", "Civilian")
				local vehicle = newTank(world, { Owner = owner })
				local destroyed = record(world.Vehicle.Destroyed)
				local max = world.cfg.Stats.Mil_Tank_T1.MaxHealth
				local result = world.Vehicle.damage(vehicle, max + 500, { Attacker = attacker, Kind = "Heavy" })
				expect(result).toEqual({ Applied = true, Effective = max, Destroyed = true })
				expect(health(vehicle)).toBe(0)
				expect(#destroyed).toBe(1)
				expect(destroyed[1][1]).toBe(vehicle)
				expect(destroyed[1][2]).toBe(attacker)
				expect(destroyed[1][3]).toBe(owner.UserId)
				expect(world.Vehicle.getCounters().Destroyed).toBe(1)
				for _, name in { "SeatDriver", "SeatP1" } do
					expect(seatOf(vehicle, name).Disabled).toBe(true)
					expect(world.seatPrompt(seatOf(vehicle, name))).toBeNil()
					expect(seatOf(vehicle, name).Disabled).toBe(true)
				end
				local info = world.Vehicle.getVehicleInfo(vehicle)
				expect(info.Alive).toBe(false)
				expect(world.Vehicle.getDamageContext(vehicle).Alive).toBe(false)
				expect(#world.Vehicle.getOwnedVehicles(owner)).toBe(0) -- 잔해는 소유한 살아 있는 차량이 아니다
				world.Vehicle.damage(vehicle, 10, { Kind = "Heavy" })
				expect(#destroyed).toBe(1)
			end
		)

		t.test(
			"OccupantFate = Kill: 탑승자 전원이 죽고 공격자에게 킬 크레딧(Explosion), 공격자가 없으면 Environment",
			function()
				local world = newWorld()
				local killedEvents = record(world.Combat.Killed)
				local attacker = world.addPlayer("Monster")
				world.spawnMonster(attacker, { monsterId = "Bio_Land_T1", position = Vector3.new(0, 20, 0) })
				local driver, driverModel = addPerson(world, "D")
				local passenger, passengerModel = addPerson(world, "P")
				local vehicle = newTank(world)
				world.triggerSeat(driver, seatOf(vehicle, "SeatDriver"))
				world.triggerSeat(passenger, seatOf(vehicle, "SeatP1"))
				local exits = record(world.Vehicle.Exited)
				world.Vehicle.damage(vehicle, 1e9, { Attacker = attacker, Kind = "Heavy" })
				expect(world.healthOf(driverModel)).toBe(0)
				expect(world.healthOf(passengerModel)).toBe(0)
				expect(#killedEvents).toBe(2)
				for _, event in killedEvents do
					expect(event[1]).toBe(attacker) -- 킬 크레딧
					expect(event[3]).toBe("Explosion")
				end
				expect(#exits).toBe(2)
				expect(exits[1][4]).toBe("Died")
				expect(world.Vehicle.getOccupants(vehicle)).toEqual({})
				expect(world.networkOwnerOf(vehicle.PrimaryPart)).toBeNil()

				-- 공격자 없음(환경): 크레딧 없이 Environment
				local world2 = newWorld()
				local killed2 = record(world2.Combat.Killed)
				local rider, riderModel = addPerson(world2, "R")
				local vehicle2 = newTank(world2)
				world2.triggerSeat(rider, seatOf(vehicle2, "SeatDriver"))
				world2.Vehicle.damage(vehicle2, 1e9, { Kind = "Environment" })
				expect(world2.healthOf(riderModel)).toBe(0)
				expect(killed2[1][1]).toBeNil()
				expect(killed2[1][3]).toBe("Environment")
			end
		)

		t.test(
			"OccupantFate = Eject: 탑승자는 안전하게 내려놓고(사유 Destroyed) 살아 있다",
			function()
				local world = newWorld(function(section)
					section.Destroy.OccupantFate = "Eject"
				end)
				local driver, driverModel = addPerson(world, "D")
				local vehicle = newTank(world)
				world.triggerSeat(driver, seatOf(vehicle, "SeatDriver"))
				local exits = record(world.Vehicle.Exited)
				world.Vehicle.damage(vehicle, 1e9, { Kind = "Heavy", AttackerFaction = "Monster" })
				expect(world.healthOf(driverModel)).never.toBe(0)
				expect(world.seatOf(driver)).toBeNil()
				expect(exits[1][4]).toBe("Destroyed")
			end
		)

		t.test(
			"Kill 이 거절되는 탑승자(같은 클랜 등 피아 불허)는 안전하게 내려놓는다(폴백 하차)",
			function()
				local world = newWorld()
				world.Services.RelationService.setClanResolver(function()
					return true -- 모두 같은 클랜
				end)
				local attacker = addPerson(world, "Attacker")
				local driver, driverModel = addPerson(world, "D")
				local vehicle = newTank(world)
				world.triggerSeat(driver, seatOf(vehicle, "SeatDriver"))
				local exits = record(world.Vehicle.Exited)
				world.Vehicle.damage(vehicle, 1e9, { Attacker = attacker, Kind = "Heavy" })
				expect(world.healthOf(driverModel)).never.toBe(0)
				expect(world.seatOf(driver)).toBeNil()
				expect(exits[1][4]).toBe("Destroyed")
			end
		)

		t.test(
			"폭발 이펙트는 보기만(압력 0·조인트 파괴 0)이고 속성을 다 정한 뒤 Workspace 에 붙는다",
			function()
				local world = newWorld()
				local vehicle = newTank(world)
				world.Vehicle.damage(vehicle, 1e9, { Kind = "Heavy", AttackerFaction = "Monster" })
				local explosions = world.explosions()
				expect(#explosions).toBe(1)
				local explosion = explosions[1]
				expect(explosion.BlastPressure).toBe(0)
				expect(explosion.DestroyJointRadiusPercent).toBe(0)
				expect(explosion.BlastRadius).toBe(world.cfg.Destroy.ExplosionRadius)
				expect(explosion.Instance.Parent).toBe(world.workspace)
				expect(explosion.Position.X).toBeNear(TANK_AT.X, 1e-6)

				local off = newWorld(function(section)
					section.Destroy.ExplosionEnabled = false
				end)
				off.Vehicle.damage(newTank(off), 1e9, { Kind = "Heavy", AttackerFaction = "Monster" })
				expect(#off.explosions()).toBe(0)
			end
		)

		t.test("잔해는 WreckSeconds 뒤 제거된다(Despawned Wreck), 그 전에는 남아 있다", function()
			local world = newWorld()
			local owner = addPerson(world, "Owner")
			local vehicle = newTank(world, { Owner = owner })
			local despawned = record(world.Vehicle.Despawned)
			world.Vehicle.damage(vehicle, 1e9, { Kind = "Heavy", AttackerFaction = "Monster" })
			world.step(world.cfg.Destroy.WreckSeconds - 1)
			expect(world.isDestroyed(vehicle)).toBe(false)
			expect(world.Vehicle.isVehicle(vehicle)).toBe(true)
			world.step(1)
			expect(world.isDestroyed(vehicle)).toBe(true)
			expect(#despawned).toBe(1)
			expect(despawned[1][1]).toBe(vehicle)
			expect(despawned[1][2]).toBe(owner.UserId)
			expect(despawned[1][3]).toBe("Wreck")
			expect(world.Vehicle.getCounters().Despawns.Wreck).toBe(1)
			expect(world.Vehicle.getCounters().Live).toBe(0)
		end)

		t.test(
			"그 사이 다른 이유로 차량이 사라지면 잔해 제거 예약을 즉시 취소한다",
			function()
				local world = newWorld()
				local vehicle = newTank(world)
				world.Vehicle.damage(vehicle, 1e9, { Kind = "Heavy", AttackerFaction = "Monster" })
				local pending = world.waiting()
				expect(world.Vehicle.despawn(vehicle, "Server")).toBe(true)
				expect(world.waiting()).toBe(pending - 1)
				local despawned = record(world.Vehicle.Despawned)
				world.step(world.cfg.Destroy.WreckSeconds + 1)
				expect(#despawned).toBe(0)
				expect(world.Vehicle.getCounters().Despawns.Wreck).toBeNil()
			end
		)
	end)

	t.describe("개조 훅(10단계)", function()
		t.test(
			"setHealthScale: 최대 내구도 = 기본 × 배율, 현재 체력은 비율 유지, 잘못된 값·파괴된 차량은 false",
			function()
				local world = newWorld()
				local vehicle = newTank(world)
				local base = world.cfg.Stats.Mil_Tank_T1.MaxHealth
				world.Vehicle.damage(vehicle, base / 2, { Kind = "Heavy" })
				expect(world.Vehicle.setHealthScale(vehicle, 2)).toBe(true)
				expect(vehicle:GetAttribute("VehicleMaxHealth")).toBe(base * 2)
				expect(health(vehicle)).toBe(base) -- 절반 → 새 최대의 절반
				for _, bad in { 0, -1, 0 / 0, math.huge, "2" } do
					expect(world.Vehicle.setHealthScale(vehicle, bad)).toBe(false)
				end
				expect(vehicle:GetAttribute("VehicleMaxHealth")).toBe(base * 2)
				expect(world.Vehicle.setHealthScale(world.newInstance("Model", "Plain"), 2)).toBe(false)
				world.Vehicle.damage(vehicle, 1e9, { Kind = "Heavy" })
				expect(world.Vehicle.setHealthScale(vehicle, 3)).toBe(false)
			end
		)

		t.test(
			"setSpeedScale: Attribute VehicleSpeedScale 를 쓰고(유한한 양수만), getVehicleInfo 가 읽는다",
			function()
				local world = newWorld()
				local vehicle = newTank(world)
				expect(world.Vehicle.getVehicleInfo(vehicle).SpeedScale).toBe(1)
				expect(world.Vehicle.setSpeedScale(vehicle, 1.5)).toBe(true)
				expect(vehicle:GetAttribute("VehicleSpeedScale")).toBe(1.5)
				expect(world.Vehicle.getVehicleInfo(vehicle).SpeedScale).toBe(1.5)
				for _, bad in { 0, -2, 0 / 0, math.huge, "x" } do
					expect(world.Vehicle.setSpeedScale(vehicle, bad)).toBe(false)
				end
				expect(vehicle:GetAttribute("VehicleSpeedScale")).toBe(1.5)
			end
		)
	end)

	t.describe("조회", function()
		t.test("getVehicleInfo·getDamageContext·getVehicleOf·isVehicle", function()
			local world = newWorld()
			local owner = addPerson(world, "Owner")
			local vehicle = newTank(world, { Owner = owner })
			local info = world.Vehicle.getVehicleInfo(vehicle)
			expect(info.Id).toBe("Mil_Tank_T1")
			expect(info.Class).toBe("Ground")
			expect(info.Faction).toBe("Military")
			expect(info.OwnerUserId).toBe(owner.UserId)
			expect(info.DriverUserId).toBeNil()
			expect(info.Alive).toBe(true)
			expect(info.Default).toBe(false)
			local context = world.Vehicle.getDamageContext(vehicle)
			expect(context.Faction).toBe("Military")
			expect(context.OwnerPlayer).toBe(owner)
			expect(context.DriverPlayer).toBeNil()
			local seat = seatOf(vehicle, "SeatDriver")
			expect(world.Vehicle.getVehicleOf(seat)).toBe(vehicle)
			expect(world.Vehicle.getVehicleOf(vehicle)).toBe(vehicle)
			expect(world.Vehicle.getVehicleOf(world.workspace)).toBeNil()
			expect(world.Vehicle.getVehicleOf(nil)).toBeNil()
			expect(world.Vehicle.isVehicle(vehicle)).toBe(true)
			expect(world.Vehicle.isVehicle(seat)).toBe(false) -- 등록된 차량 Model 자신만
			expect(world.Vehicle.getVehicleInfo(seat)).toBeNil()
			expect(world.Vehicle.getDamageContext(nil)).toBeNil()
			expect(world.Vehicle.despawn(world.workspace)).toBe(false)
			expect(#world.Vehicle.getSeats(world.workspace)).toBe(0)
		end)
	end)
end
