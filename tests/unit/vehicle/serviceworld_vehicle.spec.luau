--!nonstrict
-- 시험 지원 ServiceWorld 의 6단계(6a) 확장 스펙: opts.vehicle(5b 부품 자동 켜기·기본 동작 불변)·가짜 좌석·ProximityPrompt·네트워크 소유권·Explosion·GetPartBoundsInBox·
-- 회전을 아는 GetBoundingBox·차량 모델 조립·ModelFactory 감싸기·가짜 MapService 계획·ShopService 해금·리모트 도우미·순서 있는 기록.
-- 차량 서버 서비스의 시뮬레이션 스펙이 이 훅을 믿고 쓰므로 훅이 약속대로(그리고 실제 엔진과 어긋나지 않게) 도는지 확인한다.
-- (계약: docs/stages/stage-6a.md §9.1. 세계와 무관한 부분은 vehicleworld.spec, 클라이언트는 clientworld_vehicle.spec.)
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local VehicleWorld = require("../../support/VehicleWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

	local function near(vector, x, y, z)
		t.expect(vector.X).toBeNear(x, 1e-6)
		t.expect(vector.Y).toBeNear(y, 1e-6)
		t.expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function newWorld(extra)
		local opts = { services = {}, vehicle = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		return ServiceWorld.new(opts)
	end

	-- 군인 한 명(루트가 좌석 근처)과 전차 한 대(Assets/Vehicles 명세, workspace 아래)
	local function setup(extra)
		local world = newWorld(extra)
		local player = world.addPlayer("A")
		local character, humanoid = world.addHuman(player, { faction = "Military", position = Vector3.new(50, 22, 0) })
		local vehicle, seats = world.newVehicleModel("Mil_Tank_T1", {
			position = Vector3.new(50, 20, 0),
			parent = world.workspace,
		})
		return world, player, humanoid, vehicle, seats, character
	end

	local function logKinds(world)
		local out = {}
		for _, entry in world.vehicleLog do
			table.insert(out, entry.Kind)
		end
		return out
	end

	local function newPrompt(world)
		return world.runSource("return Instance.new('ProximityPrompt')")
	end

	t.describe("opts.vehicle 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("6a 도우미·엔진 기본값이 없다", function()
			local world = ServiceWorld.new({ services = {} })
			for _, key in { "trigger", "leaveSeat", "touchSit", "unlock", "vehicles", "summonVehicle", "vehicleLog" } do
				t.expect(world[key]).toBeNil()
			end
			for _, key in { "explosions", "networkOwnerOf", "newVehicleModel", "addBlocker", "vehicleAdds" } do
				t.expect(world[key]).toBeNil()
			end
			t.expect(world.vehicleOpts).toBeNil()
			t.expect(world.scheduler).toBe(false)
			t.expect(world.runSource("return Instance.new('Seat')").Sit).toBeNil()
			t.expect(world.runSource("return Instance.new('Seat')").Disabled).toBeNil()
			t.expect(world.runSource("return Instance.new('Part')").SetNetworkOwner).toBeNil()
			t.expect(world.runSource("return Instance.new('Explosion')").BlastRadius).toBeNil()
			t.expect(newPrompt(world).Triggered).toBeNil()
			t.expect(world.workspace.GetPartBoundsInBox).toBeNil()
		end)

		t.test("5a·5b 부품만으로는 6a 도우미가 없다", function()
			for _, opts in { { detectflight = true }, { monster = true }, { vehicle = false } } do
				opts.services = {}
				local world = ServiceWorld.new(opts)
				t.expect(world.trigger).toBeNil()
				t.expect(world.workspace.GetPartBoundsInBox).toBeNil()
				local model, body = world.newInstance("Model", "M"), world.newInstance("Part", "Body")
				if model.GetBoundingBox ~= nil then -- 회전을 모르는 5a 박스(몸체 크기 그대로)
					body.Size = Vector3.new(10, 4, 16)
					body.CFrame = CFrame.new(0, 0, 0) * CFrame.Angles(0, math.rad(90), 0)
					body.Parent = model
					model.PrimaryPart = body
					near(select(2, model:GetBoundingBox()), 10, 4, 16)
				end
			end
		end)
	end)

	t.describe("옵션", function()
		t.test("5b 부품과 scheduler 모드가 같이 켜진다", function()
			local world = newWorld()
			t.expect(world.addHuman).toBeType("function")
			for _, name in { "SpawnService", "ShopService", "PointsService", "MapService" } do
				t.expect(world.Services[name]).toBe(world.fakes[name])
			end
			t.expect(world.scheduler).toBe(true)
			local fired = false
			world.task.delay(1, function()
				fired = true
			end)
			world.step(0.5)
			t.expect(fired).toBe(false)
			world.step(0.5)
			t.expect(fired).toBe(true)
		end)

		t.test("호출자의 opts 는 바뀌지 않는다", function()
			local opts = { services = {}, vehicle = true }
			ServiceWorld.new(opts)
			t.expect(opts.detectflight).toBeNil()
			t.expect(opts.scheduler).toBeNil()
			t.expect(ServiceWorld.new({ services = {}, vehicle = true, scheduler = false }).scheduler).toBe(false)
		end)

		t.test("detectflight 옵션과 fakeRelation", function()
			t.expect(function()
				ServiceWorld.new({ services = {}, vehicle = true, detectflight = false })
			end).toThrow("opts.detectflight = false")
			local world = newWorld({ detectflight = { fakes = { "SpawnService" } } })
			t.expect(world.fakes.SpawnService).never.toBeNil()
			t.expect(world.fakes.MapService).toBeNil()
			local related = newWorld({ vehicle = { fakeRelation = true } })
			t.expect(related.Services.RelationService.isEnemyFaction("Monster", "Military")).toBe(true)
		end)
	end)

	t.describe("가짜 좌석(Seat / VehicleSeat)", function()
		t.test("엔진 기본값과 setThrottle/setSteer", function()
			local world = newWorld()
			local seat, driver = world.newInstance("Seat", "S"), world.newInstance("VehicleSeat", "D")
			t.expect(seat.Disabled).toBe(false)
			t.expect(seat.Occupant).toBeNil()
			t.expect(seat.ThrottleFloat).toBeNil() -- 일반 Seat 에는 입력값이 없다
			t.expect(driver.ThrottleFloat + driver.SteerFloat + driver.Throttle + driver.Steer).toBe(0)
			world.setThrottle(driver, -0.5)
			world.setSteer(driver, 1)
			t.expect(driver.ThrottleFloat).toBe(-0.5)
			t.expect(driver.Throttle).toBe(-1)
			t.expect(driver.Steer).toBe(1)
		end)

		t.test("Sit: 용접·SeatPart·Occupant·시그널", function()
			local world, player, humanoid, _, seats, character = setup()
			local seat = seats.SeatDriver
			local occupantChanges, seated = 0, {}
			seat:GetPropertyChangedSignal("Occupant"):Connect(function()
				occupantChanges += 1
			end)
			humanoid.Seated:Connect(function(active, part)
				table.insert(seated, { active, part })
			end)
			t.expect(humanoid.Sit).toBe(false)
			seat:Sit(humanoid)
			t.expect(seat.Occupant).toBe(humanoid)
			t.expect(humanoid.SeatPart).toBe(seat)
			t.expect(humanoid.Sit).toBe(true)
			t.expect(occupantChanges).toBe(1)
			t.expect(#seated).toBe(1)
			t.expect(seated[1][1]).toBe(true)
			t.expect(seated[1][2]).toBe(seat)
			local weld = seat:FindFirstChild("SeatWeld")
			t.expect(weld.ClassName).toBe("Weld")
			t.expect(weld.Part0).toBe(seat)
			t.expect(weld.Part1).toBe(character:FindFirstChild("HumanoidRootPart"))
			near(character:GetPivot().Position, 50, 24.5, -4) -- 좌석 (50, 22.5, -4) 위 2
			t.expect(world.seatOf(player)).toBe(seat)
			t.expect(world.taskErrors).toEqual({})
		end)

		t.test("Sit 거절(Disabled·점유)과 인자 오류", function()
			local world, _, humanoid, _, seats = setup()
			local seat = seats.SeatDriver
			seat.Disabled = true
			seat:Sit(humanoid)
			t.expect(seat.Occupant).toBeNil()
			t.expect(humanoid.SeatPart).toBeNil()
			t.expect(seat:FindFirstChild("SeatWeld")).toBeNil()
			t.expect(world.vehicleLogOf("SitRefused")[1].Reason).toBe("Disabled")
			seat.Disabled = false
			seat:Sit(humanoid)
			local other = world.addPlayer("B")
			local _, otherHumanoid = world.addHuman(other, { faction = "Civilian" })
			seat:Sit(otherHumanoid)
			t.expect(seat.Occupant).toBe(humanoid)
			t.expect(otherHumanoid.SeatPart).toBeNil()
			t.expect(world.vehicleLogOf("SitRefused")[2].Reason).toBe("Occupied")
			t.expect(function()
				seat:Sit(seats.SeatP1)
			end).toThrow("Humanoid")
		end)

		t.test("옵션 sitIgnoresDisabled·sitMovesCharacter", function()
			local _, _, humanoid, _, seats = setup({ vehicle = { sitIgnoresDisabled = true } })
			seats.SeatDriver.Disabled = true
			seats.SeatDriver:Sit(humanoid)
			t.expect(humanoid.SeatPart).toBe(seats.SeatDriver)
			local _, _, humanoid2, _, seats2, character2 = setup({ vehicle = { sitMovesCharacter = false } })
			seats2.SeatDriver:Sit(humanoid2)
			near(character2:GetPivot().Position, 50, 22, 0)
			t.expect(humanoid2.SeatPart).toBe(seats2.SeatDriver)
		end)

		t.test("leaveSeat: 내려오는 순서", function()
			local world, player, humanoid, _, seats = setup()
			local seat = seats.SeatDriver
			seat:Sit(humanoid)
			local snapshots, seated = {}, {}
			seat:GetPropertyChangedSignal("Occupant"):Connect(function()
				table.insert(snapshots, {
					SeatPart = humanoid.SeatPart,
					Sit = humanoid.Sit,
					Weld = seat:FindFirstChild("SeatWeld"),
				})
			end)
			humanoid.Seated:Connect(function(active)
				table.insert(seated, active)
			end)
			t.expect(world.leaveSeat(player)).toBe(true)
			t.expect(seat.Occupant).toBeNil()
			t.expect(#snapshots).toBe(1)
			t.expect(snapshots[1].SeatPart).toBeNil()
			t.expect(snapshots[1].Sit).toBe(false)
			t.expect(snapshots[1].Weld).toBeNil()
			t.expect(seated).toEqual({ false })
			t.expect(world.leaveSeat(player)).toBe(false) -- 이미 내렸다
		end)

		t.test("서비스식 하차: 용접 제거·Sit false·PivotTo", function()
			local world, _, humanoid, _, seats, character = setup()
			local seat = seats.SeatDriver
			seat:Sit(humanoid)
			world.clearVehicleLog()
			seat:FindFirstChild("SeatWeld"):Destroy()
			t.expect(humanoid.SeatPart).toBeNil() -- 용접이 끊기면 엔진이 내린다
			t.expect(seat.Occupant).toBeNil()
			humanoid.Sit = false
			character:PivotTo(CFrame.new(70, 20, 0))
			t.expect(logKinds(world)).toEqual({ "SeatWeldRemoved", "Leave", "SitSet", "Pivot" })
			t.expect(world.vehicleLogOf("Pivot")[1].Instance).toBe(character)
		end)

		t.test("사망·캐릭터 파괴로 내려오고 unseatOnDeath", function()
			local world, player, humanoid, _, seats, character = setup()
			seats.SeatDriver:Sit(humanoid)
			world.setHealth(character, 0)
			t.expect(humanoid.SeatPart).toBeNil()
			t.expect(seats.SeatDriver.Occupant).toBeNil()
			t.expect(world.vehicleLogOf("Leave")[1].Why).toBe("Died")
			t.expect(player.Character).toBe(character)
			local world2, player2, humanoid2, _, seats2 = setup()
			seats2.SeatP1:Sit(humanoid2)
			world2.removeCharacter(player2)
			t.expect(seats2.SeatP1.Occupant).toBeNil()
			t.expect(seats2.SeatP1:FindFirstChild("SeatWeld")).toBeNil()
			local world3, _, humanoid3, _, seats3, character3 = setup({ vehicle = { unseatOnDeath = false } })
			seats3.SeatDriver:Sit(humanoid3)
			world3.setHealth(character3, 0)
			t.expect(humanoid3.SeatPart).toBe(seats3.SeatDriver)
		end)

		t.test("touchSit 은 Disabled 가 아닌 빈 좌석만", function()
			local world, player, humanoid, _, seats = setup()
			seats.SeatP1.Disabled = true
			t.expect(world.touchSit(player, seats.SeatP1)).toBe(false)
			t.expect(humanoid.SeatPart).toBeNil()
			seats.SeatP1.Disabled = false
			t.expect(world.touchSit(player, seats.SeatP1)).toBe(true)
			t.expect(humanoid.SeatPart).toBe(seats.SeatP1)
			t.expect(world.touchSit(player, seats.SeatDriver)).toBe(false) -- 이미 앉아 있다
			t.expect(#world.vehicleLogOf("TouchSit")).toBe(1)
		end)
	end)

	t.describe("가짜 ProximityPrompt", function()
		t.test("엔진 기본값과 Triggered 시그널", function()
			local world = newWorld()
			local prompt = newPrompt(world)
			t.expect(prompt.Enabled).toBe(true)
			t.expect(prompt.HoldDuration + prompt.MaxActivationDistance).toBe(10)
			t.expect(prompt.RequiresLineOfSight).toBe(true)
			t.expect(prompt.KeyboardKeyCode).toBe(world.Enum.KeyCode.E)
			t.expect(newPrompt(world).Triggered).never.toBe(prompt.Triggered)
		end)

		t.test("trigger 와 strict", function()
			local world, player = setup()
			local prompt = newPrompt(world)
			local received = {}
			prompt.Triggered:Connect(function(who)
				table.insert(received, who)
				world.task.defer(function()
					table.insert(received, "deferred")
				end)
			end)
			t.expect(world.trigger(prompt, player)).toBe(true)
			t.expect(#received).toBe(2)
			t.expect(received[1]).toBe(player)
			t.expect(received[2]).toBe("deferred")
			prompt.Enabled = false
			t.expect(world.trigger(prompt, player, { strict = true })).toBe(false)
			t.expect(#received).toBe(2)
			t.expect(world.trigger(prompt, player)).toBe(true) -- 기본은 서버 신뢰 경계 시험용으로 무엇이든 쏜다
			t.expect(#received).toBe(4)
		end)

		t.test("trigger 오류: 비프롬프트·yield", function()
			local world, player, _, _, seats = setup()
			t.expect(function()
				world.trigger(seats.SeatDriver, player)
			end).toThrow("ProximityPrompt")
			local prompt = newPrompt(world)
			prompt.Triggered:Connect(function()
				world.task.wait(1)
			end)
			t.expect(function()
				world.trigger(prompt, player)
			end).toThrow("yield")
		end)
	end)

	t.describe("네트워크 소유권(SetNetworkOwner / GetNetworkOwner)", function()
		t.test("용접된 어셈블리가 같이 소유되고 기록된다", function()
			local world, player, _, vehicle, seats = setup()
			local body = vehicle.PrimaryPart
			t.expect(body:GetNetworkOwner()).toBeNil()
			t.expect(body:GetNetworkOwnershipAuto()).toBe(true)
			body:SetNetworkOwner(player)
			for _, part in { body, seats.SeatDriver, seats.SeatP1 } do
				t.expect(part:GetNetworkOwner()).toBe(player)
			end
			t.expect(body:GetNetworkOwnershipAuto()).toBe(false)
			body:SetNetworkOwner(nil)
			t.expect(seats.SeatDriver:GetNetworkOwner()).toBeNil()
			t.expect(body:GetNetworkOwnershipAuto()).toBe(false) -- 서버가 명시적으로 쥐었다
			body:SetNetworkOwnershipAuto()
			t.expect(body:GetNetworkOwnershipAuto()).toBe(true)
			t.expect(#world.networkOwnerCalls).toBe(2)
			t.expect(world.networkOwnerCalls[1].Part).toBe(body)
			t.expect(world.networkOwnerCalls[1].Owner).toBe(player)
			t.expect(world.networkOwnerCalls[2].Owner).toBeNil()
		end)

		t.test("용접되지 않은 다른 차량은 영향 없다", function()
			local world, player, _, vehicle = setup()
			local other =
				world.newVehicleModel("Mil_Tank_T1", { position = Vector3.new(0, 20, 50), parent = world.workspace })
			vehicle.PrimaryPart:SetNetworkOwner(player)
			t.expect(other.PrimaryPart:GetNetworkOwner()).toBeNil()
			t.expect(other:FindFirstChild("SeatDriver"):GetNetworkOwner()).toBeNil()
		end)

		t.test("엄격 모드 오류(인자·workspace 밖·앵커)", function()
			local world, player, _, vehicle, seats = setup()
			local body = vehicle.PrimaryPart
			t.expect(function()
				body:SetNetworkOwner("A")
			end).toThrow("Player")
			t.expect(function()
				world.newInstance("Part", "Loose"):SetNetworkOwner(nil)
			end).toThrow("workspace")
			seats.SeatP1.Anchored = true -- 앵커된 좌석과 용접된 어셈블리 전체가 막힌다
			t.expect(function()
				body:SetNetworkOwner(player)
			end).toThrow("앵커")
			t.expect(body:GetNetworkOwner()).toBeNil()
			local failed = 0
			for _, call in world.networkOwnerCalls do
				failed += call.Ok and 0 or 1
			end
			t.expect(failed).toBe(3)
		end)

		t.test("strictNetworkOwner = false", function()
			local world, player, _, vehicle = setup({ vehicle = { strictNetworkOwner = false } })
			local body = vehicle.PrimaryPart
			body.Anchored = true
			body:SetNetworkOwner(player)
			t.expect(body:GetNetworkOwner()).toBe(player)
			world.newInstance("Part", "Loose"):SetNetworkOwner(nil)
			t.expect(function()
				body:SetNetworkOwner(5)
			end).toThrow("Player")
		end)
	end)

	t.describe("가짜 Explosion", function()
		t.test("붙는 순간의 속성을 한 번만 기록한다", function()
			local world = newWorld()
			local explosion = world.runSource("return Instance.new('Explosion')")
			t.expect(explosion.BlastRadius + explosion.DestroyJointRadiusPercent).toBe(5) -- 엔진 기본 4 + 1
			t.expect(explosion.BlastPressure).toBe(500000)
			explosion.BlastRadius = 12
			explosion.BlastPressure = 0
			explosion.DestroyJointRadiusPercent = 0
			explosion.Position = Vector3.new(1, 2, 3)
			explosion.Parent = world.newInstance("Folder", "Offstage")
			t.expect(#world.explosions()).toBe(0) -- 세계 밖
			explosion.Parent = world.workspace
			explosion.BlastRadius = 99 -- 붙인 뒤에 바꾼 것은 기록에 반영되지 않는다("Parent 마지막" 규약 확인)
			explosion.Parent = nil
			explosion.Parent = world.workspace
			local list = world.explosions()
			t.expect(#list).toBe(1)
			t.expect(list[1].Instance).toBe(explosion)
			t.expect(list[1].BlastRadius).toBe(12)
			t.expect(list[1].BlastPressure).toBe(0)
			t.expect(list[1].DestroyJointRadiusPercent).toBe(0)
			near(list[1].Position, 1, 2, 3)
			world.clearExplosions()
			t.expect(#world.explosions()).toBe(0)
		end)
	end)

	t.describe("workspace:GetPartBoundsInBox", function()
		local function boxAt(world, x, params)
			return world.workspace:GetPartBoundsInBox(CFrame.new(x, 5, 0), Vector3.new(2, 2, 2), params)
		end

		t.test("겹침·면 접촉·CanQuery", function()
			local world = newWorld()
			local wall = world.addPart(Vector3.new(0, 5, 0), Vector3.new(4, 4, 4), "Wall")
			world.addPart(Vector3.new(100, 5, 0), Vector3.new(4, 4, 4), "Far")
			world.addPart(Vector3.new(0, 5, 0), Vector3.new(4, 4, 4), "Hidden", { canQuery = false })
			local found = boxAt(world, 0)
			t.expect(#found).toBe(1)
			t.expect(found[1]).toBe(wall)
			t.expect(#boxAt(world, 3)).toBe(0) -- 면이 정확히 닿는다(x 2 ~ 4 와 -2 ~ 2)
			t.expect(#boxAt(world, 2.9)).toBe(1)
		end)

		t.test("필터·MaxParts·호출 기록", function()
			local world = newWorld()
			local model, inside = world.newInstance("Model", "Car"), world.newInstance("Part", "Inside")
			inside.Size = Vector3.new(4, 4, 4)
			inside.CFrame = CFrame.new(0, 5, 0)
			inside.Parent = model
			model.Parent = world.workspace
			local wall = world.addPart(Vector3.new(0, 5, 0), Vector3.new(4, 4, 4), "Wall")
			local params = world.OverlapParams.new()
			t.expect(#boxAt(world, 0, params)).toBe(2) -- 기본 = 아무것도 거르지 않는 Exclude
			params.FilterDescendantsInstances = { model }
			t.expect(#boxAt(world, 0, params)).toBe(1)
			t.expect(boxAt(world, 0, params)[1]).toBe(wall)
			params.FilterType = world.Enum.RaycastFilterType.Include
			t.expect(boxAt(world, 0, params)[1]).toBe(inside)
			local capped = world.OverlapParams.new()
			capped.MaxParts = 1
			t.expect(#boxAt(world, 0, capped)).toBe(1)
			local call = world.partBoundsBoxCalls[#world.partBoundsBoxCalls]
			near(call.CFrame.Position, 0, 5, 0)
			near(call.Size, 2, 2, 2)
			t.expect(call.MaxParts).toBe(1)
			t.expect(#call.Result).toBe(1)
			t.expect(call.FilterType).toBe(world.Enum.RaycastFilterType.Exclude)
			world.clearPartBoundsBoxCalls()
			t.expect(#world.partBoundsBoxCalls).toBe(0)
		end)

		t.test("addBlocker 와 인자 오류", function()
			local world = newWorld()
			local blocker = world.addBlocker(Vector3.new(10, 5, 10))
			t.expect(blocker.Anchored and blocker.CanCollide).toBe(true)
			local function query()
				return #world.workspace:GetPartBoundsInBox(CFrame.new(10, 5, 10), Vector3.new(4, 6, 4))
			end
			t.expect(query()).toBe(1)
			world.removeBlocker(blocker)
			t.expect(query()).toBe(0)
			t.expect(function()
				world.workspace:GetPartBoundsInBox(Vector3.zero, Vector3.one)
			end).toThrow("CFrame")
			t.expect(function()
				world.workspace:GetPartBoundsInBox(CFrame.new(0, 0, 0), 5)
			end).toThrow("Vector3")
		end)
	end)

	t.describe("조상 검색", function()
		t.test(
			"FindFirstAncestor 계열은 가장 가까운 조상을 찾고 없으면 nil 이다(vehicle 일 때만 있다)",
			function()
				local world, _, _, vehicle, seats = setup()
				t.expect(seats.SeatP1:FindFirstAncestorOfClass("Model")).toBe(vehicle)
				t.expect(seats.SeatP1:FindFirstAncestorWhichIsA("Model")).toBe(vehicle)
				t.expect(seats.SeatP1:FindFirstAncestor("Mil_Tank_T1")).toBe(vehicle)
				t.expect(vehicle:FindFirstAncestor("Workspace")).toBe(world.workspace)
				t.expect(seats.SeatP1:FindFirstAncestorOfClass("Folder")).toBeNil()
				t.expect(ServiceWorld.new({ services = {} }).newInstance("Part", "P").FindFirstAncestor).toBeNil()
			end
		)
	end)

	t.describe("Model:GetBoundingBox", function()
		t.test("회전 없으면 축 정렬 합집합", function()
			local world = newWorld()
			local box, size =
				world.newVehicleModel("Mil_Tank_T1", { position = Vector3.new(0, 20, 0) }):GetBoundingBox()
			near(size, 10, 5, 16)
			near(box.Position, 0, 20.5, 0)
			t.expect(VehicleWorld.isUnrotated(box)).toBe(true)
			near(select(2, world.newInstance("Model", "Empty"):GetBoundingBox()), 0, 0, 0)
		end)

		t.test("Yaw 로 돌리면 PrimaryPart 방향 상자", function()
			local world = newWorld()
			for yaw, look in { [90] = { -1, 0, 0 }, [180] = { 0, 0, 1 }, [270] = { 1, 0, 0 } } do
				local model = world.newVehicleModel("Mil_Tank_T1", { position = Vector3.new(30, 20, 40), yaw = yaw })
				local box, size = model:GetBoundingBox()
				near(size, 10, 5, 16)
				near(box.Position, 30, 20.5, 40)
				near(box.LookVector, look[1], look[2], look[3])
			end
		end)
	end)

	t.describe("차량 모델 조립과 ModelFactory", function()
		t.test("명세 조립 모델 = 진짜 Placeholder(9종)", function()
			local world = newWorld()
			local data = world.load("Shared/Data/Vehicles")
			local factory = world.load("Shared/ModelFactory")
			for _, id in data.List do
				local real, built = factory.create(id), world.newVehicleModel(id)
				t.expect(built.PrimaryPart.Name).toBe("Body")
				t.expect(built:GetAttribute("AssetId")).toBe(id)
				t.expect(built:GetAttribute("IsPlaceholder")).toBe(true)
				local realParts, builtParts = 0, 0
				for _, descendant in real:GetDescendants() do
					local twin = nil
					if descendant.Size ~= nil and descendant.CFrame ~= nil then
						realParts += 1
						twin = built:FindFirstChild(descendant.Name)
						t.expect(twin.ClassName).toBe(descendant.ClassName)
						near(twin.Size, descendant.Size.X, descendant.Size.Y, descendant.Size.Z)
					elseif descendant.ClassName == "Attachment" then
						twin = built.PrimaryPart:FindFirstChild(descendant.Name)
					end
					if twin ~= nil then
						local want, got = descendant.CFrame.Position, twin.CFrame.Position
						near(got, want.X, want.Y, want.Z)
					end
				end
				for _, descendant in built:GetDescendants() do
					builtParts += (descendant.Size ~= nil and descendant.CFrame ~= nil) and 1 or 0
				end
				t.expect(builtParts).toBe(realParts)
			end
		end)

		t.test("position·yaw·용접·모르는 ID", function()
			local world = newWorld()
			local model, seats, body = world.newVehicleModel("Civ_Vehicle_1", {
				position = Vector3.new(10, 20, 30),
				yaw = 90,
			})
			near(body.CFrame.LookVector, -1, 0, 0)
			-- 운전석 로컬 오프셋 (-1.5, 2, -2): Yaw 90 이면 로컬 앞(-Z)이 서(-X)로, 로컬 -X 가 +Z 로 간다 → 월드 (10 - 2, 22, 30 + 1.5)
			near(seats.SeatDriver.Position, 8, 22, 31.5)
			t.expect(model.Parent).toBeNil()
			local weld = seats.SeatDriver:FindFirstChild("WeldConstraint")
			t.expect(weld.Part0).toBe(body)
			t.expect(weld.Part1).toBe(seats.SeatDriver)
			t.expect(seats.SeatDriver.ClassName .. seats.SeatP1.ClassName).toBe("VehicleSeatSeat")
			t.expect(function()
				world.newVehicleModel("Nope")
			end).toThrow("Nope")
		end)

		t.test("failVehicleCreate 와 호출 기록", function()
			local world = newWorld()
			local factory = world.load("Shared/ModelFactory")
			factory.create("Mil_Tank_T1")
			world.failVehicleCreate(true)
			t.expect(function()
				factory.create("Mil_Tank_T1")
			end).toThrow("생성 실패")
			world.failVehicleCreate(function(id)
				return id == "Civ_Vehicle_1"
			end)
			t.expect(function()
				factory.create("Civ_Vehicle_1")
			end).toThrow("Civ_Vehicle_1")
			t.expect(factory.create("Civ_Vehicle_2").Name).toBe("Civ_Vehicle_2")
			world.failVehicleCreate(nil)
			t.expect(factory.create("Civ_Vehicle_1").Name).toBe("Civ_Vehicle_1")
			local expected = { "Mil_Tank_T1", "Mil_Tank_T1", "Civ_Vehicle_1", "Civ_Vehicle_2", "Civ_Vehicle_1" }
			t.expect(world.vehicleCreateCalls).toEqual(expected)
		end)

		t.test("fakeModelFactory 옵션", function()
			local factory = newWorld({ vehicle = { fakeModelFactory = true } }).load("Shared/ModelFactory")
			t.expect(factory.create("Mil_Tank_T1").PrimaryPart:FindFirstChild("Nameplate")).toBeNil()
			t.expect(factory.create("Mil_Tank_T1"):FindFirstChild("SeatDriver").ClassName).toBe("VehicleSeat")
			t.expect(factory.create("Debug_Box").PrimaryPart:FindFirstChild("Nameplate")).never.toBeNil()
		end)
	end)

	t.describe("Workspace/Vehicles 아래 차량 모델", function()
		-- 서비스가 하듯 태그·Attribute 를 먼저 붙이고 폴더에 마지막으로 Parent(lateTag 면 Parent 뒤에 태그)
		local function addVehicle(world, folder, o)
			o = o or {}
			local model = world.newVehicleModel("Mil_Tank_T1", { position = o.position or Vector3.new(0, 20, 0) })
			if not o.lateTag then
				world.CollectionService:AddTag(model, "Vehicle")
				model:SetAttribute("VehicleId", "Mil_Tank_T1")
			end
			model.Parent = folder
			if o.lateTag then
				world.CollectionService:AddTag(model, "Vehicle")
			end
			return model
		end

		local function newFolder(world)
			local folder = world.newInstance("Folder", "Vehicles")
			folder.Parent = world.workspace
			return folder
		end

		t.test("vehicleAdds: 붙는 순간의 스냅샷", function()
			local world = newWorld()
			local folder = newFolder(world)
			local early, late = addVehicle(world, folder), addVehicle(world, folder, { lateTag = true })
			local adds = world.vehicleAdds
			t.expect(#adds).toBe(2)
			t.expect(adds[1].Model).toBe(early)
			t.expect(adds[1].Parent).toBe(folder)
			t.expect(adds[1].Tagged).toBe(true)
			t.expect(adds[1].Attrs.VehicleId).toBe("Mil_Tank_T1")
			t.expect(adds[1].SeatCount).toBe(2)
			t.expect(adds[1].PromptCount).toBe(0)
			near(adds[1].Pivot, 0, 20, 0)
			t.expect(adds[2].Model).toBe(late)
			t.expect(adds[2].Tagged).toBe(false) -- 태그를 Parent 뒤에 붙였다
			t.expect(adds[2].Attrs.VehicleId).toBeNil()
			t.expect(#world.vehicles()).toBe(2)
			t.expect(world.vehicles()[1]).toBe(early)
			t.expect(world.vehiclesFolder()).toBe(folder)
		end)

		t.test("레이캐스트 표적 등록과 해제", function()
			local world = newWorld()
			local model = addVehicle(world, newFolder(world))
			local origin, direction = Vector3.new(0, 20, -40), Vector3.new(0, 0, 80)
			t.expect(world.workspace:Raycast(origin, direction).Instance).toBe(model.PrimaryPart)
			model:Destroy()
			t.expect(world.workspace:Raycast(origin, direction)).toBeNil()
			local quiet = newWorld({ vehicle = { registerRaycastTargets = false } })
			addVehicle(quiet, newFolder(quiet))
			t.expect(quiet.workspace:Raycast(origin, direction)).toBeNil()
		end)

		t.test("PrimaryPart 쓰기 기록(trackRoots)", function()
			local world = newWorld()
			local model = addVehicle(world, newFolder(world))
			model.PrimaryPart.AssemblyLinearVelocity = Vector3.new(1, 0, 0)
			t.expect(#world.rootWrites(model, "AssemblyLinearVelocity")).toBe(1)
			local quiet = newWorld({ vehicle = { trackRoots = false } })
			local model2 = addVehicle(quiet, newFolder(quiet))
			model2.PrimaryPart.AssemblyLinearVelocity = Vector3.new(1, 0, 0)
			t.expect(#quiet.rootWrites(model2, "AssemblyLinearVelocity")).toBe(0)
		end)
	end)

	t.describe("가짜 MapService 계획과 ShopService 해금", function()
		t.test("계획에 기지·기본 차량 점이 더해진다", function()
			local map = newWorld().fakes.MapService
			local plan = map.getPlan()
			t.expect(#plan.Bases).toBe(2)
			t.expect(map.getBase("BaseA").SummonPads[1].Id).toBe("BaseA/SM01")
			t.expect(map.getBase("BaseB").SummonPads[1].Kind).toBe("Ground")
			t.expect(map.getBase("Nope")).toBeNil()
			t.expect(#plan.Spawn.Vehicles).toBe(6)
			t.expect(#plan.Spawn.Military).toBe(5)
			t.expect(#plan.Spawn.Monster).toBeGreaterThan(0)
			t.expect(table.isfrozen(plan)).toBe(true)
		end)

		t.test("계획 바꾸기 도우미", function()
			local map = newWorld().fakes.MapService
			local before = map.getPlan()
			map.setSummonPads("BaseA", { VehicleWorld.pad("BaseA/SM01", "Air", 1, 2, 0) })
			t.expect(map.getBase("BaseA").SummonPads[1].Kind).toBe("Air")
			t.expect(#map.getBase("BaseA").SummonPads).toBe(1)
			t.expect(#map.getBase("BaseB").SummonPads).toBe(1) -- 다른 기지는 그대로
			t.expect(#before.Bases[1].SummonPads).toBe(3)
			t.expect(map.getPlan()).never.toBe(before)
			map.setVehicleSpawns({ VehicleWorld.vehiclePoint("V:9", 1, 1) })
			t.expect(#map.getPlan().Spawn.Vehicles).toBe(1)
			map.setBases({})
			t.expect(map.getBase("BaseA")).toBeNil()
			t.expect(function()
				map.setSummonPads("Nope", {})
			end).toThrow("Nope")
		end)

		t.test("plan·bases·vehicles 옵션", function()
			local plain = newWorld({ vehicle = { plan = false } }).fakes.MapService.getPlan()
			t.expect(plain.Bases[1].SummonPads).toBeNil()
			t.expect(#plain.Spawn.Vehicles).toBe(0)
			local pad = VehicleWorld.pad("Z/SM01", "Ground", 5, 5)
			local custom = newWorld({
				vehicle = {
					bases = { VehicleWorld.base("Z", "Ground", 0, 0, 0, { pad }) },
					vehicles = { VehicleWorld.vehiclePoint("V:1", 0, 0) },
				},
			}).fakes.MapService
			t.expect(custom.getBase("Z").SummonPads[1].Id).toBe("Z/SM01")
			t.expect(#custom.getPlan().Spawn.Vehicles).toBe(1)
		end)

		t.test("setReady(true) 는 Ready:Fire(true)", function()
			local map = newWorld().fakes.MapService
			local received = {}
			map.Ready:Connect(function(...)
				table.insert(received, table.pack(...))
			end)
			map.setReady(true)
			t.expect(#received).toBe(1)
			t.expect(received[1].n).toBe(1)
			t.expect(received[1][1]).toBe(true)
			map.setReady(false)
			t.expect(#received).toBe(1)
			t.expect(map.isReady()).toBe(false)
		end)

		t.test("unlock/lock", function()
			local world = newWorld()
			local player, shop = world.addPlayer("A"), world.Services.ShopService
			t.expect(shop.isUnlocked(player, "Mil_Tank_T1")).toBe(false)
			world.unlock(player, "Mil_Tank_T1")
			t.expect(shop.isUnlocked(player, "Mil_Tank_T1")).toBe(true)
			world.lock(player, "Mil_Tank_T1")
			t.expect(shop.isUnlocked(player, "Mil_Tank_T1")).toBe(false)
			local bare = newWorld({ detectflight = { fakes = { "SpawnService", "MapService" } } })
			t.expect(function()
				bare.unlock(bare.addPlayer("A"), "Mil_Tank_T1")
			end).toThrow("ShopService")
		end)
	end)

	t.describe("리모트 도우미와 PivotTo 기록", function()
		t.test("리모트 도우미 3종", function()
			local calls = {}
			local world = newWorld({
				overrides = function(w)
					return {
						VehicleStub = {
							Name = "VehicleStub",
							Init = function()
								local Net = w.load("Shared/Net")
								Net.onServerInvoke("Vehicle.Summon", function(player, itemId)
									table.insert(calls, { "summon", player, itemId })
									return true, "Ok"
								end)
								Net.onServerEvent("Vehicle.Exit", function(player, ...)
									table.insert(calls, { "exit", player, select("#", ...) })
								end)
								Net.onServerInvoke("Vehicle.GetState", function()
									return { Seq = 7 }
								end)
							end,
						},
					}
				end,
			})
			t.expect(world.init()).toBeNil()
			local player = world.addPlayer("A")
			local ok, code = world.summonVehicle(player, "Mil_Tank_T1")
			t.expect(ok).toBe(true)
			t.expect(code).toBe("Ok")
			world.exitVehicle(player)
			world.exitVehicle(player, "extra", 1)
			t.expect(world.vehicleState(player).Seq).toBe(7)
			t.expect(#calls).toBe(3)
			t.expect(calls[1][2]).toBe(player)
			t.expect(calls[1][3]).toBe("Mil_Tank_T1")
			t.expect(calls[2][3]).toBe(0)
			t.expect(calls[3][3]).toBe(2) -- 인자가 있어도 전달된다(검증은 서비스 몫)
		end)

		t.test("PivotTo 기록", function()
			local world, _, _, vehicle = setup()
			world.clearVehicleLog()
			vehicle:PivotTo(CFrame.new(1, 2, 3))
			near(vehicle:GetPivot().Position, 1, 2, 3)
			world.step(2)
			vehicle:PivotTo(CFrame.new(4, 5, 6))
			local entries = world.vehicleLogOf("Pivot")
			t.expect(#entries).toBe(2)
			t.expect(entries[1].Instance).toBe(vehicle)
			near(entries[1].Target.Position, 1, 2, 3)
			t.expect(entries[2].Time - entries[1].Time).toBeNear(2, 1e-6)
		end)
	end)
end
