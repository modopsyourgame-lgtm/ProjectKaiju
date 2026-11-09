--!nonstrict
-- 시험 지원 ClientWorld 의 4단계 확장 스펙: UserInputService 이벤트·입력 도우미, 카메라(ViewportPointToRay), workspace:Raycast(+RaycastParams),
-- 로컬 캐릭터, RenderStepped·BindToRenderStep, Net.fireServer 기록, FX 용 Part 최소 지원, Vector2 산술.
-- CombatController·CombatHudView·CombatFx 의 시뮬레이션 스펙이 이 훅을 믿고 쓰므로, 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-4.md §9.1. 기존 클라이언트 시험이 그대로 통과하는지는 기존 스펙들이 확인한다.)
return function(t)
	local ClientWorld = require("../../support/ClientWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3

	local function near(vector, x, y, z)
		t.expect(vector.X).toBeNear(x, 1e-6)
		t.expect(vector.Y).toBeNear(y, 1e-6)
		t.expect(vector.Z).toBeNear(z, 1e-6)
	end

	-- UserInputService 의 세 이벤트를 기록하는 탐침
	local function probeInput(world)
		return world.runSource([[
			local UIS = game:GetService("UserInputService")
			local probe = { began = {}, ended = {}, changed = {}, uis = UIS }
			UIS.InputBegan:Connect(function(input, gameProcessed)
				table.insert(probe.began, { input = input, gp = gameProcessed })
			end)
			UIS.InputEnded:Connect(function(input, gameProcessed)
				table.insert(probe.ended, { input = input, gp = gameProcessed })
			end)
			UIS.InputChanged:Connect(function(input, gameProcessed)
				table.insert(probe.changed, { input = input, gp = gameProcessed })
			end)
			return probe
		]])
	end

	t.describe("입력: UserInputService", function()
		t.test(
			"키 누름: InputBegan(input, gameProcessed) — KeyCode·UserInputType(Keyboard)·UserInputState(Begin)",
			function()
				local world = ClientWorld.new({})
				local probe = probeInput(world)
				world.input.press("R")
				t.expect(#probe.began).toBe(1)
				local input = probe.began[1].input
				t.expect(input.KeyCode == world.runSource("return Enum.KeyCode.R")).toBe(true)
				t.expect(input.UserInputType == world.runSource("return Enum.UserInputType.Keyboard")).toBe(true)
				t.expect(input.UserInputState == world.runSource("return Enum.UserInputState.Begin")).toBe(true)
				t.expect(probe.began[1].gp).toBe(false)
			end
		)

		t.test("마우스·터치 이름은 UserInputType 이고 KeyCode 는 Unknown", function()
			local world = ClientWorld.new({})
			local probe = probeInput(world)
			world.input.press("MouseButton1")
			world.input.press("Touch", false, { 100, 200 })
			t.expect(probe.began[1].input.UserInputType == world.runSource("return Enum.UserInputType.MouseButton1"))
				.toBe(true)
			t.expect(probe.began[1].input.KeyCode == world.runSource("return Enum.KeyCode.Unknown")).toBe(true)
			t.expect(probe.began[2].input.UserInputType == world.runSource("return Enum.UserInputType.Touch"))
				.toBe(true)
			near(probe.began[2].input.Position, 100, 200, 0)
		end)

		t.test("gameProcessed 인자는 그대로 전달된다(채팅 입력 중 같은 상황)", function()
			local world = ClientWorld.new({})
			local probe = probeInput(world)
			world.input.press("MouseButton1", true)
			world.input.release("MouseButton1", true)
			t.expect(probe.began[1].gp).toBe(true)
			t.expect(probe.ended[1].gp).toBe(true)
			t.expect(probe.ended[1].input.UserInputState == world.runSource("return Enum.UserInputState.End"))
				.toBe(true)
		end)

		t.test("tap 은 누름 + 뗌, IsKeyDown·IsMouseButtonPressed 는 눌려 있는 동안만 참", function()
			local world = ClientWorld.new({})
			local probe = probeInput(world)
			local keyR = world.runSource("return Enum.KeyCode.R")
			local mouse1 = world.runSource("return Enum.UserInputType.MouseButton1")
			world.input.press("R")
			world.input.press("MouseButton1")
			t.expect(probe.uis:IsKeyDown(keyR)).toBe(true)
			t.expect(probe.uis:IsMouseButtonPressed(mouse1)).toBe(true)
			world.input.release("R")
			world.input.release("MouseButton1")
			t.expect(probe.uis:IsKeyDown(keyR)).toBe(false)
			t.expect(probe.uis:IsMouseButtonPressed(mouse1)).toBe(false)
			world.input.tap("One")
			t.expect(#probe.began).toBe(3)
			t.expect(#probe.ended).toBe(3)
		end)

		t.test("휠: InputChanged 의 MouseWheel, Position.Z = 굴린 방향(진짜 규약)", function()
			local world = ClientWorld.new({})
			local probe = probeInput(world)
			world.input.scroll(-1)
			world.input.scroll(1, true)
			t.expect(#probe.changed).toBe(2)
			t.expect(probe.changed[1].input.UserInputType == world.runSource("return Enum.UserInputType.MouseWheel"))
				.toBe(true)
			t.expect(probe.changed[1].input.Position.Z).toBe(-1)
			t.expect(probe.changed[2].input.Position.Z).toBe(1)
			t.expect(probe.changed[2].gp).toBe(true)
		end)

		t.test(
			"마우스 위치: 기본은 화면 가운데, moveMouse 로 바뀌고 MouseMovement 이벤트가 나간다",
			function()
				local world = ClientWorld.new({ screen = { 800, 600 } })
				local probe = probeInput(world)
				local location = probe.uis:GetMouseLocation()
				t.expect(location.X).toBe(400)
				t.expect(location.Y).toBe(300)
				world.input.moveMouse(10, 20)
				t.expect(probe.uis:GetMouseLocation().X).toBe(10)
				t.expect(
					probe.changed[1].input.UserInputType == world.runSource("return Enum.UserInputType.MouseMovement")
				)
					.toBe(true)
				near(probe.changed[1].input.Delta, -390, -280, 0)
			end
		)

		t.test("GetFocusedTextBox: 기본 nil, focusTextBox 로 정한 칸을 돌려준다", function()
			local world = ClientWorld.new({})
			local probe = probeInput(world)
			t.expect(probe.uis:GetFocusedTextBox()).toBeNil()
			local box = world.newInstance("TextBox")
			world.input.focusTextBox(box)
			t.expect(probe.uis:GetFocusedTextBox() == box).toBe(true)
			world.input.focusTextBox(nil)
			t.expect(probe.uis:GetFocusedTextBox()).toBeNil()
		end)

		t.test("핸들러 안의 task.defer 는 입력 도우미가 flush 한다(같은 프레임 갱신)", function()
			local world = ClientWorld.new({})
			local ran = world.runSource([[
				local state = { ran = false }
				game:GetService("UserInputService").InputBegan:Connect(function()
					task.defer(function()
						state.ran = true
					end)
				end)
				return state
			]])
			world.input.press("R")
			t.expect(ran.ran).toBe(true)
		end)
	end)

	t.describe("카메라: workspace.CurrentCamera", function()
		t.test("CurrentCamera 는 world.camera 이고 CFrame·FieldOfView·ViewportSize 를 가진다", function()
			local world = ClientWorld.new({ screen = { 1280, 720 } })
			t.expect(world.workspace.CurrentCamera == world.camera).toBe(true)
			t.expect(world.camera.FieldOfView).toBe(70)
			t.expect(world.camera.ViewportSize.X).toBe(1280)
			t.expect(world.camera.ViewportSize.Y).toBe(720)
			t.expect(world.runSource("return workspace.CurrentCamera") == world.camera).toBe(true)
		end)

		t.test(
			"화면 가운데의 레이는 카메라가 보는 방향이고 원점은 카메라 위치(길이 1)",
			function()
				local world = ClientWorld.new({ screen = { 1280, 720 } })
				world.lookCamera(Vector3.new(5, 10, 5), Vector3.new(5, 10, -95))
				local ray = world.camera:ViewportPointToRay(640, 360)
				near(ray.Origin, 5, 10, 5)
				near(ray.Direction, 0, 0, -1)
				t.expect(ray.Direction.Magnitude).toBeNear(1)
			end
		)

		t.test("lookCamera: 위·옆·비스듬한 방향도 중심 레이가 목표를 향한다", function()
			local world = ClientWorld.new({})
			for _, target in
				{ Vector3.new(0, 50, 0), Vector3.new(30, 0, 0), Vector3.new(-20, -10, 40), Vector3.new(7, 13, -9) }
			do
				local position = Vector3.new(2, 3, 4)
				world.lookCamera(position, target)
				local ray = world.camera:ViewportPointToRay(640, 360)
				local expected = (target - position).Unit
				near(ray.Direction, expected.X, expected.Y, expected.Z)
			end
		end)

		t.test(
			"화면 위쪽 가운데는 위로 FieldOfView/2, 오른쪽 가운데는 화면비만큼 넓게 기운다(FOV 는 세로 기준)",
			function()
				local world = ClientWorld.new({ screen = { 1280, 720 } })
				world.lookCamera(Vector3.new(0, 0, 0), Vector3.new(0, 0, -1))
				local top = world.camera:ViewportPointToRay(640, 0).Direction
				t.expect(math.atan2(top.Y, -top.Z)).toBeNear(math.rad(world.camera.FieldOfView) / 2, 1e-6)
				local right = world.camera:ViewportPointToRay(1280, 360).Direction
				local expected = math.atan(math.tan(math.rad(world.camera.FieldOfView) / 2) * (1280 / 720))
				t.expect(math.atan2(right.X, -right.Z)).toBeNear(expected, 1e-6)
				local left = world.camera:ViewportPointToRay(0, 360).Direction
				t.expect(left.X).toBeLessThan(0)
			end
		)

		t.test(
			"setViewport 는 카메라 ViewportSize 와 world.screen 을 바꾼다(가운데 레이는 그대로)",
			function()
				local world = ClientWorld.new({ screen = { 1280, 720 } })
				world.lookCamera(Vector3.new(0, 0, 0), Vector3.new(0, 0, -1))
				world.setViewport(360, 640)
				t.expect(world.camera.ViewportSize.X).toBe(360)
				t.expect(world.camera.ViewportSize.Y).toBe(640)
				t.expect(world.screen[1]).toBe(360)
				near(world.camera:ViewportPointToRay(180, 320).Direction, 0, 0, -1)
			end
		)
	end)

	t.describe("Raycast: 클라이언트 workspace:Raycast", function()
		t.test("addPart 표적을 맞히고 호출 기록·필터(자기 캐릭터 제외)를 지킨다", function()
			local world = ClientWorld.new({})
			local character = world.addLocalCharacter({ position = Vector3.new(0, 10, 0) })
			local wall = world.addPart(Vector3.new(0, 10, -30), Vector3.new(20, 20, 2), "Wall")
			-- 내 캐릭터는 원점 근처라서, 필터 없이 앞(-Z)으로 쏘면 캐릭터 파트가 아니라 벽이 맞아야 한다(시작점이 박스 안)
			local first = world.workspace:Raycast(Vector3.new(0, 10, 0), Vector3.new(0, 0, -100))
			t.expect(first.Instance == wall).toBe(true)
			-- 캐릭터 앞쪽에서 뒤(+Z)로 쏘면 자기 캐릭터가 맞는다. 필터로 제외하면 맞지 않는다.
			local origin, direction = Vector3.new(0, 10, -10), Vector3.new(0, 0, 50)
			t.expect(world.workspace:Raycast(origin, direction).Instance.Parent == character).toBe(true)
			local params = world.runSource("return RaycastParams.new()")
			params.FilterType = world.runSource("return Enum.RaycastFilterType.Exclude")
			params.FilterDescendantsInstances = { character }
			t.expect(world.workspace:Raycast(origin, direction, params)).toBeNil()
			t.expect(#world.raycastCalls).toBe(3)
			t.expect(world.raycastCalls[3].Filter[1] == character).toBe(true)
		end)

		t.test("CanQuery = false·핸들러·Include 필터도 서버 쪽 가짜와 같다", function()
			local world = ClientWorld.new({})
			world.addPart(Vector3.new(0, 0, -10), Vector3.new(4, 4, 2), "Ghost", { canQuery = false })
			local solid = world.addPart(Vector3.new(0, 0, -20), Vector3.new(4, 4, 2), "Solid")
			t.expect(world.workspace:Raycast(Vector3.new(0, 0, 0), Vector3.new(0, 0, -100)).Instance == solid)
				.toBe(true)
			local params = world.runSource("return RaycastParams.new()")
			params.FilterType = world.runSource("return Enum.RaycastFilterType.Include")
			params.FilterDescendantsInstances = {}
			t.expect(world.workspace:Raycast(Vector3.new(0, 0, 0), Vector3.new(0, 0, -100), params)).toBeNil()
			world.setRaycastHandler(function()
				return { Instance = solid, Position = Vector3.new(0, 0, -3), Normal = Vector3.new(0, 0, 1) }
			end)
			t.expect(world.workspace:Raycast(Vector3.new(0, 0, 0), Vector3.new(0, 0, -100)).Distance).toBeNear(3)
		end)

		t.test(
			"카메라 레이 → 목표 지점(조준 계산)이 이어진다: 벽의 맞은 위치가 화면 가운데 방향에 있다",
			function()
				local world = ClientWorld.new({ screen = { 1280, 720 } })
				world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(10, 10, -40))
				world.addPart(Vector3.new(10, 10, -40), Vector3.new(10, 10, 1), "Wall")
				local ray = world.camera:ViewportPointToRay(640, 360)
				local hit = world.workspace:Raycast(ray.Origin, ray.Direction * 500)
				t.expect(hit).never.toBeNil()
				local toHit = (hit.Position - ray.Origin).Unit
				near(toHit, ray.Direction.X, ray.Direction.Y, ray.Direction.Z)
			end
		)

		t.test("combat 부품이 있는 클라이언트 세계의 RaycastParams 전역(스크립트 환경)", function()
			local world = ClientWorld.new({})
			local params = world.runSource("return RaycastParams.new()")
			t.expect(params.FilterType == world.runSource("return Enum.RaycastFilterType.Exclude")).toBe(true)
			params.IgnoreWater = true
			t.expect(params.IgnoreWater).toBe(true)
		end)
	end)

	t.describe("로컬 캐릭터", function()
		t.test(
			"Head·HumanoidRootPart·Humanoid 가 있고 Player.Character 로 이어지며 GetPlayerFromCharacter 가 나를 돌려준다",
			function()
				local world = ClientWorld.new({})
				local model = world.addLocalCharacter({ position = Vector3.new(1, 2, 3) })
				t.expect(world.player.Character == model).toBe(true)
				near(model.Head.Position, 1, 2 + 1.6, 3)
				near(model.HumanoidRootPart.Position, 1, 2, 3)
				t.expect(model.PrimaryPart == model.HumanoidRootPart).toBe(true)
				t.expect(model:FindFirstChildOfClass("Humanoid") ~= nil).toBe(true)
				local players = world.runSource([[return game:GetService("Players")]])
				t.expect(players.LocalPlayer == world.player).toBe(true)
				t.expect(players:GetPlayerFromCharacter(model) == world.player).toBe(true)
				t.expect(players:GetPlayerFromCharacter(world.newInstance("Model"))).toBeNil()
			end
		)

		t.test("R6 리그와 잘못된 rig 이름", function()
			local world = ClientWorld.new({})
			local model = world.addLocalCharacter({ rig = "R6" })
			t.expect(model:FindFirstChild("Torso") ~= nil).toBe(true)
			t.expect(model:FindFirstChild("Head") ~= nil).toBe(true)
			t.expect(function()
				world.addLocalCharacter({ rig = "R9" })
			end).toThrow()
		end)

		t.test("setAlive 는 Player Attribute SpawnPhase 를 Alive/Dead 로 바꾼다", function()
			local world = ClientWorld.new({})
			world.setAlive(true)
			t.expect(world.player:GetAttribute("SpawnPhase")).toBe("Alive")
			world.setAlive(false)
			t.expect(world.player:GetAttribute("SpawnPhase")).toBe("Dead")
		end)
	end)

	t.describe("RunService: RenderStepped·BindToRenderStep", function()
		local function renderProbe(world)
			return world.runSource([[
				local RunService = game:GetService("RunService")
				local probe = { log = {}, rs = RunService }
				RunService.RenderStepped:Connect(function()
					table.insert(probe.log, "RenderStepped")
				end)
				RunService:BindToRenderStep("Late", 300, function()
					table.insert(probe.log, "Late")
				end)
				RunService:BindToRenderStep("Early", 100, function(dt)
					table.insert(probe.log, "Early")
					probe.dt = dt
				end)
				RunService.Heartbeat:Connect(function()
					table.insert(probe.log, "Heartbeat")
				end)
				return probe
			]])
		end

		t.test(
			"프레임 순서: RenderStepped → 바인딩(우선순위 낮은 것부터, dt 전달) → Heartbeat",
			function()
				local world = ClientWorld.new({})
				local probe = renderProbe(world)
				world.step(0.1, 0.1)
				t.expect(probe.log).toEqual({ "RenderStepped", "Early", "Late", "Heartbeat" })
				t.expect(probe.dt).toBeNear(0.1)
			end
		)

		t.test(
			"UnbindFromRenderStep 은 그 바인딩만 뺀다. 같은 이름을 두 번 바인딩하면 오류",
			function()
				local world = ClientWorld.new({})
				local probe = renderProbe(world)
				probe.rs:UnbindFromRenderStep("Early")
				world.step(0.1, 0.1)
				t.expect(probe.log).toEqual({ "RenderStepped", "Late", "Heartbeat" })
				t.expect(world.renderBindCount()).toBe(1)
				t.expect(function()
					probe.rs:BindToRenderStep("Late", 1, function() end)
				end).toThrow()
				probe.rs:UnbindFromRenderStep("없는이름") -- 오류 없이 무시
			end
		)

		t.test("연결 수 조회: Heartbeat 는 heartbeatCount, RenderStepped 는 renderSteppedCount", function()
			local world = ClientWorld.new({})
			t.expect(world.renderSteppedCount()).toBe(0)
			renderProbe(world)
			t.expect(world.renderSteppedCount()).toBe(1)
			t.expect(world.heartbeatCount()).toBe(1)
			t.expect(world.renderBindCount()).toBe(2)
		end)

		t.test(
			"바인딩 안에서 같은 프레임에 Unbind 해도 안전하다(이미 뺀 바인딩은 건너뛴다)",
			function()
				local world = ClientWorld.new({})
				local probe = world.runSource([[
				local RunService = game:GetService("RunService")
				local probe = { log = {} }
				RunService:BindToRenderStep("First", 1, function()
					table.insert(probe.log, "First")
					RunService:UnbindFromRenderStep("Second")
				end)
				RunService:BindToRenderStep("Second", 2, function()
					table.insert(probe.log, "Second")
				end)
				return probe
			]])
				world.step(0.1, 0.1)
				t.expect(probe.log).toEqual({ "First" })
			end
		)

		t.test("RunService:IsClient/IsServer", function()
			local world = ClientWorld.new({})
			local rs = world.runSource([[return game:GetService("RunService")]])
			t.expect(rs:IsClient()).toBe(true)
			t.expect(rs:IsServer()).toBe(false)
		end)
	end)

	t.describe("Net.fireServer 기록", function()
		t.test(
			"world.firedServer(이름) 은 보낸 순서대로 { name, args, time } 를 돌려준다. Names.Remote 키도 된다",
			function()
				local world = ClientWorld.new({})
				local Net = world.loadShared("Net")
				Net.fireServer("Combat.Fire", 1, Vector3.new(0, 0, -1), 5.5, 1)
				world.step(0.5, 0.5)
				Net.fireServer("Combat.Reload", 2)
				Net.fireServer("Combat.Fire", 1, Vector3.new(0, 0, -1), 6, 2)
				local fires = world.firedServer("Combat.Fire")
				t.expect(#fires).toBe(2)
				t.expect(fires[1].args[1]).toBe(1)
				t.expect(fires[1].args[2].Z).toBe(-1)
				t.expect(fires[1].args[4]).toBe(1)
				t.expect(fires[1].args.n).toBe(4)
				t.expect(fires[2].args[4]).toBe(2)
				t.expect(fires[1].time).toBe(0)
				t.expect(fires[2].time).toBeNear(0.5)
				t.expect(#world.firedServer("CombatFire")).toBe(2)
				t.expect(#world.firedServer("CombatReload")).toBe(1)
				t.expect(#world.firedServer()).toBe(3)
				t.expect(#world.firedServer("Combat.Equip")).toBe(0)
			end
		)

		t.test(
			"world.serverEvents[이름] 이 있으면 서버 흉내로 불리고, clearFiredServer 는 기록을 비운다",
			function()
				local world = ClientWorld.new({})
				local Net = world.loadShared("Net")
				local received
				world.serverEvents["Combat.Equip"] = function(...)
					received = table.pack(...)
				end
				Net.fireServer("Combat.Equip", 3)
				t.expect(received[1]).toBe(3)
				t.expect(#world.firedServer("Combat.Equip")).toBe(1)
				world.clearFiredServer()
				t.expect(#world.firedServer()).toBe(0)
			end
		)

		t.test("기존 Net.invokeServer 는 그대로 world.server 를 쓴다", function()
			local world = ClientWorld.new({})
			world.server["Combat.GetState"] = function()
				return { Seq = 1 }
			end
			local state = world.loadShared("Net").invokeServer("Combat.GetState")
			t.expect(state.Seq).toBe(1)
			t.expect(#world.requestsTo("Combat.GetState")).toBe(1)
		end)
	end)

	t.describe("FX 용 Part 와 Instance 보강", function()
		t.test("Instance.new(Part): Size·CFrame·Anchored·Parent·Destroy, IsA(BasePart)", function()
			local world = ClientWorld.new({})
			local part = world.runSource([[
				local part = Instance.new("Part")
				part.Name = "Tracer"
				part.Size = Vector3.new(0.1, 0.1, 5)
				part.CFrame = CFrame.new(1, 2, 3)
				part.Anchored = true
				part.CanCollide = false
				part.Parent = workspace
				return part
			]])
			t.expect(part.Parent == world.workspace).toBe(true)
			t.expect(part:IsA("BasePart")).toBe(true)
			t.expect(part:IsA("Part")).toBe(true)
			t.expect(part:IsA("Model")).toBe(false)
			near(part.Position, 1, 2, 3)
			t.expect(world.workspace:FindFirstChild("Tracer") == part).toBe(true)
			part:Destroy()
			t.expect(world.isDestroyed(part)).toBe(true)
			t.expect(world.workspace:FindFirstChild("Tracer")).toBeNil()
		end)

		t.test("Position 대입은 CFrame 의 위치만 바꾼다(회전 유지)", function()
			local world = ClientWorld.new({})
			local part = world.newInstance("Part")
			part.CFrame = MapWorld.CFrame.new(1, 2, 3) * MapWorld.CFrame.Angles(0, math.rad(90), 0)
			part.Position = Vector3.new(9, 8, 7)
			near(part.CFrame.Position, 9, 8, 7)
			near(part.Position, 9, 8, 7)
			near(part.CFrame.LookVector, -1, 0, 0)
		end)

		t.test("폴더 아래 파트: FindFirstChild(이름, 재귀)·IsDescendantOf", function()
			local world = ClientWorld.new({})
			local folder = world.newInstance("Folder")
			folder.Name = "CombatFx"
			folder.Parent = world.workspace
			local part = world.newInstance("Part")
			part.Name = "Flash"
			part.Parent = folder
			t.expect(world.workspace:FindFirstChild("Flash")).toBeNil()
			t.expect(world.workspace:FindFirstChild("Flash", true) == part).toBe(true)
			t.expect(part:IsDescendantOf(world.workspace)).toBe(true)
			t.expect(part:IsDescendantOf(folder)).toBe(true)
			t.expect(folder:IsDescendantOf(part)).toBe(false)
		end)

		t.test("Vector2 산술(+ - * /)·Magnitude, 값 비교는 그대로", function()
			local world = ClientWorld.new({})
			local a, b = world.Vector2.new(3, 4), world.Vector2.new(1, 2)
			t.expect(a + b == world.Vector2.new(4, 6)).toBe(true)
			t.expect(a - b == world.Vector2.new(2, 2)).toBe(true)
			t.expect(a * 2 == world.Vector2.new(6, 8)).toBe(true)
			t.expect(2 * a == world.Vector2.new(6, 8)).toBe(true)
			t.expect(a / 2 == world.Vector2.new(1.5, 2)).toBe(true)
			t.expect(a.Magnitude).toBe(5)
			t.expect(a == world.Vector2.new(3, 5)).toBe(false)
			t.expect(world.Vector2.new(1, 2)).toEqual({ X = 1, Y = 2 })
		end)

		t.test(
			"기존 화면 세계는 그대로: ScreenGui AbsoluteSize 는 Vector2, 폴더·프레임 FindFirstChild",
			function()
				local world = ClientWorld.new({ screen = { 640, 480 } })
				local gui = world.newInstance("ScreenGui")
				t.expect(gui.AbsoluteSize.X).toBe(640)
				t.expect(gui.AbsoluteSize == world.Vector2.new(640, 480)).toBe(true)
			end
		)
	end)
end
