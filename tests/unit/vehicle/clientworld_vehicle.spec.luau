--!nonstrict
-- 시험 지원 ClientWorld 의 6단계(6a) 확장 스펙: opts.vehicle(5b 부품 자동 켜기·기본 동작 불변)·Seat/VehicleSeat·Humanoid.Seated/SeatPart·AngularVelocity 기록·차량 모델·
-- 내 캐릭터 도우미·좌석 입력·주행 제약 단순 적분·Net.invokeServer 가짜 응답.
-- 차량 클라이언트 컨트롤러의 시뮬레이션 스펙이 이 훅을 믿고 쓰므로 훅이 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-6a.md §9.1. 세계와 무관한 부분은 vehicleworld.spec, 서버는 serviceworld_vehicle.spec.)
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
		if opts.vehicle == nil then
			opts.vehicle = true
		end
		return ClientWorld.new(opts)
	end

	-- 컨트롤러 소스가 읽는 환경과 같은 곳에서 Instance.new / Enum 을 쓴다
	local function run(world, source)
		return world.runSource(source)
	end

	-- VehicleDriveController 가 하는 대로 PrimaryPart 에 로컬 제약을 붙이는 함수(root, mode "Plane"|"Vector")를 돌려준다. 그 함수의 반환값: LinearVelocity, AngularVelocity
	local function buildConstraints(world)
		local build = run(
			world,
			[[
			return function(root, mode)
				local attachment = Instance.new("Attachment")
				attachment.Name = "DriveAttachment"
				attachment.Parent = root
				local linear = Instance.new("LinearVelocity")
				linear.Attachment0 = attachment
				linear.RelativeTo = Enum.ActuatorRelativeTo.World
				if mode == "Plane" then
					linear.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
					linear.PrimaryTangentAxis = Vector3.xAxis
					linear.SecondaryTangentAxis = Vector3.zAxis
					linear.PlaneVelocity = Vector2.new(0, 0)
				else
					linear.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
					linear.VectorVelocity = Vector3.zero
				end
				linear.Parent = root
				local angular = Instance.new("AngularVelocity")
				angular.Attachment0 = attachment
				angular.RelativeTo = Enum.ActuatorRelativeTo.World
				angular.AngularVelocity = Vector3.zero
				angular.Parent = root
				return linear, angular
			end
		]]
		)
		return build
	end

	t.describe("opts.vehicle 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test(
			"6a 도우미·AngularVelocity 기록·Seat 계열 BasePart·Humanoid.Seated·기본 서버 응답이 없다",
			function()
				local world = ClientWorld.new({})
				for _, key in
					{
						"addLocalHuman",
						"addVehicleModel",
						"seatLocal",
						"unseatLocal",
						"setThrottle",
						"setSteer",
						"setVehicleAttr",
						"setAssemblyVelocity",
						"integrateVehicle",
						"vehicleSnapshot",
						"setSnapshot",
						"setSummonResult",
					}
				do
					t.expect(world[key]).toBeNil()
				end
				t.expect(world.newInstance("Seat").Disabled).toBeNil()
				t.expect(world.newInstance("VehicleSeat").ThrottleFloat).toBeNil()
				t.expect(world.newInstance("Part").AssemblyLinearVelocity).toBeNil()
				t.expect(world.newInstance("Humanoid").Seated).toBeNil()
				local seat = world.newInstance("Seat")
				t.expect(seat:IsA("BasePart")).toBe(false) -- 기존 가짜 Instance 는 Seat 를 BasePart 로 보지 않는다
				t.expect(getmetatable(world.server)).toBeNil()
				t.expect(function()
					world.net.invokeServer("Vehicle.GetState")
				end).toThrow("서버 핸들러가 없다")
			end
		)

		t.test("5b 부품만 켜도 6a 도우미와 Seat 계열 BasePart 는 없다(5b 시험 불변)", function()
			local world = ClientWorld.new({ detectflight = true })
			t.expect(world.addVehicleModel).toBeNil()
			t.expect(world.newInstance("Seat"):IsA("BasePart")).toBe(false)
			t.expect(world.newInstance("Humanoid").Seated).toBeNil()
			t.expect(#world.createdInstances("AngularVelocity")).toBe(0)
			run(world, "return Instance.new('AngularVelocity')")
			t.expect(#world.createdInstances("AngularVelocity")).toBe(0) -- 5b 는 AngularVelocity 를 기록하지 않는다
		end)

		t.test("한 세계에서 켠 것이 다른 세계로 새지 않는다", function()
			newWorld()
			local world = ClientWorld.new({ detectflight = true })
			t.expect(world.newInstance("Seat"):IsA("BasePart")).toBe(false)
			t.expect(world.newInstance("Humanoid").Seated).toBeNil()
		end)

		t.test("vehicle = false 는 켜지 않은 것과 같다", function()
			local world = ClientWorld.new({ vehicle = false })
			t.expect(world.addVehicleModel).toBeNil()
			t.expect(world.addLocalMonster).toBeNil()
		end)
	end)

	t.describe("옵션", function()
		t.test("vehicle 만 주면 5b 부품(괴수 부품 포함)도 같이 켜진다", function()
			local world = newWorld()
			t.expect(world.addLocalMonster).toBeType("function")
			t.expect(world.createdInstances).toBeType("function")
			t.expect(world.key).toBeType("function")
			t.expect(world.addVehicleModel).toBeType("function")
		end)

		t.test(
			"호출자의 opts 표는 바뀌지 않고, detectflight = false 와는 함께 쓸 수 없다",
			function()
				local opts = { vehicle = true }
				ClientWorld.new(opts)
				t.expect(opts.detectflight).toBeNil()
				t.expect(function()
					ClientWorld.new({ vehicle = true, detectflight = false })
				end).toThrow("opts.detectflight = false")
			end
		)
	end)

	t.describe("내 캐릭터와 좌석", function()
		t.test("addLocalHuman 은 내 캐릭터·Faction·SpawnPhase(Alive)를 만든다", function()
			local world = newWorld()
			local model = world.addLocalHuman({ faction = "Civilian", position = Vector3.new(1, 2, 3) })
			t.expect(world.player.Character).toBe(model)
			t.expect(world.localHumanoid()).toBe(model:FindFirstChild("Humanoid"))
			t.expect(world.player:GetAttribute("Faction")).toBe("Civilian")
			t.expect(world.player:GetAttribute("SpawnPhase")).toBe("Alive")
			near(world.localRoot().Position, 1, 2, 3)
			local default = newWorld()
			default.addLocalHuman()
			t.expect(default.player:GetAttribute("Faction")).toBe("Military") -- 기본 진영
		end)

		t.test("Humanoid 에 Seated 시그널·Sit(false)·SeatPart(nil) 이 있다", function()
			local world = newWorld()
			world.addLocalHuman()
			local humanoid = world.localHumanoid()
			t.expect(humanoid.Seated).never.toBeNil()
			t.expect(humanoid.Sit).toBe(false)
			t.expect(humanoid.SeatPart).toBeNil()
		end)

		t.test(
			"seatLocal: SeatPart·Sit·Occupant 를 정하고 SeatPart 변경 시그널과 Seated(true, 좌석)를 쏜다(쓰기 기록은 없다)",
			function()
				local world = newWorld()
				world.addLocalHuman()
				local _, seats = world.addVehicleModel("Mil_Tank_T1")
				local humanoid = world.localHumanoid()
				local changes, seated = 0, {}
				humanoid:GetPropertyChangedSignal("SeatPart"):Connect(function()
					changes += 1
				end)
				humanoid.Seated:Connect(function(active, part)
					table.insert(seated, { active, part })
				end)
				world.seatLocal(seats.SeatDriver)
				t.expect(humanoid.SeatPart).toBe(seats.SeatDriver)
				t.expect(humanoid.Sit).toBe(true)
				t.expect(seats.SeatDriver.Occupant).toBe(humanoid)
				t.expect(changes).toBe(1)
				t.expect(#seated).toBe(1)
				t.expect(seated[1][1]).toBe(true)
				t.expect(seated[1][2]).toBe(seats.SeatDriver)
				t.expect(#world.writesOf(humanoid, "SeatPart")).toBe(0) -- 서버가 앉힌 것이라 시험 쪽 쓰기는 기록하지 않는다
			end
		)

		t.test(
			"다른 좌석으로 옮겨 앉으면 이전 좌석 Occupant 는 비워진다. unseatLocal 은 한 번만 내리고 앉아 있지 않으면 false",
			function()
				local world = newWorld()
				world.addLocalHuman()
				local _, seats = world.addVehicleModel("Mil_Tank_T1")
				local humanoid = world.localHumanoid()
				world.seatLocal(seats.SeatDriver)
				world.seatLocal(seats.SeatP1)
				t.expect(seats.SeatDriver.Occupant).toBeNil()
				t.expect(seats.SeatP1.Occupant).toBe(humanoid)
				local seated = {}
				humanoid.Seated:Connect(function(active, part)
					table.insert(seated, { active, part })
				end)
				t.expect(world.unseatLocal()).toBe(true)
				t.expect(humanoid.SeatPart).toBeNil()
				t.expect(humanoid.Sit).toBe(false)
				t.expect(seats.SeatP1.Occupant).toBeNil()
				t.expect(#seated).toBe(1)
				t.expect(seated[1][1]).toBe(false)
				t.expect(seated[1][2]).toBeNil()
				t.expect(world.unseatLocal()).toBe(false)
			end
		)

		t.test("내 캐릭터가 없으면 seatLocal 은 오류, unseatLocal 은 false", function()
			local world = newWorld()
			local _, seats = world.addVehicleModel("Mil_Tank_T1")
			t.expect(function()
				world.seatLocal(seats.SeatDriver)
			end).toThrow("addLocalHuman")
			t.expect(world.unseatLocal()).toBe(false)
		end)

		t.test("setThrottle/setSteer 는 VehicleSeat 입력(Float 와 정수 Throttle/Steer)을 쓴다", function()
			local world = newWorld()
			local _, seats = world.addVehicleModel("Mil_Tank_T1")
			local driver = seats.SeatDriver
			t.expect(driver.ThrottleFloat).toBe(0)
			t.expect(driver.SteerFloat).toBe(0)
			world.setThrottle(driver, 0.5)
			world.setSteer(driver, -1)
			t.expect(driver.ThrottleFloat).toBe(0.5)
			t.expect(driver.Throttle).toBe(1)
			t.expect(driver.SteerFloat).toBe(-1)
			t.expect(driver.Steer).toBe(-1)
			world.setThrottle(driver, 0)
			t.expect(driver.Throttle).toBe(0)
		end)

		t.test(
			"키 입력 world.key(V)·keyDown/keyUp 이 UserInputService 로 간다(5b 도우미가 그대로 동작)",
			function()
				local world = newWorld()
				local presses = {}
				world.uis.InputBegan:Connect(function(input, processed)
					table.insert(presses, { input.KeyCode, processed })
				end)
				world.key("V")
				world.key("V", true)
				t.expect(#presses).toBe(2)
				t.expect(presses[1][1]).toBe("KeyCode.V")
				t.expect(presses[1][2]).toBe(false)
				t.expect(presses[2][2]).toBe(true)
				world.keyDown("E")
				t.expect(world.uis:IsKeyDown("KeyCode.E")).toBe(true)
				world.keyUp("E")
				t.expect(world.uis:IsKeyDown("KeyCode.E")).toBe(false)
			end
		)
	end)

	t.describe("차량 모델(addVehicleModel)", function()
		t.test(
			"Assets/Vehicles 명세대로 Body(PrimaryPart)·좌석·Muzzle 이 있고 좌석 역할 Attribute 와 태그가 붙는다",
			function()
				local world = newWorld()
				local model, seats = world.addVehicleModel("Mil_Tank_T1", { position = Vector3.new(5, 10, 15) })
				t.expect(model.Parent).toBe(world.workspace)
				t.expect(model.Name).toBe("Mil_Tank_T1")
				t.expect(model.PrimaryPart.Name).toBe("Body")
				t.expect(model.PrimaryPart:IsA("BasePart")).toBe(true)
				near(model.PrimaryPart.Size, 10, 4, 16)
				near(model.PrimaryPart.Position, 5, 10, 15)
				t.expect(seats.SeatDriver.ClassName).toBe("VehicleSeat")
				t.expect(seats.SeatP1.ClassName).toBe("Seat")
				t.expect(seats.SeatDriver:IsA("BasePart")).toBe(true)
				t.expect(seats.SeatDriver:GetAttribute("VehicleSeatRole")).toBe("Driver")
				t.expect(seats.SeatP1:GetAttribute("VehicleSeatRole")).toBe("Passenger")
				near(seats.SeatDriver.Position, 5, 12.5, 11) -- Offset (0, 2.5, -4)
				t.expect(model.PrimaryPart:FindFirstChild("Muzzle").ClassName).toBe("Attachment")
				t.expect(world.CollectionService:HasTag(model, "Vehicle")).toBe(true)
				t.expect(model.PrimaryPart.AssemblyLinearVelocity).toBe(Vector3.zero)
			end
		)

		t.test(
			"Attribute 기본값: VehicleId·내구도 = 최대(Config.Vehicle.Stats)·속도 배율/기본/운전자는 없음",
			function()
				local world = newWorld()
				local model = world.addVehicleModel("Civ_Vehicle_1")
				local maxHealth = world.config.Vehicle.Stats.Civ_Vehicle_1.MaxHealth
				t.expect(model:GetAttribute("VehicleId")).toBe("Civ_Vehicle_1")
				t.expect(model:GetAttribute("VehicleMaxHealth")).toBe(maxHealth)
				t.expect(model:GetAttribute("VehicleHealth")).toBe(maxHealth)
				t.expect(model:GetAttribute("VehicleSpeedScale")).toBeNil()
				t.expect(model:GetAttribute("VehicleDefault")).toBeNil()
				t.expect(model:GetAttribute("VehicleDriver")).toBeNil()
			end
		)

		t.test("옵션: health·maxHealth·speedScale·default·driver·attrs·tagged·parent", function()
			local world = newWorld()
			local model = world.addVehicleModel("Mil_Tank_T1", {
				health = 10,
				maxHealth = 50,
				speedScale = 1.5,
				default = true,
				driver = 77,
				attrs = { Custom = "x" },
				tagged = false,
				parent = false,
			})
			t.expect(model:GetAttribute("VehicleHealth")).toBe(10)
			t.expect(model:GetAttribute("VehicleMaxHealth")).toBe(50)
			t.expect(model:GetAttribute("VehicleSpeedScale")).toBe(1.5)
			t.expect(model:GetAttribute("VehicleDefault")).toBe(true)
			t.expect(model:GetAttribute("VehicleDriver")).toBe(77)
			t.expect(model:GetAttribute("Custom")).toBe("x")
			t.expect(world.CollectionService:HasTag(model, "Vehicle")).toBe(false)
			t.expect(model.Parent).toBeNil()
		end)

		t.test("yaw 로 돌려 놓으면 좌석 위치도 같이 돈다(Yaw 90 = 서쪽을 본다)", function()
			local world = newWorld()
			local model, seats = world.addVehicleModel("Mil_Tank_T1", { position = Vector3.new(0, 10, 0), yaw = 90 })
			near(model.PrimaryPart.CFrame.LookVector, -1, 0, 0)
			near(seats.SeatDriver.Position, -4, 12.5, 0) -- 앞(-Z 로컬)으로 4 = 서(-X)로 4
		end)

		t.test("알려지지 않은 차량 ID 는 오류", function()
			local world = newWorld()
			t.expect(function()
				world.addVehicleModel("Nope")
			end).toThrow("Nope")
		end)

		t.test(
			"setVehicleAttr 는 Attribute 변경 시그널을 쏘고 같은 프레임의 갱신까지 처리한다. setAssemblyVelocity 는 PrimaryPart 속도를 쓴다",
			function()
				local world = newWorld()
				local model = world.addVehicleModel("Mil_Tank_T1")
				local changes = 0
				model:GetAttributeChangedSignal("VehicleHealth"):Connect(function()
					changes += 1
				end)
				world.setVehicleAttr(model, "VehicleHealth", 5)
				t.expect(model:GetAttribute("VehicleHealth")).toBe(5)
				t.expect(changes).toBe(1)
				world.setAssemblyVelocity(model, Vector3.new(3, 0, 4))
				near(model.PrimaryPart.AssemblyLinearVelocity, 3, 0, 4)
			end
		)

		t.test("moveModel(5b)이 좌석까지 같이 옮기고 Seat 도 GetPivot 이 된다", function()
			local world = newWorld()
			local model, seats = world.addVehicleModel("Mil_Tank_T1", { position = Vector3.new(0, 10, 0) })
			world.moveModel(model, Vector3.new(100, 10, 0))
			near(seats.SeatDriver.Position, 100, 12.5, -4)
			near(model:GetPivot().Position, 100, 10, 0)
			near(seats.SeatDriver:GetPivot().Position, 100, 12.5, -4)
		end)
	end)

	t.describe("조상·자식 검색", function()
		t.test("FindFirstAncestor 계열과 FindFirstChildWhichIsA 가 있다(vehicle 일 때만)", function()
			local world = newWorld()
			local model, seats = world.addVehicleModel("Mil_Tank_T1")
			t.expect(seats.SeatP1:FindFirstAncestorOfClass("Model")).toBe(model)
			t.expect(seats.SeatP1:FindFirstAncestorWhichIsA("Model")).toBe(model)
			t.expect(seats.SeatP1:FindFirstAncestor("Mil_Tank_T1")).toBe(model)
			t.expect(seats.SeatP1:FindFirstAncestorOfClass("Folder")).toBeNil()
			t.expect(model:FindFirstChildWhichIsA("BasePart")).toBe(model.PrimaryPart)
			t.expect(model:FindFirstChildWhichIsA("Humanoid")).toBeNil()
			t.expect(ClientWorld.new({}).newInstance("Part").FindFirstAncestor).toBeNil()
		end)
	end)

	t.describe("AngularVelocity 기록(5b 는 LinearVelocity 까지만)", function()
		t.test(
			"만든 것·살아 있는 것·최대 동시 수·쓰기 기록이 LinearVelocity 와 같은 도우미로 묻힌다",
			function()
				local world = newWorld()
				local model = world.addVehicleModel("Mil_Tank_T1")
				local linear, angular = buildConstraints(world)(model.PrimaryPart, "Plane")
				t.expect(#world.createdInstances("AngularVelocity")).toBe(1)
				t.expect(#world.liveInstances("AngularVelocity")).toBe(1)
				t.expect(world.liveCount("AngularVelocity")).toBe(1)
				t.expect(world.peakLive("AngularVelocity")).toBe(1)
				t.expect(#world.liveInstances("LinearVelocity")).toBe(1) -- 5b 기록은 그대로
				t.expect(world.liveInstances("LinearVelocity")[1]).toBe(linear)
				local writes = world.writesOf(angular, "AngularVelocity")
				t.expect(#writes).toBe(1)
				t.expect(world.lastWrite(angular, "AngularVelocity")).toBe(Vector3.zero)
				angular.AngularVelocity = Vector3.new(0, 1, 0)
				near(world.lastWrite(angular, "AngularVelocity"), 0, 1, 0)
				t.expect(#world.writesOf(angular, "AngularVelocity")).toBe(2)
				t.expect(world.writesOf(angular, "Parent")[1].Value).toBe(model.PrimaryPart)
				world.silently(function()
					angular.AngularVelocity = Vector3.new(0, 2, 0)
				end)
				t.expect(#world.writesOf(angular, "AngularVelocity")).toBe(2) -- 시험 쪽 쓰기는 기록하지 않는다
				near(angular.AngularVelocity, 0, 2, 0)
				-- LinearVelocity 도 같은 silently 로 조용히 쓴다
				world.silently(function()
					linear.PlaneVelocity = { X = 1, Y = 1 }
				end)
				t.expect(#world.writesOf(linear, "PlaneVelocity")).toBe(1)
				world.clearWrites(angular)
				t.expect(#world.writesOf(angular)).toBe(0)
				angular:Destroy()
				t.expect(world.liveCount("AngularVelocity")).toBe(0)
				t.expect(#world.liveInstances("AngularVelocity")).toBe(0)
				t.expect(world.peakLive("AngularVelocity")).toBe(1)
				t.expect(#world.createdInstances("AngularVelocity")).toBe(1) -- 파괴돼도 만든 기록은 남는다
			end
		)

		t.test("닫힌 Enum: Plane·Vector 와 ActuatorRelativeTo.World 는 있고 오타는 오류", function()
			local world = newWorld()
			t.expect(run(world, "return Enum.VelocityConstraintMode.Plane")).toBe("VelocityConstraintMode.Plane")
			t.expect(run(world, "return Enum.ActuatorRelativeTo.World")).toBe("ActuatorRelativeTo.World")
			t.expect(function()
				run(world, "return Enum.VelocityConstraintMode.Planar")
			end).toThrow("VelocityConstraintMode")
		end)
	end)

	t.describe("주행 제약 단순 적분(integrateVehicle)", function()
		t.test(
			"Plane: PlaneVelocity 를 월드 접선 축에 펼친 속도만큼 옮기고 실제 속도에 반영한다(위 방향 속도는 건드리지 않는다)",
			function()
				local world = newWorld()
				local model = world.addVehicleModel("Mil_Tank_T1", { position = Vector3.new(0, 10, 0) })
				local linear = buildConstraints(world)(model.PrimaryPart, "Plane")
				linear.PlaneVelocity = world.Vector2.new(3, -10) -- X 접선 3, Z 접선 -10(북쪽)
				local position, velocity = world.integrateVehicle(model, 0.5)
				near(position, 1.5, 10, -5)
				near(velocity, 3, 0, -10)
				near(model.PrimaryPart.AssemblyLinearVelocity, 3, 0, -10)
			end
		)

		t.test("Vector: VectorVelocity 를 그대로 쓴다. 제약이 없으면 제자리다", function()
			local world = newWorld()
			local model = world.addVehicleModel("Mil_Tank_T1", { position = Vector3.new(0, 10, 0) })
			local position = world.integrateVehicle(model, 1)
			near(position, 0, 10, 0)
			local linear = buildConstraints(world)(model.PrimaryPart, "Vector")
			linear.VectorVelocity = Vector3.new(0, 0, 7)
			position = world.integrateVehicle(model, 2)
			near(position, 0, 10, 14)
		end)

		t.test(
			"AngularVelocity.Y 만큼 중심 둘레로 돈다(양수 = 왼쪽): 1초에 90도면 북쪽 → 서쪽, 좌석도 같이 돈다",
			function()
				local world = newWorld()
				local model, seats = world.addVehicleModel("Mil_Tank_T1", { position = Vector3.new(0, 10, 0) })
				local _, angular = buildConstraints(world)(model.PrimaryPart, "Plane")
				angular.AngularVelocity = Vector3.new(0, math.rad(90), 0)
				world.integrateVehicle(model, 1)
				near(model.PrimaryPart.Position, 0, 10, 0) -- 제자리에서 돈다
				near(model.PrimaryPart.CFrame.LookVector, -1, 0, 0)
				near(seats.SeatDriver.Position, -4, 12.5, 0)
			end
		)

		t.test(
			"옮긴 뒤의 중심 둘레로 돈다(이동과 회전이 같이 있어도 차체가 흩어지지 않는다)",
			function()
				local world = newWorld()
				local model, seats = world.addVehicleModel("Mil_Tank_T1", { position = Vector3.new(0, 10, 0) })
				local linear, angular = buildConstraints(world)(model.PrimaryPart, "Plane")
				linear.PlaneVelocity = world.Vector2.new(10, 0)
				angular.AngularVelocity = Vector3.new(0, math.rad(180), 0)
				world.integrateVehicle(model, 1)
				near(model.PrimaryPart.Position, 10, 10, 0)
				near(seats.SeatDriver.Position, 10, 12.5, 4) -- 180도 돌아 앞이 남쪽(+Z)
			end
		)

		t.test(
			"blocked = true 면 옮기지 않고 실제 속도를 0 으로 둔다(벽에 막힘, 회전은 한다)",
			function()
				local world = newWorld()
				local model = world.addVehicleModel("Mil_Tank_T1", { position = Vector3.new(0, 10, 0) })
				local linear, angular = buildConstraints(world)(model.PrimaryPart, "Plane")
				linear.PlaneVelocity = world.Vector2.new(0, -10)
				angular.AngularVelocity = Vector3.new(0, math.rad(90), 0)
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -10))
				local position, velocity = world.integrateVehicle(model, 1, { blocked = true })
				near(position, 0, 10, 0)
				near(velocity, 0, 0, -10) -- 제약이 요구한 속도
				near(model.PrimaryPart.AssemblyLinearVelocity, 0, 0, 0) -- 실제 속도
				near(model.PrimaryPart.CFrame.LookVector, -1, 0, 0)
			end
		)

		t.test(
			"꺼진(Enabled = false) 제약과 다른 차량의 제약은 무시한다. 적분은 쓰기 기록을 남기지 않는다",
			function()
				local world = newWorld()
				local model = world.addVehicleModel("Mil_Tank_T1", { position = Vector3.new(0, 10, 0) })
				local other = world.addVehicleModel("Mil_Tank_T1", { position = Vector3.new(50, 10, 0) })
				local linear = buildConstraints(world)(model.PrimaryPart, "Vector")
				local otherLinear = buildConstraints(world)(other.PrimaryPart, "Vector")
				linear.VectorVelocity = Vector3.new(5, 0, 0)
				otherLinear.VectorVelocity = Vector3.new(0, 0, 9)
				linear.Enabled = false
				local writesBefore = #world.writesOf(linear)
				near(world.integrateVehicle(model, 1), 0, 10, 0)
				linear.Enabled = true
				near(world.integrateVehicle(model, 1), 5, 10, 0)
				near(other.PrimaryPart.Position, 50, 10, 0) -- 다른 차량은 안 움직였다
				t.expect(#world.writesOf(linear)).toBe(writesBefore + 1) -- Enabled = true 한 줄뿐
			end
		)
	end)

	t.describe("Net.invokeServer 가짜 응답", function()
		t.test(
			"Vehicle.GetState 기본 응답은 호출마다 번호가 늘어나는 스냅샷(지상·항공 Ready, 함선 NoPad)이다",
			function()
				local world = newWorld()
				local first = world.net.invokeServer("Vehicle.GetState")
				local second = world.net.invokeServer("Vehicle.GetState")
				t.expect(first.Seq).toBe(1)
				t.expect(second.Seq).toBe(2)
				t.expect(first.Pads).toEqual({ Ground = "Ready", Air = "Ready", Ship = "NoPad" })
				t.expect(first.CooldownEndsAt).toBe(0)
				t.expect(first.CurrentVehicleId).toBeNil()
				t.expect(#world.requestsTo("Vehicle.GetState")).toBe(2)
			end
		)

		t.test(
			"vehicleSnapshot: 옵션으로 Pads·CooldownEndsAt·CurrentVehicleId·Seq 를 정하고 Seq 를 생략하면 지금까지 번호 + 1",
			function()
				local world = newWorld()
				local snapshot = world.vehicleSnapshot({
					Seq = 10,
					Pads = { Ground = "Busy" },
					CooldownEndsAt = 5050,
					CurrentVehicleId = "Mil_Tank_T1",
				})
				t.expect(snapshot.Seq).toBe(10)
				t.expect(snapshot.Pads).toEqual({ Ground = "Busy", Air = "Ready", Ship = "NoPad" })
				t.expect(snapshot.CooldownEndsAt).toBe(5050)
				t.expect(snapshot.CurrentVehicleId).toBe("Mil_Tank_T1")
				t.expect(world.vehicleSnapshot().Seq).toBe(11)
				t.expect(world.vehicleSnapshot({ Seq = 3 }).Seq).toBe(3) -- 낡은 번호도 만들 수 있다
				t.expect(world.vehicleSnapshot().Seq).toBe(12) -- 번호는 줄어들지 않는다
				local nan = world.vehicleSnapshot({ Seq = 0 / 0 }).Seq -- 비정상 번호도 그대로 만든다(낡은 스냅샷·잘못된 응답 시험용)
				t.expect(nan ~= nan).toBe(true)
				t.expect(world.vehicleSnapshot().Seq).toBe(13) -- NaN 은 번호 기록을 오염시키지 않는다
			end
		)

		t.test(
			"setSnapshot: 표는 그대로, 함수는 부를 때마다, false 는 nil 응답, nil 은 자동 스냅샷으로 되돌린다",
			function()
				local world = newWorld()
				local fixed = world.vehicleSnapshot({ Seq = 5 })
				world.setSnapshot(fixed)
				t.expect(world.net.invokeServer("Vehicle.GetState")).toBe(fixed)
				t.expect(world.net.invokeServer("Vehicle.GetState")).toBe(fixed)
				local count = 0
				world.setSnapshot(function()
					count += 1
					return { Seq = 100 + count }
				end)
				t.expect(world.net.invokeServer("Vehicle.GetState").Seq).toBe(101)
				t.expect(world.net.invokeServer("Vehicle.GetState").Seq).toBe(102)
				world.setSnapshot(false)
				t.expect(world.net.invokeServer("Vehicle.GetState")).toBeNil()
				world.setSnapshot(nil)
				t.expect(world.net.invokeServer("Vehicle.GetState")).never.toBeNil()
			end
		)

		t.test(
			"Vehicle.Summon 기본 응답은 (true, Ok), setSummonResult 로 바꾸고 인자는 요청 기록에 남는다",
			function()
				local world = newWorld()
				local ok, code = world.net.invokeServer("Vehicle.Summon", "Mil_Tank_T1")
				t.expect(ok).toBe(true)
				t.expect(code).toBe("Ok")
				world.setSummonResult(false, "Cooldown")
				ok, code = world.net.invokeServer("Vehicle.Summon", "Mil_Tank_T1")
				t.expect(ok).toBe(false)
				t.expect(code).toBe("Cooldown")
				local requests = world.requestsTo("Vehicle.Summon")
				t.expect(#requests).toBe(2)
				t.expect(requests[1].args[1]).toBe("Mil_Tank_T1")
			end
		)

		t.test(
			"world.server 에 직접 넣은 함수가 기본 응답보다 우선하고 지우면 기본으로 돌아간다",
			function()
				local world = newWorld()
				world.server["Vehicle.Summon"] = function()
					return true, "Custom"
				end
				local _, code = world.net.invokeServer("Vehicle.Summon", "x")
				t.expect(code).toBe("Custom")
				world.server["Vehicle.Summon"] = nil
				_, code = world.net.invokeServer("Vehicle.Summon", "x")
				t.expect(code).toBe("Ok")
				t.expect(function()
					world.net.invokeServer("Some.Other")
				end).toThrow("서버 핸들러가 없다") -- 차량 리모트가 아닌 이름은 기존대로 오류
			end
		)

		t.test("리모트 이름은 Names.Remote 와 같다", function()
			local world = newWorld()
			local names = world.loadShared("Names")
			t.expect(names.Remote.VehicleSummon).toBe("Vehicle.Summon")
			t.expect(names.Remote.VehicleGetState).toBe("Vehicle.GetState")
			t.expect(names.Remote.VehicleExit).toBe("Vehicle.Exit")
		end)

		t.test(
			"Vehicle.Exit(클라이언트 → 서버 이벤트)은 5b 기록 도우미 firedServer 로 본다",
			function()
				local world = newWorld()
				world.net.fireServer("Vehicle.Exit")
				t.expect(#world.firedServer("VehicleExit")).toBe(1)
				t.expect(world.firedServer("VehicleExit")[1].args.n).toBe(0)
			end
		)
	end)
end
