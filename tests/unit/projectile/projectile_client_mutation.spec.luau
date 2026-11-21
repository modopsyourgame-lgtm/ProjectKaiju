--!nonstrict
-- 6b단계 projectile-client 변이 시험(계약 §9.2): 컨트롤러·Rig 의 핵심 줄을 일부러 망가뜨린 사본이 "잡히는지" 확인한다.
--   VehicleWeaponController: 승객 입력 허용 · 서버 스냅샷 정정 삭제 · 미확인 발사 수 반영 삭제 · 낡은 스냅샷 채택 · 고각 보정 삭제 · 조준 자르기 삭제 · 한계 표시 삭제 · 채팅 중 발사 ·
--                            발사 번호 단조 삭제 · Vehicle.Aim 간격 삭제 · 재장전 요청 무조건 전송 · Heartbeat 해제 삭제
--   ProjectileController   : FireSeq 짝 삭제 · 서버 시각 기준 위치 삭제 · 상한 삭제 · 비정상 속도 검사 삭제 · EndGraceSeconds 삭제
--   VehicleTurretRig       : 용접 대체 삭제 · 최단 호 삭제 · 방위 부호(오른쪽 양수) 뒤집기
-- 방식: 소스를 문자열로 읽어 한 줄을 바꾸고(tests/support/Mutate.source) ClientWorld.runSource 로 같은 가짜 세계에서 실행한다.
--   (runSource 의 script 는 형제 모듈을 찾지 못하므로 View require 줄만 모듈 경로 표로 바꿔 끼운다. 변이와 무관한 시험 장치.)
-- 각 검사(check)는 컨트롤러가 든 세계를 만드는 함수를 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 지정한 검사에서 실패해야 한다.
local fs = require("@lune/fs")
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")
local Mutate = require("../../support/Mutate")

return function(t)
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect
	local Names = t.load("shared/Names")
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local ProjectileConfig = t.load("shared/Config/Projectile")

	local WEAPON_FILE = "src/client/Controllers/VehicleWeaponController.luau"
	local PROJECTILE_FILE = "src/client/Controllers/ProjectileController.luau"
	local RIG_FILE = "src/client/Ui/VehicleTurretRig.luau"
	local TANK_ID, LAUNCHER_ID = "Mil_Tank_T1", "Mil_MissileLauncher_T1"
	local MISSILE = Names.VehicleWeapon.MissileLauncher
	local FIRE, RELOAD, AIM = Names.Remote.VehicleFire, Names.Remote.VehicleReload, Names.Remote.VehicleAim
	local EQUIP_WAIT = 0.6

	-- 컨트롤러 모듈을 (바꾼) 소스에서 읽는다. View·Fx require 는 모듈 경로 표로 바꿔 끼운다(변이와 무관한 시험 장치)
	local function loadSource(world, file, finds, uiModules)
		local source = fs.readFile(file)
		for _, pair in finds or {} do
			source = Mutate.source(source, pair[1], pair[2])
		end
		for _, name in uiModules or {} do
			source = Mutate.source(
				source,
				string.format('script.Parent.Parent:WaitForChild("Ui"):WaitForChild("%s")', name),
				string.format('{ __path = "Client/Ui/%s" }', name)
			)
		end
		return world.runSource(source)
	end

	local function startController(world, controller)
		controller.Init(world.ctx)
		world.runSource("return task").spawn(controller.Start, world.ctx)
	end

	local function failed(checks, build, finds)
		local list = {}
		for _, check in checks do
			local ok, result = pcall(check[2], function(...)
				return build(finds, ...)
			end)
			if not ok or result ~= true then
				table.insert(list, check[1])
			end
		end
		return list
	end

	local function expectCaught(checks, build, finds, name)
		local list = failed(checks, build, finds)
		expect(#list).toBeGreaterThan(0)
		expect(table.find(list, name) ~= nil).toBe(true)
	end

	local function expectOriginalPasses(checks, build)
		expect(failed(checks, build, nil)).toEqual({})
	end

	local function baseWorld(config)
		local world = ClientWorld.new({ controllers = {}, projectile = true, config = config })
		world.player.UserId = 7
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 4, 0) })
		world.addGround(0)
		world.aimCameraAt(Vector3.new(0, 0, -80), Vector3.new(0, 10, 0))
		world.init()
		return world
	end

	----------------------------------------------------------------------
	-- VehicleWeaponController (ProjectileController 는 원본과 함께 돈다)
	----------------------------------------------------------------------
	local function buildWeapon(finds, config)
		local world = baseWorld(config)
		local projectile = loadSource(world, PROJECTILE_FILE, nil, { "ProjectileFx" })
		local weapon =
			loadSource(world, WEAPON_FILE, finds, { "VehicleWeaponHudView", "VehicleTurretRig", "GunReticleView" })
		world.controllers.ProjectileController = projectile
		world.controllers.VehicleWeaponController = weapon
		startController(world, projectile)
		startController(world, weapon)
		return world
	end

	local function rapidMissile(config)
		config.VehicleWeapons.VWpn_Missile_T1.RoundsPerMinute = 6000
		config.VehicleWeapons.VWpn_Missile_T1.EquipTime = 0
	end

	local function board(world, vehicleId, seat)
		local id = vehicleId or TANK_ID
		world.setWeaponSnapshot(function()
			return world.weaponSnapshot({ VehicleId = id })
		end)
		local vehicle, seats = world.addDrivenVehicle(id, { position = Vector3.new(0, 3, 0), seat = seat })
		if id == LAUNCHER_ID then
			vehicle:SetAttribute("DeploymentState", "Deployed")
		end
		return vehicle, seats
	end

	local function fires(world)
		return world.firedServer(FIRE)
	end

	local function weaponState(world)
		return world.controllers.VehicleWeaponController.getState()
	end

	local function click(world)
		world.mouse1Down()
		world.mouse1Up()
	end

	local function snapshot(world, seq, lastFireSeq, mag)
		world.sendWeaponState(world.weaponSnapshot({
			Seq = seq,
			VehicleId = LAUNCHER_ID,
			LastFireSeq = lastFireSeq,
			Slots = { { Mag = mag } },
		}))
	end

	-- 미사일을 빠르게 쏜 세계(쏜 수, 가득 탄창 크기)
	local function shotWorld(make)
		local world = make(rapidMissile)
		board(world, LAUNCHER_ID)
		world.mouse1Down()
		world.stepFrames(2, 0.1)
		world.mouse1Up()
		return world, #fires(world), VehicleWeapons[MISSILE].MagazineSize
	end

	local WEAPON_CHECKS = {
		{
			"승객석에서는 쏘지 않는다",
			function(make)
				local world = make()
				board(world, TANK_ID, "SeatP1")
				world.step(EQUIP_WAIT)
				click(world)
				return #fires(world) == 0 and not weaponState(world).Active
			end,
		},
		{
			"서버가 처리하지 않은(거절한) 발사는 정정되어 탄창이 다시 찬다",
			function(make)
				local world, shots, full = shotWorld(make)
				snapshot(world, 103, shots, full)
				return shots > 1 and weaponState(world).Mag == full
			end,
		},
		{
			"표시 탄창 = 서버 탄창 - 서버가 아직 확인하지 않은 내 발사 수",
			function(make)
				local world, shots, full = shotWorld(make)
				snapshot(world, 100, 0, full)
				return shots > 1 and weaponState(world).Mag == full - shots
			end,
		},
		{
			"낡은 스냅샷(Seq 가 같거나 작다)은 버린다",
			function(make)
				local world = make(rapidMissile)
				board(world, LAUNCHER_ID)
				snapshot(world, 50, 0, 7)
				snapshot(world, 49, 0, 12)
				return weaponState(world).Mag == 7
			end,
		},
		{
			"포물선 무기(미사일 발사대)는 고각을 보정해서 보낸다(곧은 방향보다 위로 든다)",
			function(make)
				local world = make()
				local model = board(world, LAUNCHER_ID)
				world.step(EQUIP_WAIT)
				click(world)
				local direction = fires(world)[1].args[2]
				local mount = VehicleWeapons[MISSILE].Mount
				local muzzle = model.PrimaryPart.CFrame.Position
					+ Vector3.new(mount.PivotOffset[1], mount.PivotOffset[2], mount.PivotOffset[3])
					+ direction * mount.MuzzleLength
				local flat = (Vector3.new(0, 0, -80) - muzzle).Unit
				return direction.Y > flat.Y + 1e-3
			end,
		},
		{
			"직선 무기(전차포)는 설정 중력이 남아 있어도 고각 보정 없이 화면 조준점으로 곧장 겨눈다",
			function(make)
				-- 규칙(Config.Ballistics: 전차포 = 직선)이 설정 중력보다 우선한다: 일부러 중력을 남겨 두고 방향이 직선인지 본다
				local world = make(function(config)
					config.VehicleWeapons[Names.VehicleWeapon.TankCannon].Projectile.Gravity = 50
				end)
				local model = board(world)
				world.step(EQUIP_WAIT)
				click(world)
				local direction = fires(world)[1].args[2]
				local mount = VehicleWeapons[Names.VehicleWeapon.TankCannon].Mount
				local muzzle = model.PrimaryPart.CFrame.Position
					+ Vector3.new(mount.PivotOffset[1], mount.PivotOffset[2], mount.PivotOffset[3])
					+ direction * mount.MuzzleLength
				local straight = (Vector3.new(0, 0, -80) - muzzle).Unit
				return (direction - straight).Magnitude < 1e-6
			end,
		},
		{
			"포탑 가동 범위(발사대 방위 ±60) 밖 조준은 한계 안으로 잘라 보낸다",
			function(make)
				local world = make()
				board(world, LAUNCHER_ID)
				world.aimCameraAt(Vector3.new(0, 0, 80), Vector3.new(0, 10, 0))
				world.step(EQUIP_WAIT)
				click(world)
				local direction = fires(world)[1].args[2]
				local yaw = VehicleWeapon.anglesOf({ x = direction.X, y = direction.Y, z = direction.Z })
				return math.abs(yaw) <= VehicleWeapons[MISSILE].Mount.YawMax + 1e-6
			end,
		},
		{
			"한계에서 잘리면 조준선이 한계 상태로 표시된다",
			function(make)
				local world = make()
				board(world, LAUNCHER_ID)
				world.aimCameraAt(Vector3.new(0, 0, 80), Vector3.new(0, 10, 0))
				world.stepFrames(2, 0.1)
				return weaponState(world).AimLimited == true
			end,
		},
		{
			"채팅 칸에 포커스가 있으면 발사하지 않는다",
			function(make)
				local world = make()
				board(world)
				world.step(EQUIP_WAIT)
				world.input.focusTextBox(world.newInstance("TextBox"))
				click(world)
				return #fires(world) == 0
			end,
		},
		{
			"발사 번호는 1 부터 하나씩 늘어난다",
			function(make)
				local world = make(rapidMissile)
				board(world, LAUNCHER_ID)
				world.mouse1Down()
				world.stepFrames(3, 0.1)
				world.mouse1Up()
				local list = fires(world)
				if #list < 3 then
					return false
				end
				for index, record in list do
					if record.args[4] ~= index then
						return false
					end
				end
				return true
			end,
		},
		{
			"Vehicle.Aim 은 프레임마다 보내지 않고 AimSendInterval 이상 간격이다",
			function(make)
				local world = make()
				board(world)
				world.step(0.2, 0.05)
				for index = 1, 20 do
					world.aimCameraAt(Vector3.new(index * 5, 0, -80), Vector3.new(0, 10, 0))
					world.step(0.05, 0.05)
				end
				local list = world.firedServer(AIM)
				for index = 2, #list do
					if list[index].time - list[index - 1].time < ProjectileConfig.Client.AimSendInterval - 1e-9 then
						return false
					end
				end
				return #list > 1
			end,
		},
		{
			"탄창이 가득이거나 재장전 중이면 재장전 요청을 보내지 않는다",
			function(make)
				local world = make()
				board(world)
				world.step(EQUIP_WAIT)
				world.input.tap("R")
				local full = #world.firedServer(RELOAD)
				click(world)
				world.input.tap("R")
				world.input.tap("R")
				return full == 0 and #world.firedServer(RELOAD) == 1
			end,
		},
		{
			"내리면 Heartbeat 연결이 풀린다",
			function(make)
				local world = make()
				board(world)
				local seated = world.heartbeatCount() == 1
				world.unseatLocal()
				return seated and world.heartbeatCount() == 0
			end,
		},
	}

	t.describe("VehicleWeaponController 변이", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expectOriginalPasses(WEAPON_CHECKS, buildWeapon)
		end)

		for _, case in
			{
				{
					"승객 입력 허용",
					{ { "if not visible then", "if false then" } },
					"승객석에서는 쏘지 않는다",
				},
				{
					"서버 스냅샷 정정 삭제",
					{
						{
							"slot.Mag = math.max(0, info.Mag - pending)",
							"slot.Mag = if old ~= nil then old.Mag else info.Mag",
						},
					},
					"서버가 처리하지 않은(거절한) 발사는 정정되어 탄창이 다시 찬다",
				},
				{
					"미확인 발사 수 반영 삭제",
					{ { "local pending = math.max(0, s.fireSeq - snap.LastFireSeq)", "local pending = 0" } },
					"표시 탄창 = 서버 탄창 - 서버가 아직 확인하지 않은 내 발사 수",
				},
				{
					"낡은 스냅샷 채택",
					{
						{
							"if snap.Seq <= s.snapshotSeq or snap.VehicleId ~= s.vehicleId then",
							"if snap.VehicleId ~= s.vehicleId then",
						},
					},
					"낡은 스냅샷(Seq 가 같거나 작다)은 버린다",
				},
				{
					"고각 보정 삭제",
					{ { "if gravity > 0 then", "if false then" } },
					"포물선 무기(미사일 발사대)는 고각을 보정해서 보낸다(곧은 방향보다 위로 든다)",
				},
				{
					"직선 규칙 삭제",
					{
						{
							"return BallisticRules.gravityFor(s.config.Ballistics, info, cfg.Projectile.Gravity)",
							"return cfg.Projectile.Gravity",
						},
					},
					"직선 무기(전차포)는 설정 중력이 남아 있어도 고각 보정 없이 화면 조준점으로 곧장 겨눈다",
				},
				{
					"직선 조준의 고각 무시(D-397)",
					{ { "direction = offset.Unit", "direction = Vector3.new(offset.X, 0, offset.Z).Unit" } },
					"직선 무기(전차포)는 설정 중력이 남아 있어도 고각 보정 없이 화면 조준점으로 곧장 겨눈다",
				},
				{
					"조준 자르기 삭제",
					{ { "Dir = frame:VectorToWorldSpace(fromVec(clamped.Dir)),", "Dir = direction," } },
					"포탑 가동 범위(발사대 방위 ±60) 밖 조준은 한계 안으로 잘라 보낸다",
				},
				{
					"한계 표시 삭제",
					{ { "Clamped = clamped.Clamped,", "Clamped = false," } },
					"한계에서 잘리면 조준선이 한계 상태로 표시된다",
				},
				{
					"채팅 중 발사",
					{ { "and not gameProcessed and not textBoxFocused()", "and not gameProcessed" } },
					"채팅 칸에 포커스가 있으면 발사하지 않는다",
				},
				{
					"발사 번호 단조 삭제",
					{ { "s.fireSeq += 1", "s.fireSeq = 1" } },
					"발사 번호는 1 부터 하나씩 늘어난다",
				},
				{
					"Vehicle.Aim 간격 삭제",
					{ { "if now - s.aimSentAt < s.client.AimSendInterval then", "if false then" } },
					"Vehicle.Aim 은 프레임마다 보내지 않고 AimSendInterval 이상 간격이다",
				},
				{
					"재장전 요청 무조건 전송",
					{
						{
							"if startReloadLocal(s, serverNow()) then",
							"startReloadLocal(s, serverNow())\n\tif true then",
						},
					},
					"탄창이 가득이거나 재장전 중이면 재장전 요청을 보내지 않는다",
				},
				{
					"Heartbeat 해제 삭제",
					{
						{
							"local needed = not s.destroyed and (s.active or next(s.moving) ~= nil)",
							"local needed = not s.destroyed",
						},
					},
					"내리면 Heartbeat 연결이 풀린다",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				expectCaught(WEAPON_CHECKS, buildWeapon, case[2], case[3])
			end)
		end
	end)

	----------------------------------------------------------------------
	-- ProjectileController
	----------------------------------------------------------------------
	local function buildProjectile(finds, config)
		local world = baseWorld(config)
		local projectile = loadSource(world, PROJECTILE_FILE, finds, { "ProjectileFx" })
		world.controllers.ProjectileController = projectile
		startController(world, projectile)
		return world
	end

	local function localInfo(seq)
		local p = VehicleWeapons[Names.VehicleWeapon.TankCannon].Projectile
		return {
			Seq = seq,
			WeaponId = Names.VehicleWeapon.TankCannon,
			Origin = Vector3.new(0, 5, 0),
			Velocity = Vector3.new(0, 0, -p.Speed),
			Gravity = p.Gravity,
			Lifetime = p.Lifetime,
		}
	end

	local function liveCount(world)
		return world.controllers.ProjectileController.getLiveCount()
	end

	local PROJECTILE_CHECKS = {
		{
			"Ended 의 FireSeq 가 발사자 로컬 투사체와 짝이 되어 지운다",
			function(make)
				local world = make()
				world.controllers.ProjectileController.spawnLocal(localInfo(3))
				world.sendProjectileEnded({ Id = 90, Position = Vector3.new(0, 0, -50), Radius = 16, FireSeq = 3 })
				return liveCount(world) == 0
			end,
		},
		{
			"투사체 위치는 서버 시각 기준 해석식으로 움직인다",
			function(make)
				local world = make()
				world.sendProjectileSpawned({ Id = 1, Origin = Vector3.new(0, 500, 0), Gravity = 0 })
				world.step(0.5, 0.05)
				local part = world.workspace:FindFirstChild(Names.Folder.ProjectileFx):GetChildren()[1]
				return part.CFrame.Position.Z < -50
			end,
		},
		{
			"동시 투사체는 MaxLiveProjectiles 를 넘지 않는다",
			function(make)
				local world = make(function(config)
					config.Projectile.Client.MaxLiveProjectiles = 3
				end)
				for id = 1, 5 do
					world.sendProjectileSpawned({ Id = id, Origin = Vector3.new(id, 5, 0) })
				end
				return liveCount(world) == 3
			end,
		},
		{
			"속도가 MaxSpeed 를 넘는 비정상 Spawned 는 버린다",
			function(make)
				local world = make()
				local payload = world.sendProjectileSpawned({ Id = 1, Origin = Vector3.new(0, 5, 0) })
				local bad = table.clone(payload)
				bad.Id = 2
				bad.Velocity = Vector3.new(0, 0, -(ProjectileConfig.Limits.MaxSpeed + 100))
				world.fire("Projectile.Spawned", bad)
				return liveCount(world) == 1
			end,
		},
		{
			"Ended 를 못 받아도 Lifetime + EndGraceSeconds 뒤에는 지운다",
			function(make)
				local world = make()
				world.sendProjectileSpawned({ Id = 1, Origin = Vector3.new(0, 500, 0), Gravity = 0 })
				world.step(
					VehicleWeapons[Names.VehicleWeapon.TankCannon].Projectile.Lifetime
						+ ProjectileConfig.Client.EndGraceSeconds
						+ 0.5,
					0.1
				)
				return liveCount(world) == 0
			end,
		},
	}

	t.describe("ProjectileController 변이", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expectOriginalPasses(PROJECTILE_CHECKS, buildProjectile)
		end)

		for _, case in
			{
				{
					"FireSeq 짝 삭제",
					{ { "if entry == nil and payload.FireSeq ~= nil then", "if false then" } },
					"Ended 의 FireSeq 가 발사자 로컬 투사체와 짝이 되어 지운다",
				},
				{
					"서버 시각 기준 위치 삭제",
					{
						{
							"local elapsed = math.min(math.max(0, now - entry.StartTime), entry.FlightTime)",
							"local elapsed = 0",
						},
					},
					"투사체 위치는 서버 시각 기준 해석식으로 움직인다",
				},
				{
					"상한 삭제",
					{ { "while s.count >= s.client.MaxLiveProjectiles do", "while false do" } },
					"동시 투사체는 MaxLiveProjectiles 를 넘지 않는다",
				},
				{
					"비정상 속도 검사 삭제",
					{ { "if not (speed > 0) or speed > limits.MaxSpeed then", "if false then" } },
					"속도가 MaxSpeed 를 넘는 비정상 Spawned 는 버린다",
				},
				{
					"EndGraceSeconds 삭제",
					{ { "if now >= entry.ExpireAt then", "if false then" } },
					"Ended 를 못 받아도 Lifetime + EndGraceSeconds 뒤에는 지운다",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				expectCaught(PROJECTILE_CHECKS, buildProjectile, case[2], case[3])
			end)
		end
	end)

	----------------------------------------------------------------------
	-- VehicleTurretRig(단독)
	----------------------------------------------------------------------
	local function buildRig(finds)
		local world = baseWorld()
		local source = fs.readFile(RIG_FILE)
		for _, pair in finds or {} do
			source = Mutate.source(source, pair[1], pair[2])
		end
		local Rig = world.runSource(source)
		local model = world.addVehicleModel(TANK_ID, { position = Vector3.new(0, 3, 0), tagged = false })
		local rig = Rig.attach(model, "Turret", CFrame.new(0, 2.5, -0.5))
		return world, rig, model
	end

	local RIG_CHECKS = {
		{
			"포탑의 용접이 지워지고 Motor6D 하나가 대신한다",
			function(make)
				local world, _, model = make()
				return model:FindFirstChild("Turret"):FindFirstChildOfClass("WeldConstraint") == nil
					and world.liveCount("Motor6D") == 1
			end,
		},
		{
			"방위는 가장 짧은 호로 돈다(170° → -170° 는 20° 만)",
			function(make)
				local _, rig = make()
				rig:SetTarget(170, 0, true)
				rig:SetTarget(-170, 0)
				rig:Step(0.1, 100) -- 10° 만 돈다
				local yaw = rig:Current()
				return math.abs(yaw - 180) < 1e-6
			end,
		},
		{
			"방위 양수 = 오른쪽",
			function(make)
				local _, rig, model = make()
				rig:SetTarget(90, 0, true)
				return model:FindFirstChild("Turret").CFrame.LookVector.X > 0.99
			end,
		},
	}

	t.describe("VehicleTurretRig 변이", function()
		t.test("원본은 모든 검사를 통과한다", function()
			expectOriginalPasses(RIG_CHECKS, buildRig)
		end)

		for _, case in
			{
				{
					"용접 대체 삭제",
					{
						{
							"child:Destroy() -- 로컬에서만 지운다(서버·다른 클라이언트에는 영향이 없다)",
							"child.Enabled = true",
						},
					},
					"포탑의 용접이 지워지고 Motor6D 하나가 대신한다",
				},
				{
					"최단 호 삭제",
					{
						{
							"local newYaw = VehicleWeapon.approachAngle(self._yaw, self._targetYaw, maxStep)",
							"local newYaw = self._yaw + math.clamp(self._targetYaw - self._yaw, -maxStep, maxStep)",
						},
					},
					"방위는 가장 짧은 호로 돈다(170° → -170° 는 20° 만)",
				},
				{
					"방위 부호 뒤집기",
					{ { "-math.rad(self._yaw)", "math.rad(self._yaw)" } },
					"방위 양수 = 오른쪽",
				},
			}
		do
			t.test("변이: " .. case[1] .. " → 잡힌다", function()
				expectCaught(RIG_CHECKS, buildRig, case[2], case[3])
			end)
		end
	end)
end
