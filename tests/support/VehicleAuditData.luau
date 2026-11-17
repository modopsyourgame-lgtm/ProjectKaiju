--!nonstrict
-- 좌석·충돌 상자 정합 검사용 자료 수집(D-374). 게임이 탈것을 만들 때와 같은 순수 계산(Assets 명세 → ModelFactory 의 외형 속성 → CollisionBody.boxes)을 Roblox 없이 되풀이해,
-- 탈것마다 최종 좌표(차체 중심이 원점)의 외형 경계(Size)·충돌 상자·좌석 위치를 돌려준다. 시험(vehicle_seat_audit.spec)과 표 도구(tools/vehicle/auditSeats)가 같이 쓴다.
-- world = ServiceWorld.new({ services = {}, vehicle = true })처럼 Shared 를 불러 올 수 있는 세계. 충돌 근사 모델이 없는 탈것은 차체 상자와 Part 파트 상자를 충돌로 본다(플레이스홀더).
local Collect = {}

function Collect.vehicles(world)
	local EquipmentData = world.load("Shared/EquipmentData")
	local Assets = world.load("Shared/Assets")
	local Config = world.load("Shared/Config")
	local Equipment = world.load("Shared/Logic/Equipment")
	local Collision = world.load("Shared/Logic/EquipmentCollision")
	local Rotation = world.load("Shared/Logic/EquipmentRotation")
	local Models = world.load("Shared/Data/EquipmentModels")
	local list = {}
	for _, id in EquipmentData.Vehicles.List do
		local spec = Assets.get(id)
		local size = { spec.Size[1], spec.Size[2], spec.Size[3] }
		local modelId = EquipmentData.Appearances[id] or Config.Equipment.BaseAppearances[id]
		local source = if modelId and Models[modelId] == true then Config.EquipmentCollisionModels[modelId] else nil
		local seats = {}
		local extras = {}
		for _, part in spec.Parts do
			if part.Kind == "VehicleSeat" or part.Kind == "Seat" then
				local hullSeats = EquipmentData.Geometry[id] and EquipmentData.Geometry[id].Seats
				table.insert(seats, {
					Name = part.Name,
					Offset = { part.Offset[1], part.Offset[2], part.Offset[3] },
					FromModel = hullSeats ~= nil and hullSeats[part.Name] ~= nil, -- 외형 모델 원본 좌석에서 가져온 위치(없으면 플레이스홀더 좌석을 크기에 맞춘 것)
				})
			elseif part.Kind == "Part" and part.Size then
				table.insert(extras, {
					Lo = {
						part.Offset[1] - part.Size[1] / 2,
						part.Offset[2] - part.Size[2] / 2,
						part.Offset[3] - part.Size[3] / 2,
					},
					Hi = {
						part.Offset[1] + part.Size[1] / 2,
						part.Offset[2] + part.Size[2] / 2,
						part.Offset[3] + part.Size[3] / 2,
					},
				})
			end
		end
		local boxes = {}
		local visual = nil
		local fit_ = nil -- 원본 상자 좌표 → 최종 좌표 변환(회전·배율·바닥 맞춤). fitSeats 가 거꾸로 쓴다
		local sourceName = "차체 상자"
		if source then
			sourceName = source.Source or "근사 상자"
			local geometry = EquipmentData.Geometry[id]
			local correction = Config.EquipmentCorrections[modelId]
			local yaw = if correction and correction.Yaw ~= nil
				then correction.Yaw
				else EquipmentData.VisualYaws[modelId]
			yaw = yaw or 0
			local roll, pitch = correction and correction.Roll or 0, correction and correction.Pitch or 0
			local length = if geometry then geometry.Size[3] else size[3]
			local original = Equipment.orientedSize(source.SourceSize, yaw, roll, pitch)
			local factor = length / original[3]
			local fit = if geometry and geometry.FitAxes then geometry.Size else nil
			local scales = if fit then { fit[1] / original[1], fit[2] / original[2], factor } else factor
			local scaled = if fit
				then { fit[1], fit[2], original[3] * factor }
				else { original[1] * factor, original[2] * factor, original[3] * factor }
			-- 외형 모델의 경계 상자: 가로·세로 중심은 차체 중심, 바닥은 차체 바닥(EquipmentVisual.attach 의 바닥 맞춤)
			visual = {
				Lo = { -scaled[1] / 2, -size[2] / 2, -scaled[3] / 2 },
				Hi = { scaled[1] / 2, -size[2] / 2 + scaled[2], scaled[3] / 2 },
			}
			for _, box in source.Boxes do
				table.insert(boxes, Collision.transform(box, yaw, scales, roll, pitch, Rotation.point))
			end
			local low = Collision.bounds(boxes).Lo[2]
			local lift = -size[2] / 2 - low
			fit_ = { Yaw = yaw, Roll = roll, Pitch = pitch, Scales = scales, Lift = lift }
			for _, box in boxes do
				box.Lo[2] += lift
				box.Hi[2] += lift
			end
		else
			table.insert(
				boxes,
				{ Lo = { -size[1] / 2, -size[2] / 2, -size[3] / 2 }, Hi = { size[1] / 2, size[2] / 2, size[3] / 2 } }
			)
			for _, box in extras do
				table.insert(boxes, box)
			end
		end
		table.insert(list, {
			Id = id,
			Size = size,
			Visual = visual,
			Fit = fit_,
			SourceModel = source,
			Boxes = boxes,
			Seats = seats,
			Source = sourceName,
			Appearance = modelId,
		})
	end
	return list
end

return Collect
