--!nonstrict
-- ModService 위장막 샘플링 시뮬레이션 스펙(실제 ModService·VehicleService 소스를 ServiceWorld 의 가짜 세계에서 실행). 계약: docs/stages/stage-10b.md §3.8·§9, 결정 D-275.
-- 사양 문장: "위장막(길리슈트처럼 주변과 동화되어 보이게 하는 시각 효과만 있다. 차량 아래 지형·바닥 재질을 주기적으로 샘플링해 위장막 색과 재질을 맞춘다. 다른 게임 효과는 없다.)"
--   서버는 차량 Model Attribute(CamoColor·CamoMaterial)만 쓴다. 파트 색·재질·충돌과 다른 게임 Attribute 는 건드리지 않는다. 지면 지정은 ModWorld.setCamoSurface(아래로 향한 Raycast 주입).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, Color3 = MapWorld.Vector3, MapWorld.Color3
	local expect = t.expect

	local Names = t.load("shared/Names")
	local ModCfg = t.load("shared/Config/Mod")
	local Camo = ModCfg.Camo
	local CAMO = "Mod_Camo"
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"WeaponService",
		"VehicleService",
		"VehicleWeaponService",
		"ProjectileService",
		"FarmService",
		"ModService",
	}

	local function newWorld(config)
		local world = ServiceWorld.new({ services = SERVICES, mod = true, config = config })
		expect(world.init()).toBeNil()
		world.start()
		world.Mod = world.Services.ModService
		return world
	end

	local function setup(world, surface)
		if surface ~= nil then
			world.setCamoSurface(surface)
		end
		local player = world.addModder("A")
		local car = world.addModVehicle(nil, { owner = player, near = player })
		world.unlockMod(player, CAMO)
		return player, car
	end

	local function install(world, player, car)
		expect({ world.Mod.install(player, car, CAMO) }).toEqual({ true, "Ok" })
	end

	local function rgb(color)
		return math.floor(color.R * 255 + 0.5), math.floor(color.G * 255 + 0.5), math.floor(color.B * 255 + 0.5)
	end

	-- 차체 파트의 색·재질·충돌·앵커·투명도를 한 문자열로(서버가 파트를 건드리지 않았는지 비교)
	local function partsFingerprint(car)
		local lines = {}
		for _, descendant in car:GetDescendants() do
			if descendant:IsA("BasePart") then
				local color = "default"
				if descendant.Color ~= nil then
					local r, g, b = rgb(descendant.Color)
					color = string.format("%d,%d,%d", r, g, b)
				end
				table.insert(
					lines,
					string.format(
						"%s|%s|%s|%s|%s|%s",
						descendant:GetFullName(),
						color,
						tostring(descendant.Material),
						tostring(descendant.CanCollide),
						tostring(descendant.Anchored),
						tostring(descendant.Transparency)
					)
				)
			end
		end
		table.sort(lines)
		return table.concat(lines, "\n")
	end

	t.describe("설치하면 즉시 한 번 샘플링한다", function()
		t.test("파트 지면: 맞은 파트의 색(양자화)과 재질이 Attribute 로 나온다", function()
			local world = newWorld()
			local player, car = setup(world, { Color = Color3.fromRGB(41, 130, 44), Material = "Grass" })
			expect(world.camoOf(car)).toBeNil()
			install(world, player, car)
			local color, material = world.camoOf(car)
			expect(material).toBe("Grass")
			local r, g, b = rgb(color)
			local step = Camo.ColorStep
			expect({ r, g, b }).toEqual({
				math.floor(41 / step + 0.5) * step,
				math.floor(130 / step + 0.5) * step,
				math.floor(44 / step + 0.5) * step,
			})
			expect(world.modCounters().CamoSamples).toBe(1)
			expect(world.modCounters().CamoWrites).toBe(1)
			expect(world.modCounters().CamoVehicles).toBe(1)
		end)

		t.test("지형: Terrain:GetMaterialColor 의 색을 쓴다", function()
			local world = newWorld()
			local player, car = setup(world, { Terrain = true, Material = "Grass" })
			world.setTerrainColor("Grass", Color3.fromRGB(10, 100, 200))
			install(world, player, car)
			local color, material = world.camoOf(car)
			expect(material).toBe("Grass")
			local r, g, b = rgb(color)
			local step = Camo.ColorStep
			expect({ r, g, b }).toEqual({
				math.floor(10 / step + 0.5) * step,
				math.floor(100 / step + 0.5) * step,
				math.floor(200 / step + 0.5) * step,
			})
		end)

		t.test("허용 재질 표에 없는 재질은 FallbackMaterial 로 나온다", function()
			local world = newWorld()
			local player, car = setup(world, { Material = "Metal" })
			install(world, player, car)
			local _, material = world.camoOf(car)
			expect(material).toBe(Camo.FallbackMaterial)
		end)

		t.test("물 위·허공에서는 쓰지 않는다(마지막 값 유지, 처음이면 비어 있다)", function()
			local world = newWorld()
			local player, car = setup(world, { Material = "Water" })
			install(world, player, car)
			expect(world.camoOf(car)).toBeNil()
			expect(world.modCounters().CamoSamples).toBe(1)
			expect(world.modCounters().CamoWrites).toBe(0)
			expect(world.modsOf(car)).toEqual({ CAMO }) -- 개조 자체는 설치됐다
		end)
	end)

	t.describe("주기: 간격·이동 거리·강제 간격", function()
		t.test("정지한 차량은 ForceInterval 이 지나야 다시 샘플링한다", function()
			local world = newWorld()
			local player, car = setup(world, { Material = "Sand", Color = Color3.fromRGB(190, 170, 120) })
			install(world, player, car)
			world.stepModTime(Camo.ForceInterval - 1)
			expect(world.modCounters().CamoSamples).toBe(1)
			world.stepModTime(1 + Camo.TickInterval)
			expect(world.modCounters().CamoSamples).toBe(2)
		end)

		t.test(
			"MinMoveDistance 이상 움직이면 SampleInterval 마다 샘플링하고, 그 미만이면 안 한다",
			function()
				local world = newWorld()
				local player, car = setup(world, { Material = "Sand" })
				install(world, player, car)
				local origin = car.PrimaryPart.Position
				world.stepModTime(Camo.SampleInterval + Camo.TickInterval)
				world.moveVehicleTo(car, origin + Vector3.new(Camo.MinMoveDistance - 0.5, 0, 0))
				world.stepModTime(Camo.SampleInterval + Camo.TickInterval)
				expect(world.modCounters().CamoSamples).toBe(1) -- 거리 미달
				world.moveVehicleTo(car, origin + Vector3.new(Camo.MinMoveDistance + 0.5, 0, 0))
				world.stepModTime(Camo.SampleInterval + Camo.TickInterval)
				expect(world.modCounters().CamoSamples).toBe(2)
			end
		)

		t.test("SampleInterval 안에는 아무리 움직여도 다시 샘플링하지 않는다", function()
			local world = newWorld()
			local player, car = setup(world, { Material = "Sand" })
			install(world, player, car)
			world.moveVehicleTo(car, car.PrimaryPart.Position + Vector3.new(50, 0, 0))
			world.stepModTime(Camo.SampleInterval - Camo.TickInterval)
			expect(world.modCounters().CamoSamples).toBe(1)
		end)

		t.test(
			"한 틱에 MaxPerTick 대까지만, 아직 안 본 차량이 다음 틱에 차례로 샘플링된다",
			function()
				local world = newWorld({
					Mod = function(section)
						section.Camo.MaxPerTick = 2
					end,
				})
				world.setCamoSurface({ Material = "Sand" })
				local player = world.addModder("A")
				world.unlockMod(player, CAMO)
				local cars = {}
				for index = 1, 4 do
					local car = world.addModVehicle(nil, { owner = player, near = player })
					install(world, player, car)
					world.moveVehicleTo(car, car.PrimaryPart.Position + Vector3.new(0, 0, index * 100)) -- 차량마다 다른 자리
					table.insert(cars, car)
					world.step(ModCfg.Install.Cooldown)
				end
				world.stepModTime(Camo.ForceInterval * 3) -- 모두 한 번씩은 샘플링되고 잠잠해진 상태
				for _, car in cars do
					world.moveVehicleTo(car, car.PrimaryPart.Position + Vector3.new(0, 0, 1000)) -- 이동 거리 조건을 채운다
				end
				local sampledAt = {}
				world.setRaycastHandler(function(origin, direction)
					if direction.Y < 0 then
						table.insert(sampledAt, origin.Z)
					end
					return nil
				end)
				world.step(Camo.SampleInterval * 2, Camo.SampleInterval * 2) -- 첫 점검 틱 하나
				expect(#sampledAt).toBe(2)
				world.stepCamo(1) -- 다음 틱: 아직 안 본 두 대
				expect(#sampledAt).toBe(4)
				local seen = {}
				for _, z in sampledAt do
					for index, car in cars do
						if math.abs(z - car.PrimaryPart.Position.Z) < 5 then
							seen[index] = true
						end
					end
				end
				expect(seen[1] and seen[2] and seen[3] and seen[4]).toBe(true) -- 네 대가 한 번씩
			end
		)
	end)

	t.describe("복제 억제: 비슷한 색은 Attribute 를 다시 쓰지 않는다", function()
		t.test(
			"양자화한 색이 ChangeEpsilon 미만으로 바뀌면 쓰지 않고, 재질이 바뀌면 쓴다",
			function()
				local world = newWorld()
				local player, car = setup(world, { Material = "Sand", Color = Color3.fromRGB(190, 170, 120) })
				install(world, player, car)
				expect(world.modCounters().CamoWrites).toBe(1)
				world.setCamoSurface({ Material = "Sand", Color = Color3.fromRGB(191, 169, 121) })
				world.stepModTime(Camo.ForceInterval + Camo.TickInterval)
				expect(world.modCounters().CamoSamples).toBe(2)
				expect(world.modCounters().CamoWrites).toBe(1) -- 같은 색
				world.setCamoSurface({ Material = "Rock", Color = Color3.fromRGB(191, 169, 121) })
				world.stepModTime(Camo.ForceInterval + Camo.TickInterval)
				expect(world.modCounters().CamoWrites).toBe(2)
				local _, material = world.camoOf(car)
				expect(material).toBe("Rock")
			end
		)

		t.test("색이 크게 바뀌면 BlendRatio 만큼 섞어 점점 다가간다", function()
			local world = newWorld()
			local player, car = setup(world, { Material = "Grass", Color = Color3.fromRGB(0, 0, 0) })
			install(world, player, car)
			world.setCamoSurface({ Material = "Grass", Color = Color3.fromRGB(240, 240, 240) })
			world.stepModTime(Camo.ForceInterval + Camo.TickInterval)
			local color = world.camoOf(car)
			local r = rgb(color)
			local step = Camo.ColorStep
			expect(r).toBe(math.floor(240 * Camo.BlendRatio / step + 0.5) * step)
		end)
	end)

	t.describe("시각 효과만: 파트와 다른 게임 Attribute 는 그대로", function()
		t.test(
			"설치·샘플링·재샘플링이 지나도 파트 색·재질·충돌·앵커·투명도와 게임 Attribute 가 같다",
			function()
				local world = newWorld()
				local player, car = setup(world, { Material = "Grass", Color = Color3.fromRGB(10, 200, 10) })
				local partsBefore = partsFingerprint(car)
				local attrsBefore = {}
				for _, name in
					{ "VehicleMaxHealth", "VehicleHealth", "VehicleSpeedScale", "DetectionScale", "MountedWeapon" }
				do
					attrsBefore[name] = car:GetAttribute(Names.Attr[name])
				end
				install(world, player, car)
				world.setCamoSurface({ Material = "Rock", Color = Color3.fromRGB(100, 100, 100) })
				world.stepModTime(Camo.ForceInterval + Camo.TickInterval)
				expect(world.camoOf(car)).never.toBeNil()
				expect(partsFingerprint(car)).toBe(partsBefore)
				for name, value in attrsBefore do
					expect(car:GetAttribute(Names.Attr[name])).toBe(value)
				end
				expect(world.modsOf(car)).toEqual({ CAMO })
			end
		)

		t.test(
			"차량 아래 지면 Raycast 는 차량·캐릭터를 제외한다(자기 차체를 지면으로 읽지 않는다)",
			function()
				local world = newWorld()
				local player, car = setup(world)
				local seen = {}
				world.setRaycastHandler(function(origin, direction, params)
					if direction.Y < 0 and direction.Magnitude <= Camo.RayLength + 1e-6 then
						table.insert(seen, { origin = origin, filter = params.FilterDescendantsInstances })
					end
					return nil
				end)
				install(world, player, car)
				expect(#seen).toBe(1)
				local excluded = {}
				for _, instance in seen[1].filter do
					excluded[instance] = true
				end
				expect(excluded[car]).toBe(true)
				expect(excluded[player.Character]).toBe(true)
				expect(seen[1].origin.Y).toBeNear(car.PrimaryPart.Position.Y + Camo.RayStartHeight, 1e-6)
			end
		)
	end)

	t.describe("위장막 없는 차량은 샘플링하지 않는다(비용 0)", function()
		t.test("개조가 없거나 다른 개조만 있으면 Raycast 가 없다", function()
			local world = newWorld()
			local player, car = setup(world, { Material = "Grass" })
			world.unlockMod(player, "Mod_Speed")
			expect({ world.Mod.install(player, car, "Mod_Speed") }).toEqual({ true, "Ok" })
			world.stepModTime(Camo.ForceInterval * 2)
			expect(world.modCounters().CamoSamples).toBe(0)
			expect(world.modCounters().CamoVehicles).toBe(0)
		end)
	end)
end
