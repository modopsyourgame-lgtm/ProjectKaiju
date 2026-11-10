--!nonstrict
-- 9a단계 destruct-client 변이 시험(계약 §9.2): DebrisController·Ui/DebrisFx 의 핵심 줄을 일부러 망가뜨린 사본이 "잡히는지" 확인한다.
--   형식 검증 삭제 · 동시 상한 삭제 · 제거 시간 삭제 · (배율 무시·모바일 판정 삭제·PC 가 모바일 배율) · 페이드 삭제 · 낙하 갱신 삭제 · Heartbeat 상시 연결 · 충돌 켬 · Anchored 삭제
-- 방식: 소스를 문자열로 읽어 한 줄을 바꾸고(tests/support/Mutate.source) ClientWorld.runSource 로 같은 가짜 세계에서 실행한다(base_client_mutation.spec 과 같은 도우미).
--   컨트롤러는 DebrisFx require 줄만 "함수 인자로 받은 모듈"로 바꿔 끼운다(runSource 의 script 는 형제 모듈을 찾지 못한다 — 변이와 무관한 시험 장치). DebrisFx 변이체는 따로 runSource 로 만들어 그 인자로 넘긴다.
-- 각 검사(check)는 세계를 만드는 함수를 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다.
local fs = require("@lune/fs")
local ClientWorld = require("../../support/ClientWorld")
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect

	local CONTROLLER_FILE = "src/client/Controllers/DebrisController.luau"
	local FX_FILE = "src/client/Ui/DebrisFx.luau"
	local FX_REQUIRE = 'local DebrisFx = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("DebrisFx"))'

	local SECONDS, FADE, MAX_LIVE = 10, 1, 20 -- 시험이 정하는 Config 값(변이 검사를 값 조정에 안 흔들리게)
	local COLOR = { 100, 110, 120 }

	-- 변이를 넣은 컨트롤러·DebrisFx 가 든 세계. 부팅 순서는 부트스트랩과 같다(Init 그 자리, Start 별도 스레드).
	local function build(controllerFinds, fxFinds, mobile)
		local world = ClientWorld.new({
			controllers = {},
			destruction = true,
			touchOnly = mobile == true,
			config = function(config)
				config.Platform.Mobile.DebrisScale = 0.5
				config.Platform.Pc.DebrisScale = 1
				config.Destruction.Debris.Seconds = SECONDS
				config.Destruction.Debris.Client.FadeSeconds = FADE
				config.Destruction.Debris.Client.MaxLiveParts = MAX_LIVE
			end,
		})
		local fxSource = fs.readFile(FX_FILE)
		for _, pair in fxFinds or {} do
			fxSource = Mutate.source(fxSource, pair[1], pair[2])
		end
		local fxModule = world.runSource(fxSource)
		local source = fs.readFile(CONTROLLER_FILE)
		for _, pair in controllerFinds or {} do
			source = Mutate.source(source, pair[1], pair[2])
		end
		source = Mutate.source(source, FX_REQUIRE, "local DebrisFx = FxModule")
		local controller = world.runSource("return function(FxModule)\n" .. source .. "\nend")(fxModule)
		world.controllers.DebrisController = controller
		world.init()
		controller.Init(world.ctx)
		world.runSource("return task").spawn(controller.Start, world.ctx)
		world.flush()
		return world
	end

	local function stateOf(world)
		return world.controllers.DebrisController.getState()
	end

	local function payloadOf(world, count, o)
		local options = o or {}
		options.count = count
		local payload = world.debrisPayload(options)
		payload.Color = { COLOR[1], COLOR[2], COLOR[3] } -- 서버 DebrisPlan.payload 와 같은 배열 형식
		return payload
	end

	local function send(world, count, o)
		world.fireDebris(payloadOf(world, count, o))
	end

	local function failed(checks, controllerFinds, fxFinds)
		local list = {}
		for _, check in checks do
			local ok, result = pcall(check[2], function(mobile)
				return build(controllerFinds, fxFinds, mobile)
			end)
			if not ok or result ~= true then
				table.insert(list, check[1])
			end
		end
		return list
	end

	local CHECKS = {
		{
			"형식이 틀린 이벤트는 무시한다(파트도 Heartbeat 도 오류도 없다)",
			function(make)
				local world = make(false)
				local bad = payloadOf(world, 2)
				bad.Pieces[4] = 0 -- 크기 0
				local malformed = payloadOf(world, 2)
				table.remove(malformed.Pieces) -- 길이가 6의 배수가 아님
				local rejected = 0
				for _, payload in { "문자열", bad, malformed } do
					world.fireDebris(payload)
					rejected += 1
				end
				return #world.debrisParts() == 0
					and world.heartbeatCount() == 0
					and stateOf(world).Rejected == rejected
					and #world.errors == 0
			end,
		},
		{
			"모바일은 배율(0.5)만큼만 띄운다(8개 → 4개)",
			function(make)
				local world = make(true)
				send(world, 8)
				return #world.debrisParts() == 4
			end,
		},
		{
			"PC 는 배율 1 이라 요청한 만큼 띄운다(8개 → 8개)",
			function(make)
				local world = make(false)
				send(world, 8)
				return #world.debrisParts() == 8
			end,
		},
		{
			"동시에 떠 있는 잔해는 MaxLiveParts 를 넘지 않는다",
			function(make)
				local world = make(false)
				for _ = 1, 4 do
					send(world, 8)
				end
				return #world.debrisParts() == MAX_LIVE and stateOf(world).Live == MAX_LIVE
			end,
		},
		{
			"Debris.Seconds 가 되면 잔해가 제거되고 Heartbeat 도 끊긴다",
			function(make)
				local world = make(false)
				send(world, 3)
				world.stepClient(SECONDS - 0.5, 0.5)
				local before = #world.debrisParts()
				world.stepClient(0.5, 0.5)
				return before == 3 and #world.debrisParts() == 0 and world.heartbeatCount() == 0
			end,
		},
		{
			"마지막 FadeSeconds 동안 투명해진다(절반 지점 0.5)",
			function(make)
				local world = make(false)
				send(world, 1)
				world.stepClient(SECONDS - FADE, 0.5)
				local before = world.debrisParts()[1].Transparency
				world.stepClient(FADE / 2, 0.5)
				return before == 0 and math.abs(world.debrisParts()[1].Transparency - 0.5) < 1e-6
			end,
		},
		{
			"떨어지는 잔해는 땅(GroundY + 높이/2)에 닿는다",
			function(make)
				local world = make(false)
				send(world, 2, { GroundY = 20 })
				world.stepClient(3)
				local parts = world.debrisParts()
				return #parts == 2
					and math.abs(parts[1].Position.Y - 23) < 1e-6
					and math.abs(parts[2].Position.Y - 23) < 1e-6
			end,
		},
		{
			"Heartbeat 연결은 잔해가 있는 동안만 있다",
			function(make)
				local world = make(false)
				local idle = world.heartbeatCount()
				send(world, 2)
				local active = world.heartbeatCount()
				world.stepClient(SECONDS, 0.5)
				return idle == 0 and active == 1 and world.heartbeatCount() == 0
			end,
		},
		{
			"잔해 파트는 Anchored 이고 충돌·조회·접촉이 꺼져 있다",
			function(make)
				local world = make(false)
				send(world, 2)
				for _, part in world.debrisParts() do
					if
						part.Anchored ~= true
						or part.CanCollide ~= false
						or part.CanQuery ~= false
						or part.CanTouch ~= false
					then
						return false
					end
				end
				return #world.debrisParts() == 2
			end,
		},
	}

	local CONTROLLER = "controller"
	local FX = "fx"

	t.describe("DebrisController·DebrisFx 변이(9a)", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expect(failed(CHECKS, nil, nil)).toEqual({})
		end)

		for _, case in
			{
				{
					"형식 검증 삭제",
					CONTROLLER,
					{ { "local parsed = DebrisPlan.parsePayload(s.debris, payload)", "local parsed = payload" } },
					"형식이 틀린 이벤트는 무시한다(파트도 Heartbeat 도 오류도 없다)",
				},
				{
					"배율 무시",
					CONTROLLER,
					{ { "local scale = if isMobile() then s.mobileScale else s.pcScale", "local scale = 1" } },
					"모바일은 배율(0.5)만큼만 띄운다(8개 → 4개)",
				},
				{
					"모바일 판정 삭제",
					CONTROLLER,
					{ { "local scale = if isMobile() then", "local scale = if false then" } },
					"모바일은 배율(0.5)만큼만 띄운다(8개 → 4개)",
				},
				{
					"PC 도 모바일 배율",
					CONTROLLER,
					{ { "local scale = if isMobile() then", "local scale = if true then" } },
					"PC 는 배율 1 이라 요청한 만큼 띄운다(8개 → 8개)",
				},
				{
					"동시 상한 삭제(살아 있는 수를 0 으로 넘김)",
					CONTROLLER,
					{
						{
							"DebrisPlan.budget(s.debris, scale, s.fx:liveCount(), #parsed.Pieces)",
							"DebrisPlan.budget(s.debris, scale, 0, #parsed.Pieces)",
						},
					},
					"동시에 떠 있는 잔해는 MaxLiveParts 를 넘지 않는다",
				},
				{
					"Heartbeat 상시 연결",
					CONTROLLER,
					{ { "local needed = not s.destroyed and s.fx:liveCount() > 0", "local needed = not s.destroyed" } },
					"Heartbeat 연결은 잔해가 있는 동안만 있다",
				},
				{
					"제거 시간 삭제",
					FX,
					{ { "if transparency == nil then", "if false then" } },
					"Debris.Seconds 가 되면 잔해가 제거되고 Heartbeat 도 끊긴다",
				},
				{
					"페이드 삭제",
					FX,
					{ { "entry.Part.Transparency = transparency", "entry.Part.Transparency = 0" } },
					"마지막 FadeSeconds 동안 투명해진다(절반 지점 0.5)",
				},
				{
					"낙하 갱신 삭제",
					FX,
					{ { "entry.Part.CFrame = frameOf(entry, state)", "entry.Part.CFrame = entry.Part.CFrame" } },
					"떨어지는 잔해는 땅(GroundY + 높이/2)에 닿는다",
				},
				{
					"충돌 켬",
					FX,
					{ { "part.CanCollide = false", "part.CanCollide = true" } },
					"잔해 파트는 Anchored 이고 충돌·조회·접촉이 꺼져 있다",
				},
				{
					"Anchored 삭제",
					FX,
					{ { "part.Anchored = true", "part.Anchored = false" } },
					"잔해 파트는 Anchored 이고 충돌·조회·접촉이 꺼져 있다",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				local controllerFinds = if case[2] == CONTROLLER then case[3] else nil
				local fxFinds = if case[2] == FX then case[3] else nil
				local list = failed(CHECKS, controllerFinds, fxFinds)
				expect(#list).toBeGreaterThan(0)
				expect(table.find(list, case[4]) ~= nil).toBe(true)
			end)
		end
	end)
end
