--!nonstrict
-- 시험 지원 ClientWorld 의 5단계(5b) 확장 스펙: opts.detectflight(괴수 부품 자동 켜기·기본 동작 불변)·닫힌 가짜 Enum·Instance 생성/속성 쓰기 기록·Humanoid 기본값·
-- Model:GetPivot·표적 모델/스트리밍·키 입력·MoveDirection·비행 Attribute 쓰기 순서·Detection.State 수신.
-- 감지·비행 클라이언트 컨트롤러의 시뮬레이션 스펙이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-5b.md §9.1. 세계와 무관한 부분은 detectflightworld.spec, 서버는 serviceworld_detectflight.spec.)
return function(t)
	local ClientWorld = require("../../support/ClientWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3

	local function near(vector, x, y, z)
		t.expect(vector.X).toBeNear(x, 1e-6)
		t.expect(vector.Y).toBeNear(y, 1e-6)
		t.expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function newWorld(opts)
		opts = opts or {}
		if opts.detectflight == nil then
			opts.detectflight = true
		end
		return ClientWorld.new(opts)
	end

	-- 컨트롤러 소스가 읽는 환경과 같은 곳에서 Instance.new / Enum 을 쓴다
	local function run(world, source)
		return world.runSource(source)
	end

	t.describe("opts.detectflight 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("5b 도우미·기록 훅·닫힌 Enum·Humanoid 기본값이 없다", function()
			local world = ClientWorld.new({})
			for _, key in
				{
					"createdInstances",
					"liveInstances",
					"peakLive",
					"writesOf",
					"keyDown",
					"keyUp",
					"key",
					"setMoveDirection",
					"setFlight",
					"setFaction",
					"killHumanoid",
					"addTargetModel",
					"moveModel",
					"streamOut",
					"integrateFlight",
					"sendDetection",
					"Enum",
				}
			do
				t.expect(world[key]).toBeNil()
			end
			t.expect(world.createHook).toBeNil()
			t.expect(world.writeHook).toBeNil()
			t.expect(world.newInstance("Humanoid").MoveDirection).toBeNil()
			t.expect(world.newInstance("Humanoid").Died).toBeNil()
			t.expect(world.newInstance("Model").GetPivot).toBeNil()
			-- 열린 가짜 Enum: 아무 이름이나 문자열이 된다
			t.expect(run(world, "return Enum.HighlightDepthMode.Bogus")).toBe("HighlightDepthMode.Bogus")
		end)

		t.test("괴수 부품만 켜도 5b 도우미는 없다(5a 시험 불변)", function()
			local world = ClientWorld.new({ monster = true })
			t.expect(world.addLocalMonster).toBeType("function")
			t.expect(world.createdInstances).toBeNil()
			t.expect(world.addTargetModel).toBeNil()
		end)

		t.test("detectflight = false 는 켜지 않은 것과 같다", function()
			local world = ClientWorld.new({ detectflight = false })
			t.expect(world.addLocalMonster).toBeNil()
		end)
	end)

	t.describe("옵션: 괴수 부품 자동 켜기", function()
		t.test(
			"detectflight 만 주면 괴수 부품(CollectionService·addLocalMonster·aimCamera)도 켜진다",
			function()
				local world = newWorld()
				t.expect(world.addLocalMonster).toBeType("function")
				t.expect(world.aimCamera).toBeType("function")
				t.expect(world.CollectionService ~= nil).toBe(true)
				t.expect(world.input).toBeType("table")
			end
		)

		t.test(
			"호출자의 옵션 표는 바뀌지 않는다. opts.monster = false 와는 함께 쓸 수 없다",
			function()
				local opts = { detectflight = true }
				ClientWorld.new(opts)
				t.expect(opts.monster).toBeNil()
				t.expect(function()
					ClientWorld.new({ detectflight = true, monster = false })
				end).toThrow("monster")
			end
		)
	end)

	t.describe("닫힌 가짜 Enum", function()
		t.test(
			"5종은 닫힌 목록이다: 컨트롤러 환경에서도 같은 값이고 없는 항목은 오류",
			function()
				local world = newWorld()
				t.expect(run(world, "return Enum.HighlightDepthMode.AlwaysOnTop"))
					.toBe("HighlightDepthMode.AlwaysOnTop")
				t.expect(world.Enum.HighlightDepthMode.Occluded).toBe("HighlightDepthMode.Occluded")
				t.expect(run(world, "return Enum.ActuatorRelativeTo.World")).toBe("ActuatorRelativeTo.World")
				t.expect(run(world, "return Enum.VelocityConstraintMode.Vector")).toBe("VelocityConstraintMode.Vector")
				t.expect(run(world, "return Enum.ForceLimitMode.Magnitude")).toBe("ForceLimitMode.Magnitude")
				t.expect(run(world, "return Enum.OrientationAlignmentMode.OneAttachment"))
					.toBe("OrientationAlignmentMode.OneAttachment")
				t.expect(function()
					run(world, "return Enum.HighlightDepthMode.Bogus")
				end).toThrow("HighlightDepthMode")
				t.expect(function()
					run(world, "return Enum.ActuatorRelativeTo.Attachment2")
				end).toThrow("ActuatorRelativeTo")
			end
		)

		t.test("KeyCode 같은 다른 열거형은 그대로 열려 있고, 같은 키는 같은 값이다", function()
			local world = newWorld()
			t.expect(run(world, "return Enum.KeyCode.F")).toBe("KeyCode.F")
			t.expect(run(world, "return Enum.KeyCode['LeftShift']")).toBe("KeyCode.LeftShift")
		end)
	end)

	t.describe("Instance.new 기록: 만든 것·살아 있는 것·최대 동시 수", function()
		t.test("Highlight·LinearVelocity·AlignOrientation·Attachment 를 만든 순서로 기록한다", function()
			local world = newWorld()
			local highlight = run(world, "return Instance.new('Highlight')")
			local velocity = run(world, "return Instance.new('LinearVelocity')")
			local second = run(world, "return Instance.new('Highlight')")
			t.expect(world.createdInstances("Highlight")[1] == highlight).toBe(true)
			t.expect(world.createdInstances("Highlight")[2] == second).toBe(true)
			t.expect(#world.createdInstances("LinearVelocity")).toBe(1)
			t.expect(world.createdInstances("LinearVelocity")[1] == velocity).toBe(true)
			t.expect(#world.createdInstances("Attachment")).toBe(0)
			t.expect(#world.createdInstances("Folder")).toBe(0) -- 추적하는 종류만
		end)

		t.test("Destroy 하면 살아 있는 목록과 수에서 빠지고 최대 동시 수는 남는다", function()
			local world = newWorld()
			local a = run(world, "return Instance.new('Highlight')")
			local b = run(world, "return Instance.new('Highlight')")
			t.expect(world.liveCount("Highlight")).toBe(2)
			a:Destroy()
			t.expect(world.liveCount("Highlight")).toBe(1)
			t.expect(world.liveInstances("Highlight")[1] == b).toBe(true)
			run(world, "return Instance.new('Highlight')")
			t.expect(world.peakLive("Highlight")).toBe(2)
			t.expect(#world.createdInstances("Highlight")).toBe(3) -- 파괴된 것도 만든 목록에는 남는다
			run(world, "return Instance.new('Highlight')")
			t.expect(world.peakLive("Highlight")).toBe(3)
			t.expect(world.peakLive("Attachment")).toBe(0)
		end)

		t.test("부모가 Destroy 되면 자식도 센다(두 번 세지 않는다)", function()
			local world = newWorld()
			local folder = run(world, "return Instance.new('Folder')")
			local highlight = run(world, "return Instance.new('Highlight')")
			highlight.Parent = folder
			folder:Destroy()
			folder:Destroy()
			t.expect(world.liveCount("Highlight")).toBe(0)
			t.expect(world.isDestroyed(highlight)).toBe(true)
			t.expect(#world.liveHighlights()).toBe(0)
		end)

		t.test("Instance.new 의 두 번째 인자 금지 규칙은 그대로다", function()
			local world = newWorld()
			t.expect(function()
				run(world, "return Instance.new('Highlight', workspace)")
			end).toThrow("두 번째 인자")
		end)
	end)

	t.describe("속성 쓰기 기록", function()
		t.test(
			"쓴 순서대로 { Name, Value, Time }(Parent 쓰기 포함), 마지막 값을 읽고 지운다",
			function()
				local world = newWorld()
				local highlight = run(world, "return Instance.new('Highlight')")
				highlight.Name = "DetectionHighlight"
				highlight.FillTransparency = 0.75
				highlight.Parent = world.workspace
				world.step(0.5)
				highlight.FillTransparency = 0.5
				local writes = world.writesOf(highlight)
				t.expect(#writes).toBe(4)
				t.expect(writes[1]).toEqual({ Name = "Name", Value = "DetectionHighlight", Time = 0 })
				t.expect(writes[3].Name).toBe("Parent")
				t.expect(writes[3].Value == world.workspace).toBe(true)
				t.expect(writes[4].Time).toBeNear(0.5, 1e-9)
				t.expect(#world.writesOf(highlight, "FillTransparency")).toBe(2)
				t.expect(world.lastWrite(highlight, "FillTransparency")).toBe(0.5)
				t.expect(world.lastWrite(highlight, "Nothing")).toBeNil()
				world.clearWrites(highlight)
				t.expect(#world.writesOf(highlight)).toBe(0)
			end
		)

		t.test("같은 값을 다시 써도 기록한다(쓰기 횟수를 센다)", function()
			local world = newWorld()
			local velocity = run(world, "return Instance.new('LinearVelocity')")
			velocity.VectorVelocity = Vector3.zero
			velocity.VectorVelocity = Vector3.zero
			t.expect(#world.writesOf(velocity, "VectorVelocity")).toBe(2)
		end)

		t.test("추적하지 않는 종류는 기록하지 않는다", function()
			local world = newWorld()
			local folder = run(world, "return Instance.new('Folder')")
			folder.Name = "X"
			t.expect(#world.writesOf(folder)).toBe(0)
		end)

		t.test("silently 안의 쓰기는 기록하지 않는다(시험 쪽 쓰기)", function()
			local world = newWorld()
			local velocity = run(world, "return Instance.new('LinearVelocity')")
			world.silently(function()
				velocity.MaxForce = 1
			end)
			t.expect(#world.writesOf(velocity)).toBe(0)
			t.expect(velocity.MaxForce).toBe(1)
		end)

		t.test("속성 변경 시그널은 그대로 나간다", function()
			local world = newWorld()
			local highlight = run(world, "return Instance.new('Highlight')")
			local fired = 0
			highlight:GetPropertyChangedSignal("Enabled"):Connect(function()
				fired += 1
			end)
			highlight.Enabled = true
			t.expect(fired).toBe(1)
		end)
	end)

	t.describe("Humanoid 기본값과 생성 도우미", function()
		t.test(
			"엔진 기본값: 체력 100·PlatformStand 꺼짐·AutoRotate 켜짐·MoveDirection 0·Died 이벤트",
			function()
				local world = newWorld()
				local humanoid = run(world, "return Instance.new('Humanoid')")
				t.expect(humanoid.Health).toBe(100)
				t.expect(humanoid.MaxHealth).toBe(100)
				t.expect(humanoid.PlatformStand).toBe(false)
				t.expect(humanoid.AutoRotate).toBe(true)
				near(humanoid.MoveDirection, 0, 0, 0)
				t.expect(humanoid.Died.Connect).toBeType("function")
				t.expect(humanoid.HealthChanged.Connect).toBeType("function")
				t.expect(#world.writesOf(humanoid)).toBe(0) -- 기본값은 쓰기가 아니다
			end
		)

		t.test(
			"addLocalMonster/addMonster/addLocalCharacter 가 만든 Humanoid 의 초기 쓰기는 기록에서 빠진다",
			function()
				local world = newWorld()
				local model = world.addLocalMonster({ monsterId = "Bio_Air_T1", health = 300 })
				local humanoid = model:FindFirstChildOfClass("Humanoid")
				t.expect(humanoid.Health).toBe(300)
				t.expect(#world.writesOf(humanoid)).toBe(0)
				local other = world.addMonster({ name = "Other" })
				t.expect(#world.writesOf(other:FindFirstChildOfClass("Humanoid"))).toBe(0)
				local character = world.addLocalCharacter({})
				t.expect(#world.writesOf(character:FindFirstChildOfClass("Humanoid"))).toBe(0)
				humanoid.PlatformStand = true -- 이후의 쓰기는 기록한다
				t.expect(world.lastWrite(humanoid, "PlatformStand")).toBe(true)
			end
		)

		t.test(
			"addLocalMonster 는 서버가 쓰는 괴수 Attribute·진영 Attribute 를 갖는다(Air 서식지)",
			function()
				local world = newWorld()
				local attr = world.loadShared("Names").Attr
				local model = world.addLocalMonster({ monsterId = "Bio_Air_T1" })
				t.expect(model:GetAttribute(attr.MonsterHabitat)).toBe("Air")
				t.expect(world.player.Character == model).toBe(true)
				t.expect(world.localHumanoid() == model:FindFirstChildOfClass("Humanoid")).toBe(true)
				t.expect(world.localRoot() == model.PrimaryPart).toBe(true)
			end
		)

		t.test("내 캐릭터가 없으면 localHumanoid/localRoot 는 nil, setMoveDirection 은 오류", function()
			local world = newWorld()
			t.expect(world.localHumanoid()).toBeNil()
			t.expect(world.localRoot()).toBeNil()
			t.expect(function()
				world.setMoveDirection(Vector3.new(0, 0, -1))
			end).toThrow("Humanoid")
		end)

		t.test(
			"setMoveDirection: 내 Humanoid.MoveDirection 을 바꾼다(기록하지 않는다). 다른 Humanoid 도 지정할 수 있다",
			function()
				local world = newWorld()
				local model = world.addLocalMonster({})
				local humanoid = world.localHumanoid()
				world.setMoveDirection(Vector3.new(0, 0, -1))
				near(humanoid.MoveDirection, 0, 0, -1)
				t.expect(#world.writesOf(humanoid)).toBe(0)
				local other = world.addMonster({}):FindFirstChildOfClass("Humanoid")
				world.setMoveDirection(Vector3.new(1, 0, 0), other)
				near(other.MoveDirection, 1, 0, 0)
				near(humanoid.MoveDirection, 0, 0, -1)
				t.expect(model ~= nil).toBe(true)
			end
		)

		t.test("killHumanoid: 체력 0·HealthChanged·Died 를 쏜다(같은 프레임 갱신까지)", function()
			local world = newWorld()
			world.addLocalMonster({})
			local humanoid = world.localHumanoid()
			local died, changed = 0, {}
			humanoid.Died:Connect(function()
				died += 1
			end)
			humanoid.HealthChanged:Connect(function(health)
				table.insert(changed, health)
			end)
			world.killHumanoid(humanoid)
			t.expect(humanoid.Health).toBe(0)
			t.expect(died).toBe(1)
			t.expect(changed).toEqual({ 0 })
			t.expect(#world.writesOf(humanoid)).toBe(0)
		end)
	end)

	t.describe("Model:GetPivot · 표적 모델 · 스트리밍", function()
		t.test(
			"addTargetModel: workspace 아래 Model + 루트 Part(PrimaryPart). GetPivot 은 루트 위치",
			function()
				local world = newWorld()
				local model = world.addTargetModel({ name = "H1", position = Vector3.new(10, 5, 3) })
				t.expect(model.Name).toBe("H1")
				t.expect(model:IsDescendantOf(world.workspace)).toBe(true)
				t.expect(model.PrimaryPart.Name).toBe("HumanoidRootPart")
				near(model:GetPivot().Position, 10, 5, 3)
				near(model.PrimaryPart:GetPivot().Position, 10, 5, 3)
			end
		)

		t.test("PrimaryPart 가 없으면 GetPivot 은 파트들의 경계 상자 중심", function()
			local world = newWorld()
			local model = world.addTargetModel({ position = Vector3.new(4, 0, 0), noPrimary = true })
			near(model:GetPivot().Position, 4, 0, 0)
		end)

		t.test("parent = false 는 세계 밖(IsDescendantOf 거짓)", function()
			local world = newWorld()
			local model = world.addTargetModel({ parent = false })
			t.expect(model.Parent).toBeNil()
			t.expect(model:IsDescendantOf(world.workspace)).toBe(false)
		end)

		t.test(
			"moveModel: 자손 파트 전부를 같은 변위로 옮기고 새 피벗 위치를 돌려준다",
			function()
				local world = newWorld()
				local model = world.addTargetModel({ position = Vector3.new(0, 0, 0) })
				local extra = world.newInstance("Part")
				extra.Size = Vector3.new(1, 1, 1)
				extra.CFrame = MapWorld.CFrame.new(2, 0, 0)
				extra.Parent = model
				near(world.moveModel(model, Vector3.new(10, 20, 30)), 10, 20, 30)
				near(model:GetPivot().Position, 10, 20, 30)
				near(extra.CFrame.Position, 12, 20, 30)
			end
		)

		t.test("streamOut: 세계에서 빠지고(IsDescendantOf 거짓) streamIn 으로 돌아온다", function()
			local world = newWorld()
			local model = world.addTargetModel({})
			world.streamOut(model)
			t.expect(model:IsDescendantOf(world.workspace)).toBe(false)
			world.streamIn(model)
			t.expect(model:IsDescendantOf(world.workspace)).toBe(true)
		end)

		t.test("highlightFolder: 로컬 폴더가 아직 없으면 nil, 만들면 찾는다", function()
			local world = newWorld()
			t.expect(world.highlightFolder()).toBeNil()
			local folder = run(
				world,
				"local f = Instance.new('Folder'); f.Name = 'DetectionHighlights'; f.Parent = workspace; return f"
			)
			t.expect(world.highlightFolder() == folder).toBe(true)
		end)
	end)

	t.describe("키 입력", function()
		t.test(
			"keyDown/keyUp: IsKeyDown 이 따라가고 InputBegan/InputEnded 가 나간다(KeyCode 값 그대로)",
			function()
				local world = newWorld()
				local begun, ended = {}, {}
				world.uis.InputBegan:Connect(function(input, processed)
					table.insert(begun, { input.KeyCode, processed })
				end)
				world.uis.InputEnded:Connect(function(input)
					table.insert(ended, input.KeyCode)
				end)
				local space = world.Enum.KeyCode.Space
				t.expect(world.uis:IsKeyDown(space)).toBe(false)
				world.keyDown("Space")
				t.expect(world.uis:IsKeyDown(space)).toBe(true)
				t.expect(begun).toEqual({ { "KeyCode.Space", false } })
				world.keyUp("Space")
				t.expect(world.uis:IsKeyDown(space)).toBe(false)
				t.expect(ended).toEqual({ "KeyCode.Space" })
			end
		)

		t.test(
			"key: 눌렀다 바로 뗀다. gameProcessed 를 줄 수 있다. 채팅 포커스는 GetFocusedTextBox",
			function()
				local world = newWorld()
				local seen = {}
				world.uis.InputBegan:Connect(function(input, processed)
					table.insert(seen, { input.KeyCode, processed })
				end)
				world.key("F")
				world.key("F", true)
				t.expect(seen).toEqual({ { "KeyCode.F", false }, { "KeyCode.F", true } })
				t.expect(world.uis:IsKeyDown(world.Enum.KeyCode.F)).toBe(false)
				t.expect(world.uis:GetFocusedTextBox()).toBeNil()
				world.input.focusTextBox({ Name = "Chat" })
				t.expect(world.uis:GetFocusedTextBox().Name).toBe("Chat")
			end
		)

		t.test("스페이스 두 키를 동시에 누를 수 있다(상승·하강)", function()
			local world = newWorld()
			world.keyDown("Space")
			world.keyDown("LeftShift")
			t.expect(world.uis:IsKeyDown(world.Enum.KeyCode.Space)).toBe(true)
			t.expect(world.uis:IsKeyDown(world.Enum.KeyCode.LeftShift)).toBe(true)
		end)
	end)

	t.describe("비행 Attribute 쓰기(setFlight)·진영·단계", function()
		t.test(
			"속도 → 기준 높이 → 비행 비트 순서로 쓴다(서버와 같은 순서). 비행 비트 변경 시그널은 그 뒤에 도착한다",
			function()
				local world = newWorld()
				local attr = world.loadShared("Names").Attr
				local model = world.addLocalMonster({ monsterId = "Bio_Air_T1" })
				local order = {}
				for _, name in { attr.MonsterFlightSpeed, attr.MonsterFlightBaseY, attr.MonsterFlying } do
					model:GetAttributeChangedSignal(name):Connect(function()
						table.insert(order, {
							name,
							model:GetAttribute(attr.MonsterFlightSpeed),
							model:GetAttribute(attr.MonsterFlightBaseY),
						})
					end)
				end
				world.setFlight(model, { flying = true, speed = 100, baseY = 20 })
				t.expect(#order).toBe(3)
				t.expect(order[1][1]).toBe(attr.MonsterFlightSpeed)
				t.expect(order[2][1]).toBe(attr.MonsterFlightBaseY)
				t.expect(order[3]).toEqual({ attr.MonsterFlying, 100, 20 }) -- 비행 비트가 바뀔 때 속도·기준 높이는 이미 있다
				t.expect(model:GetAttribute(attr.MonsterFlying)).toBe(true)
				world.setFlight(model, { flying = false })
				t.expect(model:GetAttribute(attr.MonsterFlying)).toBe(false)
				t.expect(model:GetAttribute(attr.MonsterFlightSpeed)).toBe(100) -- 착륙은 비트만 바꾼다
			end
		)

		t.test("setFaction/setPhase 는 Player Attribute 를 쓰고 변경 시그널이 나간다", function()
			local world = newWorld()
			local attr = world.loadShared("Names").Attr
			local seen = {}
			world.player:GetAttributeChangedSignal(attr.Faction):Connect(function()
				table.insert(seen, world.player:GetAttribute(attr.Faction))
			end)
			world.setFaction("Monster")
			world.setFaction("Military")
			t.expect(seen).toEqual({ "Monster", "Military" })
			world.setPhase("Alive")
			t.expect(world.player:GetAttribute(attr.SpawnPhase)).toBe("Alive")
		end)
	end)

	t.describe("integrateFlight: 속도 × 시간의 단순 적분", function()
		t.test(
			"루트에 붙은 LinearVelocity 의 VectorVelocity 만큼 모델을 옮긴다. 제약이 없으면 그대로",
			function()
				local world = newWorld()
				local model = world.addLocalMonster({ position = Vector3.new(0, 10, 0) })
				near(world.integrateFlight(model, 1), 0, 10, 0)
				local attachment = run(world, "return Instance.new('Attachment')")
				attachment.Parent = model.PrimaryPart
				local velocity = run(world, "return Instance.new('LinearVelocity')")
				velocity.Attachment0 = attachment
				velocity.VectorVelocity = Vector3.new(10, 0, -20)
				velocity.Parent = model.PrimaryPart
				near(world.integrateFlight(model, 0.5), 5, 10, -10)
				near(model:GetPivot().Position, 5, 10, -10)
				velocity:Destroy()
				near(world.integrateFlight(model, 1), 5, 10, -10) -- 파괴된 제약은 무시
			end
		)
	end)

	t.describe("Detection.State 수신(sendDetection)", function()
		local function subscribe(world)
			local received = {}
			world.net.onClientEvent("Detection.State", function(payload)
				table.insert(received, payload)
			end)
			return received
		end

		t.test("Seq 를 생략하면 1, 2, 3… 로 늘고 Targets 는 그대로 전달된다", function()
			local world = newWorld()
			local received = subscribe(world)
			local target = world.addTargetModel({})
			local first = world.sendDetection({ { Id = "P1", Instance = target, IsVehicle = false } })
			world.sendDetection({})
			t.expect(#received).toBe(2)
			t.expect(received[1].Seq).toBe(1)
			t.expect(received[2].Seq).toBe(2)
			t.expect(received[1].Targets[1].Instance == target).toBe(true)
			t.expect(rawequal(first, received[1])).toBe(true)
		end)

		t.test(
			"Seq 를 지정할 수 있고(낡은 번호 시험) 그 뒤 자동 번호는 지금까지의 최댓값 + 1",
			function()
				local world = newWorld()
				local received = subscribe(world)
				world.sendDetection({}, 10)
				world.sendDetection({}, 3)
				world.sendDetection({})
				t.expect(received[1].Seq).toBe(10)
				t.expect(received[2].Seq).toBe(3)
				t.expect(received[3].Seq).toBe(11)
			end
		)

		t.test("Seq 가 숫자가 아닌 외부 값이어도 그대로 보낸다(방어 시험용)", function()
			local world = newWorld()
			local received = subscribe(world)
			world.sendDetection({}, "x")
			world.sendDetection({}, 0 / 0)
			t.expect(received[1].Seq).toBe("x")
			t.expect(received[2].Seq ~= received[2].Seq).toBe(true)
			world.sendDetection({})
			t.expect(received[3].Seq).toBe(1)
		end)

		t.test("구독 전에 보내면 시험 오류(world.fire 규칙)", function()
			local world = newWorld()
			t.expect(function()
				world.sendDetection({})
			end).toThrow("구독")
		end)
	end)

	t.describe("컨트롤러 환경에서의 CFrame", function()
		t.test("CFrame.lookAt 과 CFrame.Rotation 을 쓸 수 있다(FlightController 가 쓴다)", function()
			local world = newWorld()
			local frame = run(world, "return CFrame.lookAt(Vector3.zero, Vector3.new(0, 0, -3))")
			near(frame.LookVector, 0, 0, -1)
			local rotation = run(world, "return (CFrame.new(5, 6, 7)).Rotation")
			near(rotation.Position, 0, 0, 0)
		end)
	end)

	t.describe("world.step 과 함께: 기존 시계·Heartbeat 가 그대로 돈다", function()
		t.test("Heartbeat 연결 수와 step 이 5b 부품을 켜도 같다", function()
			local world = newWorld()
			t.expect(world.heartbeatCount()).toBe(0)
			local beats = 0
			world.heartbeat:Connect(function()
				beats += 1
			end)
			world.step(0.5)
			t.expect(beats).toBe(5)
			t.expect(world.now).toBeNear(0.5, 1e-9)
		end)
	end)
end
