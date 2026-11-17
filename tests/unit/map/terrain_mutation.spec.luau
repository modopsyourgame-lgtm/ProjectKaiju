--!nonstrict
-- 3b단계 terrain 변이 시험(계약 §9): TerrainPlan 의 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate 방식)이 "잡히는지" 확인한다.
-- 변이체마다 아래 검사 목록을 모두 돌려서, 어느 검사(= 어느 스펙 이름)에서 잡혔는지를 기록하고 기대한 검사가 포함되는지 확인한다.
-- 검사 이름 앞의 [파일] 은 같은 규칙을 정식으로 검사하는 스펙이다(terrainplan.spec / terrainplan_voxelsim.spec). 이 파일의 검사는 같은 규칙의 압축판이다.
--   ① 안전 여유(slack = 타일 반대각선 절반 + ClassifyMargin) 제거 → 균일 타일 안에 물이 섞인다.
--   ② 강 깊이 무시(River.depthAt 항 삭제) → 강 열이 육지로 나온다.
--   ③ 파낸 뒤 채움 순서 뒤바꿈 → (Phase 순서 뒤집기), (바닥 슬래브를 한 층 올려 겹침: 순서가 맞으면 무해, 순서까지 뒤집으면 바닥 층이 육지로 덮임).
--   ④ 강 폭 테이퍼 보정 제거(최근점 폭만 사용) → 폭이 넓어지는 쪽 강안에서 균일 육지 타일이 물을 품는다.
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
	local tcfg = MapBuild.Terrain
	local cfg = TestConfig.default()
	local V = tcfg.VoxelSize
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
	local function loadMutant(edits)
		local source = fs.readFile(PATH)
		for _, edit in edits do
			source = Mutate.source(source, edit[1], edit[2])
		end
		return luau.load(source, { debugName = "@mutant:" .. PATH })()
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

	-- 층 [y0, y0 + V) 의 기대 역할(TerrainPlan 머리말의 규칙을 그대로 옮김)
	local function expectedRole(depth, y0)
		local plan = getPlan()
		local groundY, waterY = plan.GroundY, plan.WaterY
		if depth == 0 then
			return if y0 + V <= groundY then LAND else AIR
		end
		local bedTop = groundY - depth
		if y0 + V <= bedTop then
			return BED
		elseif y0 < bedTop then
			if y0 + V == waterY then
				return WATER
			end
			return if math.floor((bedTop - y0) / V * 255 + 0.5) > 0 then BED else AIR
		end
		return if y0 + V <= waterY then WATER else AIR
	end

	local chunkMemo = {}

	-- 연산 목록(적용 순서대로, 뒤가 이긴다)을 재생해서 월드 칸 (x, y0, z) 의 역할을 읽는다
	local function roleAt(mod, ops, x, y0, z)
		local plan = getPlan()
		local role = AIR
		for _, op in ops do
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
					local perMod = chunkMemo[mod]
					if perMod == nil then
						perMod = {}
						chunkMemo[mod] = perMod
					end
					local data = perMod[op]
					if data == nil then
						data = mod.chunkData(tcfg, plan, Kit, op)
						perMod[op] = data
					end
					local ix = math.floor((x - op.Min.x) / V) + 1
					local iy = math.floor((y0 - op.Min.y) / V) + 1
					local iz = math.floor((z - op.Min.z) / V) + 1
					role = string.byte(data.Mat, ((ix - 1) * d.ny + (iy - 1)) * d.nz + iz)
				end
			end
		end
		return role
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
			for i = 1, #boxes do
				local a = boxes[i]
				for j = i + 1, #boxes do
					local b = boxes[j]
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
			return true
		end,
	})

	-- 균일 타일 상자 안의 열 표본: 네 모서리 + 가장자리 무작위 열
	local function uniformTilesOk(result, wantRole, wantDepth)
		local rng = Rng.new(5)
		for _, op in result.Ops do
			if op.Kind == "Block" and op.Phase == "Surface" and op.Role == wantRole then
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
					local depth = oracleDepth(point[1], point[2])
					if wantDepth == 0 then
						if depth ~= 0 then
							return false
						end
					elseif depth ~= wantDepth then
						return false
					end
				end
			end
		end
		return true
	end

	table.insert(checks, {
		"[terrainplan_voxelsim.spec] 전부 육지 타일 상자: 표본 열의 물 깊이가 전부 0",
		function(_, result)
			return uniformTilesOk(result, LAND, 0)
		end,
	})

	table.insert(checks, {
		"[terrainplan_voxelsim.spec] 전부 깊은 바다 타일 상자: 표본 열의 깊이가 전부 SeaDepth",
		function(_, result)
			return uniformTilesOk(result, BED, cfg.Coast.SeaDepth)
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
						if roleAt(mod, result.Ops, x, plan.WaterY - V, z) ~= WATER then
							return false
						end
					end
				end
			end
			return true
		end,
	})

	-- 무작위 칸(해안·강 근처 + 지도 전체)의 층별 역할이 정답과 같다
	table.insert(checks, {
		"[terrainplan_voxelsim.spec] 모든 표본 열의 분류가 Coast·River 해석식에서 나온 정답과 같다",
		function(mod, result)
			local plan = getPlan()
			local rng = Rng.new(99)
			local half = plan.Size / 2 - V
			-- 층: 지표층 맨 아래, 깊은 바다 바닥 높이(얕은 바다 열은 아직 Bed 인 층), 수면 바로 아래, 육지 윗층
			local layers =
				{ result.SurfaceBottom, plan.GroundY - cfg.Coast.SeaDepth, plan.WaterY - V, plan.GroundY - V }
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
				local depth = oracleDepth(x, z)
				for _, y0 in layers do
					if roleAt(mod, result.Ops, x, y0, z) ~= expectedRole(depth, y0) then
						return false
					end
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
				local depth = oracleDepth(x, z)
				for _, y0 in layers do
					if roleAt(mod, result.Ops, x, y0, z) ~= expectedRole(depth, y0) then
						return false
					end
				end
			end
			for sample = 1, 500 do
				local x, z
				if sample % 2 == 0 then
					x, z = centerOf(rng:range(-half, half)), centerOf(rng:range(-half, half))
				else
					-- 강 중심선 가까이(폭의 60% 이내) 무작위 점. D-377: 물길이 다섯(Main·Canal·Lake·StreamWest·StreamNorth)이라 모든 물길을 번갈아 고른다
					-- (옛 맵은 Main·Tributary 둘만 번갈아 골랐다). 이 갈래는 홀수 표본에서만 쓰이므로 sample // 2 로 센다.
					local river = plan.Terrain.Rivers[1 + (sample // 2) % #plan.Terrain.Rivers]
					local seg = rng:int(1, #river.Points - 1)
					local a, b = river.Points[seg], river.Points[seg + 1]
					local u = rng:float()
					local spread = (a.w + (b.w - a.w) * u) * 0.6
					x = centerOf(a.x + (b.x - a.x) * u + rng:range(-spread, spread))
					z = centerOf(a.z + (b.z - a.z) * u + rng:range(-spread, spread))
				end
				local depth = oracleDepth(x, z)
				for _, y0 in layers do
					if roleAt(mod, result.Ops, x, y0, z) ~= expectedRole(depth, y0) then
						return false
					end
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

	local SLACK_LINE = "local slack = halfDiagonal + s.Margin"
	local RIVER_LINE = "local riverDepth: number = kit.River.depthAt(terrain.Rivers, x, z, bedStep)"
	local RANK_LINE = "local PHASE_RANK: { [string]: number } = { Base = 1, Surface = 2, Edge = 3 }"
	local BASE_LINE = "emitBlock(PHASE.Base, ROLE.Land, s.MinX, s.Bottom, s.MinZ, s.MaxX, s.SurfaceBottom, s.MaxZ)"
	local TAPER_LINE = "local radius = nearest + 2 * slack"
	local RAMP_LINE = "elseif signed > 0 and signed - slack >= s.RampWidth then"

	t.describe(
		"기준선: 원본 TerrainPlan 은 모든 검사를 통과한다(검사가 헛돌지 않는다)",
		function()
			t.test("원본 모듈의 실패한 검사가 없다", function()
				local failed = failedChecks(Mutate.original(PATH))
				expect(failed).toEqual({})
			end)

			t.test(
				"변이를 걸 줄이 소스에 정확히 한 번씩 있다(소스가 바뀌면 이 스펙이 알려 준다)",
				function()
					for _, line in { SLACK_LINE, RIVER_LINE, RANK_LINE, BASE_LINE, TAPER_LINE, RAMP_LINE } do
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
				expect(uniformTilesOk(result, LAND, 0)).toBe(true)
				expect(uniformTilesOk(result, BED, cfg.Coast.SeaDepth)).toBe(true)
				-- 여유가 있을수록 안전 쪽(경계 타일이 같거나 많다)
				local withMargin = mod.build(tcfg, plan, Kit)
				expect(withMargin.Stats.EdgeTiles).toBeGreaterThanOrEqual(result.Stats.EdgeTiles)
			end
		)
	end)

	t.describe("변이: 강 깊이 무시(River.depthAt 항 삭제)", function()
		t.test("강 열이 육지로 나와 강 중심선·해석식 정답 검사가 잡는다", function()
			local failed = failedChecks(loadMutant({ { RIVER_LINE, "local riverDepth: number = 0" } }))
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
end
