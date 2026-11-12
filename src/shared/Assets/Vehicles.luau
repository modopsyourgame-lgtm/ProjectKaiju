--!strict
-- [Assets 섹션: Vehicles] 6a단계 차량 9종의 플레이스홀더. 회색 박스만(디자인 추측 금지) + 이름표(BillboardGui, 차량 ID). 에셋 ID = 차량 ID = Names.Item = Data/Vehicles 의 키.
-- Size = {x(폭), y(높이), z(길이, 앞이 -Z)}. 몸체 Body 의 중심 = 모델 피벗(PrimaryPart). 좌석 Offset 은 Body 중심 기준 {오른쪽, 위, 앞(-Z)}이고 몸체 윗면 위에 앉는다.
-- 좌석 이름·종류는 Data/Vehicles.Info[ID].Seats 와 같아야 한다(tests/unit/vehicle/vehicle_config.spec 가 검사): 운전석 SeatDriver = VehicleSeat, 승객석 SeatP1.. = Seat.
--   VehicleSeat 를 운전석으로 쓰는 이유: Roblox 기본 조작 모듈이 VehicleSeat 의 ThrottleFloat/SteerFloat 를 키보드·모바일 스틱 입력으로 채워 준다(docs/stages/stage-6a.md D-131).
-- "Muzzle" Attachment = 6b 차량 무기 총구 위치 참고(서버는 쓰지 않는다). "Turret" Part(전차·미사일 발사기, 6b) = 포탑 시각 파트: 클라이언트가 Attr TurretYaw/TurretPitch 로 돌린다(Data/Vehicles.TurretPart). 항공기(6c)는 몸체 외에 날개·꼬리·회전 날개 자리 박스만 둔다(조종 방향 확인용, 모양 추측 금지). 함선(7a)은 선체 박스 + 좌석 + 구축함·전함의 'Turret' 회색 박스(포탑 시각 파트)이며 크기·좌석 위치·Turret 박스는 Assets 에서 조정할 수 있다항모(7b)는 선체 박스 + 좌석(선미 구역) + 갑판 항공 패드 `DeckPad1..` 회색 납작 박스(이름표 "항공 패드") + 군인 부활 지점 표식 `DeckSpawn1..` 회색 납작 박스이며 패드·표식은 충돌이 없다(PartSpec.CanCollide = false, PartSpec.Label).
-- 지상 차량은 소환 패드(Config.Map 의 지상 패드 20x20, 항공 패드 40x40)보다 작아야 한다(tests 가 검사).
-- 실제 3D 모델로 교체하려면 ServerStorage/Models 에 같은 이름의 모델을 넣는다(docs/ASSET_GUIDE.md). 모델은 Body 를 PrimaryPart 로, Spec.Parts 의 이름 그대로 좌석을 가져야 한다.

return {
	Mil_Tank_T1 = {
		Label = "Mil_Tank_T1 (전차)",
		Shape = "Box",
		Size = { 10, 4, 16 }, -- 임시값
		Parts = {
			{ Name = "SeatDriver", Kind = "VehicleSeat", Offset = { 0, 2.5, -4 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP1", Kind = "Seat", Offset = { 0, 2.5, 3 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "Muzzle", Kind = "Attachment", Offset = { 0, 2, -8.5 } }, -- 임시값: 6b 전차 포 총구(참고용: 서버는 Config.VehicleWeapons 의 Mount 오프셋으로 원점을 계산한다)
			{ Name = "Turret", Kind = "Part", Offset = { 0, 2.5, -0.5 }, Size = { 4, 1, 5 } }, -- 임시값: 6b 포탑 시각 파트(회색 박스, 포신 모양은 추측하지 않는다). 중심 = Config.VehicleWeapons.VWpn_TankCannon_T1.Mount.PivotOffset
		},
	},
	Mil_MissileLauncher_T1 = {
		Label = "Mil_MissileLauncher_T1 (미사일 수송차량)",
		Shape = "Box",
		Size = { 9, 5, 16 }, -- 임시값
		Parts = {
			{ Name = "SeatDriver", Kind = "VehicleSeat", Offset = { 0, 3, -5 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP1", Kind = "Seat", Offset = { 0, 3, 0 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "Muzzle", Kind = "Attachment", Offset = { 0, 3, 4 } }, -- 임시값: 6b 미사일 발사 위치(참고용: 서버는 Config.VehicleWeapons 의 Mount 오프셋으로 원점을 계산한다)
			{ Name = "Turret", Kind = "Part", Offset = { 0, 3, 4 }, Size = { 3, 1, 5 } }, -- 임시값: 6b 발사대 시각 파트(회색 박스). 중심 = Config.VehicleWeapons.VWpn_Missile_T1.Mount.PivotOffset
		},
	},
	Mil_Fighter_T1 = {
		Label = "Mil_Fighter_T1 (전투기)",
		Shape = "Box",
		Size = { 12, 3, 20 }, -- 임시값: 6c 가 조정
		Parts = {
			{ Name = "SeatDriver", Kind = "VehicleSeat", Offset = { 0, 2, -4 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "Muzzle", Kind = "Attachment", Offset = { 0, 0, -10.5 } }, -- 임시값
			{ Name = "Wing", Kind = "Part", Offset = { 0, 0, 2 }, Size = { 20, 0.5, 5 } }, -- 임시값: 6c 조종 방향 확인용 회색 박스(날개 모양은 추측하지 않는다)
			{ Name = "Tail", Kind = "Part", Offset = { 0, 2.5, 8 }, Size = { 0.5, 4, 3 } }, -- 임시값: 6c 꼬리(뒤쪽 +Z) 방향 확인용 회색 박스
		},
	},
	Mil_Heli_T1 = {
		Label = "Mil_Heli_T1 (헬리콥터)",
		Shape = "Box",
		Size = { 10, 4, 14 }, -- 임시값: 6c 가 조정
		Parts = {
			{ Name = "SeatDriver", Kind = "VehicleSeat", Offset = { 0, 2.5, -3 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP1", Kind = "Seat", Offset = { -2, 2.5, 2 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP2", Kind = "Seat", Offset = { 2, 2.5, 2 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "Muzzle", Kind = "Attachment", Offset = { 0, 0, -7.5 } }, -- 임시값
			{ Name = "Rotor", Kind = "Part", Offset = { 0, 4.5, 0 }, Size = { 16, 0.3, 1.2 } }, -- 임시값: 6c 회전 날개 자리 확인용 회색 박스(회전하지 않는다)
			{ Name = "TailBoom", Kind = "Part", Offset = { 0, 0.5, 9 }, Size = { 1, 1, 6 } }, -- 임시값: 6c 꼬리(뒤쪽 +Z) 방향 확인용 회색 박스
		},
	},
	Mil_Destroyer_T1 = {
		Label = "Mil_Destroyer_T1 (구축함)",
		Shape = "Box",
		Size = { 20, 10, 90 }, -- 임시값: 선체 박스(길이 방향 = Z, 앞 = -Z). 윗면 y = 5, 흘수 Config.Ship.Stats[ID].Draft 만큼 물에 잠긴다
		Parts = {
			{ Name = "SeatDriver", Kind = "VehicleSeat", Offset = { 0, 5.5, -20 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP1", Kind = "Seat", Offset = { -4, 5.5, 0 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP2", Kind = "Seat", Offset = { 4, 5.5, 0 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP3", Kind = "Seat", Offset = { 0, 5.5, 10 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "Muzzle", Kind = "Attachment", Offset = { 0, 7.5, -39 } }, -- 임시값: 7a 함포 포구(참고용: 서버는 Config.VehicleWeapons 의 Mount 오프셋으로 원점을 계산한다)
			{ Name = "Turret", Kind = "Part", Offset = { 0, 7.5, -34 }, Size = { 6, 5, 8 } }, -- 임시값: 7a 포탑 시각 파트(회색 박스, 포신 모양은 추측하지 않는다). 중심 = Config.VehicleWeapons.VWpn_NavalGun_T1.Mount.PivotOffset(전함과 같은 자리)
		},
	},
	Mil_Battleship_T1 = {
		Label = "Mil_Battleship_T1 (전함)",
		Shape = "Box",
		Size = { 26, 12, 120 }, -- 임시값: 선체 박스(윗면 y = 6)
		Parts = {
			{ Name = "SeatDriver", Kind = "VehicleSeat", Offset = { 0, 6.5, -20 }, Size = { 2, 1, 2 } }, -- 임시값(포탑과 겹치지 않게 구축함보다 뒤)
			{ Name = "SeatP1", Kind = "Seat", Offset = { -5, 6.5, 5 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP2", Kind = "Seat", Offset = { 5, 6.5, 5 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP3", Kind = "Seat", Offset = { 0, 6.5, 20 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "Muzzle", Kind = "Attachment", Offset = { 0, 7.5, -43 } }, -- 임시값: 7a 주포 포구(참고용)
			{ Name = "Turret", Kind = "Part", Offset = { 0, 7.5, -34 }, Size = { 10, 3, 12 } }, -- 임시값: 7a 포탑 시각 파트(회색 박스). 중심 = Config.VehicleWeapons 의 전함 포탑 무기 Mount.PivotOffset(구축함과 같은 자리)
		},
	},
	Mil_Carrier_T1 = {
		Label = "Mil_Carrier_T1 (항공모함)",
		Shape = "Box",
		Size = { 40, 14, 200 }, -- 임시값: 선체 박스(윗면 y = 7 = Data/Vehicles.Info[ID].Deck.TopY, 앞 = -Z)
		Parts = {
			-- 7b: 좌석을 선미 구역(z >= 80)으로 옮겼다 — 항공기 이륙 활주 경로(갑판 패드에서 선수 쪽 z < 59)에 좌석이 없게(Data/Vehicles 의 Deck 주석 참고)
			{ Name = "SeatDriver", Kind = "VehicleSeat", Offset = { -14, 7.5, 80 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP1", Kind = "Seat", Offset = { 14, 7.5, 80 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP2", Kind = "Seat", Offset = { -14, 7.5, 92 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP3", Kind = "Seat", Offset = { 14, 7.5, 92 }, Size = { 2, 1, 2 } }, -- 임시값
			-- 7b 갑판 항공 패드(Data/Vehicles.Info[ID].Deck.Pads 와 Id·x·z 가 같다. 중심 y = 갑판 윗면 + 두께 / 2, 두께 = Config.Carrier.Deck.PadThickness). 회색 납작 박스 + 이름표. 이륙을 방해하지 않게 충돌 없음
			{
				Name = "DeckPad1",
				Kind = "Part",
				Offset = { -10.5, 7.2, 5 },
				Size = { 21, 0.4, 28 },
				CanCollide = false,
				Label = "항공 패드",
			}, -- 임시값
			{
				Name = "DeckPad2",
				Kind = "Part",
				Offset = { 10.5, 7.2, 45 },
				Size = { 21, 0.4, 28 },
				CanCollide = false,
				Label = "항공 패드",
			}, -- 임시값
			-- 7b 군인 부활 지점 표식(Deck.Spawns 와 Id·x·z 가 같다). 작은 회색 납작 박스, 충돌·이름표 없음(보기용)
			{ Name = "DeckSpawn1", Kind = "Part", Offset = { -14, 7.1, 66 }, Size = { 3, 0.2, 3 }, CanCollide = false }, -- 임시값
			{ Name = "DeckSpawn2", Kind = "Part", Offset = { 0, 7.1, 66 }, Size = { 3, 0.2, 3 }, CanCollide = false }, -- 임시값
			{ Name = "DeckSpawn3", Kind = "Part", Offset = { 14, 7.1, 66 }, Size = { 3, 0.2, 3 }, CanCollide = false }, -- 임시값
			{ Name = "DeckSpawn4", Kind = "Part", Offset = { -14, 7.1, 73 }, Size = { 3, 0.2, 3 }, CanCollide = false }, -- 임시값
			{ Name = "DeckSpawn5", Kind = "Part", Offset = { 0, 7.1, 73 }, Size = { 3, 0.2, 3 }, CanCollide = false }, -- 임시값
			{ Name = "DeckSpawn6", Kind = "Part", Offset = { 14, 7.1, 73 }, Size = { 3, 0.2, 3 }, CanCollide = false }, -- 임시값
		},
	},
	Civ_Vehicle_1 = {
		Label = "Civ_Vehicle_1 (민간 차량 1)",
		Shape = "Box",
		Size = { 7, 3, 14 }, -- 임시값
		Parts = {
			{ Name = "SeatDriver", Kind = "VehicleSeat", Offset = { -1.5, 2, -2 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP1", Kind = "Seat", Offset = { 1.5, 2, -2 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP2", Kind = "Seat", Offset = { -1.5, 2, 3 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP3", Kind = "Seat", Offset = { 1.5, 2, 3 }, Size = { 2, 1, 2 } }, -- 임시값
		},
	},
	Civ_Vehicle_2 = {
		Label = "Civ_Vehicle_2 (민간 차량 2)",
		Shape = "Box",
		Size = { 8, 4, 18 }, -- 임시값
		Parts = {
			{ Name = "SeatDriver", Kind = "VehicleSeat", Offset = { -2, 2.5, -5 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP1", Kind = "Seat", Offset = { 2, 2.5, -5 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP2", Kind = "Seat", Offset = { -2, 2.5, 0 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP3", Kind = "Seat", Offset = { 2, 2.5, 0 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP4", Kind = "Seat", Offset = { -2, 2.5, 5 }, Size = { 2, 1, 2 } }, -- 임시값
			{ Name = "SeatP5", Kind = "Seat", Offset = { 2, 2.5, 5 }, Size = { 2, 1, 2 } }, -- 임시값
		},
	},
}
