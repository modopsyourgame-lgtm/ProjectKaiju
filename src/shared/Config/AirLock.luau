--!strict
-- [Config 섹션: AirLock] 공중 표적 고정(D-400). 전투기가 공중 표적 유도탄(VWpn_AirToAir_T1)을 고른 동안, 조준 원뿔 안의 적 항공기·항공형 괴수가 LockSeconds 동안 머물면 고정된다.
-- 순수 규칙 Logic/AirLock, 서버 창구 Services/AirLockService(고정 계산·표적 목록·발사 유도), 화면 Controllers/AirLockController·Ui/AirLockView. 모든 수치는 임시값이다.
-- 판정은 전부 서버가 한다: 클라이언트는 "공중 표적 유도탄을 골랐다"(AirLock.Select, 불리언 하나)만 보내고 어떤 표적을 고정할지·고정됐는지는 서버가 정한다(표적·위치·시간을 보낼 수 없다).
-- 표적 자격(아군·같은 클랜 판정은 기존 피아 규칙 RelationService.canDamage 그대로): 사람이 조종하는 적 항공기(Class Air 운전자) 또는 비행 중인(MonsterFlying) 항공형 괴수.
-- 발사된 유도탄은 고정된 표적 쪽으로 Config.VehicleWeapons.VWpn_AirToAir_T1.AirLock.TurnRate(초당 도) 한도로 방향을 튼다. 기존 플레어(Config.Flare)가 그 유도를 확률로 끊는다(ProjectileService.getChasers·diverge).

return {
	Enabled = true,

	-- 고정 조건
	Range = 2200, -- 임시값 (studs): 표적까지 이 거리 이하만 고정한다(경계 포함)
	ConeHalfAngle = 8, -- 임시값 (도): 기수(차체 앞) 방향에서 이 각도 이내인 표적만 고정 후보다(경계 포함)
	LockSeconds = 1.5, -- 임시값 (초): 후보 표적이 원뿔 안에 이 시간 동안 계속 머물러야 고정된다(고정 도중 다른 표적으로 바뀌면 처음부터)
	LossGraceSeconds = 0.5, -- 임시값 (초): 고정(또는 고정 중)인 표적이 조건을 잠깐 벗어나도 이 시간 안에 돌아오면 이어 간다
	KeepConeHalfAngle = 14, -- 임시값 (도): 이미 고정된 표적은 이 넓은 원뿔 안이면 놓치지 않는다(고정을 얻은 뒤 조종이 흔들려도 유지)
	KeepRange = 2500, -- 임시값 (studs): 이미 고정된 표적은 이 거리까지 유지한다(Range 이상)

	-- 서버 처리
	ScanInterval = 0.1, -- 임시값 (초): 서버가 고정 상태를 계산하는 간격(Heartbeat 누적기 하나)
	SelectExpireSeconds = 2.5, -- 임시값 (초): 클라이언트의 선택 알림(AirLock.Select)이 이 시간 넘게 갱신되지 않으면 서버가 선택을 끈다(클라이언트가 끊겨도 고정이 남지 않게)
	MaxCandidates = 64, -- 임시값 (명): 한 번의 계산에서 보는 표적 후보 수 상한(가까운 순)
	StateResendSeconds = 1, -- 임시값 (초): 고정 상태가 이어지는 동안 조종사에게 이 간격마다 다시 알린다(변할 때는 바로 보낸다)

	-- 표적이 된 쪽의 경고는 Config.AircraftWarning(Kinds.LockOn · Lock)이 맡는다: 서버가 고정(Locked)된 표적의 조종사에게만 알린다.

	-- 클라이언트(조종사 화면). 문구는 Config.Strings.AirLock. 한 줄 안내 글자(고정 중·고정됨)의 자리는 HudLayout 의 빈자리 탐색이 정한다(묶음 AirLock, 장면 MilitaryAircraft).
	-- 표적 위의 사각 표시는 표적을 따라 움직이는 화면 요소라 배치 점검 대상이 아니다.
	Ui = {
		DisplayOrder = 45, -- 임시값: ScreenGui.DisplayOrder (항공기 경고 46 보다 아래)
		SendInterval = 1, -- 임시값 (초): 공중 표적 유도탄을 고른 동안 서버로 선택 알림을 다시 보내는 간격(SelectExpireSeconds 보다 짧게)
		ExpireSeconds = 2.5, -- 임시값 (초): 서버의 고정 상태 알림이 이 시간 넘게 오지 않으면 표시를 끈다(StateResendSeconds 보다 크게)
		Width = 130, -- 임시값 (px): 안내 글자 줄 폭. 가장 좁은 터치 화면(640x300)에서 조준점·다른 HUD 와 겹치지 않는 최대 폭(140 부터 겹쳤다 — 그래서 문구를 짧게 한다)
		Height = 22, -- 임시값 (px): 안내 글자 줄 높이
		Margin = 0, -- 임시값 (px): 빈자리 탐색에서 다른 HUD 와의 여유
		ScanStep = 2, -- 임시값 (px)
		Anchor = { 0.5, 0.26 }, -- 임시값: 빈자리 탐색의 선호 위치(화면 비율). 항공기 경고 줄 바로 아래
		TextSize = 18, -- 임시값: 글자 최대 크기
		MinTextSize = 9, -- 임시값: 글자 최소 크기
		TextColor = { 255, 255, 255 }, -- 임시값 (탐색·고정 중)
		LockedTextColor = { 255, 60, 60 }, -- 임시값 (고정됨)
		StrokeColor = { 0, 0, 0 }, -- 임시값
		StrokeTransparency = 0.3, -- 임시값 (0~1)
		BackgroundColor = { 24, 26, 32 }, -- 임시값
		BackgroundTransparency = 0.45, -- 임시값 (0~1)
		CornerRadius = 6, -- 임시값 (px)
		MarkerSize = 64, -- 임시값 (px): 표적 위 사각 표시 한 변(고정 중 = 흰색, 고정됨 = 빨강)
		MarkerThickness = 3, -- 임시값 (px)
		AcquiringColor = { 255, 255, 255 }, -- 임시값 (고정 중)
		LockedColor = { 255, 60, 60 }, -- 임시값 (고정됨)
	},
}
