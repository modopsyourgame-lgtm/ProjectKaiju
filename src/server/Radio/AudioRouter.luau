--!strict
-- [Roblox · 서버] AudioRouter: 음성 무전의 오디오 객체(청취자별 AudioDeviceOutput · 송신 중 AudioEqualizer · Wire)를 만들고 지운다.
-- 계약: docs/stages/stage-11.md §3.7, 결정 D-298. 사양: "음성: VoiceChatService UseAudioApi를 사용한다. 근거리 음성은 유지하고, 무전 송신 키를 누르는 동안만 같은 주파수 전원에게 거리 무관하게 전달한다(무전 느낌의 이퀄라이저 적용)."
-- Services 폴더 밖이라 서비스로 자동 로드되지 않는다(RadioService 가 읽어 쓴다). '누구에게 들려줄지'는 RadioService 가 장부와 RadioVoice.plan 으로 정하고, 여기서는 그 목록을 엔진 객체로 옮긴다.
--
-- 배선: 송신자의 AudioDeviceInput(마이크, Player 의 자식) → Wire → AudioEqualizer → 청취자마다 Wire → 그 사람의 AudioDeviceOutput(Player = 청취자).
-- 근거리 음성(엔진 기본 배선)은 건드리지 않는다. 모든 객체는 Workspace.RadioAudio 폴더 아래(처음 필요할 때 만든다 — Workspace.Map 밖이라 맵 재생성에 지워지지 않는다).
-- ★ 부모 위치는 이 모듈 한 곳(folder 함수)이다. 게시 후 계정 2개로 확인해 안 들리면 부모를 Player 아래로 한 줄 바꾼다(계약 위험 ①).
-- 모든 객체는 속성을 정한 뒤 Parent 를 마지막에 지정한다. Wire.SourceName/TargetName 은 기본값(Output/Input)을 쓴다.
--
-- 사용: local router = AudioRouter.new({ Workspace = workspace, Players = Players, Config = Config.Radio, Log = Log })
--   findMic(player): AudioDeviceInput? · ensureOutput(player): boolean · removeOutput(userId) · hasOutput(userId): boolean
--   start(talker: Player, listenerIds: { number }): boolean(마이크가 없거나 객체 생성이 실패하면 false, 만든 것은 지운다) · reconcile(talkerId, desiredListenerIds) · stop(talkerId)(두 번 불러도 안전)
--   isActive(talkerId): boolean · listenersOf(talkerId): { number } · counts(): { Outputs, Equalizers, Wires }

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local RadioVoice = require(Shared:WaitForChild("Logic"):WaitForChild("RadioVoice"))

local AudioRouter = {}

local LOG_TAG = "Radio"
local CLASS_MIC = "AudioDeviceInput"

export type Deps = {
	Workspace: any,
	Players: any, -- 계약 시그니처(청취자 존재 확인은 RadioService 의 장부가 한다 — 이 모듈은 읽지 않는다)
	Config: any, -- Config.Radio(전체)
	Log: any,
}

export type Counts = { Outputs: number, Equalizers: number, Wires: number }

export type Router = {
	findMic: (player: Player) -> any?,
	ensureOutput: (player: Player) -> boolean,
	removeOutput: (userId: number) -> (),
	hasOutput: (userId: number) -> boolean,
	start: (talker: Player, listenerIds: { number }) -> boolean,
	reconcile: (talkerId: number, desiredListenerIds: { number }) -> (),
	stop: (talkerId: number) -> (),
	isActive: (talkerId: number) -> boolean,
	listenersOf: (talkerId: number) -> { number },
	counts: () -> Counts,
}

type Session = {
	Equalizer: any,
	Input: any,
	Legs: { [number]: any }, -- 청취자 UserId → Wire
}

-- MidRange 값. Roblox 에는 NumberRange 전역이 있다. 없는 환경(Lune 가짜 세계)에서는 같은 필드(Min·Max)의 표로 대신한다.
local function makeRange(minimum: number, maximum: number): any
	local ctor: any = NumberRange
	if ctor ~= nil then
		return ctor.new(minimum, maximum)
	end
	return { Min = minimum, Max = maximum }
end

local function isAlive(instance: any): boolean
	return instance ~= nil and instance.Parent ~= nil
end

function AudioRouter.new(deps: Deps): Router
	local workspaceService = deps.Workspace
	local voiceConfig = deps.Config.Voice
	local log = deps.Log

	local outputs: { [number]: any } = {}
	local sessions: { [number]: Session } = {}
	local audioFolder: any = nil

	-- Workspace.RadioAudio (처음 필요할 때 만든다)
	local function folder(): any
		if audioFolder ~= nil and audioFolder.Parent ~= nil then
			return audioFolder
		end
		local existing = workspaceService:FindFirstChild(Names.Folder.RadioAudio)
		if existing == nil then
			local made = Instance.new("Folder")
			made.Name = Names.Folder.RadioAudio
			made.Parent = workspaceService
			existing = made
		end
		audioFolder = existing
		return existing
	end

	local function findMic(player: Player): any?
		return player:FindFirstChildWhichIsA(CLASS_MIC)
	end

	local function newWire(name: string, source: any, target: any): any
		local wire = Instance.new("Wire")
		wire.Name = name
		wire.SourceInstance = source
		wire.TargetInstance = target
		wire.Parent = folder()
		return wire
	end

	local function destroyLeg(session: Session, listenerId: number)
		local wire = session.Legs[listenerId]
		session.Legs[listenerId] = nil
		if wire ~= nil then
			wire:Destroy()
		end
	end

	local function addLeg(talkerId: number, session: Session, listenerId: number): boolean
		local output = outputs[listenerId]
		if not isAlive(output) then
			return false -- 청취자 출력이 아직 없다(자격 확인 중 등): 건너뛰고 다음 조정 때 다시 본다
		end
		local ok, wire = pcall(newWire, RadioVoice.legWireName(talkerId, listenerId), session.Equalizer, output)
		if not ok then
			log.warn(LOG_TAG, "청취자 Wire 생성 실패 %d → %d: %s", talkerId, listenerId, tostring(wire))
			return false
		end
		session.Legs[listenerId] = wire
		return true
	end

	local function ensureOutput(player: Player): boolean
		local existing = outputs[player.UserId]
		if isAlive(existing) then
			return true
		end
		local ok, err = pcall(function()
			local output = Instance.new("AudioDeviceOutput")
			output.Name = RadioVoice.outputName(player.UserId)
			output.Player = player
			output.Parent = folder()
			outputs[player.UserId] = output
		end)
		if not ok then
			log.warn(LOG_TAG, "AudioDeviceOutput 생성 실패 %s: %s", player.Name, tostring(err))
			return false
		end
		return true
	end

	local function removeOutput(userId: number)
		-- 이 청취자에게 가던 Wire 도 같이 지운다(끊어진 Wire 를 남기지 않는다)
		for _, session in sessions do
			destroyLeg(session, userId)
		end
		local output = outputs[userId]
		outputs[userId] = nil
		if output ~= nil then
			output:Destroy()
		end
	end

	local function stop(talkerId: number)
		local session = sessions[talkerId]
		if session == nil then
			return
		end
		sessions[talkerId] = nil
		for listenerId in session.Legs do
			destroyLeg(session, listenerId)
		end
		if session.Input ~= nil then
			session.Input:Destroy()
		end
		if session.Equalizer ~= nil then
			session.Equalizer:Destroy()
		end
	end

	local function start(talker: Player, listenerIds: { number }): boolean
		local talkerId = talker.UserId
		if sessions[talkerId] ~= nil then
			return true -- 이미 송신 중(멱등): 청취자는 reconcile 이 맞춘다
		end
		local mic = findMic(talker)
		if mic == nil then
			return false
		end
		local values = RadioVoice.equalizer(voiceConfig)
		local session: Session = { Equalizer = nil, Input = nil, Legs = {} }
		local ok, err = pcall(function()
			local equalizer = Instance.new("AudioEqualizer")
			equalizer.Name = RadioVoice.equalizerName(talkerId)
			equalizer.LowGain = values.LowGain
			equalizer.MidGain = values.MidGain
			equalizer.HighGain = values.HighGain
			equalizer.MidRange = makeRange(values.MidRangeMin, values.MidRangeMax)
			equalizer.Parent = folder()
			session.Equalizer = equalizer
			session.Input = newWire(RadioVoice.inputWireName(talkerId), mic, equalizer)
		end)
		if not ok then
			log.warn(LOG_TAG, "송신 객체 생성 실패 %s: %s", talker.Name, tostring(err))
			sessions[talkerId] = session
			stop(talkerId) -- 만든 것은 지운다
			return false
		end
		sessions[talkerId] = session
		for _, listenerId in listenerIds do
			if listenerId ~= talkerId then
				addLeg(talkerId, session, listenerId)
			end
		end
		return true
	end

	local function listenersOf(talkerId: number): { number }
		local list = {}
		local session = sessions[talkerId]
		if session ~= nil then
			for listenerId in session.Legs do
				table.insert(list, listenerId)
			end
		end
		table.sort(list)
		return list
	end

	local function reconcile(talkerId: number, desiredListenerIds: { number })
		local session = sessions[talkerId]
		if session == nil then
			return
		end
		-- 밖에서 지워졌거나 끊어진 Wire 는 현재 집합에서 뺀다(다시 만들 수 있게)
		local current: { [number]: boolean } = {}
		for listenerId, wire in session.Legs do
			if isAlive(wire) then
				current[listenerId] = true
			else
				session.Legs[listenerId] = nil
			end
		end
		local diff = RadioVoice.diff(current, desiredListenerIds)
		for _, listenerId in diff.Remove do
			destroyLeg(session, listenerId)
		end
		for _, listenerId in diff.Add do
			if listenerId ~= talkerId then
				addLeg(talkerId, session, listenerId)
			end
		end
	end

	local function counts(): Counts
		local outputCount, equalizers, wires = 0, 0, 0
		for _, output in outputs do
			if isAlive(output) then
				outputCount += 1
			end
		end
		for _, session in sessions do
			if session.Equalizer ~= nil then
				equalizers += 1
			end
			if session.Input ~= nil then
				wires += 1
			end
			for _ in session.Legs do
				wires += 1
			end
		end
		return { Outputs = outputCount, Equalizers = equalizers, Wires = wires }
	end

	return {
		findMic = findMic,
		ensureOutput = ensureOutput,
		removeOutput = removeOutput,
		hasOutput = function(userId: number): boolean
			return isAlive(outputs[userId])
		end,
		start = start,
		reconcile = reconcile,
		stop = stop,
		isActive = function(talkerId: number): boolean
			return sessions[talkerId] ~= nil
		end,
		listenersOf = listenersOf,
		counts = counts,
	}
end

return AudioRouter
