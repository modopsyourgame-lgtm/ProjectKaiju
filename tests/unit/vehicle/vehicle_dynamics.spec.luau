--!nonstrict
return function(t)
	local dynamics = t.load("shared/Logic/VehicleDynamics")
	local aircraft = t.load("shared/Logic/AircraftDrive")
	local weapon = t.load("shared/Logic/VehicleWeapon")
	local equipment = t.load("shared/Logic/Equipment")
	local copy = t.load("shared/Util/TableUtil").deepCopy
	local roster = t.load("shared/Data/EquipmentRoster")
	local vehicles = t.load("shared/Data/Vehicles")
	local cfg = {}
	for _, name in
		{
			"Equipment",
			"EquipmentDimensions",
			"Shop",
			"Strings",
			"Weapons",
			"Vehicle",
			"Aircraft",
			"Ship",
			"VehicleWeapons",
			"VehicleDynamics",
		}
	do
		cfg[name] = copy(t.load("shared/Config/" .. name))
	end
	equipment.extendConfig(cfg, roster, vehicles)
	local before = copy(cfg)
	dynamics.apply(cfg, roster)

	local ship = t.load("shared/Logic/ShipDrive")
	t.test("대형 선체는 엔진 한도에 걸리지 않고 물 저항 보상은 제한한다", function()
		local client = cfg.Ship.Client
		local force, torque = ship.largeHullConstraints(client, 200, { x = 3, y = 2, z = 5 }, 196.2)
		t.expect(force or torque).toBe(false)
		force, torque = ship.largeHullConstraints(client, 1060000, { x = 95, y = 33, z = 475 }, 196.2)
		t.expect(force and torque).toBe(true)
		t.expect(ship.trackSpeed(12, 5, client.VelocityFeedbackLead)).toBe(5 + client.VelocityFeedbackLead)
		t.expect(ship.trackSpeed(-12, -5, client.VelocityFeedbackLead)).toBe(-5 - client.VelocityFeedbackLead)
		t.expect(ship.trackSpeed(12, 5, 0)).toBe(5)
	end)

	t.test(
		"모든 차량의 질량이 지상·항공·함선에 적용되고 탄약과 내구도는 유지된다",
		function()
			for id, stats in cfg.Vehicle.Stats do
				local mass = dynamics.mass(cfg.VehicleDynamics, id)
				t.expect(mass ~= nil).toBe(true)
				t.expect(stats.MaxHealth).toBe(before.Vehicle.Stats[id].MaxHealth)
				local old = before.Vehicle.Stats[id].Drive or before.Aircraft.Stats[id] or before.Ship.Stats[id]
				local new = stats.Drive or cfg.Aircraft.Stats[id] or cfg.Ship.Stats[id]
				t.expect(new.Acceleration).toBe(old.Acceleration * mass.Accel)
				t.expect(new.Deceleration).toBe(old.Deceleration * mass.Decel)
				t.expect(new.TurnRate).toBe(old.TurnRate * mass.Turn)
				t.expect(new.MaxSpeed).toBe(old.MaxSpeed)
			end
			local mass = cfg.VehicleDynamics.Mass
			t.expect(mass.VeryHeavy.Accel < mass.Heavy.Accel and mass.Heavy.Accel < mass.Light.Accel).toBe(true)
			t.expect(mass.VeryHeavy.Decel < mass.Light.Decel).toBe(true)
			t.expect(mass.VeryHeavy.Lag > mass.Light.Lag).toBe(true)
			t.expect(cfg.VehicleWeapons).toEqual(before.VehicleWeapons)
		end
	)

	t.test("정지한 비행기의 스풀업과 이륙 거리는 실제 활주 적분과 맞는다", function()
		for id, stats in cfg.Aircraft.Stats do
			if not stats.TakeoffSpeed then
				continue
			end
			local state = aircraft.newState("FixedWing", 0, 0, 0, 0)
			local ctx = { Clearance = 0, Altitude = 0, X = 0, Z = 0 }
			local input = { Throttle = 1, Lift = 0, Steer = 0 }
			local dt, distance = 0.002, 0
			for _ = 1, 15000 do
				local previous = state.Speed
				state = aircraft.step(cfg.Aircraft, "FixedWing", stats, 1, state, input, ctx, dt)
				if state.Speed >= stats.TakeoffSpeed then
					local fraction = (stats.TakeoffSpeed - previous) / (state.Speed - previous)
					distance += (previous + stats.TakeoffSpeed) / 2 * dt * fraction
					break
				end
				distance += (previous + state.Speed) / 2 * dt
			end
			local expected = dynamics.runway(stats.TakeoffSpeed, stats.Acceleration, stats.EngineSpoolSeconds)
			assert(math.abs(distance - expected) < 0.02, id)
			t.expect(stats.MinTakeoffDistance).toBe(math.ceil(expected * cfg.VehicleDynamics.RunwayMargin))
		end
	end)

	t.test("헬리콥터는 로터 회전수가 올라가기 전에는 뜨지 않는다", function()
		local stats = cfg.Aircraft.Stats.Eq_Helicopter_05
		local state = aircraft.newState("Rotary", 0, 0, 0, 0)
		local ctx = { Clearance = 0, Altitude = 0, X = 0, Z = 0 }
		local input = { Throttle = 0, Lift = 1, Steer = 0 }
		state = aircraft.step(cfg.Aircraft, "Rotary", stats, 1, state, input, ctx, stats.EngineSpoolSeconds / 2)
		t.expect(state.Spool).toBe(0.5)
		t.expect(state.Vy).toBe(0)
		t.expect(state.Grounded).toBe(true)
		state = aircraft.step(cfg.Aircraft, "Rotary", stats, 1, state, input, ctx, stats.EngineSpoolSeconds / 2)
		t.expect(state.Spool).toBe(1)
		t.expect(state.Vy > 0 and not state.Grounded).toBe(true)
	end)

	t.test("무거운 포탑은 천천히 돌고 제한 포탑은 허용 각도를 통과한다", function()
		local light = dynamics.turretRate(cfg.VehicleDynamics, "Eq_Tank_01")
		local heavy = dynamics.turretRate(cfg.VehicleDynamics, "Eq_Tank_11")
		t.expect(heavy < light).toBe(true)
		local mount = { YawMin = -120, YawMax = 120, PitchMin = -15, PitchMax = 20 }
		local goal = weapon.clampAim(mount, weapon.dirOf(-110, 12))
		local aim = weapon.approachAim(mount, 110, 0, goal, heavy * 0.1)
		t.expect(aim.Yaw < 110 and aim.Yaw > 100).toBe(true)
		t.expect(aim.Pitch).toBe(heavy * 0.1)
		mount.YawMin, mount.YawMax = -180, 180
		aim = weapon.approachAim(mount, 179, 0, weapon.clampAim(mount, weapon.dirOf(-179, 0)), 1)
		t.expect(math.abs(aim.Yaw)).toBe(180)
	end)
end
