--!nonstrict
-- Logic/ClanName 의 스펙: 이름 검증·정규화 키·64비트 해시·DataStore 키·ID 형식. 계약: docs/stages/stage-2b.md §3.1, §9.2 (이름 규칙), D-043.
-- 수치는 실제 Config.Clan 에서 읽는다(경계값은 설정값 ± 1 로 만든다).
return function(t)
	local expect = t.expect
	local ClanName = t.load("shared/Logic/ClanName")
	local ClanRules = t.load("shared/Logic/ClanRules")
	local Names = t.load("shared/Names")
	local cfg = t.load("shared/Config/Clan")

	local GUID = "123e4567-e89b-12d3-a456-426614174000" -- GenerateGUID(false) 모양(36자)

	-- 안 보이는 글자·제어 글자·전각 등은 코드 포인트로 만든다(소스에 그대로 쓰면 사람이 알아보기 어렵다)
	local function cp(...)
		return utf8.char(...)
	end

	local function validate(raw, kind)
		return ClanName.validate(cfg, raw, kind or "Clan")
	end

	local function codeOf(raw, kind)
		local _, _, code = validate(raw, kind)
		return code
	end

	t.describe("validate: 사양 — 허용 문자(한글 음절·영문·숫자·공백·-·_)", function()
		t.test(
			"허용 문자로만 된 이름은 그대로 통과하고 (true, 이름, Ok) 를 돌려준다",
			function()
				for _, name in { "붉은여우", "Red Fox", "red-fox", "Red_Fox", "한글 abc 123", "ab", "가힣" } do
					local ok, cleaned, code = validate(name)
					expect({ name, ok, cleaned, code }).toEqual({ name, true, name, "Ok" })
				end
			end
		)

		t.test(
			"한글 음절 범위의 경계: U+AC00·U+D7A3 은 허용, 바로 밖(U+ABFF·U+D7A4)은 NameBadChar",
			function()
				expect(codeOf(cp(0xAC00, 0xAC00))).toBe("Ok")
				expect(codeOf(cp(0xD7A3, 0xD7A3))).toBe("Ok")
				expect(codeOf(cp(0xAC00, 0xABFF))).toBe("NameBadChar")
				expect(codeOf(cp(0xAC00, 0xD7A4))).toBe("NameBadChar")
			end
		)

		t.test(
			"제어·보이지 않는·양방향 제어·전각·이모지 등 허용 목록 밖의 글자는 모두 NameBadChar",
			function()
				local bad = {
					["NUL"] = "a" .. cp(0) .. "b",
					["탭"] = "a\tb",
					["줄바꿈"] = "a\nb",
					["캐리지 리턴"] = "a\rb",
					["DEL"] = "a" .. cp(0x7F) .. "b",
					["C1 제어"] = "a" .. cp(0x85) .. "b",
					["NBSP"] = "a" .. cp(0xA0) .. "b",
					["소프트 하이픈"] = "a" .. cp(0xAD) .. "b",
					["폭 없는 공백 U+200B"] = "a" .. cp(0x200B) .. "b",
					["U+200C"] = "a" .. cp(0x200C) .. "b",
					["U+200F"] = "a" .. cp(0x200F) .. "b",
					["줄 구분 U+2028"] = "a" .. cp(0x2028) .. "b",
					["양방향 U+202A"] = "a" .. cp(0x202A) .. "b",
					["양방향 U+202E"] = "a" .. cp(0x202E) .. "b",
					["U+2060"] = "a" .. cp(0x2060) .. "b",
					["양방향 U+2066"] = "a" .. cp(0x2066) .. "b",
					["양방향 U+2069"] = "a" .. cp(0x2069) .. "b",
					["BOM U+FEFF"] = "a" .. cp(0xFEFF) .. "b",
					["전각 공백"] = "a" .. cp(0x3000) .. "b",
					["전각 영문"] = cp(0xFF21, 0xFF22),
					["호환 자모"] = cp(0x3131, 0x3134),
					["결합 문자"] = "a" .. cp(0x0301),
					["이모지"] = "a" .. cp(0x1F600),
					["문장부호"] = "a.b",
					["따옴표"] = 'a"b',
					["슬래시"] = "a/b",
					["대괄호"] = "a[b]",
				}
				for label, name in bad do
					expect({ label, codeOf(name) }).toEqual({ label, "NameBadChar" })
					expect({ label, codeOf(name, "Channel") }).toEqual({ label, "NameBadChar" })
				end
			end
		)

		t.test("올바르지 않은 UTF-8 은 NameBadChar", function()
			expect(codeOf(string.char(0x61, 0xFF, 0xFE, 0x62))).toBe("NameBadChar")
			expect(codeOf(string.char(0xEA, 0xB0))).toBe("NameBadChar") -- 한글 첫 두 바이트만(잘림)
		end)

		t.test("거절하면 이름 자리가 nil 이다", function()
			local ok, cleaned, code = validate("a.b")
			expect({ ok, cleaned, code }).toEqual({ false, nil, "NameBadChar" })
		end)
	end)

	t.describe("validate: 입력 형식(파싱 전 거절)", function()
		t.test("문자열이 아니면 Invalid", function()
			for _, value in { 1, true, {}, function() end } do
				expect({ type(value), codeOf(value) }).toEqual({ type(value), "Invalid" })
			end
			expect(codeOf(nil)).toBe("Invalid")
		end)

		t.test("MaxInputBytes 바이트 초과는 Invalid, 이하는 파싱한다(경계)", function()
			expect(codeOf(string.rep("a", cfg.MaxInputBytes + 1))).toBe("Invalid")
			expect(codeOf(string.rep("a", cfg.MaxInputBytes))).toBe("NameTooLong") -- 파싱을 통과해 길이 검사에서 걸린다
			-- 바이트 기준: 한글 한 글자는 3바이트
			expect(codeOf(string.rep("가", math.floor(cfg.MaxInputBytes / 3) + 1))).toBe("Invalid")
		end)

		t.test("검사 순서: 입력 형식 → UTF-8 → 허용 문자 → 비어 있음 → 길이", function()
			-- 너무 길면서 글자도 나쁘면 NameBadChar (글자 검사가 길이 검사보다 먼저)
			expect(codeOf(string.rep("a", cfg.Name.MaxLength + 1) .. ".")).toBe("NameBadChar")
			-- 바이트 한도를 넘으면 글자가 나빠도 Invalid (파싱하지 않는다)
			expect(codeOf(string.rep("a", cfg.MaxInputBytes) .. ".")).toBe("Invalid")
			-- 비어 있음은 길이보다 먼저(채널 최소 길이가 1 이라도 빈 이름은 NameEmpty)
			expect(codeOf("   ", "Channel")).toBe("NameEmpty")
		end)
	end)

	t.describe("validate: 공백 정리와 길이(utf8 글자 수)", function()
		t.test("앞뒤 공백 제거, 연속 공백은 1개로(정리된 이름이 저장된다)", function()
			local ok, cleaned = validate("   Red     Fox   ")
			expect({ ok, cleaned }).toEqual({ true, "Red Fox" })
			local _, hangul = validate(" 붉은    여우 ")
			expect(hangul).toBe("붉은 여우")
		end)

		t.test("빈 문자열·공백뿐인 이름은 NameEmpty", function()
			expect(codeOf("")).toBe("NameEmpty")
			expect(codeOf("     ")).toBe("NameEmpty")
		end)

		t.test("길이는 정리한 뒤에 잰다: 공백이 많아도 정리 결과가 짧으면 통과", function()
			local padded = "a" .. string.rep(" ", cfg.Name.MaxLength + 3) .. "b" -- 정리하면 3글자
			expect(#padded).toBeLessThanOrEqual(cfg.MaxInputBytes)
			local ok, cleaned = validate(padded)
			expect({ ok, cleaned }).toEqual({ true, "a b" })
		end)

		t.test("클랜 이름 경계: Min-1 은 NameTooShort, Min·Max 는 통과, Max+1 은 NameTooLong", function()
			local limits = cfg.Name
			expect(codeOf(string.rep("a", limits.MinLength - 1))).toBe("NameTooShort")
			expect(codeOf(string.rep("a", limits.MinLength))).toBe("Ok")
			expect(codeOf(string.rep("a", limits.MaxLength))).toBe("Ok")
			expect(codeOf(string.rep("a", limits.MaxLength + 1))).toBe("NameTooLong")
		end)

		t.test(
			"글자 수는 utf8 글자 수: 한글 Max 자는 통과(바이트는 3배), Max+1 자는 NameTooLong",
			function()
				expect(codeOf(string.rep("가", cfg.Name.MaxLength))).toBe("Ok")
				expect(#string.rep("가", cfg.Name.MaxLength)).toBe(cfg.Name.MaxLength * 3)
				expect(codeOf(string.rep("가", cfg.Name.MaxLength + 1))).toBe("NameTooLong")
				expect(codeOf("가")).toBe("NameTooShort")
			end
		)

		t.test("채널 이름은 ChannelName 한도를 쓴다(클랜 이름 한도와 별개)", function()
			local limits = cfg.ChannelName
			expect(codeOf(string.rep("a", limits.MinLength), "Channel")).toBe("Ok")
			expect(codeOf(string.rep("a", limits.MaxLength), "Channel")).toBe("Ok")
			expect(codeOf(string.rep("a", limits.MaxLength + 1), "Channel")).toBe("NameTooLong")
			if limits.MinLength > 1 then
				expect(codeOf(string.rep("a", limits.MinLength - 1), "Channel")).toBe("NameTooShort")
			end
			-- 클랜 이름 최소가 채널 최소보다 크면 한 글자 이름이 채널에서만 통과한다(설정 관계에 따라)
			expect(codeOf("a", "Channel") == "Ok").toBe(limits.MinLength <= 1)
		end)

		t.test("kind 가 Clan/Channel 이 아니면 내부 오류", function()
			expect(function()
				ClanName.validate(cfg, "abc", "Other")
			end).toThrow("kind")
		end)
	end)

	t.describe("validate: 비교할 내용이 없는 이름", function()
		t.test("공백·-·_ 만 있는 이름은 길이를 채워도 NameBadChar", function()
			for _, name in { "--", "- -", "__", "_-_", " - _ " } do
				expect({ name, codeOf(name) }).toEqual({ name, "NameBadChar" })
			end
			expect(codeOf("-", "Channel") == "NameBadChar" or cfg.ChannelName.MinLength > 1).toBe(true)
		end)

		t.test("그래도 구분자가 섞인 보통 이름은 통과", function()
			expect(codeOf("a-")).toBe("Ok")
			expect(codeOf("_가")).toBe("Ok")
		end)
	end)

	t.describe("key: 비교 키 — 대소문자·공백·-·_ 무시", function()
		t.test('"Red Fox" · "red-fox" · "REDFOX" · "red_fox" 는 같은 키', function()
			local expected = ClanName.key("Red Fox")
			expect(expected).toBe("redfox")
			for _, name in { "red-fox", "REDFOX", "red_fox", "Red - Fox", "r e d f o x", "RED__FOX" } do
				expect({ name, ClanName.key(name) }).toEqual({ name, expected })
			end
		end)

		t.test("정리되지 않은 입력(앞뒤·연속 공백)도 정리된 입력과 같은 키", function()
			expect(ClanName.key("  Red   Fox ")).toBe(ClanName.key("Red Fox"))
		end)

		t.test("한글·숫자는 그대로 두고 공백만 지운다", function()
			expect(ClanName.key("붉은 여우 7")).toBe("붉은여우7")
			expect(ClanName.key("A1-b2")).toBe("a1b2")
		end)

		t.test("다른 이름은 다른 키", function()
			expect(ClanName.key("Red Fox")).never.toBe(ClanName.key("Red Fax"))
			expect(ClanName.key("a1")).never.toBe(ClanName.key("a2"))
		end)
	end)

	t.describe("hash: 64비트 비암호 해시", function()
		t.test("같은 입력은 같은 출력(결정적), 길이는 NameHashLength 고정, 소문자 16진", function()
			for _, key in { "", "a", "redfox", "붉은여우", string.rep("가", 200), string.rep("x", 5000) } do
				local first = ClanName.hash(key, cfg.NameHashLength)
				expect(ClanName.hash(key, cfg.NameHashLength)).toBe(first)
				expect(#first).toBe(cfg.NameHashLength)
				expect(string.match(first, "^[0-9a-f]+$")).toBe(first)
			end
		end)

		t.test("앞 절반은 표준 FNV-1a 32비트(알려진 값): '' · 'a' · 'foobar'", function()
			expect(string.sub(ClanName.hash("", 16), 1, 8)).toBe("811c9dc5")
			expect(string.sub(ClanName.hash("a", 16), 1, 8)).toBe("e40c292c")
			expect(string.sub(ClanName.hash("foobar", 16), 1, 8)).toBe("bf9cf968")
		end)

		t.test("짧은 길이는 긴 해시의 앞부분이고, 1~16 의 정수가 아니면 내부 오류", function()
			local full = ClanName.hash("redfox", 16)
			expect(ClanName.hash("redfox", 8)).toBe(string.sub(full, 1, 8))
			expect(#ClanName.hash("redfox", 1)).toBe(1)
			for _, bad in { 0, 17, -1, 2.5 } do
				expect(function()
					ClanName.hash("redfox", bad)
				end).toThrow("hexLength")
			end
		end)

		t.test("서로 다른 키 수천 개에서 충돌이 없다(분포 확인)", function()
			local seen = {}
			local count = 0
			for i = 1, 3000 do
				for _, key in { "clan" .. i, "붉은" .. i, tostring(i) .. "x" } do
					local h = ClanName.hash(key, cfg.NameHashLength)
					expect({ key, seen[h] }).toEqual({ key, nil })
					seen[h] = key
					count += 1
				end
			end
			expect(count).toBe(9000)
		end)

		t.test("두 절반은 서로 다른 해시다(같은 값을 두 번 이어 붙이지 않는다)", function()
			for _, key in { "redfox", "붉은여우", "a", "ironwolves", "zz9" } do
				local h = ClanName.hash(key, 16)
				expect({ key, string.sub(h, 1, 8) }).never.toEqual({ key, string.sub(h, 9, 16) })
			end
		end)

		t.test("한 글자만 달라도 두 절반이 모두 바뀐다(두 해시가 독립)", function()
			local a, b = ClanName.hash("redfox1", 16), ClanName.hash("redfox2", 16)
			expect(string.sub(a, 1, 8)).never.toBe(string.sub(b, 1, 8))
			expect(string.sub(a, 9, 16)).never.toBe(string.sub(b, 9, 16))
		end)
	end)

	t.describe("claimKey · recordKey · 클랜 ID", function()
		t.test("claimKey = NameKeyPrefix .. 진영 .. _ .. 해시, 같은 이름·진영이면 같은 키", function()
			local key = ClanName.key("Red Fox")
			local claim = ClanName.claimKey(cfg, "Civilian", key)
			expect(claim).toBe(cfg.NameKeyPrefix .. "Civilian_" .. ClanName.hash(key, cfg.NameHashLength))
			expect(ClanName.claimKey(cfg, "Civilian", ClanName.key("red-fox"))).toBe(claim)
		end)

		t.test("진영이 다르면 키가 다르다(진영별로 이름 공간이 분리)", function()
			local key = ClanName.key("Red Fox")
			expect(ClanName.claimKey(cfg, "Civilian", key)).never.toBe(ClanName.claimKey(cfg, "Military", key))
		end)

		t.test(
			"한글 이름이어도 키 길이는 고정이고 MaxKeyLength 이하(가장 긴 진영 이름, 가장 긴 이름)",
			function()
				local longest = ""
				for _, faction in Names.Faction do
					if #faction > #longest then
						longest = faction
					end
				end
				local lengths = {}
				for _, name in { "가나", string.rep("힣", cfg.Name.MaxLength), string.rep("x", 500) } do
					local claim = ClanName.claimKey(cfg, longest, ClanName.key(name))
					lengths[#claim] = true
					expect(#claim).toBeLessThanOrEqual(cfg.MaxKeyLength)
				end
				expect(next(lengths, next(lengths))).toBeNil() -- 길이가 한 가지뿐
			end
		)

		t.test("진영이 영문 식별자가 아니면 내부 오류(키가 흔들리면 안 된다)", function()
			for _, bad in { "", "Civ_ilian", "민간인", "Civ ilian", "1Civ", "a/b" } do
				expect(function()
					ClanName.claimKey(cfg, bad, "k")
				end).toThrow("진영")
			end
			expect(function()
				ClanName.claimKey(cfg, nil, "k")
			end).toThrow("진영")
		end)

		t.test("recordKey 는 클랜 ID 그대로", function()
			expect(ClanName.recordKey(cfg, "Clan_x")).toBe("Clan_x")
		end)

		t.test("newClanId = RecordKeyPrefix .. GUID, 키 길이 한도를 넘거나 비면 내부 오류", function()
			local id = ClanName.newClanId(cfg, GUID)
			expect(id).toBe(cfg.RecordKeyPrefix .. GUID)
			expect(#id).toBeLessThanOrEqual(cfg.MaxKeyLength)
			expect(ClanName.isClanId(cfg, id)).toBe(true)
			expect(function()
				ClanName.newClanId(cfg, string.rep("a", cfg.MaxKeyLength))
			end).toThrow("키 길이")
			expect(function()
				ClanName.newClanId(cfg, "")
			end).toThrow("guid")
		end)
	end)

	t.describe(
		"isClanId · isChannelId (리모트로 받은 값의 형식 검사 — 오류를 던지지 않는다)",
		function()
			t.test("클랜 ID: 접두어 + 1글자 이상 + 허용 문자, 길이 ≤ MaxKeyLength", function()
				local room = cfg.MaxKeyLength - #cfg.RecordKeyPrefix
				expect(ClanName.isClanId(cfg, cfg.RecordKeyPrefix .. "a")).toBe(true)
				expect(ClanName.isClanId(cfg, cfg.RecordKeyPrefix .. GUID)).toBe(true)
				expect(ClanName.isClanId(cfg, cfg.RecordKeyPrefix .. string.rep("a", room))).toBe(true) -- 한도 딱
				expect(ClanName.isClanId(cfg, cfg.RecordKeyPrefix .. string.rep("a", room + 1))).toBe(false)
			end)

			t.test("클랜 ID 거절: 접두어 없음·접두어뿐·허용 밖 문자·문자열 아님", function()
				local bad = {
					{ "접두어뿐", cfg.RecordKeyPrefix },
					{ "접두어 없음", "abc" },
					{ "대소문자 다른 접두어", string.lower(cfg.RecordKeyPrefix) .. "a" },
					{ "빈 문자열", "" },
					{ "공백", cfg.RecordKeyPrefix .. "a b" },
					{ "줄바꿈", cfg.RecordKeyPrefix .. "a\nb" },
					{ "슬래시", cfg.RecordKeyPrefix .. "a/b" },
					{ "마침표", cfg.RecordKeyPrefix .. "a.b" },
					{ "한글", cfg.RecordKeyPrefix .. "가" },
					{ "NUL", cfg.RecordKeyPrefix .. "a\0" },
				}
				for _, case in bad do
					expect({ case[1], ClanName.isClanId(cfg, case[2]) }).toEqual({ case[1], false })
				end
				for _, value in { 1, true, {}, function() end } do
					expect(ClanName.isClanId(cfg, value)).toBe(false)
				end
				expect(ClanName.isClanId(cfg, nil)).toBe(false)
			end)

			t.test("채널 ID: 접두어 + 10진 숫자 1자리 이상, 전체 길이 ≤ 16", function()
				local prefix = cfg.ChannelIdPrefix
				for _, id in { prefix .. "1", prefix .. "12", prefix .. "007", prefix .. string.rep("9", 16 - #prefix) } do
					expect({ id, ClanName.isChannelId(cfg, id) }).toEqual({ id, true })
				end
				local bad = {
					prefix,
					prefix .. "x",
					prefix .. "1a",
					prefix .. "-1",
					prefix .. "1.5",
					prefix .. " 1",
					string.lower(prefix) .. "1",
					"1",
					"",
					prefix .. string.rep("9", 17 - #prefix), -- 길이 17
				}
				for _, id in bad do
					expect({ id, ClanName.isChannelId(cfg, id) }).toEqual({ id, false })
				end
				for _, value in { 1, true, {}, function() end } do
					expect(ClanName.isChannelId(cfg, value)).toBe(false)
				end
				expect(ClanName.isChannelId(cfg, nil)).toBe(false)
			end)
		end
	)

	t.describe("코드 표", function()
		t.test("ClanName.Code 의 문자열은 모두 ClanRules.Code 와 같은 키·값", function()
			for key, value in ClanName.Code do
				expect({ key, ClanRules.Code[key] }).toEqual({ key, value })
			end
		end)
	end)
end
