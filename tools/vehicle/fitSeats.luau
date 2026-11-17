--!nonstrict
-- 좌석 상자 맞추기(D-374). 외형 모델에서 가져온 좌석(모델 좌석)이 충돌 표면에서 떨어져 있으면, 좌석을 감싸고 가장 가까운 충돌 표면에 이어 붙는 작은 상자 하나를
-- 그 외형의 충돌 근사 모델(Config/EquipmentCollisionModels)에 더한다. 좌석과 외형 모델은 건드리지 않는다(외형이 기준, 좌석은 모델 원본 위치 그대로).
-- 상자는 모델 원본 좌표(회전·배율 전)로 되돌려 저장하므로 크기가 바뀌어도 같은 비율로 따라간다.
-- 다음 경우는 상자를 더하지 않고 "보고만" 한다: 환산 좌석(플레이스홀더 좌석을 크기에 맞춘 것이라 외형 조종석 위치를 모른다), 간격이 Audit.SeatFitMaxGap 보다 큰 좌석,
--   같은 외형을 쓰는 탈것끼리 좌석 위치가 다른 경우, 상자 수가 MaxBoxes 에 이미 닿은 경우, 차량 파트 예산(종류별 최대 파트 수)을 늘리게 되는 경우.
-- 사용: lune run tools/vehicle/fitSeats          (계획만 출력)
--       lune run tools/vehicle/fitSeats write    (Config/EquipmentCollisionModels.luau 에 상자를 더한다)
local fs = require("@lune/fs")
local process = require("@lune/process")
local ServiceWorld = require("../../tests/support/ServiceWorld")
local Collect = require("../../tests/support/VehicleAuditData")

local write = process.args[1] == "write"
local world = ServiceWorld.new({ services = {}, vehicle = true, config = { EquipmentDimensions = function() end } })
local Audit = world.load("Shared/Logic/VehicleSeatAudit")
local Collision = world.load("Shared/Logic/EquipmentCollision")
local Rotation = world.load("Shared/Logic/EquipmentRotation")
local EquipmentData = world.load("Shared/EquipmentData")
local VehicleRules = world.load("Shared/Logic/VehicleRules")
local collisionConfig = world.load("Shared/Config/EquipmentCollision")
local limits = collisionConfig.Audit
local vehicles = Collect.vehicles(world)

-- 분류별 최대 파트 수(차량 파트 예산은 이 최댓값으로 정해진다). 파트 수 = 몸체·좌석·창문 등 명세 파트 + 충돌 상자. 상자 수만 비교하면 되므로 분류별로 (명세 파트 + 상자) 최댓값을 잰다.
local function partCount(vehicle)
	local count = 0
	local spec = world.load("Shared/Assets").get(vehicle.Id)
	for _, part in spec.Parts do
		if part.Kind ~= "Attachment" then
			count += 1
		end
	end
	return count + 1 + #vehicle.Boxes -- 몸체 1
end
local categoryMax = {}
local categoryOf = {}
for _, vehicle in vehicles do
	local category = VehicleRules.capacityCategory(EquipmentData.Vehicles.Info[vehicle.Id])
	categoryOf[vehicle.Id] = category
	categoryMax[category] = math.max(categoryMax[category] or 0, partCount(vehicle))
end

-- 최종 좌표 점 → 모델 원본 좌표 (Collision.transform 의 거꾸로: 회전 → 배율 → 바닥 맞춤)
local function toSource(fit, point)
	local p = { point[1], point[2] - fit.Lift, point[3] }
	for axis = 1, 3 do
		p[axis] /= if type(fit.Scales) == "number" then fit.Scales else fit.Scales[axis]
	end
	-- 회전 행렬의 열 = 기저 벡터를 돌린 결과. 역은 전치
	local columns = {
		Rotation.point({ 1, 0, 0 }, fit.Yaw, fit.Roll, fit.Pitch),
		Rotation.point({ 0, 1, 0 }, fit.Yaw, fit.Roll, fit.Pitch),
		Rotation.point({ 0, 0, 1 }, fit.Yaw, fit.Roll, fit.Pitch),
	}
	local result = {}
	for axis = 1, 3 do
		result[axis] = columns[axis][1] * p[1] + columns[axis][2] * p[2] + columns[axis][3] * p[3]
	end
	return result
end

local function nearestPoint(point, boxes)
	local best, bestDistance = nil, math.huge
	for _, box in boxes do
		local q = {}
		for axis = 1, 3 do
			q[axis] = math.clamp(point[axis], box.Lo[axis], box.Hi[axis])
		end
		local distance = Audit.pointToBox(point, box)
		if distance < bestDistance then
			best, bestDistance = q, distance
		end
	end
	return best
end

local function fmt(box)
	return string.format(
		"{ Lo = { %.6f, %.6f, %.6f }, Hi = { %.6f, %.6f, %.6f } },",
		box.Lo[1],
		box.Lo[2],
		box.Lo[3],
		box.Hi[1],
		box.Hi[2],
		box.Hi[3]
	)
end

local function volume(box)
	return (box.Hi[1] - box.Lo[1]) * (box.Hi[2] - box.Lo[2]) * (box.Hi[3] - box.Lo[3])
end
local function overlap(a, b)
	local v = 1
	for axis = 1, 3 do
		v *= math.max(0, math.min(a.Hi[axis], b.Hi[axis]) - math.max(a.Lo[axis], b.Lo[axis]))
	end
	return v
end
-- 두 상자를 하나로 합쳤을 때 늘어나는 빈 공간(합친 경계 상자 부피 - 두 상자 합집합 부피)의 전체 상자 부피 대비 비율이 가장 작은 쌍
local function bestMerge(boxes)
	local total = 0
	for _, box in boxes do
		total += volume(box)
	end
	local best = nil
	for a = 1, #boxes - 1 do
		for b = a + 1, #boxes do
			local merged = Collision.bounds({ boxes[a], boxes[b] })
			local cost = (volume(merged) - (volume(boxes[a]) + volume(boxes[b]) - overlap(boxes[a], boxes[b]))) / total
			if best == nil or cost < best.Cost then
				best = { A = a, B = b, Box = merged, Cost = cost }
			end
		end
	end
	return best
end

local plans, reports = {}, {}
for _, vehicle in vehicles do
	local result = Audit.measure(vehicle, limits)
	if result.SeatDistance <= limits.SeatMaxDistance then
		continue
	end
	local reason
	local seat
	for _, candidate in vehicle.Seats do
		if candidate.Name == result.WorstSeat then
			seat = candidate
		end
	end
	if not vehicle.SourceModel then
		reason = "충돌 근사 모델이 없다"
	elseif not seat.FromModel then
		reason = "환산 좌석 — 외형 조종석 위치를 모른다"
	elseif result.SeatDistance > limits.SeatFitMaxGap then
		reason = string.format(
			"간격 %.1f studs 가 너무 커서 좌석 위치가 외형에서 불분명하다",
			result.SeatDistance
		)
	end
	-- 같은 외형을 쓰는 모든 탈것이 상자 하나를 더해도 분류별 최대 파트 수를 넘지 않아야 한다
	if not reason then
		for _, user in vehicles do
			if
				user.Appearance == vehicle.Appearance
				and user.SourceModel
				and partCount(user) + 1 > categoryMax[categoryOf[user.Id]]
			then
				reason = string.format(
					"차량 파트 예산을 늘린다(%s, %s 최대 %d)",
					user.Id,
					categoryOf[user.Id],
					categoryMax[categoryOf[user.Id]]
				)
			end
		end
	end
	if reason then
		table.insert(reports, { Id = vehicle.Id, Seat = result.WorstSeat, Gap = result.SeatDistance, Reason = reason })
		continue
	end
	-- 최종 좌표의 좌석 상자: 좌석 ± 반 크기와 가장 가까운 표면점을 모두 감싼다
	local half = limits.SeatPodHalf
	local anchor = nearestPoint(seat.Offset, vehicle.Boxes)
	local lo, hi = {}, {}
	for axis = 1, 3 do
		lo[axis] = math.min(seat.Offset[axis] - half[axis], anchor[axis])
		hi[axis] = math.max(seat.Offset[axis] + half[axis], anchor[axis])
	end
	-- 원본 좌표 상자: 여덟 모서리를 되돌려 감싼다(직각 회전이면 정확하다)
	local corners = {}
	for _, x in { lo[1], hi[1] } do
		for _, y in { lo[2], hi[2] } do
			for _, z in { lo[3], hi[3] } do
				local p = toSource(vehicle.Fit, { x, y, z })
				table.insert(corners, { Lo = p, Hi = p })
			end
		end
	end
	local sourceBox = Collision.bounds(corners)
	local newBoxes = table.clone(vehicle.SourceModel.Boxes)
	local merge = nil
	if #newBoxes >= collisionConfig.MaxBoxes then
		merge = bestMerge(newBoxes)
		if merge == nil or merge.Cost > limits.SeatFitMaxMergeCost then
			table.insert(reports, {
				Id = vehicle.Id,
				Seat = result.WorstSeat,
				Gap = result.SeatDistance,
				Reason = string.format(
					"상자 수가 상한(%d)이고 가장 싼 합치기도 비용 %.1f%%(한도 %.1f%%)",
					collisionConfig.MaxBoxes,
					merge and merge.Cost * 100 or -1,
					limits.SeatFitMaxMergeCost * 100
				),
			})
			continue
		end
		local kept = {}
		for index, box in newBoxes do
			if index ~= merge.A and index ~= merge.B then
				table.insert(kept, box)
			end
		end
		table.insert(kept, merge.Box)
		newBoxes = kept
	end
	table.insert(newBoxes, sourceBox)
	-- 확인: 새 상자를 더해 다시 최종 좌표로 만들었을 때 좌석 거리와 바닥 맞춤이 유지되는가
	local check = Collision.transform(
		sourceBox,
		vehicle.Fit.Yaw,
		vehicle.Fit.Scales,
		vehicle.Fit.Roll,
		vehicle.Fit.Pitch,
		Rotation.point
	)
	check.Lo[2] += vehicle.Fit.Lift
	check.Hi[2] += vehicle.Fit.Lift
	local after = {}
	for _, box in newBoxes do
		local moved = Collision.transform(
			box,
			vehicle.Fit.Yaw,
			vehicle.Fit.Scales,
			vehicle.Fit.Roll,
			vehicle.Fit.Pitch,
			Rotation.point
		)
		table.insert(after, moved)
	end
	local floor = Collision.bounds(after).Lo[2]
	for _, box in after do
		box.Lo[2] += -vehicle.Size[2] / 2 - floor
		box.Hi[2] += -vehicle.Size[2] / 2 - floor
	end
	local fitted = Audit.measure(
		{ Id = vehicle.Id, Size = vehicle.Size, Visual = vehicle.Visual, Boxes = after, Seats = vehicle.Seats },
		limits
	)
	local floorLow = math.huge
	for _, box in after do
		floorLow = math.min(floorLow, box.Lo[2])
	end
	if fitted.SeatDistance > limits.SeatMaxDistance or math.abs(floorLow - (-vehicle.Size[2] / 2)) > 1e-4 then
		table.insert(reports, {
			Id = vehicle.Id,
			Seat = result.WorstSeat,
			Gap = result.SeatDistance,
			Reason = string.format(
				"상자를 더해도 맞지 않는다(거리 %.2f, 바닥 %.4f)",
				fitted.SeatDistance,
				floorLow
			),
		})
		continue
	end
	table.insert(plans, {
		Vehicle = vehicle,
		Box = sourceBox,
		Boxes = newBoxes,
		Merged = merge,
		Before = result,
		After = fitted,
		Shared = {},
	})
end

-- 같은 외형을 쓰는 탈것들의 좌석 상자는 원본 좌표에서 같은 자리여야 한다. 하나만 남기고 다르면 보고로 돌린다
local merged, byAppearance = {}, {}
for _, plan in plans do
	local key = plan.Vehicle.Appearance
	local first = byAppearance[key]
	if first == nil then
		byAppearance[key] = plan
		table.insert(merged, plan)
	else
		local tolerance = 0.01 * math.max(table.unpack(plan.Vehicle.SourceModel.SourceSize))
		local same = true
		for axis = 1, 3 do
			same = same
				and math.abs(first.Box.Lo[axis] - plan.Box.Lo[axis]) <= tolerance
				and math.abs(first.Box.Hi[axis] - plan.Box.Hi[axis]) <= tolerance
		end
		table.insert(first.Shared, plan.Vehicle.Id)
		if not same then
			table.insert(reports, {
				Id = plan.Vehicle.Id,
				Seat = plan.Before.WorstSeat,
				Gap = plan.Before.SeatDistance,
				Reason = "같은 외형 " .. key .. " 의 다른 탈것과 좌석 위치가 다르다",
			})
		end
	end
end
plans = merged
print(string.format("좌석 상자를 더할 탈것 %d대, 보고만 할 탈것 %d대", #plans, #reports))
for _, plan in plans do
	print(
		string.format(
			"  + %s (%s) 간격 %.1f → %.1f studs, 외형 %s 같이 쓰는 탈것 %s, 상자 %s%s",
			plan.Vehicle.Id,
			plan.Before.WorstSeat,
			plan.Before.SeatDistance,
			plan.After.SeatDistance,
			plan.Vehicle.Appearance,
			table.concat(plan.Shared, ","),
			fmt(plan.Box),
			if plan.Merged
				then string.format(
					" (상자 %d·%d 를 합침, 비용 %.2f%%)",
					plan.Merged.A,
					plan.Merged.B,
					plan.Merged.Cost * 100
				)
				else ""
		)
	)
end
for _, report in reports do
	print(string.format("  - %s (%s) 간격 %.1f studs: %s", report.Id, report.Seat, report.Gap, report.Reason))
end

if write then
	local path = "src/shared/Config/EquipmentCollisionModels.luau"
	local text = fs.readFile(path)
	for _, plan in plans do
		local key = "\n\t" .. plan.Vehicle.Appearance .. " = {"
		local start = string.find(text, key, 1, true)
		assert(start, "충돌 모델 블록을 찾지 못했다: " .. plan.Vehicle.Appearance)
		local boxesStart = string.find(text, "Boxes = {", start, true)
		local close = string.find(text, "\n\t\t},", boxesStart, true)
		assert(boxesStart and close, "Boxes 끝을 찾지 못했다: " .. plan.Vehicle.Appearance)
		-- Boxes 목록 전체를 새 상자 목록으로 다시 쓴다(합친 경우 두 상자가 하나로 바뀐다). 상자 수는 상한을 넘지 않는다
		assert(
			#plan.Boxes <= collisionConfig.MaxBoxes,
			"상자 수가 상한을 넘는다: " .. plan.Vehicle.Appearance
		)
		local lines = {}
		for index, box in plan.Boxes do
			local note = ""
			if index == #plan.Boxes then
				note = " -- 좌석 상자(D-374, tools/vehicle/fitSeats): "
					.. plan.Vehicle.Id
					.. " "
					.. plan.Before.WorstSeat
				if plan.Merged then
					note ..= ". 상자 한 쌍을 하나로 합쳐 상한 안에 둔다"
				end
			end
			table.insert(lines, "\n\t\t\t" .. fmt(box) .. note)
		end
		local opener = boxesStart + #"Boxes = {"
		text = string.sub(text, 1, opener - 1) .. table.concat(lines) .. string.sub(text, close)
	end
	fs.writeFile(path, text)
	print("저장: " .. path)
end
