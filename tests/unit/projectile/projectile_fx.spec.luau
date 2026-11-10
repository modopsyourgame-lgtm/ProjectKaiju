--!nonstrict
-- 6b단계 projectile-logic: Logic/Projectile 비행 시간·표시 수신자(fxRecipients/nearPoint)·고각 보정(launchDirection)·폭발 시각(explosionVisual).
-- 사양 연결: 투사체 표시는 서버 시뮬레이션의 복사본일 뿐이다("서버 권한") — 궤적 주변 사람에게만 보내고, 발사자 화면은 같은 궤적 식과 고각 보정으로 목표를 맞춘다. 계약: docs/stages/stage-6b.md §3.1·§9.2.
return function(t)
	local expect = t.expect
	local Projectile = t.load("shared/Logic/Projectile")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")

	local function near(a, b, epsilon)
		return math.abs(a - b) <= (epsilon or 1e-9)
	end

	-- 시험용 정의(속도 100 직진)
	local function specOf(overrides)
		local spec = {
			Origin = { x = 0, y = 0, z = 0 },
			Velocity = { x = 100, y = 0, z = 0 },
			Gravity = 0,
			Lifetime = 10,
			MaxRange = 100000,
			Explosion = { Radius = 10, FullRadius = 2, EdgeRatio = 0.25, Damage = 100 },
		}
		for key, value in overrides or {} do
			spec[key] = value
		end
		return spec
	end

	t.describe("flightTime: 수명·사거리 안에서 실제로 날아가는 시간", function()
		t.test("사거리가 충분하면 Lifetime 이다", function()
			expect(Projectile.flightTime(specOf())).toBe(10)
		end)

		t.test("직진에서 사거리에 먼저 닿으면 MaxRange / 속력 이다(구간 안은 선형)", function()
			expect(near(Projectile.flightTime(specOf({ MaxRange = 250 })), 2.5, 1e-9)).toBe(true)
			expect(near(Projectile.flightTime(specOf({ MaxRange = 1 })), 0.01, 1e-9)).toBe(true)
		end)

		t.test("사거리와 수명이 거의 맞물려도 Lifetime 을 넘지 않는다", function()
			expect(Projectile.flightTime(specOf({ MaxRange = 1000 })) <= 10 + 1e-9).toBe(true)
			expect(Projectile.flightTime(specOf({ MaxRange = 1001 }))).toBe(10)
		end)

		t.test(
			"곡선(중력)에서는 폴리라인 길이로 잰다: 비행 시간 뒤의 지나온 거리는 MaxRange 에 가깝다",
			function()
				local spec =
					specOf({ Gravity = 40, Velocity = { x = 80, y = 60, z = 0 }, MaxRange = 150, Lifetime = 20 })
				local time = Projectile.flightTime(spec)
				expect(time > 0 and time < 20).toBe(true)
				-- 잘게 쪼갠 선분 합으로 확인(고정 64 구간의 근사라 약간의 오차 허용)
				local total, previous = 0, Projectile.positionAt(spec, 0)
				for index = 1, 2000 do
					local point = Projectile.positionAt(spec, time * index / 2000)
					total += math.sqrt(
						(point.x - previous.x) ^ 2 + (point.y - previous.y) ^ 2 + (point.z - previous.z) ^ 2
					)
					previous = point
				end
				expect(near(total, 150, 1.5)).toBe(true)
			end
		)

		t.test("실제 두 무기의 비행 시간은 0 보다 크고 Lifetime 이하이다", function()
			for _, cfg in VehicleWeapons do
				local p = cfg.Projectile
				local time = Projectile.flightTime({
					Origin = { x = 0, y = 3, z = 0 },
					Velocity = { x = p.Speed, y = 0, z = 0 },
					Gravity = p.Gravity,
					Lifetime = p.Lifetime,
					MaxRange = p.MaxRange,
					Explosion = { Radius = 1, FullRadius = 0, EdgeRatio = 0, Damage = 1 },
				})
				expect(time > 0 and time <= p.Lifetime).toBe(true)
			end
		end)
	end)

	t.describe("nearPoint: 한 점 주변 수신자", function()
		t.test("반경 이하(경계 포함)인 위치의 인덱스를 오름차순으로 돌려준다", function()
			local positions = {
				{ x = 30, y = 0, z = 0 }, -- 1: 반경 밖
				{ x = 3, y = 4, z = 0 }, -- 2: 거리 5
				{ x = 0, y = 0, z = 0 }, -- 3: 거리 0
				{ x = 5.001, y = 0, z = 0 }, -- 4: 밖
				{ x = 0, y = 0, z = -5 }, -- 5: 거리 5
			}
			expect(Projectile.nearPoint({ x = 0, y = 0, z = 0 }, positions, 5)).toEqual({ 2, 3, 5 })
		end)

		t.test("아무도 없거나 비정상 입력이면 빈 목록(오류 없음)", function()
			expect(Projectile.nearPoint({ x = 0, y = 0, z = 0 }, {}, 5)).toEqual({})
			expect(Projectile.nearPoint({ x = 0, y = 0, z = 0 }, { { x = 0 / 0, y = 0, z = 0 } }, 5)).toEqual({})
			expect(Projectile.nearPoint({ x = 0, y = 0, z = 0 }, { { x = 1, y = 0, z = 0 } }, 0 / 0)).toEqual({})
			expect(Projectile.nearPoint({ x = 0 / 0, y = 0, z = 0 }, { { x = 1, y = 0, z = 0 } }, 5)).toEqual({})
		end)
	end)

	t.describe("fxRecipients: 궤적 표본 점 중 하나라도 반경 안인 사람", function()
		-- 직진 100 studs/초, 수명 10 → 비행 1000 studs. 표본 5 개 = x 0·250·500·750·1000
		local spec = specOf()
		local positions = {
			{ x = 0, y = 0, z = 0 }, -- 1: 출발점
			{ x = 500, y = 30, z = 0 }, -- 2: 궤적 중간 근처
			{ x = 500, y = 300, z = 0 }, -- 3: 중간이지만 멀다
			{ x = 1000, y = 0, z = 40 }, -- 4: 도착점 근처
			{ x = -400, y = 0, z = 0 }, -- 5: 뒤쪽 멀리
		}

		t.test("궤적 중간을 지나는 사람도 받는다(표본 점 근처, 인덱스 오름차순)", function()
			expect(Projectile.fxRecipients(spec, positions, 50, 5)).toEqual({ 1, 2, 4 })
		end)

		t.test("표본 점이 하나뿐(samples <= 1)이면 원점 주변만 본다", function()
			expect(Projectile.fxRecipients(spec, positions, 50, 1)).toEqual({ 1 })
			expect(Projectile.fxRecipients(spec, positions, 50, 0)).toEqual({ 1 })
		end)

		t.test("표본 점은 0 부터 비행 시간 끝까지 고르게 놓이고 끝점도 포함한다", function()
			local endOnly = { { x = 1000, y = 0, z = 0 } }
			expect(Projectile.fxRecipients(spec, endOnly, 1, 2)).toEqual({ 1 }) -- 표본 2 개 = 원점·끝점
			expect(Projectile.fxRecipients(spec, endOnly, 1, 1)).toEqual({})
		end)

		t.test("비행 시간(사거리로 줄어든 구간)을 기준으로 표본을 놓는다", function()
			local short = specOf({ MaxRange = 200 })
			expect(Projectile.fxRecipients(short, { { x = 200, y = 0, z = 0 }, { x = 900, y = 0, z = 0 } }, 10, 3)).toEqual({
				1,
			})
		end)

		t.test("반경은 경계 포함이고 표본 사이 틈(반경보다 먼 곳)은 받지 않는다", function()
			local edge = { { x = 0, y = 50, z = 0 }, { x = 0, y = 50.001, z = 0 } }
			expect(Projectile.fxRecipients(spec, edge, 50, 5)).toEqual({ 1 })
			expect(Projectile.fxRecipients(spec, { { x = 125, y = 200, z = 0 } }, 50, 5)).toEqual({})
		end)

		t.test("플레이어가 없거나 비정상 값이면 빈 목록", function()
			expect(Projectile.fxRecipients(spec, {}, 50, 5)).toEqual({})
			expect(Projectile.fxRecipients(spec, { { x = 0 / 0, y = 0, z = 0 } }, 50, 5)).toEqual({})
			expect(Projectile.fxRecipients(spec, positions, 0 / 0, 5)).toEqual({})
		end)
	end)

	t.describe("launchDirection: 낮은 곡선 고각 보정", function()
		local V, G = 300, 50
		local ORIGIN = { x = 0, y = 5, z = 0 }

		local function unit(dir)
			return near(math.sqrt(dir.x ^ 2 + dir.y ^ 2 + dir.z ^ 2), 1, 1e-9)
		end

		-- 그 방향으로 쏜 궤적이 목표 수평 거리에 닿았을 때의 높이
		local function heightAtTarget(dir, target)
			local dx, dz = target.x - ORIGIN.x, target.z - ORIGIN.z
			local horizontalDistance = math.sqrt(dx * dx + dz * dz)
			local horizontalSpeed = V * math.sqrt(dir.x ^ 2 + dir.z ^ 2)
			local time = horizontalDistance / horizontalSpeed
			return ORIGIN.y + V * dir.y * time - G * time * time / 2
		end

		t.test(
			"닿을 수 있는 목표(같은 높이·높은 곳·낮은 곳)에서 그 방향으로 쏘면 목표 높이에 닿는다",
			function()
				for _, target in
					{
						{ x = 400, y = 5, z = 0 },
						{ x = 0, y = 5, z = -600 },
						{ x = 300, y = 80, z = 300 },
						{ x = -500, y = -40, z = 200 },
						{ x = 20, y = 5, z = 0 },
					}
				do
					local dir, reachable = Projectile.launchDirection(V, G, ORIGIN, target)
					expect(reachable).toBe(true)
					expect(unit(dir)).toBe(true)
					expect(near(heightAtTarget(dir, target), target.y, 1e-6)).toBe(true)
				end
			end
		)

		t.test(
			"낮은 곡선을 고른다: 같은 높이의 목표는 45° 보다 낮은 고각이고 방위는 목표 쪽이다",
			function()
				local dir = Projectile.launchDirection(V, G, ORIGIN, { x = 0, y = 5, z = -500 })
				local pitch = math.deg(math.asin(dir.y))
				expect(pitch > 0 and pitch < 45).toBe(true)
				expect(dir.z < 0).toBe(true)
				expect(near(dir.x, 0, 1e-12)).toBe(true)
				-- 목표가 멀수록 고각이 커진다
				local farDir = Projectile.launchDirection(V, G, ORIGIN, { x = 0, y = 5, z = -1500 })
				expect(math.asin(farDir.y) > math.asin(dir.y)).toBe(true)
			end
		)

		t.test(
			"닿지 못하는 목표는 목표 방위 쪽 45° 고각과 reachable = false 이다(단위 벡터)",
			function()
				local dir, reachable = Projectile.launchDirection(V, G, ORIGIN, { x = 0, y = 5, z = 50000 })
				expect(reachable).toBe(false)
				expect(unit(dir)).toBe(true)
				expect(near(math.deg(math.asin(dir.y)), 45, 1e-9)).toBe(true)
				expect(dir.z > 0).toBe(true)
				expect(near(dir.x, 0, 1e-12)).toBe(true)
			end
		)

		t.test("최대 사거리 경계: 판별식 0 이상이면 reachable, 바로 밖이면 아니다", function()
			local maxRange = V * V / G -- 같은 높이에서 45° 로 쏠 때의 최대 수평 거리
			local _, onEdge = Projectile.launchDirection(V, G, ORIGIN, { x = maxRange * 0.999, y = 5, z = 0 })
			expect(onEdge).toBe(true)
			local _, outside = Projectile.launchDirection(V, G, ORIGIN, { x = maxRange * 1.001, y = 5, z = 0 })
			expect(outside).toBe(false)
		end)

		t.test("중력 0 이하이면 목표로 곧장 향한다(reachable = true)", function()
			local dir, reachable = Projectile.launchDirection(V, 0, ORIGIN, { x = 30, y = 5 + 40, z = 0 })
			expect(reachable).toBe(true)
			expect(near(dir.x, 0.6, 1e-12) and near(dir.y, 0.8, 1e-12)).toBe(true)
			local negative = Projectile.launchDirection(V, -5, ORIGIN, { x = 0, y = 5, z = -10 })
			expect(near(negative.z, -1, 1e-12)).toBe(true)
		end)

		t.test(
			"수평 거리가 0 이면: 위에 있는 목표 = 위, 아래 = 아래, 같은 자리 = 위쪽 (0,1,0)",
			function()
				local up = Projectile.launchDirection(V, G, ORIGIN, { x = 0, y = 55, z = 0 })
				expect(up).toEqual({ x = 0, y = 1, z = 0 })
				local down = Projectile.launchDirection(V, G, ORIGIN, { x = 0, y = -50, z = 0 })
				expect(down).toEqual({ x = 0, y = -1, z = 0 })
				local same = Projectile.launchDirection(V, G, ORIGIN, ORIGIN)
				expect(same).toEqual({ x = 0, y = 1, z = 0 })
				local sameStraight = Projectile.launchDirection(V, 0, ORIGIN, ORIGIN)
				expect(sameStraight).toEqual({ x = 0, y = 1, z = 0 })
			end
		)

		t.test("비정상 입력(속도 0 이하·NaN·무한대·좌표 비유한)은 nil", function()
			local target = { x = 100, y = 5, z = 0 }
			expect(Projectile.launchDirection(0, G, ORIGIN, target)).toBeNil()
			expect(Projectile.launchDirection(-1, G, ORIGIN, target)).toBeNil()
			expect(Projectile.launchDirection(0 / 0, G, ORIGIN, target)).toBeNil()
			expect(Projectile.launchDirection(math.huge, G, ORIGIN, target)).toBeNil()
			expect(Projectile.launchDirection(V, 0 / 0, ORIGIN, target)).toBeNil()
			expect(Projectile.launchDirection(V, G, ORIGIN, { x = 0 / 0, y = 0, z = 0 })).toBeNil()
			expect(Projectile.launchDirection(V, G, { x = 0, y = math.huge, z = 0 }, target)).toBeNil()
		end)

		t.test(
			"실제 전차 포 설정으로 800 studs 앞 목표를 맞춘다(중력이 있는 무기의 고각 보정)",
			function()
				local p = VehicleWeapons.VWpn_TankCannon_T1.Projectile
				local target = { x = 0, y = 5, z = -(p.MaxRange - 100) }
				local dir, reachable = Projectile.launchDirection(p.Speed, p.Gravity, ORIGIN, target)
				expect(reachable).toBe(true)
				local time = (p.MaxRange - 100) / (p.Speed * math.sqrt(dir.x ^ 2 + dir.z ^ 2))
				expect(near(ORIGIN.y + p.Speed * dir.y * time - p.Gravity * time * time / 2, 5, 1e-6)).toBe(true)
			end
		)
	end)

	t.describe("explosionVisual: 폭발 구 크기·투명도", function()
		local V = { Lifetime = 0.5, StartScale = 0.2, Transparency = 0.35 }

		t.test("age 0 에서 (StartScale, Transparency), 끝으로 갈수록 (1, 1) 로 선형이다", function()
			local scale, transparency = Projectile.explosionVisual(V, 0)
			expect(near(scale, 0.2) and near(transparency, 0.35)).toBe(true)
			scale, transparency = Projectile.explosionVisual(V, 0.25)
			expect(near(scale, 0.6) and near(transparency, 0.675)).toBe(true)
			scale, transparency = Projectile.explosionVisual(V, 0.5 - 1e-9)
			expect(near(scale, 1, 1e-6) and near(transparency, 1, 1e-6)).toBe(true)
		end)

		t.test("age 가 [0, Lifetime) 밖이면 nil(Lifetime 은 포함하지 않는다)", function()
			for _, age in { -0.001, 0.5, 0.6, 0 / 0, math.huge } do
				local scale, transparency = Projectile.explosionVisual(V, age)
				expect(scale).toBeNil()
				expect(transparency).toBeNil()
			end
			expect(Projectile.explosionVisual({ Lifetime = 0, StartScale = 0.2, Transparency = 0.3 }, 0)).toBeNil()
		end)
	end)
end
