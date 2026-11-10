--!nonstrict
-- 10b단계 건설 창과 차고 창의 배타 열림 시뮬레이션 스펙(리뷰 수정). 계약: docs/stages/stage-10b.md §3.9, Config.Ui.BuildMenu.DisplayOrder 주석("차고 창 47 과 같은 층 — 한 번에 하나만 연다").
-- 진짜 BuildController·FarmController 를 ClientWorld(opts.build)의 가짜 Roblox 세계에서 함께 돌린다. 새로 여는 쪽이 이긴다:
--   차고 창이 열린 채 F(건설 메뉴)를 누르면 차고가 닫히고, 건설 창·건설 모드(막대)가 열린 채 G(차고)를 누르면 건설 쪽이 모두 닫힌다.
-- 확인하지 못하는 것: 실제 렌더링·겹침의 시각 확인 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Build = t.load("shared/Config/Build")
	local Farm = t.load("shared/Config/Farm")
	local BuildUiState = t.load("shared/Logic/BuildUiState")

	local BUILD_GUI, BUILD_OPEN_GUI = "BuildMenu", "BuildMenuOpen"
	local GARAGE_GUI, GARAGE_OPEN_GUI = "FarmGarage", "FarmGarageOpen"
	local BAR = BuildUiState.ModeButtons

	local function buildWorld()
		local world = ClientWorld.new({
			controllers = { "FarmController", "BuildController" },
			build = true,
			screen = { 1280, 720 },
		})
		world.player.UserId = 7
		world.boot()
		world.addLocalHuman({ faction = "Civilian" })
		return world
	end

	local function build(world)
		return world.controllers.BuildController
	end

	local function garage(world)
		return world.controllers.FarmController
	end

	local function barVisible(world)
		for _, name in BAR do
			if world.get(BUILD_OPEN_GUI, "Mode_" .. name).Visible then
				return true
			end
		end
		return false
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
		expect(world.logCount("Warn", "")).toBe(0)
	end

	t.describe("건설 창과 차고 창은 한 번에 하나만 열린다", function()
		t.test("차고 창이 열린 채 F 를 누르면 차고가 닫히고 건설 창이 열린다", function()
			local world = buildWorld()
			world.key(Farm.Client.OpenKey)
			expect(garage(world).getState().Open).toBe(true)
			expect(world.get(GARAGE_GUI, "Backdrop").Visible).toBe(true)
			world.key(Build.Client.OpenKey)
			expect(garage(world).getState().Open).toBe(false)
			expect(world.get(GARAGE_GUI, "Backdrop").Visible).toBe(false)
			expect(build(world).getState().Open).toBe(true)
			expect(world.get(BUILD_GUI, "Backdrop").Visible).toBe(true)
			noProblems(world)
		end)

		t.test("건설 창이 열린 채 G 를 누르면 건설 창이 닫히고 차고 창이 열린다", function()
			local world = buildWorld()
			world.key(Build.Client.OpenKey)
			expect(build(world).getState().Open).toBe(true)
			world.key(Farm.Client.OpenKey)
			expect(build(world).getState().Open).toBe(false)
			expect(world.get(BUILD_GUI, "Backdrop").Visible).toBe(false)
			expect(garage(world).getState().Open).toBe(true)
			expect(world.get(GARAGE_GUI, "Backdrop").Visible).toBe(true)
			noProblems(world)
		end)

		t.test("건설 모드(막대 표시 중)에서 G 로 차고를 열면 건설 모드가 끝난다", function()
			local world = buildWorld()
			-- 종류 선택 없이 들어가는 건설 모드 = 철거 모드(Y)
			world.key(Build.Client.DemolishKey)
			expect(build(world).getState().Demolish).toBe(true)
			expect(barVisible(world)).toBe(true)
			world.key(Farm.Client.OpenKey)
			expect(garage(world).getState().Open).toBe(true)
			expect(build(world).getState().Demolish).toBe(false)
			expect(build(world).getState().Selected).toBeNil()
			expect(barVisible(world)).toBe(false)
			noProblems(world)
		end)

		t.test("열기 버튼으로도 같다(차고 버튼 → 건설 버튼)", function()
			local world = buildWorld()
			world.click(world.get(GARAGE_OPEN_GUI, "OpenButton"))
			expect(garage(world).getState().Open).toBe(true)
			world.click(world.get(BUILD_OPEN_GUI, "OpenButton"))
			expect(garage(world).getState().Open).toBe(false)
			expect(build(world).getState().Open).toBe(true)
			noProblems(world)
		end)
	end)

	t.describe("경보 소리 Sound 는 Ended 가 오지 않아도 상한 시간 뒤 치워진다", function()
		t.test("Config.Build.Alarm.SoundMaxSeconds 는 양수다", function()
			expect(type(Build.Alarm.SoundMaxSeconds)).toBe("number")
			expect(Build.Alarm.SoundMaxSeconds > 0).toBe(true)
		end)

		t.test("재생이 끝나지 않는 Sound 도 상한 뒤에는 PlayerGui 에 남지 않는다", function()
			local world = ClientWorld.new({
				controllers = { "BuildController" },
				build = true,
				screen = { 1280, 720 },
				config = function(config)
					config.Build.Alarm.Sounds.Tripwire.SoundId = "rbxassetid://123"
				end,
			})
			world.player.UserId = 7
			world.boot()
			world.addLocalHuman({ faction = "Civilian", position = Vector3.new(0, 5, 0) })
			world.fireBuildAlarm(world.buildAlarmPayload({ Kind = "Tripwire", X = 10, Z = 0 }))
			local function soundCount()
				local count = 0
				for _, child in world.playerGui:GetChildren() do
					if child.ClassName == "Sound" then
						count += 1
					end
				end
				return count
			end
			expect(soundCount()).toBe(1)
			world.step(Build.Alarm.SoundMaxSeconds + 1)
			expect(soundCount()).toBe(0)
		end)
	end)
end
