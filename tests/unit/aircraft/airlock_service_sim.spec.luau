--!nonstrict
-- D-400 AirLockService(공중 표적 고정) + VehicleWeaponService(공중 표적 유도탄 발사) + AircraftWarningService(고정 경고) 서버 시뮬레이션 스펙.
-- 진짜 서비스 소스를 가짜 세계에서 실행한다. 확인하는 것: 선택(AirLock.Select)만으로 고정이 켜진다·고정 조건(원뿔·거리·시간)·표적 자격(적 항공기·비행 괴수, 같은 클랜·자기 기체·땅 위 괴수·비행 안 하는 괴수 제외)·
--   탄이 없거나 공중 표적 유도탄이 없는 기종은 고정하지 않는다·선택 알림 만료·고정 상태는 조종사 본인에게만·발사(고정 표적을 향해 선회, 고정 못 하면 직선)·플레어가 유도를 끊음·
--   고정 경고(표적 조종사에게만, 고정 완료에만, 해제)·잘못된 인자 거절.
-- 확인하지 못하는 것: 실제 엔진의 비행·소리·화면 → PROGRESS.md 의 사용자 직접 확인 목록.
local ServiceWorld = require("../../support/ServiceWorld")
local MapWorld = require("../../support/MapWorld")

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
		"VehicleWeaponService",
		"FlareService",
		"AirLockService",
		"AircraftWarningService",
	}
	local HUNTER = "Eq_Fighter_11" -- 공중 표적 유도탄 4발을 싣는 전투기(Data/EquipmentRoster)
	local PLAIN = "Mil_Fighter_T1" -- 공중 표적 유도탄이 없는 기본 전투기
	local SELECT = "AirLockSelect"
	local STATE = Names.Remote.AirLockState
	local WARN = Names.Remote.AircraftWarningLock
	local AAM_SLOT = 3
	local DT = 1 / 60
	local START = Vector3.new(0, 120, 0)
	local AHEAD = Vector3.new(0, 120, -1000) -- 기수(-Z) 정면 1000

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
		world.Projectile = world.Services.ProjectileService
		world.requests = {}
		local original = world.Projectile.spawn
		world.Projectile.spawn = function(req)
			table.insert(world.requests, req)
			return original(req)
		end
		return world
	end

	local function aircraft(world, o)
		o = o or {}
		local driven = world.addAircraft({
			VehicleId = o.vehicle or HUNTER,
			Position = o.position or START,
			Yaw = o.yaw,
			Faction = o.faction,
		})
		expect(driven.Seated).toBe(true)
		return driven
	end

	local function stateLog(world)
		return world.fireClientLog(STATE)
	end

	-- 한 걸음(스캔 간격보다 조금 더)
	local function scan(world, count)
		for _ = 1, count or 1 do
			world.step(LockConfig.ScanInterval + 0.01)
		end
	end

	-- 선택 알림을 SendInterval(실제 클라이언트가 보내는 간격)마다 보내며 seconds 만큼 시간을 흘린다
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

	-- 고정이 끝날 만큼(LockSeconds + 여유) 선택을 유지한다
	local function lockOn(world, pilot, seconds)
		holdSelect(world, pilot, seconds or LockConfig.LockSeconds + 0.6)
	end

	-- 각도(도)·거리만큼 기수(-Z) 앞에서 비켜난 위치(수평으로 벗어난다)
	local function offAxis(angle, distance, y)
		local radians = math.rad(angle)
		return Vector3.new(math.sin(radians) * distance, y or 120, -math.cos(radians) * distance)
	end

	local function fire(world, pilot, seq, mode)
		world.fireEvent(pilot.Player, "VehicleFire", AAM_SLOT, Vector3.new(0, 0, -1), world.serverTime, seq, mode)
	end

	local function ammo(world, pilot)
		local views = world.Services.VehicleWeaponService.getWeaponState(pilot.Vehicle)
		return views[AAM_SLOT].Mag, views[AAM_SLOT].WeaponId
	end

	t.describe("고정 켜기: 선택 알림 + 표적이 원뿔 안에 LockSeconds 머물기", function()
		t.test("선택하지 않으면 고정 계산을 하지 않는다", function()
			local world = newWorld()
			aircraft(world)
			aircraft(world, { vehicle = PLAIN, position = AHEAD })
			scan(world, 30)
			expect(world.Lock.getCounters().Scans).toBe(0)
			expect(#stateLog(world)).toBe(0)
		end)

		t.test(
			"정면 적 항공기를 LockSeconds 동안 두면 고정되고, 조종사 본인에게만 알린다",
			function()
				local world = newWorld()
				local pilot = aircraft(world)
				local enemy = aircraft(world, { vehicle = PLAIN, position = AHEAD })
				lockOn(world, pilot)
				local state = world.Lock.getState(pilot.Player)
				expect(state ~= nil).toBe(true)
				expect(state.Locked).toBe(true)
				expect(world.Lock.lockedTarget(pilot.Vehicle)).toBe(enemy.Vehicle)
				local log = stateLog(world)
				expect(#log > 0).toBe(true)
				for _, entry in log do
					expect(#entry.Recipients).toBe(1)
					expect(entry.Recipients[1]).toBe(pilot.Player)
				end
				local last = log[#log].Args[1]
				expect(last.Phase).toBe("Locked")
				expect(last.Target).toBe(enemy.Vehicle)
				expect(last.LockSeconds).toBe(LockConfig.LockSeconds)
			end
		)

		t.test("LockSeconds 가 지나기 전에는 고정 중(Acquiring)이고 발사 표적이 아니다", function()
			local world = newWorld()
			local pilot = aircraft(world)
			aircraft(world, { vehicle = PLAIN, position = AHEAD })
			holdSelect(world, pilot, LockConfig.LockSeconds * 0.5)
			local state = world.Lock.getState(pilot.Player)
			expect(state.Locked).toBe(false)
			expect(state.TargetId ~= nil).toBe(true)
			expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
			local log = stateLog(world)
			expect(log[#log].Args[1].Phase).toBe("Acquiring")
		end)

		t.test(
			"고정을 알린 뒤에도 StateResendSeconds 마다 다시 알린다(알림이 끊기지 않는다)",
			function()
				local world = newWorld()
				local pilot = aircraft(world)
				aircraft(world, { vehicle = PLAIN, position = AHEAD })
				lockOn(world, pilot)
				local before = #stateLog(world)
				holdSelect(world, pilot, LockConfig.StateResendSeconds * 3)
				expect(#stateLog(world) >= before + 2).toBe(true)
			end
		)
	end)

	t.describe("고정 조건: 원뿔·거리", function()
		t.test("원뿔 반각 안(경계 포함)은 고정되고 밖은 고정하지 못한다", function()
			local inside = newWorld()
			local pilotIn = aircraft(inside)
			aircraft(inside, { vehicle = PLAIN, position = offAxis(LockConfig.ConeHalfAngle - 1, 1000) })
			lockOn(inside, pilotIn)
			expect(inside.Lock.lockedTarget(pilotIn.Vehicle) ~= nil).toBe(true)

			local outside = newWorld()
			local pilotOut = aircraft(outside)
			aircraft(outside, { vehicle = PLAIN, position = offAxis(LockConfig.ConeHalfAngle + 3, 1000) })
			lockOn(outside, pilotOut)
			expect(outside.Lock.lockedTarget(pilotOut.Vehicle)).toBeNil()
			expect(outside.Lock.getState(pilotOut.Player).TargetId).toBeNil()
		end)

		t.test("Range 안은 고정되고 밖은 고정하지 못한다", function()
			local near = newWorld()
			local pilotNear = aircraft(near)
			aircraft(near, { vehicle = PLAIN, position = Vector3.new(0, 120, -(LockConfig.Range - 100)) })
			lockOn(near, pilotNear)
			expect(near.Lock.lockedTarget(pilotNear.Vehicle) ~= nil).toBe(true)

			local far = newWorld()
			local pilotFar = aircraft(far)
			aircraft(far, { vehicle = PLAIN, position = Vector3.new(0, 120, -(LockConfig.Range + 100)) })
			lockOn(far, pilotFar)
			expect(far.Lock.lockedTarget(pilotFar.Vehicle)).toBeNil()
		end)

		t.test("뒤에 있는 적은 고정하지 못한다(기수 방향이 기준)", function()
			local world = newWorld()
			local pilot = aircraft(world)
			aircraft(world, { vehicle = PLAIN, position = Vector3.new(0, 120, 800) })
			lockOn(world, pilot)
			expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
		end)

		t.test(
			"고정 도중 표적이 원뿔을 벗어나 유예 시간을 넘기면 처음부터 다시 센다",
			function()
				local world = newWorld()
				local pilot = aircraft(world)
				local enemy = aircraft(world, { vehicle = PLAIN, position = AHEAD })
				holdSelect(world, pilot, LockConfig.LockSeconds * 0.6)
				world.moveVehicle(enemy.Vehicle, offAxis(40, 1000))
				holdSelect(world, pilot, LockConfig.LossGraceSeconds + 0.4)
				expect(world.Lock.getState(pilot.Player).TargetId).toBeNil() -- 놓았다
				expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
				world.moveVehicle(enemy.Vehicle, AHEAD)
				holdSelect(world, pilot, LockConfig.LockSeconds * 0.6)
				expect(world.Lock.getState(pilot.Player).Locked).toBe(false) -- 처음부터 다시: 아직 고정 전
				holdSelect(world, pilot, LockConfig.LockSeconds)
				expect(world.Lock.lockedTarget(pilot.Vehicle) ~= nil).toBe(true)
			end
		)
	end)

	t.describe("표적 자격: 적 항공기·비행 중 괴수만, 피아·자기 자신은 제외", function()
		t.test(
			"같은 클랜 조종사는 고정하지 못한다(기존 피아 규칙 RelationService.canDamage)",
			function()
				local world = newWorld()
				world.Services.RelationService.setClanResolver(function()
					return true
				end)
				local pilot = aircraft(world)
				aircraft(world, { vehicle = PLAIN, position = AHEAD })
				lockOn(world, pilot)
				expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
				expect(world.Lock.getState(pilot.Player).TargetId).toBeNil()
			end
		)

		t.test(
			"같은 클랜이 아니면 같은 군 진영이어도 고정한다(인간끼리 공격 가능한 사양)",
			function()
				local world = newWorld()
				world.Services.RelationService.setClanResolver(function()
					return false
				end)
				local pilot = aircraft(world)
				local enemy = aircraft(world, { vehicle = PLAIN, position = AHEAD })
				lockOn(world, pilot)
				expect(world.Lock.lockedTarget(pilot.Vehicle)).toBe(enemy.Vehicle)
			end
		)

		t.test("자기 기체는 표적이 아니다(혼자 있으면 고정할 것이 없다)", function()
			local world = newWorld()
			local pilot = aircraft(world)
			lockOn(world, pilot)
			expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
			expect(world.Lock.getState(pilot.Player).TargetId).toBeNil()
		end)

		t.test("조종사가 없는 빈 항공기·땅 위의 군인은 표적이 아니다", function()
			local world = newWorld()
			local pilot = aircraft(world)
			world.addAircraft({ VehicleId = PLAIN, Position = AHEAD, Driver = false })
			world.addTarget({ Kind = "Character", Faction = "Military", Position = Vector3.new(0, 120, -900) })
			lockOn(world, pilot)
			expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
		end)

		t.test("비행 중인 괴수는 고정하고, 날지 않는 괴수는 고정하지 못한다", function()
			local flying = newWorld()
			local pilot = aircraft(flying)
			local monster =
				flying.addTarget({ Kind = "Monster", Position = AHEAD, Health = 20000, BodySize = { 6, 6, 6 } })
			monster.Model:SetAttribute(Names.Attr.MonsterFlying, true)
			lockOn(flying, pilot)
			expect(flying.Lock.lockedTarget(pilot.Vehicle)).toBe(monster.Model)

			local walking = newWorld()
			local pilot2 = aircraft(walking)
			walking.addTarget({ Kind = "Monster", Position = AHEAD, Health = 20000, BodySize = { 6, 6, 6 } })
			lockOn(walking, pilot2)
			expect(walking.Lock.lockedTarget(pilot2.Vehicle)).toBeNil()
		end)

		t.test(
			"여럿이면 기수에 가장 가까운(각도가 작은) 표적을 잡고, 잡은 뒤에는 바꾸지 않는다",
			function()
				local world = newWorld()
				local pilot = aircraft(world)
				local wide = aircraft(world, { vehicle = PLAIN, position = offAxis(5, 900) })
				local center = aircraft(world, { vehicle = PLAIN, position = offAxis(1, 1000) })
				lockOn(world, pilot)
				expect(world.Lock.lockedTarget(pilot.Vehicle)).toBe(center.Vehicle)
				world.moveVehicle(center.Vehicle, offAxis(6, 1000)) -- 더 좋은 후보(wide)가 있어도 이미 잡은 표적은 Keep 원뿔 안이면 유지
				world.moveVehicle(wide.Vehicle, offAxis(0.2, 900))
				holdSelect(world, pilot, 0.5)
				expect(world.Lock.lockedTarget(pilot.Vehicle)).toBe(center.Vehicle)
			end
		)
	end)

	t.describe("고정을 할 수 없는 조종사·해제", function()
		t.test("공중 표적 유도탄이 없는 기본 전투기는 선택해도 고정하지 않는다", function()
			local world = newWorld()
			local pilot = aircraft(world, { vehicle = PLAIN })
			aircraft(world, { vehicle = PLAIN, position = AHEAD })
			lockOn(world, pilot)
			expect(world.Lock.getState(pilot.Player)).toBeNil()
			expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
		end)

		t.test(
			"걷는 사람이 선택을 보내도 고정하지 않는다(서버가 거절하고 세어 둔다)",
			function()
				local world = newWorld()
				local walker =
					world.addTarget({ Kind = "Character", Faction = "Military", Position = Vector3.new(30, 4, 0) })
				world.fireEvent(walker.Player, SELECT, true)
				expect(world.Lock.getState(walker.Player)).toBeNil()
				expect(world.Lock.getCounters().Rejected).toBe(1)
				expect(world.Lock.getCounters().Selected).toBe(0)
			end
		)

		t.test(
			"선택 알림이 SelectExpireSeconds 넘게 오지 않으면 서버가 스스로 고정을 끈다",
			function()
				local world = newWorld()
				local pilot = aircraft(world)
				aircraft(world, { vehicle = PLAIN, position = AHEAD })
				lockOn(world, pilot)
				expect(world.Lock.lockedTarget(pilot.Vehicle) ~= nil).toBe(true)
				world.step(LockConfig.SelectExpireSeconds + 0.5) -- 클라이언트가 끊겼다(더 보내지 않는다)
				world.step(LockConfig.ScanInterval + 0.01)
				expect(world.Lock.getState(pilot.Player)).toBeNil()
				expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
				local log = stateLog(world)
				expect(log[#log].Args[1].Phase).toBe("None") -- 해제를 알렸다
			end
		)

		t.test("선택을 끄면(false) 바로 해제하고 해제를 알린다", function()
			local world = newWorld()
			local pilot = aircraft(world)
			aircraft(world, { vehicle = PLAIN, position = AHEAD })
			lockOn(world, pilot)
			world.fireEvent(pilot.Player, SELECT, false)
			expect(world.Lock.getState(pilot.Player)).toBeNil()
			expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
			local log = stateLog(world)
			expect(log[#log].Args[1].Phase).toBe("None")
		end)

		t.test("하차하면 해제한다", function()
			local world = newWorld()
			local pilot = aircraft(world)
			aircraft(world, { vehicle = PLAIN, position = AHEAD })
			lockOn(world, pilot)
			expect(world.Services.VehicleService.eject(pilot.Player, "Test")).toBe(true)
			expect(world.Lock.getState(pilot.Player)).toBeNil()
			expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
		end)

		t.test("표적이 파괴되면 바로 놓는다(고정이 남지 않는다)", function()
			local world = newWorld()
			local pilot = aircraft(world)
			local enemy = aircraft(world, { vehicle = PLAIN, position = AHEAD })
			lockOn(world, pilot)
			expect(world.Lock.lockedTarget(pilot.Vehicle)).toBe(enemy.Vehicle)
			world.Services.VehicleService.damage(enemy.Vehicle, 99999, { Source = "Test" })
			holdSelect(world, pilot, 0.4)
			expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
			expect(world.Lock.getState(pilot.Player).TargetId).toBeNil()
		end)

		t.test(
			"선택 알림의 인자가 boolean 하나가 아니면 서버가 버린다(표적·위치를 끼워 보낼 수 없다)",
			function()
				local world = newWorld()
				local pilot = aircraft(world)
				local enemy = aircraft(world, { vehicle = PLAIN, position = AHEAD })
				-- 서버 속도 제한(AirLock.Select 연발 5)을 넘지 않게 잘못된 모양 4가지 + 올바른 한 번
				world.fireEvent(pilot.Player, SELECT, "yes")
				world.fireEvent(pilot.Player, SELECT, enemy.Vehicle)
				world.fireEvent(pilot.Player, SELECT, true, enemy.Vehicle)
				world.fireEvent(pilot.Player, SELECT)
				expect(world.Lock.getCounters().Selected).toBe(0)
				expect(world.Lock.getState(pilot.Player)).toBeNil()
				world.fireEvent(pilot.Player, SELECT, true)
				expect(world.Lock.getCounters().Selected).toBe(1)
			end
		)
	end)

	t.describe("발사: 고정 표적을 쫓는 유도탄", function()
		t.test(
			"고정한 뒤 3번 슬롯을 쏘면 표적·선회·수명·경로 길이가 서버 설정대로 들어가고 탄이 줄어든다",
			function()
				local world = newWorld()
				local pilot = aircraft(world)
				local enemy = aircraft(world, { vehicle = PLAIN, position = AHEAD })
				expect(ammo(world, pilot)).toBe(4)
				lockOn(world, pilot)
				fire(world, pilot, 1)
				local request = world.requests[#world.requests]
				local _, weaponId = ammo(world, pilot)
				local weapon = world.Config.VehicleWeapons[weaponId]
				expect(request.WeaponId).toBe(weaponId)
				expect(request.HomingTarget).toBe(enemy.Vehicle)
				expect(request.HomingTurnRate).toBe(weapon.AirLock.TurnRate)
				expect(request.Lifetime).toBe(weapon.AirLock.Lifetime)
				expect(request.MaxRange).toBe(weapon.AirLock.PathRange)
				expect(request.ServerVisual).toBe(true)
				expect(ammo(world, pilot)).toBe(3)
			end
		)

		t.test(
			"고정하지 못한 채 쏘면 표적 없이 직선(중력 처짐만)으로 나가고 탄은 줄어든다",
			function()
				local world = newWorld()
				local pilot = aircraft(world)
				world.advance(1)
				fire(world, pilot, 1)
				local request = world.requests[#world.requests]
				expect(request ~= nil).toBe(true)
				expect(request.HomingTarget).toBeNil()
				expect(request.HomingTurnRate).toBeNil()
				expect(request.Lifetime).toBe(world.Config.VehicleWeapons[request.WeaponId].Projectile.Lifetime)
				expect(ammo(world, pilot)).toBe(3)
			end
		)

		t.test(
			"고정 표적이 있어도 좌표·레이더 모드로는 쏠 수 없다(표적 입력이 없는 무기)",
			function()
				local world = newWorld()
				local pilot = aircraft(world)
				aircraft(world, { vehicle = PLAIN, position = AHEAD })
				lockOn(world, pilot)
				local before = #world.requests
				world.fireEvent(
					pilot.Player,
					"VehicleFire",
					AAM_SLOT,
					Vector3.new(0, 0, -1),
					world.serverTime,
					1,
					"Radar",
					10,
					10
				)
				world.fireEvent(
					pilot.Player,
					"VehicleFire",
					AAM_SLOT,
					Vector3.new(0, 0, -1),
					world.serverTime,
					2,
					"Coordinate",
					3,
					4,
					100
				)
				expect(#world.requests).toBe(before)
				expect(ammo(world, pilot)).toBe(4)
			end
		)

		t.test("탄이 다 떨어지면 고정하지 않는다", function()
			local world = newWorld()
			local pilot = aircraft(world)
			world.advance(1)
			for seq = 1, 4 do
				fire(world, pilot, seq)
				world.advance(2.2)
			end
			expect(ammo(world, pilot)).toBe(0)
			aircraft(world, { vehicle = PLAIN, position = AHEAD })
			lockOn(world, pilot)
			expect(world.Lock.getState(pilot.Player)).toBeNil()
			expect(world.Lock.lockedTarget(pilot.Vehicle)).toBeNil()
		end)

		t.test(
			"발사한 유도탄은 표적이 옆으로 비켜도 쫓아가 맞히고, 고정 없이 쏜 직선탄은 빗나간다",
			function()
				local function fly(withLock)
					local world = newWorld()
					local pilot = aircraft(world)
					local enemy = aircraft(world, { vehicle = PLAIN, position = AHEAD })
					if withLock then
						lockOn(world, pilot)
					else
						world.advance(1)
					end
					fire(world, pilot, 1)
					local hit = nil
					world.Projectile.Exploded:Connect(function(_, position)
						hit = hit or position
					end)
					for frame = 1, 600 do
						if frame == 20 then
							world.moveVehicle(enemy.Vehicle, Vector3.new(90, 120, -1000)) -- 발사 뒤 옆으로 90 비킨다
						end
						world.stepFrames(1, DT)
						if hit ~= nil then
							break
						end
					end
					return world, enemy, hit
				end
				local _, enemy, hit = fly(true)
				expect(hit ~= nil).toBe(true)
				expect((hit - enemy.Vehicle.PrimaryPart.Position).Magnitude < 14).toBe(true)
				expect(enemy.vehicleHealth() < enemy.Vehicle:GetAttribute(Names.Attr.VehicleMaxHealth)).toBe(true)
				local _, enemy2 = fly(false)
				expect(enemy2.vehicleHealth()).toBe(enemy2.Vehicle:GetAttribute(Names.Attr.VehicleMaxHealth))
			end
		)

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
			local lock = world.Services.AirLockService
			local pilot = aircraft(world)
			local enemy = aircraft(world, { vehicle = PLAIN, position = AHEAD })
			holdSelect(world, pilot, LockConfig.LockSeconds + 0.6)
			expect(lock.lockedTarget(pilot.Vehicle)).toBe(enemy.Vehicle)
			fire(world, pilot, 1)
			local projectileService = world.Services.ProjectileService
			expect(#projectileService.getChasers({ enemy.Vehicle })).toBe(1)
			world.stepFrames(10, DT)
			world.fireEvent(enemy.Player, Names.Remote.FlareLaunch)
			expect(world.Services.FlareService.getCounters().Broken).toBe(1)
			expect(#projectileService.getChasers({ enemy.Vehicle })).toBe(0)
			world.stepFrames(600, DT)
			expect(enemy.vehicleHealth()).toBe(enemy.Vehicle:GetAttribute(Names.Attr.VehicleMaxHealth))
		end)

		t.test(
			"발사한 뒤 표적 조종사에게는 기존 '미사일 접근' 경고가 간다(본인에게만)",
			function()
				local world = newWorld()
				local pilot = aircraft(world)
				local enemy = aircraft(world, { vehicle = PLAIN, position = AHEAD })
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

	t.describe("고정 경고: 표적이 된 조종사에게만, 고정이 끝난 뒤에만", function()
		t.test(
			"고정 중에는 알리지 않고 고정이 끝나면 표적 조종사에게만 Count 1 을 보낸다",
			function()
				local world = newWorld()
				local pilot = aircraft(world)
				local enemy = aircraft(world, { vehicle = PLAIN, position = AHEAD })
				holdSelect(world, pilot, LockConfig.LockSeconds * 0.5)
				world.step(WarningConfig.Missile.ScanInterval + 0.05)
				expect(#world.fireClientLog(WARN)).toBe(0) -- 아직 고정 중: 경고 없음
				holdSelect(world, pilot, LockConfig.LockSeconds + 0.6)
				world.step(WarningConfig.Missile.ScanInterval + 0.05)
				local log = world.fireClientLog(WARN)
				expect(#log >= 1).toBe(true)
				for _, entry in log do
					expect(#entry.Recipients).toBe(1)
					expect(entry.Recipients[1]).toBe(enemy.Player) -- 쏘는 쪽(pilot)에게는 가지 않는다
					expect(entry.Recipients[1] ~= pilot.Player).toBe(true)
				end
				expect(log[#log].Args[1].Count).toBe(1)
			end
		)

		t.test("고정이 풀리면 해제(Count 0)를 보낸다", function()
			local world = newWorld()
			local pilot = aircraft(world)
			local enemy = aircraft(world, { vehicle = PLAIN, position = AHEAD })
			lockOn(world, pilot)
			world.step(WarningConfig.Missile.ScanInterval + 0.05)
			expect(#world.fireClientLog(WARN) >= 1).toBe(true)
			world.fireEvent(pilot.Player, SELECT, false)
			world.step(WarningConfig.Missile.ScanInterval + 0.05)
			local log = world.fireClientLog(WARN)
			expect(log[#log].Args[1].Count).toBe(0)
			expect(log[#log].Recipients[1]).toBe(enemy.Player)
			local before = #log
			world.step(3)
			expect(#world.fireClientLog(WARN)).toBe(before) -- 해제 뒤에는 더 보내지 않는다
		end)

		t.test(
			"경고가 이어지는 동안 Lock.ResendSeconds 마다 다시 알린다(클라이언트 만료 전에)",
			function()
				local world = newWorld()
				local pilot = aircraft(world)
				aircraft(world, { vehicle = PLAIN, position = AHEAD })
				lockOn(world, pilot)
				world.step(WarningConfig.Missile.ScanInterval + 0.05)
				local before = #world.fireClientLog(WARN)
				holdSelect(world, pilot, WarningConfig.Lock.ResendSeconds * 3)
				expect(#world.fireClientLog(WARN) >= before + 2).toBe(true)
				expect(WarningConfig.Lock.ExpireSeconds > WarningConfig.Lock.ResendSeconds).toBe(true)
			end
		)

		t.test("두 조종사가 같은 표적을 고정하면 Count 2 를 보낸다", function()
			local world = newWorld()
			local first = aircraft(world)
			local second = aircraft(world, { position = Vector3.new(40, 120, 0) })
			local enemy = aircraft(world, { vehicle = PLAIN, position = Vector3.new(20, 120, -1000) })
			world.fireEvent(first.Player, SELECT, true)
			world.fireEvent(second.Player, SELECT, true)
			world.step(LockConfig.LockSeconds + 0.6)
			world.step(WarningConfig.Missile.ScanInterval + 0.05)
			expect(world.Lock.getLockersOf(enemy.Vehicle)).toBe(2)
			local log = world.fireClientLog(WARN)
			expect(log[#log].Args[1].Count).toBe(2)
		end)

		t.test("괴수 표적에는 조종사 경고가 없다(고정은 되지만 보낼 상대가 없다)", function()
			local world = newWorld()
			local pilot = aircraft(world)
			local monster =
				world.addTarget({ Kind = "Monster", Position = AHEAD, Health = 20000, BodySize = { 6, 6, 6 } })
			monster.Model:SetAttribute(Names.Attr.MonsterFlying, true)
			lockOn(world, pilot)
			world.step(WarningConfig.Missile.ScanInterval + 0.05)
			expect(world.Lock.getLockersOf(monster.Model)).toBe(1)
			expect(#world.fireClientLog(WARN)).toBe(0)
		end)

		t.test("경고 기능을 끄면(Enabled = false) 고정은 되지만 경고는 가지 않는다", function()
			local world = ServiceWorld.new({
				services = SERVICES,
				aircraft = true,
				config = {
					AircraftWarning = function(section)
						section.Enabled = false
					end,
				},
			})
			expect(world.init()).toBeNil()
			world.start()
			local pilot = aircraft(world)
			aircraft(world, { vehicle = PLAIN, position = AHEAD })
			lockOn(world, pilot)
			expect(world.Services.AirLockService.lockedTarget(pilot.Vehicle) ~= nil).toBe(true)
			expect(#world.fireClientLog(WARN)).toBe(0)
		end)
	end)
end
