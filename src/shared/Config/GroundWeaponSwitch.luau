--!strict
-- [Config 섹션: GroundWeaponSwitch] 지상 발사차의 무기 전환(D-401). 지상 발사차 Patriot·S-400 은 지상 미사일(슬롯 1)에 지대공 유도탄(슬롯 2)이 더해져 무장이 둘이 되었고,
-- 전투기·헬기·함선에는 있던 무기 전환 입력이 지상 차량에는 없어서 만들었다. 슬롯이 둘 이상인 지상 차량의 운전석에서만 동작한다(전차·자주포·장갑차 등 슬롯 하나는 아무 일도 없다).
-- 전환 = 기존 VehicleWeaponController.cycleSlot 이다(PC 키 하나 · 터치 버튼 하나). 새 서버 통신은 없다(슬롯 번호는 기존 발사·재장전 요청이 싣는다).
-- 순수 규칙 Logic/GroundWeaponSwitch, 화면 Ui/GroundWeaponSwitchView, 연결 Controllers/GroundWeaponSwitchController. 모든 수치는 "임시값". 색은 { r, g, b }.
return {
	Enabled = true,
	Key = "Q", -- 임시값: PC 키(Enum.KeyCode 이름). 지상 차량 운전 중에는 다른 기능이 쓰지 않는다(항공·함선의 무기 순환 키 Q 와 같은 뜻이고, 괴수 능력 Q 는 다른 진영이라 겹치지 않는다)
	DisplayOrder = 43, -- 임시값: ScreenGui.DisplayOrder (무기 HUD 42 바로 위)
	Ui = {
		TouchWidth = 60, -- 임시값 (px): 터치 버튼 폭(44px 이상. 76 은 가장 좁은 터치 화면 640x300 에서 탄약 글자와 겹쳤다)
		Height = 44, -- 임시값 (px)
		Anchor = { 0.96, 0.5 }, -- 임시값: 빈자리 탐색의 선호 위치(화면 비율)
		Margin = 8, -- 임시값 (px)
		ScanStep = 4, -- 임시값 (px)
		TextSize = 16, -- 임시값
		Color = { 52, 58, 72 }, -- 임시값
		TextColor = { 240, 240, 240 }, -- 임시값
		Transparency = 0.25, -- 임시값 (0~1)
		CornerRadius = 10, -- 임시값 (px)
	},
}
