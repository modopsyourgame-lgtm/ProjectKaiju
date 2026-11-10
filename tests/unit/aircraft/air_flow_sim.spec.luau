--!nonstrict
-- 항공 종단 흐름 시뮬레이션 스펙(실제 VehicleService·VehicleWeaponService·ProjectileService·CombatService 소스를 가짜 세계에서 한꺼번에 실행, D-020). 계약: docs/stages/stage-6c.md §9.2 종단 흐름.
-- 사양 문장: "지상 차량과 항공기는 기지에서 소환한다" → 탑승 → 비행(서버 점검은 정상 비행을 건드리지 않는다) → "중화기(… 항공 무장)" 발사와 폭발 피해 → 충돌로 파괴("서버 권한: 데미지는 서버에서만 확정").
--   소환 → 탑승 → 이륙 속도 주입 → 발사 → 충돌 → 파괴 한 줄기와, 치트(순간 이동)가 강제 정지를 거쳐 발사도 막는 줄기를 본다. 각 규칙의 세부는 vehicleservice_air_*·vehicleweaponservice_air_sim 이 지킨다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = {
		"FactionService",
		"RelationService",
		"WeaponService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"VehicleWeaponService",
	}
	local FIGHTER = "Mil_Fighter_T1"
	local FORWARD = Vector3.new(0, 0, -1)
	local AIR_MISSILE = "VWpn_AirMissile_T1"

	local function newWorld()
		local world = ServiceWorld.new({
			services = SERVICES,
			aircraft = true,
			config = {
				VehicleWeapons = function(section)
					for _, cfg in section do
						cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
					end
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		world.Weapon = world.Services.VehicleWeaponService
		world.Projectile = world.Services.ProjectileService
		return world
	end

	-- 소환 → 탑승. 돌려주는 값: 조종사, 전투기
	local function summonAndBoard(world)
		local pilot = world.addAirPilot("Ace")
		expect({ world.summonVehicle(pilot, FIGHTER) }).toEqual({ true, "Ok" })
		local fighter = world.vehicles()[1]
		expect(world.boardVehicle(pilot, fighter, "SeatDriver")).toBe(true)
		world.advance(1) -- 장착 대기
		return pilot, fighter
	end

	t.describe("정상 흐름: 소환 → 탑승 → 이륙 → 발사 → 충돌 → 파괴", function()
		t.test("한 줄기로 이어지고 서버 카운터·시그널이 각 단계를 기록한다", function()
			local world = newWorld()
			local pilot, fighter = summonAndBoard(world)
			expect(fighter:GetAttribute("VehicleDriver")).toBe(pilot.UserId)
			local destroyed = {}
			world.Vehicle.Destroyed:Connect(function(...)
				table.insert(destroyed, { ... })
			end)

			-- 이륙: 패드에서 활주(속도 주입)한 뒤 기수를 들어 상승한다
			world.flyAircraft(fighter, Vector3.new(0, 0, -90), 3)
			world.flyAircraft(fighter, Vector3.new(0, 40, -100), 5)
			local altitude = fighter:GetPivot().Position.Y
			expect(altitude).toBeGreaterThan(world.Config.Map.GroundY + 150)
			expect(world.seatOf(pilot)).never.toBeNil()
			expect(next(world.Vehicle.getCounters().Forced)).toBeNil()
			expect(world.Vehicle.getCounters().Crashes).toBe(0)

			-- 발사: 앞의 괴수에 공대공 미사일
			local at = fighter:GetPivot().Position
			local monster = world.addTarget({
				Kind = "Monster",
				Position = Vector3.new(at.X, at.Y - 1.2, at.Z - 120),
				Health = 20000,
				BodySize = { 6, 6, 6 },
			})
			local exploded = {}
			world.Projectile.Exploded:Connect(function(attacker, _, _, _, weaponId)
				table.insert(exploded, { attacker = attacker, weaponId = weaponId })
			end)
			world.fireVehicle(pilot, 2, FORWARD)
			world.stepFrames(40, 0.05)
			expect(world.Weapon.getCounters().Shots).toBe(1)
			expect(#exploded).toBe(1)
			expect(exploded[1].attacker).toBe(pilot)
			expect(exploded[1].weaponId).toBe(AIR_MISSILE)
			expect(monster.lost()).toBeGreaterThan(0)

			-- 충돌: 급강하하다 지면에 직격
			local health = fighter:GetAttribute("VehicleHealth")
			world.flyAircraft(fighter, Vector3.new(0, -200, -100), (altitude - 22) / 200)
			expect(world.seatOf(pilot)).never.toBeNil() -- 급강하 자체는 오탐이 아니다
			expect(world.Vehicle.getCounters().Crashes).toBe(0)
			expect(fighter:GetAttribute("VehicleHealth")).toBe(health)
			world.crashAircraft(fighter)
			world.stepAircraft()

			-- 파괴
			expect(fighter:GetAttribute("VehicleHealth")).toBe(0)
			expect(#destroyed).toBe(1)
			expect(destroyed[1][1]).toBe(fighter)
			expect(world.seatOf(pilot)).toBeNil()
			local counters = world.Vehicle.getCounters()
			expect(counters.Summons).toBe(1)
			expect(counters.Boards).toBe(1)
			expect(counters.Crashes).toBe(1)
			expect(counters.Destroyed).toBe(1)
			expect(counters.AirChecks).toBeGreaterThan(30)
			expect(next(counters.Forced)).toBeNil()
			-- 파괴된 기체로는 더 못 쏜다
			world.fireVehicle(pilot, 1, FORWARD)
			expect(world.Weapon.getCounters().Shots).toBe(1)
		end)
	end)

	t.describe("치트 흐름: 순간 이동 → 강제 정지 → 발사 차단 → 잠금 뒤 복귀", function()
		t.test(
			"서버가 위치로 판정해 되돌리고 내리며, 내린 조종사는 쏘지 못하고 잠금이 끝나면 다시 탄다",
			function()
				local world = newWorld()
				local pilot, fighter = summonAndBoard(world)
				local seat = fighter:FindFirstChild("SeatDriver")
				world.flyAircraft(fighter, Vector3.new(0, 0, -90), 3)
				world.flyAircraft(fighter, Vector3.new(0, 40, -100), 3)
				local safe = fighter:GetPivot().Position

				-- 클라이언트가 위치를 조작해 4000 studs 를 순간 이동
				world.moveVehicle(fighter, safe + Vector3.new(4000, 0, 0))
				for _ = 1, world.Config.Aircraft.Check.ViolationTicks do
					world.stepAircraft()
				end
				expect(world.Vehicle.getCounters().Forced.Speed).toBe(1)
				expect(world.seatOf(pilot)).toBeNil()
				local back = fighter:GetPivot().Position
				expect((back - safe).Magnitude).toBeLessThan(1e-6)

				-- 내렸으니 쏠 수 없다
				world.fireVehicle(pilot, 1, FORWARD)
				expect(world.Weapon.getCounters().Shots).toBe(0)
				expect(world.Weapon.getCounters().Rejected.NotInVehicle).toBe(1)

				-- 잠금 동안은 못 앉고 끝나면 앉아 다시 날고 쏜다
				world.triggerSeat(pilot, seat)
				expect(world.seatOf(pilot)).toBeNil()
				world.advance(world.Config.Aircraft.Check.ForcedLockSeconds + 1)
				world.moveCharacter(pilot.Character, seat.Position + Vector3.new(0, 3, 0))
				world.triggerSeat(pilot, seat)
				expect(world.seatOf(pilot)).never.toBeNil()
				world.advance(1)
				world.flyAircraft(fighter, Vector3.new(0, 0, -120), 2)
				expect(world.seatOf(pilot)).never.toBeNil()
				world.fireVehicle(pilot, 1, FORWARD)
				expect(world.Weapon.getCounters().Shots).toBe(1)
				expect(world.Vehicle.getCounters().Crashes).toBe(0)
			end
		)
	end)
end
