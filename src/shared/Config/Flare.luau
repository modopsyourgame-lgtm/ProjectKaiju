--!strict
-- [Config 섹션: Flare] 전투기·폭격기 플레어(D-394). 순수 규칙 Logic/Flare, 서버 Services/FlareService(개수·재사용 대기·미사일 추적 끊기), 화면 Ui/FlareView·Ui/FlareFx, 연결 Controllers/FlareController.
-- 키 하나(모바일은 버튼)로 플레어를 쏜다. 기체마다 개수가 있고(재소환 때 가득 찬다) 재사용 대기가 있으며 남은 개수·대기가 화면에 보인다.
-- 효과: 그 기체를 쫓는 유도 미사일(ProjectileService 의 Guidance.Target = 기체 Model 또는 탑승자 캐릭터)이 Effect.Radius 안에 있으면 미사일마다 BreakChance 로 추적이 끊기고, 플레어 쪽 지점으로 빗나간다.
-- 탐색기 종류(적외선/레이더)는 지금 장비·무기 데이터에 없다(Data/VehicleWeapons·Data/Vehicles 에 탐색기 필드 없음) → 모든 유도 미사일에 적용한다. SeekerKinds 에 무기 ID 별 종류를 넣으면 AffectedSeeker 만 영향받는다.
-- 서버가 개수·대기·확률을 정한다: 클라이언트는 인자 없이 '쏴라'만 보낸다(목표·확률·위치를 보낼 수 없다). 모든 수치는 "임시값"이다.
return {
	Enabled = true,
	Key = "C", -- 임시값: 플레어 PC 키(Enum.KeyCode 이름. 항공기 키 Aircraft.Fighter.Keys·Client.Keys·Helicopter.Keys 와 겹치지 않는다)
	-- 플레어를 쓰는 기종: 이 기본 ID(또는 장비의 EquipmentBase)인 고정익 전투기·폭격기만. 초계기·헬기·함선·지상 차량은 쓰지 않는다.
	Bases = { Mil_Fighter_T1 = true, Mil_Bomber_T1 = true },
	-- 기체당 개수(소환·재소환 때 이만큼 채워진다). 키 = 기본 ID(장비는 EquipmentBase). CountOverrides[장비 ID] 가 있으면 그 기체만 다른 개수를 쓴다.
	Counts = { Mil_Fighter_T1 = 10, Mil_Bomber_T1 = 14 }, -- 임시값 (개)
	CountOverrides = {}, -- 임시값 (개): 장비 ID → 개수(예: Eq_Fighter_01 = 6). 비어 있으면 모두 Counts 를 따른다
	Cooldown = 1.5, -- 임시값 (초): 한 번 쏜 뒤 다음 플레어까지 재사용 대기(서버가 잰다)
	-- 효과(서버)
	Effect = {
		Radius = 1500, -- 임시값 (studs): 기체에서 이 거리 안의 추적 미사일만 속는다(밖은 계속 쫓는다)
		BreakChance = 0.7, -- 임시값 (확률 0~1): 미사일 하나가 플레어를 쏠 때마다 한 번 굴려 이 확률이면 추적을 끊는다(1 = 항상, 0 = 절대 안 끊김)
		DecoyDrop = 30, -- 임시값 (studs): 속은 미사일이 향하는 플레어 지점 = 쏜 순간 기체 위치에서 이만큼 아래
	},
	-- 탐색기 종류(데이터에 있을 때만). 무기 ID → "Infrared" | "Radar". 지금은 비어 있어 모든 유도 미사일이 대상이다.
	SeekerKinds = {},
	AffectedSeeker = "Infrared", -- SeekerKinds 에 종류가 적힌 무기는 이 종류만 플레어에 속는다(종류가 없는 무기는 모두 속는다)
	-- 화면 연출(클라이언트 표시 전용: 서버 판정과 무관). 밝은 주황빛 점들이 연기 꼬리를 남기며 아래로 떨어지다 LifetimeMin~LifetimeMax 초 안에 사라진다. 로컬 파트(풀 재사용).
	Fx = {
		Radius = 700, -- 임시값 (studs): 플레어 연출을 받는 반경(기체 주변 플레이어. 쏜 본인은 항상 받는다)
		PerLaunch = 4, -- 임시값 (개): 한 번 쏠 때 나오는 빛 점 수
		MaxActive = 24, -- 임시값 (개): 동시에 떠 있는 빛 점 상한(품질 프리셋 EffectCapScale 을 곱한다. 넘으면 가장 오래된 점부터 거둔다)
		PoolMax = 32, -- 임시값 (개): 반납받아 재사용하는 빛 점 최대 수(넘는 것은 지운다)
		LifetimeMin = 2, -- 임시값 (초): 한 점이 사라지기까지 최소 시간
		LifetimeMax = 3, -- 임시값 (초): 최대 시간(2~3초 안에 사라진다)
		FadeSeconds = 0.5, -- 임시값 (초): 수명 끝에서 점이 투명해지는 시간
		Gravity = 40, -- 임시값 (studs/초²): 아래로 떨어지는 가속
		Drag = 0.9, -- 임시값 (1/초): 공기 저항(처음 속도가 이 비율로 줄어 기체가 앞서 가고 점은 뒤처진다)
		InheritVelocity = 0.8, -- 임시값 (비율): 기체 속도를 처음에 물려받는 정도
		DownSpeed = 10, -- 임시값 (studs/초): 처음 아래쪽 속도
		Spread = 14, -- 임시값 (studs/초): 점마다 옆·위아래로 퍼지는 처음 속도 크기
		Size = 0.7, -- 임시값 (studs): 빛 점 지름
		Color = { 255, 150, 40 }, -- 임시값: 밝은 주황
		Transparency = 0, -- 임시값 (0~1): 시작 투명도
		LodDistance = 900, -- 임시값 (studs): 카메라에서 이보다 멀면 연출을 만들지 않는다
		Light = { Range = 12, Brightness = 2 }, -- 임시값: 점 둘레 빛(Range 0 이면 빛 없음)
		Smoke = {
			Seconds = 0.8, -- 임시값 (초): 연기 꼬리 한 토막이 서서히 사라지는 시간(점 수명이 끝나기 이 시간 전부터 꼬리를 더 만들지 않아 점이 사라질 때 꼬리가 뚝 끊기지 않는다)
			Width = 0.6, -- 임시값 (studs): 연기 꼬리 처음 폭
			EndWidthScale = 3, -- 임시값 (배): 꼬리 끝 폭 배율
			Color = { 214, 214, 220 }, -- 임시값
			StartTransparency = 0.35, -- 임시값 (0~1)
			Particle = { Rate = 10, Size = 0.9, Lifetime = 0.8, Transparency = 0.7 }, -- 임시값: 약한 연기 입자(Lifetime 은 Seconds 이하여야 한다. 품질이 낮으면 끈다)
			ParticleMinScale = 0.75, -- 임시값 (비율): 품질 프리셋 EffectCapScale 이 이 값 미만이면 입자는 끄고 꼬리만 쓴다
		},
	},
	-- 화면 버튼·알약(PC·모바일 공통 자리. 위치는 HudLayout 의 빈자리 탐색이 정한다 — 묶음 AircraftFlare, 장면 MilitaryAircraft)
	Ui = {
		DisplayOrder = 43, -- 임시값: ScreenGui.DisplayOrder (무기 HUD 보다 한 층 위)
		RefreshSeconds = 0.1, -- 임시값 (초): 남은 개수·대기 문구 갱신 간격(Heartbeat 누적기)
		Width = 150, -- 임시값 (px): PC 알약 폭
		TouchWidth = 76, -- 임시값 (px): 모바일 버튼 폭
		Anchor = { 0.96, 0.5 }, -- 임시값: 빈자리 탐색의 선호 위치(화면 비율)
		ScanStep = 4, -- 임시값 (px)
		Height = 48, -- 임시값 (px)
		Margin = 8, -- 임시값 (px)
		TextSize = 15, -- 임시값
		Color = { 52, 58, 72 }, -- 임시값: 쏠 수 있음
		CoolingColor = { 90, 74, 46 }, -- 임시값: 재사용 대기 중
		EmptyColor = { 96, 52, 52 }, -- 임시값: 남은 개수 0
		TextColor = { 255, 190, 110 }, -- 임시값
		Transparency = 0.25, -- 임시값 (0~1)
		CornerRadius = 10, -- 임시값 (px)
	},
}
