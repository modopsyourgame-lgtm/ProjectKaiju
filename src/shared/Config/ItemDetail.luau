--!strict
-- [Config 섹션: ItemDetail] 상점·소환·해금·괴수 선택 화면의 '상세 정보'(D-396, docs/SHOP_DETAILS.md).
-- 순수 규칙 Logic/ItemDetail 이 항목마다 체력·최대 속도(km/h)·무장·기능을 데이터와 Config 에서 읽어 줄 목록을 만들고, 공용 화면 Ui/ItemDetailView 가 그린다.
-- 여기에는 표기·단위 환산·화면 크기만 있다. 게임 수치(체력·속도·사거리·피해 …)는 원래 자리(Config.Vehicle·Aircraft·Ship·VehicleWeapons·Weapons·Monster …)에서 읽고 이 표에 따로 적지 않는다.
-- 1 stud = Config.Game.MetersPerStud(0.28 m, 한 곳)이라서 여기에 길이 환산 계수를 다시 두지 않는다.

return {
	-- 단위 환산(표시 전용). 속도: studs/초 → m/초(× Config.Game.MetersPerStud) → km/h(× 3600 ÷ 1000)
	Units = {
		SecondsPerHour = 3600, -- 고정값(단위 환산)
		MetersPerKilometer = 1000, -- 고정값(단위 환산)
		PercentFactor = 100, -- 고정값(단위 환산): 배율 → 퍼센트
	},

	-- 숫자 표기(소수 자리와 천 단위 쉼표)
	Format = {
		GroupSize = 3, -- 고정값(표기): 천 단위 쉼표 묶음 글자 수
		SpeedDecimals = 1, -- 임시값: km/h 소수 자리
		DistanceDecimals = 0, -- 임시값: m 소수 자리
		CountDecimals = 0, -- 임시값: 체력·피해·탄약 소수 자리
		SecondsDecimals = 0, -- 임시값: 초 소수 자리
		PercentDecimals = 1, -- 임시값: 퍼센트 소수 자리(끝의 0 은 뗀다: 1.5% · 50%)
	},

	-- 줄 목록의 구역 순서(Logic/ItemDetail 이 같은 순서로 줄을 모은다). 구역 이름은 Config.Strings.ItemDetail.Sections
	SectionOrder = { "Basic", "Speed", "Weapons", "Effects", "Features" },

	-- 무장을 쏠 수 있는 좌석(좌석 이름 줄). 순서 = 화면 순서. 어느 좌석이 쏠 수 있는지는 VehicleWeapon.checkOperator(서버 판정과 같은 함수)가 정한다.
	-- 값 = Config.Strings.Vehicle 의 문구 키(운전석·승객석 이름은 이미 운전 HUD 가 쓰는 것을 그대로 쓴다)
	SeatRoleOrder = { "Driver", "Passenger" },
	SeatRoleText = { Driver = "RoleDriver", Passenger = "RolePassenger" },
	DriverRole = "Driver", -- Data/Vehicles 좌석 역할 이름(VehicleRules.seatRole 의 운전석 값)

	-- 화면(Ui/ItemDetailView). 목록 칸을 대신 차지하는 상세 페이지의 크기·글자. 모든 수치는 px(UIScale 적용 전)
	Ui = {
		HeaderHeight = 52, -- 임시값 (px): 맨 위 줄(뒤로·이름·행동 버튼). 터치 대상은 44 이상이어야 한다(시험이 검사)
		BackWidth = 96, -- 임시값 (px): 뒤로 버튼 너비
		ActionWidth = 150, -- 임시값 (px): 구매·소환 같은 행동 버튼 너비(행동이 없으면 숨긴다)
		Padding = 10, -- 임시값 (px): 페이지 안쪽 여백
		LineGap = 6, -- 임시값 (px): 줄 사이
		SectionGap = 12, -- 임시값 (px): 구역 사이
		LineMinHeight = 30, -- 임시값 (px): 한 줄 최소 높이(글자가 줄바꿈되면 자동으로 커진다)
		LabelWidthRatio = 0.44, -- 임시값 (비율): 줄 너비 중 이름(라벨) 칸. 나머지는 값 칸
		TitleTextSize = 24, -- 임시값
		SectionTextSize = 20, -- 임시값
		GroupTextSize = 22, -- 임시값: 무장 이름
		LineTextSize = 20, -- 임시값
		ActionTextSize = 20, -- 임시값
		HintTextSize = 14, -- 임시값: 목록 줄의 '상세' 안내 글자
		HintHeight = 16, -- 임시값 (px): 목록 줄 안내 글자 칸 높이
		HintWidth = 72, -- 임시값 (px): 목록 줄 안내 글자 칸 너비
		ScrollBarThickness = 8, -- 임시값 (px)
		CornerRadius = 10, -- 임시값 (px)
		PanelColor = { 24, 26, 32 }, -- 임시값
		HeaderColor = { 40, 44, 54 }, -- 임시값
		GroupColor = { 52, 58, 72 }, -- 임시값: 무장 한 묶음 바탕
		ButtonColor = { 46, 96, 150 }, -- 임시값
		ButtonDisabledColor = { 52, 54, 60 }, -- 임시값
		TextColor = { 240, 240, 240 }, -- 임시값
		MutedTextColor = { 170, 170, 178 }, -- 임시값: 라벨·구역 이름
		AccentColor = { 255, 226, 120 }, -- 임시값: 무장 이름·구역 제목
		TextDisabledColor = { 130, 130, 135 }, -- 임시값
	},
}
