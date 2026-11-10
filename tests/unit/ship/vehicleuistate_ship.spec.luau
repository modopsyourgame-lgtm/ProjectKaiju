--!nonstrict
-- 7a단계 ship-logic: Logic/VehicleUiState.hudCompute 의 NavBlocked 문구(추가만). 계약: docs/stages/stage-7a.md §3.5·§9.2, 결정 D-174·D-184.
-- 사양 문장: "함선은 기준 미만 구간에 진입할 수 없다" — 막히면 6a 운전 HUD 속도 문구 뒤에 '항행 불가 구간' 경고가 붙고, 아니면 6a 와 완전히 같다.
return function(t)
	local expect = t.expect
	local State = t.load("shared/Logic/VehicleUiState")
	local Config = t.load("shared/Config/Vehicle")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local TableUtil = t.load("shared/Util/TableUtil")

	local V = Strings.Vehicle

	local function hudInput(extra)
		local data = {
			Role = "Driver",
			SpeedStuds = 12.4,
			Health = 450,
			MaxHealth = 600,
			IsTouch = false,
			Cfg = Config,
			Ui = Ui.VehicleHud,
			Strings = Strings,
		}
		for key, value in extra or {} do
			data[key] = if value == "<nil>" then nil else value
		end
		return data
	end

	local PLAIN = string.format(V.Speed, 12)

	t.describe("운전 HUD 항행 불가 경고(NavBlocked)", function()
		t.test(
			"NavBlocked = true 이면 속도 문구 뒤에 '항행 불가 구간' 경고가 붙는다(형식 = SpeedWithWarning)",
			function()
				local vm = State.hudCompute(hudInput({ NavBlocked = true }))
				expect(vm.SpeedText).toBe(string.format(V.SpeedWithWarning, PLAIN, V.ShipNavBlocked))
				expect(vm.SpeedText).toBe(PLAIN .. " · " .. V.ShipNavBlocked)
				expect(string.find(vm.SpeedText, V.ShipNavBlocked, 1, true)).never.toBeNil()
				expect(string.sub(vm.SpeedText, 1, #PLAIN)).toBe(PLAIN) -- 속도 문구가 앞
			end
		)

		t.test("NavBlocked 가 false·nil 이거나 true 가 아닌 값이면 6a 와 완전히 같다", function()
			local plain = State.hudCompute(hudInput())
			expect(plain.SpeedText).toBe(PLAIN)
			for _, value in { false, "<nil>", 1, "true", {} } do
				expect(State.hudCompute(hudInput({ NavBlocked = value }))).toEqual(plain)
			end
		end)

		t.test("경고는 속도 문구만 바꾼다(나머지 필드는 NavBlocked 와 무관)", function()
			local plain = State.hudCompute(hudInput())
			local blocked = State.hudCompute(hudInput({ NavBlocked = true }))
			for key, value in plain do
				if key ~= "SpeedText" then
					expect(blocked[key]).toEqual(value)
				end
			end
		end)

		t.test(
			"속도는 반올림·SpeedDisplayScale 이 그대로 적용된 문구 뒤에 붙고, 모르면 0 + 경고",
			function()
				local zero = State.hudCompute(hudInput({ SpeedStuds = "<nil>", NavBlocked = true }))
				expect(zero.SpeedText).toBe(
					string.format(V.SpeedWithWarning, string.format(V.Speed, 0), V.ShipNavBlocked)
				)
				local kmh = TableUtil.deepCopy(Config)
				kmh.Client.SpeedDisplayScale = 3.6
				local scaled = State.hudCompute(hudInput({ Cfg = kmh, SpeedStuds = 10, NavBlocked = true }))
				expect(scaled.SpeedText).toBe(
					string.format(V.SpeedWithWarning, string.format(V.Speed, 36), V.ShipNavBlocked)
				)
			end
		)

		t.test("보이지 않을 때(좌석이 아님)는 NavBlocked 여도 경고가 없다", function()
			local vm = State.hudCompute(hudInput({ Role = "<nil>", NavBlocked = true }))
			expect(vm.Visible).toBe(false)
			expect(vm.SpeedText).toBe(PLAIN)
		end)

		t.test(
			"승객석에서도 6a 처럼 계산한다(NavBlocked 는 컨트롤러가 운전자일 때만 넘긴다)",
			function()
				local vm = State.hudCompute(hudInput({ Role = "Passenger", NavBlocked = true }))
				expect(vm.SpeedText).toBe(string.format(V.SpeedWithWarning, PLAIN, V.ShipNavBlocked))
			end
		)

		t.test("두 문자열 키(SpeedWithWarning·ShipNavBlocked)는 NavBlocked 일 때만 필요하다", function()
			local stripped = TableUtil.deepCopy(Strings)
			stripped.Vehicle.SpeedWithWarning = nil
			stripped.Vehicle.ShipNavBlocked = nil
			expect(State.hudCompute(hudInput({ Strings = stripped })).SpeedText).toBe(PLAIN) -- 6a 입력은 그대로 통과
			expect(State.hudCompute(hudInput({ Strings = stripped, NavBlocked = false })).SpeedText).toBe(PLAIN)
			expect(function()
				State.hudCompute(hudInput({ Strings = stripped, NavBlocked = true }))
			end).toThrow("SpeedWithWarning")
			local noName = TableUtil.deepCopy(Strings)
			noName.Vehicle.ShipNavBlocked = 5
			expect(function()
				State.hudCompute(hudInput({ Strings = noName, NavBlocked = true }))
			end).toThrow("ShipNavBlocked")
		end)

		t.test("입력을 바꾸지 않고 결정적이다", function()
			local data = hudInput({ NavBlocked = true })
			local snapshot = TableUtil.deepCopy(data)
			local first = State.hudCompute(data)
			expect(data).toEqual(snapshot)
			expect(State.hudCompute(data)).toEqual(first)
		end)
	end)
end
