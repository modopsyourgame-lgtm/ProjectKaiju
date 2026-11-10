--!strict
-- [순수] 무전 요청 검증 순서(주파수 맞추기·클랜 채널 참가·대상 선택·송신 시작). 계약: docs/stages/stage-11.md §3.2, 결정 D-292·D-294·D-296.
-- require·Roblox 전역 금지. 입력은 서버가 모은 값뿐이다(클라이언트가 보낸 값은 `any` 로 받아 모양부터 검사). 외부 값은 코드로 돌려주고 오류를 던지지 않는다. 입력 불변·결정적.
-- 서비스(RadioService)와 시험이 같은 함수를 부른다. 코드 값은 Code 표(= Config.Strings.Radio.Results 의 키, radio_config.spec 가 Throttled·Error 를 뺀 일치를 검사).
--
-- access = Data/RadioAccess(Info[진영].Mode: "None"|"Fixed"|"Tunable"). 진영이 nil 이거나 Info 에 없으면 Mode "None"(= WrongFaction).
--
-- ■ checkTune(input) → Code: input = { Faction: string?, Frequency: any, FrequencyCfg: RadioFrequency.Config, Access }. Frequency == nil 은 '끊기'.
--     순서: Invalid(Frequency 가 nil 이 아닌데 유한한 정수·범위·격자를 만족하지 않음 — RadioFrequency.isValid 와 같은 판정을 이 모듈 안에서 다시 한다(require 금지)) → WrongFaction(Mode None) → Fixed(Mode Fixed: 군인은 맞추기·끊기 모두 불가) →
--     Reserved(Frequency == FrequencyCfg.Military) → Ok.
-- ■ checkJoinClan(input) → Code: input = { Faction: string?, ClanRadioFactions: { [string]: boolean }(= Config.Clan.RadioFactions), ActiveClanId: string?, ChannelId: any, Channels: { { Id: string } }(= ClanService.getChannels(ActiveClanId), 클랜이 없으면 {}), Access }.
--     ChannelId == nil 은 '나가기'. 순서: Invalid(ChannelId 가 nil 도 문자열도 아님) → WrongFaction(Mode None 이거나 ClanRadioFactions[Faction] ~= true) → (ChannelId == nil 이면 Ok) → NoClan(ActiveClanId == nil) → NoChannel(Channels 에 Id 가 없음) → Ok.
-- ■ checkTarget(input) → Code: input = { Faction: string?, Target: any, Targets: { string }(= Data/RadioAccess.Targets), Has: { Frequency: boolean, Clan: boolean }, Access }.
--     순서: Invalid(Target 이 Targets 에 없는 문자열) → WrongFaction(Mode None) → NoTarget(Has[Target] 가 false) → Ok.
-- ■ checkTransmit(input) → Code (송신 '시작'만. 떼기는 언제나 허용): input = { Faction: string?, Access, Phase: string?, AlivePhase: string, VoiceEnabled: boolean(Config.Radio.Voice.Enabled 와 Debug.Radio.DisableVoice 반영 결과),
--       Voice: "Yes"|"No"|"Unknown", HasMic: boolean(송신자 AudioDeviceInput 이 있다), TargetKey: string?(RadioLedger.targetKeyOf), IsTransmitting: boolean, ActiveTransmitters: number, MaxConcurrent: number }.
--     순서: WrongFaction → NotAlive(Phase ~= AlivePhase) → NoTarget(TargetKey == nil) → NoVoice(VoiceEnabled 거짓 또는 Voice ~= "Yes" — '확인 중'도 거절) → NoMic(HasMic 거짓) →
--     Congested(IsTransmitting 이 아닌데 ActiveTransmitters >= MaxConcurrent) → Ok. 이미 송신 중이면 (Congested 건너뜀) Ok(멱등).

local RadioRules = {}

local Code = {
	Ok = "Ok",
	Invalid = "Invalid",
	WrongFaction = "WrongFaction",
	Fixed = "Fixed",
	Reserved = "Reserved",
	NoClan = "NoClan",
	NoChannel = "NoChannel",
	NoTarget = "NoTarget",
	NotAlive = "NotAlive",
	NoVoice = "NoVoice",
	NoMic = "NoMic",
	Congested = "Congested",
	Failed = "Failed", -- 서비스 전용(채널 생성 실패 등 내부 오류). 이 모듈의 check 함수는 돌려주지 않는다
}
RadioRules.Code = Code

export type Access = { Info: { [string]: { Mode: string } } }
export type Channel = { Id: string }
export type FrequencyCfg = { Min: number, Max: number, Step: number, Military: number }
export type TuneInput = { Faction: string?, Frequency: any, FrequencyCfg: FrequencyCfg, Access: Access }
export type JoinClanInput = {
	Faction: string?,
	ClanRadioFactions: { [string]: boolean },
	ActiveClanId: string?,
	ChannelId: any,
	Channels: { Channel },
	Access: Access,
}
export type TargetInput = {
	Faction: string?,
	Target: any,
	Targets: { string },
	Has: { Frequency: boolean, Clan: boolean },
	Access: Access,
}
export type TransmitInput = {
	Faction: string?,
	Access: Access,
	Phase: string?,
	AlivePhase: string,
	VoiceEnabled: boolean,
	Voice: string,
	HasMic: boolean,
	TargetKey: string?,
	IsTransmitting: boolean,
	ActiveTransmitters: number,
	MaxConcurrent: number,
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- RadioFrequency.isValid 와 같은 판정(순수 모듈끼리 require 하지 않는다)
local function isValidFrequency(cfg: FrequencyCfg, value: any): boolean
	if not isFinite(value) then
		return false
	end
	if value ~= math.floor(value) then
		return false
	end
	if value < cfg.Min or value > cfg.Max then
		return false
	end
	return (value - cfg.Min) % cfg.Step == 0
end

-- 진영의 무전 사용 방식("None" | "Fixed" | "Tunable"). 진영이 nil 이거나 표에 없으면 "None".
local function modeOf(access: Access, faction: string?): string
	if faction == nil then
		return "None"
	end
	local info = access.Info[faction]
	if info == nil then
		return "None"
	end
	return info.Mode
end

function RadioRules.checkTune(input: TuneInput): string
	local frequency = input.Frequency
	if frequency ~= nil and not isValidFrequency(input.FrequencyCfg, frequency) then
		return Code.Invalid
	end
	local mode = modeOf(input.Access, input.Faction)
	if mode == "None" then
		return Code.WrongFaction
	end
	if mode == "Fixed" then
		return Code.Fixed
	end
	if frequency ~= nil and frequency == input.FrequencyCfg.Military then
		return Code.Reserved
	end
	return Code.Ok
end

function RadioRules.checkJoinClan(input: JoinClanInput): string
	local channelId = input.ChannelId
	if channelId ~= nil and type(channelId) ~= "string" then
		return Code.Invalid
	end
	if modeOf(input.Access, input.Faction) == "None" then
		return Code.WrongFaction
	end
	local faction = input.Faction
	if faction == nil or input.ClanRadioFactions[faction] ~= true then
		return Code.WrongFaction
	end
	if channelId == nil then
		return Code.Ok
	end
	if input.ActiveClanId == nil then
		return Code.NoClan
	end
	for _, channel in input.Channels do
		if channel.Id == channelId then
			return Code.Ok
		end
	end
	return Code.NoChannel
end

function RadioRules.checkTarget(input: TargetInput): string
	local target = input.Target
	if type(target) ~= "string" or table.find(input.Targets, target) == nil then
		return Code.Invalid
	end
	if modeOf(input.Access, input.Faction) == "None" then
		return Code.WrongFaction
	end
	if (input.Has :: { [string]: boolean })[target] ~= true then
		return Code.NoTarget
	end
	return Code.Ok
end

function RadioRules.checkTransmit(input: TransmitInput): string
	if modeOf(input.Access, input.Faction) == "None" then
		return Code.WrongFaction
	end
	if input.Phase ~= input.AlivePhase then
		return Code.NotAlive
	end
	if input.TargetKey == nil then
		return Code.NoTarget
	end
	if not input.VoiceEnabled or input.Voice ~= "Yes" then
		return Code.NoVoice
	end
	if not input.HasMic then
		return Code.NoMic
	end
	if not input.IsTransmitting and input.ActiveTransmitters >= input.MaxConcurrent then
		return Code.Congested
	end
	return Code.Ok
end

return RadioRules
