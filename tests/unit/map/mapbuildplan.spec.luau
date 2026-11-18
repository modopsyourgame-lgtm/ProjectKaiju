--!nonstrict
-- 3b단계 build-logic: MapBuildPlan(계획 → 파트 레코드). 계약: docs/stages/stage-3b.md §3.2, 결정 D-072.
-- 사양: "3D 모델 디자인은 전부 회색 박스/원기둥 플레이스홀더에 이름표를 단다(건물·도로·나무는 수가 많아 끈다)" / "도로가 도시·마을·기지를 잇는다".
-- ① 손으로 만든 작은 계획(높이 격자 없음 = 옛 평지 기대가 그대로)으로 규칙의 정확한 값을, ② 기울어진 합성 높이 격자·도로 단면을 넣은 작은 계획으로 높이 지형(2단계, D-377)의 규칙을,
-- ③ 기본 설정 전체 계획으로 불변식(개수·유일성·높이·폴더·도로 단면 추종)을 검사한다.
-- 높이 지형의 정답은 이 파일이 따로 계산한다(격자 쌍선형 보간·Douglas-Peucker·도로 조각 배치를 모듈과 별개로 다시 적었다).
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local MapBuildPlan = t.load("shared/Logic/MapBuildPlan")
	local MapPlan = t.load("shared/Logic/MapPlan")
	local MapHeight = t.load("shared/Logic/MapHeight")
	local PlanHash = t.load("shared/Logic/PlanHash")
	local MapBuild = t.load("shared/Config/MapBuild")
	local Kinds = t.load("shared/Data/MapKinds")
	local Assets = t.load("shared/Assets/Map")
	local Names = t.load("shared/Names")
	local expect = t.expect

	local DEPS = { Kinds = Kinds, Assets = Assets, Names = Names, MapHeight = MapHeight }
	local PARTS = MapBuild.Parts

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

	-- 기본 설정 전체 계획은 다른 plan 스펙과 한 번만 만들어 공유한다(Plan, Seconds, Marks, FinishedAt)
	-- selene: allow(global_usage)
	local function getFull()
		local store = _G.__ProjectKaijuMapPlanSpecCache
		if store == nil then
			store = {}
			_G.__ProjectKaijuMapPlanSpecCache = store
		end
		if store.full == nil then
			local startedAt = os.clock()
			local marks = {}
			local plan = MapPlan.build(TestConfig.default(), {
				Kit = Kit,
				Progress = function(phase)
					table.insert(marks, { Phase = phase, At = os.clock() })
				end,
			})
			local finishedAt = os.clock()
			store.full = { Plan = plan, Seconds = finishedAt - startedAt, Marks = marks, FinishedAt = finishedAt }
		end
		return store.full.Plan
	end

	-- 손으로 만든 작은 계획(지면 20, 수면 16, 한 변 1000)
	local function miniPlan()
		return {
			Hash = "TESTHASH",
			Size = 1000,
			GroundY = 20,
			WaterY = 16,
			Buildings = {
				{
					Id = "CD1-0001",
					Kind = "CityMid",
					Center = { x = 100, z = -50 },
					Yaw = 90,
					Size = { w = 40, d = 30 },
					Height = 90,
					Zone = "CD1",
				},
				{
					Id = "T01-H01",
					Kind = "House",
					Center = { x = -200, z = 70 },
					Yaw = 0,
					Size = { w = 13, d = 13 },
					Height = 15,
					Zone = "T01",
				},
			},
			Roads = {
				Segments = {
					{ Id = "RA00001", Kind = "Arterial", A = { x = 0, z = 0 }, B = { x = 0, z = -100 }, Width = 20 },
					{ Id = "RA00002", Kind = "Arterial", A = { x = 0, z = 0 }, B = { x = 100, z = 0 }, Width = 20 },
					{
						Id = "CS:CD1-0001",
						Kind = "CityStreet",
						A = { x = 10, z = 10 },
						B = { x = 10, z = 60 },
						Width = 12,
					},
					{ Id = "TS:T01", Kind = "TownStreet", A = { x = -300, z = 0 }, B = { x = -250, z = 0 }, Width = 8 },
				},
				Bridges = {
					{
						Id = "BR001",
						A = { x = 0, z = -100 },
						B = { x = 0, z = -200 },
						Width = 20,
						Length = 100,
						RiverId = "R1",
						EdgeId = "RE001",
					},
				},
			},
			Trees = { { x = -400, z = 0, h = 20, d = 4 }, { x = 499, z = 499, h = 12, d = 3 } },
			Bases = {
				{
					Id = "B01",
					Structures = {
						{
							Id = "B01/Hq",
							Kind = "Hq",
							Center = { x = 300, z = 300 },
							Yaw = 180,
							Size = { w = 40, d = 40, h = 16 },
							MaxHp = 1,
						},
					},
					SpawnPads = {
						{
							Id = "B01/SP01",
							Kind = "Soldier",
							Center = { x = 310, z = 310 },
							Yaw = 90,
							Size = { w = 20, d = 20 },
						},
					},
					SummonPads = {
						{
							Id = "B01/SM01",
							Kind = "Air",
							Center = { x = 340, z = 310 },
							Yaw = 0,
							Size = { w = 40, d = 40 },
						},
					},
					ShipSpawns = { { Id = "B01/SH01", Center = { x = 600, z = 300 }, Yaw = 270 } },
					AntiAirSlots = { { Id = "B01/AA01", Center = { x = 280, z = 280 }, Yaw = 0 } },
				},
			},
		}
	end

	local function build(plan, cfg, deps, step)
		return MapBuildPlan.build(cfg or MapBuild, plan or miniPlan(), deps or DEPS, step)
	end

	local function byId(result)
		local map = {}
		for _, record in result.Records do
			map[record.Id] = record
		end
		return map
	end

	----------------------------------------------------------------------
	-- 높이 지형의 정답 계산(모듈과 별개): 격자 쌍선형, 건물 부지 최저점, Douglas-Peucker, 도로 조각 배치
	----------------------------------------------------------------------
	local function gridCell(grid, col, row)
		col, row = math.clamp(col, 0, grid.Cols - 1), math.clamp(row, 0, grid.Rows - 1)
		local at = (row * grid.Cols + col) * 2 + 1
		return (string.byte(grid.Data, at) + string.byte(grid.Data, at + 1) * 256) * grid.Unit
	end

	-- 점 (x, z) 의 지면 높이(GroundY 기준): 격자 칸 중심 사이 쌍선형 보간을 uint16 바이트에서 직접 읽어 계산
	local function gridHeight(grid, x, z)
		local fx = (x - grid.OriginX) / grid.CellSize - 0.5
		local fz = (z - grid.OriginZ) / grid.CellSize - 0.5
		local c0, r0 = math.floor(fx), math.floor(fz)
		local tx, tz = fx - c0, fz - r0
		local top = gridCell(grid, c0, r0) * (1 - tx) + gridCell(grid, c0 + 1, r0) * tx
		local bottom = gridCell(grid, c0, r0 + 1) * (1 - tx) + gridCell(grid, c0 + 1, r0 + 1) * tx
		return top * (1 - tz) + bottom * tz
	end

	-- 건물 부지 다섯 점(중심·네 모서리; Yaw 90/270 은 가로·세로 교환)의 지면 높이 중 최솟값
	local function footprintLow(grid, b)
		local hw, hd = b.Size.w / 2, b.Size.d / 2
		if b.Yaw % 180 == 90 then
			hw, hd = hd, hw
		end
		local low = gridHeight(grid, b.Center.x, b.Center.z)
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				low = math.min(low, gridHeight(grid, b.Center.x + sx * hw, b.Center.z + sz * hd))
			end
		end
		return low
	end

	local function round2(value)
		local rounded = math.floor(value * 100 + 0.5) / 100
		return if rounded == 0 then 0 else rounded
	end

	-- 단면 정점 목록 → 높이 허용오차 안에서 직선으로 합친 정점(Douglas-Peucker 재귀판. 양 끝은 남긴다)
	local function simplifyModel(points, tolerance)
		local n = #points
		local keep = { [1] = true, [n] = true }
		local function visit(first, last)
			local pa, pb = points[first], points[last]
			local dx, dz = pb.x - pa.x, pb.z - pa.z
			local len2 = dx * dx + dz * dz
			local worst, worstIndex = 0, nil
			for k = first + 1, last - 1 do
				local p = points[k]
				local u = if len2 > 0 then ((p.x - pa.x) * dx + (p.z - pa.z) * dz) / len2 else 0
				local err = math.abs(p.y - (pa.y + (pb.y - pa.y) * u))
				if err > worst then
					worst, worstIndex = err, k
				end
			end
			if worstIndex ~= nil and worst > tolerance then
				keep[worstIndex] = true
				visit(first, worstIndex)
				visit(worstIndex, last)
			end
		end
		if n > 2 then
			visit(1, n)
		end
		local result = {}
		for k = 1, n do
			if keep[k] then
				table.insert(result, points[k])
			end
		end
		return result
	end

	-- 선분·다리 하나가 만들어야 하는 레코드들(진행 방향 순). spec = { Id, A, B, Width, Profile?, MidHeight, Thickness, TopOffset, Extend,
	--   LengthOverride?, GroundY, MaxLength, Tolerance }. 단면이 없으면 중점 높이(MidHeight)의 수평 한 조각.
	local function expectedRoad(spec)
		local points
		if spec.Profile ~= nil and #spec.Profile >= 2 then
			points = simplifyModel(spec.Profile, spec.Tolerance)
		else
			points = {
				{ x = spec.A.x, z = spec.A.z, y = spec.MidHeight },
				{ x = spec.B.x, z = spec.B.z, y = spec.MidHeight },
			}
		end
		local list = {}
		local count = #points - 1
		for k = 1, count do
			local a, b = points[k], points[k + 1]
			local dx, dz, dy = b.x - a.x, b.z - a.z, b.y - a.y
			local run = math.sqrt(dx * dx + dz * dz)
			local length3 = math.sqrt(run * run + dy * dy)
			local ux, uy, uz = dx / length3, dy / length3, dz / length3
			local startExtend = if k == 1 then spec.Extend else 0
			local endExtend = if k == count then spec.Extend else 0
			local base = length3
			if count == 1 and spec.LengthOverride ~= nil and dy == 0 then
				base = spec.LengthOverride
			end
			local total = base + startExtend + endExtend
			local shift = (endExtend - startExtend) / 2
			local center = {
				x = (a.x + b.x) / 2 + ux * shift,
				y = spec.GroundY + (a.y + b.y) / 2 + spec.TopOffset - spec.Thickness / 2 + uy * shift,
				z = (a.z + b.z) / 2 + uz * shift,
			}
			local pieceId = if count == 1 then spec.Id else string.format("%s#%d", spec.Id, k)
			local parts = math.max(1, math.ceil(total / spec.MaxLength))
			for n = 1, parts do
				local offset = if parts == 1 then 0 else -total / 2 + (n - 0.5) * (total / parts)
				table.insert(list, {
					Id = if parts == 1 then pieceId else string.format("%s#%d", pieceId, n),
					Pos = { x = center.x + ux * offset, y = center.y + uy * offset, z = center.z + uz * offset },
					Yaw = round2(math.deg(math.atan2(-dx, -dz)) % 360) % 360,
					Pitch = if math.abs(dy) > 0 then round2(math.deg(math.atan2(dy, run))) else nil,
					Size = { x = spec.Width, y = spec.Thickness, z = total / parts },
					Direction = { x = ux, y = uy, z = uz },
				})
			end
		end
		return list
	end

	-- 레코드가 가리키는 진행 방향 단위 벡터: CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0) 의 앞(-Z) 방향
	local function forwardOf(record)
		local yaw, pitch = math.rad(record.Yaw), math.rad(record.Pitch or 0)
		return {
			x = -math.cos(pitch) * math.sin(yaw),
			y = math.sin(pitch),
			z = -math.cos(pitch) * math.cos(yaw),
		}
	end

	-- 레코드 중심선(길이 축)의 양 끝점(월드)
	local function endpointsOf(record)
		local f = forwardOf(record)
		local half = record.Size.z / 2
		return {
			x = record.Pos.x - f.x * half,
			y = record.Pos.y - f.y * half,
			z = record.Pos.z - f.z * half,
		}, {
			x = record.Pos.x + f.x * half,
			y = record.Pos.y + f.y * half,
			z = record.Pos.z + f.z * half,
		}
	end

	-- 두 점이 같은가. 레코드의 방향은 Yaw·Pitch 를 소수 2자리(0.005° ≈ 9e-5 라디안)로 반올림해서 담으므로, 조각 끝점을 방향에서 거꾸로 구하면
	-- 조각 반길이 × 2e-4 정도의 오차가 생긴다. tolerance 를 안 주면 짧은 조각용 0.02 를 쓴다(연장 10 studs 가 빠지거나 두 번 들어가면 잡힌다).
	local function expectSamePoint(a, b, label, tolerance)
		local limit = tolerance or 0.02
		for _, axis in { "x", "y", "z" } do
			if math.abs(a[axis] - b[axis]) > limit then
				error(
					string.format(
						"%s: %s 좌표가 다르다(%.6f ≠ %.6f, 허용 %.4f)",
						label,
						axis,
						a[axis],
						b[axis],
						limit
					)
				)
			end
		end
	end

	-- 기대 레코드(model)와 실제 레코드를 한 필드씩 비교
	local function expectRecordMatches(record, model)
		expect(record ~= nil).toBe(true)
		expect(record.Pos.x).toBeNear(model.Pos.x, 1e-6)
		expect(record.Pos.y).toBeNear(model.Pos.y, 1e-6)
		expect(record.Pos.z).toBeNear(model.Pos.z, 1e-6)
		expect(record.Yaw).toBe(model.Yaw)
		expect(record.Pitch).toBe(model.Pitch)
		expect(record.Size.x).toBeNear(model.Size.x, 1e-9)
		expect(record.Size.y).toBeNear(model.Size.y, 1e-9)
		expect(record.Size.z).toBeNear(model.Size.z, 1e-6)
	end

	-- 계획의 선분(isBridge = false) 또는 다리(true) 하나의 expectedRoad 입력(parts = Config.MapBuild.Parts)
	local function roadSpecFor(plan, item, isBridge, parts)
		local grid = if plan.Terrain ~= nil then plan.Terrain.Height else nil
		local assetId = if isBridge then Kinds.BridgeAsset else Kinds.RoadKinds[item.Kind].Asset
		local chord = math.sqrt((item.B.x - item.A.x) ^ 2 + (item.B.z - item.A.z) ^ 2)
		return {
			Id = item.Id,
			A = item.A,
			B = item.B,
			Width = item.Width,
			Profile = if plan.Roads.Profiles ~= nil then plan.Roads.Profiles[item.Id] else nil,
			MidHeight = if grid ~= nil
				then gridHeight(grid, (item.A.x + item.B.x) / 2, (item.A.z + item.B.z) / 2)
				else 0,
			Thickness = Assets[assetId].Size[2],
			TopOffset = if isBridge then parts.BridgeTopOffset else parts.RoadTopOffset,
			Extend = if isBridge then 0 else item.Width * parts.RoadEndExtend,
			LengthOverride = if isBridge then (item.Length or chord) else nil,
			GroundY = plan.GroundY,
			MaxLength = parts.MaxPartLength,
			Tolerance = parts.ProfileTolerance,
		}
	end

	t.describe("작은 계획: 정확한 값", function()
		local result = build()
		local rec = byId(result)

		t.test(
			"레코드 수 = 계획 개체 수(건물 2 + 선분 4 + 다리 1 + 나무 2 + 구조물 1 + 패드·방공·표식 4)",
			function()
				expect(#result.Records).toBe(14)
				expect(result.Stats.Parts).toBe(14)
				expect(result.PlanHash).toBe("TESTHASH")
			end
		)

		t.test("건물 중심 y = GroundY + 높이 / 2, 크기 (w, 높이, d), Yaw·위치 그대로", function()
			local b = rec["CD1-0001"]
			expect(b.Pos).toEqual({ x = 100, y = 20 + 45, z = -50 })
			expect(b.Size).toEqual({ x = 40, y = 90, z = 30 })
			expect(b.Yaw).toBe(90)
			expect(b.Asset).toBe(Kinds.BuildingKinds.CityMid.Asset)
			expect(rec["T01-H01"].Pos.y).toBe(20 + 7.5)
		end)

		t.test(
			"건물·집: 폴더 Buildings/<구역·마을>, 이름 = 계획 Id, 속성 BuildingId, 태그 MapBuilding, 이름표 없음",
			function()
				local b = rec["CD1-0001"]
				expect(b.Folder).toBe("Buildings/CD1")
				expect(rec["T01-H01"].Folder).toBe("Buildings/T01")
				expect(b.Name).toBe("CD1-0001")
				expect(b.Attrs).toEqual({ [Names.Attr.BuildingId] = "CD1-0001" })
				expect(b.Tags).toEqual({ Names.Tag.MapBuilding })
				expect(b.Label).toBeNil()
				expect(b.CanCollide).toBe(true)
				expect(b.CastShadow).toBe(PARTS.CastShadowBuildings)
			end
		)

		t.test("도로 윗면 = GroundY + RoadTopOffset (중심 y = 윗면 - 두께 / 2)", function()
			local thickness = Assets.MapRoad_Segment.Size[2]
			for _, id in { "RA00001", "RA00002", "CS:CD1-0001", "TS:T01" } do
				local r = rec[id]
				expect(r.Size.y).toBe(thickness)
				expect(r.Pos.y + r.Size.y / 2).toBeNear(20 + PARTS.RoadTopOffset, 1e-9)
			end
		end)

		t.test("도로 선분: 길이에 폭 × RoadEndExtend × 2 를 더하고 중점·진행 방향 Yaw", function()
			local north = rec["RA00001"] -- (0,0) → (0,-100): 북쪽, Yaw 0
			expect(north.Pos.x).toBe(0)
			expect(north.Pos.z).toBe(-50)
			expect(north.Size.x).toBe(20)
			expect(north.Size.z).toBeNear(100 + 20 * PARTS.RoadEndExtend * 2, 1e-9)
			expect(north.Yaw).toBe(0)
			local east = rec["RA00002"] -- (0,0) → (100,0): 동쪽, Yaw 270
			expect(east.Pos.x).toBe(50)
			expect(east.Yaw).toBe(270)
			expect(rec["CS:CD1-0001"].Yaw).toBe(180) -- (10,10) → (10,60): 남쪽
			expect(rec["TS:T01"].Yaw).toBe(270)
			expect(rec["CS:CD1-0001"].Size.z).toBeNear(50 + 12 * PARTS.RoadEndExtend * 2, 1e-9)
		end)

		t.test(
			"도로 폴더는 종류별(Roads/Arterial·CityStreet·TownStreet), 속성·태그 없음, 그림자 설정을 따른다",
			function()
				expect(rec["RA00001"].Folder).toBe("Roads/Arterial")
				expect(rec["CS:CD1-0001"].Folder).toBe("Roads/CityStreet")
				expect(rec["TS:T01"].Folder).toBe("Roads/TownStreet")
				for _, id in { "RA00001", "CS:CD1-0001", "BR001" } do
					expect(rec[id].Attrs).toBeNil()
					expect(rec[id].Tags).toBeNil()
					expect(rec[id].Label).toBeNil()
					expect(rec[id].CastShadow).toBe(PARTS.CastShadowRoads)
				end
			end
		)

		t.test(
			"다리: 윗면 = GroundY + BridgeTopOffset(도로보다 높다), 길이는 늘리지 않는다, 폴더 Roads/Bridges",
			function()
				local bridge = rec["BR001"]
				expect(bridge.Folder).toBe("Roads/Bridges")
				expect(bridge.Pos.y + bridge.Size.y / 2).toBeNear(20 + PARTS.BridgeTopOffset, 1e-9)
				expect(bridge.Size.z).toBe(100)
				expect(bridge.Size.x).toBe(20)
				expect(bridge.Pos.z).toBe(-150)
				expect(bridge.Yaw).toBe(0)
				expect(bridge.Pos.y + bridge.Size.y / 2).toBeGreaterThan(
					rec["RA00001"].Pos.y + rec["RA00001"].Size.y / 2
				)
			end
		)

		t.test(
			"나무: 중심 y = GroundY + 높이 / 2, 크기 (지름, 높이, 지름), 이름 Tree%05d, 위치 격자 폴더",
			function()
				local a, b = rec["Tree00001"], rec["Tree00002"]
				expect(a.Pos).toEqual({ x = -400, y = 30, z = 0 })
				expect(a.Size).toEqual({ x = 4, y = 20, z = 4 })
				expect(a.Name).toBe("Tree00001")
				expect(a.Asset).toBe(Kinds.TreeAsset)
				expect(a.Folder).toBe("Trees/G0_1") -- 열 floor((-400 + 500) / 500) = 0, 행 floor(500 / 500) = 1
				expect(b.Folder).toBe("Trees/G1_1") -- 499 + 500 = 999 → 1
				expect(b.Pos.y).toBe(26)
				expect(a.Label).toBeNil()
				expect(a.CastShadow).toBe(PARTS.CastShadowTrees)
			end
		)

		t.test(
			"기지 구조물: 폴더 Bases/<BaseId>, 이름은 접두를 뗀 이름, 속성 BaseId·StructureId, 태그, 이름표 = 구조물 Id",
			function()
				local hq = rec["B01/Hq"]
				expect(hq.Folder).toBe("Bases/B01")
				expect(hq.Name).toBe("Hq")
				expect(hq.Pos).toEqual({ x = 300, y = 20 + 8, z = 300 })
				expect(hq.Size).toEqual({ x = 40, y = 16, z = 40 })
				expect(hq.Yaw).toBe(180)
				expect(hq.Attrs).toEqual({ [Names.Attr.BaseId] = "B01", [Names.Attr.StructureId] = "B01/Hq" })
				expect(hq.Tags).toEqual({ Names.Tag.BaseStructure })
				expect(hq.Label).toBe("B01/Hq")
				expect(hq.CanCollide).toBe(true)
				expect(hq.CastShadow).toBe(true)
			end
		)

		t.test(
			"패드: 크기 = 패드 (가로, 세로) × 에셋 높이, 중심 y = GroundY + 높이 / 2, 속성 BaseId·PadId, 태그 BasePad, 이름표 = 패드 Id",
			function()
				local soldier, summon = rec["B01/SP01"], rec["B01/SM01"]
				expect(soldier.Name).toBe("SP01")
				expect(soldier.Size).toEqual({ x = 20, y = Assets.MapPad_Soldier.Size[2], z = 20 })
				expect(soldier.Pos.y).toBe(20 + Assets.MapPad_Soldier.Size[2] / 2)
				expect(summon.Size.x).toBe(40)
				expect(summon.Asset).toBe(Kinds.PadKinds.Air.Asset)
				expect(soldier.Attrs).toEqual({ [Names.Attr.BaseId] = "B01", [Names.Attr.PadId] = "B01/SP01" })
				expect(soldier.Tags).toEqual({ Names.Tag.BasePad })
				expect(soldier.Label).toBe("B01/SP01")
				expect(soldier.CanCollide).toBe(PARTS.CollidePads)
			end
		)

		t.test(
			"방공 자리: 에셋 크기, 지면 위 / 함선 표식: 수면 + ShipMarkerRaise 위, 충돌 = CollideShipMarkers",
			function()
				local aa, ship = rec["B01/AA01"], rec["B01/SH01"]
				expect(aa.Size).toEqual({ x = 8, y = 2, z = 8 })
				expect(aa.Pos.y).toBe(21)
				expect(aa.Asset).toBe(Kinds.PadKinds.AntiAir.Asset)
				expect(aa.CanCollide).toBe(PARTS.CollidePads)
				local shipHeight = Assets.MapPad_Ship.Size[2]
				expect(ship.Asset).toBe(Kinds.PadKinds.Ship.Asset)
				expect(ship.Pos.y).toBeNear(16 + PARTS.ShipMarkerRaise + shipHeight / 2, 1e-9)
				expect(ship.Pos.y - shipHeight / 2).toBeNear(16 + PARTS.ShipMarkerRaise, 1e-9) -- 밑면
				expect(ship.CanCollide).toBe(PARTS.CollideShipMarkers)
				expect(ship.Tags).toEqual({ Names.Tag.BasePad })
				expect(ship.Attrs[Names.Attr.PadId]).toBe("B01/SH01")
			end
		)
	end)

	t.describe("높이 지형(2단계, D-377): 합성 높이 격자·도로 단면을 넣은 작은 계획", function()
		-- 기울어진 평면 격자 h = 60 + 0.05 x + 0.025 z. 칸 중심 값이 0.25 의 배수라 포장(반올림)에서 오차가 없어서, 어디서나 쌍선형 보간 값 = 평면 식이다
		local function plane(x, z)
			return 60 + 0.05 * x + 0.025 * z
		end
		-- 골짜기 격자 h = 30 + 0.2 |x - 110| + 0.2 |z + 50|: (110, -50) 이 칸 중심이자 가장 낮은 곳
		local function valley(x, z)
			return 30 + 0.2 * math.abs(x - 110) + 0.2 * math.abs(z + 50)
		end
		local function makeGrid(heightFn)
			local cols = 70
			local values, water = {}, {}
			for row = 0, cols - 1 do
				for col = 0, cols - 1 do
					local i = row * cols + col + 1
					values[i] = heightFn(-590 + 20 * col, -590 + 20 * row) -- 칸 중심(원점 -600, 칸 20)
					water[i] = false
				end
			end
			return MapHeight.pack({
				OriginX = -600,
				OriginZ = -600,
				CellSize = 20,
				Cols = cols,
				Rows = cols,
				H = values,
				Water = water,
				Dist = {},
			}, 0.25)
		end

		-- 높이 계획: miniPlan + 격자 + 건물 몇 개 + 도로 단면(Plan.Roads.Profiles)
		local function heightPlan(heightFn)
			local plan = miniPlan()
			plan.Terrain = { Height = makeGrid(heightFn or plane) }
			table.insert(plan.Buildings, {
				Id = "CD1-0002",
				Kind = "CityLow",
				Center = { x = -100, z = 200 },
				Yaw = 0,
				Size = { w = 40, d = 30 },
				Height = 30,
				Zone = "CD1",
			})
			table.insert(plan.Buildings, {
				Id = "CD1-0003",
				Kind = "CityLow",
				Center = { x = 250, z = -300 },
				Yaw = 270,
				Size = { w = 40, d = 30 },
				Height = 30,
				Zone = "CD1",
			})
			table.insert(plan.Buildings, {
				Id = "CD1-0009",
				Kind = "CityLow",
				Center = { x = 110, z = -50 },
				Yaw = 0,
				Size = { w = 40, d = 30 },
				Height = 30,
				Zone = "CD1",
			})
			-- 긴 오르막 도로(5000 → 3D 길이 약 5001)와 긴 오르막 다리(4500), 두 겹 꺾인 다리
			table.insert(plan.Roads.Segments, {
				Id = "LONG",
				Kind = "Arterial",
				A = { x = -2500, z = 100 },
				B = { x = 2500, z = 100 },
				Width = 20,
			})
			table.insert(plan.Roads.Bridges, {
				Id = "BRLONG",
				A = { x = 50, z = 0 },
				B = { x = 50, z = 4500 },
				Width = 20,
				Length = 4500,
				RiverId = "R1",
				EdgeId = "RE002",
			})
			table.insert(plan.Roads.Bridges, {
				Id = "BRKINK",
				A = { x = -500, z = -400 },
				B = { x = -500, z = -200 },
				Width = 20,
				Length = 200,
				RiverId = "R1",
				EdgeId = "RE003",
			})
			plan.Roads.Profiles = {
				-- 중간에서 꺾이는 오르막(10 → 20) 뒤 평평: 두 조각
				RA00001 = { { x = 0, z = 0, y = 10 }, { x = 0, z = -50, y = 20 }, { x = 0, z = -100, y = 20 } },
				-- 거의 직선(칸마다 ±0.2 이내 흔들림, 5 → 5.25): ProfileTolerance(0.4) 안이라 한 조각
				RA00002 = {
					{ x = 0, z = 0, y = 5 },
					{ x = 20, z = 0, y = 5.25 },
					{ x = 40, z = 0, y = 4.9 },
					{ x = 60, z = 0, y = 5.3 },
					{ x = 80, z = 0, y = 5.05 },
					{ x = 100, z = 0, y = 5.25 },
				},
				LONG = { { x = -2500, z = 100, y = 0 }, { x = 2500, z = 100, y = 100 } },
				BR001 = { { x = 0, z = -100, y = 30 }, { x = 0, z = -150, y = 30 }, { x = 0, z = -200, y = 30 } },
				BRLONG = { { x = 50, z = 0, y = 0 }, { x = 50, z = 4500, y = 90 } },
				BRKINK = {
					{ x = -500, z = -400, y = 20 },
					{ x = -500, z = -300, y = 50 },
					{ x = -500, z = -200, y = 20 },
				},
			}
			return plan
		end

		local plan = heightPlan()
		local grid = plan.Terrain.Height
		local result = build(plan)
		local rec = byId(result)
		local GROUND = plan.GroundY

		t.test(
			"건물 중심 y = GroundY + 부지 다섯 점(중심·네 모서리)의 최저 지면 높이 + 높이 / 2",
			function()
				for _, b in plan.Buildings do
					local low = footprintLow(grid, b)
					expect(rec[b.Id].Pos.y).toBeNear(GROUND + low + b.Height / 2, 1e-9)
					expect(rec[b.Id].Pos.x).toBe(b.Center.x)
					expect(rec[b.Id].Pos.z).toBe(b.Center.z)
				end
				-- 손으로 계산한 값: CD1-0001(중심 (100, -50), 40 × 30, Yaw 90 → 가로·세로가 바뀌어 x ± 15, z ± 20): 최저점 (85, -70) → 60 + 4.25 - 1.75 = 62.5
				expect(rec["CD1-0001"].Pos.y).toBeNear(20 + 62.5 + 45, 1e-9)
				-- CD1-0002(Yaw 0, x ± 20, z ± 15): 최저점 (-120, 185) → 60 - 6 + 4.625 = 58.625
				expect(rec["CD1-0002"].Pos.y).toBeNear(20 + 58.625 + 15, 1e-9)
				-- CD1-0003(Yaw 270 → 교환, x ± 15, z ± 20): 최저점 (235, -320) → 60 + 11.75 - 8 = 63.75
				expect(rec["CD1-0003"].Pos.y).toBeNear(20 + 63.75 + 15, 1e-9)
			end
		)

		t.test(
			"경사 위 건물은 중심 높이가 아니라 최저점에 앉는다(밑면 < 중심 지면 높이, 네 모서리가 묻힌다)",
			function()
				local b = rec["CD1-0001"]
				local centerHeight = gridHeight(grid, 100, -50)
				expect(centerHeight).toBeNear(63.75, 1e-9)
				expect(b.Pos.y - b.Size.y / 2).toBeLessThan(GROUND + centerHeight - 1) -- 밑면은 중심 지면보다 1.25 낮다
				-- 밑면은 부지 다섯 점의 지면 이하다(경사가 있어도 모서리가 공중에 뜨지 않는다)
				for _, id in { "CD1-0001", "CD1-0002", "CD1-0003", "T01-H01" } do
					local r = rec[id]
					local hw, hd = r.Size.x / 2, r.Size.z / 2
					if r.Yaw % 180 == 90 then
						hw, hd = hd, hw
					end
					local bottom = r.Pos.y - r.Size.y / 2
					expect(bottom <= GROUND + gridHeight(grid, r.Pos.x, r.Pos.z) + 1e-9).toBe(true)
					for _, sx in { -1, 1 } do
						for _, sz in { -1, 1 } do
							expect(bottom <= GROUND + gridHeight(grid, r.Pos.x + sx * hw, r.Pos.z + sz * hd) + 1e-9).toBe(
								true
							)
						end
					end
				end
			end
		)

		t.test(
			"골짜기 격자: 중심이 가장 낮으면 중심 지면 높이에 앉는다(중심 = 칸 중심, 높이 30)",
			function()
				local valleyPlan = heightPlan(valley)
				local valleyRec = byId(build(valleyPlan))
				expect(gridHeight(valleyPlan.Terrain.Height, 110, -50)).toBeNear(30, 1e-9)
				expect(valleyRec["CD1-0009"].Pos.y).toBeNear(20 + 30 + 15, 1e-9)
				-- 같은 골짜기 격자의 다른 건물들도 모두 정답 계산(다섯 점 최저)과 같다
				for _, b in valleyPlan.Buildings do
					expect(valleyRec[b.Id].Pos.y).toBeNear(
						20 + footprintLow(valleyPlan.Terrain.Height, b) + b.Height / 2,
						1e-9
					)
				end
			end
		)

		t.test(
			"나무·기지 구조물·패드·방공 자리: 중심 y = GroundY + 중심 지면 높이 + 높이 / 2",
			function()
				expect(rec["Tree00001"].Pos.y).toBeNear(20 + plane(-400, 0) + 10, 1e-9) -- 40 → 70
				expect(rec["Tree00001"].Pos.y).toBeNear(70, 1e-9)
				expect(rec["Tree00002"].Pos.y).toBeNear(20 + plane(499, 499) + 6, 1e-9)
				expect(rec["B01/Hq"].Pos.y).toBeNear(20 + plane(300, 300) + 8, 1e-9) -- 82.5
				expect(rec["B01/Hq"].Pos.y).toBeNear(110.5, 1e-9)
				expect(rec["B01/SP01"].Pos.y).toBeNear(20 + plane(310, 310) + Assets.MapPad_Soldier.Size[2] / 2, 1e-9)
				expect(rec["B01/SM01"].Pos.y).toBeNear(20 + plane(340, 310) + Assets.MapPad_Air.Size[2] / 2, 1e-9)
				expect(rec["B01/AA01"].Pos.y).toBeNear(20 + plane(280, 280) + 1, 1e-9)
			end
		)

		t.test(
			"함선 소환 표식은 높이 격자와 상관없이 수면 기준이다(WaterY + ShipMarkerRaise + 높이 / 2)",
			function()
				local shipHeight = Assets.MapPad_Ship.Size[2]
				expect(rec["B01/SH01"].Pos.y).toBeNear(16 + PARTS.ShipMarkerRaise + shipHeight / 2, 1e-9)
			end
		)

		t.test(
			"도로 단면이 꺾이면 정점 사이마다 기울어진 조각(RA00001: 오르막 + 평지)",
			function()
				local up, flat = rec["RA00001#1"], rec["RA00001#2"]
				expect(rec["RA00001"]).toBeNil()
				-- 오르막: (0, 0, 10) → (0, -50, 20): 수평 50, 높이 10 → Pitch = atan(10 / 50) = 11.31°, 3D 길이 √2600 = 50.9902 + 시작 연장(폭 20 × 0.5 = 10)
				expect(up.Pitch).toBe(11.31)
				expect(up.Yaw).toBe(0)
				expect(up.Size.x).toBe(20)
				expect(up.Size.z).toBeNear(math.sqrt(2600) + 20 * PARTS.RoadEndExtend, 1e-9)
				-- 평지 조각: 기울기 없음(Pitch 필드 없음), 길이 50 + 끝 연장 10
				expect(flat.Pitch).toBeNil()
				expect(flat.Size.z).toBeNear(50 + 20 * PARTS.RoadEndExtend, 1e-9)
				expect(flat.Pos.y).toBeNear(20 + 20 + PARTS.RoadTopOffset - Assets.MapRoad_Segment.Size[2] / 2, 1e-9)
				expect(up.Folder).toBe("Roads/Arterial")
				expect(flat.Folder).toBe("Roads/Arterial")
				-- 위치·진행 방향·크기가 정답 계산과 같다
				local models = expectedRoad(roadSpecFor(plan, plan.Roads.Segments[1], false, PARTS))
				expect(#models).toBe(2)
				expectRecordMatches(up, models[1])
				expectRecordMatches(flat, models[2])
			end
		)

		t.test(
			"조각의 앞(-Z) 방향은 단면의 진행 방향(수평 방향 + 오르막 기울기)과 같다",
			function()
				local models = expectedRoad(roadSpecFor(plan, plan.Roads.Segments[1], false, PARTS))
				for k = 1, 2 do
					local f = forwardOf(rec["RA00001#" .. k])
					expect(f.x).toBeNear(models[k].Direction.x, 1e-3) -- Pitch 가 소수 2자리라 약간의 오차
					expect(f.y).toBeNear(models[k].Direction.y, 1e-3)
					expect(f.z).toBeNear(models[k].Direction.z, 1e-3)
				end
				-- 동쪽 도로(RA00002)는 Yaw 270, 오르막(+)이면 앞 방향의 y 가 양수
				local east = rec["RA00002"]
				expect(east.Yaw).toBe(270)
				expect(east.Pitch).toBeGreaterThan(0)
				expect(forwardOf(east).y).toBeGreaterThan(0)
				expect(forwardOf(east).x).toBeGreaterThan(0.99)
			end
		)

		t.test(
			"끝 연장은 단면 맨 끝 조각에만: 두 조각이 이음새에서 3차원으로 정확히 맞닿는다",
			function()
				local up, flat = rec["RA00001#1"], rec["RA00001#2"]
				local upStart, upEnd = endpointsOf(up)
				local flatStart, flatEnd = endpointsOf(flat)
				expectSamePoint(upEnd, flatStart, "RA00001 이음새")
				-- 시작 = 단면 첫 점(0, 0, 10)에서 진행 방향 반대로 연장(10)만큼, 끝 = 단면 끝 점(0, -100, 20)에서 진행 방향으로 연장만큼
				local models = expectedRoad(roadSpecFor(plan, plan.Roads.Segments[1], false, PARTS))
				local ext = 20 * PARTS.RoadEndExtend
				local lineY = 20 + PARTS.RoadTopOffset - Assets.MapRoad_Segment.Size[2] / 2 -- 단면 높이 → 중심선 y 의 오프셋(GroundY 포함)
				local d1, d2 = models[1].Direction, models[2].Direction
				expectSamePoint(
					upStart,
					{ x = 0 - d1.x * ext, y = lineY + 10 - d1.y * ext, z = 0 - d1.z * ext },
					"RA00001 시작 연장"
				)
				expectSamePoint(
					flatEnd,
					{ x = 0 + d2.x * ext, y = lineY + 20 + d2.y * ext, z = -100 + d2.z * ext },
					"RA00001 끝 연장"
				)
				-- 이음새에는 연장이 없다: 이음새 점 = 단면 중간 점(0, -50, 20)
				expectSamePoint(upEnd, { x = 0, y = lineY + 20, z = -50 }, "RA00001 이음새 위치")
			end
		)

		t.test(
			"거의 직선인 단면(허용오차 0.4 이내 흔들림)은 한 조각으로 합친다. Pitch = atan(0.25 / 100)",
			function()
				expect(rec["RA00002#1"]).toBeNil()
				local r = rec["RA00002"]
				expect(r.Pitch).toBe(0.14) -- atan2(0.25, 100) = 0.1432° → 소수 2자리
				expect(r.Size.z).toBeNear(math.sqrt(100 ^ 2 + 0.25 ^ 2) + 20 * PARTS.RoadEndExtend * 2, 1e-9)
				expectRecordMatches(r, expectedRoad(roadSpecFor(plan, plan.Roads.Segments[2], false, PARTS))[1])
			end
		)

		t.test(
			"ProfileTolerance 를 줄이면 같은 단면이 더 많은 조각으로 나뉘고(0.05), 아주 크면 한 조각이다",
			function()
				local fine = deepCopy(MapBuild)
				fine.Parts.ProfileTolerance = 0.05
				local fineRec = byId(build(plan, fine))
				expect(fineRec["RA00002"]).toBeNil() -- 여러 조각
				local pieces = 0
				for id in fineRec do
					if string.sub(id, 1, 8) == "RA00002#" then
						pieces += 1
					end
				end
				expect(pieces).toBeGreaterThan(1)
				local models = expectedRoad(roadSpecFor(plan, plan.Roads.Segments[2], false, fine.Parts))
				expect(#models).toBe(pieces)
				for _, model in models do
					expectRecordMatches(fineRec[model.Id], model)
				end
				local coarse = deepCopy(MapBuild)
				coarse.Parts.ProfileTolerance = 1000
				local coarseRec = byId(build(plan, coarse))
				expect(coarseRec["RA00001"] ~= nil).toBe(true) -- 꺾인 단면도 한 조각(양 끝 직선)
				expect(coarseRec["RA00001#1"]).toBeNil()
				expect(coarseRec["RA00001"].Pitch).toBe(round2(math.deg(math.atan2(10, 100))))
			end
		)

		t.test(
			"단면이 없는 선분(도시·마을 거리)은 중점 지면 높이의 수평 한 조각이다",
			function()
				local thickness = Assets.MapRoad_Segment.Size[2]
				for _, id in { "CS:CD1-0001", "TS:T01" } do
					local r = rec[id]
					expect(r.Pitch).toBeNil()
					expect(rec[id .. "#1"]).toBeNil()
					local seg
					for _, candidate in plan.Roads.Segments do
						if candidate.Id == id then
							seg = candidate
						end
					end
					local midHeight = gridHeight(grid, (seg.A.x + seg.B.x) / 2, (seg.A.z + seg.B.z) / 2)
					expect(r.Pos.y).toBeNear(GROUND + midHeight + PARTS.RoadTopOffset - thickness / 2, 1e-9)
				end
				expect(rec["CS:CD1-0001"].Pos.y).toBeNear(
					20 + plane(10, 35) + PARTS.RoadTopOffset - Assets.MapRoad_Segment.Size[2] / 2,
					1e-9
				)
			end
		)

		t.test(
			"다리(평평한 단면): Pitch 없음, 길이 = Length(연장 없음), 윗면 = GroundY + 단면 높이 + BridgeTopOffset",
			function()
				local b = rec["BR001"]
				expect(rec["BR001#1"]).toBeNil()
				expect(b.Pitch).toBeNil()
				expect(b.Size.z).toBe(100)
				expect(b.Pos.y + b.Size.y / 2).toBeNear(20 + 30 + PARTS.BridgeTopOffset, 1e-9)
				expect(b.Folder).toBe("Roads/Bridges")
			end
		)

		t.test(
			"다리(올라갔다 내려오는 단면): 두 조각의 Pitch 부호가 반대이고 이음새에서 맞닿는다",
			function()
				local up, down = rec["BRKINK#1"], rec["BRKINK#2"]
				expect(rec["BRKINK"]).toBeNil()
				expect(up.Yaw).toBe(180) -- 남쪽(+Z)으로 간다
				expect(up.Pitch).toBe(round2(math.deg(math.atan2(30, 100)))) -- 오르막 16.7°
				expect(down.Pitch).toBe(-round2(math.deg(math.atan2(30, 100))))
				expect(up.Size.z).toBeNear(math.sqrt(100 ^ 2 + 30 ^ 2), 1e-9) -- 3차원 길이, 다리는 연장 없음
				expect(down.Size.z).toBeNear(math.sqrt(100 ^ 2 + 30 ^ 2), 1e-9)
				local _, upEnd = endpointsOf(up)
				local downStart = endpointsOf(down)
				expectSamePoint(upEnd, downStart, "BRKINK 이음새")
				-- 이음새 = 단면 꼭짓점 (-500, -300, 50): 윗면 높이 = GroundY + 50 + BridgeTopOffset(중심선은 두께 / 2 아래)
				expectSamePoint(upEnd, {
					x = -500,
					y = 20 + 50 + PARTS.BridgeTopOffset - Assets.MapRoad_Bridge.Size[2] / 2,
					z = -300,
				}, "BRKINK 꼭짓점")
				local models = expectedRoad(roadSpecFor(plan, plan.Roads.Bridges[3], true, PARTS))
				expectRecordMatches(up, models[1])
				expectRecordMatches(down, models[2])
			end
		)

		t.test(
			"긴 오르막 도로·다리: 3차원 길이로 MaxPartLength 이하 조각이 되고 Pitch 가 같고 끊김 없이 이어진다",
			function()
				local MAX = PARTS.MaxPartLength
				-- 선분 LONG: 수평 5000, 높이 100 → 3D 길이 5000.9999 + 연장 20 → ceil(5021 / MaxPartLength) 조각
				local long = roadSpecFor(plan, plan.Roads.Segments[5], false, PARTS)
				local models = expectedRoad(long)
				local count = math.ceil((math.sqrt(5000 ^ 2 + 100 ^ 2) + 20) / MAX)
				expect(count).toBeGreaterThan(1)
				expect(#models).toBe(count)
				local pitch = round2(math.deg(math.atan2(100, 5000)))
				local previousEnd, previousHalf
				local sum = 0
				for n = 1, count do
					local r = rec["LONG#" .. n]
					expectRecordMatches(r, models[n])
					expect(r.Pitch).toBe(pitch)
					expect(r.Yaw).toBe(270)
					expect(r.Size.z <= MAX).toBe(true)
					local s, e = endpointsOf(r)
					if previousEnd ~= nil then
						expectSamePoint(
							s,
							previousEnd,
							"LONG 조각 " .. n,
							(previousHalf + r.Size.z / 2) * 2e-4 + 0.01
						)
					end
					previousEnd, previousHalf = e, r.Size.z / 2
					sum += r.Size.z
				end
				expect(rec["LONG#" .. (count + 1)]).toBeNil()
				expect(sum).toBeNear(math.sqrt(5000 ^ 2 + 100 ^ 2) + 20, 1e-6)
				-- 다리 BRLONG: 수평 4500, 높이 90 → 3D 길이 4500.9 (Length 4500 은 평평할 때만 쓴다), 연장 없음
				local bridgeModels = expectedRoad(roadSpecFor(plan, plan.Roads.Bridges[2], true, PARTS))
				expect(#bridgeModels).toBe(math.ceil(math.sqrt(4500 ^ 2 + 90 ^ 2) / MAX))
				local bridgeSum = 0
				for n = 1, #bridgeModels do
					local r = rec["BRLONG#" .. n]
					expectRecordMatches(r, bridgeModels[n])
					expect(r.Size.z <= MAX).toBe(true)
					bridgeSum += r.Size.z
				end
				expect(bridgeSum).toBeNear(math.sqrt(4500 ^ 2 + 90 ^ 2), 1e-6)
				expect(bridgeSum).toBeGreaterThan(4500)
			end
		)

		t.test("모든 레코드의 Size 축이 MaxPartLength 이하다(기울어진 긴 조각 포함)", function()
			for _, r in result.Records do
				expect(
					r.Size.x <= PARTS.MaxPartLength
						and r.Size.y <= PARTS.MaxPartLength
						and r.Size.z <= PARTS.MaxPartLength
				).toBe(true)
			end
		end)

		t.test(
			"Pitch 는 도로·다리 조각에만 있다(건물·나무·구조물·패드에는 없다)",
			function()
				for _, r in result.Records do
					local isRoad = string.sub(r.Folder, 1, 5) == "Roads"
					if not isRoad then
						expect(r.Pitch).toBeNil()
					end
				end
			end
		)

		t.test(
			"높이 격자가 있는데 deps.MapHeight 가 없으면 error(어느 의존성이 없는지 알려 준다)",
			function()
				expect(function()
					build(plan, nil, { Kinds = Kinds, Assets = Assets, Names = Names })
				end).toThrow("MapHeight")
			end
		)

		t.test(
			"Plan.Terrain 이 있어도 Height 가 없으면 평지(옛 규칙)다. 도로 단면만 있어도 조각은 기울어진다",
			function()
				local flatPlan = miniPlan()
				flatPlan.Terrain = {}
				local flatRec = byId(build(flatPlan))
				local oldRec = byId(build())
				for id, r in oldRec do
					expect(flatRec[id].Pos).toEqual(r.Pos)
					expect(flatRec[id].Pitch).toBeNil()
				end
				local sloped = miniPlan()
				sloped.Roads.Profiles = { RA00001 = { { x = 0, z = 0, y = 0 }, { x = 0, z = -100, y = 10 } } }
				local slopedRec = byId(build(sloped))
				expect(slopedRec["RA00001"].Pitch).toBe(round2(math.deg(math.atan2(10, 100))))
				expect(slopedRec["RA00002"].Pitch).toBeNil() -- 단면 없는 선분은 평지 수평
			end
		)

		t.test("높이 계획도 결정적이고 입력 계획을 바꾸지 않는다", function()
			local before = PlanHash.of(plan)
			local again = build(plan)
			expect(PlanHash.of(again)).toBe(PlanHash.of(result))
			expect(PlanHash.of(plan)).toBe(before)
		end)
	end)

	t.describe("교각(D-380): 합성 계획(높이 격자 없음 = 평지)", function()
		local DECK = Assets[Kinds.BridgeAsset].Size[2]
		-- 다리 BR001((0, -100) → (0, -200)) 아래 교각 셋. 일부러 Id 순서를 섞어 넣는다(결과는 Id 순서여야 한다). 윗면 = 상판 밑면, 바닥 = 물 바닥 - PierEmbed
		local function pierPlan()
			local plan = miniPlan()
			plan.Roads.Piers = {
				{
					Id = "BR001-P02",
					BridgeId = "BR001",
					x = 0,
					z = -170,
					Yaw = 0,
					Width = 14,
					Thickness = 8,
					Bottom = -30,
					Top = 12,
				},
				{
					Id = "BR001-P01",
					BridgeId = "BR001",
					x = 0,
					z = -130,
					Yaw = 0,
					Width = 14,
					Thickness = 8,
					Bottom = -24.5,
					Top = 10,
				},
				{
					Id = "BR001-P03",
					BridgeId = "BR001",
					x = 5.5,
					z = -190.25,
					Yaw = 270,
					Width = 11,
					Thickness = 6,
					Bottom = -18,
					Top = 15,
				},
			}
			return plan
		end
		local plan = pierPlan()
		local result = build(plan)
		local rec = byId(result)

		t.test(
			"교각 레코드 필드: Id·Name = 교각 Id, Folder Roads/Piers, Asset = Kinds.PierAsset, Pos·Size·Yaw·CanCollide·CastShadow",
			function()
				expect(Kinds.PierAsset).toBe("MapRoad_Pier")
				for _, pier in plan.Roads.Piers do
					local r = rec[pier.Id]
					expect(r ~= nil).toBe(true)
					expect(r.Id).toBe(pier.Id)
					expect(r.Name).toBe(pier.Id)
					expect(r.Folder).toBe("Roads/Piers")
					expect(r.Asset).toBe(Kinds.PierAsset)
					expect(r.Yaw).toBe(pier.Yaw)
					expect(r.Pitch).toBeNil()
					expect(r.Pos.x).toBe(pier.x)
					expect(r.Pos.z).toBe(pier.z)
					expect(r.Size.x).toBe(pier.Width)
					expect(r.Size.z).toBe(pier.Thickness)
					expect(r.CanCollide).toBe(true)
					expect(r.CastShadow).toBe(PARTS.CastShadowRoads)
					expect(r.Label).toBeNil()
					expect(r.Attrs).toBeNil()
					expect(r.Tags).toBeNil()
				end
			end
		)

		t.test(
			"교각 높이: 윗면 = GroundY + Top + BridgeTopOffset - 상판 두께, 바닥 = GroundY + Bottom - PierEmbed, 중심 y = 가운데, Size.y = 윗면 - 바닥",
			function()
				-- 손으로 계산한 값: P01 윗면 20 + 10 + 0.8 - 두께, 바닥 20 - 24.5 - 2
				local p1 = rec["BR001-P01"]
				local top1 = 20 + 10 + PARTS.BridgeTopOffset - DECK
				local bottom1 = 20 - 24.5 - PARTS.PierEmbed
				expect(p1.Pos.y + p1.Size.y / 2).toBeNear(top1, 1e-9)
				expect(p1.Pos.y - p1.Size.y / 2).toBeNear(bottom1, 1e-9)
				expect(p1.Size.y).toBeNear(top1 - bottom1, 1e-9)
				expect(p1.Pos.y).toBeNear((top1 + bottom1) / 2, 1e-9)
				for _, pier in plan.Roads.Piers do
					local r = rec[pier.Id]
					expect(r.Pos.y + r.Size.y / 2).toBeNear(20 + pier.Top + PARTS.BridgeTopOffset - DECK, 1e-9)
					expect(r.Pos.y - r.Size.y / 2).toBeNear(20 + pier.Bottom - PARTS.PierEmbed, 1e-9)
				end
				-- 교각이 깊을수록 길다: P02(바닥 -30, 윗면 +12)가 P03(바닥 -18, 윗면 +15)보다 높이가 크다
				expect(rec["BR001-P02"].Size.y).toBeGreaterThan(rec["BR001-P03"].Size.y)
			end
		)

		t.test(
			"PierEmbed 와 BridgeTopOffset 을 바꾸면 교각 바닥·윗면이 따라 바뀐다(코드에 값을 박지 않는다)",
			function()
				local cfg = deepCopy(MapBuild)
				cfg.Parts.PierEmbed = 5
				cfg.Parts.BridgeTopOffset = 3
				local r = byId(build(plan, cfg))["BR001-P01"]
				expect(r.Pos.y - r.Size.y / 2).toBeNear(20 - 24.5 - 5, 1e-9)
				expect(r.Pos.y + r.Size.y / 2).toBeNear(20 + 10 + 3 - DECK, 1e-9)
			end
		)

		t.test(
			"교각 수만큼 레코드가 늘고 Stats.ByGroup.Piers = 교각 수, 다른 그룹 수는 그대로다",
			function()
				local base = build()
				expect(#result.Records).toBe(#base.Records + 3)
				expect(result.Stats.Parts).toBe(#result.Records)
				expect(result.Stats.ByGroup.Piers).toBe(3)
				expect(base.Stats.ByGroup.Piers).toBe(0)
				for _, group in { "Buildings", "Roads", "Bridges", "Trees", "Structures", "Pads" } do
					expect(result.Stats.ByGroup[group]).toBe(base.Stats.ByGroup[group])
				end
				local sum = 0
				for _, count in result.Stats.ByGroup do
					sum += count
				end
				expect(sum).toBe(result.Stats.Parts)
			end
		)

		t.test(
			"교각이 없으면(Piers 가 nil 이거나 빈 표) 레코드도 폴더도 없고 옛 결과와 같다",
			function()
				local old = build()
				local empty = miniPlan()
				empty.Roads.Piers = {}
				local emptyResult = build(empty)
				for _, other in { old, emptyResult } do
					expect(other.Stats.ByGroup.Piers).toBe(0)
					expect(table.find(other.Folders, "Roads/Piers")).toBeNil()
					for _, r in other.Records do
						expect(r.Folder == "Roads/Piers").toBe(false)
					end
				end
				expect(PlanHash.of(emptyResult)).toBe(PlanHash.of(old))
				-- 교각이 없으면 교각 에셋·다리 에셋을 보지 않는다(옛 동작): Pier 에셋이 없어도 error 하지 않는다
				local assets = deepCopy(Assets)
				assets.MapRoad_Pier = nil
				expect(#build(nil, nil, { Kinds = Kinds, Assets = assets, Names = Names }).Records).toBe(14)
			end
		)

		t.test(
			"폴더 목록에 Roads/Piers 가 부모(Roads) 뒤, 이름 순서 자리에 나오고 레코드는 Id 순서다",
			function()
				expect(result.Folders).toEqual({
					"Bases",
					"Bases/B01",
					"Buildings",
					"Buildings/CD1",
					"Buildings/T01",
					"Roads",
					"Roads/Arterial",
					"Roads/Bridges",
					"Roads/CityStreet",
					"Roads/Piers",
					"Roads/TownStreet",
					"Trees",
					"Trees/G0_1",
					"Trees/G1_1",
				})
				expect(result.Stats.Folders).toBe(14)
				expect(table.find(result.Folders, "Roads")).toBeLessThan(table.find(result.Folders, "Roads/Piers"))
				-- 레코드: 폴더 순서 → 폴더 안에서 Id 오름차순. 교각 레코드는 한 덩어리로 P01 → P02 → P03
				local folderIndex = {}
				for i, folder in result.Folders do
					folderIndex[folder] = i
				end
				local piers = {}
				for i = 2, #result.Records do
					local a, b = result.Records[i - 1], result.Records[i]
					if a.Folder == b.Folder then
						expect(a.Id < b.Id).toBe(true)
					else
						expect(folderIndex[a.Folder] < folderIndex[b.Folder]).toBe(true)
					end
				end
				for _, r in result.Records do
					if r.Folder == "Roads/Piers" then
						table.insert(piers, r.Id)
					end
				end
				expect(piers).toEqual({ "BR001-P01", "BR001-P02", "BR001-P03" })
			end
		)

		t.test(
			"교각 입력 순서가 달라도 결과가 같다(결정적)이고 입력 계획을 고치지 않는다",
			function()
				local reversed = pierPlan()
				reversed.Roads.Piers = { plan.Roads.Piers[3], plan.Roads.Piers[1], plan.Roads.Piers[2] }
				expect(PlanHash.of(build(reversed))).toBe(PlanHash.of(result))
				local before = PlanHash.of(plan)
				build(plan)
				expect(PlanHash.of(plan)).toBe(before)
			end
		)

		t.test("step 은 교각 레코드에도 한 번씩 불린다", function()
			local calls = 0
			build(plan, nil, nil, function()
				calls += 1
			end)
			expect(calls).toBe(17)
		end)

		t.test("교각 Id 가 다른 레코드와 같으면 error(계획 전체에서 유일)", function()
			local dup = pierPlan()
			dup.Roads.Piers[1].Id = "BR001-P01" -- P02 가 P01 이 된다
			expect(function()
				build(dup)
			end).toThrow("BR001-P01")
		end)

		t.test("교각 높이가 0 이하(윗면 <= 바닥)이면 계획 불변식 오류", function()
			local flat = pierPlan()
			flat.Roads.Piers[2].Bottom = 40 -- 바닥이 상판 밑면보다 위
			expect(function()
				build(flat)
			end).toThrow("BR001-P01")
			expect(function()
				build(flat)
			end).toThrow("높이가 0 이하")
			-- 윗면이 바닥보다 낮아도 오류, 바닥을 충분히 내리면 통과한다
			local low = pierPlan()
			low.Roads.Piers = { low.Roads.Piers[2] }
			low.Roads.Piers[1].Top = -50
			low.Roads.Piers[1].Bottom = -10
			expect(function()
				build(low)
			end).toThrow("높이가 0 이하")
			low.Roads.Piers[1].Bottom = -60
			expect(build(low).Stats.ByGroup.Piers).toBe(1)
		end)

		t.test("Kinds.PierAsset 이 Assets 에 없으면 error(교각 Id 가 메시지에)", function()
			local assets = deepCopy(Assets)
			assets.MapRoad_Pier = nil
			expect(function()
				build(plan, nil, { Kinds = Kinds, Assets = assets, Names = Names })
			end).toThrow("MapRoad_Pier")
			expect(function()
				build(plan, nil, { Kinds = Kinds, Assets = assets, Names = Names })
			end).toThrow("BR001-P0")
		end)

		t.test(
			"높이 격자가 있어도 교각 높이는 계획의 Top·Bottom 으로 정해진다(격자 지면 높이를 쓰지 않는다)",
			function()
				local sloped = pierPlan()
				sloped.Terrain = {
					Height = MapHeight.pack({
						OriginX = -600,
						OriginZ = -600,
						CellSize = 20,
						Cols = 70,
						Rows = 70,
						H = (function()
							local values = {}
							for i = 1, 70 * 70 do
								values[i] = 50
							end
							return values
						end)(),
						Water = (function()
							local flags = {}
							for i = 1, 70 * 70 do
								flags[i] = false
							end
							return flags
						end)(),
						Dist = {},
					}, 0.25),
				}
				local r = byId(build(sloped))["BR001-P01"]
				expect(r.Pos.y + r.Size.y / 2).toBeNear(20 + 10 + PARTS.BridgeTopOffset - DECK, 1e-9)
				expect(r.Pos.y - r.Size.y / 2).toBeNear(20 - 24.5 - PARTS.PierEmbed, 1e-9)
			end
		)
	end)

	t.describe("설정을 따른다(코드에 값을 박지 않는다)", function()
		t.test("Parts 오프셋·충돌·그림자 값을 바꾸면 결과가 바뀐다", function()
			local cfg = deepCopy(MapBuild)
			cfg.Parts.RoadTopOffset = 1.5
			cfg.Parts.BridgeTopOffset = 2.5
			cfg.Parts.RoadEndExtend = 0
			cfg.Parts.ShipMarkerRaise = 1
			cfg.Parts.CollidePads = false
			cfg.Parts.CollideShipMarkers = true
			cfg.Parts.CastShadowRoads = true
			cfg.Parts.CastShadowBuildings = false
			cfg.Parts.CastShadowTrees = false
			cfg.Parts.TreeGroupSize = 250
			local rec = byId(build(nil, cfg))
			expect(rec["RA00001"].Pos.y + rec["RA00001"].Size.y / 2).toBeNear(21.5, 1e-9)
			expect(rec["BR001"].Pos.y + rec["BR001"].Size.y / 2).toBeNear(22.5, 1e-9)
			expect(rec["RA00001"].Size.z).toBe(100)
			expect(rec["B01/SH01"].Pos.y - Assets.MapPad_Ship.Size[2] / 2).toBeNear(17, 1e-9)
			expect(rec["B01/SH01"].CanCollide).toBe(true)
			expect(rec["B01/SP01"].CanCollide).toBe(false)
			expect(rec["B01/AA01"].CanCollide).toBe(false)
			expect(rec["RA00001"].CastShadow).toBe(true)
			expect(rec["CD1-0001"].CastShadow).toBe(false)
			expect(rec["Tree00001"].CastShadow).toBe(false)
			expect(rec["Tree00001"].Folder).toBe("Trees/G0_2") -- (-400 + 500) / 250 = 0.4 → 0, 500 / 250 = 2
		end)
	end)

	t.describe("긴 도로·다리는 MaxPartLength 이하 조각으로 나뉜다(Part.Size 2048 한계)", function()
		local MAX = PARTS.MaxPartLength
		local function longPlan()
			local plan = miniPlan()
			-- 동쪽으로 5000: (-2500, 100) → (2500, 100), 폭 20 → 늘린 길이 5000 + 20 = 5020
			table.insert(
				plan.Roads.Segments,
				{ Id = "LONG", Kind = "Arterial", A = { x = -2500, z = 100 }, B = { x = 2500, z = 100 }, Width = 20 }
			)
			-- 남쪽으로 4500 짜리 다리
			table.insert(plan.Roads.Bridges, {
				Id = "BRLONG",
				A = { x = 50, z = 0 },
				B = { x = 50, z = 4500 },
				Width = 20,
				Length = 4500,
				RiverId = "R1",
				EdgeId = "RE002",
			})
			return plan
		end
		local result = build(longPlan())
		local rec = byId(result)

		t.test("선분: 조각 수 = ceil(늘린 길이 / MaxPartLength), Id·이름 <Id>#n, 한 폴더", function()
			local count = math.ceil(5020 / MAX)
			expect(count).toBeGreaterThan(1)
			expect(rec["LONG"]).toBeNil()
			for n = 1, count do
				local r = rec["LONG#" .. n]
				expect(r ~= nil).toBe(true)
				expect(r.Name).toBe("LONG#" .. n)
				expect(r.Folder).toBe("Roads/Arterial")
				expect(r.Yaw).toBe(270)
				expect(r.Size.x).toBe(20)
				expect(r.Size.z).toBeNear(5020 / count, 1e-9)
				expect(r.Size.z <= MAX).toBe(true)
			end
			expect(rec["LONG#" .. (count + 1)]).toBeNil()
			expect(result.Stats.ByGroup.Roads).toBe(4 + count)
		end)

		t.test("선분: 조각이 끊김 없이 이어 붙고 양 끝 연장은 맨 끝 조각에만 있다", function()
			local count = math.ceil(5020 / MAX)
			local first, last = rec["LONG#1"], rec["LONG#" .. count]
			local pieceLength = 5020 / count
			-- 첫 조각의 시작 = A.x - 연장(10), 마지막 조각의 끝 = B.x + 연장(10)
			expect(first.Pos.x - first.Size.z / 2).toBeNear(-2500 - 10, 1e-6)
			expect(last.Pos.x + last.Size.z / 2).toBeNear(2500 + 10, 1e-6)
			for n = 2, count do
				local previous, current = rec["LONG#" .. (n - 1)], rec["LONG#" .. n]
				expect(current.Pos.x - current.Size.z / 2).toBeNear(previous.Pos.x + previous.Size.z / 2, 1e-6)
				expect(current.Pos.y).toBe(previous.Pos.y)
				expect(current.Pos.z).toBeNear(100, 1e-9)
			end
			expect(first.Size.z).toBeNear(pieceLength, 1e-9)
		end)

		t.test(
			"다리: 같은 식으로 나뉘고 길이 합 = Length(연장 없음), 윗면·폴더는 그대로",
			function()
				local count = math.ceil(4500 / MAX)
				expect(count).toBeGreaterThan(1)
				expect(rec["BRLONG"]).toBeNil()
				local sum = 0
				for n = 1, count do
					local r = rec["BRLONG#" .. n]
					expect(r.Folder).toBe("Roads/Bridges")
					expect(r.Yaw).toBe(180) -- 남쪽
					expect(r.Pos.y + r.Size.y / 2).toBeNear(20 + PARTS.BridgeTopOffset, 1e-9)
					expect(r.Size.z <= MAX).toBe(true)
					sum += r.Size.z
				end
				expect(sum).toBeNear(4500, 1e-6)
				expect(rec["BRLONG#1"].Pos.z - rec["BRLONG#1"].Size.z / 2).toBeNear(0, 1e-6)
				expect(rec["BRLONG#" .. count].Pos.z + rec["BRLONG#" .. count].Size.z / 2).toBeNear(4500, 1e-6)
			end
		)

		t.test("MAX 이하인 선분·다리는 Id 그대로 한 레코드(분할 없음)", function()
			for _, id in { "RA00001", "RA00002", "CS:CD1-0001", "TS:T01", "BR001" } do
				expect(rec[id] ~= nil).toBe(true)
				expect(rec[id .. "#1"]).toBeNil()
			end
		end)

		t.test("모든 레코드의 Size 축이 MaxPartLength 이하다", function()
			for _, r in result.Records do
				expect(r.Size.x <= MAX and r.Size.y <= MAX and r.Size.z <= MAX).toBe(true)
			end
		end)

		t.test("MaxPartLength 를 바꾸면 분할이 따라 바뀐다(코드에 값을 박지 않는다)", function()
			local cfg = deepCopy(MapBuild)
			cfg.Parts.MaxPartLength = 50 -- RA00001: 늘린 길이 120 → 3 조각
			local small = byId(build(nil, cfg))
			expect(small["RA00001"]).toBeNil()
			for n = 1, 3 do
				expect(small["RA00001#" .. n].Size.z).toBeNear(40, 1e-9)
			end
			expect(small["RA00001#2"].Pos.z).toBeNear(-50, 1e-9) -- 가운데 조각 중심 = 선분 중점
			expect(small["RA00001#1"].Pos.z).toBeNear(-50 + 40, 1e-9) -- 북쪽(-Z)으로 가므로 시작 조각은 +Z 쪽
		end)

		t.test("분할해도 입력 계획의 순서가 달라도 결과가 같다(결정적)", function()
			local a, b = longPlan(), longPlan()
			b.Roads.Segments = {
				b.Roads.Segments[5],
				b.Roads.Segments[1],
				b.Roads.Segments[3],
				b.Roads.Segments[2],
				b.Roads.Segments[4],
			}
			expect(PlanHash.of(build(a))).toBe(PlanHash.of(build(b)))
		end)
	end)

	t.describe("이름표는 ShowLabel 켜진 에셋만", function()
		t.test("ShowLabel = false 인 에셋(구조물·패드)은 Label 이 없고, 켜진 것은 있다", function()
			local assets = deepCopy(Assets)
			assets.MapBase_Hq.ShowLabel = false
			assets.MapPad_Soldier.ShowLabel = false
			assets.MapPad_Ship.ShowLabel = true
			local rec = byId(build(nil, nil, { Kinds = Kinds, Assets = assets, Names = Names }))
			expect(rec["B01/Hq"].Label).toBeNil()
			expect(rec["B01/SP01"].Label).toBeNil()
			expect(rec["B01/SM01"].Label).toBe("B01/SM01")
			expect(rec["B01/SH01"].Label).toBe("B01/SH01")
			expect(rec["B01/AA01"].Label).toBe("B01/AA01")
		end)

		t.test("ShowLabel 을 생략한 에셋은 켜진 것으로 본다(기본값 true)", function()
			local assets = deepCopy(Assets)
			assets.MapBase_Hq.ShowLabel = nil
			expect(byId(build(nil, nil, { Kinds = Kinds, Assets = assets, Names = Names }))["B01/Hq"].Label).toBe(
				"B01/Hq"
			)
		end)
	end)

	t.describe("폴더와 순서", function()
		local result = build()

		t.test(
			"폴더: 루트 4개는 항상, 부모가 먼저, 같은 부모 안에서 이름 오름차순(깊이 우선)",
			function()
				expect(result.Folders).toEqual({
					"Bases",
					"Bases/B01",
					"Buildings",
					"Buildings/CD1",
					"Buildings/T01",
					"Roads",
					"Roads/Arterial",
					"Roads/Bridges",
					"Roads/CityStreet",
					"Roads/TownStreet",
					"Trees",
					"Trees/G0_1",
					"Trees/G1_1",
				})
				expect(result.Stats.Folders).toBe(13)
			end
		)

		t.test("레코드: 폴더 순서 → 폴더 안에서 Id 오름차순", function()
			local folderIndex = {}
			for i, folder in result.Folders do
				folderIndex[folder] = i
			end
			for i = 2, #result.Records do
				local a, b = result.Records[i - 1], result.Records[i]
				if a.Folder == b.Folder then
					expect(a.Id < b.Id).toBe(true)
				else
					expect(folderIndex[a.Folder] < folderIndex[b.Folder]).toBe(true)
				end
			end
		end)

		t.test("빈 계획이어도 루트 폴더 4개만 있고 레코드는 없다", function()
			local empty = build({
				Hash = "E",
				Size = 1000,
				GroundY = 20,
				WaterY = 16,
				Buildings = {},
				Roads = { Segments = {}, Bridges = {} },
				Trees = {},
				Bases = {},
			})
			expect(empty.Folders).toEqual({ "Bases", "Buildings", "Roads", "Trees" })
			expect(#empty.Records).toBe(0)
			expect(empty.Stats.MaxPerFolder).toBe(0)
		end)

		t.test("입력 계획의 순서가 달라도(건물 목록 뒤집기) 결과는 같다", function()
			local plan = miniPlan()
			local reversed = miniPlan()
			reversed.Buildings = { plan.Buildings[2], plan.Buildings[1] }
			reversed.Roads.Segments =
				{ plan.Roads.Segments[4], plan.Roads.Segments[3], plan.Roads.Segments[2], plan.Roads.Segments[1] }
			expect(PlanHash.of(build(reversed))).toBe(PlanHash.of(build(plan)))
		end)

		t.test("입력 계획을 고치지 않는다", function()
			local plan = miniPlan()
			local before = PlanHash.of(plan)
			build(plan)
			expect(PlanHash.of(plan)).toBe(before)
		end)

		t.test("step 은 레코드마다 한 번 불린다(시간 분할 연결)", function()
			local calls = 0
			build(nil, nil, nil, function()
				calls += 1
			end)
			expect(calls).toBe(14)
		end)
	end)

	t.describe("계획 불변식 위반은 error", function()
		t.test("에셋 ID 가 Assets 에 없으면 error(종류·Id 가 메시지에)", function()
			local assets = deepCopy(Assets)
			assets.MapBuilding_CityMid = nil
			expect(function()
				build(nil, nil, { Kinds = Kinds, Assets = assets, Names = Names })
			end).toThrow("CD1-0001")
			local assets2 = deepCopy(Assets)
			assets2.MapPad_Ship = nil
			expect(function()
				build(nil, nil, { Kinds = Kinds, Assets = assets2, Names = Names })
			end).toThrow("B01/SH01")
		end)

		t.test("모르는 건물·도로 종류면 error", function()
			local plan = miniPlan()
			plan.Buildings[1].Kind = "Castle"
			expect(function()
				build(plan)
			end).toThrow("Castle")
			local plan2 = miniPlan()
			plan2.Roads.Segments[1].Kind = "Highway"
			expect(function()
				build(plan2)
			end).toThrow("Highway")
		end)

		t.test("길이 0 인 도로 선분·다리는 error", function()
			local plan = miniPlan()
			plan.Roads.Segments[1].B = { x = 0, z = 0 }
			expect(function()
				build(plan)
			end).toThrow("RA00001")
			local plan2 = miniPlan()
			plan2.Roads.Bridges[1].Length = 0
			expect(function()
				build(plan2)
			end).toThrow("BR001")
		end)

		t.test("같은 Id 가 두 번 나오면 error", function()
			local plan = miniPlan()
			plan.Buildings[2].Id = plan.Buildings[1].Id
			expect(function()
				build(plan)
			end).toThrow("중복")
		end)

		t.test(
			"같은 폴더 안에서 이름이 겹치면 error(접두를 뗀 이름이 같은 기지 구조물)",
			function()
				local plan = miniPlan()
				local twin = deepCopy(plan.Bases[1].Structures[1])
				twin.Id = "Hq" -- 접두가 없어서 이름이 그대로 "Hq" → "B01/Hq" 의 이름과 같다
				table.insert(plan.Bases[1].Structures, twin)
				expect(function()
					build(plan)
				end).toThrow("이름")
			end
		)
	end)

	t.describe("기본 설정 전체 계획(높이 지형)", function()
		local plan = getFull()
		local grid = plan.Terrain.Height
		local result = MapBuildPlan.build(MapBuild, plan, DEPS)

		-- 선분·다리마다 정답 계산(expectedRoad)이 내는 레코드 목록
		local function roadModels()
			local list = {}
			for _, seg in plan.Roads.Segments do
				list[seg.Id] =
					{ Item = seg, Bridge = false, Models = expectedRoad(roadSpecFor(plan, seg, false, PARTS)) }
			end
			for _, bridge in plan.Roads.Bridges do
				list[bridge.Id] =
					{ Item = bridge, Bridge = true, Models = expectedRoad(roadSpecFor(plan, bridge, true, PARTS)) }
			end
			return list
		end

		t.test("기본 계획에는 높이 격자와 도로 단면이 있다(이 스펙의 전제)", function()
			expect(grid ~= nil).toBe(true)
			expect(grid.Max).toBeGreaterThan(100)
			expect(next(plan.Roads.Profiles) ~= nil).toBe(true)
		end)

		t.test(
			"레코드 수 = 건물 + 도로·다리 조각(단면 정점 합침·긴 조각 분할 반영) + 교각 + 나무 + 구조물 + 패드·방공·표식",
			function()
				local want = #plan.Buildings + #plan.Trees + #plan.Roads.Piers
				for _, entry in roadModels() do
					want += #entry.Models
				end
				for _, base in plan.Bases do
					want += #base.Structures + #base.SpawnPads + #base.SummonPads + #base.AntiAirSlots + #base.ShipSpawns
				end
				expect(#result.Records).toBe(want)
				expect(result.PlanHash).toBe(plan.Hash)
			end
		)

		t.test("Id 는 계획 전체에서 유일하고 이름은 폴더 안에서 유일하다", function()
			local ids, names = {}, {}
			for _, r in result.Records do
				expect(ids[r.Id]).toBeNil()
				ids[r.Id] = true
				local key = r.Folder .. "\0" .. r.Name
				expect(names[key]).toBeNil()
				names[key] = true
			end
		end)

		t.test(
			"위치는 맵 안이고 파트 밑면은 지면 위다(건물 = 부지 최저점, 나무·구조물·패드 = 중심 지면 높이. 도로·다리·함선 표식은 수면 이상. 교각은 물 속에서 시작해 윗면이 상판 밑면이다)",
			function()
				local half = plan.Size / 2
				local buildings = {}
				for _, b in plan.Buildings do
					buildings[b.Id] = b
				end
				local piers = {}
				for _, pier in plan.Roads.Piers do
					piers[pier.Id] = pier
				end
				local deckThickness = Assets[Kinds.BridgeAsset].Size[2]
				for _, r in result.Records do
					expect(math.abs(r.Pos.x) <= half and math.abs(r.Pos.z) <= half).toBe(true)
					local bottom = r.Pos.y - r.Size.y / 2
					if r.Folder == "Roads/Piers" then
						-- 교각: 윗면 = 상판 밑면(GroundY + 상판 중심선 높이 + BridgeTopOffset - 상판 두께), 바닥 = 물 바닥 - PierEmbed. 물 속에서 시작해 수면 위로 올라간다
						local pier = piers[r.Id]
						expect(pier ~= nil).toBe(true)
						local top = r.Pos.y + r.Size.y / 2
						expect(top).toBeNear(plan.GroundY + pier.Top + PARTS.BridgeTopOffset - deckThickness, 1e-6)
						expect(bottom).toBeNear(plan.GroundY + pier.Bottom - PARTS.PierEmbed, 1e-6)
						expect(bottom).toBeLessThan(plan.WaterY)
						expect(top).toBeGreaterThan(plan.WaterY)
					elseif string.sub(r.Folder, 1, 5) ~= "Roads" and r.Asset ~= "MapPad_Ship" then
						local ground = plan.GroundY + gridHeight(grid, r.Pos.x, r.Pos.z)
						if buildings[r.Id] ~= nil then
							ground = plan.GroundY + footprintLow(grid, buildings[r.Id])
						end
						expect(math.abs(bottom - ground) < 1e-6).toBe(true)
					else
						expect(bottom >= plan.WaterY).toBe(true)
					end
				end
			end
		)

		t.test(
			"건물·집: 계획과 같은 위치·크기·Yaw, 중심 y = GroundY + 부지 다섯 점 최저 지면 높이 + 높이 / 2, 속성·태그",
			function()
				local rec = byId(result)
				for _, b in plan.Buildings do
					local r = rec[b.Id]
					expect(r.Pos.x).toBe(b.Center.x)
					expect(r.Pos.z).toBe(b.Center.z)
					expect(r.Pos.y).toBeNear(plan.GroundY + footprintLow(grid, b) + b.Height / 2, 1e-6)
					expect(r.Size.y).toBe(b.Height)
					expect(r.Size.x).toBe(b.Size.w)
					expect(r.Size.z).toBe(b.Size.d)
					expect(r.Yaw).toBe(b.Yaw)
					expect(r.Pitch).toBeNil()
					expect(r.Folder).toBe("Buildings/" .. b.Zone)
					expect(r.Attrs[Names.Attr.BuildingId]).toBe(b.Id)
					expect(r.Tags[1]).toBe(Names.Tag.MapBuilding)
					expect(r.Label).toBeNil()
				end
				expect(#plan.Buildings).toBeGreaterThan(0)
			end
		)

		t.test(
			"도로·다리: 모든 조각이 정답 배치(단면 합침·3차원 길이·Pitch·끝 연장은 맨 끝 조각만·윗면 오프셋)와 같다",
			function()
				local rec = byId(result)
				local pieces = 0
				for id, entry in roadModels() do
					local folder = if entry.Bridge then "Roads/Bridges" else "Roads/" .. entry.Item.Kind
					for _, model in entry.Models do
						local r = rec[model.Id]
						if r == nil then
							error("레코드가 없다: " .. model.Id .. " (선분·다리 " .. id .. ")")
						end
						expectRecordMatches(r, model)
						expect(r.Folder).toBe(folder)
						expect(r.Yaw >= 0 and r.Yaw < 360).toBe(true)
						pieces += 1
					end
				end
				expect(pieces).toBeGreaterThan(#plan.Roads.Segments)
			end
		)

		t.test(
			"도로·다리 조각은 끊김 없이 이어진다: 같은 선분의 이웃 조각이 3차원 끝점에서 맞닿는다(꺾인 단면의 이음새 포함)",
			function()
				local rec = byId(result)
				local joints = 0
				for _, entry in roadModels() do
					for k = 2, #entry.Models do
						local a, b = rec[entry.Models[k - 1].Id], rec[entry.Models[k].Id]
						local _, aEnd = endpointsOf(a)
						local bStart = endpointsOf(b)
						local tolerance = (a.Size.z / 2 + b.Size.z / 2) * 2e-4 + 0.01
						expectSamePoint(aEnd, bStart, entry.Item.Id .. " 조각 " .. k, tolerance)
						joints += 1
					end
				end
				expect(joints).toBeGreaterThan(50)
			end
		)

		t.test(
			"경사는 도로 최대 경사(Config.Map.Heights.Roads.MaxSlope) 이하다(조각 Pitch 는 정점 사이 직선의 기울기)",
			function()
				local limit = math.deg(math.atan(TestConfig.default().Heights.Roads.MaxSlope))
				local tilted, steepest = 0, 0
				for _, r in result.Records do
					if r.Pitch ~= nil then
						tilted += 1
						steepest = math.max(steepest, math.abs(r.Pitch))
						expect(math.abs(r.Pitch) <= limit + 0.011).toBe(true)
					end
				end
				expect(tilted).toBeGreaterThan(20) -- 높이 지형이라 기울어진 조각이 많다
				expect(steepest).toBeGreaterThan(1)
			end
		)

		t.test(
			"높이 지형의 도로는 평지 가정이 아니다: 윗면이 GroundY + 오프셋보다 20 이상 높은 조각이 있다(산·구릉·다리 상판)",
			function()
				local high = 0
				for _, r in result.Records do
					if string.sub(r.Folder, 1, 5) == "Roads" and r.Pos.y + r.Size.y / 2 > plan.GroundY + 20 then
						high += 1
					end
				end
				expect(high).toBeGreaterThan(0)
			end
		)

		t.test("모든 레코드의 Size 축이 MaxPartLength(= Part.Size 한계 2048 이하) 이하다", function()
			expect(PARTS.MaxPartLength).toBeLessThanOrEqual(2048)
			for _, r in result.Records do
				for _, axis in { r.Size.x, r.Size.y, r.Size.z } do
					expect(axis <= PARTS.MaxPartLength).toBe(true)
				end
			end
		end)

		t.test(
			"나무: 세워져 있고(밑면 = 중심 지면) 이름은 Plan.Trees 순서 번호, 폴더는 위치 격자와 일치",
			function()
				local rec = byId(result)
				local group = PARTS.TreeGroupSize
				for i, tree in plan.Trees do
					local r = rec[string.format("Tree%05d", i)]
					expect(r.Pos.y).toBeNear(plan.GroundY + gridHeight(grid, tree.x, tree.z) + tree.h / 2, 1e-6)
					expect(r.Size.y).toBe(tree.h)
					expect(r.Size.x).toBe(tree.d)
					local col = math.floor((tree.x + plan.Size / 2) / group)
					local row = math.floor((tree.z + plan.Size / 2) / group)
					expect(r.Folder).toBe(string.format("Trees/G%d_%d", col, row))
				end
			end
		)

		t.test(
			"이름표는 ShowLabel ~= false 인 에셋의 레코드에만 있고, 건물·도로·나무에는 없다",
			function()
				local labeled = 0
				for _, r in result.Records do
					local showLabel = Assets[r.Asset].ShowLabel ~= false
					local isBaseRecord = string.sub(r.Folder, 1, 5) == "Bases"
					expect(r.Label ~= nil).toBe(showLabel and isBaseRecord)
					if r.Label ~= nil then
						labeled += 1
						expect(r.Label).toBe(r.Id)
					end
				end
				expect(labeled).toBeGreaterThan(0)
			end
		)

		t.test(
			"기지 구조물·패드: 폴더 Bases/<BaseId>, 속성 BaseId, 태그 부여. 높이 = 중심 지면 높이 + 높이 / 2(함선 표식은 수면 기준)",
			function()
				local rec = byId(result)
				for _, base in plan.Bases do
					for _, s in base.Structures do
						local r = rec[s.Id]
						expect(r.Folder).toBe("Bases/" .. base.Id)
						expect(r.Attrs[Names.Attr.BaseId]).toBe(base.Id)
						expect(r.Attrs[Names.Attr.StructureId]).toBe(s.Id)
						expect(r.Tags[1]).toBe(Names.Tag.BaseStructure)
						expect(r.Pos.y).toBeNear(
							plan.GroundY + gridHeight(grid, s.Center.x, s.Center.z) + s.Size.h / 2,
							1e-6
						)
					end
					for _, list in { base.SpawnPads, base.SummonPads, base.AntiAirSlots } do
						for _, pad in list do
							local r = rec[pad.Id]
							expect(r.Folder).toBe("Bases/" .. base.Id)
							expect(r.Attrs[Names.Attr.PadId]).toBe(pad.Id)
							expect(r.Tags[1]).toBe(Names.Tag.BasePad)
							expect(r.Pos.y - r.Size.y / 2).toBeNear(
								plan.GroundY + gridHeight(grid, pad.Center.x, pad.Center.z),
								1e-6
							)
						end
					end
					for _, marker in base.ShipSpawns do
						local r = rec[marker.Id]
						expect(r.Folder).toBe("Bases/" .. base.Id)
						expect(r.Tags[1]).toBe(Names.Tag.BasePad)
						expect(r.Pos.y - r.Size.y / 2).toBeNear(plan.WaterY + PARTS.ShipMarkerRaise, 1e-9)
					end
				end
			end
		)

		t.test(
			"교각(D-380): 교각 레코드 수 = #Plan.Roads.Piers 이고 각 교각이 Plan 값과 일치한다(폴더 Roads/Piers, 이름 = Id, 에셋 PierAsset)",
			function()
				local rec = byId(result)
				local piers = plan.Roads.Piers
				expect(#piers).toBeGreaterThan(0) -- 기본 계획에는 항행 물길 위 다리가 있어 교각이 있다(이 시험의 전제)
				local inFolder = 0
				for _, r in result.Records do
					if r.Folder == "Roads/Piers" then
						inFolder += 1
					end
				end
				expect(inFolder).toBe(#piers)
				expect(result.Stats.ByGroup.Piers).toBe(#piers)
				expect(plan.Stats.Roads.Piers).toBe(#piers)
				local deckThickness = Assets[Kinds.BridgeAsset].Size[2]
				for _, pier in piers do
					local r = rec[pier.Id]
					expect(r ~= nil).toBe(true)
					expect(r.Name).toBe(pier.Id)
					expect(r.Folder).toBe("Roads/Piers")
					expect(r.Asset).toBe(Kinds.PierAsset)
					expect(r.Pos.x).toBe(pier.x)
					expect(r.Pos.z).toBe(pier.z)
					expect(r.Yaw).toBe(pier.Yaw)
					expect(r.Pitch).toBeNil()
					expect(r.Size.x).toBe(pier.Width)
					expect(r.Size.z).toBe(pier.Thickness)
					local top = plan.GroundY + pier.Top + PARTS.BridgeTopOffset - deckThickness
					local bottom = plan.GroundY + pier.Bottom - PARTS.PierEmbed
					expect(r.Size.y).toBeNear(top - bottom, 1e-6)
					expect(r.Pos.y).toBeNear((top + bottom) / 2, 1e-6)
					expect(r.CanCollide).toBe(true)
					expect(r.CastShadow).toBe(PARTS.CastShadowRoads)
					expect(r.Label).toBeNil()
					expect(r.Attrs).toBeNil()
					expect(r.Tags).toBeNil()
				end
			end
		)

		t.test(
			"교각 윗면은 그 자리의 상판 밑면과 맞는다(다리 조각 레코드에서 따로 계산. 단면 합침 허용오차 + 기울기 반올림만큼만 다르다)",
			function()
				local rec = byId(result)
				local deckThickness = Assets[Kinds.BridgeAsset].Size[2]
				local checked = 0
				for _, pier in plan.Roads.Piers do
					local best
					for id, r in rec do
						local owner = string.match(id, "^([^#]*)")
						if owner == pier.BridgeId and r.Folder == "Roads/Bridges" then
							local a, b = endpointsOf(r)
							local hx, hz = b.x - a.x, b.z - a.z
							local len2 = hx * hx + hz * hz
							local u = ((pier.x - a.x) * hx + (pier.z - a.z) * hz) / len2
							local px, pz = a.x + hx * u, a.z + hz * u
							local off = math.sqrt((pier.x - px) ^ 2 + (pier.z - pz) ^ 2)
							if u >= -0.001 and u <= 1.001 and off < 1 then
								local pitch = math.rad(r.Pitch or 0)
								local centerY = a.y + (b.y - a.y) * u
								best = centerY - deckThickness / 2 / math.cos(pitch)
							end
						end
					end
					expect(best ~= nil).toBe(true) -- 교각은 자기 다리 아래에 있다
					local record = rec[pier.Id]
					expect(math.abs(record.Pos.y + record.Size.y / 2 - best)).toBeLessThan(PARTS.ProfileTolerance + 0.1)
					checked += 1
				end
				expect(checked).toBe(#plan.Roads.Piers)
			end
		)

		t.test("같은 계획을 두 번 만들면 결과가 같다(결정적)", function()
			local again = MapBuildPlan.build(MapBuild, plan, DEPS)
			expect(PlanHash.of(again)).toBe(PlanHash.of(result))
		end)

		t.test("build 는 입력 계획을 바꾸지 않는다", function()
			expect(PlanHash.of(plan)).toBe(plan.Hash)
		end)
	end)
end
