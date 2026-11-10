--!nonstrict
-- 11단계 RadioRules 스펙: 주파수 맞추기·클랜 채널 참가·대상 선택·송신 시작의 검증 순서와 코드. 입력은 바뀌지 않고 외부 값은 오류 없이 코드로 돌려준다.
-- 사양: "군대는 공용 군 주파수에 자동 참가한다. 민간인은 … 주파수 번호를 맞춰야 한다" / "클랜 하위 채널은 클랜 섹션 규칙을 따른다" / "음성 자격이 없는 유저는 텍스트 무전만 쓴다".
-- 계약: docs/stages/stage-11.md §3.2, 결정 D-292·D-294·D-296.
return function(t)
	local expect = t.expect
	local RadioRules = t.load("shared/Logic/RadioRules")
	local Radio = t.load("shared/Config/Radio")
	local Access = t.load("shared/Data/RadioAccess")
	local Strings = t.load("shared/Config/Strings")
	local Clan = t.load("shared/Config/Clan")
	local Code = RadioRules.Code
	local F = Radio.Frequency

	local function deepCopy(value)
		if type(value) ~= "table" then
			return value
		end
		local copy = {}
		for key, item in value do
			copy[key] = deepCopy(item)
		end
		return copy
	end

	-- 입력을 한 칸씩 고쳐 가며 매번 기대 코드를 확인한다(검사 순서 확인). steps = { { 기대 코드, 다음에 덮어쓸 필드 }, ... }
	local function walk(check, input, steps)
		for index, step in steps do
			local got = check(input)
			if got ~= step[1] then
				error(string.format("%d 번째 단계: 기대 %s, 실제 %s", index, step[1], tostring(got)), 0)
			end
			for key, value in step[2] or {} do
				if value == "<nil>" then
					value = nil
				end
				input[key] = value
			end
		end
	end

	t.describe("Code 표", function()
		t.test("코드 값은 키와 같고 Strings.Radio.Results 가 덮는다(Ok 제외)", function()
			for key, value in Code do
				expect(value).toBe(key)
			end
			for key in Code do
				if key ~= "Ok" then
					expect(Strings.Radio.Results[key]).never.toBeNil()
				end
			end
		end)
	end)

	t.describe("checkTune", function()
		local function tune(faction, frequency)
			return RadioRules.checkTune({ Faction = faction, Frequency = frequency, FrequencyCfg = F, Access = Access })
		end

		t.test("민간인: 번호를 맞추면 Ok, nil(끊기)도 Ok, 범위 끝 두 값도 Ok", function()
			expect(tune("Civilian", 300)).toBe(Code.Ok)
			expect(tune("Civilian", nil)).toBe(Code.Ok)
			expect(tune("Civilian", F.Min)).toBe(Code.Ok)
			expect(tune("Civilian", F.Max)).toBe(Code.Ok)
		end)

		t.test("Invalid: 범위 밖·소수·문자열·비유한·표 (오류 없이)", function()
			for _, value in { F.Min - 1, F.Max + 1, 300.5, "300", 0 / 0, math.huge, true, {} } do
				expect(tune("Civilian", value)).toBe(Code.Invalid)
			end
		end)

		t.test("격자가 아닌 값은 Invalid", function()
			local grid = { Min = 100, Max = 999, Step = 5, Military = 150 }
			local input = { Faction = "Civilian", Frequency = 104, FrequencyCfg = grid, Access = Access }
			expect(RadioRules.checkTune(input)).toBe(Code.Invalid)
			input.Frequency = 105
			expect(RadioRules.checkTune(input)).toBe(Code.Ok)
		end)

		t.test("WrongFaction: 괴수·진영 없음·모르는 진영", function()
			expect(tune("Monster", 300)).toBe(Code.WrongFaction)
			expect(tune("Monster", nil)).toBe(Code.WrongFaction)
			expect(tune(nil, 300)).toBe(Code.WrongFaction)
			expect(tune("Alien", 300)).toBe(Code.WrongFaction)
		end)

		t.test("Fixed: 군인은 맞추기도 끊기도 군 번호도 전부 Fixed(Reserved 가 아니다)", function()
			expect(tune("Military", 300)).toBe(Code.Fixed)
			expect(tune("Military", nil)).toBe(Code.Fixed)
			expect(tune("Military", F.Military)).toBe(Code.Fixed)
		end)

		t.test("Reserved: 민간인이 군 번호에 맞추려 하면 거절, 끊기는 허용", function()
			expect(tune("Civilian", F.Military)).toBe(Code.Reserved)
			expect(tune("Civilian", F.Military + 1)).toBe(Code.Ok)
			expect(tune("Civilian", F.Military - 1)).toBe(Code.Ok)
		end)

		t.test("검사 순서: Invalid → WrongFaction → Fixed → Reserved → Ok", function()
			local input = { Faction = "Monster", Frequency = 99999, FrequencyCfg = F, Access = Access }
			walk(RadioRules.checkTune, input, {
				{ Code.Invalid, { Frequency = F.Military } },
				{ Code.WrongFaction, { Faction = "Military" } },
				{ Code.Fixed, { Faction = "Civilian" } },
				{ Code.Reserved, { Frequency = 300 } },
				{ Code.Ok },
			})
		end)

		t.test("입력을 바꾸지 않는다", function()
			local input = { Faction = "Civilian", Frequency = 300, FrequencyCfg = deepCopy(F), Access = Access }
			local before = deepCopy(input)
			RadioRules.checkTune(input)
			expect(input).toEqual(before)
		end)
	end)

	t.describe("checkJoinClan", function()
		local function base()
			return {
				Faction = "Civilian",
				ClanRadioFactions = Clan.RadioFactions,
				ActiveClanId = "Clan_1",
				ChannelId = "Ch1",
				Channels = { { Id = "Ch1" }, { Id = "Ch2" } },
				Access = Access,
			}
		end

		local function join(extra)
			local input = base()
			for key, value in extra do
				if value == "<nil>" then
					value = nil
				end
				input[key] = value
			end
			return RadioRules.checkJoinClan(input)
		end

		t.test("민간인·군대 클랜원은 있는 채널에 참가하고 나가기는 항상 Ok", function()
			expect(join({})).toBe(Code.Ok)
			expect(join({ Faction = "Military" })).toBe(Code.Ok)
			expect(join({ ChannelId = "<nil>" })).toBe(Code.Ok)
			expect(join({ ChannelId = "<nil>", ActiveClanId = "<nil>", Channels = {} })).toBe(Code.Ok) -- 클랜이 없어도 나가기는 된다
		end)

		t.test("Invalid: 채널 ID 가 nil 도 문자열도 아님", function()
			for _, value in { 5, true, {}, 0 / 0 } do
				expect(join({ ChannelId = value })).toBe(Code.Invalid)
			end
		end)

		t.test("WrongFaction: 괴수·진영 없음·클랜 채널을 못 쓰는 진영", function()
			expect(join({ Faction = "Monster" })).toBe(Code.WrongFaction)
			expect(join({ Faction = "<nil>" })).toBe(Code.WrongFaction)
			expect(join({ Faction = "Civilian", ClanRadioFactions = { Military = true } })).toBe(Code.WrongFaction)
			expect(join({ Faction = "Monster", ChannelId = "<nil>" })).toBe(Code.WrongFaction) -- 나가기도 진영 검사가 먼저
		end)

		t.test("NoClan: 활성 클랜이 없음 · NoChannel: 목록에 없는 채널(빈 문자열 포함)", function()
			expect(join({ ActiveClanId = "<nil>" })).toBe(Code.NoClan)
			expect(join({ ChannelId = "Ch9" })).toBe(Code.NoChannel)
			expect(join({ ChannelId = "" })).toBe(Code.NoChannel)
			expect(join({ Channels = {} })).toBe(Code.NoChannel)
		end)

		t.test("검사 순서: Invalid → WrongFaction → NoClan → NoChannel → Ok", function()
			local input = base()
			input.ChannelId = 5
			input.Faction = "Monster"
			input.ActiveClanId = nil
			input.ChannelId = 5
			walk(RadioRules.checkJoinClan, input, {
				{ Code.Invalid, { ChannelId = "Ch9" } },
				{ Code.WrongFaction, { Faction = "Civilian" } },
				{ Code.NoClan, { ActiveClanId = "Clan_1" } },
				{ Code.NoChannel, { ChannelId = "Ch2" } },
				{ Code.Ok },
			})
		end)

		t.test("입력을 바꾸지 않는다", function()
			local input = base()
			local before = deepCopy(input)
			RadioRules.checkJoinClan(input)
			expect(input).toEqual(before)
		end)
	end)

	t.describe("checkTarget", function()
		local function target(faction, value, has)
			return RadioRules.checkTarget({
				Faction = faction,
				Target = value,
				Targets = Access.Targets,
				Has = has or { Frequency = true, Clan = true },
				Access = Access,
			})
		end

		t.test("멤버십이 있는 종류는 Ok", function()
			expect(target("Civilian", "Frequency")).toBe(Code.Ok)
			expect(target("Military", "Clan")).toBe(Code.Ok)
		end)

		t.test("Invalid: 모르는 문자열·문자열이 아닌 값·nil", function()
			for _, value in { "Both", "frequency", "", 5, true, {} } do
				expect(target("Civilian", value)).toBe(Code.Invalid)
			end
			expect(target("Civilian", nil)).toBe(Code.Invalid)
		end)

		t.test("WrongFaction: 괴수·진영 없음 · NoTarget: 그 종류의 멤버십 없음", function()
			expect(target("Monster", "Frequency")).toBe(Code.WrongFaction)
			expect(target(nil, "Frequency")).toBe(Code.WrongFaction)
			expect(target("Civilian", "Frequency", { Frequency = false, Clan = true })).toBe(Code.NoTarget)
			expect(target("Civilian", "Clan", { Frequency = true, Clan = false })).toBe(Code.NoTarget)
			expect(target("Civilian", "Clan", { Frequency = false, Clan = false })).toBe(Code.NoTarget)
		end)

		t.test("검사 순서: Invalid → WrongFaction → NoTarget → Ok", function()
			local input = {
				Faction = "Monster",
				Target = "Nope",
				Targets = Access.Targets,
				Has = { Frequency = false, Clan = false },
				Access = Access,
			}
			walk(RadioRules.checkTarget, input, {
				{ Code.Invalid, { Target = "Frequency" } },
				{ Code.WrongFaction, { Faction = "Civilian" } },
				{ Code.NoTarget, { Has = { Frequency = true, Clan = false } } },
				{ Code.Ok },
			})
		end)
	end)

	t.describe("checkTransmit", function()
		local function base()
			return {
				Faction = "Civilian",
				Access = Access,
				Phase = "Alive",
				AlivePhase = "Alive",
				VoiceEnabled = true,
				Voice = "Yes",
				HasMic = true,
				TargetKey = "F300",
				IsTransmitting = false,
				ActiveTransmitters = 0,
				MaxConcurrent = Radio.Voice.MaxConcurrentTransmitters,
			}
		end

		local function transmit(extra)
			local input = base()
			for key, value in extra do
				if value == "<nil>" then
					value = nil
				end
				input[key] = value
			end
			return RadioRules.checkTransmit(input)
		end

		t.test("모든 조건이 맞으면 Ok(군인도)", function()
			expect(transmit({})).toBe(Code.Ok)
			expect(transmit({ Faction = "Military" })).toBe(Code.Ok)
		end)

		t.test("각 거절 사유", function()
			expect(transmit({ Faction = "Monster" })).toBe(Code.WrongFaction)
			expect(transmit({ Faction = "<nil>" })).toBe(Code.WrongFaction)
			expect(transmit({ Phase = "Dead" })).toBe(Code.NotAlive)
			expect(transmit({ Phase = "<nil>" })).toBe(Code.NotAlive)
			expect(transmit({ TargetKey = "<nil>" })).toBe(Code.NoTarget)
			expect(transmit({ VoiceEnabled = false })).toBe(Code.NoVoice)
			expect(transmit({ Voice = "No" })).toBe(Code.NoVoice)
			expect(transmit({ Voice = "Unknown" })).toBe(Code.NoVoice) -- '확인 중'도 거절
			expect(transmit({ HasMic = false })).toBe(Code.NoMic)
		end)

		t.test(
			"Congested: 동시 송신 상한에 닿으면 새 송신만 거절(이미 송신 중이면 멱등 Ok)",
			function()
				local max = Radio.Voice.MaxConcurrentTransmitters
				expect(transmit({ ActiveTransmitters = max - 1 })).toBe(Code.Ok)
				expect(transmit({ ActiveTransmitters = max })).toBe(Code.Congested)
				expect(transmit({ ActiveTransmitters = max + 3 })).toBe(Code.Congested)
				expect(transmit({ ActiveTransmitters = max, IsTransmitting = true })).toBe(Code.Ok)
			end
		)

		t.test(
			"검사 순서: WrongFaction → NotAlive → NoTarget → NoVoice → NoMic → Congested → Ok",
			function()
				local input = base()
				input.Faction = "Monster"
				input.Phase = "Dead"
				input.TargetKey = nil
				input.VoiceEnabled = false
				input.Voice = "No"
				input.HasMic = false
				input.ActiveTransmitters = input.MaxConcurrent
				walk(RadioRules.checkTransmit, input, {
					{ Code.WrongFaction, { Faction = "Civilian" } },
					{ Code.NotAlive, { Phase = "Alive" } },
					{ Code.NoTarget, { TargetKey = "F300" } },
					{ Code.NoVoice, { VoiceEnabled = true, Voice = "Yes" } },
					{ Code.NoMic, { HasMic = true } },
					{ Code.Congested, { ActiveTransmitters = 0 } },
					{ Code.Ok },
				})
			end
		)

		t.test("입력을 바꾸지 않는다", function()
			local input = base()
			local before = deepCopy(input)
			RadioRules.checkTransmit(input)
			expect(input).toEqual(before)
		end)
	end)
end
