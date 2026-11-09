--!nonstrict
-- 3b단계 build-logic 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
--   MapBuildPlan: 도로 윗면 오프셋 무시 / 도로 끝 연장 무시 / 긴 도로 분할 무시 / 다리 윗면 오프셋 무시 / ShowLabel 무시 / 이름 중복 허용 / Id 중복 허용
--   SpawnRules  : pick 이 폴백 없이 nil 반환 / NaN 점 거르기 삭제 / 바다 점 높이를 지면 높이로
-- 각 검사(check)는 모듈을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다
-- (오류로 죽는 것도 실패로 센다). 검사 이름이 곧 "어느 스펙에서 잡혔는지"다.
local Mutate = require("../../support/Mutate")

return function(t)
	local MapBuildPlan = t.load("shared/Logic/MapBuildPlan")
	local SpawnRules = t.load("shared/Logic/SpawnRules")
	local SpawnPlan = t.load("shared/Logic/SpawnPlan")
	local MapBuild = t.load("shared/Config/MapBuild")
	local Spawn = t.load("shared/Config/Spawn")
	local Kinds = t.load("shared/Data/MapKinds")
	local Assets = t.load("shared/Assets/Map")
	local Names = t.load("shared/Names")
	local Rng = t.load("shared/Util/Rng")
	local expect = t.expect
	local LOGIC = "src/shared/Logic/"
	local PARTS = MapBuild.Parts
	local EPS = 1e-9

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

	-- 손으로 만든 최소 계획(지면 20, 수면 16)
	local function miniPlan()
		return {
			Hash = "H",
			Size = 1000,
			GroundY = 20,
			WaterY = 16,
			Buildings = {},
			Roads = {
				Segments = {
					{ Id = "RA00001", Kind = "Arterial", A = { x = 0, z = 0 }, B = { x = 0, z = -100 }, Width = 20 },
				},
				Bridges = {
					{ Id = "BR001", A = { x = 0, z = -100 }, B = { x = 0, z = -200 }, Width = 20, Length = 100 },
				},
			},
			Trees = {},
			Bases = {
				{
					Id = "B01",
					Structures = {
						{
							Id = "B01/Hq",
							Kind = "Hq",
							Center = { x = 300, z = 300 },
							Yaw = 0,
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
					SummonPads = {},
					ShipSpawns = {},
					AntiAirSlots = {},
				},
			},
		}
	end
	local function build(M, plan, assets)
		return M.build(MapBuild, plan or miniPlan(), { Kinds = Kinds, Assets = assets or Assets, Names = Names })
	end
	local function records(result)
		local map = {}
		for _, r in result.Records do
			map[r.Id] = r
		end
		return map
	end

	local buildChecks = {
		{
			"도로 윗면 = GroundY + RoadTopOffset",
			function(M)
				local r = records(build(M))["RA00001"]
				return math.abs(r.Pos.y + r.Size.y / 2 - (20 + PARTS.RoadTopOffset)) < EPS
			end,
		},
		{
			"도로 선분은 양 끝을 폭 × RoadEndExtend 만큼 늘린다",
			function(M)
				local r = records(build(M))["RA00001"]
				return math.abs(r.Size.z - (100 + 20 * PARTS.RoadEndExtend * 2)) < EPS
			end,
		},
		{
			"긴 도로 선분은 MaxPartLength 이하 조각으로 나뉜다(Part.Size 2048 한계)",
			function(M)
				local plan = miniPlan()
				plan.Roads.Segments[1].B = { x = 0, z = -5000 }
				local result = build(M, plan)
				for _, r in result.Records do
					if
						r.Size.x > PARTS.MaxPartLength
						or r.Size.y > PARTS.MaxPartLength
						or r.Size.z > PARTS.MaxPartLength
					then
						return false
					end
				end
				return true
			end,
		},
		{
			"다리 윗면 = GroundY + BridgeTopOffset",
			function(M)
				local r = records(build(M))["BR001"]
				return math.abs(r.Pos.y + r.Size.y / 2 - (20 + PARTS.BridgeTopOffset)) < EPS
			end,
		},
		{
			"이름표는 ShowLabel 켜진 에셋만",
			function(M)
				local assets = deepCopy(Assets)
				assets.MapBase_Hq.ShowLabel = false
				assets.MapPad_Soldier.ShowLabel = false
				local rec = records(build(M, nil, assets))
				local normal = records(build(M))
				return rec["B01/Hq"].Label == nil
					and rec["B01/SP01"].Label == nil
					and normal["B01/Hq"].Label == "B01/Hq"
			end,
		},
		{
			"같은 폴더 안에서 이름이 겹치면 error",
			function(M)
				local plan = miniPlan()
				local twin = deepCopy(plan.Bases[1].Structures[1])
				twin.Id = "Hq" -- 접두가 없어 이름이 "Hq" → "B01/Hq" 의 이름과 같다
				table.insert(plan.Bases[1].Structures, twin)
				return not pcall(build, M, plan)
			end,
		},
		{
			"같은 Id 가 두 번 나오면 error",
			function(M)
				local plan = miniPlan()
				local other = deepCopy(plan.Roads.Segments[1])
				other.Kind = "CityStreet" -- 다른 폴더라 이름은 겹치지 않지만 Id 는 계획 전체에서 유일해야 한다
				table.insert(plan.Roads.Segments, other)
				return not pcall(build, M, plan)
			end,
		},
	}

	local PLAN_HEIGHTS = { GroundY = 20, WaterY = 16 }
	local DEPS = { SpawnPlan = SpawnPlan }
	local function planWith(spawn)
		return { GroundY = PLAN_HEIGHTS.GroundY, WaterY = PLAN_HEIGHTS.WaterY, Spawn = spawn }
	end
	local function point(id, x, z, surface)
		return { Id = id, x = x, z = z, Yaw = 0, Surface = surface }
	end
	local function pick(S, spawn, faction)
		return S.pick(
			DEPS,
			MapBuild.Spawn,
			Spawn.SpawnHeightOffset,
			planWith(spawn),
			faction,
			SpawnPlan.newState(),
			Rng.new(1)
		)
	end

	local spawnChecks = {
		{
			"후보가 없는 계획에서도 pick 은 nil 이 아니라 Fallback Pose 를 돌려준다",
			function(S)
				local pose, source = pick(S, { Military = {}, Civilian = {}, Monster = {} }, "Military")
				return type(pose) == "table"
					and source == "Fallback"
					and pose.y == 20 + Spawn.SpawnHeightOffset + MapBuild.Spawn.FallbackExtraHeight
			end,
		},
		{
			"점 값이 NaN 이면 그 점은 쓰지 않는다(nil·NaN 을 돌려주지 않는다)",
			function(S)
				local pose =
					pick(S, { Military = {}, Civilian = { point("C:1", 0 / 0, 0, "Road") }, Monster = {} }, "Civilian")
				return type(pose) == "table" and pose.x == pose.x and pose.z == pose.z
			end,
		},
		{
			"바다 점 높이 = WaterY + SeaHeightOffset",
			function(S)
				local pose =
					pick(S, { Military = {}, Civilian = {}, Monster = { point("K:1", 4500, 0, "Sea") } }, "Monster")
				return pose.y == PLAN_HEIGHTS.WaterY + MapBuild.Spawn.SeaHeightOffset
			end,
		},
	}

	local function failedNames(checks, module)
		local failed = {}
		for _, check in checks do
			local ok, result = pcall(check[2], module)
			if not ok or result ~= true then
				table.insert(failed, check[1])
			end
		end
		return failed
	end

	local mutants = {
		{
			"도로 윗면 오프셋 무시(RoadTopOffset 항 삭제)",
			"MapBuildPlan.luau",
			"parts.RoadTopOffset - thickness / HALF",
			"0 - thickness / HALF",
			buildChecks,
			"도로 윗면 = GroundY + RoadTopOffset",
		},
		{
			"도로 끝 연장 무시",
			"MapBuildPlan.luau",
			"length + seg.Width * parts.RoadEndExtend * HALF",
			"length",
			buildChecks,
			"도로 선분은 양 끝을 폭 × RoadEndExtend 만큼 늘린다",
		},
		{
			"긴 도로 분할 무시(항상 한 조각)",
			"MapBuildPlan.luau",
			"local count = math.max(1, math.ceil(total / maxPartLength))",
			"local count = 1",
			buildChecks,
			"긴 도로 선분은 MaxPartLength 이하 조각으로 나뉜다(Part.Size 2048 한계)",
		},
		{
			"다리 윗면 오프셋 무시",
			"MapBuildPlan.luau",
			"parts.BridgeTopOffset - thickness / HALF",
			"parts.RoadTopOffset - thickness / HALF",
			buildChecks,
			"다리 윗면 = GroundY + BridgeTopOffset",
		},
		{
			"ShowLabel 무시(항상 이름표)",
			"MapBuildPlan.luau",
			"if spec.ShowLabel ~= false then",
			"if true then",
			buildChecks,
			"이름표는 ShowLabel 켜진 에셋만",
		},
		{
			"이름 중복 허용",
			"MapBuildPlan.luau",
			"if names[record.Name] then",
			"if false then",
			buildChecks,
			"같은 폴더 안에서 이름이 겹치면 error",
		},
		{
			"Id 중복 허용",
			"MapBuildPlan.luau",
			"if seenIds[record.Id] then",
			"if false then",
			buildChecks,
			"같은 Id 가 두 번 나오면 error",
		},
		{
			"pick 이 폴백 없이 nil 반환",
			"SpawnRules.luau",
			'return SpawnRules.fallbackPose(spawnCfg, spawnHeightOffset, plan), "Fallback"',
			'return nil, "Fallback"',
			spawnChecks,
			"후보가 없는 계획에서도 pick 은 nil 이 아니라 Fallback Pose 를 돌려준다",
		},
		{
			"NaN 점 거르기 삭제(x 검사 제거)",
			"SpawnRules.luau",
			"isFinite(point.x) and ",
			"",
			spawnChecks,
			"점 값이 NaN 이면 그 점은 쓰지 않는다(nil·NaN 을 돌려주지 않는다)",
		},
		{
			"바다 점 높이를 지면 높이로",
			"SpawnRules.luau",
			"y = plan.WaterY + spawnCfg.SeaHeightOffset",
			"y = plan.GroundY + spawnHeightOffset",
			spawnChecks,
			"바다 점 높이 = WaterY + SeaHeightOffset",
		},
	}

	t.test("원본 MapBuildPlan 은 모든 검사를 통과한다", function()
		expect(failedNames(buildChecks, MapBuildPlan)).toEqual({})
	end)

	t.test("원본 SpawnRules 는 모든 검사를 통과한다", function()
		expect(failedNames(spawnChecks, SpawnRules)).toEqual({})
	end)

	for _, mutant in mutants do
		local label, file, find, replace, checks, caughtBy =
			mutant[1], mutant[2], mutant[3], mutant[4], mutant[5], mutant[6]
		t.test(string.format("변이: %s → '%s' 에서 잡힌다", label, caughtBy), function()
			local module = Mutate.load(LOGIC .. file, find, replace)
			expect(table.find(failedNames(checks, module), caughtBy) ~= nil).toBe(true)
		end)
	end
end
