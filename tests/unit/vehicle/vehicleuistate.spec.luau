--!nonstrict
-- 6a단계 vehicle-logic: Logic/VehicleUiState(소환 창 줄 상태·결과 메시지·낡은 스냅샷 버리기·운전 HUD·전투 HUD 숨김·열기 버튼/창/HUD 배치). 계약: docs/stages/stage-6a.md §3.5·§9.2.
return function(t)
	local expect = t.expect
	local State = t.load("shared/Logic/VehicleUiState")
	local MonsterSelectState = t.load("shared/Logic/MonsterSelectState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local CombatUiState = t.load("shared/Logic/CombatUiState")
	local Registry = t.load("shared/Data/Vehicles")
	local Factions = t.load("shared/Data/Factions")
	local Config = t.load("shared/Config/Vehicle")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Hud = t.load("shared/Config/Hud")
	local TableUtil = t.load("shared/Util/TableUtil")

	local V = Strings.Vehicle
	-- 7a: 함선 소환이 켜졌으므로 'Disabled'(소환이 꺼진 종류) 경로는 종류 스위치를 끈 설정 사본으로 확인한다
	local ShipsOffConfig = TableUtil.deepCopy(Config)
	ShipsOffConfig.Summon.EnabledClasses.Ship = false
	local SUMMON_UI, HUD_UI = Ui.VehicleSummon, Ui.VehicleHud

	----------------------------------------------------------------------
	-- 소환 창
	----------------------------------------------------------------------
	local function summonInput(extra)
		local data = {
			Faction = "Military",
			MilitaryFaction = "Military",
			Phase = "Alive",
			AlivePhase = "Alive",
			Registry = Registry,
			Cfg = Config,
			Strings = Strings,
			Unlocked = { Mil_Tank_T1 = true, Mil_MissileLauncher_T1 = true, Mil_Fighter_T1 = true },
			Snapshot = { Seq = 1, Pads = { Ground = "Ready", Air = "Ready", Ship = "Ready" }, CooldownEndsAt = 0 },
			Now = 100,
			Result = nil,
		}
		for key, value in extra or {} do
			data[key] = if value == "<nil>" then nil else value
		end
		return data
	end
	local function rowOf(vm, vehicleId)
		for _, row in vm.Rows do
			if row.VehicleId == vehicleId then
				return row
			end
		end
		error("줄이 없다: " .. vehicleId)
	end

	t.describe("열기 버튼: 군대 진영이 살아 있을 때만", function()
		t.test("Military ∧ Alive 이면 보이고 그 밖은 숨김(줄도 비어 있다)", function()
			expect(State.summonCompute(summonInput()).ButtonVisible).toBe(true)
			expect(State.summonCompute(summonInput()).ButtonText).toBe(V.OpenButton)
			local hidden = {
				{ Faction = "Monster" },
				{ Faction = "Civilian" },
				{ Faction = "<nil>" },
				{ Phase = "Dead" },
				{ Phase = "Spawning" },
				{ Phase = "<nil>" },
			}
			for _, extra in hidden do
				local vm = State.summonCompute(summonInput(extra))
				expect(vm.ButtonVisible).toBe(false)
				expect(#vm.Rows).toBe(0)
			end
		end)
	end)

	t.describe("차량 줄", function()
		t.test("군대 차량이 레지스트리 순서로 나오고 이름·설명은 Strings.Items", function()
			local vm = State.summonCompute(summonInput())
			local ids = {}
			for _, row in vm.Rows do
				table.insert(ids, row.VehicleId)
			end
			expect(ids).toEqual({
				"Mil_Tank_T1",
				"Mil_Fighter_T1",
				"Mil_Heli_T1",
				"Mil_MissileLauncher_T1",
				"Mil_Destroyer_T1",
				"Mil_Battleship_T1",
				"Mil_Carrier_T1",
				"Mil_Apc_T1",
				"Mil_Artillery_T1",
				"Mil_RadarTruck_T1",
				"Mil_PatrolPlane_T1",
				"Mil_Bomber_T1",
			})
			expect(vm.Rows[1].Name).toBe(Strings.Items.Mil_Tank_T1.Name)
			expect(vm.Rows[1].Desc).toBe(Strings.Items.Mil_Tank_T1.Desc)
			expect(vm.HintText).toBe(V.Hint)
		end)

		t.test("Items 에 없는 차량은 ID 가 이름, 설명은 빈 문자열", function()
			local custom = TableUtil.deepCopy(Strings)
			custom.Items.Mil_Tank_T1 = nil
			local row = rowOf(State.summonCompute(summonInput({ Strings = custom })), "Mil_Tank_T1")
			expect(row.Name).toBe("Mil_Tank_T1")
			expect(row.Desc).toBe("")
		end)

		t.test("Ready: 해금·패드 자유·쿨다운 없음 → 소환 버튼 활성", function()
			local row = rowOf(State.summonCompute(summonInput()), "Mil_Tank_T1")
			expect(row.Status).toBe("Ready")
			expect(row.StatusText).toBe(V.StatusReady)
			expect(row.CanSummon).toBe(true)
		end)

		t.test(
			"Disabled: 소환이 꺼진 종류(함선 스위치를 끈 설정)는 해금·패드와 무관하게 비활성",
			function()
				for _, id in { "Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Carrier_T1" } do
					local row = rowOf(State.summonCompute(summonInput({ Cfg = ShipsOffConfig })), id)
					expect(row.Status).toBe("Disabled")
					expect(row.StatusText).toBe(V.StatusDisabled)
					expect(row.CanSummon).toBe(false)
				end
			end
		)

		t.test("Locked: 해금 표에 true 가 없으면(표가 nil 이어도) 잠김", function()
			local locked = rowOf(State.summonCompute(summonInput({ Unlocked = {} })), "Mil_Tank_T1")
			expect(locked.Status).toBe("Locked")
			expect(locked.StatusText).toBe(V.StatusLocked)
			expect(locked.CanSummon).toBe(false)
			expect(rowOf(State.summonCompute(summonInput({ Unlocked = "<nil>" })), "Mil_Tank_T1").Status).toBe("Locked")
			expect(
				rowOf(State.summonCompute(summonInput({ Unlocked = { Mil_Tank_T1 = false } })), "Mil_Tank_T1").Status
			).toBe("Locked")
		end)

		t.test(
			"Cooldown: 남은 시간을 올림한 초로 표시, 끝나는 순간(== Now)에는 풀린다",
			function()
				local function cooldownRow(endsAt)
					local snapshot = { Seq = 1, Pads = { Ground = "Ready" }, CooldownEndsAt = endsAt }
					return rowOf(State.summonCompute(summonInput({ Snapshot = snapshot, Now = 100 })), "Mil_Tank_T1")
				end
				local row = cooldownRow(102.1)
				expect(row.Status).toBe("Cooldown")
				expect(row.StatusText).toBe(string.format(V.StatusCooldown, 3))
				expect(row.CanSummon).toBe(false)
				expect(cooldownRow(100.001).StatusText).toBe(string.format(V.StatusCooldown, 1))
				expect(cooldownRow(110).StatusText).toBe(string.format(V.StatusCooldown, 10))
				expect(cooldownRow(100).Status).toBe("Ready")
				expect(cooldownRow(0).Status).toBe("Ready")
			end
		)

		t.test("패드 상태: NoPad·Busy 는 패드 종류 이름이 문구에 들어가고 비활성", function()
			local function padRow(status)
				local snapshot = { Seq = 1, Pads = { Ground = status }, CooldownEndsAt = 0 }
				return rowOf(State.summonCompute(summonInput({ Snapshot = snapshot })), "Mil_Tank_T1")
			end
			local noPad, busy = padRow("NoPad"), padRow("Busy")
			expect(noPad.Status).toBe("NoPad")
			expect(noPad.StatusText).toBe(string.format(V.StatusNoPad, V.PadKinds.Ground))
			expect(noPad.CanSummon).toBe(false)
			expect(busy.Status).toBe("Busy")
			expect(busy.StatusText).toBe(string.format(V.StatusBusy, V.PadKinds.Ground))
			expect(busy.CanSummon).toBe(false)
		end)

		t.test(
			"Unknown: 스냅샷이 없거나 그 종류 패드 값이 없거나 모르는 값이면 확인 중(비활성)",
			function()
				local missing = { Seq = 1, Pads = { Air = "Ready" }, CooldownEndsAt = 0 }
				local weird = { Seq = 1, Pads = { Ground = "Maybe" }, CooldownEndsAt = 0 }
				for _, snapshot in { "<nil>", missing, weird } do
					local row = rowOf(State.summonCompute(summonInput({ Snapshot = snapshot })), "Mil_Tank_T1")
					expect(row.Status).toBe("Unknown")
					expect(row.StatusText).toBe(V.StatusUnknown)
					expect(row.CanSummon).toBe(false)
				end
			end
		)

		t.test(
			"상태 결정 순서: Disabled → Locked → Cooldown → 패드(서버 checkSummon 순서와 같다)",
			function()
				local busyCooldown = { Seq = 1, Pads = { Ground = "Busy", Air = "Busy" }, CooldownEndsAt = 130 }
				local data = summonInput({ Cfg = ShipsOffConfig, Unlocked = {}, Snapshot = busyCooldown })
				expect(rowOf(State.summonCompute(data), "Mil_Destroyer_T1").Status).toBe("Disabled") -- 함선: 꺼짐이 잠김보다 먼저
				expect(rowOf(State.summonCompute(data), "Mil_Tank_T1").Status).toBe("Locked") -- 잠김이 쿨다운보다 먼저
				data.Unlocked = { Mil_Tank_T1 = true }
				expect(rowOf(State.summonCompute(data), "Mil_Tank_T1").Status).toBe("Cooldown") -- 쿨다운이 패드(Busy)보다 먼저
				data.Snapshot.CooldownEndsAt = 0
				expect(rowOf(State.summonCompute(data), "Mil_Tank_T1").Status).toBe("Busy")
			end
		)

		t.test("현재 소환한 차량: IsCurrent 와 안내 문구(이름은 Strings.Items)", function()
			local snapshot =
				{ Seq = 2, Pads = { Ground = "Ready" }, CooldownEndsAt = 0, CurrentVehicleId = "Mil_Tank_T1" }
			local vm = State.summonCompute(summonInput({ Snapshot = snapshot }))
			expect(rowOf(vm, "Mil_Tank_T1").IsCurrent).toBe(true)
			expect(rowOf(vm, "Mil_MissileLauncher_T1").IsCurrent).toBe(false)
			expect(vm.CurrentText).toBe(string.format(V.Current, Strings.Items.Mil_Tank_T1.Name))
			expect(State.summonCompute(summonInput()).CurrentText).toBeNil()
			snapshot.CurrentVehicleId = "Ghost"
			expect(State.summonCompute(summonInput({ Snapshot = snapshot })).CurrentText).toBe(
				string.format(V.Current, "Ghost")
			)
		end)
	end)

	t.describe("결과 메시지", function()
		local function message(code, at, now)
			return State.summonCompute(summonInput({ Result = { Code = code, At = at }, Now = now or 100 }))
		end
		t.test("ResultClearSeconds 안이면 Results[Code] 를 보이고 Ok 가 아니면 오류 표시", function()
			local ok = message("Ok", 99)
			expect(ok.MessageText).toBe(V.Results.Ok)
			expect(ok.MessageIsError).toBe(false)
			for code, text in V.Results do
				if code ~= "Ok" and code ~= "Error" then
					local vm = message(code, 99)
					expect(vm.MessageText).toBe(text)
					expect(vm.MessageIsError).toBe(true)
				end
			end
		end)
		t.test("만료 경계: Now - At < ResultClearSeconds 일 때만(같으면 사라진다)", function()
			local clear = Config.Client.ResultClearSeconds
			expect(message("Cooldown", 100 - clear + 0.001).MessageText).toBe(V.Results.Cooldown)
			expect(message("Cooldown", 100 - clear).MessageText).toBeNil()
			expect(message("Cooldown", 0).MessageText).toBeNil()
		end)
		t.test(
			"모르는 코드는 Results.Error 문구(오류 표시), 결과가 없거나 시각이 비정상이면 메시지 없음",
			function()
				local unknown = message("Weird", 99)
				expect(unknown.MessageText).toBe(V.Results.Error)
				expect(unknown.MessageIsError).toBe(true)
				local none = State.summonCompute(summonInput())
				expect(none.MessageText).toBeNil()
				expect(none.MessageIsError).toBe(false)
				expect(message("Ok", 0 / 0).MessageText).toBeNil()
				expect(State.summonCompute(summonInput({ Result = { Code = 5, At = 99 } })).MessageText).toBeNil()
			end
		)
	end)

	t.test("summonCompute: 입력을 바꾸지 않고 결정적, Strings 키가 없으면 설정 오류", function()
		local data = summonInput({ Result = { Code = "Ok", At = 99 } })
		local snapshot = TableUtil.deepCopy(data)
		local first = State.summonCompute(data)
		expect(data).toEqual(snapshot)
		expect(State.summonCompute(data)).toEqual(first)
		local broken = TableUtil.deepCopy(Strings)
		broken.Vehicle.StatusReady = nil
		expect(function()
			State.summonCompute(summonInput({ Strings = broken }))
		end).toThrow("StatusReady")
		local noResults = TableUtil.deepCopy(Strings)
		noResults.Vehicle.Results.Error = nil
		expect(function()
			State.summonCompute(summonInput({ Strings = noResults }))
		end).toThrow("Results.Error")
	end)

	t.describe("낡은 스냅샷 버리기 acceptSnapshot", function()
		t.test(
			"Seq 가 이전보다 클 때만 채택(같으면 버림), 처음(nil)은 정수이기만 하면 채택",
			function()
				expect(State.acceptSnapshot(nil, 1)).toBe(true)
				expect(State.acceptSnapshot(nil, 0)).toBe(true)
				expect(State.acceptSnapshot(4, 5)).toBe(true)
				expect(State.acceptSnapshot(5, 5)).toBe(false)
				expect(State.acceptSnapshot(5, 4)).toBe(false)
			end
		)
		t.test("정수가 아니거나 유한하지 않거나 숫자가 아니면 버린다", function()
			for _, bad in { 5.5, 0 / 0, math.huge, -math.huge, "7", true, {} } do
				expect(State.acceptSnapshot(1, bad)).toBe(false)
				expect(State.acceptSnapshot(nil, bad)).toBe(false)
			end
			expect(State.acceptSnapshot(1, nil)).toBe(false)
		end)
	end)

	----------------------------------------------------------------------
	-- 운전 HUD
	----------------------------------------------------------------------
	local function hudInput(extra)
		local data = {
			Role = "Driver",
			SpeedStuds = 12.4,
			Health = 450,
			MaxHealth = 600,
			IsTouch = false,
			Cfg = Config,
			Ui = HUD_UI,
			Strings = Strings,
		}
		for key, value in extra or {} do
			data[key] = if value == "<nil>" then nil else value
		end
		return data
	end

	t.describe("운전 HUD hudCompute", function()
		t.test("앉아 있을 때만 보인다(Role 이 있어야) · 역할 문구", function()
			local driver = State.hudCompute(hudInput())
			expect(driver.Visible).toBe(true)
			expect(driver.RoleText).toBe(V.RoleDriver)
			local passenger = State.hudCompute(hudInput({ Role = "Passenger" }))
			expect(passenger.Visible).toBe(true)
			expect(passenger.RoleText).toBe(V.RolePassenger)
			local none = State.hudCompute(hudInput({ Role = "<nil>" }))
			expect(none.Visible).toBe(false)
			expect(none.ExitVisible).toBe(false)
			expect(none.HintVisible).toBe(false)
			expect(none.HealthLow).toBe(false)
		end)

		t.test("속도 = 반올림(|속도| × SpeedDisplayScale), 모르면 0", function()
			expect(State.hudCompute(hudInput({ SpeedStuds = 12.4 })).SpeedText).toBe(string.format(V.Speed, 12))
			expect(State.hudCompute(hudInput({ SpeedStuds = 12.5 })).SpeedText).toBe(string.format(V.Speed, 13))
			expect(State.hudCompute(hudInput({ SpeedStuds = -30 })).SpeedText).toBe(string.format(V.Speed, 30)) -- 부호 무관
			expect(State.hudCompute(hudInput({ SpeedStuds = "<nil>" })).SpeedText).toBe(string.format(V.Speed, 0))
			expect(State.hudCompute(hudInput({ SpeedStuds = 0 / 0 })).SpeedText).toBe(string.format(V.Speed, 0))
			local kmh = TableUtil.deepCopy(Config)
			kmh.Client.SpeedDisplayScale = 3.6
			expect(State.hudCompute(hudInput({ Cfg = kmh, SpeedStuds = 10 })).SpeedText).toBe(
				string.format(V.Speed, 36)
			)
			expect(State.hudCompute(hudInput({ SpeedStuds = math.huge })).SpeedText).toBe(string.format(V.Speed, 0))
		end)

		t.test("내구도 문구 = 반올림 현재 / 최대, 비율 0~1, 모르면 0 / 0", function()
			local vm = State.hudCompute(hudInput({ Health = 449.6, MaxHealth = 600 }))
			expect(vm.HealthText).toBe(string.format(V.Health, 450, 600))
			expect(vm.HealthFraction).toBeNear(449.6 / 600, 1e-9)
			local unknown = State.hudCompute(hudInput({ Health = "<nil>", MaxHealth = "<nil>" }))
			expect(unknown.HealthText).toBe(string.format(V.Health, 0, 0))
			expect(unknown.HealthFraction).toBe(0)
			expect(State.hudCompute(hudInput({ Health = 50, MaxHealth = 0 })).HealthFraction).toBe(0)
			expect(State.hudCompute(hudInput({ Health = 900, MaxHealth = 600 })).HealthFraction).toBe(1)
			expect(State.hudCompute(hudInput({ Health = -5, MaxHealth = 600 })).HealthFraction).toBe(0)
		end)

		t.test("HealthLow: 비율 <= HealthLowFraction(경계 포함)이고 보이는 동안", function()
			local low = HUD_UI.HealthLowFraction
			expect(State.hudCompute(hudInput({ Health = 1000 * low, MaxHealth = 1000 })).HealthLow).toBe(true)
			expect(State.hudCompute(hudInput({ Health = 1000 * low + 1, MaxHealth = 1000 })).HealthLow).toBe(false)
			expect(State.hudCompute(hudInput({ Health = 0, MaxHealth = 1000 })).HealthLow).toBe(true)
		end)

		t.test("하차 버튼은 터치만, PC 안내는 PC 만(키 표시 이름은 KeyNames)", function()
			local pc = State.hudCompute(hudInput({ IsTouch = false }))
			expect(pc.ExitVisible).toBe(false)
			expect(pc.HintVisible).toBe(true)
			expect(pc.HintText).toBe(string.format(V.HintPc, V.KeyNames[V.ExitKey]))
			local touch = State.hudCompute(hudInput({ IsTouch = true }))
			expect(touch.ExitVisible).toBe(true)
			expect(touch.HintVisible).toBe(false)
			local renamed = TableUtil.deepCopy(Strings)
			renamed.Vehicle.KeyNames = {}
			expect(State.hudCompute(hudInput({ Strings = renamed })).HintText).toBe(string.format(V.HintPc, V.ExitKey))
		end)

		t.test("입력 불변 · Strings/Ui 키가 없으면 설정 오류", function()
			local data = hudInput()
			local snapshot = TableUtil.deepCopy(data)
			State.hudCompute(data)
			expect(data).toEqual(snapshot)
			local broken = TableUtil.deepCopy(Strings)
			broken.Vehicle.RoleDriver = nil
			expect(function()
				State.hudCompute(hudInput({ Strings = broken }))
			end).toThrow("RoleDriver")
			expect(function()
				State.hudCompute(hudInput({ Ui = {} }))
			end).toThrow("HealthLowFraction")
		end)
	end)

	t.test("탑승 중이면 전투 HUD 를 숨긴다(어떤 좌석이든), 내리면 복원", function()
		expect(State.shouldHideCombatHud(true)).toBe(true)
		expect(State.shouldHideCombatHud(false)).toBe(false)
	end)

	----------------------------------------------------------------------
	-- 배치
	----------------------------------------------------------------------
	local SCREENS = {
		{ w = 360, h = 640 },
		{ w = 667, h = 375 },
		{ w = 844, h = 390 },
		{ w = 932, h = 430 },
		{ w = 1280, h = 720 },
		{ w = 1920, h = 1080 },
	}
	local function inside(rect, screen)
		return rect.x >= 0 and rect.y >= 0 and rect.x + rect.w <= screen.w + 1e-9 and rect.y + rect.h <= screen.h + 1e-9
	end
	local function areaOf(a, b)
		local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
		local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
		if width <= 0 or height <= 0 then
			return 0
		end
		return width * height
	end

	t.describe("차량 소환 열기 버튼의 배치", function()
		for _, screen in SCREENS do
			local name = screen.w .. "x" .. screen.h
			t.test(
				name
					.. ": 가운데 정렬·화면 안·위쪽 가운데 맨 윗줄·왼쪽 아래 열·카운트다운과 안 겹침",
				function()
					local rect = State.openButtonRect(Ui, screen)
					local monster = MonsterSelectState.openButtonRect(Ui, screen)
					expect(rect.w).toBe(SUMMON_UI.OpenButtonSize[1])
					expect(rect.h).toBe(SUMMON_UI.OpenButtonSize[2])
					expect(rect.x + rect.w / 2).toBeNear(screen.w / 2, 1e-9)
					expect(rect.y).toBe(Ui.FactionSelect.ChangeButtonMargin)
					expect(rect.y).toBeLessThan(monster.y)
					expect(rect.x + rect.w / 2).toBeNear(monster.x + monster.w / 2, 1e-9)
					expect(inside(rect, screen)).toBe(true)
					local others = MapLoadingState.otherHudRects(Ui, screen, #Factions.List)
					expect(areaOf(rect, others.ChangeButton)).toBe(0)
					expect(areaOf(rect, others.Countdown)).toBe(0)
				end
			)
		end
		t.test(
			"화면 크기와 상관없이 같은 y(위쪽 가운데 맨 윗줄). 카운트다운은 이 줄 아래",
			function()
				local narrow = State.openButtonRect(Ui, { w = 360, h = 640 })
				local wide = State.openButtonRect(Ui, { w = 1280, h = 720 })
				expect(narrow.y).toBe(wide.y)
				local countdown = MapLoadingState.otherHudRects(Ui, { w = 360, h = 640 }, #Factions.List).Countdown
				expect(countdown.y >= narrow.y + narrow.h).toBe(true)
			end
		)
		t.test("Config 표가 없으면 설정 오류", function()
			expect(function()
				State.openButtonRect({}, SCREENS[1])
			end).toThrow("FactionSelect")
		end)
	end)

	t.describe("소환 창 자리 panelRect", function()
		local function expectedHeight(rows)
			local rowsHeight = rows * SUMMON_UI.RowHeight + math.max(0, rows - 1) * SUMMON_UI.RowGap
			return 2 * SUMMON_UI.Padding
				+ SUMMON_UI.TitleHeight
				+ SUMMON_UI.MessageHeight
				+ rowsHeight
				+ SUMMON_UI.CloseButtonSize[2]
				+ 3 * SUMMON_UI.Padding
		end
		t.test("넓은 화면: 폭 = PanelWidth, 높이 = 내용 높이, 가운데 정렬", function()
			local screen = { w = 1920, h = 1080 }
			for _, rows in { 0, 1, 2, 4 } do
				local rect = State.panelRect(SUMMON_UI, screen, rows)
				expect(rect.w).toBe(SUMMON_UI.PanelWidth)
				expect(rect.h).toBeNear(expectedHeight(rows), 1e-9)
				expect(rect.x).toBeNear((screen.w - rect.w) / 2, 1e-9)
				expect(rect.y).toBeNear((screen.h - rect.h) / 2, 1e-9)
			end
		end)
		t.test(
			"줄이 늘면 높이가 줄 높이 + 줄 간격만큼 늘고, 줄 0 개는 간격을 빼지 않는다",
			function()
				local screen = { w = 1920, h = 4000 }
				local h1 = State.panelRect(SUMMON_UI, screen, 1).h
				local h2 = State.panelRect(SUMMON_UI, screen, 2).h
				local h0 = State.panelRect(SUMMON_UI, screen, 0).h
				expect(h2 - h1).toBeNear(SUMMON_UI.RowHeight + SUMMON_UI.RowGap, 1e-9)
				expect(h1 - h0).toBeNear(SUMMON_UI.RowHeight, 1e-9)
			end
		)
		for _, screen in SCREENS do
			t.test(
				screen.w
					.. "x"
					.. screen.h
					.. ": 화면 안·가운데·높이는 화면의 PanelMaxHeightScale 이하·폭은 화면 − 2 × 여백 이하",
				function()
					for _, rows in { 0, 2, 7 } do
						local rect = State.panelRect(SUMMON_UI, screen, rows)
						expect(inside(rect, screen)).toBe(true)
						expect(rect.h).toBeLessThanOrEqual(screen.h * SUMMON_UI.PanelMaxHeightScale + 1e-9)
						expect(rect.w).toBeLessThanOrEqual(screen.w - 2 * SUMMON_UI.Padding + 1e-9)
						expect(rect.x + rect.w / 2).toBeNear(screen.w / 2, 1e-9)
						expect(rect.y + rect.h / 2).toBeNear(screen.h / 2, 1e-9)
					end
				end
			)
		end
		t.test("줄 수가 비정상(음수·NaN·소수)이어도 안전하다", function()
			local screen = { w = 1920, h = 1080 }
			expect(State.panelRect(SUMMON_UI, screen, -3).h).toBe(State.panelRect(SUMMON_UI, screen, 0).h)
			expect(State.panelRect(SUMMON_UI, screen, 0 / 0).h).toBe(State.panelRect(SUMMON_UI, screen, 0).h)
			expect(State.panelRect(SUMMON_UI, screen, 2.9).h).toBe(State.panelRect(SUMMON_UI, screen, 2).h)
		end)
	end)

	t.describe("운전 HUD 배치 hudLayout(상태 알약·터치 하차 버튼)", function()
		local RESERVES = { Jump = Ui.Combat.JumpReserve, Thumbstick = Ui.Combat.ThumbstickReserve }
		-- 운전 HUD View 가 모으는 avoid 와 같은 구성(12단계): 왼쪽 아래 열(진영 변경·포인트·상점·클랜·설정 — 카운트다운은 사망 중에만 보이니 뺀다)과 위쪽 가운데 열기 버튼 줄.
		-- 12단계 목표 0: 겹침 허용 표는 없다 — 모든 화면에서 다른 HUD 와 겹침 면적이 0 이다.
		local function avoidFor(screen)
			local others = MapLoadingState.otherHudRects(Ui, screen, #Factions.List)
			return {
				others.Points,
				others.ShopButton,
				others.ClanButton,
				others.SettingsButton,
				others.ChangeButton,
				State.openButtonRect(Ui, screen),
				MonsterSelectState.openButtonRect(Ui, screen),
			}
		end
		local function reserveRects(screen)
			local reserved = CombatUiState.reservedRects(Ui.Combat, screen)
			return { reserved.Jump, reserved.Thumbstick }
		end

		for _, screen in SCREENS do
			local name = screen.w .. "x" .. screen.h
			t.test(
				name
					.. ": 두 영역 모두 화면 안, 하차 버튼은 점프·이동 스틱과 절대 겹치지 않고 상태 알약과도 안 겹친다(다른 HUD 를 avoid 로 줘도 안 줘도)",
				function()
					for _, avoid in { avoidFor(screen), {} } do
						local layout = State.hudLayout(Ui, screen, RESERVES, avoid)
						expect(inside(layout.Status, screen)).toBe(true)
						expect(inside(layout.Exit, screen)).toBe(true)
						expect(areaOf(layout.Status, layout.Exit)).toBe(0)
						for _, reserved in reserveRects(screen) do
							expect(CombatUiState.overlaps(layout.Exit, reserved)).toBe(false)
						end
					end
				end
			)

			t.test(
				name
					.. ": 하차 버튼은 MinButtonPx(44) 이상, 크기는 Config 그대로(상태 알약만 너비를 화면에 맞춘다)",
				function()
					local layout = State.hudLayout(Ui, screen, RESERVES, avoidFor(screen))
					expect(layout.Exit.w).toBeGreaterThanOrEqual(Hud.MinButtonPx)
					expect(layout.Exit.h).toBeGreaterThanOrEqual(Hud.MinButtonPx)
					expect(layout.Exit.w).toBe(HUD_UI.ExitButtonSize[1])
					expect(layout.Exit.h).toBe(HUD_UI.ExitButtonSize[2])
					expect(layout.Status.h).toBe(HUD_UI.StatusSize[2])
					expect(layout.Status.w).toBe(math.min(HUD_UI.StatusSize[1], screen.w - 2 * HUD_UI.TouchMargin))
				end
			)

			t.test(name .. ": 다른 HUD 와의 겹침은 0(12단계: 허용 표 삭제)", function()
				local avoid = avoidFor(screen)
				local layout = State.hudLayout(Ui, screen, RESERVES, avoid)
				local total = 0
				for _, rect in { layout.Status, layout.Exit } do
					for _, other in avoid do
						total += areaOf(rect, other)
					end
				end
				expect(total).toBe(0)
			end)
		end

		t.test(
			"넓은 화면(1280x720): 상태 알약 = 아래 가운데(아랫면 = 화면 높이 − StatusBottomMargin), 하차 = 점프 영역 바로 위·오른쪽 가장자리",
			function()
				local screen = { w = 1280, h = 720 }
				local layout = State.hudLayout(Ui, screen, RESERVES, nil)
				expect(layout.Status.x + layout.Status.w / 2).toBeNear(screen.w / 2, 1e-9)
				expect(layout.Status.y + layout.Status.h).toBeNear(screen.h - HUD_UI.StatusBottomMargin, 1e-9)
				expect(layout.Exit.x + layout.Exit.w).toBeNear(screen.w - HUD_UI.TouchMargin, 1e-9)
				expect(layout.Exit.y + layout.Exit.h).toBeNear(screen.h - RESERVES.Jump[2] - HUD_UI.TouchGap, 1e-9)
			end
		)

		t.test(
			"avoid 와 겹치는 선호 자리는 비어 있는 곳으로 옮긴다(겹치지 않는 avoid 면 선호 자리 그대로)",
			function()
				local screen = { w = 1280, h = 720 }
				local clean = State.hudLayout(Ui, screen, RESERVES, nil)
				expect(State.hudLayout(Ui, screen, RESERVES, { { x = 0, y = 0, w = 10, h = 10 } })).toEqual(clean)
				local moved = State.hudLayout(Ui, screen, RESERVES, { clean.Status, clean.Exit })
				expect(areaOf(moved.Status, clean.Status)).toBe(0)
				expect(areaOf(moved.Exit, clean.Exit)).toBe(0)
				for _, reserved in reserveRects(screen) do
					expect(CombatUiState.overlaps(moved.Exit, reserved)).toBe(false)
				end
			end
		)

		t.test("avoid 가 화면 전체를 덮어도 하차 버튼은 reserves 를 피한다", function()
			local screen = { w = 844, h = 390 }
			local layout = State.hudLayout(Ui, screen, RESERVES, { { x = 0, y = 0, w = screen.w, h = screen.h } })
			for _, reserved in reserveRects(screen) do
				expect(CombatUiState.overlaps(layout.Exit, reserved)).toBe(false)
			end
			expect(inside(layout.Exit, screen)).toBe(true)
		end)

		t.test("좁은 화면(400x400)에서도 하차 버튼은 reserves 를 피하고 화면 안", function()
			local screen = { w = 400, h = 400 }
			local layout = State.hudLayout(Ui, screen, RESERVES, nil)
			expect(inside(layout.Exit, screen)).toBe(true)
			for _, reserved in reserveRects(screen) do
				expect(CombatUiState.overlaps(layout.Exit, reserved)).toBe(false)
			end
		end)

		t.test("하차 버튼 크기가 MinButtonPx(44) 미만으로 설정돼도 44 이상으로 키운다", function()
			local small = TableUtil.deepCopy(Ui)
			small.VehicleHud.ExitButtonSize = { 20, 30 }
			local layout = State.hudLayout(small, { w = 1280, h = 720 }, RESERVES, nil)
			expect(layout.Exit.w).toBeGreaterThanOrEqual(Hud.MinButtonPx)
			expect(layout.Exit.h).toBeGreaterThanOrEqual(Hud.MinButtonPx)
		end)

		t.test("결정적 · 입력 불변", function()
			local screen = SCREENS[2]
			local avoid = avoidFor(screen)
			local snapshot = TableUtil.deepCopy(avoid)
			expect(State.hudLayout(Ui, screen, RESERVES, avoid)).toEqual(State.hudLayout(Ui, screen, RESERVES, avoid))
			expect(avoid).toEqual(snapshot)
		end)

		t.test("설정 오류: VehicleHud 표·reserves 항목이 없으면 error", function()
			expect(function()
				State.hudLayout({}, SCREENS[1], RESERVES, nil)
			end).toThrow("VehicleHud")
			expect(function()
				State.hudLayout(Ui, SCREENS[1], { Jump = { 130, 130 } }, nil)
			end).toThrow("Thumbstick")
		end)
	end)
end
