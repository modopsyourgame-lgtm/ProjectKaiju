--!nonstrict
-- 3b단계 client 변이 시험(계약 §9): 순수 규칙 Logic/MapLoadingState 의 핵심 줄을 일부러 망가뜨린 사본(tests/support/Mutate)이 "잡히는지" 확인한다.
-- 각 변이체마다 같은 검사 묶음을 원본과 변이체에 적용해, 원본은 전부 통과하고 변이체는 지정한 검사 이름에서 실패해야 한다.
-- 검사 묶음에는 순수 검사(maploadingstate.spec 의 핵심 규칙)와 시뮬레이션 검사(변이체를 진짜 컨트롤러·View 에 끼워 넣는다: ClientWorld overrides)가 있다.
-- 변이체마다 어느 검사 이름에서 잡혔는지는 아래 t.test 이름이 보고한다.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local Mutate = require("../../support/Mutate")
	local Ui = t.load("shared/Config/Ui")
	local Strings = t.load("shared/Config/Strings")
	local Names = t.load("shared/Names")
	local expect = t.expect

	local FILE = "src/shared/Logic/MapLoadingState.luau"
	local ui, strings = Ui.MapLoading, Strings.MapLoading

	-- 시험용 설정(완료 문구를 2초 보이게)
	local DELAY = 2
	local delayedUi = table.clone(ui)
	delayedUi.ReadyHideDelay = DELAY

	-- 검사 묶음 { {이름, function(모듈) → boolean} } 을 모듈에 적용해 실패한 검사 이름 목록을 돌려준다(오류도 실패)
	local function failedChecks(module, checks)
		local failed = {}
		for _, check in checks do
			local ok, result = pcall(check[2], module)
			if not ok or result ~= true then
				table.insert(failed, check[1])
			end
		end
		return failed
	end

	-- 원본은 모두 통과, 변이체는 expectedName 검사에서 실패(그 밖의 검사에서도 실패할 수 있다)
	local function expectCaught(find, replace, checks, expectedName)
		local original = Mutate.original(FILE)
		expect(failedChecks(original, checks)).toEqual({})
		local mutant = Mutate.load(FILE, find, replace)
		local failed = failedChecks(mutant, checks)
		expect(#failed).toBeGreaterThan(0)
		expect(table.find(failed, expectedName) ~= nil).toBe(true)
	end

	-- 시뮬레이션: 모듈을 진짜 컨트롤러·View 에 끼워 넣고 속성을 바꾸며 step 으로 시간을 흘린 뒤 알약 상태를 돌려준다
	local function simulate(module, script)
		local world = ClientWorld.new({
			controllers = { "MapLoadingController" },
			config = function(config)
				config.Ui.MapLoading.ReadyHideDelay = DELAY
			end,
			overrides = function()
				return { ["Logic/MapLoadingState"] = module }
			end,
		})
		world.boot()
		script(world)
		return world.get("MapLoading", "Pill")
	end

	local function compute(module, input, shown, uiTable)
		return module.compute(uiTable or ui, strings, input, shown)
	end

	local CHECK_READY_HIDES = "준비 완료 뒤 ReadyHideDelay 가 지나면 숨는다"
	local CHECK_READY_HIDES_SIM = "시뮬레이션: 완료 뒤 문구가 ReadyHideDelay 후 사라진다"
	local CHECK_FAILED_HIDES = "실패 안내는 FailedShowSeconds 가 지나면 숨는다"
	local CHECK_NO_INFO = "서버 정보가 없으면 숨긴다"
	local CHECK_CAP_99 = "완료 전에는 99% 를 넘지 않는다"
	local CHECK_MONOTONIC = "퍼센트는 줄어들지 않는다"
	local CHECK_FAILED_FIRST = "실패는 완료보다 우선한다"
	local CHECK_SIDES = "알약은 양쪽 TouchSideFraction 을 비운다"
	local CHECK_CLAMP = "알약은 화면 밖으로 나가면 안쪽으로 밀린다"

	local checks = {
		{
			CHECK_READY_HIDES,
			function(M)
				return compute(M, { Ready = true, SinceDone = DELAY - 0.001 }, 50, delayedUi).Visible == true
					and compute(M, { Ready = true, SinceDone = DELAY }, 50, delayedUi).Visible == false
					and compute(M, { Ready = true, SinceDone = 0 }, 50).Visible == false -- 기본 설정(지연 0)
			end,
		},
		{
			CHECK_READY_HIDES_SIM,
			function(M)
				local label = simulate(M, function(world)
					world.setWorkspaceAttr(Names.Attr.MapProgress, 1)
					world.setWorkspaceAttr(Names.Attr.MapReady, true)
					world.step(DELAY + 0.5)
				end)
				return label.Visible == false
			end,
		},
		{
			CHECK_FAILED_HIDES,
			function(M)
				return compute(M, { Failed = "Terrain", SinceDone = ui.FailedShowSeconds - 0.001 }).Visible == true
					and compute(M, { Failed = "Terrain", SinceDone = ui.FailedShowSeconds }).Visible == false
			end,
		},
		{
			CHECK_NO_INFO,
			function(M)
				return compute(M, {}).Visible == false and compute(M, { Progress = 0 }).Visible == true
			end,
		},
		{
			CHECK_CAP_99,
			function(M)
				return compute(M, { Progress = 1 }).Percent == 99
					and compute(M, { Progress = 5 }).Percent == 99
					and compute(M, { Ready = true, SinceDone = 0 }, 0, delayedUi).Percent == 100
			end,
		},
		{
			CHECK_MONOTONIC,
			function(M)
				return compute(M, { Progress = 0.2 }, 60).Percent == 60
					and compute(M, { Progress = 0.7 }, 60).Percent == 70
			end,
		},
		{
			CHECK_FAILED_FIRST,
			function(M)
				local vm = compute(M, { Failed = "Timeout", Ready = true, SinceDone = 0 }, 10, delayedUi)
				return vm.IsFailure == true and vm.Text == strings.Failed
			end,
		},
		{
			CHECK_SIDES,
			function(M)
				local rect = M.layout(ui, { w = 300, h = 533 })
				return rect.x >= 300 * ui.TouchSideFraction - 1e-9
					and rect.x + rect.w <= 300 * (1 - ui.TouchSideFraction) + 1e-9
			end,
		},
		{
			CHECK_CLAMP,
			function(M)
				local config = { PillSize = { 300, 40 }, AnchorY = 1, TouchSideFraction = 0.2 }
				local rect = M.layout(config, { w = 1000, h = 500 })
				return rect.y + rect.h == 500
			end,
		},
	}

	t.describe("변이: 완료 뒤 숨김 삭제(완료해도 계속 보인다)", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expect(failedChecks(Mutate.original(FILE), checks)).toEqual({})
		end)

		t.test("변이체는 '준비 완료 뒤 ReadyHideDelay 가 지나면 숨는다' 에서 잡힌다", function()
			expectCaught("Visible = since < readyHideDelay,", "Visible = true,", checks, CHECK_READY_HIDES)
		end)

		t.test("같은 변이체를 시뮬레이션 검사(컨트롤러·View 끼움)도 잡는다", function()
			expectCaught("Visible = since < readyHideDelay,", "Visible = true,", checks, CHECK_READY_HIDES_SIM)
		end)

		t.test("완료 뒤 숨김을 항상 숨김으로 바꾼 변이체(지연 무시)도 잡힌다", function()
			expectCaught("Visible = since < readyHideDelay,", "Visible = false,", checks, CHECK_READY_HIDES)
		end)
	end)

	t.describe("변이: 표시 규칙 핵심 줄", function()
		t.test(
			"실패 안내 시간 제한 삭제 → '실패 안내는 FailedShowSeconds 가 지나면 숨는다' 에서 잡힌다",
			function()
				expectCaught("Visible = since < failedShowSeconds,", "Visible = true,", checks, CHECK_FAILED_HIDES)
			end
		)

		t.test(
			"서버 정보 없음 숨김 삭제 → '서버 정보가 없으면 숨긴다' 에서 잡힌다",
			function()
				expectCaught("Visible = hasInfo,", "Visible = true,", checks, CHECK_NO_INFO)
			end
		)

		t.test("99 상한 삭제 → '완료 전에는 99% 를 넘지 않는다' 에서 잡힌다", function()
			expectCaught(
				"return math.clamp(math.floor(scaled), 0, PERCENT_BEFORE_READY_MAX)",
				"return math.floor(scaled)",
				checks,
				CHECK_CAP_99
			)
		end)

		t.test("단조 증가(max) 삭제 → '퍼센트는 줄어들지 않는다' 에서 잡힌다", function()
			expectCaught(
				"percent = math.max(shown, percentOf(progress :: number))",
				"percent = percentOf(progress :: number)",
				checks,
				CHECK_MONOTONIC
			)
		end)

		t.test(
			"완료 분기를 실패 분기보다 먼저 보게 하면 '실패는 완료보다 우선한다' 에서 잡힌다",
			function()
				expectCaught(
					'if type(failed) == "string" and #failed > 0 then',
					'if input.Ready ~= true and type(failed) == "string" and #failed > 0 then',
					checks,
					CHECK_FAILED_FIRST
				)
			end
		)
	end)

	t.describe("변이: 배치 핵심 줄", function()
		t.test(
			"양쪽 비움 무시(폭이 화면 너비 그대로) → '알약은 양쪽 TouchSideFraction 을 비운다' 에서 잡힌다",
			function()
				expectCaught(
					"math.min(pillWidth, math.max(0, screen.w * (1 - 2 * sideFraction)))",
					"math.min(pillWidth, screen.w)",
					checks,
					CHECK_SIDES
				)
			end
		)

		t.test(
			"아래로 넘침 보정 삭제 → '알약은 화면 밖으로 나가면 안쪽으로 밀린다' 에서 잡힌다",
			function()
				expectCaught("if y + pillHeight > screen.h then", "if false then", checks, CHECK_CLAMP)
			end
		)
	end)

	-- 변이체가 실제 화면(컨트롤러·View)에서 어떤 증상으로 나타나는지 직접 본다
	t.describe("시뮬레이션에서 변이체의 실제 증상", function()
		t.test(
			"완료 뒤 숨김을 삭제하면 준비 완료 후에도 알약이 계속 보인다(원본은 사라진다)",
			function()
				local function visibleAfterReady(module)
					return simulate(module, function(world)
						world.setWorkspaceAttr(Names.Attr.MapProgress, 1)
						world.setWorkspaceAttr(Names.Attr.MapReady, true)
						world.step(DELAY * 5)
					end).Visible
				end
				expect(visibleAfterReady(Mutate.original(FILE))).toBe(false)
				expect(visibleAfterReady(Mutate.load(FILE, "Visible = since < readyHideDelay,", "Visible = true,"))).toBe(
					true
				)
			end
		)
	end)
end
