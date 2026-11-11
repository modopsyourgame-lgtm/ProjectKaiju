--!strict
-- [Config 섹션: Destruction] 9a단계 건물 파괴 런타임(manifest 기반 조각·지지 붕괴·30분 복구·잔해). 계약: docs/stages/stage-9a.md, 결정 D-218~D-229.
-- 사양: "괴수 접촉과 중화기(전차/미사일/함포/항공 무장) 피격 시 조각이 떨어져 나간다. 소총은 파괴하지 못한다. 아래 조각이 사라져 지지를 잃은 위층 조각은 무너진다. 파괴된 건물은 30분 뒤 원상 복구한다. 잔해는 일정 시간 뒤 제거한다."
-- 순수 규칙은 Logic/{BuildingManifest,Support,SpatialGrid,PieceSelect,RestorePlan,DebrisPlan}, 서버 창구는 DestructionService, 잔해 화면은 DebrisController·Ui/DebrisFx.
-- 길이 studs, 시간 초, 속도 studs/초, 각도 도(degree), 부피 studs³. 전부 임시값이다(플레이 테스트하며 조정). 수치가 아닌 불리언·이름 표도 사용자가 바꿀 수 있다.

return {
	----------------------------------------------------------------------
	-- 복구(Logic/RestorePlan). 건물마다 첫 파괴 시각 + RestoreSeconds 에 전체 원상 복구(추가 피해로 연장하지 않는다). 기지 구조물은 이 타이머가 아니라 BaseRebuilt 로 복구한다.
	----------------------------------------------------------------------
	RestoreSeconds = 1800, -- 고정값(사양): 파괴된 건물은 30분 뒤 원상 복구
	CheckInterval = 1, -- 임시값 (초): Heartbeat 누적기가 복구 시각을 확인하는 간격(낮은 빈도)

	----------------------------------------------------------------------
	-- manifest 검증(Logic/BuildingManifest.validate). 형식 = docs/MANIFEST_FORMAT.md
	----------------------------------------------------------------------
	Manifest = {
		Version = 1, -- 고정값: manifest 형식 버전(9b 도구가 같은 값을 출력한다)
		MaxPieces = 4000, -- 임시값 (개): 건물 하나의 조각 수 상한(넘으면 검증 실패)
		MaxNameLength = 64, -- 임시값 (글자): 건물·조각 이름 최대 길이
		BoundsTolerance = 0.5, -- 임시값 (studs): 조각 경계 상자가 manifest 전체 경계 밖으로 나가도 허용하는 여유
		VolumeTolerance = 1e-6, -- 임시값 (비율): 조각 Volume 이 자기 상자 부피를 이 비율까지 넘어도 허용(부동소수 오차)
		MaxErrors = 20, -- 임시값 (개): validate 가 모으는 오류 문구 상한
	},

	----------------------------------------------------------------------
	-- 플레이스홀더 박스 조각 격자 생성기(BuildingManifest.generateBox). 층마다 둘레 벽 구간 + 가운데 코어 1개. 3a 예상 파트 수(Config.Map.Budget.PieceWidth)와 같은 가정.
	----------------------------------------------------------------------
	Grid = {
		PieceWidth = 8, -- 임시값 (studs): 벽 구간 한 조각의 가로 폭(Config.Map.Budget.PieceWidth 와 같은 값이어야 한다 — 스펙이 검사)
		WallThickness = 4, -- 임시값 (studs): 벽 조각 두께. 건물 작은 변의 1/3 을 넘지 않게 생성기가 줄인다
		SupportSpread = 1, -- 임시값 (칸): 위층 벽 조각이 아래층 같은 구간 좌우 몇 칸까지 받쳐 주는가(0 = 바로 아래만). 1 이면 구멍 하나로는 위가 무너지지 않는다
		StructureFloorHeight = 12, -- 임시값 (studs): 기지 구조물의 층 높이 기준(층 수 = ceil(높이 / 이 값), 층 높이 = 높이 / 층 수)
	},

	----------------------------------------------------------------------
	-- 지연 분할(lazy fracture, D-219). 건물은 평소 3b 단일 프록시 파트이고 처음 피해를 받을 때 조각으로 바뀐다. 파트 수 예산이 이 값들의 근거다.
	----------------------------------------------------------------------
	Fracture = {
		MaxFracturedBuildings = 30, -- 임시값 (채): 동시에 분할된 일반 건물 수 상한. 넘으면 가장 오래된 것부터 즉시 복구(기지 구조물은 세지 않는다 — 기지 5곳으로 정해진 수)
		MaxLivePieces = 12000, -- 임시값 (개): 분할된 일반 건물의 조각 수 합계 상한(파트 수 예산, 3b Budget.MaxParts 20000 의 절반 남짓). 넘으면 가장 오래된 것부터 즉시 복구
		MaxMergedPartHeight = 128, -- 임시값 (studs): 맞닿은 플레이스홀더 조각 두 개를 파트 하나로 표현할 때의 높이 상한
		ImmediateMaxPieces = 150, -- 임시값 (개): 이 이하 조각 수의 건물은 한 번에(양보 없이) 만든다. 넘으면 시간 분할 작업 큐로 보낸다
		PiecesPerSlice = 100, -- 임시값 (개): 시간 분할 한 조각에서 만드는(또는 지우는) 조각 수 안전 상한
		SliceBudgetSeconds = 0.004, -- 임시값 (초): 한 번에 연속으로 일하는 시간(넘기면 task.wait 로 양보. 3b 맵 생성 0.008 보다 보수적 — 게임 중이라서)
		MaxQueuedJobs = 64, -- 임시값 (개): 분할·복구 작업 큐 상한(넘으면 새 요청은 논리 상태만 반영하고 조각 생성을 건너뛴다 — 다음 피해 때 다시 시도)
		PieceCanCollide = true, -- 임시값(불리언): 조각은 부딪힌다(캐릭터·차량이 막힌다)
		PieceCastShadow = false, -- 임시값(불리언): 조각 그림자(수가 많아서 끈다)
		ProxyHiddenTransparency = 1, -- 임시값 (0~1): 분할된 건물의 프록시 파트 투명도(충돌·질의·접촉도 함께 끈다)
	},

	----------------------------------------------------------------------
	-- 공간 색인(Logic/SpatialGrid). 건물·기지 구조물의 XZ 경계 상자를 격자 칸에 넣는다.
	----------------------------------------------------------------------
	Index = {
		CellSize = 128, -- 임시값 (studs): 격자 칸 한 변(도시 건물 최대 70·활주로 1200)
	},

	----------------------------------------------------------------------
	-- 피해 입력 (가) 괴수 근접(MonsterService.Attacked 부채꼴 안 조각)
	----------------------------------------------------------------------
	Melee = {
		RangePadding = 2, -- 임시값 (studs): 사거리에 더하는 여유(Config.Base.Melee.RangePadding 과 같은 뜻)
		MaxPiecesPerAttack = 24, -- 임시값 (개): 한 번의 공격이 떼어내는 조각 상한(가까운 순)
		MaxSitesPerAttack = 4, -- 임시값 (채): 한 번의 공격이 건드리는 건물 상한(가까운 순)
	},

	----------------------------------------------------------------------
	-- 피해 입력 (나) 괴수가 지나가며 닿는 건물. 비용 근거: 괴수는 최대 10 마리(Config.Faction)라 점검 주기 0.25초 × 괴수당 상자 1개(Model:GetBoundingBox)
	-- + 공간 색인 질의 1번 + 후보 건물 상한. 서 있으면(SkipIfStill) 점검을 건너뛴다. 최악 비용 = 초당 4 × 12 마리 × 12 채 × 조각 수 비교.
	----------------------------------------------------------------------
	Contact = {
		Enabled = true, -- 임시값(불리언): false 면 접촉 점검을 하지 않는다(근접·중화기만)
		TickInterval = 0.25, -- 임시값 (초): 접촉 점검 주기(낮은 빈도)
		MaxMonsters = 12, -- 임시값 (마리): 한 틱에 점검하는 괴수 상한(Config.Faction 괴수 상한 10 보다 크게)
		BoxPadding = 1, -- 임시값 (studs): 괴수 몸체 상자를 키우는 여유
		MaxSitesPerMonster = 12, -- 임시값 (채): 괴수 한 마리가 한 틱에 건드리는 건물 상한(가까운 순)
		MaxPiecesPerTick = 96, -- 임시값 (개): 한 틱에 접촉으로 떼어내는 조각 합계 상한(남는 것은 다음 틱)
		SkipIfStill = true, -- 임시값(불리언): 상자가 직전 점검과 거의 같고 상한에 걸리지 않았으면 건너뛴다
		StillMoveEpsilon = 0.5, -- 임시값 (studs): 거의 같다의 중심 이동·크기 변화 허용치
	},

	----------------------------------------------------------------------
	-- 피해 입력 (다) 중화기 폭발(ProjectileService.Exploded). 키 = Names.DamageKind 전부, true 인 종류만 조각을 떼어낸다.
	----------------------------------------------------------------------
	Blast = {
		Kinds = {
			Bullet = false, -- 고정값(사양): 소총은 파괴하지 못한다(Bullet 은 투사체가 아니라 폭발 신호도 없다. 방어 장치)
			Heavy = true, -- 고정값(사양): 중화기(전차·미사일·함포·항공 무장)
			Melee = false, -- 근접은 Exploded 로 오지 않는다
			Explosion = false, -- 8단계 방공 포탄(Kind Explosion)은 건물을 부수지 않는다(D-209)
			Environment = false, -- 환경 피해
		},
		MaxPiecesPerBlast = 160, -- 임시값 (개): 폭발 한 번이 떼어내는 일반 건물 조각 합계 상한(가까운 순)
		MaxSitesPerBlast = 6, -- 임시값 (채): 폭발 한 번이 건드리는 건물·구조물 합계 상한(가까운 순)
	},

	----------------------------------------------------------------------
	-- 기지 구조물 연동(D-224). HP 정본 = BaseService. 조각은 StructureDamaged 에서 남은 조각 부피 비율 ≈ HP 비율 이 되게 떼어내고 BaseRebuilt 에서 복원한다.
	----------------------------------------------------------------------
	Base = {
		HeavyDamageMultiplier = 1, -- 임시값 (배): 중화기 폭발의 구조물 HP 피해 = 무기 폭발 피해 × 거리 감쇠(Projectile.explosionFactor) × 이 값
		FallbackExplosionDamage = 1000, -- 임시값: Config.VehicleWeapons 에 없는 WeaponId 의 폭발 피해(구조물 HP 피해 계산용)
		FallbackFullRadiusRatio = 0.3, -- 임시값 (비율): Config.VehicleWeapons 에 없는 무기의 FullRadius = 폭발 반경 × 이 값
		FallbackEdgeRatio = 0.25, -- 임시값 (비율 0~1): 같은 경우의 EdgeRatio
		MaxRemovePerEvent = 96, -- 임시값 (개): StructureDamaged 한 번이 한 번에 떼어내는 조각 상한(넘으면 틱마다 이어서 처리)
	},

	----------------------------------------------------------------------
	-- 잔해 연출(서버 → 근처 클라이언트 이벤트, 클라이언트 로컬 파트). 서버는 물리 잔해를 만들지 않는다(서버 부하·복제 대역, D-222).
	----------------------------------------------------------------------
	Debris = {
		Seconds = 10, -- 임시값 (초): 클라이언트 로컬 잔해가 남는 시간(사양: 잔해는 일정 시간 뒤 제거). 끝의 FadeSeconds 동안 투명해진다
		FlushInterval = 0.1, -- 임시값 (초): 서버가 떼어낸 조각을 모아 이벤트로 보내는 간격
		MaxPiecesPerEvent = 24, -- 임시값 (개): 이벤트 하나에 담는 조각 상한(넘으면 고르게 솎는다)
		MaxEventsPerFlush = 6, -- 임시값 (개): 한 번 flush 에서 보내는 이벤트 수 상한(조각이 많은 것부터)
		MaxPendingPieces = 400, -- 임시값 (개): 아직 안 보낸 조각 대기열 상한(넘치면 새 조각 연출은 버린다 — 상태는 영향 없음)
		RecipientRadius = 700, -- 임시값 (studs): 이 반경 안 플레이어에게만 보낸다(StreamingEnabled 로 어차피 먼 건물은 안 보인다)
		MaxRecipientsPerEvent = 100, -- 임시값 (명): 이벤트 하나의 수신자 상한(서버 최대 인원)
		Client = {
			MaxLiveParts = 96, -- 임시값 (개): 클라이언트가 동시에 띄우는 잔해 파트 상한(Config.Platform 의 DebrisScale 을 곱한다)
			MaxPieceSize = 120, -- 임시값 (studs): 이벤트의 조각 한 변 상한(넘는 값은 형식 오류로 이벤트 전체 무시)
			Gravity = 150, -- 임시값 (studs/초²): 잔해 낙하 중력(해석적 계산 — 물리 엔진을 쓰지 않는다)
			ImpulseSpeed = 18, -- 임시값 (studs/초): 충격 방향으로 밀려나는 기준 초기 속도(조각마다 SpeedScaleMin~SpeedScaleMax 배)
			SpeedScaleMin = 0.5, -- 임시값 (배): 조각마다 ImpulseSpeed 에 곱하는 속도 배율의 하한(0 이상, SpeedScaleMax 이하)
			SpeedScaleMax = 1.5, -- 임시값 (배): 속도 배율의 상한
			UpSpeed = 10, -- 임시값 (studs/초): 초기 위쪽 속도
			SpreadSpeed = 6, -- 임시값 (studs/초): 조각마다 무작위로 더하는 수평 속도 크기
			SpinDegPerSecond = 240, -- 임시값 (도/초): 낙하 중 회전 속도 크기(착지하면 멈춘다)
			FadeSeconds = 1, -- 임시값 (초): 사라지기 전 투명해지는 시간
			WaitForChildTimeout = 10, -- 임시값 (초): Workspace 폴더 대기 한도
		},
	},
}
