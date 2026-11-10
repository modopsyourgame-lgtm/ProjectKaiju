--!strict
-- [순수] 음성 무전 규칙: 음성 자격 캐시·청취자 고르기·Wire 차이 계산·이퀄라이저 값·송신 시간 초과·객체 이름. 계약: docs/stages/stage-11.md §3.4, 결정 D-297·D-298.
-- require·Roblox 전역 금지. 설정(cfg = Config.Radio.Voice)·시각(now = workspace:GetServerTimeNow())은 인자. 입력 불변·결정적. 외부 값은 오류 없이, 설정 오류(범위 밖 게인 등)만 error.
-- 실제 Roblox 객체(AudioDeviceInput/Output·AudioEqualizer·Wire)를 만들고 지우는 일은 server/Radio/AudioRouter 가 한다. 이 모듈은 '무엇을 만들고 지울지'만 계산한다.
--
-- ■ 음성 자격 캐시(IsVoiceEnabledForUserIdAsync 결과). Cache = 내부 표(UserId → { Enabled: boolean?, CheckedAt: number?, FailedAt: number?, Pending: boolean }).
--     newCache() → Cache.
--     status(cache, userId, now, cfg) → "Yes"|"No"|"Unknown": 마지막 성공 결과가 cfg.EligibilityCacheSeconds + (cfg.EligibilityStaleSeconds 없으면 0) 안이면 그 값(Yes/No), 그렇지 않거나 한 번도 못 받았으면 "Unknown".
--         ※ stale-while-revalidate: TTL(EligibilityCacheSeconds)이 지나면 needsCheck 가 true 가 돼 재조회를 시작하지만, 새 결과가 올 때까지(조회 중·실패 재시도 대기 포함) 마지막 값을 StaleSeconds 동안 계속 쓴다.
--         그래야 만료가 몰려도(여럿이 같은 시각에 접속) 조회 상한 때문에 청취 Wire 가 끊기거나 송신이 NoVoice 로 거절되지 않는다. StaleSeconds 를 넘기면(조회가 계속 실패) 그때야 Unknown. 값은 실패 기록과 무관하게 마지막 '성공' 값이다.
--     needsCheck(cache, userId, now, cfg) → boolean: Pending 이 아니고 (기록 없음, 또는 성공 결과가 EligibilityCacheSeconds 지남, 또는 실패(FailedAt)가 EligibilityRetrySeconds 지남)일 때 true.
--     markPending(cache, userId) / record(cache, userId, ok: boolean, enabled: boolean?, now): ok 가 true 면 Enabled = enabled·CheckedAt = now·FailedAt 지움·Pending 해제. false(예외)면 FailedAt = now·Pending 해제(이전 성공 값은 만료 전까지 유지).
--     forget(cache, userId): 이탈. pendingCount(cache) → number.
-- ■ plan(input) → { Listeners: { number }, Dropped: number }: input = { TalkerId, MemberIds: { number }(대상 채널 멤버 전원), Hearable: { [number]: boolean }(음성 자격 Yes 인 사람), MaxListeners }.
--     청취자 = MemberIds 중 TalkerId 가 아니고 Hearable[id] == true 인 사람(중복 제거), UserId 오름차순으로 MaxListeners 명까지. 나머지는 Dropped 로 센다.
-- ■ diff(current: { [number]: boolean }, desired: { number }) → { Add: { number }, Remove: { number } }: 지금 Wire 가 있는 청취자 집합과 원하는 목록의 차이(각 UserId 오름차순).
-- ■ equalizer(cfg) → { LowGain, MidGain, HighGain, MidRangeMin, MidRangeMax }: cfg.Equalizer 를 검증해 그대로 돌려준 새 표. 게인이 -80~10 밖이거나 MidRange 가 200~20000 밖이거나 Min >= Max 이거나 비유한이면 error(설정 오류).
-- ■ isExpired(startedAt, now, cfg) → boolean: now - startedAt >= cfg.MaxTransmitSeconds.
-- ■ 객체 이름(RadioAudio 폴더 안): outputName(listenerId) = "RadioOut_" .. id, equalizerName(talkerId) = "RadioEq_" .. id, inputWireName(talkerId) = "RadioIn_" .. id, legWireName(talkerId, listenerId) = "RadioLeg_" .. talker .. "_" .. listener.

local RadioVoice = {}

export type Cache = { [number]: { Enabled: boolean?, CheckedAt: number?, FailedAt: number?, Pending: boolean } }
export type VoiceConfig = {
	Enabled: boolean,
	Equalizer: {
		LowGain: number,
		MidGain: number,
		HighGain: number,
		MidRangeMin: number,
		MidRangeMax: number,
	},
	MaxListeners: number,
	MaxTransmitSeconds: number,
	EligibilityCacheSeconds: number,
	EligibilityStaleSeconds: number?, -- 없으면 0(만료 즉시 Unknown)
	EligibilityRetrySeconds: number,
}
export type PlanInput = {
	TalkerId: number,
	MemberIds: { number },
	Hearable: { [number]: boolean },
	MaxListeners: number,
}
export type Plan = { Listeners: { number }, Dropped: number }
export type Diff = { Add: { number }, Remove: { number } }
export type EqualizerValues = {
	LowGain: number,
	MidGain: number,
	HighGain: number,
	MidRangeMin: number,
	MidRangeMax: number,
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local GAIN_MIN, GAIN_MAX = -80, 10 -- AudioEqualizer 게인 범위(dB)
local FREQUENCY_MIN, FREQUENCY_MAX = 200, 20000 -- AudioEqualizer MidRange 범위(Hz)

function RadioVoice.newCache(): Cache
	return {}
end

local function entryOf(cache: Cache, userId: number)
	local entry = cache[userId]
	if entry == nil then
		entry = { Enabled = nil, CheckedAt = nil, FailedAt = nil, Pending = false }
		cache[userId] = entry
	end
	return entry
end

function RadioVoice.status(cache: Cache, userId: number, now: number, cfg: VoiceConfig): string
	local entry = cache[userId]
	if entry == nil or entry.Enabled == nil or entry.CheckedAt == nil then
		return "Unknown"
	end
	-- 재조회 시점은 needsCheck(TTL)가 정하고, 여기서는 마지막 값을 TTL + 유예 시간까지 계속 믿는다
	local usableSeconds = cfg.EligibilityCacheSeconds + (cfg.EligibilityStaleSeconds or 0)
	if now - entry.CheckedAt >= usableSeconds then
		return "Unknown"
	end
	return if entry.Enabled then "Yes" else "No"
end

function RadioVoice.needsCheck(cache: Cache, userId: number, now: number, cfg: VoiceConfig): boolean
	local entry = cache[userId]
	if entry == nil then
		return true
	end
	if entry.Pending then
		return false
	end
	if entry.FailedAt ~= nil then
		return now - entry.FailedAt >= cfg.EligibilityRetrySeconds
	end
	if entry.CheckedAt ~= nil then
		return now - entry.CheckedAt >= cfg.EligibilityCacheSeconds
	end
	return true
end

function RadioVoice.markPending(cache: Cache, userId: number)
	entryOf(cache, userId).Pending = true
end

function RadioVoice.record(cache: Cache, userId: number, ok: boolean, enabled: boolean?, now: number)
	local entry = entryOf(cache, userId)
	entry.Pending = false
	if ok then
		entry.Enabled = enabled == true
		entry.CheckedAt = now
		entry.FailedAt = nil
	else
		entry.FailedAt = now
	end
end

function RadioVoice.forget(cache: Cache, userId: number)
	cache[userId] = nil
end

function RadioVoice.pendingCount(cache: Cache): number
	local count = 0
	for _, entry in cache do
		if entry.Pending then
			count += 1
		end
	end
	return count
end

function RadioVoice.plan(input: PlanInput): Plan
	local seen: { [number]: boolean } = {}
	local eligible: { number } = {}
	for _, id in input.MemberIds do
		if id ~= input.TalkerId and input.Hearable[id] == true and not seen[id] then
			seen[id] = true
			table.insert(eligible, id)
		end
	end
	table.sort(eligible)
	local limit = math.max(0, math.floor(input.MaxListeners))
	local listeners: { number } = {}
	for index = 1, math.min(limit, #eligible) do
		listeners[index] = eligible[index]
	end
	return { Listeners = listeners, Dropped = #eligible - #listeners }
end

function RadioVoice.diff(current: { [number]: boolean }, desired: { number }): Diff
	local wanted: { [number]: boolean } = {}
	local add: { number } = {}
	for _, id in desired do
		if not wanted[id] then
			wanted[id] = true
			if current[id] ~= true then
				table.insert(add, id)
			end
		end
	end
	local remove: { number } = {}
	for id, present in current do
		if present == true and not wanted[id] then
			table.insert(remove, id)
		end
	end
	table.sort(add)
	table.sort(remove)
	return { Add = add, Remove = remove }
end

local function checkRange(label: string, value: any, low: number, high: number)
	if not isFinite(value) or value < low or value > high then
		error(string.format("RadioVoice.equalizer: %s 는 %d~%d 의 유한한 숫자여야 한다", label, low, high))
	end
end

function RadioVoice.equalizer(cfg: VoiceConfig): EqualizerValues
	local eq = cfg.Equalizer
	checkRange("LowGain", eq.LowGain, GAIN_MIN, GAIN_MAX)
	checkRange("MidGain", eq.MidGain, GAIN_MIN, GAIN_MAX)
	checkRange("HighGain", eq.HighGain, GAIN_MIN, GAIN_MAX)
	checkRange("MidRangeMin", eq.MidRangeMin, FREQUENCY_MIN, FREQUENCY_MAX)
	checkRange("MidRangeMax", eq.MidRangeMax, FREQUENCY_MIN, FREQUENCY_MAX)
	if eq.MidRangeMin >= eq.MidRangeMax then
		error("RadioVoice.equalizer: MidRangeMin 은 MidRangeMax 보다 작아야 한다")
	end
	return {
		LowGain = eq.LowGain,
		MidGain = eq.MidGain,
		HighGain = eq.HighGain,
		MidRangeMin = eq.MidRangeMin,
		MidRangeMax = eq.MidRangeMax,
	}
end

function RadioVoice.isExpired(startedAt: number, now: number, cfg: VoiceConfig): boolean
	return now - startedAt >= cfg.MaxTransmitSeconds
end

function RadioVoice.outputName(listenerId: number): string
	return "RadioOut_" .. listenerId
end

function RadioVoice.equalizerName(talkerId: number): string
	return "RadioEq_" .. talkerId
end

function RadioVoice.inputWireName(talkerId: number): string
	return "RadioIn_" .. talkerId
end

function RadioVoice.legWireName(talkerId: number, listenerId: number): string
	return "RadioLeg_" .. talkerId .. "_" .. listenerId
end

return RadioVoice
