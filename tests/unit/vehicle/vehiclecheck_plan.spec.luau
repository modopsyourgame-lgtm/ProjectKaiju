--!nonstrict
-- D-377 2단계 높이 지형 × 지상 차량 서버 점검(VehicleCheck): 실제 맵 계획 위에서 정상 주행이 '공중에 뜸'(Height) 위반이 되지 않는다.
-- 서버는 차량 자리의 받침 높이 = max(높이 격자 지면(MapHeight.at), 다리 상판(Logic/BridgeDeck))를 GroundAt 으로 넘긴다(VehicleService.supportHeightAt 과 같은 식).
-- 이 스펙은 계획의 모든 도로 선분·다리 단면과 기지 패드 위를 차량 중심 높이로 훑는다:
--   · 도로·다리·패드 위의 지면 위 높이는 한도(MaxHeightAboveGround)보다 한참 낮다(여유 절반 이하) → 정상 주행이 걸리지 않는다.
--   · 격자만으로 재면(다리 상판 없이) 큰 강 다리 위가 한도를 넘는다 → 상판 조회가 필요한 이유(음성 대조).
--   · 같은 자리에서 한도를 넘게 뜨면(공중) 여전히 위반이다 → 점검이 느슨해지지 않았다.
-- 수치는 전부 Config 에서 읽는다(시험이 숫자를 따로 적지 않는다). 계획 생성은 다른 맵 스펙과 같은 시험 설정(MapTestConfig.default)을 쓴다.
local Kit = require("../../support/MapKit")
local TestConfig = require("../../support/MapTestConfig")

return function(t)
	local expect = t.expect
	local MapPlan = t.load("shared/Logic/MapPlan")
	local MapHeight = t.load("shared/Logic/MapHeight")
	local BridgeDeck = t.load("shared/Logic/BridgeDeck")
	local VehicleCheck = t.load("shared/Logic/VehicleCheck")
	local VehicleConfig = t.load("shared/Config/Vehicle")
	local MapBuild = t.load("shared/Config/MapBuild")

	local CHECK = VehicleConfig.Check
	local RIDE = 4 -- 임시값 (studs): 도로·다리 윗면에서 차량 중심(PrimaryPart)까지 높이(덩치 큰 차량 기준 넉넉한 값)
	local SAMPLE_STEP = 10 -- 임시값 (studs): 도로 단면을 훑는 간격
	local cfg = TestConfig.default()
	local plan = MapPlan.build(cfg, { Kit = Kit })
	local grid = plan.Terrain.Height
	local deck = BridgeDeck.build(plan.Roads, plan.GroundY, CHECK.DeckMargin)

	-- VehicleService.supportHeightAt 과 같은 식(서버 연결부는 가짜 세계 시험이 본다)
	local function supportAt(x, z)
		local ground = plan.GroundY + MapHeight.at(grid, x, z)
		local top = BridgeDeck.heightAt(deck, x, z)
		if top ~= nil and top > ground then
			return top
		end
		return ground
	end

	local function terrainOnlyAt(x, z)
		return plan.GroundY + MapHeight.at(grid, x, z)
	end

	-- 선분 단면(정점 목록)을 SAMPLE_STEP 간격으로 훑는다. visit(x, z, 윗면 월드 y)
	local function walkProfile(profile, topOffset, visit)
		for k = 2, #profile do
			local a, b = profile[k - 1], profile[k]
			local length = math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
			local steps = math.max(1, math.ceil(length / SAMPLE_STEP))
			for step = 0, steps do
				local f = step / steps
				local x, z = a.x + (b.x - a.x) * f, a.z + (b.z - a.z) * f
				visit(x, z, plan.GroundY + a.y + (b.y - a.y) * f + topOffset)
			end
		end
	end

	-- 도로 선분의 단면. 단면이 없는 선분(도시·마을 거리: 평탄지 안이라 평평하다)은 MapBuildPlan 처럼 중점의 격자 높이에서 수평이다.
	local function segmentProfile(segment)
		local profile = plan.Roads.Profiles[segment.Id]
		if profile ~= nil then
			return profile
		end
		local y = MapHeight.at(grid, (segment.A.x + segment.B.x) / 2, (segment.A.z + segment.B.z) / 2)
		return { { x = segment.A.x, z = segment.A.z, y = y }, { x = segment.B.x, z = segment.B.z, y = y } }
	end

	-- 한 점검: 차량이 (x, y, z) 에 있을 때의 판정(경과 시간 1 초, 같은 자리 기준이라 속도 위반 없음)
	local function verdictAt(x, y, z, groundAt)
		local check = VehicleCheck.newCheck({ x = x, y = y, z = z }, 0)
		local _, verdict = VehicleCheck.checkStep(CHECK, check, {
			Position = { x = x, y = y, z = z },
			Now = 1,
			MaxSpeed = 40,
			GroundAt = groundAt,
		})
		return verdict
	end

	t.test(
		"계획에 다리·도로·높이 격자가 있고 다리 상판은 큰 강 위에서 격자 지면보다 한참 높다",
		function()
			expect(#plan.Roads.Bridges).toBeGreaterThan(0)
			expect(#deck.Pieces).toBeGreaterThan(0)
			local highest = 0
			for _, bridge in plan.Roads.Bridges do
				walkProfile(plan.Roads.Profiles[bridge.Id], MapBuild.Parts.BridgeTopOffset, function(x, z, top)
					highest = math.max(highest, top - terrainOnlyAt(x, z))
				end)
			end
			expect(highest).toBeGreaterThan(CHECK.MaxHeightAboveGround) -- 격자만으로는 한도를 넘는 다리가 있다
		end
	)

	t.test(
		"도로·다리 위를 달리는 차량의 지면 위 높이는 한도의 절반 이하다(전 도로 선분·다리 단면, 정상 주행은 걸리지 않는다)",
		function()
			local worst, worstId = -math.huge, nil
			local samples = 0
			local function visitor(id)
				return function(x, z, top)
					samples += 1
					local y = top + RIDE
					local verdict = verdictAt(x, y, z, supportAt)
					expect(verdict.Stop).toBe(false)
					if verdict.Height > worst then
						worst, worstId = verdict.Height, id
					end
				end
			end
			for _, segment in plan.Roads.Segments do
				walkProfile(segmentProfile(segment), MapBuild.Parts.RoadTopOffset, visitor(segment.Id))
			end
			for _, bridge in plan.Roads.Bridges do
				walkProfile(plan.Roads.Profiles[bridge.Id], MapBuild.Parts.BridgeTopOffset, visitor(bridge.Id))
			end
			expect(samples).toBeGreaterThan(1000)
			expect(worst).toBeLessThan(CHECK.MaxHeightAboveGround / 2)
			expect(worstId).never.toBeNil()
		end
	)

	t.test(
		"음성 대조: 격자 지면만(다리 상판 없이)으로 재면 큰 강 다리 위 정상 주행이 Height 로 멈춘다",
		function()
			local stopped = 0
			for _, bridge in plan.Roads.Bridges do
				walkProfile(plan.Roads.Profiles[bridge.Id], MapBuild.Parts.BridgeTopOffset, function(x, z, top)
					local verdict = verdictAt(x, top + RIDE, z, terrainOnlyAt)
					if verdict.Stop then
						expect(verdict.Reason).toBe(VehicleCheck.Reason.Height)
						stopped += 1
					end
				end)
			end
			expect(stopped).toBeGreaterThan(0)
		end
	)

	t.test(
		"기지 패드 위(평탄지 8~176)의 차량도 걸리지 않는다. 같은 자리에서 한도를 넘게 뜨면 위반이다",
		function()
			local pads = 0
			for _, base in plan.Bases do
				for _, pad in base.SummonPads do
					pads += 1
					local ground = supportAt(pad.Center.x, pad.Center.z)
					local padTop = ground + VehicleConfig.Summon.PadTopThickness
					local grounded = verdictAt(pad.Center.x, padTop + RIDE, pad.Center.z, supportAt)
					expect(grounded.Stop).toBe(false)
					expect(grounded.Height).toBeLessThan(CHECK.MaxHeightAboveGround / 2)
					local airborne =
						verdictAt(pad.Center.x, ground + CHECK.MaxHeightAboveGround + 1, pad.Center.z, supportAt)
					expect(airborne.Stop).toBe(true)
					expect(airborne.Reason).toBe(VehicleCheck.Reason.Height)
				end
			end
			expect(pads).toBeGreaterThan(0)
		end
	)

	t.test(
		"최고봉 위에서도 지면 위 높이는 그 자리 지면 기준이다(평지 GroundY 기준이면 한도를 한참 넘는다)",
		function()
			-- 격자에서 가장 높은 칸 근처를 찾아(셀 중심 표본) 그 위에 놓는다
			local bestX, bestZ, bestH = 0, 0, -1
			local half = cfg.Size / 2
			for x = -half, half, grid.CellSize do
				for z = -half, half, grid.CellSize do
					local h = MapHeight.at(grid, x, z)
					if h > bestH then
						bestX, bestZ, bestH = x, z, h
					end
				end
			end
			expect(bestH).toBeGreaterThan(CHECK.MaxHeightAboveGround * 4)
			local y = plan.GroundY + bestH + RIDE
			expect(verdictAt(bestX, y, bestZ, supportAt).Stop).toBe(false)
			local _, flatVerdict =
				VehicleCheck.checkStep(CHECK, VehicleCheck.newCheck({ x = bestX, y = y, z = bestZ }, 0), {
					Position = { x = bestX, y = y, z = bestZ },
					Now = 1,
					MaxSpeed = 40,
					BaseY = plan.GroundY,
				})
			expect(flatVerdict.Stop).toBe(true) -- 평지 기준으로만 재면 최고봉 위 정상 주행이 Height 로 멈춘다
		end
	)
end
