--!nonstrict
-- 시험 지원 ClientWorld 의 6단계(6c) 확장 스펙: opts.aircraft(6b·6a·5b·5a 부품 자동 켜기·기본 동작 불변)·가짜 ContextActionService(game:GetService·바인딩·Sink 판정·닫힌 Enum)·
-- UserInputService:IsKeyDown·지면 Raycast 주입·운전석에 앉은 항공기·LinearVelocity(Vector)·AlignOrientation 적분·컨트롤러 사이 controllers.
-- 항공 클라이언트 시뮬레이션 스펙(client_aircraft_*)이 이 훅을 믿고 쓰므로 훅이 약속대로(그리고 실제 엔진과 어긋나지 않게) 도는지 확인한다.
-- (계약: docs/stages/stage-6c.md §9.1. 세계와 무관한 부분은 aircraftworld.spec, 서버는 serviceworld_aircraft.spec.)
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ClientWorld = require("../../support/ClientWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local FIGHTER = "Mil_Fighter_T1"
	local HELI = "Mil_Heli_T1"

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function newWorld(extra)
		local opts = { aircraft = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		return ClientWorld.new(opts)
	end

	-- 컨트롤러가 하는 대로 차체에 제약을 만든다(Attachment0 = 차체의 로컬 Attachment, Vector 모드, 월드 기준)
	local function addConstraints(world, model, velocity, orientation)
		local root = model.PrimaryPart
		local attachment = world.newInstance("Attachment")
		attachment.Parent = root
		local linear = world.newInstance("LinearVelocity")
		linear.Attachment0 = attachment
		linear.RelativeTo = world.Enum.ActuatorRelativeTo.World
		linear.VelocityConstraintMode = world.Enum.VelocityConstraintMode.Vector
		linear.ForceLimitMode = world.Enum.ForceLimitMode.Magnitude
		linear.VectorVelocity = velocity
		linear.Parent = root
		local align = world.newInstance("AlignOrientation")
		align.Attachment0 = attachment
		align.Mode = world.Enum.OrientationAlignmentMode.OneAttachment
		align.CFrame = orientation
		align.Parent = root
		return linear, align
	end

	t.describe("opts.aircraft 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("6c 도우미가 없고 ContextActionService 는 없는 서비스다", function()
			for _, opts in { {}, { vehicle = true }, { projectile = true } } do
				local world = ClientWorld.new(opts)
				for _, key in
					{
						"setGround",
						"addDrivenAircraft",
						"integrateAircraft",
						"pressSunk",
						"actionBindings",
						"actionBinding",
						"actionService",
						"aircraftOpts",
					}
				do
					expect(world[key]).toBeNil()
				end
				expect(function()
					world.runSource('return game:GetService("ContextActionService")')
				end).toThrow("ContextActionService")
				-- 열린 가짜 Enum 그대로: 항목 이름은 무엇이든 문자열 값이다
				expect(world.runSource("return Enum.ContextActionResult.Anything")).toBe("ContextActionResult.Anything")
			end
		end)

		t.test("6a 의 전차 운전석 탑승 도우미는 켜도 그대로 쓸 수 있다", function()
			local world = newWorld()
			world.boot()
			local tank, seats = world.addDrivenVehicle("Mil_Tank_T1", { position = Vector3.new(0, 3, 0) })
			expect(world.localHumanoid().SeatPart).toBe(seats.SeatDriver)
			expect(tank:GetAttribute("VehicleId")).toBe("Mil_Tank_T1")
		end)
	end)

	t.describe("opts.aircraft 옵션 해석", function()
		t.test("6b·6a·5b·5a 부품을 같이 켠다", function()
			local world = newWorld()
			expect(world.pressButton).toBeType("function") -- 6b
			expect(world.addVehicleModel).toBeType("function") -- 6a
			expect(world.keyDown).toBeType("function") -- 5b
			expect(world.CollectionService).never.toBeNil() -- 5a
			expect(world.aircraftOpts).never.toBeNil()
		end)

		t.test("opts.projectile = false·opts.vehicle = false 와는 함께 못 쓴다", function()
			expect(function()
				ClientWorld.new({ aircraft = true, projectile = false })
			end).toThrow("opts.projectile = false")
			expect(function()
				ClientWorld.new({ aircraft = true, vehicle = false })
			end).toThrow("opts.vehicle = false")
		end)
	end)

	t.describe("가짜 ContextActionService(스크립트가 game:GetService 로 얻는다)", function()
		local BIND_SOURCE = [[
			local cas = game:GetService("ContextActionService")
			cas:BindActionAtPriority("AircraftKeySink", function()
				return Enum.ContextActionResult.Sink
			end, false, 3000, Enum.KeyCode.Space, Enum.KeyCode.LeftControl)
			return cas
		]]

		t.test(
			"스크립트가 얻은 서비스는 world.actionService 이고 바인딩이 world.actionBindings 에 보인다",
			function()
				local world = newWorld()
				local cas = world.runSource(BIND_SOURCE)
				expect(cas).toBe(world.actionService)
				local bindings = world.actionBindings()
				expect(#bindings).toBe(1)
				expect(bindings[1].Name).toBe("AircraftKeySink")
				expect(bindings[1].Priority).toBe(3000)
				expect(bindings[1].CreateTouchButton).toBe(false)
				expect(bindings[1].Keys).toEqual({ "KeyCode.Space", "KeyCode.LeftControl" })
				expect(world.actionBinding("AircraftKeySink")).toBe(bindings[1])
				expect(#world.actionBindCalls).toBe(1)
			end
		)

		t.test("pressSunk: 바인딩한 키만 먹히고 UnbindAction 뒤에는 안 먹힌다", function()
			local world = newWorld()
			world.runSource(BIND_SOURCE)
			local sunk, info = world.pressSunk("Space")
			expect(sunk).toBe(true)
			expect(info.Returned).toBe("ContextActionResult.Sink")
			expect(world.pressSunk("LeftControl")).toBe(true)
			expect(world.pressSunk("W")).toBe(false)
			world.actionService:UnbindAction("AircraftKeySink")
			expect(world.pressSunk("Space")).toBe(false)
			expect(world.actionUnbindCalls[1]).toEqual({ Name = "AircraftKeySink", Found = true })
		end)

		t.test("Enum.ContextActionResult·ContextActionPriority 는 닫힌 목록이다(오타는 오류)", function()
			local world = newWorld()
			expect(world.runSource("return Enum.ContextActionResult.Pass")).toBe("ContextActionResult.Pass")
			expect(world.runSource("return Enum.ContextActionPriority.High")).toBe("ContextActionPriority.High")
			expect(function()
				world.runSource("return Enum.ContextActionResult.Sunk")
			end).toThrow("Sunk")
			expect(function()
				world.runSource("return Enum.ContextActionPriority.Highest")
			end).toThrow("Highest")
		end)
	end)

	t.describe("UserInputService:IsKeyDown", function()
		t.test("world.keyDown/keyUp 이 스크립트가 보는 IsKeyDown 에 반영된다", function()
			local world = newWorld()
			local source = 'return game:GetService("UserInputService"):IsKeyDown(Enum.KeyCode.Space)'
			expect(world.runSource(source)).toBe(false)
			world.keyDown("Space")
			expect(world.runSource(source)).toBe(true)
			world.keyUp("Space")
			expect(world.runSource(source)).toBe(false)
		end)
	end)

	t.describe("지면 Raycast 주입(setGround)", function()
		local function cast(world, origin, direction)
			return world.workspace:Raycast(origin, direction, world.RaycastParams.new())
		end

		t.test(
			"아래로 쏜 선분이 지면 윗면에 닿으면 위치·거리·법선과 Part 를 돌려준다",
			function()
				local world = newWorld()
				world.setGround(20)
				local result = cast(world, Vector3.new(3, 100, 4), Vector3.new(0, -200, 0))
				near(result.Position, 3, 20, 4)
				expect(result.Distance).toBeNear(80, 1e-9)
				expect(result.Normal.Y).toBe(1)
				expect(result.Instance.Name).toBe("AircraftGround")
				expect(result.Instance.Parent).toBe(world.workspace)
				expect(result.Instance.Position.Y).toBeNear(18, 1e-9) -- 윗면이 y = 20
			end
		)

		t.test(
			"선분이 모자라거나 위로 향하거나 지면 아래에서 시작하면 안 닿는다",
			function()
				local world = newWorld()
				world.setGround(20)
				expect(cast(world, Vector3.new(0, 100, 0), Vector3.new(0, -79, 0))).toBeNil()
				expect(cast(world, Vector3.new(0, 100, 0), Vector3.new(0, 50, 0))).toBeNil()
				expect(cast(world, Vector3.new(0, 10, 0), Vector3.new(0, -50, 0))).toBeNil()
			end
		)

		t.test(
			"높이를 바꾸면 그 높이를 따르고 nil 이면 끈다. 켜기 전에는 아무것도 안 닿는다",
			function()
				local world = newWorld()
				expect(cast(world, Vector3.new(0, 100, 0), Vector3.new(0, -200, 0))).toBeNil()
				world.setGround(60)
				near(cast(world, Vector3.new(0, 100, 0), Vector3.new(0, -200, 0)).Position, 0, 60, 0)
				world.setGround(10)
				near(cast(world, Vector3.new(0, 100, 0), Vector3.new(0, -200, 0)).Position, 0, 10, 0)
				world.setGround(nil)
				expect(cast(world, Vector3.new(0, 100, 0), Vector3.new(0, -200, 0))).toBeNil()
				expect(function()
					world.setGround(0 / 0)
				end).toThrow("윗면 y")
			end
		)

		t.test(
			"호출은 world.raycastCalls 에 남고, 지면이 안 닿으면 박스 표적(world.addPart)으로 계속한다",
			function()
				local world = newWorld()
				world.setGround(20)
				local roof = world.addPart(Vector3.new(0, 150, 0), Vector3.new(20, 2, 20), "Roof")
				local result = cast(world, Vector3.new(0, 200, 0), Vector3.new(0, -60, 0)) -- 지면(180 아래)엔 못 닿고 지붕(윗면 151)에는 닿는다
				expect(result.Instance).toBe(roof)
				expect(#world.raycastCalls).toBe(1)
				near(world.raycastCalls[1].Direction, 0, -60, 0)
			end
		)

		t.test(
			"world.setRaycastHandler 로 직접 정한 핸들러가 지면보다 먼저고, nil 이면 지면으로 계속한다",
			function()
				local world = newWorld()
				world.setGround(20)
				local mode = "wall"
				world.setRaycastHandler(function()
					if mode == "wall" then
						return false -- 아무것도 안 맞음
					end
					return nil
				end)
				expect(cast(world, Vector3.new(0, 100, 0), Vector3.new(0, -200, 0))).toBeNil() -- false = 맞는 것 없음
				mode = "pass"
				near(cast(world, Vector3.new(0, 100, 0), Vector3.new(0, -200, 0)).Position, 0, 20, 0)
			end
		)
	end)

	t.describe("운전석에 앉은 항공기(addDrivenAircraft)", function()
		t.test(
			"기본은 전투기이고 내 캐릭터가 운전석에 앉으며 기본 높이는 지면 + 100 이다",
			function()
				local world = newWorld()
				world.boot()
				local model, seats = world.addDrivenAircraft()
				expect(model:GetAttribute("VehicleId")).toBe(FIGHTER)
				expect(world.localHumanoid().SeatPart).toBe(seats.SeatDriver)
				expect(seats.SeatDriver:GetAttribute("VehicleSeatRole")).toBe("Driver")
				expect(world.CollectionService:HasTag(model, "Vehicle")).toBe(true)
				near(model.PrimaryPart.Position, 0, 120, 0)
				expect(model:FindFirstChild("Wing")).never.toBeNil()
			end
		)

		t.test("헬기·위치·방향·승객석을 정할 수 있다", function()
			local world = newWorld()
			world.boot()
			local model, seats =
				world.addDrivenAircraft(HELI, { position = Vector3.new(5, 90, 6), yaw = 90, seat = "SeatP1" })
			expect(model:GetAttribute("VehicleId")).toBe(HELI)
			expect(world.localHumanoid().SeatPart).toBe(seats.SeatP1)
			expect(seats.SeatP1:GetAttribute("VehicleSeatRole")).toBe("Passenger")
			near(model.PrimaryPart.Position, 5, 90, 6)
			near(model.PrimaryPart.CFrame.LookVector, -1, 0, 0)
		end)
	end)

	t.describe("제약 적분(integrateAircraft)", function()
		local function flightWorld(position)
			local world = newWorld()
			world.boot()
			local model, seats = world.addDrivenAircraft(FIGHTER, { position = position or Vector3.new(0, 120, 0) })
			return world, model, seats
		end

		t.test("LinearVelocity(Vector)의 속도대로 옮기고 실제 속도를 그 값으로 둔다", function()
			local world, model = flightWorld()
			addConstraints(world, model, Vector3.new(0, 10, -100), CFrame.identity)
			local position, velocity = world.integrateAircraft(model, 0.5)
			near(position, 0, 125, -50)
			near(velocity, 0, 10, -100)
			near(model.PrimaryPart.Position, 0, 125, -50)
			near(model.PrimaryPart.AssemblyLinearVelocity, 0, 10, -100)
			world.integrateAircraft(model, 0.5)
			near(model.PrimaryPart.Position, 0, 130, -100)
		end)

		t.test(
			"AlignOrientation 의 CFrame 방향으로 한 번에 돌고 날개 같은 다른 파트도 강체로 따라온다",
			function()
				local world, model = flightWorld()
				addConstraints(world, model, Vector3.zero, CFrame.Angles(0, math.rad(90), 0))
				local wing = model:FindFirstChild("Wing")
				local offset = model.PrimaryPart.CFrame:PointToObjectSpace(wing.Position)
				local _, _, orientation = world.integrateAircraft(model, 0.1)
				expect(orientation).never.toBeNil()
				near(model.PrimaryPart.CFrame.LookVector, -1, 0, 0) -- Yaw 90: 앞(-Z)이 -X 를 향한다
				near(model.PrimaryPart.Position, 0, 120, 0) -- 속도 0 이라 위치는 그대로
				local after = model.PrimaryPart.CFrame:PointToObjectSpace(wing.Position)
				near(after, offset.X, offset.Y, offset.Z) -- 차체 기준 상대 위치 불변
			end
		)

		t.test("피치(기수 올림)와 롤도 목표 자세대로 둔다", function()
			local world, model = flightWorld()
			addConstraints(world, model, Vector3.zero, CFrame.Angles(math.rad(30), 0, 0))
			world.integrateAircraft(model, 0.1)
			expect(model.PrimaryPart.CFrame.LookVector.Y).toBeNear(math.sin(math.rad(30)), 1e-6)
		end)

		t.test("제약이 없으면 안 움직이고 속도는 0 이다", function()
			local world, model = flightWorld()
			model.PrimaryPart.AssemblyLinearVelocity = Vector3.new(0, 0, -50)
			local position, velocity, orientation = world.integrateAircraft(model, 1)
			near(position, 0, 120, 0)
			near(velocity, 0, 0, 0)
			expect(orientation).toBeNil()
			near(model.PrimaryPart.AssemblyLinearVelocity, 0, 0, 0)
		end)

		t.test("꺼진 제약·다른 파트에 달린 제약·Plane 모드 LinearVelocity 는 무시한다", function()
			local world, model = flightWorld()
			local linear, align =
				addConstraints(world, model, Vector3.new(0, 0, -100), CFrame.Angles(0, math.rad(90), 0))
			linear.Enabled = false
			align.Enabled = false
			local _, velocity, orientation = world.integrateAircraft(model, 1)
			near(velocity, 0, 0, 0)
			expect(orientation).toBeNil()
			linear.Enabled = true
			linear.VelocityConstraintMode = world.Enum.VelocityConstraintMode.Plane
			_, velocity = world.integrateAircraft(model, 1)
			near(velocity, 0, 0, 0)
			linear.VelocityConstraintMode = world.Enum.VelocityConstraintMode.Vector
			linear.Attachment0 = world.newInstance("Attachment") -- 부모가 차체가 아니다
			_, velocity = world.integrateAircraft(model, 1)
			near(velocity, 0, 0, 0)
		end)

		t.test("적분은 제약의 쓰기 기록을 건드리지 않고 파괴된 제약은 무시한다", function()
			local world, model = flightWorld()
			local linear = addConstraints(world, model, Vector3.new(0, 0, -100), CFrame.identity)
			local writes = #world.writesOf(linear, "VectorVelocity")
			expect(writes).toBe(1)
			world.integrateAircraft(model, 0.5)
			expect(#world.writesOf(linear, "VectorVelocity")).toBe(writes)
			linear:Destroy()
			local _, velocity = world.integrateAircraft(model, 0.5)
			near(velocity, 0, 0, 0)
		end)

		t.test("닫힌 Enum: 제약 열거형의 오타는 오류다(5b 부품 그대로)", function()
			local world = newWorld()
			expect(function()
				return world.Enum.VelocityConstraintMode.Vectr
			end).toThrow("Vectr")
		end)
	end)

	t.describe("컨트롤러 사이 controllers(⑨)", function()
		t.test("ctx.Controllers 가 world.controllers 이고 서로 이름으로 부를 수 있다", function()
			local world = newWorld({ controllers = { "VehicleDriveController" } })
			world.boot()
			expect(world.ctx.Controllers).toBe(world.controllers)
			expect(world.ctx.Controllers.VehicleDriveController).never.toBeNil()
		end)
	end)
end
