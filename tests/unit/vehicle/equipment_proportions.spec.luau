--!nonstrict
-- 차량 외형 비율(찌그러짐) 재발 방지 시험(D-388).
-- 증상: 실제 제원에 맞춘 크기 맞춤이 폭·높이·길이를 따로 늘려(D-362) 전차·헬기 등이 원본과 다른 비율로 찌그러졌다(검사에서 89대 중 59대가 비균일).
-- 규칙: 게임 안 최종 외형 크기의 비율(길이:폭:높이)은 모델 원본 크기(보정 방향 반영)의 비율과 같아야 한다 — 허용 오차 Config.EquipmentDimensions.ProportionTolerance.
-- 원본 GLB(assets_raw/meshy/<ID>.glb, 저장소에 없고 있는 컴퓨터에서만)가 있으면 GLB 비율과 게임 모델 비율도 비교한다(가져오기 단계 변형 검사, 허용 GlbTolerance).
local fs = require("@lune/fs")
local ModelExtents = require("../../../tools/vehicle/lib/ModelExtents")
local ServiceWorld = require("../../support/ServiceWorld")

return function(t)
	local expect = t.expect
	local world = ServiceWorld.new({ services = {}, vehicle = true, config = { EquipmentDimensions = function() end } })
	local EquipmentData = world.load("Shared/EquipmentData")
	local Config = world.load("Shared/Config")
	local Equipment = world.load("Shared/Logic/Equipment")
	local roster = world.load("Shared/Data/EquipmentRoster")
	local tolerance = Config.EquipmentDimensions.ProportionTolerance
	local glbTolerance = Config.EquipmentDimensions.GlbTolerance

	local function vehicles()
		local list, seen = {}, {}
		for _, entry in roster do
			if entry.Group == "Rifle" or seen[entry.Id] then
				continue
			end
			seen[entry.Id] = true
			local modelId = EquipmentData.Appearances[entry.Id] or Config.Equipment.BaseAppearances[entry.Id]
			local geometry = EquipmentData.Geometry[entry.Id]
			local path = if modelId then "assets/equipment/" .. entry.Group .. "/" .. modelId .. ".rbxm" else nil
			if geometry and path and fs.isFile(path) then
				local correction = Config.EquipmentCorrections[modelId]
				local yaw = if correction and correction.Yaw ~= nil
					then correction.Yaw
					else EquipmentData.VisualYaws[modelId]
				table.insert(list, {
					Id = entry.Id,
					Model = modelId,
					Path = path,
					Final = geometry.Size,
					Yaw = yaw or 0,
					Roll = correction and correction.Roll or 0,
					Pitch = correction and correction.Pitch or 0,
				})
			end
		end
		return list
	end

	t.test("게임 안 최종 비율(길이:폭:높이)이 모델 원본 비율과 같다(모든 차량)", function()
		local list = vehicles()
		expect(#list >= 80).toBe(true)
		local failures = {}
		for _, item in list do
			local source = ModelExtents.modelExtents(item.Path)
			local oriented = Equipment.orientedSize(source, item.Yaw, item.Roll, item.Pitch)
			-- 세 축 배율(최종 ÷ 원본)이 같으면 비율이 같다
			local low, high = math.huge, 0
			for axis = 1, 3 do
				local ratio = item.Final[axis] / oriented[axis]
				low, high = math.min(low, ratio), math.max(high, ratio)
			end
			if high / low - 1 > tolerance then
				table.insert(
					failures,
					string.format(
						"%s(%s): 비균일 %.3f > 허용 %.3f",
						item.Id,
						item.Model,
						high / low,
						1 + tolerance
					)
				)
			end
		end
		if #failures > 0 then
			error(table.concat(failures, "\n"))
		end
	end)

	t.test("원본 GLB 가 있으면 GLB 비율과 게임 모델 비율이 허용 오차 안이다", function()
		local compared = 0
		for _, item in vehicles() do
			local glb = ModelExtents.glbExtents("assets_raw/meshy/" .. item.Model .. ".glb")
			if glb then
				compared += 1
				local source = ModelExtents.modelExtents(item.Path)
				local difference =
					ModelExtents.worstDifference(ModelExtents.sortedRatios(glb), ModelExtents.sortedRatios(source))
				if difference > glbTolerance then
					error(
						string.format(
							"%s: 원본 GLB와 게임 모델 비율이 %.1f%% 다름(허용 %.1f%%)",
							item.Id,
							difference * 100,
							glbTolerance * 100
						)
					)
				end
			end
		end
		print("원본 GLB 와 비교한 차량: " .. compared .. "대(GLB 가 없는 컴퓨터에서는 0)")
	end)

	t.test("제원이 없는 축은 모델 비율을 따르고, 한 축만 제원이 있어도 균일하다", function()
		local source = { Size = { 2, 4, 20 }, Center = { 0, 0, 0 }, Scale = { 1, 1, 1 } }
		local hull = Equipment.scaleHull(source, source.Size, nil, nil, nil, { [3] = 30 })
		expect(hull.Size[3]).toBeNear(30)
		expect(hull.Size[1] / hull.Size[3]).toBeNear(2 / 20)
		expect(hull.Size[2] / hull.Size[3]).toBeNear(4 / 20)
		local both = Equipment.scaleHull(source, source.Size, nil, nil, nil, { 4, 8, 20 }) -- 폭·높이는 모델의 2배, 길이는 1배 → 기하평균
		local factor = both.Size[1] / 2
		expect(both.Size[2] / 4).toBeNear(factor)
		expect(both.Size[3] / 20).toBeNear(factor)
		expect(factor).toBeNear(2 ^ (2 / 3))
		expect(both.FitAxes).toBeNil()
	end)

	t.test("헬기 폭(회전날개 지름)은 크기 맞춤 계산에서 빠진다", function()
		local settings = Config.EquipmentDimensions
		local size = Equipment.vehicleSize(settings, "Eq_Helicopter_03", false, "Helicopter")
		expect(size[1]).toBeNil()
		expect(size[2]).never.toBeNil()
		local other = Equipment.vehicleSize(settings, "Eq_Helicopter_03", false, nil)
		expect(other[1]).never.toBeNil()
	end)
end
