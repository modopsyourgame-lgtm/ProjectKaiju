--!nonstrict
-- 교각 배치 순수 시험(D-380): Logic/BridgePiers.build. 합성 물 격자(직사각형 구간) 위에 다리를 놓고 규칙을 하나씩 확인한다. 순수 모듈이라 t.load 로 읽는다.
--
-- 규칙(모듈 머리말과 같다):
--   · 항행 가능한 물(클래스 2)을 건너는 다리마다, 다리 직선이 항행 가능한 물 위를 지나는 구간 [s0, s1](다리 A 끝에서 잰 거리, 5 studs 간격 표본)의 한가운데에
--     폭 channelWidth = Ships.MaxWidth + Piers.ChannelMargin 의 항행 통로를 비운다. 교각은 통로 바깥(양쪽 강가 쪽)에만 서고 Spacing 간격이다.
--   · 첫 교각은 물가에서 EdgeInset 떨어진 곳(왼쪽 s0 + EdgeInset, 오른쪽 s1 - EdgeInset)이고, 교각의 다리 방향 반두께(Thickness / 2)까지 통로 밖이어야 한다.
--   · 항행 불가(클래스 3) 개울 다리는 교각이 없다. 물 구간이 통로 + 양쪽 첫 교각 자리보다 좁으면 교각이 없다. 단면(프로필)이 없거나 길이 0 인 다리도 없다.
--   · 교각 레코드 = { Id "<다리Id>-P<2자리>"(A 끝에서 센 번호), BridgeId, x, z(소수 2자리), Yaw(다리 방향), Width, Thickness, Bottom = -(그 자리 물 바닥 깊이), Top = 단면 높이 보간 }.
--   · 결과는 Id 오름차순이고 결정적이다(다리 입력 순서·호출 횟수와 무관). 다리가 가로(x 축)·비스듬해도 같은 규칙이다.
-- 합성 세계(아래 "물"): 직사각형 목록. classAt = 목록에서 처음 들어맞는 사각형의 클래스(없으면 1 = 육지), bedDepthAt = 그 사각형의 바닥 깊이 함수.
return function(t)
	local BridgePiers = t.load("shared/Logic/BridgePiers")
	local expect = t.expect

	local function deepCopy(value)
		if type(value) ~= "table" then
			return value
		end
		local copy = {}
		for k, v in value do
			copy[k] = deepCopy(v)
		end
		return copy
	end

	local function newConfig()
		return {
			Ships = { MaxWidth = 60 },
			Piers = { Width = 14, Thickness = 8, Spacing = 60, EdgeInset = 25, ChannelMargin = 40 },
		}
	end

	-- 물: { { x0, x1, z0, z1, Class, Depth(x, z) } }. 처음 들어맞는 사각형이 이긴다(경계 포함).
	local function classAt(water, x, z)
		for _, rect in water do
			if x >= rect.x0 and x <= rect.x1 and z >= rect.z0 and z <= rect.z1 then
				return rect.Class
			end
		end
		return 1
	end
	local function bedDepthAt(water, x, z)
		for _, rect in water do
			if x >= rect.x0 and x <= rect.x1 and z >= rect.z0 and z <= rect.z1 then
				return rect.Depth(x, z)
			end
		end
		return 0
	end
	-- 깊이 = 10 + |z| / 10 (가운데가 깊다: 같은 z 의 교각은 같은 깊이). 가로(x 축) 강은 |x| 로.
	local function depthByZ(_x, z)
		return 10 + math.abs(z) / 10
	end
	local function depthByX(x, _z)
		return 10 + math.abs(x) / 10
	end

	local BIG = 100000
	-- 세로 강(z 축을 따라 [-150, 150] 사이, 모든 x): 폭 300 짜리 항행 강
	local function riverAlongX(halfWidth, class)
		return { { x0 = -BIG, x1 = BIG, z0 = -halfWidth, z1 = halfWidth, Class = class or 2, Depth = depthByZ } }
	end
	-- 세로(남북) 강: x ∈ [-half, half]
	local function riverAlongZ(halfWidth, class)
		return { { x0 = -halfWidth, x1 = halfWidth, z0 = -BIG, z1 = BIG, Class = class or 2, Depth = depthByX } }
	end

	-- 단면 정점 { x, z, y }: 다리 양 끝 10, 가운데 구간(±100) 30(오르막·평평·내리막). 세로(z 축) 다리용
	local function profileAlongZ(x)
		return {
			{ x = x, z = -300, y = 10 },
			{ x = x, z = -100, y = 30 },
			{ x = x, z = 100, y = 30 },
			{ x = x, z = 300, y = 10 },
		}
	end
	local function profileAlongX(z)
		return {
			{ x = -300, z = z, y = 10 },
			{ x = -100, z = z, y = 30 },
			{ x = 100, z = z, y = 30 },
			{ x = 300, z = z, y = 10 },
		}
	end

	local function southBridge(id)
		return { Id = id or "BR001", A = { x = 0, z = -300 }, B = { x = 0, z = 300 }, Width = 20, Length = 600 }
	end
	local function eastBridge(id)
		return { Id = id or "BR001", A = { x = -300, z = 0 }, B = { x = 300, z = 0 }, Width = 20, Length = 600 }
	end

	local function run(cfg, bridges, profiles, water)
		return BridgePiers.build(cfg or newConfig(), bridges, profiles, water, classAt, bedDepthAt)
	end

	-- 가장 흔한 장면: 폭 300 짜리 항행 강을 가로지르는 남쪽 방향 다리(A (0, -300) → B (0, 300), 강 z ∈ [-150, 150])
	local function standard(cfg)
		return run(cfg, { southBridge() }, { BR001 = profileAlongZ(0) }, riverAlongX(150))
	end

	local function field(list, name)
		local values = {}
		for _, pier in list do
			table.insert(values, pier[name])
		end
		return values
	end

	t.describe("항행 통로와 교각 자리", function()
		t.test("channelWidth = Ships.MaxWidth + Piers.ChannelMargin", function()
			expect(BridgePiers.channelWidth(newConfig())).toBe(100)
			local cfg = newConfig()
			cfg.Ships.MaxWidth = 90
			cfg.Piers.ChannelMargin = 15
			expect(BridgePiers.channelWidth(cfg)).toBe(105)
		end)

		t.test(
			"폭 300 항행 강: 통로(가운데 100) 양쪽 바깥에만 서고, 물가에서 EdgeInset(25)만큼 안쪽부터 Spacing(60) 간격이다",
			function()
				-- 강 z ∈ [-150, 150] → s ∈ [150, 450], 중심 s = 300, 통로 s ∈ [250, 350] = z ∈ [-50, 50]
				-- 왼쪽: s = 175(= 150 + 25), 235(= 175 + 60)(반두께 4 → 239 ≤ 250 통과), 295 는 299 > 250 이라 없다. 오른쪽은 대칭: 425, 365
				local piers = standard()
				expect(field(piers, "z")).toEqual({ -125, -65, 65, 125 })
				expect(field(piers, "x")).toEqual({ 0, 0, 0, 0 })
			end
		)

		t.test(
			"통로 안(가운데 channelWidth 폭)에는 교각이 없고, 모든 교각은 통로에서 반두께 이상 떨어져 물 안에 있다",
			function()
				local cfg = newConfig()
				local channel = BridgePiers.channelWidth(cfg)
				local piers = standard(cfg)
				expect(#piers).toBeGreaterThan(0)
				local center = 0 -- 강의 한가운데 z
				for _, pier in piers do
					expect(math.abs(pier.z - center)).toBeGreaterThanOrEqual(channel / 2 + cfg.Piers.Thickness / 2)
					expect(math.abs(pier.z) <= 150).toBe(true) -- 물 위 구간 안
					expect(math.abs(pier.z - center) >= channel / 2).toBe(true) -- 교각 중심도 통로 폭 안에 없다
				end
			end
		)

		t.test("같은 쪽 교각은 Spacing 간격이고 첫 교각은 물가에서 EdgeInset 안쪽이다", function()
			-- 폭 1000 짜리 강(z ∈ [-500, 500]): 교각이 많아서 간격 규칙이 잘 보인다. 다리 A = z -600
			local bridge = { Id = "BR001", A = { x = 0, z = -600 }, B = { x = 0, z = 600 }, Width = 20, Length = 1200 }
			local profile = { { x = 0, z = -600, y = 10 }, { x = 0, z = 600, y = 10 } }
			local piers = run(nil, { bridge }, { BR001 = profile }, riverAlongX(500))
			local zs = field(piers, "z")
			expect(#zs).toBeGreaterThan(8)
			-- 왼쪽(남쪽 아님: z 가 작은 쪽) 첫 교각 = -500 + 25
			expect(zs[1]).toBe(-475)
			expect(zs[#zs]).toBe(475)
			local spacing = newConfig().Piers.Spacing
			local channelHalf = BridgePiers.channelWidth(newConfig()) / 2
			for i = 2, #zs do
				local same = (zs[i - 1] < 0) == (zs[i] < 0)
				if same then
					expect(zs[i] - zs[i - 1]).toBe(spacing)
				else
					-- 두 쪽 사이 간격은 통로 폭 이상이다
					expect(zs[i] - zs[i - 1]).toBeGreaterThanOrEqual(2 * channelHalf)
				end
			end
		end)

		t.test("강 한가운데는 대칭이다: 교각 좌표가 중심에 대해 거울상", function()
			local zs = field(standard(), "z")
			for i = 1, #zs do
				expect(zs[i]).toBe(-zs[#zs + 1 - i])
			end
		end)

		t.test(
			"물 구간이 비대칭(강이 다리 중심에서 치우침)이어도 통로는 물 구간의 가운데다",
			function()
				-- 강 z ∈ [-100, 200] → s ∈ [200, 500] 중심 s = 350(z = 50), 통로 z ∈ [0, 100]: 왼쪽 s = 225, 285 / 오른쪽 s = 475, 415
				local water = { { x0 = -BIG, x1 = BIG, z0 = -100, z1 = 200, Class = 2, Depth = depthByZ } }
				local piers = run(nil, { southBridge() }, { BR001 = profileAlongZ(0) }, water)
				expect(field(piers, "z")).toEqual({ -75, -15, 115, 175 })
			end
		)

		t.test("항행 불가(클래스 3) 개울 다리는 교각이 없다", function()
			local piers = run(nil, { southBridge() }, { BR001 = profileAlongZ(0) }, riverAlongX(150, 3))
			expect(piers).toEqual({})
			-- 개울이 아주 넓어도 클래스 3 이면 없다
			expect(run(nil, { southBridge() }, { BR001 = profileAlongZ(0) }, riverAlongX(280, 3))).toEqual({})
		end)

		t.test(
			"개울(3)과 항행 강(2)을 모두 건너는 다리는 항행 강만 본다(개울 쪽에는 교각이 없다)",
			function()
				local water = {
					{ x0 = -BIG, x1 = BIG, z0 = -250, z1 = -230, Class = 3, Depth = depthByZ },
					{ x0 = -BIG, x1 = BIG, z0 = -150, z1 = 150, Class = 2, Depth = depthByZ },
				}
				local piers = run(nil, { southBridge() }, { BR001 = profileAlongZ(0) }, water)
				expect(field(piers, "z")).toEqual({ -125, -65, 65, 125 })
			end
		)

		t.test("물이 통로(+ 양쪽 첫 교각 자리)보다 좁으면 교각이 없다", function()
			-- 폭 80 (z ∈ [-40, 40]) 도 150(z ∈ [-75, 75]) 도 통로 100 + 양쪽 EdgeInset·반두께를 못 채운다
			for _, half in { 40, 75 } do
				expect(run(nil, { southBridge() }, { BR001 = profileAlongZ(0) }, riverAlongX(half))).toEqual({})
			end
			-- 폭 160(z ∈ [-80, 80])이면 양쪽에 하나씩: s ∈ [220, 380], 왼쪽 245, 오른쪽 355
			local piers = run(nil, { southBridge() }, { BR001 = profileAlongZ(0) }, riverAlongX(80))
			expect(field(piers, "z")).toEqual({ -55, 55 })
		end)

		t.test("물에 닿지 않는 다리는 교각이 없고, 물 표본이 하나뿐이어도 없다", function()
			expect(run(nil, { southBridge() }, { BR001 = profileAlongZ(0) }, {})).toEqual({})
			-- 항행 물 띠 두께가 표본 간격보다 얇아 표본 하나만 걸린다(s0 == s1): 구간 길이 0
			local thin = { { x0 = -BIG, x1 = BIG, z0 = 0, z1 = 1, Class = 2, Depth = depthByZ } }
			expect(run(nil, { southBridge() }, { BR001 = profileAlongZ(0) }, thin)).toEqual({})
		end)

		t.test(
			"단면(프로필)이 없는 다리, 길이 0 인 다리는 교각이 없다(오류도 없다)",
			function()
				expect(run(nil, { southBridge() }, {}, riverAlongX(150))).toEqual({})
				local zero = { Id = "BR001", A = { x = 5, z = 5 }, B = { x = 5, z = 5 }, Width = 20, Length = 0 }
				expect(run(nil, { zero }, { BR001 = profileAlongZ(5) }, riverAlongX(150))).toEqual({})
				expect(run(nil, {}, {}, riverAlongX(150))).toEqual({})
			end
		)
	end)

	t.describe("교각 레코드", function()
		local piers = standard()

		t.test(
			"Id = <다리Id>-P<2자리 번호>(A 끝에서 센다)이고 BridgeId·Width·Thickness 가 담긴다",
			function()
				expect(field(piers, "Id")).toEqual({ "BR001-P01", "BR001-P02", "BR001-P03", "BR001-P04" })
				local cfg = newConfig()
				for _, pier in piers do
					expect(pier.BridgeId).toBe("BR001")
					expect(pier.Width).toBe(cfg.Piers.Width)
					expect(pier.Thickness).toBe(cfg.Piers.Thickness)
				end
			end
		)

		t.test("번호는 두 자리로 채우고(P01 ~ P12) Id 순서가 곧 정렬 순서다", function()
			local bridge = { Id = "BR001", A = { x = 0, z = -900 }, B = { x = 0, z = 900 }, Width = 20, Length = 1800 }
			local profile = { { x = 0, z = -900, y = 10 }, { x = 0, z = 900, y = 10 } }
			local many = run(nil, { bridge }, { BR001 = profile }, riverAlongX(800))
			expect(#many).toBeGreaterThanOrEqual(10)
			for i, pier in many do
				expect(pier.Id).toBe(string.format("BR001-P%02d", i))
				if i > 1 then
					expect(many[i - 1].Id < pier.Id).toBe(true)
					expect(many[i - 1].z < pier.z).toBe(true) -- A(남쪽 방향 진행)에서 B 쪽으로 번호가 커진다
				end
			end
		end)

		t.test("Bottom = -(그 자리 물 바닥 깊이), 깊은 곳일수록 더 음수다", function()
			-- 깊이 = 10 + |z| / 10: z = ±125 → 22.5, z = ±65 → 16.5
			expect(field(piers, "Bottom")).toEqual({ -22.5, -16.5, -16.5, -22.5 })
			for _, pier in piers do
				expect(pier.Bottom < 0).toBe(true)
			end
		end)

		t.test("Top = 그 자리 단면 높이(정점 사이 선형 보간): 오르막·평평·내리막", function()
			-- 단면 z = -300 → 10, -100 → 30, 100 → 30, 300 → 10. z = -125: 10 + 20 × 175 / 200 = 27.5, z = ±65: 30, z = 125: 30 - 20 × 25 / 200 = 27.5
			expect(field(piers, "Top")).toEqual({ 27.5, 30, 30, 27.5 })
		end)

		t.test("Yaw = 다리 진행 방향(A → B)이다: 남쪽 180, 북쪽 0, 동쪽 270, 서쪽 90", function()
			local function yawOf(a, b, profile, water)
				local bridge = { Id = "BR001", A = a, B = b, Width = 20, Length = 600 }
				local list = run(nil, { bridge }, { BR001 = profile }, water)
				expect(#list).toBeGreaterThan(0)
				for _, pier in list do
					expect(pier.Yaw).toBe(list[1].Yaw)
				end
				return list[1].Yaw
			end
			local alongZ = riverAlongX(150)
			local alongX = riverAlongZ(150)
			expect(yawOf({ x = 0, z = -300 }, { x = 0, z = 300 }, profileAlongZ(0), alongZ)).toBe(180)
			expect(yawOf({ x = 0, z = 300 }, { x = 0, z = -300 }, profileAlongZ(0), alongZ)).toBe(0)
			expect(yawOf({ x = -300, z = 0 }, { x = 300, z = 0 }, profileAlongX(0), alongX)).toBe(270)
			expect(yawOf({ x = 300, z = 0 }, { x = -300, z = 0 }, profileAlongX(0), alongX)).toBe(90)
		end)

		t.test("좌표는 소수 2자리로 반올림되고 물 바닥 질의도 그 좌표로 한다", function()
			-- 다리가 x = 0.333 에 있다(소수 3자리): 교각 x 는 0.33 으로 반올림
			local bridge =
				{ Id = "BR001", A = { x = 0.333, z = -300 }, B = { x = 0.333, z = 300 }, Width = 20, Length = 600 }
			local list = run(nil, { bridge }, { BR001 = profileAlongZ(0.333) }, riverAlongX(150))
			expect(#list).toBe(4)
			for _, pier in list do
				expect(pier.x).toBe(0.33)
			end
		end)
	end)

	t.describe("다리 방향·여러 다리·정렬", function()
		t.test("가로(x 축) 다리도 같은 규칙이다: x = -125, -65, 65, 125, z = 0, Yaw 270", function()
			local list = run(nil, { eastBridge() }, { BR001 = profileAlongX(0) }, riverAlongZ(150))
			expect(field(list, "x")).toEqual({ -125, -65, 65, 125 })
			expect(field(list, "z")).toEqual({ 0, 0, 0, 0 })
			expect(field(list, "Yaw")).toEqual({ 270, 270, 270, 270 })
			expect(field(list, "Bottom")).toEqual({ -22.5, -16.5, -16.5, -22.5 })
			expect(field(list, "Top")).toEqual({ 27.5, 30, 30, 27.5 })
			-- 세로 다리와 교각 수·간격이 같다
			expect(#list).toBe(#standard())
		end)

		t.test("다리 방향이 반대(B → A)여도 같은 자리에 서고 번호는 A 끝부터 센다", function()
			local reversed = { Id = "BR001", A = { x = 0, z = 300 }, B = { x = 0, z = -300 }, Width = 20, Length = 600 }
			local list = run(nil, { reversed }, { BR001 = profileAlongZ(0) }, riverAlongX(150))
			expect(field(list, "z")).toEqual({ 125, 65, -65, -125 }) -- 번호 순서 = A(z 300) 쪽부터
			expect(field(list, "Id")).toEqual({ "BR001-P01", "BR001-P02", "BR001-P03", "BR001-P04" })
			expect(list[1].Yaw).toBe(0)
		end)

		t.test(
			"비스듬한 다리(45°)도 같은 규칙이다: 위치 = A + 방향 × s, 소수 2자리, Yaw 225",
			function()
				-- 강 z ∈ [-150, 150], 다리 (-300, -300) → (300, 300), 길이 848.53. z = -300 + s / √2: 물 구간 표본 s ∈ [215, 635], 중심 425, 통로 [375, 475]
				-- 왼쪽 240, 300, 360 / 오른쪽 490, 550, 610 (반두께 4: 364 ≤ 375, 486 ≥ 475)
				local bridge = { Id = "BR001", A = { x = -300, z = -300 }, B = { x = 300, z = 300 }, Width = 20 }
				local profile = { { x = -300, z = -300, y = 10 }, { x = 300, z = 300, y = 10 } }
				local list = run(nil, { bridge }, { BR001 = profile }, riverAlongX(150))
				local s = { 240, 300, 360, 490, 550, 610 }
				expect(#list).toBe(#s)
				for i, pier in list do
					local want = math.floor((-300 + s[i] / math.sqrt(2)) * 100 + 0.5) / 100
					expect(pier.x).toBe(want)
					expect(pier.z).toBe(want)
					expect(pier.Yaw).toBe(225)
				end
			end
		)

		t.test(
			"교각 수는 다리마다 따로 센다: 번호가 1 부터 다시 시작하고 Id 순서(문자열 오름차순)로 합쳐진다",
			function()
				local bridges = { southBridge("BR010"), southBridge("BR002") }
				bridges[1].A = { x = 400, z = -300 }
				bridges[1].B = { x = 400, z = 300 }
				bridges[2].A = { x = -400, z = -300 }
				bridges[2].B = { x = -400, z = 300 }
				local profiles = { BR010 = profileAlongZ(400), BR002 = profileAlongZ(-400) }
				local list = run(nil, bridges, profiles, riverAlongX(150))
				expect(#list).toBe(8)
				expect(field(list, "Id")).toEqual({
					"BR002-P01",
					"BR002-P02",
					"BR002-P03",
					"BR002-P04",
					"BR010-P01",
					"BR010-P02",
					"BR010-P03",
					"BR010-P04",
				})
				expect(list[1].x).toBe(-400)
				expect(list[5].x).toBe(400)
			end
		)

		t.test(
			"다리 입력 순서·호출 횟수와 무관한 결정적 결과이고 입력을 고치지 않는다",
			function()
				local bridges = { southBridge("BR010"), southBridge("BR002"), eastBridge("BR005") }
				bridges[1].A, bridges[1].B = { x = 400, z = -300 }, { x = 400, z = 300 }
				bridges[2].A, bridges[2].B = { x = -400, z = -300 }, { x = -400, z = 300 }
				local profiles = { BR010 = profileAlongZ(400), BR002 = profileAlongZ(-400), BR005 = profileAlongX(0) }
				local water = {
					{ x0 = -BIG, x1 = BIG, z0 = -150, z1 = 150, Class = 2, Depth = depthByZ },
				}
				local copyBridges, copyProfiles, copyWater = deepCopy(bridges), deepCopy(profiles), deepCopy(water)
				local first = run(nil, bridges, profiles, water)
				local second = run(nil, bridges, profiles, water)
				expect(second).toEqual(first)
				expect(bridges).toEqual(copyBridges)
				expect(profiles).toEqual(copyProfiles)
				expect(water).toEqual(copyWater)
				local reversed = run(nil, { bridges[3], bridges[2], bridges[1] }, profiles, water)
				expect(reversed).toEqual(first)
				for i = 2, #first do
					expect(first[i - 1].Id < first[i].Id).toBe(true)
				end
			end
		)
	end)

	t.describe("설정을 따른다(코드에 값을 박지 않는다)", function()
		t.test(
			"Spacing 을 바꾸면 교각 수가 따라 바뀐다(100 → 같은 쪽에 하나씩 둘, 20 → 더 많다)",
			function()
				local wide = newConfig()
				wide.Piers.Spacing = 100
				expect(field(standard(wide), "z")).toEqual({ -125, 125 }) -- 175 다음 275 는 299 > 250 이라 없다
				local tight = newConfig()
				tight.Piers.Spacing = 20
				local list = standard(tight)
				expect(#list).toBeGreaterThan(#standard())
				-- 같은 쪽 간격이 20(교각 두께 8 보다 넓다): 왼쪽 175, 195, 215, 235 (239 ≤ 250), 255 는 259 > 250
				expect(field(list, "z")).toEqual({ -125, -105, -85, -65, 65, 85, 105, 125 })
			end
		)

		t.test(
			"ChannelMargin·Ships.MaxWidth 를 키우면 통로가 넓어져 교각이 줄고, 아주 크면 없다",
			function()
				local margin = newConfig()
				margin.Piers.ChannelMargin = 80 -- 통로 140: s ∈ [230, 370]. 왼쪽 175(179 ≤ 230), 235(239 > 230 ✗) / 오른쪽 425, 365(361 < 370 ✗)
				expect(field(standard(margin), "z")).toEqual({ -125, 125 })
				local ship = newConfig()
				ship.Ships.MaxWidth = 100 -- MaxWidth 100 + Margin 40 = 140: 위와 같다
				expect(field(standard(ship), "z")).toEqual({ -125, 125 })
				local huge = newConfig()
				huge.Piers.ChannelMargin = 200 -- 통로 260 은 첫 교각 자리(물가에서 25)를 넘는다
				expect(standard(huge)).toEqual({})
				local noMargin = newConfig()
				noMargin.Piers.ChannelMargin = 0 -- 통로 60: 같은 네 개(235 는 통로 밖 270 안쪽)
				expect(field(standard(noMargin), "z")).toEqual({ -125, -65, 65, 125 })
			end
		)

		t.test("EdgeInset 을 바꾸면 물가에서 첫 교각까지 거리가 바뀐다", function()
			local cfg = newConfig()
			cfg.Piers.EdgeInset = 50
			cfg.Piers.Spacing = 100
			-- s0 = 150 → 첫 교각 200(204 ≤ 250), 다음 300 은 304 > 250 / 오른쪽 400(396 ≥ 350), 300 ✗
			expect(field(standard(cfg), "z")).toEqual({ -100, 100 })
			local edge = newConfig()
			edge.Piers.EdgeInset = 10
			local list = standard(edge)
			expect(list[1].z).toBe(-140) -- 150 - 150 + 10 → s = 160 → z = -140
			expect(list[#list].z).toBe(140)
		end)

		t.test(
			"Width·Thickness 는 레코드에 그대로 실린다, Thickness 는 통로 여유(반두께)에도 쓰인다",
			function()
				local cfg = newConfig()
				cfg.Piers.Width = 9
				cfg.Piers.Thickness = 34 -- 반두께 17: 왼쪽 235 는 통로(250)에 걸친다(235 + 17 = 252 > 250)
				local list = standard(cfg)
				expect(field(list, "Width")).toEqual({ 9, 9 })
				expect(field(list, "Thickness")).toEqual({ 34, 34 })
				expect(field(list, "z")).toEqual({ -125, 125 }) -- 175 만(175 + 17 ≤ 250)
				-- 반두께가 15 면 235 + 15 = 250 ≤ 250 이라 둘째 교각이 선다(경계 포함)
				cfg.Piers.Thickness = 30
				expect(field(standard(cfg), "z")).toEqual({ -125, -65, 65, 125 })
			end
		)
	end)
end
