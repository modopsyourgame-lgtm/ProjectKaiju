--!strict
-- [Config 섹션: Radio] 무전(11단계: 주파수 텍스트 채널 · 클랜 하위 채널 · 음성 무전) 수치. 모든 값은 임시값이며 플레이 테스트하며 조정한다.
-- 규칙 로직은 Logic/{RadioFrequency,RadioRules,RadioLedger,RadioVoice,RadioUiState}, Roblox 연결부는 RadioService(+server/Radio/*)·RadioController (docs/stages/stage-11.md).
-- 관계(tests/unit/radio/radio_config.spec 가 검사):
--   Frequency.Min < Max / Military·CivilianStart 는 Min~Max 안의 격자 값 / Military ≠ CivilianStart / MaxDigits = Max 의 자릿수
--   Voice.Equalizer 게인 -80~10 dB, MidRange 200~20000 Hz(Roblox AudioEqualizer 범위) / Voice.MaxListeners ≥ (Game.MaxPlayers - Faction.MonsterCap) / 2 (한 진영 전원이 한 주파수일 때를 덮는다)
--   Client 키는 서로 달라야 하고 기존 키(V B R E G F C T Y Q X 1~9 Space Ctrl)와 겹치지 않는다 / Text 채널 이름 접두어는 "RBX" 로 시작하지 않는다(Roblox 예약)

return {
	-- 주파수(정수 번호). 사양: "군대는 공용 군 주파수에 자동 참가한다. 민간인은 주파수 번호를 맞춰야 대화할 수 있다."
	Frequency = {
		Min = 100, -- 임시값 (번호): 가장 낮은 주파수
		Max = 999, -- 임시값 (번호): 가장 높은 주파수
		Step = 1, -- 임시값 (번호): 격자 간격(+/- 버튼 한 번의 변화. 입력은 이 격자의 값만 유효)
		Military = 150, -- 임시값 (번호): 군 공용 주파수. 군인은 스폰 때 자동 참가하고 바꿀 수 없으며 민간인은 맞출 수 없다(서버 거절 Reserved)
		CivilianStart = 300, -- 임시값 (번호): 민간인이 처음 + / - 를 눌렀을 때 시작하는 번호(아직 맞춘 주파수가 없을 때)
		Wrap = true, -- 임시값(불리언): + / - 가 끝에서 반대쪽으로 이어진다(false 면 끝에서 멈춘다)
		MaxDigits = 3, -- 임시값 (자리): 번호 입력 칸의 최대 글자 수(Max 의 자릿수와 같아야 한다)
	},

	-- 텍스트: 주파수·클랜 하위 채널마다 TextChannel 하나(서버가 만들고 멤버는 서버가 정한다). 필터링·자동 번역은 Roblox 기본 그대로(자체 구현 금지).
	Text = {
		FrequencyNamePrefix = "RadioFreq_", -- 임시값(문자열): 주파수 채널 이름 = 접두어 .. 번호. "RBX" 로 시작하면 안 된다(예약)
		ClanNamePrefix = "RadioClan_", -- 임시값(문자열): 클랜 채널 이름 = 접두어 .. 클랜 ID .. "_" .. 채널 ID
		DestroyEmptyDelay = 20, -- 임시값 (초): 멤버가 0 이 된 채널을 이 시간 뒤에 지운다(그사이 다시 들어오면 유지)
		AddUserMaxAttempts = 3, -- 임시값 (회): AddUserAsync 실패(예외) 때 총 시도 횟수(채팅이 꺼진 사용자(nil, false)는 실패가 아니라 텍스트 없음이라 재시도하지 않는다)
		AddUserRetryDelay = 2, -- 임시값 (초): 재시도 간격
		GiveUpRetrySeconds = 30, -- 임시값 (초): AddUserMaxAttempts 번 모두 실패해 포기한 뒤, 서비스 틱이 그 플레이어의 텍스트 조정을 다시 예약하기까지의 간격(장부 멤버인데 TextChannel 에서 빠진 채 남지 않게)
	},

	-- 사망·재스폰: 사양에 없어 정한 것(D-296). 송신은 언제나 풀린다.
	Death = {
		KeepFrequency = true, -- 임시값(불리언): 사망 때 주파수 유지(민간인은 맞춰 둔 번호, 군인은 어차피 자동)
		KeepClanChannel = true, -- 임시값(불리언): 사망 때 선택한 클랜 하위 채널 유지
	},

	-- 음성(UseAudioApi). 근거리 음성은 그대로 두고, 송신 키를 누르는 동안만 서버가 만든 Wire 로 거리와 무관하게 같은 채널 인간 전원에게 잇는다.
	Voice = {
		Enabled = true, -- 임시값(불리언): false 면 텍스트 무전만(음성 송신 키는 안내만)
		Equalizer = { -- 무전 느낌(저음·고음을 깎고 중간을 살짝 키움). AudioEqualizer 게인은 dB(-80~10), MidRange 는 Hz(200~20000)
			LowGain = -30, -- 임시값 (dB)
			MidGain = 3, -- 임시값 (dB)
			HighGain = -30, -- 임시값 (dB)
			MidRangeMin = 400, -- 임시값 (Hz): 저음/중음 경계
			MidRangeMax = 3000, -- 임시값 (Hz): 중음/고음 경계
		},
		MaxListeners = 48, -- 임시값 (명): 송신 한 건이 한꺼번에 잇는 최대 청취자(초과분은 UserId 큰 쪽부터 제외하고 Counters 에 센다)
		MaxConcurrentTransmitters = 8, -- 임시값 (명): 서버 전체에서 동시에 송신할 수 있는 사람 수(Wire·Equalizer 수 상한, 넘으면 Congested)
		MaxTransmitSeconds = 120, -- 임시값 (초): 한 번 누른 송신의 최대 길이(넘으면 서버가 끊는다 — 키가 눌린 채 클라이언트가 사라지는 경우의 안전장치)
		EligibilityCacheSeconds = 600, -- 임시값 (초): 음성 자격(IsVoiceEnabledForUserIdAsync) 결과를 새로 믿는 시간(지나면 다시 조회를 시작)
		EligibilityStaleSeconds = 600, -- 임시값 (초): 위 시간이 지난 뒤에도 새 조회 결과가 올 때까지 마지막 값을 계속 쓰는 유예(만료가 몰려 청취가 끊기는 것·일시 실패로 송신이 끊기는 것 방지). 이 유예까지 넘기면 '확인 중'
		EligibilityRetrySeconds = 30, -- 임시값 (초): 조회가 실패(예외)했을 때 다시 묻기까지의 간격(이전 성공 값이 유예 안이면 그동안도 그 값을 쓰고, 값이 없으면 '확인 중' = 송신 거절)
		MaxEligibilityChecksPerTick = 2, -- 임시값 (건): 서비스 틱 한 번에 시작하는 자격 조회 상한(HTTP 호출 폭주 방지)
	},

	-- 서비스 루프(Heartbeat 누적기 하나)와 클라이언트로 보내는 상태 합치기
	Service = {
		TickInterval = 0.5, -- 임시값 (초): 송신 시간 초과·빈 채널 정리·자격 조회 시작·텍스트 조정 재시도를 점검하는 간격
		StateSyncInterval = 0.25, -- 임시값 (초): 본인 클라이언트에 Radio.State 를 보내는 최소 간격(변경을 합친다)
		MaxIdLength = 16, -- 임시값 (글자): 클랜 채널 ID 문자열 길이 상한(ClanName.isChannelId 와 같은 한도)
	},

	-- 클라이언트(PC 키·모바일 길게 누르기). 기존 키와 겹치지 않는다.
	Client = {
		PanelKey = "H", -- 임시값: 무전 패널을 여닫는 PC 키(Enum.KeyCode 항목 이름)
		TalkKey = "Z", -- 임시값: 송신 키(누르고 있는 동안만 송신, Enum.KeyCode 항목 이름)
		TouchHoldSeconds = 0.3, -- 임시값 (초): 버튼을 이 시간 이상 누르고 있으면 송신, 그보다 짧게 눌렀다 떼면 패널 열기/닫기(모바일·PC 마우스 공통)
		SnapshotRetrySeconds = 2, -- 임시값 (초): Radio.GetState 가 nil(서버 미준비)일 때 재시도 간격(서버 호출 제한 1/초보다 길게)
		ResultClearSeconds = 3, -- 임시값 (초): 패널의 결과 메시지를 지우는 시간
		NoticeSeconds = 4, -- 임시값 (초): 패널이 닫혀 있을 때 서버 안내(송신 끊김·송신 거절)를 StarterGui:SetCore("SendNotification") 로 띄우는 시간(자체 HUD 자리를 쓰지 않는다)
		ChatTargetDefault = "General", -- 임시값(문자열): 채팅 입력창의 처음 대상. "General" = 일반 채팅, "Radio" = 무전 대상 채널(패널에서 바꾼다)
		WaitForChildTimeout = 10, -- 임시값 (초): PlayerGui·TextChatService 하위 WaitForChild 대기 한도
	},
}
