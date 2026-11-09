--!strict
-- [Config 섹션: Data] 데이터 저장(DataStore + 세션 잠금 + 저장 재시도) 수치. 모든 값은 임시값이며 플레이 테스트하며 조정한다.
-- 규칙 로직은 Logic/DataSession · SaveScheduler · ProfileSchema, Roblox 연결부는 DataService (docs/stages/stage-2a.md).
-- 관계(tests/unit/data/stage2a_consistency.spec 가 검사):
--   LockTimeout > 2 × AutoSaveInterval(잠금 갱신이 한 번 늦어도 정상 서버의 잠금을 빼앗지 않는다)
--   BindToCloseBudget < 30(공식 문서: 서버는 BindToClose 함수를 30초까지만 기다린다)
--   MaxProfileBytes < MaxValueBytes, 저장소 이름·키 길이 ≤ 50

return {
	-- 저장소 이름·키. Studio 에서는 StoreName .. StudioStoreSuffix 를 써서 운영 데이터와 분리한다(D-033).
	StoreName = "PlayerData", -- 임시값(문자열): 바꾸면 기존 저장 데이터가 보이지 않는다 — 출시 후에는 바꾸지 않는다
	StudioStoreSuffix = "_Studio", -- 임시값(문자열)
	KeyPrefix = "User_", -- 임시값(문자열): 키 = KeyPrefix .. UserId (공식 문서: 변하지 않는 식별자를 키로)
	ProbeKey = "__StudioProbe", -- 임시값(문자열): Studio 에서 DataStore API 접근 가능 여부를 확인하는 읽기 전용 키

	-- Roblox 한도(공식 문서 error-codes-and-limits)
	MaxKeyLength = 50, -- 고정값(Roblox 한도): 키·저장소 이름 글자 수
	MaxValueBytes = 4194304, -- 고정값(Roblox 한도): 값 하나의 직렬화 크기(4MB)
	MaxKickMessageBytes = 500, -- 고정값(Roblox 한도): Player:Kick 메시지는 500바이트(글자 수 아님)까지, 넘으면 기본 문구가 나온다

	-- 저장 주기·합치기
	AutoSaveInterval = 60, -- 임시값 (초): 주기 저장(잠금 갱신 겸용). 변경이 없어도 이 간격마다 잠금을 갱신한다
	SchedulerTick = 1, -- 임시값 (초): 저장 스케줄러가 Heartbeat 에서 플레이어들을 점검하는 간격
	MinWriteInterval = 6, -- 임시값 (초): 같은 키 연속 쓰기 최소 간격(보수값. 공식 문서는 키당 쓰기 처리량 4MB/분 한도만 명시 — D-030)
	PriorityCoalesceDelay = 1.5, -- 임시값 (초): 우선 저장 요청 후 이 시간 동안 들어오는 요청을 한 번의 쓰기로 합친다

	-- 세션 잠금(epoch 초 기준)
	LockTimeout = 150, -- 임시값 (초): 잠금 갱신이 이보다 오래 없으면 오래된 잠금으로 보고 탈취한다
	LockRetryInterval = 3, -- 임시값 (초): 다른 서버의 신선한 잠금을 만났을 때 다시 시도하는 간격
	LoadMaxWait = 45, -- 임시값 (초): 불러오기 전체 대기 한도(잠금 대기 포함). 넘으면 불러오기 실패 → Kick

	-- 재시도(일시 오류 / 스로틀)
	MaxRetries = 5, -- 임시값 (회): 첫 시도를 제외한 재시도 횟수
	RetryBaseDelay = 1, -- 임시값 (초): 일시 오류 재시도 첫 대기(이후 2배씩)
	RetryMaxDelay = 16, -- 임시값 (초): 일시 오류 재시도 대기 상한
	RetryJitter = 0.25, -- 임시값 (비율): 대기 시간에 ±(비율) 무작위를 곱해 서버들이 동시에 몰리지 않게 한다
	ThrottleBaseDelay = 7, -- 임시값 (초): 스로틀(요청 한도) 오류 후 첫 대기(이후 2배씩)
	ThrottleMaxDelay = 30, -- 임시값 (초): 스로틀 오류 재시도 대기 상한

	-- 저장소 동시 요청 제한: 공식 문서상 Set/Get 큐는 각각 30개까지이고 가득 차면 요청이 버려진다(오류 301~306). 100명이 동시에
	-- 접속·종료 저장을 해도 큐를 넘기지 않게 DataService 가 어댑터 호출을 이 개수까지만 동시에 보낸다(나머지는 대기).
	MaxConcurrentRequests = 20, -- 임시값 (개): 30 보다 작게

	-- 해제·종료
	BusyPollInterval = 0.25, -- 임시값 (초): 진행 중인 저장이 끝나길 기다릴 때 확인 간격
	ReleaseBusyWait = 15, -- 임시값 (초): 해제 저장이 진행 중인 저장의 쓰기 호출 하나가 끝나길 기다리는 최대 시간(저장은 해제 요청 때 재시도를 멈춘다)
	BindToCloseBudget = 25, -- 임시값 (초): 서버 종료 시 일괄 해제 저장에 쓰는 시간(공식 한도 30초보다 작게)

	-- 클라이언트 동기화
	ClientSyncInterval = 0.5, -- 임시값 (초): 프로필 변경을 본인 클라이언트에 보내는 합치기 간격

	-- 크기·보존 한도
	MaxProfileBytes = 3000000, -- 임시값 (바이트): 프로필 직렬화 추정 크기 상한(4MB 한도보다 작게). 넘으면 저장을 거부하고 오류 로그
	MaxRecoveredEntries = 10, -- 임시값 (개): 손상돼서 대체한 값의 원본을 Profile.Recovered 에 보존하는 최대 항목 수
	MaxRecoveredBytes = 2048, -- 임시값 (바이트): 보존하는 원본 하나의 최대 직렬화 크기(넘으면 앞부분 문자열만)

	-- Studio 전용
	StudioMemoryFallback = true, -- 임시값(불리언): Studio 에서 DataStore API 접근이 막혀 있으면 메모리 저장소로 대체(라이브에서는 절대 대체하지 않는다)
}
