--!strict
-- [Data 레지스트리: Vehicles] 차량의 식별자와 구조적 사실(6a단계, docs/stages/stage-6a.md §3.1·§4). 수치는 두지 않고 Config.Vehicle.Stats[차량 ID] 를 참조한다.
-- 순수 데이터(require 금지). Logic/VehicleRules 가 인자로 받아 쓴다. 차량 ID = Names.Item 값 = Assets/Vehicles 의 에셋 ID(괴수 D-109 와 같은 규약).
-- 사양: "소환 규칙 = 가장 최근 소환 1대만 남는다. 예외 = 항공모함." "군 차량에 민간인, 민간 차량에 군인이 탈 수 있다."
--
-- 필드
--   Class           "Ground" | "Air" | "Ship". 6a 는 Ground, 6c 가 Air, 7a 가 Ship 을 소환·조종한다(Config.Vehicle.Summon.EnabledClasses 가 종류별로 켠다). 함선 조종 수치는 Config.Ship.Stats[ID](Drive 표 아님)
--   Faction         "Military" | "Civilian" — 차량 진영. 소환 자격과 피아 판정(운전자·소유자가 없을 때)에 쓴다. 탑승은 진영과 무관하게 교차 가능하다
--   SummonPadKind   소환 패드 종류. 3b 계획 SummonPads 의 Kind("Ground" | "Air") 또는 함선 소환 지점("Ship"). 민간 차량은 소환하지 않아도 값을 둔다(10단계에서 도시 소환이 생길 때 쓴다)
--   KeepOnResummon  true 면 "가장 최근 1대만 남는다" 규칙으로 사라지지 않는다(항공모함). 새로 소환하면 같은 차량 ID 의 이전 것만 교체된다(Logic/VehicleRules.planResummon)
--   Seats           Driver = 운전석 파트 이름(Kind VehicleSeat), Passengers = 승객석 파트 이름 목록(Kind Seat). 이름은 Assets/Vehicles 의 Spec.Parts 와 같아야 한다(tests 가 검사)
--   Size            항공기만: "Normal" | "Oversized"(7단계 항모 갑판 소환 규칙이 읽는다. 6c 가 값을 늘릴 수 있다)
--   Sort            표시 순서(Data/Unlocks 의 Sort 와 같은 값)
--   FlightModel     (6c) 항공기만: "FixedWing"(아케이드 고정익) | "Rotary"(아케이드 수직이착륙). Logic/AircraftDrive 가 기종별 조종 규칙을 고르는 키. 조종 수치는 Config.Aircraft.Stats[ID]
--   Weapons         (6b) 차량 무기 슬롯 목록 { { Slot = 1.., WeaponId = Names.VehicleWeapon 값 } }. 슬롯 번호는 1 부터 연속. 없으면(nil) 무기 없는 차량. 무기 수치는 Config.VehicleWeapons, 종류는 Data/VehicleWeapons
--   Deck            (7b) 항공모함만: 갑판 구조 사실 { TopY, Pads, Spawns }. 몸체(PrimaryPart) 중심 기준 로컬 오프셋 {오른쪽 x, 위 y, 앞(-Z) z}(Assets 의 Offset 과 같은 좌표계, 앞 = -Z). 수치는 임시값(Config.Carrier 가 정한 한도를 설정 스펙이 검사)
--                   TopY = 몸체 중심에서 갑판 윗면까지(= Assets 몸체 Size.Y / 2). Pads = 항공 소환 패드 { Id, Offset, Yaw(도, 항모 앞 기준) }(Offset.y = TopY, Assets 의 DeckPad 파트와 Id 가 같다).
--                   Spawns = 군인 부활 지점 { Id, Offset, Yaw }(Assets 의 DeckSpawn 표식과 Id 가 같다). 7b 순수 규칙 Logic/CarrierDeck 가 이것을 항모 현재 위치·방향의 월드 좌표로 바꾼다
--   TurretPart      (6b) 포탑 시각 파트 이름(Assets/Vehicles 의 Spec.Parts, Kind = Part). Weapons 중 Data/VehicleWeapons.Turret = true 인 무기가 있으면 필수. 서버는 이 파트를 쓰지 않고(원점은 Config 오프셋으로 계산) 클라이언트가 Attr TurretYaw/TurretPitch 로 돌린다

return {
	List = {
		"Mil_Tank_T1",
		"Mil_Fighter_T1",
		"Mil_Heli_T1",
		"Mil_MissileLauncher_T1",
		"Mil_Destroyer_T1",
		"Mil_Battleship_T1",
		"Mil_Carrier_T1",
		"Mil_Apc_T1",
		"Mil_Artillery_T1",
		"Mil_RadarTruck_T1",
		"Mil_PatrolPlane_T1",
		"Mil_Bomber_T1",
		"Civ_Vehicle_1",
		"Civ_Vehicle_2",
	}, -- 표시·검사 순서(= Sort 오름차순)
	Classes = { "Ground", "Air", "Ship" },
	PadKinds = { "Ground", "Air", "Ship" },
	Info = {
		Mil_Tank_T1 = {
			Class = "Ground",
			Faction = "Military",
			SummonPadKind = "Ground",
			KeepOnResummon = false,
			Seats = { Driver = "SeatDriver", Passengers = { "SeatP1" } },
			Weapons = { { Slot = 1, WeaponId = "VWpn_TankCannon_T1" } },
			TurretPart = "Turret",
			Sort = 110,
		},
		Mil_Fighter_T1 = {
			Class = "Air",
			Faction = "Military",
			SummonPadKind = "Air",
			KeepOnResummon = false,
			Seats = { Driver = "SeatDriver", Passengers = {} },
			Size = "Normal",
			FlightModel = "FixedWing",
			Weapons = { { Slot = 1, WeaponId = "VWpn_AutoCannon_T1" }, { Slot = 2, WeaponId = "VWpn_AirMissile_T1" } },
			Sort = 120,
		},
		Mil_Heli_T1 = {
			Class = "Air",
			Faction = "Military",
			SummonPadKind = "Air",
			KeepOnResummon = false,
			Seats = { Driver = "SeatDriver", Passengers = { "SeatP1", "SeatP2" } },
			Size = "Normal",
			FlightModel = "Rotary",
			Weapons = { { Slot = 1, WeaponId = "VWpn_RocketPod_T1" }, { Slot = 2, WeaponId = "VWpn_ChainGun_T1" } },
			Sort = 130,
		},
		Mil_MissileLauncher_T1 = {
			Class = "Ground",
			Faction = "Military",
			SummonPadKind = "Ground",
			KeepOnResummon = false,
			Seats = { Driver = "SeatDriver", Passengers = { "SeatP1" } },
			Weapons = { { Slot = 1, WeaponId = "VWpn_Missile_T1" } },
			TurretPart = "Turret",
			Sort = 140,
		},
		Mil_Destroyer_T1 = {
			Class = "Ship",
			Faction = "Military",
			SummonPadKind = "Ship",
			KeepOnResummon = false,
			Seats = { Driver = "SeatDriver", Passengers = { "SeatP1", "SeatP2", "SeatP3" } },
			Weapons = { { Slot = 1, WeaponId = "VWpn_NavalGun_T1" }, { Slot = 2, WeaponId = "VWpn_ShipMissile_T1" } }, -- 7a: 함포·함대지 미사일(포탑 무기)
			TurretPart = "Turret",
			Sort = 150,
		},
		Mil_Battleship_T1 = {
			Class = "Ship",
			Faction = "Military",
			SummonPadKind = "Ship",
			KeepOnResummon = false,
			Seats = { Driver = "SeatDriver", Passengers = { "SeatP1", "SeatP2", "SeatP3" } },
			Weapons = { { Slot = 1, WeaponId = "VWpn_HeavyNavalGun_T1" }, { Slot = 2, WeaponId = "VWpn_NavalGun_T1" } }, -- 7a: 주포·함포(포탑 무기)
			TurretPart = "Turret",
			Sort = 160,
		},
		Mil_Carrier_T1 = {
			Class = "Ship",
			Faction = "Military",
			SummonPadKind = "Ship",
			KeepOnResummon = true, -- 사양: 항공모함은 소환 규칙으로 사라지지 않는다(플레이어당 항모 1척, 새 항모를 소환하면 이전 항모만 교체 — 7단계)
			Seats = { Driver = "SeatDriver", Passengers = { "SeatP1", "SeatP2", "SeatP3" } },
			-- 7b 갑판(전부 임시값, 몸체 40 x 14 x 200 중심 기준 로컬 오프셋 {x, y, z}, 앞 = -Z). 항공 패드 2곳은 차선을 엇갈리게(전투기 날개 폭 20 이 서로 안 겹쳐 이륙 활주 경로가 비게) 선수 쪽으로 활주한다.
			-- 좌석·군인 부활 지점은 활주 경로(z < 59) 뒤쪽 선미 구역(z >= 66)에 둔다. 갑판에 선 모든 부활 지점은 한 패드의 소환 범위 안·이륙 활주 거리 <= 선수까지 거리는 tests/unit/carrier/carrier_config.spec 이 검사
			Deck = {
				TopY = 7, -- 임시값: 갑판 윗면 = 몸체 중심 + 7(몸체 높이 14 / 2)
				Pads = {
					{ Id = "DeckPad1", Offset = { -10.5, 7, 5 }, Yaw = 0 }, -- 임시값
					{ Id = "DeckPad2", Offset = { 10.5, 7, 45 }, Yaw = 0 }, -- 임시값
				},
				Spawns = {
					{ Id = "DeckSpawn1", Offset = { -14, 7, 66 }, Yaw = 0 }, -- 임시값
					{ Id = "DeckSpawn2", Offset = { 0, 7, 66 }, Yaw = 0 }, -- 임시값
					{ Id = "DeckSpawn3", Offset = { 14, 7, 66 }, Yaw = 0 }, -- 임시값
					{ Id = "DeckSpawn4", Offset = { -14, 7, 73 }, Yaw = 0 }, -- 임시값
					{ Id = "DeckSpawn5", Offset = { 0, 7, 73 }, Yaw = 0 }, -- 임시값
					{ Id = "DeckSpawn6", Offset = { 14, 7, 73 }, Yaw = 0 }, -- 임시값
				},
			},
			Sort = 170,
		},
		Mil_Apc_T1 = {
			Class = "Ground",
			Faction = "Military",
			SummonPadKind = "Ground",
			KeepOnResummon = false,
			Seats = { Driver = "SeatDriver", Passengers = { "SeatP1", "SeatP2", "SeatP3", "SeatP4" } },
			Weapons = { { Slot = 1, WeaponId = "VWpn_MachineGun_T1" } },
			TurretPart = "Turret",
			Sort = 175,
		},
		Mil_Artillery_T1 = {
			Class = "Ground",
			Faction = "Military",
			SummonPadKind = "Ground",
			KeepOnResummon = false,
			Seats = { Driver = "SeatDriver", Passengers = {} },
			Weapons = { { Slot = 1, WeaponId = "VWpn_Artillery_T1" } },
			TurretPart = "Turret",
			Sort = 176,
		},
		Mil_RadarTruck_T1 = {
			Class = "Ground",
			Faction = "Military",
			SummonPadKind = "Ground",
			KeepOnResummon = false,
			Seats = { Driver = "SeatDriver", Passengers = {} },
			Radar = "Ground",
			Sort = 177,
		},
		Mil_PatrolPlane_T1 = {
			Class = "Air",
			Faction = "Military",
			SummonPadKind = "Air",
			KeepOnResummon = false,
			Seats = { Driver = "SeatDriver", Passengers = {} },
			Size = "Normal",
			FlightModel = "FixedWing",
			Radar = "Air",
			Sort = 178,
		},
		Mil_Bomber_T1 = {
			Class = "Air",
			Faction = "Military",
			SummonPadKind = "Air",
			KeepOnResummon = false,
			Seats = { Driver = "SeatDriver", Passengers = {} },
			Size = "Oversized",
			FlightModel = "FixedWing",
			Weapons = { { Slot = 1, WeaponId = "VWpn_Bomb_T1" } },
			Sort = 179,
		},
		Civ_Vehicle_1 = {
			Class = "Ground",
			Faction = "Civilian",
			SummonPadKind = "Ground",
			KeepOnResummon = false,
			Seats = { Driver = "SeatDriver", Passengers = { "SeatP1", "SeatP2", "SeatP3" } },
			Sort = 210,
		},
		Civ_Vehicle_2 = {
			Class = "Ground",
			Faction = "Civilian",
			SummonPadKind = "Ground",
			KeepOnResummon = false,
			Seats = { Driver = "SeatDriver", Passengers = { "SeatP1", "SeatP2", "SeatP3", "SeatP4", "SeatP5" } },
			Sort = 220,
		},
	},
}
