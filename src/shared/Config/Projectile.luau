--!strict
-- [Config 섹션: Projectile] 6b단계 투사체 시스템(서버 권위)·차량 무기 서비스·클라이언트 표시의 공통 수치. 계약: docs/stages/stage-6b.md §4, 결정 D-142~D-155.
-- 무기별 수치는 Config.VehicleWeapons. 순수 규칙은 Logic/{Projectile,VehicleWeapon,VehicleWeaponHudState}. 서버 창구는 ProjectileService·VehicleWeaponService.
-- 길이 studs, 시간 초, 속도 studs/초, 각도 도(degree). 전부 임시값이다(플레이 테스트하며 조정). 수치가 아닌 불리언·이름 표도 사용자가 바꿀 수 있다.

return {
	----------------------------------------------------------------------
	-- 서버 상한(ProjectileService.spawn 이 요청을 이 안으로 거른다 — 6c 항공 무장·7 함포·8 방공이 그대로 재사용)
	----------------------------------------------------------------------
	Limits = {
		MaxTotal = 120, -- 임시값 (발): 서버 전체에서 동시에 날아다니는 투사체 상한(넘으면 spawn 이 "TotalCap")
		MaxPerOwner = 16, -- 임시값 (발): 발사자(플레이어·없으면 진영 키)마다 동시에 날아다니는 투사체 상한("OwnerCap"). 6c 전투기(기관포 약 10발 + 미사일 3발 동시)를 위해 12 에서 올렸다
		MaxSpeed = 600, -- 임시값 (studs/초): 속도 크기 상한(그 이상은 "Invalid")
		MaxGravity = 200, -- 임시값 (studs/초²)
		MaxLifetime = 20, -- 임시값 (초)
		MaxRange = 5200, -- 임시값 (studs)
		MaxExplosionRadius = 60, -- 임시값 (studs)
		MaxExplosionDamage = 10000, -- 임시값: Config.Combat.MaxDamagePerRequest 이하여야 한다(tests 가 검사)
		MaxCoordinate = 100000, -- 임시값 (studs): 원점·속도 성분 절댓값 상한(비정상 좌표 거름)
	},

	----------------------------------------------------------------------
	-- 서버 시뮬레이션(Heartbeat 한 곳). 투사체마다 이전 위치 → 새 위치 선분을 workspace:Raycast 한다.
	----------------------------------------------------------------------
	Step = {
		MaxStepSeconds = 0.1, -- 임시값 (초): 한 번에 나아가는 시간 상한(프레임이 길게 튀어도 선분이 너무 길어지지 않게. 넘는 시간은 버린다)
		MaxProjectilesPerStep = 120, -- 임시값 (발): Heartbeat 한 번에 처리하는 투사체 수 상한(나머지는 다음 프레임. MaxTotal 이하여야 한다)
		MaxExplosionsPerStep = 16, -- 임시값 (번): Heartbeat 한 번에 처리하는 폭발 수 상한(나머지는 다음 프레임에 터진다)
	},
	Collision = {
		MaxPassThrough = 4, -- 임시값 (회): 한 선분에서 "데미지 불가 대상(같은 진영·같은 클랜·죽은 대상·발사자 차량 탑승자 등)"을 통과해 다시 쏘는 최대 횟수
		IgnoreWater = true, -- 임시값(불리언): true 면 Terrain 물을 통과한다(4단계 Config.Combat.IgnoreWater 와 같은 뜻)
	},

	----------------------------------------------------------------------
	-- 폭발(서버 공간 질의 한 번 + 대상 중복 제거). 거리 감쇠는 Logic/Projectile.explosionFactor.
	----------------------------------------------------------------------
	Explosion = {
		MaxParts = 300, -- 임시값 (개): workspace:GetPartBoundsInRadius 의 OverlapParams.MaxParts(폭발 한 번의 질의 비용 상한)
		MaxTargets = 40, -- 임시값 (명): 폭발 한 번이 피해를 주는 대상(캐릭터·차량) 상한(가까운 순)
		MinDamage = 1, -- 임시값 (피해량): 감쇠 뒤 이 값 미만이면 그 대상은 건너뛴다
		ExcludeSeated = true, -- 임시값(불리언): 차량 좌석에 앉은 캐릭터는 직접 맞지 않는다(차량이 대신 맞고 탑승자는 파괴 때 VehicleService 가 처리 — 6a D-134 와 같은 규칙)
	},

	----------------------------------------------------------------------
	-- 클라이언트 표시용 전송(서버 → 클라이언트 이벤트만)
	----------------------------------------------------------------------
	Fx = {
		GuidanceUpdateInterval = 0.15, -- 임시값 (초): 추적 미사일 위치·속도 표시 갱신
		Radius = 500, -- 임시값 (studs): Projectile.Spawned 를 받는 반경. 투사체 궤적을 PathSamples 점으로 나눠 그 점들 중 하나라도 이 안에 있는 플레이어가 받는다
		PathSamples = 8, -- 임시값 (개): 궤적 표본 점 수(Logic/Projectile.fxRecipients)
		EndRadius = 500, -- 임시값 (studs): Projectile.Ended 를 폭발 지점 주변에서 추가로 받는 반경(Spawned 를 받은 사람과 발사자 본인은 항상 받는다)
	},

	----------------------------------------------------------------------
	-- 차량 무기 서비스(VehicleWeaponService)
	----------------------------------------------------------------------
	Vehicle = {
		TickInterval = 0.1, -- 임시값 (초): 재장전 완료 감지·상태 스냅샷 전송을 도는 Heartbeat 간격
		StateSendInterval = 0.1, -- 임시값 (초): 같은 운전자에게 무기 상태 스냅샷을 보내는 최소 간격(변경을 모은다)
		AutoReloadWhenEmpty = true, -- 임시값(불리언): 탄창이 비면 서버가 곧바로 재장전을 시작한다(4단계 Config.Combat.Loadout.AutoReloadWhenEmpty 와 같은 뜻)
		DriverOnly = true, -- 임시값(불리언): true 면 운전석 탑승자만 차량 무기를 쏜다. 승객 사격은 하지 않는다(사용자가 바꿀 수 있음, D-146)
		AimSendIntervalMin = 0.05, -- 임시값 (초): 서버가 같은 운전자의 Vehicle.Aim 을 받아들이는 최소 간격(그보다 잦은 것은 버린다)
		TurretAttrEpsilon = 0.5, -- 임시값 (도): 포탑 각도 Attribute 를 다시 쓰는 최소 변화량(복제 부담 줄이기)
		MaxFireSeqGap = 100000, -- 임시값: 클라이언트 발사 번호(seq)가 직전보다 이만큼 이상 뛰면 비정상으로 거절한다
		SuspicionLogInterval = 10, -- 임시값 (초): 같은 플레이어·같은 거절 사유의 경고 로그 최소 간격(카운터는 매번 센다)
	},

	----------------------------------------------------------------------
	-- 클라이언트(VehicleWeaponController·ProjectileController·ProjectileFx). 서버는 이 값을 신뢰하지 않는다.
	----------------------------------------------------------------------
	Client = {
		BombPredictionInterval = 0.12, -- 임시값 (초): 예상 착탄점의 지형 검사 간격
		BombPredictionStep = 0.24, -- 임시값 (초): 곡선을 검사하는 선분의 시간 간격
		AimMaxDistance = 1000, -- 임시값 (studs): 화면 가운데 레이로 목표 지점을 찾는 최대 거리(맞는 것이 없으면 이 거리의 점을 조준)
		AimSendInterval = 0.1, -- 임시값 (초): 운전자가 포탑 조준 방향(Vehicle.Aim)을 보내는 간격(Vehicle.Aim 호출 제한보다 길게)
		TurretTurnRate = 120, -- 임시값 (도/초): 포탑 파트가 목표 각도로 도는 시각 속도(Attribute 는 계단식이라 부드럽게 따라간다)
		StateRetrySeconds = 2, -- 임시값 (초): 무기 상태 조회 실패(서버 미준비) 뒤 재시도 간격(서버 호출 제한 1/초보다 길게)
		WaitForChildTimeout = 10, -- 임시값 (초): PlayerGui·포탑 파트 등 WaitForChild 대기 한도
		FireTolerance = 0, -- 임시값 (비율 0~1): 클라이언트 예측의 발사 간격 허용 오차(서버의 Config.Combat.FireIntervalTolerance 보다 엄격하게 0 — 예측이 서버보다 먼저 쏘지 않게)
		MaxLiveProjectiles = 64, -- 임시값 (개): 클라이언트가 동시에 표시하는 투사체 상한(넘으면 가장 오래된 것부터 지운다)
		EndGraceSeconds = 1, -- 임시값 (초): Ended 를 못 받아도 수명 + 이 시간이 지나면 투사체 표시를 지운다
		MaxLiveExplosions = 24, -- 임시값 (개): 동시 폭발 표시 상한
		ExplosionLifetime = 0.5, -- 임시값 (초): 폭발 구가 커지며 사라지는 시간
		ExplosionStartScale = 0.2, -- 임시값 (비율): 폭발 구의 시작 크기(= 폭발 반경 × 이 값). 끝은 1.0
		ExplosionColor = { 255, 190, 90 }, -- 임시값
		ExplosionTransparency = 0.35, -- 임시값 (0~1): 시작 투명도(끝에서 1.0 으로)
		FlashSize = 2, -- 임시값 (studs): 포구 섬광(발사 순간) 크기
		FlashLifetime = 0.08, -- 임시값 (초)
		FlashColor = { 255, 220, 120 }, -- 임시값
		RecoilEnabled = false, -- 임시값(불리언): 차량·거치 무기 카메라 반동은 기본으로 끈다
		RecoilPitch = 1.5, -- 임시값 (도)
		RecoilRecoverPerSecond = 6, -- 임시값 (도/초)
	},

	----------------------------------------------------------------------
	-- 탄 모양(D-382, 클라이언트 표시 전용). 계획은 Logic/ProjectileLook, 파트·풀은 Ui/ProjectileFx. 서버의 명중·피해 판정과 무관하다.
	-- 무기 → 탄 종류 연결은 Data/VehicleWeapons.Info[무기].Ammo, 구경(mm)은 Config.VehicleWeapons[무기].Caliber. 길이 studs, 비율은 몸통 지름 기준. 색은 { r, g, b }.
	-- 기본 파트(원통·쐐기·얇은 판)만 쓰고 이 표에 없는 모양은 만들지 않는다. 어뢰는 게임에 아직 없어 정의하지 않았다.
	----------------------------------------------------------------------
	-- 연기 공통(D-383, 클라이언트 표시 전용). 연기가 있는 탄 종류는 Look.Ammo[종류].Smoke 에 정의한다(미사일 GuidedMissile 2.5초·로켓 Rocket 1.2초, 총탄·포탄은 연기 없음).
	Smoke = {
		Enabled = true, -- 임시값(불리언): 끄면 연기 장치를 켜지 않는다
		MaxActive = 24, -- 임시값 (개): 동시에 연기를 내거나 흔적이 남아 있는 탄 수 상한(품질 프리셋 EffectCapScale 을 곱한다. 넘으면 가장 오래된 흔적부터 정리하고, 정리할 흔적이 없으면 새 탄은 연기 없이 난다)
		LodDistance = 900, -- 임시값 (studs): 카메라에서 이보다 멀면 연기를 끈다(거리별 생략)
		ParticleMinScale = 0.75, -- 임시값 (비율): 품질 프리셋 EffectCapScale 이 이 값 미만이면 입자는 끄고 Trail 만 쓴다(모바일 저사양)
	},

	Look = {
		StudsPerMm = 0.0036, -- 임시값 (studs/mm): 1 stud 를 약 280 mm 로 본다(구경 120 mm 전차포탄 = 지름 약 0.43 studs)
		MinDiameter = 0.3, -- 임시값 (studs): 화면에서 보이도록 하는 몸통 지름 최소값
		MinLength = 1.8, -- 임시값 (studs): 화면에서 보이도록 하는 전체 길이 최소값(짧으면 지름을 키운다)
		PoolMax = 24, -- 임시값 (개): 무기마다 반납받아 재사용하는 탄 모양 최대 수(넘는 것은 지운다)
		Others = { -- 차량 무기가 아닌 투사체의 탄 종류(무기 ID → { Ammo, Caliber(mm) })
			AntiAir_Shell_T1 = { Ammo = "Tracer_Cannon", Caliber = 40 }, -- 임시값: 방공포탄(Config.AntiAir.Weapon.Id)은 기관포급(20~40mm) 예광으로 그린다
			Wpn_Rocket_T1 = { Ammo = "Rocket", Caliber = 90 }, -- 임시값(D-399): 군인 로켓 발사기는 무유도 로켓 모양과 연기 꼬리(Ammo.Rocket)를 쓴다
		},
		Ammo = {
			Tracer_Rifle = { Kind = "Tracer", Length = 3, Diameter = 0.12, Color = { 255, 190, 70 }, Transparency = 0 }, -- 임시값: 소총·기관총, 가늘고 짧은 주황빛 노랑 예광
			Tracer_Cannon = { Kind = "Tracer", Length = 6, Diameter = 0.3, Color = { 255, 130, 30 }, Transparency = 0 }, -- 임시값: 기관포(20~40mm), 더 굵고 긴 주황 예광
			Shell = {
				Kind = "Shell", -- 전차·함포 포탄: 짙은 회색 원통 + 쐐기 코, 꼬리에 약한 주황 빛
				LengthRatio = 4.2, -- 임시값: 몸통 길이 / 지름
				NoseRatio = 1.2, -- 임시값: 코 길이 / 지름
				BodyColor = { 70, 72, 76 }, -- 임시값
				NoseColor = { 82, 84, 88 }, -- 임시값
				Glow = { Color = { 255, 150, 60 }, LengthRatio = 0.9, DiameterRatio = 0.8, Transparency = 0.55 }, -- 임시값: 꼬리의 약한 주황 빛
			},
			GuidedMissile = {
				Kind = "Missile", -- 유도 미사일: 흰 원통 몸체 + 쐐기 코 + 십자 날개 + 꼬리 노즐 주황 불꽃
				LengthRatio = 9, -- 임시값
				NoseRatio = 1.6, -- 임시값
				BodyColor = { 238, 238, 236 }, -- 임시값
				NoseColor = { 205, 207, 210 }, -- 임시값
				FinColor = { 225, 225, 225 }, -- 임시값
				FinSpanRatio = 2.4, -- 임시값: 십자 날개 전체 폭 / 지름
				FinChordRatio = 1.8, -- 임시값: 날개 앞뒤 길이 / 지름
				FinThickRatio = 0.08, -- 임시값
				Flame = { Color = { 255, 140, 40 }, LengthRatio = 2, DiameterRatio = 0.6, Transparency = 0.15 }, -- 임시값
				Smoke = { -- 임시값: 흰회색 연기 꼬리(Trail + 약한 입자). Seconds = 서서히 사라지는 시간
					Seconds = 2.5, -- 임시값
					WidthRatio = 0.9, -- 임시값: 처음 폭 / 지름
					EndWidthRatio = 3, -- 임시값: 끝 폭 / 지름
					Color = { 222, 222, 226 }, -- 임시값
					StartTransparency = 0.35, -- 임시값
					Particle = { Rate = 18, SizeRatio = 1.6, Lifetime = 1.4, Transparency = 0.65 }, -- 임시값
				},
			},
			Rocket = {
				Kind = "Missile", -- 무유도 로켓: 올리브색 원통 + 쐐기 코 + 작은 날개 + 꼬리 불꽃
				LengthRatio = 7, -- 임시값
				NoseRatio = 1.2, -- 임시값
				BodyColor = { 110, 120, 62 }, -- 임시값
				NoseColor = { 92, 102, 52 }, -- 임시값
				FinColor = { 80, 90, 46 }, -- 임시값
				FinSpanRatio = 1.6, -- 임시값
				FinChordRatio = 1.2, -- 임시값
				FinThickRatio = 0.1, -- 임시값
				Flame = { Color = { 255, 150, 50 }, LengthRatio = 1.4, DiameterRatio = 0.55, Transparency = 0.2 }, -- 임시값
				Smoke = { -- 임시값: 로켓은 미사일보다 짧은 연기
					Seconds = 1.2, -- 임시값
					WidthRatio = 0.8, -- 임시값
					EndWidthRatio = 2.2, -- 임시값
					Color = { 208, 208, 204 }, -- 임시값
					StartTransparency = 0.45, -- 임시값
					Particle = { Rate = 8, SizeRatio = 1.3, Lifetime = 0.8, Transparency = 0.72 }, -- 임시값
				},
			},
			Bomb = {
				Kind = "Bomb", -- 폭탄: 올리브/짙은 녹색 통 + 짧은 코 + 가는 꼬리통 + 십자 꼬리 날개
				LengthRatio = 3.2, -- 임시값
				NoseRatio = 0.6, -- 임시값
				TailLengthRatio = 1, -- 임시값
				TailDiameterRatio = 0.55, -- 임시값
				BodyColor = { 62, 78, 48 }, -- 임시값
				NoseColor = { 54, 68, 42 }, -- 임시값
				FinColor = { 50, 62, 40 }, -- 임시값
				FinSpanRatio = 1.5, -- 임시값
				FinChordRatio = 0.9, -- 임시값
				FinThickRatio = 0.06, -- 임시값
			},
		},
	},

	----------------------------------------------------------------------
	-- 밸런스 목표(heavy_balance.spec 가 계산). 5a 의 Config.Monster.BalanceTarget(소총 인간 Humans 명)은 그대로 통과해야 하고, 아래는 "중화기 차량은 더 적은 대수로 잡는다"를 못 박는다.
	----------------------------------------------------------------------
	BalanceTarget = {
		Units = 10, -- 임시값 (대): 차량 이 수만큼이 계속 쏘면 가장 단단한 상태의 괴수 6종도 Config.Monster.BalanceTarget.MaxSeconds 안에 잡혀야 한다(소총 Humans 명보다 적다)
		FewUnits = 3, -- 임시값 (대): 이 수만으로는 가장 약한 상태의 괴수도 Config.Monster.BalanceTarget.MinSeconds 안에 못 잡아야 한다
		Faction = "Military", -- 사격하는 진영(Config.Combat.VersusMultiplier 행)
		HitRatio = { -- 무기 ID → 겨눈 탄 중 맞는 비율(괴수는 크므로 소총 BalanceTarget.HitRatio 0.4 보다 높게)
			VWpn_MachineGun_T1 = 0.45, -- 임시값
			VWpn_Artillery_T1 = 0.55, -- 임시값
			VWpn_Bomb_T1 = 0.55, -- 임시값
			VWpn_TankCannon_T1 = 0.7, -- 임시값
			VWpn_Missile_T1 = 0.6, -- 임시값
			VWpn_AutoCannon_T1 = 0.5, -- 임시값 (6c: 빠른 직진 연발이라 겨눈 탄 중 절반)
			VWpn_AirMissile_T1 = 0.6, -- 임시값
			VWpn_AirToAir_T1 = 0.5, -- 임시값 (D-400: 공중 표적용이라 지상 괴수에게는 겨눈 탄 중 절반)
			VWpn_SurfaceToAir_T1 = 0.5, -- 임시값 (D-401: 공중 표적용이라 지상 괴수에게는 겨눈 탄 중 절반)
			VWpn_RocketPod_T1 = 0.5, -- 임시값
			VWpn_ChainGun_T1 = 0.45, -- 임시값
			VWpn_NavalGun_T1 = 0.5, -- 임시값 (7a: 중력 있는 연발 함포라 겨눈 탄 중 절반)
			VWpn_HeavyNavalGun_T1 = 0.65, -- 임시값 (7a: 큰 폭발 반경의 느린 주포)
			VWpn_ShipMissile_T1 = 0.6, -- 임시값
		},
	},
}
