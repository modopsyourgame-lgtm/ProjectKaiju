--!strict
-- [Config 섹션: AircraftWarning] 항공기 경고(D-395). 순수 규칙 Logic/AircraftWarning, 서버 Services/AircraftWarningService(미사일 접근만), 화면·소리 Ui/AircraftWarningView, 연결 Controllers/AircraftWarningController.
-- 경고는 이미 있는 상태의 표시일 뿐이다(새 게임 규칙·피해 없음). 조종석(운전석)에 앉은 본인에게만 보이고 들린다(승객·다른 플레이어·걷는 사람은 보지도 듣지도 못한다).
-- 경고마다 빨간 문구 한 줄을 띄우고, 여러 경고가 겹치면 문구는 모두 보이되(Order 순서로 위에서부터) 소리는 Order 가 가장 작은(가장 중요한) 경고 하나만 낸다.
-- 소리: SoundId 가 비어 있으면 그 경고는 문구만 나온다(Sound 인스턴스도 만들지 않고 오류·경고 로그도 없다). 소리 파일은 assets_raw/sounds/warnings/<경고 이름>.wav
--   (lune run tools/sounds/generateWarnings 로 만든다 — 사람 목소리 없음). Roblox 에 올린 뒤 숫자 ID 나 rbxassetid://숫자 를 SoundId 에 붙여 넣는다(docs/AIRCRAFT_WARNINGS.md).
-- 고정 경고(LockOn, D-400): 적 전투기가 공중 표적 유도탄(Config.AirLock)으로 이 기체를 고정하면(서버 AirLockService.getLockersOf) 조종사 본인에게 빨간 문구와 이어지는 연속음이 나온다. 발사된 뒤에는 기존 미사일 접근 경고가 이어받는다(소리는 Order 가 작은 하나만).
-- 지금 게임에 없는 것: 실속 경고(공중 최저 속도 MinFlightSpeed 아래로 안 내려가는 아케이드 비행이라 실속이 없다)는 만들지 않았다.
-- 모든 수치는 "임시값"이다.

return {
	Enabled = true,

	-- 경고 종류. Order = 우선순위(작을수록 먼저·소리 우선), TextId = Config.Strings.AircraftWarning 의 문구 키, SoundId = 소리(빈 문자열 = 문구만),
	-- Volume = 소리 크기(0~1), RepeatSeconds = 경고가 이어지는 동안 소리를 다시 내는 간격(0 이하 = 경고가 켜질 때 한 번만).
	-- Looped = true 면 소리를 이어서 반복 재생한다(연속음 — 경고가 꺼지거나 다른 경고가 소리를 맡을 때까지. 소리를 다시 맡으면 처음부터 다시 이어 낸다). 없으면 한 번씩 낸다.
	-- 같은 Order 가 둘 있으면 이름 순서로 정한다(시험이 Order 가 서로 다름을 확인한다).
	Kinds = {
		-- 기체를 쫓는 유도 미사일이 반경 안에 있다(서버 ProjectileService.getChasers 가 원천). 모든 항공기(전투기·폭격기·초계기·헬기).
		MissileApproach = {
			Enabled = true,
			Order = 1, -- 임시값
			TextId = "MissileApproach",
			SoundId = "", -- 사용자가 올린 소리 ID(assets_raw/sounds/warnings/MissileApproach.wav)
			Volume = 0.8, -- 임시값
			RepeatSeconds = 0.7, -- 임시값 (초)
		},
		-- (D-400) 적 전투기가 공중 표적 유도탄으로 이 기체를 고정했다(서버 AirLockService.getLockersOf 가 원천). 모든 항공기. 연속음.
		LockOn = {
			Enabled = true,
			Order = 2, -- 임시값: 발사 뒤의 미사일 접근(1)보다 한 단계 낮다(발사 뒤에도 고정이 이어지면 소리는 미사일 접근이 맡고, 미사일이 사라지면 이 연속음이 다시 이어진다)
			TextId = "LockOn",
			SoundId = "", -- 사용자가 올린 소리 ID(assets_raw/sounds/warnings/LockOn.wav)
			Volume = 0.8, -- 임시값
			RepeatSeconds = 0, -- 임시값 (초): 반복 간격 없음(Looped 로 이어서 낸다)
			Looped = true, -- 연속음
		},
		-- 지금 방향·속도로 계속 날면 곧 지면·구조물에 닿는다(클라이언트가 앞쪽 실제 지면 높이를 레이캐스트로 읽는다). 고정익(전투기·폭격기·초계기)만.
		TerrainPullUp = {
			Enabled = true,
			Order = 3, -- 임시값
			TextId = "TerrainPullUp",
			SoundId = "", -- 사용자가 올린 소리 ID(assets_raw/sounds/warnings/TerrainPullUp.wav)
			Volume = 0.8, -- 임시값
			RepeatSeconds = 0.9, -- 임시값 (초)
		},
		-- 기체 내구도(서버 Attribute VehicleHealth)가 최대의 Hull.HealthFraction 이하다. 모든 항공기.
		HullDamage = {
			Enabled = true,
			Order = 4, -- 임시값
			TextId = "HullDamage",
			SoundId = "", -- 사용자가 올린 소리 ID(assets_raw/sounds/warnings/HullDamage.wav)
			Volume = 0.7, -- 임시값
			RepeatSeconds = 3, -- 임시값 (초)
		},
		-- 플레어가 다 떨어졌다(서버 Attribute FlareCount = 0). 플레어를 쓰는 기종(전투기·폭격기)만. 켜지는 방식은 아래 FlareEmpty.Mode.
		FlareEmpty = {
			Enabled = true,
			Order = 5, -- 임시값
			TextId = "FlareEmpty",
			SoundId = "", -- 사용자가 올린 소리 ID(assets_raw/sounds/warnings/FlareEmpty.wav)
			Volume = 0.7, -- 임시값
			RepeatSeconds = 0, -- 임시값 (초): 0 = 한 번만
		},
	},

	-- 미사일 접근(서버가 조종석 본인에게만 보낸다: 새 리모트 AircraftWarning.Missile, 서버 → 클라이언트)
	Missile = {
		Radius = 2500, -- 임시값 (studs): 이 거리 안에서 기체(또는 탑승자)를 쫓는 유도탄만 센다. 플레어 효과 반경(Flare.Effect.Radius)보다 커서 플레어를 쏠 틈을 준다(시험이 고정)
		ScanInterval = 0.25, -- 임시값 (초): 서버가 조종사마다 쫓는 유도탄을 보는 간격(Heartbeat 누적기 하나)
		ResendSeconds = 1, -- 임시값 (초): 경고가 이어지는 동안 이 간격마다 다시 알린다(클라이언트가 ExpireSeconds 로 만료시키므로 끊기지 않게)
		ExpireSeconds = 2.5, -- 임시값 (초): 마지막 알림이 이 시간 넘게 오지 않으면 클라이언트가 경고를 끈다(네트워크 지연·서비스 중단에 켜진 채 남지 않게). ResendSeconds 보다 커야 한다
		MaxCount = 99, -- 임시값 (발): 알림의 미사일 수 상한(이상한 값 방어)
	},

	-- 고정 경고(서버가 표적이 된 조종석 본인에게만 보낸다: 새 리모트 AircraftWarning.Lock, 서버 → 클라이언트). 켜짐 판단은 서버 Logic/AirLock 고정 상태(Locked)를 기준으로 한다(고정 중은 알리지 않는다).
	Lock = {
		ResendSeconds = 1, -- 임시값 (초): 경고가 이어지는 동안 이 간격마다 다시 알린다(클라이언트가 ExpireSeconds 로 만료시키므로 끊기지 않게)
		ExpireSeconds = 2.5, -- 임시값 (초): 마지막 알림이 이 시간 넘게 오지 않으면 클라이언트가 경고를 끈다. ResendSeconds 보다 커야 한다
		MaxCount = 99, -- 임시값 (명): 알림의 고정한 상대 수 상한(이상한 값 방어)
	},

	-- 지형 접근 풀업. 높이 지형(D-377)을 하드코딩된 고도로 보지 않고 앞쪽 지점마다 실제 지면 높이를 위에서 아래로 쏜 레이캐스트로 읽는다(지형·건물·나무 윗면, 수면은 무시).
	-- 지금 속도 벡터대로 계속 난다고 보고 SampleStep 간격으로 LookAheadSeconds 앞까지의 예상 위치마다 (기체 바닥 높이 - 지면 높이)를 본다.
	-- 예상 여유가 MinClearance 보다 작고 지금 여유보다 MinClosure 이상 줄어들면(= 지면에 다가가는 중) 경고한다. 평평한 저공 비행·이륙 상승은 다가가는 것이 아니라 경고하지 않는다.
	Terrain = {
		FlightModels = { FixedWing = true }, -- 경고를 받는 비행 모델. 헬기(Rotary)는 제자리 정지·수직 착륙이 정상이라 접근 착륙마다 거짓 경고가 나서 뺐고, 비행 규칙이 땅에 박히지 않게 막는다
		LookAheadSeconds = 4, -- 임시값 (초): 얼마 앞까지 예상하는가
		SampleStep = 0.5, -- 임시값 (초): 예상 위치 간격(레이캐스트 한 번씩 — 지금 위치 포함 9번). 산등성이를 건너뛰지 않으려는 간격
		MaxLookAheadStuds = 900, -- 임시값 (studs): 예상 거리 상한. 서버 StreamingTargetRadius(1024) 안이라야 지면이 클라이언트에 있다(그 밖은 레이가 못 맞춰 안전한 것으로 본다)
		MinClearance = 15, -- 임시값 (studs): 예상 (기체 바닥 - 지면) 여유가 이보다 작으면 위험 후보
		MinClosure = 8, -- 임시값 (studs): 지금 여유보다 이만큼 이상 줄어야 위험(저공 수평 비행·이륙 상승은 제외)
		GroundedClearance = 6, -- 임시값 (studs): 지금 바닥 여유가 이하면 이착륙·지상 활주로 보고 경고하지 않는다
		MinSpeed = 30, -- 임시값 (studs/초): 이보다 느리면(주기·활주 시작) 경고하지 않는다
		HoldSeconds = 1, -- 임시값 (초): 위험이 사라진 뒤에도 이 시간 동안 경고를 유지한다(깜빡임 방지)
		ScanInterval = 0.1, -- 임시값 (초): 지면 높이를 다시 읽는 간격(클라이언트, 조종 중에만)
		InhibitWhenGearDown = true, -- 임시값(불리언): 착륙장치를 G 키로 직접 내렸으면(Attribute LandingGearDown = true) 착륙 접근이라 보고 경고하지 않는다. 처음 소환 때의 기본 상태(값 없음)는 해당 없음
		RayTopMargin = 60, -- 임시값 (studs): 레이 시작 높이 = 기준면 GroundY + 비행 최고 고도(Aircraft.Altitude.MaxHeight) + 이 값. 비행 한계보다 위에서 쏴야 지형 속에 시작점이 묻히지 않는다
		RayBottomMargin = 40, -- 임시값 (studs): 레이는 비행 최저 고도(Aircraft.Altitude.MinHeight) 아래로 이만큼 더 내려간다
	},

	-- 기체 손상
	Hull = {
		HealthFraction = 0.35, -- 임시값 (비율 0~1): 내구도가 최대의 이 비율 이하(0 초과)이면 경고
	},

	-- 플레어 소진. 플레어 알약([C] 플레어 없음)은 상태 동안 그대로 보이므로 경고는 중복을 피해 소진된 순간에 한 번만 띄운다(DECISIONS D-395).
	--   Mode = "Once": 개수가 1 이상에서 0 이 되는 순간부터 OnceSeconds 초 동안 문구를 띄우고 소리를 한 번 낸다(이미 0 개인 기체에 앉았을 때는 띄우지 않는다)
	--   Mode = "Sustained": 개수가 0 인 동안 계속 띄운다
	FlareEmpty = {
		Mode = "Once",
		OnceSeconds = 4, -- 임시값 (초)
	},

	-- 화면(클라이언트 표시 전용). 켜진 경고 문구는 Order 순서(왼쪽부터)로 Separator 를 끼워 한 줄에 모두 보인다(여러 경고가 겹쳐도 문구는 전부 보이고, 줄 하나라 다른 HUD 와 겹치지 않는다).
	-- 글자는 줄 폭에 맞게 줄어든다(TextSize 가 최대, MinTextSize 가 최소). 위치는 HudLayout 의 빈자리 탐색이 정한다(묶음 AircraftWarning, 장면 MilitaryAircraft·MilitaryHelicopter).
	-- 가장 좁은 화면(터치 640x300)의 빈자리는 위쪽 가운데 한 줄뿐이라(나침반 바로 아래) 여러 줄로 쌓지 않았다.
	Ui = {
		DisplayOrder = 46, -- 임시값: ScreenGui.DisplayOrder (플레어 43·레이더 44 보다 위)
		RefreshSeconds = 0.1, -- 임시값 (초): 경고 판단·문구 갱신 간격(Heartbeat 누적기)
		Width = 270, -- 임시값 (px): 문구 줄 폭. HUD 겹침 점검(5개 화면 × 항공기·헬기 장면)을 모두 통과하는 가장 큰 값 부근(300 은 터치 667x375 에서 겹쳤다)
		Height = 22, -- 임시값 (px): 문구 줄 높이
		Margin = 0, -- 임시값 (px): 빈자리 탐색에서 다른 HUD 와의 여유(0 = 딱 붙어도 겹치지 않으면 된다)
		ScanStep = 2, -- 임시값 (px)
		Anchor = { 0.5, 0.17 }, -- 임시값: 빈자리 탐색의 선호 위치(화면 비율). 가운데 위쪽
		TextSize = 18, -- 임시값: 글자 최대 크기
		MinTextSize = 9, -- 임시값: 글자 최소 크기(경고 5개가 한꺼번에 켜져 줄이 가장 길 때 이 크기까지 줄어든다)
		Separator = " · ", -- 문구 사이 구분
		TextColor = { 255, 60, 60 }, -- 임시값: 빨간 문구
		StrokeColor = { 0, 0, 0 }, -- 임시값: 글자 테두리
		StrokeTransparency = 0.3, -- 임시값 (0~1)
		BackgroundColor = { 24, 26, 32 }, -- 임시값
		BackgroundTransparency = 0.45, -- 임시값 (0~1)
		CornerRadius = 6, -- 임시값 (px)
	},
}
