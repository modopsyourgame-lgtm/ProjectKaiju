--!nonstrict
-- 6b단계 차량 무기 입력·조준·예측(Controllers/VehicleWeaponController) 시뮬레이션 스펙. 계약: docs/stages/stage-6b.md §3.7·§9.2.
-- 사양: "서버 권한: 데미지는 서버에서만 확정"(클라이언트는 발사 의도만 보낸다) · "승객은 사격하지 않는다" · "PC·모바일 모두 지원".
-- 진짜 컨트롤러·순수 규칙(Projectile·VehicleWeapon·WeaponRules)을 ClientWorld(opts.projectile)의 가짜 Roblox 세계에서 실행한다.
-- 확인하는 것: 운전석에서만 활성(승객·무기 없는 차량·일반 좌석은 비활성)·좌클릭 연사(Auto)/클릭(Semi)·R 재장전·채팅/처리된 입력 무시·Vehicle.Fire 인자(방향 = 고각 보정·포탑 한계 안·seq 단조·서버 시각)·
--   탄창 예측과 서버 스냅샷 정정(LastFireSeq)·낡은/다른 차량 스냅샷 버림·상태 조회 재시도·Vehicle.Aim 전송 간격·로컬 투사체·내리면 입력 끔·Heartbeat 해제.
-- 확인하지 못하는 것: 실제 마우스·터치·카메라 감각·실제 서버 거절 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Projectile = t.load("shared/Logic/Projectile")
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local ProjectileConfig = t.load("shared/Config/Projectile")

	local TANK_ID, LAUNCHER_ID, CIVILIAN_ID = "Mil_Tank_T1", "Mil_MissileLauncher_T1", "Civ_Vehicle_1"
	local CANNON, MISSILE = Names.VehicleWeapon.TankCannon, Names.VehicleWeapon.MissileLauncher
	local FIRE, RELOAD, AIM = Names.Remote.VehicleFire, Names.Remote.VehicleReload, Names.Remote.VehicleAim
	local GET_STATE = Names.Remote.VehicleWeaponGetState
	local CLIENT = ProjectileConfig.Client
	local EQUIP_WAIT = 0.6 -- 장착 대기(EquipTime 0.5) 뒤

	local function newWorld(o)
		o = o or {}
		local controllers = { "VehicleWeaponController" }
		if o.withProjectile then
			table.insert(controllers, 1, "ProjectileController")
		end
		local world = ClientWorld.new({
			controllers = controllers,
			projectile = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
			config = function(config)
				if not o.withPreparation then
					config.FirePreparation.Vehicles[LAUNCHER_ID] = nil
				end
				if o.config then
					o.config(config)
				end
			end,
		})
		world.player.UserId = 7
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 4, 0) })
		world.addGround(0)
		world.aimCameraAt(Vector3.new(0, 0, -80), Vector3.new(0, 10, 0))
		world.boot()
		return world
	end

	-- 시험이 직접 정한 서버 응답(world.setWeaponSnapshot)을 board 가 덮어쓰지 않게 한다
	local function keep(world, value)
		world.keepSnapshot = true
		world.setWeaponSnapshot(value)
	end

	-- 차량에 앉는다(기본: 전차 운전석). 돌려주는 값: 모델, 좌석 표
	local function board(world, vehicleId, o)
		o = o or {}
		local id = vehicleId or TANK_ID
		-- 서버 흉내: 지금 타는 차량의 무기 상태를 돌려준다(기본 응답은 전차 것이라 차량마다 맞춘다)
		if not world.keepSnapshot then
			world.setWeaponSnapshot(function()
				return world.weaponSnapshot({ VehicleId = id })
			end)
		end
		return world.addDrivenVehicle(id, { position = Vector3.new(0, 3, 0), seat = o.seat })
	end

	local function controller(world)
		return world.controllers.VehicleWeaponController
	end

	local function fires(world)
		return world.firedServer(FIRE)
	end

	local function near(vector, x, y, z, epsilon)
		expect(vector.X).toBeNear(x, epsilon or 1e-6)
		expect(vector.Y).toBeNear(y, epsilon or 1e-6)
		expect(vector.Z).toBeNear(z, epsilon or 1e-6)
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	-- 장착 대기가 끝나게 시간을 흘린 뒤 마우스를 눌렀다 뗀다
	local function click(world)
		world.mouse1Down()
		world.mouse1Up()
	end

	t.test(
		"준비 전에는 발사 요청이 없고 준비 후에도 로컬 직진 탄은 만들지 않는다",
		function()
			local world = newWorld({ withProjectile = true, withPreparation = true })
			local launcher = board(world, LAUNCHER_ID)
			world.step(EQUIP_WAIT)
			click(world)
			expect(#fires(world)).toBe(0)
			launcher:SetAttribute("DeploymentState", "Deployed")
			click(world)
			expect(#fires(world)).toBe(1)
			expect(fires(world)[1].args[5]).toBe("Pointer")
			expect(world.controllers.ProjectileController.getLiveCount()).toBe(0)
			noProblems(world)
		end
	)

	t.describe("활성 조건: 운전석 + 무기 있는 차량일 때만", function()
		t.test(
			"처음에는 비활성이고 Heartbeat 가 없다. 운전석에 앉으면 활성(Heartbeat 하나), 내리면 다시 꺼진다",
			function()
				local world = newWorld()
				expect(controller(world).getState().Active).toBe(false)
				expect(world.heartbeatCount()).toBe(0)
				board(world)
				expect(controller(world).getState().Active).toBe(true)
				expect(world.heartbeatCount()).toBe(1)
				world.unseatLocal()
				expect(controller(world).getState().Active).toBe(false)
				expect(world.heartbeatCount()).toBe(0)
				noProblems(world)
			end
		)

		t.test(
			"승객석은 비활성(DriverOnly): 클릭해도 R 을 눌러도 아무것도 보내지 않는다",
			function()
				local world = newWorld()
				board(world, TANK_ID, { seat = "SeatP1" })
				expect(controller(world).getState().Active).toBe(false)
				world.step(EQUIP_WAIT)
				click(world)
				world.input.tap("R")
				expect(#fires(world)).toBe(0)
				expect(#world.firedServer(RELOAD)).toBe(0)
				expect(#world.requestsTo(GET_STATE)).toBe(0)
			end
		)

		t.test("승객 사격 허용 설정(DriverOnly = false)이면 승객석도 활성이다", function()
			local world = newWorld({
				config = function(config)
					config.Projectile.Vehicle.DriverOnly = false
				end,
			})
			board(world, TANK_ID, { seat = "SeatP1" })
			expect(controller(world).getState().Active).toBe(true)
			world.step(EQUIP_WAIT)
			click(world)
			expect(#fires(world)).toBe(1)
		end)

		t.test(
			"무기 없는 차량(민간)과 Tag.Vehicle 이 없는 좌석은 운전석이어도 비활성이다",
			function()
				local world = newWorld()
				board(world, CIVILIAN_ID)
				expect(controller(world).getState().Active).toBe(false)
				world.unseatLocal()
				local _, seats = world.addVehicleModel(TANK_ID, { tagged = false, position = Vector3.new(50, 3, 0) })
				world.seatLocal(seats.SeatDriver)
				expect(controller(world).getState().Active).toBe(false)
				world.step(EQUIP_WAIT)
				click(world)
				expect(#fires(world)).toBe(0)
				expect(world.heartbeatCount()).toBe(0)
			end
		)

		t.test(
			"이미 앉아 있는 채로 Init 해도(접속 직후) 첫 상태 조회는 Start 에서 한다",
			function()
				local world = ClientWorld.new({ controllers = { "VehicleWeaponController" }, projectile = true })
				world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 4, 0) })
				world.addDrivenVehicle(TANK_ID, { position = Vector3.new(0, 3, 0) })
				world.init()
				expect(controller(world).getState().Active).toBe(true)
				expect(#world.requestsTo(GET_STATE)).toBe(0)
				world.start()
				expect(#world.requestsTo(GET_STATE)).toBe(1)
				expect(controller(world).getState().Mag).toBe(VehicleWeapons[CANNON].MagazineSize)
			end
		)

		t.test(
			"다른 차량으로 갈아타면 새 무기로 다시 활성이 되고 새 상태를 조회한다",
			function()
				local world = newWorld()
				board(world)
				expect(#world.requestsTo(GET_STATE)).toBe(1)
				world.unseatLocal()
				board(world, LAUNCHER_ID)
				expect(controller(world).getState().Active).toBe(true)
				expect(#world.requestsTo(GET_STATE)).toBe(2)
				expect(controller(world).getState().Mag).toBe(VehicleWeapons[MISSILE].MagazineSize)
			end
		)
	end)

	t.describe("Vehicle.Fire: 좌클릭 = 발사 의도(슬롯·방향·서버 시각·발사 번호)", function()
		t.test(
			"인자 = (1, 단위 방향, 지금 서버 시각, 1)이고 원점·탄속·피해는 보내지 않는다",
			function()
				local world = newWorld()
				board(world)
				world.step(EQUIP_WAIT)
				click(world)
				local list = fires(world)
				expect(#list).toBe(1)
				local args = list[1].args
				expect(args.n).toBe(4)
				expect(args[1]).toBe(1)
				expect(args[2].Magnitude).toBeNear(1, 1e-9)
				expect(args[3]).toBeNear(world.serverTime(), 1e-9)
				expect(args[4]).toBe(1)
				noProblems(world)
			end
		)

		t.test(
			"방향 = 직선(D-397 전차포): 보낸 방향이 화면 가운데가 가리킨 바닥 점으로 곧장 향하고(고각 보정 없음) 중력 낙하가 없다",
			function()
				local world = newWorld({ withProjectile = true })
				local body = board(world).PrimaryPart
				world.step(EQUIP_WAIT)
				click(world)
				local direction = fires(world)[1].args[2]
				local p = VehicleWeapons[CANNON].Projectile
				local mount = VehicleWeapons[CANNON].Mount
				expect(p.Gravity).toBe(0) -- 전차포는 직선 군(Config.Ballistics): 낙하를 고각 보정으로 메우지 않는다
				-- 포구 = 차체 + (PivotOffset + 방향 × MuzzleLength) (차체가 회전하지 않았다)
				local muzzle = body.CFrame.Position
					+ Vector3.new(mount.PivotOffset[1], mount.PivotOffset[2], mount.PivotOffset[3])
					+ direction * mount.MuzzleLength
				local target = Vector3.new(0, 0, -80)
				local flightSeconds = (target.Z - muzzle.Z) / (direction.Z * p.Speed)
				local spec = {
					Origin = { x = muzzle.X, y = muzzle.Y, z = muzzle.Z },
					Velocity = { x = direction.X * p.Speed, y = direction.Y * p.Speed, z = direction.Z * p.Speed },
					Gravity = 0,
					Lifetime = p.Lifetime,
					MaxRange = p.MaxRange,
					Explosion = { Radius = 0, FullRadius = 0, EdgeRatio = 0, Damage = 0 },
				}
				local landing = Projectile.positionAt(spec, flightSeconds)
				expect(landing.y).toBeNear(target.Y, 0.01)
				expect(landing.x).toBeNear(target.X, 0.01)
				-- 곧장 겨눈다: 보낸 방향 = 포구에서 조준점까지의 단위 방향(위아래 각도 포함)
				local straight = (target - muzzle).Unit
				expect(direction.X).toBeNear(straight.X, 1e-6)
				expect(direction.Y).toBeNear(straight.Y, 1e-6)
				expect(direction.Z).toBeNear(straight.Z, 1e-6)
			end
		)

		-- 승객 캐릭터(workspace 의 별도 Model + Humanoid + 몸통 파트, 레이캐스트 표적). seat 가 있으면 그 좌석에 앉힌다(Humanoid.SeatPart·Seat.Occupant).
		local function addPassenger(world, position, seat)
			local model = world.newInstance("Model")
			model.Name = "Passenger"
			local torso = world.newInstance("Part")
			torso.Name = "Torso"
			torso.Size = Vector3.new(2, 2, 2)
			torso.CFrame = MapWorld.CFrame.new(position)
			torso.Anchored = true
			torso.Parent = model
			local humanoid = world.newInstance("Humanoid")
			humanoid.Name = "Humanoid"
			humanoid.Parent = model
			model.Parent = world.workspace
			world.addTarget(torso)
			if seat ~= nil then
				humanoid.SeatPart = seat
				seat.Occupant = humanoid
			end
			return model
		end

		t.test(
			"같은 차량 승객 캐릭터는 조준 레이에서 제외한다: 승객이 화면 가운데를 가려도 보낸 방향은 승객이 없을 때와 같다",
			function()
				local reference = newWorld()
				board(reference)
				reference.step(EQUIP_WAIT)
				click(reference)
				local expected = fires(reference)[1].args[2]

				local world = newWorld()
				local _, seats = board(world)
				-- 카메라(0,10,0) → 목표(0,0,-80) 레이가 지나는 자리에 승객 몸통(카메라에서 약 4 스터드)
				local passenger = addPassenger(world, Vector3.new(0, 9.5, -4), seats.SeatP1)
				world.step(EQUIP_WAIT)
				click(world)
				local direction = fires(world)[1].args[2]
				near(direction, expected.X, expected.Y, expected.Z, 1e-9)
				local call = world.raycastCalls[#world.raycastCalls]
				expect(table.find(call.Filter, passenger)).never.toBeNil()
				expect(call.Hit.Instance.Name).toBe("Ground") -- 승객이 아니라 바닥 점을 맞혔다
				noProblems(world)
			end
		)

		t.test(
			"이 차량에 앉지 않은 캐릭터는 제외하지 않는다(바깥 사람은 가리는 물체다)",
			function()
				local world = newWorld()
				board(world)
				local stranger = addPassenger(world, Vector3.new(0, 9.5, -4), nil)
				world.step(EQUIP_WAIT)
				click(world)
				local call = world.raycastCalls[#world.raycastCalls]
				expect(table.find(call.Filter, stranger)).toBeNil()
				expect(call.Hit.Instance.Name).toBe("Torso")
			end
		)

		t.test(
			"포탑 가동 범위 밖을 보면 한계 안으로 자른 방향을 보낸다(미사일 발사대: 방위 ±60)",
			function()
				local world = newWorld()
				board(world, LAUNCHER_ID)
				world.aimCameraAt(Vector3.new(0, 0, 80), Vector3.new(0, 10, 0)) -- 차체 뒤쪽
				world.step(EQUIP_WAIT)
				click(world)
				local direction = fires(world)[1].args[2]
				local yaw, pitch = VehicleWeapon.anglesOf({ x = direction.X, y = direction.Y, z = direction.Z })
				local mount = VehicleWeapons[MISSILE].Mount
				expect(math.abs(yaw) <= mount.YawMax + 1e-6).toBe(true)
				expect(pitch >= mount.PitchMin - 1e-6 and pitch <= mount.PitchMax + 1e-6).toBe(true)
				expect(controller(world).getState().AimLimited).toBe(true)
				expect(world.get("VehicleWeaponHud", "LimitLabel").Visible).toBe(true)
			end
		)

		t.test(
			"차체가 돌아 있어도(요 90°) 차체 기준으로 자르고 월드 방향으로 보낸다",
			function()
				local world = newWorld()
				local model = board(world, LAUNCHER_ID)
				world.setVehicleCFrame(
					model,
					MapWorld.CFrame.new(0, 3, 0) * MapWorld.CFrame.Angles(0, math.rad(-90), 0)
				) -- 앞 = +X
				world.aimCameraAt(Vector3.new(80, 0, 0), Vector3.new(0, 10, 0))
				world.step(EQUIP_WAIT)
				click(world)
				local direction = fires(world)[1].args[2]
				expect(direction.X).toBeGreaterThan(0.9) -- 한계 안(차체 앞) → 자르지 않았다
				expect(controller(world).getState().AimLimited).toBe(false)
			end
		)

		t.test("발사 번호(seq)는 1 부터 하나씩 늘고 내렸다 다시 타도 이어진다", function()
			local world = newWorld({
				config = function(config)
					config.VehicleWeapons.VWpn_Missile_T1.RoundsPerMinute = 6000
					config.VehicleWeapons.VWpn_Missile_T1.EquipTime = 0
				end,
			})
			board(world, LAUNCHER_ID)
			world.mouse1Down()
			world.stepFrames(3, 0.1)
			world.mouse1Up()
			local first = fires(world)
			expect(#first).toBeGreaterThan(2)
			for index, record in first do
				expect(record.args[4]).toBe(index)
			end
			world.unseatLocal()
			board(world, LAUNCHER_ID)
			world.stepFrames(1, 0.1)
			click(world)
			local all = fires(world)
			expect(all[#all].args[4]).toBe(#first + 1)
		end)
	end)

	t.describe("발사 방식: Auto 는 누르고 있는 동안, Semi 는 클릭마다 한 번", function()
		t.test("Auto(미사일): 누르고 있으면 발사 간격마다 이어서 쏘고 떼면 멈춘다", function()
			local world = newWorld()
			board(world, LAUNCHER_ID)
			world.step(EQUIP_WAIT)
			world.mouse1Down()
			world.stepFrames(30, 0.1) -- 3 초
			world.mouse1Up()
			local count = #fires(world)
			local interval = 60 / VehicleWeapons[MISSILE].RoundsPerMinute
			expect(count).toBe(math.floor(3 / interval) + 1) -- 누른 순간 + 간격마다
			for index = 2, count do
				local gap = fires(world)[index].time - fires(world)[index - 1].time
				expect(gap >= interval - 1e-9).toBe(true) -- 예측이 서버보다 먼저 쏘지 않는다(FireTolerance 0)
			end
			world.stepFrames(30, 0.1)
			expect(#fires(world)).toBe(count) -- 뗀 뒤로는 더 나가지 않는다
		end)

		t.test("F8에서 차량 무기 연사와 마우스·HUD 발사 입력을 차단한다", function()
			local world = newWorld()
			board(world, LAUNCHER_ID)
			world.step(EQUIP_WAIT)
			world.mouse1Down()
			expect(#fires(world)).toBe(1)
			world.player:SetAttribute(Names.Attr.DevToolsInputActive, true)
			world.stepFrames(30, 0.1)
			world.player:SetAttribute(Names.Attr.DevToolsInputActive, nil)
			world.stepFrames(30, 0.1)
			expect(#fires(world)).toBe(1)
			world.mouse1Up()
			world.player:SetAttribute(Names.Attr.DevToolsInputActive, true)
			click(world)
			controller(world).setFiring(true)
			expect(#fires(world)).toBe(1)
			world.player:SetAttribute(Names.Attr.DevToolsInputActive, nil)
			click(world)
			expect(#fires(world)).toBe(2)
		end)

		t.test(
			"Semi(전차 포): 누르고 있어도 한 발만, 간격이 지난 뒤 다시 클릭하면 또 한 발",
			function()
				local world = newWorld()
				board(world)
				world.step(EQUIP_WAIT)
				world.mouse1Down()
				world.stepFrames(30, 0.1)
				world.mouse1Up()
				expect(#fires(world)).toBe(1)
				world.step(60 / VehicleWeapons[CANNON].RoundsPerMinute)
				click(world)
				expect(#fires(world)).toBe(2)
			end
		)

		t.test(
			"발사 간격 안의 클릭·장착 대기 중의 클릭은 보내지 않는다(예측이 서버보다 엄격하다)",
			function()
				local world = newWorld()
				board(world)
				click(world) -- 장착 대기(EquipTime) 중
				expect(#fires(world)).toBe(0)
				world.step(EQUIP_WAIT)
				click(world)
				click(world) -- 4 초 간격 안
				expect(#fires(world)).toBe(1)
			end
		)

		t.test(
			"탄창이 비면 쏘지 않고, 자동 재장전을 예측해 재장전 요청은 보내지 않는다(서버도 스스로 한다)",
			function()
				local world = newWorld({
					config = function(config)
						config.VehicleWeapons.VWpn_TankCannon_T1.RoundsPerMinute = 6000
						config.VehicleWeapons.VWpn_TankCannon_T1.MagazineSize = 2
						config.VehicleWeapons.VWpn_TankCannon_T1.EquipTime = 0
					end,
				})
				board(world)
				for _ = 1, 3 do
					click(world)
					world.step(0.1)
				end
				expect(#fires(world)).toBe(2) -- 탄창 2 발
				expect(#world.firedServer(RELOAD)).toBe(0) -- 자동 재장전은 서버가 시작한다
				expect(world.get("VehicleWeaponHud", "Status").Text).toBe(world.config.Strings.VehicleWeapon.Reloading)
			end
		)
	end)

	t.describe("입력 차단: 채팅·처리된 입력·UI 위", function()
		t.test(
			"텍스트 칸(채팅)에 포커스가 있거나 gameProcessed 이면 발사·재장전을 무시한다",
			function()
				local world = newWorld()
				board(world)
				world.step(EQUIP_WAIT)
				world.input.focusTextBox(world.newInstance("TextBox"))
				click(world)
				world.input.tap("R")
				world.input.focusTextBox(nil)
				world.input.press("MouseButton1", true) -- 다른 UI 가 처리한 입력
				world.input.release("MouseButton1", true)
				expect(#fires(world)).toBe(0)
				click(world)
				expect(#fires(world)).toBe(1)
			end
		)

		t.test(
			"연사 도중 채팅 칸에 포커스가 가면 연사를 멈춘다(떼는 입력은 막지 않는다)",
			function()
				local world = newWorld()
				board(world, LAUNCHER_ID)
				world.step(EQUIP_WAIT)
				world.mouse1Down()
				world.stepFrames(2, 0.1)
				local before = #fires(world)
				world.input.focusTextBox(world.newInstance("TextBox"))
				world.stepFrames(30, 0.1)
				expect(#fires(world)).toBe(before)
				expect(controller(world).getState().Firing).toBe(false)
			end
		)

		t.test("내리면 입력을 끄고(발사·재장전 없음) Heartbeat 도 푼다", function()
			local world = newWorld()
			board(world, LAUNCHER_ID)
			world.step(EQUIP_WAIT)
			world.mouse1Down()
			world.stepFrames(2, 0.1)
			world.unseatLocal()
			local before = #fires(world)
			world.stepFrames(10, 0.1)
			world.mouse1Up()
			click(world)
			world.input.tap("R")
			expect(#fires(world)).toBe(before)
			expect(#world.firedServer(RELOAD)).toBe(0)
			expect(world.heartbeatCount()).toBe(0)
			expect(controller(world).getState().Firing).toBe(false)
		end)
	end)

	t.describe("재장전: R 키", function()
		t.test(
			"탄창이 덜 찼으면 Vehicle.Reload(1)을 한 번 보내고 재장전 중에는 다시 보내지 않는다",
			function()
				local world = newWorld()
				board(world)
				world.step(EQUIP_WAIT)
				world.input.tap("R") -- 가득 찼다: 보내지 않는다
				expect(#world.firedServer(RELOAD)).toBe(0)
				click(world)
				world.input.tap("R")
				world.input.tap("R")
				local list = world.firedServer(RELOAD)
				expect(#list).toBe(1)
				expect(list[1].args[1]).toBe(1)
				expect(list[1].args.n).toBe(1)
			end
		)

		t.test(
			"재장전 시간이 지나면 예측으로 탄창이 다시 찬다(서버 스냅샷 전에도)",
			function()
				local world = newWorld()
				board(world)
				world.step(EQUIP_WAIT)
				click(world)
				expect(controller(world).getState().Mag).toBe(VehicleWeapons[CANNON].MagazineSize - 1)
				world.input.tap("R")
				world.step(VehicleWeapons[CANNON].ReloadTime + 0.2)
				expect(controller(world).getState().Mag).toBe(VehicleWeapons[CANNON].MagazineSize)
				expect(controller(world).getState().Reserve).toBe(VehicleWeapons[CANNON].ReserveAmmo - 1)
			end
		)

		t.test("예비 탄이 없으면 재장전 요청을 보내지 않는다", function()
			local world = newWorld()
			keep(world, function()
				return world.weaponSnapshot({ Slots = { { Mag = 2, Reserve = 0 } } })
			end)
			board(world)
			world.step(EQUIP_WAIT)
			world.input.tap("R")
			expect(#world.firedServer(RELOAD)).toBe(0)
		end)
	end)

	t.describe("탄창 예측과 서버 스냅샷 정정(LastFireSeq)", function()
		local function rapidMissile()
			return newWorld({
				config = function(config)
					config.VehicleWeapons.VWpn_Missile_T1.RoundsPerMinute = 6000
					config.VehicleWeapons.VWpn_Missile_T1.EquipTime = 0
				end,
			})
		end

		local function snapshot(world, seq, lastFireSeq, mag, extra)
			local snap = world.weaponSnapshot({
				Seq = seq,
				VehicleId = LAUNCHER_ID,
				LastFireSeq = lastFireSeq,
				Slots = { { Mag = mag } },
			})
			for key, value in extra or {} do
				snap[key] = value
			end
			world.sendWeaponState(snap)
		end

		t.test(
			"표시 탄창 = 서버 탄창 - LastFireSeq 이후 미확인 발사(서버가 거절한 발사도 번호는 소비된다)",
			function()
				local world = rapidMissile()
				board(world, LAUNCHER_ID)
				world.mouse1Down()
				world.stepFrames(2, 0.1)
				world.mouse1Up()
				local shots = #fires(world)
				expect(shots).toBeGreaterThan(1)
				local full = VehicleWeapons[MISSILE].MagazineSize
				expect(controller(world).getState().Mag).toBe(full - shots)
				-- 서버가 아직 하나도 처리 확인하지 않았다: 서버 탄창 가득 - 미확인 shots
				snapshot(world, 100, 0, full)
				expect(controller(world).getState().Mag).toBe(full - shots)
				-- 하나 처리: 서버 탄창 full - 1, 미확인 shots - 1 → 같은 표시
				snapshot(world, 101, 1, full - 1)
				expect(controller(world).getState().Mag).toBe(full - shots)
				-- 전부 처리 확인
				snapshot(world, 102, shots, full - shots)
				expect(controller(world).getState().Mag).toBe(full - shots)
				-- 서버가 전부 거절(탄창 그대로, 번호는 소비): 정정되어 다시 찬다
				snapshot(world, 103, shots, full)
				expect(controller(world).getState().Mag).toBe(full)
			end
		)

		t.test("Seq 가 같거나 작은 낡은 스냅샷·다른 차량의 스냅샷은 버린다", function()
			local world = rapidMissile()
			board(world, LAUNCHER_ID)
			snapshot(world, 50, 0, 7)
			expect(controller(world).getState().Mag).toBe(7)
			snapshot(world, 49, 0, 12) -- 낡았다
			snapshot(world, 50, 0, 12) -- 같은 Seq
			expect(controller(world).getState().Mag).toBe(7)
			snapshot(world, 51, 0, 12, { VehicleId = TANK_ID }) -- 다른 차량
			expect(controller(world).getState().Mag).toBe(7)
			expect(controller(world).getState().SnapshotSeq).toBe(50)
			snapshot(world, 52, 0, 5)
			expect(controller(world).getState().Mag).toBe(5)
		end)

		t.test("형식이 이상한 스냅샷은 경고만 남기고 버린다", function()
			local world = rapidMissile()
			board(world, LAUNCHER_ID)
			local before = controller(world).getState().Mag
			world.fire(Names.Remote.VehicleWeaponState, { Seq = "x" })
			world.fire(Names.Remote.VehicleWeaponState, {
				Seq = 99,
				VehicleId = LAUNCHER_ID,
				LastFireSeq = 0,
				ServerTime = 1,
				Slots = { { WeaponId = MISSILE, Mag = -1, Reserve = 0 } },
			})
			expect(controller(world).getState().Mag).toBe(before)
			expect(world.logCount("Warn", "차량 무기 상태")).toBe(2)
			expect(world.errors[1]).toBeNil()
		end)

		t.test(
			"내 재장전 요청이 서버에 닿기 전의 스냅샷은 예측을 지우지 않고, 닿은 뒤의 스냅샷은 서버 값을 따른다",
			function()
				local world = rapidMissile()
				board(world, LAUNCHER_ID)
				world.stepFrames(1, 0.1)
				click(world)
				world.input.tap("R")
				local view = function()
					return world.get("VehicleWeaponHud", "Status").Text
				end
				local reloading = world.config.Strings.VehicleWeapon.Reloading
				world.stepFrames(1, 0.05)
				expect(view()).toBe(reloading)
				-- 요청 시각보다 먼저 만든 스냅샷(재장전 없음): 예측 유지
				snapshot(
					world,
					200,
					1,
					VehicleWeapons[MISSILE].MagazineSize - 1,
					{ ServerTime = world.serverTime() - 1 }
				)
				world.stepFrames(1, 0.05)
				expect(view()).toBe(reloading)
				-- 요청 뒤에 만든 스냅샷이 재장전 없음이라면 서버 값을 따른다
				world.step(0.1)
				snapshot(world, 201, 1, VehicleWeapons[MISSILE].MagazineSize - 1)
				world.stepFrames(1, 0.05)
				expect(view()).toBe("")
			end
		)
	end)

	t.describe("상태 조회: Vehicle.WeaponGetState 와 재시도", function()
		t.test("서버가 아직 모르면(nil) StateRetrySeconds 뒤 다시 묻고, 받으면 멈춘다", function()
			local world = newWorld()
			keep(world, false)
			board(world)
			expect(#world.requestsTo(GET_STATE)).toBe(1)
			world.step(CLIENT.StateRetrySeconds - 0.2, 0.1)
			expect(#world.requestsTo(GET_STATE)).toBe(1)
			world.step(0.4, 0.1)
			expect(#world.requestsTo(GET_STATE)).toBe(2)
			expect(controller(world).getState().Mag).toBeNil() -- 아직 상태를 모른다
			keep(world, nil)
			world.step(CLIENT.StateRetrySeconds + 0.1, 0.1)
			expect(#world.requestsTo(GET_STATE)).toBe(3)
			expect(controller(world).getState().Mag).toBe(VehicleWeapons[CANNON].MagazineSize)
			world.step(CLIENT.StateRetrySeconds * 3, 0.1)
			expect(#world.requestsTo(GET_STATE)).toBe(3) -- 받은 뒤로는 묻지 않는다
		end)

		t.test(
			"상태를 모르는 동안에는 발사하지 않고, 이벤트로 먼저 받으면 조회 재시도가 멈춘다",
			function()
				local world = newWorld()
				keep(world, false)
				board(world)
				world.step(EQUIP_WAIT)
				click(world)
				expect(#fires(world)).toBe(0)
				world.sendWeaponState(world.weaponSnapshot({ VehicleId = TANK_ID }))
				expect(controller(world).getState().Mag).toBe(VehicleWeapons[CANNON].MagazineSize)
				world.step(CLIENT.StateRetrySeconds * 3, 0.1)
				expect(#world.requestsTo(GET_STATE)).toBe(1)
			end
		)

		t.test("호출이 오류로 끝나도(통신 오류) 멈추지 않고 다음에 다시 묻는다", function()
			local world = newWorld()
			local calls = 0
			world.server[GET_STATE] = function()
				calls += 1
				if calls == 1 then
					error("통신 오류")
				end
				return world.weaponSnapshot({})
			end
			board(world)
			expect(calls).toBe(1)
			world.step(CLIENT.StateRetrySeconds + 0.2, 0.1)
			expect(calls).toBe(2)
			expect(controller(world).getState().Mag).toBe(VehicleWeapons[CANNON].MagazineSize)
		end)

		t.test("내린 뒤에는 조회를 끝내고 늦게 온 스냅샷은 버린다", function()
			local world = newWorld()
			keep(world, false)
			board(world)
			world.unseatLocal()
			world.step(CLIENT.StateRetrySeconds * 3, 0.1)
			expect(#world.requestsTo(GET_STATE)).toBe(1)
			world.sendWeaponState(world.weaponSnapshot({ VehicleId = TANK_ID }))
			expect(controller(world).getState().Mag).toBeNil()
		end)
	end)

	t.describe("Vehicle.Aim: 포탑 조준 방향(시각용) 전송", function()
		local function aims(world)
			return world.firedServer(AIM)
		end

		t.test(
			"운전자가 탄 포탑 차량은 첫 조준을 보내고, 방향이 안 바뀌면 더 보내지 않는다",
			function()
				local world = newWorld()
				board(world)
				world.step(1, 0.05)
				local list = aims(world)
				expect(#list).toBe(1)
				expect(list[1].args.n).toBe(1)
				expect(list[1].args[1].Magnitude).toBeNear(1, 1e-9)
			end
		)

		t.test("방향이 바뀌면 AimSendInterval 이상 간격으로만 보낸다", function()
			local world = newWorld()
			board(world)
			world.step(0.2, 0.05)
			local start = #aims(world)
			for index = 1, 20 do
				world.aimCameraAt(Vector3.new(index * 5, 0, -80), Vector3.new(0, 10, 0))
				world.step(0.05, 0.05)
			end
			local list = aims(world)
			expect(#list).toBeGreaterThan(start)
			expect(#list).toBeLessThan(start + 20) -- 프레임마다 보내지 않는다
			for index = 2, #list do
				expect(list[index].time - list[index - 1].time >= CLIENT.AimSendInterval - 1e-9).toBe(true)
			end
		end)

		t.test("작은 변화(TurretAttrEpsilon 이하)는 다시 보내지 않는다", function()
			local world = newWorld()
			board(world)
			world.step(0.3, 0.05)
			local before = #aims(world)
			local epsilon = ProjectileConfig.Vehicle.TurretAttrEpsilon
			world.aimCameraAt(Vector3.new(80 * math.tan(math.rad(epsilon / 4)), 0, -80), Vector3.new(0, 10, 0))
			world.step(0.5, 0.05)
			expect(#aims(world)).toBe(before)
		end)

		t.test("승객·내린 뒤에는 보내지 않는다", function()
			local world = newWorld({
				config = function(config)
					config.Projectile.Vehicle.DriverOnly = false
				end,
			})
			board(world, TANK_ID, { seat = "SeatP1" })
			world.step(1, 0.05)
			expect(#aims(world)).toBe(0)
			world.unseatLocal()
			board(world)
			world.step(0.3, 0.05)
			local sent = #aims(world)
			world.unseatLocal()
			world.aimCameraAt(Vector3.new(40, 0, -40), Vector3.new(0, 10, 0))
			world.step(1, 0.05)
			expect(#aims(world)).toBe(sent)
		end)
	end)

	t.describe("로컬 투사체·섬광·반동(발사자 본인은 Spawned 를 받지 않는다)", function()
		t.test("장갑차의 포탑이 회전하면 발사자도 포구 끝에서 탄과 섬광을 본다", function()
			local world = newWorld({
				withProjectile = true,
				config = function(config)
					config.VehicleDynamics.ClassById.Mil_Apc_T1 = "Medium"
				end,
			})
			local vehicle = board(world, "Mil_Apc_T1")
			vehicle:SetAttribute(Names.Attr.EquipmentMuzzle, Vector3.new(0, 4, -8))
			vehicle:SetAttribute(Names.Attr.EquipmentMuzzleYaw, Vector3.new(0, 4, 0))
			vehicle:SetAttribute(Names.Attr.EquipmentMuzzlePitch, Vector3.new(0, 4, -1))
			vehicle:SetAttribute(Names.Attr.TurretYaw, 90)
			vehicle:SetAttribute(Names.Attr.TurretPitch, 0)
			world.step(EQUIP_WAIT)
			click(world)
			local folder = world.workspace:FindFirstChild(Names.Folder.ProjectileFx)
			for _, name in { "Flash", "Projectile" } do
				near(folder:FindFirstChild(name).CFrame.Position, 8, 7, 0)
			end
			noProblems(world)
		end)

		t.test(
			"발사하면 포구에서 투사체 파트와 섬광이 즉시 보이고 Ended 의 FireSeq 로 지워진다",
			function()
				local world = newWorld({ withProjectile = true })
				local body = board(world).PrimaryPart
				world.step(EQUIP_WAIT)
				click(world)
				local folder = world.workspace:FindFirstChild(Names.Folder.ProjectileFx)
				local parts = {}
				for _, child in folder:GetChildren() do
					parts[child.Name] = child
				end
				expect(parts.Projectile).never.toBeNil()
				expect(parts.Flash).never.toBeNil()
				-- 포구 = 차체 기준 회전축 + 방향 × MuzzleLength
				local mount = VehicleWeapons[CANNON].Mount
				local direction = fires(world)[1].args[2]
				local muzzle = body.CFrame.Position
					+ Vector3.new(mount.PivotOffset[1], mount.PivotOffset[2], mount.PivotOffset[3])
					+ direction * mount.MuzzleLength
				near(parts.Flash.CFrame.Position, muzzle.X, muzzle.Y, muzzle.Z, 1e-6)
				near(parts.Projectile.CFrame.Position, muzzle.X, muzzle.Y, muzzle.Z, 1e-6)
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(1)
				world.sendProjectileEnded({ Id = 5, Position = Vector3.new(0, 0, -80), Radius = 16, FireSeq = 1 })
				expect(world.controllers.ProjectileController.getLiveCount()).toBe(0)
			end
		)

		t.test(
			"차량 무기는 기본 카메라 반동을 끄며 설정에서 켠 경우만 렌더 바인딩을 만든다",
			function()
				local world = newWorld({
					config = function(config)
						config.Projectile.Client.RecoilEnabled = true
					end,
				})
				board(world)
				world.step(EQUIP_WAIT)
				expect(world.renderBindCount()).toBe(0)
				click(world)
				expect(world.renderBindCount()).toBe(1)
				world.step(CLIENT.RecoilPitch / CLIENT.RecoilRecoverPerSecond + 0.5, 0.05)
				expect(world.renderBindCount()).toBe(0)
				local off = newWorld()
				board(off)
				off.step(EQUIP_WAIT)
				click(off)
				expect(off.renderBindCount()).toBe(0)
			end
		)

		t.test("ProjectileController 가 없어도(시험 세계) 발사 의도는 그대로 나간다", function()
			local world = newWorld()
			board(world)
			world.step(EQUIP_WAIT)
			click(world)
			expect(#fires(world)).toBe(1)
			noProblems(world)
		end)
	end)

	t.describe("Net 연결과 정리", function()
		t.test("Net 이벤트 구독은 Start 에서만 하고 Init 은 서버와 통신하지 않는다", function()
			local world = ClientWorld.new({ controllers = { "VehicleWeaponController" }, projectile = true })
			world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 4, 0) })
			world.init()
			expect(world.clientEvents[Names.Remote.VehicleWeaponState]).toBeNil()
			expect(#world.requests).toBe(0)
			world.start()
			expect(world.clientEvents[Names.Remote.VehicleWeaponState]).never.toBeNil()
		end)

		t.test("Init 을 다시 불러도 Heartbeat·입력 연결이 겹치지 않는다", function()
			local world = newWorld()
			board(world)
			world.controllers.VehicleWeaponController.Init(world.ctx)
			expect(world.heartbeatCount()).toBe(1) -- 다시 만든 상태가 이미 탄 차량을 알아챈다
			world.step(EQUIP_WAIT)
			controller(world).Start(world.ctx)
			world.step(EQUIP_WAIT)
			click(world)
			expect(#fires(world)).toBe(1)
		end)
	end)
end
