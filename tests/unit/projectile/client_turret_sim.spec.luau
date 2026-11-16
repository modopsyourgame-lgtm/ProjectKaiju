--!nonstrict
-- 6b단계 포탑 시각(Ui/VehicleTurretRig + VehicleWeaponController 의 Rig 관리) 시뮬레이션 스펙. 계약: docs/stages/stage-6b.md §3.7·§9.2.
-- 사양: "3D 디자인 추측 금지" — 포탑은 회색 박스 파트이고, 이 스펙은 그 파트가 "조준 방향으로 도는지"만 본다. 포탑은 시각 전용(서버는 포구 원점을 Config 오프셋으로 계산한다).
-- ClientWorld(opts.projectile)의 Motor6D 가짜는 Part1.CFrame = Part0 × C0 × Transform × C1⁻¹ 로 포탑을 옮기므로 CFrame.LookVector 로 실제 방향을 확인한다.
-- 확인하는 것: Rig 가 용접을 로컬 Motor6D 로 대체·운전자 본인은 조준 즉시 회전·다른 차량은 Attribute 를 TurnRate 로 부드럽게(최단 호·고각 선형)·Rig 가 도는 동안만 Heartbeat·
--   스트리밍으로 늦게 나타난 파트·차량이 사라지면 정리·내리면 서버 각도로 복귀·포탑 없는 차량은 건드리지 않음.
-- 확인하지 못하는 것: 실제 엔진에서 용접 제거 뒤 Motor6D 가 네트워크 소유 어셈블리 위에서 어긋나지 않는지·Transform 대신 C0 갱신이 필요한지 → PROGRESS.md 의 사용자 직접 확인 목록(계약 §10 위험 ①).
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect
	local Names = t.load("shared/Names")
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local ProjectileConfig = t.load("shared/Config/Projectile")

	local TANK_ID, LAUNCHER_ID, CIVILIAN_ID = "Mil_Tank_T1", "Mil_MissileLauncher_T1", "Civ_Vehicle_1"
	local YAW, PITCH = Names.Attr.TurretYaw, Names.Attr.TurretPitch
	local RATE = ProjectileConfig.Client.TurretTurnRate
	local TANK_MOUNT = VehicleWeapons[Names.VehicleWeapon.TankCannon].Mount
	local SCALE = t.load("shared/Config/EquipmentDimensions").VehicleScale

	local function newWorld(config)
		local world =
			ClientWorld.new({ controllers = { "VehicleWeaponController" }, projectile = true, config = config })
		world.player.UserId = 7
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 4, 0) })
		world.addGround(0)
		world.aimCameraAt(Vector3.new(0, 0, -80), Vector3.new(0, 10, 0))
		world.boot()
		return world
	end

	local function near(vector, x, y, z, epsilon)
		expect(vector.X).toBeNear(x, epsilon or 1e-6)
		expect(vector.Y).toBeNear(y, epsilon or 1e-6)
		expect(vector.Z).toBeNear(z, epsilon or 1e-6)
	end

	local function look(model)
		return model:FindFirstChild("Turret").CFrame.LookVector
	end

	-- 방위·고각(도)이 만드는 방향(차체가 회전하지 않았을 때 월드 방향과 같다)과 vector 가 같은가
	local function nearDir(vector, yaw, pitch, epsilon)
		local dir = VehicleWeapon.dirOf(yaw, pitch)
		near(vector, dir.x, dir.y, dir.z, epsilon)
	end

	local function state(world)
		return world.controllers.VehicleWeaponController.getState()
	end

	t.describe("Rig: 용접을 로컬 Motor6D 로 대체한다", function()
		t.test(
			"Tag.Vehicle 차량(포탑 파트 있음)이 나타나면 포탑의 WeldConstraint 가 지워지고 Motor6D 하나가 Body ↔ Turret 을 잇는다",
			function()
				local world = newWorld()
				local model = world.addVehicleModel(TANK_ID, { position = Vector3.new(30, 3, 0) })
				local turret = model:FindFirstChild("Turret")
				expect(turret:FindFirstChildOfClass("WeldConstraint")).toBeNil()
				-- 좌석 등 다른 파트의 용접은 그대로다
				expect(model:FindFirstChild("SeatDriver"):FindFirstChildOfClass("WeldConstraint")).never.toBeNil()
				expect(world.liveCount("Motor6D")).toBe(1)
				local motor = world.liveInstances("Motor6D")[1]
				expect(motor.Part0).toBe(model.PrimaryPart)
				expect(motor.Part1).toBe(turret)
				local pivot = TANK_MOUNT.PivotOffset
				near(motor.C0.Position, pivot[1] * SCALE, pivot[2] * SCALE, pivot[3] * SCALE)
				near(motor.C1.Position, 0, 0, 0)
				-- 처음 자리는 그대로(Transform 항등 = 원래 위치)
				near(turret.CFrame.Position, 30, 3 + 2.5 * SCALE, -0.5 * SCALE)
				expect(state(world).Rigs).toBe(1)
				expect(world.errors[1]).toBeNil()
			end
		)

		t.test(
			"미사일 발사대도 같다(회전축 = 그 무기의 PivotOffset). 포탑 파트가 없는 민간 차량은 건드리지 않는다",
			function()
				local world = newWorld()
				local model = world.addVehicleModel(LAUNCHER_ID, { position = Vector3.new(30, 3, 0) })
				local pivot = VehicleWeapons[Names.VehicleWeapon.MissileLauncher].Mount.PivotOffset
				near(
					world.liveInstances("Motor6D")[1].C0.Position,
					pivot[1] * SCALE,
					pivot[2] * SCALE,
					pivot[3] * SCALE
				)
				expect(model).never.toBeNil()
				world.addVehicleModel(CIVILIAN_ID, { position = Vector3.new(60, 3, 0) })
				expect(world.liveCount("Motor6D")).toBe(1)
				expect(state(world).Rigs).toBe(1)
				expect(world.heartbeatCount()).toBe(0)
			end
		)

		t.test(
			"Init 때 이미 있던 차량에도 붙고, VehicleId Attribute 가 늦게 오면 그때 붙는다",
			function()
				local early = ClientWorld.new({ controllers = { "VehicleWeaponController" }, projectile = true })
				early.addVehicleModel(TANK_ID, { position = Vector3.new(30, 3, 0) })
				early.boot()
				expect(early.liveCount("Motor6D")).toBe(1)

				local world = newWorld()
				local model = world.addVehicleModel(TANK_ID, { position = Vector3.new(30, 3, 0), attrs = {} })
				expect(world.liveCount("Motor6D")).toBe(1)
				local late = world.addVehicleModel(TANK_ID, { position = Vector3.new(60, 3, 0), parent = false })
				late:SetAttribute(Names.Attr.VehicleId, nil)
				late.Parent = world.workspace
				expect(world.liveCount("Motor6D")).toBe(1) -- Attribute 가 아직 없다: 못 붙였다
				late:SetAttribute(Names.Attr.VehicleId, TANK_ID)
				world.flush()
				expect(world.liveCount("Motor6D")).toBe(2)
				expect(model).never.toBeNil()
			end
		)

		t.test(
			"서버 Attribute 로 이미 돌아가 있는 차량은 붙는 순간 그 각도로 바로 맞춘다(0 에서 돌아 나오지 않는다)",
			function()
				local world = newWorld()
				local model = world.addVehicleModel(TANK_ID, {
					position = Vector3.new(30, 3, 0),
					attrs = { [YAW] = 90, [PITCH] = 10 },
				})
				nearDir(look(model), 90, 10)
				expect(world.heartbeatCount()).toBe(0)
			end
		)
	end)

	t.describe("운전자 본인: 조준 결과로 즉시 회전", function()
		t.test(
			"카메라가 오른쪽(+X)을 보면 다음 프레임에 포탑이 그 방향으로 돈다(보간 없음)",
			function()
				local world = newWorld()
				local model = world.addDrivenVehicle(TANK_ID, { position = Vector3.new(0, 3, 0) })
				world.stepFrames(1, 0.05)
				near(look(model), 0, look(model).Y, look(model).Z, 1e-9) -- 정면(+Z 가 아니라 -Z) 조준
				world.aimCameraAt(Vector3.new(80, 0, 0), Vector3.new(0, 10, 0))
				world.stepFrames(1, 0.016) -- 한 프레임만 지나도(보간 없이) 이미 돌았다
				expect(look(model).X).toBeGreaterThan(0.99)
				-- 서버로 보낸 조준과 같은 방향이다(전송은 AimSendInterval 마다라서 조금 뒤에 확인)
				world.stepFrames(10, 0.05)
				local aim = world.firedServer(Names.Remote.VehicleAim)
				local sent = aim[#aim].args[1]
				near(look(model), sent.X, sent.Y, sent.Z, 1e-5)
			end
		)

		t.test("가동 범위(발사대 방위 ±60)를 넘는 조준은 한계 각도에서 멈춘다", function()
			local world = newWorld()
			local model = world.addDrivenVehicle(LAUNCHER_ID, { position = Vector3.new(0, 3, 0) })
			world.aimCameraAt(Vector3.new(80, 0, 0), Vector3.new(0, 10, 0)) -- 오른쪽 90°
			world.stepFrames(2, 0.016)
			local mount = VehicleWeapons[Names.VehicleWeapon.MissileLauncher].Mount
			local vector = look(model)
			local yaw = VehicleWeapon.anglesOf({ x = vector.X, y = vector.Y, z = vector.Z })
			expect(yaw).toBeNear(mount.YawMax, 1e-4)
		end)

		t.test(
			"차체가 돌면(요 90°) 포탑은 차체 기준 각도를 지킨다(월드 방향 = 차체 회전 × 포탑 각도)",
			function()
				local world = newWorld()
				local model = world.addDrivenVehicle(TANK_ID, { position = Vector3.new(0, 3, 0) })
				world.setVehicleCFrame(model, CFrame.new(0, 3, 0) * CFrame.Angles(0, math.rad(-90), 0)) -- 차체 앞 = +X
				world.aimCameraAt(Vector3.new(80, 0, 0), Vector3.new(0, 10, 0))
				world.stepFrames(2, 0.016)
				local aim = world.firedServer(Names.Remote.VehicleAim)
				local sent = aim[#aim].args[1]
				expect(sent.X).toBeGreaterThan(0.9)
				near(look(model), sent.X, sent.Y, sent.Z, 1e-4)
			end
		)

		t.test(
			"내리면 내 차량의 포탑도 서버 Attribute 각도로 TurnRate 로 부드럽게 돌아간다",
			function()
				local world = newWorld()
				local model = world.addDrivenVehicle(TANK_ID, { position = Vector3.new(0, 3, 0) })
				world.aimCameraAt(Vector3.new(80, 0, 0), Vector3.new(0, 10, 0))
				world.stepFrames(2, 0.016)
				expect(look(model).X).toBeGreaterThan(0.9)
				world.unseatLocal()
				expect(world.heartbeatCount()).toBe(1) -- 서버 각도(0)로 돌아가는 중
				world.step(0.25, 0.05)
				local mid = look(model)
				expect(mid.X < 0.95 and mid.X > 0.1).toBe(true)
				world.step(2, 0.05)
				nearDir(look(model), 0, 0, 1e-6)
				expect(world.heartbeatCount()).toBe(0)
			end
		)
	end)

	t.describe("다른 차량: Attribute 를 목표로 TurnRate 로 따라간다", function()
		t.test(
			"방위는 TurnRate(도/초)로 돌고 목표에 닿으면 정확히 멈추며 Heartbeat 도 풀린다",
			function()
				local world = newWorld()
				local model = world.addVehicleModel(TANK_ID, { position = Vector3.new(30, 3, 0) })
				expect(world.heartbeatCount()).toBe(0)
				world.setVehicleAttr(model, YAW, 90)
				expect(world.heartbeatCount()).toBe(1)
				world.step(0.25, 0.05)
				nearDir(look(model), RATE * 0.25, 0, 1e-5)
				world.step(90 / RATE, 0.05)
				nearDir(look(model), 90, 0, 1e-9)
				expect(world.heartbeatCount()).toBe(0)
				expect(state(world).MovingRigs).toBe(0)
			end
		)

		t.test("가장 짧은 호로 돈다(170° → -170° 는 20° 만 돈다)", function()
			local world = newWorld()
			local model = world.addVehicleModel(TANK_ID, { position = Vector3.new(30, 3, 0), attrs = { [YAW] = 170 } })
			world.setVehicleAttr(model, YAW, -170)
			world.step(0.1, 0.05) -- 12° 만 돌았다
			local vector = look(model)
			local yaw = VehicleWeapon.anglesOf({ x = vector.X, y = vector.Y, z = vector.Z })
			expect(yaw).toBeNear(-178, 1e-4) -- 170 → 182(= -178): 반대쪽 긴 호(340°)로 돌지 않았다
			world.step(1, 0.05)
			nearDir(look(model), -170, 0, 1e-9)
		end)

		t.test("고각은 선형으로 따라간다(방위와 함께 바뀌어도 둘 다 TurnRate)", function()
			local world = newWorld()
			local model = world.addVehicleModel(TANK_ID, { position = Vector3.new(30, 3, 0) })
			world.setVehicleAttr(model, PITCH, 30)
			world.setVehicleAttr(model, YAW, 60)
			world.step(0.1, 0.05)
			nearDir(look(model), RATE * 0.1, RATE * 0.1, 1e-5)
			world.step(1, 0.05)
			nearDir(look(model), 60, 30, 1e-9)
			expect(world.heartbeatCount()).toBe(0)
		end)

		t.test("TurnRate 는 Config 값을 따른다(느리게 바꾸면 그만큼 느리다)", function()
			local world = newWorld(function(config)
				config.Projectile.Client.TurretTurnRate = 30
			end)
			local model = world.addVehicleModel(TANK_ID, { position = Vector3.new(30, 3, 0) })
			world.setVehicleAttr(model, YAW, 90)
			world.step(1, 0.05)
			nearDir(look(model), 30, 0, 1e-5)
		end)

		t.test("같은 값이 다시 와도(변화 없음) Heartbeat 를 켜지 않는다", function()
			local world = newWorld()
			local model = world.addVehicleModel(TANK_ID, { position = Vector3.new(30, 3, 0), attrs = { [YAW] = 45 } })
			world.setVehicleAttr(model, YAW, 45)
			expect(world.heartbeatCount()).toBe(0)
		end)

		t.test("여러 차량이 동시에 돌아도 Heartbeat 연결은 하나", function()
			local world = newWorld()
			local first = world.addVehicleModel(TANK_ID, { position = Vector3.new(30, 3, 0) })
			local second = world.addVehicleModel(LAUNCHER_ID, { position = Vector3.new(60, 3, 0) })
			world.setVehicleAttr(first, YAW, 90)
			world.setVehicleAttr(second, YAW, -45)
			expect(world.heartbeatCount()).toBe(1)
			expect(state(world).MovingRigs).toBe(2)
			world.step(2, 0.05)
			expect(world.heartbeatCount()).toBe(0)
		end)
	end)

	t.describe("스트리밍과 정리", function()
		t.test(
			"포탑 파트가 늦게 나타나면(스트리밍) 그때 Motor6D 로 붙고 현재 각도를 바로 맞춘다",
			function()
				local world = newWorld()
				local model = world.addVehicleModel(TANK_ID, {
					position = Vector3.new(30, 3, 0),
					parent = false,
					attrs = { [YAW] = 90 },
				})
				local turret = model:FindFirstChild("Turret")
				turret.Parent = nil -- 아직 스트리밍되지 않았다
				model.Parent = world.workspace
				expect(world.liveCount("Motor6D")).toBe(0)
				expect(state(world).Rigs).toBe(1)
				world.step(1, 0.1)
				turret.Parent = model -- 스트리밍으로 도착
				world.step(0.3, 0.1)
				expect(world.liveCount("Motor6D")).toBe(1)
				nearDir(look(model), 90, 0, 1e-9)
				world.step(10, 0.5)
				expect(world.errors[1]).toBeNil()
			end
		)

		t.test("WaitForChildTimeout 안에 안 나타나면 포기한다(오류 없이)", function()
			local world = newWorld()
			local model = world.addVehicleModel(TANK_ID, { position = Vector3.new(30, 3, 0), parent = false })
			local turret = model:FindFirstChild("Turret")
			turret.Parent = nil
			model.Parent = world.workspace
			world.step(ProjectileConfig.Client.WaitForChildTimeout + 1, 0.1)
			turret.Parent = model
			world.step(1, 0.5)
			expect(world.liveCount("Motor6D")).toBe(0)
			expect(world.errors[1]).toBeNil()
		end)

		t.test(
			"차량이 사라지면(Tag 가 빠진다) Rig·Motor6D·돌던 포탑의 Heartbeat 를 정리한다",
			function()
				local world = newWorld()
				local model = world.addVehicleModel(TANK_ID, { position = Vector3.new(30, 3, 0) })
				world.setVehicleAttr(model, YAW, 90)
				expect(world.heartbeatCount()).toBe(1)
				model:Destroy()
				world.flush()
				expect(world.liveCount("Motor6D")).toBe(0)
				expect(state(world).Rigs).toBe(0)
				expect(state(world).MovingRigs).toBe(0)
				expect(world.heartbeatCount()).toBe(0)
				world.step(1, 0.1)
				expect(world.errors[1]).toBeNil()
			end
		)

		t.test("같은 차량이 다시 나타나면(스트림 재진입) 새로 붙는다", function()
			local world = newWorld()
			local model = world.addVehicleModel(TANK_ID, { position = Vector3.new(30, 3, 0) })
			model.Parent = nil
			world.flush()
			expect(world.liveCount("Motor6D")).toBe(0)
			model.Parent = world.workspace
			world.flush()
			expect(world.liveCount("Motor6D")).toBe(1)
			expect(state(world).Rigs).toBe(1)
		end)

		t.test("Init 을 다시 불러도 Rig 가 겹치지 않는다(차량마다 Motor6D 하나)", function()
			local world = newWorld()
			world.addVehicleModel(TANK_ID, { position = Vector3.new(30, 3, 0) })
			world.controllers.VehicleWeaponController.Init(world.ctx)
			expect(world.liveCount("Motor6D")).toBe(1)
			expect(state(world).Rigs).toBe(1)
		end)
	end)

	t.describe("Rig 단독(Ui/VehicleTurretRig)", function()
		local function newRig(world, o)
			o = o or {}
			local Rig = world.loadClient("Ui/VehicleTurretRig")
			-- tagged = false: 컨트롤러가 붙이지 않게 하고 Rig 만 단독으로 시험한다
			local model = world.addVehicleModel(TANK_ID, { position = Vector3.new(0, 3, 0), tagged = false })
			local rig = Rig.attach(model, "Turret", CFrame.new(0, 2.5, -0.5), o.timeout)
			return rig, model
		end

		t.test(
			"SetTarget(snap)은 바로 맞추고, Step 은 turnRate × dt 만큼만 가며 닿으면 false 를 돌려준다",
			function()
				local world = newWorld()
				local rig, model = newRig(world)
				rig:SetTarget(90, 20)
				nearDir(look(model), 0, 0, 1e-9) -- snap 없음: 아직 그대로
				expect(rig:Step(0.1, 100)).toBe(true) -- 10°
				local yaw, pitch = rig:Current()
				expect(yaw).toBeNear(10, 1e-9)
				expect(pitch).toBeNear(10, 1e-9)
				expect(rig:IsSettled()).toBe(false)
				expect(rig:Step(1, 100)).toBe(false) -- 닿았다
				yaw, pitch = rig:Current()
				expect(yaw).toBeNear(90, 1e-9)
				expect(pitch).toBeNear(20, 1e-9)
				nearDir(look(model), 90, 20, 1e-9)
				expect(rig:Step(1, 100)).toBe(false)
				rig:SetTarget(-45, 0, true)
				nearDir(look(model), -45, 0, 1e-9)
				expect(rig:IsSettled()).toBe(true)
			end
		)

		t.test("비정상 값(NaN·무한대·turnRate 0·음수 dt)은 무시한다", function()
			local world = newWorld()
			local rig, model = newRig(world)
			rig:SetTarget(0 / 0, 10)
			rig:SetTarget(10, math.huge)
			expect(rig:Step(0.1, 100)).toBe(false)
			rig:SetTarget(50, 0)
			expect(rig:Step(-1, 100)).toBe(false)
			expect(rig:Step(0.1, 0)).toBe(false)
			expect(rig:Step(0 / 0, 100)).toBe(false)
			nearDir(look(model), 0, 0, 1e-9)
		end)

		t.test(
			"Destroy 는 Motor6D 만 지우고(원래 용접은 되돌리지 않는다) 이후 호출은 무시한다",
			function()
				local world = newWorld()
				local rig, model = newRig(world)
				expect(world.liveCount("Motor6D")).toBe(1)
				rig:Destroy()
				expect(world.liveCount("Motor6D")).toBe(0)
				expect(model:FindFirstChild("Turret"):FindFirstChildOfClass("WeldConstraint")).toBeNil()
				rig:SetTarget(10, 10, true)
				expect(rig:Step(1, 100)).toBe(false)
				rig:Destroy()
			end
		)

		t.test("포탑 파트가 없는 이름이면 붙지 않고(IsBound 거짓) 오류도 없다", function()
			local world = newWorld()
			local Rig = world.loadClient("Ui/VehicleTurretRig")
			local model = world.addVehicleModel(TANK_ID, { position = Vector3.new(0, 3, 0), tagged = false })
			local rig = Rig.attach(model, "NoSuchPart", CFrame.new(0, 2.5, -0.5))
			expect(rig:IsBound()).toBe(false)
			rig:SetTarget(30, 10, true)
			expect(rig:Step(1, 100)).toBe(false)
			expect(world.liveCount("Motor6D")).toBe(0)
		end)
	end)
end
