--!strict
-- [Config 섹션: Clan] 클랜(진영별 슬롯 · 서버 간 공유 저장 · 무전 하위 채널 데이터) 수치. 모든 값은 임시값이며 플레이 테스트하며 조정한다.
-- 규칙 로직은 Logic/ClanName · ClanRules · ClanOps · ClanSync, Roblox 연결부는 ClanService (docs/stages/stage-2b.md).
-- 관계(tests/unit/clan/stage2b_consistency.spec 가 검사):
--   MessagingTopic 길이 1~80 / RecordKeyPrefix + GUID(36자) ≤ MaxKeyLength / NameKeyPrefix + 가장 긴 진영 이름 + "_" + NameHashLength ≤ MaxKeyLength
--   ClanSync 메시지 페이로드 추정 크기 ≤ MaxMessageBytes(1kB) / PublishMaxPerMinute ≤ 600(공식: 서버당 발행 분당 600 + 240 × 접속자)
--   ClaimGrace > OpDeadline(진행 중인 생성이 낡은 선점으로 오해받아 가로채이지 않게) / MessageRetryDelay > GetAsync 캐시(4초, 고정)
--   RefreshInterval ≥ MessageRefreshDelay / 최대 클랜 레코드 추정 크기 ≤ MaxRecordBytes ≤ Data.MaxValueBytes
--   RadioFactions 의 키는 모두 Names.Faction 이고 Monster 는 없다(사양: 민간인·군대 클랜만 무전 하위 채널)

return {
	-- 저장소. Studio 에서는 StoreName .. StudioStoreSuffix 를 써서 운영 데이터와 분리한다(2a Config.Data 와 같은 규약, D-033).
	StoreName = "ClanData", -- 임시값(문자열): 바꾸면 기존 클랜이 보이지 않는다 — 출시 후에는 바꾸지 않는다
	StudioStoreSuffix = "_Studio", -- 임시값(문자열)
	RecordKeyPrefix = "Clan_", -- 임시값(문자열): 클랜 ID = RecordKeyPrefix .. GUID(중괄호 없는 36자). 클랜 레코드의 DataStore 키가 곧 클랜 ID 다
	NameKeyPrefix = "Name_", -- 임시값(문자열): 이름 선점 키 = NameKeyPrefix .. 진영 .. "_" .. 이름해시(고정 길이, 한글 3바이트로 50자 한도를 넘지 않게)
	MaxKeyLength = 50, -- 고정값(Roblox 한도): DataStore 키 길이
	GuidLength = 36, -- 고정값(HttpService:GenerateGUID(false) 결과 길이)
	NameHashLength = 16, -- 임시값 (16진 글자 수): 이름 해시 길이(64비트). 충돌은 레코드의 NameKey 비교로 감지한다

	-- 이름 규칙(Logic/ClanName). 길이는 utf8 글자 수이고 앞뒤 공백 제거·연속 공백 1개로 만든 뒤 잰다.
	-- 허용 문자 = 한글 음절(U+AC00~U+D7A3)·영문·숫자·공백·'-'·'_' (제어·보이지 않는·양방향 제어 문자는 거부). 문자 집합 자체는 규칙이라 ClanName 에 있다.
	Name = {
		MinLength = 2, -- 임시값 (글자)
		MaxLength = 12, -- 임시값 (글자)
	},
	ChannelName = { -- 무전 하위 채널 이름(같은 파이프라인: 검증 + 필터)
		MinLength = 1, -- 임시값 (글자)
		MaxLength = 12, -- 임시값 (글자)
	},
	MaxInputBytes = 64, -- 임시값 (바이트): 클라이언트가 보낸 이름 문자열의 최대 길이(파싱 전 거절. 한글 12자 = 36바이트 + 여유)

	-- 인원·채널 한도
	MaxMembers = 50, -- 임시값 (명): 클랜 하나의 최대 멤버(레코드 크기 상한과 UpdateAsync 경쟁 비용)
	MaxChannels = 8, -- 임시값 (개): 클랜 하나의 무전 하위 채널 최대 개수
	MaxListedClans = 20, -- 임시값 (개): 클라이언트에 보내는 '이 서버의 클랜 목록' 진영별 최대 개수
	MaxRecordBytes = 100000, -- 임시값 (바이트): 최악의 클랜 레코드 추정 크기 한도(관계 검사용 — 4MB 한도보다 훨씬 작게)
	RadioFactions = { -- 사양: 민간인·군대 클랜만 무전 하위 채널을 만들 수 있다(진영 이름 → true)
		Civilian = true,
		Military = true,
	} :: { [string]: boolean },
	ChannelManageOwnerOnly = true, -- 임시값(불리언): 채널 생성·삭제는 클랜장만(D-009 는 11단계에서 확정 유지). false 면 멤버 누구나
	ChannelIdPrefix = "Ch", -- 임시값(문자열): 채널 ID = ChannelIdPrefix .. 증가 카운터(NextChannelSeq). 레코드 안에서만 유일하다

	-- 서버 간 동기화(정확성은 TTL 재조회가 보장하고 MessagingService 는 가속용이다, D-047)
	RefreshInterval = 30, -- 임시값 (초): 캐시된 클랜을 다시 읽는 간격(= 탈퇴·삭제가 다른 서버에 반영되는 최악 시간)
	TickInterval = 1, -- 임시값 (초): Heartbeat 한 곳에서 재조회·발행·복제를 점검하는 간격
	MaxRefreshPerTick = 4, -- 임시값 (개): 한 점검에서 시작하는 재조회 최대 개수(저장소 요청 폭주 방지)
	MessagingTopic = "ClanSync", -- 임시값(문자열): 단일 토픽(공식: 이름 1~80자)
	MessageRefreshDelay = 1.5, -- 임시값 (초): 메시지를 받은 뒤 재조회까지 기다리는 합치기 시간(같은 클랜의 연속 메시지를 한 번으로)
	MessageRetryDelay = 5, -- 임시값 (초): 메시지가 알린 Rev 보다 낮은 값을 읽었을 때(GetAsync 4초 캐시) 다시 읽는 간격(4초보다 길게)
	PublishMinInterval = 1, -- 임시값 (초): 같은 클랜의 발행을 합치는 최소 간격(최신 Rev 하나만 보낸다)
	PublishMaxPerMinute = 60, -- 임시값 (개): 이 서버가 분당 발행하는 최대 메시지(공식 한도 600 + 240 × 접속자보다 훨씬 작게)
	MaxMessageBytes = 1024, -- 고정값(Roblox 한도): MessagingService 메시지 1kB
	TopicMaxLength = 80, -- 고정값(Roblox 한도): MessagingService 토픽 이름 최대 길이
	DataStoreReadCacheSeconds = 4, -- 고정값(Roblox): GetAsync 의 서버 로컬 캐시 시간(문서: 처음 읽고 4초간)
	ClientSyncInterval = 0.5, -- 임시값 (초): 본인 클라이언트에 상태를 보내는 합치기 간격(2a Config.Data.ClientSyncInterval 과 같은 규약)

	-- 만들기·남용 방지
	ClaimGrace = 60, -- 임시값 (초): 이름 선점 뒤 이 시간 안에 레코드가 없으면 낡은 선점으로 보고 인계한다(OpDeadline 보다 길게)
	OpDeadline = 25, -- 임시값 (초): 클랜 작업(만들기·가입·탈퇴·삭제·채널) 하나의 전체 시간 한도(재시도 포함). 넘으면 StoreError
	OpMaxRetries = 3, -- 임시값 (회): 저장소 일시 오류 재시도(첫 시도 제외). 대기·백오프는 Config.Data 의 Retry* 값을 쓴다
	CreateCooldown = 30, -- 임시값 (초): 같은 플레이어의 클랜 만들기 최소 간격(서버 메모리. 실패한 시도도 센다)
	StoreOpBurst = 4, -- 임시값 (개): 플레이어별 저장소 작업(가입·탈퇴·삭제·채널) 토큰 버킷 크기. 메모리 사전 점검에서 거절되는 요청은 쓰지 않는다(D-048 DataStore 요청 예산 보호)
	StoreOpRefill = 3, -- 임시값 (초): 토큰 1개가 다시 차는 시간(지속 한도 ≈ 분당 20회 작업). 비면 Cooldown
	FilterTimeout = 5, -- 임시값 (초): TextService 필터 호출 시간 한도(넘으면 거절 — fail closed)
}
