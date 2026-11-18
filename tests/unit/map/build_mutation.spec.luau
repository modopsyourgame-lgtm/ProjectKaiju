--!nonstrict
-- 3b단계 build-logic 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
--   MapBuildPlan: 도로 윗면 오프셋 무시 / 도로 끝 연장 무시 / 긴 도로 분할 무시 / 다리 윗면 오프셋 무시 / ShowLabel 무시 / 이름 중복 허용 / Id 중복 허용
--     (D-377 2단계 높이 지형) 건물 높이 무시(평지 가정) / 건물 부지 최저점 → 중심 높이 / Yaw 90 가로·세로 교환 무시 / 나무 높이 무시 / 도로 단면 무시 / Pitch 무시 /
--     3차원 길이 → 수평 길이 / 끝 연장을 모든 조각에 넣음 / 단면 합침 과다·과소
--     (D-380 교각) 윗면의 상판 두께 항 삭제 / 바닥의 PierEmbed 항 삭제 / 높이(Size.y) 항 삭제 / 중심을 윗면으로 / 높이 0 이하 검사 삭제 / 교각 에셋 검사 삭제
--   SpawnRules  : pick 이 폴백 없이 nil 반환 / NaN 점 거르기 삭제 / 바다 점 높이를 지면 높이로
--                 / (D-377 2단계 높이 지형) 육지 점 높이를 평지로 · pick 이 지면 높이 함수를 안 넘김 · 마지막 위치 높이를 평지로
-- 각 검사(check)는 모듈을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다
-- (오류로 죽는 것도 실패로 센다). 검사 이름이 곧 "어느 스펙에서 잡혔는지"다.
local Mutate = require("../../support/Mutate")

return function(t)
	local MapBuildPlan = t.load("shared/Logic/MapBuildPlan")
	local MapHeight = t.load("shared/Logic/MapHeight")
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

	-- 높이 지형 계획(2단계, D-377): 기울어진 평면 격자 h = 60 + 0.05 x + 0.025 z(칸 중심 값이 0.25 의 배수라 어디서나 쌍선형 보간 = 평면 식) + 도로 단면
	local function planeHeight(x, z)
		return 60 + 0.05 * x + 0.025 * z
	end
	local function heightPlan()
		local cols = 70
		local values, water = {}, {}
		for row = 0, cols - 1 do
			for col = 0, cols - 1 do
				values[row * cols + col + 1] = planeHeight(-590 + 20 * col, -590 + 20 * row)
				water[row * cols + col + 1] = false
			end
		end
		local plan = miniPlan()
		plan.Terrain = {
			Height = MapHeight.pack({
				OriginX = -600,
				OriginZ = -600,
				CellSize = 20,
				Cols = cols,
				Rows = cols,
				H = values,
				Water = water,
				Dist = {},
			}, 0.25),
		}
		plan.Buildings = {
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
				Id = "CD1-0002",
				Kind = "CityLow",
				Center = { x = -100, z = 200 },
				Yaw = 0,
				Size = { w = 40, d = 30 },
				Height = 30,
				Zone = "CD1",
			},
		}
		plan.Trees = { { x = -400, z = 0, h = 20, d = 4 } }
		table.insert(
			plan.Roads.Segments,
			{ Id = "RA00002", Kind = "Arterial", A = { x = 0, z = 0 }, B = { x = 100, z = 0 }, Width = 20 }
		)
		plan.Roads.Profiles = {
			-- 중간에서 꺾이는 오르막(10 → 20) 뒤 평평: 두 조각
			RA00001 = { { x = 0, z = 0, y = 10 }, { x = 0, z = -50, y = 20 }, { x = 0, z = -100, y = 20 } },
			-- 거의 직선(±0.2 이내 흔들림, 허용오차 0.4 안): 한 조각
			RA00002 = {
				{ x = 0, z = 0, y = 5 },
				{ x = 20, z = 0, y = 5.25 },
				{ x = 40, z = 0, y = 4.9 },
				{ x = 60, z = 0, y = 5.3 },
				{ x = 80, z = 0, y = 5.05 },
				{ x = 100, z = 0, y = 5.25 },
			},
		}
		return plan
	end
	local function buildHeight(M)
		return M.build(MapBuild, heightPlan(), { Kinds = Kinds, Assets = Assets, Names = Names, MapHeight = MapHeight })
	end
	-- 레코드 중심선(길이 축)의 양 끝점: Pos ∓ 앞 방향 × 반길이. 앞 방향 = CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0) 의 -Z
	local function centerlineEnds(r)
		local yaw, pitch = math.rad(r.Yaw), math.rad(r.Pitch or 0)
		local fx, fy, fz = -math.cos(pitch) * math.sin(yaw), math.sin(pitch), -math.cos(pitch) * math.cos(yaw)
		local half = r.Size.z / 2
		return { x = r.Pos.x - fx * half, y = r.Pos.y - fy * half, z = r.Pos.z - fz * half }, {
			x = r.Pos.x + fx * half,
			y = r.Pos.y + fy * half,
			z = r.Pos.z + fz * half,
		}
	end

	local heightChecks = {
		{
			"건물 중심 y = GroundY + 부지 다섯 점 최저 지면 높이 + 높이 / 2 (Yaw 0: 최저 모서리 (-120, 185))",
			function(M)
				local r = records(buildHeight(M))["CD1-0002"]
				return math.abs(r.Pos.y - (20 + planeHeight(-120, 185) + 15)) < EPS
			end,
		},
		{
			"Yaw 90 건물은 가로·세로를 바꿔 모서리를 잡는다 (최저 모서리 (85, -70))",
			function(M)
				local r = records(buildHeight(M))["CD1-0001"]
				return math.abs(r.Pos.y - (20 + planeHeight(85, -70) + 45)) < EPS
			end,
		},
		{
			"나무 중심 y = GroundY + 중심 지면 높이 + 높이 / 2",
			function(M)
				local r = records(buildHeight(M))["Tree00001"]
				return math.abs(r.Pos.y - (20 + planeHeight(-400, 0) + 10)) < EPS
			end,
		},
		{
			"꺾인 도로 단면은 기울어진 두 조각이다(오르막 Pitch 11.31 + 평지 Pitch 없음)",
			function(M)
				local rec = records(buildHeight(M))
				return rec["RA00001"] == nil
					and rec["RA00001#1"] ~= nil
					and rec["RA00001#2"] ~= nil
					and rec["RA00001#1"].Pitch == 11.31
					and rec["RA00001#2"].Pitch == nil
			end,
		},
		{
			"기울어진 조각의 길이 = 3차원 길이 + 시작 연장",
			function(M)
				local r = records(buildHeight(M))["RA00001#1"]
				return r ~= nil and math.abs(r.Size.z - (math.sqrt(50 ^ 2 + 10 ^ 2) + 20 * PARTS.RoadEndExtend)) < 1e-6
			end,
		},
		{
			"끝 연장은 맨 끝 조각에만: 두 조각이 이음새에서 맞닿는다(꺾이는 곳에 연장이 겹치지 않는다)",
			function(M)
				local rec = records(buildHeight(M))
				if rec["RA00001#1"] == nil or rec["RA00001#2"] == nil then
					return false
				end
				local _, firstEnd = centerlineEnds(rec["RA00001#1"])
				local secondStart = centerlineEnds(rec["RA00001#2"])
				local gap = math.sqrt(
					(firstEnd.x - secondStart.x) ^ 2
						+ (firstEnd.y - secondStart.y) ^ 2
						+ (firstEnd.z - secondStart.z) ^ 2
				)
				return gap < 0.05
			end,
		},
		{
			"거의 직선인 단면(허용오차 이내 흔들림)은 한 조각으로 합친다",
			function(M)
				local rec = records(buildHeight(M))
				return rec["RA00002"] ~= nil and rec["RA00002#1"] == nil and rec["RA00002"].Pitch == 0.14
			end,
		},
	}

	-- 교각(D-380): 다리 BR001 아래 교각 하나(윗면 = 상판 밑면, 바닥 = 물 바닥 - PierEmbed). 높이 격자 없는 평지 계획
	local DECK = Assets[Kinds.BridgeAsset].Size[2]
	local function pierPlan()
		local plan = miniPlan()
		plan.Roads.Piers = {
			{
				Id = "BR001-P01",
				BridgeId = "BR001",
				x = 0,
				z = -150,
				Yaw = 0,
				Width = 14,
				Thickness = 8,
				Bottom = -24.5,
				Top = 10,
			},
		}
		return plan
	end
	local function pier(M, plan, assets)
		return records(build(M, plan or pierPlan(), assets))["BR001-P01"]
	end
	local pierChecks = {
		{
			"교각 윗면 = GroundY + 상판 높이 + BridgeTopOffset - 상판 두께(상판 밑면)",
			function(M)
				local r = pier(M)
				return math.abs(r.Pos.y + r.Size.y / 2 - (20 + 10 + PARTS.BridgeTopOffset - DECK)) < EPS
			end,
		},
		{
			"교각 바닥 = GroundY + 물 바닥 - PierEmbed(물 바닥 아래로 박힌다)",
			function(M)
				local r = pier(M)
				return math.abs(r.Pos.y - r.Size.y / 2 - (20 - 24.5 - PARTS.PierEmbed)) < EPS
			end,
		},
		{
			"교각 높이(Size.y) = 윗면 - 바닥",
			function(M)
				local r = pier(M)
				local top, bottom = 20 + 10 + PARTS.BridgeTopOffset - DECK, 20 - 24.5 - PARTS.PierEmbed
				return math.abs(r.Size.y - (top - bottom)) < EPS
			end,
		},
		{
			"교각 중심 y = 윗면과 바닥의 가운데",
			function(M)
				local r = pier(M)
				local top, bottom = 20 + 10 + PARTS.BridgeTopOffset - DECK, 20 - 24.5 - PARTS.PierEmbed
				return math.abs(r.Pos.y - (top + bottom) / 2) < EPS
			end,
		},
		{
			"교각 높이가 0 이하이면 error",
			function(M)
				local plan = pierPlan()
				plan.Roads.Piers[1].Top = -50
				plan.Roads.Piers[1].Bottom = -10
				return not pcall(build, M, plan) and pier(M) ~= nil
			end,
		},
		{
			"교각 에셋이 Assets 에 없으면 error",
			function(M)
				local assets = deepCopy(Assets)
				assets.MapRoad_Pier = nil
				return not pcall(build, M, pierPlan(), assets) and #build(M).Records == 4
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
	-- 높이 지형 시험용 지면: 서쪽으로 갈수록 높아지는 비탈(월드 Y = GroundY + 높이)이고 점마다 값이 다르다
	local function groundAt(x, _z)
		return PLAN_HEIGHTS.GroundY + math.max(0, -x) / 10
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
		-- D-377 2단계(높이 지형): 육지 점·마지막 위치의 높이는 그 자리의 지면 높이다
		{
			"Land·Road 점 높이 = 그 점의 지면 높이 + SpawnHeightOffset (높이 지형)",
			function(S)
				local plan = { GroundY = 20, WaterY = 16, Spawn = { Military = {}, Civilian = {}, Monster = {} } }
				local land =
					S.poseFor(MapBuild.Spawn, Spawn.SpawnHeightOffset, plan, point("K:1", -500, 10, "Land"), groundAt)
				local road =
					S.poseFor(MapBuild.Spawn, Spawn.SpawnHeightOffset, plan, point("C:1", 500, 10, "Road"), groundAt)
				return land.y == groundAt(-500, 10) + Spawn.SpawnHeightOffset
					and road.y == groundAt(500, 10) + Spawn.SpawnHeightOffset
					and land.y ~= road.y
			end,
		},
		{
			"pick 은 deps.GroundYAt 을 점 높이에 쓴다 (높이 지형)",
			function(S)
				local deps = { SpawnPlan = SpawnPlan, GroundYAt = groundAt }
				local plan = planWith({ Military = {}, Civilian = {}, Monster = { point("K:1", -500, 10, "Land") } })
				local pose, source = S.pick(
					deps,
					MapBuild.Spawn,
					Spawn.SpawnHeightOffset,
					plan,
					"Monster",
					SpawnPlan.newState(),
					Rng.new(1)
				)
				return source == "Plan" and pose.y == groundAt(-500, 10) + Spawn.SpawnHeightOffset
			end,
		},
		{
			"마지막 위치(Fallback)도 그 자리의 지면 높이를 쓴다 (높이 지형)",
			function(S)
				local deps = { SpawnPlan = SpawnPlan, GroundYAt = groundAt }
				local plan = planWith({ Military = {}, Civilian = {}, Monster = {} })
				local pose, source = S.pick(
					deps,
					MapBuild.Spawn,
					Spawn.SpawnHeightOffset,
					plan,
					"Military",
					SpawnPlan.newState(),
					Rng.new(1)
				)
				local fallback = MapBuild.Spawn.FallbackPosition
				return source == "Fallback"
					and pose.y
						== groundAt(fallback.X, fallback.Z) + Spawn.SpawnHeightOffset + MapBuild.Spawn.FallbackExtraHeight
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
			"도로 윗면 오프셋 무시(addPiece 의 윗면 오프셋 항 삭제)",
			"MapBuildPlan.luau",
			"topOffset - thickness / HALF",
			"0 - thickness / HALF",
			buildChecks,
			"도로 윗면 = GroundY + RoadTopOffset",
		},
		{
			"도로 끝 연장 무시(조각 길이에 startExtend + endExtend 를 더하지 않음)",
			"MapBuildPlan.luau",
			"local total = base + startExtend + endExtend",
			"local total = base",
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
			"다리 윗면 오프셋 무시(다리가 도로 오프셋을 씀)",
			"MapBuildPlan.luau",
			"parts.BridgeTopOffset,",
			"parts.RoadTopOffset,",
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
		-- 높이 지형(2단계, D-377)
		{
			"건물 높이 무시(평지 가정: 중심 y = GroundY + 높이 / 2)",
			"MapBuildPlan.luau",
			"y = groundY + footprintHeight(b.Center.x, b.Center.z, b.Size.w, b.Size.d, b.Yaw) + b.Height / HALF,",
			"y = groundY + b.Height / HALF,",
			heightChecks,
			"건물 중심 y = GroundY + 부지 다섯 점 최저 지면 높이 + 높이 / 2 (Yaw 0: 최저 모서리 (-120, 185))",
		},
		{
			"건물 부지 최저점 무시(모서리를 보지 않고 중심 높이만)",
			"MapBuildPlan.luau",
			"low = math.min(low, heightAt(cx + sx * hw, cz + sz * hd))",
			"low = low",
			heightChecks,
			"건물 중심 y = GroundY + 부지 다섯 점 최저 지면 높이 + 높이 / 2 (Yaw 0: 최저 모서리 (-120, 185))",
		},
		{
			"Yaw 90·270 건물의 가로·세로 교환 무시",
			"MapBuildPlan.luau",
			"if yaw % 180 == 90 then",
			"if false then",
			heightChecks,
			"Yaw 90 건물은 가로·세로를 바꿔 모서리를 잡는다 (최저 모서리 (85, -70))",
		},
		{
			"나무 높이 무시(평지 가정)",
			"MapBuildPlan.luau",
			"y = groundY + heightAt(tree.x, tree.z) + tree.h / HALF,",
			"y = groundY + tree.h / HALF,",
			heightChecks,
			"나무 중심 y = GroundY + 중심 지면 높이 + 높이 / 2",
		},
		{
			"도로 단면 무시(항상 중점 높이의 수평 한 조각)",
			"MapBuildPlan.luau",
			"if profile ~= nil and #profile >= 2 then",
			"if false then",
			heightChecks,
			"꺾인 도로 단면은 기울어진 두 조각이다(오르막 Pitch 11.31 + 평지 Pitch 없음)",
		},
		{
			"Pitch 무시(기울어진 조각의 기울기를 레코드에 담지 않음)",
			"MapBuildPlan.luau",
			"Pitch = if math.abs(dy) > 0 then round2(math.deg(math.atan2(dy, run))) else nil,",
			"Pitch = nil,",
			heightChecks,
			"꺾인 도로 단면은 기울어진 두 조각이다(오르막 Pitch 11.31 + 평지 Pitch 없음)",
		},
		{
			"3차원 길이 대신 수평 길이를 씀(오르막 조각이 짧아진다)",
			"MapBuildPlan.luau",
			"local length3 = math.sqrt(run * run + dy * dy)",
			"local length3 = run",
			heightChecks,
			"기울어진 조각의 길이 = 3차원 길이 + 시작 연장",
		},
		{
			"끝 연장을 모든 조각에 넣음(첫 조각 시작 연장 조건 삭제)",
			"MapBuildPlan.luau",
			"if k == count then extend else 0,",
			"extend,",
			heightChecks,
			"끝 연장은 맨 끝 조각에만: 두 조각이 이음새에서 맞닿는다(꺾이는 곳에 연장이 겹치지 않는다)",
		},
		{
			"단면 합침 안 함(허용오차를 넘는 점이 없어도 모든 정점을 남김)",
			"MapBuildPlan.luau",
			"if worstIndex > 0 and worst > tolerance then",
			"if worstIndex > 0 then",
			heightChecks,
			"거의 직선인 단면(허용오차 이내 흔들림)은 한 조각으로 합친다",
		},
		{
			"단면 합침 과다(허용오차를 무시하고 항상 합침)",
			"MapBuildPlan.luau",
			"if worstIndex > 0 and worst > tolerance then",
			"if false then",
			heightChecks,
			"꺾인 도로 단면은 기울어진 두 조각이다(오르막 Pitch 11.31 + 평지 Pitch 없음)",
		},
		-- 교각(D-380)
		{
			"교각 윗면이 상판 두께를 무시(윗면 = 상판 중심선 높이 + 오프셋: 교각이 상판을 뚫고 나온다)",
			"MapBuildPlan.luau",
			"local top = groundY + pier.Top + parts.BridgeTopOffset - deckThickness",
			"local top = groundY + pier.Top + parts.BridgeTopOffset",
			pierChecks,
			"교각 윗면 = GroundY + 상판 높이 + BridgeTopOffset - 상판 두께(상판 밑면)",
		},
		{
			"교각 바닥이 PierEmbed 를 무시(물 바닥에 얹히기만 한다)",
			"MapBuildPlan.luau",
			"local bottom = groundY + pier.Bottom - parts.PierEmbed",
			"local bottom = groundY + pier.Bottom",
			pierChecks,
			"교각 바닥 = GroundY + 물 바닥 - PierEmbed(물 바닥 아래로 박힌다)",
		},
		{
			"교각 높이를 윗면 높이로(Size.y = top)",
			"MapBuildPlan.luau",
			"y = top - bottom, z = pier.Thickness",
			"y = top, z = pier.Thickness",
			pierChecks,
			"교각 높이(Size.y) = 윗면 - 바닥",
		},
		{
			"교각 중심을 윗면으로(가운데가 아니다)",
			"MapBuildPlan.luau",
			"y = (top + bottom) / HALF, z = pier.z",
			"y = top, z = pier.z",
			pierChecks,
			"교각 중심 y = 윗면과 바닥의 가운데",
		},
		{
			"교각 높이 0 이하 검사 삭제",
			"MapBuildPlan.luau",
			"if not (top > bottom) then",
			"if false then",
			pierChecks,
			"교각 높이가 0 이하이면 error",
		},
		{
			"교각 에셋 존재 검사 삭제",
			"MapBuildPlan.luau",
			'assetOf(Assets, pierAsset, "교각", pier.Id)',
			"local _ = pierAsset",
			pierChecks,
			"교각 에셋이 Assets 에 없으면 error",
		},
		{
			"pick 이 폴백 없이 nil 반환",
			"SpawnRules.luau",
			'return SpawnRules.fallbackPose(spawnCfg, spawnHeightOffset, plan, deps.GroundYAt), "Fallback"',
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
		{
			"육지 점 높이를 평지(GroundY)로(높이 격자 무시)",
			"SpawnRules.luau",
			"y = landSurfaceY(plan, groundYAt, point.x, point.z) + spawnHeightOffset",
			"y = plan.GroundY + spawnHeightOffset",
			spawnChecks,
			"Land·Road 점 높이 = 그 점의 지면 높이 + SpawnHeightOffset (높이 지형)",
		},
		{
			"pick 이 지면 높이 함수(deps.GroundYAt)를 점 높이에 넘기지 않음",
			"SpawnRules.luau",
			"return SpawnRules.poseFor(spawnCfg, spawnHeightOffset, plan, point, deps.GroundYAt)",
			"return SpawnRules.poseFor(spawnCfg, spawnHeightOffset, plan, point)",
			spawnChecks,
			"pick 은 deps.GroundYAt 을 점 높이에 쓴다 (높이 지형)",
		},
		{
			"마지막 위치(Fallback) 높이를 평지(GroundY)로",
			"SpawnRules.luau",
			"y = finiteOr(landSurfaceY(plan, groundYAt, x, z), finiteOr(plan.GroundY, 0))",
			"y = finiteOr(plan.GroundY, 0)",
			spawnChecks,
			"마지막 위치(Fallback)도 그 자리의 지면 높이를 쓴다 (높이 지형)",
		},
	}

	t.test("원본 MapBuildPlan 은 모든 검사를 통과한다", function()
		expect(failedNames(buildChecks, MapBuildPlan)).toEqual({})
	end)

	t.test("원본 MapBuildPlan 은 높이 지형 검사도 모두 통과한다", function()
		expect(failedNames(heightChecks, MapBuildPlan)).toEqual({})
	end)

	t.test("원본 MapBuildPlan 은 교각 검사도 모두 통과한다", function()
		expect(failedNames(pierChecks, MapBuildPlan)).toEqual({})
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
