--!nonstrict
-- 10b단계 ModUiState(차고 창 '개조' 탭 상태·문구·배치) 스펙. 계약: docs/stages/stage-10b.md §3.6·§6, 결정 D-276·D-278.
-- 사양: "차량 개조(민간인만 …)", "PC 와 모바일 모두 지원". 서버 값은 표시용이다(설치 판정·소모는 서버).
-- 표시 문구는 실제 Config.Strings 를 쓰되 기대값은 같은 문구 표로 만든다. 배치 규칙은 고정 Ui 표로 시험한다.
return function(t)
	local expect = t.expect
	local ModUiState = t.load("shared/Logic/ModUiState")
	local Registry = t.load("shared/Data/Mods")
	local Strings = t.load("shared/Config/Strings")
	local ModConfig = t.load("shared/Config/Mod")
	local Ui = t.load("shared/Config/Ui")

	local function overlay(base, extra)
		for key, value in extra or {} do
			base[key] = if value == "<nil>" then nil else value
		end
		return base
	end
	local function near(rect, x, y, w, h)
		return math.abs(rect.x - x) < 1e-6
			and math.abs(rect.y - y) < 1e-6
			and math.abs(rect.w - w) < 1e-6
			and math.abs(rect.h - h) < 1e-6
	end

	local VEHICLE = { IsModel = true } -- 차량 Model 대용(불투명 값)
	local function isInstance(value)
		return type(value) == "table" and value.IsModel == true
	end
	local CLIENT = { MaxIdLength = 16 }

	t.describe("parseSnapshot·acceptSnapshot", function()
		local function payload(extra)
			return overlay({
				Seq = 4,
				Target = VEHICLE,
				TargetVehicleId = "Civ_Vehicle_1",
				Installed = { Mod_Health = true },
				CooldownEndsAt = 12.5,
				OwnedWeapons = { Wpn_Smg_T1 = true },
			}, extra)
		end
		local function parse(extra)
			return ModUiState.parseSnapshot(CLIENT, Registry, payload(extra), isInstance)
		end
		t.test("정상 페이로드는 새 표로 복사된다", function()
			local source = payload()
			local snapshot = ModUiState.parseSnapshot(CLIENT, Registry, source, isInstance)
			expect(snapshot).toEqual(payload())
			expect(snapshot.Installed).never.toBe(source.Installed)
			expect(snapshot.OwnedWeapons).never.toBe(source.OwnedWeapons)
			expect(snapshot.Target).toBe(VEHICLE)
		end)
		t.test("대상이 없으면 Target·TargetVehicleId 모두 nil(남은 ID 는 버린다)", function()
			local snapshot = parse({ Target = "<nil>", TargetVehicleId = "Civ_Vehicle_1" })
			expect(snapshot.Target).toBeNil()
			expect(snapshot.TargetVehicleId).toBeNil()
			expect(parse({ Target = "<nil>", TargetVehicleId = "<nil>" })).never.toBeNil()
		end)
		t.test("어긋나면 nil: 표 아님·Seq/CooldownEndsAt 비유한·음수", function()
			for _, bad in
				{
					{ Seq = "1" },
					{ Seq = 0 / 0 },
					{ Seq = "<nil>" },
					{ CooldownEndsAt = -1 },
					{ CooldownEndsAt = math.huge },
					{ CooldownEndsAt = "<nil>" },
				}
			do
				expect(parse(bad)).toBeNil()
			end
			expect(ModUiState.parseSnapshot(CLIENT, Registry, 5, isInstance)).toBeNil()
			expect(ModUiState.parseSnapshot(CLIENT, Registry, nil, isInstance)).toBeNil()
		end)
		t.test(
			"어긋나면 nil: Installed·OwnedWeapons 의 모양·키·값, Target 이 Instance 가 아니거나 ID 가 없음/너무 김",
			function()
				for _, bad in
					{
						{ Installed = "<nil>" },
						{ Installed = { Nope = true } },
						{ Installed = { Mod_Health = false } },
						{ Installed = { Mod_Health = 1 } },
						{ OwnedWeapons = "<nil>" },
						{ OwnedWeapons = { Wpn_Smg_T1 = false } },
						{ OwnedWeapons = { [""] = true } },
						{ OwnedWeapons = { ["01234567890123456"] = true } },
						{ Target = {} },
						{ Target = "model" },
						{ TargetVehicleId = "<nil>" },
						{ TargetVehicleId = "" },
						{ TargetVehicleId = 5 },
						{ TargetVehicleId = "01234567890123456" },
					}
				do
					expect(parse(bad)).toBeNil()
				end
				expect(parse({ TargetVehicleId = "0123456789012345" })).never.toBeNil() -- 길이 16 = 상한
			end
		)
		t.test("acceptSnapshot: 처음이거나 더 새 Seq 만, 비유한은 무시", function()
			expect(ModUiState.acceptSnapshot(nil, 1)).toBe(true)
			expect(ModUiState.acceptSnapshot(1, 2)).toBe(true)
			expect(ModUiState.acceptSnapshot(2, 2)).toBe(false)
			expect(ModUiState.acceptSnapshot(3, 2)).toBe(false)
			expect(ModUiState.acceptSnapshot(nil, 0 / 0)).toBe(false)
			expect(ModUiState.acceptSnapshot(nil, "1")).toBe(false)
		end)
	end)

	t.describe("resultMessage", function()
		t.test(
			"Ok 는 성공 문구(오류 아님), 코드 문구는 오류, 모르는 코드는 Error 문구",
			function()
				local text, isError = ModUiState.resultMessage(Strings, "Ok")
				expect({ text, isError }).toEqual({ Strings.Mod.OkMessage, false })
				text, isError = ModUiState.resultMessage(Strings, "Seated")
				expect({ text, isError }).toEqual({ Strings.Mod.Results.Seated, true })
				text, isError = ModUiState.resultMessage(Strings, "???")
				expect({ text, isError }).toEqual({ Strings.Mod.Results.Error, true })
				text, isError = ModUiState.resultMessage(Strings, nil)
				expect({ text, isError }).toEqual({ Strings.Mod.Results.Error, true })
				expect(pcall(ModUiState.resultMessage, {}, "Ok")).toBe(false) -- 문구 표 누락은 설정 오류
			end
		)
	end)

	t.describe("tabCompute", function()
		local WEAPONS = { "Wpn_Pistol_T1", "Wpn_Smg_T1", "Wpn_Shotgun_T1", "Wpn_Rifle_T1" }
		local function snapshot(extra)
			return overlay({
				Seq = 1,
				Target = VEHICLE,
				TargetVehicleId = "Civ_Vehicle_1",
				Installed = {},
				CooldownEndsAt = 0,
				OwnedWeapons = {},
			}, extra)
		end
		local function tabInput(extra)
			return overlay({
				Snapshot = snapshot(),
				Registry = Registry,
				Cfg = ModConfig,
				Strings = Strings,
				FarmMods = {},
				Unlocked = {
					Mod_Health = true,
					Mod_Speed = true,
					Mod_WeaponMount = true,
					Mod_Reflector = true,
					Mod_Camo = true,
				},
				Now = 10,
				Result = nil,
				ResultClearSeconds = 3,
				SelectedOption = nil,
				WeaponItemOrder = WEAPONS,
			}, extra)
		end
		local function tab(extra)
			return ModUiState.tabCompute(tabInput(extra))
		end
		local function rowOf(view, modId)
			for _, row in view.Rows do
				if row.ModId == modId then
					return row
				end
			end
			error("줄이 없다: " .. modId)
		end

		t.test("줄은 registry.List 순서이고 이름·설명은 Strings.Items 에서 온다", function()
			local view = tab()
			expect(#view.Rows).toBe(#Registry.List)
			for index, modId in Registry.List do
				local row = view.Rows[index]
				expect(row.ModId).toBe(modId)
				expect(row.Name).toBe(Strings.Items[modId].Name)
				expect(row.Desc).toBe(Strings.Items[modId].Desc)
				expect(row.NeedsOption).toBe(modId == "Mod_WeaponMount")
			end
			expect(view.HintText).toBe(Strings.Mod.Hint)
		end)

		t.test(
			"대상 줄: 대상이 있으면 차량 이름(없는 이름은 ID), 스냅샷이 없거나 대상이 없으면 안내 문구",
			function()
				expect(tab().TargetText).toBe(string.format(Strings.Mod.Target, Strings.Items.Civ_Vehicle_1.Name))
				expect(tab({ Snapshot = snapshot({ TargetVehicleId = "Zzz" }) }).TargetText).toBe(
					string.format(Strings.Mod.Target, "Zzz")
				)
				expect(tab({ Snapshot = snapshot({ Target = "<nil>", TargetVehicleId = "<nil>" }) }).TargetText).toBe(
					Strings.Mod.NoTarget
				)
				expect(tab({ Snapshot = "<nil>" }).TargetText).toBe(Strings.Mod.NoTarget)
			end
		)

		t.test(
			"출처 문구: 해금 우선(둘 다 있어도), 파밍만 있으면 개수, 둘 다 없으면 없음",
			function()
				local view = tab({ Unlocked = { Mod_Health = true }, FarmMods = { Mod_Health = 2, Mod_Speed = 3 } })
				expect(rowOf(view, "Mod_Health").SourceText).toBe(Strings.Mod.SourceUnlocked)
				expect(rowOf(view, "Mod_Speed").SourceText).toBe(string.format(Strings.Mod.SourceFarmed, 3))
				expect(rowOf(view, "Mod_Camo").SourceText).toBe(Strings.Mod.SourceNone)
				-- 해금 표·파밍 표가 nil 이면 모두 미해금·0 개
				expect(rowOf(tab({ Unlocked = "<nil>", FarmMods = "<nil>" }), "Mod_Health").SourceText).toBe(
					Strings.Mod.SourceNone
				)
			end
		)

		t.test("상태 순서: Installed → Unknown → NoTarget → NoPart → Cooldown → Ready", function()
			local input = tabInput({
				Snapshot = snapshot({
					Installed = { Mod_Health = true },
					Target = "<nil>",
					TargetVehicleId = "<nil>",
					CooldownEndsAt = 30,
				}),
				Unlocked = {},
			})
			local steps = {
				{
					"Installed",
					{ Snapshot = snapshot({ Target = "<nil>", TargetVehicleId = "<nil>", CooldownEndsAt = 30 }) },
				},
				{ "NoTarget", { Snapshot = snapshot({ CooldownEndsAt = 30 }) } },
				{ "NoPart", { Unlocked = { Mod_Health = true } } },
				{ "Cooldown", { Snapshot = snapshot() } },
				{ "Ready", {} },
			}
			for _, step in steps do
				expect(rowOf(ModUiState.tabCompute(input), "Mod_Health").Status).toBe(step[1])
				overlay(input, step[2])
			end
			-- 스냅샷이 없으면 Unknown(설치됨 표시도 못 한다)
			expect(rowOf(tab({ Snapshot = "<nil>" }), "Mod_Health").Status).toBe("Unknown")
		end)

		t.test("상태 문구: Cooldown 은 남은 초를 올림해서 넣고, 나머지는 해당 문구", function()
			local view = tab({
				Snapshot = snapshot({ Installed = { Mod_Camo = true }, CooldownEndsAt = 12.3 }),
				Unlocked = { Mod_Health = true },
				FarmMods = {},
			})
			expect(rowOf(view, "Mod_Health").StatusText).toBe(string.format(Strings.Mod.StatusCooldown, 3))
			expect(rowOf(view, "Mod_Camo").StatusText).toBe(Strings.Mod.StatusInstalled)
			expect(rowOf(view, "Mod_Camo").Installed).toBe(true)
			expect(rowOf(view, "Mod_Speed").StatusText).toBe(Strings.Mod.StatusNoPart)
			expect(rowOf(tab(), "Mod_Health").StatusText).toBe(Strings.Mod.StatusReady)
			expect(rowOf(tab({ Snapshot = "<nil>" }), "Mod_Health").StatusText).toBe(Strings.Mod.StatusUnknown)
			expect(
				rowOf(tab({ Snapshot = snapshot({ Target = "<nil>", TargetVehicleId = "<nil>" }) }), "Mod_Health").StatusText
			).toBe(Strings.Mod.StatusNoTarget)
		end)

		t.test(
			"Cooldown 경계: 남은 시간이 0(CooldownEndsAt == Now)이면 Ready, 조금이라도 남으면 Cooldown",
			function()
				expect(rowOf(tab({ Snapshot = snapshot({ CooldownEndsAt = 10 }) }), "Mod_Health").Status).toBe("Ready")
				expect(rowOf(tab({ Snapshot = snapshot({ CooldownEndsAt = 10.01 }) }), "Mod_Health").Status).toBe(
					"Cooldown"
				)
				expect(rowOf(tab({ Snapshot = snapshot({ CooldownEndsAt = 10.01 }) }), "Mod_Health").StatusText).toBe(
					string.format(Strings.Mod.StatusCooldown, 1)
				)
			end
		)

		t.test("CanInstall: Ready 일 때만 가능, 파밍 부품만 있어도 가능", function()
			expect(rowOf(tab(), "Mod_Health").CanInstall).toBe(true)
			expect(rowOf(tab({ Unlocked = {}, FarmMods = { Mod_Health = 1 } }), "Mod_Health").CanInstall).toBe(true)
			expect(rowOf(tab({ Unlocked = {}, FarmMods = { Mod_Health = 0 } }), "Mod_Health").CanInstall).toBe(false)
			expect(rowOf(tab({ Snapshot = snapshot({ CooldownEndsAt = 99 }) }), "Mod_Health").CanInstall).toBe(false)
			expect(rowOf(tab({ Snapshot = "<nil>" }), "Mod_Health").CanInstall).toBe(false)
		end)

		t.test(
			"무기 거치 CanInstall: 선택한 무기가 보유 중이고 허용 표에 있어야 한다",
			function()
				local owned = snapshot({ OwnedWeapons = { Wpn_Smg_T1 = true, Wpn_Pistol_T1 = true } })
				expect(rowOf(tab({ Snapshot = owned }), "Mod_WeaponMount").CanInstall).toBe(false) -- 선택 없음
				expect(rowOf(tab({ Snapshot = owned, SelectedOption = "Wpn_Smg_T1" }), "Mod_WeaponMount").CanInstall).toBe(
					true
				)
				expect(rowOf(tab({ Snapshot = owned, SelectedOption = "Wpn_Rifle_T1" }), "Mod_WeaponMount").CanInstall).toBe(
					false
				) -- 미보유
				local unlisted = snapshot({ OwnedWeapons = { Wpn_Smg_T1 = true } })
				local narrowCfg = { WeaponMount = { Allowed = { Wpn_Pistol_T1 = "x" } } }
				expect(
					rowOf(
						tab({ Snapshot = unlisted, SelectedOption = "Wpn_Smg_T1", Cfg = narrowCfg }),
						"Mod_WeaponMount"
					).CanInstall
				).toBe(false)
				expect(rowOf(tab({ Snapshot = owned, SelectedOption = "Wpn_Smg_T1" }), "Mod_Health").CanInstall).toBe(
					true
				) -- 다른 줄은 옵션과 무관
			end
		)

		t.test("무기 선택 줄은 무기 거치 줄이 Ready 또는 Cooldown 일 때만 보인다", function()
			local owned = snapshot({ OwnedWeapons = { Wpn_Smg_T1 = true } })
			for _, case in
				{
					{ tabInput({ Snapshot = owned }), true },
					{
						tabInput({ Snapshot = snapshot({ OwnedWeapons = { Wpn_Smg_T1 = true }, CooldownEndsAt = 99 }) }),
						true,
					},
					{ tabInput({ Snapshot = snapshot({ Installed = { Mod_WeaponMount = true } }) }), false },
					{ tabInput({ Snapshot = snapshot({ Target = "<nil>", TargetVehicleId = "<nil>" }) }), false },
					{ tabInput({ Snapshot = owned, Unlocked = {} }), false }, -- 부품 없음(NoPart)
					{ tabInput({ Snapshot = "<nil>" }), false },
				}
			do
				local view = ModUiState.tabCompute(case[1])
				expect(view.OptionVisible).toBe(case[2])
				expect(#view.OptionRows).toBe(if case[2] then #WEAPONS else 0)
			end
		end)

		t.test(
			"무기 선택 줄: WeaponItemOrder 순서, 이름·보유·선택 표시, 미보유는 보유 필요 문구",
			function()
				local view = tab({
					Snapshot = snapshot({ OwnedWeapons = { Wpn_Smg_T1 = true } }),
					SelectedOption = "Wpn_Smg_T1",
				})
				expect(#view.OptionRows).toBe(4)
				for index, itemId in WEAPONS do
					local row = view.OptionRows[index]
					expect(row.ItemId).toBe(itemId)
					expect(row.Name).toBe(Strings.Items[itemId].Name)
					expect(row.Owned).toBe(itemId == "Wpn_Smg_T1")
					expect(row.Selected).toBe(itemId == "Wpn_Smg_T1")
					expect(row.StatusText).toBe(if row.Owned then "" else Strings.Mod.OptionNotOwned)
				end
			end
		)

		t.test(
			"결과 메시지: 성공/오류 문구, ResultClearSeconds 동안만(경계: 정확히 지나면 사라짐, 미래 시각은 안 보임)",
			function()
				local function message(now, code)
					local view = tab({ Now = now, Result = { Code = code, Ok = code == "Ok", At = 10 } })
					return view.MessageText, view.MessageIsError
				end
				expect({ message(11, "Ok") }).toEqual({ Strings.Mod.OkMessage, false })
				expect({ message(11, "Already") }).toEqual({ Strings.Mod.Results.Already, true })
				expect({ message(11, "???") }).toEqual({ Strings.Mod.Results.Error, true })
				expect(message(12.99, "Ok")).toBe(Strings.Mod.OkMessage)
				expect(message(13, "Ok")).toBeNil()
				expect(message(9.9, "Ok")).toBeNil()
				local none = tab()
				expect(none.MessageText).toBeNil()
				expect(none.MessageIsError).toBe(false)
			end
		)

		t.test("입력 표는 바뀌지 않는다", function()
			local input = tabInput({ Snapshot = snapshot({ OwnedWeapons = { Wpn_Smg_T1 = true } }) })
			ModUiState.tabCompute(input)
			expect(input.Snapshot.OwnedWeapons).toEqual({ Wpn_Smg_T1 = true })
			expect(input.WeaponItemOrder).toBe(WEAPONS)
			expect(#WEAPONS).toBe(4)
		end)
	end)

	t.describe("panelRect·tabRects (PC·모바일 배치)", function()
		local GARAGE = {
			Padding = 14,
			TitleHeight = 56,
			MessageHeight = 36,
			HeaderHeight = 36,
			CloseButtonSize = { 140, 64 },
			PanelWidth = 560,
			PanelMaxHeightScale = 0.88,
		}
		local UI = {
			TabHeight = 48,
			TabButtonSize = { 140, 44 },
			TargetHeight = 36,
			RowHeight = 96,
			OptionRowHeight = 44,
			RowGap = 10,
		}
		local TALL = { w = 1280, h = 1400 } -- 높이 제한에 걸리지 않는 화면

		t.test(
			"높이 = 2×패딩 + 제목 + 탭 + 메시지 + 대상 + 개조 줄들 + 닫기 + 간격 5곳(항목 6개)",
			function()
				local rect = ModUiState.panelRect(GARAGE, UI, TALL, 5, 0)
				expect(near(rect, 360, 271, 560, 858)).toBe(true) -- 28+56+48+36+36+(5×96+4×10)+64+70
				expect(ModUiState.panelRect(GARAGE, UI, TALL, 1, 0).h).toBe(28 + 56 + 48 + 36 + 36 + 96 + 64 + 70)
				expect(ModUiState.panelRect(GARAGE, UI, TALL, 0, 0).h).toBe(28 + 56 + 48 + 36 + 36 + 64 + 70)
			end
		)

		t.test(
			"무기 선택 줄이 있으면 구역 제목 + 줄들 + 간격 한 곳(항목 7개)이 더해진다",
			function()
				local without = ModUiState.panelRect(GARAGE, UI, TALL, 5, 0).h
				local withFour = ModUiState.panelRect(GARAGE, UI, TALL, 5, 4).h
				expect(withFour - without).toBe(36 + (4 * 44 + 3 * 10) + 14)
				expect(ModUiState.panelRect(GARAGE, UI, TALL, 5, 1).h - without).toBe(36 + 44 + 14)
				expect(near(ModUiState.panelRect(GARAGE, UI, TALL, 5, 4), 360, 143, 560, 1114)).toBe(true)
			end
		)

		t.test(
			"너비는 화면 - 2×패딩, 높이는 화면 높이 × 최대 비율로 제한(안쪽이 스크롤)",
			function()
				local narrow = ModUiState.panelRect(GARAGE, UI, { w = 360, h = 1400 }, 5, 0)
				expect(narrow.w).toBe(332)
				expect(narrow.x).toBe(14)
				local short = ModUiState.panelRect(GARAGE, UI, { w = 844, h = 390 }, 5, 4)
				expect(short.h).toBeNear(390 * 0.88, 1e-9)
				expect(short.y).toBeNear((390 - 390 * 0.88) / 2, 1e-9)
				expect(ModUiState.panelRect(GARAGE, UI, { w = 20, h = 20 }, 5, 0).w).toBe(0)
			end
		)

		t.test("줄 수가 음수·비유한이면 0 줄로 본다(소수는 내림)", function()
			local zero = ModUiState.panelRect(GARAGE, UI, TALL, 0, 0).h
			for _, count in { -3, 0 / 0, math.huge, "5" } do
				expect(ModUiState.panelRect(GARAGE, UI, TALL, count, 0).h).toBe(zero)
			end
			expect(ModUiState.panelRect(GARAGE, UI, TALL, 2.9, -1).h).toBe(
				ModUiState.panelRect(GARAGE, UI, TALL, 2, 0).h
			)
		end)

		t.test(
			"tabRects: 제목 줄 아래, 두 버튼을 가운데 모아 간격 패딩, 탭 줄 높이 안에서 세로 가운데",
			function()
				local panel = { x = 360, y = 100, w = 560, h = 800 }
				local rects = ModUiState.tabRects(GARAGE, UI, panel)
				expect(near(rects.Garage, 493, 186, 140, 44)).toBe(true) -- 100 + 14 + 56 + 14 + (48 - 44) / 2
				expect(near(rects.Mods, 647, 186, 140, 44)).toBe(true)
				expect(rects.Garage.x + rects.Garage.w + 14).toBe(rects.Mods.x)
			end
		)

		t.test(
			"tabRects: 패널 안쪽이 좁으면 버튼 너비를 줄이고 높이는 유지(안쪽 여백을 넘지 않는다)",
			function()
				local panel = { x = 40, y = 0, w = 200, h = 400 }
				local rects = ModUiState.tabRects(GARAGE, UI, panel)
				expect(near(rects.Garage, 54, 86, 79, 44)).toBe(true) -- (172 - 14) / 2 = 79
				expect(near(rects.Mods, 147, 86, 79, 44)).toBe(true)
				expect(rects.Mods.x + rects.Mods.w).toBeNear(panel.x + panel.w - 14, 1e-9)
			end
		)

		t.test(
			"실제 Ui: 대표 화면에서 창이 화면 안에 들어오고 탭 버튼이 창 안에 있다",
			function()
				for _, screen in
					{ { w = 1280, h = 720 }, { w = 360, h = 640 }, { w = 667, h = 375 }, { w = 844, h = 390 } }
				do
					local panel = ModUiState.panelRect(Ui.FarmGarage, Ui.ModTab, screen, #Registry.List, 4)
					expect(
						panel.x >= 0
							and panel.x + panel.w <= screen.w
							and panel.y >= 0
							and panel.y + panel.h <= screen.h
					).toBe(true)
					local rects = ModUiState.tabRects(Ui.FarmGarage, Ui.ModTab, panel)
					for _, rect in rects do
						expect(rect.x >= panel.x and rect.x + rect.w <= panel.x + panel.w).toBe(true)
						expect(rect.h >= 44).toBe(true)
					end
					expect(rects.Garage.x + rects.Garage.w <= rects.Mods.x).toBe(true)
				end
			end
		)
	end)
end
