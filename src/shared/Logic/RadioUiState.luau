--!strict
-- [순수] 무전 버튼·패널의 상태·문구·배치·누르기 제스처(11단계). 계약: docs/stages/stage-11.md §3.5·§6, 결정 D-299·D-300. 클라이언트 RadioController·Ui/RadioButtonView·RadioPanelView 가 쓴다(BuildUiState·ClanUiState 와 같은 패턴).
-- 사양: "PC 와 모바일 모두 지원(무전 송신 버튼 포함)", "음성 자격이 없는 유저는 텍스트 무전만 쓴다". 서버 값은 표시용이다(모든 판정은 서버 RadioRules).
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 화면 크기는 'UIScale 적용 전 px'(다른 View 와 같은 규약). 설정 오류(Strings 키 누락·비유한 Config)는 error, 외부 값(서버 페이로드)은 오류 없이 nil/안전하게.
-- cfg = Config.Radio(전체), ui = Config.Ui.Radio, strings = Config.Strings(전체), access = Data/RadioAccess, Rect = { x, y, w, h }.
--
-- ■ Snapshot = { Seq: number, Faction: string, Mode: "Fixed"|"Tunable", Frequency: number?, FrequencyCount: number, ClanSupported: boolean, HasClan: boolean,
--       ClanChannels: { { Id: string, Name: string } }, ClanChannelId: string?, ClanCount: number, Target: "Frequency"|"Clan"|nil, TargetChannelName: string?, Voice: "Yes"|"No"|"Unknown",
--       Transmitting: boolean, Notice: { Code: string, Id: number }? } — Radio.GetState 응답 = Radio.State 페이로드(서버 RadioService.getSnapshot 과 같은 모양, §6).
--     parseSnapshot(cfg, access, payload) → Snapshot?: payload 가 표이고 Seq 가 유한한 숫자, Faction 이 access.Info 의 문자열이며 Mode 가 "Fixed"/"Tunable"(access 와 일치), Frequency 가 nil 이거나 범위 안 정수, 개수들이 0 이상 정수,
--       ClanChannels 의 각 Id·Name 이 길이 1..cfg.Service.MaxIdLength·1..64 문자열, Target 이 nil/"Frequency"/"Clan", Voice 가 Yes/No/Unknown, Transmitting 불리언, Notice 가 nil 이거나 { Code: 문자열, Id: 유한한 숫자 }여야 한다. 어긋나면 nil(새 표를 돌려준다).
--     acceptSnapshot(lastSeq: number?, seq: any) → boolean: seq 가 유한한 숫자이고 lastSeq 가 nil 이거나 seq > lastSeq 일 때만 true.
-- ■ buttonState(snapshot, phase, alivePhase) → string?: 무전 버튼이 보이지 않아야 하면 nil(snapshot 이 nil · Mode 가 없음 · phase ~= alivePhase). 보이면 "Talking"(Transmitting) | "NoChannel"(Target 이 nil) | "TextOnly"(Voice ~= "Yes") | "Idle" 중 이 순서로 첫 번째.
-- ■ compute(input) → ViewModel. input = { Faction: string?, Phase: string?, AlivePhase: string, Snapshot: Snapshot?, ParsedInput: number?(번호 입력 칸을 RadioFrequency.parse 한 결과 — 호출자가 구해 넘긴다), ChatMode: "General"|"Radio",
--       Strings, Cfg, Ui, IsTouch: boolean, Now: number(서버 시각), Result: { Code: string, Ok: boolean, At: number, OkKey: string? }?, Keys: { Panel: string, Talk: string }(PC 키 이름) }.
--     ViewModel = { ButtonVisible: boolean, ButtonState: string?, ButtonText: string, Panel: PanelModel }. 보이지 않으면 Panel 은 빈 모델(모든 목록 비어 있음).
--     ButtonText: Talking → Strings.Radio.ButtonTalking, TextOnly → ButtonNoVoice(터치는 ButtonText), PC 이고 Frequency 가 있으면 format(ButtonTextPc, 주파수)(Talking 이 아닐 때), 그 밖에는 ButtonText.
--     PanelModel = { Title, Frequency: { Text, Mode, CanTune, DownEnabled, UpEnabled, InputEnabled, SetEnabled, LeaveEnabled, CountText: string? },
--         Clan: { Mode: "Unsupported"|"NoClan"|"NoChannels"|"List", Header, NoteText: string?, Rows: { { Id, Name, Joined: boolean, JoinEnabled: boolean, LeaveEnabled: boolean } } },
--         Targets: { { Target: string, Text: string, Selected: boolean, Enabled: boolean } }, Chat: { { Mode: "General"|"Radio", Text, Selected, Enabled } },
--         VoiceText: string, HintText: string, MessageText: string?, MessageIsError: boolean }.
--     Frequency.Text = Mode "Fixed" 면 format(FrequencyFixed, 번호), Tunable 이고 번호가 있으면 format(FrequencyTuned, 번호), 없으면 Strings.Radio.FrequencyNone. CanTune = Mode == "Tunable". DownEnabled·UpEnabled·InputEnabled = CanTune.
--       SetEnabled = CanTune ∧ ParsedInput ~= nil ∧ ParsedInput ~= Frequency. LeaveEnabled = CanTune ∧ Frequency ~= nil. CountText = Frequency 가 있으면 format(MemberCount, FrequencyCount) 아니면 nil.
--     Clan.Mode: ClanSupported 거짓 → "Unsupported"(NoteText = ClanUnsupported), HasClan 거짓 → "NoClan"(ClanNoClan), 채널이 0 개 → "NoChannels"(ClanNoChannels), 아니면 "List". Row.Joined = Id == ClanChannelId,
--       JoinEnabled = 참가 중이 아님, LeaveEnabled = 참가 중. 참가 중인 줄에는 인원 글자(MemberCount, ClanCount)를 Name 뒤에 붙이지 않는다(View 가 Joined 일 때 별도 표시).
--     Targets: Data/RadioAccess.Targets 순서마다 한 줄(Text = Strings.Radio.Targets[종류], Selected = Snapshot.Target == 종류, Enabled = 그 종류의 멤버십이 있다(Frequency ~= nil / ClanChannelId ~= nil)). Chat 두 줄(General·Radio): Selected = ChatMode, Enabled = General 은 항상, Radio 는 Snapshot.TargetChannelName ~= nil.
--     VoiceText = Strings.Radio.Voice[Snapshot.Voice]. HintText = IsTouch 면 HintTouch, 아니면 format(HintPc, 키 표시 이름들 — Strings.Radio.KeyNames[키] 없으면 키 이름 그대로, 순서 Panel·Talk).
--     MessageText/MessageIsError: Result 가 있고 0 <= Now - Result.At < Cfg.Client.ResultClearSeconds 일 때 — Ok 면 OkKey("OkTuned"·"OkLeft"·"OkClanJoined"·"OkClanLeft"·"OkTarget" 중 Strings.Radio 의 키)의 문구(없으면 nil·false), 아니면 messageFor(strings, Code)(true). 아니면 nil/false.
-- ■ messageFor(strings, code) → string: Strings.Radio.Results[code] 없으면 .Error. noticeText(strings, notice) → string?: Strings.Radio.Notices[notice.Code], 없으면 Strings.Radio.Results[notice.Code](송신 거절 코드 NoVoice·NotAlive 등도 Notice 로 온다), 둘 다 없으면 nil.
-- ■ chatChannelName(snapshot, chatMode) → string?: chatMode == "Radio" 이고 snapshot.TargetChannelName 이 있을 때만 그 이름(TextChatService 아래 TextChannel 이름). 아니면 nil(= 일반 채팅).
-- ■ buttonRect(ui, screen, isTouch, avoid, reserves) → (Rect, boolean): 무전 버튼 자리. 크기 = isTouch ? ui.TouchButtonSize : ui.PcButtonSize. 후보 = 화면 안(0 <= x, x + w <= screen.w, y 도 같다)의 ui.ScanStep 격자 위치 전부.
--     막는 영역 = avoid 전체 + reserves(= { Jump: Rect, Thumbstick: Rect }, CombatUiState.reservedRects 의 두 개) 를 각 방향 ui.ButtonMargin 만큼 부풀린 것. 막는 영역과 겹치지 않는 후보 중에서 후보 중심이 선호점
--     (isTouch ? ui.PreferredAnchorTouch : ui.PreferredAnchorPc — 화면 비율 { x, y }을 화면 크기에 곱한 점)에 가장 가까운 것을 고른다(같으면 y 작은 것, 그다음 x 큰 것). 겹치지 않는 후보가 없으면 겹침 면적이 가장 작은 후보(같으면 위와 같은 순서)와 false.
--     반환 (rect, free): free == true 는 모든 막는 영역과 겹침 0. 로직은 결정적이고 CombatUiState.touchLayout 의 빈자리 탐색과 같은 방식이다(중복 구현 금지 — 격자 탐색 보조 함수만 이 파일에 둔다).
-- ■ panelRect(ui, screen, contentHeight) → Rect: 패널. 화면 가운데. 폭 = max(0, min(PanelWidth, screen.w - 2 × Padding)), 높이 = max(0, min(contentHeight + 2 × Padding, screen.h × PanelMaxHeightScale)). contentHeight 가 비유한·음수면 0.
-- ■ 누르기 제스처(터치·PC 마우스 공통. 짧게 = 패널, 길게 = 송신): Gesture = { Down: boolean, DownAt: number, Talking: boolean }. 모든 함수는 새 표를 돌려준다(입력 불변). now 는 클라이언트 시계(os.clock 또는 GetServerTimeNow 중 호출자가 하나로 통일).
--     gestureNew() → Gesture(Down 거짓·Talking 거짓·DownAt 0). gesturePress(g, now) → Gesture(Down = true, DownAt = now, Talking = false; 이미 눌려 있으면 그대로).
--     gestureTick(g, now, holdSeconds) → (Gesture, action: "TalkStart"?): Down ∧ 아직 Talking 이 아니고 now - DownAt >= holdSeconds 이면 (Talking = true, "TalkStart"), 아니면 (g 와 같은 값, nil).
--     gestureRelease(g, now, holdSeconds) → (Gesture, action: "TalkStop"|"TogglePanel"|nil): Down 이 아니면 nil. Talking 이면 "TalkStop". 아니고 now - DownAt < holdSeconds 이면 "TogglePanel". 그 밖(hold 를 넘겨 눌렀는데 Tick 이 TalkStart 를 내기 전에 뗌)에는 nil — 길게 누른 입력을 패널 토글로 오인하지 않는다.
--     gestureCancel(g) → (Gesture, action: "TalkStop"?): 포커스를 잃거나 패널이 열리거나 캐릭터가 사라져 눌림을 취소. Talking 이었으면 "TalkStop", 아니면 nil. 결과 Gesture 는 gestureNew() 와 같다.

local RadioUiState = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Screen = { w: number, h: number }
export type ClanChannel = { Id: string, Name: string }
export type Notice = { Code: string, Id: number }
export type Snapshot = {
	Seq: number,
	Faction: string,
	Mode: string,
	Frequency: number?,
	FrequencyCount: number,
	ClanSupported: boolean,
	HasClan: boolean,
	ClanChannels: { ClanChannel },
	ClanChannelId: string?,
	ClanCount: number,
	Target: string?,
	TargetChannelName: string?,
	Voice: string,
	Transmitting: boolean,
	Notice: Notice?,
}
export type Gesture = { Down: boolean, DownAt: number, Talking: boolean }
export type PanelModel = {
	Title: string,
	Frequency: {
		Text: string,
		Mode: string,
		CanTune: boolean,
		DownEnabled: boolean,
		UpEnabled: boolean,
		InputEnabled: boolean,
		SetEnabled: boolean,
		LeaveEnabled: boolean,
		CountText: string?,
	},
	Clan: {
		Mode: string,
		Header: string,
		NoteText: string?,
		Rows: { { Id: string, Name: string, Joined: boolean, JoinEnabled: boolean, LeaveEnabled: boolean } },
	},
	Targets: { { Target: string, Text: string, Selected: boolean, Enabled: boolean } },
	Chat: { { Mode: string, Text: string, Selected: boolean, Enabled: boolean } },
	VoiceText: string,
	HintText: string,
	MessageText: string?,
	MessageIsError: boolean,
}
export type ViewModel = { ButtonVisible: boolean, ButtonState: string?, ButtonText: string, Panel: PanelModel }

local DEFAULT_TARGETS = { "Frequency", "Clan" } -- Data/RadioAccess.Targets 와 같은 순서(입력에 Access 가 없을 때)
local MAX_NAME_LENGTH = 64 -- 클랜 채널 이름 길이 상한(ClanName 규칙과 같은 한도, 표시용 검사)
local MAX_TARGET_NAME_LENGTH = 256 -- TextChannel 이름 길이 상한(서버가 만든 이름의 표시용 검사)

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isCount(value: any): boolean
	return isFinite(value) and value >= 0 and value == math.floor(value)
end

local function isOptionalString(value: any, maxLength: number): boolean
	if value == nil then
		return true
	end
	return type(value) == "string" and #value >= 1 and #value <= maxLength
end

----------------------------------------------------------------------
-- 스냅샷
----------------------------------------------------------------------
function RadioUiState.parseSnapshot(cfg: any, access: any, payload: any): Snapshot?
	if type(payload) ~= "table" then
		return nil
	end
	if not isFinite(payload.Seq) then
		return nil
	end
	local faction = payload.Faction
	if type(faction) ~= "string" then
		return nil
	end
	local info = access.Info[faction]
	if info == nil then
		return nil
	end
	local mode = payload.Mode
	if (mode ~= "Fixed" and mode ~= "Tunable") or mode ~= info.Mode then
		return nil
	end
	local frequency = payload.Frequency
	if frequency ~= nil then
		if not isFinite(frequency) or frequency ~= math.floor(frequency) then
			return nil
		end
		if frequency < cfg.Frequency.Min or frequency > cfg.Frequency.Max then
			return nil
		end
	end
	if not isCount(payload.FrequencyCount) or not isCount(payload.ClanCount) then
		return nil
	end
	if type(payload.ClanSupported) ~= "boolean" or type(payload.HasClan) ~= "boolean" then
		return nil
	end
	if type(payload.Transmitting) ~= "boolean" then
		return nil
	end
	local maxIdLength = cfg.Service.MaxIdLength
	local rawChannels = payload.ClanChannels
	if type(rawChannels) ~= "table" then
		return nil
	end
	local channels: { ClanChannel } = {}
	for index = 1, #rawChannels do
		local entry = rawChannels[index]
		if type(entry) ~= "table" then
			return nil
		end
		if entry.Id == nil or not isOptionalString(entry.Id, maxIdLength) then
			return nil
		end
		if entry.Name == nil or not isOptionalString(entry.Name, MAX_NAME_LENGTH) then
			return nil
		end
		table.insert(channels, { Id = entry.Id, Name = entry.Name })
	end
	if not isOptionalString(payload.ClanChannelId, maxIdLength) then
		return nil
	end
	local target = payload.Target
	if target ~= nil and target ~= "Frequency" and target ~= "Clan" then
		return nil
	end
	if not isOptionalString(payload.TargetChannelName, MAX_TARGET_NAME_LENGTH) then
		return nil
	end
	local voice = payload.Voice
	if voice ~= "Yes" and voice ~= "No" and voice ~= "Unknown" then
		return nil
	end
	local notice: Notice? = nil
	local rawNotice = payload.Notice
	if rawNotice ~= nil then
		if type(rawNotice) ~= "table" or type(rawNotice.Code) ~= "string" or not isFinite(rawNotice.Id) then
			return nil
		end
		notice = { Code = rawNotice.Code, Id = rawNotice.Id }
	end
	return {
		Seq = payload.Seq,
		Faction = faction,
		Mode = mode,
		Frequency = frequency,
		FrequencyCount = payload.FrequencyCount,
		ClanSupported = payload.ClanSupported,
		HasClan = payload.HasClan,
		ClanChannels = channels,
		ClanChannelId = payload.ClanChannelId,
		ClanCount = payload.ClanCount,
		Target = target,
		TargetChannelName = payload.TargetChannelName,
		Voice = voice,
		Transmitting = payload.Transmitting,
		Notice = notice,
	}
end

function RadioUiState.acceptSnapshot(lastSeq: number?, seq: any): boolean
	if not isFinite(seq) then
		return false
	end
	return lastSeq == nil or seq > lastSeq
end

----------------------------------------------------------------------
-- 버튼·패널 모델
----------------------------------------------------------------------
function RadioUiState.buttonState(snapshot: Snapshot?, phase: string?, alivePhase: string): string?
	if snapshot == nil or snapshot.Mode == nil or phase ~= alivePhase then
		return nil
	end
	if snapshot.Transmitting then
		return "Talking"
	elseif snapshot.Target == nil then
		return "NoChannel"
	elseif snapshot.Voice ~= "Yes" then
		return "TextOnly"
	end
	return "Idle"
end

local function need(tbl: any, key: string, label: string): any
	local value = tbl[key]
	if value == nil then
		error("RadioUiState: 설정에 " .. label .. "." .. key .. " 가 없다")
	end
	return value
end

local function keyName(radioStrings: any, key: string): string
	local names = radioStrings.KeyNames
	local shown = if names ~= nil then names[key] else nil
	if type(shown) == "string" then
		return shown
	end
	return key
end

local function emptyPanel(radioStrings: any): PanelModel
	return {
		Title = need(radioStrings, "PanelTitle", "Strings.Radio"),
		Frequency = {
			Text = need(radioStrings, "FrequencyNone", "Strings.Radio"),
			Mode = "None",
			CanTune = false,
			DownEnabled = false,
			UpEnabled = false,
			InputEnabled = false,
			SetEnabled = false,
			LeaveEnabled = false,
			CountText = nil,
		},
		Clan = {
			Mode = "Unsupported",
			Header = need(radioStrings, "ClanHeader", "Strings.Radio"),
			NoteText = nil,
			Rows = {},
		},
		Targets = {},
		Chat = {},
		VoiceText = "",
		HintText = "",
		MessageText = nil,
		MessageIsError = false,
	}
end

function RadioUiState.messageFor(strings: any, code: any): string
	local results = need(strings.Radio, "Results", "Strings.Radio")
	local text = if type(code) == "string" then results[code] else nil
	if type(text) == "string" then
		return text
	end
	return need(results, "Error", "Strings.Radio.Results")
end

function RadioUiState.noticeText(strings: any, notice: Notice): string?
	local radioStrings = strings.Radio
	local code = notice.Code
	local fromNotices = if radioStrings.Notices ~= nil then radioStrings.Notices[code] else nil
	if type(fromNotices) == "string" then
		return fromNotices
	end
	local fromResults = if radioStrings.Results ~= nil then radioStrings.Results[code] else nil
	if type(fromResults) == "string" then
		return fromResults
	end
	return nil
end

function RadioUiState.chatChannelName(snapshot: Snapshot?, chatMode: string): string?
	if chatMode == "Radio" and snapshot ~= nil and snapshot.TargetChannelName ~= nil then
		return snapshot.TargetChannelName
	end
	return nil
end

local function messageOf(input: any, radioStrings: any): (string?, boolean)
	local result = input.Result
	if result == nil then
		return nil, false
	end
	local age = input.Now - result.At
	if age < 0 or age >= input.Cfg.Client.ResultClearSeconds then
		return nil, false
	end
	if result.Ok then
		local text = if result.OkKey ~= nil then radioStrings[result.OkKey] else nil
		if type(text) == "string" then
			return text, false
		end
		return nil, false
	end
	return RadioUiState.messageFor(input.Strings, result.Code), true
end

function RadioUiState.compute(input: any): ViewModel
	local radioStrings = need(input.Strings, "Radio", "Strings")
	local snapshot: Snapshot? = input.Snapshot
	local state = RadioUiState.buttonState(snapshot, input.Phase, input.AlivePhase)
	if state == nil or snapshot == nil then
		return {
			ButtonVisible = false,
			ButtonState = nil,
			ButtonText = need(radioStrings, "ButtonText", "Strings.Radio"),
			Panel = emptyPanel(radioStrings),
		}
	end

	-- 버튼 글자: Talking → TextOnly(터치는 기본 글자) → PC 이고 주파수가 있으면 주파수 글자 → 기본 글자
	local buttonText = need(radioStrings, "ButtonText", "Strings.Radio")
	if state == "Talking" then
		buttonText = need(radioStrings, "ButtonTalking", "Strings.Radio")
	elseif state == "TextOnly" then
		if not input.IsTouch then
			buttonText = need(radioStrings, "ButtonNoVoice", "Strings.Radio")
		end
	elseif not input.IsTouch and snapshot.Frequency ~= nil then
		buttonText = string.format(need(radioStrings, "ButtonTextPc", "Strings.Radio"), snapshot.Frequency)
	end

	local canTune = snapshot.Mode == "Tunable"
	local frequency = snapshot.Frequency
	local frequencyText
	if snapshot.Mode == "Fixed" and frequency ~= nil then
		frequencyText = string.format(need(radioStrings, "FrequencyFixed", "Strings.Radio"), frequency)
	elseif canTune and frequency ~= nil then
		frequencyText = string.format(need(radioStrings, "FrequencyTuned", "Strings.Radio"), frequency)
	else
		frequencyText = need(radioStrings, "FrequencyNone", "Strings.Radio")
	end
	local parsed = input.ParsedInput
	local countText = nil
	if frequency ~= nil then
		countText = string.format(need(radioStrings, "MemberCount", "Strings.Radio"), snapshot.FrequencyCount)
	end

	local clanMode, clanNote
	if not snapshot.ClanSupported then
		clanMode, clanNote = "Unsupported", need(radioStrings, "ClanUnsupported", "Strings.Radio")
	elseif not snapshot.HasClan then
		clanMode, clanNote = "NoClan", need(radioStrings, "ClanNoClan", "Strings.Radio")
	elseif #snapshot.ClanChannels == 0 then
		clanMode, clanNote = "NoChannels", need(radioStrings, "ClanNoChannels", "Strings.Radio")
	else
		clanMode, clanNote = "List", nil
	end
	local rows = {}
	if clanMode == "List" then
		for _, channel in snapshot.ClanChannels do
			local joined = channel.Id == snapshot.ClanChannelId
			table.insert(rows, {
				Id = channel.Id,
				Name = channel.Name,
				Joined = joined,
				JoinEnabled = not joined,
				LeaveEnabled = joined,
			})
		end
	end

	local targetNames = need(radioStrings, "Targets", "Strings.Radio")
	local targetKinds = DEFAULT_TARGETS
	if input.Access ~= nil and input.Access.Targets ~= nil then
		targetKinds = input.Access.Targets
	end
	local targets = {}
	for _, kind in targetKinds do
		local enabled
		if kind == "Frequency" then
			enabled = snapshot.Frequency ~= nil
		else
			enabled = snapshot.ClanChannelId ~= nil
		end
		table.insert(targets, {
			Target = kind,
			Text = need(targetNames, kind, "Strings.Radio.Targets"),
			Selected = snapshot.Target == kind,
			Enabled = enabled,
		})
	end
	local chat = {
		{
			Mode = "General",
			Text = need(radioStrings, "ChatGeneral", "Strings.Radio"),
			Selected = input.ChatMode == "General",
			Enabled = true,
		},
		{
			Mode = "Radio",
			Text = need(radioStrings, "ChatRadio", "Strings.Radio"),
			Selected = input.ChatMode == "Radio",
			Enabled = snapshot.TargetChannelName ~= nil,
		},
	}

	local hint
	if input.IsTouch then
		hint = need(radioStrings, "HintTouch", "Strings.Radio")
	else
		hint = string.format(
			need(radioStrings, "HintPc", "Strings.Radio"),
			keyName(radioStrings, input.Keys.Panel),
			keyName(radioStrings, input.Keys.Talk)
		)
	end
	local messageText, messageIsError = messageOf(input, radioStrings)

	return {
		ButtonVisible = true,
		ButtonState = state,
		ButtonText = buttonText,
		Panel = {
			Title = need(radioStrings, "PanelTitle", "Strings.Radio"),
			Frequency = {
				Text = frequencyText,
				Mode = snapshot.Mode,
				CanTune = canTune,
				DownEnabled = canTune,
				UpEnabled = canTune,
				InputEnabled = canTune,
				SetEnabled = canTune and parsed ~= nil and parsed ~= frequency,
				LeaveEnabled = canTune and frequency ~= nil,
				CountText = countText,
			},
			Clan = {
				Mode = clanMode,
				Header = need(radioStrings, "ClanHeader", "Strings.Radio"),
				NoteText = clanNote,
				Rows = rows,
			},
			Targets = targets,
			Chat = chat,
			VoiceText = need(need(radioStrings, "Voice", "Strings.Radio"), snapshot.Voice, "Strings.Radio.Voice"),
			HintText = hint,
			MessageText = messageText,
			MessageIsError = messageIsError,
		},
	}
end

----------------------------------------------------------------------
-- 배치
----------------------------------------------------------------------
local function overlapArea(a: Rect, b: Rect): number
	local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
	local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
	if width <= 0 or height <= 0 then
		return 0
	end
	return width * height
end

local function inflate(rect: Rect, margin: number): Rect
	return { x = rect.x - margin, y = rect.y - margin, w = rect.w + 2 * margin, h = rect.h + 2 * margin }
end

-- 같은 점수일 때의 순서: y 작은 것, 그다음 x 큰 것
local function winsTie(candidate: Rect, best: Rect): boolean
	return candidate.y < best.y or (candidate.y == best.y and candidate.x > best.x)
end

function RadioUiState.buttonRect(
	ui: any,
	screen: Screen,
	isTouch: boolean,
	avoid: { Rect },
	reserves: { Jump: Rect, Thumbstick: Rect }
): (Rect, boolean)
	local size = if isTouch then ui.TouchButtonSize else ui.PcButtonSize
	local w, h = size[1], size[2]
	local step = ui.ScanStep
	local margin = ui.ButtonMargin
	local anchor = if isTouch then ui.PreferredAnchorTouch else ui.PreferredAnchorPc
	local ax, ay = anchor[1] * screen.w, anchor[2] * screen.h

	local blockers: { Rect } = {}
	for _, rect in avoid do
		table.insert(blockers, inflate(rect, margin))
	end
	table.insert(blockers, inflate(reserves.Jump, margin))
	table.insert(blockers, inflate(reserves.Thumbstick, margin))

	local best: Rect? = nil
	local bestOverlap, bestDistance = math.huge, math.huge
	local y = 0
	while y + h <= screen.h do
		local x = 0
		while x + w <= screen.w do
			local candidate = { x = x, y = y, w = w, h = h }
			local overlap = 0
			for _, blocker in blockers do
				overlap += overlapArea(candidate, blocker)
			end
			local dx, dy = x + w / 2 - ax, y + h / 2 - ay
			local distance = dx * dx + dy * dy
			local better
			if best == nil then
				better = true
			elseif (overlap == 0) ~= (bestOverlap == 0) then
				better = overlap == 0 -- 겹침 0 후보가 먼저
			elseif overlap ~= bestOverlap then
				better = overlap < bestOverlap -- 둘 다 겹치면 겹침 면적이 작은 쪽
			else
				better = distance < bestDistance or (distance == bestDistance and winsTie(candidate, best))
			end
			if better then
				best, bestOverlap, bestDistance = candidate, overlap, distance
			end
			x += step
		end
		y += step
	end
	if best == nil then
		return { x = 0, y = 0, w = w, h = h }, false
	end
	return best, bestOverlap == 0
end

function RadioUiState.panelRect(ui: any, screen: Screen, contentHeight: number): Rect
	local content = if isFinite(contentHeight) and contentHeight > 0 then contentHeight else 0
	local width = math.max(0, math.min(ui.PanelWidth, screen.w - 2 * ui.Padding))
	local height = math.max(0, math.min(content + 2 * ui.Padding, screen.h * ui.PanelMaxHeightScale))
	return { x = (screen.w - width) / 2, y = (screen.h - height) / 2, w = width, h = height }
end

----------------------------------------------------------------------
-- 누르기 제스처
----------------------------------------------------------------------
function RadioUiState.gestureNew(): Gesture
	return { Down = false, DownAt = 0, Talking = false }
end

function RadioUiState.gesturePress(gesture: Gesture, now: number): Gesture
	if gesture.Down then
		return table.clone(gesture)
	end
	return { Down = true, DownAt = now, Talking = false }
end

function RadioUiState.gestureTick(gesture: Gesture, now: number, holdSeconds: number): (Gesture, string?)
	if gesture.Down and not gesture.Talking and now - gesture.DownAt >= holdSeconds then
		return { Down = true, DownAt = gesture.DownAt, Talking = true }, "TalkStart"
	end
	return table.clone(gesture), nil
end

function RadioUiState.gestureRelease(gesture: Gesture, now: number, holdSeconds: number): (Gesture, string?)
	if not gesture.Down then
		return table.clone(gesture), nil
	end
	if gesture.Talking then
		return RadioUiState.gestureNew(), "TalkStop"
	end
	if now - gesture.DownAt < holdSeconds then
		return RadioUiState.gestureNew(), "TogglePanel"
	end
	return RadioUiState.gestureNew(), nil
end

function RadioUiState.gestureCancel(gesture: Gesture): (Gesture, string?)
	if gesture.Talking then
		return RadioUiState.gestureNew(), "TalkStop"
	end
	return RadioUiState.gestureNew(), nil
end

return RadioUiState
