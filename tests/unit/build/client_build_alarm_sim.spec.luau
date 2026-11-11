--!nonstrict
-- 10b단계 경보 토스트·소리(Controllers/BuildController + Ui/BuildToastView) 시뮬레이션 스펙. 계약: docs/stages/stage-10b.md §3.9·§6·§9, 결정 D-272·D-278.
-- 사양: "경보가 울리면 설치자와 같은 클랜원에게 알림과 소리를 보낸다." "PC 와 모바일 모두 지원."
-- 확인하는 것: Build.Alarm 수신 → 토스트(종류 문구·방향·거리, 받은 순간의 내 위치 기준)·형식이 틀린 페이로드 무시·MaxVisible 상한·ToastSeconds 만료와 페이드·Heartbeat 는 토스트가 있는 동안만·
--   소리(Config.Build.Alarm.Sounds[종류].SoundId 가 빈 문자열이면 소리 Instance 도 없고, 있으면 그 ID·볼륨으로 로컬 Sound)·진영과 상관없이 받은 것은 보인다(서버가 수신자만 보낸다)·건설 열기 버튼 아래부터 쌓임·getToastRects.
-- 확인하지 못하는 것: 실제 소리 재생·실제 렌더링 → PROGRESS.md 의 사용자 직접 확인 목록(소리 에셋 ID 는 사용자가 채운다).
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Build = t.load("shared/Config/Build")
	local Ui = t.load("shared/Config/Ui")
	local Strings = t.load("shared/Config/Strings")
	local BuildUiState = t.load("shared/Logic/BuildUiState")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")

	local TOAST_GUI = "BuildToast"
	local TEXT = Strings.Build
	local TOAST_SECONDS = Build.Client.ToastSeconds
	local MAX_VISIBLE = Build.Client.MaxVisible

	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "BuildController" },
			build = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
			config = o.config,
		})
		world.player.UserId = 7
		world.boot()
		if o.human ~= false then
			world.addLocalHuman({ faction = o.faction or "Civilian", position = Vector3.new(0, 5, 0) })
		end
		return world
	end

	local function toastCount(world)
		return world.controllers.BuildController.getState().ToastCount
	end

	-- 보이는 토스트 줄(위에서 아래 순서)의 글자
	local function shownTexts(world)
		local frames = {}
		for _, frame in world.gui(TOAST_GUI):FindFirstChild("Hud"):GetChildren() do
			if frame.Visible ~= false then
				table.insert(frames, frame)
			end
		end
		table.sort(frames, function(a, b)
			return a.Position.YOffset < b.Position.YOffset
		end)
		local out = {}
		for _, frame in frames do
			table.insert(out, frame:FindFirstChild("Text").Text)
		end
		return out
	end

	local function fire(world, o)
		world.fireBuildAlarm(world.buildAlarmPayload(o))
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
		expect(world.logCount("Warn", "")).toBe(0)
	end

	local function sounds(world)
		local out = {}
		for _, child in world.playerGui:GetChildren() do
			if child.ClassName == "Sound" then
				table.insert(out, child)
			end
		end
		return out
	end

	t.describe("경보 토스트: 종류·방향·거리", function()
		t.test("감압판 경보: 내 위치 기준 방향과 거리가 문구에 들어간다", function()
			local world = buildWorld()
			fire(world, { Kind = "PressurePlate", X = 30, Z = 0 }) -- 동쪽 30
			expect(shownTexts(world)).toEqual({
				string.format(TEXT.Alarm.PressurePlate, TEXT.Directions.E, 30),
			})
			noProblems(world)
		end)

		t.test("트립와이어 경보: 8방위와 반올림 거리(북 = -Z)", function()
			local world = buildWorld()
			fire(world, { Kind = "Tripwire", X = 0, Z = -40.4 })
			fire(world, { Kind = "Tripwire", X = -20, Z = 20 }) -- 남서 28.28 → 28
			local texts = shownTexts(world)
			expect(#texts).toBe(2)
			expect(texts[1]).toBe(string.format(TEXT.Alarm.Tripwire, TEXT.Directions.SW, 28)) -- 최근 것이 위
			expect(texts[2]).toBe(string.format(TEXT.Alarm.Tripwire, TEXT.Directions.N, 40))
		end)

		t.test(
			"방향·거리는 알림을 받은 순간의 내 위치 기준이다(캐릭터를 옮긴 뒤 받으면 다르다)",
			function()
				local world = buildWorld()
				world.localRoot().CFrame = MapWorld.CFrame.new(100, 5, 0)
				fire(world, { Kind = "PressurePlate", X = 30, Z = 0 })
				expect(shownTexts(world)).toEqual({
					string.format(TEXT.Alarm.PressurePlate, TEXT.Directions.W, 70),
				})
			end
		)

		t.test(
			"진영·스폰 단계와 상관없이 받은 경보는 보인다(수신자는 서버가 정한다)",
			function()
				local world = buildWorld({ faction = "Military" })
				fire(world, { Kind = "PressurePlate", X = 10, Z = 0 })
				expect(toastCount(world)).toBe(1)
				expect(#shownTexts(world)).toBe(1)
			end
		)
	end)

	t.describe("형식이 틀린 페이로드는 무시한다", function()
		t.test(
			"모르는 종류·벽(경보 장치가 아님)·숫자 아님·ID 길이 초과·표가 아님",
			function()
				local world = buildWorld()
				local tooLong = string.rep("B", Build.Client.MaxIdLength + 1)
				for _, payload in
					{
						world.buildAlarmPayload({ Kind = "Nope" }),
						world.buildAlarmPayload({ Kind = "Wall" }),
						world.buildAlarmPayload({ X = 0 / 0 }),
						world.buildAlarmPayload({ Z = math.huge }),
						world.buildAlarmPayload({ DeviceId = "" }),
						world.buildAlarmPayload({ DeviceId = tooLong }),
						{ DeviceId = "B1", Kind = "Tripwire", X = "10", Z = 0, ServerTime = 1 },
						"문자열",
						12,
					}
				do
					pcall(world.fireBuildAlarm, payload)
				end
				expect(toastCount(world)).toBe(0)
				expect(world.heartbeatCount()).toBe(0)
				expect(shownTexts(world)).toEqual({})
				noProblems(world)
			end
		)
	end)

	t.describe("토스트 수명", function()
		t.test("동시에 MaxVisible 줄까지: 넘으면 가장 오래된 것부터 사라진다", function()
			local world = buildWorld()
			for index = 1, MAX_VISIBLE + 2 do
				fire(world, { DeviceId = "B" .. index, Kind = "PressurePlate", X = index * 10, Z = 0 })
			end
			expect(toastCount(world)).toBe(MAX_VISIBLE)
			local texts = shownTexts(world)
			expect(#texts).toBe(MAX_VISIBLE)
			expect(texts[1]).toBe(string.format(TEXT.Alarm.PressurePlate, TEXT.Directions.E, (MAX_VISIBLE + 2) * 10))
		end)

		t.test(
			"ToastSeconds 가 지나면 사라지고 Heartbeat 연결도 끊긴다(토스트가 있는 동안만 하나)",
			function()
				local world = buildWorld()
				expect(world.heartbeatCount()).toBe(0)
				fire(world, { Kind = "Tripwire", X = 10, Z = 0 })
				expect(world.heartbeatCount()).toBe(1)
				world.step(TOAST_SECONDS - 0.5)
				expect(toastCount(world)).toBe(1)
				world.step(1)
				expect(toastCount(world)).toBe(0)
				expect(#shownTexts(world)).toBe(0)
				expect(world.heartbeatCount()).toBe(0)
			end
		)

		t.test("끝부분 FadeSeconds 동안 투명해진다", function()
			local world = buildWorld()
			fire(world, { Kind = "Tripwire", X = 10, Z = 0 })
			local row = world.gui(TOAST_GUI):FindFirstChild("Hud"):FindFirstChild("Row1")
			local label = row:FindFirstChild("Text")
			expect(label.TextTransparency).toBe(0)
			world.step(TOAST_SECONDS - Ui.BuildToast.FadeSeconds / 2)
			expect(label.TextTransparency > 0 and label.TextTransparency < 1).toBe(true)
		end)
	end)

	t.describe("소리: 소리 ID 자리표", function()
		t.test("빈 문자열에서는 소리 Instance 를 만들지 않고 시각 알림만 있다", function()
			local world = buildWorld({
				config = function(config)
					config.Build.Alarm.Sounds.PressurePlate.SoundId = ""
					config.Build.Alarm.Sounds.Laser.SoundId = ""
				end,
			})
			fire(world, { Kind = "PressurePlate", X = 10, Z = 0 })
			fire(world, { Kind = "Tripwire", X = 10, Z = 0 })
			expect(#sounds(world)).toBe(0)
			expect(toastCount(world)).toBe(2)
			noProblems(world)
		end)

		t.test(
			"SoundId 가 있으면 그 종류의 ID·볼륨으로 로컬 Sound 를 낸다(다른 종류는 소리 없음)",
			function()
				local world = buildWorld({
					config = function(config)
						config.Build.Alarm.Sounds.PressurePlate.SoundId = ""
						config.Build.Alarm.Sounds.Laser.SoundId = "rbxassetid://123"
						config.Build.Alarm.Sounds.Laser.Volume = 0.5
					end,
				})
				fire(world, { Kind = "PressurePlate", X = 10, Z = 0 })
				expect(#sounds(world)).toBe(0)
				fire(world, { Kind = "Tripwire", X = 10, Z = 0 })
				local list = sounds(world)
				expect(#list).toBe(1)
				expect(list[1].SoundId).toBe("rbxassetid://123")
				expect(list[1].Volume).toBe(0.5)
				expect(toastCount(world)).toBe(2) -- 소리와 상관없이 토스트도 같이 뜬다
			end
		)

		t.test("감압판과 레이저 트립와이어는 각각의 소리 ID 를 재생한다", function()
			local world = buildWorld({
				config = function(config)
					config.Build.Alarm.Sounds.PressurePlate.SoundId = "123"
					config.Build.Alarm.Sounds.Laser.SoundId = "rbxassetid://456"
				end,
			})
			fire(world, { Kind = "PressurePlate", X = 10, Z = 0 })
			expect(sounds(world)[1].SoundId).toBe("rbxassetid://123")
			fire(world, { Kind = "Tripwire", X = 10, Z = 0 })
			expect(sounds(world)[2].SoundId).toBe("rbxassetid://456")
			expect(toastCount(world)).toBe(2)
		end)

		t.test("형식이 틀린 경보에는 소리도 없다", function()
			local world = buildWorld({
				config = function(config)
					config.Build.Alarm.Sounds.PressurePlate.SoundId = "rbxassetid://5"
				end,
			})
			pcall(world.fireBuildAlarm, world.buildAlarmPayload({ Kind = "Nope" }))
			expect(#sounds(world)).toBe(0)
		end)
	end)

	t.describe("자리: 건설 열기 버튼 아래부터", function()
		t.test("줄은 BaseUiState.toastRects 와 같고 getToastRects 가 같은 자리를 돌려준다", function()
			local world = buildWorld()
			fire(world, { DeviceId = "B1", Kind = "Tripwire", X = 10, Z = 0 })
			fire(world, { DeviceId = "B2", Kind = "Tripwire", X = 20, Z = 0 })
			local scale = world.gui(TOAST_GUI):FindFirstChild("UIScale").Scale
			local view = { w = 1280 / scale, h = 720 / scale }
			local garage = VehicleUiState.openButtonRect(Ui, view)
			local anchor = BuildUiState.openButtonRect(Ui.BuildMenu, garage)
			local rects = world.controllers.BuildController.getToastRects()
			expect(#rects).toBe(2)
			expect(rects[1].y).toBeNear(anchor.y + anchor.h + Ui.BuildToast.AnchorGap, 1e-6)
			expect(rects[2].y).toBeNear(rects[1].y + rects[1].h + Ui.BuildToast.Gap, 1e-6)
			local frames = {}
			for _, frame in world.gui(TOAST_GUI):FindFirstChild("Hud"):GetChildren() do
				if frame.Visible ~= false then
					table.insert(frames, frame)
				end
			end
			table.sort(frames, function(a, b)
				return a.Position.YOffset < b.Position.YOffset
			end)
			expect(frames[1].Position.YOffset).toBeNear(rects[1].y, 1e-6)
			expect(frames[2].Position.YOffset).toBeNear(rects[2].y, 1e-6)
			-- 돌려준 표를 고쳐도 컨트롤러 안의 값은 바뀌지 않는다(복사본)
			rects[1].y = -999
			expect(world.controllers.BuildController.getToastRects()[1].y).never.toBe(-999)
			world.step(TOAST_SECONDS + 1)
			expect(world.controllers.BuildController.getToastRects()).toEqual({})
		end)

		t.test("ScreenGui 는 ResetOnSpawn=false 이고 입력을 막지 않는다(읽기 전용)", function()
			local world = buildWorld()
			fire(world, { Kind = "Tripwire", X = 10, Z = 0 })
			local gui = world.gui(TOAST_GUI)
			expect(gui.ResetOnSpawn).toBe(false)
			expect(gui.DisplayOrder).toBe(Ui.BuildToast.DisplayOrder)
			expect(gui:FindFirstChild("Hud").Active).toBe(false)
			expect(gui:FindFirstChild("Hud"):FindFirstChild("Row1").Active).toBe(false)
		end)
	end)
end
