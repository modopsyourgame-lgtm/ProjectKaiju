--!nonstrict
-- 10b단계 CamoSample(위장막 지면 샘플링 규칙) 스펙. 계약: docs/stages/stage-10b.md §3.5, 결정 D-275.
-- 사양: "위장막(길리슈트처럼 주변과 동화되어 보이게 하는 시각 효과만 있다. 차량 아래 지형·바닥 재질을 주기적으로 샘플링해 위장막 색과 재질을 맞춘다. 다른 게임 효과는 없다.)"
-- 규칙 시험은 고정 설정 표로 한다. 실제 Config.Mod.Camo 와의 연결은 마지막 describe 에서만 본다.
return function(t)
	local expect = t.expect
	local CamoSample = t.load("shared/Logic/CamoSample")
	local RealConfig = t.load("shared/Config/Mod")

	local CFG = {
		SampleInterval = 1.5,
		ForceInterval = 10,
		MinMoveDistance = 3,
		MaxPerTick = 2,
		BlendRatio = 0.6,
		ChangeEpsilon = 12,
		ColorStep = 8,
		DefaultColor = { 110, 120, 90 },
		FallbackMaterial = "Fabric",
		Materials = {
			Grass = { 106, 127, 63 },
			Sand = { 190, 170, 120 },
			Fabric = { 80, 90, 70 },
		},
	}
	local function rgb(r, g, b)
		return { r = r, g = g, b = b }
	end

	t.describe("sample", function()
		t.test(
			"지형: Terrain:GetMaterialColor 결과(TerrainColor)를 쓰고, 재질이 허용 표 안이면 그대로",
			function()
				local sample =
					CamoSample.sample(CFG, { Material = "Grass", IsTerrain = true, TerrainColor = rgb(10, 20, 30) })
				expect(sample).toEqual({ Color = rgb(10, 20, 30), Material = "Grass" })
			end
		)

		t.test("지형인데 TerrainColor 가 없으면 허용 재질 표의 대체 색", function()
			local sample = CamoSample.sample(CFG, { Material = "Sand", IsTerrain = true })
			expect(sample).toEqual({ Color = rgb(190, 170, 120), Material = "Sand" })
		end)

		t.test("파트: BasePart.Color 를 쓴다(지형 색은 무시). 색이 없으면 재질 표의 색", function()
			local part = CamoSample.sample(
				CFG,
				{ Material = "Sand", IsTerrain = false, Color = rgb(1, 2, 3), TerrainColor = rgb(9, 9, 9) }
			)
			expect(part).toEqual({ Color = rgb(1, 2, 3), Material = "Sand" })
			expect(CamoSample.sample(CFG, { Material = "Grass", IsTerrain = false })).toEqual({
				Color = rgb(106, 127, 63),
				Material = "Grass",
			})
		end)

		t.test("허용 재질 표 밖이면 FallbackMaterial 로 바꾸되 색은 실제 색을 쓴다", function()
			local sample = CamoSample.sample(CFG, { Material = "Neon", IsTerrain = false, Color = rgb(5, 6, 7) })
			expect(sample).toEqual({ Color = rgb(5, 6, 7), Material = "Fabric" })
			-- 색이 없으면 대체 재질의 표 색, 그것도 없으면 DefaultColor
			expect(CamoSample.sample(CFG, { Material = "Neon", IsTerrain = false })).toEqual({
				Color = rgb(80, 90, 70),
				Material = "Fabric",
			})
			local noFallbackColor = table.clone(CFG)
			noFallbackColor.Materials = { Grass = { 106, 127, 63 } }
			expect(CamoSample.sample(noFallbackColor, { Material = "Neon", IsTerrain = false })).toEqual({
				Color = rgb(110, 120, 90),
				Material = "Fabric",
			})
		end)

		t.test("색 성분은 0~255 로 잘라 반올림한다. 비유한 색은 없는 것으로 본다", function()
			expect(CamoSample.sample(CFG, { Material = "Grass", IsTerrain = false, Color = rgb(300, -5, 12.5) }).Color).toEqual(
				rgb(255, 0, 13)
			)
			expect(CamoSample.sample(CFG, { Material = "Grass", IsTerrain = false, Color = rgb(0 / 0, 1, 1) }).Color).toEqual(
				rgb(106, 127, 63)
			)
		end)

		t.test(
			"hit 이 nil(물·허공)이거나 Material 이 문자열이 아니면 nil(마지막 값 유지)",
			function()
				expect(CamoSample.sample(CFG, nil)).toBeNil()
				expect(CamoSample.sample(CFG, { Material = 5, IsTerrain = true })).toBeNil()
				expect(CamoSample.sample(CFG, { IsTerrain = true })).toBeNil()
			end
		)

		t.test("설정 오류는 error: Materials·DefaultColor 가 없음", function()
			expect(
				pcall(CamoSample.sample, { FallbackMaterial = "x", DefaultColor = { 1, 2, 3 } }, { Material = "Grass" })
			).toBe(false)
			expect(pcall(CamoSample.sample, { FallbackMaterial = "x", Materials = {} }, { Material = "Grass" })).toBe(
				false
			)
		end)
	end)

	t.describe("quantize·distance·blend·lerpColor", function()
		t.test("quantize: step 의 배수로 반올림(0.5 는 위로), 0~255 로 자른다", function()
			expect(CamoSample.quantize(rgb(3, 4, 5), 8)).toEqual(rgb(0, 8, 8))
			expect(CamoSample.quantize(rgb(252, 255, 100), 8)).toEqual(rgb(255, 255, 104)) -- 256 → 255
			expect(CamoSample.quantize(rgb(10, 20, 30), 1)).toEqual(rgb(10, 20, 30))
			for _, step in { 0, -8, 0 / 0, math.huge } do
				expect(pcall(CamoSample.quantize, rgb(1, 1, 1), step)).toBe(false)
			end
		end)

		t.test("distance: RGB 유클리드 거리", function()
			expect(CamoSample.distance(rgb(0, 0, 0), rgb(3, 4, 0))).toBe(5)
			expect(CamoSample.distance(rgb(9, 9, 9), rgb(9, 9, 9))).toBe(0)
		end)

		t.test(
			"blend: last 가 nil 이면 target, 아니면 비율만큼 섞고 정수로 반올림, ratio 는 0~1 로 자른다",
			function()
				expect(CamoSample.blend(nil, rgb(1, 2, 3), 0.1)).toEqual(rgb(1, 2, 3))
				expect(CamoSample.blend(rgb(0, 100, 200), rgb(100, 100, 0), 0)).toEqual(rgb(0, 100, 200))
				expect(CamoSample.blend(rgb(0, 100, 200), rgb(100, 100, 0), 1)).toEqual(rgb(100, 100, 0))
				expect(CamoSample.blend(rgb(0, 100, 200), rgb(100, 100, 0), 0.5)).toEqual(rgb(50, 100, 100))
				expect(CamoSample.blend(rgb(0, 0, 0), rgb(5, 5, 5), 0.5)).toEqual(rgb(3, 3, 3)) -- 2.5 → 3
				expect(CamoSample.blend(rgb(0, 0, 0), rgb(10, 10, 10), 5)).toEqual(rgb(10, 10, 10))
				expect(CamoSample.blend(rgb(0, 0, 0), rgb(10, 10, 10), -1)).toEqual(rgb(0, 0, 0))
			end
		)

		t.test("lerpColor: 반올림하지 않고 소수 그대로, alpha 는 0~1 로 자른다", function()
			expect(CamoSample.lerpColor(rgb(0, 0, 0), rgb(1, 10, 100), 0.25)).toEqual(rgb(0.25, 2.5, 25))
			expect(CamoSample.lerpColor(rgb(0, 0, 0), rgb(1, 10, 100), 0)).toEqual(rgb(0, 0, 0))
			expect(CamoSample.lerpColor(rgb(0, 0, 0), rgb(1, 10, 100), 1)).toEqual(rgb(1, 10, 100))
			expect(CamoSample.lerpColor(rgb(0, 0, 0), rgb(1, 10, 100), 9)).toEqual(rgb(1, 10, 100))
			expect(CamoSample.lerpColor(rgb(0, 0, 0), rgb(1, 10, 100), -9)).toEqual(rgb(0, 0, 0))
		end)
	end)

	t.describe(
		"decide (섞기 → 양자화 → ChangeEpsilon 미만이면 Attribute 를 다시 쓰지 않음)",
		function()
			local LAST = { Color = rgb(96, 96, 96), Material = "Grass" }

			t.test("처음(last == nil)이면 항상 write, 새 색은 양자화한 샘플 색", function()
				local write, nextSample = CamoSample.decide(CFG, nil, { Color = rgb(101, 99, 3), Material = "Sand" })
				expect(write).toBe(true)
				expect(nextSample).toEqual({ Color = rgb(104, 96, 0), Material = "Sand" })
			end)

			t.test("색이 충분히 바뀌면 write: 섞은 뒤 양자화한 색이 next", function()
				local write, nextSample = CamoSample.decide(CFG, LAST, { Color = rgb(196, 96, 96), Material = "Grass" })
				-- 96 + 100 × 0.6 = 156 → 8 의 배수로 160
				expect(write).toBe(true)
				expect(nextSample).toEqual({ Color = rgb(160, 96, 96), Material = "Grass" })
			end)

			t.test(
				"변화가 ChangeEpsilon 미만이면 write 하지 않고 next 는 last 그대로(복제 억제)",
				function()
					local write, nextSample =
						CamoSample.decide(CFG, LAST, { Color = rgb(100, 96, 96), Material = "Grass" })
					expect(write).toBe(false)
					expect(nextSample).toBe(LAST)
				end
			)

			t.test("재질이 다르면 색이 같아도 write", function()
				local write, nextSample = CamoSample.decide(CFG, LAST, { Color = rgb(96, 96, 96), Material = "Sand" })
				expect(write).toBe(true)
				expect(nextSample.Material).toBe("Sand")
			end)

			t.test("경계: 색 거리가 정확히 ChangeEpsilon 이면 write, 모자라면 write 안 함", function()
				local exact = { BlendRatio = 1, ColorStep = 4, ChangeEpsilon = 12 }
				expect((CamoSample.decide(exact, LAST, { Color = rgb(108, 96, 96), Material = "Grass" }))).toBe(true)
				expect((CamoSample.decide(exact, LAST, { Color = rgb(107, 96, 96), Material = "Grass" }))).toBe(true) -- 107 → 108
				expect((CamoSample.decide(exact, LAST, { Color = rgb(104, 96, 96), Material = "Grass" }))).toBe(false) -- 거리 8
			end)

			t.test("같은 샘플을 계속 받으면 몇 번 쓰고 나서는 더 쓰지 않는다(수렴)", function()
				local last = { Color = rgb(0, 0, 0), Material = "Grass" }
				local writes, tailWrites = 0, 0
				for step = 1, 30 do
					local write, nextSample =
						CamoSample.decide(CFG, last, { Color = rgb(200, 50, 20), Material = "Grass" })
					if write then
						writes += 1
						if step > 15 then
							tailWrites += 1
						end
					end
					last = nextSample
				end
				expect(writes).toBeGreaterThan(1)
				expect(writes).toBeLessThan(10)
				expect(tailWrites).toBe(0)
				expect(CamoSample.distance(last.Color, rgb(200, 50, 20))).toBeLessThan(CFG.ChangeEpsilon * 2)
			end)

			t.test("입력 표는 바뀌지 않는다", function()
				local last = { Color = rgb(96, 96, 96), Material = "Grass" }
				local sample = { Color = rgb(196, 96, 96), Material = "Grass" }
				CamoSample.decide(CFG, last, sample)
				expect(last).toEqual({ Color = rgb(96, 96, 96), Material = "Grass" })
				expect(sample).toEqual({ Color = rgb(196, 96, 96), Material = "Grass" })
			end)
		end
	)

	t.describe("due·pickDue (샘플링 간격·이동 거리·틱당 상한)", function()
		local function pos(x, z)
			return { x = x, y = 5, z = z }
		end
		t.test("처음(LastAt nil)이거나 시계가 되감기면 샘플링한다", function()
			expect(CamoSample.due(CFG, {}, 100, pos(0, 0))).toBe(true)
			expect(CamoSample.due(CFG, { LastAt = 200, LastPos = pos(0, 0) }, 100, pos(0, 0))).toBe(true)
		end)

		t.test(
			"SampleInterval 전에는 멀리 움직여도 안 한다(경계: 정확히 SampleInterval 이면 다음 조건으로)",
			function()
				expect(CamoSample.due(CFG, { LastAt = 99, LastPos = pos(0, 0) }, 100, pos(100, 0))).toBe(false)
				expect(CamoSample.due(CFG, { LastAt = 98.5, LastPos = pos(0, 0) }, 100, pos(100, 0))).toBe(true)
			end
		)

		t.test(
			"간격이 지난 뒤: LastPos 가 없으면 하고, 수평 이동이 MinMoveDistance 이상이면 하고, 아니면 안 한다",
			function()
				expect(CamoSample.due(CFG, { LastAt = 95 }, 100, pos(0, 0))).toBe(true) -- LastPos 없음
				expect(CamoSample.due(CFG, { LastAt = 95, LastPos = pos(0, 0) }, 100, pos(3, 0))).toBe(true)
				expect(CamoSample.due(CFG, { LastAt = 95, LastPos = pos(0, 0) }, 100, pos(2.99, 0))).toBe(false)
				expect(CamoSample.due(CFG, { LastAt = 95, LastPos = pos(0, 0) }, 100, pos(2, 2))).toBe(false) -- 2.83
				expect(CamoSample.due(CFG, { LastAt = 95, LastPos = pos(0, 0) }, 100, pos(2.2, 2.2))).toBe(true) -- 3.11
			end
		)

		t.test("높이 변화는 이동으로 세지 않는다(수평만)", function()
			local moved = { x = 0, y = 500, z = 0 }
			expect(CamoSample.due(CFG, { LastAt = 95, LastPos = pos(0, 0) }, 100, moved)).toBe(false)
		end)

		t.test("움직이지 않아도 ForceInterval 이 지나면 다시 샘플링한다(경계 포함)", function()
			expect(CamoSample.due(CFG, { LastAt = 91, LastPos = pos(0, 0) }, 100, pos(0, 0))).toBe(false)
			expect(CamoSample.due(CFG, { LastAt = 90, LastPos = pos(0, 0) }, 100, pos(0, 0))).toBe(true)
		end)

		local function entry(key, lastAt, x)
			return { Key = key, LastAt = lastAt, LastPos = pos(0, 0), Position = pos(x or 50, 0) }
		end
		t.test(
			"pickDue: due 인 것을 오래 안 본 순(LastAt nil 먼저, 작은 LastAt 먼저, 같으면 Key)으로 MaxPerTick 개",
			function()
				local entries = {
					entry("c", 50),
					entry("a", 60),
					{ Key = "z", LastAt = nil, Position = pos(0, 0) },
					entry("b", 50),
				}
				expect(CamoSample.pickDue(CFG, entries, 100)).toEqual({ "z", "b" }) -- MaxPerTick = 2
				local many = table.clone(CFG)
				many.MaxPerTick = 10
				expect(CamoSample.pickDue(many, entries, 100)).toEqual({ "z", "b", "c", "a" })
			end
		)

		t.test(
			"pickDue: due 가 아닌 차량은 제외하고, 입력 표는 바뀌지 않으며, 상한 0 이면 빈 목록",
			function()
				local entries = { entry("fresh", 99.5), entry("old", 10), entry("still", 95, 0) }
				expect(CamoSample.pickDue(CFG, entries, 100)).toEqual({ "old" })
				expect(entries[1].Key).toBe("fresh")
				local none = table.clone(CFG)
				none.MaxPerTick = 0
				expect(CamoSample.pickDue(none, entries, 100)).toEqual({})
				expect(CamoSample.pickDue(CFG, {}, 100)).toEqual({})
			end
		)
	end)

	t.describe("paintable (클라이언트가 칠할 차체 파트)", function()
		t.test("Part 계열만, skipNames 는 제외", function()
			local skip = { MountVisual = true }
			for _, class in { "Part", "MeshPart", "WedgePart", "TrussPart", "UnionOperation" } do
				expect(CamoSample.paintable("Body", class, skip)).toBe(true)
			end
			for _, class in { "Seat", "VehicleSeat", "Attachment", "BillboardGui", "Model", 5 } do
				expect(CamoSample.paintable("Body", class, skip)).toBe(false)
			end
			expect(CamoSample.paintable("MountVisual", "Part", skip)).toBe(false)
			expect(CamoSample.paintable(5, "Part", skip)).toBe(false)
			expect(CamoSample.paintable(nil, "Part", skip)).toBe(false)
			expect(CamoSample.paintable("Body", nil, skip)).toBe(false)
			expect(CamoSample.paintable("Body", "Part", {})).toBe(true)
		end)
	end)

	t.describe("실제 Config.Mod.Camo 연결", function()
		t.test(
			"실제 설정의 허용 재질은 모두 샘플이 되고, 허용 밖 재질은 FallbackMaterial 로 바뀐다",
			function()
				local camo = RealConfig.Camo
				for material in camo.Materials do
					local sample = CamoSample.sample(camo, { Material = material, IsTerrain = true })
					expect(sample.Material).toBe(material)
				end
				expect(CamoSample.sample(camo, { Material = "Neon", IsTerrain = false }).Material).toBe(
					camo.FallbackMaterial
				)
				local write, nextSample =
					CamoSample.decide(camo, nil, CamoSample.sample(camo, { Material = "Grass", IsTerrain = true }))
				expect(write).toBe(true)
				expect(nextSample.Material).toBe("Grass")
			end
		)
	end)
end
