--!strict
-- [Config 섹션: Speed] 실제 최고 속도(km/h) → 게임 속도(studs/초) 환산(D-383). 순수 규칙 Logic/Speed, 장비 확장 Logic/Equipment.extendConfig, 상점 상세 Logic/ItemDetail 이 읽는다.
--
-- 규칙: 게임 속도(studs/초) = 실제 최고 속도(km/h) × 종류별 비율(Classes[종류].Ratio). 같은 종류 안에서는 하한(FloorRatio, D-404)에 걸리지 않은 기종끼리 실제 속도의 순서와 비율이 그대로 유지된다(선형). 하한에 걸린 기종은 하한 값으로 같아진다.
-- 실제 최고 속도 칸은 장비 데이터 Data/EquipmentRoster 항목의 선택 필드 SpeedKmh 다. 값이 없는 기종은 지금까지처럼 기본 기체의 속도 × 단계 배율(Config.Equipment.Speed·ShipSpeed)을 쓰고,
-- 상점 상세는 그 게임 속도를 같은 비율로 되돌려 "환산 km/h" 로 보인다(실제 값이 아니라고 표시한다). 값을 지어내지 않았다: 저장소 문서에 실제 최고 속도가 적힌 곳이 없어 모든 칸이 비어 있다(docs/SPEEDS.md 목록).
-- 최고 속도에 묶인 값(최소 비행 속도·이륙 속도·가속·감속·상승 속도 …: Logic/Equipment 의 speedFields)은 최고 속도와 같은 배율로 같이 변한다.
-- 속도 하한(D-404): 게임 속도 = max(실제 속도 × 종류 비율, 종류 대표 게임 속도 × FloorRatio). 아래 FloorRatio 설명 참고.
-- 모든 수치는 임시값이다.

return {
	-- 종류 이름(표 순서). 키는 Classes·GroupClass·ClassOverrides·BaseClass 가 같은 이름을 쓴다.
	Order = { "Jet", "Prop", "Helicopter", "Tracked", "Wheeled", "Ship" },

	-- 종류별 비율. Ratio = 게임 속도(studs/초) ÷ 실제 최고 속도(km/h). ReferenceKmh = 비율의 첫 값을 "지금 게임 속도와 비슷하게" 맞출 때 쓴 대표 실제 속도(어림값 — 장비 데이터가 아니다)이자
	-- 종류별 맵 가로지르는 시간 표(tools/speed/report)의 대표값이다. 첫 값 = 지금 게임의 기본 기체 속도 ÷ 대표 속도:
	--   제트기 220(전투기) ÷ 2200 = 0.10 · 프로펠러기 163(전투기 2단계 = 220 × 0.74) ÷ 700 = 0.23 · 헬기 95(기본 헬기) ÷ 300 = 0.32 ·
	--   궤도 차량 45(기본 전차) ÷ 65 = 0.70 · 바퀴 차량 63(기본 장갑차) ÷ 90 = 0.70 · 함선 45(구축함 55 와 항모 30 사이) ÷ 56 = 0.80
	-- 실제 속도 82개를 채운 뒤 다시 맞춤(D-384, 모두 임시값): 종류별 실제 범위 × 비율이 예전 게임 속도 범위(제트 127~220·프로펠러 102~163·헬기 63~89·궤도 26~59·바퀴 33~55·함선 30~50)와 크게 어긋나지 않게 했다.
	--   제트 0.10(실제 902~2485 → 90~248) · 프로펠러 0.25(135~703 → 34~176) · 헬기 0.30(204~320 → 61~96) · 궤도 0.80(7~72 → 6~58, 전차 대부분 24~54) · 바퀴 0.55(60~100 → 33~55) · 함선 0.75(55.6~63 → 42~47)
	Classes = {
		Jet = { Ratio = 0.1, ReferenceKmh = 2200 }, -- 임시값(그대로)
		Prop = { Ratio = 0.25, ReferenceKmh = 700 }, -- 임시값
		Helicopter = { Ratio = 0.3, ReferenceKmh = 300 }, -- 임시값
		Tracked = { Ratio = 0.8, ReferenceKmh = 65 }, -- 임시값
		Wheeled = { Ratio = 0.55, ReferenceKmh = 90 }, -- 임시값
		Ship = { Ratio = 0.75, ReferenceKmh = 60 }, -- 임시값
	},

	-- 속도 하한(D-404): 실제 속도가 너무 느린 기종(Renault FT 7 km/h·1차대전 복엽기 …)이 맵(15000 studs)을 가로지르는 데 몇십 분씩 걸리는 것을 막는다. 실제 속도 칸은 그대로 두고 게임 속도에만 하한을 둔다.
	--   게임 속도 = max(실제 속도 × 종류 비율, 종류 대표 게임 속도 × FloorRatio),  종류 대표 게임 속도 = Classes[종류].Ratio × Classes[종류].ReferenceKmh (위 표의 "대표 게임 속도")
	--   종류마다 하한(studs/초) = 제트 88 · 프로펠러 70 · 헬기 36 · 궤도 20.8 · 바퀴 19.8 · 함선 18. 하한에 걸리는 기종은 실제 속도 칸이 채워진 기종 중 Renault FT·Sopwith Camel·Handley Page O/400·Gotha G.IV 뿐이다(docs/SPEEDS.md).
	--   하한에 걸린 기종끼리는 게임 속도가 같아진다(순서는 "같거나 더 빠름"으로 유지). 상점 상세는 하한과 무관하게 실제 속도 칸 값을 그대로 보인다. 빈 칸 기종(기본 기체 × 단계 배율)에는 적용하지 않는다(속도 그대로).
	FloorRatio = 0.4, -- 임시값

	-- 장비 묶음(Data/EquipmentRoster 의 Group) → 기본 종류. 소총(Rifle)은 속도가 없다. 묶음 안에서 종류가 다른 기종은 ClassOverrides 로 바로잡는다.
	GroupClass = {
		Tank = "Tracked",
		Apc = "Wheeled",
		Artillery = "Tracked",
		Launcher = "Wheeled",
		Radar = "Wheeled",
		Helicopter = "Helicopter",
		Ship = "Ship",
		Bomber = "Jet",
		Fighter = "Jet",
	},

	-- 기종별 종류(묶음 기본과 다른 것만). 종류는 기종의 모양(궤도·바퀴·프로펠러)이고 속도 값이 아니다. 반궤도(Sd.Kfz. 251)처럼 애매한 것은 아래 주석에 이유를 적었다.
	ClassOverrides = {
		-- 프로펠러 전투기(1차대전 복엽기·2차대전 프로펠러기)
		Eq_Fighter_01 = "Prop", -- Sopwith Camel
		Eq_Fighter_03 = "Prop", -- P-40 Warhawk
		Eq_Fighter_04 = "Prop", -- Bf 109 G-6
		Eq_Fighter_05 = "Prop", -- A6M5 Zero
		Eq_Fighter_06 = "Prop", -- P-51 Mustang
		-- 프로펠러 폭격기(Tu-95 는 터보프롭이지만 925 km/h 로 제트기 속도대라 제트기로 둔다 — 아래 주석)
		Eq_Bomber_01 = "Prop", -- Handley Page O/400
		Eq_Bomber_02 = "Prop", -- Gotha G.IV
		Eq_Bomber_03 = "Prop", -- He 111
		Eq_Bomber_06 = "Prop", -- Avro Lancaster
		-- Eq_Bomber_11 Tu-95: NK-12 터보프롭 4기(Wikipedia Tu-95)이지만 후퇴익·최고 925 km/h 라 프로펠러기 비율(0.25)을 쓰면 게임 속도가 제트 Il-28(902 km/h)의 2.6배가 되는 모순이 생긴다 → 종류 기본(폭격기 = 제트기)을 쓴다.
		-- 궤도 장갑차(묶음 기본은 바퀴)
		Eq_Apc_02 = "Tracked", -- Sd.Kfz. 251(반궤도: 뒤쪽이 궤도라 궤도로 둔다 — 애매함)
		Eq_Apc_04 = "Tracked", -- M113
		Eq_Apc_06 = "Tracked", -- MT-LB
		Eq_Apc_08 = "Tracked", -- BMP-1
		Eq_Apc_10 = "Tracked", -- BMP-2
		Eq_Apc_13 = "Tracked", -- BMP-3
		Eq_Apc_14 = "Tracked", -- CV9030
		Eq_Apc_15 = "Tracked", -- Puma
		-- 바퀴 자주포(묶음 기본은 궤도)
		Eq_Artillery_11 = "Wheeled", -- G6 Rhino
	},

	-- 기본 기체·민간 차량(장비 명부에 없는 ID)의 종류. 상점 상세가 환산 km/h 를 보일 때 쓴다.
	BaseClass = {
		Mil_Fighter_T1 = "Jet",
		Mil_PatrolPlane_T1 = "Prop",
		Mil_Bomber_T1 = "Jet",
		Mil_Heli_T1 = "Helicopter",
		Mil_Tank_T1 = "Tracked",
		Mil_Artillery_T1 = "Tracked",
		Mil_Apc_T1 = "Wheeled",
		Mil_MissileLauncher_T1 = "Wheeled",
		Mil_RadarTruck_T1 = "Wheeled",
		Civ_Vehicle_1 = "Wheeled",
		Civ_Vehicle_2 = "Wheeled",
		Mil_Destroyer_T1 = "Ship",
		Mil_Battleship_T1 = "Ship",
		Mil_Carrier_T1 = "Ship",
	},

	-- 괴수는 실제 속도가 없다. 괴수의 게임 속도를 이 종류의 비율로 되돌려(÷ Ratio) 전차(궤도 차량)와 같은 환산 km/h 로 비교한다(상점 상세).
	MonsterClass = "Tracked",
}
