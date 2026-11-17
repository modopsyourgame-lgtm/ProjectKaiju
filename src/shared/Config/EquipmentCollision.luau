--!strict
return {
	MaxBoxes = 8, -- 임시값: 차량 하나의 충돌·피격 근사 상자 상한
	SplitSteps = 8, -- 임시값: 빈 공간을 줄이는 분할 후보 수
	MinVolumeGain = 0.000001, -- 임시값: 분할 중단 체적
	MinThickness = 0.02, -- 임시값 (보관 외형 studs): 평면 표본의 최소 두께
	MaxAxisError = 0.1, -- 고정값(사양): 원본 외형 경계 대비 축별 허용 차이
	MeasurementEpsilon = 0.00001, -- 임시값: 경계 직렬화 반올림 허용치
	ScanSteps = 20, -- 임시값: Studio 표면 측정 격자 간격 수
	ScanMargin = 1, -- 임시값 (studs): 경계 밖 레이 시작 거리
	Audit = { -- 좌석·충돌 상자 정합 검사 기준(Logic/VehicleSeatAudit, tests vehicle_seat_audit, D-374). 외형 경계 상자가 기준이다
		SeatMaxDistance = 1, -- 임시값 (studs): 좌석 중심에서 충돌 상자 표면까지 거리 상한(상자 안이면 0). 서버 탑승 거리 한도(Config.Vehicle.Board.MaxDistance 16)보다 훨씬 작게
		MinAxisCoverage = 0.9, -- 임시값: 충돌 상자 전체 경계가 외형 경계를 축마다 덮는 비율 하한(MaxAxisError 와 같은 10%)
		SeatFitMaxGap = 6, -- 임시값 (studs): 모델에서 가져온 좌석이 충돌 표면에서 이만큼까지 떨어져 있으면 좌석 상자(tools/vehicle/fitSeats)로 메운다. 더 멀면 좌석 위치가 외형에서 불분명해 보고만 한다
		SeatFitMaxMergeCost = 0.08, -- 임시값: 상자 수가 상한일 때 가장 가까운 두 상자를 하나로 합쳐 자리를 내는데, 그 합침이 늘리는 빈 공간이 전체 상자 부피의 이 비율을 넘으면 하지 않는다
		SeatPodHalf = { 1, 0.5, 1 }, -- 임시값 (studs): 좌석 상자의 반 크기(좌석 파트 2x1x2). 좌석과 가장 가까운 충돌 표면을 이어 붙인다
		MaxCenterOffset = 0.1, -- 임시값: 충돌 경계 중심이 외형 중심에서 벗어난 정도 상한(외형 길이 대비)
		-- 아직 어긋난 채로 두는 탈것(보고만 한 것): 검사가 이 목록의 탈것은 건너뛰고, 목록의 탈것이 통과하면(= 고쳐졌으면) 시험이 목록에서 지우라고 실패한다. 값 = 이유
		Pending = {
			Mil_Heli_T1 = "환산 좌석(SeatP1) — 플레이스홀더 좌석을 크기에 맞춘 위치라 외형 조종석 위치를 모른다",
			Mil_MissileLauncher_T1 = "환산 좌석 — 외형 조종석 위치를 모른다",
			Mil_Artillery_T1 = "환산 좌석 — 외형 조종석 위치를 모른다",
			Eq_Tank_01 = "환산 좌석(SeatP1) — 외형 조종석 위치를 모른다",
			Eq_Tank_04 = "환산 좌석 — 외형 조종석 위치를 모른다",
			Eq_Tank_11 = "환산 좌석 — 외형 조종석 위치를 모른다",
			Eq_Artillery_15 = "환산 좌석 — 외형 조종석 위치를 모른다",
			Eq_Apc_04 = "좌석 상자를 더하면 지상 차량 파트 예산(최대 15)을 넘는다",
			Eq_Apc_05 = "좌석 상자를 더하면 지상 차량 파트 예산(최대 15)을 넘는다",
			Eq_Apc_06 = "좌석 상자를 더하면 지상 차량 파트 예산(최대 15)을 넘는다",
			Eq_Bomber_10 = "좌석이 충돌 표면 위 18 studs — 외형 조종석 위치가 불분명해 보고만 한다(모델 확인 필요)",
			Eq_Bomber_11 = "좌석이 충돌 표면 위 18 studs — 외형 조종석 위치가 불분명해 보고만 한다(모델 확인 필요)",
			Eq_Bomber_13 = "좌석이 충돌 표면 위 15 studs — 외형 조종석 위치가 불분명해 보고만 한다(모델 확인 필요)",
		},
	},
}
