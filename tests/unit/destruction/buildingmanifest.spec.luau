--!nonstrict
-- 9a destruct-logic: Logic/BuildingManifest — manifest 형식 검증·박스 격자 생성기·색인·좌표 변환. 계약: docs/stages/stage-9a.md §3.1·§9.2, 형식 docs/MANIFEST_FORMAT.md, 결정 D-218·D-220.
-- 사양 문장: "조각 정보는 manifest.json(조각별 이름, 경계 상자, 부피, 층 번호, 인접·지지 관계)으로 관리한다." / "플레이스홀더 건물을 박스 조각 격자로 만들되, 같은 manifest 형식으로 생성해서 나중에 실제 모델 조각으로 그대로 교체되게 한다."
-- 시험이 쓰는 설정은 이 파일 안의 고정값이다(Config 를 조정해도 깨지지 않게). Yaw 규약: 로컬 X 의 월드 방향 = (cos θ, -sin θ), 로컬 Z = (sin θ, cos θ).
return function(t)
	local expect = t.expect
	local M = t.load("shared/Logic/BuildingManifest")

	local MANIFEST_CFG = {
		Version = 1,
		MaxPieces = 4000,
		MaxNameLength = 64,
		BoundsTolerance = 0.5,
		VolumeTolerance = 1e-6,
		MaxErrors = 20,
	}
	local GRID = { PieceWidth = 8, WallThickness = 4, SupportSpread = 1, StructureFloorHeight = 12 }

	local function gridWith(spread)
		return { PieceWidth = GRID.PieceWidth, WallThickness = GRID.WallThickness, SupportSpread = spread }
	end

	local function copy(value)
		if type(value) ~= "table" then
			return value
		end
		local out = {}
		for k, v in value do
			out[k] = copy(v)
		end
		return out
	end

	local function box(w, d, floors, name)
		return M.generateBox(GRID, { Name = name or "T", Width = w, Depth = d, Floors = floors, FloorHeight = 12 })
	end

	local function near(a, b)
		return math.abs(a - b) < 1e-6
	end

	local function nearVec(v, x, y, z)
		return near(v.x, x) and near(v.y, y) and near(v.z, z)
	end

	-- 직접 쓴 작은 manifest: 바닥 2 + 위층 1(바닥 둘이 받침)
	local function tiny()
		return {
			Version = 1,
			Name = "Tiny",
			Size = { x = 20, y = 20, z = 10 },
			Floors = 2,
			FloorHeight = 10,
			Pieces = {
				{
					Name = "A",
					Center = { x = -5, y = 5, z = 0 },
					Size = { x = 10, y = 10, z = 10 },
					Volume = 1000,
					Floor = 0,
					Neighbors = { "B", "C" },
					SupportedBy = {},
				},
				{
					Name = "B",
					Center = { x = 5, y = 5, z = 0 },
					Size = { x = 10, y = 10, z = 10 },
					Volume = 800,
					Floor = 0,
					Neighbors = { "A", "C" },
					SupportedBy = {},
				},
				{
					Name = "C",
					Center = { x = 0, y = 15, z = 0 },
					Size = { x = 20, y = 10, z = 10 },
					Volume = 2000,
					Floor = 1,
					Neighbors = { "A", "B" },
					SupportedBy = { "A", "B" },
				},
			},
		}
	end

	t.describe("generateBox: 층마다 둘레 벽 구간 + 코어 1개", function()
		t.test("16x16 2층(구간 폭 8·두께 4): 조각 수·이름·위치가 공식과 같다", function()
			local m = box(16, 16, 2)
			-- nx = 2, nz = ceil((16 - 8) / 8) = 1, 둘레 R = 6, 층당 7
			expect(#m.Pieces).toBe(14)
			expect(m.Pieces[1].Name).toBe("T_00_01")
			expect(m.Pieces[6].Name).toBe("T_00_06")
			expect(m.Pieces[7].Name).toBe("T_00_Core")
			expect(m.Pieces[8].Name).toBe("T_01_01")
			expect(m.Pieces[14].Name).toBe("T_01_Core")
			expect(nearVec(m.Pieces[1].Center, -4, 6, -6)).toBe(true) -- 북변 서쪽
			expect(nearVec(m.Pieces[2].Center, 4, 6, -6)).toBe(true) -- 북변 동쪽
			expect(nearVec(m.Pieces[3].Center, 6, 6, 0)).toBe(true) -- 동변
			expect(nearVec(m.Pieces[4].Center, 4, 6, 6)).toBe(true) -- 남변(동 → 서)
			expect(nearVec(m.Pieces[5].Center, -4, 6, 6)).toBe(true)
			expect(nearVec(m.Pieces[6].Center, -6, 6, 0)).toBe(true) -- 서변
			expect(nearVec(m.Pieces[7].Center, 0, 6, 0)).toBe(true)
			expect(nearVec(m.Pieces[7].Size, 8, 12, 8)).toBe(true)
			expect(nearVec(m.Pieces[8].Center, -4, 18, -6)).toBe(true) -- 2층 중심 y = 1.5 × 층 높이
			expect(m.Size).toEqual({ x = 16, y = 24, z = 16 })
			expect(m.Floors).toBe(2)
			expect(m.FloorHeight).toBe(12)
			expect(m.Version).toBe(M.MANIFEST_VERSION)
		end)

		t.test("Volume 합 = 건물 부피, 조각은 서로 겹치지 않고 빈틈이 없다", function()
			for _, size in { { 16, 16, 2 }, { 24, 24, 3 }, { 30, 44, 4 }, { 13, 15, 2 }, { 10, 10, 1 } } do
				local m = box(size[1], size[2], size[3])
				local total = 0
				for _, p in m.Pieces do
					total += p.Volume
					expect(near(p.Volume, p.Size.x * p.Size.y * p.Size.z)).toBe(true)
				end
				expect(near(total, size[1] * size[2] * size[3] * 12)).toBe(true)
				-- 같은 층 안 상자끼리 겹치는 부피가 없다(축 정렬 상자 교차 부피 합 0)
				local idx = M.index(m)
				for i = 1, idx.Count do
					for j = i + 1, idx.Count do
						if idx.Floors[i] == idx.Floors[j] then
							local ox = math.min(idx.Max[i].x, idx.Max[j].x) - math.max(idx.Min[i].x, idx.Min[j].x)
							local oz = math.min(idx.Max[i].z, idx.Max[j].z) - math.max(idx.Min[i].z, idx.Min[j].z)
							expect({ i, j, ox > 1e-6 and oz > 1e-6 }).toEqual({ i, j, false })
						end
					end
				end
			end
		end)

		t.test("pieceCount 는 만들지 않고 센 값이 실제 조각 수와 같다", function()
			for _, size in { { 16, 16, 2 }, { 24, 24, 3 }, { 52, 52, 20 }, { 13, 15, 2 }, { 1200, 60, 1 } } do
				local spec = { Name = "T", Width = size[1], Depth = size[2], Floors = size[3], FloorHeight = 12 }
				expect(M.pieceCount(GRID, spec)).toBe(#M.generateBox(GRID, spec).Pieces)
			end
		end)

		t.test("같은 입력은 같은 manifest(결정적), 입력 spec 은 바뀌지 않는다", function()
			local spec = { Name = "T", Width = 24, Depth = 30, Floors = 3, FloorHeight = 12 }
			local before = copy(spec)
			expect(M.generateBox(GRID, spec)).toEqual(M.generateBox(GRID, copy(spec)))
			expect(spec).toEqual(before)
		end)

		t.test(
			"받침: 바닥 층은 접지, 위층 둘레는 아래 같은 구간 ± SupportSpread, 코어는 코어만",
			function()
				local m = box(16, 16, 3) -- 층당 7
				for i = 1, 7 do
					expect(m.Pieces[i].SupportedBy).toEqual({})
				end
				expect(m.Pieces[8].SupportedBy).toEqual({ "T_00_01", "T_00_02", "T_00_06" }) -- (1,1) ← (0,1),(0,2),(0,6) (순환)
				expect(m.Pieces[10].SupportedBy).toEqual({ "T_00_02", "T_00_03", "T_00_04" })
				expect(m.Pieces[14].SupportedBy).toEqual({ "T_00_Core" })
				expect(m.Pieces[21].SupportedBy).toEqual({ "T_01_Core" })
				local none =
					M.generateBox(gridWith(0), { Name = "T", Width = 16, Depth = 16, Floors = 2, FloorHeight = 12 })
				expect(none.Pieces[8].SupportedBy).toEqual({ "T_00_01" })
				local wide =
					M.generateBox(gridWith(2), { Name = "T", Width = 16, Depth = 16, Floors = 2, FloorHeight = 12 })
				expect(#wide.Pieces[8].SupportedBy).toBe(5)
			end
		)

		t.test("이웃: 같은 층 둘레 순환 ±1·코어는 둘레 전부·위아래 같은 구간", function()
			local m = box(16, 16, 2)
			expect(m.Pieces[1].Neighbors).toEqual({ "T_00_02", "T_00_06", "T_00_Core", "T_01_01" })
			expect(#m.Pieces[7].Neighbors).toBe(7) -- 둘레 6 + 위층 코어
			expect(m.Pieces[14].Neighbors[#m.Pieces[14].Neighbors]).toBe("T_01_06")
		end)

		t.test("벽 두께는 작은 변의 1/3 을 넘지 않는다(10x10 → 두께 3.33)", function()
			local m = box(10, 10, 1)
			expect(near(m.Pieces[1].Size.z, 10 / 3)).toBe(true)
			expect((M.validate(MANIFEST_CFG, m))).toBe(true)
		end)

		t.test("잘못된 spec·설정은 error(Name 문자·크기·층수·Grid 값)", function()
			local good = { Name = "T", Width = 16, Depth = 16, Floors = 2, FloorHeight = 12 }
			for key, bad in { Name = "a b", Width = 0, Depth = -1, Floors = 0, FloorHeight = math.huge } do
				local spec = copy(good)
				spec[key] = bad
				expect(function()
					M.generateBox(GRID, spec)
				end).toThrow()
			end
			local fractional = copy(good)
			fractional.Floors = 1.5
			expect(function()
				M.generateBox(GRID, fractional)
			end).toThrow()
			expect(function()
				M.generateBox({ PieceWidth = 0, WallThickness = 4, SupportSpread = 1 }, good)
			end).toThrow("Config.Destruction.Grid")
			expect(function()
				M.generateBox({ PieceWidth = 8, WallThickness = 4, SupportSpread = 0.5 }, good)
			end).toThrow()
		end)
	end)

	t.describe("validate: 외부 입력 검증", function()
		t.test("생성한 manifest·직접 쓴 manifest 는 통과", function()
			expect({ M.validate(MANIFEST_CFG, box(24, 24, 3)) }).toEqual({ true, {} })
			expect({ M.validate(MANIFEST_CFG, tiny()) }).toEqual({ true, {} })
		end)

		-- 각 사례: 고장 낸 manifest 는 거부되고 오류 문구가 비어 있지 않다
		local cases = {
			{
				"Version 이 다르다",
				function(m)
					m.Version = 2
				end,
			},
			{
				"Name 이 비었다",
				function(m)
					m.Name = ""
				end,
			},
			{
				"Name 에 허용되지 않는 문자",
				function(m)
					m.Name = "a b"
				end,
			},
			{
				"Name 이 너무 길다",
				function(m)
					m.Name = string.rep("a", 65)
				end,
			},
			{
				"Size 가 0",
				function(m)
					m.Size.x = 0
				end,
			},
			{
				"Size 가 NaN",
				function(m)
					m.Size.y = 0 / 0
				end,
			},
			{
				"Floors 가 소수",
				function(m)
					m.Floors = 1.5
				end,
			},
			{
				"FloorHeight 음수",
				function(m)
					m.FloorHeight = -1
				end,
			},
			{
				"조각 0개",
				function(m)
					m.Pieces = {}
				end,
			},
			{
				"Pieces 가 표가 아니다",
				function(m)
					m.Pieces = "x"
				end,
			},
			{
				"조각 이름 중복",
				function(m)
					m.Pieces[2].Name = "A"
				end,
			},
			{
				"조각 이름 문자",
				function(m)
					m.Pieces[2].Name = "B!"
				end,
			},
			{
				"Center 누락",
				function(m)
					m.Pieces[1].Center = nil
				end,
			},
			{
				"조각 Size 0",
				function(m)
					m.Pieces[1].Size.y = 0
				end,
			},
			{
				"Volume 0",
				function(m)
					m.Pieces[1].Volume = 0
				end,
			},
			{
				"Volume 이 상자 부피 초과",
				function(m)
					m.Pieces[1].Volume = 1001
				end,
			},
			{
				"Volume 이 문자열",
				function(m)
					m.Pieces[1].Volume = "1000"
				end,
			},
			{
				"Floor 가 범위 밖",
				function(m)
					m.Pieces[3].Floor = 2
				end,
			},
			{
				"Floor 가 소수",
				function(m)
					m.Pieces[1].Floor = 0.5
				end,
			},
			{
				"조각이 건물 경계 밖",
				function(m)
					m.Pieces[1].Center.x = -20
				end,
			},
			{
				"Neighbors 에 없는 이름",
				function(m)
					m.Pieces[1].Neighbors = { "Z" }
				end,
			},
			{
				"Neighbors 에 자기 자신",
				function(m)
					m.Pieces[1].Neighbors = { "A", "B", "C" }
				end,
			},
			{
				"Neighbors 중복",
				function(m)
					m.Pieces[1].Neighbors = { "B", "B", "C" }
				end,
			},
			{
				"Neighbors 비대칭",
				function(m)
					m.Pieces[2].Neighbors = { "C" }
				end,
			},
			{
				"SupportedBy 가 같은 층",
				function(m)
					m.Pieces[3].SupportedBy = { "A", "C" }
				end,
			},
			{
				"SupportedBy 가 더 높은 층",
				function(m)
					m.Pieces[1].SupportedBy = { "C" }
				end,
			},
			{
				"바닥 층인데 SupportedBy 가 있다",
				function(m)
					m.Pieces[2].SupportedBy = { "A" }
				end,
			},
			{
				"떠 있는 조각(Floor 1 인데 받침 없음)",
				function(m)
					m.Pieces[3].SupportedBy = {}
				end,
			},
			{
				"SupportedBy 가 표가 아니다",
				function(m)
					m.Pieces[3].SupportedBy = "A"
				end,
			},
			{
				"조각이 표가 아니다",
				function(m)
					m.Pieces[2] = 5
				end,
			},
			{
				"Neighbors 가 JSON 객체(비배열)",
				function(m)
					m.Pieces[1].Neighbors = { a = "B" }
				end,
			},
			{
				"SupportedBy 가 JSON 객체(비배열)",
				function(m)
					m.Pieces[3].SupportedBy = { a = "A" }
				end,
			},
			{
				"Neighbors 에 배열 키와 문자열 키가 섞임",
				function(m)
					local mixed: any = { "B" }
					mixed.extra = "C"
					m.Pieces[1].Neighbors = mixed
				end,
			},
			{
				"Pieces 가 JSON 객체(비배열)",
				function(m)
					m.Pieces = { a = m.Pieces[1], b = m.Pieces[2], c = m.Pieces[3] }
				end,
			},
			{
				"Pieces 에 문자열 키가 섞임",
				function(m)
					m.Pieces.extra = m.Pieces[1]
				end,
			},
		}
		t.test("형식 위반은 모두 거부되고 어느 조각인지 오류 문구를 남긴다", function()
			for _, case in cases do
				local m = tiny()
				case[2](m)
				local ok, errors = M.validate(MANIFEST_CFG, m)
				expect({ case[1], ok }).toEqual({ case[1], false })
				expect({ case[1], #errors >= 1 }).toEqual({ case[1], true })
			end
			local ok, errors = M.validate(
				MANIFEST_CFG,
				(function()
					local m = tiny()
					m.Pieces[2].Volume = 0
					return m
				end)()
			)
			expect(ok).toBe(false)
			expect(string.find(errors[1], "B", 1, true) ~= nil).toBe(true) -- 조각 이름이 문구에 있다
		end)

		t.test("표가 아닌 입력·잘못된 타입도 error 가 아니라 오류 목록", function()
			for _, bad in { 5, "x", true, {}, { Pieces = 3 } } do
				local ok, errors = M.validate(MANIFEST_CFG, bad)
				expect({ ok, #errors >= 1 }).toEqual({ false, true })
			end
			local ok = M.validate(MANIFEST_CFG, nil)
			expect(ok).toBe(false)
		end)

		t.test("오류 문구는 MaxErrors 개까지, 조각 수는 MaxPieces 까지", function()
			local m = tiny()
			for _, piece in m.Pieces do
				piece.Volume = -1
				piece.Floor = 99
				piece.Size = {}
			end
			local capped = {
				Version = 1,
				MaxPieces = 4000,
				MaxNameLength = 64,
				BoundsTolerance = 0.5,
				VolumeTolerance = 1e-6,
				MaxErrors = 2,
			}
			local ok, errors = M.validate(capped, m)
			expect({ ok, #errors }).toEqual({ false, 2 })
			local small = {
				Version = 1,
				MaxPieces = 2,
				MaxNameLength = 64,
				BoundsTolerance = 0.5,
				VolumeTolerance = 1e-6,
				MaxErrors = 20,
			}
			expect((M.validate(small, tiny()))).toBe(false)
		end)

		t.test("경계 여유(BoundsTolerance)·부피 여유(VolumeTolerance) 안은 통과", function()
			local m = tiny()
			m.Pieces[1].Center.x = -5.4 -- 상자가 0.4 밖으로 나가지만 여유 0.5 안
			expect((M.validate(MANIFEST_CFG, m))).toBe(true)
			m.Pieces[1].Center.x = -5.6
			expect((M.validate(MANIFEST_CFG, m))).toBe(false)
			local fat = tiny()
			fat.Pieces[1].Volume = 1000 * (1 + 5e-7)
			expect((M.validate(MANIFEST_CFG, fat))).toBe(true)
		end)

		t.test("잘못된 Config(비유한)는 error", function()
			expect(function()
				M.validate({ Version = 1 }, tiny())
			end).toThrow("Config.Destruction.Manifest")
		end)
	end)

	t.describe("index: 번호 조회 색인", function()
		t.test("ByName·Volumes·Min/Max·Floors·Neighbors·SupportedBy·Supports·Grounded", function()
			local idx = M.index(tiny())
			expect(idx.Count).toBe(3)
			expect(idx.ByName).toEqual({ A = 1, B = 2, C = 3 })
			expect(idx.Volumes).toEqual({ 1000, 800, 2000 })
			expect(idx.TotalVolume).toBe(3800)
			expect(idx.Min[1]).toEqual({ x = -10, y = 0, z = -5 })
			expect(idx.Max[3]).toEqual({ x = 10, y = 20, z = 5 })
			expect(idx.Floors).toEqual({ 0, 0, 1 })
			expect(idx.Neighbors).toEqual({ { 2, 3 }, { 1, 3 }, { 1, 2 } })
			expect(idx.SupportedBy).toEqual({ {}, {}, { 1, 2 } })
			expect(idx.Supports).toEqual({ { 3 }, { 3 }, {} })
			expect(idx.Grounded).toEqual({ 1, 2 })
		end)

		t.test(
			"생성한 건물: Grounded 는 바닥 층 전부(오름차순), Supports 는 SupportedBy 의 역",
			function()
				local idx = M.index(box(24, 24, 3)) -- 층당 11
				expect(#idx.Grounded).toBe(11)
				expect(idx.Grounded[1]).toBe(1)
				expect(idx.Grounded[11]).toBe(11)
				for i = 1, idx.Count do
					for _, below in idx.SupportedBy[i] do
						local found = false
						for _, up in idx.Supports[below] do
							found = found or up == i
						end
						expect({ i, below, found }).toEqual({ i, below, true })
					end
				end
			end
		)
	end)

	t.describe("signature·specOfBuilding·specOfStructure", function()
		t.test("signature: 같은 크기·층수는 같은 키, 하나라도 다르면 다른 키", function()
			local a = { Name = "T", Width = 24, Depth = 30, Floors = 3, FloorHeight = 12 }
			expect(M.signature(a)).toBe(M.signature(copy(a)))
			for key, other in { Name = "U", Width = 25, Depth = 31, Floors = 4, FloorHeight = 10 } do
				local b = copy(a)
				b[key] = other
				expect({ key, M.signature(b) ~= M.signature(a) }).toEqual({ key, true })
			end
			local close = copy(a)
			close.Width = 24.00001 -- 소수 4자리 아래 차이는 같은 키
			expect(M.signature(close)).toBe(M.signature(a))
		end)

		t.test("specOfBuilding: 3a Building → spec", function()
			local spec = M.specOfBuilding({ Kind = "CityMid", Size = { w = 40, d = 36 }, Floors = 6, FloorHeight = 12 })
			expect(spec).toEqual({ Name = "CityMid", Width = 40, Depth = 36, Floors = 6, FloorHeight = 12 })
		end)

		t.test("specOfStructure: 층 수 = ceil(h / StructureFloorHeight), 층 높이 = h / 층 수", function()
			local spec = M.specOfStructure(GRID, { Kind = "Hq", Size = { w = 40, d = 40, h = 16 } })
			expect(spec.Name).toBe("Hq")
			expect({ spec.Width, spec.Depth, spec.Floors }).toEqual({ 40, 40, 2 })
			expect(spec.FloorHeight).toBe(8)
			local flat = M.specOfStructure(GRID, { Kind = "Runway", Size = { w = 1200, d = 60, h = 2 } })
			expect({ flat.Floors, flat.FloorHeight }).toEqual({ 1, 2 })
			local exact = M.specOfStructure(GRID, { Kind = "Tower", Size = { w = 24, d = 24, h = 36 } })
			expect({ exact.Floors, exact.FloorHeight }).toEqual({ 3, 12 })
			expect(function()
				M.specOfStructure({ StructureFloorHeight = 0 }, { Kind = "X", Size = { w = 1, d = 1, h = 1 } })
			end).toThrow()
		end)
	end)

	t.describe("좌표 변환(Yaw 규약 = StructureMelee)", function()
		local function pose(yaw)
			return { X = 10, Y = 2, Z = -5, Yaw = yaw }
		end

		t.test("Yaw 90: 로컬 +X 는 월드 -Z, 로컬 +Z 는 월드 +X", function()
			local worldX = M.toWorld(pose(90), { x = 5, y = 1, z = 0 })
			expect(nearVec(worldX, 10, 3, -10)).toBe(true)
			local worldZ = M.toWorld(pose(90), { x = 0, y = 0, z = 5 })
			expect(nearVec(worldZ, 15, 2, -5)).toBe(true)
			expect(nearVec(M.toLocal(pose(90), { x = 10, y = 3, z = -10 }), 5, 1, 0)).toBe(true)
		end)

		t.test("Yaw 0·90·180·270·임의: toWorld(toLocal(p)) = p, toLocal 은 정확한 0·±1 회전", function()
			for _, yaw in { 0, 90, 180, 270, -90, 450, 37.5 } do
				local p = { x = 31.25, y = 9, z = -17.5 }
				local back = M.toWorld(pose(yaw), M.toLocal(pose(yaw), p))
				expect({ yaw, nearVec(back, p.x, p.y, p.z) }).toEqual({ yaw, true })
			end
			expect(M.toLocal(pose(180), { x = 12, y = 2, z = -5 })).toEqual({ x = -2, y = 0, z = 0 }) -- 90 의 배수는 오차 없이 정확
			expect(M.toLocal(pose(270), { x = 10, y = 2, z = -3 })).toEqual({ x = 2, y = 0, z = -0 })
		end)

		t.test("toLocalDir: 평행이동 없이 회전만, y 는 그대로", function()
			local d = M.toLocalDir(pose(90), { x = 0, y = 0.5, z = -1 })
			expect(nearVec(d, 1, 0.5, 0)).toBe(true) -- 월드 북(-Z) = 로컬 +X
			expect(nearVec(M.toLocalDir(pose(0), { x = 3, y = 4, z = 5 }), 3, 4, 5)).toBe(true)
		end)

		t.test("toLocalBox: 90 의 배수는 정확, 임의 Yaw 는 보수적으로 감싼다", function()
			local box90 =
				M.toLocalBox(pose(90), { Center = { x = 10, y = 5, z = -5 }, Size = { x = 4, y = 6, z = 10 } })
			expect(nearVec(box90.Center, 0, 3, 0)).toBe(true)
			expect(nearVec(box90.Size, 10, 6, 4)).toBe(true)
			local box45 =
				M.toLocalBox(pose(45), { Center = { x = 10, y = 2, z = -5 }, Size = { x = 4, y = 6, z = 10 } })
			expect(near(box45.Size.x, 2 * 0.70710678 * 7)).toBe(true)
			expect(near(box45.Size.z, box45.Size.x)).toBe(true)
			expect(nearVec(box45.Center, 0, 0, 0)).toBe(true)
		end)

		t.test("worldBoundsXZ: 로컬 경계의 월드 외접 상자(공간 색인 등록용)", function()
			local b0 = M.worldBoundsXZ(pose(0), { x = 20, y = 12, z = 10 })
			expect(b0).toEqual({ MinX = 0, MinZ = -10, MaxX = 20, MaxZ = 0 })
			local b90 = M.worldBoundsXZ(pose(90), { x = 20, y = 12, z = 10 })
			expect(b90).toEqual({ MinX = 5, MinZ = -15, MaxX = 15, MaxZ = 5 })
			local b45 = M.worldBoundsXZ(pose(45), { x = 20, y = 12, z = 10 })
			expect(near(b45.MaxX - b45.MinX, 2 * 0.70710678 * 15)).toBe(true)
		end)

		t.test("boundsDistance: 건물 경계 상자까지 최단 거리(안 0·비유한 huge)", function()
			local size = { x = 20, y = 10, z = 10 }
			expect(M.boundsDistance(size, { x = 0, y = 5, z = 0 })).toBe(0)
			expect(M.boundsDistance(size, { x = 10, y = 10, z = 5 })).toBe(0) -- 경계 위
			expect(M.boundsDistance(size, { x = 15, y = 5, z = 0 })).toBe(5)
			expect(near(M.boundsDistance(size, { x = 13, y = 13, z = 0 }), math.sqrt(18))).toBe(true)
			expect(M.boundsDistance(size, { x = 0, y = -2, z = 0 })).toBe(2) -- 바닥 아래
			expect(M.boundsDistance(size, { x = 0, y = 5, z = -9 })).toBe(4)
			expect(M.boundsDistance(size, { x = 0 / 0, y = 0, z = 0 })).toBe(math.huge)
			expect(M.boundsDistance(size, { x = math.huge, y = 0, z = 0 })).toBe(math.huge)
		end)
	end)
end
