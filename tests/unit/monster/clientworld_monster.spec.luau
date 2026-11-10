--!nonstrict
-- 시험 지원 ClientWorld 의 5단계(5a) 확장 스펙: CollectionService(GetTagged·Added/Removed 시그널)·Instance 태그 메서드·Model 경계 상자,
-- Player.CameraMaxZoomDistance/CameraMinZoomDistance(기본값·바뀐 기록), 마우스 왼쪽 입력, 카메라 방향, 로컬/원격 괴수 캐릭터.
-- MonsterController 의 시뮬레이션 스펙이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-5a.md §9.1. 기존 클라이언트 시험이 그대로 통과하는지는 기존 스펙들이 확인한다.)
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
		if opts.monster == nil then
			opts.monster = true
		end
		return ClientWorld.new(opts)
	end

	t.describe("opts.monster 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("괴수 도우미·CollectionService·줌 거리·태그 메서드가 없다", function()
			local world = ClientWorld.new({})
			t.expect(world.addMonster).toBeNil()
			t.expect(world.addLocalMonster).toBeNil()
			t.expect(world.mouse1Down).toBeNil()
			t.expect(world.aimCamera).toBeNil()
			t.expect(world.zoomLog).toBeNil()
			t.expect(world.CollectionService).toBeNil()
			t.expect(world.parentHook).toBeNil()
			t.expect(world.player.CameraMaxZoomDistance).toBeNil()
			t.expect(world.player.CameraMinZoomDistance).toBeNil()
			t.expect(function()
				world.runSource('return game:GetService("CollectionService")')
			end).toThrow("CollectionService")
			t.expect(world.newInstance("Model").GetBoundingBox).toBeNil()
			t.expect(world.newInstance("Part").AddTag).toBeNil()
		end)

		t.test("monster = false 도 켜지 않은 것과 같다", function()
			local world = ClientWorld.new({ monster = false })
			t.expect(world.addLocalMonster).toBeNil()
		end)
	end)

	t.describe("CollectionService", function()
		local function probe(world, tag)
			return world.runSource(string.format(
				[[
				local CS = game:GetService("CollectionService")
				local probe = { added = {}, removed = {}, cs = CS }
				CS:GetInstanceAddedSignal(%q):Connect(function(instance)
					table.insert(probe.added, instance)
				end)
				CS:GetInstanceRemovedSignal(%q):Connect(function(instance)
					table.insert(probe.removed, instance)
				end)
				return probe
			]],
				tag,
				tag
			))
		end

		t.test(
			"game:GetService 와 world.CollectionService 는 같은 것이고 GetTagged 가 workspace 의 태그 인스턴스를 준다",
			function()
				local world = newWorld()
				local service = world.runSource('return game:GetService("CollectionService")')
				t.expect(service == world.CollectionService).toBe(true)
				local part = world.newInstance("Part")
				part.Parent = world.workspace
				service:AddTag(part, "Foo")
				t.expect(service:GetTagged("Foo")[1] == part).toBe(true)
				t.expect(service:HasTag(part, "Foo")).toBe(true)
				-- 세계 밖(부모 없음)의 태그 인스턴스는 GetTagged 에 안 나온다
				local loose = world.newInstance("Part")
				service:AddTag(loose, "Foo")
				t.expect(#service:GetTagged("Foo")).toBe(1)
			end
		)

		t.test("Instance:AddTag/RemoveTag/HasTag/GetTags 가 같은 저장소를 쓴다", function()
			local world = newWorld()
			local part = world.newInstance("Part")
			part.Parent = world.workspace
			part:AddTag("B")
			part:AddTag("A")
			t.expect(part:HasTag("A")).toBe(true)
			t.expect(part:GetTags()).toEqual({ "A", "B" })
			part:RemoveTag("A")
			t.expect(part:HasTag("A")).toBe(false)
			t.expect(#world.CollectionService:GetTagged("B")).toBe(1)
		end)

		t.test("workspace 에 들어오면 Added 한 번, 나가거나 Destroy 하면 Removed 한 번", function()
			local world = newWorld()
			local p = probe(world, "Foo")
			local part = world.newInstance("Part")
			part:AddTag("Foo")
			t.expect(#p.added).toBe(0) -- 아직 세계 밖
			part.Parent = world.workspace
			t.expect(#p.added).toBe(1)
			t.expect(p.added[1] == part).toBe(true)
			part.Parent = nil
			t.expect(#p.removed).toBe(1)
			part.Parent = world.workspace
			t.expect(#p.added).toBe(2)
			part:Destroy()
			t.expect(#p.removed).toBe(2)
			t.expect(#p.added).toBe(2)
		end)

		t.test("모델째 들어오면 태그 가진 자손마다 알린다. 태그를 떼면 Removed", function()
			local world = newWorld()
			local p = probe(world, "Foo")
			local model = world.newInstance("Model")
			local a, b = world.newInstance("Part"), world.newInstance("Part")
			a.Parent, b.Parent = model, model
			a:AddTag("Foo")
			b:AddTag("Foo")
			model.Parent = world.workspace
			t.expect(#p.added).toBe(2)
			a:RemoveTag("Foo")
			t.expect(#p.removed).toBe(1)
			t.expect(p.removed[1] == a).toBe(true)
		end)

		t.test("태그가 문자열이 아니면 오류", function()
			local world = newWorld()
			t.expect(function()
				world.CollectionService:GetInstanceAddedSignal(1)
			end).toThrow("문자열")
		end)
	end)

	t.describe("Model:GetBoundingBox / GetExtentsSize", function()
		t.test("파트들의 축 정렬 합집합. 파트가 없으면 0 벡터", function()
			local world = newWorld()
			local model = world.newInstance("Model")
			local a, b = world.newInstance("Part"), world.newInstance("Part")
			a.Size, a.CFrame = Vector3.new(2, 2, 2), MapWorld.CFrame.new(0, 5, 0)
			b.Size, b.CFrame = Vector3.new(4, 6, 2), MapWorld.CFrame.new(10, 5, 4)
			a.Parent, b.Parent = model, model
			near(model:GetExtentsSize(), 13, 6, 6)
			local center, size = model:GetBoundingBox()
			near(center.Position, 5.5, 5, 2)
			near(size, 13, 6, 6)
			near(world.newInstance("Model"):GetExtentsSize(), 0, 0, 0)
		end)
	end)

	t.describe("Player 줌 거리", function()
		t.test(
			"엔진 기본값(128·0.5)이 있고, 값이 바뀐 때만 기록된다(같은 값을 다시 쓰면 기록 안 함)",
			function()
				local world = newWorld()
				t.expect(world.player.CameraMaxZoomDistance).toBe(128)
				t.expect(world.player.CameraMinZoomDistance).toBe(0.5)
				t.expect(#world.zoomLog).toBe(0)
				world.player.CameraMaxZoomDistance = 500
				world.player.CameraMaxZoomDistance = 500
				world.player.CameraMinZoomDistance = 18
				world.player.CameraMaxZoomDistance = 128
				t.expect(#world.zoomLog).toBe(3)
				t.expect(world.zoomLog[1].Name).toBe("CameraMaxZoomDistance")
				t.expect(world.zoomLog[1].Value).toBe(500)
				t.expect(world.zoomLog[2].Name).toBe("CameraMinZoomDistance")
				t.expect(world.zoomLog[3].Value).toBe(128)
			end
		)

		t.test("컨트롤러 소스가 읽는 환경에서도 같은 Player 를 쓴다(Players.LocalPlayer)", function()
			local world = newWorld()
			local max = world.runSource('return game:GetService("Players").LocalPlayer.CameraMaxZoomDistance')
			t.expect(max).toBe(128)
		end)
	end)

	t.describe("마우스 왼쪽 · 카메라 방향", function()
		local function probeInput(world)
			return world.runSource([[
				local UIS = game:GetService("UserInputService")
				local probe = { began = {}, ended = {} }
				UIS.InputBegan:Connect(function(input, gameProcessed)
					table.insert(probe.began, { input = input, gp = gameProcessed })
				end)
				UIS.InputEnded:Connect(function(input, gameProcessed)
					table.insert(probe.ended, { input = input, gp = gameProcessed })
				end)
				return probe
			]])
		end

		t.test(
			"mouse1Down/Up: MouseButton1 이 눌림·뗌으로 나가고 gameProcessed 를 전달한다. 누르는 동안 IsMouseButtonPressed",
			function()
				local world = newWorld()
				local probe = probeInput(world)
				local mouseButton1 = world.runSource("return Enum.UserInputType.MouseButton1")
				world.mouse1Down()
				t.expect(#probe.began).toBe(1)
				t.expect(probe.began[1].input.UserInputType == mouseButton1).toBe(true)
				t.expect(probe.began[1].gp).toBe(false)
				t.expect(world.uis:IsMouseButtonPressed(mouseButton1)).toBe(true)
				world.mouse1Up()
				t.expect(#probe.ended).toBe(1)
				t.expect(world.uis:IsMouseButtonPressed(mouseButton1)).toBe(false)
				world.mouse1Down(true) -- 채팅창·GUI 위에서 누른 것
				t.expect(probe.began[2].gp).toBe(true)
				world.mouse1Up(true)
				world.mouse1Click()
				t.expect(#probe.began).toBe(3)
				t.expect(#probe.ended).toBe(3)
			end
		)

		t.test("채팅 입력칸 포커스는 GetFocusedTextBox 로 보인다(4단계 도우미 그대로)", function()
			local world = newWorld()
			world.input.focusTextBox(world.newInstance("TextBox"))
			t.expect(world.uis:GetFocusedTextBox() ~= nil).toBe(true)
			world.input.focusTextBox(nil)
			t.expect(world.uis:GetFocusedTextBox()).toBeNil()
		end)

		t.test("aimCamera: 현재 위치에서 그 방향을 본다(LookVector). 위치는 그대로", function()
			local world = newWorld()
			world.lookCamera(Vector3.new(1, 2, 3), Vector3.new(1, 2, -10))
			world.aimCamera(Vector3.new(1, 0, 0))
			near(world.cameraLook(), 1, 0, 0)
			near(world.camera.CFrame.Position, 1, 2, 3)
			world.aimCamera(Vector3.new(0, 0, -1))
			near(world.workspace.CurrentCamera.CFrame.LookVector, 0, 0, -1)
		end)
	end)

	t.describe("괴수 캐릭터", function()
		t.test("addLocalMonster: Player.Character 가 되고 몸·Humanoid·Attribute·태그가 있다", function()
			local world = newWorld()
			local names = world.loadShared("Names")
			local model = world.addLocalMonster({ monsterId = "Bio_Sea_T1", position = Vector3.new(0, 30, 0) })
			t.expect(world.player.Character == model).toBe(true)
			t.expect(model.Parent == world.workspace).toBe(true)
			t.expect(model.PrimaryPart == model:FindFirstChild("HumanoidRootPart")).toBe(true)
			t.expect(model:FindFirstChild("Humanoid") ~= nil).toBe(true)
			local assets = world.loadShared("Assets/Monsters")
			near(
				model:GetExtentsSize(),
				assets.Bio_Sea_T1.Size[1],
				assets.Bio_Sea_T1.Size[2],
				assets.Bio_Sea_T1.Size[3]
			)
			t.expect(model:GetAttribute(names.Attr.MonsterId)).toBe("Bio_Sea_T1")
			t.expect(model:GetAttribute(names.Attr.MonsterHabitat)).toBe("Sea")
			t.expect(model:GetAttribute(names.Attr.MonsterOffWater)).toBe(false)
			t.expect(model:GetAttribute(names.Attr.MonsterAttackSeq)).toBe(0)
			t.expect(model:GetAttribute(names.Attr.MonsterAttackCooldown) > 0).toBe(true)
			t.expect(model:HasTag(names.Tag.Monster)).toBe(true)
			t.expect(model:FindFirstChild("Body"):HasTag(names.Tag.MonsterBody)).toBe(true)
			t.expect(world.CollectionService:GetTagged(names.Tag.Monster)[1] == model).toBe(true)
		end)

		t.test("addMonster(남의 괴수)는 Player.Character 를 바꾸지 않고 이름을 줄 수 있다", function()
			local world = newWorld()
			local mine = world.addLocalMonster({})
			local other =
				world.addMonster({ name = "Other", monsterId = "Bio_Land_T1", position = Vector3.new(100, 30, 0) })
			t.expect(world.player.Character == mine).toBe(true)
			t.expect(other.Name).toBe("Other")
			local tag = world.loadShared("Names").Tag.Monster
			t.expect(#world.CollectionService:GetTagged(tag)).toBe(2)
		end)

		t.test(
			"태그 시그널: 몸이 생기면 Added(몸이 workspace 에 들어올 때), removeMonster 하면 Removed 와 Character 가 비워진다",
			function()
				local world = newWorld()
				local tag = world.loadShared("Names").Tag.Monster
				local events = {}
				world.CollectionService:GetInstanceAddedSignal(tag):Connect(function(instance)
					table.insert(events, { "Added", instance })
				end)
				world.CollectionService:GetInstanceRemovedSignal(tag):Connect(function(instance)
					table.insert(events, { "Removed", instance })
				end)
				local model = world.addLocalMonster({})
				t.expect(#events).toBe(1)
				t.expect(events[1][1]).toBe("Added")
				t.expect(events[1][2] == model).toBe(true)
				world.removeMonster(model)
				t.expect(#events).toBe(2)
				t.expect(events[2][1]).toBe("Removed")
				t.expect(world.player.Character).toBeNil()
				t.expect(world.isDestroyed(model)).toBe(true)
				t.expect(#world.CollectionService:GetTagged(tag)).toBe(0)
			end
		)

		t.test(
			"setMonsterAttr: Attribute 변경 시그널이 나가고 같은 프레임 갱신(task.defer)까지 처리된다",
			function()
				local world = newWorld()
				local names = world.loadShared("Names")
				local model = world.addLocalMonster({})
				local seen = {}
				model:GetAttributeChangedSignal(names.Attr.MonsterAttackSeq):Connect(function()
					table.insert(seen, model:GetAttribute(names.Attr.MonsterAttackSeq))
					world.runSource("task.defer(function() end)")
				end)
				world.setMonsterAttr(model, names.Attr.MonsterAttackSeq, 1)
				world.setMonsterAttr(model, names.Attr.MonsterAttackSeq, 1) -- 같은 값은 시그널 없음
				world.setMonsterAttr(model, names.Attr.MonsterAttackSeq, 2)
				t.expect(seen).toEqual({ 1, 2 })
			end
		)

		t.test(
			"옵션: health·noTags·attrs 덮어쓰기. 4단계 world.setAlive 와 함께 쓸 수 있다",
			function()
				local world = newWorld()
				local names = world.loadShared("Names")
				local model = world.addLocalMonster({
					health = 777,
					noTags = true,
					attrs = { [names.Attr.MonsterAttackCooldown] = 0.25 },
				})
				t.expect(model:FindFirstChild("Humanoid").MaxHealth).toBe(777)
				t.expect(model:HasTag(names.Tag.Monster)).toBe(false)
				t.expect(model:GetAttribute(names.Attr.MonsterAttackCooldown)).toBe(0.25)
				world.setAlive(true)
				t.expect(world.player:GetAttribute(names.Attr.SpawnPhase)).toBe("Alive")
			end
		)

		t.test("몸 파트는 레이캐스트 표적이다(카메라 정면 조준이 몸에 맞는다)", function()
			local world = newWorld()
			local model = world.addLocalMonster({ position = Vector3.new(0, 30, 0) })
			local result = world.workspace:Raycast(Vector3.new(0, 30, 40), Vector3.new(0, 0, -80))
			t.expect(result ~= nil and result.Instance == model:FindFirstChild("Body")).toBe(true)
		end)
	end)

	t.describe("world.step 과 함께: 기존 시계·Heartbeat 가 그대로 돈다", function()
		t.test("Heartbeat 연결 수와 step 이 괴수 부품을 켜도 같다", function()
			local world = newWorld()
			local ticks = 0
			world.runSource([[
				game:GetService("RunService").Heartbeat:Connect(function() end)
			]])
			t.expect(world.heartbeatCount()).toBe(1)
			world.heartbeat:Connect(function()
				ticks += 1
			end)
			world.step(0.5, 0.1)
			t.expect(ticks).toBe(5)
			t.expect(world.now).toBeNear(0.5, 1e-9)
		end)
	end)
end
