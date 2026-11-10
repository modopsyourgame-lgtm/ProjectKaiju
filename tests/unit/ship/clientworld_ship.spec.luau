--!nonstrict
-- 시험 지원 ClientWorld 의 7단계(7a) 확장 스펙: opts.ship(6b·6a·5b·5a 부품 자동 켜기·6c 와 함께 켜기·기본 동작 불변)·가짜 Net.invokeServer("Ship.GetNavMask") 응답(기본 바다 마스크·nil·오류·표·함수)·
-- Workspace Attr MapReady·가짜 ContextActionService(호출 0 확인용)·운전석에 앉은 함선·LinearVelocity(Vector)·AlignOrientation 적분.
-- 함선 클라이언트 시뮬레이션 스펙(client_ship_*)이 이 훅을 믿고 쓰므로 훅이 약속대로(그리고 실제 엔진과 어긋나지 않게) 도는지 확인한다.
-- (계약: docs/stages/stage-7a.md §9.1. 세계와 무관한 부분은 shipworld.spec, 서버는 serviceworld_ship.spec.)
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ClientWorld = require("../../support/ClientWorld")
	local ShipWorld = require("../../support/ShipWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local REMOTE = "Ship.GetNavMask"
	local DESTROYER, BATTLESHIP, CARRIER = "Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Carrier_T1"
	local GRID = ShipWorld.GRID
	local HELPERS = {
		"setNavMaskResponse",
		"navMaskCalls",
		"navMaskPacked",
		"setMapReady",
		"addDrivenShip",
		"integrateShip",
		"shipOpts",
	}

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function newWorld(extra)
		local opts = { ship = true }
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

	-- 응답의 필드를 한 줄로(실패 메시지가 거대한 문자열을 찍지 않게 Data 는 길이로 본다)
	local function shape(packed)
		return {
			Version = packed.Version,
			OriginX = packed.OriginX,
			OriginZ = packed.OriginZ,
			CellSize = packed.CellSize,
			Cols = packed.Cols,
			Rows = packed.Rows,
			DataLength = #packed.Data,
		}
	end

	t.describe("opts.ship 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("7a 도우미가 없고 ContextActionService 는 없는 서비스다", function()
			for _, opts in { {}, { vehicle = true }, { projectile = true }, { aircraft = true } } do
				local world = ClientWorld.new(opts)
				for _, key in HELPERS do
					expect(world[key]).toBeNil()
				end
				if opts.aircraft == nil then
					expect(function()
						world.runSource('return game:GetService("ContextActionService")')
					end).toThrow("ContextActionService")
				end
			end
		end)

		t.test(
			"Ship.GetNavMask 를 부르면 서버 핸들러가 없다는 오류다(켜지 않으면 응답 없음)",
			function()
				local world = ClientWorld.new({ projectile = true })
				expect(function()
					world.net.invokeServer(REMOTE)
				end).toThrow("서버 핸들러가 없다")
			end
		)

		t.test("opts.ship = false 는 켜지 않은 것과 같다", function()
			expect(ClientWorld.new({ ship = false }).addDrivenShip).toBeNil()
		end)
	end)

	t.describe("opts.ship 옵션 해석", function()
		t.test("6b·6a·5b·5a 부품을 같이 켠다", function()
			local world = newWorld()
			expect(world.pressButton).toBeType("function") -- 6b
			expect(world.addVehicleModel).toBeType("function") -- 6a
			expect(world.keyDown).toBeType("function") -- 5b
			expect(world.CollectionService).never.toBeNil() -- 5a
			expect(world.shipOpts).never.toBeNil()
			expect(world.setGround).toBeNil() -- 항공 부품은 따로 켜야 한다
		end)

		t.test("opts.projectile = false·opts.vehicle = false 와는 함께 못 쓴다", function()
			expect(function()
				ClientWorld.new({ ship = true, projectile = false })
			end).toThrow("opts.projectile = false")
			expect(function()
				ClientWorld.new({ ship = true, vehicle = false })
			end).toThrow("opts.vehicle = false")
		end)

		t.test(
			"aircraft 와 함께 켜면 항공·함선 도우미가 모두 있고 ContextActionService 는 하나다",
			function()
				local world = newWorld({ aircraft = true })
				expect(world.integrateAircraft).toBeType("function")
				expect(world.integrateShip).toBeType("function")
				local service = world.actionService
				expect(world.runSource('return game:GetService("ContextActionService")')).toBe(service)
				expect(#world.actionBindCalls).toBe(0)
			end
		)
	end)

	t.describe("Net.invokeServer(Ship.GetNavMask) 가짜 응답", function()
		t.test(
			"기본 응답은 기본 바다 마스크(Packed 형식)이고 호출 횟수·요청 기록이 남는다",
			function()
				local world = newWorld()
				expect(world.navMaskCalls()).toBe(0)
				local packed = world.net.invokeServer(REMOTE, "무시되는 인자")
				expect(shape(packed)).toEqual({
					Version = 1,
					OriginX = GRID.OriginX,
					OriginZ = GRID.OriginZ,
					CellSize = GRID.CellSize,
					Cols = GRID.Cols,
					Rows = GRID.Rows,
					DataLength = 4 * math.ceil(math.ceil(GRID.Cols * GRID.Rows / 8) / 3),
				})
				expect(packed.Data).toBe(world.navMaskPacked().Data)
				expect(world.navMaskCalls()).toBe(1)
				world.net.invokeServer(REMOTE)
				expect(world.navMaskCalls()).toBe(2)
				expect(#world.requestsTo(REMOTE)).toBe(2)
				expect(world.requestsTo(REMOTE)[1].args[1]).toBe("무시되는 인자")
			end
		)

		t.test(
			"navMaskPacked(source): 전부 바다는 1 비트만, 전부 육지는 0 비트만이고 기본은 둘이 섞인다",
			function()
				local world = newWorld()
				local sea = world.navMaskPacked(true).Data
				local land = world.navMaskPacked(false).Data
				expect(string.sub(sea, 1, 8)).toBe("////////")
				expect(string.sub(sea, -4)).toBe("//8=")
				expect(string.sub(land, 1, 8)).toBe("AAAAAAAA")
				expect(string.sub(land, -4)).toBe("AAA=")
				local default = world.navMaskPacked().Data
				expect(default).never.toBe(sea)
				expect(default).never.toBe(land)
				expect(world.navMaskPacked({ minX = 500, maxX = 1400, minZ = -200, maxZ = 1400 }).Data).toBe(default)
			end
		)

		t.test(
			"false = nil 응답, RAISE = 서버 호출 오류, nil = 기본으로 돌아간다(호출은 모두 센다)",
			function()
				local world = newWorld()
				world.setNavMaskResponse(false)
				expect(world.net.invokeServer(REMOTE)).toBeNil()
				world.setNavMaskResponse(ShipWorld.RAISE)
				expect(function()
					world.net.invokeServer(REMOTE)
				end).toThrow("Ship.GetNavMask")
				expect(world.navMaskCalls()).toBe(2)
				world.setNavMaskResponse(nil)
				expect(world.net.invokeServer(REMOTE).Version).toBe(1)
				expect(world.navMaskCalls()).toBe(3)
			end
		)

		t.test(
			"표는 그대로(같은 표) 돌려주고 함수는 부를 때마다 그 반환값이며 함수 안의 오류는 그대로 나간다",
			function()
				local world = newWorld()
				local bad = { Version = 2, Data = 5 } -- 형식 불량 응답도 그대로 전달한다(클라이언트 검사 시험용)
				world.setNavMaskResponse(bad)
				expect(world.net.invokeServer(REMOTE)).toBe(bad)
				local count = 0
				world.setNavMaskResponse(function()
					count += 1
					if count == 2 then
						error("두 번째는 실패")
					end
					return { Attempt = count }
				end)
				expect(world.net.invokeServer(REMOTE).Attempt).toBe(1)
				expect(function()
					world.net.invokeServer(REMOTE)
				end).toThrow("두 번째는 실패")
				expect(world.net.invokeServer(REMOTE).Attempt).toBe(3)
			end
		)

		t.test(
			"world.server 에 직접 넣은 함수가 우선하고, 다른 이름의 기본 응답(6a·6b)은 그대로 산다",
			function()
				local world = newWorld()
				world.server[REMOTE] = function()
					return "직접"
				end
				expect(world.net.invokeServer(REMOTE)).toBe("직접")
				expect(world.navMaskCalls()).toBe(0) -- 기본 응답을 거치지 않았다
				expect({ world.net.invokeServer("Vehicle.Summon") }).toEqual({ true, "Ok" }) -- 6a
				expect(world.net.invokeServer("Vehicle.GetState").Seq).toBeType("number")
				expect(world.net.invokeServer("Vehicle.WeaponGetState")).never.toBeNil() -- 6b
			end
		)
	end)

	t.describe("Workspace Attr MapReady(setMapReady)", function()
		t.test("값이 읽히고 변경 신호가 오고 끌 수도 있다", function()
			local world = newWorld()
			world.boot()
			local Names = world.loadShared("Names")
			expect(world.workspace:GetAttribute(Names.Attr.MapReady)).toBeNil()
			local seen = {}
			world.workspace:GetAttributeChangedSignal(Names.Attr.MapReady):Connect(function()
				table.insert(seen, world.workspace:GetAttribute(Names.Attr.MapReady))
			end)
			world.setMapReady(true)
			expect(world.workspace:GetAttribute("MapReady")).toBe(true)
			world.setMapReady(false)
			expect(seen).toEqual({ true, false })
		end)
	end)

	t.describe("가짜 ContextActionService(함선 조종이 키를 안 먹는지 확인하는 용도)", function()
		t.test(
			"스크립트가 얻은 서비스는 world.actionService 이고 처음엔 호출 기록이 비어 있다",
			function()
				local world = newWorld()
				expect(world.runSource('return game:GetService("ContextActionService")')).toBe(world.actionService)
				expect(#world.actionBindCalls).toBe(0)
				expect(#world.actionUnbindCalls).toBe(0)
				expect(#world.actionBindings()).toBe(0)
			end
		)

		t.test("바인딩하면 기록되고 pressSunk 가 먹힌 키를 알려 준다, 닫힌 Enum 이다", function()
			local world = newWorld()
			world.runSource([[
				game:GetService("ContextActionService"):BindActionAtPriority("X", function()
					return Enum.ContextActionResult.Sink
				end, false, 3000, Enum.KeyCode.Space)
			]])
			expect(#world.actionBindCalls).toBe(1)
			expect(world.pressSunk("Space")).toBe(true)
			expect(world.pressSunk("One")).toBe(false)
			expect(function()
				world.runSource("return Enum.ContextActionResult.Sunk")
			end).toThrow("Sunk")
		end)
	end)

	t.describe("운전석에 앉은 함선(addDrivenShip)", function()
		t.test(
			"기본은 구축함이고 내 캐릭터가 운전석에 앉으며 SEA_STAND 의 수면 중심 높이에 동쪽을 본다",
			function()
				local world = newWorld()
				world.boot()
				local model, seats = world.addDrivenShip()
				local config = world.config
				expect(model:GetAttribute("VehicleId")).toBe(DESTROYER)
				expect(world.localHumanoid().SeatPart).toBe(seats.SeatDriver)
				expect(seats.SeatDriver:GetAttribute("VehicleSeatRole")).toBe("Driver")
				expect(world.CollectionService:HasTag(model, "Vehicle")).toBe(true)
				local waterY = config.Map.GroundY - config.Map.WaterDrop
				near(
					model.PrimaryPart.Position,
					ShipWorld.SEA_STAND.x,
					waterY - config.Ship.Stats[DESTROYER].Draft + model.PrimaryPart.Size.Y / 2,
					ShipWorld.SEA_STAND.z
				)
				near(model.PrimaryPart.CFrame.LookVector, 1, 0, 0) -- Yaw 270: 앞이 +X
				expect(model:FindFirstChild("Turret")).never.toBeNil() -- 6b 포탑 파트가 있는 선체 명세
			end
		)

		t.test("전함·항모의 기본 높이는 각자의 흘수와 반높이를 따른다", function()
			for _, id in { BATTLESHIP, CARRIER } do
				local world = newWorld()
				world.boot()
				local model = world.addDrivenShip(id)
				local config = world.config
				local expected = config.Map.GroundY
					- config.Map.WaterDrop
					- config.Ship.Stats[id].Draft
					+ model.PrimaryPart.Size.Y / 2
				expect(model:GetAttribute("VehicleId")).toBe(id)
				expect(model.PrimaryPart.Position.Y).toBeNear(expected, 1e-9)
			end
		end)

		t.test("위치·방향·승객석·진영을 정할 수 있다", function()
			local world = newWorld()
			world.boot()
			local model, seats =
				world.addDrivenShip(BATTLESHIP, { position = Vector3.new(600, 15, 200), yaw = 90, seat = "SeatP1" })
			expect(world.localHumanoid().SeatPart).toBe(seats.SeatP1)
			expect(seats.SeatP1:GetAttribute("VehicleSeatRole")).toBe("Passenger")
			near(model.PrimaryPart.Position, 600, 15, 200)
			near(model.PrimaryPart.CFrame.LookVector, -1, 0, 0)
		end)

		t.test("함선이 아닌 ID 는 높이를 못 구해 오류다", function()
			local world = newWorld()
			world.boot()
			expect(function()
				world.addDrivenShip("Mil_Tank_T1")
			end).toThrow("함선이 아니다")
		end)
	end)

	t.describe("제약 적분(integrateShip)", function()
		local function shipWorld()
			local world = newWorld()
			world.boot()
			local model = world.addDrivenShip(DESTROYER, { position = Vector3.new(900, 17, 300) })
			return world, model
		end

		t.test("LinearVelocity(Vector)의 속도대로 옮기고 실제 속도를 그 값으로 둔다", function()
			local world, model = shipWorld()
			addConstraints(world, model, Vector3.new(40, 1, 0), CFrame.identity)
			local position, velocity = world.integrateShip(model, 0.5)
			near(position, 920, 17.5, 300)
			near(velocity, 40, 1, 0)
			near(model.PrimaryPart.Position, 920, 17.5, 300)
			near(model.PrimaryPart.AssemblyLinearVelocity, 40, 1, 0)
			world.integrateShip(model, 0.5)
			near(model.PrimaryPart.Position, 940, 18, 300)
		end)

		t.test(
			"AlignOrientation 의 CFrame 방향으로 한 번에 돌고 포탑 같은 다른 파트도 강체로 따라온다",
			function()
				local world, model = shipWorld()
				addConstraints(world, model, Vector3.zero, CFrame.Angles(0, math.rad(90), 0))
				local turret = model:FindFirstChild("Turret")
				local offset = model.PrimaryPart.CFrame:PointToObjectSpace(turret.Position)
				local _, _, orientation = world.integrateShip(model, 0.1)
				expect(orientation).never.toBeNil()
				near(model.PrimaryPart.CFrame.LookVector, -1, 0, 0) -- Yaw 90: 앞(-Z)이 -X 를 향한다
				near(model.PrimaryPart.Position, 900, 17, 300) -- 속도 0 이라 위치는 그대로
				local after = model.PrimaryPart.CFrame:PointToObjectSpace(turret.Position)
				near(after, offset.X, offset.Y, offset.Z) -- 차체 기준 상대 위치 불변
			end
		)

		t.test("제약이 없으면 안 움직이고 속도는 0 이다", function()
			local world, model = shipWorld()
			model.PrimaryPart.AssemblyLinearVelocity = Vector3.new(30, 0, 0)
			local position, velocity, orientation = world.integrateShip(model, 1)
			near(position, 900, 17, 300)
			near(velocity, 0, 0, 0)
			expect(orientation).toBeNil()
			near(model.PrimaryPart.AssemblyLinearVelocity, 0, 0, 0)
		end)

		t.test("꺼진 제약·다른 파트에 달린 제약·Plane 모드 LinearVelocity 는 무시한다", function()
			local world, model = shipWorld()
			local linear, align = addConstraints(world, model, Vector3.new(40, 0, 0), CFrame.Angles(0, math.rad(90), 0))
			linear.Enabled = false
			align.Enabled = false
			local _, velocity, orientation = world.integrateShip(model, 1)
			near(velocity, 0, 0, 0)
			expect(orientation).toBeNil()
			linear.Enabled = true
			linear.VelocityConstraintMode = world.Enum.VelocityConstraintMode.Plane
			_, velocity = world.integrateShip(model, 1)
			near(velocity, 0, 0, 0)
			linear.VelocityConstraintMode = world.Enum.VelocityConstraintMode.Vector
			linear.Attachment0 = world.newInstance("Attachment") -- 부모가 차체가 아니다
			_, velocity = world.integrateShip(model, 1)
			near(velocity, 0, 0, 0)
		end)

		t.test("적분은 제약의 쓰기 기록을 건드리지 않고 파괴된 제약은 무시한다", function()
			local world, model = shipWorld()
			local linear = addConstraints(world, model, Vector3.new(40, 0, 0), CFrame.identity)
			local writes = #world.writesOf(linear, "VectorVelocity")
			expect(writes).toBe(1)
			world.integrateShip(model, 0.5)
			expect(#world.writesOf(linear, "VectorVelocity")).toBe(writes)
			linear:Destroy()
			local _, velocity = world.integrateShip(model, 0.5)
			near(velocity, 0, 0, 0)
		end)
	end)

	t.describe("컨트롤러 사이 controllers", function()
		t.test("ctx.Controllers 가 world.controllers 이고 서로 이름으로 부를 수 있다", function()
			local world = newWorld({ controllers = { "VehicleDriveController" } })
			world.boot()
			expect(world.ctx.Controllers).toBe(world.controllers)
			expect(world.ctx.Controllers.VehicleDriveController).never.toBeNil()
		end)
	end)
end
