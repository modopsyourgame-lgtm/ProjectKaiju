--!nonstrict
-- 5a단계 monster-logic: Logic/MonsterSelectState(선택 판정·선택 창 대기·카드/카운트다운·패널 배치). 계약: docs/stages/stage-5a.md §3.4·§9.2.
-- 사양 문장: "기본 해금: 생물형 육지·바다·항공 Tier1 3종. 비생물형 3종은 포인트로 구매한다."(선택은 해금한 괴수만)
return function(t)
	local expect = t.expect
	local State = t.load("shared/Logic/MonsterSelectState")
	local Catalog = t.load("shared/Logic/Catalog")
	local TableUtil = t.load("shared/Util/TableUtil")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local CombatUiState = t.load("shared/Logic/CombatUiState")
	local Factions = t.load("shared/Data/Factions")
	local MonstersData = t.load("shared/Data/Unlocks/Monsters")
	local MilitaryData = t.load("shared/Data/Unlocks/Military")
	local CivilianData = t.load("shared/Data/Unlocks/Civilian")
	local Shop = t.load("shared/Config/Shop")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Monster = t.load("shared/Config/Monster")

	local Code = State.Code
	local MONSTER = "Monster"

	local catalog = assert(Catalog.build({
		Monsters = TableUtil.deepCopy(MonstersData),
		Military = TableUtil.deepCopy(MilitaryData),
		Civilian = TableUtil.deepCopy(CivilianData),
	}, Factions, TableUtil.deepCopy(Shop.Prices)))
	local BASIC = { "Bio_Land_T1", "Bio_Sea_T1", "Bio_Air_T1" }
	local BOUGHT = { "NonBio_Land_T1", "NonBio_Sea_T1", "NonBio_Air_T1" }

	t.describe("괴수 목록·기본 선택", function()
		t.test("괴수 상품 6종이 카탈로그 순서로(차량·무기 제외)", function()
			local list = State.monsterList(catalog, MONSTER)
			expect(#list).toBe(6)
			for _, id in list do
				expect(catalog.Items[id].Kind).toBe("Monster")
			end
			expect(list[1]).toBe("Bio_Land_T1")
		end)

		t.test("다른 진영 이름으로 부르면 목록이 비어 있다", function()
			expect(State.monsterList(catalog, "Military")).toEqual({})
			expect(State.defaultMonster(catalog, "Military")).toBeNil()
		end)

		t.test("기본 선택 = 기본 해금인 첫 괴수(생물형 육지)", function()
			expect(State.defaultMonster(catalog, MONSTER)).toBe("Bio_Land_T1")
		end)

		t.test("기본 해금 괴수가 하나도 없으면 nil, 첫 것이 구매품이면 건너뛴다", function()
			local fake = {
				Order = { "A", "B" },
				Items = {
					A = { Kind = "Monster", Faction = MONSTER, DefaultUnlocked = false },
					B = { Kind = "Monster", Faction = MONSTER, DefaultUnlocked = true },
				},
			}
			expect(State.defaultMonster(fake, MONSTER)).toBe("B")
			fake.Items.B.DefaultUnlocked = false
			expect(State.defaultMonster(fake, MONSTER)).toBeNil()
		end)
	end)

	t.describe("선택 판정 decide: Invalid → WrongFaction → NotFound → NotUnlocked → Same → Ok", function()
		local MAX = Catalog.MAX_ID_LENGTH
		local function decide(input)
			local merged = { Faction = MONSTER, MonsterId = "Bio_Sea_T1", Unlocked = true, Current = "Bio_Land_T1" }
			for key, value in input do
				merged[key] = value
			end
			-- nil 로 덮어쓰려는 값은 sentinel 로 표현
			for key, value in merged do
				if value == "<nil>" then
					merged[key] = nil
				end
			end
			return State.decide(catalog, MONSTER, MAX, merged)
		end

		t.test("해금한 다른 괴수 = Ok, 이미 선택한 것 = Same", function()
			expect(decide({})).toBe(Code.Ok)
			expect(decide({ MonsterId = "Bio_Land_T1" })).toBe(Code.Same)
		end)

		t.test("Current 가 없으면(첫 선택) Ok", function()
			expect(decide({ Current = "<nil>" })).toBe(Code.Ok)
		end)

		t.test("문자열이 아니거나 비었거나 너무 길면 Invalid", function()
			for _, bad in { 5, true, {}, "", string.rep("x", MAX + 1) } do
				expect(decide({ MonsterId = bad })).toBe(Code.Invalid)
			end
			expect(decide({ MonsterId = "<nil>" })).toBe(Code.Invalid)
		end)

		t.test(
			"길이 상한 경계: MAX 글자는 길이 검사를 통과한다(카탈로그에 없어 NotFound)",
			function()
				expect(decide({ MonsterId = string.rep("x", MAX) })).toBe(Code.NotFound)
			end
		)

		t.test("괴수 진영이 아니면 WrongFaction(진영 없음 포함)", function()
			expect(decide({ Faction = "Military" })).toBe(Code.WrongFaction)
			expect(decide({ Faction = "<nil>" })).toBe(Code.WrongFaction)
		end)

		t.test("카탈로그에 없거나 괴수 상품이 아니면 NotFound", function()
			expect(decide({ MonsterId = "Bio_Fake_T9" })).toBe(Code.NotFound)
			expect(decide({ MonsterId = "Mil_Tank_T1" })).toBe(Code.NotFound)
		end)

		t.test("해금하지 않은 괴수는 NotUnlocked(비생물형 3종은 구매 전)", function()
			for _, id in BOUGHT do
				expect(decide({ MonsterId = id, Unlocked = false })).toBe(Code.NotUnlocked)
				expect(decide({ MonsterId = id, Unlocked = true })).toBe(Code.Ok)
			end
			for _, id in BASIC do
				expect(decide({ MonsterId = id, Unlocked = true })).never.toBe(Code.NotUnlocked)
			end
		end)

		t.test(
			"검사 순서: Invalid 가 가장 먼저, 진영이 ID 보다 먼저, NotFound 가 해금보다 먼저, 해금이 Same 보다 먼저",
			function()
				expect(decide({ MonsterId = 5, Faction = "Military" })).toBe(Code.Invalid)
				expect(decide({ MonsterId = "Bio_Fake_T9", Faction = "Military" })).toBe(Code.WrongFaction)
				expect(decide({ MonsterId = "Bio_Fake_T9", Unlocked = false })).toBe(Code.NotFound)
				expect(decide({ MonsterId = "Bio_Land_T1", Unlocked = false })).toBe(Code.NotUnlocked)
			end
		)

		t.test("Unlocked 가 true 가 아니면(값 누락) 열리지 않는다", function()
			expect(decide({ Unlocked = "<nil>" })).toBe(Code.NotUnlocked)
		end)
	end)

	t.describe("선택 창 대기(Pick)", function()
		t.test("newPick: 종료 시각 = 지금 + 초, 아직 확정 아님", function()
			local pick = State.newPick(100, 15)
			expect(pick).toEqual({ EndsAt = 115, Confirmed = false })
		end)

		t.test(
			"isHolding: 확정 전·종료 전이면 true, 종료 시각 경계부터 false, nil 이면 false",
			function()
				local pick = State.newPick(100, 15)
				expect(State.isHolding(pick, 100)).toBe(true)
				expect(State.isHolding(pick, 114.99)).toBe(true)
				expect(State.isHolding(pick, 115)).toBe(false)
				expect(State.isHolding(nil, 100)).toBe(false)
			end
		)

		t.test("confirm: 확정하면 보류가 끝난다(새 표), 이미 확정이면 그대로", function()
			local pick = State.newPick(100, 15)
			local confirmed = State.confirm(pick)
			expect(confirmed.Confirmed).toBe(true)
			expect(confirmed.EndsAt).toBe(115)
			expect(State.isHolding(confirmed, 101)).toBe(false)
			expect(pick.Confirmed).toBe(false)
			expect(State.confirm(confirmed)).toBe(confirmed)
		end)

		t.test("newPick: 초가 음수·NaN·무한대면 error, 0 초는 즉시 만료", function()
			for _, bad in { -1, 0 / 0, math.huge, "5" } do
				expect(function()
					State.newPick(0, bad)
				end).toThrow("seconds")
			end
			expect(State.isHolding(State.newPick(10, 0), 10)).toBe(false)
		end)

		t.test("실제 설정의 선택 시간으로 15 초 동안 붙잡는다", function()
			local pick = State.newPick(0, Monster.Select.PickSeconds)
			expect(State.isHolding(pick, Monster.Select.PickSeconds - 0.001)).toBe(true)
			expect(State.isHolding(pick, Monster.Select.PickSeconds)).toBe(false)
		end)
	end)

	t.describe("화면 상태 compute", function()
		local function input(extra)
			local result = {
				Catalog = catalog,
				Strings = Strings,
				MonsterFaction = MONSTER,
				MyFaction = MONSTER,
				Unlocked = {},
				Selected = "Bio_Land_T1",
				Pending = nil,
				PickEndsAt = nil,
				Now = 100,
				Open = false,
			}
			for key, value in extra or {} do
				result[key] = if value == "<nil>" then nil else value
			end
			return result
		end

		local function card(vm, id)
			for _, entry in vm.Cards do
				if entry.MonsterId == id then
					return entry
				end
			end
			error("카드 없음: " .. id)
		end

		t.test(
			"대기 창이 남아 있으면 자동으로 보이고 카운트다운은 남은 초를 올림한다",
			function()
				local vm = State.compute(input({ PickEndsAt = 114.2 }))
				expect(vm.Visible).toBe(true)
				expect(vm.Holding).toBe(true)
				expect(vm.CountdownVisible).toBe(true)
				expect(vm.CountdownText).toBe(string.format(Strings.Monster.Countdown, 15))
				expect(vm.ConfirmText).toBe(Strings.Monster.ConfirmCurrent)
				expect(vm.CloseVisible).toBe(false)
				expect(vm.HintText).toBe("")
				expect(vm.OpenButtonVisible).toBe(false)
			end
		)

		t.test("대기 창이 없고 열지 않았으면 숨기고 '괴수 선택' 버튼만 보인다", function()
			local vm = State.compute(input({ PickEndsAt = 0 }))
			expect(vm.Visible).toBe(false)
			expect(vm.OpenButtonVisible).toBe(true)
			expect(vm.OpenButtonText).toBe(Strings.Monster.OpenButton)
			expect(vm.Holding).toBe(false)
			expect(vm.CountdownText).toBe("")
		end)

		t.test(
			"창이 지났거나(PickEndsAt <= Now) 없으면 대기 아님, 사용자가 열면 보이고 닫기·안내가 있다",
			function()
				expect(State.compute(input({ PickEndsAt = 100 })).Holding).toBe(false)
				local vm = State.compute(input({ Open = true }))
				expect(vm.Visible).toBe(true)
				expect(vm.CloseVisible).toBe(true)
				expect(vm.HintText).toBe(Strings.Monster.NextSpawnHint)
				expect(vm.ConfirmText).toBe(Strings.Monster.Confirm)
				expect(vm.OpenButtonVisible).toBe(false)
			end
		)

		t.test("괴수 진영이 아니면 아무것도 안 보인다(대기 창 값이 남아 있어도)", function()
			for _, faction in { "Military", "Civilian" } do
				local vm = State.compute(input({ MyFaction = faction, PickEndsAt = 200, Open = true }))
				expect(vm.Visible).toBe(false)
				expect(vm.Holding).toBe(false)
				expect(vm.OpenButtonVisible).toBe(false)
			end
			local none = State.compute(input({ MyFaction = "<nil>", Open = true }))
			expect(none.Visible).toBe(false)
			expect(none.OpenButtonVisible).toBe(false)
		end)

		t.test(
			"카드 6장이 목록 순서로, 이름·설명·계열·서식지·단계 문구를 채운다",
			function()
				local vm = State.compute(input())
				expect(#vm.Cards).toBe(6)
				local land = vm.Cards[1]
				expect(land.MonsterId).toBe("Bio_Land_T1")
				expect(land.Name).toBe(Strings.Items.Bio_Land_T1.Name)
				expect(land.Desc).toBe(Strings.Items.Bio_Land_T1.Desc)
				expect(land.FamilyText).toBe(Strings.Monster.FamilyNames.Bio)
				expect(land.HabitatText).toBe(Strings.Monster.HabitatNames.Land)
				expect(land.TierText).toBe(string.format(Strings.Monster.TierFormat, 1))
				expect(vm.Title).toBe(Strings.Monster.Title)
			end
		)

		t.test(
			"잠금: 기본 해금 3종은 풀려 있고 구매품은 잠겨 있다(프로필이 없어도 기본 해금은 해금)",
			function()
				for _, unlocked in { {}, "<nil>" } do
					local vm = State.compute(input({ Unlocked = unlocked }))
					for _, id in BASIC do
						expect(card(vm, id).Locked).toBe(false)
					end
					for _, id in BOUGHT do
						local locked = card(vm, id)
						expect(locked.Locked).toBe(true)
						expect(locked.Enabled).toBe(false)
						expect(locked.StatusText).toBe(Strings.Monster.LockedHint)
					end
				end
			end
		)

		t.test("구매한 비생물형은 해금 표시(Unlocked 표에 true)", function()
			local vm = State.compute(input({ Unlocked = { NonBio_Sea_T1 = true, NonBio_Air_T1 = false } }))
			expect(card(vm, "NonBio_Sea_T1").Locked).toBe(false)
			expect(card(vm, "NonBio_Sea_T1").Enabled).toBe(true)
			expect(card(vm, "NonBio_Air_T1").Locked).toBe(true)
		end)

		t.test("현재 선택·로컬 강조 표시, 강조가 현재 선택보다 우선한다", function()
			local vm = State.compute(input({ Pending = "Bio_Sea_T1" }))
			expect(card(vm, "Bio_Land_T1").IsCurrent).toBe(true)
			expect(card(vm, "Bio_Land_T1").StatusText).toBe(Strings.Monster.CurrentMarker)
			expect(card(vm, "Bio_Sea_T1").IsPending).toBe(true)
			expect(card(vm, "Bio_Sea_T1").StatusText).toBe(Strings.Monster.PendingMarker)
			expect(card(vm, "Bio_Air_T1").StatusText).toBe("")
			local same = State.compute(input({ Pending = "Bio_Land_T1" }))
			expect(card(same, "Bio_Land_T1").StatusText).toBe(Strings.Monster.PendingMarker)
		end)

		t.test(
			"스냅샷이 아직 없으면(Selected nil) Loading, 카드는 누를 수 없고 확인도 못 한다",
			function()
				local vm = State.compute(input({ Selected = "<nil>" }))
				expect(vm.Loading).toBe(true)
				expect(vm.ConfirmMonsterId).toBeNil()
				expect(vm.ConfirmEnabled).toBe(false)
				for _, entry in vm.Cards do
					expect(entry.Enabled).toBe(false)
				end
				expect(State.compute(input()).Loading).toBe(false)
			end
		)

		t.test(
			"확인 대상: 해금된 Pending 이 있으면 그것, 잠긴 Pending·없음이면 서버가 확정한 Selected",
			function()
				expect(State.compute(input({ Pending = "Bio_Air_T1" })).ConfirmMonsterId).toBe("Bio_Air_T1")
				expect(State.compute(input({ Pending = "NonBio_Land_T1" })).ConfirmMonsterId).toBe("Bio_Land_T1")
				expect(State.compute(input({ Pending = "Mil_Tank_T1" })).ConfirmMonsterId).toBe("Bio_Land_T1")
				expect(State.compute(input()).ConfirmMonsterId).toBe("Bio_Land_T1")
				local unlocked =
					State.compute(input({ Pending = "NonBio_Land_T1", Unlocked = { NonBio_Land_T1 = true } }))
				expect(unlocked.ConfirmMonsterId).toBe("NonBio_Land_T1")
				expect(unlocked.ConfirmEnabled).toBe(true)
			end
		)

		t.test("입력을 바꾸지 않는다(Unlocked·Catalog 얼려도 동작)", function()
			local frozen = table.freeze(input({ Unlocked = table.freeze({ NonBio_Land_T1 = true }) }))
			expect(State.compute(frozen).Cards[4].Locked).toBe(false)
		end)
	end)

	t.describe("결과 메시지 resultMessage", function()
		t.test("코드마다 Strings.Monster.Result 문구, Throttled 도", function()
			for code in Code do
				expect(State.resultMessage(Strings, code)).toBe(Strings.Monster.Result[code])
			end
			expect(State.resultMessage(Strings, "Throttled")).toBe(Strings.Monster.Result.Throttled)
		end)

		t.test("모르는 코드·nil·문자열이 아닌 값은 Invalid 문구", function()
			for _, bad in { "Nope", 5, true, {} } do
				expect(State.resultMessage(Strings, bad)).toBe(Strings.Monster.Result.Invalid)
			end
			expect(State.resultMessage(Strings, nil)).toBe(Strings.Monster.Result.Invalid)
		end)
	end)

	t.describe("배치: 패널·'괴수 선택' 버튼", function()
		local SCREENS = {
			{ w = 360, h = 640 },
			{ w = 667, h = 375 },
			{ w = 844, h = 390 },
			{ w = 932, h = 430 },
			{ w = 1280, h = 720 },
			{ w = 1920, h = 1080 },
		}
		local S = Ui.MonsterSelect

		local function inside(rect, screen)
			return rect.x >= 0
				and rect.y >= 0
				and rect.x + rect.w <= screen.w + 1e-9
				and rect.y + rect.h <= screen.h + 1e-9
		end

		t.test("패널 폭 = min(PanelWidth, 화면 - 2 × Padding), 가운데 정렬, 화면 안", function()
			for _, screen in SCREENS do
				local rect = State.panelRect(S, screen, 6)
				expect(rect.w).toBeNear(math.min(S.PanelWidth, screen.w - 2 * S.Padding), 1e-9)
				expect(rect.x + rect.w / 2).toBeNear(screen.w / 2, 1e-9)
				expect(rect.y + rect.h / 2).toBeNear(screen.h / 2, 1e-9)
				expect(inside(rect, screen)).toBe(true)
				expect(rect.h).toBeLessThanOrEqual(screen.h * S.PanelMaxHeightScale + 1e-9)
			end
		end)

		t.test(
			"패널 높이 = 내용 높이(큰 화면) 또는 화면 높이 × 비율(작은 화면, 안쪽 스크롤)",
			function()
				local confirmH = S.ConfirmButtonSize[2]
				local content = 2 * S.Padding
					+ S.TitleHeight
					+ S.CountdownHeight
					+ (6 * S.CardHeight + 5 * S.CardGap)
					+ S.MessageHeight
					+ confirmH
					+ 5 * S.Padding
				expect(State.panelRect(S, { w = 1920, h = 3000 }, 6).h).toBeNear(content, 1e-9)
				expect(State.panelRect(S, { w = 360, h = 640 }, 6).h).toBeNear(640 * S.PanelMaxHeightScale, 1e-9)
				-- 카드가 적으면 내용이 줄고, 0 장이어도 음수가 되지 않는다
				expect(State.panelRect(S, { w = 1920, h = 3000 }, 1).h).toBeNear(
					content - 5 * S.CardHeight - 5 * S.CardGap,
					1e-9
				)
				expect(State.panelRect(S, { w = 1920, h = 3000 }, 0).h).toBeNear(
					content - 6 * S.CardHeight - 5 * S.CardGap,
					1e-9
				)
			end
		)

		t.test(
			"'괴수 선택' 버튼: 위쪽 가운데, 진영 변경·카운트다운 아래에 쌓는다",
			function()
				local F = Ui.FactionSelect
				local screen = { w = 1280, h = 720 }
				local rect = State.openButtonRect(Ui, screen)
				expect(rect.w).toBe(S.OpenButtonSize[1])
				expect(rect.h).toBe(S.OpenButtonSize[2])
				expect(rect.x + rect.w / 2).toBeNear(screen.w / 2, 1e-9)
				local expectedY = F.ChangeButtonMargin
					+ F.ChangeButtonSize[2]
					+ F.ButtonSpacing
					+ (F.CountdownTextSize + 2 * F.ButtonSpacing) -- 넓은 화면(1280): 한 줄
					+ S.OpenButtonGap
				expect(rect.y).toBeNear(expectedY, 1e-9)
			end
		)

		t.test(
			"'괴수 선택' 버튼은 카운트다운이 줄바꿈으로 두 줄이 돼도 가리지 않는다(알약 높이 = 줄 수 × 글자 크기 + 위아래 안쪽 여백)",
			function()
				local F = Ui.FactionSelect
				expect(S.OpenButtonCountdownLines).toBeGreaterThanOrEqual(2)
				local screen = { w = 360, h = 640 } -- 좁은 세로 폰: OpenButtonWrapMaxWidth 보다 좁다
				expect(screen.w < S.OpenButtonWrapMaxWidth).toBe(true)
				local rect = State.openButtonRect(Ui, screen)
				local pillBottom = F.ChangeButtonMargin
					+ F.ChangeButtonSize[2]
					+ F.ButtonSpacing
					+ 2 * F.CountdownTextSize
					+ 2 * F.ButtonSpacing
				expect(rect.y).toBeGreaterThanOrEqual(pillBottom)
				-- 넓은 화면(가로 폰·PC)은 한 줄 높이만 비운다
				local wide = State.openButtonRect(Ui, { w = S.OpenButtonWrapMaxWidth, h = 640 })
				expect(wide.y).toBeNear(
					pillBottom - F.CountdownTextSize * (S.OpenButtonCountdownLines - 1) + S.OpenButtonGap,
					1e-9
				)
			end
		)

		t.test(
			"'괴수 선택' 버튼은 여러 화면 크기에서 화면 안이고 진영 변경·카운트다운·포인트·상점·클랜 버튼과 겹치지 않는다",
			function()
				for _, screen in SCREENS do
					local rect = State.openButtonRect(Ui, screen)
					expect(inside(rect, screen)).toBe(true)
					local others = MapLoadingState.otherHudRects(Ui, screen, #Factions.List)
					for _, name in { "ChangeButton", "Countdown", "Points", "ShopButton", "ClanButton" } do
						expect(CombatUiState.overlaps(rect, others[name])).toBe(false)
					end
				end
			end
		)

		t.test("설정이 틀리면 error(Ui 섹션 없음)", function()
			expect(function()
				State.openButtonRect({}, { w = 100, h = 100 })
			end).toThrow("FactionSelect")
			expect(function()
				State.panelRect({}, { w = 100, h = 100 }, 6)
			end).toThrow("Padding")
		end)
	end)
end
