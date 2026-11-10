--!nonstrict
-- 시험 지원 ClientWorld 의 9a단계 확장 스펙: opts.destruction(기본 동작 불변·다른 부품을 강제하지 않음)·Destruction.Debris 수신 흉내(fireDebris)·
-- 잔해 페이로드 도우미(debrisPayload)·Workspace.DebrisFx 읽기(debrisParts)·가짜 시계(stepClient)·CFrame.fromAxisAngle.
-- 클라이언트 잔해 시뮬레이션 스펙(client_debris_sim·destruction_client_mutation)이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-9a.md §9.1. 서버는 serviceworld_destruction, 세계와 무관한 부분은 destructionworld 스펙.)
-- 이 스펙은 DebrisController·DebrisFx 구현에 기대지 않는다: 컨트롤러는 손으로 만든 구독자로 대신한다.
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ClientWorld = require("../../support/ClientWorld")
	local DestructionWorld = require("../../support/DestructionWorld")
	local expect = t.expect

	local REMOTE = "Destruction.Debris"
	local HELPERS = { "debrisPayload", "fireDebris", "debrisParts", "stepClient", "destructionOpts" }
	local Names = t.load("shared/Names")

	local function newWorld(extra)
		local opts = { destruction = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		return ClientWorld.new(opts)
	end

	-- 컨트롤러 대신 이벤트를 받는 구독자(world.fire 는 구독이 있어야 한다)
	local function subscribe(world)
		local received = {}
		world.net.onClientEvent(REMOTE, function(payload)
			table.insert(received, payload)
		end)
		return received
	end

	-- DebrisFx 가 만들 모양의 로컬 폴더(Workspace.DebrisFx)와 파트
	local function addDebrisFolder(world, partCount)
		local folder = world.newInstance("Folder")
		folder.Name = Names.Folder.DebrisFx
		folder.Parent = world.workspace
		local parts = {}
		for index = 1, partCount do
			local part = world.newInstance("Part")
			part.Name = "Debris" .. index
			part.Parent = folder
			table.insert(parts, part)
		end
		return folder, parts
	end

	t.describe("opts.destruction 을 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("9a 도우미가 없다(다른 부품만 켠 세계 포함)", function()
			for _, opts in { {}, { base = true }, { touchOnly = true }, { destruction = false } } do
				local world = ClientWorld.new(opts)
				for _, key in { "debrisPayload", "fireDebris", "debrisParts", "destructionOpts" } do
					expect(world[key]).toBeNil()
				end
			end
		end)

		t.test("켜면 도우미가 모두 있다", function()
			local world = newWorld()
			for _, key in HELPERS do
				expect(world[key]).never.toBeNil()
			end
		end)

		t.test("켜도 다른 부품(8단계·괴수·차량 등)을 강제로 켜지 않는다", function()
			local world = newWorld()
			for _, key in { "toastRows", "fireBaseStatus", "addLocalMonster", "addLocalHuman", "fireVehicleSnapshot" } do
				expect(world[key]).toBeNil()
			end
			expect(world.playerGui).never.toBeNil()
		end)
	end)

	t.describe("Destruction.Debris 수신 흉내", function()
		t.test("debrisPayload 는 DestructionWorld.payload 와 같은 모양이다", function()
			local world = newWorld()
			local payload = world.debrisPayload({ count = 4, Seq = 9 })
			expect(payload.Seq).toBe(9)
			expect(payload.Total).toBe(4)
			expect(#payload.Pieces).toBe(24)
			expect(world.debrisPayload()).toEqual(DestructionWorld.payload())
		end)

		t.test(
			"fireDebris: 구독자가 같은 페이로드를 받는다(같은 프레임 갱신까지 처리)",
			function()
				local world = newWorld()
				local received = subscribe(world)
				local payload = world.debrisPayload({ count = 2 })
				world.fireDebris(payload)
				expect(#received).toBe(1)
				expect(received[1]).toBe(payload)
			end
		)

		t.test("구독 전의 fireDebris 는 시험 오류(조용히 사라지지 않는다)", function()
			local world = newWorld()
			expect(function()
				world.fireDebris(world.debrisPayload())
			end).toThrow("아직 구독하지 않은 이벤트")
		end)

		t.test("이름은 Names.Remote.DestructionDebris 와 같다(다른 리모트로는 안 간다)", function()
			expect(REMOTE).toBe(Names.Remote.DestructionDebris)
			local world = newWorld()
			local received = subscribe(world)
			local other = 0
			world.net.onClientEvent("Some.OtherEvent", function()
				other += 1
			end)
			world.fire("Some.OtherEvent", {})
			expect(other).toBe(1)
			expect(#received).toBe(0)
			world.fireDebris(world.debrisPayload())
			expect(#received).toBe(1)
			expect(other).toBe(1)
		end)
	end)

	t.describe("Workspace.DebrisFx 읽기", function()
		t.test("폴더가 없으면 빈 목록", function()
			local world = newWorld()
			expect(#world.debrisParts()).toBe(0)
		end)

		t.test("폴더의 자식 파트 목록(만든 순서), 파괴하면 줄어든다", function()
			local world = newWorld()
			local _, parts = addDebrisFolder(world, 3)
			local listed = world.debrisParts()
			expect(#listed).toBe(3)
			expect(listed[1]).toBe(parts[1])
			expect(listed[3]).toBe(parts[3])
			parts[2]:Destroy()
			expect(#world.debrisParts()).toBe(2)
		end)

		t.test("돌려준 목록은 사본이다(고쳐도 폴더는 그대로)", function()
			local world = newWorld()
			addDebrisFolder(world, 2)
			local listed = world.debrisParts()
			table.clear(listed)
			expect(#world.debrisParts()).toBe(2)
		end)

		t.test("이름이 DebrisFx 가 아닌 폴더는 보지 않는다", function()
			local world = newWorld()
			local folder = addDebrisFolder(world, 2)
			folder.Name = "Other"
			expect(#world.debrisParts()).toBe(0)
		end)
	end)

	t.describe("가짜 시계와 Heartbeat", function()
		t.test(
			"stepClient(초) 는 가짜 시계를 흘리고 Heartbeat 를 쏜다(걸음은 기본 0.1초)",
			function()
				local world = newWorld()
				local beats = 0
				world.heartbeat:Connect(function()
					beats += 1
				end)
				world.stepClient(1)
				expect(world.now).toBeNear(1, 1e-9)
				expect(beats).toBe(10)
				world.stepClient(1, 0.5)
				expect(world.now).toBeNear(2, 1e-9)
				expect(beats).toBe(12)
			end
		)

		t.test("stepClient 는 대기(task.delay) 스레드도 시계에 맞춰 깨운다", function()
			local world = newWorld()
			local fired = world.runSource([[
				local state = { count = 0 }
				task.delay(0.5, function()
					state.count += 1
				end)
				return state
			]])
			world.stepClient(0.4)
			expect(fired.count).toBe(0)
			world.stepClient(0.2)
			expect(fired.count).toBe(1)
		end)

		t.test("8단계 부품과 같이 켜도 8단계 stepClient 가 그대로다(덮어쓰지 않는다)", function()
			local world = ClientWorld.new({ base = true, destruction = true })
			world.stepClient(0.3)
			expect(world.now).toBeNear(0.3, 1e-9)
		end)

		t.test(
			"Heartbeat 연결 수는 컨트롤러를 안 올리면 0 이다(연결은 컨트롤러·뷰 몫)",
			function()
				local world = newWorld()
				expect(world.heartbeatCount()).toBe(0)
			end
		)
	end)

	t.describe("모바일 토글(기존 opts.touchOnly)", function()
		t.test("touchOnly = true 면 터치만 있는 기기, 아니면 키보드 기기", function()
			local mobile = newWorld({ touchOnly = true })
			expect(mobile.uis.TouchEnabled).toBe(true)
			expect(mobile.uis.KeyboardEnabled).toBe(false)
			local pc = newWorld()
			expect(pc.uis.TouchEnabled).toBe(false)
			expect(pc.uis.KeyboardEnabled).toBe(true)
		end)

		t.test("Config.Platform 의 DebrisScale 을 world.config 에서 읽고 시험이 고칠 수 있다", function()
			local world = newWorld({
				config = function(config)
					config.Platform.Mobile.DebrisScale = 0.25
				end,
			})
			expect(world.config.Platform.Mobile.DebrisScale).toBe(0.25)
			expect(world.config.Platform.Pc.DebrisScale).toBe(1)
		end)

		t.test("Config.Destruction 도 시험이 고쳐서 경계값을 시험한다(동시 상한 등)", function()
			local world = newWorld({
				config = function(config)
					config.Destruction.Debris.Client.MaxLiveParts = 3
				end,
			})
			expect(world.config.Destruction.Debris.Client.MaxLiveParts).toBe(3)
		end)
	end)

	t.describe("가짜 환경의 CFrame.fromAxisAngle(DebrisFx 가 잔해를 돌린다)", function()
		t.test("클라이언트 모듈 환경에서 CFrame.fromAxisAngle 을 쓸 수 있다", function()
			local world = newWorld()
			local rotated = world.runSource([[
				local rotation = CFrame.fromAxisAngle(Vector3.new(0, 1, 0), math.pi / 2)
				return rotation:VectorToWorldSpace(Vector3.new(1, 0, 0))
			]])
			expect(rotated.X).toBeNear(0, 1e-9)
			expect(rotated.Z).toBeNear(-1, 1e-9)
		end)

		t.test("잔해 파트처럼 CFrame 을 쓰고 Position 으로 읽는다(위치 × 회전)", function()
			local world = newWorld()
			local part = world.newInstance("Part")
			part.CFrame = world.runSource(
				"return CFrame.new(Vector3.new(10, 20, 30)) * CFrame.fromAxisAngle(Vector3.new(1, 0, 0), 0.5)"
			)
			expect(part.Position.X).toBeNear(10, 1e-9)
			expect(part.Position.Y).toBeNear(20, 1e-9)
			expect(part.Position.Z).toBeNear(30, 1e-9)
		end)
	end)
end
