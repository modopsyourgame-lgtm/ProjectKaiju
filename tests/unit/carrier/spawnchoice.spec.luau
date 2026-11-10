--!nonstrict
-- 7b단계 deck-logic: Logic/SpawnChoice 스폰 지점 선택 규칙(검증·목록·폴백·알림). 계약: docs/stages/stage-7b.md §3.5·§9.2, 결정 D-192·D-193.
-- 사양 문장: "모든 군인이 항모 갑판을 스폰 지점으로 골라 …" · "군대는 기지에서 스폰한다." — 선택값은 nil(기지) 또는 살아 있는 아군 항모 식별자. 판정은 서버가 한다.
-- 시험이 쓰는 설정은 이 파일 안의 고정값이다. 실제 Config·Strings 와의 정합은 carrier_config.spec 이 본다.
return function(t)
	local expect = t.expect
	local Choice = t.load("shared/Logic/SpawnChoice")
	local TableUtil = t.load("shared/Util/TableUtil")

	local CFG = {
		Deck = { MaxSummonSpeed = 5 },
		SpawnChoice = { MaxIdLength = 8, MaxListed = 3, NoticeReasons = { CarrierGone = true, Faction = false } },
	}
	local MIL = "Military"

	local function entry(id, extra)
		local value = { Id = id, Faction = MIL, Alive = true, OwnerUserId = 7, OwnerName = "Owner" .. id, Speed = 0 }
		for key, v in extra or {} do
			value[key] = if v == "<nil>" then nil else v
		end
		return value
	end
	local function validate(choice, extra)
		local input = { Choice = choice, Faction = MIL, MilitaryFaction = MIL, Carriers = { entry("C1"), entry("C2") } }
		for key, value in extra or {} do
			input[key] = if value == "<nil>" then nil else value
		end
		return Choice.validate(CFG, input)
	end

	t.describe("validate: WrongFaction → Invalid → NotFound → Ok", function()
		t.test("nil = 기지는 항모가 하나도 없어도 Ok(선택값 nil)", function()
			local code, value = validate(nil)
			expect(code).toBe("Ok")
			expect(value).toBeNil()
			expect((validate(nil, { Carriers = {} }))).toBe("Ok")
		end)

		t.test("살아 있는 아군 항모 식별자는 Ok 와 그 식별자", function()
			local code, value = validate("C2")
			expect(code).toBe("Ok")
			expect(value).toBe("C2")
		end)

		t.test(
			"군대가 아니면(괴수·민간·진영 없음) WrongFaction — 선택값이 올바르든 아니든 가장 먼저",
			function()
				for _, faction in { "Monster", "Civilian", "<nil>" } do
					for _, choice in { "C1", 5, "", "Nope" } do
						local code, value = validate(choice, { Faction = faction })
						expect(code).toBe("WrongFaction")
						expect(value).toBeNil()
					end
				end
			end
		)

		t.test("선택값이 nil 도 문자열도 아니면 Invalid(숫자·불리언·표·함수)", function()
			for _, bad in { 5, true, false, { "C1" }, function() end, 0 / 0 } do
				local code, value = validate(bad)
				expect(code).toBe("Invalid")
				expect(value).toBeNil()
			end
		end)

		t.test(
			"빈 문자열·너무 긴 문자열(MaxIdLength 초과)은 Invalid, 길이 경계는 통과 가능",
			function()
				expect((validate(""))).toBe("Invalid")
				expect((validate(string.rep("C", 9)))).toBe("Invalid")
				expect((validate(string.rep("C", 8)))).toBe("NotFound") -- 길이는 통과했으나 그런 항모가 없다
				local code = validate(string.rep("C", 8), { Carriers = { entry(string.rep("C", 8)) } })
				expect(code).toBe("Ok")
			end
		)

		t.test("Invalid 가 NotFound 보다 먼저(목록에 없는 비정상 값)", function()
			expect((validate(5, { Carriers = {} }))).toBe("Invalid")
			expect((validate("", { Carriers = {} }))).toBe("Invalid")
		end)

		t.test("없는 항모·죽은 항모·다른 진영 차량은 NotFound", function()
			expect((validate("C9"))).toBe("NotFound")
			expect((validate("C1", { Carriers = { entry("C1", { Alive = false }) } }))).toBe("NotFound")
			expect((validate("C1", { Carriers = { entry("C1", { Faction = "Civilian" }) } }))).toBe("NotFound")
			expect((validate("C1", { Carriers = {} }))).toBe("NotFound")
			local code, value = validate("c1") -- 대소문자는 다른 식별자
			expect(code).toBe("NotFound")
			expect(value).toBeNil()
		end)

		t.test("같은 Id 가 여럿이면 하나라도 살아 있는 아군이면 Ok", function()
			local carriers = { entry("C1", { Alive = false }), entry("C1") }
			expect((validate("C1", { Carriers = carriers }))).toBe("Ok")
		end)

		t.test("설정 오류(MaxIdLength 누락)는 error, 입력은 바뀌지 않는다", function()
			expect(function()
				Choice.validate(
					{ SpawnChoice = {} },
					{ Choice = nil, Faction = MIL, MilitaryFaction = MIL, Carriers = {} }
				)
			end).toThrow("MaxIdLength")
			local input = { Choice = "C1", Faction = MIL, MilitaryFaction = MIL, Carriers = { entry("C1") } }
			local copy = TableUtil.deepCopy(input)
			Choice.validate(CFG, input)
			expect(input).toEqual(copy)
		end)
	end)

	t.describe("listChoices: 내 항모 먼저, 상한, DeckUsable", function()
		t.test("살아 있는 아군 항모만 담는다(죽은 항모·다른 진영 제외)", function()
			local list = Choice.listChoices(CFG, {
				entry("C1"),
				entry("C2", { Alive = false }),
				entry("C3", { Faction = "Civilian" }),
			}, 1, MIL)
			expect(#list).toBe(1)
			expect(list[1].Id).toBe("C1")
		end)

		t.test("내 항모(IsMine)가 먼저, 나머지는 입력 순서", function()
			local list = Choice.listChoices(CFG, {
				entry("C1", { OwnerUserId = 8 }),
				entry("C2", { OwnerUserId = 9 }),
				entry("C3", { OwnerUserId = 7 }),
			}, 7, MIL)
			expect(#list).toBe(3)
			expect(list[1].Id).toBe("C3")
			expect(list[1].IsMine).toBe(true)
			expect(list[2].Id).toBe("C1")
			expect(list[3].Id).toBe("C2")
			expect(list[2].IsMine).toBe(false)
		end)

		t.test(
			"소유자가 없는 항모는 아무에게도 내 항모가 아니다, 소유자 이름은 그대로 전달",
			function()
				local list = Choice.listChoices(
					CFG,
					{ entry("C1", { OwnerUserId = "<nil>", OwnerName = "<nil>" }), entry("C2") },
					7,
					MIL
				)
				expect(list[1].Id).toBe("C2") -- 내 항모 먼저
				expect(list[1].OwnerName).toBe("OwnerC2")
				expect(list[2].IsMine).toBe(false)
				expect(list[2].OwnerName).toBeNil()
			end
		)

		t.test("MaxListed 를 넘으면 뒤를 자른다(내 항모는 자르지 않고 앞에 남는다)", function()
			local carriers = {
				entry("C1", { OwnerUserId = 1 }),
				entry("C2", { OwnerUserId = 2 }),
				entry("C3", { OwnerUserId = 3 }),
				entry("C4", { OwnerUserId = 4 }),
				entry("C5", { OwnerUserId = 5 }),
			}
			local list = Choice.listChoices(CFG, carriers, 5, MIL)
			expect(#list).toBe(3)
			expect(list[1].Id).toBe("C5")
			expect(list[2].Id).toBe("C1")
			expect(list[3].Id).toBe("C2")
		end)

		t.test("DeckUsable = 속력 <= MaxSummonSpeed(경계 포함), 비유한 속력은 사용 불가", function()
			local list = Choice.listChoices(CFG, {
				entry("C1", { Speed = 0 }),
				entry("C2", { Speed = 5 }),
				entry("C3", { Speed = 5.01 }),
			}, 1, MIL)
			expect(list[1].DeckUsable).toBe(true)
			expect(list[2].DeckUsable).toBe(true)
			expect(list[3].DeckUsable).toBe(false)
			local weird =
				Choice.listChoices(CFG, { entry("C1", { Speed = 0 / 0 }), entry("C2", { Speed = math.huge }) }, 1, MIL)
			expect(weird[1].DeckUsable).toBe(false)
			expect(weird[2].DeckUsable).toBe(false)
		end)

		t.test("항모가 없으면 빈 목록, 입력은 바뀌지 않는다, 설정 오류는 error", function()
			expect(Choice.listChoices(CFG, {}, 1, MIL)).toEqual({})
			local carriers = { entry("C1"), entry("C2", { OwnerUserId = 1 }) }
			local copy = TableUtil.deepCopy(carriers)
			Choice.listChoices(CFG, carriers, 1, MIL)
			expect(carriers).toEqual(copy)
			expect(function()
				Choice.listChoices({ Deck = {}, SpawnChoice = CFG.SpawnChoice }, carriers, 1, MIL)
			end).toThrow("MaxSummonSpeed")
			expect(function()
				Choice.listChoices({ Deck = CFG.Deck, SpawnChoice = {} }, carriers, 1, MIL)
			end).toThrow("MaxListed")
		end)
	end)

	t.describe("resolve: 부활 시점의 최종 선택과 폴백", function()
		local carriers = { entry("C1"), entry("C2", { Alive = false }), entry("C3", { Faction = "Civilian" }) }

		t.test("선택이 nil 이면 (nil, nil) — 기지", function()
			local effective, reason = Choice.resolve(nil, carriers, MIL)
			expect(effective).toBeNil()
			expect(reason).toBeNil()
		end)

		t.test("살아 있는 아군 항모면 그대로 (선택, nil)", function()
			local effective, reason = Choice.resolve("C1", carriers, MIL)
			expect(effective).toBe("C1")
			expect(reason).toBeNil()
		end)

		t.test(
			"사라졌거나(목록에 없음) 죽었거나 진영이 다르면 (nil, CarrierGone) — 기지로 폴백",
			function()
				for _, id in { "C9", "C2", "C3" } do
					local effective, reason = Choice.resolve(id, carriers, MIL)
					expect(effective).toBeNil()
					expect(reason).toBe(Choice.Reason.CarrierGone)
				end
				local effective, reason = Choice.resolve("C1", {}, MIL)
				expect(effective).toBeNil()
				expect(reason).toBe("CarrierGone")
			end
		)
	end)

	t.describe("shouldNotify: 알림 사유 설정", function()
		t.test("NoticeReasons[사유] 가 true 인 사유만 알린다(모르는 사유는 false)", function()
			expect(Choice.shouldNotify(CFG, "CarrierGone")).toBe(true)
			expect(Choice.shouldNotify(CFG, "Faction")).toBe(false)
			expect(Choice.shouldNotify(CFG, "Nope")).toBe(false)
			expect(Choice.shouldNotify({ SpawnChoice = { NoticeReasons = { CarrierGone = 1 } } }, "CarrierGone")).toBe(
				false
			)
		end)

		t.test("표가 없으면 error, 코드·사유 표가 문서와 같다", function()
			expect(function()
				Choice.shouldNotify({ SpawnChoice = {} }, "CarrierGone")
			end).toThrow("NoticeReasons")
			expect(Choice.Code).toEqual({
				Ok = "Ok",
				Invalid = "Invalid",
				WrongFaction = "WrongFaction",
				NotFound = "NotFound",
			})
			expect(Choice.Reason).toEqual({ CarrierGone = "CarrierGone", Faction = "Faction" })
		end)
	end)
end
