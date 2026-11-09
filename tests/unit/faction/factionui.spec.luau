--!nonstrict
-- FactionUiState(진영 선택 UI 상태 계산) 스펙. 시간과 집계는 값으로 넣어서 결정적으로 검사한다. 계약: docs/stages/stage-1.md §3.6
return function(t)
	local FactionUiState = t.load("shared/Logic/FactionUiState")
	local SpawnFlow = t.load("shared/Logic/SpawnFlow")
	local TableUtil = t.load("shared/Util/TableUtil")
	local Strings = t.load("shared/Config/Strings")
	local Factions = t.load("shared/Data/Factions")

	local NAN = 0 / 0
	local NIL = {} -- input() 에서 "이 필드를 nil 로 둔다" 를 뜻하는 표식(테이블 값으로는 nil 을 넣을 수 없어서)

	-- 기본 입력: 진영 미선택, 집계는 괴수 3/10, 군대 12/45, 민간인 45/45(가득 참)
	local function input(changes)
		local base = {
			Registry = Factions,
			Strings = Strings,
			Snapshot = {
				Seq = 1,
				Counts = { Monster = 3, Military = 12, Civilian = 45 },
				Caps = { Monster = 10, Military = 45, Civilian = 45 },
			},
			MyFaction = nil,
			Phase = nil,
			SpawnAt = 0,
			Now = 100,
			MenuOpen = false,
		}
		for key, value in changes or {} do
			if value == NIL then
				base[key] = nil
			else
				base[key] = value
			end
		end
		return base
	end

	local function snapshotWith(counts, caps)
		return { Seq = 1, Counts = counts, Caps = caps }
	end

	-- 진영 이름으로 버튼 모델을 찾는다
	local function buttonOf(view, faction)
		for _, button in view.Buttons do
			if button.Faction == faction then
				return button
			end
		end
		error("버튼이 없다: " .. faction, 2)
	end

	local function compute(changes)
		return FactionUiState.compute(input(changes))
	end

	t.describe("FactionUiState.countText", function()
		t.test("countText 는 'n/상한' 문자열", function()
			t.expect(FactionUiState.countText(3, 45)).toBe("3/45")
			t.expect(FactionUiState.countText(0, 10)).toBe("0/10")
			t.expect(FactionUiState.countText(45, 45)).toBe("45/45")
			t.expect(FactionUiState.countText(100, 100)).toBe("100/100")
			t.expect(FactionUiState.countText(0, 0)).toBe("0/0")
		end)

		t.test("소수는 내리고 숫자가 아니거나 유한하지 않으면 0 으로 표시한다", function()
			t.expect(FactionUiState.countText(2.9, 45.5)).toBe("2/45")
			t.expect(FactionUiState.countText(NAN, 45)).toBe("0/45")
			t.expect(FactionUiState.countText(3, math.huge)).toBe("3/0")
			t.expect(FactionUiState.countText(nil, nil)).toBe("0/0")
			t.expect(FactionUiState.countText("3", 45)).toBe("0/45")
		end)
	end)

	t.describe("FactionUiState.compute — 선택 화면", function()
		t.test("진영이 없으면 선택 화면이 열려 있고 닫을 수 없다", function()
			local view = compute()
			t.expect(view.MenuVisible).toBe(true)
			t.expect(view.CanClose).toBe(false)
			t.expect(view.Title).toBe(Strings.FactionSelect.Title)
			-- 진영을 고르기 전에는 '진영 변경' 버튼도, 전환 경고도 없다
			t.expect(view.ChangeButtonVisible).toBe(false)
			t.expect(view.ShowWarning).toBe(false)
		end)

		t.test("진영 선택 전에는 MenuOpen 값과 상관없이 선택 화면이 열려 있다", function()
			t.expect(compute({ MenuOpen = false }).MenuVisible).toBe(true)
			t.expect(compute({ MenuOpen = true }).MenuVisible).toBe(true)
			t.expect(compute({ MenuOpen = true }).CanClose).toBe(false)
		end)

		t.test(
			"진영이 있고 패널을 열지 않았으면 선택 화면은 숨고 '진영 변경' 버튼이 보인다",
			function()
				local view = compute({ MyFaction = "Military", MenuOpen = false })
				t.expect(view.MenuVisible).toBe(false)
				t.expect(view.CanClose).toBe(true)
				t.expect(view.ChangeButtonVisible).toBe(true)
				t.expect(view.ChangeButtonText).toBe(Strings.FactionSelect.ChangeButton)
			end
		)

		t.test("'진영 변경' 으로 패널을 열면 닫을 수 있고 전환 경고가 보인다", function()
			local view = compute({ MyFaction = "Military", MenuOpen = true })
			t.expect(view.MenuVisible).toBe(true)
			t.expect(view.CanClose).toBe(true)
			t.expect(view.ShowWarning).toBe(true)
			t.expect(view.WarningText).toBe(Strings.FactionSelect.SwitchWarning)
			t.expect(view.ChangeButtonVisible).toBe(false)
		end)

		t.test("진영 변경 버튼은 진영이 있고 패널이 닫혀 있을 때만", function()
			t.expect(compute({ MyFaction = NIL, MenuOpen = false }).ChangeButtonVisible).toBe(false)
			t.expect(compute({ MyFaction = NIL, MenuOpen = true }).ChangeButtonVisible).toBe(false)
			t.expect(compute({ MyFaction = "Civilian", MenuOpen = false }).ChangeButtonVisible).toBe(true)
			t.expect(compute({ MyFaction = "Civilian", MenuOpen = true }).ChangeButtonVisible).toBe(false)
		end)

		t.test("전환 경고는 이미 진영이 있을 때만", function()
			-- 진영 선택 전(첫 선택)에는 잃을 파밍 아이템이 없으므로 경고가 없다
			t.expect(compute({ MyFaction = NIL, MenuOpen = false }).ShowWarning).toBe(false)
			t.expect(compute({ MyFaction = NIL, MenuOpen = true }).ShowWarning).toBe(false)
			-- 진영이 있어도 패널이 닫혀 있으면 보일 곳이 없다
			t.expect(compute({ MyFaction = "Monster", MenuOpen = false }).ShowWarning).toBe(false)
			t.expect(compute({ MyFaction = "Monster", MenuOpen = true }).ShowWarning).toBe(true)
		end)

		t.test("제목과 경고 문구는 Config.Strings 에서 온다", function()
			local view = compute({ MyFaction = "Military", MenuOpen = true })
			t.expect(view.Title).never.toBe("")
			t.expect(view.WarningText).never.toBe("")
			local custom = { FactionSelect = { Title = "T", SwitchWarning = "W", ChangeButton = "C" } }
			local customView = compute({ Strings = custom, MyFaction = "Military", MenuOpen = true })
			t.expect(customView.Title).toBe("T")
			t.expect(customView.WarningText).toBe("W")
			t.expect(customView.ChangeButtonText).toBe("C")
		end)
	end)

	t.describe("FactionUiState.compute — 진영 버튼", function()
		t.test("버튼은 Data.Factions 순서", function()
			local view = compute()
			t.expect(#view.Buttons).toBe(#Factions.List)
			for index, faction in Factions.List do
				t.expect(view.Buttons[index].Faction).toBe(faction)
			end
			-- 레지스트리의 순서와 개수를 그대로 따른다
			local reordered = compute({ Registry = { List = { "Civilian", "Monster" } } })
			t.expect(#reordered.Buttons).toBe(2)
			t.expect(reordered.Buttons[1].Faction).toBe("Civilian")
			t.expect(reordered.Buttons[2].Faction).toBe("Monster")
		end)

		t.test("버튼의 이름·설명은 Config.Strings 의 진영 문자열이다", function()
			local view = compute()
			for _, faction in Factions.List do
				local button = buttonOf(view, faction)
				t.expect(button.Label).toBe(Strings.Faction[faction])
				t.expect(button.Desc).toBe(Strings.FactionDesc[faction])
			end
		end)

		t.test(
			"표시 이름이 Strings 에 없으면 진영 식별자를 그대로 보여 준다(빈 버튼 방지)",
			function()
				local view = compute({ Strings = { Faction = {} } })
				for _, faction in Factions.List do
					t.expect(buttonOf(view, faction).Label).toBe(faction)
					t.expect(buttonOf(view, faction).Desc).toBe("")
				end
			end
		)

		t.test("버튼에는 인원 'n/상한' 이 표시된다", function()
			local view = compute()
			t.expect(buttonOf(view, "Monster").CountText).toBe("3/10")
			t.expect(buttonOf(view, "Military").CountText).toBe("12/45")
			t.expect(buttonOf(view, "Civilian").CountText).toBe("45/45")
		end)

		t.test("스냅샷이 없으면 모든 버튼 비활성, 인원은 '-'", function()
			for _, mine in { NIL, "Military" } do
				local view = compute({ Snapshot = NIL, MyFaction = mine })
				for _, button in view.Buttons do
					t.expect(button.Enabled).toBe(false)
					t.expect(button.CountText).toBe("-")
					t.expect(button.IsFull).toBe(false)
				end
			end
		end)

		t.test("스냅샷에 상한이 없는 진영은 '-' 이고 비활성", function()
			local view = compute({
				Snapshot = snapshotWith({ Monster = 1, Military = 1 }, { Military = 45 }),
			})
			t.expect(buttonOf(view, "Monster").CountText).toBe("-")
			t.expect(buttonOf(view, "Monster").Enabled).toBe(false)
			t.expect(buttonOf(view, "Monster").IsFull).toBe(false)
			t.expect(buttonOf(view, "Military").CountText).toBe("1/45")
			t.expect(buttonOf(view, "Military").Enabled).toBe(true)
			t.expect(buttonOf(view, "Civilian").CountText).toBe("-")
		end)

		t.test("현재 진영 버튼은 비활성이고 현재 표시", function()
			local view = compute({ MyFaction = "Military" })
			local current = buttonOf(view, "Military")
			t.expect(current.IsCurrent).toBe(true)
			t.expect(current.Enabled).toBe(false)
			t.expect(current.Hint).toBe(Strings.FactionSelect.CurrentMarker)
			t.expect(current.CountText).toBe("12/45")
			-- 다른 진영은 현재가 아니다
			t.expect(buttonOf(view, "Monster").IsCurrent).toBe(false)
			t.expect(buttonOf(view, "Monster").Enabled).toBe(true)
			t.expect(buttonOf(view, "Monster").Hint).toBe("")
		end)

		t.test("꽉 찬 진영 버튼은 비활성", function()
			local view = compute()
			local full = buttonOf(view, "Civilian")
			t.expect(full.IsFull).toBe(true)
			t.expect(full.Enabled).toBe(false)
			t.expect(full.Hint).toBe(Strings.FactionSelect.FullMarker)
			-- 자리가 남은 진영은 누를 수 있다
			t.expect(buttonOf(view, "Monster").IsFull).toBe(false)
			t.expect(buttonOf(view, "Monster").Enabled).toBe(true)
			t.expect(buttonOf(view, "Military").Enabled).toBe(true)
		end)

		t.test("현재 진영이 꽉 차 있으면 가득 참보다 현재 표시가 먼저다", function()
			local view = compute({ MyFaction = "Civilian" })
			local button = buttonOf(view, "Civilian")
			t.expect(button.IsFull).toBe(true)
			t.expect(button.IsCurrent).toBe(true)
			t.expect(button.Enabled).toBe(false)
			t.expect(button.Hint).toBe(Strings.FactionSelect.CurrentMarker)
		end)

		t.test("마지막 한 자리: 44/45 는 활성, 45/45 는 비활성, 초과(46/45)도 비활성", function()
			local function militaryButton(count)
				local view = compute({ Snapshot = snapshotWith({ Military = count }, { Military = 45 }) })
				return buttonOf(view, "Military")
			end
			t.expect(militaryButton(44).Enabled).toBe(true)
			t.expect(militaryButton(44).IsFull).toBe(false)
			t.expect(militaryButton(45).Enabled).toBe(false)
			t.expect(militaryButton(45).IsFull).toBe(true)
			t.expect(militaryButton(46).Enabled).toBe(false)
			t.expect(militaryButton(46).IsFull).toBe(true)
			t.expect(militaryButton(46).CountText).toBe("46/45")
		end)

		t.test("상한이 0 인 진영은 0/0 이고 가득 찬 것으로 본다", function()
			local view = compute({ Snapshot = snapshotWith({}, { Monster = 0, Military = 45, Civilian = 45 }) })
			local button = buttonOf(view, "Monster")
			t.expect(button.CountText).toBe("0/0")
			t.expect(button.IsFull).toBe(true)
			t.expect(button.Enabled).toBe(false)
		end)

		t.test("인원 집계에 없는 진영은 0 명으로 센다", function()
			local view = compute({ Snapshot = snapshotWith({}, { Monster = 10, Military = 45, Civilian = 45 }) })
			for _, button in view.Buttons do
				t.expect(button.IsFull).toBe(false)
				t.expect(button.Enabled).toBe(true)
			end
			t.expect(buttonOf(view, "Monster").CountText).toBe("0/10")
		end)

		t.test("진영을 고르기 전에는 자리가 있는 진영 모두 누를 수 있다", function()
			local view = compute({
				Snapshot = snapshotWith({ Monster = 0, Military = 0, Civilian = 0 }, {
					Monster = 10,
					Military = 45,
					Civilian = 45,
				}),
			})
			for _, button in view.Buttons do
				t.expect(button.Enabled).toBe(true)
				t.expect(button.IsCurrent).toBe(false)
			end
		end)

		t.test("스냅샷이 아직 없어도 내 진영 표시는 나온다", function()
			local view = compute({ Snapshot = NIL, MyFaction = "Monster" })
			t.expect(buttonOf(view, "Monster").IsCurrent).toBe(true)
			t.expect(buttonOf(view, "Monster").Hint).toBe(Strings.FactionSelect.CurrentMarker)
			t.expect(buttonOf(view, "Monster").Enabled).toBe(false)
			t.expect(buttonOf(view, "Military").IsCurrent).toBe(false)
		end)
	end)

	t.describe("FactionUiState.compute — 카운트다운", function()
		t.test("부활 대기 중 '부활까지 n초'", function()
			local view = compute({ MyFaction = "Military", Phase = "Dead", SpawnAt = 115, Now = 100 })
			t.expect(view.CountdownVisible).toBe(true)
			t.expect(view.CountdownText).toBe(string.format(Strings.Countdown.Respawn, 15))
			t.expect(view.CountdownText).toContain("15")
			local later = compute({ MyFaction = "Military", Phase = "Dead", SpawnAt = 115, Now = 101 })
			t.expect(later.CountdownText).toBe(string.format(Strings.Countdown.Respawn, 14))
		end)

		t.test("전환 중 '진영 전환 중… n초'", function()
			local view = compute({ MyFaction = "Civilian", Phase = "Switching", SpawnAt = 106, Now = 100 })
			t.expect(view.CountdownVisible).toBe(true)
			t.expect(view.CountdownText).toBe(string.format(Strings.Countdown.Switching, 6))
		end)

		t.test("최초 투입 대기(Joining)에도 카운트다운이 보인다", function()
			local view = compute({ MyFaction = "Military", Phase = "Joining", SpawnAt = 103, Now = 100 })
			t.expect(view.CountdownVisible).toBe(true)
			t.expect(view.CountdownText).toBe(string.format(Strings.Countdown.Joining, 3))
		end)

		t.test("살아 있으면 카운트다운 없음", function()
			for _, phase in { "Alive", "Spawning", "Unselected" } do
				-- SpawnAt 이 미래여도 대기 단계가 아니면 보이지 않는다
				local view = compute({ MyFaction = "Military", Phase = phase, SpawnAt = 115, Now = 100 })
				t.expect(view.CountdownVisible).toBe(false)
				t.expect(view.CountdownText).toBe("")
			end
			local noPhase = compute({ MyFaction = "Military", Phase = NIL, SpawnAt = 115, Now = 100 })
			t.expect(noPhase.CountdownVisible).toBe(false)
			t.expect(noPhase.CountdownText).toBe("")
		end)

		t.test("남은 시간이 0 이면 숨김", function()
			for _, now in { 115, 115.5, 200 } do
				local view = compute({ MyFaction = "Military", Phase = "Dead", SpawnAt = 115, Now = now })
				t.expect(view.CountdownVisible).toBe(false)
				t.expect(view.CountdownText).toBe("")
			end
		end)

		t.test("남은 시간은 올림해서 센다(0.2초 남으면 1초)", function()
			local almost = compute({ Phase = "Dead", SpawnAt = 115, Now = 114.8 })
			t.expect(almost.CountdownText).toBe(string.format(Strings.Countdown.Respawn, 1))
			local half = compute({ Phase = "Dead", SpawnAt = 115, Now = 100.5 })
			t.expect(half.CountdownText).toBe(string.format(Strings.Countdown.Respawn, 15))
		end)

		t.test(
			"부동소수 오차로 한 칸 튀지 않는다(남은 14.0000001 → 14초, 남은 1e-7 → 숨김)",
			function()
				local view = compute({ Phase = "Dead", SpawnAt = 114.0000001, Now = 100 })
				t.expect(view.CountdownText).toBe(string.format(Strings.Countdown.Respawn, 14))
				local tiny = compute({ Phase = "Dead", SpawnAt = 100.0000001, Now = 100 })
				t.expect(tiny.CountdownVisible).toBe(false)
			end
		)

		t.test("서버 시각처럼 큰 소수 시각에서도 올림 표시가 맞다", function()
			local now = 1731172800.123
			local view = compute({ Phase = "Dead", SpawnAt = now + 15, Now = now })
			t.expect(view.CountdownText).toBe(string.format(Strings.Countdown.Respawn, 15))
			local last = compute({ Phase = "Dead", SpawnAt = now + 15, Now = now + 14.5 })
			t.expect(last.CountdownText).toBe(string.format(Strings.Countdown.Respawn, 1))
		end)

		t.test("카운트다운은 대기 단계에서만 보인다(SpawnFlow.isWaiting 과 일치)", function()
			for phase in SpawnFlow.Phase do
				local view = compute({ MyFaction = "Military", Phase = phase, SpawnAt = 110, Now = 100 })
				local waiting = SpawnFlow.isWaiting({ Phase = phase })
				if view.CountdownVisible ~= waiting then
					error(
						string.format(
							"%s: 카운트다운 표시 %s, isWaiting %s",
							phase,
							tostring(view.CountdownVisible),
							tostring(waiting)
						),
						0
					)
				end
			end
		end)

		t.test("카운트다운은 선택 패널의 열림 여부와 무관하다", function()
			for _, open in { false, true } do
				local view =
					compute({ MyFaction = "Military", MenuOpen = open, Phase = "Dead", SpawnAt = 115, Now = 100 })
				t.expect(view.CountdownVisible).toBe(true)
			end
		end)

		t.test("SpawnAt/Now 가 비정상이면(Attribute 가 아직 없음) 오류 없이 숨긴다", function()
			t.expect(compute({ Phase = "Dead", SpawnAt = NIL }).CountdownVisible).toBe(false)
			t.expect(compute({ Phase = "Dead", SpawnAt = NAN }).CountdownVisible).toBe(false)
			t.expect(compute({ Phase = "Dead", SpawnAt = 115, Now = NIL }).CountdownVisible).toBe(false)
			t.expect(compute({ Phase = "Dead", SpawnAt = math.huge, Now = 100 }).CountdownVisible).toBe(false)
		end)
	end)

	t.describe("FactionUiState.countdownText", function()
		t.test("부활 대기 중 '부활까지 n초', 전환 중 '진영 전환 중… n초'", function()
			t.expect(FactionUiState.countdownText(Strings, "Dead", 14))
				.toBe(string.format(Strings.Countdown.Respawn, 14))
			t.expect(FactionUiState.countdownText(Strings, "Switching", 9))
				.toBe(string.format(Strings.Countdown.Switching, 9))
			t.expect(FactionUiState.countdownText(Strings, "Joining", 2))
				.toBe(string.format(Strings.Countdown.Joining, 2))
		end)

		t.test("남은 초가 문구에 들어간다", function()
			t.expect(FactionUiState.countdownText(Strings, "Dead", 14)).toContain("14")
			t.expect(FactionUiState.countdownText(Strings, "Switching", 9)).toContain("9")
		end)

		t.test("Strings 의 형식을 그대로 쓴다(하드코딩 없음)", function()
			local custom = { Countdown = { Respawn = "R%d", Switching = "S%d", Joining = "J%d" } }
			t.expect(FactionUiState.countdownText(custom, "Dead", 7)).toBe("R7")
			t.expect(FactionUiState.countdownText(custom, "Switching", 7)).toBe("S7")
			t.expect(FactionUiState.countdownText(custom, "Joining", 7)).toBe("J7")
		end)

		t.test("남은 시간이 0 이하이거나 숫자가 아니면 빈 문자열", function()
			for _, seconds in { 0, -1, -0.5, NAN, -math.huge, math.huge } do
				t.expect(FactionUiState.countdownText(Strings, "Dead", seconds)).toBe("")
			end
		end)

		t.test("대기 단계가 아니면 빈 문자열(살아 있으면 카운트다운 없음)", function()
			for _, phase in { "Alive", "Spawning", "Unselected", "dead", "Unknown", "" } do
				t.expect(FactionUiState.countdownText(Strings, phase, 10)).toBe("")
			end
			t.expect(FactionUiState.countdownText(Strings, nil, 10)).toBe("")
		end)

		t.test("Strings 에 형식이 없으면 빈 문자열(오류 아님)", function()
			t.expect(FactionUiState.countdownText({}, "Dead", 10)).toBe("")
			t.expect(FactionUiState.countdownText({ Countdown = {} }, "Dead", 10)).toBe("")
			t.expect(FactionUiState.countdownText({ Countdown = { Respawn = 5 } }, "Dead", 10)).toBe("")
			t.expect(FactionUiState.countdownText(nil, "Dead", 10)).toBe("")
		end)
	end)

	t.describe("FactionUiState.messageFor", function()
		t.test("서버 응답 코드마다 Strings.SelectResult 의 메시지", function()
			for _, code in { "Same", "Full", "Invalid", "Throttled" } do
				local message = FactionUiState.messageFor(Strings, code)
				t.expect(message).toBe(Strings.SelectResult[code])
				t.expect(message).never.toBe("")
			end
			-- 성공(Ok)은 보여 줄 메시지가 없다
			t.expect(FactionUiState.messageFor(Strings, "Ok")).toBe("")
		end)

		t.test("알 수 없는 코드/nil 이면 빈 문자열", function()
			t.expect(FactionUiState.messageFor(Strings, "Nope")).toBe("")
			t.expect(FactionUiState.messageFor(Strings, "")).toBe("")
			t.expect(FactionUiState.messageFor(Strings, nil)).toBe("")
			-- 코드는 대소문자를 구분한다
			t.expect(FactionUiState.messageFor(Strings, "full")).toBe("")
		end)

		t.test("Strings.SelectResult 가 없어도 오류 없이 빈 문자열", function()
			t.expect(FactionUiState.messageFor({}, "Full")).toBe("")
			t.expect(FactionUiState.messageFor(nil, "Full")).toBe("")
			t.expect(FactionUiState.messageFor({ SelectResult = { Full = 5 } }, "Full")).toBe("")
		end)

		t.test("Strings 의 메시지를 그대로 쓴다(하드코딩 없음)", function()
			local custom = { SelectResult = { Full = "꽉 참!", Throttled = "천천히" } }
			t.expect(FactionUiState.messageFor(custom, "Full")).toBe("꽉 참!")
			t.expect(FactionUiState.messageFor(custom, "Throttled")).toBe("천천히")
		end)
	end)

	t.describe("FactionUiState.mergeSnapshot", function()
		local function snapshot(seq, military)
			return {
				Seq = seq,
				Counts = { Monster = 1, Military = military or 2, Civilian = 3 },
				Caps = { Monster = 10, Military = 45, Civilian = 45 },
			}
		end

		t.test("mergeSnapshot: 더 큰 Seq 만 채택", function()
			local current = snapshot(5)
			local merged = FactionUiState.mergeSnapshot(current, snapshot(6, 20))
			t.expect(merged.Seq).toBe(6)
			t.expect(merged.Counts.Military).toBe(20)
			t.expect(rawequal(merged, current)).toBe(false)
			-- 아주 큰 건너뛰기도 채택
			t.expect(FactionUiState.mergeSnapshot(current, snapshot(1000)).Seq).toBe(1000)
		end)

		t.test("낡은·같은 Seq 무시", function()
			local current = snapshot(5)
			t.expect(rawequal(FactionUiState.mergeSnapshot(current, snapshot(5, 99)), current)).toBe(true)
			t.expect(rawequal(FactionUiState.mergeSnapshot(current, snapshot(4, 99)), current)).toBe(true)
			t.expect(rawequal(FactionUiState.mergeSnapshot(current, snapshot(-1, 99)), current)).toBe(true)
			t.expect(current.Counts.Military).toBe(2)
		end)

		t.test("현재가 nil 이면 채택", function()
			local merged = FactionUiState.mergeSnapshot(nil, snapshot(3))
			t.expect(merged).toEqual(snapshot(3))
			-- 서버 시작 직후의 Seq 0 도 받는다
			t.expect(FactionUiState.mergeSnapshot(nil, snapshot(0)).Seq).toBe(0)
		end)

		t.test("형식이 틀린 값 무시", function()
			local frozen = TableUtil.deepFreeze(TableUtil.deepCopy(snapshot(5)))
			local invalid = {
				"문자열",
				5,
				true,
				{},
				{ Seq = 6 },
				{ Seq = 6, Counts = {} },
				{ Seq = 6, Caps = {} },
				{ Seq = 6, Counts = 5, Caps = {} },
				{ Seq = 6, Counts = {}, Caps = "x" },
				{ Seq = "6", Counts = {}, Caps = {} },
				{ Seq = NAN, Counts = {}, Caps = {} },
				{ Seq = math.huge, Counts = {}, Caps = {} },
				{ Seq = 6, Counts = { Monster = "3" }, Caps = {} },
				{ Seq = 6, Counts = {}, Caps = { Monster = true } },
				{ Seq = 6, Counts = { Monster = NAN }, Caps = {} },
				{ Seq = 6, Counts = {}, Caps = { Monster = math.huge } },
				{ Seq = 6, Counts = { 1, 2, 3 }, Caps = {} }, -- 배열(키가 문자열이 아님)
			}
			for index, value in invalid do
				-- 현재 값이 있으면 그대로, 없으면 nil
				if not rawequal(FactionUiState.mergeSnapshot(frozen, value), frozen) then
					error(string.format("잘못된 값 #%d 를 채택했다", index), 0)
				end
				if FactionUiState.mergeSnapshot(nil, value) ~= nil then
					error(string.format("잘못된 값 #%d 를 현재가 nil 일 때 채택했다", index), 0)
				end
			end
			t.expect(FactionUiState.mergeSnapshot(frozen, nil)).toBe(frozen)
			t.expect(FactionUiState.mergeSnapshot(nil, nil)).toBeNil()
		end)

		t.test("함수나 스레드 같은 다른 타입의 incoming 도 오류 없이 무시", function()
			local current = snapshot(5)
			t.expect(FactionUiState.mergeSnapshot(current, function() end)).toBe(current)
			t.expect(FactionUiState.mergeSnapshot(current, coroutine.create(function() end))).toBe(current)
		end)

		t.test("채택한 값은 복사본이다(원본과 서로 영향이 없다)", function()
			local incoming = snapshot(7)
			local merged = FactionUiState.mergeSnapshot(nil, incoming)
			t.expect(rawequal(merged, incoming)).toBe(false)
			t.expect(rawequal(merged.Counts, incoming.Counts)).toBe(false)
			t.expect(rawequal(merged.Caps, incoming.Caps)).toBe(false)
			-- 원본을 나중에 바꿔도 결과는 그대로
			incoming.Counts.Military = 999
			incoming.Seq = 123
			t.expect(merged.Counts.Military).toBe(2)
			t.expect(merged.Seq).toBe(7)
			-- 결과를 바꿔도 원본은 그대로
			merged.Caps.Monster = 0
			t.expect(incoming.Caps.Monster).toBe(10)
		end)

		t.test("freeze 한 입력도 처리하고 입력을 바꾸지 않는다", function()
			local current = TableUtil.deepFreeze(snapshot(5))
			local incoming = TableUtil.deepFreeze(snapshot(6, 11))
			local merged = FactionUiState.mergeSnapshot(current, incoming)
			t.expect(merged.Seq).toBe(6)
			t.expect(merged.Counts.Military).toBe(11)
			t.expect(current).toEqual(snapshot(5))
			t.expect(incoming).toEqual(snapshot(6, 11))
		end)

		t.test("Seq, Counts, Caps 만 남긴다(그 밖의 필드는 버린다)", function()
			local incoming = snapshot(2)
			incoming.Extra = "무시"
			local merged = FactionUiState.mergeSnapshot(nil, incoming)
			t.expect(merged.Extra).toBeNil()
			t.expect(merged).toEqual(snapshot(2))
		end)

		t.test("방송과 응답의 도착 순서가 뒤바뀌어도 가장 큰 Seq 로 수렴한다", function()
			local orders = {
				{ 1, 2, 3 },
				{ 1, 3, 2 },
				{ 2, 1, 3 },
				{ 2, 3, 1 },
				{ 3, 1, 2 },
				{ 3, 2, 1 },
			}
			for _, order in orders do
				local current = nil
				for _, seq in order do
					current = FactionUiState.mergeSnapshot(current, snapshot(seq, seq * 10))
				end
				t.expect(current.Seq).toBe(3)
				t.expect(current.Counts.Military).toBe(30)
			end
		end)

		t.test("같은 방송이 여러 번 와도 결과는 같다(멱등)", function()
			local once = FactionUiState.mergeSnapshot(nil, snapshot(4))
			local twice = FactionUiState.mergeSnapshot(once, snapshot(4))
			t.expect(rawequal(twice, once)).toBe(true)
		end)

		t.test("현재 값의 Seq 가 비정상이면 새 값을 받는다", function()
			local broken = { Counts = {}, Caps = {} }
			t.expect(FactionUiState.mergeSnapshot(broken, snapshot(1)).Seq).toBe(1)
		end)

		t.test("병합한 집계가 compute 의 버튼에 그대로 반영된다", function()
			local merged = FactionUiState.mergeSnapshot(nil, {
				Seq = 1,
				Counts = { Monster = 10, Military = 5, Civilian = 0 },
				Caps = { Monster = 10, Military = 45, Civilian = 45 },
			})
			local view = compute({ Snapshot = merged })
			t.expect(buttonOf(view, "Monster").IsFull).toBe(true)
			t.expect(buttonOf(view, "Monster").Enabled).toBe(false)
			t.expect(buttonOf(view, "Military").CountText).toBe("5/45")
			t.expect(buttonOf(view, "Civilian").Enabled).toBe(true)
		end)
	end)

	t.describe("FactionUiState.compute — 안전성", function()
		t.test("입력을 바꾸지 않는다(freeze 한 입력 허용)", function()
			local frozen = TableUtil.deepFreeze(TableUtil.deepCopy(input({ MyFaction = "Military", MenuOpen = true })))
			local before = TableUtil.deepCopy(frozen)
			FactionUiState.compute(frozen)
			t.expect(frozen).toEqual(before)
		end)

		t.test("호출할 때마다 새 ViewModel 을 만든다(입력 테이블과 공유하지 않는다)", function()
			local snapshotInput = input()
			local a = FactionUiState.compute(snapshotInput)
			local b = FactionUiState.compute(snapshotInput)
			t.expect(a).toEqual(b)
			t.expect(rawequal(a, b)).toBe(false)
			t.expect(rawequal(a.Buttons, b.Buttons)).toBe(false)
			t.expect(rawequal(a.Buttons[1], b.Buttons[1])).toBe(false)
		end)

		t.test("Strings 가 비어 있어도 오류 없이 빈 문자열로 채운다", function()
			local view =
				compute({ Strings = {}, MyFaction = "Military", MenuOpen = true, Phase = "Dead", SpawnAt = 115 })
			t.expect(view.Title).toBe("")
			t.expect(view.WarningText).toBe("")
			t.expect(view.ChangeButtonText).toBe("")
			t.expect(view.CountdownText).toBe("")
			t.expect(view.CountdownVisible).toBe(false)
			t.expect(#view.Buttons).toBe(#Factions.List)
		end)

		t.test("MenuOpen 이 nil 이어도 닫힌 것으로 본다", function()
			local view = compute({ MyFaction = "Military", MenuOpen = NIL })
			t.expect(view.MenuVisible).toBe(false)
			t.expect(view.ChangeButtonVisible).toBe(true)
		end)

		t.test("같은 입력은 같은 결과(결정적)", function()
			local changes = { MyFaction = "Monster", MenuOpen = true, Phase = "Switching", SpawnAt = 120, Now = 101.5 }
			t.expect(compute(changes)).toEqual(compute(changes))
		end)
	end)
end
