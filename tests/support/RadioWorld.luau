--!nonstrict
-- 11단계 무전 시험용 가짜 세계 부품(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다.
-- 계약: docs/stages/stage-11.md §9.1.
--
-- ServiceWorld(서버)·ClientWorld(클라이언트)가 opts.radio 를 켜면 이 모듈이 그 세계에 아래를 설치한다(켜지 않으면 기본 동작은 그대로다).
-- 이 모듈은 RadioService·RadioController 구현에 기대지 않는다(가짜 엔진 객체와 도우미만 둔다).
--
-- ■ 서버(ServiceWorld.new 옵션)
--     local world = ServiceWorld.new({
--         services = { "FactionService", "RelationService", "RadioService", ... },
--         radio = true,   -- 또는 { voiceDefault = true | false, addDelay = 0, voiceDelay = 0 }
--     })
--     opts.scheduler 를 안 주면 true 로 켠다(AddUserAsync·음성 조회가 yield 하므로 가짜 시계가 필요하다. opts.scheduler = false 와는 함께 못 쓴다).
--     opts.radio 는 다른 부품을 켜지 않는다: 진영·단계(SpawnService)·클랜(ClanService) 시험 부품은 시험이 opts.combat·opts.services 로 고른다.
--   · 가짜 game:GetService("TextChatService") = world.TextChatService(Instance "TextChatService"), game:GetService("VoiceChatService") = world.VoiceChatService.
--   · Instance.new("TextChannel") 는 가짜 TextChannel 을 만든다: Name·AddPlayersOnJoin(기본 true — 서비스가 false 로 바꿨는지 시험이 본다)·
--     AddUserAsync(userId) → 새 멤버 (TextSource, true) · 이미 멤버 (TextSource, false) · 채팅 꺼진 사용자 (nil, false) · 주입한 오류는 error(실제 엔진처럼 yield 한다:
--     world.text.setAddDelay(초)가 있으면 그만큼 task.wait) · userId 가 숫자가 아니면 error · 파괴된 채널이면 error.
--     멤버 = 자식 TextSource(UserId). Destroy 하면 멤버가 사라진다. SendAsync 는 기록만 한다(서비스가 부르면 안 된다: world.text.sendCalls()). 플레이어가 나가면(PlayerRemoving) 그 사람의 TextSource 가 사라진다(엔진 동작).
--   · world.text = (기존 가짜 TextService 표에 더해진다): channels() = TextChatService 아래 살아 있는 TextChannel 목록(만든 순서) · channel(이름) · membersOf(이름) = 멤버 UserId 오름차순 ·
--     failAddFor(userId, "nochat" | "error", count?) 다음 count(기본 1)번의 AddUserAsync 를 (nil, false) / 오류로 · setAddDelay(초 | nil) · addCalls(userId?) = { { Channel, UserId, At } } ·
--     log() = 채널 이벤트 { Kind = "Created"|"Destroyed", Name, AddPlayersOnJoin?(만들어져 Parent 를 받는 순간의 값) } · sendCalls() = SendAsync 호출 기록 · clearInjections().
--   · world.voice: setEnabled(userId, true | false | "error") · setDefault(true | false | "error")(기본 opts.radio.voiceDefault ~= false → true) · setDelay(초 | nil) · calls(userId?) = { { UserId, At } } ·
--     addMic(player) = AudioDeviceInput(Player 의 자식, 이미 있으면 그것) · removeMic(player) · hasMic(player).
--   · world.audio: wires() = 살아 있는 Wire 목록 · outputs() · equalizers() · objects() = 살아 있는 AudioDeviceOutput·AudioEqualizer·Wire 전부(훑는 순서) ·
--     audibleTo(listenerId) = 그 사람의 AudioDeviceOutput 으로 Wire 를 거슬러 올라가 닿는 AudioDeviceInput 주인의 UserId 오름차순(마이크 → 이퀄라이저 → 출력 그래프, 부모가 Workspace 든 Player 든 찾는다).
--   · world.radioCall(player, 리모트, ...) = RemoteFunction 호출(world.invoke: 서버 콜백이 yield 하면 오류. 이름은 "Radio.Tune"·"RadioTune"·"Tune" 모두) ·
--     world.radioFire(player, 리모트, ...) = RemoteEvent(Radio.Transmit) 를 OnServerEvent 로(핸들러가 yield 하면 오류) · world.radioState(player) = Radio.GetState ·
--     world.radioStates(player) = 본인에게 푸시된 Radio.State 페이로드(보낸 순서) · world.stepRadio(초?) = world.advance(기본 Config.Radio.Service.TickInterval) · world.radioOpts.
--
-- ■ 클라이언트(ClientWorld.new 옵션)
--     local world = ClientWorld.new({ controllers = { "RadioController" }, radio = true })   -- 모바일: touchOnly = true
--     world.boot()
--   · 가짜 TextChatService: 직접 자식 = ChatInputBarConfiguration(TargetTextChannel = RBXGeneral)·TextChannel "RBXGeneral"(ChildAdded·ChildRemoved 시그널이 이 서비스에만 있다) ·
--     world.game = 컨트롤러가 보는 가짜 game · world.chat: addChannel(이름) = 서버가 채널을 복제한 것처럼 TextChatService 아래에 새 TextChannel ·
--     removeChannel(이름) · channel(이름) · target() = TargetTextChannel · targetName() · targetSets() = 값이 바뀐 횟수.
--   · 가짜 StarterGui:SetCore(이름, 값): 기록 world.chat.notifications() = { { Name, Value } } · world.chat.failSetCore(횟수, 메시지?) 다음 횟수번 오류(코어 스크립트 준비 전).
--   · world.radioSnapshot({ ...Snapshot 필드 }) = 유효한 Snapshot 표(Seq 를 생략하면 지금까지 만든 번호 + 1, 필드는 덮어쓴다. Faction 기본 "Civilian"·Mode 는 Data/RadioAccess 에서) ·
--     world.setRadioSnapshot(표 | 함수 | false(= nil 응답) | nil(= 호출마다 새 스냅샷)) = Radio.GetState 의 가짜 응답 · world.fireRadioState(payload) = Radio.State 수신 ·
--     world.setRadioResult("Tune" | "JoinClanChannel" | "SetTarget", ok, code) = 가짜 응답(기본 true, "Ok") · world.radioTransmits() = Radio.Transmit 으로 보낸 불리언들(보낸 순서) ·
--     world.loseFocus() = 창 포커스 상실(UserInputService.WindowFocusReleased, 눌림의 InputEnded 는 오지 않는다) ·
--     world.setRadioFaction(진영 | nil) · world.setRadioPhase(단계) = 내 Player Attribute(Faction·SpawnPhase) 를 서버가 바꾼 것처럼 · world.radioOpts.
--   · world.server["Radio.Tune"] 처럼 직접 넣은 함수가 우선한다(기존 규약). 호출 기록은 world.requestsTo("Radio.Tune")(기존).
-- 흉내 내지 않는 것: 서버의 판정(서버 시험이 본다), 엔진의 채팅 UI·필터·번역, 실제 음성 전달(Studio·실서버에서만 확인).

local RadioWorld = {}

local REMOTE_GET_STATE = "Radio.GetState" -- Names.Remote.RadioGetState (일치는 radioworld.spec 이 본다)
local REMOTE_STATE = "Radio.State" -- Names.Remote.RadioState
local REMOTE_TUNE = "Radio.Tune"
local REMOTE_JOIN = "Radio.JoinClanChannel"
local REMOTE_SET_TARGET = "Radio.SetTarget"
local REMOTE_TRANSMIT = "Radio.Transmit"
local AUDIO_CLASSES = { AudioDeviceOutput = true, AudioEqualizer = true, Wire = true }
local DEFAULT_FAIL_MESSAGE = "가짜 오류(주입)"
local GENERAL_NAME = "RBXGeneral" -- 엔진 기본 채팅 채널 이름(Roblox 예약)

local function isFinite(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 짧은 이름("Tune")·키("RadioTune")·정식 이름("Radio.Tune") → 정식 이름
local function canonical(name, names)
	if type(name) ~= "string" then
		error("무전 리모트 이름은 문자열이어야 한다", 3)
	end
	for _, full in { REMOTE_GET_STATE, REMOTE_STATE, REMOTE_TUNE, REMOTE_JOIN, REMOTE_SET_TARGET, REMOTE_TRANSMIT } do
		if name == full or name == "Radio" .. string.sub(full, 7) or "Radio." .. name == full then
			return full
		end
	end
	if names ~= nil and names.Remote[name] ~= nil then
		return names.Remote[name]
	end
	return name
end

----------------------------------------------------------------------
-- 서버 설치(ServiceWorld.new 가 opts.radio 일 때 모듈을 읽기 전에 한 번 부른다). services = 가짜 game:GetService 표
----------------------------------------------------------------------
function RadioWorld.installServer(world, radioOpts, services)
	world.radioOpts = radioOpts

	local names = nil
	local function loadNames()
		if names == nil then
			names = world.load("Shared/Names")
		end
		return names
	end

	----- TextChatService -----
	world.TextChatService = world.newInstance("TextChatService", "TextChatService")
	services.TextChatService = world.TextChatService

	local addCalls = {}
	local channelLog = {}
	local sendCalls = {}
	local addFailures = {} -- userId → { Mode, Count }
	local addDelay = radioOpts.addDelay

	local function memberSources(channel)
		local list = {}
		for _, child in channel:GetChildren() do
			if child.ClassName == "TextSource" then
				table.insert(list, child)
			end
		end
		return list
	end

	local function decorateChannel(channel)
		channel.AddPlayersOnJoin = true -- 실제 기본값. 서비스가 false 로 바꿔야 한다
		channel.AddUserAsync = function(self, userId)
			if type(userId) ~= "number" then
				error("AddUserAsync: userId 는 숫자여야 한다", 2)
			end
			if world.isDestroyed(self) then
				error("AddUserAsync: 파괴된 채널이다: " .. tostring(self.Name), 2)
			end
			table.insert(addCalls, { Channel = self.Name, UserId = userId, At = world.serverTime })
			if addDelay ~= nil and addDelay > 0 then
				world.task.wait(addDelay)
			end
			local failure = addFailures[userId]
			if failure ~= nil and failure.Count > 0 then
				failure.Count -= 1
				if failure.Mode == "error" then
					error(DEFAULT_FAIL_MESSAGE, 2)
				end
				return nil, false
			end
			if world.isDestroyed(self) then
				error("AddUserAsync: 기다리는 사이 채널이 파괴되었다: " .. tostring(self.Name), 2)
			end
			for _, source in memberSources(self) do
				if source.UserId == userId then
					return source, false
				end
			end
			local source = world.newInstance("TextSource", "TextSource")
			source.UserId = userId
			source.CanSend = true
			source.Parent = self
			return source, true
		end
		channel.SendAsync = function(self, message)
			table.insert(sendCalls, { Channel = self.Name, Message = message })
			return nil
		end
		channel.Destroying:Connect(function()
			table.insert(channelLog, { Kind = "Destroyed", Name = channel.Name })
		end)
	end

	local lib = world.InstanceLib
	local originalNew = lib.new
	lib.new = function(className, parent)
		local instance = originalNew(className, parent)
		if className == "TextChannel" then
			decorateChannel(instance)
		end
		return instance
	end

	-- TextChatService 아래로 들어온 TextChannel 은 '만들어짐'으로 기록한다(속성은 Parent 를 받는 순간의 값)
	local previousHook = world.parentHook
	local created = setmetatable({}, { __mode = "k" })
	world.parentHook = function(instance)
		if previousHook ~= nil then
			previousHook(instance)
		end
		if
			instance.ClassName == "TextChannel"
			and instance.Parent == world.TextChatService
			and not created[instance]
		then
			created[instance] = true
			table.insert(
				channelLog,
				{ Kind = "Created", Name = instance.Name, AddPlayersOnJoin = instance.AddPlayersOnJoin }
			)
		end
	end

	-- 엔진 동작: 플레이어가 나가면 그 사람의 TextSource 가 모든 채널에서 사라진다
	world.Players.PlayerRemoving:Connect(function(player)
		for _, child in world.TextChatService:GetChildren() do
			if child.ClassName == "TextChannel" then
				for _, source in memberSources(child) do
					if source.UserId == player.UserId then
						source:Destroy()
					end
				end
			end
		end
	end)

	local text = world.text
	function text.channels()
		local list = {}
		for _, child in world.TextChatService:GetChildren() do
			if child.ClassName == "TextChannel" then
				table.insert(list, child)
			end
		end
		return list
	end

	function text.channel(name)
		for _, channel in text.channels() do
			if channel.Name == name then
				return channel
			end
		end
		return nil
	end

	function text.membersOf(name)
		local channel = text.channel(name)
		local list = {}
		if channel ~= nil then
			for _, source in memberSources(channel) do
				table.insert(list, source.UserId)
			end
		end
		table.sort(list)
		return list
	end

	function text.failAddFor(userId, mode, count)
		if mode ~= "nochat" and mode ~= "error" then
			error('world.text.failAddFor: mode 는 "nochat" 또는 "error"', 2)
		end
		addFailures[userId] = { Mode = mode, Count = count or 1 }
	end

	function text.setAddDelay(seconds)
		addDelay = seconds
	end

	function text.addCalls(userId)
		local list = {}
		for _, call in addCalls do
			if userId == nil or call.UserId == userId then
				table.insert(list, call)
			end
		end
		return list
	end

	function text.log()
		return channelLog
	end

	function text.sendCalls()
		return sendCalls
	end

	function text.clearInjections()
		table.clear(addFailures)
		addDelay = nil
	end

	----- VoiceChatService -----
	world.VoiceChatService = world.newInstance("VoiceChatService", "VoiceChatService")
	services.VoiceChatService = world.VoiceChatService

	local voiceByUser = {}
	local voiceDefault = radioOpts.voiceDefault
	if voiceDefault == nil then
		voiceDefault = true
	end
	local voiceDelay = radioOpts.voiceDelay
	local voiceCalls = {}

	world.VoiceChatService.IsVoiceEnabledForUserIdAsync = function(_self, userId)
		if type(userId) ~= "number" then
			error("IsVoiceEnabledForUserIdAsync: userId 는 숫자여야 한다", 2)
		end
		table.insert(voiceCalls, { UserId = userId, At = world.serverTime })
		if voiceDelay ~= nil and voiceDelay > 0 then
			world.task.wait(voiceDelay)
		end
		local value = voiceByUser[userId]
		if value == nil then
			value = voiceDefault
		end
		if value == "error" then
			error(DEFAULT_FAIL_MESSAGE, 2)
		end
		return value
	end

	local voice = {}
	world.voice = voice

	function voice.setEnabled(userId, value)
		if value ~= true and value ~= false and value ~= "error" then
			error('world.voice.setEnabled: true | false | "error"', 2)
		end
		voiceByUser[userId] = value
	end

	function voice.setDefault(value)
		voiceDefault = value
	end

	function voice.setDelay(seconds)
		voiceDelay = seconds
	end

	function voice.calls(userId)
		local list = {}
		for _, call in voiceCalls do
			if userId == nil or call.UserId == userId then
				table.insert(list, call)
			end
		end
		return list
	end

	function voice.mic(player)
		return player:FindFirstChildWhichIsA("AudioDeviceInput")
	end

	function voice.hasMic(player)
		return voice.mic(player) ~= nil
	end

	function voice.addMic(player)
		local existing = voice.mic(player)
		if existing ~= nil then
			return existing
		end
		local mic = world.newInstance("AudioDeviceInput", "AudioDeviceInput")
		mic.Player = player
		mic.Parent = player
		return mic
	end

	function voice.removeMic(player)
		local mic = voice.mic(player)
		if mic ~= nil then
			mic:Destroy()
		end
	end

	----- 오디오 그래프 읽기 -----
	local audio = {}
	world.audio = audio

	local function walkAudio(visit)
		local function walk(instance)
			for _, child in instance:GetChildren() do
				visit(child)
				walk(child)
			end
		end
		walk(world.workspace)
		walk(world.Players)
	end

	local function collect(filter)
		local list = {}
		walkAudio(function(instance)
			if filter(instance.ClassName) then
				table.insert(list, instance)
			end
		end)
		return list
	end

	function audio.wires()
		return collect(function(class)
			return class == "Wire"
		end)
	end

	function audio.outputs()
		return collect(function(class)
			return class == "AudioDeviceOutput"
		end)
	end

	function audio.equalizers()
		return collect(function(class)
			return class == "AudioEqualizer"
		end)
	end

	function audio.objects()
		return collect(function(class)
			return AUDIO_CLASSES[class] == true
		end)
	end

	function audio.audibleTo(listenerId)
		local wires = audio.wires()
		local heard = {}
		local seen = {}
		local queue = {}
		for _, output in audio.outputs() do
			local owner = output.Player
			if owner ~= nil and owner.UserId == listenerId then
				table.insert(queue, output)
				seen[output] = true
			end
		end
		local index = 1
		while index <= #queue do
			local node = queue[index]
			index += 1
			for _, wire in wires do
				local source = wire.SourceInstance
				if wire.TargetInstance == node and source ~= nil and not seen[source] then
					seen[source] = true
					if source.ClassName == "AudioDeviceInput" then
						local owner = source.Player or source.Parent
						if owner ~= nil and owner.UserId ~= nil then
							table.insert(heard, owner.UserId)
						end
					else
						table.insert(queue, source)
					end
				end
			end
		end
		table.sort(heard)
		return heard
	end

	----- 리모트 도우미 -----
	function world.radioCall(player, remote, ...)
		return world.invoke(player, canonical(remote, loadNames()), ...)
	end

	function world.radioFire(player, remote, ...)
		local name = canonical(remote, loadNames())
		local instance = world.remote(name)
		if instance == nil then
			error("무전 이벤트 대상 없음(Init 전이거나 이름이 틀렸다): " .. tostring(remote), 2)
		end
		local signal = instance.OnServerEvent
		if signal == nil then
			error("RemoteEvent 가 아니다(OnServerEvent 없음): " .. name, 2)
		end
		local yieldsBefore = world.yieldAttempts
		signal:Fire(player, ...)
		if world.flush ~= nil then
			world.flush()
		end
		if world.yieldAttempts ~= yieldsBefore then
			error("서버 이벤트 핸들러가 yield 했다(동기 구간 위반): " .. name, 2)
		end
	end

	function world.radioState(player)
		return world.radioCall(player, REMOTE_GET_STATE)
	end

	function world.radioStates(player)
		local list = {}
		for _, record in world.firedTo(player, REMOTE_STATE) do
			table.insert(list, record.args[1])
		end
		return list
	end

	function world.stepRadio(seconds)
		world.advance(seconds or world.Config.Radio.Service.TickInterval)
	end
end

----------------------------------------------------------------------
-- 클라이언트 설치(ClientWorld.new 가 opts.radio 일 때 서비스 표를 만든 뒤 한 번 부른다).
-- hooks = { newInstance, newSignal, flush, workspace, services(가짜 game:GetService 표), loadShared(name) }
----------------------------------------------------------------------
function RadioWorld.installClient(world, radioOpts, hooks)
	world.radioOpts = radioOpts
	local newInstance = hooks.newInstance
	world.game = hooks.game -- game:GetService("TextChatService") 등을 시험이 직접 불러 볼 수 있다(컨트롤러가 보는 것과 같은 가짜)

	local service = newInstance("TextChatService")
	service.Name = "TextChatService"
	hooks.services.TextChatService = service

	local config = newInstance("ChatInputBarConfiguration")
	config.Name = "ChatInputBarConfiguration"
	config.Parent = service

	-- 가짜 Instance 에는 ChildAdded 가 없어서 이 서비스에만 직접 단다(채널이 늦게 복제되는 것을 컨트롤러가 기다리는 시험용)
	service.ChildAdded = hooks.newSignal()
	service.ChildRemoved = hooks.newSignal()

	local function newChannel(name)
		local channel = newInstance("TextChannel")
		channel.Name = name
		channel.Parent = service
		service.ChildAdded:Fire(channel)
		return channel
	end

	local general = newChannel(GENERAL_NAME)
	config.TargetTextChannel = general
	local targetSets = 0
	config:GetPropertyChangedSignal("TargetTextChannel"):Connect(function()
		targetSets += 1
	end)

	local notifications = {}
	local setCoreFailures = { Count = 0, Message = DEFAULT_FAIL_MESSAGE }
	hooks.services.StarterGui = {
		SetCore = function(_self, name, value)
			if setCoreFailures.Count > 0 then
				setCoreFailures.Count -= 1
				error(setCoreFailures.Message, 2)
			end
			table.insert(notifications, { Name = name, Value = value })
		end,
	}

	local chat = {}
	world.chat = chat

	function chat.channel(name)
		return service:FindFirstChild(name)
	end

	function chat.addChannel(name)
		local existing = chat.channel(name)
		if existing ~= nil then
			return existing
		end
		local channel = newChannel(name)
		hooks.flush()
		return channel
	end

	function chat.removeChannel(name)
		local channel = chat.channel(name)
		if channel ~= nil then
			channel:Destroy()
			service.ChildRemoved:Fire(channel)
			hooks.flush()
		end
	end

	function chat.target()
		return config.TargetTextChannel
	end

	function chat.targetName()
		local target = config.TargetTextChannel
		return target ~= nil and target.Name or nil
	end

	function chat.targetSets()
		return targetSets
	end

	function chat.notifications()
		return notifications
	end

	function chat.failSetCore(count, message)
		setCoreFailures.Count = count or 1
		setCoreFailures.Message = message or DEFAULT_FAIL_MESSAGE
	end

	----- 스냅샷·가짜 서버 응답 -----
	local state = {
		seq = 0,
		snapshot = nil,
		results = {
			[REMOTE_TUNE] = { true, "Ok" },
			[REMOTE_JOIN] = { true, "Ok" },
			[REMOTE_SET_TARGET] = { true, "Ok" },
		},
	}

	function world.radioSnapshot(o)
		o = o or {}
		local access = hooks.loadShared("Data/RadioAccess")
		local faction = o.Faction or "Civilian"
		local info = access.Info[faction]
		local seq = o.Seq
		if seq == nil then
			seq = state.seq + 1
		end
		if isFinite(seq) then
			state.seq = math.max(state.seq, seq)
		end
		local snapshot = {
			Seq = seq,
			Faction = faction,
			Mode = info ~= nil and info.Mode or "Tunable",
			Frequency = nil,
			FrequencyCount = 0,
			ClanSupported = faction ~= "Monster",
			HasClan = false,
			ClanChannels = {},
			ClanChannelId = nil,
			ClanCount = 0,
			Target = nil,
			TargetChannelName = nil,
			Voice = "Yes",
			Transmitting = false,
			Notice = nil,
		}
		for key, value in o do
			snapshot[key] = value
		end
		snapshot.Seq = seq
		return snapshot
	end

	-- Radio.GetState 의 응답: 표(그대로) | 함수(부를 때마다) | false(= nil 응답) | nil(= 호출마다 새 스냅샷)
	function world.setRadioSnapshot(value)
		state.snapshot = value
	end

	function world.setRadioResult(remote, ok, code)
		local name = canonical(remote, hooks.loadShared("Names"))
		if state.results[name] == nil then
			error("world.setRadioResult: Tune · JoinClanChannel · SetTarget 만 된다: " .. tostring(remote), 2)
		end
		state.results[name] = { ok, code }
	end

	function world.fireRadioState(payload)
		world.fire(REMOTE_STATE, payload)
	end

	function world.radioTransmits()
		local list = {}
		for _, record in world.firedServer(REMOTE_TRANSMIT) do
			table.insert(list, record.args[1])
		end
		return list
	end

	-- 창 포커스 상실(Alt-Tab·모바일 앱 백그라운드) 흉내: UserInputService.WindowFocusReleased 를 쏜다. 이때 엔진은 눌려 있던 키·터치의
	-- InputEnded 를 보내지 않는다(뗌이 사라진다). 컨트롤러가 연결을 만들기 전(boot 전)에 신호가 있어야 하므로 설치 때 만든다.
	world.uis.WindowFocusReleased = hooks.newSignal()
	function world.loseFocus()
		world.uis.WindowFocusReleased:Fire()
		hooks.flush()
	end

	function world.setRadioFaction(faction)
		local attr = hooks.loadShared("Names").Attr
		world.player:SetAttribute(attr.Faction, faction)
		hooks.flush()
	end

	function world.setRadioPhase(phase)
		local attr = hooks.loadShared("Names").Attr
		world.player:SetAttribute(attr.SpawnPhase, phase)
		hooks.flush()
	end

	-- world.server 에 직접 넣은 함수가 우선하고(기존 규약), 없는 이름은 앞 단계 부품의 기본 응답에 이어 이 기본 응답이 채운다
	local previous = getmetatable(world.server)
	local previousIndex = previous ~= nil and previous.__index or nil
	setmetatable(world.server, {
		__index = function(self, name)
			if name == REMOTE_GET_STATE then
				return function()
					local value = state.snapshot
					if value == false then
						return nil
					elseif type(value) == "function" then
						return value()
					elseif value ~= nil then
						return value
					end
					return world.radioSnapshot()
				end
			elseif state.results[name] ~= nil then
				return function()
					return state.results[name][1], state.results[name][2]
				end
			end
			if type(previousIndex) == "function" then
				return previousIndex(self, name)
			elseif type(previousIndex) == "table" then
				return previousIndex[name]
			end
			return nil
		end,
	})
end

RadioWorld.REMOTE_GET_STATE = REMOTE_GET_STATE
RadioWorld.REMOTE_STATE = REMOTE_STATE
RadioWorld.REMOTE_TUNE = REMOTE_TUNE
RadioWorld.REMOTE_JOIN = REMOTE_JOIN
RadioWorld.REMOTE_SET_TARGET = REMOTE_SET_TARGET
RadioWorld.REMOTE_TRANSMIT = REMOTE_TRANSMIT
RadioWorld.GENERAL_NAME = GENERAL_NAME

return RadioWorld
