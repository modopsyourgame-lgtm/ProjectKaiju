--!nonstrict
-- 좌석·충돌 상자 정합 표(D-374). 모든 탈것의 좌석 거리와 충돌 상자 덮임을 마크다운 표로 출력한다.
-- 사용: lune run tools/vehicle/auditSeats [출력.md]   (표는 외형 경계 기준 최종 좌표. 기준은 Config.EquipmentCollision.Audit)
local fs = require("@lune/fs")
local process = require("@lune/process")
local ServiceWorld = require("../../tests/support/ServiceWorld")
local Collect = require("../../tests/support/VehicleAuditData")

-- 시험 세계는 기본으로 실물 제원(VehicleDimensions)을 끄므로, 게임과 같은 최종 크기를 쓰려고 설정을 그대로 둔다
local world = ServiceWorld.new({ services = {}, vehicle = true, config = { EquipmentDimensions = function() end } })
local Audit = world.load("Shared/Logic/VehicleSeatAudit")
local limits = world.load("Shared/Config/EquipmentCollision").Audit
local vehicles = Collect.vehicles(world)

local function seatFromModel(vehicle, name)
	for _, seat in vehicle.Seats do
		if seat.Name == name then
			return seat.FromModel
		end
	end
	return false
end

local rows = {}
local bad = 0
for _, vehicle in vehicles do
	local result = Audit.measure(vehicle, limits)
	if not result.Ok then
		bad += 1
	end
	table.insert(
		rows,
		string.format(
			"| %s | %s | %s | %.1f | %s | %s | %s | %s |",
			vehicle.Id
				.. (
					if result.WorstSeat
						then "(" .. result.WorstSeat .. (if seatFromModel(vehicle, result.WorstSeat)
							then ", 모델 좌석"
							else ", 환산 좌석") .. ")"
						else ""
				),
			vehicle.Source,
			if result.Ok then "통과" else "**어긋남**",
			result.SeatDistance == math.huge and 999 or result.SeatDistance,
			string.format(
				"%.0f/%.0f/%.0f%%",
				result.Coverage[1] * 100,
				result.Coverage[2] * 100,
				result.Coverage[3] * 100
			),
			string.format("%+.0f/%+.0f/%+.0f%%", result.Offset[1] * 100, result.Offset[2] * 100, result.Offset[3] * 100),
			string.format("%.0f/%.0f/%.0f", vehicle.Size[1], vehicle.Size[2], vehicle.Size[3]),
			table.concat(result.Problems, "; ")
		)
	)
end
local text = "| 탈것 | 충돌 출처 | 판정 | 좌석-충돌 표면 거리(studs) | 덮임 X/Y/Z | 중심 어긋남 X/Y/Z | 외형 크기 X/Y/Z | 문제 |\n|---|---|---|---|---|---|---|---|\n"
	.. table.concat(rows, "\n")
	.. string.format("\n\n탈것 %d대 중 어긋남 %d대\n", #vehicles, bad)
print(text)
if process.args[1] then
	fs.writeFile(process.args[1], text)
end
