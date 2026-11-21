--!nonstrict
-- D-401 지상 발사차(Patriot·S-400)의 지대공 유도탄(VWpn_SurfaceToAir_T1) 서버 시뮬레이션 스펙. 진짜 AirLockService·VehicleWeaponService·ProjectileService·FlareService·AircraftWarningService 를 가짜 세계에서 실행한다.
-- 확인하는 것: 장비 구성(Patriot 4발·S-400 6발 슬롯 2, 다른 발사차·전차는 그대로)·새 Config 수치(전투기보다 사거리 길고 선회 느림)·포탑(발사관) 조준 방향 원뿔 고정(차체 앞이 아니라 포탑 방향)·무기 고정 거리·
--   발사(고정 표적 추적·고정 못 하면 직접 발사·D-398 지상 미사일 호는 그대로)·플레어가 유도를 끊음·표적 조종사의 락온 경고와 미사일 접근 경고·표적 자격(적 항공기만).
-- 확인하지 못하는 것: 실제 엔진의 발사관 모습·궤적 연출·소리 → PROGRESS.md 의 사용자 직접 확인 목록.
local ServiceWorld = require("../../support/ServiceWorld")
local MapWorld = require("../../support/MapWorld")
local ItemDetailData = require("../../support/ItemDetailData")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local LockConfig = t.load("shared/Config/AirLock")
	local WarningConfig = t.load("shared/Config/AircraftWarning")

	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"VehiclePreparationService",
		"VehicleWeaponService",
		"FlareService",
		"AirLockService",
		"AircraftWarningService",
	}
	local PATRIOT = "Eq_Launcher_07"
	local S400 = "Eq_Launcher_10"
	local PLAIN = "Mil_Fighter_T1" -- 표적이 되는 항공기
	local SELECT = "AirLockSelect"
	local WARN = Names.Remote.AircraftWarningLock
	local SAM_SLOT = 2
	local DT = 1 / 60
	local START = Vector3.new(0, 22, 0) -- 발사차는 지면 위(지면 높이 22)
	local FIGHTER_START = Vector3.new(0, 120, 0)
	local AHEAD = Vector3.new(0, 120, -1000) -- 발사차 앞(-Z) 1000

	local function newWorld(patchLock)
		local world = ServiceWorld.new({
			services = SERVICES,
			aircraft = true,
			config = {
				AirLock = function(section)
					for key, value in patchLock or {} do
						section[key] = value
					end
				end,
				VehicleWeapons = function(section)
					for _, cfg in section do
						cfg.Spread, cfg.MovingSpreadAdd, cfg.SpreadPerShot, cfg.MaxSpread = 0, 0, 0, 0
					end
				end,
			},
		})
		expect(world.init()).toBeNil()
		world.start()
		world.Lock = world.Services.AirLockService
		world.requests = {}
		local original = world.Services.ProjectileService.spawn
		world.Services.ProjectileService.spawn = function(req)
			table.insert(world.requests, req)
			return original(req)
		end
		return world
	end

	-- 발사차(운전석에 사람이 앉음). 기본 Patriot.
	local function launcher(world, o)
		o = o or {}
		local driven = world.addAircraft({
			VehicleId = o.vehicle or PATRIOT,
			Position = o.position or START,
			Yaw = o.yaw,
			Faction = o.faction,
		})
		expect(driven.Seated).toBe(true)
		return driven
	end

	local function aircraft(world, o)
		o = o or {}
		local driven =
			world.addAircraft({ VehicleId = o.vehicle or PLAIN, Position = o.position or AHEAD, Yaw = o.yaw })
		expect(driven.Seated).toBe(true)
		return driven
	end

	local function scan(world, count)
		for _ = 1, count or 1 do
			world.step(LockConfig.ScanInterval + 0.01)
		end
	end

	-- 선택 알림을 SendInterval 마다 보내며 seconds 만큼 시간을 흘린다
	local function holdSelect(world, pilot, seconds)
		local elapsed, sinceSend = 0, math.huge
		while elapsed < seconds do
			if sinceSend >= LockConfig.Ui.SendInterval then
				world.fireEvent(pilot.Player, SELECT, true)
				sinceSend = 0
			end
			local step = LockConfig.ScanInterval + 0.01
			world.step(step)
			elapsed += step
			sinceSend += step
		end
	end

	local function lockOn(world, pilot, lockSeconds)
		holdSelect(world, pilot, (lockSeconds or LockConfig.LockSeconds) + 0.6)
	end

	-- 포탑(발사관)을 조준 방향으로 돌린다(Vehicle.Aim: 클라이언트가 보내는 포탑 조준 방향). yaw = 도(오른쪽 +), pitch = 도(위 +)
	local function aimTurret(world, pilot, yaw, pitch)
		local y, p = math.rad(yaw), math.rad(pitch or 0)
		local direction = Vector3.new(math.sin(y) * math.cos(p), math.sin(p), -math.cos(y) * math.cos(p))
		-- 클라이언트는 조준 방향을 계속 보낸다. 포탑은 회전 속도 한도로 따라가므로 목표 각도에 닿을 때까지 보낸다.
		for _ = 1, 120 do
			world.step(world.Config.Projectile.Vehicle.AimSendIntervalMin + 0.05)
			world.fireEvent(pilot.Player, Names.Remote.VehicleAim, direction)
			local current = pilot.Vehicle:GetAttribute(Names.Attr.TurretYaw) or 0
			if math.abs(current - yaw) < 0.5 then
				break
			end
		end
		expect(math.abs((pilot.Vehicle:GetAttribute(Names.Attr.TurretYaw) or 0) - yaw) < 0.5).toBe(true)
	end

	-- 각도(도)·거리만큼 정면(-Z)에서 비켜난 위치(수평으로)
	local function offAxis(angle, distance, y)
		local radians = math.rad(angle)
		return Vector3.new(math.sin(radians) * distance, y or 120, -math.cos(radians) * distance)
	end

	local function ammo(world, pilot)
		local views = world.Services.VehicleWeaponService.getWeaponState(pilot.Vehicle)
		return views[SAM_SLOT].Mag, views[SAM_SLOT].WeaponId
	end

	-- 발사 준비(전개)를 끝낸다(발사차는 전개해야 쏠 수 있다 — D-391)
	local function deploy(world, pilot)
		world.advance(1)
		world.fireEvent(pilot.Player, "VehiclePrepare", true)
		world.stepFrames(125, 1 / 30)
		world.fireEvent(pilot.Player, "VehiclePrepare", false)
		expect(pilot.Vehicle:GetAttribute("DeploymentState")).toBe("Deployed")
	end

	local function fire(world, pilot, seq)
		world.fireEvent(pilot.Player, "VehicleFire", SAM_SLOT, Vector3.new(0, 0, -1), world.serverTime, seq or 1)
	end

	t.describe("장비 구성: Patriot·S-400 만 슬롯 2 에 지대공 유도탄을 싣는다", function()
		local world = newWorld()
		local Vehicles = t.load("shared/Data/Vehicles")
		local Data = { Vehicles = ItemDetailData.new(t).Registry.Vehicles } -- 장비 확장이 끝난 차량 레지스트리

		t.test("Patriot 4발·S-400 6발, 확장 무기 ID 의 끝 숫자 = 탑재 수량", function()
			local patriot = Data.Vehicles.Info[PATRIOT]
			local s400 = Data.Vehicles.Info[S400]
			expect(#patriot.Weapons).toBe(2)
			expect(patriot.Weapons[2].Slot).toBe(2)
			expect(patriot.Weapons[2].WeaponId).toBe("VWpn_SurfaceToAir_T1_Launcher_4")
			expect(s400.Weapons[2].WeaponId).toBe("VWpn_SurfaceToAir_T1_Launcher_6")
			expect(world.Config.VehicleWeapons.VWpn_SurfaceToAir_T1_Launcher_4.MagazineSize).toBe(4)
			expect(world.Config.VehicleWeapons.VWpn_SurfaceToAir_T1_Launcher_6.MagazineSize).toBe(6)
			expect(world.Config.VehicleWeapons.VWpn_SurfaceToAir_T1_Launcher_6.ReserveAmmo).toBe(0)
		end)

		t.test(
			"다른 발사차·전차·레이더차·기본 발사차는 슬롯이 그대로다(영향 없음)",
			function()
				for _, id in
					{ "Mil_MissileLauncher_T1", "Eq_Launcher_01", "Eq_Launcher_02", "Eq_Launcher_06", "Eq_Launcher_08" }
				do
					local info = Data.Vehicles.Info[id]
					expect({ id, #info.Weapons }).toEqual({ id, 1 })
					expect({ id, info.Weapons[1].WeaponId ~= nil }).toEqual({ id, true })
				end
				for _, id in { "Mil_Tank_T1", "Eq_Tank_05", "Eq_Apc_04", "Eq_Artillery_06", "Eq_Radar_06" } do
					local info = Data.Vehicles.Info[id]
					local expected = if id == "Eq_Radar_06" then 0 else 1
					expect({ id, #(info.Weapons or {}) }).toEqual({ id, expected })
				end
				-- 원본 데이터(Data/Vehicles)의 발사차는 슬롯 하나 그대로
				expect(#Vehicles.Info.Mil_MissileLauncher_T1.Weapons).toBe(1)
			end
		)

		t.test(
			"지상 미사일(슬롯 1)은 바뀌지 않는다(D-398 호·좌표 사격 설정 그대로)",
			function()
				local ground = world.Config.VehicleWeapons.VWpn_Missile_T1
				expect(ground.Targeting.LaunchPath).toBe("Lofted")
				expect(ground.Targeting.Range).toBe(2800)
				expect(ground.Targeting.TurnRate).toBe(95)
				expect(ground.AirLock).toBeNil()
			end
		)

		t.test("전투기보다 사거리는 길고 선회는 느리다(새 Config 수치)", function()
			local ground = world.Config.VehicleWeapons.VWpn_SurfaceToAir_T1.AirLock
			local fighter = world.Config.VehicleWeapons.VWpn_AirToAir_T1.AirLock
			expect(ground.Range > LockConfig.Range).toBe(true)
			expect(ground.KeepRange >= ground.Range).toBe(true)
			expect(ground.TurnRate < fighter.TurnRate).toBe(true)
			expect(ground.PathRange >= ground.Range).toBe(true)
			expect(ground.ConeHalfAngle).toBe(LockConfig.ConeHalfAngle)
			expect(ground.LockSeconds).toBe(LockConfig.LockSeconds)
		end)
	end)

	t.describe("상점 상세 정보", function()
		t.test(
			"새 무장(지대공 미사일: 탑재량·피해)이 나오고, 다른 발사차에는 나오지 않는다",
			function()
				local data = ItemDetailData.new(t)
				local name = data.Config.Strings.VehicleWeapon.Names.VWpn_SurfaceToAir_T1_Launcher_4
				expect(name).toBe("지대공 미사일")
				local patriot = data.Logic.toText(data.Env, data.Detail("Vehicle", PATRIOT))
				expect(string.find(patriot, "지대공 미사일", 1, true) ~= nil).toBe(true)
				expect(string.find(patriot, "탑재량: 4발 (탄창 4 + 예비 0)", 1, true) ~= nil).toBe(true)
				expect(string.find(patriot, "미사일 발사기", 1, true) ~= nil).toBe(true) -- 기존 무장도 그대로
				local s400 = data.Logic.toText(data.Env, data.Detail("Vehicle", S400))
				expect(string.find(s400, "탑재량: 6발 (탄창 6 + 예비 0)", 1, true) ~= nil).toBe(true)
				local himars = data.Logic.toText(data.Env, data.Detail("Vehicle", "Eq_Launcher_08"))
				expect(string.find(himars, "지대공 미사일", 1, true)).toBeNil()
			end
		)
	end)

	t.describe("포탑(발사관) 조준 방향 원뿔 고정", function()
		t.test(
			"포탑이 정면이면 정면 적 항공기를 LockSeconds 동안 두어 고정하고 조종사 본인에게만 알린다",
			function()
				local world = newWorld()
				local pilot = launcher(world)
				local enemy = aircraft(world)
				lockOn(world, pilot)
				local state = world.Lock.getState(pilot.Player)
				expect(state ~= nil and state.Locked).toBe(true)
				expect(world.Lock.lockedTarget(pilot.Vehicle)).toBe(enemy.Vehicle)
				local log = world.fireClientLog(Names.Remote.AirLockState)
				expect(#log > 0).toBe(true)
				for _, entry in log do
					expect(#entry.Recipients).toBe(1)
					expect(entry.Recipients[1]).toBe(pilot.Player)
				end
				expect(log[#log].Args[1].Phase).toBe("Locked")
			end
		)

		t.test(
			"원뿔 축은 차체 앞이 아니라 포탑 방향이다 — 옆 40° 표적은 포탑을 돌려야 고정된다",
			function()
				local world = newWorld()
				local pilot = launcher(world)
				local enemy = aircraft(world, { position = offAxis(40, 1500) })
				lockOn(world, pilot) -- 포탑이 정면이라 40° 표적은 원뿔 밖
				expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
				aimTurret(world, pilot, 40)
				expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil() -- 돌렸어도 고정 시간이 필요하다
				lockOn(world, pilot)
				expect(world.Lock.lockedTarget(pilot.Vehicle)).toBe(enemy.Vehicle)
			end
		)

		t.test(
			"포탑을 표적에서 돌려 놓으면 차체 앞에 표적이 있어도 고정하지 못한다",
			function()
				local world = newWorld()
				local pilot = launcher(world)
				aircraft(world) -- 차체 정면 1000
				aimTurret(world, pilot, 40)
				lockOn(world, pilot)
				expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
			end
		)

		t.test(
			"고정 거리는 무기 설정(Range)이다 — 전투기 거리(2200)를 넘어도 이 안이면 고정, 밖이면 못 한다",
			function()
				local range = LockConfig.Range
				local cfgRange
				do
					local world = newWorld()
					cfgRange = world.Config.VehicleWeapons.VWpn_SurfaceToAir_T1.AirLock.Range
					local pilot = launcher(world)
					local enemy = aircraft(world, { position = Vector3.new(0, 120, -(cfgRange - 100)) })
					expect(cfgRange - 100 > range).toBe(true)
					lockOn(world, pilot)
					expect(world.Lock.lockedTarget(pilot.Vehicle)).toBe(enemy.Vehicle)
				end
				local far = newWorld()
				local pilotFar = launcher(far)
				aircraft(far, { position = Vector3.new(0, 120, -(cfgRange + 200)) })
				lockOn(far, pilotFar)
				expect(far.Lock.lockedTarget(pilotFar.Vehicle)).toBeNil()
			end
		)

		t.test("원뿔 반각 밖(8° 초과)은 고정하지 못한다", function()
			local world = newWorld()
			local pilot = launcher(world)
			aircraft(world, { position = offAxis(LockConfig.ConeHalfAngle + 3, 1000) })
			lockOn(world, pilot)
			expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
		end)

		t.test(
			"표적 자격은 같다: 땅 위 군인·빈 항공기·같은 클랜·자기 차량은 후보가 아니다",
			function()
				local world = newWorld()
				local pilot = launcher(world)
				world.addAircraft({ VehicleId = PLAIN, Position = AHEAD, Driver = false }) -- 빈 항공기
				lockOn(world, pilot)
				expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
				expect(world.Lock.getState(pilot.Player).TargetId).toBeNil()
			end
		)

		t.test("선택을 끄면(false) 바로 해제하고, 선택하지 않으면 계산하지 않는다", function()
			local world = newWorld()
			local pilot = launcher(world)
			aircraft(world)
			scan(world, 20)
			expect(world.Lock.getCounters().Scans).toBe(0)
			lockOn(world, pilot)
			expect(world.Lock.lockedTarget(pilot.Vehicle) ~= nil).toBe(true)
			world.fireEvent(pilot.Player, SELECT, false)
			expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
		end)

		t.test("지대공 유도탄이 없는 지상 차량(전차)은 선택해도 고정하지 않는다", function()
			local world = newWorld()
			local tank = launcher(world, { vehicle = "Eq_Tank_05" })
			aircraft(world)
			lockOn(world, tank)
			expect(world.Lock.lockedTarget(tank.Vehicle)).toBeNil()
			expect(world.Lock.getState(tank.Player)).toBeNil()
		end)

		t.test("탄이 다 떨어지면 고정하지 않는다(슬롯 2 의 탄)", function()
			local world = newWorld()
			local pilot = launcher(world, { vehicle = PATRIOT })
			aircraft(world)
			deploy(world, pilot)
			lockOn(world, pilot)
			for seq = 1, 4 do
				world.step(2.1)
				fire(world, pilot, seq)
			end
			expect(ammo(world, pilot)).toBe(0)
			world.fireEvent(pilot.Player, SELECT, false)
			lockOn(world, pilot)
			expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
		end)
	end)

	t.describe("발사: 발사관에서 고정 표적을 쫓는 유도탄", function()
		t.test(
			"고정한 뒤 슬롯 2 를 쏘면 표적·선회(80)·수명·경로 길이가 서버 설정대로 들어가고 탄이 줄어든다",
			function()
				local world = newWorld()
				local pilot = launcher(world)
				local enemy = aircraft(world)
				deploy(world, pilot)
				expect(ammo(world, pilot)).toBe(4)
				lockOn(world, pilot)
				fire(world, pilot, 1)
				local request = world.requests[#world.requests]
				local _, weaponId = ammo(world, pilot)
				local weapon = world.Config.VehicleWeapons[weaponId]
				expect(request ~= nil).toBe(true)
				expect(request.WeaponId).toBe(weaponId)
				expect(request.HomingTarget).toBe(enemy.Vehicle)
				expect(request.HomingTurnRate).toBe(weapon.AirLock.TurnRate)
				expect(request.HomingTurnRate < world.Config.VehicleWeapons.VWpn_AirToAir_T1.AirLock.TurnRate).toBe(
					true
				)
				expect(request.Lifetime).toBe(weapon.AirLock.Lifetime)
				expect(request.MaxRange).toBe(weapon.AirLock.PathRange)
				expect(request.ServerVisual).toBe(true)
				expect(request.LaunchPath).toBeNil() -- 순항·탄도 경로 대신 발사관 방향에서 표적 쪽으로 방향을 튼다
				expect(request.VerticalLaunch).toBeNil()
				expect(request.Gravity).toBe(weapon.Projectile.Gravity)
				expect(ammo(world, pilot)).toBe(3)
			end
		)

		t.test(
			"발사 원점은 D-391 발사관 끝(서버 포구)이다 — 지상 미사일과 같은 점에서 나간다",
			function()
				local world = newWorld()
				local pilot = launcher(world)
				aircraft(world)
				deploy(world, pilot)
				lockOn(world, pilot)
				fire(world, pilot, 1)
				local samRequest = world.requests[#world.requests]
				world.step(2.1)
				world.fireEvent(pilot.Player, "VehicleFire", 1, Vector3.new(0, 0, -1), world.serverTime, 2)
				local missileRequest = world.requests[#world.requests]
				expect(missileRequest.WeaponId ~= samRequest.WeaponId).toBe(true)
				expect((samRequest.Origin - missileRequest.Origin).Magnitude < 0.5).toBe(true)
			end
		)

		t.test(
			"고정하지 못한 채 쏘면 표적 없이 직접 발사(중력 처짐만)이고 탄은 줄어든다",
			function()
				local world = newWorld()
				local pilot = launcher(world)
				deploy(world, pilot)
				fire(world, pilot, 1)
				local request = world.requests[#world.requests]
				expect(request ~= nil).toBe(true)
				expect(request.HomingTarget).toBeNil()
				expect(request.HomingTurnRate).toBeNil()
				expect(request.Lifetime).toBe(world.Config.VehicleWeapons[request.WeaponId].Projectile.Lifetime)
				expect(ammo(world, pilot)).toBe(3)
			end
		)

		t.test("전개하지 않은 발사차는 쏘지 못한다(기존 규칙 그대로)", function()
			local world = newWorld()
			local pilot = launcher(world)
			aircraft(world)
			lockOn(world, pilot)
			fire(world, pilot, 1)
			expect(#world.requests).toBe(0)
			expect(ammo(world, pilot)).toBe(4)
		end)

		t.test(
			"고정 표적이 있어도 좌표 모드로는 쏠 수 없다(표적 입력이 없는 무기)",
			function()
				local world = newWorld()
				local pilot = launcher(world)
				aircraft(world)
				deploy(world, pilot)
				lockOn(world, pilot)
				world.fireEvent(
					pilot.Player,
					"VehicleFire",
					SAM_SLOT,
					Vector3.new(0, 0, -1),
					world.serverTime,
					1,
					"Coordinate",
					500,
					400,
					30
				)
				expect(#world.requests).toBe(0)
				expect(ammo(world, pilot)).toBe(4)
			end
		)

		t.test("발사한 유도탄은 표적이 옆으로 비켜도 쫓아가 맞힌다", function()
			local world = newWorld()
			local pilot = launcher(world)
			local enemy = aircraft(world)
			deploy(world, pilot)
			lockOn(world, pilot)
			fire(world, pilot, 1)
			local hit = nil
			world.Services.ProjectileService.Exploded:Connect(function(_, position)
				hit = hit or position
			end)
			for frame = 1, 900 do
				if frame == 20 then
					world.moveVehicle(enemy.Vehicle, Vector3.new(60, 120, -1000)) -- 발사 뒤 옆으로 비킨다
				end
				world.stepFrames(1, DT)
				if hit ~= nil then
					break
				end
			end
			expect(hit ~= nil).toBe(true)
			expect((hit - enemy.Vehicle.PrimaryPart.Position).Magnitude < 14).toBe(true)
			expect(enemy.vehicleHealth() < enemy.Vehicle:GetAttribute(Names.Attr.VehicleMaxHealth)).toBe(true)
		end)

		t.test("표적이 플레어를 쏘면(확률 1) 유도가 끊겨 빗나간다", function()
			local world = ServiceWorld.new({
				services = SERVICES,
				aircraft = true,
				config = {
					Flare = function(section)
						section.Effect = { Radius = 1500, BreakChance = 1, DecoyDrop = 30 }
					end,
				},
			})
			expect(world.init()).toBeNil()
			world.start()
			world.Services.FlareService.setRandom(function()
				return 0
			end)
			local pilot = launcher(world)
			local enemy = aircraft(world)
			deploy(world, pilot)
			holdSelect(world, pilot, LockConfig.LockSeconds + 0.6)
			expect(world.Services.AirLockService.lockedTarget(pilot.Vehicle)).toBe(enemy.Vehicle)
			fire(world, pilot, 1)
			local projectileService = world.Services.ProjectileService
			expect(#projectileService.getChasers({ enemy.Vehicle })).toBe(1)
			world.stepFrames(10, DT)
			world.fireEvent(enemy.Player, Names.Remote.FlareLaunch)
			expect(world.Services.FlareService.getCounters().Broken).toBe(1)
			expect(#projectileService.getChasers({ enemy.Vehicle })).toBe(0)
			world.stepFrames(900, DT)
			expect(enemy.vehicleHealth()).toBe(enemy.Vehicle:GetAttribute(Names.Attr.VehicleMaxHealth))
		end)
	end)

	t.describe("표적 조종사의 경고: 락온 경고와 미사일 접근 경고", function()
		t.test("고정이 끝나면 표적 조종사에게만 락온 경고 Count 1, 풀리면 Count 0", function()
			local world = newWorld()
			local pilot = launcher(world)
			local enemy = aircraft(world)
			holdSelect(world, pilot, LockConfig.LockSeconds * 0.5)
			world.step(WarningConfig.Missile.ScanInterval + 0.05)
			expect(#world.fireClientLog(WARN)).toBe(0) -- 고정 중에는 알리지 않는다
			holdSelect(world, pilot, LockConfig.LockSeconds + 0.6)
			world.step(WarningConfig.Missile.ScanInterval + 0.05)
			local log = world.fireClientLog(WARN)
			expect(#log >= 1).toBe(true)
			for _, entry in log do
				expect(#entry.Recipients).toBe(1)
				expect(entry.Recipients[1]).toBe(enemy.Player)
			end
			expect(log[#log].Args[1].Count).toBe(1)
			world.fireEvent(pilot.Player, SELECT, false)
			world.step(WarningConfig.Missile.ScanInterval + 0.05)
			log = world.fireClientLog(WARN)
			expect(log[#log].Args[1].Count).toBe(0)
		end)

		t.test(
			"발사한 뒤 표적 조종사에게 기존 '미사일 접근' 경고가 간다(본인에게만)",
			function()
				local world = newWorld()
				local pilot = launcher(world)
				local enemy = aircraft(world)
				deploy(world, pilot)
				lockOn(world, pilot)
				fire(world, pilot, 1)
				world.stepFrames(20, DT)
				world.step(WarningConfig.Missile.ScanInterval + 0.05)
				local log = world.fireClientLog(Names.Remote.AircraftWarningMissile)
				expect(#log >= 1).toBe(true)
				for _, entry in log do
					expect(#entry.Recipients).toBe(1)
					expect(entry.Recipients[1]).toBe(enemy.Player)
				end
				expect(log[#log].Args[1].Count).toBe(1)
			end
		)
	end)

	t.describe("전투기 공중 표적 유도탄은 영향을 받지 않는다", function()
		t.test("전투기는 여전히 기수 방향 원뿔·전투기 거리/선회 값을 쓴다", function()
			local world = newWorld()
			local pilot = world.addAircraft({ VehicleId = "Eq_Fighter_11", Position = FIGHTER_START })
			local enemy = aircraft(world)
			lockOn(world, pilot)
			expect(world.Lock.lockedTarget(pilot.Vehicle)).toBe(enemy.Vehicle)
			world.advance(1)
			world.fireEvent(pilot.Player, "VehicleFire", 3, Vector3.new(0, 0, -1), world.serverTime, 1)
			local request = world.requests[#world.requests]
			expect(request.HomingTurnRate).toBe(world.Config.VehicleWeapons.VWpn_AirToAir_T1.AirLock.TurnRate)
		end)
	end)
end
