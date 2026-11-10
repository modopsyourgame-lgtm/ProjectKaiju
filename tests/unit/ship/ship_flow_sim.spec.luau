--!nonstrict
-- 함선 종단 흐름 시뮬레이션 스펙(실제 VehicleService·VehicleWeaponService·ProjectileService·CombatService 소스를 가짜 세계에서 한꺼번에 실행, D-020). 계약: docs/stages/stage-7a.md §9.2 종단 흐름.
-- 사양 문장: "함선은 해군기지 앞바다에서 소환한다" → 탑승 → 항해(서버 점검은 정상 항해를 건드리지 않는다) → "함선은 기준 미만 구간에 진입할 수 없다"(서버가 해안에 닿은 배를 되돌린다) → 재탑승 →
--   "중화기(… 함포 …)" 발사 → 파괴("서버 권한: 데미지는 서버에서만 확정"). 각 규칙의 세부는 vehicleservice_ship_*·vehicleweaponservice_ship_sim 이 지킨다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local ShipWorld = require("../../support/ShipWorld")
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
	local DESTROYER = "Mil_Destroyer_T1"
	local NAVAL_GUN = "VWpn_NavalGun_T1"
	local EAST = Vector3.new(1, 0, 0)

	local function newWorld()
		local world = ServiceWorld.new({
			services = SERVICES,
			ship = true,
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
		world.spy = { calls = {} }
		local original = world.Projectile.spawn
		world.Projectile.spawn = function(req)
			table.insert(world.spy.calls, req)
			return original(req)
		end
		return world
	end

	t.describe(
		"정상 흐름: 부두에서 소환 → 탑승 → 항해 → 해안에서 강제 정지 → 재탑승 → 함포 → 파괴",
		function()
			t.test("한 줄기로 이어지고 서버 카운터·시그널이 각 단계를 기록한다", function()
				local world = newWorld()
				local captain = world.addShipCaptain("Admiral")
				local destroyed = {}
				world.Vehicle.Destroyed:Connect(function(...)
					table.insert(destroyed, { ... })
				end)

				-- 소환(부두 끝 → 앞바다 지점, 빈 배는 고정)
				expect({ world.summonVehicle(captain, DESTROYER) }).toEqual({ true, "Ok" })
				local ship = world.vehicles()[1]
				expect(world.isAnchored(ship)).toBe(true)
				local spawn = ship:GetPivot().Position
				expect(spawn.X).toBeNear(ShipWorld.PIER_END_X + ShipWorld.SHIP_SPAWN_OFFSETS[2].X, 1e-6)
				expect(spawn.Y).toBeNear(world.hullCenterY(DESTROYER), 1e-6)

				-- 탑승(고정 해제 → 소유권 이전)
				expect(world.boardVehicle(captain, ship, "SeatDriver")).toBe(true)
				expect(world.isAnchored(ship)).toBe(false)
				expect(world.networkOwnerOf(ship.PrimaryPart)).toBe(captain)
				expect(ship:GetAttribute("VehicleDriver")).toBe(captain.UserId)

				-- 항해: 동쪽 앞바다로 한참 가도 서버 점검은 건드리지 않는다
				local speed = world.Config.Ship.Stats[DESTROYER].MaxSpeed * 0.8
				world.sailShip(ship, speed, 6)
				expect(world.seatOf(captain)).never.toBeNil()
				expect(next(world.Vehicle.getCounters().Forced)).toBeNil()
				expect(world.Vehicle.getCounters().ShipChecks).toBe(24)

				-- 해안으로 돌아와 항행 불가 구간(육지)으로 들어간다 → 연속 틱 뒤 Nav 강제 정지, 마지막 항행 가능 위치로 되돌림
				for _ = 1, 100 do
					if world.seatOf(captain) == nil then
						break
					end
					world.sailShip(ship, -EAST * speed, 0.25) -- 한 틱씩(강제 정지되면 멈춘다)
				end
				expect(world.seatOf(captain)).toBeNil()
				local counters = world.Vehicle.getCounters()
				expect(counters.Forced.Nav).toBe(1)
				expect(counters.Forced).toEqual({ Nav = 1 }) -- 속도 위반 등으로 오인하지 않는다
				local stopped = ship:GetPivot().Position
				expect(stopped.X).toBeGreaterThanOrEqual(ShipWorld.SEA_MIN_X) -- 육지 쪽으로 못 간다
				expect(stopped.X).toBeLessThan(ShipWorld.SEA_MIN_X + speed * 0.25 + 1) -- 마지막 항행 가능 틱 위치
				expect(world.isAnchored(ship)).toBe(true)
				expect(ship:GetAttribute("VehicleDriver")).toBeNil()

				-- 잠금 동안은 못 앉고, 끝나면 다시 앉는다(점검 표본이 새로 시작)
				local seat = ship:FindFirstChild("SeatDriver")
				world.triggerSeat(captain, seat)
				expect(world.seatOf(captain)).toBeNil()
				world.advance(world.Config.Ship.Check.ForcedLockSeconds + 1)
				expect(world.boardVehicle(captain, ship, "SeatDriver")).toBe(true)
				expect(world.isAnchored(ship)).toBe(false)
				world.sailShip(ship, EAST * speed, 2)
				expect(world.seatOf(captain)).never.toBeNil()
				expect(world.Vehicle.getCounters().Forced.Nav).toBe(1)

				-- 함포: 서버가 원점·탄속을 정하고 탄창이 줄어든다
				world.advance(1)
				world.fireVehicle(captain, 1, EAST)
				expect(#world.spy.calls).toBe(1)
				expect(world.spy.calls[1].WeaponId).toBe(NAVAL_GUN)
				expect(world.spy.calls[1].Attacker).toBe(captain)
				expect(world.Weapon.getCounters().Shots).toBe(1)
				expect(world.Weapon.getWeaponState(ship)[1].Mag).toBe(
					world.Config.VehicleWeapons[NAVAL_GUN].MagazineSize - 1
				)

				-- 파괴: 서버가 피해를 확정하고 선장은 배에서 빠지며 배는 고정된다
				local result = world.Vehicle.damage(ship, 1e9, { Kind = "Explosion", Source = "Test" })
				expect(result.Destroyed).toBe(true)
				expect(#destroyed).toBe(1)
				expect(destroyed[1][1]).toBe(ship)
				expect(world.seatOf(captain)).toBeNil()
				expect(world.isAnchored(ship)).toBe(true)
				local last = world.Vehicle.getCounters()
				expect(last.Summons).toBe(1)
				expect(last.Boards).toBe(2)
				expect(last.Destroyed).toBe(1)
				-- 파괴된 배로는 더 못 쏜다
				world.fireVehicle(captain, 1, EAST)
				expect(world.Weapon.getCounters().Shots).toBe(1)
			end)
		end
	)

	t.describe("치트 흐름: 순간 이동 → 강제 정지 → 발사 차단", function()
		t.test("서버가 위치로 판정해 되돌리고 내리며, 내린 선장은 쏘지 못한다", function()
			local world = newWorld()
			local captain = world.addShipCaptain("Cheat")
			expect(world.summonVehicle(captain, DESTROYER)).toBe(true)
			local ship = world.vehicles()[1]
			expect(world.boardVehicle(captain, ship, "SeatDriver")).toBe(true)
			world.advance(1)
			local safe = ship:GetPivot().Position
			world.sailShip(ship, 40, 2)
			safe = ship:GetPivot().Position

			-- 클라이언트가 위치를 조작해 3000 studs 를 순간 이동(항행 가능한 바다 안쪽으로: 속도 위반으로 잡힌다)
			world.setNavigable(true)
			world.moveVehicle(ship, safe + Vector3.new(3000, 0, 0))
			for _ = 1, world.Config.Ship.Check.ViolationTicks do
				world.stepShip()
			end
			expect(world.Vehicle.getCounters().Forced.Speed).toBe(1)
			expect(world.seatOf(captain)).toBeNil()
			expect((ship:GetPivot().Position - safe).Magnitude).toBeLessThan(1e-6)
			expect(world.isAnchored(ship)).toBe(true)

			world.fireVehicle(captain, 1, EAST)
			expect(world.Weapon.getCounters().Shots).toBe(0)
			expect(world.Weapon.getCounters().Rejected.NotInVehicle).toBe(1)
		end)
	end)
end
