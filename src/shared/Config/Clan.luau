--!strict
-- 서버 메모리의 진영별 클랜과 무전 채널 설정.

return {
	SubchannelsEnabled = false, -- 고정값(사양 변경): 클랜 단일 채팅과 위치 공유만 사용
	RecordKeyPrefix = "Clan_", -- 임시값(문자열): 클랜 ID = RecordKeyPrefix .. GUID(중괄호 없는 36자). 서버 안에서 클랜을 식별한다
	MaxKeyLength = 50, -- 임시값 (바이트): 클랜 ID 입력 길이 상한
	GuidLength = 36, -- 고정값(HttpService:GenerateGUID(false) 결과 길이)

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
	MaxMembers = 50, -- 임시값 (명): 클랜 하나의 최대 멤버
	MaxChannels = 8, -- 임시값 (개): 클랜 하나의 무전 하위 채널 최대 개수
	MaxListedClans = 20, -- 임시값 (개): 클라이언트에 보내는 '이 서버의 클랜 목록' 진영별 최대 개수
	RadioFactions = { -- 사양: 민간인·군대 클랜만 무전 하위 채널을 만들 수 있다(진영 이름 → true)
		Civilian = true,
		Military = true,
	} :: { [string]: boolean },
	ChannelManageOwnerOnly = true, -- 임시값(불리언): 채널 생성·삭제는 클랜장만(D-009 는 11단계에서 확정 유지). false 면 멤버 누구나
	ChannelIdPrefix = "Ch", -- 임시값(문자열): 채널 ID = ChannelIdPrefix .. 증가 카운터(NextChannelSeq). 레코드 안에서만 유일하다

	ClientSyncInterval = 0.5, -- 임시값 (초): 본인 클라이언트에 상태를 보내는 합치기 간격(2a Config.Data.ClientSyncInterval 과 같은 규약)

	-- 만들기·남용 방지
	CreateCooldown = 30, -- 임시값 (초): 같은 플레이어의 클랜 만들기 최소 간격(서버 메모리. 실패한 시도도 센다)
	FilterTimeout = 5, -- 임시값 (초): TextService 필터 호출 시간 한도(넘으면 거절 — fail closed)
}
