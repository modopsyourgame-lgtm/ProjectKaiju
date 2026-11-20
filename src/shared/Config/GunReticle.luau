--!strict
-- [Config 섹션: GunReticle] 전차·자주포 포신 방향 표시와 자유 시점(D-393). 순수 규칙 Logic/GunReticle, 화면 Ui/GunReticleView, 연결 Controllers/VehicleWeaponController.
-- 큰 원 = 카메라 조준 방향(조준 좌표: 터치·커서 고정은 화면 가운데, PC 마우스 포인터는 포인터 위치).
-- 작은 원 = 포신이 지금 실제로 향한 곳(포구에서 포신 방향으로 탄도를 쏴서 맞은 점을 화면으로 옮긴 것). 포탑·포신은 회전 속도 한도로 따라가므로 작은 원이 큰 원 쪽으로 움직이고, 겹치면 조준 완료.
-- 포신이 회전·고저 한도에 걸려 더 못 돌면 작은 원이 한계 색. 자유 시점(PC 우클릭 / 모바일 버튼을 누르는 동안) = 카메라만 돌고 포탑·포신은 마지막 목표 방향을 유지한다.
-- 모든 수치는 "임시값". 색은 { r, g, b }.
return {
	Enabled = true,
	-- 대상 차량: 이 기본 ID(또는 장비의 EquipmentBase)인 지상 차량만(전차·자주포). 함선·헬기·항공기·장갑차는 쓰지 않는다.
	Bases = { Mil_Tank_T1 = true, Mil_Artillery_T1 = true },
	FreeLookMouseButton = "MouseButton2", -- Enum.UserInputType 이름: 이 마우스 버튼을 누르는 동안 자유 시점(PC). 정밀 조준(확대)은 DesktopControls.ScopeKey(Shift)
	AlignTolerance = 10, -- 임시값 (px): 작은 원 중심이 큰 원 중심에서 이 거리 이내이면 겹친 것(조준 완료)
	LimitTolerance = 0.5, -- 임시값 (도): 포신이 한계로 자른 조준 방향에 이 각도 이내로 닿으면 '더 못 도는' 상태
	ProbeStep = 0.3, -- 임시값 (초): 포신 탄도를 선분으로 나눠 검사하는 시간 간격
	ProbeMaxSegments = 24, -- 임시값 (개): 탄도 한 번에 검사하는 선분 상한(비행 시간이 길면 간격을 늘린다)
	ProbeRefine = 8, -- 임시값 (개): 맞은 선분을 곡선 위의 점으로 다시 검사하는 등분 수(얕은 각 착탄점이 현 때문에 밀리는 것을 막는다)
	ProbeRefreshSeconds = 0.5, -- 임시값 (초): 포신 각도·차체 위치·중력이 그대로면 이 시간 동안 탄도 레이캐스트를 다시 하지 않는다(멈춰 서 있을 때 매 프레임 수십 번 쏘지 않는다)
	EdgeMargin = 28, -- 임시값 (px): 포신 점이 화면 밖이면 가장자리에서 이만큼 안쪽에 붙인다
	DisplayOrder = 42, -- 임시값: ScreenGui.DisplayOrder (무기 HUD 와 같은 층)
	TargetCircle = {
		Diameter = 64, -- 임시값 (px)
		Thickness = 2, -- 임시값 (px)
		Color = { 255, 255, 255 }, -- 임시값
		Transparency = 0.15, -- 임시값 (0~1)
	},
	BarrelCircle = {
		Diameter = 20, -- 임시값 (px)
		Thickness = 3, -- 임시값 (px)
		FillTransparency = 0.75, -- 임시값 (0~1): 작은 원 안쪽 채움(1 = 비움)
		EdgeTransparency = 0.35, -- 임시값 (0~1): 화면 밖 포신 점을 가장자리에 붙였을 때 투명도
	},
	Colors = {
		Normal = { 255, 214, 64 }, -- 임시값: 포신이 목표로 도는 중
		Limited = { 255, 84, 72 }, -- 임시값: 포신이 회전·고저 한도에 걸려 더 못 돎
		Aligned = { 96, 255, 132 }, -- 임시값: 두 원이 겹침(조준 완료)
	},
	FreeLookLabel = {
		Size = { 120, 24 }, -- 임시값 (px)
		Offset = 44, -- 임시값 (px): 큰 원 중심에서 문구 중심까지 아래쪽 거리
		TextSize = 16, -- 임시값
		TextColor = { 255, 226, 120 }, -- 임시값
		StrokeTransparency = 0.5, -- 임시값 (0~1): 글자 테두리
	},
	-- 모바일 '자유 시점' 버튼(누르는 동안). 자리는 HudLayout 의 빈자리 탐색(다른 HUD 와 겹치지 않게)이 정한다.
	Ui = {
		TouchWidth = 60, -- 임시값 (px)
		Anchor = { 0.96, 0.62 }, -- 임시값: 빈자리 탐색의 선호 위치(화면 비율)
		ScanStep = 4, -- 임시값 (px)
		Height = 48, -- 임시값 (px)
		Margin = 8, -- 임시값 (px)
		TextSize = 16, -- 임시값
		Color = { 52, 58, 72 }, -- 임시값
		HeldColor = { 96, 140, 220 }, -- 임시값: 누르고 있는 동안
		TextColor = { 240, 240, 240 }, -- 임시값
		Transparency = 0.25, -- 임시값 (0~1)
		CornerRadius = 10, -- 임시값 (px)
	},
}
