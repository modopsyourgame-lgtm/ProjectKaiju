--!nonstrict
-- 8단계 base-client 변이 시험(계약 §9.2): BaseController 의 핵심 줄을 일부러 망가뜨린 사본이 "잡히는지" 확인한다.
--   중복 제거 삭제 · 접속 동기화 삭제 · 진영 대상 확인 삭제 · 대상이 아니게 되면 비우기 삭제 · 만료 삭제 · Heartbeat 상시 연결 · 형식 검증 삭제 ·
--   MaxVisible 상한 삭제 · Rebuilt 의 반파 토스트 정리 삭제 · Rebuilt 이전 키 정리 삭제 · 새 반파의 재건 키 정리 삭제
-- 방식: 컨트롤러 소스를 문자열로 읽어 한 줄을 바꾸고(tests/support/Mutate.source) ClientWorld.runSource 로 같은 가짜 세계에서 실행한다(carrier_client_mutation.spec 과 같은 도우미).
--   (runSource 의 script 는 형제 모듈을 찾지 못하므로 View require 줄만 모듈 경로 표로 바꿔 끼운다. 변이와 무관한 시험 장치.)
-- 각 검사(check)는 컨트롤러가 든 세계를 만드는 함수를 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다.
local fs = require("@lune/fs")
local ClientWorld = require("../../support/ClientWorld")
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local BaseConfig = t.load("shared/Config/Base")

	local FILE = "src/client/Controllers/BaseController.luau"
	local HALF, REBUILT = Names.BaseEvent.HalfDestroyed, Names.BaseEvent.Rebuilt
	local ATTR_STATE, ATTR_AT = Names.Attr.BaseState, Names.Attr.BaseRebuildAt
	local TOAST_SECONDS = BaseConfig.Client.ToastSeconds
	local MAX_VISIBLE = BaseConfig.Client.MaxVisible
	local REBUILD_SECONDS = BaseConfig.RebuildSeconds

	local function loadSource(world, finds)
		local source = fs.readFile(FILE)
		for _, pair in finds or {} do
			source = Mutate.source(source, pair[1], pair[2])
		end
		source = Mutate.source(
			source,
			'script.Parent.Parent:WaitForChild("Ui"):WaitForChild("BaseToastView")',
			'{ __path = "Client/Ui/BaseToastView" }'
		)
		return world.runSource(source)
	end

	-- 변이를 넣은 컨트롤러가 든 세계(군인). 부팅 순서는 부트스트랩과 같다(Init 그 자리, Start 별도 스레드).
	local function build(finds, faction)
		local world = ClientWorld.new({ controllers = {}, base = true, screen = { 1280, 720 } })
		world.player.UserId = 7
		local controller = loadSource(world, finds)
		world.controllers.BaseController = controller
		world.init()
		controller.Init(world.ctx)
		world.runSource("return task").spawn(controller.Start, world.ctx)
		world.flush()
		if faction ~= false then
			world.setFaction(faction or "Military")
		end
		return world
	end

	local function half(world, baseId, secondsLeft)
		local now = world.serverTime()
		return world.baseStatusPayload({
			BaseId = baseId,
			Event = HALF,
			RebuildAt = now + (secondsLeft or REBUILD_SECONDS),
			ServerTime = now,
		})
	end

	local function rebuilt(world, baseId)
		return world.baseStatusPayload({ BaseId = baseId, Event = REBUILT, RebuildAt = 0 })
	end

	local function rowCount(world)
		return #world.toastRows()
	end

	local function stateOf(world)
		return world.controllers.BaseController.getState()
	end

	local function failed(checks, finds)
		local list = {}
		for _, check in checks do
			local ok, result = pcall(check[2], function(faction)
				return build(finds, faction)
			end)
			if not ok or result ~= true then
				table.insert(list, check[1])
			end
		end
		return list
	end

	local CHECKS = {
		{
			"같은 이벤트가 또 와도 토스트는 한 번만 보인다",
			function(make)
				local world = make()
				local payload = half(world, "BaseNorth")
				world.fireBaseStatus(payload)
				world.fireBaseStatus(payload)
				return rowCount(world) == 1
			end,
		},
		{
			"군인이 되면 폴더 Attribute 의 이미 반파인 기지를 알린다(접속 동기화)",
			function(make)
				local world = make(false)
				world.setBaseFolder("BaseNorth", { [ATTR_STATE] = HALF, [ATTR_AT] = world.serverTime() + 600 })
				world.setFaction("Military")
				return rowCount(world) == 1
			end,
		},
		{
			"민간인에게는 접속 동기화를 하지 않는다",
			function(make)
				local world = make(false)
				world.setBaseFolder("BaseNorth", { [ATTR_STATE] = HALF, [ATTR_AT] = world.serverTime() + 600 })
				world.setFaction("Civilian")
				world.stepClient(0.2)
				return rowCount(world) == 0 and stateOf(world).SyncedFor == nil
			end,
		},
		{
			"진영이 대상이 아니게 되면 알림을 비운다",
			function(make)
				local world = make()
				world.fireBaseStatus(half(world, "BaseNorth"))
				local before = rowCount(world)
				world.setFaction("Civilian")
				return before == 1 and rowCount(world) == 0
			end,
		},
		{
			"시간이 지나 만료된 토스트는 화면과 목록에서 사라진다",
			function(make)
				local world = make()
				world.fireBaseStatus(half(world, "BaseNorth"))
				world.stepClient(TOAST_SECONDS + 1)
				return rowCount(world) == 0 and stateOf(world).ToastCount == 0
			end,
		},
		{
			"Heartbeat 연결은 토스트가 있는 동안만 있고 모두 사라지면 끊긴다",
			function(make)
				local world = make()
				local idle = world.heartbeatCount()
				world.fireBaseStatus(half(world, "BaseNorth"))
				local active = world.heartbeatCount()
				world.stepClient(TOAST_SECONDS + 1)
				return idle == 0 and active == 1 and world.heartbeatCount() == 0
			end,
		},
		{
			"형식이 틀린 페이로드는 무시한다(토스트도 Heartbeat 도 없다)",
			function(make)
				local world = make()
				for _, payload in
					{
						{ BaseId = "BaseNorth", Event = "Exploded", RebuildAt = 100, ServerTime = 1 },
						{ BaseId = "", Event = HALF, RebuildAt = 100, ServerTime = 1 },
						{ BaseId = "BaseNorth", Event = HALF, RebuildAt = 0, ServerTime = 1 },
						"문자열",
					}
				do
					pcall(world.fireBaseStatus, payload)
				end
				return stateOf(world).ToastCount == 0 and rowCount(world) == 0 and world.heartbeatCount() == 0
			end,
		},
		{
			"동시에 보이는 토스트는 MaxVisible 개까지만 갖고 있다",
			function(make)
				local world = make()
				for index = 1, MAX_VISIBLE + 2 do
					world.fireBaseStatus(half(world, "Base" .. index))
				end
				return rowCount(world) == MAX_VISIBLE and stateOf(world).ToastCount == MAX_VISIBLE
			end,
		},
		{
			"재건 알림이 그 기지의 반파 토스트를 지운다(다른 기지 것은 남는다)",
			function(make)
				local world = make()
				world.fireBaseStatus(half(world, "BaseNorth"))
				world.fireBaseStatus(half(world, "BaseSouthwest"))
				world.fireBaseStatus(rebuilt(world, "BaseNorth"))
				return rowCount(world) == 2 and stateOf(world).ToastCount == 2
			end,
		},
		{
			"반파·재건이 반복돼도 매번 보이고 중복 제거 키는 쌓이지 않는다",
			function(make)
				local world = make()
				for cycle = 1, 3 do
					world.fireBaseStatus(half(world, "BaseNorth", REBUILD_SECONDS - cycle))
					if rowCount(world) ~= 1 then
						return false
					end
					world.fireBaseStatus(rebuilt(world, "BaseNorth"))
					if rowCount(world) ~= 1 or stateOf(world).SeenCount ~= 1 then
						return false
					end
					world.stepClient(TOAST_SECONDS + 1)
				end
				return true
			end,
		},
	}

	t.describe("BaseController 변이(8단계)", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expect(failed(CHECKS, nil)).toEqual({})
		end)

		for _, case in
			{
				{
					"중복 제거 삭제",
					{ { "if not BaseUiState.accept(s.seen, event) then", "if false then" } },
					"같은 이벤트가 또 와도 토스트는 한 번만 보인다",
				},
				{
					"접속 동기화 삭제",
					{ { "BaseUiState.eventsFromAttributes(bases, nowSeconds())", "{}" } },
					"군인이 되면 폴더 Attribute 의 이미 반파인 기지를 알린다(접속 동기화)",
				},
				{
					"진영 대상 확인 삭제",
					{
						{
							"local isTarget = faction ~= nil and s.notifyFactions[faction] == true",
							"local isTarget = faction ~= nil",
						},
					},
					"민간인에게는 접속 동기화를 하지 않는다",
				},
				{
					"대상이 아니게 되면 비우기 삭제",
					{ { "if #s.toasts > 0 or next(s.seen) ~= nil then", "if false then" } },
					"진영이 대상이 아니게 되면 알림을 비운다",
				},
				{
					"만료 삭제",
					{ { "if now - toast.At < s.toastSeconds then", "if true then" } },
					"시간이 지나 만료된 토스트는 화면과 목록에서 사라진다",
				},
				{
					"Heartbeat 상시 연결",
					{ { "if s.destroyed or #s.toasts == 0 then", "if s.destroyed then" } },
					"Heartbeat 연결은 토스트가 있는 동안만 있고 모두 사라지면 끊긴다",
				},
				{
					"형식 검증 삭제",
					{ { "local event = BaseUiState.parseEvent(s.clientCfg, raw)", "local event = raw" } },
					"형식이 틀린 페이로드는 무시한다(토스트도 Heartbeat 도 없다)",
				},
				{
					"MaxVisible 상한 삭제",
					{ { "while #s.toasts > s.maxVisible do", "while false do" } },
					"동시에 보이는 토스트는 MaxVisible 개까지만 갖고 있다",
				},
				{
					"Rebuilt 의 반파 토스트 정리 삭제",
					{
						{
							"if not (toast.Event.BaseId == event.BaseId and toast.Event.Event == Names.BaseEvent.HalfDestroyed) then",
							"if true then",
						},
					},
					"재건 알림이 그 기지의 반파 토스트를 지운다(다른 기지 것은 남는다)",
				},
				{
					"Rebuilt 이전 키 정리 삭제",
					{ { "clearBaseKeys(s, event.BaseId, key)", "" } },
					"반파·재건이 반복돼도 매번 보이고 중복 제거 키는 쌓이지 않는다",
				},
				{
					"새 반파의 재건 키 정리 삭제",
					{ { "if keys[rebuiltKey] then", "if false then" } },
					"반파·재건이 반복돼도 매번 보이고 중복 제거 키는 쌓이지 않는다",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				local list = failed(CHECKS, case[2])
				expect(#list).toBeGreaterThan(0)
				expect(table.find(list, case[3]) ~= nil).toBe(true)
			end)
		end
	end)
end
