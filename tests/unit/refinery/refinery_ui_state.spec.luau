--!nonstrict
-- D-403 Logic/RefineryUiState 시험(순수): 스냅샷 파싱·정제소 창(묶음 머리글·모금 문구·기부/소환 버튼 켜짐 조건)·소환 탭(북마크)·결과 문구·알림 문구·창 자리(화면 안)·탭 셋 자리 + 변이 시험.
local Mutate = require("../../support/Mutate")
local ItemDetailData = require("../../support/ItemDetailData")

return function(t)
	local expect = t.expect
	local UiState = t.load("shared/Logic/RefineryUiState")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Cfg = t.load("shared/Config/Refinery")
	local data = ItemDetailData.new(t)
	local Registry = data.Registry.Vehicles
	local SOURCE = "src/shared/Logic/RefineryUiState.luau"
	local ClientCfg = Cfg.Client

	local function row(patch)
		local base = {
			VehicleId = "Eq_Tank_01",
			Unlocked = false,
			Target = 12000,
			Total = 0,
			DonorCount = 0,
			Donors = {},
			SummonFee = 12,
		}
		for key, value in patch or {} do
			base[key] = value
		end
		return base
	end

	local function payload(patch)
		local base = {
			Seq = 5,
			ServerTime = 100,
			CooldownEndsAt = 0,
			MaxBookmarks = 3,
			Refineries = {
				{
					Id = "B7",
					X = 1,
					Y = 2,
					Z = 3,
					HpRatio = 0.5,
					UnlockedCount = 1,
					Saved = false,
					Last = false,
					Near = true,
				},
			},
			Detail = {
				Id = "B7",
				Near = true,
				HpRatio = 0.5,
				Rows = {
					row({ VehicleId = "Eq_Tank_01", Total = 3000, DonorCount = 2 }),
					row({ VehicleId = "Eq_Tank_02", Unlocked = true, Target = 25000, SummonFee = 25 }),
					row({ VehicleId = "Eq_Helicopter_03", Target = 14000 }),
				},
			},
			Bookmarks = {},
		}
		for key, value in patch or {} do
			base[key] = value
		end
		return base
	end

	local function window(patch)
		local input = {
			Snapshot = UiState.parseSnapshot(ClientCfg, payload()),
			RefineryId = "B7",
			Registry = Registry,
			Strings = Strings,
			Cfg = Cfg,
			Step = 500,
			Now = 100,
			Result = nil,
			ResultClearSeconds = 3,
		}
		for key, value in patch or {} do
			input[key] = value
		end
		return UiState.windowCompute(input)
	end

	local function bookmarks(patch)
		local input = {
			Snapshot = UiState.parseSnapshot(
				ClientCfg,
				payload({
					Bookmarks = {
						{
							Id = "B7",
							Saved = true,
							Last = true,
							Unlocked = { { VehicleId = "Eq_Tank_02", SummonFee = 25 } },
						},
						{ Id = "B9", Saved = false, Last = false, Unlocked = {} },
					},
				})
			),
			Strings = Strings,
			Now = 100,
			Result = nil,
			ResultClearSeconds = 3,
		}
		for key, value in patch or {} do
			input[key] = value
		end
		return UiState.bookmarksCompute(input)
	end

	local function battery(module)
		local failures = {}
		local function check(name, condition)
			if not condition then
				table.insert(failures, name)
			end
		end
		local ok, err = pcall(function()
			-- 스냅샷
			local snapshot = module.parseSnapshot(ClientCfg, payload())
			check(
				"정상 스냅샷",
				snapshot ~= nil
					and snapshot.Seq == 5
					and #snapshot.Detail.Rows == 3
					and snapshot.Refineries[1].Near == true
			)
			check("Seq 가 없으면 nil", module.parseSnapshot(ClientCfg, payload({ Seq = "x" })) == nil)
			check("목록이 표가 아니면 nil", module.parseSnapshot(ClientCfg, payload({ Refineries = 5 })) == nil)
			check("Id 가 너무 길면 nil", module.parseSnapshot(
				ClientCfg,
				payload({
					Refineries = {
						{
							Id = string.rep("a", ClientCfg.MaxIdLength + 1),
							X = 0,
							Z = 0,
							HpRatio = 1,
							UnlockedCount = 0,
						},
					},
				})
			) == nil)
			check(
				"값이 비유한이면 nil",
				module.parseSnapshot(ClientCfg, payload({ CooldownEndsAt = 0 / 0 })) == nil
			)
			check(
				"상세 줄 모양이 틀리면 nil",
				module.parseSnapshot(
					ClientCfg,
					payload({ Detail = { Id = "B7", Near = true, HpRatio = 1, Rows = { { VehicleId = 5 } } } })
				) == nil
			)
			check(
				"acceptSnapshot",
				module.acceptSnapshot(nil, 1)
					and module.acceptSnapshot(1, 2)
					and not module.acceptSnapshot(2, 2)
					and not module.acceptSnapshot(3, 2)
					and not module.acceptSnapshot(1, "a")
			)
			check("쉼표", module.commas(1234567) == "1,234,567" and module.commas(999) == "999")

			-- 결과·알림 문구
			local text, isError = module.resultMessage(Strings, "TooFar")
			check("결과 문구", text == Strings.Refinery.Results.TooFar and isError == true)
			local okText, okError = module.resultMessage(Strings, "Ok")
			check("Ok 문구", okText == Strings.Refinery.Results.Ok and okError == false)
			check("모르는 코드", (module.resultMessage(Strings, "???")) == Strings.Refinery.Results.Error)
			local function name(id)
				return "N:" .. id
			end
			check(
				"알림: Added",
				module.toastText(Strings, { Kind = "Added", Id = "B1" }, name) == Strings.Refinery.Toast.Added
			)
			check(
				"알림: Removed",
				module.toastText(Strings, { Kind = "Removed", Id = "B1", Affected = false }, name)
						== Strings.Refinery.Toast.Removed
					and module.toastText(Strings, { Kind = "Removed", Id = "B1", Affected = true }, name)
						== Strings.Refinery.Toast.RemovedAffected
			)
			check(
				"알림: Unlocked",
				module.toastText(Strings, { Kind = "Unlocked", Id = "B1", VehicleId = "Eq_Tank_01" }, name)
					== string.format(Strings.Refinery.Toast.Unlocked, "N:Eq_Tank_01")
			)
			check("알림: Funding", module.toastText(Strings, {
				Kind = "Funding",
				Id = "B1",
				VehicleId = "Eq_Tank_01",
				Donor = "Ann",
				Amount = 1500,
				Total = 3000,
				Target = 12000,
			}, name) == string.format(Strings.Refinery.Toast.Donated, "Ann", "N:Eq_Tank_01", "1,500", 25))
			check(
				"알림: 모양이 틀리면 nil",
				module.toastText(Strings, { Kind = "Funding", Id = "B1" }, name) == nil
					and module.toastText(Strings, "x", name) == nil
					and module.toastText(Strings, { Kind = "???" }, name) == nil
			)

			-- 자리
			for _, screen in { { w = 640, h = 300 }, { w = 360, h = 640 }, { w = 1280, h = 720 } } do
				local rect = module.panelRect(Ui.Refinery, screen, 30)
				check(
					"창이 화면 안",
					rect.x >= 0
						and rect.y >= -1e-9
						and rect.x + rect.w <= screen.w + 1e-9
						and rect.y + rect.h <= screen.h + 1e-9
				)
				check("높이 상한", rect.h <= screen.h * Ui.Refinery.PanelMaxHeightScale + 1e-9)
			end
			check(
				"줄이 적으면 높이가 줄어든다",
				module.panelRect(Ui.Refinery, { w = 1280, h = 2000 }, 1).h
					< module.panelRect(Ui.Refinery, { w = 1280, h = 2000 }, 5).h
			)
			local tabs = module.tabRects(Ui.FarmGarage, Ui.ModTab, { x = 100, y = 50, w = 560, h = 600 })
			check(
				"탭 셋: 같은 줄·겹치지 않음·오른쪽으로",
				tabs.Garage.y == tabs.Mods.y
					and tabs.Mods.y == tabs.Refinery.y
					and tabs.Garage.x + tabs.Garage.w <= tabs.Mods.x
					and tabs.Mods.x + tabs.Mods.w <= tabs.Refinery.x
			)
			check(
				"탭 셋: 패널 안·44px 이상",
				tabs.Garage.x >= 100 and tabs.Refinery.x + tabs.Refinery.w <= 660 and tabs.Garage.h >= 44
			)
			local narrow = module.tabRects(Ui.FarmGarage, Ui.ModTab, { x = 0, y = 0, w = 360, h = 600 })
			check(
				"좁은 화면에서도 패널 안",
				narrow.Garage.x >= 0 and narrow.Refinery.x + narrow.Refinery.w <= 360 + 1e-9
			)
		end)
		if not ok then
			table.insert(failures, "오류: " .. string.sub(tostring(err), 1, 100))
		end
		return failures
	end

	t.describe("원본 점검 묶음", function()
		t.test("파싱·문구·자리", function()
			expect(battery(UiState)).toEqual({})
		end)
	end)

	t.describe("정제소 창(windowCompute)", function()
		t.test("묶음 머리글(전차·헬리콥터)과 차량 줄이 서버 순서로 나온다", function()
			local vm = window()
			local kinds = {}
			for _, r in vm.Rows do
				table.insert(kinds, r.Kind .. ":" .. (r.VehicleId or r.Text))
			end
			expect(kinds).toEqual({
				"Header:전차",
				"Vehicle:Eq_Tank_01",
				"Vehicle:Eq_Tank_02",
				"Header:헬리콥터",
				"Vehicle:Eq_Helicopter_03",
			})
			expect(vm.Title).toBe("정제소 B7")
			expect(vm.HpText).toBe("체력 50%")
			expect(vm.Loaded).toBe(true)
		end)

		t.test(
			"모금 중 줄: 진행률·참여 인원·기부 버튼(곁이고 선택 금액이 있을 때)",
			function()
				local rows = window().Rows
				local tank = rows[2]
				expect(tank.StatusText).toBe("모금 3,000 / 12,000P (25%) · 2명 참여")
				expect(tank.Percent).toBe(25)
				expect(tank.Action).toBe("Donate")
				expect(tank.ButtonText).toBe("기부 500P")
				expect(tank.ButtonEnabled).toBe(true)
				local helicopter = rows[5]
				expect(helicopter.StatusText).toBe("해금 14,000P") -- 모금이 시작되지 않은 차량은 목표만
				expect(helicopter.Percent).toBe(0)
			end
		)

		t.test("해금된 줄: 소환 버튼(곁이거나 북마크일 때), 쿨다운 중이면 꺼짐", function()
			local unlockedRow = window().Rows[3]
			expect(unlockedRow.Unlocked).toBe(true)
			expect(unlockedRow.Action).toBe("Summon")
			expect(unlockedRow.StatusText).toBe("해금됨")
			expect(unlockedRow.ButtonText).toBe("소환 25P")
			expect(unlockedRow.ButtonEnabled).toBe(true)
			expect(unlockedRow.Percent).toBe(100)
			-- 멀리 있고 북마크하지 않았으면 소환 못 함
			local far = payload()
			far.Detail.Near = false
			local farRow = window({ Snapshot = UiState.parseSnapshot(ClientCfg, far) }).Rows[3]
			expect(farRow.ButtonEnabled).toBe(false)
			-- 북마크하면 어디서든
			far.Refineries[1].Saved = true
			local savedRow = window({ Snapshot = UiState.parseSnapshot(ClientCfg, far) }).Rows[3]
			expect(savedRow.ButtonEnabled).toBe(true)
			-- 쿨다운
			local cooling = payload({ CooldownEndsAt = 107.2 })
			local coolingRow = window({ Snapshot = UiState.parseSnapshot(ClientCfg, cooling) }).Rows[3]
			expect(coolingRow.ButtonText).toBe("대기 8초")
			expect(coolingRow.ButtonEnabled).toBe(false)
		end)

		t.test("멀면 기부 버튼이 꺼지고, 선택 금액이 없으면 꺼진다", function()
			local far = payload()
			far.Detail.Near = false
			expect(window({ Snapshot = UiState.parseSnapshot(ClientCfg, far) }).Rows[2].ButtonEnabled).toBe(false)
			expect(window({ Step = 0 }).Rows[2].ButtonEnabled).toBe(false)
		end)

		t.test("북마크 버튼: 직접 북마크면 해제(어디서든), 아니면 추가(곁일 때만)", function()
			local vm = window()
			expect({ vm.BookmarkText, vm.BookmarkEnabled, vm.IsSaved }).toEqual({ "북마크", true, false })
			local saved = payload()
			saved.Refineries[1].Saved = true
			saved.Detail.Near = false
			local vmSaved = window({ Snapshot = UiState.parseSnapshot(ClientCfg, saved) })
			expect({ vmSaved.BookmarkText, vmSaved.BookmarkEnabled, vmSaved.IsSaved }).toEqual({
				"북마크 해제",
				true,
				true,
			})
			local farUnsaved = payload()
			farUnsaved.Detail.Near = false
			expect(window({ Snapshot = UiState.parseSnapshot(ClientCfg, farUnsaved) }).BookmarkEnabled).toBe(false)
		end)

		t.test("기부 금액 줄: 설정의 단계마다 하나, 선택한 것만 Selected", function()
			local steps = window().StepRows
			expect(#steps).toBe(#Cfg.Unlock.DonationSteps)
			expect(steps[2].Selected).toBe(true) -- 500
			expect(steps[1].Selected).toBe(false)
			expect(steps[4].Text).toBe("10,000")
		end)

		t.test("스냅샷이 없으면(불러오는 중) 줄이 없고 Loaded 가 거짓이다", function()
			local vm = window({ Snapshot = false })
			expect(vm.Loaded).toBe(false)
			expect(#vm.Rows).toBe(0)
			expect(vm.BookmarkEnabled).toBe(false)
		end)

		t.test("결과 메시지는 ResultClearSeconds 안에서만 보인다(경계 제외)", function()
			local result = { Code = "NotEnoughPoints", Ok = false, At = 100 }
			expect(window({ Result = result }).MessageText).toBe(Strings.Refinery.Results.NotEnoughPoints)
			expect(window({ Result = result }).MessageIsError).toBe(true)
			expect(window({ Result = result, Now = 102.9 }).MessageText).toBe(Strings.Refinery.Results.NotEnoughPoints)
			expect(window({ Result = result, Now = 103 }).MessageText).toBeNil()
			expect(window({ Result = result, Now = 99 }).MessageText).toBeNil()
		end)
	end)

	t.describe("소환 탭(bookmarksCompute)", function()
		t.test(
			"북마크한 정제소마다 구역 줄(직접 북마크만 해제 버튼)과 해금 차량 줄, 비면 안내",
			function()
				local vm = bookmarks()
				expect(vm.Title).toBe("북마크한 정제소")
				local keys = {}
				for _, r in vm.Rows do
					table.insert(keys, r.Key)
				end
				expect(keys).toEqual({ "Section_B7", "Mark_B7_Eq_Tank_02", "Section_B9", "Empty_B9" })
				expect(vm.Rows[1].ButtonVisible).toBe(true)
				expect(vm.Rows[1].Text).toBe("정제소 B7 · 북마크")
				expect(vm.Rows[3].ButtonVisible).toBe(false)
				expect(vm.Rows[3].Text).toBe("정제소 B9 · 마지막 사용")
				expect(vm.Rows[2].ButtonText).toBe("소환 25P")
				expect(vm.Rows[2].ButtonEnabled).toBe(true)
				expect(vm.Rows[2].RefineryId).toBe("B7")
			end
		)

		t.test("북마크가 하나도 없으면 안내 한 줄, 쿨다운 중이면 소환이 꺼진다", function()
			local empty = bookmarks({ Snapshot = UiState.parseSnapshot(ClientCfg, payload()) })
			expect(#empty.Rows).toBe(1)
			expect(empty.Rows[1].Kind).toBe("Empty")
			local cooling = bookmarks({
				Snapshot = UiState.parseSnapshot(
					ClientCfg,
					payload({
						CooldownEndsAt = 105,
						Bookmarks = {
							{
								Id = "B7",
								Saved = true,
								Last = false,
								Unlocked = { { VehicleId = "Eq_Tank_02", SummonFee = 25 } },
							},
						},
					})
				),
			})
			expect(cooling.Rows[2].ButtonEnabled).toBe(false)
			expect(cooling.Rows[2].ButtonText).toBe("대기 5초")
			expect(bookmarks({ Snapshot = false }).Loaded).toBe(false)
		end)
	end)

	t.describe("변이를 잡는다", function()
		for _, case in
			{
				{ "스냅샷 Seq 검사 삭제", "or not isFinite(payload.Seq)", "" },
				{ "acceptSnapshot 이 같은 번호도 받는다", "seq > lastSeq", "seq >= lastSeq" },
				{
					"Removed 알림이 Affected 를 안 본다",
					'if payload.Affected == true then "RemovedAffected"',
					'if false then "RemovedAffected"',
				},
				{
					"탭 셋이 같은 자리에 겹친다",
					"Refinery = { x = startX + 2 * (width + padding), y = y, w = width, h = buttonH },",
					"Refinery = { x = startX, y = y, w = width, h = buttonH },",
				},
			}
		do
			t.test(case[1], function()
				local module = Mutate.load(SOURCE, case[2], case[3])
				expect(#battery(module)).toBeGreaterThan(0)
			end)
		end
	end)
end
