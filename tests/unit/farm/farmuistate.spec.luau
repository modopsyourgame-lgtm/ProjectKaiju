--!nonstrict
-- 10a단계 FarmUiState(파밍 토스트·차고 창 상태) 스펙. 계약: docs/stages/stage-10a.md §3.5·§3.8.
-- 사양: "PC 와 모바일 모두 지원." 서버 값은 표시용이고 클라이언트는 외부 값을 방어적으로 읽는다.
-- 문구·설정은 이 파일 안의 고정값이다(문구 조정에 흔들리지 않게). 실제 Config 는 맨 아래에서만 확인한다.
return function(t)
	local expect = t.expect
	local FarmUiState = t.load("shared/Logic/FarmUiState")
	local RealStrings = t.load("shared/Config/Strings")
	local RealFarm = t.load("shared/Config/Farm")
	local RealUi = t.load("shared/Config/Ui")
	local Registry = t.load("shared/Data/Vehicles")

	local CLIENT = { MaxIdLength = 8, ToastSeconds = 4, MaxVisible = 3, ResultClearSeconds = 3 }
	local TOAST_UI = { FadeSeconds = 1 }
	local STRINGS = {
		Items = {
			Civ_Vehicle_1 = { Name = "차량1", Desc = "설명1" },
			Civ_Vehicle_2 = { Name = "차량2" },
			Wpn = { Name = "무기" },
			Mod_A = { Name = "부품A" },
			Mod_B = { Name = "부품B" },
		},
		Farm = {
			Toast = {
				Weapon = "W:%s",
				Vehicle = "V:%s",
				Mod = "M:%s",
				Empty = "비었음",
				Rejected = { TooFar = "멀다", Unknown = "모름" },
			},
			Garage = {
				OpenButton = "차고",
				Hint = "힌트",
				Current = "현재:%s",
				ModCount = "%s x%d",
				SourceUnlocked = "해금",
				SourceFarmed = "파밍 x%d",
				SourceNone = "없음",
				StatusReady = "가능",
				StatusNotOwned = "필요",
				StatusCooldown = "대기 %d초",
				StatusUnknown = "확인 중",
				EmptyVehicles = "차량 없음",
				EmptyMods = "부품 없음",
				OkMessage = "꺼냄",
				Results = { NoSpace = "자리 없음", Error = "실패" },
			},
		},
	}

	local function snapshot(extra)
		local base = { Seq = 1, Vehicles = {}, Mods = {}, CooldownEndsAt = 0, CurrentVehicleId = nil }
		for key, value in extra or {} do
			base[key] = if value == "<nil>" then nil else value
		end
		return base
	end

	t.describe("parseSnapshot: 서버 페이로드 방어", function()
		t.test("올바른 페이로드는 새 표로 돌려주고 남는 필드는 버린다", function()
			local payload = snapshot({
				Seq = 7,
				Vehicles = { V = 2 },
				Mods = { M = 1 },
				CooldownEndsAt = 12.5,
				CurrentVehicleId = "V",
				Extra = 1,
			})
			local parsed = FarmUiState.parseSnapshot(CLIENT, payload)
			expect(parsed).toEqual({
				Seq = 7,
				Vehicles = { V = 2 },
				Mods = { M = 1 },
				CooldownEndsAt = 12.5,
				CurrentVehicleId = "V",
			})
			expect(parsed.Vehicles).never.toBe(payload.Vehicles)
			payload.Vehicles.V = 9
			expect(parsed.Vehicles.V).toBe(2)
		end)

		t.test("CurrentVehicleId 는 nil 이어도 된다", function()
			expect(FarmUiState.parseSnapshot(CLIENT, snapshot()).CurrentVehicleId).toBeNil()
		end)

		t.test(
			"하나라도 어긋나면 nil: 표가 아님·Seq·CooldownEndsAt(음수 포함)·Vehicles·Mods·Current",
			function()
				local bad = {
					"x",
					5,
					snapshot({ Seq = "1" }),
					snapshot({ Seq = 0 / 0 }),
					snapshot({ Seq = math.huge }),
					snapshot({ CooldownEndsAt = -1 }),
					snapshot({ CooldownEndsAt = 0 / 0 }),
					snapshot({ CooldownEndsAt = "<nil>" }),
					snapshot({ Vehicles = "<nil>" }),
					snapshot({ Mods = 3 }),
					snapshot({ Vehicles = { V = 0 } }),
					snapshot({ Vehicles = { V = 1.5 } }),
					snapshot({ Vehicles = { V = -1 } }),
					snapshot({ Mods = { M = "1" } }),
					snapshot({ Mods = { [""] = 1 } }),
					snapshot({ Mods = { "x" } }), -- 키가 숫자
					snapshot({ Vehicles = { ["123456789"] = 1 } }), -- 길이 9 > MaxIdLength
					snapshot({ CurrentVehicleId = "" }),
					snapshot({ CurrentVehicleId = "123456789" }),
					snapshot({ CurrentVehicleId = 5 }),
				}
				for _, payload in bad do
					expect(FarmUiState.parseSnapshot(CLIENT, payload)).toBeNil()
				end
				expect(FarmUiState.parseSnapshot(CLIENT, nil)).toBeNil()
			end
		)

		t.test("ID 길이 경계: MaxIdLength 와 같으면 통과", function()
			local parsed = FarmUiState.parseSnapshot(
				CLIENT,
				snapshot({ Vehicles = { ["12345678"] = 1 }, CurrentVehicleId = "12345678" })
			)
			expect(parsed).never.toBeNil()
		end)

		t.test("clientCfg.MaxIdLength 누락은 error", function()
			expect(function()
				FarmUiState.parseSnapshot({}, snapshot())
			end).toThrow("MaxIdLength")
		end)
	end)

	t.describe("acceptSnapshot: Seq 순서", function()
		t.test(
			"lastSeq 가 nil 이거나 seq 가 더 클 때만 채택(같은 번호·옛 번호는 버린다)",
			function()
				expect(FarmUiState.acceptSnapshot(nil, 1)).toBe(true)
				expect(FarmUiState.acceptSnapshot(5, 6)).toBe(true)
				expect(FarmUiState.acceptSnapshot(5, 5)).toBe(false)
				expect(FarmUiState.acceptSnapshot(5, 4)).toBe(false)
			end
		)

		t.test("seq 가 유한한 숫자가 아니면 버린다", function()
			for _, bad in { "7", 0 / 0, math.huge, true } do
				expect(FarmUiState.acceptSnapshot(nil, bad)).toBe(false)
				expect(FarmUiState.acceptSnapshot(1, bad)).toBe(false)
			end
			expect(FarmUiState.acceptSnapshot(1, nil)).toBe(false)
		end)
	end)

	t.describe("parseResult: Farm.Result 페이로드 방어", function()
		t.test("Weapon·Vehicle·Mod 는 ItemId 필수, Code 가 없으면 Ok", function()
			for _, kind in { "Weapon", "Vehicle", "Mod" } do
				expect(FarmUiState.parseResult(CLIENT, { Kind = kind, ItemId = "Id" })).toEqual({
					Kind = kind,
					ItemId = "Id",
					Code = "Ok",
				})
				expect(FarmUiState.parseResult(CLIENT, { Kind = kind })).toBeNil()
				expect(FarmUiState.parseResult(CLIENT, { Kind = kind, ItemId = "" })).toBeNil()
				expect(FarmUiState.parseResult(CLIENT, { Kind = kind, ItemId = "123456789" })).toBeNil()
				expect(FarmUiState.parseResult(CLIENT, { Kind = kind, ItemId = 5 })).toBeNil()
			end
		end)

		t.test("Empty 는 ItemId 없이 되고 Code 가 없으면 Empty", function()
			expect(FarmUiState.parseResult(CLIENT, { Kind = "Empty" })).toEqual({ Kind = "Empty", Code = "Empty" })
			expect(FarmUiState.parseResult(CLIENT, { Kind = "Empty", Code = "Empty" }).Code).toBe("Empty")
		end)

		t.test("Rejected 는 Code 필수(길이 1..MaxIdLength 문자열)", function()
			expect(FarmUiState.parseResult(CLIENT, { Kind = "Rejected", Code = "TooFar" })).toEqual({
				Kind = "Rejected",
				Code = "TooFar",
			})
			for _, code in { "", "123456789", 5 } do
				expect(FarmUiState.parseResult(CLIENT, { Kind = "Rejected", Code = code })).toBeNil()
			end
			expect(FarmUiState.parseResult(CLIENT, { Kind = "Rejected" })).toBeNil()
		end)

		t.test("표가 아니거나 모르는 Kind 는 nil", function()
			for _, bad in { "x", 1, true } do
				expect(FarmUiState.parseResult(CLIENT, bad)).toBeNil()
			end
			expect(FarmUiState.parseResult(CLIENT, nil)).toBeNil()
			expect(FarmUiState.parseResult(CLIENT, { Kind = "Hack", ItemId = "Id" })).toBeNil()
			expect(FarmUiState.parseResult(CLIENT, { ItemId = "Id" })).toBeNil()
		end)
	end)

	t.describe("itemName·toastMessage·resultMessage", function()
		t.test("itemName: Strings.Items 의 Name, 없으면 ID", function()
			expect(FarmUiState.itemName(STRINGS, "Wpn")).toBe("무기")
			expect(FarmUiState.itemName(STRINGS, "Unknown_Id")).toBe("Unknown_Id")
		end)

		t.test(
			"toastMessage: 획득은 Got, 이미 비었음은 Empty, 거절은 Rejected(모르는 코드는 Unknown)",
			function()
				local text, kind = FarmUiState.toastMessage(STRINGS, { Kind = "Weapon", ItemId = "Wpn", Code = "Ok" })
				expect(text).toBe("W:무기")
				expect(kind).toBe("Got")
				text, kind =
					FarmUiState.toastMessage(STRINGS, { Kind = "Vehicle", ItemId = "Civ_Vehicle_1", Code = "Ok" })
				expect(text).toBe("V:차량1")
				text = FarmUiState.toastMessage(STRINGS, { Kind = "Mod", ItemId = "NoName", Code = "Ok" })
				expect(text).toBe("M:NoName")
				text, kind = FarmUiState.toastMessage(STRINGS, { Kind = "Empty", Code = "Empty" })
				expect(text).toBe("비었음")
				expect(kind).toBe("Empty")
				text, kind = FarmUiState.toastMessage(STRINGS, { Kind = "Rejected", Code = "TooFar" })
				expect(text).toBe("멀다")
				expect(kind).toBe("Rejected")
				text = FarmUiState.toastMessage(STRINGS, { Kind = "Rejected", Code = "Whatever" })
				expect(text).toBe("모름")
			end
		)

		t.test("toastMessage: 모르는 Kind 는 error", function()
			expect(function()
				FarmUiState.toastMessage(STRINGS, { Kind = "Hack", Code = "Ok" })
			end).toThrow("Hack")
		end)

		t.test(
			"resultMessage: Ok 는 오류 아님, 알려진 코드는 그 문구(오류), 모르면 Error 문구",
			function()
				local text, isError = FarmUiState.resultMessage(STRINGS, "Ok")
				expect(text).toBe("꺼냄")
				expect(isError).toBe(false)
				text, isError = FarmUiState.resultMessage(STRINGS, "NoSpace")
				expect(text).toBe("자리 없음")
				expect(isError).toBe(true)
				text, isError = FarmUiState.resultMessage(STRINGS, "Strange")
				expect(text).toBe("실패")
				expect(isError).toBe(true)
			end
		)
	end)

	t.describe("toastCompute: 최신 MaxVisible 줄·페이드", function()
		local function toast(key, at, kind)
			return { Key = key, At = at, Result = { Kind = kind or "Empty", Code = "Empty" } }
		end
		local function compute(toasts, now)
			return FarmUiState.toastCompute({
				Toasts = toasts,
				Now = now,
				CfgClient = CLIENT,
				UiCfg = TOAST_UI,
				Strings = STRINGS,
			})
		end
		local function keys(rows)
			local list = {}
			for _, row in rows do
				table.insert(list, row.Key)
			end
			return list
		end

		t.test("비어 있으면 빈 줄", function()
			expect(#compute({}, 10).Rows).toBe(0)
		end)

		t.test(
			"보이는 시간 안(0 <= Now - At < ToastSeconds)인 것만, 경계: 정확히 ToastSeconds 면 사라지고 미래 것은 안 보인다",
			function()
				local rows =
					compute({ toast("old", 6), toast("edge", 6.01), toast("same", 10), toast("future", 10.5) }, 10).Rows
				expect(keys(rows)).toEqual({ "same", "edge" })
			end
		)

		t.test("가장 최근 MaxVisible(3)개, At 내림차순, 같으면 입력 뒤쪽이 위", function()
			local rows =
				compute({ toast("a", 8), toast("b", 9), toast("c", 9), toast("d", 7), toast("e", 9.5) }, 10).Rows
			expect(keys(rows)).toEqual({ "e", "c", "b" })
		end)

		t.test("Alpha: 남은 시간이 FadeSeconds 이상이면 1, 아니면 남은 시간 / FadeSeconds", function()
			local rows = compute({ toast("fresh", 10), toast("edge", 7), toast("fading", 6.5) }, 10).Rows
			-- 남은 시간: fresh 4, edge 1(= FadeSeconds → 1), fading 0.5
			expect(rows[1].Alpha).toBe(1)
			expect(rows[2].Alpha).toBe(1)
			expect(rows[3].Alpha).toBeNear(0.5, 1e-9)
		end)

		t.test("줄에 문구와 종류가 들어간다", function()
			local rows = compute(
				{ toast("g", 10, "Empty"), { Key = "r", At = 10, Result = { Kind = "Rejected", Code = "TooFar" } } },
				10
			).Rows
			expect(rows[1].Text).toBe("멀다")
			expect(rows[1].Kind).toBe("Rejected")
			expect(rows[2].Text).toBe("비었음")
			expect(rows[2].Kind).toBe("Empty")
		end)

		t.test("입력을 바꾸지 않는다", function()
			local toasts = { toast("a", 9), toast("b", 8) }
			compute(toasts, 10)
			expect(toasts[1].Key).toBe("a")
			expect(#toasts).toBe(2)
		end)
	end)

	t.describe("garageCompute: 열기 버튼·차량 줄·부품 줄·메시지", function()
		local function vm(extra)
			local input = {
				Faction = "Civilian",
				CivilianFaction = "Civilian",
				Phase = "Alive",
				AlivePhase = "Alive",
				Registry = Registry,
				Strings = STRINGS,
				Unlocked = {},
				ModOrder = { "Mod_A", "Mod_B" },
				Snapshot = nil,
				Now = 100,
				Result = nil,
				ResultClearSeconds = 3,
			}
			for key, value in extra or {} do
				input[key] = if value == "<nil>" then nil else value
			end
			return FarmUiState.garageCompute(input)
		end
		local function rowOf(model, id)
			for _, row in model.Rows do
				if row.VehicleId == id then
					return row
				end
			end
			return nil
		end

		t.test(
			"열기 버튼은 민간인이고 살아 있을 때만 보이고, 아니면 줄이 비어 있다",
			function()
				expect(vm().ButtonVisible).toBe(true)
				expect(vm().ButtonText).toBe("차고")
				for _, extra in
					{ { Faction = "Military" }, { Faction = "<nil>" }, { Phase = "Dead" }, { Phase = "<nil>" } }
				do
					local model = vm(extra)
					expect(model.ButtonVisible).toBe(false)
					expect(#model.Rows).toBe(0)
					expect(#model.ModRows).toBe(0)
				end
				local hidden = vm({
					Faction = "Military",
					Snapshot = snapshot({ Mods = { Mod_A = 1 } }),
					Unlocked = { Civ_Vehicle_1 = true },
				})
				expect(#hidden.Rows + #hidden.ModRows).toBe(0)
			end
		)

		t.test("차량 줄 = Registry.List 순서의 민간 차량만(군 차량 없음)", function()
			local model = vm()
			expect(#model.Rows).toBe(2)
			expect(model.Rows[1].VehicleId).toBe("Civ_Vehicle_1")
			expect(model.Rows[2].VehicleId).toBe("Civ_Vehicle_2")
			expect(model.Rows[1].Name).toBe("차량1")
			expect(model.Rows[1].Desc).toBe("설명1")
			expect(model.Rows[2].Desc).toBe("")
		end)

		t.test("상태 NotOwned → Unknown → Cooldown → Ready, CanSummon 은 Ready 만", function()
			-- 해금도 파밍도 없으면 스냅샷이 없어도 NotOwned
			local notOwned = rowOf(vm(), "Civ_Vehicle_1")
			expect(notOwned.Status).toBe("NotOwned")
			expect(notOwned.StatusText).toBe("필요")
			expect(notOwned.CanSummon).toBe(false)
			expect(notOwned.SourceText).toBe("없음")
			-- 해금했지만 스냅샷 없음 → Unknown
			local unknown = rowOf(vm({ Unlocked = { Civ_Vehicle_1 = true } }), "Civ_Vehicle_1")
			expect(unknown.Status).toBe("Unknown")
			expect(unknown.StatusText).toBe("확인 중")
			expect(unknown.CanSummon).toBe(false)
			-- 쿨다운 중(남은 초 올림)
			local cooling = rowOf(
				vm({ Unlocked = { Civ_Vehicle_1 = true }, Snapshot = snapshot({ CooldownEndsAt = 102.2 }) }),
				"Civ_Vehicle_1"
			)
			expect(cooling.Status).toBe("Cooldown")
			expect(cooling.StatusText).toBe("대기 3초")
			expect(cooling.CanSummon).toBe(false)
			-- 쿨다운이 정확히 끝난 시각은 Ready
			local ready = rowOf(
				vm({ Unlocked = { Civ_Vehicle_1 = true }, Snapshot = snapshot({ CooldownEndsAt = 100 }) }),
				"Civ_Vehicle_1"
			)
			expect(ready.Status).toBe("Ready")
			expect(ready.StatusText).toBe("가능")
			expect(ready.CanSummon).toBe(true)
		end)

		t.test("NotOwned 는 쿨다운보다 먼저(가진 게 없으면 쿨다운 중이어도 NotOwned)", function()
			local row = rowOf(vm({ Snapshot = snapshot({ CooldownEndsAt = 500 }) }), "Civ_Vehicle_2")
			expect(row.Status).toBe("NotOwned")
		end)

		t.test("출처 문구: 해금 > 파밍 x개수 > 없음(해금과 파밍이 둘 다면 해금)", function()
			local model = vm({
				Unlocked = { Civ_Vehicle_1 = true },
				Snapshot = snapshot({ Vehicles = { Civ_Vehicle_1 = 2, Civ_Vehicle_2 = 3 } }),
			})
			expect(rowOf(model, "Civ_Vehicle_1").SourceText).toBe("해금")
			expect(rowOf(model, "Civ_Vehicle_2").SourceText).toBe("파밍 x3")
			expect(rowOf(model, "Civ_Vehicle_2").Status).toBe("Ready")
		end)

		t.test("Unlocked 표가 nil 이면 모두 미해금으로 계산한다", function()
			local model = vm({ Unlocked = "<nil>", Snapshot = snapshot({ Vehicles = { Civ_Vehicle_1 = 1 } }) })
			expect(rowOf(model, "Civ_Vehicle_1").SourceText).toBe("파밍 x1")
			expect(rowOf(model, "Civ_Vehicle_2").Status).toBe("NotOwned")
		end)

		t.test("IsCurrent·CurrentText: 현재 꺼낸 차량 표시", function()
			local model = vm({
				Unlocked = { Civ_Vehicle_1 = true, Civ_Vehicle_2 = true },
				Snapshot = snapshot({ CurrentVehicleId = "Civ_Vehicle_2" }),
			})
			expect(rowOf(model, "Civ_Vehicle_1").IsCurrent).toBe(false)
			expect(rowOf(model, "Civ_Vehicle_2").IsCurrent).toBe(true)
			expect(model.CurrentText).toBe("현재:차량2")
			expect(vm().CurrentText).toBeNil()
		end)

		t.test(
			"부품 줄 = ModOrder 순서에서 개수 > 0 인 것만, 스냅샷이 없으면 빈 목록, 빈 안내 문구",
			function()
				local model = vm({ Snapshot = snapshot({ Mods = { Mod_B = 2, Mod_A = 1, Mod_X = 5 } }) })
				expect(#model.ModRows).toBe(2)
				expect(model.ModRows[1]).toEqual({ ItemId = "Mod_A", Name = "부품A", Count = 1, Text = "부품A x1" })
				expect(model.ModRows[2].Text).toBe("부품B x2")
				expect(model.EmptyModsText).toBeNil()
				local none = vm({ Snapshot = snapshot() })
				expect(#none.ModRows).toBe(0)
				expect(none.EmptyModsText).toBe("부품 없음")
				expect(#vm().ModRows).toBe(0)
			end
		)

		t.test("HintText·EmptyVehiclesText(Rows 가 비었을 때만)", function()
			expect(vm().HintText).toBe("힌트")
			expect(vm().EmptyVehiclesText).toBeNil()
			local empty = vm({ Faction = "Military" })
			expect(empty.EmptyVehiclesText).toBe("차량 없음")
		end)

		t.test("메시지: Result 가 0 <= Now - At < ResultClearSeconds 일 때만(오류 여부 포함)", function()
			local shown = vm({ Result = { Code = "NoSpace", At = 98 } })
			expect(shown.MessageText).toBe("자리 없음")
			expect(shown.MessageIsError).toBe(true)
			local ok = vm({ Result = { Code = "Ok", At = 100 } })
			expect(ok.MessageText).toBe("꺼냄")
			expect(ok.MessageIsError).toBe(false)
			expect(vm({ Result = { Code = "NoSpace", At = 97.01 } }).MessageText).toBe("자리 없음")
			local expired = vm({ Result = { Code = "NoSpace", At = 97 } })
			expect(expired.MessageText).toBeNil()
			expect(expired.MessageIsError).toBe(false)
			expect(vm({ Result = { Code = "NoSpace", At = 101 } }).MessageText).toBeNil()
			expect(vm().MessageText).toBeNil()
		end)
	end)

	t.describe("panelRect: 창 배치", function()
		local UI = {
			PanelWidth = 560,
			PanelMaxHeightScale = 0.88,
			Padding = 14,
			TitleHeight = 56,
			MessageHeight = 36,
			HeaderHeight = 36,
			RowHeight = 96,
			ModRowHeight = 40,
			RowGap = 10,
			CloseButtonSize = { 140, 64 },
		}
		-- 2P + 제목 + 메시지 + 헤더×2 + 닫기 + 간격 4×P = 28 + 56 + 36 + 72 + 64 + 56 = 312
		local FIXED = 312

		t.test(
			"화면 가운데에 놓이고 높이 = 내용 높이(차량 n줄 + 부품 m줄, 줄 사이 RowGap)",
			function()
				local rect = FarmUiState.panelRect(UI, { w = 1280, h = 2000 }, 2, 3)
				-- 차량 2×96+10 = 202, 부품 3×40+2×10 = 140
				expect(rect.h).toBe(FIXED + 202 + 140)
				expect(rect.w).toBe(560)
				expect(rect.x).toBe((1280 - 560) / 2)
				expect(rect.y).toBe((2000 - rect.h) / 2)
			end
		)

		t.test(
			"차량 0줄이면 차량 줄 높이 0, 부품 0줄이면 부품 한 줄(빈 안내 문구 자리)",
			function()
				expect(FarmUiState.panelRect(UI, { w = 1280, h = 2000 }, 0, 0).h).toBe(FIXED + 40)
				expect(FarmUiState.panelRect(UI, { w = 1280, h = 2000 }, 1, 1).h).toBe(FIXED + 96 + 40)
			end
		)

		t.test("줄 수가 음수·비유한이면 0 으로 센다", function()
			local base = FarmUiState.panelRect(UI, { w = 1280, h = 2000 }, 0, 0)
			expect(FarmUiState.panelRect(UI, { w = 1280, h = 2000 }, -3, 0 / 0).h).toBe(base.h)
			expect(FarmUiState.panelRect(UI, { w = 1280, h = 2000 }, math.huge, 0).h).toBe(base.h)
		end)

		t.test(
			"너비는 화면 너비 - 2×Padding 으로 줄고, 높이는 화면 높이 × PanelMaxHeightScale 을 넘지 않는다",
			function()
				local narrow = FarmUiState.panelRect(UI, { w = 360, h = 640 }, 2, 3)
				expect(narrow.w).toBe(360 - 28)
				expect(narrow.h).toBeNear(640 * 0.88, 1e-9)
				expect(narrow.x).toBe(14)
				expect(narrow.y).toBeNear((640 - narrow.h) / 2, 1e-9)
			end
		)

		t.test("화면이 너무 작으면 0 크기(음수가 되지 않는다)", function()
			local rect = FarmUiState.panelRect(UI, { w = 20, h = 0 }, 1, 1)
			expect(rect.w).toBe(0)
			expect(rect.h).toBe(0)
		end)

		t.test("설정 오류(CloseButtonSize 없음)는 error", function()
			local broken = table.clone(UI)
			broken.CloseButtonSize = nil
			expect(function()
				FarmUiState.panelRect(broken, { w = 800, h = 600 }, 1, 1)
			end).toThrow("CloseButtonSize")
		end)
	end)

	t.describe("실제 Config 와 맞물린다", function()
		t.test("실제 Strings·Ui·Farm 으로 토스트·차고·창이 오류 없이 계산된다", function()
			local rows = FarmUiState.toastCompute({
				Toasts = { { Key = "1", At = 10, Result = { Kind = "Weapon", ItemId = "Wpn_Pistol_T1", Code = "Ok" } } },
				Now = 10,
				CfgClient = RealFarm.Client,
				UiCfg = RealUi.FarmToast,
				Strings = RealStrings,
			}).Rows
			expect(#rows).toBe(1)
			expect(rows[1].Kind).toBe("Got")
			local model = FarmUiState.garageCompute({
				Faction = "Civilian",
				CivilianFaction = "Civilian",
				Phase = "Alive",
				AlivePhase = "Alive",
				Registry = Registry,
				Strings = RealStrings,
				Unlocked = nil,
				ModOrder = { "Mod_Health" },
				Snapshot = nil,
				Now = 0,
				Result = nil,
				ResultClearSeconds = RealFarm.Client.ResultClearSeconds,
			})
			expect(#model.Rows).toBe(2)
			local rect = FarmUiState.panelRect(RealUi.FarmGarage, { w = 1280, h = 720 }, 2, 0)
			expect(rect.w).toBeGreaterThan(0)
			expect(rect.h).toBeLessThanOrEqual(720 * RealUi.FarmGarage.PanelMaxHeightScale)
		end)
	end)
end
