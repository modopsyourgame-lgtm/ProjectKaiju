--!nonstrict
-- 3b단계 build-logic: SpawnRules(계획 점 → 스폰 Pose, 폴백 체인). 계약: docs/stages/stage-3b.md §3.3, 결정 D-073·D-025.
-- 사양: "군대는 기지에서 스폰한다." / 안전장치: 스폰 공급자는 nil·NaN 을 돌려주지 않는다(후보가 없는 계획 포함).
local Kit = require("../../support/MapKit")

return function(t)
	local SpawnRules = t.load("shared/Logic/SpawnRules")
	local MapBuild = t.load("shared/Config/MapBuild")
	local Spawn = t.load("shared/Config/Spawn")
	local Names = t.load("shared/Names")
	local Rng = t.load("shared/Util/Rng")
	local SpawnPlan = Kit.SpawnPlan
	local expect = t.expect

	local CFG = MapBuild.Spawn
	local OFFSET = Spawn.SpawnHeightOffset
	local PLAN_BASE = { GroundY = 20, WaterY = 16 } -- 계획 모양(높이만): GroundY·WaterY(Config.Map 임시값과 같은 규칙)
	local DEPS = { SpawnPlan = SpawnPlan }

	local function point(id, x, z, yaw, surface)
		return { Id = id, x = x, z = z, Yaw = yaw, Surface = surface }
	end
	local function planWith(spawn)
		return { GroundY = PLAN_BASE.GroundY, WaterY = PLAN_BASE.WaterY, Spawn = spawn }
	end
	local function military(baseId, padId, x, z)
		local p = point("M:" .. padId, x, z, 90, "Land")
		p.Faction = Names.Faction.Military
		p.BaseId = baseId
		p.PadId = padId
		return p
	end
	local function isFinitePose(pose)
		for _, key in { "x", "y", "z", "Yaw" } do
			local v = pose[key]
			if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
				return false
			end
		end
		return true
	end

	t.describe("점 → Pose(높이·Yaw)", function()
		t.test("Land 점은 GroundY + SpawnHeightOffset, 좌표·Yaw·PointId 를 그대로 옮긴다", function()
			local pose = SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("K:0001", 120.5, -300, 135, "Land"))
			expect(pose).toEqual({
				x = 120.5,
				y = PLAN_BASE.GroundY + OFFSET,
				z = -300,
				Yaw = 135,
				Surface = "Land",
				PointId = "K:0001",
			})
		end)

		t.test("Road 점도 지면 높이다", function()
			local pose = SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("C:0001", 1, 2, 0, "Road"))
			expect(pose.y).toBe(PLAN_BASE.GroundY + OFFSET)
			expect(pose.Surface).toBe("Road")
		end)

		t.test("Sea 점은 WaterY + SeaHeightOffset 이다(지면 높이가 아니다)", function()
			local pose = SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("K:0002", 4000, 0, 270, "Sea"))
			expect(pose.y).toBe(PLAN_BASE.WaterY + CFG.SeaHeightOffset)
			expect(pose.y).never.toBe(PLAN_BASE.GroundY + OFFSET)
			expect(pose.Surface).toBe("Sea")
		end)

		t.test("Yaw 는 0 <= Yaw < 360 로 맞춘다(범위 안 값은 그대로)", function()
			expect(SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("a", 0, 0, 0, "Land")).Yaw).toBe(0)
			expect(SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("a", 0, 0, 359.99, "Land")).Yaw).toBe(359.99)
			expect(SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("a", 0, 0, 360, "Land")).Yaw).toBe(0)
			expect(SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("a", 0, 0, -90, "Land")).Yaw).toBe(270)
		end)

		t.test("x/z/Yaw 가 NaN·무한대이면 nil", function()
			local bad = { 0 / 0, math.huge, -math.huge }
			for _, value in bad do
				expect(SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("a", value, 0, 0, "Land"))).toBeNil()
				expect(SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("a", 0, value, 0, "Land"))).toBeNil()
				expect(SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("a", 0, 0, value, "Land"))).toBeNil()
			end
		end)

		t.test("값이 빠졌거나 Surface 를 모르면 nil", function()
			expect(SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("a", nil, 0, 0, "Land"))).toBeNil()
			expect(SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("a", 0, 0, nil, "Land"))).toBeNil()
			expect(SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("a", 0, 0, 0, "Lava"))).toBeNil()
			expect(SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("a", 0, 0, 0, nil))).toBeNil()
			expect(SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, nil)).toBeNil()
		end)

		t.test("GroundY 가 NaN 이면 높이가 유한하지 않아 nil", function()
			local plan = { GroundY = 0 / 0, WaterY = 16 }
			expect(SpawnRules.poseFor(CFG, OFFSET, plan, point("a", 0, 0, 0, "Land"))).toBeNil()
		end)

		t.test("입력 점을 바꾸지 않는다", function()
			local p = point("a", 1, 2, 3, "Land")
			SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, p)
			expect(p).toEqual(point("a", 1, 2, 3, "Land"))
		end)
	end)

	-- D-377 2단계(높이 지형): 육지·도로 점의 높이는 평지(GroundY)가 아니라 "그 점의 지면 높이"(groundYAt) + SpawnHeightOffset 이다.
	t.describe("높이 지형: 점마다 지면 높이(groundYAt)를 쓴다", function()
		-- 서쪽으로 갈수록 높아지는 비탈(x = -1000 → +100, x = 0 → +0). 월드 Y = GroundY + 높이
		local function slope(x, _z)
			return PLAN_BASE.GroundY + math.max(0, -x) / 10
		end

		t.test("Land·Road 점은 그 점의 지면 높이 + SpawnHeightOffset 이다(점마다 다르다)", function()
			local high = SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("K:1", -1000, 0, 0, "Land"), slope)
			local low = SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("C:1", 0, 0, 0, "Road"), slope)
			expect(high.y).toBe(PLAN_BASE.GroundY + 100 + OFFSET)
			expect(low.y).toBe(PLAN_BASE.GroundY + OFFSET)
			expect(high.y).never.toBe(low.y)
			expect(high.Surface).toBe("Land")
			expect(low.Surface).toBe("Road")
		end)

		t.test("groundYAt 은 점의 x, z 를 받는다", function()
			local seen
			SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("K:1", 12.5, -7.25, 0, "Land"), function(x, z)
				seen = { x = x, z = z }
				return 50
			end)
			expect(seen).toEqual({ x = 12.5, z = -7.25 })
		end)

		t.test("Sea 점은 지형과 무관하게 수면 높이이고 groundYAt 을 부르지 않는다", function()
			local called = false
			local pose = SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("K:2", -1000, 0, 0, "Sea"), function()
				called = true
				return 999
			end)
			expect(pose.y).toBe(PLAN_BASE.WaterY + CFG.SeaHeightOffset)
			expect(called).toBe(false)
		end)

		t.test("groundYAt 이 NaN·무한대를 돌려주면 그 점은 쓰지 않는다(nil)", function()
			for _, bad in { 0 / 0, math.huge, -math.huge } do
				expect(SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("a", 0, 0, 0, "Land"), function()
					return bad
				end)).toBeNil()
			end
		end)

		t.test("groundYAt 이 없으면 평지(GroundY)다(옛 계획·합성 입력)", function()
			local pose = SpawnRules.poseFor(CFG, OFFSET, PLAN_BASE, point("a", -1000, 0, 0, "Land"))
			expect(pose.y).toBe(PLAN_BASE.GroundY + OFFSET)
		end)

		t.test("마지막 수단(fallbackPose)도 FallbackPosition 의 지면 높이를 쓴다", function()
			local pose = SpawnRules.fallbackPose(CFG, OFFSET, PLAN_BASE, function(x, z)
				expect(x).toBe(CFG.FallbackPosition.X)
				expect(z).toBe(CFG.FallbackPosition.Z)
				return 140
			end)
			expect(pose.y).toBe(140 + OFFSET + CFG.FallbackExtraHeight)
			expect(pose.y).never.toBe(PLAN_BASE.GroundY + OFFSET + CFG.FallbackExtraHeight)
		end)

		t.test(
			"fallbackPose: groundYAt 이 유한하지 않으면 GroundY 로 대체해 항상 유한하다",
			function()
				local pose = SpawnRules.fallbackPose(CFG, OFFSET, PLAN_BASE, function()
					return 0 / 0
				end)
				expect(isFinitePose(pose)).toBe(true)
				expect(pose.y).toBe(PLAN_BASE.GroundY + OFFSET + CFG.FallbackExtraHeight)
			end
		)

		t.test("pick: deps.GroundYAt 이 모든 출처(Plan·Alternate·Fallback)의 높이에 쓰인다", function()
			local deps = { SpawnPlan = SpawnPlan, GroundYAt = slope }
			local function pickWith(spawn, faction)
				return SpawnRules.pick(deps, CFG, OFFSET, planWith(spawn), faction, SpawnPlan.newState(), Rng.new(1))
			end
			local planned, plannedSource = pickWith({
				Military = {},
				Civilian = { point("C:0001", -500, 20, 45, "Road") },
				Monster = {},
				Vehicles = {},
			}, Names.Faction.Civilian)
			expect(plannedSource).toBe("Plan")
			expect(planned.y).toBe(PLAN_BASE.GroundY + 50 + OFFSET)

			local alternate, alternateSource = pickWith({
				Military = {},
				Civilian = {},
				Monster = { point("K:0001", -800, 0, 0, "Land") },
				Vehicles = {},
			}, Names.Faction.Military)
			expect(alternateSource).toBe("Alternate")
			expect(alternate.y).toBe(PLAN_BASE.GroundY + 80 + OFFSET)

			local fallback, fallbackSource =
				pickWith({ Military = {}, Civilian = {}, Monster = {}, Vehicles = {} }, Names.Faction.Monster)
			expect(fallbackSource).toBe("Fallback")
			expect(fallback.y).toBe(
				slope(CFG.FallbackPosition.X, CFG.FallbackPosition.Z) + OFFSET + CFG.FallbackExtraHeight
			)
		end)

		t.test("pick: 어떤 진영의 점이 높이 NaN 이면 다른 진영으로 넘어간다", function()
			local spawn = {
				Military = {},
				Civilian = { point("C:0001", 1, 1, 0, "Road") },
				Monster = { point("K:0001", 2, 2, 0, "Land") },
			}
			local deps = {
				SpawnPlan = SpawnPlan,
				GroundYAt = function(x)
					return if x == 1 then 0 / 0 else 30
				end,
			}
			local pose, source =
				SpawnRules.pick(deps, CFG, OFFSET, planWith(spawn), "Civilian", SpawnPlan.newState(), Rng.new(1))
			expect(source).toBe("Alternate")
			expect(pose.PointId).toBe("K:0001")
			expect(pose.y).toBe(30 + OFFSET)
		end)
	end)

	t.describe("마지막 수단(fallbackPose)", function()
		t.test(
			"FallbackPosition 에 SpawnHeightOffset + FallbackExtraHeight 를 더한 Land Pose, PointId 없음",
			function()
				local pose = SpawnRules.fallbackPose(CFG, OFFSET, PLAN_BASE)
				expect(pose).toEqual({
					x = CFG.FallbackPosition.X,
					y = PLAN_BASE.GroundY + OFFSET + CFG.FallbackExtraHeight,
					z = CFG.FallbackPosition.Z,
					Yaw = 0,
					Surface = "Land",
				})
				expect(pose.PointId).toBeNil()
			end
		)

		t.test("설정·계획 값이 NaN 이어도 유한한 값만 돌려준다", function()
			local cfg =
				{ SeaHeightOffset = 3, FallbackPosition = { X = 0 / 0, Z = math.huge }, FallbackExtraHeight = 0 / 0 }
			local pose = SpawnRules.fallbackPose(cfg, OFFSET, { GroundY = 0 / 0, WaterY = 0 / 0 })
			expect(isFinitePose(pose)).toBe(true)
		end)
	end)

	t.describe("pick: 폴백 체인", function()
		local function pick(spawn, faction, state, seed)
			return SpawnRules.pick(
				DEPS,
				CFG,
				OFFSET,
				planWith(spawn),
				faction,
				state or SpawnPlan.newState(),
				Rng.new(seed or 1)
			)
		end

		t.test("요청 진영에 점이 있으면 그 점의 Pose 와 출처 Plan", function()
			local spawn =
				{ Military = {}, Civilian = { point("C:0001", 10, 20, 45, "Road") }, Monster = {}, Vehicles = {} }
			local pose, source = pick(spawn, Names.Faction.Civilian)
			expect(source).toBe("Plan")
			expect(pose.PointId).toBe("C:0001")
			expect(pose.y).toBe(PLAN_BASE.GroundY + OFFSET)
		end)

		t.test(
			"요청 진영에 점이 없으면 Civilian → Military → Monster 순서로 대체한다(Alternate)",
			function()
				local m = military("B01", "B01/SP01", 5, 5)
				local c = point("C:0001", 1, 1, 0, "Road")
				local k = point("K:0001", 2, 2, 0, "Land")
				local orders = {
					{
						spawn = { Military = {}, Civilian = { c }, Monster = { k } },
						faction = "Military",
						want = "C:0001",
					},
					{
						spawn = { Military = { m }, Civilian = {}, Monster = {} },
						faction = "Monster",
						want = "M:B01/SP01",
					},
					{
						spawn = { Military = {}, Civilian = {}, Monster = { k } },
						faction = "Civilian",
						want = "K:0001",
					},
					{
						spawn = { Military = { m }, Civilian = {}, Monster = { k } },
						faction = "Civilian",
						want = "M:B01/SP01",
					},
				}
				for _, case in orders do
					local pose, source = pick(case.spawn, case.faction)
					expect(source).toBe("Alternate")
					expect(pose.PointId).toBe(case.want)
				end
			end
		)

		t.test("점 값이 NaN 이면 그 진영은 실패로 보고 다른 진영으로 넘어간다", function()
			local spawn = {
				Military = {},
				Civilian = { point("C:0001", 0 / 0, 0, 0, "Road") },
				Monster = { point("K:0001", 7, 7, 0, "Land") },
			}
			local pose, source = pick(spawn, "Civilian")
			expect(source).toBe("Alternate")
			expect(pose.PointId).toBe("K:0001")
		end)

		t.test(
			"모든 진영에 점이 없으면(계획이 비었거나 nil) Fallback Pose 를 돌려준다",
			function()
				local empty = { Military = {}, Civilian = {}, Monster = {}, Vehicles = {} }
				for _, spawn in { empty, {}, false } do
					for _, faction in { "Military", "Civilian", "Monster" } do
						local plan = planWith(if spawn == false then nil else spawn)
						local pose, source =
							SpawnRules.pick(DEPS, CFG, OFFSET, plan, faction, SpawnPlan.newState(), Rng.new(3))
						expect(source).toBe("Fallback")
						expect(pose).toEqual(SpawnRules.fallbackPose(CFG, OFFSET, plan))
					end
				end
			end
		)

		t.test("모든 점이 NaN 이어도 nil·NaN 을 돌려주지 않는다(Fallback)", function()
			local spawn = {
				Military = { military("B01", "B01/SP01", 0 / 0, 0) },
				Civilian = { point("C:0001", 0, math.huge, 0, "Road") },
				Monster = { point("K:0001", 0, 0, 0 / 0, "Land") },
			}
			for _, faction in { "Military", "Civilian", "Monster" } do
				local pose, source = pick(spawn, faction)
				expect(pose).toBeType("table")
				expect(isFinitePose(pose)).toBe(true)
				expect(source).toBe("Fallback")
			end
		end)

		t.test("모르는 진영이면 error", function()
			expect(function()
				pick({ Military = {}, Civilian = {}, Monster = {} }, "Alien")
			end).toThrow("Alien")
		end)

		t.test("Military 는 기지 라운드로빈을 보존한다(상태가 이어진다)", function()
			local spawn = {
				Military = {
					military("B01", "B01/SP01", 1, 0),
					military("B01", "B01/SP02", 2, 0),
					military("B02", "B02/SP01", 3, 0),
				},
				Civilian = {},
				Monster = {},
			}
			local state = SpawnPlan.newState()
			local ids = {}
			for _ = 1, 6 do
				local pose, source = pick(spawn, "Military", state)
				expect(source).toBe("Plan")
				table.insert(ids, pose.PointId)
			end
			expect(ids).toEqual({ "M:B01/SP01", "M:B02/SP01", "M:B01/SP02", "M:B02/SP01", "M:B01/SP01", "M:B02/SP01" })
		end)

		t.test("SpawnPlan.pick 과 같은 점을 고른다(같은 상태·같은 난수 → 같은 점)", function()
			local spawn = {
				Military = {},
				Civilian = {},
				Monster = { point("K:1", 1, 1, 0, "Land"), point("K:2", 2, 2, 0, "Sea"), point("K:3", 3, 3, 0, "Land") },
			}
			for seed = 1, 8 do
				local direct = SpawnPlan.pick(spawn, "Monster", SpawnPlan.newState(), Rng.new(seed))
				local pose = pick(spawn, "Monster", nil, seed)
				expect(pose.PointId).toBe(direct.Id)
				expect(pose.Surface).toBe(direct.Surface)
			end
		end)

		t.test("바다 괴수 점은 수면 위 높이로 돌려준다", function()
			local spawn = { Military = {}, Civilian = {}, Monster = { point("K:0001", 4500, 100, 0, "Sea") } }
			local pose = pick(spawn, "Monster")
			expect(pose.y).toBe(PLAN_BASE.WaterY + CFG.SeaHeightOffset)
		end)
	end)

	t.describe("실제 계획과의 연결", function()
		-- 값 점검용: 기본 설정 전체 계획이 아니라 소형(fast) 계획으로도 충분하지만, 기지·마을 점이 다 있는 계획이면 된다.
		-- selene: allow(global_usage)
		local function getPlan()
			local store = _G.__ProjectKaijuMapPlanSpecCache
			if store == nil then
				store = {}
				_G.__ProjectKaijuMapPlanSpecCache = store
			end
			if store.full == nil then
				-- 다른 plan 스펙(mapplan_budget)과 같은 모양으로 캐시한다(Plan, Seconds, Marks, FinishedAt)
				local startedAt = os.clock()
				local marks = {}
				local plan = t.load("shared/Logic/MapPlan").build(require("../../support/MapTestConfig").default(), {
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

		t.test(
			"모든 진영·여러 번 뽑아도 유한한 Pose 이고 지면(높이 격자)/수면 높이 규칙을 지킨다",
			function()
				local plan = getPlan()
				local MapHeight = t.load("shared/Logic/MapHeight")
				local deps = {
					SpawnPlan = SpawnPlan,
					GroundYAt = function(x, z)
						return plan.GroundY + MapHeight.at(plan.Terrain.Height, x, z)
					end,
				}
				local state = SpawnPlan.newState()
				local rng = Rng.new(11)
				for _, faction in { "Military", "Civilian", "Monster" } do
					for _ = 1, 60 do
						local pose, source = SpawnRules.pick(deps, CFG, OFFSET, plan, faction, state, rng)
						expect(isFinitePose(pose)).toBe(true)
						expect(source).toBe("Plan")
						local want = if pose.Surface == "Sea"
							then plan.WaterY + CFG.SeaHeightOffset
							else plan.GroundY + MapHeight.at(plan.Terrain.Height, pose.x, pose.z) + OFFSET
						expect(pose.y).toBe(want)
					end
				end
			end
		)

		t.test(
			"군대 스폰 높이는 기지마다 다르다: 평탄지 높이(Config.Map.Heights.Bases) + SpawnHeightOffset 이고 평지 가정으로는 땅에 묻힌다",
			function()
				local plan = getPlan()
				local MapHeight = t.load("shared/Logic/MapHeight")
				local mapConfig = require("../../support/MapTestConfig").default() -- getPlan() 과 같은 기준 설정(D-405: 배포 설정(v3)과 기지 평탄지 높이가 다르다)
				local deps = {
					SpawnPlan = SpawnPlan,
					GroundYAt = function(x, z)
						return plan.GroundY + MapHeight.at(plan.Terrain.Height, x, z)
					end,
				}
				local baseHeight = {}
				for _, base in plan.Bases do
					baseHeight[base.Id] = mapConfig.Heights.Bases[base.Id]
					expect(baseHeight[base.Id]).never.toBeNil()
				end
				local state = SpawnPlan.newState()
				local seenY, highest = {}, -math.huge
				for _ = 1, #plan.Spawn.Military * 2 do
					local pose = SpawnRules.pick(deps, CFG, OFFSET, plan, "Military", state, Rng.new(1))
					local planned = nil
					for _, candidate in plan.Spawn.Military do
						if candidate.Id == pose.PointId then
							planned = candidate
						end
					end
					expect(planned).never.toBeNil()
					-- 평탄지 안이라 패드 중심 높이 = 그 기지의 설정 높이(높이 격자는 Unit 단위로 반올림되므로 한 단위 이내)
					expect(pose.y).toBeNear(plan.GroundY + baseHeight[planned.BaseId] + OFFSET, mapConfig.Heights.Unit)
					seenY[pose.y] = true
					highest = math.max(highest, pose.y)
				end
				local distinct = 0
				for _ in seenY do
					distinct += 1
				end
				expect(distinct).toBeGreaterThan(1)
				-- 서쪽 산지 고지 기지(176)에서는 평지 가정 높이(GroundY + SpawnHeightOffset)보다 한참 위여야 한다
				expect(highest).toBeGreaterThanOrEqual(plan.GroundY + 176 + OFFSET - mapConfig.Heights.Unit)
				expect(highest > plan.GroundY + OFFSET + 100).toBe(true)
			end
		)

		-- 배포 설정(15000) 계획: 기준(10000) 설정의 full 과 섞이지 않게 키를 따로 둔다(budget 스펙과 같은 모양)
		-- selene: allow(global_usage)
		local function getShippedPlan()
			local store = _G.__ProjectKaijuMapPlanSpecCache
			if store == nil then
				store = {}
				_G.__ProjectKaijuMapPlanSpecCache = store
			end
			if store.full_shipped == nil then
				local startedAt = os.clock()
				local marks = {}
				local plan = t.load("shared/Logic/MapPlan").build(require("../../support/MapTestConfig").shipped(), {
					Kit = Kit,
					Progress = function(phase)
						table.insert(marks, { Phase = phase, At = os.clock() })
					end,
				})
				local finishedAt = os.clock()
				store.full_shipped =
					{ Plan = plan, Seconds = finishedAt - startedAt, Marks = marks, FinishedAt = finishedAt }
			end
			return store.full_shipped.Plan
		end

		t.test(
			"Config.MapBuild.Spawn.FallbackPosition 은 육지이고 기지 영역·건물·도로·물 밖이다(새 맵 (0, 0) 은 내해). 배포 계획(15000)으로 검사한다",
			function()
				local plan = getShippedPlan()
				local MapHeight = t.load("shared/Logic/MapHeight")
				local Geom = Kit.MapGeom
				local x, z = CFG.FallbackPosition.X, CFG.FallbackPosition.Z
				expect(Kit.NavMask.classAt(plan.Terrain.Water, x, z)).toBe(0) -- 육지
				-- 물과도 충분히 떨어져 있다(스폰 뒤 걸어서 물에 빠지지 않게): 반경 200 안 모든 점이 육지
				for dx = -200, 200, 20 do
					for dz = -200, 200, 20 do
						expect(Kit.NavMask.classAt(plan.Terrain.Water, x + dx, z + dz)).toBe(0)
					end
				end
				for _, base in plan.Bases do
					local rect =
						Geom.rectFromCenter(base.Center.x, base.Center.z, base.Footprint.w, base.Footprint.d, base.Yaw)
					expect(Geom.pointInRect(rect, x, z, 100)).toBe(false)
				end
				for _, building in plan.Buildings do
					local rect = Geom.rectFromCenter(
						building.Center.x,
						building.Center.z,
						building.Size.w,
						building.Size.d,
						building.Yaw
					)
					expect(Geom.pointInRect(rect, x, z, 100)).toBe(false)
				end
				for _, segment in plan.Roads.Segments do
					local distance = Geom.distPointSegment(x, z, segment.A.x, segment.A.z, segment.B.x, segment.B.z)
					expect(distance > segment.Width / 2 + 40).toBe(true)
				end
				-- 높이가 완만하다(가파른 비탈에 떨어지지 않는다)
				expect(MapHeight.slopeAt(plan.Terrain.Height, x, z) < 0.2).toBe(true)
			end
		)

		t.test("군대는 기지 패드 위치에서 스폰한다(Military 점의 x/z 는 패드 중심)", function()
			local plan = getPlan()
			local padCenters = {}
			for _, base in plan.Bases do
				for _, pad in base.SpawnPads do
					padCenters[string.format("%.2f,%.2f", pad.Center.x, pad.Center.z)] = true
				end
			end
			local state = SpawnPlan.newState()
			for _ = 1, 30 do
				local pose = SpawnRules.pick(DEPS, CFG, OFFSET, plan, "Military", state, Rng.new(1))
				expect(padCenters[string.format("%.2f,%.2f", pose.x, pose.z)]).toBe(true)
			end
		end)
	end)
end
