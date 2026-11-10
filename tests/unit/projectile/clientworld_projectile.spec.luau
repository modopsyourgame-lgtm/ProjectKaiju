--!nonstrict
-- 시험 지원 ClientWorld 의 6단계(6b) 확장 스펙: opts.projectile(6a 부품 자동 켜기·기본 동작 불변)·GuiObject 입력 이벤트와 버튼 도우미·Motor6D·WeldConstraint 가짜(Part1 계산)·
-- 카메라 조준·바닥·운전석 탑승·차량 CFrame·무기 상태 가짜 응답·투사체 수신 도우미·시계.
-- 클라이언트 투사체·차량 무기 시뮬레이션 스펙이 이 훅을 믿고 쓰므로 훅이 약속대로(그리고 실제 엔진과 어긋나지 않게) 도는지 확인한다.
-- (계약: docs/stages/stage-6b.md §9.1. 세계와 무관한 부분은 projectileworld.spec, 서버는 serviceworld_projectile.spec.)
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local ClientWorld = require("../../support/ClientWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	local function newWorld(extra)
		local opts = { projectile = true }
		for key, value in extra or {} do
			opts[key] = value
		end
		return ClientWorld.new(opts)
	end

	t.describe("opts.projectile 를 켜지 않으면 아무것도 바뀌지 않는다", function()
		t.test("6b 도우미·GUI 입력 이벤트·Motor6D 기본값이 없다", function()
			for _, opts in { {}, { vehicle = true } } do
				local world = ClientWorld.new(opts)
				for _, key in
					{
						"pressButton",
						"tapButton",
						"aimCameraAt",
						"addGround",
						"addDrivenVehicle",
						"setVehicleCFrame",
						"weaponSnapshot",
						"sendProjectileSpawned",
						"solveMotors",
						"stepFrames",
					}
				do
					expect(world[key]).toBeNil()
				end
				local button = world.newInstance("TextButton")
				expect(button.InputBegan).toBeNil()
				expect(world.newInstance("Motor6D").Transform).toBeNil()
			end
		end)

		t.test("6a 의 Vehicle.GetState 기본 응답은 그대로다(켜도 마찬가지)", function()
			for _, world in { ClientWorld.new({ vehicle = true }), newWorld() } do
				local snapshot = world.net.invokeServer("Vehicle.GetState")
				expect(snapshot.Seq).toBe(1)
				expect(snapshot.Pads.Ground).toBe("Ready")
			end
		end)
	end)

	t.describe("opts.projectile 옵션 해석", function()
		t.test("6a 차량(→ 5b·5a·4단계) 부품을 같이 켠다", function()
			local world = newWorld()
			expect(world.addVehicleModel).toBeType("function")
			expect(world.addLocalHuman).toBeType("function")
			expect(world.CollectionService).never.toBeNil()
			expect(world.pressButton).toBeType("function")
		end)

		t.test("opts.vehicle = false 와는 함께 못 쓴다", function()
			expect(function()
				ClientWorld.new({ projectile = true, vehicle = false })
			end).toThrow("opts.vehicle = false")
		end)
	end)

	t.describe("Motor6D·WeldConstraint 가짜", function()
		t.test(
			"기본값(Motor6D: C0·C1·Transform 항등·Enabled, WeldConstraint: Enabled)과 만든 목록·쓰기 기록",
			function()
				local world = newWorld()
				local motor = world.newInstance("Motor6D")
				local weld = world.newInstance("WeldConstraint")
				expect(motor.Enabled).toBe(true)
				near(motor.C0.Position, 0, 0, 0)
				near(motor.Transform.LookVector, 0, 0, -1)
				expect(weld.Enabled).toBe(true)
				expect(world.liveCount("Motor6D")).toBe(1)
				expect(world.createdInstances("WeldConstraint")[1]).toBe(weld)
				motor.Transform = CFrame.Angles(0, 1, 0)
				expect(#world.writesOf(motor, "Transform")).toBe(1)
				world.silently(function()
					motor.Transform = CFrame.identity
				end)
				expect(#world.writesOf(motor, "Transform")).toBe(1) -- silently 안의 쓰기는 기록하지 않는다
				motor:Destroy()
				expect(world.liveCount("Motor6D")).toBe(0)
				expect(world.peakLive("Motor6D")).toBe(1)
				expect(#world.liveInstances("Motor6D")).toBe(0)
				expect(world.liveCount("Part")).toBe(0) -- 다른 종류는 기존 기록 그대로
			end
		)

		t.test(
			"Part1 = Part0 × C0 × Transform × C1⁻¹: 방위 양수(오른쪽)·고각 양수(위)로 포탑이 돈다",
			function()
				local world = newWorld()
				local body, turret = world.newInstance("Part"), world.newInstance("Part")
				body.CFrame = CFrame.new(10, 0, 0)
				turret.CFrame = CFrame.new(0, 100, 0) -- 엉뚱한 자리에서 시작
				local motor = world.newInstance("Motor6D")
				motor.C0 = CFrame.new(0, 2.5, -0.5)
				motor.Part0, motor.Part1 = body, turret
				near(turret.CFrame.Position, 10, 2.5, -0.5) -- Part0·Part1 이 갖춰지는 순간 자리를 잡는다
				near(turret.CFrame.LookVector, 0, 0, -1)
				local yaw = math.rad(90)
				motor.Transform = CFrame.Angles(0, -yaw, 0)
				near(turret.CFrame.LookVector, 1, 0, 0) -- 방위 양수 = 오른쪽
				motor.Transform = CFrame.Angles(math.rad(30), 0, 0)
				expect(turret.CFrame.LookVector.Y).toBeNear(math.sin(math.rad(30)), 1e-9) -- 고각 양수 = 위
				near(world.motorFrame(motor).Position, 10, 2.5, -0.5)
			end
		)

		t.test(
			"Enabled = false 이거나 Part 가 하나뿐이면 옮기지 않고, solveMotors 는 Part0 이 움직인 뒤 다시 푼다",
			function()
				local world = newWorld()
				local body, turret = world.newInstance("Part"), world.newInstance("Part")
				turret.CFrame = CFrame.new(0, 100, 0)
				local motor = world.newInstance("Motor6D")
				motor.Part0 = body
				near(turret.CFrame.Position, 0, 100, 0) -- Part1 이 없다
				motor.Part1 = turret
				near(turret.CFrame.Position, 0, 0, 0)
				motor.Enabled = false
				body.CFrame = CFrame.new(5, 0, 0)
				motor.Transform = CFrame.Angles(0, 1, 0)
				near(turret.CFrame.Position, 0, 0, 0) -- Enabled = false 라서 그대로
				motor.Enabled = true
				world.solveMotors()
				near(turret.CFrame.Position, 5, 0, 0)
				body.CFrame = CFrame.new(9, 0, 0)
				near(turret.CFrame.Position, 5, 0, 0) -- 엔진과 달리 Part0 이동은 자동으로 따라가지 않는다
				world.solveMotors()
				near(turret.CFrame.Position, 9, 0, 0)
			end
		)
	end)

	t.describe("GuiObject 입력 이벤트·버튼 도우미", function()
		local function record(signal)
			local list = {}
			signal:Connect(function(...)
				table.insert(list, table.pack(...))
			end)
			return list
		end

		t.test(
			"pressButton: 터치 Begin 입력 객체로 버튼 InputBegan·MouseButton1Down·UserInputService.InputBegan(gameProcessed)을 쏜다",
			function()
				local world = newWorld()
				local button = world.newInstance("TextButton")
				local began, down, uisBegan =
					record(button.InputBegan), record(button.MouseButton1Down), record(world.uis.InputBegan)
				local input = world.pressButton(button, { position = { 30, 40 } })
				expect(input.UserInputType).toBe("UserInputType.Touch")
				expect(input.UserInputState).toBe("UserInputState.Begin")
				near(input.Position, 30, 40, 0)
				expect(#began).toBe(1)
				expect(began[1][1]).toBe(input)
				expect(down[1][1]).toBe(30)
				expect(down[1][2]).toBe(40)
				expect(uisBegan[1][1]).toBe(input)
				expect(uisBegan[1][2]).toBe(true)
			end
		)

		t.test(
			"releaseButton: 같은 입력 객체를 End 로 바꿔 InputEnded·MouseButton1Up·UserInputService.InputEnded 를 쏜다",
			function()
				local world = newWorld()
				local button = world.newInstance("TextButton")
				local ended, up, uisEnded =
					record(button.InputEnded), record(button.MouseButton1Up), record(world.uis.InputEnded)
				local input = world.pressButton(button)
				world.releaseButton(button, input)
				expect(input.UserInputState).toBe("UserInputState.End")
				expect(ended[1][1]).toBe(input)
				expect(#up).toBe(1)
				expect(uisEnded[1][1]).toBe(input)
				expect(uisEnded[1][2]).toBe(true)
			end
		)

		t.test("tapButton: 누르고 떼고 Activated 한 번", function()
			local world = newWorld()
			local button = world.newInstance("TextButton")
			local activated, began = record(button.Activated), record(button.InputBegan)
			world.tapButton(button)
			expect(#activated).toBe(1)
			expect(#began).toBe(1)
		end)

		t.test("버튼 위치를 모르면 (0, 0), AbsolutePosition·AbsoluteSize 가 있으면 가운데", function()
			local world = newWorld()
			local button = world.newInstance("TextButton")
			near(world.pressButton(button).Position, 0, 0, 0)
			button.AbsolutePosition = world.Vector2.new(100, 200)
			button.AbsoluteSize = world.Vector2.new(60, 40)
			near(world.pressButton(button).Position, 130, 220, 0)
		end)
	end)

	t.describe("카메라 조준·바닥·시계", function()
		t.test(
			"aimCameraAt: 화면 가운데 레이가 목표를 향한다(위치를 주면 그 자리에서)",
			function()
				local world = newWorld()
				world.aimCameraAt(Vector3.new(0, 1, -80), Vector3.new(0, 8, 0))
				near(world.camera.CFrame.Position, 0, 8, 0)
				local ray = world.screenCenterRay()
				local expected = (Vector3.new(0, 1, -80) - Vector3.new(0, 8, 0)).Unit
				near(ray.Direction, expected.X, expected.Y, expected.Z)
				world.aimCameraAt(Vector3.new(50, 8, 0)) -- 위치를 생략하면 지금 자리에서
				near(world.camera.CFrame.Position, 0, 8, 0)
				near(world.screenCenterRay().Direction, 1, 0, 0)
			end
		)

		t.test("addGround: 윗면이 y 인 바닥이 조준 레이·선분을 막는다", function()
			local world = newWorld()
			world.addGround(2)
			local hit = world.raycast(Vector3.new(30, 50, 30), Vector3.new(0, -100, 0))
			expect(hit.Position.Y).toBeNear(2, 1e-9)
			near(hit.Normal, 0, 1, 0)
		end)

		t.test("stepFrames: dt 걸음으로 횟수만큼 Heartbeat 를 쏘고 시계도 같이 간다", function()
			local world = newWorld()
			local steps = {}
			world.heartbeat:Connect(function(dt)
				table.insert(steps, dt)
			end)
			world.stepFrames(4, 0.05)
			expect(#steps).toBe(4)
			expect(steps[1]).toBeNear(0.05, 1e-12)
			expect(world.now).toBeNear(0.2, 1e-9)
		end)
	end)

	t.describe("차량: 운전석 탑승·차체 CFrame", function()
		t.test(
			"addDrivenVehicle: 내 캐릭터가 운전석에 앉고 Turret 파트·역할·태그가 있다",
			function()
				local world = newWorld()
				local model, seats = world.addDrivenVehicle("Mil_Tank_T1", { position = Vector3.new(0, 3, 0) })
				local humanoid = world.localHumanoid()
				expect(humanoid.SeatPart).toBe(seats.SeatDriver)
				expect(seats.SeatDriver:GetAttribute("VehicleSeatRole")).toBe("Driver")
				expect(world.CollectionService:HasTag(model, "Vehicle")).toBe(true)
				expect(model:FindFirstChild("Turret")).never.toBeNil()
				expect(model.Parent).toBe(world.workspace)
				-- 이미 캐릭터가 있으면 다시 만들지 않는다
				local character = world.player.Character
				world.unseatLocal()
				world.addDrivenVehicle("Mil_MissileLauncher_T1", { seat = "SeatP1" })
				expect(world.player.Character).toBe(character)
				expect(humanoid.SeatPart.Name).toBe("SeatP1")
				expect(humanoid.SeatPart:GetAttribute("VehicleSeatRole")).toBe("Passenger")
			end
		)

		t.test("차량 ID 를 생략하면 전차, 없는 좌석은 오류", function()
			local world = newWorld()
			local model = world.addDrivenVehicle(nil, {})
			expect(model:GetAttribute("VehicleId")).toBe("Mil_Tank_T1")
			expect(function()
				world.addDrivenVehicle("Mil_Tank_T1", { seat = "Nope" })
			end).toThrow("그 좌석이 없다")
		end)

		t.test(
			"setVehicleCFrame: 차체를 그 자세로 두고 포탑·좌석이 상대 자세 그대로 따라간다",
			function()
				local world = newWorld()
				local model = world.addVehicleModel("Mil_Tank_T1", { position = Vector3.new(0, 3, 0) })
				local body, turret = model.PrimaryPart, model:FindFirstChild("Turret")
				local offset = body.CFrame:PointToObjectSpace(turret.Position)
				world.setVehicleCFrame(model, CFrame.new(100, 30, 50) * CFrame.Angles(0, math.rad(90), 0))
				near(body.Position, 100, 30, 50)
				near(body.CFrame:PointToObjectSpace(turret.Position), offset.X, offset.Y, offset.Z)
				near(turret.CFrame.LookVector, -1, 0, 0)
				near(model:FindFirstChild("SeatDriver").CFrame.LookVector, -1, 0, 0)
			end
		)
	end)

	t.describe("서버 흉내: 무기 상태·투사체", function()
		t.test(
			"weaponSnapshot: Config.VehicleWeapons 의 탄창·예비탄에서 시작하고 Seq 는 자동으로 늘며 서버 시각이 들어간다",
			function()
				local world = newWorld()
				local first = world.weaponSnapshot()
				local second = world.weaponSnapshot({ VehicleId = "Mil_MissileLauncher_T1", Slots = { { Mag = 3 } } })
				local cfg = world.config.VehicleWeapons
				expect(first.Seq).toBe(1)
				expect(second.Seq).toBe(2)
				expect(first.VehicleId).toBe("Mil_Tank_T1")
				expect(first.Slots[1].Mag).toBe(cfg.VWpn_TankCannon_T1.MagazineSize)
				expect(second.Slots[1].Mag).toBe(3)
				expect(second.Slots[1].Reserve).toBe(cfg.VWpn_Missile_T1.ReserveAmmo)
				expect(first.ServerTime).toBe(world.serverTime())
				expect(world.weaponSnapshot({ Seq = 10 }).Seq).toBe(10)
				expect(world.weaponSnapshot().Seq).toBe(11) -- 직접 준 번호 다음부터
			end
		)

		t.test(
			"Vehicle.WeaponGetState 기본 응답 = 호출마다 새 번호의 스냅샷, 호출은 기록된다",
			function()
				local world = newWorld()
				local a = world.net.invokeServer("Vehicle.WeaponGetState")
				local b = world.net.invokeServer("Vehicle.WeaponGetState")
				expect(b.Seq).toBe(a.Seq + 1)
				expect(#world.requestsTo("Vehicle.WeaponGetState")).toBe(2)
			end
		)

		t.test(
			"setWeaponSnapshot: 표는 그대로·함수는 부를 때마다·false 는 nil 응답·nil 은 다시 자동",
			function()
				local world = newWorld()
				local fixed = { Seq = 5 }
				world.setWeaponSnapshot(fixed)
				expect(world.net.invokeServer("Vehicle.WeaponGetState")).toBe(fixed)
				local calls = 0
				world.setWeaponSnapshot(function()
					calls += 1
					return { Seq = calls }
				end)
				expect(world.net.invokeServer("Vehicle.WeaponGetState").Seq).toBe(1)
				expect(world.net.invokeServer("Vehicle.WeaponGetState").Seq).toBe(2)
				world.setWeaponSnapshot(false)
				expect(world.net.invokeServer("Vehicle.WeaponGetState")).toBeNil()
				world.setWeaponSnapshot(nil)
				expect(world.net.invokeServer("Vehicle.WeaponGetState").VehicleId).toBe("Mil_Tank_T1")
			end
		)

		t.test("world.server 에 직접 넣은 함수가 기본 응답보다 우선한다", function()
			local world = newWorld()
			world.server["Vehicle.WeaponGetState"] = function()
				return "custom"
			end
			expect(world.net.invokeServer("Vehicle.WeaponGetState")).toBe("custom")
		end)

		t.test(
			"sendWeaponState·sendProjectileSpawned·sendProjectileEnded: 구독자에게 페이로드가 간다(빠진 값은 그 무기 Config)",
			function()
				local world = newWorld()
				local state, spawned, ended = {}, {}, {}
				world.net.onClientEvent("Vehicle.WeaponState", function(payload)
					table.insert(state, payload)
				end)
				world.net.onClientEvent("Projectile.Spawned", function(payload)
					table.insert(spawned, payload)
				end)
				world.net.onClientEvent("Projectile.Ended", function(payload)
					table.insert(ended, payload)
				end)
				local snapshot = world.weaponSnapshot()
				expect(world.sendWeaponState(snapshot)).toBe(snapshot)
				expect(state[1]).toBe(snapshot)

				world.step(1, 0.5)
				local cfg = world.config.VehicleWeapons.VWpn_TankCannon_T1.Projectile
				local first =
					world.sendProjectileSpawned({ Origin = Vector3.new(0, 5, 0), Direction = Vector3.new(0, 0, -2) })
				local second =
					world.sendProjectileSpawned({ WeaponId = "VWpn_Missile_T1", Velocity = Vector3.new(0, 0, -10) })
				expect(spawned[1]).toBe(first)
				expect(first.Id).toBe(1)
				expect(second.Id).toBe(2)
				expect(first.Velocity.Magnitude).toBeNear(cfg.Speed, 1e-6)
				expect(first.Gravity).toBe(cfg.Gravity)
				expect(first.ServerTime).toBe(world.serverTime())
				expect(second.Gravity).toBe(world.config.VehicleWeapons.VWpn_Missile_T1.Projectile.Gravity)

				local finish = world.sendProjectileEnded({ Position = Vector3.new(1, 2, 3), FireSeq = 7 })
				expect(ended[1]).toBe(finish)
				expect(finish.Radius).toBe(cfg.ExplosionRadius)
				expect(finish.FireSeq).toBe(7)
			end
		)

		t.test("구독하지 않은 이벤트로 보내려 하면 시험 오류", function()
			local world = newWorld()
			expect(function()
				world.sendProjectileEnded({})
			end).toThrow("구독하지 않은")
		end)
	end)
end
