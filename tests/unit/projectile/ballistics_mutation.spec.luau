--!nonstrict
-- 탄도 규칙(D-397) 변이 시험: 핵심 줄을 일부러 망가뜨린 서버 서비스·순수 함수 사본이 "잡히는지" 확인한다(projectile_server_mutation 과 같은 방식: 변이한 소스를 ServiceWorld 에서 world.runSource 로 실행).
-- 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다.
--   1 직선 규칙 삭제(발사 중력을 설정 값 그대로)   → 전차포 설정에 중력이 남아 있어도 낙하
--   2 포물선 중력 삭제(발사 중력 0)               → 미사일이 직선으로 난다
--   3 고각 무시(방향의 수직 성분을 버림)            → 직선 무기가 수평으로만 나간다
--   4 고각 한계 자르기 삭제                        → 위조한 85° 가 그대로 나간다
--   5 유도 미사일 중력 0 강제(D-397 이전 동작)     → 유도·좌표 미사일이 직선이다
--   6 유도 미사일 처짐(droop) 삭제                 → 중력이 있어도 속도가 처지지 않는다
--   7 Projectile.droop 순수 함수 변이 4가지(부호·속력 보존·0 입력·비정상 입력)
--   8 눈에 보이는 호(D-398): 발사 요청의 경로 이름 삭제 / ProjectileService 호 경로 삭제 / 호 출발 방향 삭제
local ServiceWorld = require("../../support/ServiceWorld")
local Mutate = require("../../support/Mutate")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SOURCE = {
		ProjectileService = "src/server/Services/ProjectileService.luau",
		VehicleWeaponService = "src/server/Services/VehicleWeaponService.luau",
	}
	local SERVICES = {
		"FactionService",
		"RelationService",
		"WeaponService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"VehicleWeaponService",
	}
	local DT = 1 / 60

	local function direction(yawDegrees, pitchDegrees)
		local yaw, pitch = math.rad(yawDegrees), math.rad(pitchDegrees)
		return Vector3.new(math.sin(yaw) * math.cos(pitch), math.sin(pitch), -math.cos(yaw) * math.cos(pitch))
	end

	local function pitchOf(vector)
		return math.deg(math.asin(vector.Y / vector.Magnitude))
	end

	-- mutations = { { Service = 이름, Edits = { { 찾을 문자열, 바꿀 문자열 }, ... } }, ... } 를 소스에 적용한다(없으면 원본). config = { 섹션 = 함수 }
	local function newWorld(mutations, config)
		local sections = {
			-- 좌표 칸 → 거리를 가정한 시험이라 기준 맵 크기(10000, D-382 전 값)로 고정한다: 지도 격자 한 칸 = Size / 1000 studs 라서 15000 에서는 같은 칸이 1.5배 멀다
			Map = function(section)
				section.Size = 10000
			end,
			VehicleDynamics = function(section)
				section.BaseTurretDegrees = 0
			end,
			VehicleWeapons = function(section)
				for _, cfg in section do
					cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
				end
			end,
			FirePreparation = function(section)
				section.Vehicles.Mil_MissileLauncher_T1 = nil
			end,
		}
		for name, fn in config or {} do
			local previous = sections[name]
			sections[name] = function(section)
				previous(section)
				fn(section)
			end
		end
		local world = ServiceWorld.new({
			services = SERVICES,
			aircraft = true,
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
			config = sections,
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Projectile = world.Services.ProjectileService
		world.spy = { calls = {} }
		local original = world.Projectile.spawn
		world.Projectile.spawn = function(req)
			table.insert(world.spy.calls, req)
			return original(req)
		end
		return world
	end

	local function driven(world, vehicleId)
		local result = world.addDrivenVehicle({ VehicleId = vehicleId, Position = Vector3.new(0, 22, 0) })
		expect(result.Seated).toBe(true)
		world.advance(1)
		return result
	end

	-- 시나리오: 월드를 받아 관찰값 하나를 돌려준다
	local scenarios = {
		-- 전차포(직선 군) 설정에 중력 50 이 남아 있어도 발사 중력은 0
		tankGravity = function(world)
			local scene = driven(world, "Mil_Tank_T1")
			world.fireVehicle(scene.Player, 1, direction(0, 10))
			return world.spy.calls[1].Gravity
		end,
		-- 지상 미사일 발사차 직접 발사의 발사 중력 = 설정 값 8
		missileGravity = function(world)
			local scene = driven(world, "Mil_MissileLauncher_T1")
			world.fireVehicle(scene.Player, 1, direction(0, 10))
			return world.spy.calls[1].Gravity
		end,
		-- 전차포를 고각 10° 로 요청하면 실제 발사 고각도 10°
		pitchKept = function(world)
			local scene = driven(world, "Mil_Tank_T1")
			world.fireVehicle(scene.Player, 1, direction(0, 10))
			return math.floor(pitchOf(world.spy.calls[1].Velocity) + 0.5)
		end,
		-- 전차포를 고각 85° 로 위조해도 한계 35° 로 잘린다
		pitchLimit = function(world)
			local scene = driven(world, "Mil_Tank_T1")
			world.fireVehicle(scene.Player, 1, direction(0, 85))
			return math.floor(pitchOf(world.spy.calls[1].Velocity) + 0.5)
		end,
		-- 좌표 유도 미사일의 발사 중력 = 설정 값 8(D-397 이전에는 0)
		guidedGravity = function(world)
			local scene = driven(world, "Mil_MissileLauncher_T1")
			local height = world.Config.Map.GroundY + 20
			world.fireEvent(
				scene.Player,
				"VehicleFire",
				1,
				Vector3.new(0, 0, -1),
				world.serverTime,
				1,
				"Coordinate",
				500,
				300,
				height
			)
			return world.spy.calls[1].Gravity
		end,
		-- 좌표 유도 미사일의 발사 요청 경로 이름(D-398: Lofted)
		loftedPath = function(world)
			local scene = driven(world, "Mil_MissileLauncher_T1")
			local height = world.Config.Map.GroundY + 20
			world.fireEvent(
				scene.Player,
				"VehicleFire",
				1,
				Vector3.new(0, 0, -1),
				world.serverTime,
				1,
				"Coordinate",
				500,
				300,
				height
			)
			return world.spy.calls[1].LaunchPath
		end,
		-- 좌표 유도 미사일이 표적 직선 위로 솟은 높이(100 studs 단위 반올림). 호가 없으면 0
		loftedRise = function(world)
			local scene = driven(world, "Mil_MissileLauncher_T1")
			local height = world.Config.Map.GroundY + 20
			world.fireEvent(
				scene.Player,
				"VehicleFire",
				1,
				Vector3.new(0, 0, -1),
				world.serverTime,
				1,
				"Coordinate",
				500,
				300,
				height
			)
			local req = world.spy.calls[1]
			local x, z = t.load("shared/Logic/Radar")
				.cellCenter(world.Config.Map.Size, world.Config.Radar.GridScale, 500, 300)
			local goal = Vector3.new(x, height, z)
			local line = goal - req.Origin
			local unit = line.Unit
			world.stepFrames(600, DT)
			local highest = 0
			for _, segment in world.raycastSegments() do
				local offset = segment.To - req.Origin
				local along = offset:Dot(unit)
				if along > 0 and along < line.Magnitude then
					highest = math.max(highest, segment.To.Y - (req.Origin.Y + unit.Y * along))
				end
			end
			return math.floor(highest / 100 + 0.5)
		end,
		-- 좌표 유도 미사일의 첫 방향 고각(10도 단위): 호의 출발 접선이면 위로 크게 든다
		loftedStart = function(world)
			local scene = driven(world, "Mil_MissileLauncher_T1")
			local height = world.Config.Map.GroundY + 20
			world.fireEvent(
				scene.Player,
				"VehicleFire",
				1,
				Vector3.new(0, 0, -1),
				world.serverTime,
				1,
				"Coordinate",
				500,
				300,
				height
			)
			return math.floor(pitchOf(world.spy.calls[1].Velocity) / 10)
		end,
		-- 선회 한도가 거의 없는 유도탄이 1초 날면 중력만큼 속도가 아래로 처진다: 마지막 갱신 속도의 고각(정수)
		droopPitch = function(world)
			local player = world.addPlayer("Watcher")
			world.addHuman(player, { faction = "Military", position = Vector3.new(100, 200, -50) }) -- 탄 경로(x = 0)에서 떨어진 구경꾼: 갱신을 받는다
			world.Projectile.spawn({
				AttackerFaction = "Military",
				WeaponId = "VWpn_Missile_T1",
				Kind = "Heavy",
				Origin = Vector3.new(0, 200, 0),
				Velocity = Vector3.new(0, 0, -200),
				Gravity = 20,
				Lifetime = 10,
				MaxRange = 5000,
				Explosion = { Radius = 4, FullRadius = 2, EdgeRatio = 0.25, Damage = 100 },
				HomingPosition = Vector3.new(0, 200, -4000),
				HomingTurnRate = 0.001,
			})
			world.stepFrames(60, DT)
			local last = nil
			for _, send in world.spawnedSends() do
				if send.Payload.Update == true then
					last = send.Payload
				end
			end
			if last == nil then
				return "갱신 없음"
			end
			return math.floor(pitchOf(last.Velocity) + 0.5)
		end,
	}

	local CASES = {
		{
			Name = "직선 규칙 삭제 — 직선 무기가 설정 중력을 그대로 쓴다",
			Scenario = "tankGravity",
			Expected = 0,
			Config = {
				VehicleWeapons = function(section)
					section.VWpn_TankCannon_T1.Projectile.Gravity = 50
				end,
			},
			Mutations = {
				{
					Service = "VehicleWeaponService",
					Edits = {
						{
							"return BallisticRules.gravityFor(Config.Ballistics, info, wcfg.Projectile.Gravity)",
							"return wcfg.Projectile.Gravity",
						},
					},
				},
			},
		},
		{
			Name = "포물선 중력 삭제 — 미사일의 발사 중력이 0",
			Scenario = "missileGravity",
			Expected = 8,
			Mutations = {
				{
					Service = "VehicleWeaponService",
					Edits = {
						{
							"return BallisticRules.gravityFor(Config.Ballistics, info, wcfg.Projectile.Gravity)",
							"return 0",
						},
					},
				},
			},
		},
		{
			Name = "고각 무시 — 방향의 수직 성분을 버린다",
			Scenario = "pitchKept",
			Expected = 10,
			Mutations = {
				{
					Service = "VehicleWeaponService",
					Edits = {
						{
							"else toVec(bodyFrame:VectorToObjectSpace(fromVec(unit)))",
							"else toVec(bodyFrame:VectorToObjectSpace(Vector3.new(unit.X, 0, unit.Z)))",
						},
					},
				},
			},
		},
		{
			Name = "고각 한계 자르기 삭제 — 위조한 85° 가 그대로 나간다",
			Scenario = "pitchLimit",
			Expected = 35,
			Mutations = {
				{
					Service = "VehicleWeaponService",
					Edits = {
						{
							"local aim = VehicleWeapon.clamp(turret, wcfg.Mount, localDirection)",
							"local aim = { Dir = localDirection, Yaw = 0, Pitch = 85, Clamped = false }",
						},
					},
				},
			},
		},
		{
			Name = "유도 미사일 중력 0 강제(D-397 이전 동작) — 유도·좌표 미사일이 직선이다",
			Scenario = "guidedGravity",
			Expected = 8,
			Config = {
				VehicleWeapons = function(section)
					section.VWpn_Missile_T1.Targeting.LaunchPath = nil -- 눈에 보이는 호(D-398)가 없는 유도 미사일 = 전투기 미사일과 같은 설정
				end,
			},
			Mutations = {
				{
					Service = "VehicleWeaponService",
					Edits = {
						{
							"Gravity = if guided and launchPath ~= nil then 0 else shotGravity,",
							"Gravity = if guided then 0 else shotGravity,",
						},
					},
				},
			},
		},
		{
			Name = "유도 미사일 처짐(droop) 삭제 — 중력이 있어도 속도가 처지지 않는다",
			Scenario = "droopPitch",
			Expected = -5, -- 마지막 갱신(약 0.9초): atan(20 × 0.9 / 200) = 5.1°
			Mutations = {
				{
					Service = "ProjectileService",
					Edits = {
						{
							"guidance.Velocity = Projectile.droop(guidance.Velocity, segment.Gravity, flown)",
							"guidance.Velocity = guidance.Velocity",
						},
					},
				},
			},
		},
	}

	table.insert(CASES, {
		Name = "유도 발사 요청의 경로 이름 삭제(D-398 이전 동작) — 호 경로가 요청에 실리지 않는다",
		Scenario = "loftedPath",
		Expected = "Lofted",
		Mutations = {
			{
				Service = "VehicleWeaponService",
				Edits = {
					{
						"LaunchPath = if guided then launchPath else nil,",
						"LaunchPath = if launchProfile then launchProfile.Path else nil,",
					},
				},
			},
		},
	})
	table.insert(CASES, {
		Name = "ProjectileService 호 경로 삭제 — 호 없이 곧장 날아간다",
		Scenario = "loftedRise",
		Expected = 3,
		Mutations = {
			{
				Service = "ProjectileService",
				Edits = {
					{
						'guidance.Path == "Lofted" and duration > 0 then',
						'guidance.Path == "NoLoftedPath" and duration > 0 then',
					},
				},
			},
		},
	})
	table.insert(CASES, {
		Name = "호 출발 방향 삭제 — 처음 방향이 표적 직선 쪽으로만 향한다",
		Scenario = "loftedStart",
		Expected = 3,
		Mutations = {
			{
				Service = "VehicleWeaponService",
				Edits = {
					{
						"targeted, reachable = Projectile.arcStartDirection(toVec(origin), toVec(target), peak), true",
						"targeted, reachable = Projectile.launchDirection(launchSpeed, 0, toVec(origin), toVec(target), false)",
					},
				},
			},
		},
	})

	t.describe("서버 변이 시험(VehicleWeaponService·ProjectileService)", function()
		for _, case in CASES do
			t.test("원본: " .. case.Name, function()
				local world = newWorld(nil, case.Config)
				expect(scenarios[case.Scenario](world)).toBe(case.Expected)
			end)
			t.test("변이를 잡는다: " .. case.Name, function()
				local world = newWorld(case.Mutations, case.Config)
				local ok, value = pcall(scenarios[case.Scenario], world)
				expect(ok and value == case.Expected).toBe(false)
			end)
		end
	end)

	----------------------------------------------------------------------
	-- Projectile.droop (순수): 속도를 아래로 기울이되 속력은 그대로
	----------------------------------------------------------------------
	local PATH = "src/shared/Logic/Projectile.luau"

	local function battery(module)
		local failures = {}
		local function check(name, condition)
			if not condition then
				table.insert(failures, name)
			end
		end
		local ok, err = pcall(function()
			local v = { x = 0, y = 0, z = -200 }
			local out = module.droop(v, 20, 1)
			local speed = math.sqrt(out.x ^ 2 + out.y ^ 2 + out.z ^ 2)
			check("속력 보존", math.abs(speed - 200) < 1e-9)
			check("아래로 처짐", out.y < -0.01)
			check(
				"처짐 각 = atan(g t / v)",
				math.abs(math.deg(math.asin(out.y / speed)) + math.deg(math.atan(20 / 200))) < 1e-9
			)
			check("방위 유지", math.abs(out.x) < 1e-12 and out.z < 0)
			local up = module.droop({ x = 0, y = 100, z = -100 }, 10, 0.5)
			check(
				"위로 날던 탄도 처진다(고각이 줄어든다)",
				up.y / math.sqrt(up.y ^ 2 + up.z ^ 2) < 100 / math.sqrt(100 ^ 2 + 100 ^ 2)
			)
			check("중력 0 이면 그대로", module.droop(v, 0, 1) == v)
			check("시간 0 이면 그대로", module.droop(v, 20, 0) == v)
			check("음수 중력은 그대로", module.droop(v, -5, 1) == v)
			check("NaN 중력은 그대로", module.droop(v, 0 / 0, 1) == v)
		end)
		if not ok then
			table.insert(failures, "오류: " .. string.sub(tostring(err), 1, 80))
		end
		return failures
	end

	t.describe("Projectile.droop (순수 함수)", function()
		local Projectile = t.load("shared/Logic/Projectile")

		t.test("원본은 모든 점검을 통과한다", function()
			expect(battery(Projectile)).toEqual({})
		end)

		t.test(
			"속도가 0 에 가깝거나 중력이 커서 방향이 사라지는 입력은 속도를 그대로 돌려준다",
			function()
				local rest = { x = 0, y = 0, z = 0 }
				expect(Projectile.droop(rest, 20, 1)).toBe(rest)
				local weird = { x = 0 / 0, y = 0, z = -1 }
				expect(Projectile.droop(weird, 20, 1)).toBe(weird)
			end
		)

		for _, case in
			{
				{
					"처짐 방향 뒤집기(위로 휜다)",
					"local y = velocity.y - gravity * seconds",
					"local y = velocity.y + gravity * seconds",
				},
				{
					"속력 보존 삭제(처질수록 빨라진다)",
					"local scale = speed / length",
					"local scale = 1",
				},
				{
					"중력 0 검사 삭제",
					"or gravity <= 0 or seconds <= 0 then",
					"or seconds <= 0 then",
				},
				{
					"비정상 입력 검사 삭제",
					"if not finiteVec(velocity) or not isFinite(gravity) or not isFinite(seconds) or gravity <= 0 or seconds <= 0 then",
					"if gravity <= 0 or seconds <= 0 then",
				},
			}
		do
			t.test("변이를 잡는다: " .. case[1], function()
				local module = Mutate.load(PATH, case[2], case[3])
				expect(#battery(module)).toBeGreaterThan(0)
			end)
		end
	end)
end
