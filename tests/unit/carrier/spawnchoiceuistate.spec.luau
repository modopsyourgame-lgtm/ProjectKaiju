--!nonstrict
-- 7b단계 deck-logic: Logic/SpawnChoiceUiState 스폰 위치 선택 창(버튼 표시·줄·메시지·낡은 스냅샷·배치). 계약: docs/stages/stage-7b.md §3.5·§3.7·§9.2, 결정 D-192·D-194.
-- 사양 문장: "모든 군인이 항모 갑판을 스폰 지점으로 골라 …" · "PC·모바일 모두 지원"(터치 버튼·줄은 높이 44px 이상, 겹침 허용치는 화면별로 고정).
return function(t)
	local expect = t.expect
	local State = t.load("shared/Logic/SpawnChoiceUiState")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local Factions = t.load("shared/Data/Factions")
	local CarrierCfg = t.load("shared/Config/Carrier")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local TableUtil = t.load("shared/Util/TableUtil")

	local S = Strings.SpawnChoice
	local UI = Ui.SpawnChoice
	local TOUCH_MIN = 44

	local function carrierItem(id, extra)
		local item = { Id = id, OwnerName = "Kim", IsMine = false, DeckUsable = true }
		for key, value in extra or {} do
			item[key] = if value == "<nil>" then nil else value
		end
		return item
	end
	local function snapshot(current, carriers, seq)
		return { Seq = seq or 1, Current = current, Carriers = carriers or {} }
	end
	local function compute(extra)
		local input = {
			Faction = "Military",
			MilitaryFaction = "Military",
			Phase = "Alive",
			AlivePhase = "Alive",
			DeadPhase = "Dead",
			Seated = false,
			Snapshot = nil,
			Pending = false,
			Now = 100,
			Result = nil,
			Notice = nil,
			Cfg = CarrierCfg,
			Strings = Strings,
		}
		for key, value in extra or {} do
			input[key] = if value == "<nil>" then nil else value
		end
		return State.compute(input)
	end

	t.describe("열기 버튼: 군대 ∧ (살아 있음 ∨ 죽음) ∧ 앉지 않음", function()
		t.test(
			"군인이 살아 있거나 부활 대기 중이면 보인다(다음 부활 위치를 미리 고른다)",
			function()
				expect(compute().ButtonVisible).toBe(true)
				expect(compute({ Phase = "Dead" }).ButtonVisible).toBe(true)
			end
		)

		t.test("차량 좌석에 앉으면 숨긴다", function()
			expect(compute({ Seated = true }).ButtonVisible).toBe(false)
		end)

		t.test("군대가 아니거나 다른 단계(스폰 중·선택 중·nil)면 숨긴다", function()
			for _, extra in
				{
					{ Faction = "Monster" },
					{ Faction = "Civilian" },
					{ Faction = "<nil>" },
					{ Phase = "Spawning" },
					{ Phase = "Selecting" },
					{ Phase = "<nil>" },
				}
			do
				expect(compute(extra).ButtonVisible).toBe(false)
			end
		end)

		t.test(
			"버튼 글자: 선택이 없거나 모르면 '기지', 항모를 골랐으면 '항공모함'",
			function()
				expect(compute().ButtonText).toBe(string.format(S.OpenButton, S.ButtonBase))
				expect(compute({ Snapshot = snapshot(nil) }).ButtonText).toBe(string.format(S.OpenButton, S.ButtonBase))
				expect(compute({ Snapshot = snapshot("C1", { carrierItem("C1") }) }).ButtonText).toBe(
					string.format(S.OpenButton, S.ButtonCarrier)
				)
			end
		)
	end)

	t.describe("줄 구성: 기지 줄 + 항모 줄들", function()
		t.test("Snapshot 이 없으면(아직 모름) 기지 줄만, 항모 목록 안내 문구도 없다", function()
			local vm = compute()
			expect(#vm.Rows).toBe(1)
			expect(vm.Rows[1].Id).toBeNil()
			expect(vm.Rows[1].Name).toBe(S.BaseRowName)
			expect(vm.Rows[1].Desc).toBe(S.BaseRowDesc)
			expect(vm.EmptyText).toBeNil()
			expect(vm.HintText).toBe(S.Hint)
		end)

		t.test(
			"기지를 골랐으면 기지 줄이 선택됨(눌러도 소용없다), 항모 줄은 선택 가능",
			function()
				local vm = compute({ Snapshot = snapshot(nil, { carrierItem("C1"), carrierItem("C2") }) })
				expect(#vm.Rows).toBe(3)
				expect(vm.Rows[1].Selected).toBe(true)
				expect(vm.Rows[1].CanSelect).toBe(false)
				expect(vm.Rows[2].Id).toBe("C1")
				expect(vm.Rows[2].Selected).toBe(false)
				expect(vm.Rows[2].CanSelect).toBe(true)
				expect(vm.Rows[3].Id).toBe("C2")
				expect(vm.EmptyText).toBeNil()
			end
		)

		t.test("항모를 골랐으면 그 줄이 선택됨, 기지 줄은 선택 가능", function()
			local vm = compute({ Snapshot = snapshot("C2", { carrierItem("C1"), carrierItem("C2") }) })
			expect(vm.Rows[1].Selected).toBe(false)
			expect(vm.Rows[1].CanSelect).toBe(true)
			expect(vm.Rows[2].Selected).toBe(false)
			expect(vm.Rows[3].Selected).toBe(true)
			expect(vm.Rows[3].CanSelect).toBe(false)
		end)

		t.test(
			"항모 줄 이름·설명: 소유자 이름 있음/없음, 내 항모 표시, 갑판 사용 가능/항해 중",
			function()
				local vm = compute({
					Snapshot = snapshot(nil, {
						carrierItem("C1", { IsMine = true }),
						carrierItem("C2", { OwnerName = "<nil>", DeckUsable = false }),
						carrierItem("C3", { IsMine = true, DeckUsable = false }),
					}),
				})
				expect(vm.Rows[2].Name).toBe(string.format(S.CarrierRowName, "Kim"))
				expect(vm.Rows[2].Desc).toBe(S.CarrierRowMine .. " · " .. S.DeckReady)
				expect(vm.Rows[3].Name).toBe(S.CarrierRowNameNoOwner)
				expect(vm.Rows[3].Desc).toBe(S.DeckMoving)
				expect(vm.Rows[4].Desc).toBe(S.CarrierRowMine .. " · " .. S.DeckMoving)
			end
		)

		t.test("항모가 하나도 없으면 안내 문구(기지 줄은 항상 있다)", function()
			local vm = compute({ Snapshot = snapshot(nil, {}) })
			expect(vm.EmptyText).toBe(S.NoCarriers)
			expect(#vm.Rows).toBe(1)
		end)

		t.test("요청 중(Pending)에는 어떤 줄도 선택할 수 없다", function()
			local vm = compute({ Pending = true, Snapshot = snapshot("C1", { carrierItem("C1"), carrierItem("C2") }) })
			for _, row in vm.Rows do
				expect(row.CanSelect).toBe(false)
			end
			expect(vm.Rows[2].Selected).toBe(true)
		end)

		t.test("버튼이 숨겨지면(앉음 등) 항모 줄은 만들지 않는다(기지 줄만)", function()
			local vm = compute({ Seated = true, Snapshot = snapshot(nil, { carrierItem("C1") }) })
			expect(#vm.Rows).toBe(1)
		end)
	end)

	t.describe("메시지: 결과 > 서버 알림, 시간이 지나면 사라진다", function()
		local clear, notice = CarrierCfg.Client.ResultClearSeconds, CarrierCfg.Client.NoticeSeconds

		t.test("결과 코드마다 문구, Ok 만 오류가 아니다, 모르는 코드는 Error 문구", function()
			for _, code in { "Ok", "Invalid", "WrongFaction", "NotFound", "Error" } do
				local vm = compute({ Result = { Code = code, At = 99 } })
				expect(vm.MessageText).toBe(S.Results[code])
				expect(vm.MessageIsError).toBe(code ~= "Ok")
			end
			local unknown = compute({ Result = { Code = "Weird", At = 99 } })
			expect(unknown.MessageText).toBe(S.Results.Error)
			expect(unknown.MessageIsError).toBe(true)
		end)

		t.test("ResultClearSeconds 경계: 직전까지 보이고 그 시각부터 사라진다", function()
			expect(compute({ Result = { Code = "Ok", At = 100 - clear + 0.001 } }).MessageText).toBe(S.Results.Ok)
			expect(compute({ Result = { Code = "Ok", At = 100 - clear } }).MessageText).toBeNil()
			expect(compute({ Result = { Code = "Ok", At = 100 - clear - 5 } }).MessageIsError).toBe(false)
		end)

		t.test(
			"서버 알림: 문구가 있으면 오류가 아닌 안내로, NoticeSeconds 경계에서 사라진다",
			function()
				local vm = compute({ Notice = { Reason = "CarrierGone", At = 99 } })
				expect(vm.MessageText).toBe(S.Notices.CarrierGone)
				expect(vm.MessageIsError).toBe(false)
				expect(compute({ Notice = { Reason = "CarrierGone", At = 100 - notice + 0.001 } }).MessageText).toBe(
					S.Notices.CarrierGone
				)
				expect(compute({ Notice = { Reason = "CarrierGone", At = 100 - notice } }).MessageText).toBeNil()
				expect(compute({ Notice = { Reason = "Unknown", At = 99 } }).MessageText).toBeNil() -- 문구 없는 사유는 무시
			end
		)

		t.test(
			"결과와 알림이 둘 다 보이면 결과가 우선, 결과가 만료되면 알림이 보인다",
			function()
				local both =
					compute({ Result = { Code = "Invalid", At = 99 }, Notice = { Reason = "CarrierGone", At = 99 } })
				expect(both.MessageText).toBe(S.Results.Invalid)
				expect(both.MessageIsError).toBe(true)
				local expired = compute({
					Result = { Code = "Invalid", At = 100 - clear },
					Notice = { Reason = "CarrierGone", At = 99 },
				})
				expect(expired.MessageText).toBe(S.Notices.CarrierGone)
				expect(expired.MessageIsError).toBe(false)
			end
		)

		t.test(
			"비정상 Result·Notice(시각 비유한·코드 비문자열)·Now 비유한은 메시지 없음",
			function()
				expect(compute({ Result = { Code = "Ok", At = 0 / 0 } }).MessageText).toBeNil()
				expect(compute({ Result = { Code = 5, At = 99 } }).MessageText).toBeNil()
				expect(compute({ Notice = { Reason = "CarrierGone", At = math.huge } }).MessageText).toBeNil()
				expect(compute({ Result = { Code = "Ok", At = 99 }, Now = 0 / 0 }).MessageText).toBeNil()
			end
		)
	end)

	t.describe("설정 오류와 입력 불변", function()
		t.test("Strings.SpawnChoice 키·Results.Error·Cfg.Client 값이 없으면 error", function()
			local function without(key)
				local strings = TableUtil.deepCopy(Strings)
				strings.SpawnChoice[key] = nil
				return strings
			end
			for _, key in { "OpenButton", "BaseRowName", "DeckMoving", "NoCarriers", "Hint" } do
				expect(function()
					compute({ Strings = without(key) })
				end).toThrow(key)
			end
			local noError = TableUtil.deepCopy(Strings)
			noError.SpawnChoice.Results.Error = nil
			expect(function()
				compute({ Strings = noError })
			end).toThrow("Results.Error")
			expect(function()
				compute({ Cfg = { Client = { ResultClearSeconds = 3 } } })
			end).toThrow("NoticeSeconds")
		end)

		t.test("Snapshot·Result 를 바꾸지 않는다", function()
			local snap = snapshot("C1", { carrierItem("C1") })
			local result = { Code = "Ok", At = 99 }
			local copies = { TableUtil.deepCopy(snap), TableUtil.deepCopy(result) }
			compute({ Snapshot = snap, Result = result })
			expect(snap).toEqual(copies[1])
			expect(result).toEqual(copies[2])
		end)
	end)

	t.describe("acceptSnapshot: 낡은 스냅샷 버리기", function()
		t.test(
			"정수이고 마지막 번호보다 클 때만(lastSeq 가 nil 이면 정수이기만 하면)",
			function()
				expect(State.acceptSnapshot(nil, 1)).toBe(true)
				expect(State.acceptSnapshot(nil, 0)).toBe(true)
				expect(State.acceptSnapshot(3, 4)).toBe(true)
				expect(State.acceptSnapshot(3, 3)).toBe(false)
				expect(State.acceptSnapshot(3, 2)).toBe(false)
			end
		)

		t.test("유한한 정수가 아니면 거절", function()
			for _, bad in { 1.5, 0 / 0, math.huge, -math.huge, "5", true } do
				expect(State.acceptSnapshot(nil, bad)).toBe(false)
				expect(State.acceptSnapshot(0, bad)).toBe(false)
			end
			expect(State.acceptSnapshot(1, nil)).toBe(false)
		end)
	end)

	----------------------------------------------------------------------
	-- 배치: 6개 화면
	----------------------------------------------------------------------
	local SCREENS = {
		{ w = 360, h = 640 },
		{ w = 667, h = 375 },
		{ w = 844, h = 390 },
		{ w = 932, h = 430 },
		{ w = 1280, h = 720 },
		{ w = 1920, h = 1080 },
	}
	-- 알려진 겹침 허용치(px², 다른 HUD 와 겹친 면적 합의 상한). 360x640 은 왼쪽 가운데 포인트 표시와 조금 겹친다(위쪽 가운데 두 번째 줄이 좁은 폰에서 비좁다 — 7b 계약 §10 위험 ⑨) — 12단계 목표 0.
	local KNOWN_OVERLAP = {
		["360x640"] = 4911, -- 실제 4910.4(포인트 표시와 겹침)
		["667x375"] = 0,
		["844x390"] = 0,
		["932x430"] = 0,
		["1280x720"] = 0,
		["1920x1080"] = 0,
	}
	local function inside(rect, screen)
		return rect.x >= 0 and rect.y >= 0 and rect.x + rect.w <= screen.w and rect.y + rect.h <= screen.h
	end
	local function areaOf(a, b)
		local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
		local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
		if width <= 0 or height <= 0 then
			return 0
		end
		return width * height
	end

	t.describe("열기 버튼 자리 buttonRect(차량 소환 버튼 바로 아래)", function()
		for _, screen in SCREENS do
			local name = screen.w .. "x" .. screen.h
			t.test(
				name
					.. ": 가운데 정렬·화면 안·터치 44px 이상·차량 소환/진영 변경/HUD 와 겹침 허용치 이내",
				function()
					local vehicleRect = VehicleUiState.openButtonRect(Ui, screen)
					local rect = State.buttonRect(UI, screen, vehicleRect)
					expect(rect.w).toBe(UI.OpenButtonSize[1])
					expect(rect.h).toBe(UI.OpenButtonSize[2])
					expect(rect.w >= TOUCH_MIN and rect.h >= TOUCH_MIN).toBe(true)
					expect(rect.x + rect.w / 2).toBeNear(screen.w / 2, 1e-9)
					expect(rect.y).toBeNear(vehicleRect.y + vehicleRect.h + UI.OpenButtonGap, 1e-9)
					expect(inside(rect, screen)).toBe(true)
					local others = MapLoadingState.otherHudRects(Ui, screen, #Factions.List)
					local overlap = areaOf(rect, vehicleRect)
					for _, hud in
						{ others.ChangeButton, others.Countdown, others.Points, others.ShopButton, others.ClanButton }
					do
						overlap += areaOf(rect, hud)
					end
					expect(overlap <= KNOWN_OVERLAP[name]).toBe(true)
				end
			)
		end

		t.test("화면이 버튼보다 작거나 아래로 넘치면 화면 안으로 민다", function()
			local rect = State.buttonRect(UI, { w = 100, h = 60 }, { x = 0, y = 40, w = 10, h = 10 })
			expect(rect.x).toBe(0)
			expect(rect.y).toBe(60 - UI.OpenButtonSize[2])
			expect(rect.y >= 0).toBe(true)
			local tiny = State.buttonRect(UI, { w = 10, h = 10 }, { x = 0, y = 0, w = 5, h = 5 })
			expect(tiny.x).toBe(0)
			expect(tiny.y).toBe(0)
		end)

		t.test("Ui 값이 없으면 error", function()
			expect(function()
				State.buttonRect({}, SCREENS[1], { x = 0, y = 0, w = 1, h = 1 })
			end).toThrow("OpenButtonSize")
		end)
	end)

	t.describe("선택 창 자리 panelRect", function()
		for _, screen in SCREENS do
			local name = screen.w .. "x" .. screen.h
			t.test(
				name
					.. ": 줄 수가 달라도 화면 안·가운데·최대 높이 이내, 줄·버튼은 터치 44px 이상",
				function()
					for rows = 0, 12 do
						local rect = State.panelRect(UI, screen, rows)
						expect(inside(rect, screen)).toBe(true)
						expect(rect.x + rect.w / 2).toBeNear(screen.w / 2, 1e-9)
						expect(rect.y + rect.h / 2).toBeNear(screen.h / 2, 1e-9)
						expect(rect.h <= screen.h * UI.PanelMaxHeightScale + 1e-9).toBe(true)
						expect(rect.w <= UI.PanelWidth).toBe(true)
					end
				end
			)
		end

		t.test(
			"높이 = 내용 높이(제목·메시지·줄들·닫기·간격 3곳), 줄이 늘면 줄 높이 + 간격만큼 커진다",
			function()
				local screen = { w = 1920, h = 1080 }
				local h0, h1, h2 =
					State.panelRect(UI, screen, 0).h, State.panelRect(UI, screen, 1).h, State.panelRect(UI, screen, 2).h
				expect(h0).toBe(
					2 * UI.Padding + UI.TitleHeight + UI.MessageHeight + UI.CloseButtonSize[2] + 3 * UI.Padding
				)
				expect(h1 - h0).toBe(UI.RowHeight)
				expect(h2 - h1).toBe(UI.RowHeight + UI.RowGap)
			end
		)

		t.test(
			"좁은 화면은 폭을 화면에 맞추고(양쪽 Padding), 비정상 줄 수는 0 으로 본다",
			function()
				expect(State.panelRect(UI, { w = 360, h = 640 }, 2).w).toBe(360 - 2 * UI.Padding)
				local zero = State.panelRect(UI, SCREENS[5], 0).h
				expect(State.panelRect(UI, SCREENS[5], -3).h).toBe(zero)
				expect(State.panelRect(UI, SCREENS[5], 0 / 0).h).toBe(zero)
				expect(State.panelRect(UI, SCREENS[5], 2.9).h).toBe(State.panelRect(UI, SCREENS[5], 2).h)
			end
		)

		t.test("설정의 터치 크기: 줄 높이·선택/닫기 버튼 높이가 44px 이상", function()
			expect(UI.RowHeight >= TOUCH_MIN).toBe(true)
			expect(UI.SelectButtonSize[2] >= TOUCH_MIN).toBe(true)
			expect(UI.CloseButtonSize[2] >= TOUCH_MIN).toBe(true)
			expect(UI.OpenButtonSize[2] >= TOUCH_MIN).toBe(true)
		end)

		t.test("Ui 값이 없으면 error", function()
			expect(function()
				State.panelRect({}, SCREENS[1], 1)
			end).toThrow("Padding")
		end)
	end)
end
