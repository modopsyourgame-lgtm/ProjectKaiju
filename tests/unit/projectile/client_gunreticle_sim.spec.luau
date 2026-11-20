--!nonstrict
-- D-393 전차·자주포 포신 방향 표시와 자유 시점(Controllers/VehicleWeaponController + Ui/GunReticleView + Logic/GunReticle) 시뮬레이션 스펙.
-- 사양(사용자 요청 2026-11-20): 전차·자주포 포수/운전 좌석에서 큰 원 = 카메라 조준 방향, 작은 원 = 포신이 실제로 향한 방향(포구에서 포신 방향 레이캐스트 지점을 화면에 투영).
--   포탑이 회전 속도 한도로 따라가는 동안 작은 원이 큰 원 쪽으로 움직이고 겹치면 조준 완료, 포신이 회전·고저 한도에 걸려 더 못 돌면 작은 원을 다른 색으로.
--   우클릭을 누르는 동안(모바일은 '자유 시점' 버튼) 카메라만 돌고 포탑·포신은 마지막 목표 방향을 유지, 떼면 다시 카메라를 따라간다. 함선·헬기 등은 그대로. 원은 해당 좌석 플레이어에게만.
-- 진짜 컨트롤러·View·순수 규칙을 ClientWorld 의 가짜 Roblox 세계에서 실행한다(서버 포탑 회전은 시험이 서버 식 VehicleWeapon.approachAim 으로 흉내 낸다).
-- 확인하지 못하는 것: 실제 마우스·터치·카메라 감각·원의 실제 모양과 색 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")
local HudCtx = require("../hud/hudctx")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")
	local VehicleDynamics = t.load("shared/Logic/VehicleDynamics")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local GunReticleConfig = t.load("shared/Config/GunReticle")
	local Hud = t.load("shared/Config/Hud")
	local Platform = t.load("shared/Config/Platform")

	local TANK_ID, ARTILLERY_ID, APC_ID = "Mil_Tank_T1", "Mil_Artillery_T1", "Mil_Apc_T1"
	local CANNON = Names.VehicleWeapon.TankCannon
	local FIRE, AIM = Names.Remote.VehicleFire, Names.Remote.VehicleAim
	local YAW, PITCH = Names.Attr.TurretYaw, Names.Attr.TurretPitch
	local CENTER_X, CENTER_Y = 640, 360
	local TOLERANCE = GunReticleConfig.AlignTolerance
	local CAMERA = Vector3.new(0, 10, 0)

	local function newWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "VehicleWeaponController" },
			projectile = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
			config = function(config)
				-- 연속 발사 시험: 간격·장착 대기를 없앤다
				config.VehicleWeapons[CANNON].RoundsPerMinute = 6000
				config.VehicleWeapons[CANNON].EquipTime = 0
				config.VehicleWeapons[CANNON].MagazineSize = 60
				config.VehicleWeapons[CANNON].ReserveAmmo = 600
				if o.rate then
					config.VehicleDynamics.ClassById[TANK_ID] = "Heavy" -- 포탑 회전 속도 한도가 생긴다(서버가 이 속도로 돌린다)
				end
				if o.config then
					o.config(config)
				end
			end,
		})
		world.player.UserId = 7
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 4, 0) })
		world.addGround(0)
		world.aimCameraAt(Vector3.new(0, 0, -80), CAMERA)
		world.boot()
		return world
	end

	-- 차량에 앉는다(운전석). 서버 응답은 그 차량 것으로 맞춘다.
	local function board(world, vehicleId)
		local id = vehicleId or TANK_ID
		world.setWeaponSnapshot(function()
			return world.weaponSnapshot({ VehicleId = id })
		end)
		return world.addDrivenVehicle(id, { position = Vector3.new(0, 3, 0) })
	end

	local function controller(world)
		return world.controllers.VehicleWeaponController
	end

	local function state(world)
		return controller(world).getState()
	end

	local function lookAt(world, x, y, z)
		world.aimCameraAt(Vector3.new(x, y, z), CAMERA)
	end

	local function aims(world)
		return world.firedServer(AIM)
	end

	local function fires(world)
		return world.firedServer(FIRE)
	end

	local function click(world)
		world.mouse1Down()
		world.mouse1Up()
	end

	local function circle(world, name)
		return world.get("GunReticle", name)
	end

	-- 작은 원이 보이는 위치와 큰 원 중심 사이의 거리(px)
	local function gap(world)
		local target, barrel = circle(world, "TargetCircle"), circle(world, "BarrelCircle")
		local dx = barrel.Position.XOffset - target.Position.XOffset
		local dy = barrel.Position.YOffset - target.Position.YOffset
		return math.sqrt(dx * dx + dy * dy)
	end

	local function barrelColorIs(world, key)
		local color = circle(world, "BarrelCircle").BackgroundColor3
		local rgb = GunReticleConfig.Colors[key]
		return color.R == rgb[1] and color.G == rgb[2] and color.B == rgb[3]
	end

	local function dot(a, b)
		return a.X * b.X + a.Y * b.Y + a.Z * b.Z
	end

	local function yawOf(direction)
		local yaw = VehicleWeapon.anglesOf({ x = direction.X, y = direction.Y, z = direction.Z })
		return yaw
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	-- 서버 흉내: 마지막으로 받은 Vehicle.Aim 방향을 포탑 가동 범위로 자르고 회전 속도 한도(rate 도/초)만큼만 돌려 Attribute 에 쓴다(VehicleWeaponService.turnTurret 과 같은 식).
	local function serverTurn(world, vehicle, dt)
		local list = aims(world)
		local last = list[#list]
		if last == nil then
			return
		end
		local mount = VehicleWeapons[CANNON].Mount
		local rate = VehicleDynamics.turretRate(world.config.VehicleDynamics, TANK_ID)
		local localDirection = vehicle.PrimaryPart.CFrame:VectorToObjectSpace(last.args[1])
		local goal = VehicleWeapon.clampAim(mount, { x = localDirection.X, y = localDirection.Y, z = localDirection.Z })
		local yaw, pitch = vehicle:GetAttribute(YAW) or 0, vehicle:GetAttribute(PITCH) or 0
		local aim = VehicleWeapon.approachAim(mount, yaw, pitch, goal, rate * dt)
		vehicle:SetAttribute(YAW, aim.Yaw)
		vehicle:SetAttribute(PITCH, aim.Pitch)
		world.flush()
	end

	local function run(world, vehicle, seconds, dt)
		dt = dt or 0.05
		for _ = 1, math.floor(seconds / dt + 0.5) do
			world.stepFrames(1, dt)
			if vehicle ~= nil then
				serverTurn(world, vehicle, dt)
			end
		end
	end

	t.describe(
		"대상 좌석: 전차·자주포 운전석에서만 두 원이 보인다(그 플레이어의 PlayerGui 에만)",
		function()
			t.test(
				"탑승 전·내린 뒤에는 원이 없고, 전차 운전석에 앉으면 큰 원과 작은 원이 보인다",
				function()
					local world = newWorld()
					expect(state(world).Reticle).toBe(false)
					expect(circle(world, "TargetCircle").Visible).toBe(false)
					board(world)
					world.stepFrames(3, 0.05)
					expect(state(world).Reticle).toBe(true)
					expect(circle(world, "TargetCircle").Visible).toBe(true)
					expect(circle(world, "BarrelCircle").Visible).toBe(true)
					expect(world.gui("GunReticle").Parent == world.playerGui).toBe(true) -- 내 PlayerGui 안에만 있다
					world.unseatLocal()
					world.stepFrames(2, 0.05)
					expect(state(world).Reticle).toBe(false)
					expect(circle(world, "TargetCircle").Visible).toBe(false)
					expect(circle(world, "BarrelCircle").Visible).toBe(false)
					noProblems(world)
				end
			)

			t.test("자주포 운전석에서도 보인다", function()
				local world = newWorld()
				board(world, ARTILLERY_ID)
				world.stepFrames(3, 0.05)
				expect(state(world).Reticle).toBe(true)
				expect(circle(world, "TargetCircle").Visible).toBe(true)
				noProblems(world)
			end)

			t.test("승객석(DriverOnly)은 활성이 아니라 원이 없다", function()
				local world = newWorld()
				world.setWeaponSnapshot(function()
					return world.weaponSnapshot({ VehicleId = TANK_ID })
				end)
				world.addDrivenVehicle(TANK_ID, { position = Vector3.new(0, 3, 0), seat = "SeatP1" })
				world.stepFrames(3, 0.05)
				expect(state(world).Active).toBe(false)
				expect(state(world).Reticle).toBe(false)
				expect(circle(world, "TargetCircle").Visible).toBe(false)
			end)

			t.test(
				"장갑차(포탑 기관총)·함선(함포)·헬기·전투기는 대상이 아니라 원이 없다",
				function()
					for _, id in { APC_ID, "Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Heli_T1", "Mil_Fighter_T1" } do
						local world = newWorld()
						board(world, id)
						world.stepFrames(3, 0.05)
						expect(state(world).Active).toBe(true)
						expect(state(world).Reticle).toBe(false)
						expect(circle(world, "TargetCircle").Visible).toBe(false)
						expect(circle(world, "BarrelCircle").Visible).toBe(false)
						noProblems(world)
					end
				end
			)
		end
	)

	t.describe("큰 원 = 조준 좌표, 작은 원 = 포신이 향한 곳", function()
		t.test("모바일(터치)은 큰 원이 화면 가운데, PC 는 마우스 포인터 위치다", function()
			local pc = newWorld()
			board(pc)
			pc.stepFrames(2, 0.05)
			expect(circle(pc, "TargetCircle").Position.XOffset).toBe(CENTER_X)
			expect(circle(pc, "TargetCircle").Position.YOffset).toBe(CENTER_Y)
			pc.input.moveMouse(900, 200)
			lookAt(pc, 90, 0, -150)
			pc.stepFrames(2, 0.05)
			expect(circle(pc, "TargetCircle").Position.XOffset).toBe(900)
			expect(circle(pc, "TargetCircle").Position.YOffset).toBe(200)

			local mobile = newWorld({ touchOnly = true, screen = { 667, 375 } })
			board(mobile)
			mobile.stepFrames(2, 0.05)
			expect(circle(mobile, "TargetCircle").Position.XOffset).toBe(667 / 2)
			expect(circle(mobile, "TargetCircle").Position.YOffset).toBe(375 / 2)
		end)

		t.test(
			"포신이 조준 방향에 닿으면 두 원이 겹치고(조준 완료 색) 이름·크기는 Config 대로다",
			function()
				local world = newWorld()
				board(world)
				world.stepFrames(4, 0.05)
				expect(gap(world)).toBeLessThanOrEqual(TOLERANCE)
				expect(barrelColorIs(world, "Aligned")).toBe(true)
				expect(circle(world, "TargetCircle").Size.XOffset).toBe(GunReticleConfig.TargetCircle.Diameter)
				expect(circle(world, "BarrelCircle").Size.XOffset).toBe(GunReticleConfig.BarrelCircle.Diameter)
				noProblems(world)
			end
		)

		t.test(
			"고각 보정(중력)이 큰 포여도 겹침 = 조준 방향에 닿은 것: 먼 목표 여러 곳에서 모두 겹친다",
			function()
				for _, target in { { 0, 0, -80 }, { 60, 0, -250 }, { -90, 0, -400 }, { 20, 0, -700 } } do
					local world = newWorld()
					board(world)
					lookAt(world, target[1], target[2], target[3])
					world.stepFrames(4, 0.05)
					expect(gap(world)).toBeLessThanOrEqual(TOLERANCE)
					expect(barrelColorIs(world, "Aligned")).toBe(true)
				end
			end
		)

		t.test(
			"포탑이 회전 속도 한도로 따라가는 동안 작은 원이 큰 원 쪽으로 움직이고 겹치면 조준 완료로 바뀐다",
			function()
				local world = newWorld({ rate = true })
				local vehicle = board(world)
				run(world, vehicle, 0.5) -- 처음 목표에 닿아 있다
				expect(gap(world)).toBeLessThanOrEqual(TOLERANCE)
				lookAt(world, 46, 0, -66) -- 오른쪽으로 약 35도 떨어진 목표
				world.stepFrames(1, 0.05)
				local previous = gap(world)
				expect(previous).toBeGreaterThan(TOLERANCE * 3) -- 포신은 아직 옛 방향이라 멀다
				expect(barrelColorIs(world, "Normal")).toBe(true)
				local samples, aligned = { previous }, false
				for _ = 1, 40 do
					run(world, vehicle, 0.05)
					local now = gap(world)
					expect(now <= previous + 1).toBe(true) -- 가까워지기만 한다(1px 반올림 오차 허용)
					previous = now
					table.insert(samples, now)
					if barrelColorIs(world, "Aligned") then
						aligned = true
						break
					end
				end
				expect(aligned).toBe(true)
				expect(#samples).toBeGreaterThan(3) -- 한 프레임에 순간이동하지 않는다(회전 속도 한도)
				expect(gap(world)).toBeLessThanOrEqual(TOLERANCE)
				noProblems(world)
			end
		)

		t.test(
			"포신이 고저 한도에 걸려 더 못 돌면 작은 원이 한계 색이다(아직 한계로 도는 중에는 보통 색)",
			function()
				local mount = VehicleWeapons[CANNON].Mount
				local world = newWorld({ rate = true })
				local vehicle = board(world)
				run(world, vehicle, 0.5)
				lookAt(world, 0, 300, -80) -- 위로 아주 높이: 고각 한계(PitchMax)를 넘는 조준
				world.stepFrames(1, 0.05)
				expect(barrelColorIs(world, "Limited")).toBe(false) -- 아직 한계에 닿지 않았다
				expect(barrelColorIs(world, "Normal")).toBe(true)
				run(world, vehicle, 1.5)
				expect(vehicle:GetAttribute(PITCH)).toBeNear(mount.PitchMax, 1e-6)
				expect(barrelColorIs(world, "Limited")).toBe(true)
				expect(state(world).AimLimited).toBe(true)
				expect(gap(world)).toBeGreaterThan(TOLERANCE) -- 한계 색일 때는 목표에 닿지 못한 것
				-- 한계를 벗어난 목표로 돌아오면 다시 보통 → 조준 완료
				lookAt(world, 0, 0, -80)
				run(world, vehicle, 2)
				expect(barrelColorIs(world, "Aligned")).toBe(true)
			end
		)

		t.test("포탑 회전 한도가 없는 차량(즉시 회전)도 한계에서는 한계 색이다", function()
			local world = newWorld()
			board(world)
			lookAt(world, 0, 300, -80)
			world.stepFrames(4, 0.05)
			expect(barrelColorIs(world, "Limited")).toBe(true)
		end)

		t.test("작은 원이 화면 밖이면 가장자리 안쪽에 붙고 조준 완료가 아니다", function()
			local world = newWorld({ rate = true })
			local vehicle = board(world)
			run(world, vehicle, 0.5)
			lookAt(world, 200, 0, -80) -- 오른쪽 약 68도: 앞을 보는 포신은 화면 밖(왼쪽)
			world.stepFrames(1, 0.05)
			local barrel = circle(world, "BarrelCircle")
			expect(barrel.Position.XOffset).toBeGreaterThanOrEqual(GunReticleConfig.EdgeMargin)
			expect(barrel.Position.XOffset).toBeLessThan(CENTER_X)
			expect(barrelColorIs(world, "Normal")).toBe(true)
			expect(gap(world)).toBeGreaterThan(TOLERANCE)
		end)
	end)

	t.describe(
		"자유 시점(PC 우클릭): 카메라만 돌고 포탑·포신 목표는 마지막 목표 방향",
		function()
			t.test(
				"우클릭을 누르는 동안 카메라가 돌아도 새 Vehicle.Aim 이 없고 발사 방향도 얼린 방향이다",
				function()
					local world = newWorld()
					board(world)
					world.stepFrames(6, 0.05)
					click(world)
					local before = #aims(world)
					local frozenFire = fires(world)[1].args[2]
					expect(before).toBeGreaterThan(0)
					expect(state(world).FreeLook).toBe(false)

					world.input.press("MouseButton2")
					lookAt(world, 60, 0, -40) -- 카메라를 오른쪽으로 돌린다
					world.stepFrames(10, 0.05)
					expect(state(world).FreeLook).toBe(true)
					expect(#aims(world)).toBe(before) -- 카메라를 따라 새 조준을 보내지 않는다
					click(world)
					local held = fires(world)[2].args
					expect(held.n).toBe(4) -- 서버로 가는 인자는 평소와 똑같다(슬롯·방향·서버 시각·번호). 새 인자·새 리모트가 없다
					expect(dot(held[2], frozenFire)).toBeGreaterThan(0.999999) -- 발사 방향 = 얼린 방향
					noProblems(world)
				end
			)

			t.test(
				"우클릭을 떼면 다시 카메라를 따라가 새 조준을 보내고 발사 방향도 카메라 쪽이다",
				function()
					local world = newWorld()
					board(world)
					world.stepFrames(6, 0.05)
					click(world)
					local frozenFire = fires(world)[1].args[2]
					world.input.press("MouseButton2")
					lookAt(world, 60, 0, -40)
					world.stepFrames(6, 0.05)
					local during = #aims(world)
					world.input.release("MouseButton2")
					world.stepFrames(6, 0.05)
					expect(state(world).FreeLook).toBe(false)
					expect(#aims(world)).toBeGreaterThan(during)
					local list = aims(world)
					local yaw = yawOf(list[#list].args[1])
					expect(yaw > 55 and yaw < 70).toBe(true) -- 오른쪽(약 62도)을 향한다
					click(world)
					local direction = fires(world)[2].args[2]
					expect(dot(direction, frozenFire)).toBeLessThan(0.9) -- 얼린 방향이 아니다
					expect(yawOf(direction) > 55 and yawOf(direction) < 70).toBe(true)
					noProblems(world)
				end
			)

			t.test(
				"자유 시점 동안 작은 원은 얼린 방향에 남아 큰 원(카메라)에서 멀어지고 문구가 뜬다. 떼면 다시 겹친다",
				function()
					local world = newWorld()
					board(world)
					world.stepFrames(6, 0.05)
					expect(gap(world)).toBeLessThanOrEqual(TOLERANCE)
					expect(circle(world, "FreeLookLabel").Visible).toBe(false)
					world.input.press("MouseButton2")
					lookAt(world, 40, 0, -60)
					world.stepFrames(6, 0.05)
					expect(circle(world, "FreeLookLabel").Visible).toBe(true)
					expect(circle(world, "FreeLookLabel").Text).toBe(world.config.Strings.GunReticle.FreeLookLabel)
					expect(gap(world)).toBeGreaterThan(TOLERANCE * 5)
					expect(barrelColorIs(world, "Aligned")).toBe(false)
					world.input.release("MouseButton2")
					world.stepFrames(6, 0.05)
					expect(circle(world, "FreeLookLabel").Visible).toBe(false)
					expect(gap(world)).toBeLessThanOrEqual(TOLERANCE)
					expect(barrelColorIs(world, "Aligned")).toBe(true)
				end
			)

			t.test(
				"아직 목표에 못 닿은 포탑은 자유 시점 중에도 얼린(마지막) 목표로 계속 돈다 — 새 카메라 방향으로는 돌지 않는다",
				function()
					local world = newWorld({ rate = true })
					local vehicle = board(world)
					run(world, vehicle, 0.5)
					lookAt(world, 60, 0, -40) -- 오른쪽 62도 목표: 포탑이 돌기 시작한다
					run(world, vehicle, 0.2)
					local midYaw = vehicle:GetAttribute(YAW)
					expect(midYaw).toBeGreaterThan(1) -- 돌기 시작했다
					expect(midYaw).toBeLessThan(40) -- 아직 도착 전
					world.input.press("MouseButton2")
					lookAt(world, -60, 0, -40) -- 반대쪽으로 카메라를 돌린다
					run(world, vehicle, 2.5)
					local yaw = vehicle:GetAttribute(YAW)
					expect(yaw > 55 and yaw < 70).toBe(true) -- 마지막 목표(오른쪽)에 도착했고 카메라(왼쪽)를 따라가지 않았다
					world.input.release("MouseButton2")
					run(world, vehicle, 3)
					expect(vehicle:GetAttribute(YAW) < -55).toBe(true) -- 떼자 카메라(왼쪽)를 따라간다
					noProblems(world)
				end
			)

			t.test(
				"차량이 움직여도(차체가 돌아도) 얼린 목표는 월드 방향이라 포탑이 그 방향을 유지하도록 조준을 다시 계산한다",
				function()
					local world = newWorld()
					local vehicle = board(world)
					world.stepFrames(6, 0.05)
					world.input.press("MouseButton2")
					lookAt(world, 50, 0, -50)
					world.stepFrames(6, 0.05)
					local list = aims(world)
					local worldDirection = list[#list].args[1]
					world.setVehicleCFrame(
						vehicle,
						vehicle.PrimaryPart.CFrame * MapWorld.CFrame.Angles(0, math.rad(30), 0)
					) -- 차체가 30도 왼쪽으로 돈다
					world.stepFrames(6, 0.05)
					list = aims(world)
					expect(dot(list[#list].args[1], worldDirection)).toBeGreaterThan(0.99) -- 서버로 가는 조준은 여전히 같은 월드 방향
					expect(state(world).FreeLook).toBe(true)
				end
			)

			t.test(
				"우클릭을 눌러도 채팅(텍스트 칸) 입력 중이거나 F8 도구가 입력을 쓰는 중이면 자유 시점이 아니다",
				function()
					local world = newWorld()
					board(world)
					world.stepFrames(4, 0.05)
					world.input.focusTextBox({})
					world.input.press("MouseButton2")
					world.stepFrames(2, 0.05)
					expect(state(world).FreeLook).toBe(false)
					world.input.release("MouseButton2")
					world.input.focusTextBox(nil)
					world.setAttr(Names.Attr.DevToolsInputActive, true)
					world.input.press("MouseButton2")
					world.stepFrames(2, 0.05)
					expect(state(world).FreeLook).toBe(false)
				end
			)

			t.test(
				"얼린 채 내리면 다음 탑승에서는 새로 시작한다(얼린 시선이 남지 않는다)",
				function()
					local world = newWorld()
					board(world)
					world.stepFrames(4, 0.05)
					world.input.press("MouseButton2")
					lookAt(world, 60, 0, -40)
					world.stepFrames(4, 0.05)
					expect(state(world).FreeLook).toBe(true)
					world.unseatLocal()
					world.stepFrames(2, 0.05)
					expect(state(world).FreeLook).toBe(false)
					world.input.release("MouseButton2")
					board(world)
					world.stepFrames(4, 0.05)
					expect(state(world).FreeLook).toBe(false)
					expect(gap(world)).toBeLessThanOrEqual(TOLERANCE) -- 카메라(오른쪽)를 그대로 따라간다
				end
			)

			t.test(
				"함선·장갑차에서는 우클릭을 눌러도 자유 시점이 아니라 조준이 카메라를 그대로 따라간다",
				function()
					for _, id in { APC_ID, "Mil_Destroyer_T1" } do
						local world = newWorld()
						board(world, id)
						world.stepFrames(6, 0.05)
						local before = #aims(world)
						world.input.press("MouseButton2")
						lookAt(world, 60, 0, -40)
						world.stepFrames(8, 0.05)
						expect(state(world).FreeLook).toBe(false)
						expect(#aims(world)).toBeGreaterThan(before) -- 카메라를 따라 새 조준을 보낸다
						local list = aims(world)
						local yaw = yawOf(list[#list].args[1])
						expect(yaw > 40).toBe(true)
						noProblems(world)
					end
				end
			)

			t.test(
				"헬기·전투기에서는 우클릭이 자유 시점이 아니다(기존 우클릭 동작은 건드리지 않는다)",
				function()
					for _, id in { "Mil_Heli_T1", "Mil_Fighter_T1" } do
						local world = newWorld()
						board(world, id)
						world.stepFrames(4, 0.05)
						world.input.press("MouseButton2")
						world.stepFrames(4, 0.05)
						expect(state(world).FreeLook).toBe(false)
						expect(state(world).Reticle).toBe(false)
						noProblems(world)
					end
				end
			)
		end
	)

	t.describe(
		"정밀 조준(확대)은 Shift 이고 우클릭은 자유 시점 전용이다(전차·자주포)",
		function()
			t.test(
				"DesktopControlController 는 지상 차량의 확대를 우클릭이 아니라 Shift 로 판정한다",
				function()
					local source = t.readFile("src/client/Controllers/DesktopControlController.luau")
					-- 확대(aimPressed): 항공기는 우클릭, 그 외(전차·자주포 포함)는 ScopeKey·ScopeAlternateKey(Shift)
					expect(
						string.find(source, "then Input:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)", 1, true)
							~= nil
					).toBe(true)
					expect(string.find(source, "else Input:IsKeyDown(Enum.KeyCode[cfg.ScopeKey])", 1, true) ~= nil).toBe(
						true
					)
					expect(string.find(source, "local aimPressed = if aircraft", 1, true) ~= nil).toBe(true)
					local desktop = t.load("shared/Config/DesktopControls")
					expect(desktop.ScopeKey).toBe("LeftShift")
					expect(desktop.ScopeAlternateKey).toBe("RightShift")
				end
			)
		end
	)

	t.describe("모바일 '자유 시점' 버튼(누르는 동안): PC 우클릭과 같은 동작", function()
		local function mobileWorld()
			return newWorld({ touchOnly = true, screen = { 667, 375 } })
		end

		t.test("버튼은 터치에서 전차·자주포 운전석에만 보이고 PC 에는 없다", function()
			local world = mobileWorld()
			expect(circle(world, "FreeLookButton").Visible).toBe(false)
			board(world)
			world.stepFrames(3, 0.05)
			local button = circle(world, "FreeLookButton")
			expect(button.Visible).toBe(true)
			expect(button.Text).toBe(world.config.Strings.GunReticle.FreeLookButton)
			world.unseatLocal()
			world.stepFrames(2, 0.05)
			expect(circle(world, "FreeLookButton").Visible).toBe(false)
			board(world, APC_ID)
			world.stepFrames(3, 0.05)
			expect(circle(world, "FreeLookButton").Visible).toBe(false)

			local pc = newWorld()
			board(pc)
			pc.stepFrames(3, 0.05)
			expect(circle(pc, "FreeLookButton").Visible).toBe(false)
		end)

		t.test(
			"버튼 자리는 HudLayout 이 정한 GunFreeLook.FreeLook 자리와 같고 44px 이상이다",
			function()
				local world = mobileWorld()
				board(world)
				world.stepFrames(3, 0.05)
				local button = circle(world, "FreeLookButton")
				local ctx, HudLayout = HudCtx.new(t)
				local scene
				for _, candidate in Hud.Scenes do
					if candidate.Id == "MilitaryGroundVehicle" then
						scene = candidate
					end
				end
				local screen = { W = 667, H = 375, Touch = true }
				local scale = Platform.Mobile.UiScale
				local expected
				for _, element in HudLayout.collect(ctx, scene.Groups, screen) do
					if element.Id == "GunFreeLook.FreeLook" then
						expected = element.Rect
					end
				end
				expect(expected).never.toBeNil()
				expect(button.Position.XOffset).toBeNear(expected.x * scale, 1e-6)
				expect(button.Position.YOffset).toBeNear(expected.y * scale, 1e-6)
				expect(button.Size.XOffset).toBeNear(expected.w * scale, 1e-6)
				expect(button.Size.YOffset).toBeNear(expected.h * scale, 1e-6)
				expect(math.min(button.Size.XOffset, button.Size.YOffset)).toBeGreaterThanOrEqual(Hud.MinButtonPx)
			end
		)

		t.test(
			"버튼을 누르는 동안 카메라가 돌아도 포탑·포신 목표와 발사 방향은 그대로, 떼면 카메라를 따라간다",
			function()
				local world = mobileWorld()
				board(world)
				world.stepFrames(6, 0.05)
				click(world)
				local before = #aims(world)
				local frozenFire = fires(world)[1].args[2]
				local button = circle(world, "FreeLookButton")
				local input = world.pressButton(button)
				expect(state(world).FreeLook).toBe(false) -- 다음 프레임부터(누른 순간 직전 시선을 붙잡는다)
				lookAt(world, 60, 0, -40)
				world.stepFrames(8, 0.05)
				expect(state(world).FreeLook).toBe(true)
				expect(circle(world, "FreeLookLabel").Visible).toBe(true)
				expect(#aims(world)).toBe(before)
				click(world)
				expect(dot(fires(world)[2].args[2], frozenFire)).toBeGreaterThan(0.999999)
				world.releaseButton(button, input)
				world.stepFrames(8, 0.05)
				expect(state(world).FreeLook).toBe(false)
				expect(#aims(world)).toBeGreaterThan(before)
				click(world)
				expect(dot(fires(world)[3].args[2], frozenFire)).toBeLessThan(0.9)
				noProblems(world)
			end
		)

		t.test(
			"버튼을 누른 채 내리면 자유 시점이 풀린다(다음 탑승에 남지 않는다)",
			function()
				local world = mobileWorld()
				board(world)
				world.stepFrames(4, 0.05)
				world.pressButton(circle(world, "FreeLookButton"))
				world.stepFrames(3, 0.05)
				expect(state(world).FreeLook).toBe(true)
				world.unseatLocal()
				world.stepFrames(3, 0.05)
				expect(state(world).FreeLook).toBe(false)
				board(world)
				world.stepFrames(4, 0.05)
				expect(state(world).FreeLook).toBe(false)
			end
		)
	end)

	t.describe("성능: 포신 탄도 레이캐스트는 멈춰 있으면 다시 쏘지 않는다", function()
		t.test(
			"포신·차체·목표가 그대로면 프레임마다 시선 레이캐스트 1번뿐이고 탄도 검사는 ProbeRefreshSeconds 마다",
			function()
				local world = newWorld()
				board(world)
				world.stepFrames(6, 0.05)
				local before = #world.raycastCalls
				world.stepFrames(8, 0.05) -- 0.4초
				local used = #world.raycastCalls - before
				-- 캐시가 없으면 한 프레임에 탄도 검사(약 10회)까지 쏴 80회를 넘는다. 캐시가 있으면 시선 8회 + 탄도 검사 많아야 한 번.
				expect(used).toBeLessThanOrEqual(8 * 2 + 12)
				-- 포신이 움직이면(목표를 바꾸면) 다시 쏜다
				world.clearRaycastCalls()
				lookAt(world, 40, 0, -60)
				world.stepFrames(1, 0.05)
				expect(#world.raycastCalls).toBeGreaterThan(3)
				expect(gap(world)).toBeLessThanOrEqual(TOLERANCE) -- 새 포신 각도의 탄도 결과(캐시가 아님)로 겹친다
			end
		)
	end)

	t.describe("서버·정리", function()
		t.test(
			"자유 시점이 새 리모트·새 인자를 만들지 않는다: 보내는 것은 기존 Vehicle.Aim(방향 하나)·Vehicle.Fire(4개 인자)뿐",
			function()
				local world = newWorld()
				board(world)
				world.stepFrames(6, 0.05)
				world.input.press("MouseButton2")
				lookAt(world, 60, 0, -40)
				world.stepFrames(6, 0.05)
				click(world)
				world.input.release("MouseButton2")
				world.stepFrames(6, 0.05)
				click(world)
				for _, record in aims(world) do
					expect(record.args.n).toBe(1)
				end
				for _, record in fires(world) do
					expect(record.args.n).toBe(4)
				end
			end
		)

		t.test("Heartbeat 연결은 여전히 하나이고 내리면 풀린다", function()
			local world = newWorld()
			board(world)
			expect(world.heartbeatCount()).toBe(1)
			world.input.press("MouseButton2")
			world.stepFrames(3, 0.05)
			expect(world.heartbeatCount()).toBe(1)
			world.unseatLocal()
			world.stepFrames(20, 0.05) -- 내린 차량의 포탑이 서버 각도로 돌아오는 동안만 Heartbeat 가 남는다
			expect(world.heartbeatCount()).toBe(0)
		end)

		t.test(
			"Config.GunReticle 를 끄면(Enabled = false) 원도 자유 시점도 없고 조준은 예전과 같다",
			function()
				local world = newWorld({
					config = function(config)
						config.GunReticle.Enabled = false
					end,
				})
				board(world)
				world.stepFrames(4, 0.05)
				expect(state(world).Reticle).toBe(false)
				world.input.press("MouseButton2")
				lookAt(world, 60, 0, -40)
				world.stepFrames(6, 0.05)
				expect(state(world).FreeLook).toBe(false)
				local list = aims(world)
				expect(yawOf(list[#list].args[1]) > 55).toBe(true) -- 카메라를 따라간다
			end
		)
	end)
end
