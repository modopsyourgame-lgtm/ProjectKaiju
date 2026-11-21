--!nonstrict
-- D-393 전차·자주포 포신 방향 표시(Logic/GunReticle) 순수 규칙 시험.
-- 사양(사용자 요청 2026-11-20): "화면 중앙의 원 = 카메라 조준 방향, 더 작은 원 = 포신이 지금 실제로 향한 방향(포구에서 포신 방향으로 레이캐스트한 지점을 화면에 투영).
--   포탑·포신이 회전 속도 한도로 따라가는 동안 작은 원이 중앙 원 쪽으로 움직이고 두 원이 겹치면 조준 완료. 포신이 회전·고저 한도에 걸려 더 못 돌면 작은 원을 다른 색으로.
--   우클릭을 누르는 동안 자유 시점(카메라만 돌고 포탑·포신은 마지막 목표 방향 유지, 떼면 다시 카메라를 따라감)."
-- 확인하는 것: 대상 차량(전차·자주포만) · 한계 판정(잘렸고 포신이 닿았을 때만) · 겹침/한계/화면 밖 판정과 색 · 포신 탄도 착탄점(중력 보정한 조준이면 목표에 닿음) · 자유 시점 상태기계.
-- 확인하지 못하는 것: 실제 화면에서의 모양·색 → PROGRESS.md 의 사용자 직접 확인 목록.
local ServiceWorld = require("../../support/ServiceWorld")

return function(t)
	local expect = t.expect
	local GunReticle = t.load("shared/Logic/GunReticle")
	local Projectile = t.load("shared/Logic/Projectile")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local Cfg = t.load("shared/Config/GunReticle")

	local SCREEN = { w = 1280, h = 720 }
	local CENTER = { x = 640, y = 360 }

	local NONE = {} -- 덮어쓰기 값으로 넣으면 그 입력을 아예 빼 버린다(nil 은 표 생성자에서 덮어쓰지 못하므로)

	local function view(overrides)
		local input = {
			Active = true,
			Target = CENTER,
			Barrel = { x = 640, y = 360 },
			Screen = SCREEN,
			Limited = false,
			FreeLook = false,
			Cfg = Cfg,
		}
		for key, value in overrides or {} do
			input[key] = if value == NONE then nil else value
		end
		return GunReticle.compute(input)
	end

	t.describe("대상 차량: 전차·자주포만", function()
		t.test("기본 ID 와 장비의 EquipmentBase 로 판정한다", function()
			expect(GunReticle.supports(Cfg, "Mil_Tank_T1", nil)).toBe(true)
			expect(GunReticle.supports(Cfg, "Mil_Artillery_T1", nil)).toBe(true)
			expect(GunReticle.supports(Cfg, "Eq_Tank_05", "Mil_Tank_T1")).toBe(true)
			expect(GunReticle.supports(Cfg, "Eq_Artillery_03", "Mil_Artillery_T1")).toBe(true)
		end)

		t.test(
			"장갑차·함선·헬기·전투기·폭격기·발사 차량·민간 차량·알 수 없는 ID 는 대상이 아니다",
			function()
				for _, id in
					{
						"Mil_Apc_T1",
						"Mil_Destroyer_T1",
						"Mil_Battleship_T1",
						"Mil_Carrier_T1",
						"Mil_Heli_T1",
						"Mil_Fighter_T1",
						"Mil_Bomber_T1",
						"Mil_PatrolPlane_T1",
						"Mil_MissileLauncher_T1",
						"Mil_RadarTruck_T1",
						"Civ_Vehicle_1",
						"Nope",
					}
				do
					expect(GunReticle.supports(Cfg, id, nil)).toBe(false)
				end
				expect(GunReticle.supports(Cfg, "Eq_Apc_04", "Mil_Apc_T1")).toBe(false)
				expect(GunReticle.supports(Cfg, nil, nil)).toBe(false)
			end
		)

		t.test("Enabled 를 끄면 어떤 차량도 대상이 아니다", function()
			local off = table.clone(Cfg)
			off.Enabled = false
			expect(GunReticle.supports(off, "Mil_Tank_T1", nil)).toBe(false)
			expect(GunReticle.supports(nil, "Mil_Tank_T1", nil)).toBe(false)
		end)

		t.test(
			"장비 로스터 전체: 전차·자주포 그룹만 대상이고 나머지는 모두 아니다(EquipmentBase 기준)",
			function()
				local world = ServiceWorld.new({ services = {}, vehicle = true })
				local roster = world.load("Shared/Data/EquipmentRoster")
				local EquipmentData = world.load("Shared/EquipmentData")
				local counts = { Tank = 0, Artillery = 0, Other = 0 }
				for _, entry in roster do
					if entry.Group == "Rifle" then
						continue
					end
					local info = EquipmentData.Vehicles.Info[entry.Id]
					expect(info).never.toBeNil()
					local expected = entry.Group == "Tank" or entry.Group == "Artillery"
					expect(GunReticle.supports(Cfg, entry.Id, info.EquipmentBase)).toBe(expected)
					local key = if expected then entry.Group else "Other"
					counts[key] += 1
				end
				expect(counts.Tank).toBeGreaterThan(0)
				expect(counts.Artillery).toBeGreaterThan(0)
				expect(counts.Other).toBeGreaterThan(0)
			end
		)
	end)

	t.describe("한계: 잘렸고 포신이 한계 방향에 닿았을 때만", function()
		local tolerance = Cfg.LimitTolerance

		t.test(
			"조준이 한계로 잘리지 않았으면 포신이 같은 각도여도 한계가 아니다",
			function()
				expect(GunReticle.limited(false, 10, 20, 10, 20, tolerance)).toBe(false)
			end
		)

		t.test("잘렸고 포신이 잘린 방향에 닿았으면 한계(더 못 돈다)", function()
			expect(GunReticle.limited(true, 30, 35, 30, 35, tolerance)).toBe(true)
			expect(GunReticle.limited(true, 30 + tolerance * 0.9, 35 - tolerance * 0.9, 30, 35, tolerance)).toBe(true)
		end)

		t.test(
			"잘렸어도 포신이 아직 한계로 도는 중이면(방위·고각 어느 쪽이든 허용 오차 밖) 보통",
			function()
				expect(GunReticle.limited(true, 10, 35, 30, 35, tolerance)).toBe(false)
				expect(GunReticle.limited(true, 30, 20, 30, 35, tolerance)).toBe(false)
				expect(GunReticle.limited(true, 30 + tolerance * 1.5, 35, 30, 35, tolerance)).toBe(false)
			end
		)

		t.test("방위는 ±180° 경계를 넘어서 비교한다", function()
			expect(GunReticle.limited(true, 179.8, 0, -179.9, 0, tolerance)).toBe(true)
			expect(GunReticle.limited(true, 170, 0, -179.9, 0, tolerance)).toBe(false)
		end)

		t.test("비정상 값(NaN·무한대)은 한계가 아니다", function()
			expect(GunReticle.limited(true, 0 / 0, 0, 0, 0, tolerance)).toBe(false)
			expect(GunReticle.limited(true, 0, math.huge, 0, 0, tolerance)).toBe(false)
		end)
	end)

	t.describe("두 원: 겹침(조준 완료) · 한계 색 · 화면 밖", function()
		t.test("작은 원이 큰 원 허용 거리 안이면 조준 완료(Aligned 색)", function()
			local vm = view({ Barrel = { x = 640 + Cfg.AlignTolerance, y = 360 } })
			expect(vm.Visible).toBe(true)
			expect(vm.Aligned).toBe(true)
			expect(vm.BarrelColor).toBe("Aligned")
			expect(vm.Distance).toBeNear(Cfg.AlignTolerance, 1e-9)
			expect(vm.BarrelPinned).toBe(false)
		end)

		t.test("허용 거리를 벗어나면 조준 중(Normal 색)이고 거리를 돌려준다", function()
			local vm = view({ Barrel = { x = 640, y = 360 + Cfg.AlignTolerance + 1 } })
			expect(vm.Aligned).toBe(false)
			expect(vm.BarrelColor).toBe("Normal")
			expect(vm.Distance).toBeNear(Cfg.AlignTolerance + 1, 1e-9)
		end)

		t.test(
			"포신이 한계에 걸리면 작은 원은 한계 색이고, 두 원이 겹쳐 있어도 조준 완료로 보지 않는다",
			function()
				local far = view({ Barrel = { x = 900, y = 300 }, Limited = true })
				expect(far.BarrelColor).toBe("Limited")
				expect(far.Aligned).toBe(false)
				expect(far.Limited).toBe(true)
				local near = view({ Barrel = { x = 641, y = 360 }, Limited = true })
				expect(near.BarrelColor).toBe("Limited")
				expect(near.Aligned).toBe(false)
			end
		)

		t.test("큰 원 크기·작은 원 크기는 Config 에서 온다", function()
			local vm = view()
			expect(vm.TargetDiameter).toBe(Cfg.TargetCircle.Diameter)
			expect(vm.BarrelDiameter).toBe(Cfg.BarrelCircle.Diameter)
			expect(Cfg.BarrelCircle.Diameter).toBeLessThan(Cfg.TargetCircle.Diameter) -- 작은 원이 더 작다
		end)

		t.test(
			"큰 원 위치는 조준 좌표(PC 마우스 포인터 · 모바일 화면 가운데)를 그대로 따른다",
			function()
				local vm = view({ Target = { x = 300, y = 200 }, Barrel = { x = 300, y = 200 } })
				expect(vm.TargetX).toBe(300)
				expect(vm.TargetY).toBe(200)
				expect(vm.Aligned).toBe(true)
			end
		)

		t.test(
			"작은 원이 화면 밖이면 가장자리 안쪽(EdgeMargin)에 붙이고 조준 완료가 아니다",
			function()
				local vm = view({ Barrel = { x = 2000, y = -500 } })
				expect(vm.BarrelPinned).toBe(true)
				expect(vm.BarrelX).toBe(SCREEN.w - Cfg.EdgeMargin)
				expect(vm.BarrelY).toBe(Cfg.EdgeMargin)
				expect(vm.Aligned).toBe(false)
				expect(vm.BarrelColor).toBe("Normal")
			end
		)

		t.test(
			"카메라 뒤의 점은 뒤집힌 투영 좌표를 되돌려 그쪽 가장자리에 붙이고 겹침으로 보지 않는다",
			function()
				-- 카메라 뒤 오른쪽 아래의 점: 투영은 가운데 기준으로 뒤집혀 왼쪽 위(100, 100)로 나온다 → 되돌린 방향(오른쪽 아래)의 가장자리까지 밀려난다
				local vm = view({ Barrel = { x = 100, y = 100, Behind = true } })
				expect(vm.BarrelPinned).toBe(true)
				expect(vm.BarrelX).toBe(SCREEN.w - Cfg.EdgeMargin) -- 가로가 먼저 가장자리에 닿는다
				expect(vm.BarrelY > CENTER.y and vm.BarrelY <= SCREEN.h - Cfg.EdgeMargin).toBe(true)
				expect(vm.Aligned).toBe(false)
				-- 세로가 먼저 닿는 경우: 뒤집힌 점이 거의 맨 위(투영 y 가 작다)면 되돌린 점은 아래쪽 가장자리
				local down = view({ Barrel = { x = 640, y = 10, Behind = true } })
				expect(down.BarrelY).toBe(SCREEN.h - Cfg.EdgeMargin)
				expect(down.BarrelX).toBeNear(CENTER.x, 1e-6)
				-- 큰 원과 같은 자리로 투영돼도 뒤에 있으면 겹침이 아니다
				local same = view({ Barrel = { x = 640, y = 360, Behind = true } })
				expect(same.Aligned).toBe(false)
			end
		)

		t.test("포신 방향을 모르면 큰 원만 보이고 작은 원은 없다", function()
			local vm = view({ Barrel = NONE })
			expect(vm.Visible).toBe(true)
			expect(vm.BarrelVisible).toBe(false)
			expect(vm.Distance).toBeNil()
			expect(vm.Aligned).toBe(false)
		end)

		t.test(
			"대상 좌석이 아니거나(Active 거짓) 큰 원 위치·화면 크기를 모르면 아무것도 보이지 않는다",
			function()
				expect(view({ Active = false }).Visible).toBe(false)
				expect(view({ Target = NONE }).Visible).toBe(false)
				expect(view({ Target = { x = 0 / 0, y = 3 } }).Visible).toBe(false)
				expect(view({ Screen = { w = 0, h = 720 } }).Visible).toBe(false)
				expect(GunReticle.blank().Visible).toBe(false)
			end
		)

		t.test("자유 시점 표시는 입력을 그대로 돌려준다", function()
			expect(view({ FreeLook = true }).FreeLook).toBe(true)
			expect(view({ FreeLook = false }).FreeLook).toBe(false)
		end)

		t.test(
			"포탑이 따라가는 동안 작은 원이 큰 원 쪽으로 움직이고 닿으면 조준 완료로 바뀐다",
			function()
				-- 작은 원이 오른쪽 200px 에서 시작해 초당 100px 로 큰 원으로 다가간다
				local previous = math.huge
				local becameAligned = false
				for step = 0, 20 do
					local vm = view({ Barrel = { x = 840 - step * 10, y = 360 } })
					expect(vm.Distance).toBeLessThan(previous)
					previous = vm.Distance
					if vm.Aligned then
						becameAligned = true
						expect(vm.Distance <= Cfg.AlignTolerance).toBe(true)
						expect(vm.BarrelColor).toBe("Aligned")
					else
						expect(vm.BarrelColor).toBe("Normal")
					end
				end
				expect(becameAligned).toBe(true)
			end
		)
	end)

	t.describe("포신이 향한 곳(탄도 레이캐스트)", function()
		local CANNON = VehicleWeapons.VWpn_TankCannon_T1
		-- D-397: 전차포는 직선(중력 0)이 됐다. 이 구역의 탄도 시험은 '중력이 있는 탄'이 필요해서 함포(포물선 군)의 중력을 쓴다(탄속·수명·사거리는 전차포 값 그대로).
		local GRAVITY = VehicleWeapons.VWpn_NavalGun_T1.Projectile.Gravity
		local STEP = Cfg.ProbeStep
		local SEGMENTS = Cfg.ProbeMaxSegments
		local REFINE = Cfg.ProbeRefine

		local function specFor(origin, dir, gravity)
			local speed = CANNON.Projectile.Speed
			return {
				Origin = origin,
				Velocity = { x = dir.x * speed, y = dir.y * speed, z = dir.z * speed },
				Gravity = gravity,
				Lifetime = CANNON.Projectile.Lifetime,
				MaxRange = CANNON.Projectile.MaxRange,
				Explosion = { Radius = 1, FullRadius = 1, EdgeRatio = 1, Damage = 1 },
			}
		end

		-- y = 0 바닥과 z = wall 벽(두께 없음)을 가진 가짜 세계의 선분 검사
		local function ground(wallZ)
			local calls = 0
			local function cast(from, to)
				calls += 1
				if wallZ ~= nil and from.z > wallZ and to.z <= wallZ then
					local ratio = (from.z - wallZ) / (from.z - to.z)
					return { x = from.x + (to.x - from.x) * ratio, y = from.y + (to.y - from.y) * ratio, z = wallZ }
				end
				if from.y > 0 and to.y <= 0 then
					local ratio = from.y / (from.y - to.y)
					return { x = from.x + (to.x - from.x) * ratio, y = 0, z = from.z + (to.z - from.z) * ratio }
				end
				return nil
			end
			return cast, function()
				return calls
			end
		end

		t.test("중력이 없으면 직선으로 날아 벽의 맞은 점을 돌려준다", function()
			local cast = ground(-100)
			local spec = specFor({ x = 0, y = 5, z = 0 }, { x = 0, y = 0, z = -1 }, 0)
			local point, hit = GunReticle.impactPoint(Projectile, spec, STEP, SEGMENTS, REFINE, cast)
			expect(hit).toBe(true)
			expect(point.z).toBeNear(-100, 1e-6)
			expect(point.y).toBeNear(5, 1e-6)
		end)

		t.test("중력이 있으면 탄도를 따라 떨어져 직선보다 앞의 땅에 닿는다", function()
			local cast = ground(nil)
			local spec = specFor({ x = 0, y = 5, z = 0 }, { x = 0, y = 0, z = -1 }, GRAVITY)
			local point, hit = GunReticle.impactPoint(Projectile, spec, STEP, SEGMENTS, REFINE, cast)
			expect(hit).toBe(true)
			expect(point.y).toBeNear(0, 1e-6)
			-- 해석식: 5 = g t^2 / 2 → t = sqrt(10 / g), 앞으로 간 거리 = speed * t
			local expected = CANNON.Projectile.Speed * math.sqrt(10 / GRAVITY)
			expect(math.abs(point.z + expected)).toBeLessThan(0.2) -- 큰 시간 간격의 현이 아니라 곡선 위의 점
		end)

		t.test(
			"고각 보정한 조준 방향(launchDirection)으로 쏘면 목표 지점에 닿는다 = 두 원이 겹치는 조건",
			function()
				for _, target in
					{ { x = 0, y = 0, z = -80 }, { x = 25, y = 0, z = -400 }, { x = -60, y = 0, z = -700 } }
				do
					local origin = { x = 0, y = 5.5, z = -8.5 }
					local dir = Projectile.launchDirection(CANNON.Projectile.Speed, GRAVITY, origin, target)
					local cast = ground(nil)
					local spec = specFor(origin, dir, GRAVITY)
					local point, hit = GunReticle.impactPoint(Projectile, spec, STEP, SEGMENTS, REFINE, cast)
					expect(hit).toBe(true)
					local error3 = math.sqrt((point.x - target.x) ^ 2 + (point.z - target.z) ^ 2)
					expect(error3).toBeLessThan(0.3)
				end
			end
		)

		t.test(
			"refine 이 없으면(1) 거친 현의 결과라 얕은 각에서 착탄점이 밀린다 — refine 이 곡선 위의 점으로 바로잡는다",
			function()
				local origin = { x = 0, y = 5.5, z = -8.5 }
				local target = { x = 0, y = 0, z = -400 }
				local dir = Projectile.launchDirection(CANNON.Projectile.Speed, GRAVITY, origin, target)
				local spec = specFor(origin, dir, GRAVITY)
				local coarse = GunReticle.impactPoint(Projectile, spec, STEP, SEGMENTS, 1, (ground(nil)))
				local fine = GunReticle.impactPoint(Projectile, spec, STEP, SEGMENTS, REFINE, (ground(nil)))
				expect(math.abs(fine.z - target.z)).toBeLessThan(0.3)
				expect(math.abs(coarse.z - target.z)).toBeGreaterThan(math.abs(fine.z - target.z))
			end
		)

		t.test("맞은 것이 없으면 비행이 끝난 점과 false", function()
			local cast = function()
				return nil
			end
			local spec = specFor({ x = 0, y = 5, z = 0 }, { x = 0, y = 0.3, z = -1 }, 0)
			spec.Lifetime = 1
			spec.MaxRange = 1e9
			local point, hit = GunReticle.impactPoint(Projectile, spec, STEP, SEGMENTS, REFINE, cast)
			expect(hit).toBe(false)
			expect(point.z).toBeNear(spec.Velocity.z * spec.Lifetime, 1e-6) -- 수명(1초)이 끝난 점
			expect(point.y).toBeNear(5 + spec.Velocity.y * spec.Lifetime, 1e-6)
		end)

		t.test(
			"선분 검사 횟수는 ProbeMaxSegments 를 넘지 않는다(비행 시간이 길어도 간격을 늘린다)",
			function()
				local cast, calls = ground(nil)
				local spec = specFor({ x = 0, y = 500, z = 0 }, { x = 0, y = 1, z = 0 }, 0)
				spec.Lifetime = 60
				spec.MaxRange = 1e9
				GunReticle.impactPoint(Projectile, spec, STEP, SEGMENTS, REFINE, cast)
				expect(calls()).toBeLessThanOrEqual(SEGMENTS + 3)
			end
		)

		t.test("곡사포(고각이 큰 포)도 같은 규칙으로 목표에 닿는다", function()
			local howitzer = VehicleWeapons.VWpn_Artillery_T1
			local origin = { x = 0, y = 6, z = 0 }
			local target = { x = 40, y = 0, z = -900 }
			local dir =
				Projectile.launchDirection(howitzer.Projectile.Speed, howitzer.Projectile.Gravity, origin, target)
			local spec = {
				Origin = origin,
				Velocity = {
					x = dir.x * howitzer.Projectile.Speed,
					y = dir.y * howitzer.Projectile.Speed,
					z = dir.z * howitzer.Projectile.Speed,
				},
				Gravity = howitzer.Projectile.Gravity,
				Lifetime = howitzer.Projectile.Lifetime,
				MaxRange = howitzer.Projectile.MaxRange,
				Explosion = { Radius = 1, FullRadius = 1, EdgeRatio = 1, Damage = 1 },
			}
			local point, hit = GunReticle.impactPoint(Projectile, spec, STEP, SEGMENTS, REFINE, (ground(nil)))
			expect(hit).toBe(true)
			expect(math.sqrt((point.x - target.x) ^ 2 + (point.z - target.z) ^ 2)).toBeLessThan(1.5)
		end)
	end)

	t.describe(
		"자유 시점 상태기계: 누르면 직전 시선을 얼리고 떼면 카메라를 따른다",
		function()
			local function sight(label)
				return { Label = label }
			end

			t.test(
				"떼고 있을 때는 새 시선을 그대로 돌려주고 마지막 시선으로 기억한다",
				function()
					local state = GunReticle.newFreeLook()
					local a, frozenA = GunReticle.stepFreeLook(state, false, sight("A"))
					expect(a.Label).toBe("A")
					expect(frozenA).toBe(false)
					local b, frozenB = GunReticle.stepFreeLook(state, false, sight("B"))
					expect(b.Label).toBe("B")
					expect(frozenB).toBe(false)
					expect(state.Last.Label).toBe("B")
					expect(GunReticle.isFrozen(state)).toBe(false)
				end
			)

			t.test(
				"누른 순간 직전 프레임의 시선을 얼리고 누르는 동안 카메라가 돌아도 그대로다",
				function()
					local state = GunReticle.newFreeLook()
					GunReticle.stepFreeLook(state, false, sight("A"))
					GunReticle.stepFreeLook(state, false, sight("B")) -- 누르기 직전 프레임
					local first, frozen = GunReticle.stepFreeLook(state, true, sight("C")) -- 누른 프레임의 새 시선(이미 돌아갔을 수 있다)은 쓰지 않는다
					expect(first.Label).toBe("B")
					expect(frozen).toBe(true)
					for _, label in { "D", "E", "F" } do
						local held, stillFrozen = GunReticle.stepFreeLook(state, true, sight(label))
						expect(held.Label).toBe("B")
						expect(stillFrozen).toBe(true)
					end
					expect(GunReticle.isFrozen(state)).toBe(true)
				end
			)

			t.test("떼면 얼린 시선을 버리고 새 시선(카메라)으로 돌아간다", function()
				local state = GunReticle.newFreeLook()
				GunReticle.stepFreeLook(state, false, sight("A"))
				GunReticle.stepFreeLook(state, true, sight("B"))
				local released, frozen = GunReticle.stepFreeLook(state, false, sight("C"))
				expect(released.Label).toBe("C")
				expect(frozen).toBe(false)
				expect(GunReticle.isFrozen(state)).toBe(false)
				-- 다시 누르면 방금 따라간 시선(C)이 새로 얼어붙는다(처음 것이 아니다)
				local again = GunReticle.stepFreeLook(state, true, sight("D"))
				expect(again.Label).toBe("C")
			end)

			t.test(
				"붙잡을 시선이 아직 없을 때 누르면 이번 프레임의 새 시선을 얼린다",
				function()
					local state = GunReticle.newFreeLook()
					local held, frozen = GunReticle.stepFreeLook(state, true, sight("X"))
					expect(held.Label).toBe("X")
					expect(frozen).toBe(true)
					local later = GunReticle.stepFreeLook(state, true, sight("Y"))
					expect(later.Label).toBe("X")
				end
			)

			t.test("시선이 하나도 없으면 nil 과 얼지 않음을 돌려준다", function()
				local state = GunReticle.newFreeLook()
				local held, frozen = GunReticle.stepFreeLook(state, true, nil)
				expect(held).toBeNil()
				expect(frozen).toBe(false)
			end)

			t.test("새 시선이 nil 인 프레임이 있어도 마지막 시선은 지워지지 않는다", function()
				local state = GunReticle.newFreeLook()
				GunReticle.stepFreeLook(state, false, sight("A"))
				GunReticle.stepFreeLook(state, false, nil)
				expect(state.Last.Label).toBe("A")
				expect(GunReticle.stepFreeLook(state, true, nil).Label).toBe("A")
			end)

			t.test(
				"needsFresh: 얼려 있거나 붙잡을 시선이 있으면 누르는 동안 새 레이캐스트가 필요 없다",
				function()
					local state = GunReticle.newFreeLook()
					expect(GunReticle.needsFresh(state, false)).toBe(true)
					expect(GunReticle.needsFresh(state, true)).toBe(true) -- 붙잡을 것이 아직 없다
					GunReticle.stepFreeLook(state, false, sight("A"))
					expect(GunReticle.needsFresh(state, false)).toBe(true)
					expect(GunReticle.needsFresh(state, true)).toBe(false)
					GunReticle.stepFreeLook(state, true, nil)
					expect(GunReticle.needsFresh(state, true)).toBe(false)
				end
			)

			t.test(
				"resetFreeLook: 좌석·차량이 바뀌면 얼린 시선과 마지막 시선을 모두 버린다",
				function()
					local state = GunReticle.newFreeLook()
					GunReticle.stepFreeLook(state, false, sight("A"))
					GunReticle.stepFreeLook(state, true, sight("B"))
					GunReticle.resetFreeLook(state)
					expect(GunReticle.isFrozen(state)).toBe(false)
					expect(state.Last).toBeNil()
					expect(GunReticle.stepFreeLook(state, true, nil)).toBeNil()
				end
			)

			t.test(
				"시선은 불투명 값이라 모듈이 내용을 바꾸지 않는다(같은 표 그대로)",
				function()
					local state = GunReticle.newFreeLook()
					local original = sight("A")
					GunReticle.stepFreeLook(state, false, original)
					local frozen = GunReticle.stepFreeLook(state, true, sight("B"))
					expect(frozen == original).toBe(true)
				end
			)
		end
	)

	t.describe("Config.GunReticle 구조", function()
		t.test(
			"Bases 는 전차·자주포 기본 ID 둘뿐이고 실제 차량 기본 ID 와 무기 설정이 있다",
			function()
				local count = 0
				for _, enabled in Cfg.Bases do
					expect(enabled).toBe(true)
					count += 1
				end
				expect(count).toBe(2)
				expect(Cfg.Bases.Mil_Tank_T1).toBe(true)
				expect(Cfg.Bases.Mil_Artillery_T1).toBe(true)
				local Vehicles = t.load("shared/Data/Vehicles")
				local WeaponData = t.load("shared/Data/VehicleWeapons")
				for base in Cfg.Bases do
					local info = Vehicles.Info[base]
					expect(info).never.toBeNil()
					expect(info.Class).toBe("Ground")
					expect(info.TurretPart).never.toBeNil()
					expect(WeaponData.Info[info.Weapons[1].WeaponId].Turret).toBe(true)
				end
			end
		)

		t.test(
			"자유 시점은 마우스 오른쪽 버튼, 정밀 조준(확대)은 DesktopControls 의 Shift 로 분리돼 있다",
			function()
				local desktop = t.load("shared/Config/DesktopControls")
				expect(Cfg.FreeLookMouseButton).toBe("MouseButton2")
				expect(desktop.ScopeKey).toBe("LeftShift")
				expect(desktop.ScopeAlternateKey).toBe("RightShift")
			end
		)

		t.test(
			"작은 원이 큰 원보다 작고 허용 거리는 큰 원 반지름 안이다(겹침이 눈으로도 겹침)",
			function()
				expect(Cfg.BarrelCircle.Diameter).toBeLessThan(Cfg.TargetCircle.Diameter)
				expect(Cfg.AlignTolerance).toBeLessThanOrEqual(Cfg.TargetCircle.Diameter / 2)
				for _, key in { "Normal", "Limited", "Aligned" } do
					expect(#Cfg.Colors[key]).toBe(3)
				end
				expect(Cfg.Colors.Limited[1] ~= Cfg.Colors.Normal[1] or Cfg.Colors.Limited[2] ~= Cfg.Colors.Normal[2]).toBe(
					true
				)
			end
		)
	end)
end
