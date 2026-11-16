--!nonstrict
local World = require("../../support/ServiceWorld")
local V = require("../../support/MapWorld").Vector3
return function(t)
	local rules = t.load("shared/Logic/FirePreparation")
	local cfg = t.load("shared/Config/FirePreparation")
	t.test("H는 길게 눌러야 하고 이동 중 준비 및 준비 중 재전환은 막는다", function()
		t.expect(rules.transition("Stowed", cfg.HoldSeconds - 0.01, 0, cfg)).toBeNil()
		t.expect(rules.transition("Stowed", cfg.HoldSeconds, 0, cfg)).toBe("Deploying")
		t.expect(rules.transition("Stowed", cfg.HoldSeconds, cfg.MaxDeploySpeed + 1, cfg)).toBeNil()
		t.expect(rules.transition("Deploying", 100, 0, cfg)).toBeNil()
		t.expect(rules.transition("Deployed", cfg.HoldSeconds, 0, cfg)).toBe("Retracting")
		t.expect({ rules.step("Deploying", 0, cfg.DeploySeconds, cfg) }).toEqual({ "Deployed", 1 })
		t.expect({ rules.step("Retracting", 1, cfg.RetractSeconds, cfg) }).toEqual({ "Stowed", 0 })
	end)
	t.test("경사 발사는 차체 전방만 허용하고 반대·측면·NaN은 거부한다", function()
		t.expect(rules.facing(0, -100, cfg.FacingTolerance)).toBe(true)
		t.expect(rules.facing(100, 0, cfg.FacingTolerance)).toBe(false)
		t.expect(rules.facing(0, 100, cfg.FacingTolerance)).toBe(false)
		t.expect(rules.facing(0 / 0, -100, cfg.FacingTolerance)).toBe(false)
	end)
	t.test("화면 중심 ±15도는 수직과 수평을 함께 검사한다", function()
		local view = { x = 0, y = 0, z = -1 }
		t.expect(rules.inView(view, { x = 21, y = 0, z = -100 }, cfg.FacingTolerance)).toBe(true)
		t.expect(rules.inView(view, { x = 21, y = 21, z = -100 }, cfg.FacingTolerance)).toBe(false)
		t.expect(rules.inView(view, { x = 0, y = 0, z = 100 }, cfg.FacingTolerance)).toBe(false)
	end)
	t.test("서버 준비 완료 전 발사 거절, 전개 중 정지, 접기 완료 후 이동 복원", function()
		local w = World.new({
			aircraft = true,
			services = {
				"FactionService",
				"RelationService",
				"VehicleService",
				"VehiclePreparationService",
				"ProjectileService",
				"VehicleWeaponService",
			},
		})
		t.expect(w.init()).toBeNil()
		w.start()
		local driver = w.addDrivenVehicle({ VehicleId = "Mil_MissileLauncher_T1", Position = V.new(0, 22, 0) })
		local p = driver.Player
		local vehicle = w.Services.VehicleService.getVehicleOf(p.Character.Humanoid.SeatPart)
		local prepare = w.Services.VehiclePreparationService
		t.expect(prepare.canFire(vehicle)).toBe(false)
		w.advance(1)
		w.fireEvent(p, "VehicleFire", 1, V.new(0, 0, -1), w.serverTime, 1, "Pointer", V.new(0, 22, -200))
		t.expect(w.Services.VehicleWeaponService.getCounters().Rejected.LauncherNotReady).toBe(1)
		t.expect(w.Services.ProjectileService.getLiveCount()).toBe(0)
		w.fireEvent(p, "VehiclePrepare", true)
		w.stepFrames(15, 1 / 30)
		w.fireEvent(p, "VehiclePrepare", false)
		t.expect(vehicle.PrimaryPart.Anchored).toBe(false)
		w.fireEvent(p, "VehiclePrepare", true)
		w.stepFrames(125, 1 / 30)
		w.fireEvent(p, "VehiclePrepare", false)
		t.expect(vehicle:GetAttribute("DeploymentState")).toBe("Deployed")
		t.expect(vehicle.PrimaryPart.Anchored).toBe(true)
		t.expect(prepare.canFire(vehicle)).toBe(true)
		-- 추가 인자로 내부 자동 발사 플래그를 위조해도 잘못된 순번은 거절한다.
		w.fireEvent(p, "VehicleFire", 1, V.new(0, 0, -1), w.serverTime, 0, "Direct", nil, nil, nil, true)
		t.expect(w.Services.ProjectileService.getLiveCount()).toBe(0)
		w.fireEvent(p, "VehicleFire", 1, V.new(0, 0, -1), w.serverTime, 2, "Coordinate", 500, 400, 30)
		local shots = w.firedTo(p, "ProjectileSpawned")
		t.expect(#shots > 0).toBe(true)
		t.expect(shots[#shots].args[1].Velocity.Y > 0).toBe(true)
		t.expect(math.abs(shots[#shots].args[1].Velocity.Z) < 1e-6).toBe(true)
		-- 정상 발사 순번을 재사용하면서 내부 인자를 위조해도 재발사할 수 없다.
		local count = w.Services.VehicleWeaponService.getCounters().Shots
		w.stepFrames(300, 1 / 30)
		w.fireEvent(p, "VehicleFire", 1, V.new(0, 0, -1), w.serverTime, 1, "Coordinate", 500, 400, 30, true)
		w.fireEvent(p, "VehicleFire", 1, V.new(0, 0, -1), w.serverTime, 2, "Coordinate", 500, 400, 30)
		t.expect(w.Services.VehicleWeaponService.getCounters().Shots).toBe(count)
		t.expect(w.Services.VehicleWeaponService.getCounters().Rejected.BadSeq).toBe(1)
		w.fireEvent(p, "VehiclePrepare", true)
		w.stepFrames(125, 1 / 30)
		w.fireEvent(p, "VehiclePrepare", false)
		t.expect(vehicle:GetAttribute("DeploymentState")).toBe("Stowed")
		t.expect(vehicle.PrimaryPart.Anchored).toBe(false)
	end)
end
