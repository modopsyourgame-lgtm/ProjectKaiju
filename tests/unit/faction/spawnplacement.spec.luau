--!nonstrict
-- SpawnPlacement(스폰 위치) 스펙. 난수는 값(u, v)으로 넣어서 결정적으로 검사한다. 계약: docs/stages/stage-1.md §3.5
return function(t)
	local SpawnPlacement = t.load("shared/Logic/SpawnPlacement")
	local Rng = t.load("shared/Util/Rng")
	local SpawnConfig = t.load("shared/Config/Spawn")
	local SpawnAssets = t.load("shared/Assets/Spawn")
	local Factions = t.load("shared/Data/Factions")

	local NAN = 0 / 0
	local EPSILON = 1e-9

	-- 오프셋의 길이(중심에서 떨어진 거리)
	local function distance(dx, dz)
		return math.sqrt(dx * dx + dz * dz)
	end

	t.describe("SpawnPlacement.scatter", function()
		t.test("radius 0 이면 중심", function()
			local dx, dz = SpawnPlacement.scatter(0, 0.7, 0.3)
			t.expect(dx).toBe(0)
			t.expect(dz).toBe(0)
			-- u, v 가 무엇이어도 같다
			for _, u in { 0, 0.5, 0.999, 1 } do
				for _, v in { 0, 0.25, 0.9 } do
					local x, z = SpawnPlacement.scatter(0, u, v)
					t.expect(x).toBe(0)
					t.expect(z).toBe(0)
				end
			end
		end)

		t.test("radius 가 음수이거나 숫자가 아니면 중심(안전한 기본값)", function()
			for _, radius in { -5, -1e-9, NAN, math.huge, -math.huge } do
				local dx, dz = SpawnPlacement.scatter(radius, 0.7, 0.3)
				t.expect(dx).toBe(0)
				t.expect(dz).toBe(0)
			end
		end)

		t.test("u=0 은 중심, 오프셋은 항상 반경 이내", function()
			for _, v in { 0, 0.1, 0.25, 0.5, 0.9, 0.999 } do
				local dx, dz = SpawnPlacement.scatter(20, 0, v)
				t.expect(dx).toBe(0)
				t.expect(dz).toBe(0)
			end
			-- u, v 를 0 에서 1 까지 훑어도(1 포함) 반경을 넘지 않는다
			for i = 0, 100 do
				for j = 0, 100 do
					local dx, dz = SpawnPlacement.scatter(20, i / 100, j / 100)
					t.expect(distance(dx, dz)).toBeLessThanOrEqual(20 + EPSILON)
				end
			end
		end)

		t.test("u 가 1 에 가까워지면 경계에 닿는다(u=1 이면 거리 = 반경)", function()
			for _, v in { 0, 0.13, 0.5, 0.77 } do
				local dx, dz = SpawnPlacement.scatter(20, 1, v)
				t.expect(distance(dx, dz)).toBeNear(20, EPSILON)
			end
			local dx, dz = SpawnPlacement.scatter(20, 0.999999, 0.3)
			t.expect(distance(dx, dz)).toBeGreaterThan(19.99)
		end)

		t.test("거리는 radius * sqrt(u): u=0.25 이면 반경의 절반", function()
			local dx, dz = SpawnPlacement.scatter(20, 0.25, 0)
			t.expect(dx).toBeNear(10, EPSILON)
			t.expect(dz).toBeNear(0, EPSILON)
			for _, u in { 0.01, 0.09, 0.36, 0.64 } do
				local x, z = SpawnPlacement.scatter(30, u, 0.37)
				t.expect(distance(x, z)).toBeNear(30 * math.sqrt(u), EPSILON)
			end
		end)

		t.test("방향은 2π·v: v=0 은 +x, 0.25 는 +z, 0.5 는 -x, 0.75 는 -z", function()
			local cases = {
				{ v = 0, x = 10, z = 0 },
				{ v = 0.25, x = 0, z = 10 },
				{ v = 0.5, x = -10, z = 0 },
				{ v = 0.75, x = 0, z = -10 },
			}
			for _, case in cases do
				local dx, dz = SpawnPlacement.scatter(10, 1, case.v)
				t.expect(dx).toBeNear(case.x, EPSILON)
				t.expect(dz).toBeNear(case.z, EPSILON)
			end
		end)

		t.test("u 가 [0, 1] 밖이어도 반경을 넘지 않는다(범위로 제한, NaN 은 중심)", function()
			local underX, underZ = SpawnPlacement.scatter(20, -1, 0.3)
			t.expect(underX).toBe(0)
			t.expect(underZ).toBe(0)
			local negInfX, negInfZ = SpawnPlacement.scatter(20, -math.huge, 0.3)
			t.expect(negInfX).toBe(0)
			t.expect(negInfZ).toBe(0)
			local nanX, nanZ = SpawnPlacement.scatter(20, NAN, 0.3)
			t.expect(nanX).toBe(0)
			t.expect(nanZ).toBe(0)
			for _, u in { 1.5, 2, 1e9, math.huge } do
				local dx, dz = SpawnPlacement.scatter(20, u, 0.3)
				t.expect(distance(dx, dz)).toBeNear(20, EPSILON)
			end
		end)

		t.test("v 가 NaN/무한대이면 0 으로 본다(오프셋이 NaN 이 되지 않는다)", function()
			for _, v in { NAN, math.huge, -math.huge } do
				local dx, dz = SpawnPlacement.scatter(20, 0.25, v)
				t.expect(dx).toBeNear(10, EPSILON)
				t.expect(dz).toBeNear(0, EPSILON)
			end
		end)

		t.test("같은 입력은 같은 결과(결정적)", function()
			local ax, az = SpawnPlacement.scatter(20, 0.42, 0.17)
			local bx, bz = SpawnPlacement.scatter(20, 0.42, 0.17)
			t.expect(ax).toBe(bx)
			t.expect(az).toBe(bz)
		end)

		t.test("원판 안에서 균일하게 분포한다(반경 절반 안에 1/4, 사분면마다 1/4)", function()
			-- 반경을 u 에 비례시키면 중심에 몰려서 반경 절반 안에 1/2 이 들어온다. sqrt 를 쓰면 넓이 비례라서 1/4 이다.
			local rng = Rng.new(2024)
			local total = 20000
			local radius = 20
			local inner = 0
			local quadrants = { 0, 0, 0, 0 }
			for _ = 1, total do
				local dx, dz = SpawnPlacement.scatter(radius, rng:float(), rng:float())
				if distance(dx, dz) <= radius / 2 then
					inner += 1
				end
				local quadrant = (dx >= 0 and 1 or 0) + (dz >= 0 and 2 or 0) + 1
				quadrants[quadrant] += 1
			end
			t.expect(inner / total).toBeNear(0.25, 0.02)
			for _, count in quadrants do
				t.expect(count / total).toBeNear(0.25, 0.02)
			end
		end)
	end)

	t.describe("SpawnPlacement.padSpawnPosition", function()
		local CENTER = { x = -100, y = 10, z = 0 }

		t.test("y = 패드 중심 + 높이/2 + 오프셋", function()
			-- 패드 중심 y 10, 두께 2 → 윗면 11, 오프셋 5 → 16. u, v 와 무관하다.
			for _, u in { 0, 0.3, 0.999 } do
				local position = SpawnPlacement.padSpawnPosition(CENTER, 2, 5, 20, u, 0.4)
				t.expect(position.y).toBe(16)
			end
			local other = SpawnPlacement.padSpawnPosition({ x = 1, y = -3, z = 2 }, 4, 0.5, 20, 0.5, 0.5)
			t.expect(other.y).toBeNear(-0.5, EPSILON)
		end)

		t.test("x/z = 패드 중심 + 흩어짐", function()
			-- u=0.25, v=0, 반경 20 → 오프셋 (10, 0)
			local east = SpawnPlacement.padSpawnPosition(CENTER, 2, 5, 20, 0.25, 0)
			t.expect(east.x).toBeNear(-90, EPSILON)
			t.expect(east.z).toBeNear(0, EPSILON)
			-- v=0.25 → 오프셋 (0, 10)
			local south = SpawnPlacement.padSpawnPosition({ x = 5, y = 0, z = 7 }, 2, 5, 20, 0.25, 0.25)
			t.expect(south.x).toBeNear(5, EPSILON)
			t.expect(south.z).toBeNear(17, EPSILON)
		end)

		t.test("흩어짐 값은 scatter 와 같다", function()
			local dx, dz = SpawnPlacement.scatter(20, 0.61, 0.28)
			local position = SpawnPlacement.padSpawnPosition(CENTER, 2, 5, 20, 0.61, 0.28)
			t.expect(position.x).toBeNear(CENTER.x + dx, EPSILON)
			t.expect(position.z).toBeNear(CENTER.z + dz, EPSILON)
		end)

		t.test("radius 0 이면 패드 중심 바로 위", function()
			local position = SpawnPlacement.padSpawnPosition(CENTER, 2, 5, 0, 0.9, 0.9)
			t.expect(position).toEqual({ x = -100, y = 16, z = 0 })
		end)

		t.test("패드 중심에서 수평 거리는 항상 반경 이내", function()
			for i = 0, 20 do
				for j = 0, 20 do
					local position = SpawnPlacement.padSpawnPosition(CENTER, 2, 5, 20, i / 20, j / 20)
					t.expect(distance(position.x - CENTER.x, position.z - CENTER.z)).toBeLessThanOrEqual(20 + EPSILON)
				end
			end
		end)

		t.test("같은 입력은 같은 결과이고, 매번 새 테이블이다", function()
			local a = SpawnPlacement.padSpawnPosition(CENTER, 2, 5, 20, 0.42, 0.17)
			local b = SpawnPlacement.padSpawnPosition(CENTER, 2, 5, 20, 0.42, 0.17)
			t.expect(a).toEqual(b)
			t.expect(rawequal(a, b)).toBe(false)
			t.expect(rawequal(a, CENTER)).toBe(false)
		end)

		t.test("입력 테이블을 바꾸지 않는다(freeze 한 padCenter 허용)", function()
			local frozen = table.freeze({ x = -100, y = 10, z = 0 })
			SpawnPlacement.padSpawnPosition(frozen, 2, 5, 20, 0.5, 0.5)
			t.expect(frozen).toEqual({ x = -100, y = 10, z = 0 })
		end)

		t.test("결과는 { x, y, z } 숫자 세 개뿐이다", function()
			local position = SpawnPlacement.padSpawnPosition(CENTER, 2, 5, 20, 0.5, 0.5)
			local count = 0
			for key, value in position do
				t.expect(key == "x" or key == "y" or key == "z").toBe(true)
				t.expect(type(value)).toBe("number")
				count += 1
			end
			t.expect(count).toBe(3)
		end)

		t.test("radius/u/v 가 비정상이어도 NaN 좌표를 만들지 않는다(중심 위로 스폰)", function()
			local position = SpawnPlacement.padSpawnPosition(CENTER, 2, 5, NAN, NAN, NAN)
			t.expect(position).toEqual({ x = -100, y = 16, z = 0 })
			local negative = SpawnPlacement.padSpawnPosition(CENTER, 2, 5, -20, 0.5, 0.5)
			t.expect(negative).toEqual({ x = -100, y = 16, z = 0 })
		end)

		t.test(
			"잘못된 padCenter 는 오류(Config 의 배열 {x, y, z} 는 변환해서 넘겨야 한다)",
			function()
				local function call(center)
					return function()
						SpawnPlacement.padSpawnPosition(center, 2, 5, 20, 0.5, 0.5)
					end
				end
				t.expect(call({ -100, 10, 0 })).toThrow("padCenter.x")
				t.expect(call({ x = 1, z = 3 })).toThrow("padCenter.y")
				t.expect(call({ x = 1, y = 2, z = NAN })).toThrow("padCenter.z")
				t.expect(call({ x = math.huge, y = 2, z = 3 })).toThrow("padCenter.x")
				t.expect(call({ x = "1", y = 2, z = 3 })).toThrow("padCenter.x")
				t.expect(call(nil)).toThrow("padCenter")
				t.expect(call(5)).toThrow("padCenter")
			end
		)

		t.test("잘못된 padHeight / heightOffset 은 오류", function()
			t.expect(function()
				SpawnPlacement.padSpawnPosition(CENTER, NAN, 5, 20, 0.5, 0.5)
			end).toThrow("padHeight")
			t.expect(function()
				SpawnPlacement.padSpawnPosition(CENTER, 2, nil, 20, 0.5, 0.5)
			end).toThrow("heightOffset")
			t.expect(function()
				SpawnPlacement.padSpawnPosition(CENTER, 2, math.huge, 20, 0.5, 0.5)
			end).toThrow("heightOffset")
		end)
	end)

	t.describe("실제 Config 로 계산한 임시 패드 스폰 위치", function()
		-- Config.Spawn.Pads 는 배열 { x, y, z } 이고 SpawnService 가 { x, y, z } 테이블로 바꿔서 넘긴다.
		local function padCenter(faction)
			local pad = SpawnConfig.Pads[faction]
			return { x = pad[1], y = pad[2], z = pad[3] }
		end

		t.test(
			"모든 진영에서 패드 윗면 위 지정 높이에, 패드 크기 안쪽에 스폰한다",
			function()
				for _, faction in Factions.List do
					local center = padCenter(faction)
					local size = SpawnAssets[Factions.Info[faction].SpawnPadAssetId].Size -- {x, y, z} studs
					for i = 0, 10 do
						for j = 0, 10 do
							local position = SpawnPlacement.padSpawnPosition(
								center,
								size[2],
								SpawnConfig.SpawnHeightOffset,
								SpawnConfig.ScatterRadius,
								i / 10,
								j / 10
							)
							t.expect(position.y)
								.toBeNear(center.y + size[2] / 2 + SpawnConfig.SpawnHeightOffset, EPSILON)
							-- 패드 밖에서 스폰하면 바닥이 없어서 떨어진다
							t.expect(math.abs(position.x - center.x)).toBeLessThanOrEqual(size[1] / 2)
							t.expect(math.abs(position.z - center.z)).toBeLessThanOrEqual(size[3] / 2)
						end
					end
				end
			end
		)

		t.test("스폰 높이는 패드 윗면보다 위다(바닥에 끼지 않는다)", function()
			for _, faction in Factions.List do
				local center = padCenter(faction)
				local size = SpawnAssets[Factions.Info[faction].SpawnPadAssetId].Size
				local position =
					SpawnPlacement.padSpawnPosition(center, size[2], SpawnConfig.SpawnHeightOffset, 0, 0, 0)
				t.expect(position.y).toBeGreaterThan(center.y + size[2] / 2)
			end
		end)
	end)
end
