--!nonstrict
--# selene: allow(multiple_statements)
-- 이유: 검사·변이 표를 한 줄 한 사례로 압축해 쓴 구역이라 한 줄에 문장이 여럿이다(800줄 상한).
-- 11단계 radio-logic 변이 시험(계약 §9): 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
-- 대상: 번호 경계·격자·군 번호 건너뜀·Wrap·입력 파싱 / 검증 순서(Invalid → WrongFaction → Fixed → Reserved …)·송신 거절 순서·Congested / 장부(멱등·Fixed·송신 자동 끊김·사망 정책·이탈 정리·정렬) /
-- 음성 자격 캐시 만료 경계·청취자 상한·본인 제외·Wire 차이·이퀄라이저 범위·송신 시간 초과 / UI(Seq 채택·버튼 상태 순서·누름 길이 경계·격자 탐색·결과 메시지 창).
-- 각 검사(check)는 모듈을 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다(오류로 죽는 것도 실패로 센다).
-- 시험이 쓰는 설정 표는 이 파일 안의 고정값이다(Config 를 조정해도 변이 시험이 깨지지 않게). 검사 표는 한 줄에 한 사례라 stylua 서식에서 뺀다.
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local LOGIC = "src/shared/Logic/"
	local Access = t.load("shared/Data/RadioAccess")
	local Strings = t.load("shared/Config/Strings")

	-- stylua: ignore start
	local function same(a, b)
		if type(a) ~= "table" or type(b) ~= "table" then return a == b end
		for key, value in a do if not same(value, b[key]) then return false end end
		for key in b do if a[key] == nil then return false end end
		return true
	end
	-- { { 실제값, 기대값 } } 가 모두 같은가
	local function all(list)
		for _, pair in list do if not same(pair[1], pair[2]) then return false end end
		return true
	end
	local function brief(changes)
		local out = {}
		for _, c in changes do table.insert(out, c.Kind .. ":" .. tostring(c.Key) .. ":" .. tostring(c.Reason)) end
		return out
	end

	---------------------------------------------------------------------- RadioFrequency
	local FC = { Min = 100, Max = 999, Step = 1, Military = 150, CivilianStart = 300, Wrap = true, MaxDigits = 3 }
	local FG = { Min = 100, Max = 995, Step = 5, Military = 150, CivilianStart = 300, Wrap = true, MaxDigits = 3 }
	local FS = { Min = 10, Max = 99, Step = 1, Military = 15, CivilianStart = 30, Wrap = true, MaxDigits = 3 }
	local FN = { Min = 100, Max = 999, Step = 1, Military = 150, CivilianStart = 300, Wrap = false, MaxDigits = 3 }
	local freqChecks = {
		valid = function(M) return all({ { M.isValid(FC, 100), true }, { M.isValid(FC, 999), true }, { M.isValid(FC, 99), false }, { M.isValid(FC, 1000), false }, { M.isValid(FC, 300.5), false }, { M.isValid(FG, 105), true }, { M.isValid(FG, 104), false }, { M.isValid(FC, "300"), false }, { M.isValid(FC, 0 / 0), false }, { M.isReserved(FC, 150), true }, { M.isReserved(FC, 151), false } }) end,
		step = function(M)
			local bad = pcall(M.step, FC, 300, 0)
			return not bad and all({ { M.step(FC, nil, 1), 300 }, { M.step(FC, nil, -1), 300 }, { M.step(FC, 5, 1), 300 }, { M.step(FC, 300, 1), 301 }, { M.step(FC, 300, -1), 299 }, { M.step(FC, 300, 10), 310 }, { M.step(FC, 300, -25), 275 }, { M.step(FG, 300, 1), 305 } })
		end,
		wrap = function(M) return all({ { M.step(FC, 999, 1), 100 }, { M.step(FC, 100, -1), 999 }, { M.step(FC, 999, 2), 101 }, { M.step(FG, 995, 1), 100 }, { M.step(FN, 999, 1), 999 }, { M.step(FN, 100, -1), 100 }, { M.step(FN, 998, 5), 999 } }) end,
		military = function(M) return all({ { M.step(FC, 149, 1), 151 }, { M.step(FC, 151, -1), 149 }, { M.step(FC, 150, 1), 151 }, { M.step(FC, 150, -1), 149 }, { M.step({ Min = 150, Max = 150, Step = 1, Military = 150, CivilianStart = 150, Wrap = true, MaxDigits = 3 }, 150, 1), 150 } }) end,
		parse = function(M) return all({ { M.parse(FC, "300"), 300 }, { M.parse(FC, " 300 "), 300 }, { M.parse(FC, "150"), 150 }, { M.parse(FC, "100"), 100 }, { M.parse(FC, "999"), 999 }, { M.parse(FC, "+300"), nil }, { M.parse(FC, "-300"), nil }, { M.parse(FC, "3.0"), nil }, { M.parse(FC, ""), nil }, { M.parse(FC, "   "), nil }, { M.parse(FC, "1000"), nil }, { M.parse(FC, "99"), nil }, { M.parse(FC, "030"), nil }, { M.parse(FC, "0300"), nil }, { M.parse(FS, "+30"), nil }, { M.parse(FS, "30"), 30 }, { M.parse(FC, "3 00"), nil }, { M.parse(FC, 300), nil }, { M.parse(FG, "104"), nil } }) end,
	}

	---------------------------------------------------------------------- RadioRules
	local RCFG = { Min = 100, Max = 999, Step = 1, Military = 150 }
	local CLANS = { Civilian = true, Military = true }
	local function tuneOf(M, faction, frequency) return M.checkTune({ Faction = faction, Frequency = frequency, FrequencyCfg = RCFG, Access = Access }) end
	local function joinOf(M, o)
		local input = { Faction = "Civilian", ClanRadioFactions = CLANS, ActiveClanId = "C1", ChannelId = "a", Channels = { { Id = "a" }, { Id = "b" } }, Access = Access }
		for key, value in o do input[key] = if value == "<nil>" then nil else value end
		return M.checkJoinClan(input)
	end
	local function targetOf(M, faction, target, has) return M.checkTarget({ Faction = faction, Target = target, Targets = Access.Targets, Has = has or { Frequency = true, Clan = true }, Access = Access }) end
	local function xmitOf(M, o)
		local input = { Faction = "Civilian", Access = Access, Phase = "Alive", AlivePhase = "Alive", VoiceEnabled = true, Voice = "Yes", HasMic = true, TargetKey = "F300", IsTransmitting = false, ActiveTransmitters = 0, MaxConcurrent = 8 }
		for key, value in o do input[key] = if value == "<nil>" then nil else value end
		return M.checkTransmit(input)
	end
	local rulesChecks = {
		tune = function(M) return all({ { tuneOf(M, "Civilian", 300), "Ok" }, { tuneOf(M, "Civilian", nil), "Ok" }, { tuneOf(M, "Civilian", 100), "Ok" }, { tuneOf(M, "Civilian", 999), "Ok" }, { tuneOf(M, "Civilian", 150), "Reserved" }, { tuneOf(M, "Civilian", 99), "Invalid" }, { tuneOf(M, "Civilian", 1000), "Invalid" }, { tuneOf(M, "Civilian", 300.5), "Invalid" }, { tuneOf(M, "Civilian", "300"), "Invalid" }, { tuneOf(M, "Civilian", 0 / 0), "Invalid" } }) end,
		tuneGrid = function(M) return all({ { M.checkTune({ Faction = "Civilian", Frequency = 104, FrequencyCfg = { Min = 100, Max = 999, Step = 5, Military = 150 }, Access = Access }), "Invalid" }, { M.checkTune({ Faction = "Civilian", Frequency = 105, FrequencyCfg = { Min = 100, Max = 999, Step = 5, Military = 150 }, Access = Access }), "Ok" } }) end,
		tuneOrder = function(M) return all({ { tuneOf(M, "Military", 300), "Fixed" }, { tuneOf(M, "Military", nil), "Fixed" }, { tuneOf(M, "Military", 150), "Fixed" }, { tuneOf(M, "Monster", 300), "WrongFaction" }, { tuneOf(M, "Monster", nil), "WrongFaction" }, { tuneOf(M, nil, 300), "WrongFaction" }, { tuneOf(M, "Alien", 300), "WrongFaction" }, { tuneOf(M, "Monster", 99), "Invalid" }, { tuneOf(M, "Military", 99), "Invalid" } }) end,
		join = function(M) return all({ { joinOf(M, {}), "Ok" }, { joinOf(M, { Faction = "Military" }), "Ok" }, { joinOf(M, { ChannelId = "<nil>" }), "Ok" }, { joinOf(M, { ChannelId = "<nil>", ActiveClanId = "<nil>", Channels = {} }), "Ok" }, { joinOf(M, { ChannelId = 5 }), "Invalid" }, { joinOf(M, { ActiveClanId = "<nil>" }), "NoClan" }, { joinOf(M, { ChannelId = "z" }), "NoChannel" }, { joinOf(M, { ChannelId = "" }), "NoChannel" } }) end,
		joinFaction = function(M) return all({ { joinOf(M, { Faction = "Monster" }), "WrongFaction" }, { joinOf(M, { Faction = "<nil>" }), "WrongFaction" }, { joinOf(M, { Faction = "Monster", ChannelId = "<nil>" }), "WrongFaction" }, { joinOf(M, { Faction = "Civilian", ClanRadioFactions = { Military = true } }), "WrongFaction" }, { joinOf(M, { Faction = "Monster", ChannelId = 5 }), "Invalid" } }) end,
		target = function(M) return all({ { targetOf(M, "Civilian", "Frequency"), "Ok" }, { targetOf(M, "Civilian", "Both"), "Invalid" }, { targetOf(M, "Civilian", 5), "Invalid" }, { targetOf(M, "Monster", "Frequency"), "WrongFaction" }, { targetOf(M, "Monster", "Nope"), "Invalid" }, { targetOf(M, "Civilian", "Frequency", { Frequency = false, Clan = true }), "NoTarget" }, { targetOf(M, "Civilian", "Clan", { Frequency = true, Clan = false }), "NoTarget" } }) end,
		transmit = function(M) return all({ { xmitOf(M, {}), "Ok" }, { xmitOf(M, { Faction = "Monster" }), "WrongFaction" }, { xmitOf(M, { Phase = "Dead" }), "NotAlive" }, { xmitOf(M, { TargetKey = "<nil>" }), "NoTarget" }, { xmitOf(M, { VoiceEnabled = false }), "NoVoice" }, { xmitOf(M, { Voice = "No" }), "NoVoice" }, { xmitOf(M, { Voice = "Unknown" }), "NoVoice" }, { xmitOf(M, { HasMic = false }), "NoMic" } }) end,
		congested = function(M) return all({ { xmitOf(M, { ActiveTransmitters = 7 }), "Ok" }, { xmitOf(M, { ActiveTransmitters = 8 }), "Congested" }, { xmitOf(M, { ActiveTransmitters = 9 }), "Congested" }, { xmitOf(M, { ActiveTransmitters = 8, IsTransmitting = true }), "Ok" } }) end,
		transmitOrder = function(M) return all({ { xmitOf(M, { Faction = "Monster", Phase = "Dead", TargetKey = "<nil>", Voice = "No", HasMic = false, ActiveTransmitters = 9 }), "WrongFaction" }, { xmitOf(M, { Phase = "Dead", TargetKey = "<nil>", Voice = "No", HasMic = false, ActiveTransmitters = 9 }), "NotAlive" }, { xmitOf(M, { TargetKey = "<nil>", Voice = "No", HasMic = false, ActiveTransmitters = 9 }), "NoTarget" }, { xmitOf(M, { Voice = "No", HasMic = false, ActiveTransmitters = 9 }), "NoVoice" }, { xmitOf(M, { HasMic = false, ActiveTransmitters = 9 }), "NoMic" } }) end,
	}

	---------------------------------------------------------------------- RadioLedger
	local LCFG = { Frequency = { Military = 150 }, Death = { KeepFrequency = true, KeepClanChannel = true } }
	local LCFG_LOSE = { Frequency = { Military = 150 }, Death = { KeepFrequency = false, KeepClanChannel = false } }
	local function ledgerWith(M, id, faction) local l = M.new(); M.setFaction(l, LCFG, Access, id, faction); return l end
	local function both(M) local l = ledgerWith(M, 1, "Civilian"); M.tune(l, 1, 300); M.joinClan(l, 1, "A", "c1"); return l end
	local ledgerChecks = {
		faction = function(M)
			local l = M.new()
			local mil = M.setFaction(l, LCFG, Access, 1, "Military")
			local ok1 = all({ { brief(mil), { "Joined:F150:nil", "Target:F150:nil" } }, { M.setFaction(l, LCFG, Access, 1, "Military"), {} }, { M.get(l, 1).FrequencyFixed, true }, { M.setFaction(l, LCFG, Access, 2, "Civilian"), {} }, { M.setFaction(l, LCFG, Access, 3, "Monster"), {} } })
			local back = M.setFaction(l, LCFG, Access, 1, "Civilian")
			return ok1 and all({ { brief(back), { "Left:F150:Faction", "Target:nil:nil" } }, { M.get(l, 1).FrequencyFixed, false }, { M.get(l, 1).Frequency, nil }, { M.memberCount(l, "F150"), 0 } })
		end,
		switchCleans = function(M)
			local l = both(M); M.setTarget(l, 1, "Clan"); M.beginTransmit(l, 1, 5)
			return all({ { brief(M.setFaction(l, LCFG, Access, 1, "Military")), { "Left:F300:Faction", "Left:C:A/c1:Faction", "Joined:F150:nil", "TransmitStopped:C:A/c1:Faction", "Target:F150:nil" } }, { M.keysOf(l, 1), { "F150" } }, { M.isTransmitting(l, 1), false } })
		end,
		tune = function(M)
			local l = ledgerWith(M, 1, "Civilian")
			return all({ { brief(M.tune(l, 1, 300)), { "Joined:F300:nil", "Target:F300:nil" } }, { M.tune(l, 1, 300), {} }, { brief(M.tune(l, 1, 400)), { "Left:F300:Tune", "Joined:F400:nil" } }, { M.membersOf(l, "F300"), {} }, { brief(M.tune(l, 1, nil)), { "Left:F400:Tune", "Target:nil:nil" } }, { M.tune(l, 1, nil), {} }, { M.tune(l, 99, 300), {} } })
		end,
		tuneFixed = function(M)
			local l = ledgerWith(M, 1, "Military")
			return all({ { M.tune(l, 1, 300), {} }, { M.tune(l, 1, nil), {} }, { M.get(l, 1).Frequency, 150 } })
		end,
		targetFallback = function(M)
			local l = both(M)
			return all({ { M.targetKeyOf(l, 1), "F300" }, { brief(M.tune(l, 1, nil)), { "Left:F300:Tune", "Target:C:A/c1:nil" } }, { M.get(l, 1).Target, "Clan" } })
		end,
		cutTune = function(M)
			local l = both(M); M.beginTransmit(l, 1, 5)
			local first = brief(M.tune(l, 1, 400))
			local l2 = both(M); M.beginTransmit(l2, 1, 5)
			return all({ { first, { "Left:F300:Tune", "Joined:F400:nil", "TransmitStopped:F300:Tune" } }, { M.isTransmitting(l, 1), false }, { brief(M.tune(l2, 1, nil)), { "Left:F300:Tune", "TransmitStopped:F300:Tune", "Target:C:A/c1:nil" } } })
		end,
		cutClan = function(M)
			local l = both(M); M.setTarget(l, 1, "Clan"); M.beginTransmit(l, 1, 5)
			local l2 = both(M); M.beginTransmit(l2, 1, 5)
			return all({ { brief(M.syncClan(l, 1, "A", {})), { "Left:C:A/c1:ChannelGone", "TransmitStopped:C:A/c1:ChannelGone", "Target:F300:nil" } }, { brief(M.syncClan(l2, 1, "B", { "c1" })), { "Left:C:A/c1:Clan" } }, { M.isTransmitting(l2, 1), true } })
		end,
		syncClan = function(M)
			local l = both(M)
			return all({ { M.syncClan(l, 1, "A", { "c1", "c2" }), {} }, { brief(M.syncClan(l, 1, "A", { "c2" })), { "Left:C:A/c1:ChannelGone" } }, { M.syncClan(l, 1, "A", {}), {} } })
		end,
		clan = function(M)
			local l = ledgerWith(M, 1, "Civilian")
			return all({ { brief(M.joinClan(l, 1, "A", "c1")), { "Joined:C:A/c1:nil", "Target:C:A/c1:nil" } }, { M.joinClan(l, 1, "A", "c1"), {} }, { brief(M.joinClan(l, 1, "A", "c2")), { "Left:C:A/c1:Clan", "Joined:C:A/c2:nil" } }, { brief(M.joinClan(l, 1, nil, nil)), { "Left:C:A/c2:Clan", "Target:nil:nil" } }, { M.joinClan(l, 1, nil, nil), {} }, { M.joinClan(l, 99, "A", "c1"), {} } })
		end,
		setTarget = function(M)
			local l = ledgerWith(M, 1, "Civilian"); M.tune(l, 1, 300)
			local ok, none = M.setTarget(l, 1, "Clan")
			local ok2, same2 = M.setTarget(l, 1, "Frequency")
			local l2 = both(M); M.beginTransmit(l2, 1, 5)
			local ok3, changes = M.setTarget(l2, 1, "Clan")
			return all({ { ok, false }, { none, {} }, { ok2, true }, { same2, {} }, { ok3, true }, { brief(changes), { "TransmitStopped:F300:Retarget", "Target:C:A/c1:nil" } } })
		end,
		death = function(M)
			local l = both(M); M.beginTransmit(l, 1, 5)
			local l2 = ledgerWith(M, 2, "Military"); M.beginTransmit(l2, 2, 5)
			local l3 = both(M); M.beginTransmit(l3, 1, 5)
			local l4 = both(M); M.setTarget(l4, 1, "Clan"); M.beginTransmit(l4, 1, 5)
			return all({ { brief(M.onDeath(l, LCFG, 1)), { "TransmitStopped:F300:Death" } }, { M.keysOf(l, 1), { "F300", "C:A/c1" } }, { M.onDeath(l, LCFG, 1), {} }, { M.onDeath(l, LCFG, 99), {} }, { brief(M.onDeath(l2, LCFG_LOSE, 2)), { "TransmitStopped:F150:Death" } }, { M.keysOf(l2, 2), { "F150" } }, { brief(M.onDeath(l3, LCFG_LOSE, 1)), { "Left:F300:Death", "Left:C:A/c1:Death", "TransmitStopped:F300:Death", "Target:nil:nil" } }, { M.keysOf(l3, 1), {} }, { brief(M.onDeath(l4, { Death = { KeepFrequency = true, KeepClanChannel = false } }, 1)), { "Left:C:A/c1:Death", "TransmitStopped:C:A/c1:Death", "Target:F300:nil" } } })
		end,
		transmit = function(M)
			local l = ledgerWith(M, 1, "Civilian")
			local ok0, key0 = M.beginTransmit(l, 1, 10)
			M.tune(l, 1, 300)
			local ok1, key1 = M.beginTransmit(l, 1, 10)
			local ok2, key2 = M.beginTransmit(l, 1, 99)
			return all({ { ok0, false }, { key0, nil }, { ok1, true }, { key1, "F300" }, { ok2, true }, { key2, "F300" }, { M.get(l, 1).TransmitSince, 10 }, { M.endTransmit(l, 1, "Released"), { Kind = "TransmitStopped", UserId = 1, Key = "F300", Reason = "Released" } }, { M.endTransmit(l, 1, "Released"), nil }, { M.get(l, 1).TransmitSince, nil }, { M.beginTransmit(l, 99, 1), false } })
		end,
		remove = function(M)
			local l = both(M); M.beginTransmit(l, 1, 5)
			local other = ledgerWith(M, 2, "Civilian"); M.tune(other, 2, 300)
			local gone = brief(M.remove(l, 1))
			M.tune(l, 5, 300)
			return all({ { gone, { "Left:F300:Left", "Left:C:A/c1:Left", "TransmitStopped:F300:Left" } }, { M.get(l, 1), nil }, { M.channelKeys(l), {} }, { M.counts(l), { Users = 0, Channels = 0, Memberships = 0, Transmitting = 0 } }, { M.remove(l, 1), {} }, { M.membersOf(other, "F300"), { 2 } } })
		end,
		queries = function(M)
			local l = M.new()
			for _, id in { 30, 10, 20 } do M.setFaction(l, LCFG, Access, id, "Civilian") end
			M.tune(l, 30, 300); M.tune(l, 10, 300); M.tune(l, 20, 200)
			M.beginTransmit(l, 30, 3); M.beginTransmit(l, 10, 1)
			return all({ { M.membersOf(l, "F300"), { 10, 30 } }, { M.memberCount(l, "F300"), 2 }, { M.transmitters(l), { { UserId = 10, Key = "F300", Since = 1 }, { UserId = 30, Key = "F300", Since = 3 } } }, { M.transmittersOn(l, "F300"), { 10, 30 } }, { M.channelKeys(l), { "F200", "F300" } }, { M.counts(l), { Users = 3, Channels = 2, Memberships = 3, Transmitting = 2 } }, { M.keysOf(l, 99), {} }, { M.parseKey("F300"), { Kind = "Frequency", Frequency = 300 } }, { M.parseKey("C:A/b"), { Kind = "Clan", ClanId = "A", ChannelId = "b" } }, { M.parseKey("C:A"), nil } })
		end,
	}

	---------------------------------------------------------------------- RadioVoice
	local VC = { Enabled = true, Equalizer = { LowGain = -30, MidGain = 3, HighGain = -30, MidRangeMin = 400, MidRangeMax = 3000 }, MaxListeners = 3, MaxTransmitSeconds = 120, EligibilityCacheSeconds = 600, EligibilityRetrySeconds = 30 }
	local function eqWith(o) local e = table.clone(VC.Equalizer); for k, v in o do e[k] = v end; local c = table.clone(VC); c.Equalizer = e; return c end
	local function fails(f, ...) return not pcall(f, ...) end
	local voiceChecks = {
		cache = function(M)
			local c = M.newCache()
			M.record(c, 1, true, true, 100); M.record(c, 2, true, false, 100)
			return all({ { M.status(c, 3, 0, VC), "Unknown" }, { M.needsCheck(c, 3, 0, VC), true }, { M.status(c, 1, 100, VC), "Yes" }, { M.status(c, 2, 100, VC), "No" }, { M.status(c, 1, 699.9, VC), "Yes" }, { M.status(c, 1, 700, VC), "Unknown" }, { M.needsCheck(c, 1, 699.9, VC), false }, { M.needsCheck(c, 1, 700, VC), true } })
		end,
		stale = function(M)
			local c = M.newCache()
			local cfg = table.clone(VC); cfg.EligibilityStaleSeconds = 300
			M.record(c, 1, true, true, 100); M.record(c, 2, true, false, 100)
			M.markPending(c, 1)
			return all({ { M.needsCheck(c, 2, 700, cfg), true }, { M.status(c, 1, 700, cfg), "Yes" }, { M.status(c, 2, 700, cfg), "No" }, { M.status(c, 1, 999.9, cfg), "Yes" }, { M.status(c, 1, 1000, cfg), "Unknown" }, { M.status(c, 2, 1000, VC), "Unknown" } })
		end,
		retry = function(M)
			local c = M.newCache()
			M.markPending(c, 1); M.record(c, 1, false, nil, 50)
			return all({ { M.pendingCount(c), 0 }, { M.status(c, 1, 50, VC), "Unknown" }, { M.needsCheck(c, 1, 79.9, VC), false }, { M.needsCheck(c, 1, 80, VC), true } })
		end,
		keepOnFail = function(M)
			local c = M.newCache()
			M.record(c, 1, true, true, 100); M.record(c, 1, false, nil, 400)
			local before = all({ { M.status(c, 1, 410, VC), "Yes" }, { M.needsCheck(c, 1, 410, VC), false }, { M.needsCheck(c, 1, 430, VC), true } })
			M.record(c, 1, true, false, 430)
			return before and all({ { M.status(c, 1, 430, VC), "No" }, { M.needsCheck(c, 1, 500, VC), false } })
		end,
		pending = function(M)
			local c = M.newCache()
			M.markPending(c, 1); M.markPending(c, 2)
			local a = all({ { M.pendingCount(c), 2 }, { M.status(c, 1, 0, VC), "Unknown" }, { M.needsCheck(c, 1, 9999, VC), false } })
			M.record(c, 1, true, true, 5); M.forget(c, 2)
			return a and all({ { M.pendingCount(c), 0 }, { M.needsCheck(c, 2, 5, VC), true }, { M.status(c, 1, 5, VC), "Yes" } })
		end,
		plan = function(M)
			local function plan(members, hear, max, talker)
				local set = {}
				for _, id in hear do set[id] = true end
				return M.plan({ TalkerId = talker or 5, MemberIds = members, Hearable = set, MaxListeners = max })
			end
			return all({ { plan({ 9, 5, 2, 7, 4 }, { 2, 5, 7, 9 }, 10), { Listeners = { 2, 7, 9 }, Dropped = 0 } }, { plan({ 3, 3, 4 }, { 3, 4 }, 10).Listeners, { 3, 4 } }, { plan({ 1, 2, 3, 4, 6 }, { 1, 2, 3, 4, 6 }, 3), { Listeners = { 1, 2, 3 }, Dropped = 2 } }, { plan({ 1, 2, 3 }, { 1, 2, 3 }, 3), { Listeners = { 1, 2, 3 }, Dropped = 0 } }, { plan({ 1, 2 }, { 1, 2 }, 0), { Listeners = {}, Dropped = 2 } }, { plan({ 1, 2, 3, 4 }, { 1 }, 1), { Listeners = { 1 }, Dropped = 0 } }, { plan({ 5 }, { 5 }, 9).Listeners, {} } })
		end,
		diff = function(M)
			local r = M.diff({ [1] = true, [5] = true, [3] = true }, { 5, 2, 4, 3 })
			local r2 = M.diff({ [1] = false, [2] = true }, { 1, 1, 2 })
			return all({ { r, { Add = { 2, 4 }, Remove = { 1 } } }, { r2, { Add = { 1 }, Remove = {} } }, { M.diff({ [4] = false }, {}).Remove, {} }, { M.diff({ [3] = true, [1] = true }, {}).Remove, { 1, 3 } } })
		end,
		equalizer = function(M)
			local ok = M.equalizer(VC)
			M.equalizer(eqWith({ LowGain = -80, HighGain = 10, MidRangeMin = 200, MidRangeMax = 20000 }))
			return all({ { ok, VC.Equalizer }, { ok ~= VC.Equalizer, true }, { fails(M.equalizer, eqWith({ LowGain = -81 })), true }, { fails(M.equalizer, eqWith({ HighGain = 11 })), true }, { fails(M.equalizer, eqWith({ MidGain = 0 / 0 })), true }, { fails(M.equalizer, eqWith({ MidRangeMin = 199 })), true }, { fails(M.equalizer, eqWith({ MidRangeMax = 20001 })), true }, { fails(M.equalizer, eqWith({ MidRangeMin = 3000 })), true }, { fails(M.equalizer, eqWith({ MidRangeMin = 5000 })), true } })
		end,
		expired = function(M) return all({ { M.isExpired(10, 10, VC), false }, { M.isExpired(10, 129.9, VC), false }, { M.isExpired(10, 130, VC), true }, { M.isExpired(10, 500, VC), true } }) end,
		names = function(M) return all({ { M.outputName(12), "RadioOut_12" }, { M.equalizerName(12), "RadioEq_12" }, { M.inputWireName(12), "RadioIn_12" }, { M.legWireName(12, 34), "RadioLeg_12_34" } }) end,
	}

	---------------------------------------------------------------------- RadioUiState
	local RADIO = { Frequency = { Min = 100, Max = 999 }, Service = { MaxIdLength = 16 }, Client = { ResultClearSeconds = 3 } }
	local UIC = { TouchButtonSize = { 56, 56 }, PcButtonSize = { 100, 40 }, ButtonMargin = 8, ScanStep = 8, PreferredAnchorTouch = { 1, 0 }, PreferredAnchorPc = { 1, 0.5 }, PanelWidth = 520, PanelMaxHeightScale = 0.88, Padding = 14 }
	local function snap(o)
		local s = { Seq = 1, Faction = "Civilian", Mode = "Tunable", FrequencyCount = 0, ClanSupported = true, HasClan = false, ClanChannels = {}, ClanCount = 0, Voice = "Yes", Transmitting = false }
		for k, v in o or {} do s[k] = if v == "<nil>" then nil else v end
		return s
	end
	local NONE = { x = -1000, y = -1000, w = 1, h = 1 }
	local RES = { Jump = NONE, Thumbstick = NONE }
	local function overlaps(a, b) return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h end
	local function compute(M, o)
		local i = { Faction = "Civilian", Phase = "Alive", AlivePhase = "Alive", Snapshot = snap({ Frequency = 300, FrequencyCount = 4, Target = "Frequency", TargetChannelName = "n" }), ChatMode = "General", Strings = Strings, Cfg = RADIO, Ui = UIC, IsTouch = false, Now = 100, Keys = { Panel = "H", Talk = "Z" } }
		for k, v in o or {} do i[k] = if v == "<nil>" then nil else v end
		return M.compute(i)
	end
	local uiChecks = {
		parse = function(M)
			local function p(o) return M.parseSnapshot(RADIO, Access, snap(o)) end
			return all({ { p({}) ~= nil, true }, { p({ Mode = "Fixed" }), nil }, { p({ Faction = "Monster", Mode = "None" }), nil }, { p({ Frequency = 99 }), nil }, { p({ Frequency = 1000 }), nil }, { p({ Frequency = 999 }) ~= nil, true }, { p({ Frequency = 100 }) ~= nil, true }, { p({ FrequencyCount = -1 }), nil }, { p({ Voice = "Maybe" }), nil }, { p({ Target = "Both" }), nil }, { p({ Transmitting = 1 }), nil }, { p({ ClanChannels = { { Id = "", Name = "n" } } }), nil }, { p({ Notice = { Code = 5, Id = 1 } }), nil }, { M.parseSnapshot(RADIO, Access, 5), nil } })
		end,
		accept = function(M) return all({ { M.acceptSnapshot(nil, 1), true }, { M.acceptSnapshot(5, 6), true }, { M.acceptSnapshot(5, 5), false }, { M.acceptSnapshot(5, 4), false }, { M.acceptSnapshot(5, "6"), false }, { M.acceptSnapshot(nil, 0 / 0), false } }) end,
		buttonState = function(M)
			local function b(o, phase) return M.buttonState(snap(o), phase or "Alive", "Alive") end
			return all({ { b({}, "Dead"), nil }, { M.buttonState(nil, "Alive", "Alive"), nil }, { b({ Transmitting = true, Voice = "No" }), "Talking" }, { b({ Voice = "No" }), "NoChannel" }, { b({ Target = "Frequency", Voice = "No" }), "TextOnly" }, { b({ Target = "Frequency", Voice = "Unknown" }), "TextOnly" }, { b({ Target = "Frequency" }), "Idle" } })
		end,
		texts = function(M)
			local R = Strings.Radio
			local idle = snap({ Frequency = 300, Target = "Frequency" })
			return all({ { compute(M, { Snapshot = idle }).ButtonText, string.format(R.ButtonTextPc, 300) }, { compute(M, { Snapshot = idle, IsTouch = true }).ButtonText, R.ButtonText }, { compute(M, { Snapshot = snap({ Frequency = 300, Target = "Frequency", Transmitting = true }) }).ButtonText, R.ButtonTalking }, { compute(M, { Snapshot = snap({ Frequency = 300, Target = "Frequency", Voice = "No" }) }).ButtonText, R.ButtonNoVoice }, { compute(M, { Phase = "Dead" }).ButtonVisible, false } })
		end,
		panel = function(M)
			local p = compute(M, { ParsedInput = 301 }).Panel
			local fixed = compute(M, { Snapshot = snap({ Faction = "Military", Mode = "Fixed", Frequency = 150, FrequencyCount = 3, Target = "Frequency" }), ParsedInput = 301 }).Panel
			local rows = compute(M, { Snapshot = snap({ HasClan = true, ClanChannels = { { Id = "a", Name = "A" }, { Id = "b", Name = "B" } }, ClanChannelId = "b", Target = "Clan" }) }).Panel
			return all({ { p.Frequency.SetEnabled, true }, { compute(M, { ParsedInput = 300 }).Panel.Frequency.SetEnabled, false }, { compute(M, { ParsedInput = "<nil>" }).Panel.Frequency.SetEnabled, false }, { p.Frequency.LeaveEnabled, true }, { fixed.Frequency.CanTune, false }, { fixed.Frequency.SetEnabled, false }, { fixed.Frequency.LeaveEnabled, false }, { rows.Clan.Mode, "List" }, { rows.Clan.Rows[1].Joined, false }, { rows.Clan.Rows[2].Joined, true }, { rows.Clan.Rows[2].JoinEnabled, false }, { rows.Clan.Rows[1].LeaveEnabled, false }, { rows.Targets[1].Enabled, false }, { rows.Targets[2].Selected, true }, { compute(M, { Snapshot = snap({ Frequency = 300, Target = "Frequency" }) }).Panel.Targets[2].Enabled, false }, { compute(M, { Snapshot = snap({ ClanSupported = false }) }).Panel.Clan.Mode, "Unsupported" }, { compute(M, { Snapshot = snap({}) }).Panel.Clan.Mode, "NoClan" }, { compute(M, { Snapshot = snap({ Frequency = 300, TargetChannelName = "n", Target = "Frequency" }), ChatMode = "Radio" }).Panel.Chat[2].Selected, true }, { compute(M, { Snapshot = snap({}) }).Panel.Chat[2].Enabled, false } })
		end,
		message = function(M)
			local R = Strings.Radio
			local function msg(result, now) local p = compute(M, { Result = result, Now = now }).Panel; return { p.MessageText, p.MessageIsError } end
			local ok = { Code = "Ok", Ok = true, At = 100, OkKey = "OkTuned" }
			return all({ { msg(ok, 100), { R.OkTuned, false } }, { msg(ok, 102.9), { R.OkTuned, false } }, { msg(ok, 103), { nil, false } }, { msg(ok, 99), { nil, false } }, { msg({ Code = "Reserved", Ok = false, At = 100 }, 101), { R.Results.Reserved, true } }, { msg({ Code = "x", Ok = false, At = 100 }, 101), { R.Results.Error, true } } })
		end,
		strings = function(M)
			local R = Strings.Radio
			return all({ { M.messageFor(Strings, "NoVoice"), R.Results.NoVoice }, { M.messageFor(Strings, "Nope"), R.Results.Error }, { M.noticeText(Strings, { Code = "Death", Id = 1 }), R.Notices.Death }, { M.noticeText(Strings, { Code = "NoVoice", Id = 1 }), R.Results.NoVoice }, { M.noticeText(Strings, { Code = "x", Id = 1 }), nil }, { M.chatChannelName(snap({ TargetChannelName = "n" }), "Radio"), "n" }, { M.chatChannelName(snap({ TargetChannelName = "n" }), "General"), nil }, { M.chatChannelName(snap({}), "Radio"), nil } })
		end,
		rect = function(M)
			local touch = M.buttonRect(UIC, { w = 360, h = 640 }, true, {}, RES)
			local blocker = { x = 200, y = 0, w = 160, h = 100 }
			local avoided, free = M.buttonRect(UIC, { w = 360, h = 640 }, true, { blocker }, RES)
			local jump = M.buttonRect(UIC, { w = 360, h = 640 }, true, {}, { Jump = blocker, Thumbstick = NONE })
			local stick = M.buttonRect(UIC, { w = 360, h = 640 }, true, {}, { Jump = NONE, Thumbstick = blocker })
			local pc = M.buttonRect(UIC, { w = 1280, h = 720 }, false, {}, RES)
			local _, packed = M.buttonRect(UIC, { w = 360, h = 640 }, true, { { x = -100, y = -100, w = 600, h = 900 } }, RES)
			local tie = M.buttonRect({ TouchButtonSize = { 56, 56 }, PcButtonSize = { 1, 1 }, ButtonMargin = 8, ScanStep = 8, PreferredAnchorTouch = { 0.5, 0.5 }, PreferredAnchorPc = { 0, 0 } }, { w = 64, h = 64 }, true, {}, RES)
			return all({ { touch, { x = 304, y = 0, w = 56, h = 56 } }, { free, true }, { overlaps(avoided, { x = 192, y = -8, w = 176, h = 116 }), false }, { jump, avoided }, { stick, avoided }, { pc.w, 100 }, { pc.x, 1176 }, { packed, false }, { tie, { x = 8, y = 0, w = 56, h = 56 } } })
		end,
		panelRect = function(M) return all({ { M.panelRect(UIC, { w = 1280, h = 720 }, 300), { x = 380, y = 196, w = 520, h = 328 } }, { M.panelRect(UIC, { w = 360, h = 640 }, 2000).w, 332 }, { M.panelRect(UIC, { w = 360, h = 640 }, 2000).h, 640 * 0.88 }, { M.panelRect(UIC, { w = 20, h = 10 }, 100).w, 0 }, { M.panelRect(UIC, { w = 1280, h = 720 }, -5).h, 28 } }) end,
		gesture = function(M)
			local H = 0.5
			local g = M.gesturePress(M.gestureNew(), 10)
			local early, a1 = M.gestureTick(g, 10.49, H)
			local started, a2 = M.gestureTick(g, 10.5, H)
			local _, a3 = M.gestureTick(started, 11, H)
			local _, a4 = M.gestureRelease(g, 10.49, H)
			local _, a5 = M.gestureRelease(g, 10.5, H)
			local _, a6 = M.gestureRelease(started, 11, H)
			local _, a7 = M.gestureCancel(started)
			local cancelled, a8 = M.gestureCancel(g)
			return all({ { a1, nil }, { early.Talking, false }, { a2, "TalkStart" }, { started.Talking, true }, { a3, nil }, { a4, "TogglePanel" }, { a5, nil }, { a6, "TalkStop" }, { a7, "TalkStop" }, { a8, nil }, { cancelled, { Down = false, DownAt = 0, Talking = false } }, { M.gesturePress(g, 99).DownAt, 10 }, { select(2, M.gestureRelease(M.gestureNew(), 5, H)), nil } })
		end,
	}

	-- 변이 표: { 모듈, 검사 모음, 설명, 바꿀 문자열, 바꾼 문자열, 잡아야 하는 검사 }
	local MUTANTS = {
		-- RadioFrequency
		{ "RadioFrequency", freqChecks, "최소 경계 포함 → 제외", "value < cfg.Min or", "value <= cfg.Min or", "valid" },
		{ "RadioFrequency", freqChecks, "최대 경계 포함 → 제외", "value > cfg.Max then", "value >= cfg.Max then", "valid" },
		{ "RadioFrequency", freqChecks, "격자 판정 제거", "return (value - cfg.Min) % cfg.Step == 0", "return true", "valid" },
		{ "RadioFrequency", freqChecks, "처음 + 은 시작 번호가 아니라 최소 번호", "return cfg.CivilianStart", "return cfg.Min", "step" },
		{ "RadioFrequency", freqChecks, "유효하지 않은 current 를 시작 번호로 보지 않음", "if current == nil or not RadioFrequency.isValid(cfg, current) then", "if current == nil then", "step" },
		{ "RadioFrequency", freqChecks, "Wrap 이 반대쪽으로 안 이어짐", "index = index % count", "index = 0", "wrap" },
		{ "RadioFrequency", freqChecks, "Wrap = false 일 때 끝에서 안 멈춤", "index = math.clamp(index, 0, count - 1)", "index = index % count", "wrap" },
		{ "RadioFrequency", freqChecks, "군 번호를 건너뛰지 않음", "if result ~= cfg.Military then", "if true then", "military" },
		{ "RadioFrequency", freqChecks, "군 번호 건너뜀 방향이 항상 +", "local direction = if delta > 0 then 1 else -1", "local direction = 1", "military" },
		{ "RadioFrequency", freqChecks, "파싱 자리수 상한 제거", "if length < 1 or length > cfg.MaxDigits then", "if length < 1 then", "parse" },
		{ "RadioFrequency", freqChecks, "파싱이 부호를 받아들임", 'string.find(trimmed, "^%d+$") == nil', 'string.find(trimmed, "^[%d%+%-]+$") == nil', "parse" },
		{ "RadioFrequency", freqChecks, "파싱이 공백을 다듬지 않음", '"^%s*(.-)%s*$"', '"^(.*)$"', "parse" },
		-- RadioRules
		{ "RadioRules", rulesChecks, "Reserved 무시", "if frequency ~= nil and frequency == input.FrequencyCfg.Military then", "if false then", "tune" },
		{ "RadioRules", rulesChecks, "Invalid 판정 제거", "if frequency ~= nil and not isValidFrequency(input.FrequencyCfg, frequency) then", "if false then", "tune" },
		{ "RadioRules", rulesChecks, "격자 판정 제거(Invalid)", "return (value - cfg.Min) % cfg.Step == 0", "return true", "tuneGrid" },
		{ "RadioRules", rulesChecks, "Fixed 무시", 'if mode == "Fixed" then', "if false then", "tuneOrder" },
		{ "RadioRules", rulesChecks, "끊기(nil)는 괴수 거절보다 먼저 Ok", 'if mode == "None" then', 'if mode == "None" and frequency ~= nil then', "tuneOrder" },
		{ "RadioRules", rulesChecks, "나가기가 NoClan 검사를 받음", "if channelId == nil then", "if false then", "join" },
		{ "RadioRules", rulesChecks, "NoClan 무시", "if input.ActiveClanId == nil then", "if false then", "join" },
		{ "RadioRules", rulesChecks, "NoChannel 무시", "if channel.Id == channelId then", "if true then", "join" },
		{ "RadioRules", rulesChecks, "클랜 채널 불가 진영 허용", "if faction == nil or input.ClanRadioFactions[faction] ~= true then", "if faction == nil then", "joinFaction" },
		{ "RadioRules", rulesChecks, "NoTarget 무시", "if (input.Has :: { [string]: boolean })[target] ~= true then", "if false then", "target" },
		{ "RadioRules", rulesChecks, "모르는 대상 허용", "table.find(input.Targets, target) == nil", "false", "target" },
		{ "RadioRules", rulesChecks, "NotAlive 무시", "if input.Phase ~= input.AlivePhase then", "if false then", "transmit" },
		{ "RadioRules", rulesChecks, "NoTarget(송신) 무시", "if input.TargetKey == nil then", "if false then", "transmit" },
		{ "RadioRules", rulesChecks, "'확인 중' 음성도 허용", 'if not input.VoiceEnabled or input.Voice ~= "Yes" then', 'if not input.VoiceEnabled or input.Voice == "No" then', "transmit" },
		{ "RadioRules", rulesChecks, "NoMic 무시", "if not input.HasMic then", "if false then", "transmit" },
		{ "RadioRules", rulesChecks, "Congested 경계(>= → >)", "input.ActiveTransmitters >= input.MaxConcurrent", "input.ActiveTransmitters > input.MaxConcurrent", "congested" },
		{ "RadioRules", rulesChecks, "이미 송신 중이어도 Congested", "if not input.IsTransmitting and", "if", "congested" },
		{ "RadioRules", rulesChecks, "NoVoice 가 NoTarget 보다 먼저", "if input.TargetKey == nil then", 'if input.TargetKey == nil and input.Voice == "Yes" then', "transmitOrder" },
		-- RadioLedger
		{ "RadioLedger", ledgerChecks, "같은 진영 setFaction 이 멱등이 아님", "if state.Faction == faction then", "if false then", "faction" },
		{ "RadioLedger", ledgerChecks, "군인 자동 참가 제거", 'if info ~= nil and info.Mode == "Fixed" then', "if false then", "faction" },
		{ "RadioLedger", ledgerChecks, "Fixed 플래그를 안 세움", "state.FrequencyFixed = true", "state.FrequencyFixed = false", "faction" },
		{ "RadioLedger", ledgerChecks, "전환 때 클랜 채널을 안 정리", 'leaveClan(ledger, userId, state, "Faction", lefts)', "-- 정리 생략", "switchCleans" },
		{ "RadioLedger", ledgerChecks, "군인도 tune 가능", "if state == nil or state.FrequencyFixed or state.Frequency == frequency then", "if state == nil or state.Frequency == frequency then", "tuneFixed" },
		{ "RadioLedger", ledgerChecks, "같은 번호 tune 이 멱등이 아님", "or state.Frequency == frequency then", "then", "tune" },
		{ "RadioLedger", ledgerChecks, "대상이 사라져도 자동으로 안 바뀜", "if not hasMembership(state, state.Target) then", "if state.Target == nil then", "targetFallback" },
		{ "RadioLedger", ledgerChecks, "송신 자동 끊김 제거", "if transmitKey ~= nil and (forceStop or targetKeyOfState(state) ~= transmitKey) then", "if transmitKey ~= nil and forceStop then", "cutTune" },
		{ "RadioLedger", ledgerChecks, "Target Change 를 안 냄", "if state.Target ~= oldTarget then", "if false then", "targetFallback" },
		{ "RadioLedger", ledgerChecks, "같은 클랜 채널 joinClan 이 멱등이 아님", "if state.ClanId == clanId and state.ClanChannelId == channelId then", "if false then", "clan" },
		{ "RadioLedger", ledgerChecks, "채널 소멸을 안 잡음", "elseif state.ClanChannelId == nil or table.find(channelIds, state.ClanChannelId) == nil then", "elseif false then", "syncClan" },
		{ "RadioLedger", ledgerChecks, "채널 소멸 사유가 Clan", 'reason = "ChannelGone"', 'reason = "Clan"', "syncClan" },
		{ "RadioLedger", ledgerChecks, "멤버십 없는 대상 선택 허용", "if state == nil or not hasMembership(state, target) then", "if state == nil then", "setTarget" },
		{ "RadioLedger", ledgerChecks, "대상 변경 사유가 Retarget 이 아님", '"Retarget", oldTarget', '"Death", oldTarget', "setTarget" },
		{ "RadioLedger", ledgerChecks, "사망이 송신을 안 끊음", 'return settle(userId, state, lefts, {}, "Death", oldTarget, true)', 'return settle(userId, state, lefts, {}, "Death", oldTarget, false)', "death" },
		{ "RadioLedger", ledgerChecks, "군 주파수도 사망 때 나감", "if not state.FrequencyFixed and not cfg.Death.KeepFrequency then", "if not cfg.Death.KeepFrequency then", "death" },
		{ "RadioLedger", ledgerChecks, "사망 때 KeepClanChannel 무시", "if not cfg.Death.KeepClanChannel then", "if false then", "death" },
		{ "RadioLedger", ledgerChecks, "송신 시작 시각이 덮어써짐", "return true, state.TransmitKey", "state.TransmitSince = now\n\t\treturn true, state.TransmitKey", "transmit" },
		{ "RadioLedger", ledgerChecks, "이탈 때 클랜 채널을 안 정리", 'leaveClan(ledger, userId, state, "Left", out)', "-- 정리 생략", "remove" },
		{ "RadioLedger", ledgerChecks, "이탈해도 사용자가 남음", "ledger.Users[userId] = nil\n\treturn out", "return out", "remove" },
		{ "RadioLedger", ledgerChecks, "멤버 목록이 정렬되지 않음", "table.sort(list)\n\treturn list\nend\n\nfunction RadioLedger.membersOf", "return list\nend\n\nfunction RadioLedger.membersOf", "queries" },
		-- RadioVoice
		{ "RadioVoice", voiceChecks, "자격 캐시 만료 경계(>= → >)", "if now - entry.CheckedAt >= usableSeconds then", "if now - entry.CheckedAt > usableSeconds then", "cache" },
		{ "RadioVoice", voiceChecks, "만료 유예(stale)를 무시", "cfg.EligibilityCacheSeconds + (cfg.EligibilityStaleSeconds or 0)", "cfg.EligibilityCacheSeconds", "stale" },
		{ "RadioVoice", voiceChecks, "만료 뒤 조회 중 값을 지움(Unknown)", "local usableSeconds =", "if entry.Pending then return 'Unknown' end local usableSeconds =", "stale" },
		{ "RadioVoice", voiceChecks, "재조회 경계(성공, >= → >)", "return now - entry.CheckedAt >= cfg.EligibilityCacheSeconds", "return now - entry.CheckedAt > cfg.EligibilityCacheSeconds", "cache" },
		{ "RadioVoice", voiceChecks, "실패 재시도 경계(>= → >)", "return now - entry.FailedAt >= cfg.EligibilityRetrySeconds", "return now - entry.FailedAt > cfg.EligibilityRetrySeconds", "retry" },
		{ "RadioVoice", voiceChecks, "조회 중에도 다시 조회", "if entry.Pending then\n\t\treturn false", "if false then\n\t\treturn false", "pending" },
		{ "RadioVoice", voiceChecks, "성공해도 실패 기록이 남음", "entry.FailedAt = nil", "entry.FailedAt = entry.FailedAt", "keepOnFail" },
		{ "RadioVoice", voiceChecks, "결과가 와도 Pending 이 안 풀림", "entry.Pending = false\n\tif ok then", "entry.Pending = true\n\tif ok then", "pending" },
		{ "RadioVoice", voiceChecks, "실패가 이전 성공 값을 지움", "entry.FailedAt = now", "entry.FailedAt = now\n\t\tentry.Enabled = nil", "keepOnFail" },
		{ "RadioVoice", voiceChecks, "청취자에 본인 포함", "if id ~= input.TalkerId and input.Hearable[id] == true and not seen[id] then", "if input.Hearable[id] == true and not seen[id] then", "plan" },
		{ "RadioVoice", voiceChecks, "음성 자격 없는 사람도 청취자", "if id ~= input.TalkerId and input.Hearable[id] == true and not seen[id] then", "if id ~= input.TalkerId and not seen[id] then", "plan" },
		{ "RadioVoice", voiceChecks, "청취자 중복", "if id ~= input.TalkerId and input.Hearable[id] == true and not seen[id] then", "if id ~= input.TalkerId and input.Hearable[id] == true then", "plan" },
		{ "RadioVoice", voiceChecks, "청취자 상한 무시", "math.min(limit, #eligible)", "#eligible", "plan" },
		{ "RadioVoice", voiceChecks, "Dropped 를 세지 않음", "Dropped = #eligible - #listeners", "Dropped = 0", "plan" },
		{ "RadioVoice", voiceChecks, "청취자가 정렬되지 않음", "table.sort(eligible)", "-- 정렬 생략", "plan" },
		{ "RadioVoice", voiceChecks, "이미 있는 Wire 를 다시 추가", "if current[id] ~= true then", "if true then", "diff" },
		{ "RadioVoice", voiceChecks, "false 항목을 Wire 로 셈", "if present == true and not wanted[id] then", "if not wanted[id] then", "diff" },
		{ "RadioVoice", voiceChecks, "게인 상한 완화", "local GAIN_MIN, GAIN_MAX = -80, 10", "local GAIN_MIN, GAIN_MAX = -80, 20", "equalizer" },
		{ "RadioVoice", voiceChecks, "게인 하한 완화", "local GAIN_MIN, GAIN_MAX = -80, 10", "local GAIN_MIN, GAIN_MAX = -90, 10", "equalizer" },
		{ "RadioVoice", voiceChecks, "중음 범위 하한 완화", "local FREQUENCY_MIN, FREQUENCY_MAX = 200, 20000", "local FREQUENCY_MIN, FREQUENCY_MAX = 100, 20000", "equalizer" },
		{ "RadioVoice", voiceChecks, "Min >= Max 허용", "if eq.MidRangeMin >= eq.MidRangeMax then", "if eq.MidRangeMin > eq.MidRangeMax then", "equalizer" },
		{ "RadioVoice", voiceChecks, "이퀄라이저가 설정 표를 그대로 돌려줌", "return {\n\t\tLowGain = eq.LowGain,", "if true then return eq end\n\treturn {\n\t\tLowGain = eq.LowGain,", "equalizer" },
		{ "RadioVoice", voiceChecks, "송신 시간 초과 경계(>= → >)", "return now - startedAt >= cfg.MaxTransmitSeconds", "return now - startedAt > cfg.MaxTransmitSeconds", "expired" },
		{ "RadioVoice", voiceChecks, "Wire 이름 규칙", '"RadioLeg_" .. talkerId .. "_" .. listenerId', '"RadioLeg_" .. listenerId .. "_" .. talkerId', "names" },
		-- RadioUiState
		{ "RadioUiState", uiChecks, "낡은 Seq 를 채택(>= )", "return lastSeq == nil or seq > lastSeq", "return lastSeq == nil or seq >= lastSeq", "accept" },
		{ "RadioUiState", uiChecks, "Mode 불일치 허용", "or mode ~= info.Mode then", "then", "parse" },
		{ "RadioUiState", uiChecks, "주파수 상한 경계(포함 → 제외)", "frequency > cfg.Frequency.Max then", "frequency >= cfg.Frequency.Max then", "parse" },
		{ "RadioUiState", uiChecks, "Voice 값 검사 제거", 'if voice ~= "Yes" and voice ~= "No" and voice ~= "Unknown" then', "if false then", "parse" },
		{ "RadioUiState", uiChecks, "살아 있는 단계가 아니어도 버튼이 보임", "snapshot.Mode == nil or phase ~= alivePhase then", "snapshot.Mode == nil then", "buttonState" },
		{ "RadioUiState", uiChecks, "TextOnly 가 NoChannel 보다 먼저", 'elseif snapshot.Target == nil then\n\t\treturn "NoChannel"\n\telseif snapshot.Voice ~= "Yes" then\n\t\treturn "TextOnly"', 'elseif snapshot.Voice ~= "Yes" then\n\t\treturn "TextOnly"\n\telseif snapshot.Target == nil then\n\t\treturn "NoChannel"', "buttonState" },
		{ "RadioUiState", uiChecks, "자격 없는 사용자도 Idle", 'elseif snapshot.Voice ~= "Yes" then', "elseif false then", "buttonState" },
		{ "RadioUiState", uiChecks, "PC 버튼에 주파수가 안 붙음", "elseif not input.IsTouch and snapshot.Frequency ~= nil then", "elseif false then", "texts" },
		{ "RadioUiState", uiChecks, "맞추기가 같은 번호에도 활성", "canTune and parsed ~= nil and parsed ~= frequency", "canTune and parsed ~= nil", "panel" },
		{ "RadioUiState", uiChecks, "군인도 끊기 활성", "LeaveEnabled = canTune and frequency ~= nil", "LeaveEnabled = frequency ~= nil", "panel" },
		{ "RadioUiState", uiChecks, "참가 중 표시가 반대", "local joined = channel.Id == snapshot.ClanChannelId", "local joined = channel.Id ~= snapshot.ClanChannelId", "panel" },
		{ "RadioUiState", uiChecks, "클랜 채널 대상이 항상 활성", "enabled = snapshot.ClanChannelId ~= nil", "enabled = true", "panel" },
		{ "RadioUiState", uiChecks, "결과 메시지 창 경계(>= → >)", "age >= input.Cfg.Client.ResultClearSeconds", "age > input.Cfg.Client.ResultClearSeconds", "message" },
		{ "RadioUiState", uiChecks, "미래 시각의 결과도 표시", "if age < 0 or age >= input.Cfg.Client.ResultClearSeconds then", "if age >= input.Cfg.Client.ResultClearSeconds then", "message" },
		{ "RadioUiState", uiChecks, "알 수 없는 코드가 빈 글자", 'return need(results, "Error", "Strings.Radio.Results")', 'return ""', "strings" },
		{ "RadioUiState", uiChecks, "Radio 모드가 아니어도 무전 채널", 'if chatMode == "Radio" and snapshot ~= nil', "if snapshot ~= nil", "strings" },
		{ "RadioUiState", uiChecks, "avoid 여백 제거", "table.insert(blockers, inflate(rect, margin))", "table.insert(blockers, rect)", "rect" },
		{ "RadioUiState", uiChecks, "점프 버튼 자리를 안 피함", "table.insert(blockers, inflate(reserves.Jump, margin))", "-- 생략", "rect" },
		{ "RadioUiState", uiChecks, "조이스틱 자리를 안 피함", "table.insert(blockers, inflate(reserves.Thumbstick, margin))", "-- 생략", "rect" },
		{ "RadioUiState", uiChecks, "화면 끝 후보를 빼먹음", "while x + w <= screen.w do", "while x + w < screen.w do", "rect" },
		{ "RadioUiState", uiChecks, "겹침 0 후보 우선 아님", "better = overlap == 0 -- 겹침 0 후보가 먼저", "better = overlap ~= 0", "rect" },
		{ "RadioUiState", uiChecks, "가까운 후보가 아니라 먼 후보", "better = distance < bestDistance or (distance == bestDistance and winsTie(candidate, best))", "better = distance > bestDistance", "rect" },
		{ "RadioUiState", uiChecks, "동률일 때 y 가 큰 쪽", "candidate.y < best.y or (candidate.y == best.y and candidate.x > best.x)", "candidate.y > best.y or (candidate.y == best.y and candidate.x > best.x)", "rect" },
		{ "RadioUiState", uiChecks, "동률일 때 x 가 작은 쪽", "(candidate.y == best.y and candidate.x > best.x)", "(candidate.y == best.y and candidate.x < best.x)", "rect" },
		{ "RadioUiState", uiChecks, "패널 높이 상한이 하한", "math.min(content + 2 * ui.Padding, screen.h * ui.PanelMaxHeightScale)", "math.max(content + 2 * ui.Padding, screen.h * ui.PanelMaxHeightScale)", "panelRect" },
		{ "RadioUiState", uiChecks, "홀드 경계(tick, >= → >)", "now - gesture.DownAt >= holdSeconds then", "now - gesture.DownAt > holdSeconds then", "gesture" },
		{ "RadioUiState", uiChecks, "홀드 경계(release, < → <=)", "if now - gesture.DownAt < holdSeconds then", "if now - gesture.DownAt <= holdSeconds then", "gesture" },
		{ "RadioUiState", uiChecks, "길게 누른 입력을 패널 토글로 오인", "return RadioUiState.gestureNew(), nil\nend\n\nfunction RadioUiState.gestureCancel", 'return RadioUiState.gestureNew(), "TogglePanel"\nend\n\nfunction RadioUiState.gestureCancel', "gesture" },
		{ "RadioUiState", uiChecks, "이미 눌린 press 가 시각을 덮어씀", "if gesture.Down then\n\t\treturn table.clone(gesture)\n\tend", "if false then\n\t\treturn table.clone(gesture)\n\tend", "gesture" },
	}

	-- stylua: ignore end

	t.describe("원본 모듈은 모든 검사를 통과한다", function()
		for _, group in
			{
				{ "RadioFrequency", freqChecks },
				{ "RadioRules", rulesChecks },
				{ "RadioLedger", ledgerChecks },
				{ "RadioVoice", voiceChecks },
				{ "RadioUiState", uiChecks },
			}
		do
			local name, checks = group[1], group[2]
			local names = {}
			for checkName in checks do
				table.insert(names, checkName)
			end
			table.sort(names)
			t.test(name .. ": 검사 " .. #names .. "개", function()
				local module = Mutate.original(LOGIC .. name .. ".luau")
				for _, checkName in names do
					local ok, result = pcall(checks[checkName], module)
					if not ok then
						error(checkName .. " 검사가 오류: " .. tostring(result), 0)
					end
					if not result then
						error(checkName .. " 검사 실패(원본이 사양과 다르거나 검사가 틀렸다)", 0)
					end
				end
			end)
		end
	end)

	t.describe("변이체는 지정한 검사에서 잡힌다", function()
		for _, mutant in MUTANTS do
			local moduleName, checks, label, find, replace, checkName = table.unpack(mutant)
			t.test(moduleName .. ": " .. label, function()
				expect(checks[checkName]).never.toBeNil()
				local module = Mutate.load(LOGIC .. moduleName .. ".luau", find, replace)
				local ok, result = pcall(checks[checkName], module)
				expect(ok and result == true).toBe(false)
			end)
		end
	end)
end
