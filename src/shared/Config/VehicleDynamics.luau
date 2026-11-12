--!strict
-- 질량 구간과 게임 조작 배율. 길이·중량의 대표 형식을 사용한다.
return {
	Mass = {
		Light = { Accel = 0.96, Decel = 0.92, Turn = 0.96, Turret = 0.90, Lag = 0.035 }, -- 임시값
		Medium = { Accel = 0.81, Decel = 0.75, Turn = 0.83, Turret = 0.75, Lag = 0.065 }, -- 임시값
		Heavy = { Accel = 0.66, Decel = 0.60, Turn = 0.65, Turret = 0.57, Lag = 0.095 }, -- 임시값
		VeryHeavy = { Accel = 0.49, Decel = 0.45, Turn = 0.49, Turret = 0.40, Lag = 0.135 }, -- 임시값
	},
	BaseClass = {
		Civ_Vehicle_1 = "Light",
		Civ_Vehicle_2 = "Medium",
		Mil_Apc_T1 = "Medium",
		Mil_Tank_T1 = "Heavy",
		Mil_Artillery_T1 = "Heavy",
		Mil_Heli_T1 = "Light",
		Mil_MissileLauncher_T1 = "Heavy",
		Mil_RadarTruck_T1 = "Medium",
		Mil_PatrolPlane_T1 = "Medium",
		Mil_Fighter_T1 = "Medium",
		Mil_Bomber_T1 = "Heavy",
		Mil_Destroyer_T1 = "Heavy",
		Mil_Battleship_T1 = "VeryHeavy",
		Mil_Carrier_T1 = "VeryHeavy",
	},
	LengthBands = {
		-- 길이(m)와 장비 유형의 중량 특성으로 분류하며 정확한 중량이 알려진 기종은 Overrides에서 보정한다.
		Apc = { Light = 5.6, Medium = 7.5 }, -- 임시값 (m)
		Tank = { Light = 4.9, Medium = 6.5, Heavy = 8.5 }, -- 임시값 (m)
		Artillery = { Light = 5.4, Medium = 7.1, Heavy = 10.0 }, -- 임시값 (m)
		Helicopter = { Light = 12, Medium = 17 }, -- 임시값 (m)
		Launcher = { Light = 5.5, Medium = 8, Heavy = 12 }, -- 임시값 (m)
		Radar = { Light = 5.5, Medium = 8.5 }, -- 임시값 (m)
		Ship = { Medium = 120, Heavy = 175 }, -- 임시값 (m)
		Bomber = { Light = 16, Medium = 24, Heavy = 42 }, -- 임시값 (m)
		Fighter = { Light = 11, Medium = 17 }, -- 임시값 (m)
	}, -- 임시값 (m)
	Overrides = {
		Eq_Tank_01 = "Light",
		Eq_Tank_02 = "Light",
		Eq_Tank_03 = "Medium",
		Eq_Tank_05 = "Heavy",
		Eq_Tank_11 = "VeryHeavy",
		Eq_Tank_12 = "VeryHeavy",
		Eq_Tank_14 = "VeryHeavy",
		Eq_Helicopter_06 = "Light",
		Eq_Helicopter_09 = "Medium",
		Eq_Helicopter_14 = "Medium",
	},
	ClassById = {}, -- Config 집계 단계에서 채운다.
	EngineSpoolSeconds = {
		Mil_Fighter_T1 = 2.0, -- 임시값 (초)
		Mil_PatrolPlane_T1 = 2.3, -- 임시값 (초)
		Mil_Bomber_T1 = 3.4, -- 임시값 (초)
		Mil_Heli_T1 = 3.2, -- 임시값 (초)
		Eq_Fighter_01 = 1.2, -- 임시값 (초)
		Eq_Fighter_02 = 1.2, -- 임시값 (초)
		Eq_Fighter_17 = 2.5, -- 임시값 (초)
		Eq_Helicopter_02 = 2.5, -- 임시값 (초)
		Eq_Helicopter_06 = 2.4, -- 임시값 (초)
		Eq_Helicopter_09 = 3.6, -- 임시값 (초)
	}, -- 임시값 (초)
	RunwayMargin = 1.60, -- 임시값: 회전·물리 오차를 흡수하는 안전 여유
	BaseTurretDegrees = 105, -- 임시값 (도/초, 0이면 포탑 가동 시간 생략)
	MaxTurretStep = 0.12, -- 임시값 (초): 조준 요청이 끊긴 뒤에도 순간 회전하지 않게 한다
	Camera = {
		Enabled = true, -- 임시값: 탑승 중 카메라 지연과 출발·포격 흔들림
		MaxLag = 2.25, -- 임시값 (studs)
		DepartureSpeed = 4, -- 임시값 (studs/s): 이 속도를 넘어갈 때 출발 흔들림
		DeparturePitch = 0.24, -- 임시값 (도)
		SettleSeconds = 0.24, -- 임시값 (초)
		ShotMultiplier = 0.65, -- 임시값: 기존 포격 반동에 적용
	},
}
