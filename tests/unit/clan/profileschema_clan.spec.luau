--!nonstrict
-- ProfileSchema.setClanId 의 스펙(클랜 슬롯 포인터의 유일한 수정 함수, 비교 후 교체). 계약: docs/stages/stage-2b.md §3.5, D-042.
-- 서비스는 DataService.mutate 안에서만 부른다(정적 규칙은 2a profile_write_window 스펙이 지킨다). 여기서는 CAS 의미를 시험한다.
return function(t)
	local expect = t.expect
	local Schema = t.load("shared/Logic/ProfileSchema")
	local TableUtil = t.load("shared/Util/TableUtil")

	local NOW = 1700000000
	local CLAN_A = "Clan_aaaa"
	local CLAN_B = "Clan_bbbb"

	local function newProfile()
		return Schema.new(NOW)
	end

	t.describe("setClanId: 비교 후 교체(CAS)", function()
		t.test("슬롯이 비어 있고 expected 도 nil 이면 설정한다 → (true, true)", function()
			local profile = newProfile()
			local ok, changed = Schema.setClanId(profile, "Civilian", nil, CLAN_A)
			expect({ ok, changed }).toEqual({ true, true })
			expect(profile.ClanIds).toEqual({ Civilian = CLAN_A })
		end)

		t.test("현재 값이 expected 와 같으면 new 로 교체한다", function()
			local profile = newProfile()
			Schema.setClanId(profile, "Civilian", nil, CLAN_A)
			local ok, changed = Schema.setClanId(profile, "Civilian", CLAN_A, CLAN_B)
			expect({ ok, changed }).toEqual({ true, true })
			expect(profile.ClanIds.Civilian).toBe(CLAN_B)
		end)

		t.test(
			"new 가 nil 이면 슬롯을 지운다(빈 문자열이 아니라 키 자체가 없어진다)",
			function()
				local profile = newProfile()
				Schema.setClanId(profile, "Civilian", nil, CLAN_A)
				local ok, changed = Schema.setClanId(profile, "Civilian", CLAN_A, nil)
				expect({ ok, changed }).toEqual({ true, true })
				expect(profile.ClanIds).toEqual({})
				expect(next(profile.ClanIds)).toBeNil()
			end
		)

		t.test("현재 값이 expected 와 다르면 바꾸지 않고 (false, false)", function()
			local profile = newProfile()
			Schema.setClanId(profile, "Civilian", nil, CLAN_A)
			-- 다른 클랜을 기대
			expect({ Schema.setClanId(profile, "Civilian", CLAN_B, "Clan_cccc") }).toEqual({ false, false })
			-- 비어 있다고 기대했지만 이미 가입됨(가입 경쟁: 두 번째 가입은 실패해야 한다)
			expect({ Schema.setClanId(profile, "Civilian", nil, CLAN_B) }).toEqual({ false, false })
			-- 지우려는데 다른 클랜이 들어 있음(낡은 검증이 새 가입을 지우면 안 된다)
			expect({ Schema.setClanId(profile, "Civilian", CLAN_B, nil) }).toEqual({ false, false })
			expect(profile.ClanIds).toEqual({ Civilian = CLAN_A })
		end)

		t.test("슬롯이 비어 있는데 값을 기대했으면 (false, false)", function()
			local profile = newProfile()
			expect({ Schema.setClanId(profile, "Civilian", CLAN_A, CLAN_B) }).toEqual({ false, false })
			expect({ Schema.setClanId(profile, "Civilian", CLAN_A, nil) }).toEqual({ false, false })
			expect(profile.ClanIds).toEqual({})
		end)

		t.test("이미 원하는 값이면 성공이지만 바뀐 것은 없다 → (true, false)", function()
			local profile = newProfile()
			expect({ Schema.setClanId(profile, "Civilian", nil, nil) }).toEqual({ true, false })
			Schema.setClanId(profile, "Civilian", nil, CLAN_A)
			expect({ Schema.setClanId(profile, "Civilian", CLAN_A, CLAN_A) }).toEqual({ true, false })
			expect(profile.ClanIds).toEqual({ Civilian = CLAN_A })
		end)

		t.test("진영마다 슬롯이 따로다: 한 진영의 변경이 다른 진영에 영향 없음", function()
			local profile = newProfile()
			Schema.setClanId(profile, "Civilian", nil, CLAN_A)
			Schema.setClanId(profile, "Military", nil, CLAN_B)
			Schema.setClanId(profile, "Civilian", CLAN_A, nil)
			expect(profile.ClanIds).toEqual({ Military = CLAN_B })
			-- 같은 클랜 ID 라도 진영별로 각자 비교한다
			expect({ Schema.setClanId(profile, "Monster", CLAN_B, nil) }).toEqual({ false, false })
		end)

		t.test("다른 필드는 건드리지 않는다", function()
			local profile = newProfile()
			profile.Points = 123
			profile.Unlocked = { Mil_Tank_T1 = true }
			local before = TableUtil.deepCopy(profile)
			Schema.setClanId(profile, "Civilian", nil, CLAN_A)
			before.ClanIds = { Civilian = CLAN_A }
			expect(profile).toEqual(before)
		end)

		t.test(
			"알 수 없는 진영 키도 형식이 맞으면 다룬다(보존 원칙 D-032 — 3값 검증은 서비스가 한다)",
			function()
				local profile = newProfile()
				expect({ Schema.setClanId(profile, "Aliens", nil, CLAN_A) }).toEqual({ true, true })
				expect(profile.ClanIds.Aliens).toBe(CLAN_A)
			end
		)

		t.test(
			"결과는 직렬화 가능하고 sanitize 를 거쳐도 그대로다(저장·재로드 왕복)",
			function()
				local profile = newProfile()
				Schema.setClanId(profile, "Military", nil, CLAN_A)
				Schema.setClanId(profile, "Civilian", nil, CLAN_B)
				expect(Schema.isSerializable(profile)).toBe(true)
				local back, report = Schema.sanitize(
					TableUtil.deepCopy(profile),
					{ Now = NOW, MaxBalance = 1000000, MaxRecoveredEntries = 8, MaxRecoveredBytes = 1024 }
				)
				expect(back.ClanIds).toEqual(profile.ClanIds)
				expect(report.Repaired).toEqual({})
			end
		)
	end)

	t.describe(
		"setClanId: 잘못된 인자는 아무것도 바꾸지 않고 (false, false) — 오류를 던지지 않는다",
		function()
			local function expectRejected(label, profile, faction, expected, new)
				local before = TableUtil.deepCopy(profile)
				local ok, changed
				local survived = pcall(function()
					ok, changed = Schema.setClanId(profile, faction, expected, new)
				end)
				expect({ label, survived, ok, changed }).toEqual({ label, true, false, false })
				expect({ label, profile }).toEqual({ label, before })
			end

			t.test("진영 키: 빈 문자열·문자열 아님·UTF-8 이 아님", function()
				local profile = newProfile()
				expectRejected("빈 진영", profile, "", nil, CLAN_A)
				expectRejected("숫자 진영", profile, 5, nil, CLAN_A)
				expectRejected("nil 진영", profile, nil, nil, CLAN_A)
				expectRejected("깨진 UTF-8", profile, string.char(0xFF, 0xFE), nil, CLAN_A)
			end)

			t.test("new: 빈 문자열·문자열 아님·UTF-8 이 아님", function()
				local profile = newProfile()
				expectRejected("빈 new", profile, "Civilian", nil, "")
				expectRejected("숫자 new", profile, "Civilian", nil, 5)
				expectRejected("테이블 new", profile, "Civilian", nil, {})
				expectRejected("깨진 new", profile, "Civilian", nil, string.char(0xFF))
				-- 이미 가입한 상태에서도 같다(지우려던 것이 아니라 잘못된 값으로 바꾸려는 것)
				Schema.setClanId(profile, "Civilian", nil, CLAN_A)
				expectRejected("가입 중 빈 new", profile, "Civilian", CLAN_A, "")
			end)

			t.test("expected: 문자열이 아닌 값", function()
				local profile = newProfile()
				Schema.setClanId(profile, "Civilian", nil, CLAN_A)
				expectRejected("숫자 expected", profile, "Civilian", 5, CLAN_B)
				expectRejected("테이블 expected", profile, "Civilian", {}, CLAN_B)
			end)

			t.test("ClanIds 가 없거나 테이블이 아닌 프로필도 안전하게 거부", function()
				expectRejected("ClanIds 없음", { Version = 1 }, "Civilian", nil, CLAN_A)
				expectRejected("ClanIds 가 문자열", { ClanIds = "x" }, "Civilian", nil, CLAN_A)
			end)
		end
	)
end
