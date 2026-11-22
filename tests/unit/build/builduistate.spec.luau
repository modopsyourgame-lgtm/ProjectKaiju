--!nonstrict
-- 10b단계 BuildUiState(건설 메뉴·고스트·경보 토스트·막대 배치) 스펙. 계약: docs/stages/stage-10b.md §3.6·§6, 결정 D-277·D-278.
-- 사양: "PC 와 모바일 모두 지원(건설 버튼 포함)", "경보가 울리면 설치자와 같은 클랜원에게 알림과 소리를 보낸다"(토스트 = 종류·방향·거리).
-- 표시 문구는 실제 Config.Strings 를 쓰되 기대값은 같은 문구 표로 만든다(문구를 바꿔도 깨지지 않게). 배치 규칙은 고정 Ui 표로 시험한다.
return function(t)
	local expect = t.expect
	local BuildUiState = t.load("shared/Logic/BuildUiState")
	local Registry = t.load("shared/Data/BuildKinds")
	local Strings = t.load("shared/Config/Strings")
	local BuildConfig = t.load("shared/Config/Build")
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

	local CLIENT = { MaxIdLength = 8 }

	t.describe("parseSnapshot·acceptSnapshot", function()
		local function payload(extra)
			return overlay({ Seq = 3, CooldownEndsAt = 12.5, Counts = { Wall = 2, Tripwire = 1 } }, extra)
		end
		t.test("정상 페이로드: 빠진 종류는 0 으로 채운 새 표", function()
			local source = payload()
			local snapshot = BuildUiState.parseSnapshot(CLIENT, Registry, source)
			expect(snapshot).toEqual({
				Seq = 3,
				CooldownEndsAt = 12.5,
				Counts = { Wall = 2, PressurePlate = 0, Tripwire = 1, Refinery = 0 },
			})
			expect(snapshot.Counts).never.toBe(source.Counts)
			expect(source.Counts.PressurePlate).toBeNil() -- 입력은 그대로
		end)
		t.test(
			"어긋나면 nil: 표 아님·Seq/CooldownEndsAt 비유한·음수·Counts 의 모르는 종류·음수/소수/비숫자 개수·Counts 없음",
			function()
				for _, bad in
					{
						5,
						"x",
						payload({ Seq = "1" }),
						payload({ Seq = 0 / 0 }),
						payload({ Seq = "<nil>" }),
						payload({ CooldownEndsAt = -1 }),
						payload({ CooldownEndsAt = math.huge }),
						payload({ CooldownEndsAt = "<nil>" }),
						payload({ Counts = { Nope = 1 } }),
						payload({ Counts = { Wall = -1 } }),
						payload({ Counts = { Wall = 1.5 } }),
						payload({ Counts = { Wall = "2" } }),
						payload({ Counts = "<nil>" }),
					}
				do
					expect(BuildUiState.parseSnapshot(CLIENT, Registry, bad)).toBeNil()
				end
				expect(BuildUiState.parseSnapshot(CLIENT, Registry, nil)).toBeNil()
				expect(BuildUiState.parseSnapshot(CLIENT, Registry, payload({ CooldownEndsAt = 0 }))).never.toBeNil()
			end
		)
		t.test(
			"acceptSnapshot: 처음이거나 더 새 Seq 만(같거나 낡으면 무시), 비유한은 무시",
			function()
				expect(BuildUiState.acceptSnapshot(nil, 1)).toBe(true)
				expect(BuildUiState.acceptSnapshot(1, 2)).toBe(true)
				expect(BuildUiState.acceptSnapshot(2, 2)).toBe(false)
				expect(BuildUiState.acceptSnapshot(3, 2)).toBe(false)
				expect(BuildUiState.acceptSnapshot(nil, 0 / 0)).toBe(false)
				expect(BuildUiState.acceptSnapshot(nil, "1")).toBe(false)
				expect(BuildUiState.acceptSnapshot(1, nil)).toBe(false)
			end
		)
	end)

	t.describe("parseAlarm", function()
		local function alarm(extra)
			return overlay({ DeviceId = "B12", Kind = "PressurePlate", X = 10, Z = -20, ServerTime = 99.5 }, extra)
		end
		t.test("정상: 경보 종류(Class Alarm)·ID 길이 1..MaxIdLength·유한한 수", function()
			expect(BuildUiState.parseAlarm(CLIENT, Registry, alarm({ Extra = true }))).toEqual(alarm())
			expect(BuildUiState.parseAlarm(CLIENT, Registry, alarm({ Kind = "Tripwire" })).Kind).toBe("Tripwire")
			expect(BuildUiState.parseAlarm(CLIENT, Registry, alarm({ DeviceId = "12345678" }))).never.toBeNil() -- 길이 8 = 상한
		end)
		t.test(
			"어긋나면 nil: 벽·모르는 종류·ID 비었음/너무 김/비문자열·X·Z·ServerTime 비유한·표 아님",
			function()
				for _, bad in
					{
						alarm({ Kind = "Wall" }),
						alarm({ Kind = "Nope" }),
						alarm({ Kind = "<nil>" }),
						alarm({ DeviceId = "" }),
						alarm({ DeviceId = "123456789" }),
						alarm({ DeviceId = 5 }),
						alarm({ X = 0 / 0 }),
						alarm({ Z = math.huge }),
						alarm({ ServerTime = "1" }),
						alarm({ X = "<nil>" }),
						"x",
					}
				do
					expect(BuildUiState.parseAlarm(CLIENT, Registry, bad)).toBeNil()
				end
				expect(BuildUiState.parseAlarm(CLIENT, Registry, nil)).toBeNil()
			end
		)
	end)

	t.describe("bearing·alarmMessage (북 = -Z, 동 = +X, 8방위, 거리 반올림)", function()
		t.test("8방위와 거리", function()
			local cases = {
				{ 0, -10, "N", 10 },
				{ 10, -10, "NE", 14 },
				{ 10, 0, "E", 10 },
				{ 10, 10, "SE", 14 },
				{ 0, 10, "S", 10 },
				{ -10, 10, "SW", 14 },
				{ -10, 0, "W", 10 },
				{ -10, -10, "NW", 14 },
				{ 3, 4, "SE", 5 },
			}
			for _, case in cases do
				local direction, distance = BuildUiState.bearing(0, 0, case[1], case[2])
				expect({ direction, distance }).toEqual({ case[3], case[4] })
			end
		end)
		t.test(
			"보는 위치를 기준으로 한다(같은 장치도 사람이 다르면 방향이 다르다)",
			function()
				expect((BuildUiState.bearing(100, 100, 100, 50))).toBe("N")
				expect((BuildUiState.bearing(100, 100, 100, 150))).toBe("S")
				expect((BuildUiState.bearing(-5, -5, -50, -5))).toBe("W")
			end
		)
		t.test(
			"구간 경계: 22.5 도 안쪽은 북, 바깥은 북동 / 67.5 도 / 337.5 도 바깥은 북서",
			function()
				local function dirAt(degrees)
					local rad = math.rad(degrees) -- 북에서 시계 방향
					return (BuildUiState.bearing(0, 0, 100 * math.sin(rad), -100 * math.cos(rad)))
				end
				expect(dirAt(22.4)).toBe("N")
				expect(dirAt(22.6)).toBe("NE")
				expect(dirAt(67.4)).toBe("NE")
				expect(dirAt(67.6)).toBe("E")
				expect(dirAt(337.4)).toBe("NW")
				expect(dirAt(337.6)).toBe("N")
				expect(dirAt(202.4)).toBe("S")
				expect(dirAt(202.6)).toBe("SW")
			end
		)
		t.test("같은 위치면 (N, 0), 거리는 반올림(0.5 는 위로)", function()
			local direction, distance = BuildUiState.bearing(5, 5, 5, 5)
			expect({ direction, distance }).toEqual({ "N", 0 })
			expect(select(2, BuildUiState.bearing(0, 0, 0.5, 0))).toBe(1)
			expect(select(2, BuildUiState.bearing(0, 0, 0.49, 0))).toBe(0)
			expect(select(2, BuildUiState.bearing(0, 0, 0, -12.4))).toBe(12)
		end)
		t.test(
			"alarmMessage: 종류 문구에 방향 이름과 거리를 넣는다(모르는 종류는 Unknown 문구)",
			function()
				local alarm = { DeviceId = "B1", Kind = "PressurePlate", X = 10, Z = -10, ServerTime = 1 }
				expect(BuildUiState.alarmMessage(Strings, alarm, 0, 0)).toBe(
					string.format(Strings.Build.Alarm.PressurePlate, Strings.Build.Directions.NE, 14)
				)
				alarm.Kind = "Tripwire"
				alarm.X, alarm.Z = -30, 0
				expect(BuildUiState.alarmMessage(Strings, alarm, 0, 0)).toBe(
					string.format(Strings.Build.Alarm.Tripwire, Strings.Build.Directions.W, 30)
				)
				alarm.Kind = "Whatever"
				expect(BuildUiState.alarmMessage(Strings, alarm, 0, 0)).toBe(
					string.format(Strings.Build.Alarm.Unknown, Strings.Build.Directions.W, 30)
				)
				expect(pcall(BuildUiState.alarmMessage, {}, alarm, 0, 0)).toBe(false) -- 문구 표 누락은 설정 오류
			end
		)
	end)

	t.describe("toastCompute", function()
		local INPUT = {
			CfgClient = { ToastSeconds = 6, MaxVisible = 3 },
			UiCfg = { FadeSeconds = 0.4 },
		}
		local function compute(toasts, now)
			return BuildUiState.toastCompute(overlay({ Toasts = toasts, Now = now }, INPUT))
		end
		local function keys(result)
			local list = {}
			for _, row in result.Rows do
				table.insert(list, row.Key)
			end
			return list
		end
		t.test(
			"표시 시간 안의 것만(0 <= Now - At < ToastSeconds), 최신이 위, 같으면 입력 뒤쪽이 위",
			function()
				local toasts = {
					{ Key = "old", Text = "o", At = 1 },
					{ Key = "a", Text = "a", At = 10 },
					{ Key = "b", Text = "b", At = 10 },
					{ Key = "new", Text = "n", At = 12 },
					{ Key = "future", Text = "f", At = 20 },
				}
				expect(keys(compute(toasts, 13))).toEqual({ "new", "b", "a" })
			end
		)
		t.test(
			"경계: 정확히 ToastSeconds 가 지나면 사라지고, 방금 받은 것(경과 0)은 보인다",
			function()
				local toasts = { { Key = "x", Text = "x", At = 10 } }
				expect(keys(compute(toasts, 10))).toEqual({ "x" })
				expect(keys(compute(toasts, 15.99))).toEqual({ "x" })
				expect(keys(compute(toasts, 16))).toEqual({})
				expect(keys(compute(toasts, 9.99))).toEqual({})
			end
		)
		t.test("가장 최근 MaxVisible 개만", function()
			local toasts = {}
			for index = 1, 6 do
				table.insert(toasts, { Key = "k" .. index, Text = "t", At = 10 + index * 0.1 })
			end
			expect(keys(compute(toasts, 11))).toEqual({ "k6", "k5", "k4" })
		end)
		t.test("Alpha: 남은 시간이 FadeSeconds 이상이면 1, 아니면 남은 시간 / FadeSeconds", function()
			local rows = compute({ { Key = "x", Text = "hello", At = 10 } }, 15.8).Rows -- 남은 0.2
			expect(rows[1].Alpha).toBeNear(0.5, 1e-9)
			expect(rows[1].Text).toBe("hello")
			expect(compute({ { Key = "x", Text = "t", At = 10 } }, 15.5).Rows[1].Alpha).toBe(1) -- 남은 0.5 >= Fade
			expect(compute({ { Key = "x", Text = "t", At = 10 } }, 10).Rows[1].Alpha).toBe(1)
		end)
		t.test("입력 표는 바뀌지 않는다", function()
			local toasts = { { Key = "a", Text = "a", At = 1 }, { Key = "b", Text = "b", At = 2 } }
			compute(toasts, 3)
			expect(toasts[1].Key).toBe("a")
			expect(#toasts).toBe(2)
		end)
	end)

	t.describe("openButtonRect (군인 '스폰 위치' 버튼과 같은 자리 규칙)", function()
		t.test("차고 열기 버튼과 가운데 정렬, 그 아래 OpenButtonGap", function()
			local ui = { OpenButtonSize = { 190, 48 }, OpenButtonGap = 8 }
			local rect = BuildUiState.openButtonRect(ui, { x = 100, y = 20, w = 220, h = 50 })
			expect(rect).toEqual({ x = 115, y = 78, w = 190, h = 48 })
		end)
		t.test("실제 Ui: 버튼이 차고 버튼 아래에서 겹치지 않는다", function()
			local garage = { x = 400, y = 12, w = 220, h = 56 }
			local rect = BuildUiState.openButtonRect(Ui.BuildMenu, garage)
			expect(rect.y >= garage.y + garage.h).toBe(true)
			expect(rect.h >= 44).toBe(true)
		end)
	end)

	t.describe("menuCompute", function()
		local function menuInput(extra)
			return overlay({
				Faction = "Civilian",
				CivilianFaction = "Civilian",
				Phase = "Alive",
				AlivePhase = "Alive",
				Registry = Registry,
				Cfg = BuildConfig,
				Strings = Strings,
				Snapshot = nil,
				Selected = nil,
				Demolish = false,
				Now = 10,
				Result = nil,
				ResultClearSeconds = 3,
				IsTouch = false,
				Keys = { Open = "F", Place = "C", Rotate = "T", Demolish = "Y" },
			}, extra)
		end
		local function menu(extra)
			return BuildUiState.menuCompute(menuInput(extra))
		end

		t.test(
			"민간인·살아 있을 때만 버튼과 종류 줄이 보인다(군인·괴수·대기 중에는 줄이 비어 있다)",
			function()
				local view = menu()
				expect(view.ButtonVisible).toBe(true)
				expect(view.ButtonText).toBe(Strings.Build.OpenButton)
				expect(#view.Rows).toBe(#Registry.List)
				for _, extra in
					{
						{ Faction = "Military" },
						{ Faction = "Monster" },
						{ Faction = "<nil>" },
						{ Phase = "Lobby" },
						{ Phase = "<nil>" },
					}
				do
					local hidden = menu(extra)
					expect(hidden.ButtonVisible).toBe(false)
					expect(#hidden.Rows).toBe(0)
				end
			end
		)

		t.test(
			"줄은 registry.List 순서이고 이름·설명·개수 문구는 Strings 에서 온다(개수 0/상한)",
			function()
				local view = menu()
				for index, kind in Registry.List do
					local row = view.Rows[index]
					expect(row.Kind).toBe(kind)
					expect(row.Name).toBe(Strings.Build.Kinds[kind].Name)
					expect(row.Desc).toBe(Strings.Build.Kinds[kind].Desc)
					expect(row.CountText).toBe(
						string.format(Strings.Build.Count, 0, BuildConfig.Limits.PerPlayerKind[kind])
					)
					expect(row.Selected).toBe(false)
					expect(row.CanSelect).toBe(true)
				end
			end
		)

		t.test(
			"스냅샷 개수가 반영되고, 상한에 닿은 종류만 선택 불가(경계: 상한 - 1 은 가능)",
			function()
				local limit = BuildConfig.Limits.PerPlayerKind.Wall
				local counts =
					{ Wall = limit, PressurePlate = BuildConfig.Limits.PerPlayerKind.PressurePlate - 1, Tripwire = 0 }
				local view = menu({ Snapshot = { Seq = 1, CooldownEndsAt = 0, Counts = counts } })
				expect(view.Rows[1].CanSelect).toBe(false)
				expect(view.Rows[1].CountText).toBe(string.format(Strings.Build.Count, limit, limit))
				expect(view.Rows[2].CanSelect).toBe(true)
				expect(view.Rows[3].CanSelect).toBe(true)
			end
		)

		t.test("선택 표시는 철거 모드가 아닐 때만", function()
			expect(menu({ Selected = "Wall" }).Rows[1].Selected).toBe(true)
			expect(menu({ Selected = "Wall" }).Rows[2].Selected).toBe(false)
			expect(menu({ Selected = "Wall", Demolish = true }).Rows[1].Selected).toBe(false)
		end)

		t.test(
			"안내 문구: PC 는 키 이름(Place·Rotate·Demolish·Open 순), 터치는 터치 안내, 철거 모드는 철거 안내가 우선",
			function()
				expect(menu().HintText).toBe(string.format(Strings.Build.HintPc, "C", "T", "Y", "F"))
				expect(menu({ IsTouch = true }).HintText).toBe(Strings.Build.HintTouch)
				expect(menu({ Demolish = true }).HintText).toBe(Strings.Build.DemolishHint)
				expect(menu({ Demolish = true, IsTouch = true }).HintText).toBe(Strings.Build.DemolishHint)
				-- 표시 이름이 없는 키는 키 이름 그대로
				local custom = overlay(
					table.clone(Strings),
					{ Build = overlay(table.clone(Strings.Build), { KeyNames = { C = "클릭" } }) }
				)
				expect(menu({ Strings = custom }).HintText).toBe(
					string.format(Strings.Build.HintPc, "클릭", "T", "Y", "F")
				)
			end
		)

		t.test(
			"결과 메시지: 성공(설치/철거)과 실패 코드 문구, 모르는 코드는 Error 문구",
			function()
				local at = 9
				local placed = menu({ Result = { Code = "Ok", Ok = true, At = at } })
				expect(placed.MessageText).toBe(Strings.Build.OkPlaced)
				expect(placed.MessageIsError).toBe(false)
				local removed = menu({ Result = { Code = "Ok", Ok = true, At = at, Removed = true } })
				expect(removed.MessageText).toBe(Strings.Build.OkRemoved)
				local failed = menu({ Result = { Code = "Water", Ok = false, At = at } })
				expect(failed.MessageText).toBe(Strings.Build.Results.Water)
				expect(failed.MessageIsError).toBe(true)
				local unknown = menu({ Result = { Code = "???", Ok = false, At = at } })
				expect(unknown.MessageText).toBe(Strings.Build.Results.Error)
				expect(unknown.MessageIsError).toBe(true)
			end
		)

		t.test(
			"결과 메시지는 ResultClearSeconds 동안만(경계: 정확히 지나면 사라짐, 미래 시각은 안 보임)",
			function()
				local function shown(now)
					return menu({ Now = now, Result = { Code = "Ok", Ok = true, At = 10 } }).MessageText ~= nil
				end
				expect(shown(10)).toBe(true)
				expect(shown(12.99)).toBe(true)
				expect(shown(13)).toBe(false)
				expect(shown(9.9)).toBe(false)
				local none = menu()
				expect(none.MessageText).toBeNil()
				expect(none.MessageIsError).toBe(false)
			end
		)
	end)

	t.describe("ghostPoint·rotateYaw", function()
		local CFG = { Place = { MaxDistance = 24, YawStep = 15 }, Client = { GhostForward = 12 } }
		local ORIGIN = { x = 0, y = 5, z = 0 }
		local function point(look, aim, touch, origin)
			local result = BuildUiState.ghostPoint(CFG, origin or ORIGIN, look, aim, touch)
			return { math.round(result.x * 1000) / 1000, math.round(result.z * 1000) / 1000 }
		end
		t.test("PC 는 조준점이 있으면 그 점, 없으면 앞 GhostForward", function()
			expect(point({ x = 0, z = -1 }, { x = 10, z = -3 }, false)).toEqual({ 10, -3 })
			expect(point({ x = 0, z = -1 }, nil, false)).toEqual({ 0, -12 })
			expect(point({ x = 1, z = 0 }, nil, false)).toEqual({ 12, 0 })
		end)
		t.test("터치는 조준점을 무시하고 시선 앞 GhostForward(시선은 정규화)", function()
			expect(point({ x = 3, z = 4 }, { x = 10, z = -3 }, true)).toEqual({ 7.2, 9.6 })
		end)
		t.test("시선 길이가 0 이거나 비유한이면 (0, -1) 방향", function()
			expect(point({ x = 0, z = 0 }, nil, true)).toEqual({ 0, -12 })
			expect(point({ x = 0 / 0, z = 1 }, nil, true)).toEqual({ 0, -12 })
		end)
		t.test(
			"MaxDistance 보다 멀면 플레이어 쪽으로 잘라 정확히 MaxDistance 에 맞춘다(경계: 24 는 그대로)",
			function()
				expect(point({ x = 0, z = -1 }, { x = 30, z = 40 }, false)).toEqual({ 14.4, 19.2 })
				expect(point({ x = 0, z = -1 }, { x = 0, z = -24 }, false)).toEqual({ 0, -24 })
				expect(point({ x = 0, z = -1 }, { x = 0, z = -24.5 }, false)).toEqual({ 0, -24 })
			end
		)
		t.test("플레이어 위치를 기준으로 한다", function()
			expect(point({ x = 0, z = -1 }, nil, true, { x = 100, y = 0, z = 100 })).toEqual({ 100, 88 })
			expect(point({ x = 0, z = -1 }, { x = 400, z = 100 }, false, { x = 100, y = 0, z = 100 })).toEqual({
				124,
				100,
			})
		end)
		t.test("비유한 조준점은 없는 것으로 본다", function()
			expect(point({ x = 0, z = -1 }, { x = 0 / 0, z = 1 }, false)).toEqual({ 0, -12 })
		end)
		t.test("rotateYaw: YawStep 만큼 더하고 [0, 360) 로 정규화, 비유한이면 0", function()
			expect(BuildUiState.rotateYaw(CFG, 0)).toBe(15)
			expect(BuildUiState.rotateYaw(CFG, 330)).toBe(345)
			expect(BuildUiState.rotateYaw(CFG, 345)).toBe(0)
			expect(BuildUiState.rotateYaw(CFG, 350)).toBe(5)
			expect(BuildUiState.rotateYaw(CFG, 0 / 0)).toBe(0)
			expect(BuildUiState.rotateYaw(CFG, math.huge)).toBe(0)
		end)
	end)

	t.describe("ghostCompute 코드 순서: Full → TooFar → NoGround → Water → Steep → Ok", function()
		local CFG = { Place = { MaxDistance = 24, MaxHeightGap = 10, MinNormalY = 0.9 } }
		local UI = {
			GhostValidColor = { 90, 200, 120 },
			GhostInvalidColor = { 220, 80, 70 },
			DemolishColor = { 150, 60, 50 },
			GhostTransparency = 0.5,
		}
		local function ghostInput(extra)
			return overlay({
				Cfg = CFG,
				UiCfg = UI,
				Demolish = false,
				X = 10,
				Z = 0,
				Yaw = 0,
				PlayerX = 0,
				PlayerZ = 0,
				PlayerFootY = 10,
				Ground = { Hit = true, Y = 10, NormalY = 1, IsWater = false },
				Count = 0,
				Limit = 3,
			}, extra)
		end
		local function ghost(extra)
			return BuildUiState.ghostCompute(ghostInput(extra))
		end
		t.test(
			"모든 조건이 어긋난 입력을 하나씩 고쳐 가며 순서대로 코드가 바뀐다",
			function()
				local input = ghostInput({
					Count = 3,
					X = 100,
					Ground = { Hit = false },
				})
				local steps = {
					{ "Full", { Count = 0 } },
					{ "TooFar", { X = 10 } },
					{ "NoGround", { Ground = { Hit = true, Y = 10, NormalY = 0.5, IsWater = true } } },
					{ "Water", { Ground = { Hit = true, Y = 10, NormalY = 0.5, IsWater = false } } },
					{ "Steep", { Ground = { Hit = true, Y = 10, NormalY = 1, IsWater = false } } },
					{ "Ok", {} },
				}
				for _, step in steps do
					expect(BuildUiState.ghostCompute(input).Code).toBe(step[1])
					overlay(input, step[2])
				end
			end
		)
		t.test("Full 경계: 개수가 상한에 닿으면(>=) 가득, 하나 모자라면 통과", function()
			expect(ghost({ Count = 3 }).Code).toBe("Full")
			expect(ghost({ Count = 2 }).Code).toBe("Ok")
		end)
		t.test(
			"TooFar: 수평 거리 MaxDistance 와 같으면 통과, 넘으면 TooFar / 높이 차도 같은 경계",
			function()
				expect(ghost({ X = 24 }).Code).toBe("Ok")
				expect(ghost({ X = 24.01 }).Code).toBe("TooFar")
				expect(ghost({ X = 18, Z = 16 }).Code).toBe("TooFar") -- 24.08
				expect(ghost({ Ground = { Hit = true, Y = 20, NormalY = 1 } }).Code).toBe("Ok")
				expect(ghost({ Ground = { Hit = true, Y = 20.01, NormalY = 1 } }).Code).toBe("TooFar")
				expect(ghost({ Ground = { Hit = true, Y = -0.01, NormalY = 1 } }).Code).toBe("TooFar")
			end
		)
		t.test(
			"NoGround: Ground 가 nil 이거나 Hit 거짓 — 높이는 볼 수 없으니 TooFar 가 아니다",
			function()
				expect(ghost({ Ground = "<nil>" }).Code).toBe("NoGround")
				expect(ghost({ Ground = { Hit = false, Y = 500 } }).Code).toBe("NoGround")
			end
		)
		t.test("Steep 경계: NormalY 가 MinNormalY 와 같으면 통과", function()
			expect(ghost({ Ground = { Hit = true, Y = 10, NormalY = 0.9 } }).Code).toBe("Ok")
			expect(ghost({ Ground = { Hit = true, Y = 10, NormalY = 0.89 } }).Code).toBe("Steep")
		end)
		t.test(
			"색: 가능이면 유효 색, 불가면 불가 색, 철거 모드의 불가는 철거 색(r·g·b 표). 투명도는 Ui 값",
			function()
				local valid = ghost()
				expect(valid.Valid).toBe(true)
				expect(valid.Color).toEqual({ r = 90, g = 200, b = 120 })
				expect(valid.Transparency).toBe(0.5)
				local invalid = ghost({ Count = 3 })
				expect(invalid.Valid).toBe(false)
				expect(invalid.Color).toEqual({ r = 220, g = 80, b = 70 })
				expect(ghost({ Count = 3, Demolish = true }).Color).toEqual({ r = 150, g = 60, b = 50 })
				expect(ghost({ Demolish = true }).Color).toEqual({ r = 90, g = 200, b = 120 })
			end
		)
	end)

	t.describe("modeBarRects·panelRect (PC·모바일 배치)", function()
		local UI = {
			ModeBarButtonSize = { 88, 56 },
			ModeBarGap = 10,
			ModeBarBottomMargin = 150,
			Padding = 14,
			TitleHeight = 56,
			MessageHeight = 36,
			RowHeight = 88,
			RowGap = 10,
			HintTextSize = 18,
			CloseButtonSize = { 140, 56 },
			PanelWidth = 520,
			PanelMaxHeightScale = 0.88,
		}
		local NAMES = { "Rotate", "Place", "Demolish", "Cancel" }

		t.test(
			"막대: 한 줄, 화면 가운데, 이름 순서 = 위치 순서, 아랫면 = 화면 높이 - 아래 여백",
			function()
				local rects = BuildUiState.modeBarRects(UI, { w = 1280, h = 720 }, NAMES)
				expect(near(rects.Rotate, 449, 514, 88, 56)).toBe(true) -- (1280 - 382) / 2
				expect(near(rects.Place, 547, 514, 88, 56)).toBe(true)
				expect(near(rects.Demolish, 645, 514, 88, 56)).toBe(true)
				expect(near(rects.Cancel, 743, 514, 88, 56)).toBe(true)
				local subset = BuildUiState.modeBarRects(UI, { w = 1280, h = 720 }, { "Place", "Cancel" })
				expect(subset.Rotate).toBeNil()
				expect(near(subset.Place, 547, 514, 88, 56)).toBe(true) -- (1280 - 186) / 2
				expect(near(subset.Cancel, 645, 514, 88, 56)).toBe(true)
				expect(BuildUiState.modeBarRects(UI, { w = 1280, h = 720 }, {})).toEqual({})
			end
		)

		t.test(
			"줄이 화면보다 넓으면 버튼 너비를 줄여 여백 안에 넣는다(높이 유지)",
			function()
				local rects = BuildUiState.modeBarRects(UI, { w = 360, h = 640 }, NAMES)
				local width = (360 - 28 - 30) / 4
				expect(near(rects.Rotate, 14, 434, width, 56)).toBe(true)
				expect(near(rects.Cancel, 14 + 3 * (width + 10), 434, width, 56)).toBe(true)
				expect(rects.Cancel.x + rects.Cancel.w).toBeNear(360 - 14, 1e-6)
				expect(near(BuildUiState.modeBarRects(UI, { w = 382, h = 640 }, NAMES).Rotate, 0, 434, 88, 56)).toBe(
					true
				) -- 딱 맞으면 그대로
			end
		)

		t.test("막대 버튼끼리 겹치지 않는다(좁은 화면 포함)", function()
			for _, w in { 1280, 844, 667, 360, 320 } do
				local rects = BuildUiState.modeBarRects(UI, { w = w, h = 400 }, NAMES)
				for index = 2, #NAMES do
					local left, right = rects[NAMES[index - 1]], rects[NAMES[index]]
					expect(left.x + left.w <= right.x + 1e-6).toBe(true)
				end
			end
		end)

		t.test(
			"panelRect: 화면 가운데, 내용 높이 = 2×패딩 + 제목 + 메시지 + 줄들 + 안내 2줄 + 닫기 + 간격 4곳",
			function()
				local rect = BuildUiState.panelRect(UI, { w = 1280, h = 720 }, 3)
				expect(near(rect, 380, 84, 520, 552)).toBe(true) -- 28 + 56 + 36 + 284 + 36 + 56 + 56
				expect(near(BuildUiState.panelRect(UI, { w = 1280, h = 720 }, 0), 380, 226, 520, 268)).toBe(true)
				expect(BuildUiState.panelRect(UI, { w = 1280, h = 720 }, 1).h).toBe(28 + 56 + 36 + 88 + 36 + 56 + 56)
			end
		)

		t.test(
			"panelRect: 너비는 화면 - 2×패딩 으로, 높이는 화면 높이 × 최대 비율로 제한",
			function()
				local narrow = BuildUiState.panelRect(UI, { w = 360, h = 640 }, 3)
				expect(narrow.w).toBe(332)
				expect(narrow.x).toBe(14)
				local short = BuildUiState.panelRect(UI, { w = 844, h = 390 }, 3)
				expect(short.h).toBeNear(390 * 0.88, 1e-9)
				expect(short.y).toBeNear((390 - 390 * 0.88) / 2, 1e-9)
				expect(BuildUiState.panelRect(UI, { w = 20, h = 20 }, 3).w).toBe(0)
			end
		)

		t.test("panelRect: 줄 수가 음수·비유한이면 0 줄로 본다(소수는 내림)", function()
			local zero = BuildUiState.panelRect(UI, { w = 1280, h = 720 }, 0).h
			for _, count in { -1, 0 / 0, math.huge, "3" } do
				expect(BuildUiState.panelRect(UI, { w = 1280, h = 720 }, count).h).toBe(zero)
			end
			expect(BuildUiState.panelRect(UI, { w = 1280, h = 720 }, 2.9).h).toBe(
				BuildUiState.panelRect(UI, { w = 1280, h = 720 }, 2).h
			)
		end)

		t.test("실제 Ui.BuildMenu: 대표 화면에서 막대와 창이 화면 안에 들어온다", function()
			for _, screen in { { w = 1280, h = 720 }, { w = 360, h = 640 }, { w = 667, h = 375 }, { w = 844, h = 390 } } do
				local rects = BuildUiState.modeBarRects(Ui.BuildMenu, screen, NAMES)
				for _, rect in rects do
					expect(rect.x >= 0 and rect.x + rect.w <= screen.w and rect.y >= 0 and rect.y + rect.h <= screen.h).toBe(
						true
					)
					expect(rect.h >= 44).toBe(true)
				end
				local panel = BuildUiState.panelRect(Ui.BuildMenu, screen, #Registry.List)
				expect(
					panel.x >= 0 and panel.x + panel.w <= screen.w and panel.y >= 0 and panel.y + panel.h <= screen.h
				).toBe(true)
			end
		end)
	end)
end
