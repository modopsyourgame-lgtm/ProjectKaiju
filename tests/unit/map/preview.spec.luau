--!nonstrict
-- 3a단계 plan: PNG 미리보기 래스터(tools/map/lib/Preview). 계약: docs/stages/stage-3a.md §3.11.
-- 손으로 만든 작은 계획(40x40 픽셀)으로 그리는 순서·좌표 방향·범례를 확인하고, 실제 계획으로 사양 위치의 색을 확인한다.
local Preview = require("../../../tools/map/lib/Preview")
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local MapPlan = t.load("shared/Logic/MapPlan")
	local expect = t.expect
	local cfg = TestConfig.default()
	local colors = cfg.Preview.Colors

	-- 스펙 파일 사이에서 같은 계획을 다시 만들지 않도록 한 번만 만든다(테스트 러너가 한 프로세스에서 모든 스펙을 돌린다)
	-- selene: allow(global_usage)
	local function cached(name, make)
		local store = _G.__ProjectKaijuMapPlanSpecCache
		if store == nil then
			store = {}
			_G.__ProjectKaijuMapPlanSpecCache = store
		end
		if store[name] == nil then
			store[name] = make()
		end
		return store[name]
	end

	-- Config 모듈은 require 캐시를 공유하므로, 값을 바꾸는 시험은 항상 깊은 복사본으로 한다
	local function copyOf(value)
		if type(value) ~= "table" then
			return value
		end
		local copy = {}
		for k, v in value do
			copy[k] = copyOf(v)
		end
		return copy
	end

	local function pixel(image, px, py)
		local offset = (py * image.Width + px) * 3
		return {
			buffer.readu8(image.Pixels, offset),
			buffer.readu8(image.Pixels, offset + 1),
			buffer.readu8(image.Pixels, offset + 2),
		}
	end

	-- 월드 좌표의 픽셀 색(미리보기 좌표 공식: px = (x + Size/2) / StudsPerPixel)
	local function worldPixel(image, plan, x, z)
		local scale = cfg.Preview.StudsPerPixel
		return pixel(image, math.floor((x + plan.Size / 2) / scale), math.floor((z + plan.Size / 2) / scale))
	end

	-- 한 채널씩 a 와 b 사이(양 끝 포함)인가
	local function between(color, a, b)
		for i = 1, 3 do
			if color[i] < math.min(a[i], b[i]) or color[i] > math.max(a[i], b[i]) then
				return false
			end
		end
		return true
	end

	-- 40x40 픽셀(Size 400, 1픽셀 = 10 studs) 미니 계획
	local function miniPlan()
		local cols = 20 -- 셀 20 studs
		local rows = {}
		for row = 0, cols - 1 do
			local bytes = {}
			for col = 0, cols - 1 do
				local class = 0
				if col >= 15 then
					class = 1 -- x >= 100 바다
				elseif col == 5 and row <= 9 then
					class = 2 -- x -100..-80, z -200..0 항행 가능 강
				elseif col == 6 and row >= 10 then
					class = 3 -- x -80..-60, z 0..200 항행 불가 강
				end
				bytes[col + 1] = class
			end
			rows[row + 1] = string.char(table.unpack(bytes))
		end
		return {
			Size = 400,
			Terrain = {
				Water = {
					OriginX = -200,
					OriginZ = -200,
					CellSize = 20,
					Cols = cols,
					Rows = cols,
					Class = table.concat(rows),
					Bed = string.rep("\0", cols * cols),
					BedStep = 0.5,
				},
			},
			Trees = { { x = -150, z = 100, h = 20, d = 4 }, { x = 150, z = 150, h = 20, d = 4 } },
			Zones = { { Id = "Z", City = "C", Rect = { x0 = -150, z0 = -150, x1 = 50, z1 = -50 } } },
			Buildings = { { Center = { x = 0, z = -100 }, Size = { w = 20, d = 20 }, Yaw = 0 } },
			Towns = { { Center = { x = -100, z = 50 }, Radius = 40 } },
			Roads = {
				Segments = { { A = { x = -190, z = 150 }, B = { x = -10, z = 150 }, Width = 20 } },
				Bridges = { { A = { x = -120, z = -100 }, B = { x = -60, z = -100 }, Width = 20 } },
			},
			Bases = {
				{
					Kind = "Air",
					Center = { x = 0, z = 150 },
					Yaw = 0,
					Footprint = { w = 100, d = 60 },
					Structures = { { Center = { x = 0, z = 150 }, Yaw = 0, Size = { w = 20, d = 10 } } },
					ShipSpawns = {},
				},
				{
					Kind = "Naval",
					Center = { x = 60, z = 100 },
					Yaw = 0,
					Footprint = { w = 40, d = 40 },
					Structures = {},
					ShipSpawns = { { Id = "s", Center = { x = 140, z = 100 }, Yaw = 0 } },
				},
				{
					Kind = "Ground",
					Center = { x = -150, z = -150 },
					Yaw = 0,
					Footprint = { w = 30, d = 30 },
					Structures = { { Center = { x = -150, z = -150 }, Yaw = 0, Size = { w = 10, d = 10 } } },
					ShipSpawns = {},
				},
			},
		}
	end

	t.describe("render: 작은 계획(40x40)", function()
		local plan = miniPlan()
		local image = Preview.render(plan, cfg)

		t.test(
			"1픽셀 = StudsPerPixel studs 라서 크기 400 → 40x40, 버퍼는 픽셀당 RGB 3바이트",
			function()
				expect(image.Width).toBe(40)
				expect(image.Height).toBe(40)
				expect(buffer.len(image.Pixels)).toBe(40 * 40 * 3)
			end
		)

		t.test(
			"바다·강(항행 가능/불가)·육지가 물 격자 클래스대로 칠해진다(동쪽이 오른쪽)",
			function()
				expect(pixel(image, 30, 0)).toEqual(colors.Sea)
				expect(pixel(image, 39, 39)).toEqual(colors.Sea)
				expect(pixel(image, 10, 2)).toEqual(colors.RiverNavigable)
				expect(pixel(image, 12, 25)).toEqual(colors.RiverNarrow)
				expect(pixel(image, 2, 20)).toEqual(colors.Land)
			end
		)

		t.test(
			"북쪽이 위: 북쪽(z 음수) 건물은 위쪽 행, 남쪽(z 양수) 도로는 아래쪽 행에 있다",
			function()
				expect(pixel(image, 19, 9)).toEqual(colors.Building) -- 건물 z -110..-90 → py 9~10
				expect(pixel(image, 19, 10)).toEqual(colors.Building)
				expect(pixel(image, 2, 34)).toEqual(colors.Road) -- 도로 z=150(폭 20) → py 34~35
				expect(pixel(image, 2, 35)).toEqual(colors.Road)
				expect(pixel(image, 2, 20)).toEqual(colors.Land)
			end
		)

		t.test("숲은 나무 둘레의 육지에만 칠하고 물 위에는 칠하지 않는다", function()
			expect(pixel(image, 5, 30)).toEqual(colors.Forest)
			expect(pixel(image, 35, 35)).toEqual(colors.Sea) -- 바다 위의 나무
		end)

		t.test(
			"도시 구역은 육지만 연하게(아래 색과 섞어) 채우고 강·건물은 그 위에 보인다",
			function()
				local zoned = pixel(image, 16, 6)
				expect(zoned).never.toEqual(colors.Land)
				expect(zoned).never.toEqual(colors.CityZone)
				expect(between(zoned, colors.Land, colors.CityZone)).toBe(true)
				expect(pixel(image, 10, 6)).toEqual(colors.RiverNavigable) -- 구역 안의 강은 덮지 않는다
			end
		)

		t.test("마을은 Town 색 중심점과 둘레 원이다", function()
			expect(pixel(image, 10, 25)).toEqual(colors.Town)
			expect(pixel(image, 18, 25)).never.toEqual(colors.Town)
		end)

		t.test("다리는 강 위의 도로 위에 Bridge 색으로 칠해진다", function()
			expect(pixel(image, 11, 9)).toEqual(colors.Bridge)
			expect(pixel(image, 11, 10)).toEqual(colors.Bridge)
		end)

		t.test(
			"기지: 종류별 색(구조물 진하게, 영역 연하게), 해군기지 함선 소환 지점 점",
			function()
				expect(pixel(image, 20, 35)).toEqual(colors.BaseAir) -- 구조물
				expect(pixel(image, 5, 5)).toEqual(colors.BaseGround)
				expect(pixel(image, 34, 30)).toEqual(colors.BaseNaval) -- 바다 위 함선 소환 점
				local area = pixel(image, 26, 30) -- 해군기지 영역(구조물 없음) 연한 채움
				expect(area).never.toEqual(colors.Land)
				expect(area).never.toEqual(colors.BaseNaval)
				expect(between(area, colors.Land, colors.BaseNaval)).toBe(true)
			end
		)

		t.test("입력을 고치지 않고 같은 계획은 같은 그림이다", function()
			local again = Preview.render(plan, cfg)
			expect(buffer.tostring(again.Pixels)).toBe(buffer.tostring(image.Pixels))
		end)
	end)

	t.describe("render: 설정 오류", function()
		t.test("StudsPerPixel 이 0 이하면 오류", function()
			local bad = copyOf(TestConfig.default())
			bad.Preview.StudsPerPixel = 0
			expect(function()
				Preview.render(miniPlan(), bad)
			end).toThrow("StudsPerPixel")
		end)

		t.test("색이 빠지면 어느 키인지 알려 준다", function()
			local bad = copyOf(TestConfig.default())
			bad.Preview.Colors.Sea = nil
			expect(function()
				Preview.render(miniPlan(), bad)
			end).toThrow("Colors.Sea")
			bad = copyOf(TestConfig.default())
			bad.Preview.Colors.Road = { 1, 2 }
			expect(function()
				Preview.legend(bad)
			end).toThrow("Colors.Road")
		end)

		t.test(
			"StudsPerPixel 을 바꾸면 그림 크기가 따라간다(경계: 20 → 20x20, 400 → 1x1)",
			function()
				local coarse = copyOf(TestConfig.default())
				coarse.Preview.StudsPerPixel = 20
				local image = Preview.render(miniPlan(), coarse)
				expect(image.Width).toBe(20)
				expect(buffer.len(image.Pixels)).toBe(20 * 20 * 3)
				coarse.Preview.StudsPerPixel = 400
				expect(Preview.render(miniPlan(), coarse).Width).toBe(1)
			end
		)
	end)

	t.describe("legend: 그리는 순서대로 색 이름·뜻", function()
		t.test("Config.Map.Preview.Colors 의 모든 색이 정확히 한 번씩 범례에 있다", function()
			local legend = Preview.legend(cfg)
			local seen = {}
			for _, entry in legend do
				expect(seen[entry.Key]).toBeNil()
				seen[entry.Key] = true
				expect(entry.Color).toEqual(colors[entry.Key])
				expect(#entry.Meaning).toBeGreaterThan(0)
			end
			for key in colors do
				expect(seen[key]).toBe(true)
			end
		end)

		t.test(
			"그리는 순서: 육지 → 숲 → 바다·강 → 도시 구역 → 건물 → 마을 → 도로 → 다리 → 기지",
			function()
				local order = {}
				for _, entry in Preview.legend(cfg) do
					table.insert(order, entry.Key)
				end
				expect(order[1]).toBe("Land")
				expect(order[2]).toBe("Forest")
				expect(table.find(order, "Sea") < table.find(order, "CityZone")).toBe(true)
				expect(table.find(order, "CityZone") < table.find(order, "Building")).toBe(true)
				expect(table.find(order, "Building") < table.find(order, "Town")).toBe(true)
				expect(table.find(order, "Town") < table.find(order, "Road")).toBe(true)
				expect(table.find(order, "Road") < table.find(order, "Bridge")).toBe(true)
				expect(table.find(order, "Bridge") < table.find(order, "BaseGround")).toBe(true)
			end
		)

		t.test("돌려준 색을 고쳐도 Config 는 바뀌지 않는다(복사본)", function()
			local legend = Preview.legend(cfg)
			legend[1].Color[1] = 0
			expect(cfg.Preview.Colors.Land[1]).toBe(196)
		end)
	end)

	t.describe("render: 실제 계획(기본 설정)에서 사양 위치의 색", function()
		local function getPlan()
			return cached("full", function()
				local startedAt = os.clock()
				local plan = MapPlan.build(cfg, { Kit = Kit })
				return { Plan = plan, Seconds = os.clock() - startedAt }
			end).Plan
		end

		t.test(
			"1000x1000, 바다는 동쪽(x ≥ 0.80)과 남쪽(z ≥ 0.88), 내해(만)는 가운데 아래, 섬 3개는 육지로 남는다",
			function()
				local plan = getPlan()
				local image = Preview.render(plan, cfg)
				expect(image.Width).toBe(1000)
				expect(image.Height).toBe(1000)
				-- 동쪽 바다: 해안선은 x 0.80(3000)에서 육지 쪽으로만 흔들리므로 x=3050 은 어느 z 에서도 바다, 해안 안쪽 x=2800 은 육지
				expect(worldPixel(image, plan, 3050, 0)).toEqual(colors.Sea)
				expect(worldPixel(image, plan, 3050, -4500)).toEqual(colors.Sea)
				expect(worldPixel(image, plan, 4600, -4000)).toEqual(colors.Sea)
				expect(pixel(image, 999, 0)).toEqual(colors.Sea)
				expect(worldPixel(image, plan, 2800, 0)).never.toEqual(colors.Sea)
				-- 남쪽 바다: z ≥ 0.88(3800)은 어느 x 에서도 바다, 해안 안쪽 z=3500 은 육지(만 밖)
				expect(worldPixel(image, plan, -3000, 3850)).toEqual(colors.Sea)
				expect(worldPixel(image, plan, -4800, 4900)).toEqual(colors.Sea)
				expect(worldPixel(image, plan, -3000, 3500)).never.toEqual(colors.Sea)
				-- 내해: 만 안쪽은 바다, 머리 북쪽·만 양옆은 육지
				expect(worldPixel(image, plan, 200, 2500)).toEqual(colors.Sea)
				expect(worldPixel(image, plan, 200, 300)).toEqual(colors.Sea)
				expect(worldPixel(image, plan, 200, -100)).never.toEqual(colors.Sea)
				expect(worldPixel(image, plan, -2000, 2500)).never.toEqual(colors.Sea)
				-- 섬 3개: 바다 한가운데의 육지
				expect(worldPixel(image, plan, 4000, -3000)).never.toEqual(colors.Sea) -- IslandNE (0.90, 0.20)
				expect(worldPixel(image, plan, 4200, 1200)).never.toEqual(colors.Sea) -- IslandE (0.92, 0.62)
				expect(worldPixel(image, plan, 3500, 4500)).never.toEqual(colors.Sea) -- IslandSE (0.85, 0.95)
				expect(worldPixel(image, plan, 4000, -2500)).toEqual(colors.Sea) -- 섬 바로 밖은 바다
			end
		)

		t.test(
			"물길: 큰 강 하류·호수·운하는 항행 가능(진한 파랑), 두 지류는 항행 불가(연한 파랑)",
			function()
				local plan = getPlan()
				local image = Preview.render(plan, cfg)
				expect(worldPixel(image, plan, 2500, -1900)).toEqual(colors.RiverNavigable) -- 큰 강 하류(폭 ≈ 570)
				expect(worldPixel(image, plan, -500, -2000)).toEqual(colors.RiverNavigable) -- 큰 강 (0.45, 0.30)
				expect(worldPixel(image, plan, -2800, -2500)).toEqual(colors.RiverNavigable) -- 북서 호수 중심
				expect(worldPixel(image, plan, -2000, 500)).toEqual(colors.RiverNavigable) -- 운하 (0.30, 0.55)
				expect(worldPixel(image, plan, -4200, -1600)).toEqual(colors.RiverNarrow) -- 서쪽 지류 (0.08, 0.34), 폭 40
				expect(worldPixel(image, plan, 800, -3000)).toEqual(colors.RiverNarrow) -- 북쪽 지류 (0.58, 0.20), 폭 50
			end
		)

		t.test("기지 5곳: 구조물 중심 픽셀이 종류별 기지 색이다", function()
			local plan = getPlan()
			local image = Preview.render(plan, cfg)
			local colorOf = { Ground = colors.BaseGround, Air = colors.BaseAir, Naval = colors.BaseNaval }
			expect(#plan.Bases).toBe(5)
			for _, base in plan.Bases do
				local first = base.Structures[1]
				expect(worldPixel(image, plan, first.Center.x, first.Center.z)).toEqual(colorOf[base.Kind])
			end
		end)

		t.test(
			"도시 구역 6곳의 가운데 근처에 건물·도로 색이 있고(점이 찍힘) 같은 계획은 같은 그림이다",
			function()
				local plan = getPlan()
				local image = Preview.render(plan, cfg)
				for _, zone in plan.Zones do
					local seenBuilding, seenRoad = false, false
					local cx, cz = (zone.Rect.x0 + zone.Rect.x1) / 2, (zone.Rect.z0 + zone.Rect.z1) / 2
					for dz = -300, 300, 10 do
						for dx = -300, 300, 10 do
							local color = worldPixel(image, plan, cx + dx, cz + dz)
							seenBuilding = seenBuilding
								or (
									color[1] == colors.Building[1]
									and color[2] == colors.Building[2]
									and color[3] == colors.Building[3]
								)
							seenRoad = seenRoad
								or (
									color[1] == colors.Road[1]
									and color[2] == colors.Road[2]
									and color[3] == colors.Road[3]
								)
						end
					end
					expect(seenBuilding).toBe(true)
					expect(seenRoad).toBe(true)
				end
				expect(buffer.tostring(Preview.render(plan, cfg).Pixels)).toBe(buffer.tostring(image.Pixels))
			end
		)
	end)
end
