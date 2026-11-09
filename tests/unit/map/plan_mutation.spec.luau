--!nonstrict
-- 3a단계 plan 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
--   ① PlanHash: 해시가 키 정렬을 무시하면(정렬 줄 삭제) 삽입 순서만 다른 같은 계획의 해시가 달라진다 → 스펙이 잡는다.
--   ② MapPlan.validate: 검사 항목(함수 호출 한 줄 또는 판정 한 줄)을 삭제하면 그 항목이 잡아야 할 위반 계획을 통과시킨다 → 스펙이 잡는다.
-- 위반 계획(tamper)은 완성된 기본 설정 계획을 얕게 복사해 한 곳만 망가뜨린 것이다. 각 사례는 원본 validate 가 위반을 보고하고,
-- 변이체(항목 삭제)는 그 위반을 보고하지 못해야(오류로 죽는 것도 포함) 통과한다. 사례 이름이 곧 "어느 스펙에서 잡혔는지"다.
local Mutate = require("../../support/Mutate")
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local MapPlan = t.load("shared/Logic/MapPlan")
	local PlanHash = t.load("shared/Logic/PlanHash")
	local expect = t.expect
	local cfg = TestConfig.default()
	local LOGIC = "src/shared/Logic/"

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

	-- 얕은 복사 + 덮어쓰기 / 배열 한 칸 교체
	local function with(source, changes)
		local copy = table.clone(source)
		for key, value in changes do
			copy[key] = value
		end
		return copy
	end

	local function replaceAt(list, index, item)
		local copy = table.clone(list)
		copy[index] = item
		return copy
	end

	local function findIndex(list, predicate)
		for i, item in list do
			if predicate(item) then
				return i
			end
		end
		error("시험 준비 실패: 조건에 맞는 항목이 없다")
	end

	-- ① PlanHash 변이 -------------------------------------------------------------------------------

	t.describe("변이: 해시가 키 정렬을 무시한다(PlanHash)", function()
		local function manyKeys()
			local keys = {}
			for i = 1, 60 do
				table.insert(keys, "Key" .. string.format("%03d", (i * 37) % 101))
			end
			return keys
		end
		local function buildWithOrder(keys)
			local result = {}
			for _, key in keys do
				result[key] = { Value = #key, Name = key }
			end
			return result
		end
		local function reversed(list)
			local copy = {}
			for i = #list, 1, -1 do
				table.insert(copy, list[i])
			end
			return copy
		end
		-- 삽입 순서만 다른 같은 내용(안쪽 표 / 최상위)의 해시가 같아야 한다 → 같은 시드 계획은 같은 해시
		local checks = {
			{
				"같은 내용의 테이블은 만든 순서와 상관없이 같은 해시다(안쪽 표)",
				function(M)
					return M.of({ Data = buildWithOrder(manyKeys()) })
						== M.of({ Data = buildWithOrder(reversed(manyKeys())) })
				end,
			},
			{
				"같은 내용의 테이블은 만든 순서와 상관없이 같은 해시다(최상위)",
				function(M)
					return M.of(buildWithOrder(manyKeys())) == M.of(buildWithOrder(reversed(manyKeys())))
				end,
			},
		}
		local function failedNames(module)
			local failed = {}
			for _, check in checks do
				local ok, result = pcall(check[2], module)
				if not ok or result ~= true then
					table.insert(failed, check[1])
				end
			end
			return failed
		end

		t.test("원본은 두 검사를 모두 통과한다", function()
			expect(failedNames(PlanHash)).toEqual({})
		end)

		t.test(
			"안쪽 표의 키 정렬 줄을 지운 변이체는 '… 같은 해시다(안쪽 표)' 에서 잡힌다",
			function()
				local mutant = Mutate.load(LOGIC .. "PlanHash.luau", "table.sort(keys, keyLess)", "")
				expect(table.find(failedNames(mutant), checks[1][1]) ~= nil).toBe(true)
			end
		)

		t.test(
			"최상위 키 정렬 줄을 지운 변이체는 '… 같은 해시다(최상위)' 에서 잡힌다",
			function()
				local mutant = Mutate.load(LOGIC .. "PlanHash.luau", "table.sort(keys)", "")
				expect(table.find(failedNames(mutant), checks[2][1]) ~= nil).toBe(true)
			end
		)
	end)

	-- ② validate 항목 삭제 변이 ----------------------------------------------------------------------

	-- 위반 사례: Name(스펙 이름), Expect(위반 설명에 들어 있어야 하는 문장 조각), Delete({찾을 문자열, 바꿀 문자열}),
	-- Tamper(plan) → 망가뜨린 계획(얕은 복사), Cfg(선택) → 바꾼 설정
	local function tamperCases()
		local plan = getPlan()
		local firstArterial = findIndex(plan.Roads.Segments, function(s)
			return s.Kind == "Arterial"
		end)
		local arterial = plan.Roads.Segments[firstArterial]
		local navalIndex = findIndex(plan.Bases, function(b)
			return b.Kind == "Naval"
		end)
		local naval = plan.Bases[navalIndex]
		local pierIndex = findIndex(naval.Structures, function(s)
			return s.Kind == "Pier"
		end)

		local function moveBuilding(index, x, z)
			return with(plan, {
				Buildings = replaceAt(
					plan.Buildings,
					index,
					with(plan.Buildings[index], { Center = { x = x, z = z } })
				),
			})
		end
		local function changeNaval(changes)
			return with(plan, { Bases = replaceAt(plan.Bases, navalIndex, with(naval, changes)) })
		end

		return {
			{
				Name = "함수·메타테이블·순환이 있으면 직렬화 가능 위반",
				Expect = "직렬화 가능",
				Delete = { "checkSerializable(state)", "" },
				Tamper = function()
					return with(plan, { Extra = function() end })
				end,
			},
			{
				Name = "Seed 가 Config 와 다르면 계획 머리말 위반",
				Expect = "계획 머리말",
				Delete = { "checkHeader(state)", "" },
				Tamper = function()
					return with(plan, { Seed = plan.Seed + 1 })
				end,
			},
			{
				Name = "Hash 가 내용과 맞지 않으면 위반",
				Expect = "Hash 가 계획 내용과 맞지 않는다",
				Delete = { "elseif plan.Hash ~= state.Kit.PlanHash.of(plan) then", "elseif false then" },
				Tamper = function()
					return with(plan, { Hash = "0123456789abcdef" })
				end,
			},
			{
				Name = "도시 구역 사각형이 사양 좌표와 다르면 위반",
				Expect = "사양 좌표",
				Delete = { "checkSpecCoordinates(state)", "" },
				Tamper = function()
					local zone =
						with(plan.Zones[1], { Rect = with(plan.Zones[1].Rect, { x0 = plan.Zones[1].Rect.x0 + 50 }) })
					return with(plan, { Zones = replaceAt(plan.Zones, 1, zone) })
				end,
			},
			{
				Name = "Buildings 가 Id 오름차순이 아니면 위반",
				Expect = "정렬(Id 오름차순",
				Delete = { "checkSorting(state)", "" },
				Tamper = function()
					local list = replaceAt(plan.Buildings, 1, plan.Buildings[2])
					list[2] = plan.Buildings[1]
					return with(plan, { Buildings = list })
				end,
			},
			{
				Name = "항행 구간 점이 마스크에서 육지면 항행 마스크 일관성 위반",
				Expect = "항행 마스크 일관성",
				Delete = { "checkNavMask(state)", "" },
				Tamper = function()
					local point = plan.Nav.Reaches[1].Points[1]
					local water = table.clone(plan.Terrain.Water)
					local index = Kit.MapSpace.cellIndex(water, point.x, point.z)
					water.Class = string.sub(water.Class, 1, index - 1) .. "\0" .. string.sub(water.Class, index + 1)
					return with(plan, { Terrain = with(plan.Terrain, { Water = water }) })
				end,
			},
			{
				Name = "건물 Yaw 가 90 의 배수가 아니면 위반",
				Expect = "90 의 배수가 아니다",
				Delete = { "checkBuildingFields(state)", "" },
				Tamper = function()
					return with(
						plan,
						{ Buildings = replaceAt(plan.Buildings, 1, with(plan.Buildings[1], { Yaw = 45 })) }
					)
				end,
			},
			{
				Name = "물 위 건물 없음: 바다에 놓은 건물은 위반",
				Expect = "물 위 건물 없음",
				Delete = { "checkBuildingsOnLand(state)", "" },
				Tamper = function()
					return moveBuilding(1, 4000, 0)
				end,
			},
			{
				Name = "건물끼리 겹침 없음: 같은 자리의 두 건물은 위반",
				Expect = "건물끼리 겹침 없음",
				Delete = { "checkBuildingOverlap(state)", "" },
				Tamper = function()
					return moveBuilding(2, plan.Buildings[1].Center.x, plan.Buildings[1].Center.z)
				end,
			},
			{
				Name = "도로 위 건물 없음: 간선도로 한가운데의 건물은 위반",
				Expect = "도로 위 건물 없음",
				Delete = { "checkBuildingsVsRoads(state)", "" },
				Tamper = function()
					return moveBuilding(1, (arterial.A.x + arterial.B.x) / 2, (arterial.A.z + arterial.B.z) / 2)
				end,
			},
			{
				Name = "건물과 기지 영역은 겹치지 않는다: 기지 중심의 건물은 위반",
				Expect = "영역 안에 있다",
				Delete = { "checkBuildingsVsBases(state)", "" },
				Tamper = function()
					return moveBuilding(1, plan.Bases[1].Center.x, plan.Bases[1].Center.z)
				end,
			},
			{
				Name = "마을 13~17곳: 마을이 12곳이면 위반",
				Expect = "마을 " .. (#plan.Towns - 1) .. "곳",
				Delete = { "if #plan.Towns < towns.CountMin or #plan.Towns > towns.CountMax then", "if false then" },
				Tamper = function()
					return with(plan, { Towns = table.move(plan.Towns, 1, #plan.Towns - 1, 1, {}) })
				end,
				Setup = function()
					-- CountMin 을 현재 마을 수로 올려서 "하나 줄이면 위반"인 경계를 만든다
					local copy = copyOf(cfg)
					copy.Towns.CountMin = #plan.Towns
					return copy
				end,
			},
			{
				Name = "집 5~15채: 집이 3채인 마을은 위반",
				Expect = "집 3채",
				Delete = { "if count < towns.HousesMin or count > towns.HousesMax then", "if false then" },
				Tamper = function()
					local town = with(plan.Towns[1], { HouseIds = table.move(plan.Towns[1].HouseIds, 1, 3, 1, {}) })
					return with(plan, { Towns = replaceAt(plan.Towns, 1, town) })
				end,
			},
			{
				Name = "마을 간격: 같은 자리의 두 마을은 MinSpacing 위반",
				Expect = "MinSpacing",
				Delete = {
					"if pointDistance(a.Center, b.Center) < towns.MinSpacing - GEOMETRY_EPSILON then",
					"if false then",
				},
				Tamper = function()
					local town = with(plan.Towns[2], { Center = plan.Towns[1].Center })
					return with(plan, { Towns = replaceAt(plan.Towns, 2, town) })
				end,
			},
			{
				Name = "도로 그래프 연결: 간선을 모두 지우면 위반",
				Expect = "한 덩어리",
				Delete = { "if not kit.RoadNetwork.isConnected(roads) then", "if false then" },
				Tamper = function()
					return with(plan, { Roads = with(plan.Roads, { Edges = {} }) })
				end,
			},
			{
				Name = "도로-기지 겹침 없음: 해군기지 사령부를 가로지르는 간선은 위반",
				Expect = "기지 영역·구조물",
				Delete = {
					"if geom.segmentTouchesRect(a.x, a.z, b.x, b.z, o, width / 2 - GEOMETRY_EPSILON) then",
					"if false then",
				},
				Tamper = function()
					local c = naval.Center
					local through = with(arterial, { A = { x = c.x, z = c.z - 100 }, B = { x = c.x, z = c.z + 100 } })
					return with(plan, {
						Roads = with(plan.Roads, { Segments = replaceAt(plan.Roads.Segments, firstArterial, through) }),
					})
				end,
			},
			{
				Name = "다리는 MaxBridgeLength 이하: 1000 studs 더 긴 다리는 위반",
				Expect = "MaxBridgeLength",
				Delete = { "if length > cfg.MaxBridgeLength + GEOMETRY_EPSILON then", "if false then" },
				Tamper = function()
					local bridge = plan.Roads.Bridges[1]
					local moved = with(bridge, { B = { x = bridge.B.x + 1000, z = bridge.B.z } })
					return with(
						plan,
						{ Roads = with(plan.Roads, { Bridges = replaceAt(plan.Roads.Bridges, 1, moved) }) }
					)
				end,
			},
			{
				Name = "바다 위 도로 없음: 바다로 뻗은 간선은 위반",
				Expect = "위를 지난다",
				Delete = {
					"walkSegment(segment.A, segment.B, stepSize, function(x, z)",
					"walkSegment(segment.A, segment.A, stepSize, function(x, z)",
				},
				Tamper = function()
					local moved = with(arterial, { B = { x = 4000, z = 0 } })
					return with(plan, {
						Roads = with(plan.Roads, { Segments = replaceAt(plan.Roads.Segments, firstArterial, moved) }),
					})
				end,
			},
			{
				Name = "기지 5곳 육지 위: 바다 한가운데 기지는 위반",
				Expect = "중심이 육지가 아니다",
				Delete = { "checkBases(state)", "" },
				Tamper = function()
					return with(
						plan,
						{ Bases = replaceAt(plan.Bases, 1, with(plan.Bases[1], { Center = { x = 4000, z = 0 } })) }
					)
				end,
			},
			{
				Name = "해군기지 부두가 해안에 닿음: 육지에만 있는 부두는 위반",
				Expect = "육지와 바다를 모두 덮지 않는다",
				Delete = { "if not covers[0] or not covers[1] then", "if false then" },
				Tamper = function()
					local pier = naval.Structures[pierIndex]
					local short =
						with(pier, { Center = naval.Center, Size = { w = 10, d = pier.Size.d, h = pier.Size.h } })
					return changeNaval({ Structures = replaceAt(naval.Structures, pierIndex, short) })
				end,
			},
			{
				Name = "함선 소환 지점은 바다: 육지의 소환 지점은 위반",
				Expect = "항행 가능한 물이 아니다",
				Delete = {
					"if not state.Kit.NavMask.isNavigableIn(state.Grid, ship.Center.x, ship.Center.z) then",
					"if false then",
				},
				Tamper = function()
					local ship = with(naval.ShipSpawns[1], { Center = naval.Center })
					return changeNaval({ ShipSpawns = replaceAt(naval.ShipSpawns, 1, ship) })
				end,
			},
			{
				Name = "숲 총수 ≤ MaxTrees: 상한보다 하나 많으면 위반",
				Expect = "MaxTrees",
				Delete = { "if #plan.Trees > cfg.Forest.MaxTrees then", "if false then" },
				Tamper = function()
					return plan
				end,
				Setup = function()
					local copy = copyOf(cfg)
					copy.Forest.MaxTrees = #plan.Trees - 1
					return copy
				end,
			},
			{
				Name = "숲 = 도시·마을·기지·도로·물 밖: 도시 구역 한가운데의 나무는 위반",
				Expect = "숲 규칙",
				Delete = { "elseif not ok(tree.x, tree.z) then", "elseif false then" },
				Tamper = function()
					local rect = plan.Zones[1].Rect
					local tree = with(plan.Trees[1], { x = (rect.x0 + rect.x1) / 2, z = (rect.z0 + rect.z1) / 2 })
					return with(plan, { Trees = replaceAt(plan.Trees, 1, tree) })
				end,
			},
			{
				Name = "민간 스폰 점은 건물 밖: 건물 안의 점은 위반",
				Expect = "안에 있다",
				Delete = { "checkSpawn(state)", "" },
				Tamper = function()
					local building = plan.Buildings[1]
					local point = with(plan.Spawn.Civilian[1], { x = building.Center.x, z = building.Center.z })
					return with(
						plan,
						{ Spawn = with(plan.Spawn, { Civilian = replaceAt(plan.Spawn.Civilian, 1, point) }) }
					)
				end,
			},
			{
				Name = "개체 수 상한: 건물 상한 1 이면 예산 위반",
				Expect = "Budget.MaxBuildings",
				Delete = { "checkBudget(state)", "" },
				Tamper = function()
					return plan
				end,
				Setup = function()
					local copy = copyOf(cfg)
					copy.Budget.MaxBuildings = 1
					return copy
				end,
			},
			{
				Name = "Stats 일관성: 나무 수 통계가 틀리면 위반",
				Expect = "Stats 일관성",
				Delete = { "checkStats(state)", "" },
				Tamper = function()
					return with(plan, { Stats = with(plan.Stats, { Trees = plan.Stats.Trees + 1 }) })
				end,
			},
		}
	end

	local function reportOf(M, plan, useCfg)
		local ok, result = pcall(M.validate, plan, useCfg, Kit)
		if not ok then
			return nil -- 오류로 죽었다(위반을 보고하지 못함)
		end
		return table.concat(result, "\n")
	end

	local function contains(text, piece)
		return text ~= nil and string.find(text, piece, 1, true) ~= nil
	end

	t.describe(
		"변이: validate 항목 삭제 → 그 항목이 잡아야 할 위반 계획을 통과시킨다",
		function()
			t.test(
				"위반이 없는 계획은 원본·변이체 모두 통과한다(사례 계획의 바탕)",
				function()
					expect(MapPlan.validate(getPlan(), cfg, Kit)).toEqual({})
				end
			)

			for _, case in tamperCases() do
				t.test(case.Name .. " — 원본은 보고하고 항목을 삭제한 변이체는 놓친다", function()
					local tampered = case.Tamper()
					local useCfg = if case.Setup ~= nil then case.Setup() else cfg
					expect(contains(reportOf(MapPlan, tampered, useCfg), case.Expect)).toBe(true)
					local mutant = Mutate.load(LOGIC .. "MapPlan.luau", case.Delete[1], case.Delete[2])
					expect(contains(reportOf(mutant, tampered, useCfg), case.Expect)).toBe(false)
				end)
			end
		end
	)
end
