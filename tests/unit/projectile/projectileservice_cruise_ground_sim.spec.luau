--!nonstrict
-- ProjectileService 순항 유도의 지면 높이(D-377 2단계 높이 지형). 순항(Cruise) 미사일은 앞쪽 ProbeAhead 지점의 지형 높이 + Clearance 를 따라 난다 —
-- 지형 Raycast 가 닿으면 그 높이, 빗나가면(물을 무시하는 바다 위·지형 없음) 맵 계획의 그 자리 지면(MapService.getGroundYAt)이다. 평지 GroundY 로 대신하면 산·구릉 위에서 땅속으로 겨눈다.
-- 시험 세계에는 지형 Raycast 가 없으므로 항상 빗나가고 계획 지면이 쓰인다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local DT = 1 / 60

	-- 높이 필드(x, z) → GroundY 위 높이 | nil(평지)로 순항 미사일 한 발을 날리고, 마지막 선분의 수직 변화(위 +)를 돌려준다
	local function lastClimb(field)
		local world = ServiceWorld.new({
			services = { "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService" },
			aircraft = true,
		})
		expect(world.init()).toBeNil()
		world.start()
		if field ~= nil then
			world.fakes.MapService.setHeightField(field)
		end
		world.Services.ProjectileService.spawn({
			AttackerFaction = "Military",
			WeaponId = "VWpn_TankCannon_T1",
			Kind = "Heavy",
			Origin = Vector3.new(0, 100, 0),
			Velocity = Vector3.new(0, 0, -120),
			Gravity = 0,
			Lifetime = 20,
			MaxRange = 5000,
			Explosion = { Radius = 4, FullRadius = 2, EdgeRatio = 0.25, Damage = 500 },
			HomingPosition = Vector3.new(0, 100, -3000),
			HomingTurnRate = 2,
			LaunchPath = "Cruise",
		})
		world.stepFrames(30, DT)
		local segments = world.raycastSegments()
		expect(#segments).toBeGreaterThan(0)
		local last = segments[#segments]
		return last.To.Y - last.From.Y, world
	end

	t.test(
		"평지에서는 순항 고도(GroundY + Clearance = 65)가 비행 고도(100)보다 낮아 내려간다",
		function()
			expect(lastClimb(nil)).toBeLessThan(0)
		end
	)

	t.test(
		"앞쪽 지면이 높은 구릉·산(GroundY + 300)이면 같은 미사일이 올라간다 — 계획 지면 높이를 따른다",
		function()
			local climb, world = lastClimb(function()
				return 300
			end)
			expect(climb).toBeGreaterThan(0)
			expect(world.Config.FirePreparation.LaunchPaths.Cruise.Clearance).toBeGreaterThan(0)
		end
	)

	t.test("지면 높이는 프로브 지점(앞쪽 ProbeAhead)의 x·z 로 묻는다", function()
		local asked = {}
		lastClimb(function(x, z)
			table.insert(asked, { x, z })
			return 0
		end)
		expect(#asked).toBeGreaterThan(0)
		-- 목표가 -Z 방향 정면이라 프로브 지점은 x = 0, z 는 항상 발사 원점(0)보다 앞(음수)이다
		for _, point in asked do
			expect(point[1]).toBeNear(0, 1e-6)
			expect(point[2]).toBeLessThan(0)
		end
	end)
end
