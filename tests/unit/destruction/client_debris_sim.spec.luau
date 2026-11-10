--!nonstrict
-- 9a단계 클라이언트 잔해 연출 시뮬레이션 스펙(계약 §9.2): 실제 DebrisController·Ui/DebrisFx 소스를 가짜 클라이언트 세계(ClientWorld, opts.destruction)에서 실행한다.
--   사양: "잔해는 일정 시간 뒤 제거한다." / 공통: PC·모바일, 서버 권한(잔해는 표시만), 수치는 Config 임시값.
--   이벤트 → 로컬 파트 생성(Anchored·충돌 없음·크기·색)·Debris.Seconds 뒤 제거·마지막 FadeSeconds 페이드·Config.Platform 배율(모바일 개수 감소)·동시 상한·
--   잘못된 페이로드 무시·Heartbeat 연결은 잔해가 있는 동안만·착지 뒤 정지·서버 통신 없음·Init 재호출 안전.
-- 주의: 가짜 Instance 는 toEqual 이 항상 같다고 보므로 인스턴스는 toBe 로 비교한다. 배율·상한·수명 값은 시험이 Config 를 직접 정해서 경계값을 시험한다(임시값 조정에 흔들리지 않게).
-- 주의: DestructionWorld.payload 의 Color 는 서버 DebrisPlan.payload 와 같은 배열 [1]~[3](0~255)이다. payloadOf 는 시험이 정한 색(COLOR)으로 덮어쓸 뿐이다.
return function(t)
	local ClientWorld = require("../../support/ClientWorld")
	local expect = t.expect
	local Names = t.load("shared/Names")

	local REMOTE = Names.Remote.DestructionDebris
	local SECONDS = 10 -- 시험이 정하는 Debris.Seconds
	local FADE = 1 -- 시험이 정하는 Client.FadeSeconds
	local MAX_LIVE = 96 -- 시험이 정하는 Client.MaxLiveParts
	local COLOR = { 100, 110, 120 }

	local function configure(extra)
		return function(config)
			config.Platform.Mobile.DebrisScale = 0.5
			config.Platform.Pc.DebrisScale = 1
			config.Destruction.Debris.Seconds = SECONDS
			config.Destruction.Debris.Client.FadeSeconds = FADE
			config.Destruction.Debris.Client.MaxLiveParts = MAX_LIVE
			if extra ~= nil then
				extra(config)
			end
		end
	end

	-- 컨트롤러를 올리고 부팅한 세계. mobile = 터치만 있는 기기
	local function newWorld(mobile, extraConfig)
		local world = ClientWorld.new({
			controllers = { "DebrisController" },
			destruction = true,
			touchOnly = mobile == true,
			config = configure(extraConfig),
		})
		world.boot()
		return world
	end

	local function payloadOf(world, o)
		local payload = world.debrisPayload(o)
		payload.Color = (o and o.rgb) or { COLOR[1], COLOR[2], COLOR[3] } -- 시험이 정한 색(배열 0~255)
		return payload
	end

	local function stateOf(world)
		return world.controllers.DebrisController.getState()
	end

	local function sendCount(world, count, o)
		local options = o or {}
		options.count = count
		world.fireDebris(payloadOf(world, options))
	end

	-- Workspace 에서 이름이 name 인 직계 자식 수(가짜 Workspace 에는 Camera 도 있다)
	local function childrenNamed(world, name)
		local count = 0
		for _, child in world.workspace:GetChildren() do
			if child.Name == name then
				count += 1
			end
		end
		return count
	end

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	t.describe("이벤트 → 로컬 잔해 파트", function()
		t.test(
			"조각마다 파트 하나: Anchored·충돌 없음·Massless·그림자 없음·크기·색·처음 자리",
			function()
				local world = newWorld(false)
				world.fireDebris(payloadOf(world, {
					pieces = { { 10, 30, 0, 4, 6, 3 }, { 20, 40, 5, 8, 2, 5 } },
					Yaw = 0,
				}))
				local parts = world.debrisParts()
				expect(#parts).toBe(2)
				for _, part in parts do
					expect(part.ClassName).toBe("Part")
					expect(part.Anchored).toBe(true)
					expect(part.CanCollide).toBe(false)
					expect(part.CanQuery).toBe(false)
					expect(part.CanTouch).toBe(false)
					expect(part.Massless).toBe(true)
					expect(part.CastShadow).toBe(false)
					expect(part.Material).toBe("Material.SmoothPlastic")
					expect(part.Color.R).toBe(COLOR[1])
					expect(part.Color.G).toBe(COLOR[2])
					expect(part.Color.B).toBe(COLOR[3])
					expect(part.Transparency).toBe(0)
				end
				expect(parts[1].Size.X).toBe(4)
				expect(parts[1].Size.Y).toBe(6)
				expect(parts[1].Size.Z).toBe(3)
				expect(parts[2].Size.X).toBe(8)
				expect(parts[2].Size.Y).toBe(2)
				expect(parts[2].Size.Z).toBe(5)
				near(parts[1].Position, 10, 30, 0)
				near(parts[2].Position, 20, 40, 5)
			end
		)

		t.test(
			"파트는 Workspace.DebrisFx 로컬 폴더에 있고 Workspace 에 더해지는 것은 그 폴더뿐이다(건물 조각은 건드리지 않는다)",
			function()
				local world = newWorld(false)
				sendCount(world, 3)
				local folder = world.workspace:FindFirstChild(Names.Folder.DebrisFx)
				expect(folder).never.toBeNil()
				expect(#folder:GetChildren()).toBe(3)
				expect(childrenNamed(world, Names.Folder.DebrisFx)).toBe(1)
				expect(#world.workspace:GetChildren()).toBe(2) -- 가짜 Camera + DebrisFx
				expect(world.workspace:FindFirstChild(Names.Folder.BuildingPieces)).toBeNil()
			end
		)

		t.test("처음 자리의 방향은 건물 Yaw 를 따른다(Yaw 90 도면 로컬 +X 가 월드 -Z)", function()
			local world = newWorld(false)
			sendCount(world, 1, { Yaw = 90 })
			local part = world.debrisParts()[1]
			local axis = part.CFrame:VectorToWorldSpace(world.runSource("return Vector3.new(1, 0, 0)"))
			expect(axis.X).toBeNear(0, 1e-6)
			expect(axis.Z).toBeNear(-1, 1e-6)
		end)

		t.test("서버와 통신하지 않는다(호출·발송 없음), 오류도 없다", function()
			local world = newWorld(false)
			sendCount(world, 4)
			world.stepClient(SECONDS + 1)
			expect(#world.requests).toBe(0)
			expect(#world.firedServer(REMOTE)).toBe(0)
			expect(#world.errors).toBe(0)
		end)
	end)

	t.describe("낙하와 착지(해석적 — 물리 엔진 없음)", function()
		t.test("충격 방향(+X)으로 날아가며 내려와 땅(GroundY + 높이/2)에 닿는다", function()
			local world = newWorld(false)
			sendCount(world, 3, { GroundY = 20, Dir = { 1, 0, 0 } })
			local startX = { 10, 20, 30 }
			world.stepClient(0.1)
			for _, part in world.debrisParts() do
				expect(part.Position.Y).never.toBeNear(30, 1e-6) -- 움직이기 시작했다
			end
			world.stepClient(3)
			for index, part in world.debrisParts() do
				expect(part.Position.Y).toBeNear(23, 1e-6) -- 20 + 6 / 2
				expect(part.Position.X).toBeGreaterThan(startX[index])
			end
		end)

		t.test("착지한 잔해는 이후 움직이지 않는다(위치·방향 불변)", function()
			local world = newWorld(false)
			sendCount(world, 2)
			world.stepClient(3)
			local before = {}
			for index, part in world.debrisParts() do
				before[index] = part.CFrame
			end
			world.stepClient(2)
			for index, part in world.debrisParts() do
				expect(part.CFrame).toBe(before[index]) -- 같은 CFrame 값을 다시 쓰지 않았다
			end
		end)

		t.test("처음부터 땅 아래에 있는 조각은 첫 갱신에 땅 위로 놓이고 멈춘다", function()
			local world = newWorld(false)
			world.fireDebris(payloadOf(world, { pieces = { { 0, 21, 0, 4, 6, 3 } }, GroundY = 20 }))
			world.stepClient(0.1)
			near(world.debrisParts()[1].Position, 0, 23, 0)
		end)
	end)

	t.describe(
		"제거와 페이드: Debris.Seconds 뒤 제거, 마지막 FadeSeconds 동안 투명해진다",
		function()
			t.test("페이드 시작 전까지는 불투명, 시작하면 선형으로 투명해진다", function()
				local world = newWorld(false)
				sendCount(world, 2)
				world.stepClient(SECONDS - FADE, 0.5)
				expect(world.debrisParts()[1].Transparency).toBe(0)
				world.stepClient(FADE / 2, 0.5)
				expect(world.debrisParts()[1].Transparency).toBeNear(0.5, 1e-6)
				expect(world.debrisParts()[2].Transparency).toBeNear(0.5, 1e-6)
			end)

			t.test("정확히 Debris.Seconds 가 되면 제거된다(그 직전에는 남아 있다)", function()
				local world = newWorld(false)
				sendCount(world, 3)
				world.stepClient(SECONDS - 0.5, 0.5)
				expect(#world.debrisParts()).toBe(3)
				expect(stateOf(world).Live).toBe(3)
				world.stepClient(0.5, 0.5)
				expect(#world.debrisParts()).toBe(0)
				expect(stateOf(world).Live).toBe(0)
				expect(stateOf(world).Spawned).toBe(3) -- 누적 생성 수는 그대로
			end)

			t.test(
				"잔해마다 자기 나이로 제거된다(나중에 생긴 것은 나중에 사라진다)",
				function()
					local world = newWorld(false)
					sendCount(world, 2)
					world.stepClient(SECONDS - 1, 0.5)
					sendCount(world, 3)
					world.stepClient(1, 0.5) -- 첫 묶음 2개는 SECONDS 가 됨
					expect(#world.debrisParts()).toBe(3)
					world.stepClient(SECONDS - 1.5, 0.5) -- 둘째 묶음은 나이 SECONDS - 0.5
					expect(#world.debrisParts()).toBe(3)
					world.stepClient(0.5, 0.5)
					expect(#world.debrisParts()).toBe(0)
				end
			)

			t.test("Debris.Seconds 를 Config 로 바꾸면 그대로 따른다", function()
				local world = newWorld(false, function(config)
					config.Destruction.Debris.Seconds = 4
				end)
				sendCount(world, 1)
				world.stepClient(3.5, 0.5)
				expect(#world.debrisParts()).toBe(1)
				world.stepClient(0.5, 0.5)
				expect(#world.debrisParts()).toBe(0)
			end)
		end
	)

	t.describe("Config.Platform 배율(PC·모바일)과 동시 상한", function()
		for _, case in
			{
				{ "PC(배율 1): 요청한 만큼", false, 24, 24 },
				{ "PC: 1개", false, 1, 1 },
				{ "모바일(배율 0.5): 절반", true, 24, 12 },
				{ "모바일: 홀수 5 → 올림 3", true, 5, 3 },
				{ "모바일: 1개 → 1", true, 1, 1 },
			}
		do
			t.test(case[1], function()
				local world = newWorld(case[2])
				sendCount(world, case[3])
				expect(#world.debrisParts()).toBe(case[4])
				expect(stateOf(world).Live).toBe(case[4])
			end)
		end

		t.test("모바일은 앞에서부터 그 개수만 띄운다(1~3번 조각)", function()
			local world = newWorld(true)
			sendCount(world, 5)
			local parts = world.debrisParts()
			expect(#parts).toBe(3)
			for index, part in parts do
				near(part.Position, index * 10, 30, 0)
			end
		end)

		t.test("배율은 Config.Platform 에서 읽는다(모바일 0.25 → 8개 중 2개)", function()
			local world = newWorld(true, function(config)
				config.Platform.Mobile.DebrisScale = 0.25
			end)
			sendCount(world, 8)
			expect(#world.debrisParts()).toBe(2)
		end)

		t.test("배율 0 이면 잔해가 없다(이벤트는 받아들인 것으로 센다)", function()
			local world = newWorld(false, function(config)
				config.Platform.Pc.DebrisScale = 0
			end)
			sendCount(world, 4)
			expect(#world.debrisParts()).toBe(0)
			expect(stateOf(world).Events).toBe(1)
			expect(world.heartbeatCount()).toBe(0)
		end)

		for _, case in
			{
				-- { 이름, 모바일?, 이벤트당 조각, 동시 상한, 이벤트 횟수별 기대 살아 있는 수 }
				{ "PC: 동시 상한 20(8개씩 → 8, 16, 20, 20)", false, 8, 20, { 8, 16, 20, 20 } },
				{
					"모바일: 상한 20 × 0.5 = 10(8개 → 4개씩 → 4, 8, 10, 10)",
					true,
					8,
					20,
					{ 4, 8, 10, 10 },
				},
			}
		do
			t.test(case[1], function()
				local world = newWorld(case[2], function(config)
					config.Destruction.Debris.Client.MaxLiveParts = case[4]
				end)
				for index, expected in case[5] do
					sendCount(world, case[3])
					expect({ index, stateOf(world).Live, #world.debrisParts() }).toEqual({ index, expected, expected })
				end
			end)
		end

		t.test("상한에 막혔다가 잔해가 사라지면 다시 띄운다", function()
			local world = newWorld(false, function(config)
				config.Destruction.Debris.Client.MaxLiveParts = 5
			end)
			sendCount(world, 8)
			expect(#world.debrisParts()).toBe(5)
			sendCount(world, 3)
			expect(#world.debrisParts()).toBe(5)
			world.stepClient(SECONDS, 0.5)
			expect(#world.debrisParts()).toBe(0)
			sendCount(world, 3)
			expect(#world.debrisParts()).toBe(3)
		end)
	end)

	t.describe("잘못된 페이로드는 이벤트 전체를 무시한다", function()
		local function copyOf(payload)
			local copy = table.clone(payload)
			copy.Color = table.clone(payload.Color)
			copy.Dir = table.clone(payload.Dir)
			copy.Pieces = table.clone(payload.Pieces)
			return copy
		end

		-- 각 항목 = { 이름, 올바른 페이로드를 받아 보낼 값을 돌려주는 함수 }
		local function edit(change)
			return function(p)
				change(p)
				return p
			end
		end

		local BAD = {
			{
				"표가 아님",
				function()
					return "문자열"
				end,
			},
			{
				"nil",
				function()
					return nil
				end,
			},
			{ "Seq 없음", edit(function(p)
				p.Seq = nil
			end) },
			{ "Seq 음수", edit(function(p)
				p.Seq = -1
			end) },
			{ "Seq 소수", edit(function(p)
				p.Seq = 1.5
			end) },
			{ "Yaw 가 NaN", edit(function(p)
				p.Yaw = 0 / 0
			end) },
			{ "GroundY 가 무한", edit(function(p)
				p.GroundY = math.huge
			end) },
			{ "Color 없음", edit(function(p)
				p.Color = nil
			end) },
			{ "Color 256", edit(function(p)
				p.Color[1] = 256
			end) },
			{ "Dir 없음", edit(function(p)
				p.Dir = nil
			end) },
			{ "Total 이 조각 수보다 작음", edit(function(p)
				p.Total = 1
			end) },
			{ "조각 길이가 6의 배수가 아님", edit(function(p)
				table.remove(p.Pieces)
			end) },
			{ "조각이 하나도 없음", edit(function(p)
				p.Pieces = {}
			end) },
			{ "조각 크기가 0", edit(function(p)
				p.Pieces[4] = 0
			end) },
			{ "값이 NaN", edit(function(p)
				p.Pieces[2] = 0 / 0
			end) },
		}

		t.test("형식이 틀린 이벤트는 파트·Heartbeat 를 만들지 않고 오류도 없다", function()
			local world = newWorld(false)
			local rejected = 0
			for _, case in BAD do
				world.fireDebris(case[2](copyOf(payloadOf(world, { count = 3, Total = 3 }))))
				rejected += 1
				expect({ case[1], #world.debrisParts(), world.heartbeatCount() }).toEqual({ case[1], 0, 0 })
				expect({ case[1], stateOf(world).Rejected }).toEqual({ case[1], rejected })
			end
			expect(stateOf(world).Events).toBe(0)
			expect(#world.errors).toBe(0)
		end)

		t.test(
			"조각 수가 이벤트 상한(MaxPiecesPerEvent)을 넘거나, 한 변이 MaxPieceSize 를 넘으면 무시, 경계값은 받는다",
			function()
				local world = newWorld(false)
				local maxPieces = world.config.Destruction.Debris.MaxPiecesPerEvent
				local maxSize = world.config.Destruction.Debris.Client.MaxPieceSize
				sendCount(world, maxPieces + 1)
				expect(#world.debrisParts()).toBe(0)
				world.fireDebris(payloadOf(world, { pieces = { { 0, 30, 0, maxSize + 1, 1, 1 } } }))
				expect(#world.debrisParts()).toBe(0)
				expect(stateOf(world).Rejected).toBe(2)
				world.fireDebris(payloadOf(world, { pieces = { { 0, 30, 0, maxSize, 1, 1 } } }))
				expect(#world.debrisParts()).toBe(1)
				expect(stateOf(world).Events).toBe(1)
			end
		)

		t.test("무시한 뒤에도 올바른 이벤트는 정상으로 처리한다", function()
			local world = newWorld(false)
			world.fireDebris("쓰레기")
			sendCount(world, 3)
			expect(#world.debrisParts()).toBe(3)
			expect(stateOf(world).Rejected).toBe(1)
			expect(stateOf(world).Events).toBe(1)
		end)
	end)

	t.describe("Heartbeat 연결은 잔해가 있는 동안만", function()
		t.test("잔해가 없으면 없고, 생기면 하나, 모두 사라지면 끊긴다", function()
			local world = newWorld(false)
			expect(world.heartbeatCount()).toBe(0)
			expect(stateOf(world).Ticking).toBe(false)
			sendCount(world, 2)
			expect(world.heartbeatCount()).toBe(1)
			expect(stateOf(world).Ticking).toBe(true)
			sendCount(world, 2) -- 또 와도 연결은 하나
			expect(world.heartbeatCount()).toBe(1)
			world.stepClient(SECONDS - 0.5, 0.5)
			expect(world.heartbeatCount()).toBe(1)
			world.stepClient(0.5, 0.5)
			expect(#world.debrisParts()).toBe(0)
			expect(world.heartbeatCount()).toBe(0)
			expect(stateOf(world).Ticking).toBe(false)
			sendCount(world, 1) -- 다시 생기면 다시 연결
			expect(world.heartbeatCount()).toBe(1)
		end)

		t.test("Init 에서는 Heartbeat 도 서버 호출도 만들지 않는다(대기 없음)", function()
			local world = ClientWorld.new({
				controllers = { "DebrisController" },
				destruction = true,
				config = configure(),
			})
			world.init()
			expect(world.heartbeatCount()).toBe(0)
			expect(#world.requests).toBe(0)
			expect(#world.debrisParts()).toBe(0)
			expect(world.workspace:FindFirstChild(Names.Folder.DebrisFx)).never.toBeNil() -- 로컬 폴더는 Init 이 만든다
			expect(#world.errors).toBe(0)
		end)
	end)

	t.describe("수명주기", function()
		t.test(
			"Init·Start 를 다시 불러도 구독이 겹치지 않는다(이벤트 하나 → 잔해는 한 번만)",
			function()
				local world = newWorld(false)
				world.init()
				world.start()
				expect(world.clientEvents[REMOTE]:Count()).toBe(1)
				sendCount(world, 3)
				expect(#world.debrisParts()).toBe(3)
				expect(childrenNamed(world, Names.Folder.DebrisFx)).toBe(1) -- 낡은 폴더는 정리됐다
			end
		)

		t.test("내 플레이어가 사라지면 정리한다(파트·Heartbeat·구독)", function()
			local world = newWorld(false)
			sendCount(world, 3)
			world.player:Destroy()
			world.flush()
			expect(#world.debrisParts()).toBe(0)
			expect(world.heartbeatCount()).toBe(0)
			expect(world.clientEvents[REMOTE]:Count()).toBe(0)
			expect(world.controllers.DebrisController.getState()).toBeNil()
		end)

		t.test("Priority 는 77(BaseController 76 뒤)", function()
			local world = newWorld(false)
			expect(world.controllers.DebrisController.Priority).toBe(77)
		end)
	end)
end
