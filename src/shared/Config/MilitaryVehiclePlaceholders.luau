--!strict
-- 새 군 차량의 회색 플레이스홀더 수치. Assets 집계기가 차량 ID로 등록한다.
return {
	Mil_Apc_T1 = {
		Label = "Mil_Apc_T1 (장갑차)",
		Shape = "Box",
		Size = { 10, 5, 18 }, -- 임시값
		Parts = {
			{ Name = "SeatDriver", Kind = "VehicleSeat", Offset = { -2, 3, -4 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP1", Kind = "Seat", Offset = { -2, 3, 0 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP2", Kind = "Seat", Offset = { 2, 3, 0 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP3", Kind = "Seat", Offset = { -2, 3, 4 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP4", Kind = "Seat", Offset = { 2, 3, 4 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "Turret", Kind = "Part", Offset = { 0, 3, 0 }, Size = { 2, 1, 2 } }, -- 임시값
		},
	},
	Mil_Artillery_T1 = {
		Label = "Mil_Artillery_T1 (자주포)",
		Shape = "Box",
		Size = { 10, 6, 18 }, -- 임시값
		Parts = {
			{ Name = "SeatDriver", Kind = "VehicleSeat", Offset = { -2, 3.5, -4 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "Turret", Kind = "Part", Offset = { 0, 3.5, 0 }, Size = { 3, 1, 3 } }, -- 임시값
		},
	},
	Mil_RadarTruck_T1 = {
		Label = "Mil_RadarTruck_T1 (레이더 차량)",
		Shape = "Box",
		Size = { 9, 5, 17 }, -- 임시값
		Parts = {
			{ Name = "SeatDriver", Kind = "VehicleSeat", Offset = { 0, 3, -4 }, Size = { 2, 1, 2 } }, -- 임시값
		},
	},
	Mil_PatrolPlane_T1 = {
		Label = "Mil_PatrolPlane_T1 (초계기)",
		Shape = "Box",
		Size = { 18, 4, 24 }, -- 임시값
		Parts = {
			{ Name = "SeatDriver", Kind = "VehicleSeat", Offset = { 0, 2.5, -5 }, Size = { 2, 1, 2 } }, -- 임시값
		},
	},
	Mil_Bomber_T1 = {
		Label = "Mil_Bomber_T1 (폭격기)",
		Shape = "Box",
		Size = { 28, 6, 36 }, -- 임시값
		Parts = {
			{ Name = "SeatDriver", Kind = "VehicleSeat", Offset = { 0, 3.5, -7 }, Size = { 2, 1, 2 } }, -- 임시값
		},
	},
}
