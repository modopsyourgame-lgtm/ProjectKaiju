--!nonstrict
-- 10b단계 위장막 칠하기(Controllers/CamoController) 시뮬레이션 스펙. 계약: docs/stages/stage-10b.md §3.9·§9, 결정 D-275.
-- 사양: "위장막(길리슈트처럼 주변과 동화되어 보이게 하는 시각 효과만 있다. 차량 아래 지형·바닥 재질을 주기적으로 샘플링해 위장막 색과 재질을 맞춘다. 다른 게임 효과는 없다.)"
-- 확인하는 것: Attr CamoColor·CamoMaterial(+ VehicleMods 의 Mod_Camo)이 다 있을 때만 차체 파트를 로컬로 칠함(재질은 바로, 색은 TweenSeconds 동안 보간)·속성이 지워지거나 개조가 없으면 원래 색·재질로 복원·
--   새 색이 오면 지금 색에서 다시 보간·같은 값은 다시 칠하지 않음·좌석·거치대(AssetId 가 있는 하위 Model)는 칠하지 않음·다른 차량은 영향 없음·스트리밍으로 나타난 차량도 처리·차량이 사라지면 복원과 연결 정리·
--   Heartbeat 는 색이 옮겨 가는 동안만·서버로 아무것도 보내지 않음(요청 0)·잘못된 속성 형식 무시.
-- 확인하지 못하는 것: 서버가 파트 색을 다시 쓰는 시각(체력 표시 등)과의 충돌·실제 재질의 모양 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3, Color3 = MapWorld.Vector3, MapWorld.Color3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Mod = t.load("shared/Config/Mod")

	local CAR = "Civ_Vehicle_1"
	local TWEEN = Mod.Camo.TweenSeconds
	local CAMO = Names.Item.Mod_Camo
	local ORIGINAL = { 200, 50, 50 }
	local TARGET = { 10, 120, 10 }

	local function buildWorld()
		local world = ClientWorld.new({ controllers = { "CamoController" }, mod = true })
		world.player.UserId = 7
		world.boot()
		return world
	end

	local function addCar(world, o)
		o = o or {}
		return world.addModVehicleModel(CAR, {
			position = o.position or Vector3.new(0, 3, 0),
			owner = 7,
			mods = o.mods,
			camoColor = o.camoColor,
			camoMaterial = o.camoMaterial,
			tagged = o.tagged,
		})
	end

	-- 칠할 수 있는 파트(Body·Wheel)에 원래 색·재질을 주고, 거치대 모델(AssetId 속성)을 하나 붙인다
	local function givePaintableParts(world, car)
		local body = car:FindFirstChild("Body")
		body.Color = Color3.fromRGB(ORIGINAL[1], ORIGINAL[2], ORIGINAL[3])
		body.Material = "Material.Metal"
		local wheel = world.newInstance("Part")
		wheel.Name = "Wheel"
		wheel.Color = Color3.fromRGB(30, 30, 30)
		wheel.Material = "Material.Rubber"
		wheel.Parent = car
		local mount = world.newInstance("Model")
		mount.Name = "Mod_MountVisual"
		mount:SetAttribute("AssetId", "Mod_MountVisual")
		local mountBody = world.newInstance("Part")
		mountBody.Name = "Body"
		mountBody.Color = Color3.fromRGB(99, 99, 99)
		mountBody.Material = "Material.Plastic"
		mountBody.Parent = mount
		mount.Parent = car
		world.flush()
		return body, wheel, mountBody
	end

	local function rgbOf(part)
		return { part.Color.R * 255, part.Color.G * 255, part.Color.B * 255 }
	end

	local function expectColor(part, rgb)
		local actual = rgbOf(part)
		expect(actual[1]).toBeNear(rgb[1], 1e-6)
		expect(actual[2]).toBeNear(rgb[2], 1e-6)
		expect(actual[3]).toBeNear(rgb[3], 1e-6)
	end

	local function paintOn(world, car, rgb, material)
		world.setVehicleMods(car, { CAMO })
		world.setCamo(car, Color3.fromRGB(rgb[1], rgb[2], rgb[3]), material or "Grass")
	end

	local function stateOf(world)
		return world.controllers.CamoController.getState()
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
		expect(world.logCount("Warn", "")).toBe(0)
	end

	t.describe("칠하기", function()
		t.test(
			"속성이 없으면 아무것도 칠하지 않는다(색·재질 그대로, Heartbeat 없음)",
			function()
				local world = buildWorld()
				local car = addCar(world)
				local body = givePaintableParts(world, car)
				world.step(TWEEN * 2)
				expectColor(body, ORIGINAL)
				expect(body.Material).toBe("Material.Metal")
				expect(world.heartbeatCount()).toBe(0)
				expect(stateOf(world).Vehicles).toBe(1)
				expect(stateOf(world).Painted).toBe(0)
				noProblems(world)
			end
		)

		t.test(
			"Mod_Camo + 색 + 재질이 다 오면 재질은 바로, 색은 TweenSeconds 동안 보간해서 칠한다",
			function()
				local world = buildWorld()
				local car = addCar(world)
				local body, wheel = givePaintableParts(world, car)
				paintOn(world, car, TARGET, "Grass")
				expect(body.Material).toBe("Material.Grass")
				expect(wheel.Material).toBe("Material.Grass")
				expect(world.heartbeatCount()).toBe(1) -- 색이 옮겨 가는 동안만
				world.step(TWEEN / 2)
				local half = rgbOf(body)
				expect(half[1] < ORIGINAL[1] and half[1] > TARGET[1]).toBe(true)
				expect(half[2] > ORIGINAL[2] and half[2] < TARGET[2]).toBe(true)
				world.step(TWEEN)
				expectColor(body, TARGET)
				expectColor(wheel, TARGET)
				expect(world.heartbeatCount()).toBe(0)
				expect(stateOf(world).Painted).toBe(1)
				noProblems(world)
			end
		)

		t.test(
			"색 속성만 있고 개조 목록에 Mod_Camo 가 없거나, 재질이 없으면 칠하지 않는다",
			function()
				local world = buildWorld()
				local car = addCar(world)
				local body = givePaintableParts(world, car)
				world.setCamo(car, Color3.fromRGB(TARGET[1], TARGET[2], TARGET[3]), "Grass") -- 개조 목록 없음
				world.step(TWEEN * 2)
				expectColor(body, ORIGINAL)
				world.setVehicleMods(car, { Names.Item.Mod_Health }) -- 다른 개조만
				world.step(TWEEN * 2)
				expectColor(body, ORIGINAL)
				world.setVehicleMods(car, { CAMO, Names.Item.Mod_Health })
				world.setCamo(car, Color3.fromRGB(TARGET[1], TARGET[2], TARGET[3]), nil) -- 재질 없음
				world.step(TWEEN * 2)
				expectColor(body, ORIGINAL)
				expect(body.Material).toBe("Material.Metal")
			end
		)

		t.test("잘못된 속성 형식(색이 문자열·재질이 숫자)은 무시한다", function()
			local world = buildWorld()
			local car = addCar(world)
			local body = givePaintableParts(world, car)
			world.setVehicleMods(car, { CAMO })
			car:SetAttribute(Names.Attr.CamoColor, "초록")
			car:SetAttribute(Names.Attr.CamoMaterial, "Grass")
			world.flush()
			world.step(TWEEN * 2)
			expectColor(body, ORIGINAL)
			car:SetAttribute(Names.Attr.CamoColor, Color3.fromRGB(1, 2, 3))
			car:SetAttribute(Names.Attr.CamoMaterial, 5)
			world.flush()
			world.step(TWEEN * 2)
			expectColor(body, ORIGINAL)
			noProblems(world)
		end)

		t.test("좌석과 거치대(AssetId 가 있는 하위 Model)는 칠하지 않는다", function()
			local world = buildWorld()
			local car = addCar(world)
			local _, _, mountBody = givePaintableParts(world, car)
			paintOn(world, car, TARGET, "Grass")
			world.step(TWEEN * 2)
			expectColor(mountBody, { 99, 99, 99 })
			expect(mountBody.Material).toBe("Material.Plastic")
			expect(car:FindFirstChild("SeatDriver").Color).toBeNil()
			expect(car:FindFirstChild("SeatDriver").Material).toBeNil()
		end)

		t.test("다른 차량은 영향이 없다(차량마다 따로)", function()
			local world = buildWorld()
			local first = addCar(world)
			local second = addCar(world, { position = Vector3.new(30, 3, 0) })
			local firstBody = givePaintableParts(world, first)
			local secondBody = givePaintableParts(world, second)
			paintOn(world, first, TARGET, "Grass")
			world.step(TWEEN * 2)
			expectColor(firstBody, TARGET)
			expectColor(secondBody, ORIGINAL)
			expect(secondBody.Material).toBe("Material.Metal")
			expect(stateOf(world).Vehicles).toBe(2)
			expect(stateOf(world).Painted).toBe(1)
		end)

		t.test("서버로 아무것도 보내지 않는다(요청 0)", function()
			local world = buildWorld()
			local car = addCar(world)
			givePaintableParts(world, car)
			paintOn(world, car, TARGET, "Sand")
			world.step(TWEEN * 2)
			expect(#world.requests).toBe(0)
		end)
	end)

	t.describe("바뀜·복원", function()
		t.test(
			"새 색이 오면 지금 보이는 색에서 새 색으로 다시 보간한다. 같은 값은 다시 칠하지 않는다",
			function()
				local world = buildWorld()
				local car = addCar(world)
				local body = givePaintableParts(world, car)
				paintOn(world, car, TARGET, "Grass")
				world.step(TWEEN * 2)
				expect(world.heartbeatCount()).toBe(0)
				world.setCamo(car, Color3.fromRGB(TARGET[1], TARGET[2], TARGET[3]), "Grass") -- 같은 값
				expect(world.heartbeatCount()).toBe(0)
				local second = { 190, 170, 120 }
				world.setCamo(car, Color3.fromRGB(second[1], second[2], second[3]), "Sand")
				expect(body.Material).toBe("Material.Sand")
				expect(world.heartbeatCount()).toBe(1)
				world.step(TWEEN / 2)
				local half = rgbOf(body)
				expect(half[1] > TARGET[1] and half[1] < second[1]).toBe(true)
				world.step(TWEEN)
				expectColor(body, second)
			end
		)

		t.test(
			"속성이 지워지면 원래 색·재질로 복원한다(칠한 파트 전부, 거치대는 그대로)",
			function()
				local world = buildWorld()
				local car = addCar(world)
				local body, wheel = givePaintableParts(world, car)
				paintOn(world, car, TARGET, "Grass")
				world.step(TWEEN * 2)
				world.setCamo(car, nil, nil)
				expectColor(body, ORIGINAL)
				expect(body.Material).toBe("Material.Metal")
				expectColor(wheel, { 30, 30, 30 })
				expect(wheel.Material).toBe("Material.Rubber")
				expect(world.heartbeatCount()).toBe(0)
				expect(stateOf(world).Painted).toBe(0)
				-- 다시 칠한 뒤 개조 목록이 사라져도 복원한다
				paintOn(world, car, TARGET, "Grass")
				world.step(TWEEN * 2)
				world.setVehicleMods(car, nil)
				expectColor(body, ORIGINAL)
			end
		)

		t.test("보간 도중에 복원해도 Heartbeat 연결이 끊긴다", function()
			local world = buildWorld()
			local car = addCar(world)
			local body = givePaintableParts(world, car)
			paintOn(world, car, TARGET, "Grass")
			world.step(TWEEN / 4)
			expect(world.heartbeatCount()).toBe(1)
			world.setCamo(car, nil, nil)
			expect(world.heartbeatCount()).toBe(0)
			expectColor(body, ORIGINAL)
		end)
	end)

	t.describe("수명: 스트리밍·차량 사라짐", function()
		t.test("속성이 이미 있는 채로 나타난 차량(스트리밍)도 칠한다", function()
			local world = buildWorld()
			local car = addCar(world, {
				mods = { CAMO },
				camoColor = Color3.fromRGB(TARGET[1], TARGET[2], TARGET[3]),
				camoMaterial = "Grass",
				tagged = false,
			})
			local body = givePaintableParts(world, car)
			expect(stateOf(world).Vehicles).toBe(0)
			world.CollectionService:AddTag(car, Names.Tag.Vehicle) -- 늦게 태그가 붙는다(스트리밍으로 나타남)
			world.flush()
			expect(stateOf(world).Vehicles).toBe(1)
			world.step(TWEEN * 2)
			expectColor(body, TARGET)
			expect(body.Material).toBe("Material.Grass")
		end)

		t.test("차량이 사라지면(태그 제거) 복원하고 연결을 정리한다", function()
			local world = buildWorld()
			local car = addCar(world)
			local body = givePaintableParts(world, car)
			paintOn(world, car, TARGET, "Grass")
			world.step(TWEEN * 2)
			world.CollectionService:RemoveTag(car, Names.Tag.Vehicle)
			world.flush()
			expect(stateOf(world).Vehicles).toBe(0)
			expectColor(body, ORIGINAL)
			-- 정리된 뒤의 속성 변화는 아무 일도 하지 않는다
			world.setCamo(car, Color3.fromRGB(1, 2, 3), "Sand")
			expectColor(body, ORIGINAL)
			expect(world.heartbeatCount()).toBe(0)
		end)

		t.test("차량 Model 이 파괴돼도 오류 없이 정리된다", function()
			local world = buildWorld()
			local car = addCar(world)
			givePaintableParts(world, car)
			paintOn(world, car, TARGET, "Grass")
			world.step(TWEEN / 2)
			car:Destroy()
			world.flush()
			expect(stateOf(world).Vehicles).toBe(0)
			expect(world.heartbeatCount()).toBe(0)
			noProblems(world)
		end)

		t.test("플레이어가 나가면(Destroying) 모든 차량을 복원하고 연결을 끊는다", function()
			local world = buildWorld()
			local car = addCar(world)
			local body = givePaintableParts(world, car)
			paintOn(world, car, TARGET, "Grass")
			world.step(TWEEN / 2)
			world.player:Destroy()
			world.flush()
			expectColor(body, ORIGINAL)
			expect(world.heartbeatCount()).toBe(0)
		end)
	end)
end
