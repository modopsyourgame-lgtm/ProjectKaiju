--!nonstrict
-- 3b단계 terrain 변이 시험(계약 §9): TerrainPlan 의 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate 방식)이 "잡히는지" 확인한다.
-- 변이체마다 아래 검사 목록을 모두 돌려서, 어느 검사(= 어느 스펙 이름)에서 잡혔는지를 기록하고 기대한 검사가 포함되는지 확인한다.
-- 검사 이름 앞의 [파일] 은 같은 규칙을 정식으로 검사하는 스펙이다(terrainplan.spec / terrainplan_voxelsim.spec). 이 파일의 검사는 같은 규칙의 압축판이다.
--   ① 안전 여유(slack = 타일 반대각선 절반 + ClassifyMargin) 제거 → 균일 타일 안에 물이 섞인다.
--   ② 강 깊이 무시(River.depthAt 항 삭제) → 강 열이 육지로 나온다.
--   ③ 파낸 뒤 채움 순서 뒤바꿈 → (Phase 순서 뒤집기), (바닥 슬래브를 한 층 올려 겹침: 순서가 맞으면 무해, 순서까지 뒤집으면 바닥 층이 육지로 덮임).
--   ④ 강 폭 테이퍼 보정 제거(최근점 폭만 사용) → 폭이 넓어지는 쪽 강안에서 균일 육지 타일이 물을 품는다.
--   높이 지형(D-377 2단계):
--   ⑤ 밴드 바닥을 한 층 올림 → 밴드 바닥 아래가 Land 고체가 아니다(물 바닥의 Bed 층을 Land 가 덮는다).
--   ⑥ 밴드 아래를 메우는 Land 상자를 한 층 짧게 → 밴드 바로 아래가 비어 있다(구멍).
--   ⑦ 육지 높이 항 삭제(chunkData 가 육지 윗면을 GroundY 로) / ⑧ 타일 판정이 높이 범위를 무시(항상 GroundY) / ⑨ 기복 있는 타일도 평탄 Block 으로 취급.
--   ⑩ 강 깊이 상한(riverMayReach 의 deepest) 무시 → 강이 닿는 타일의 밴드 바닥이 실제 강바닥보다 높다.
-- 변이체가 원본과 같은 결과를 내면(동등 변이) 그 사실을 테스트 이름에 적는다: ClassifyMargin 만 0 으로 해도 반대각선이 이미 안전 상한이라 통과한다(이중 방어).
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local Mutate = require("../../support/Mutate")
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")

local PATH = "src/shared/Logic/TerrainPlan.luau"

return function(t)
	local MapPlan = t.load("shared/Logic/MapPlan")
	local MapBuild = t.load("shared/Config/MapBuild")
	local Rng = t.load("shared/Util/Rng")
	local expect = t.expect
	-- D-405: 눈선(SnowLine)이 없는 설정으로 본다 — 이 시험들은 Land 상자·칸 구조를 검사하고 눈 규칙은 terrain_snow.spec 이 따로 본다(옛 배치의 높은 산이 눈선 260 을 넘어 상자가 둘로 나뉘는 것을 피한다).
	local tcfg = table.clone(MapBuild.Terrain)
	tcfg.SnowLine = nil
	local cfg = TestConfig.default()
	local V = tcfg.VoxelSize
	local BED_THICK = tcfg.BedThickness
	local AIR, LAND, BED, WATER = 0, 1, 2, 3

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

	local function getPlan()
		return cached("full", function()
			local startedAt = os.clock()
			local plan = MapPlan.build(cfg, { Kit = Kit })
			return { Plan = plan, Seconds = os.clock() - startedAt }
		end).Plan
	end

	-- 변이 모듈: 여러 곳을 한 번에 바꾼다(각 바꿀 문자열은 소스에 정확히 한 번 있어야 한다)
	-- chunkChanged = true 면 이 변이가 chunkData(복셀 내용) 계산을 바꾼다는 뜻이다. 아니면 chunkData 결과가 원본과 같아서 복셀 내용 계산을 원본·다른 변이체와 나눠 쓴다
	-- (칸 내용이 같은 연산은 Min·Dims 만 같으면 같다. 연산 하나를 계산하는 데 수십 ms 라 변이체마다 다시 계산하면 수 분이 걸린다).
	local function loadMutant(edits, chunkChanged)
		local source = fs.readFile(PATH)
		for _, edit in edits do
			source = Mutate.source(source, edit[1], edit[2])
		end
		local mod = luau.load(source, { debugName = "@mutant:" .. PATH })()
		mod._shareChunks = not chunkChanged
		return mod
	end

	local function loadOriginal()
		local mod = Mutate.original(PATH)
		mod._shareChunks = true
		return mod
	end

	----------------------------------------------------------------------
	-- 정답(해석식): 모듈과 따로 Kit 으로 직접 계산
	----------------------------------------------------------------------
	local function oracleDepth(x, z)
		local plan = getPlan()
		local coast = Kit.Coast.depthAt(plan.Terrain.Coast, x, z)
		local river = Kit.River.depthAt(plan.Terrain.Rivers, x, z, plan.Terrain.Water.BedStep)
		return math.max(coast, river)
	end

	-- 높이 격자 쌍선형(GroundY 기준 높이): uint16 바이트를 직접 읽는다(모듈의 MapHeight.at 을 쓰지 않는다)
	local function gridCell(grid, col, row)
		col, row = math.clamp(col, 0, grid.Cols - 1), math.clamp(row, 0, grid.Rows - 1)
		local at = (row * grid.Cols + col) * 2 + 1
		return (string.byte(grid.Data, at) + string.byte(grid.Data, at + 1) * 256) * grid.Unit
	end

	local function oracleTop(x, z)
		local plan = getPlan()
		local grid = plan.Terrain.Height
		local fx = (x - grid.OriginX) / grid.CellSize - 0.5
		local fz = (z - grid.OriginZ) / grid.CellSize - 0.5
		local c0, r0 = math.floor(fx), math.floor(fz)
		local tx, tz = fx - c0, fz - r0
		local top = gridCell(grid, c0, r0) * (1 - tx) + gridCell(grid, c0 + 1, r0) * tx
		local bottom = gridCell(grid, c0, r0 + 1) * (1 - tx) + gridCell(grid, c0 + 1, r0 + 1) * tx
		return plan.GroundY + top * (1 - tz) + bottom * tz
	end

	-- 열 (x, z) 의 y0 층 기대 (역할, 점유 바이트): TerrainPlan 머리말의 규칙을 그대로 옮김(육지 윗면 = GroundY + 높이, 물 바닥 아래 BedThickness 만 Bed)
	local function expectedCell(x, z, y0)
		local plan = getPlan()
		local depth = oracleDepth(x, z)
		if depth == 0 then
			local top = oracleTop(x, z)
			if y0 + V <= top then
				return LAND, 255
			elseif y0 < top then
				local byte = math.floor((top - y0) / V * 255 + 0.5)
				if byte > 0 then
					return LAND, byte
				end
			end
			return AIR, 0
		end
		local bedTop = plan.GroundY - depth
		if y0 + V <= bedTop - BED_THICK then
			return LAND, 255
		elseif y0 + V <= bedTop then
			return BED, 255
		elseif y0 < bedTop then
			if y0 + V == plan.WaterY then
				return WATER, 255
			end
			local byte = math.floor((bedTop - y0) / V * 255 + 0.5)
			if byte > 0 then
				return BED, byte
			end
			return AIR, 0
		elseif y0 + V <= plan.WaterY then
			return WATER, 255
		end
		return AIR, 0
	end

	-- 열의 "가장 높은 것" y(육지 윗면 · 수면 · 마른 바닥 윗면)와 "가장 낮은 비 Land 고체" y(육지는 윗면, 물 열은 바닥 - BedThickness)
	local function surfaceOf(x, z)
		local plan = getPlan()
		local depth = oracleDepth(x, z)
		if depth == 0 then
			return oracleTop(x, z)
		end
		return math.max(plan.GroundY - depth, plan.WaterY)
	end

	local function solidOf(x, z)
		local plan = getPlan()
		local depth = oracleDepth(x, z)
		if depth == 0 then
			return oracleTop(x, z)
		end
		return plan.GroundY - depth - BED_THICK
	end

	----------------------------------------------------------------------
	-- 연산 재생(열 하나): 평면 512 격자 칸마다 연산 목록을 모아 둔 색인으로 빠르게 찾는다(적용 순서 = 목록 순서, 뒤가 이긴다)
	----------------------------------------------------------------------
	local BUCKET = 512
	local function bucketKey(col, row)
		return (col + 100) * 1000 + (row + 100)
	end

	local function indexOps(ops)
		local buckets = {}
		for _, op in ops do
			local maxX, maxZ
			if op.Kind == "Block" then
				maxX, maxZ = op.Max.x, op.Max.z
			else
				maxX, maxZ = op.Min.x + op.Dims.nx * V, op.Min.z + op.Dims.nz * V
			end
			for col = math.floor(op.Min.x / BUCKET), math.floor((maxX - 1) / BUCKET) do
				for row = math.floor(op.Min.z / BUCKET), math.floor((maxZ - 1) / BUCKET) do
					local key = bucketKey(col, row)
					buckets[key] = buckets[key] or {}
					table.insert(buckets[key], op)
				end
			end
		end
		return buckets
	end

	local chunkMemo = {}

	-- 결과(result = { Ops, _index })에서 월드 칸 (x, y0, z) 의 (역할, 점유 바이트). mod = 이 결과를 만든 모듈(chunkData 를 부른다)
	local function cellOf(mod, result, x, y0, z)
		local plan = getPlan()
		if result._index == nil then
			result._index = indexOps(result.Ops)
		end
		local role, byte = AIR, 0
		for _, op in result._index[bucketKey(math.floor(x / BUCKET), math.floor(z / BUCKET))] or {} do
			if op.Kind == "Block" then
				if
					x >= op.Min.x
					and x < op.Max.x
					and z >= op.Min.z
					and z < op.Max.z
					and y0 >= op.Min.y
					and y0 < op.Max.y
				then
					role = op.Role
					byte = if op.Role == AIR then 0 else 255
				end
			else
				local d = op.Dims
				if
					x >= op.Min.x
					and x < op.Min.x + d.nx * V
					and z >= op.Min.z
					and z < op.Min.z + d.nz * V
					and y0 >= op.Min.y
					and y0 < op.Min.y + d.ny * V
				then
					local group = if mod._shareChunks then "shared" else mod
					local perGroup = chunkMemo[group]
					if perGroup == nil then
						perGroup = {}
						chunkMemo[group] = perGroup
					end
					local key = string.format("%d,%d,%d,%d,%d,%d", op.Min.x, op.Min.y, op.Min.z, d.nx, d.ny, d.nz)
					local data = perGroup[key]
					if data == nil then
						data = mod.chunkData(tcfg, plan, Kit, op)
						perGroup[key] = data
					end
					local ix = math.floor((x - op.Min.x) / V) + 1
					local iy = math.floor((y0 - op.Min.y) / V) + 1
					local iz = math.floor((z - op.Min.z) / V) + 1
					local index = ((ix - 1) * d.ny + (iy - 1)) * d.nz + iz
					role, byte = string.byte(data.Mat, index), string.byte(data.Occ, index)
				end
			end
		end
		return role, byte
	end

	-- 열 중심으로 맞춘 좌표
	local function centerOf(value)
		return math.floor(value / V) * V + V / 2
	end

	local function boxOf(op)
		if op.Kind == "Block" then
			return op
		end
		return {
			Min = op.Min,
			Max = { x = op.Min.x + op.Dims.nx * V, y = op.Min.y + op.Dims.ny * V, z = op.Min.z + op.Dims.nz * V },
		}
	end

	-- 같은 평면 범위에서 Voxels 가 위에 이어지는 Land 상자(밴드 타일 아래를 메우는 상자)를 뺀 "평탄 육지 타일" 상자 목록
	local function flatLandTiles(result)
		local voxelKeys = {}
		for _, op in result.Ops do
			if op.Kind == "Voxels" then
				voxelKeys[string.format(
					"%d,%d,%d,%d,%d",
					op.Min.x,
					op.Min.z,
					op.Min.x + op.Dims.nx * V,
					op.Min.z + op.Dims.nz * V,
					op.Min.y
				)] =
					true
			end
		end
		local tiles = {}
		for _, op in result.Ops do
			if
				op.Kind == "Block"
				and op.Phase == "Surface"
				and op.Role == LAND
				and not voxelKeys[string.format("%d,%d,%d,%d,%d", op.Min.x, op.Min.z, op.Max.x, op.Max.z, op.Max.y)]
			then
				table.insert(tiles, op)
			end
		end
		return tiles
	end

	----------------------------------------------------------------------
	-- 검사 목록: { 이름, 함수(mod, result) → 통과하면 true }
	----------------------------------------------------------------------
	local checks = {}

	table.insert(checks, {
		"[terrainplan.spec] 출력 순서: Phase(Base → Surface → Edge) → z → x → y 로 엄격히 증가한다",
		function(_, result)
			local rank = { Base = 1, Surface = 2, Edge = 3 }
			for i = 2, #result.Ops do
				local a, b = result.Ops[i - 1], result.Ops[i]
				if rank[a.Phase] > rank[b.Phase] then
					return false
				end
				if rank[a.Phase] == rank[b.Phase] then
					local ka = { a.Min.z, a.Min.x, a.Min.y }
					local kb = { b.Min.z, b.Min.x, b.Min.y }
					for k = 1, 3 do
						if ka[k] ~= kb[k] then
							if ka[k] > kb[k] then
								return false
							end
							break
						end
					end
				end
			end
			return true
		end,
	})

	table.insert(checks, {
		"[terrainplan.spec] 연산끼리 겹치지 않고 지도 전체를 빈틈없이 덮는다",
		function(_, result)
			local boxes = {}
			for _, op in result.Ops do
				table.insert(boxes, boxOf(op))
			end
			-- 평면 512 칸마다 그 칸에 닿는 상자끼리만 비교(상자 한 변 ≤ 512 라 겹치는 쌍은 어떤 칸에서 만난다)
			local buckets = {}
			for i, box in boxes do
				for col = math.floor(box.Min.x / BUCKET), math.floor((box.Max.x - 1) / BUCKET) do
					for row = math.floor(box.Min.z / BUCKET), math.floor((box.Max.z - 1) / BUCKET) do
						local key = bucketKey(col, row)
						buckets[key] = buckets[key] or {}
						table.insert(buckets[key], i)
					end
				end
			end
			for _, list in buckets do
				for p = 1, #list do
					local a = boxes[list[p]]
					for q = p + 1, #list do
						local b = boxes[list[q]]
						if
							a.Min.x < b.Max.x
							and b.Min.x < a.Max.x
							and a.Min.z < b.Max.z
							and b.Min.z < a.Max.z
							and a.Min.y < b.Max.y
							and b.Min.y < a.Max.y
						then
							return false
						end
					end
				end
			end
			return true
		end,
	})

	-- 평탄 육지 타일 상자 안의 열 표본: 네 모서리 + 가장자리 무작위 열. 물이 없고(깊이 0) 윗면이 상자 윗면과 같아야 한다
	local function flatLandTilesOk(result)
		local rng = Rng.new(5)
		for _, op in flatLandTiles(result) do
			local x0, x1 = op.Min.x + V / 2, op.Max.x - V / 2
			local z0, z1 = op.Min.z + V / 2, op.Max.z - V / 2
			local points = { { x0, z0 }, { x0, z1 }, { x1, z0 }, { x1, z1 } }
			for _ = 1, 12 do
				local ix = rng:int(0, (x1 - x0) / V)
				local iz = rng:int(0, (z1 - z0) / V)
				table.insert(points, { x0 + ix * V, z0 })
				table.insert(points, { x0 + ix * V, z1 })
				table.insert(points, { x0, z0 + iz * V })
				table.insert(points, { x1, z0 + iz * V })
			end
			for _, point in points do
				if oracleDepth(point[1], point[2]) ~= 0 then
					return false
				end
				if math.abs(oracleTop(point[1], point[2]) - op.Max.y) > 1e-9 then
					return false
				end
			end
		end
		return true
	end

	-- 깊은 바다 타일 상자(Bed 역할) 안의 열 표본: 깊이가 전부 SeaDepth
	local function seaTilesOk(result)
		local rng = Rng.new(5)
		for _, op in result.Ops do
			if op.Kind == "Block" and op.Phase == "Surface" and op.Role == BED then
				local x0, x1 = op.Min.x + V / 2, op.Max.x - V / 2
				local z0, z1 = op.Min.z + V / 2, op.Max.z - V / 2
				local points = { { x0, z0 }, { x0, z1 }, { x1, z0 }, { x1, z1 } }
				for _ = 1, 12 do
					local ix = rng:int(0, (x1 - x0) / V)
					local iz = rng:int(0, (z1 - z0) / V)
					table.insert(points, { x0 + ix * V, z0 })
					table.insert(points, { x0 + ix * V, z1 })
					table.insert(points, { x0, z0 + iz * V })
					table.insert(points, { x1, z0 + iz * V })
				end
				for _, point in points do
					if oracleDepth(point[1], point[2]) ~= cfg.Coast.SeaDepth then
						return false
					end
				end
			end
		end
		return true
	end

	table.insert(checks, {
		"[terrainplan_voxelsim.spec] 평탄 육지 타일 상자: 표본 열의 물 깊이가 전부 0이고 윗면이 상자 윗면(평탄지 높이)과 같다",
		function(_, result)
			return flatLandTilesOk(result)
		end,
	})

	table.insert(checks, {
		"[terrainplan_voxelsim.spec] 전부 깊은 바다 타일 상자: 표본 열의 깊이가 전부 SeaDepth",
		function(_, result)
			return seaTilesOk(result)
		end,
	})

	-- 강 중심선 점(큰 강·지류, 몇 개씩)에서 수면 바로 아래 층이 물이다
	table.insert(checks, {
		"[terrainplan_voxelsim.spec] 강 중심선 위 열은 물이다(큰 강·지류의 모든 중심선 점)",
		function(mod, result)
			local plan = getPlan()
			for _, river in plan.Terrain.Rivers do
				for i = 1, #river.Points - 1 do
					local a, b = river.Points[i], river.Points[i + 1]
					for _, u in { 0, 0.5 } do
						local x, z = centerOf(a.x + (b.x - a.x) * u), centerOf(a.z + (b.z - a.z) * u)
						if cellOf(mod, result, x, plan.WaterY - V, z) ~= WATER then
							return false
						end
					end
				end
			end
			return true
		end,
	})

	-- 한 열의 검사할 층(y0): 지표층 바닥, 수면 바로 아래, 깊은 바다 바닥 높이, 그리고 그 열의 윗면(육지) / 깊은 고체와 Bed 의 경계(물 열) 둘레 세 층
	local function layersFor(result, x, z)
		local plan = getPlan()
		local layers = { result.SurfaceBottom, plan.WaterY - V, plan.GroundY - cfg.Coast.SeaDepth }
		local depth = oracleDepth(x, z)
		local pivot = if depth == 0 then oracleTop(x, z) else plan.GroundY - depth - BED_THICK
		local k = math.floor(pivot / V) * V
		for _, y0 in { k - V, k, k + V } do
			if y0 >= result.Bottom then
				table.insert(layers, y0)
			end
		end
		return layers
	end

	-- 칸 하나가 해석식과 같은가. 점유 바이트는 round(점유 × 255)라서, 윗면이 칸을 정확히 반(예: 윗면 24.4 → 25.5)으로 가르는 동점에서는 모듈과 이 파일의 부동소수점
	-- 계산이 1 만큼 달라질 수 있다. 그래서 부분 점유는 ±1 까지 같은 것으로 보고, 점유가 0 ↔ 1 로 갈리는 경우는 역할(Air ↔ 고체)이 달라도 같은 것으로 본다.
	local function cellsAgree(role, byte, wantRole, wantByte)
		if role == wantRole and math.abs(byte - wantByte) <= 1 then
			return true
		end
		return byte <= 1 and wantByte <= 1
	end

	-- 열 하나의 모든 검사 층이 해석식(역할 + 점유 바이트)과 같은가
	local function columnMatches(mod, result, x, z)
		for _, y0 in layersFor(result, x, z) do
			local wantRole, wantByte = expectedCell(x, z, y0)
			local role, byte = cellOf(mod, result, x, y0, z)
			if not cellsAgree(role, byte, wantRole, wantByte) then
				return false
			end
		end
		return true
	end

	-- 무작위 칸(해안·강 근처 + 지도 전체)의 층별 역할·점유가 정답과 같다
	table.insert(checks, {
		"[terrainplan_voxelsim.spec] 모든 표본 열의 분류가 Coast·River 해석식과 높이 격자에서 나온 정답과 같다",
		function(mod, result)
			local plan = getPlan()
			local rng = Rng.new(99)
			local half = plan.Size / 2 - V
			-- 새 맵(D-377)의 특징 지점(정규화): 남쪽 바다·내해·세 섬 한가운데·호수 중심·수로·큰 강 하구·서쪽 육지
			local fixed = {
				{ 0.3, 0.95 },
				{ 0.52, 0.65 },
				{ 0.9, 0.2 },
				{ 0.92, 0.62 },
				{ 0.85, 0.95 },
				{ 0.22, 0.25 },
				{ 0.3, 0.55 },
				{ 0.79, 0.31 },
				{ 0.1, 0.7 },
			}
			for _, point in fixed do
				local x, z = centerOf((point[1] - 0.5) * plan.Size), centerOf((point[2] - 0.5) * plan.Size)
				if not columnMatches(mod, result, x, z) then
					return false
				end
			end
			-- 해안 램프(해안에서 바다 쪽 20 ~ 200 studs, 얕은 바다)의 열: 동쪽 해안(z 무작위)과 남쪽 해안(x 무작위). 램프를 깊은 바다로 잘못 칠한 타일을 잡는다
			local rampRng = Rng.new(77)
			for sample = 1, 80 do
				local x, z
				if sample % 2 == 0 then
					z = centerOf(rampRng:range(-half, half))
					x = centerOf(Kit.Coast.shoreX(plan.Terrain.Coast, z) + rampRng:range(20, 200))
				else
					x = centerOf(rampRng:range(-half, half))
					z = centerOf(Kit.Coast.shoreZ(plan.Terrain.Coast, x) + rampRng:range(20, 200))
				end
				if not columnMatches(mod, result, x, z) then
					return false
				end
			end
			for sample = 1, 500 do
				local x, z
				if sample % 2 == 0 then
					x, z = centerOf(rng:range(-half, half)), centerOf(rng:range(-half, half))
				else
					-- 강 중심선 가까이(폭의 60% 이내) 무작위 점. D-377: 물길이 다섯(Main·Canal·Lake·StreamWest·StreamNorth)이라 모든 물길을 번갈아 고른다.
					-- 이 갈래는 홀수 표본에서만 쓰이므로 sample // 2 로 센다.
					local river = plan.Terrain.Rivers[1 + (sample // 2) % #plan.Terrain.Rivers]
					local seg = rng:int(1, #river.Points - 1)
					local a, b = river.Points[seg], river.Points[seg + 1]
					local u = rng:float()
					local spread = (a.w + (b.w - a.w) * u) * 0.6
					x = centerOf(a.x + (b.x - a.x) * u + rng:range(-spread, spread))
					z = centerOf(a.z + (b.z - a.z) * u + rng:range(-spread, spread))
				end
				if not columnMatches(mod, result, x, z) then
					return false
				end
			end
			return true
		end,
	})

	-- 높이 지형: 산·구릉 위(GroundY + 50 이상)의 육지 열 윗면이 해석식과 같다(점유 소수 포함)
	table.insert(checks, {
		"[terrainplan_voxelsim.spec] 육지 열 윗면 = GroundY + 높이 격자 값(산·구릉 열 표본, 윗면을 가로지르는 층의 점유 소수 포함)",
		function(mod, result)
			local plan = getPlan()
			local rng = Rng.new(404)
			local half = plan.Size / 2 - V
			local checked = 0
			local attempts = 0
			while checked < 200 and attempts < 20000 do
				attempts += 1
				local x, z = centerOf(rng:range(-half, half)), centerOf(rng:range(-half, half))
				if oracleDepth(x, z) == 0 and oracleTop(x, z) > plan.GroundY + 50 then
					checked += 1
					if not columnMatches(mod, result, x, z) then
						return false
					end
				end
			end
			return checked >= 200
		end,
	})

	-- 기복 타일: 밴드 Voxels 아래를 메우는 Land 상자가 같은 평면 범위에서 SurfaceBottom ~ 밴드 바닥으로 딱 이어진다
	table.insert(checks, {
		"[terrainplan.spec] 기복 타일: 밴드 Voxels 아래를 메우는 Land 상자가 밴드 바닥에서 딱 끝난다(구멍·겹침 없음)",
		function(_, result)
			local landBlocks = {}
			for _, op in result.Ops do
				if
					op.Kind == "Block"
					and op.Phase == "Surface"
					and op.Role == LAND
					and op.Min.y == result.SurfaceBottom
				then
					landBlocks[string.format("%d,%d,%d,%d,%d", op.Min.x, op.Min.z, op.Max.x, op.Max.z, op.Max.y)] = true
				end
			end
			for _, op in result.Ops do
				if op.Kind == "Voxels" and op.Min.y > result.SurfaceBottom then
					local key = string.format(
						"%d,%d,%d,%d,%d",
						op.Min.x,
						op.Min.z,
						op.Min.x + op.Dims.nx * V,
						op.Min.z + op.Dims.nz * V,
						op.Min.y
					)
					if not landBlocks[key] then
						return false
					end
				end
			end
			return true
		end,
	})

	-- 밴드 증명: 각 Voxels 연산의 열마다 밴드 바닥 아래는 전부 Land 고체(고체 윗면·물 열의 "바닥 - BedThickness" 가 밴드 바닥 이상),
	-- 밴드 위는 전부 Air(그 열의 가장 높은 것이 밴드 윗면 이하). 모서리·중심 열과 강 중심선 열(riverMayReach 의 깊이 상한을 시험)
	table.insert(checks, {
		"[terrainplan.spec] 밴드 증명: 밴드 바닥 아래는 전부 Land 고체, 밴드 위는 전부 Air(모서리·중심 열·강 중심선 열)",
		function(_, result)
			local plan = getPlan()
			if result._index == nil then
				result._index = indexOps(result.Ops)
			end
			local function violates(op, x, z)
				return solidOf(x, z) < op.Min.y - 1e-9 or surfaceOf(x, z) > op.Min.y + op.Dims.ny * V + 1e-9
			end
			for _, op in result.Ops do
				if op.Kind == "Voxels" then
					local x0, z0 = op.Min.x + V / 2, op.Min.z + V / 2
					local x1, z1 = op.Min.x + (op.Dims.nx - 0.5) * V, op.Min.z + (op.Dims.nz - 0.5) * V
					for _, point in { { x0, z0 }, { x0, z1 }, { x1, z0 }, { x1, z1 }, { (x0 + x1) / 2, (z0 + z1) / 2 } } do
						if violates(op, point[1], point[2]) then
							return false
						end
					end
				end
			end
			for _, river in plan.Terrain.Rivers do
				for i = 1, #river.Points - 1 do
					local a, b = river.Points[i], river.Points[i + 1]
					for _, u in { 0, 0.25, 0.5, 0.75 } do
						local x, z = centerOf(a.x + (b.x - a.x) * u), centerOf(a.z + (b.z - a.z) * u)
						for _, op in result._index[bucketKey(math.floor(x / BUCKET), math.floor(z / BUCKET))] or {} do
							if
								op.Kind == "Voxels"
								and x >= op.Min.x
								and x < op.Min.x + op.Dims.nx * V
								and z >= op.Min.z
								and z < op.Min.z + op.Dims.nz * V
								and violates(op, x, z)
							then
								return false
							end
						end
					end
				end
			end
			return true
		end,
	})

	-- 열마다 연산이 Bottom 에서 위로 빈틈없이 쌓인다(겹침·구멍 없음)
	table.insert(checks, {
		"[terrainplan.spec] 열마다 연산이 Bottom 에서 위로 빈틈없이 이어진다(겹침·구멍 없음)",
		function(_, result)
			local plan = getPlan()
			if result._index == nil then
				result._index = indexOps(result.Ops)
			end
			local rng = Rng.new(2024)
			local half = plan.Size / 2 - V
			for _ = 1, 400 do
				local x, z = centerOf(rng:range(-half, half)), centerOf(rng:range(-half, half))
				local stack = {}
				for _, op in result._index[bucketKey(math.floor(x / BUCKET), math.floor(z / BUCKET))] or {} do
					local box = boxOf(op)
					if x >= box.Min.x and x < box.Max.x and z >= box.Min.z and z < box.Max.z then
						table.insert(stack, box)
					end
				end
				table.sort(stack, function(a, b)
					return a.Min.y < b.Min.y
				end)
				if #stack == 0 or stack[1].Min.y ~= result.Bottom then
					return false
				end
				for k = 2, #stack do
					if stack[k].Min.y ~= stack[k - 1].Max.y then
						return false
					end
				end
				if stack[#stack].Max.y < surfaceOf(x, z) - 1e-9 then
					return false
				end
			end
			return true
		end,
	})

	-- 모듈 하나(원본 또는 변이체)를 모든 검사에 돌려 실패한 검사 이름 목록을 돌려준다
	local function failedChecks(mod)
		local plan = getPlan()
		local result = mod.build(tcfg, plan, Kit)
		local failed = {}
		for _, check in checks do
			if not check[2](mod, result) then
				table.insert(failed, check[1])
			end
		end
		return failed
	end

	local function contains(list, name)
		for _, item in list do
			if item == name then
				return true
			end
		end
		return false
	end

	local ORDER = checks[1][1]
	local OVERLAP = checks[2][1]
	local UNIFORM_LAND = checks[3][1]
	local UNIFORM_SEA = checks[4][1]
	local RIVER_CENTER = checks[5][1]
	local CLASSIFY = checks[6][1]
	local LAND_TOP = checks[7][1]
	local UNDERLAY = checks[8][1]
	local BAND = checks[9][1]
	local STACK = checks[10][1]

	local SLACK_LINE = "local slack = halfDiagonal + s.Margin"
	local RIVER_LINE = "local riverDepth: number = kit.River.depthAt(terrain.Rivers, x, z, bedStep)"
	local RANK_LINE = "local PHASE_RANK: { [string]: number } = { Base = 1, Surface = 2, Edge = 3 }"
	local BASE_LINE = "emitBlock(PHASE.Base, ROLE.Land, s.MinX, s.Bottom, s.MinZ, s.MaxX, s.SurfaceBottom, s.MaxZ)"
	local TAPER_LINE = "local radius = nearest + 2 * slack"
	local RAMP_LINE = "elseif signed > 0 and signed - slack >= s.RampWidth then"
	-- 높이 지형(D-377 2단계)
	local BAND_LINE = "local bandBottom = math.max(s.SurfaceBottom, floorTo(solidMin, s.V))"
	local UNDERLAY_LINE = "emitLand(PHASE.Surface, minX, s.SurfaceBottom, minZ, maxX, bandBottom, maxZ)"
	local LANDTOP_LINE = "return s.GroundY + (s.MapHeight :: any).at(s.Height, x, z)"
	local RANGE_LINE = "landLo, landHi = s.GroundY + lo, s.GroundY + hi"
	local FLAT_LINE = "if info.TopLo == info.TopHi and isMultiple(info.TopLo, v) then"
	local DEEPEST_LINE =
		"deepest = math.max(deepest, a.depth + (b.depth - a.depth) * lo, a.depth + (b.depth - a.depth) * hi)"

	t.describe(
		"기준선: 원본 TerrainPlan 은 모든 검사를 통과한다(검사가 헛돌지 않는다)",
		function()
			t.test("원본 모듈의 실패한 검사가 없다", function()
				local failed = failedChecks(loadOriginal())
				expect(failed).toEqual({})
			end)

			t.test(
				"변이를 걸 줄이 소스에 정확히 한 번씩 있다(소스가 바뀌면 이 스펙이 알려 준다)",
				function()
					for _, line in
						{
							SLACK_LINE,
							RIVER_LINE,
							RANK_LINE,
							BASE_LINE,
							TAPER_LINE,
							RAMP_LINE,
							BAND_LINE,
							UNDERLAY_LINE,
							LANDTOP_LINE,
							RANGE_LINE,
							FLAT_LINE,
							DEEPEST_LINE,
						}
					do
						expect(function()
							Mutate.source(fs.readFile(PATH), line, line)
						end).never.toThrow()
					end
				end
			)
		end
	)

	t.describe("변이: 균일 판정 여유 제거(slack = 0)", function()
		t.test(
			"타일 안에 물이 섞인 균일 육지·바다 타일이 생겨 균일 열 표본 검사가 잡는다",
			function()
				local failed = failedChecks(loadMutant({ { SLACK_LINE, "local slack = 0" } }))
				expect(contains(failed, UNIFORM_LAND) or contains(failed, UNIFORM_SEA)).toBe(true)
				-- 잘못 칠한 타일은 해석식 정답과도 어긋난다
				expect(contains(failed, CLASSIFY)).toBe(true)
				expect(#failed).toBeGreaterThan(0)
			end
		)

		t.test(
			"(동등 변이) ClassifyMargin 만 0 으로 해도 통과한다: 타일 반대각선이 이미 안전 상한이라 여유는 이중 방어다",
			function()
				local noMargin = table.clone(tcfg)
				noMargin.ClassifyMargin = 0
				local mod = Mutate.original(PATH)
				local plan = getPlan()
				local result = mod.build(noMargin, plan, Kit)
				expect(flatLandTilesOk(result)).toBe(true)
				expect(seaTilesOk(result)).toBe(true)
				-- 여유가 있을수록 안전 쪽(경계 타일이 같거나 많다)
				local withMargin = mod.build(tcfg, plan, Kit)
				expect(withMargin.Stats.EdgeTiles).toBeGreaterThanOrEqual(result.Stats.EdgeTiles)
			end
		)
	end)

	t.describe("변이: 강 깊이 무시(River.depthAt 항 삭제)", function()
		t.test("강 열이 육지로 나와 강 중심선·해석식 정답 검사가 잡는다", function()
			local failed = failedChecks(loadMutant({ { RIVER_LINE, "local riverDepth: number = 0" } }, true))
			expect(contains(failed, RIVER_CENTER)).toBe(true)
			expect(contains(failed, CLASSIFY)).toBe(true)
		end)
	end)

	t.describe("변이: 파낸 뒤 채움 순서 뒤바꿈", function()
		t.test("Phase 순서를 뒤집으면(Edge → Surface → Base) 순서 검사가 잡는다", function()
			local failed = failedChecks(loadMutant({
				{ RANK_LINE, "local PHASE_RANK: { [string]: number } = { Base = 3, Surface = 2, Edge = 1 }" },
			}))
			expect(contains(failed, ORDER)).toBe(true)
		end)

		t.test(
			"바닥 슬래브를 한 층 올려 지표층과 겹치게 하면 비겹침 검사가 잡고, 순서가 맞으면 재생 결과는 정답이다",
			function()
				local failed = failedChecks(loadMutant({
					{
						BASE_LINE,
						"emitBlock(PHASE.Base, ROLE.Land, s.MinX, s.Bottom, s.MinZ, s.MaxX, s.SurfaceBottom + s.V, s.MaxZ)",
					},
				}))
				expect(contains(failed, OVERLAP)).toBe(true)
				expect(contains(failed, STACK)).toBe(true) -- 열 쌓임 검사도 겹침을 잡는다
				-- 겹쳐도 Base 가 먼저 적용되고 Surface/Edge 가 덮으므로 정답 재생은 유지된다(뒤가 이긴다)
				expect(contains(failed, CLASSIFY)).toBe(false)
				expect(contains(failed, ORDER)).toBe(false)
			end
		)

		t.test(
			"겹침 + 순서 뒤집기(채운 뒤에 파낸 꼴): 바닥 슬래브가 마지막에 지표층 맨 아래 칸(바닥 Bed)을 육지로 덮어 해석식 정답 검사가 잡는다",
			function()
				local failed = failedChecks(loadMutant({
					{
						BASE_LINE,
						"emitBlock(PHASE.Base, ROLE.Land, s.MinX, s.Bottom, s.MinZ, s.MaxX, s.SurfaceBottom + s.V, s.MaxZ)",
					},
					{ RANK_LINE, "local PHASE_RANK: { [string]: number } = { Base = 3, Surface = 2, Edge = 1 }" },
				}))
				expect(contains(failed, CLASSIFY)).toBe(true)
				expect(contains(failed, OVERLAP)).toBe(true)
				expect(contains(failed, ORDER)).toBe(true)
			end
		)
	end)

	t.describe(
		"변이: 깊은 바다 판정의 해안 램프 폭 제거(램프 안도 깊은 바다로 친다)",
		function()
			t.test(
				"동·남쪽 해안·내해·섬 둘레의 램프(얕은 바다)가 최대 깊이 균일 타일로 나와 깊은 바다 표본 검사와 해석식 정답 검사가 잡는다",
				function()
					local failed =
						failedChecks(loadMutant({ { RAMP_LINE, "elseif signed > 0 and signed - slack >= 0 then" } }))
					expect(contains(failed, UNIFORM_SEA)).toBe(true)
					expect(contains(failed, CLASSIFY)).toBe(true)
				end
			)
		end
	)

	t.describe("변이: 강 폭 테이퍼 보정 제거(최근점 폭만 사용)", function()
		t.test(
			"폭이 변하는 강안에서 균일 육지 타일이 물을 품어 균일 열 표본 검사가 잡는다",
			function()
				local failed = failedChecks(loadMutant({ { TAPER_LINE, "local radius = nearest" } }))
				expect(contains(failed, UNIFORM_LAND)).toBe(true)
			end
		)
	end)

	t.describe("변이(높이 지형): 밴드 설계의 핵심 줄", function()
		t.test(
			"밴드 바닥을 한 층 올리면(경계 타일) 물 바닥의 Bed 층을 Land 상자가 덮어 밴드 증명 검사가 잡는다",
			function()
				local failed = failedChecks(loadMutant({
					{ BAND_LINE, "local bandBottom = math.max(s.SurfaceBottom, floorTo(solidMin, s.V)) + s.V" },
				}))
				expect(contains(failed, BAND)).toBe(true) -- 고체(바닥 - BedThickness)가 밴드 바닥보다 낮다
				expect(contains(failed, CLASSIFY)).toBe(true) -- 깊은 곳의 Bed 층이 Land 로 바뀐다
			end
		)

		t.test(
			"밴드 아래를 메우는 Land 상자를 한 층 짧게 하면 밴드 바로 아래가 비어(구멍) 메움 검사·열 쌓임 검사가 잡는다",
			function()
				local failed = failedChecks(loadMutant({
					{
						UNDERLAY_LINE,
						"emitLand(PHASE.Surface, minX, s.SurfaceBottom, minZ, maxX, bandBottom - s.V, maxZ)",
					},
				}))
				expect(contains(failed, UNDERLAY)).toBe(true)
				expect(contains(failed, STACK)).toBe(true)
				expect(contains(failed, CLASSIFY)).toBe(true)
			end
		)

		t.test(
			"육지 높이 항 삭제(chunkData 가 육지 윗면을 GroundY 로): 밴드 Voxels 의 육지 윗면이 평지가 되어 윗면 검사가 잡는다",
			function()
				local failed = failedChecks(loadMutant({ { LANDTOP_LINE, "return s.GroundY" } }, true))
				expect(contains(failed, LAND_TOP)).toBe(true)
				expect(contains(failed, CLASSIFY)).toBe(true)
			end
		)

		t.test(
			"타일 판정이 높이 범위를 무시하면(항상 GroundY) 모든 육지 타일이 평탄 Block(윗면 GroundY)이 되어 평탄 타일 윗면 검사·윗면 검사가 잡는다",
			function()
				local failed = failedChecks(loadMutant({ { RANGE_LINE, "landLo, landHi = s.GroundY, s.GroundY" } }))
				expect(contains(failed, UNIFORM_LAND)).toBe(true)
				expect(contains(failed, LAND_TOP)).toBe(true)
			end
		)

		t.test(
			"기복이 있는 육지 타일도 평탄 Block(윗면 = 최저 윗면)으로 취급하면 평탄 타일 윗면 검사·윗면 검사가 잡는다",
			function()
				local failed = failedChecks(loadMutant({ { FLAT_LINE, "if true then" } }))
				expect(contains(failed, UNIFORM_LAND)).toBe(true)
				expect(contains(failed, LAND_TOP)).toBe(true)
			end
		)

		t.test(
			"강 깊이 상한(riverMayReach 의 deepest) 무시: 강이 닿는 타일의 밴드 바닥이 실제 강바닥보다 높아 밴드 증명 검사와 해석식 정답 검사가 잡는다",
			function()
				local failed = failedChecks(loadMutant({ { DEEPEST_LINE, "deepest = math.max(deepest, 0)" } }))
				expect(contains(failed, BAND)).toBe(true)
				expect(contains(failed, CLASSIFY)).toBe(true)
			end
		)
	end)
end
