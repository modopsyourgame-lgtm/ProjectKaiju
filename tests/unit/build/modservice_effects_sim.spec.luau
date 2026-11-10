--!nonstrict
-- ModService 효과 시뮬레이션 스펙(체력·속도·반사판. 실제 ModService·VehicleService·DetectionService 소스를 ServiceWorld 의 가짜 세계에서 실행). 계약: docs/stages/stage-10b.md §3.8·§9, 결정 D-276.
-- 사양 문장: "차량 개조 ... 체력 증가 / 속도 증가 / 반사판(그 차량과 탑승자가 괴수 감지에 걸리는 거리를 줄임, 배율은 Config)".
--   체력 = VehicleService.setHealthScale(최대 체력 × 배율, 현재 체력은 비율 유지), 속도 = setSpeedScale, 반사판 = 차량 Model Attr.DetectionScale(5b DetectionService 가 읽는다).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local ModCfg = t.load("shared/Config/Mod")
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"WeaponService",
		"DetectionService",
		"VehicleService",
		"VehicleWeaponService",
		"ProjectileService",
		"FarmService",
		"ModService",
	}
	local HEALTH, SPEED, REFLECTOR = "Mod_Health", "Mod_Speed", "Mod_Reflector"
	local RANGE = 100 -- 시험용 감지 범위(Attribute 로 직접 정한다)

	local function newWorld()
		local world = ServiceWorld.new({ services = SERVICES, mod = true })
		expect(world.init()).toBeNil()
		world.start()
		world.Mod = world.Services.ModService
		world.Vehicle = world.Services.VehicleService
		world.Detection = world.Services.DetectionService
		return world
	end

	local function install(world, player, car, modId)
		world.unlockMod(player, modId)
		expect({ world.Mod.install(player, car, modId) }).toEqual({ true, "Ok" })
		world.step(ModCfg.Install.Cooldown)
	end

	t.describe("체력 증가(Mod_Health)", function()
		t.test("최대 체력이 Effects.HealthScale 배가 되고 현재 체력은 비율을 유지한다", function()
			local world = newWorld()
			local player = world.addModder("A")
			local car = world.addModVehicle(nil, { owner = player, near = player })
			local baseMax = car:GetAttribute(Names.Attr.VehicleMaxHealth)
			world.Vehicle.damage(car, baseMax / 2, { Kind = "Environment" })
			local ratio = car:GetAttribute(Names.Attr.VehicleHealth) / baseMax
			expect(ratio).toBeNear(0.5, 1e-6)
			install(world, player, car, HEALTH)
			local newMax = car:GetAttribute(Names.Attr.VehicleMaxHealth)
			expect(newMax).toBeNear(baseMax * ModCfg.Effects.HealthScale, 1e-6)
			expect(car:GetAttribute(Names.Attr.VehicleHealth) / newMax).toBeNear(ratio, 1e-6)
			expect(world.Vehicle.getVehicleInfo(car).MaxHealth).toBeNear(newMax, 1e-6)
		end)

		t.test("체력만 바뀐다: 속도 배율·감지 배율·거치 무기는 그대로", function()
			local world = newWorld()
			local player = world.addModder("A")
			local car = world.addModVehicle(nil, { owner = player, near = player })
			install(world, player, car, HEALTH)
			expect(car:GetAttribute(Names.Attr.VehicleSpeedScale)).toBeNil()
			expect(car:GetAttribute(Names.Attr.DetectionScale)).toBeNil()
			expect(car:GetAttribute(Names.Attr.MountedWeapon)).toBeNil()
		end)

		t.test("다른 차량에는 영향이 없다(개조는 그 차량 인스턴스에만)", function()
			local world = newWorld()
			local player = world.addModder("A")
			local car = world.addModVehicle(nil, { owner = player, near = player })
			local other = world.addDefaultVehicle("Civ_Vehicle_2", { near = player, offset = { -8, 0 } })
			local before = other:GetAttribute(Names.Attr.VehicleMaxHealth)
			install(world, player, car, HEALTH)
			expect(other:GetAttribute(Names.Attr.VehicleMaxHealth)).toBe(before)
			expect(world.modsOf(other)).toEqual({})
		end)
	end)

	t.describe("속도 증가(Mod_Speed)", function()
		t.test("Attr.VehicleSpeedScale 이 Effects.SpeedScale 이고 getVehicleInfo.SpeedScale 도 같다", function()
			local world = newWorld()
			local player = world.addModder("A")
			local car = world.addModVehicle(nil, { owner = player, near = player })
			expect(world.Vehicle.getVehicleInfo(car).SpeedScale).toBe(1)
			install(world, player, car, SPEED)
			expect(car:GetAttribute(Names.Attr.VehicleSpeedScale)).toBe(ModCfg.Effects.SpeedScale)
			expect(world.Vehicle.getVehicleInfo(car).SpeedScale).toBe(ModCfg.Effects.SpeedScale)
			expect(car:GetAttribute(Names.Attr.VehicleMaxHealth)).toBe(
				world.Config.Vehicle.Stats.Civ_Vehicle_1.MaxHealth
			)
		end)
	end)

	t.describe("반사판(Mod_Reflector): 5b DetectionService 가 감지 거리를 줄인다", function()
		local function monster(world)
			local player = world.addPlayer("Monster")
			expect(world.select(player, "Monster")).toBe(true) -- 진영(진짜 FactionService). 몸은 기지 부품의 가짜 괴수 서비스에 등록된다
			local model = world.addMonster({
				Player = player,
				MonsterId = "Bio_Land_T1",
				Position = Vector3.new(0, world.farmGroundY() + 5, 0),
			})
			world.setDetectionRange(model, RANGE)
			return model
		end

		-- 감지 범위 안에서 운전석에 탄 차량(감지 대상은 차량 한 대)
		local function driven(world, name, owner, x, offsetX)
			local driver = world.addModder(name, x, 0)
			local car = world.addModVehicle(nil, { owner = owner or driver, near = driver, offset = { offsetX, 0 } })
			return driver, car
		end

		t.test("Attr.DetectionScale = Effects.DetectionScale(차량 Model, 감지가 읽는 자리)", function()
			local world = newWorld()
			local player = world.addModder("A")
			local car = world.addModVehicle(nil, { owner = player, near = player })
			expect(car:GetAttribute(Names.Attr.DetectionScale)).toBeNil()
			install(world, player, car, REFLECTOR)
			expect(car:GetAttribute(Names.Attr.DetectionScale)).toBe(ModCfg.Effects.DetectionScale)
		end)

		t.test(
			"반사판 차량은 범위 × 배율 안까지 가까워야 걸리고, 반사판 없는 차량은 범위 전체에서 걸린다",
			function()
				local world = newWorld()
				monster(world)
				local plainDriver, plain = driven(world, "Plain", nil, -300, 0)
				local reflDriver, reflective = driven(world, "Refl", nil, -300, 0)
				install(world, reflDriver, reflective, REFLECTOR)
				local y = world.farmGroundY() + 5
				-- 차량을 감지 시험 위치로 옮기고(탑승 전) 운전석에 태운다
				world.moveVehicleTo(plain, Vector3.new(RANGE * ModCfg.Effects.DetectionScale + 10, y, 0))
				world.moveVehicleTo(reflective, Vector3.new(-(RANGE * ModCfg.Effects.DetectionScale + 10), y, 0))
				world.moveCharacter(plainDriver.Character, plain.PrimaryPart.Position + Vector3.new(0, 3, 0))
				world.moveCharacter(reflDriver.Character, reflective.PrimaryPart.Position + Vector3.new(0, 3, 0))
				expect(world.boardDriver(plainDriver, plain)).toBe(true)
				expect(world.boardDriver(reflDriver, reflective)).toBe(true)
				world.step(0.25)
				expect(world.Detection.isDetected(plain)).toBe(true) -- 70 < 100
				expect(world.Detection.isDetected(reflective)).toBe(false) -- 70 > 100 × 0.6
				local close = Vector3.new(-(RANGE * ModCfg.Effects.DetectionScale - 8), y, 0)
				world.moveVehicleTo(reflective, close)
				world.moveCharacter(reflDriver.Character, close) -- 탑승자는 가짜 세계에서 차량을 따라오지 않는다
				world.step(0.25)
				expect(world.Detection.isDetected(reflective)).toBe(true) -- 52 < 100 × 0.6 (배율 안으로 들어오면 걸린다)
			end
		)
	end)
end
