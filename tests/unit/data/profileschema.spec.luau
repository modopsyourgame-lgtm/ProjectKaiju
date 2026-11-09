--!nonstrict
-- Logic/ProfileSchema 의 스펙. 계약: docs/stages/stage-2a.md §3.2, §9.2 (스키마·손상 보존).
-- 사양 문장("손상·알 수 없는 것은 지우지 않는다", "NaN·무한대·음수는 잔액에 들어갈 수 없다")을 테스트 이름으로 옮겼다.
return function(t)
	local expect = t.expect
	local Schema = t.load("shared/Logic/ProfileSchema")
	local TableUtil = t.load("shared/Util/TableUtil")
	local Rng = t.load("shared/Util/Rng")

	local NOW = 1700000000
	-- 경계값을 쉽게 보려고 작은 한도를 쓴다(실제 Config 값과의 일치는 stage2a_consistency 스펙이 본다)
	local OPTS = { Now = NOW, MaxBalance = 1000, MaxRecoveredEntries = 3, MaxRecoveredBytes = 64 }

	local function sanitize(raw, overrides)
		local options = table.clone(OPTS)
		for k, v in overrides or {} do
			options[k] = v
		end
		return Schema.sanitize(raw, options)
	end

	-- 순환 참조도 얼리는 깊은 동결(입력을 고치면 즉시 오류가 나게)
	local function freezeAll(value, seen)
		seen = seen or {}
		if type(value) == "table" and not seen[value] then
			seen[value] = true
			for k, v in value do
				freezeAll(k, seen)
				freezeAll(v, seen)
			end
			table.freeze(value)
		end
		return value
	end

	local function valid()
		return {
			Version = 1,
			Points = 250,
			Unlocked = { NonBio_Land_T1 = true, Mil_Tank_T1 = true },
			MonsterUpgrades = { Bio_Land_T1 = { MaxHealth = 2, Regen = 1 } },
			ClanIds = { Military = "clan-1" },
			Stats = { Sessions = 3, FirstJoinAt = 100, LastSeenAt = 200, PointsEarned = 900, PointsSpent = 650 },
			Recovered = {},
		}
	end

	-- 기준 JSON 인코더(실제 크기 비교용). 제어 문자는 \u00XX. ascii == true 면 비 ASCII 글자도 \uXXXX(서로게이트 쌍 포함)로 쓰는 인코더를 흉내 낸다
	local function encode(value, ascii)
		local kind = type(value)
		if kind == "string" then
			local out = string.gsub(value, '[%c"\\]', function(c)
				return c == '"' and '\\"' or c == "\\" and "\\\\" or string.format("\\u%04x", string.byte(c))
			end)
			if ascii then
				out = string.gsub(out, utf8.charpattern, function(ch)
					local cp = utf8.codepoint(ch)
					if cp < 128 then
						return ch
					elseif cp < 0x10000 then
						return string.format("\\u%04x", cp)
					end
					cp -= 0x10000
					return string.format("\\u%04x\\u%04x", 0xD800 + cp // 1024, 0xDC00 + cp % 1024)
				end)
			end
			return '"' .. out .. '"'
		elseif kind ~= "table" then
			return kind == "number" and string.format("%.17g", value) or tostring(value)
		end
		local parts = {}
		if #value > 0 then
			for _, item in value do
				table.insert(parts, encode(item, ascii))
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		for key, item in value do
			table.insert(parts, encode(key, ascii) .. ":" .. encode(item, ascii))
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end

	----------------------------------------------------------------------
	t.describe("sanitize: 정상 데이터와 새 프로필", function()
		t.test("기본 프로필은 필드가 다 채워지고 저장 가능, now 가 이상하면 0", function()
			local profile = Schema.new(NOW)
			expect(profile.Version).toBe(Schema.CURRENT_VERSION)
			expect(profile.Stats.FirstJoinAt + profile.Stats.LastSeenAt).toBe(NOW * 2)
			expect(profile.Stats.Sessions + profile.Stats.PointsEarned + profile.Stats.PointsSpent).toBe(0)
			expect(Schema.isSerializable(profile)).toBe(true)
			expect(Schema.new(NOW)).never.toBe(profile)
			for _, bad in { 0 / 0, math.huge, -5, "x" } do
				expect(Schema.new(bad).Stats.FirstJoinAt).toBe(0)
			end
		end)

		t.test("raw == nil 이면 새 프로필(WasNew)", function()
			local profile, report = sanitize(nil)
			expect(profile).toEqual(Schema.new(NOW))
			expect(report.WasNew).toBe(true)
			expect(#report.Repaired).toBe(0)
		end)

		t.test("올바른 프로필은 그대로이고 입력은 고치지 않는다(동결·새 테이블)", function()
			local raw = freezeAll(valid())
			local profile, report = sanitize(raw)
			expect(profile).toEqual(valid())
			expect(profile).never.toBe(raw)
			expect(profile.Unlocked).never.toBe(raw.Unlocked)
			expect(report.Repaired).toEqual({})
			expect(report.FromVersion).toBe(1)
			expect(report.Migrated).toBe(false)
			expect(report.WasNew).toBe(false)
		end)

		t.test("sanitize 는 멱등이다(두 번째는 고칠 것이 없다)", function()
			local raw = valid()
			raw.Points = "abc"
			raw.Unlocked.Bad = 5
			raw.Mystery = { 1, 2 }
			local once = sanitize(raw)
			local twice, report = sanitize(once)
			expect(twice).toEqual(once)
			expect(#report.Repaired).toBe(0)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("sanitize: 알 수 없는 것은 지우지 않는다 (D-032)", function()
		t.test("알 수 없는 필드와 알 수 없는 해금 ID 를 지우지 않는다", function()
			local raw = valid()
			raw.Unlocked.Future_Item_X = true
			raw.Zeta = { A = 1, List = { 1, 2, 3 } }
			raw.Alpha = "keep"
			local profile, report = sanitize(raw)
			expect(profile.Unlocked.Future_Item_X).toBe(true)
			expect(profile.Zeta).toEqual({ A = 1, List = { 1, 2, 3 } })
			expect(profile.Zeta).never.toBe(raw.Zeta)
			expect(profile.Alpha).toBe("keep")
			expect(report.UnknownFields).toEqual({ "Alpha", "Zeta" })
		end)

		t.test("ClanIds·알 수 없는 괴수/업그레이드 ID 는 형식이 맞으면 보존한다", function()
			local raw = valid()
			raw.MonsterUpgrades.Bio_Future_T9 = { Armor = 4 }
			raw.MonsterUpgrades.Bio_Land_T1.NewUpgrade = 7
			raw.ClanIds.Aliens = "clan-x"
			raw.Stats.Kills = 12
			local profile = sanitize(raw)
			expect(profile.MonsterUpgrades.Bio_Future_T9).toEqual({ Armor = 4 })
			expect(profile.MonsterUpgrades.Bio_Land_T1.NewUpgrade).toBe(7)
			expect(profile.ClanIds).toEqual({ Military = "clan-1", Aliens = "clan-x" })
			expect(profile.Stats.Kills).toBe(12)
		end)

		t.test("저장할 수 없는 알 수 없는 필드는 문자열로 Recovered 에만 남긴다", function()
			local raw = valid()
			raw.Weird = { Bad = 0 / 0 }
			local profile, report = sanitize(raw)
			expect(profile.Weird).toBeNil()
			expect(Schema.isSerializable(profile)).toBe(true)
			expect(profile.Recovered.Weird).toBeType("string")
			expect(report.Repaired).toEqual({ "Weird" })
		end)

		t.test("Unlocked 의 false 는 해금 아님이라는 올바른 표현이라 조용히 버린다", function()
			local raw = valid()
			raw.Unlocked.Revoked = false
			local profile, report = sanitize(raw)
			expect(profile.Unlocked.Revoked).toBeNil()
			expect(#report.Repaired).toBe(0)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("sanitize: 알려진 필드의 손상값은 대체하고 원본을 보존한다", function()
		t.test("손상된 Points 는 0 으로 대체하고 원본을 Recovered 에 보존한다", function()
			local raw = valid()
			raw.Points = "abc"
			local profile, report = sanitize(raw)
			expect(profile.Points).toBe(0)
			expect(profile.Recovered.Points).toBe("abc")
			expect(report.Repaired).toEqual({ "Points" })
		end)

		t.test("NaN·무한대·음수는 잔액에 들어갈 수 없다", function()
			for _, bad in { 0 / 0, math.huge, -math.huge, -1, -0.5, {}, true } do
				local raw = valid()
				raw.Points = bad
				local profile = sanitize(raw)
				expect(profile.Points).toBe(0)
				expect(profile.Recovered.Points).never.toBeNil()
				expect(Schema.isSerializable(profile)).toBe(true)
			end
		end)

		t.test("Points 경계: 0·MaxBalance 그대로, +1 은 잘라 내고, 소수는 내림, -0 은 0", function()
			local function pointsOf(value)
				local raw = valid()
				raw.Points = value
				return sanitize(raw)
			end
			expect(pointsOf(0).Points).toBe(0)
			expect(pointsOf(OPTS.MaxBalance).Points).toBe(OPTS.MaxBalance)
			local clamped = pointsOf(OPTS.MaxBalance + 1)
			expect(clamped.Points).toBe(OPTS.MaxBalance)
			expect(clamped.Recovered.Points).toBe(OPTS.MaxBalance + 1)
			expect(pointsOf(12.9).Points).toBe(12)
			expect(next(pointsOf(12.9).Recovered)).toBeNil() -- 내림은 손상이 아니라 정규화
			expect(1 / pointsOf(-0).Points).toBe(math.huge) -- +0
		end)

		t.test("Unlocked: 값이 true 인 문자열 키만 남기고 나머지는 손상으로 기록", function()
			local raw = valid()
			raw.Unlocked = { Good = true, Num = 5, Str = "yes", Tbl = {}, [""] = true, [1] = true }
			local profile, report = sanitize(raw, { MaxRecoveredEntries = 10 })
			expect(profile.Unlocked).toEqual({ Good = true })
			expect(table.concat(report.Repaired, ",")).toBe(
				"Unlocked.1,Unlocked.,Unlocked.Num,Unlocked.Str,Unlocked.Tbl"
			)
			expect(profile.Recovered["Unlocked.Num"]).toBe(5)
			expect(sanitize({ Unlocked = "X" }).Recovered.Unlocked).toBe("X")
		end)

		t.test("MonsterUpgrades: 0 이상 정수 레벨만(소수는 내림), 손상 항목만 버린다", function()
			local raw = valid()
			raw.MonsterUpgrades = {
				Bio_Land_T1 = { MaxHealth = 2.9, Regen = -1, DetectionRange = "x", Zero = 0 },
				Bio_Sea_T1 = "oops",
				Bio_Air_T1 = { MaxHealth = 5 },
			}
			local profile, report = sanitize(raw, { MaxRecoveredEntries = 10 })
			expect(profile.MonsterUpgrades).toEqual({
				Bio_Land_T1 = { MaxHealth = 2, Zero = 0 },
				Bio_Air_T1 = { MaxHealth = 5 },
			})
			expect(report.Repaired).toEqual({
				"MonsterUpgrades.Bio_Land_T1.DetectionRange",
				"MonsterUpgrades.Bio_Land_T1.Regen",
				"MonsterUpgrades.Bio_Sea_T1",
			})
		end)

		t.test("ClanIds: 값은 비어 있지 않은 문자열만", function()
			local raw = valid()
			raw.ClanIds = { Military = "c1", Civilian = 5, Monster = "" }
			local profile, report = sanitize(raw)
			expect(profile.ClanIds).toEqual({ Military = "c1" })
			expect(report.Repaired).toEqual({ "ClanIds.Civilian", "ClanIds.Monster" })
		end)

		t.test("Stats: 유한한 0 이상만(손상은 기본값), 횟수는 정수, 없으면 기본값", function()
			local raw = valid()
			raw.Stats = { Sessions = -2, PointsEarned = 12.8, PointsSpent = 0 / 0, FirstJoinAt = "x" }
			local profile, report = sanitize(raw, { MaxRecoveredEntries = 10 })
			expect(profile.Stats.Sessions + profile.Stats.PointsSpent).toBe(0)
			expect(profile.Stats.PointsEarned).toBe(12)
			expect(profile.Stats.FirstJoinAt + profile.Stats.LastSeenAt).toBe(NOW * 2)
			expect(report.Repaired).toEqual({ "Stats.Sessions", "Stats.FirstJoinAt", "Stats.PointsSpent" })
			expect(sanitize({ Points = 5 }).Stats.FirstJoinAt).toBe(NOW) -- 옛 데이터에는 Stats 가 없다
			expect(sanitize({ Stats = 7 }).Recovered.Stats).toBe(7)
		end)

		t.test("Recovered 항목 수 상한: 넘는 항목은 버리고 report 에 센다", function()
			local raw = valid()
			raw.Points = "p"
			raw.Unlocked = { A = 1, B = 2, C = 3, D = 4 }
			local profile, report = sanitize(raw) -- MaxRecoveredEntries = 3
			expect(TableUtil.count(profile.Recovered)).toBe(3)
			expect(report.RecoveredDropped).toBe(2)
			expect(#report.Repaired).toBe(5)
		end)

		t.test("Recovered 크기 상한: 앞부분만 남기고 글자를 쪼개지 않는다", function()
			local raw = valid()
			raw.Points = string.rep("가", 100) -- 3바이트 글자
			raw.Stats = { Sessions = { string.rep("x", 500), string.rep("y", 500) } }
			local profile = sanitize(raw)
			local text = profile.Recovered.Points
			expect(#text).toBeLessThanOrEqual(OPTS.MaxRecoveredBytes)
			expect(utf8.len(text)).never.toBeNil()
			expect(string.sub(text, 1, 3)).toBe("가")
			expect(#profile.Recovered["Stats.Sessions"]).toBeLessThanOrEqual(OPTS.MaxRecoveredBytes)
			expect(Schema.isSerializable(profile)).toBe(true)
		end)

		t.test("이미 있던 Recovered 는 이어받고 낡은 원본을 덮어쓰지 않는다", function()
			local raw = valid()
			raw.Recovered = { Old1 = "a", Points = "first" }
			raw.Points = "second"
			raw.Stats = { Sessions = "s" }
			raw.Unlocked = { X = 1 }
			local profile, report = sanitize(raw) -- 상한 3: Old1, Points(낡은 것), Unlocked.X 까지
			expect(profile.Recovered).toEqual({ Old1 = "a", Points = "first", ["Unlocked.X"] = 1 })
			expect(report.RecoveredDropped).toBe(2)
			expect(sanitize({ Recovered = "boom" }).Recovered).toEqual({ Recovered = "boom" })
		end)
	end)

	----------------------------------------------------------------------
	t.describe("sanitize: 통째로 손상된 입력", function()
		t.test("raw 가 테이블이 아니면 기본 프로필 + Recovered._Root", function()
			for _, bad in { 5, "text", true } do
				local profile, report = sanitize(bad)
				expect(profile.Points).toBe(0)
				expect(profile.Recovered._Root).toBe(bad)
				expect(report.Repaired).toEqual({ "_Root" })
			end
			for _, odd in { print, 0 / 0 } do -- 직렬화 불가능하면 문자열로
				local profile = sanitize(odd)
				expect(profile.Recovered._Root).toBeType("string")
				expect(Schema.isSerializable(profile)).toBe(true)
			end
		end)

		t.test("숫자 키·UTF-8 아닌 키는 Recovered._BadKeys 로 옮기고 나머지는 정상 처리", function()
			local profile = sanitize({ Points = 10, [1] = "a", ["\255bad"] = 2 })
			expect(profile.Points).toBe(10)
			expect(profile.Recovered._BadKeys["1"]).toBe("a")
			expect(Schema.isSerializable(profile)).toBe(true)
			expect(sanitize({ 1, 2, 3 }).Recovered._BadKeys["2"]).toBe(2) -- 배열 모양 raw
		end)

		t.test("UTF-8 이 아닌 문자열은 손상으로 보고 항상 저장 가능한 결과를 낸다", function()
			local raw = valid()
			raw.Unlocked["\255x"] = true
			raw.ClanIds.Military = "\255"
			raw.Alpha = "\255"
			local profile = sanitize(raw, { MaxRecoveredEntries = 10 })
			expect(Schema.isSerializable(profile)).toBe(true)
			expect(profile.Unlocked).toEqual({ NonBio_Land_T1 = true, Mil_Tank_T1 = true })
			expect(profile.ClanIds.Military).toBeNil()
		end)
	end)

	----------------------------------------------------------------------
	t.describe("마이그레이션과 버전", function()
		local function withVersion(version, steps, body)
			local savedVersion, savedSteps = Schema.CURRENT_VERSION, Schema.Steps
			Schema.CURRENT_VERSION, Schema.Steps = version, steps
			local ok, err = pcall(body)
			Schema.CURRENT_VERSION, Schema.Steps = savedVersion, savedSteps
			if not ok then
				error(err, 0)
			end
		end

		t.test("Version 없는 옛 데이터를 마이그레이션한다(입력 불변)", function()
			local raw = { Points = 40, Mystery = "x" }
			local profile, report = sanitize(raw)
			expect(profile.Version).toBe(1)
			expect(profile.Points).toBe(40)
			expect(profile.Mystery).toBe("x")
			expect(report.Migrated).toBe(true)
			expect(report.FromVersion).toBe(0)
			expect(raw.Version).toBeNil()
		end)

		t.test("이상한 Version 은 0 으로 보고 원본을 Recovered 에 남긴다", function()
			for _, bad in { "abc", -1, 1.5, 0 / 0 } do
				local profile, report = sanitize({ Version = bad, Points = 3 })
				expect(profile.Version).toBe(1)
				expect(profile.Points).toBe(3)
				expect(report.FromVersion).toBe(0)
				expect(report.Repaired).toEqual({ "Version" })
			end
			expect(select(2, sanitize(valid())).Migrated).toBe(false) -- 현재 버전은 마이그레이션 안 함
		end)

		t.test("미래 버전 데이터는 다운그레이드하지 않는다", function()
			local raw = valid()
			raw.Version = 99
			raw.NewSystem = { Level = 3 }
			raw.Points = "abc"
			local profile, report = sanitize(raw)
			expect(profile.Version).toBe(99)
			expect(profile.NewSystem).toEqual({ Level = 3 })
			expect(profile.Points).toBe(0) -- 알려진 필드는 정리한다
			expect(report.FutureVersion).toBe(true)
			expect(report.Migrated).toBe(false)
			expect(report.FromVersion).toBe(99)
		end)

		t.test("migrate: 단계를 순서대로 실행, 입력 불변, Version 을 직접 붙인다", function()
			local order = {}
			local steps = {
				[1] = function(raw)
					table.insert(order, 1)
					return { Version = raw.Version, Keep = raw.Keep, A = "one" }
				end,
				[2] = function(raw)
					table.insert(order, 2)
					return { Keep = raw.Keep, A = raw.A, B = raw.A .. "+two" } -- Version 을 잊어도 migrate 가 붙인다
				end,
			}
			local raw = freezeAll({ Version = 1, Keep = true })
			local migrated, from, ran = Schema.migrate(raw, steps, 3)
			expect(order).toEqual({ 1, 2 })
			expect(migrated).toEqual({ Version = 3, Keep = true, A = "one", B = "one+two" })
			expect(from).toBe(1)
			expect(ran).toBe(2)
			expect(raw.A).toBeNil()
		end)

		t.test("migrate: 단계가 입력을 제자리에서 고쳐도 호출자의 원본은 그대로", function()
			local raw = { Version = 0, Inner = { N = 1 } }
			local migrated = Schema.migrate(raw, {
				[0] = function(r)
					r.Inner.N = 99
					return r
				end,
			}, 1)
			expect(migrated.Inner.N).toBe(99)
			expect(raw.Inner.N).toBe(1)
		end)

		t.test("migrate: 빠진 단계·잘못된 결과는 error, 목표 이상은 실행 안 함", function()
			expect(function()
				Schema.migrate({ Version = 1 }, {
					[1] = function(r)
						return r
					end,
				}, 3)
			end).toThrow("Steps[2]")
			expect(function()
				Schema.migrate({ Version = 0 }, {
					[0] = function()
						return 5
					end,
				}, 1)
			end).toThrow("Steps[0]")
			local boom = {
				[1] = function()
					error("실행하면 안 된다")
				end,
			}
			local same, from, ran = Schema.migrate({ Version = 5, X = 1 }, boom, 2)
			expect(same).toEqual({ Version = 5, X = 1 })
			expect(from).toBe(5)
			expect(ran).toBe(0)
			local text, textFrom, textRan = Schema.migrate("text")
			expect(text).toBe("text")
			expect(textFrom + textRan).toBe(0)
		end)

		t.test("sanitize 가 CURRENT_VERSION 까지 단계를 모두 실행한다(1 → 3)", function()
			local steps = {
				[0] = Schema.Steps[0],
				[1] = function(raw)
					return { Version = 2, Points = (raw.Points or 0) + 10, Old = raw.Old }
				end,
				[2] = function(raw)
					return { Version = 3, Points = raw.Points, Renamed = raw.Old }
				end,
			}
			withVersion(3, steps, function()
				local profile, report = sanitize({ Version = 1, Points = 5, Old = "v" })
				expect(profile.Version).toBe(3)
				expect(profile.Points).toBe(15)
				expect(profile.Renamed).toBe("v")
				expect(profile.Old).toBeNil()
				expect(report.FromVersion).toBe(1)
				expect(report.Migrated).toBe(true)
			end)
		end)

		t.test("단계가 터져도 sanitize 는 던지지 않고 Version 을 그대로 둔다", function()
			local steps = {
				[0] = Schema.Steps[0],
				[1] = function()
					error("버그")
				end,
			}
			withVersion(2, steps, function()
				local profile, report = sanitize({ Version = 1, Points = 7 })
				expect(profile.Version).toBe(1)
				expect(profile.Points).toBe(7)
				expect(report.Migrated).toBe(false)
				expect(profile.Recovered._Migration).toBeType("string")
			end)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("isSerializable / estimateSize", function()
		local function nested(levels)
			local root = {}
			local cursor = root
			for _ = 2, levels do
				cursor.Next = {}
				cursor = cursor.Next
			end
			return root
		end

		t.test("허용: 불리언·유한한 수·문자열·빈 테이블·1..n 배열·문자열 맵", function()
			local goods =
				{ true, false, 0, -1.5, "", "한국어", {}, { 1, 2, 3 }, { A = { B = { 1, "x" } } }, { { 1 }, { 2 } } }
			for _, good in goods do
				expect(Schema.isSerializable(good)).toBe(true)
			end
		end)

		t.test("거부: 배열 구멍·정수 키 맵·혼합 키·함수·NaN·무한대·순환", function()
			local cyclic = { A = 1 }
			cyclic.Self = cyclic
			local mixed = { 1 }
			mixed.A = 2
			local cases = {
				{ [1] = 1, [3] = 3 },
				{ [5] = "x" },
				{ [0] = "x", [1] = "y" },
				{ [1.5] = "x" },
				mixed,
				{ F = print },
				{ N = 0 / 0 },
				{ I = math.huge },
				{ I = -math.huge },
				cyclic,
				setmetatable({ A = 1 }, {}),
				"\255",
				{ ["\255"] = 1 },
				{ [true] = 1 },
				print,
				coroutine.create(print),
			}
			for index, bad in cases do
				local ok, reason = Schema.isSerializable(bad)
				if ok then
					error("케이스 " .. index .. " 가 통과했다")
				end
				expect(string.sub(reason, 1, 1)).toBe("$")
				expect(Schema.estimateSize(bad)).toBe(math.huge)
			end
			expect(Schema.isSerializable(nil)).toBe(false)
			expect(select(2, Schema.isSerializable(mixed))).toContain("섞인") -- 혼합 키와 구멍은 이유가 다르다
			expect(select(2, Schema.isSerializable({ [1] = 1, [3] = 3 }))).toContain("구멍")
		end)

		t.test("이유에 경로가 있고 깊이 64 까지 허용(공유 테이블은 순환 아님)", function()
			local _, reason = Schema.isSerializable({ List = { 1, { Bad = 0 / 0 } } })
			expect(reason).toContain("$.List[2].Bad")
			expect(Schema.isSerializable(nested(64))).toBe(true)
			expect(Schema.isSerializable(nested(65))).toBe(false)
			local shared = { 1 }
			expect(Schema.isSerializable({ A = shared, B = shared })).toBe(true)
		end)

		t.test("estimateSize 는 실제 JSON 크기보다 작지 않다(이스케이프·큰 수)", function()
			local samples = {
				{},
				"",
				'quote " and \\ backslash',
				"tab\tnewline\nbell\a",
				"가나다라마바사 😀😀",
				{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 },
				{ A = 1e15, B = -3.14159265358979, C = 123456789012345, D = 1e300, E = 1 / 3 },
				{ Deep = { Deeper = { Deepest = { true, false, "x" } } } },
				valid(),
			}
			for _, sample in samples do
				expect(Schema.estimateSize(sample)).toBeGreaterThanOrEqual(#encode(sample))
				expect(Schema.estimateSize(sample)).toBeGreaterThanOrEqual(#encode(sample, true)) -- 비 ASCII 를 유니코드 이스케이프로 쓰는 인코더도
			end
		end)
	end)

	----------------------------------------------------------------------
	t.describe("포인트 창구: creditPoints / spendPoints / ensureMinPoints", function()
		local MAX = 1000

		local function profileWith(points)
			local profile = Schema.new(NOW)
			profile.Points = points
			return profile
		end

		t.test("creditPoints: 정수만 더하고 PointsEarned 도 그만큼 올린다", function()
			local profile = profileWith(10)
			expect(Schema.creditPoints(profile, 5, MAX)).toBe(5)
			expect(profile.Points).toBe(15)
			expect(profile.Stats.PointsEarned).toBe(5)
		end)

		t.test("잔액은 MaxBalance 로 잘리고 실제로 더해진 양을 돌려준다", function()
			local profile = profileWith(MAX - 3)
			expect(Schema.creditPoints(profile, 10, MAX)).toBe(3)
			expect(profile.Points).toBe(MAX)
			expect(profile.Stats.PointsEarned).toBe(3)
			expect(Schema.creditPoints(profile, 1, MAX)).toBe(0) -- 이미 상한
			expect(Schema.creditPoints(profile, 1e300, MAX)).toBe(0)
		end)

		t.test("NaN·음수·0·소수·무한대·숫자 아님은 더하지 않는다", function()
			for _, bad in { 0 / 0, -5, 0, 1.5, math.huge, -math.huge, "7", true, {} } do
				local profile = profileWith(10)
				expect(Schema.creditPoints(profile, bad, MAX)).toBe(0)
				expect(profile).toEqual(profileWith(10))
			end
			local profile = profileWith(10)
			expect(Schema.creditPoints(profile, 5, 0 / 0)).toBe(0) -- 상한이 비정상이어도 늘리지 않는다
			expect(profile.Points).toBe(10)
		end)

		t.test("spendPoints: 충분하면 차감하고 PointsSpent 를 올린다", function()
			local profile = profileWith(100)
			expect(Schema.spendPoints(profile, 40)).toBe(true)
			expect(Schema.spendPoints(profile, 60)).toBe(true)
			expect(profile.Points).toBe(0)
			expect(profile.Stats.PointsSpent).toBe(100)
		end)

		t.test("spendPoints: 부족·0·음수·소수·NaN·무한대는 false, 변화 없음", function()
			for _, bad in { 101, 0, -1, 0.5, 0 / 0, math.huge, "5", nil } do
				local profile = profileWith(100)
				expect(Schema.spendPoints(profile, bad)).toBe(false)
				expect(profile).toEqual(profileWith(100))
			end
		end)

		t.test("ensureMinPoints: 부족하면 채우고(PointsEarned 그대로) 넉넉하면 0", function()
			local profile = profileWith(30)
			expect(Schema.ensureMinPoints(profile, 100, MAX)).toBe(70)
			expect(profile.Points).toBe(100)
			expect(profile.Stats.PointsEarned).toBe(0)
			expect(Schema.ensureMinPoints(profile, 100, MAX)).toBe(0)
			expect(Schema.ensureMinPoints(profile, 50, MAX)).toBe(0)
		end)

		t.test("ensureMinPoints: MaxBalance 로 제한, 소수는 내림, 비정상 minPoints 는 0", function()
			local profile = profileWith(0)
			expect(Schema.ensureMinPoints(profile, MAX + 500, MAX)).toBe(MAX)
			expect(Schema.ensureMinPoints(profileWith(0), 7.9, MAX)).toBe(7)
			for _, bad in { 0 / 0, -1, math.huge, "100", true } do
				local untouched = profileWith(5)
				expect(Schema.ensureMinPoints(untouched, bad, MAX)).toBe(0)
				expect(untouched.Points).toBe(5)
			end
		end)
	end)

	----------------------------------------------------------------------
	t.describe("clientView / mergeClientView", function()
		local function view(seq, points)
			return { Seq = seq, Points = points or 0, Unlocked = {}, MonsterUpgrades = {}, ClanIds = {} }
		end

		t.test("clientView: 깊은 복사, Recovered·알 수 없는 필드·Stats 제외", function()
			local profile = valid()
			profile.Recovered = { Old = "x" }
			profile.Mystery = 1
			local copy = Schema.clientView(profile, 7)
			expect(copy).toEqual({
				Seq = 7,
				Points = 250,
				Unlocked = { NonBio_Land_T1 = true, Mil_Tank_T1 = true },
				MonsterUpgrades = { Bio_Land_T1 = { MaxHealth = 2, Regen = 1 } },
				ClanIds = { Military = "clan-1" },
			})
			profile.Unlocked.Added = true
			profile.MonsterUpgrades.Bio_Land_T1.MaxHealth = 9
			expect(copy.Unlocked.Added).toBeNil() -- 이후 프로필 변경이 보기에 영향 없음
			expect(copy.MonsterUpgrades.Bio_Land_T1.MaxHealth).toBe(2)
		end)

		t.test("merge: current 가 없으면 incoming 의 깊은 복사본(필드만 추림)을 채택", function()
			local incoming = view(1, 5)
			incoming.Unlocked.A = true
			incoming.Junk = "extra"
			local merged = Schema.mergeClientView(nil, incoming)
			expect(merged).toEqual({ Seq = 1, Points = 5, Unlocked = { A = true }, MonsterUpgrades = {}, ClanIds = {} })
			incoming.Unlocked.A = nil
			expect(merged.Unlocked.A).toBe(true)
		end)

		t.test("merge: Seq 가 더 큰 것만 채택, 아니면 current 를 그대로 돌려준다", function()
			local current = view(5, 100)
			expect(Schema.mergeClientView(current, view(5, 999))).toBe(current)
			expect(Schema.mergeClientView(current, view(4, 999))).toBe(current)
			local newer = Schema.mergeClientView(current, view(6, 7))
			expect(newer).never.toBe(current)
			expect(newer.Points).toBe(7)
		end)

		t.test("merge: 형식이 틀린 incoming 은 무시한다", function()
			local current = view(1, 100)
			local function with(field, value)
				local incoming = view(9, 1)
				incoming[field] = value
				return incoming
			end
			local fields = { { "Seq", 0 / 0 }, { "Points", -1 }, { "Points", 0 / 0 }, { "Points", math.huge } }
			table.insert(fields, { "Unlocked", "x" })
			table.insert(fields, { "MonsterUpgrades" })
			table.insert(fields, { "ClanIds", 5 })
			for _, case in fields do
				expect(Schema.mergeClientView(current, with(case[1], case[2]))).toBe(current)
			end
			for _, incoming in { "text", 5, {}, { Seq = 9 } } do
				expect(Schema.mergeClientView(current, incoming)).toBe(current)
			end
			expect(Schema.mergeClientView(nil, "text")).toBeNil()
		end)
	end)

	----------------------------------------------------------------------
	t.describe("무작위 손상 입력 전수", function()
		local rng = Rng.new(7)
		local pool = { "", "abc", "한글", "\255bad", string.rep("긴", 100), "A_B" }
		local specials = { 0 / 0, math.huge, -math.huge, -0.0 }
		local keys = { "Points", "Unlocked", "MonsterUpgrades", "ClanIds", "Stats", "Recovered", "Foo", "Bio" }

		local function randomLeaf()
			local pick = rng:int(1, 9)
			if pick == 1 then
				return rng:int(-5, 2000)
			elseif pick == 2 then
				return rng:range(-10, 2000)
			elseif pick == 3 then
				return specials[rng:int(1, #specials)]
			elseif pick == 4 then
				return rng:chance(0.5)
			elseif pick == 5 then
				return pool[rng:int(1, #pool)]
			elseif pick == 6 then
				return rng:chance(0.5) and print or coroutine.create(print)
			end
			return nil
		end

		local function randomValue(depth)
			if depth >= 3 or rng:chance(0.35) then
				return randomLeaf()
			end
			local out = {}
			for _ = 1, rng:int(0, 5) do
				local pick = rng:int(1, 10)
				local key = keys[rng:int(1, #keys)]
				if pick == 8 then
					key = rng:int(1, 4)
				elseif pick == 9 then
					key = rng:range(0, 3)
				elseif pick == 10 then
					key = "\255k"
				end
				out[key] = randomValue(depth + 1)
			end
			if rng:chance(0.05) then
				out.Self = out -- 순환
			end
			return out
		end

		t.test("어떤 입력이든 던지지 않고 저장 가능한 프로필을 낸다(3000개)", function()
			for index = 1, 3000 do
				local raw = freezeAll(randomValue(0))
				local ok, profile, report = pcall(Schema.sanitize, raw, OPTS)
				if not ok then
					error("입력 " .. index .. " 에서 sanitize 가 오류를 던졌다: " .. tostring(profile))
				end
				local serializable, reason = Schema.isSerializable(profile)
				if not serializable then
					error("입력 " .. index .. " 의 결과가 저장 불가능하다: " .. tostring(reason))
				end
				expect(profile.Points).toBeGreaterThanOrEqual(0)
				expect(profile.Points).toBeLessThanOrEqual(OPTS.MaxBalance)
				expect(profile.Points).toBe(math.floor(profile.Points))
				for id, flag in profile.Unlocked do
					expect(type(id) == "string" and flag == true).toBe(true)
				end
				for _, levels in profile.MonsterUpgrades do
					for _, level in levels do
						expect(level >= 0 and level == math.floor(level)).toBe(true)
					end
				end
				for _, clan in profile.ClanIds do
					expect(clan).toBeType("string")
				end
				for _, name in { "Sessions", "FirstJoinAt", "LastSeenAt", "PointsEarned", "PointsSpent" } do
					expect(profile.Stats[name] >= 0 and profile.Stats[name] < math.huge).toBe(true)
				end
				expect(Schema.estimateSize(profile)).toBeGreaterThanOrEqual(#encode(profile)) -- 크기 추정은 실제보다 작지 않다
				local again, againReport = Schema.sanitize(profile, OPTS) -- 멱등
				if not TableUtil.deepEqual(again, profile) or #againReport.Repaired > 0 then
					error("입력 " .. index .. " 의 결과가 멱등이 아니다")
				end
				expect(#report.Repaired).toBeGreaterThanOrEqual(0)
			end
		end)
	end)
end
