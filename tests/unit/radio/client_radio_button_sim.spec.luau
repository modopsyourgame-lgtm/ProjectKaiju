--!nonstrict
-- 11단계 무전 버튼(Controllers/RadioController + Ui/RadioButtonView) 시뮬레이션 스펙. 계약: docs/stages/stage-11.md §3.8·§6·§9.2, 결정 D-299·D-300.
-- 사양: "PC 와 모바일 모두 지원(무전 송신 버튼 포함)", "무전 송신 키를 누르는 동안만 ... 전달한다", "서버 권한".
-- 진짜 컨트롤러·View·순수 규칙을 ClientWorld(opts.radio)의 가짜 Roblox 세계에서 실행한다(시간은 world.step 의 가짜 시계, 서버 응답은 world.setRadioSnapshot).
-- 확인하는 것: 버튼은 서 있을 때(Alive)·스냅샷이 있을 때만 보임 · 짧게 누르면 패널·길게 누르면 송신 시작 · 뗌에 송신 정지(버튼 밖에서 떼도) · 패널이 열리거나 단계가 바뀌면 취소 ·
--   PC 키(H 패널, Z 누르는 동안 송신)의 입력 거름 · 송신 의도는 Radio.Transmit 불리언뿐 · Heartbeat 는 누르는 동안만 · ResetOnSpawn=false · 정리.
-- 확인하지 못하는 것: 실제 터치·렌더링 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Radio = t.load("shared/Config/Radio")
	local Strings = t.load("shared/Config/Strings")

	local BUTTON_GUI, PANEL_GUI = "RadioButton", "RadioPanel"
	local HOLD = Radio.Client.TouchHoldSeconds
	local TEXT = Strings.Radio

	-- o = { touch, screen, faction, phase, snapshot(덮어쓸 필드), noSnapshot }
	local function newWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "RadioController" },
			radio = true,
			projectile = true, -- GuiObject InputBegan/InputEnded 와 world.pressButton/releaseButton
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touch,
		})
		world.player.UserId = 7
		world.setRadioFaction(o.faction or "Civilian")
		world.setRadioPhase(o.phase or "Alive")
		if o.noSnapshot then
			world.setRadioSnapshot(false)
		else
			local fields =
				{ Faction = o.faction or "Civilian", Frequency = 300, FrequencyCount = 2, Target = "Frequency" }
			for key, value in o.snapshot or {} do
				fields[key] = value
			end
			world.setRadioSnapshot(world.radioSnapshot(fields))
		end
		world.boot()
		return world
	end

	local function button(world)
		return world.get(BUTTON_GUI, "Button")
	end

	local function panelOpen(world)
		return world.get(PANEL_GUI, "Backdrop").Visible
	end

	local function controller(world)
		return world.controllers.RadioController
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
	end

	t.describe("버튼 보임", function()
		t.test(
			"서 있고(Alive) 스냅샷이 있으면 보이고 PC 는 주파수 글자·터치는 기본 글자",
			function()
				local pc = newWorld()
				expect(button(pc).Visible).toBe(true)
				expect(button(pc).Text).toBe(string.format(TEXT.ButtonTextPc, 300))
				local touch = newWorld({ touch = true })
				expect(button(touch).Visible).toBe(true)
				expect(button(touch).Text).toBe(TEXT.ButtonText)
				noProblems(pc)
			end
		)

		t.test("서 있지 않으면(Dead·Spawning) 보이지 않는다", function()
			for _, phase in { "Dead", "Spawning", "Joining", "Switching" } do
				local world = newWorld({ phase = phase })
				expect(button(world).Visible).toBe(false)
			end
		end)

		t.test("스냅샷을 받기 전에는 보이지 않고, Radio.State 가 오면 보인다", function()
			local world = newWorld({ noSnapshot = true })
			expect(button(world).Visible).toBe(false)
			world.fireRadioState(world.radioSnapshot({ Frequency = 300, Target = "Frequency" }))
			expect(button(world).Visible).toBe(true)
		end)

		t.test(
			"괴수(무전 없음)는 스냅샷이 nil 이라 보이지 않고 진영이 바뀌면 낡은 스냅샷은 숨는다",
			function()
				local monster = newWorld({ faction = "Monster", noSnapshot = true })
				expect(button(monster).Visible).toBe(false)
				local world = newWorld()
				expect(button(world).Visible).toBe(true)
				world.setRadioFaction("Monster") -- 새 스냅샷이 오기 전: 이전 진영의 스냅샷으로 보이면 안 된다
				expect(button(world).Visible).toBe(false)
			end
		)

		t.test("상태 글자색: 송신 중·채널 없음·음성 없음", function()
			local world = newWorld()
			local idle = button(world).BackgroundColor3
			world.fireRadioState(world.radioSnapshot({ Frequency = 300, Target = "Frequency", Transmitting = true }))
			expect(button(world).Text).toBe(TEXT.ButtonTalking)
			expect(button(world).BackgroundColor3).never.toBe(idle)
			world.fireRadioState(world.radioSnapshot({ Voice = "No", Frequency = 300, Target = "Frequency" }))
			expect(button(world).Text).toBe(TEXT.ButtonNoVoice)
			world.fireRadioState(world.radioSnapshot({}))
			expect(button(world).BackgroundColor3).never.toBe(idle)
		end)
	end)

	t.describe("짧게 누르면 패널 · 길게 누르면 송신(D-300)", function()
		t.test("누르자마자 떼면 패널이 열리고 송신은 없다", function()
			local world = newWorld()
			local input = world.pressButton(button(world))
			expect(controller(world).getState().Ticking).toBe(true)
			world.releaseButton(button(world), input)
			expect(panelOpen(world)).toBe(true)
			expect(controller(world).getState().Open).toBe(true)
			expect(world.radioTransmits()).toEqual({})
			expect(controller(world).getState().Ticking).toBe(false)
			noProblems(world)
		end)

		t.test(
			"TouchHoldSeconds 보다 짧게 누르고 있다 떼도 패널이다(한 틱 짧게 = 경계 아래)",
			function()
				local world = newWorld()
				local input = world.pressButton(button(world))
				world.step(HOLD - 0.1)
				expect(world.radioTransmits()).toEqual({})
				world.releaseButton(button(world), input)
				expect(panelOpen(world)).toBe(true)
				expect(world.radioTransmits()).toEqual({})
			end
		)

		t.test(
			"TouchHoldSeconds 이상 누르고 있으면 송신 시작(true 한 번), 떼면 정지(false)",
			function()
				local world = newWorld()
				local input = world.pressButton(button(world))
				world.step(HOLD + 0.2)
				expect(world.radioTransmits()).toEqual({ true })
				expect(controller(world).getState().Ticking).toBe(false) -- 시작된 뒤에는 Heartbeat 가 필요 없다
				world.step(2)
				expect(world.radioTransmits()).toEqual({ true }) -- 반복해서 보내지 않는다
				world.releaseButton(button(world), input)
				expect(world.radioTransmits()).toEqual({ true, false })
				expect(panelOpen(world)).toBe(false) -- 길게 누른 입력은 패널을 열지 않는다
				noProblems(world)
			end
		)

		t.test(
			"손가락이 버튼 밖으로 나가 거기서 떼어도(같은 입력의 끝) 송신이 멈춘다",
			function()
				local world = newWorld({ touch = true })
				local input = world.pressButton(button(world))
				world.step(HOLD + 0.2)
				expect(world.radioTransmits()).toEqual({ true })
				-- 버튼의 InputEnded 없이 UserInputService.InputEnded 만 온다(releaseButton 은 둘 다 쏜다. 버튼 쪽은 View 가 쓰지 않는다)
				world.releaseButton(button(world), input)
				expect(world.radioTransmits()).toEqual({ true, false })
			end
		)

		t.test("hold 를 넘겨 누르다 TalkStart 전에 뗀 입력은 패널도 송신도 아니다", function()
			local world = newWorld()
			local input = world.pressButton(button(world))
			-- Heartbeat 를 거치지 않고 시계만 흘린다: 다음 프레임의 Tick 이 오기 전에 뗀 경우
			world.now = world.now + HOLD + 1
			world.releaseButton(button(world), input)
			expect(panelOpen(world)).toBe(false)
			expect(world.radioTransmits()).toEqual({})
		end)

		t.test("연속으로 두 번 짧게 누르면 패널이 열렸다 닫힌다", function()
			local world = newWorld()
			for _, expected in { true, false } do
				if expected == false then
					-- 열린 패널은 막이 가리지만 버튼 시그널은 같은 View 에서 직접 낼 수 있다(패널 위에서는 닫기 버튼을 쓴다)
					world.click(world.get(PANEL_GUI, "Close"))
				else
					world.releaseButton(button(world), world.pressButton(button(world)))
				end
				expect(panelOpen(world)).toBe(expected)
			end
		end)

		t.test("패널이 열려 있으면 버튼 누름은 무시된다(송신 시작 없음)", function()
			local world = newWorld()
			world.releaseButton(button(world), world.pressButton(button(world)))
			expect(panelOpen(world)).toBe(true)
			world.pressButton(button(world))
			world.step(HOLD + 0.5)
			expect(world.radioTransmits()).toEqual({})
		end)

		t.test("송신 중에 서버 스냅샷이 와도 제스처가 끊기지 않는다", function()
			local world = newWorld()
			local input = world.pressButton(button(world))
			world.step(HOLD + 0.2)
			world.fireRadioState(world.radioSnapshot({ Frequency = 300, Target = "Frequency", Transmitting = true }))
			expect(world.radioTransmits()).toEqual({ true })
			world.releaseButton(button(world), input)
			expect(world.radioTransmits()).toEqual({ true, false })
		end)
	end)

	t.describe("취소", function()
		t.test("송신 중에 서 있지 않게 되면(사망) 송신을 끝내고 버튼이 숨는다", function()
			local world = newWorld()
			local input = world.pressButton(button(world))
			world.step(HOLD + 0.2)
			world.setRadioPhase("Dead")
			expect(world.radioTransmits()).toEqual({ true, false })
			expect(button(world).Visible).toBe(false)
			world.releaseButton(button(world), input) -- 이미 끝난 눌림의 뗌: 아무 일도 없다
			expect(world.radioTransmits()).toEqual({ true, false })
			expect(panelOpen(world)).toBe(false)
		end)

		t.test("누르는 중(아직 송신 전)에 사망해도 뗌이 패널을 열지 않는다", function()
			local world = newWorld()
			local input = world.pressButton(button(world))
			world.setRadioPhase("Dead")
			world.releaseButton(button(world), input)
			expect(panelOpen(world)).toBe(false)
			expect(controller(world).getState().Ticking).toBe(false)
			expect(world.radioTransmits()).toEqual({})
		end)

		t.test("열린 패널은 서 있지 않게 되면 닫힌다", function()
			local world = newWorld()
			world.releaseButton(button(world), world.pressButton(button(world)))
			expect(panelOpen(world)).toBe(true)
			world.setRadioPhase("Dead")
			expect(panelOpen(world)).toBe(false)
			expect(controller(world).getState().Open).toBe(false)
		end)

		t.test("보이지 않는 동안(스냅샷 없음) 버튼 누름은 무시된다", function()
			local world = newWorld({ noSnapshot = true })
			world.pressButton(button(world))
			world.step(HOLD + 0.5)
			expect(world.radioTransmits()).toEqual({})
			expect(controller(world).getState().Ticking).toBe(false)
		end)
	end)

	t.describe("PC 키", function()
		t.test(
			"TalkKey(Z) 를 누르는 동안만 송신: 눌림 true · 뗌 false(제스처·길이 없이 직접)",
			function()
				local world = newWorld()
				world.input.press(Radio.Client.TalkKey)
				expect(world.radioTransmits()).toEqual({ true })
				world.step(1)
				world.input.release(Radio.Client.TalkKey)
				expect(world.radioTransmits()).toEqual({ true, false })
				noProblems(world)
			end
		)

		t.test("PanelKey(H) 는 패널을 여닫는다", function()
			local world = newWorld()
			world.input.tap(Radio.Client.PanelKey)
			expect(panelOpen(world)).toBe(true)
			world.input.tap(Radio.Client.PanelKey)
			expect(panelOpen(world)).toBe(false)
		end)

		t.test("처리된 입력(채팅 등)·글자 입력 중에는 키가 무시된다", function()
			local world = newWorld()
			world.input.press(Radio.Client.TalkKey, true)
			world.input.release(Radio.Client.TalkKey)
			world.input.press(Radio.Client.PanelKey, true)
			expect(world.radioTransmits()).toEqual({})
			expect(panelOpen(world)).toBe(false)
			world.input.focusTextBox(world.newInstance("TextBox"))
			world.input.press(Radio.Client.TalkKey)
			world.input.press(Radio.Client.PanelKey)
			expect(world.radioTransmits()).toEqual({})
			expect(panelOpen(world)).toBe(false)
		end)

		t.test("다른 키는 무시된다", function()
			local world = newWorld()
			world.input.tap("F")
			world.input.tap("X")
			expect(world.radioTransmits()).toEqual({})
			expect(panelOpen(world)).toBe(false)
		end)

		t.test("서 있지 않으면(버튼이 안 보이면) 키도 동작하지 않는다", function()
			local world = newWorld({ phase = "Dead" })
			world.input.press(Radio.Client.TalkKey)
			world.input.tap(Radio.Client.PanelKey)
			expect(world.radioTransmits()).toEqual({})
			expect(panelOpen(world)).toBe(false)
		end)

		t.test("키를 누른 채 사망하면 송신을 끝낸다(뗌이 와도 중복 없음)", function()
			local world = newWorld()
			world.input.press(Radio.Client.TalkKey)
			world.setRadioPhase("Dead")
			expect(world.radioTransmits()).toEqual({ true, false })
			world.input.release(Radio.Client.TalkKey)
			expect(world.radioTransmits()).toEqual({ true, false })
		end)

		t.test("처리된 뗌 입력이어도 눌렀던 송신은 반드시 끝난다", function()
			local world = newWorld()
			world.input.press(Radio.Client.TalkKey)
			world.input.release(Radio.Client.TalkKey, true)
			expect(world.radioTransmits()).toEqual({ true, false })
		end)

		t.test(
			"송신 키와 버튼 길게 누르기가 겹쳐도 한쪽이 남아 있는 동안은 끝내지 않는다",
			function()
				local world = newWorld()
				world.input.press(Radio.Client.TalkKey)
				local input = world.pressButton(button(world))
				world.step(HOLD + 0.2)
				expect(world.radioTransmits()).toEqual({ true })
				world.input.release(Radio.Client.TalkKey)
				expect(world.radioTransmits()).toEqual({ true }) -- 버튼이 아직 눌려 있다
				world.releaseButton(button(world), input)
				expect(world.radioTransmits()).toEqual({ true, false })
			end
		)
	end)

	t.describe("포커스 상실(Alt-Tab·앱 백그라운드)", function()
		t.test("송신 키를 누른 채 포커스를 잃으면 뗌이 없어도 송신을 끝낸다", function()
			local world = newWorld()
			world.input.press(Radio.Client.TalkKey)
			expect(world.radioTransmits()).toEqual({ true })
			world.loseFocus()
			expect(world.radioTransmits()).toEqual({ true, false })
			expect(controller(world).getState().Transmitting).toBe(false)
			-- 돌아온 뒤 다시 누르면 새로 송신하고, 그 뗌에서 끝난다(이전 뗌이 늦게 와도 중복 없음)
			world.input.press(Radio.Client.TalkKey)
			world.input.release(Radio.Client.TalkKey)
			expect(world.radioTransmits()).toEqual({ true, false, true, false })
			noProblems(world)
		end)

		t.test(
			"버튼을 길게 눌러 송신 중에 포커스를 잃으면 송신을 끝내고 다시 누를 수 있다",
			function()
				local world = newWorld({ touch = true })
				world.pressButton(button(world))
				world.step(HOLD + 0.2)
				expect(world.radioTransmits()).toEqual({ true })
				world.loseFocus()
				expect(world.radioTransmits()).toEqual({ true, false })
				expect(controller(world).getState().Ticking).toBe(false)
				-- 이전 터치의 InputEnded 는 오지 않았다. 그래도 새로 눌러 송신할 수 있어야 한다.
				local again = world.pressButton(button(world))
				world.step(HOLD + 0.2)
				expect(world.radioTransmits()).toEqual({ true, false, true })
				world.releaseButton(button(world), again)
				expect(world.radioTransmits()).toEqual({ true, false, true, false })
				noProblems(world)
			end
		)

		t.test(
			"버튼을 누르는 중(아직 길게 누름 전)에 포커스를 잃으면 눌림이 취소되고 패널도 열리지 않는다",
			function()
				local world = newWorld({ touch = true })
				local held = world.pressButton(button(world))
				expect(controller(world).getState().Ticking).toBe(true)
				world.loseFocus()
				expect(controller(world).getState().Ticking).toBe(false)
				world.step(HOLD + 0.5)
				expect(world.radioTransmits()).toEqual({})
				expect(panelOpen(world)).toBe(false)
				-- 늦게 온 뗌(같은 입력)도 패널을 열거나 송신하지 않는다
				world.releaseButton(button(world), held)
				expect(world.radioTransmits()).toEqual({})
				expect(panelOpen(world)).toBe(false)
				noProblems(world)
			end
		)

		t.test(
			"송신 중이 아니고 눌림도 없으면 포커스를 잃어도 아무것도 보내지 않고 패널은 그대로",
			function()
				local world = newWorld()
				world.input.tap(Radio.Client.PanelKey)
				expect(panelOpen(world)).toBe(true)
				world.loseFocus()
				expect(world.radioTransmits()).toEqual({})
				expect(panelOpen(world)).toBe(true)
				noProblems(world)
			end
		)
	end)

	t.describe("화면 구성·정리", function()
		t.test("모든 ScreenGui 는 ResetOnSpawn = false 이고 DisplayOrder 는 Config 값", function()
			local world = newWorld()
			local Ui = t.load("shared/Config/Ui")
			expect(world.gui(BUTTON_GUI).ResetOnSpawn).toBe(false)
			expect(world.gui(PANEL_GUI).ResetOnSpawn).toBe(false)
			expect(world.gui(BUTTON_GUI).DisplayOrder).toBe(Ui.Radio.ButtonDisplayOrder)
			expect(world.gui(PANEL_GUI).DisplayOrder).toBe(Ui.Radio.DisplayOrder)
		end)

		t.test("Init 은 서버와 통신하지 않고(Start 가 한다) 평소 Heartbeat 연결은 0", function()
			local world = ClientWorld.new({ controllers = { "RadioController" }, radio = true, projectile = true })
			world.init()
			expect(#world.requestsTo("Radio.GetState")).toBe(0)
			expect(world.heartbeatCount()).toBe(0)
			world.start()
			expect(#world.requestsTo("Radio.GetState")).toBe(1)
			expect(world.heartbeatCount()).toBe(0)
		end)

		t.test(
			"플레이어가 사라지면(Destroying) 송신 중이던 것을 끝내고 연결을 모두 정리한다",
			function()
				local world = newWorld()
				local target = button(world)
				local input = world.pressButton(target)
				world.step(HOLD + 0.2)
				world.player.Destroying:Fire()
				world.flush()
				expect(world.radioTransmits()).toEqual({ true, false })
				expect(world.heartbeatCount()).toBe(0)
				world.releaseButton(target, input)
				world.input.press(Radio.Client.TalkKey)
				expect(world.radioTransmits()).toEqual({ true, false })
			end
		)
	end)
end
