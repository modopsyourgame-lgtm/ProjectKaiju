--!nonstrict
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

return function(t)
	local rules = t.load("shared/Logic/Equipment")
	local roster = t.load("shared/Data/EquipmentRoster")
	local vehicles = t.load("shared/Data/Vehicles")
	local weapons = t.load("shared/Data/VehicleWeapons")
	local rifles = t.load("shared/Data/Weapons")
	local vehicleRules = t.load("shared/Logic/VehicleRules")
	local util = t.load("shared/Util/TableUtil")
	local registry = rules.registries(roster, vehicles, rifles, weapons)
	local config = {}
	for _, name in { "Equipment", "Shop", "Strings", "Weapons", "Vehicle", "Aircraft", "Ship", "VehicleWeapons" } do
		config[name] = util.deepCopy(t.load("shared/Config/" .. name))
	end
	rules.extendConfig(config, roster, vehicles)
	local expect = t.expect
	local first = config.Equipment.Price
	local performance = t.load("shared/Logic/PerfBudget")

	t.test(
		"대체 외형을 공유하는 차량에도 해당 차량의 제원과 보정 방향을 적용한다",
		function()
			local models = t.load("shared/Data/EquipmentModels")
			local count = 0
			for _, group in fs.readDir("assets/equipment") do
				for _, filename in fs.readDir("assets/equipment/" .. group) do
					local id = filename:match("^(Eq_[%w_]+)%.rbxm$")
					if id then
						expect(models[id]).toBe(true)
						count += 1
					end
				end
			end
			local registered = 0
			for _ in models do
				registered += 1
			end
			expect(registered).toBe(count)

			local dimensions = util.deepCopy(t.load("shared/Config/EquipmentDimensions"))
			local specs = util.deepCopy(t.load("shared/Assets/Vehicles"))
			for id, spec in t.load("shared/Config/MilitaryVehiclePlaceholders") do
				specs[id] = spec
			end
			specs.Wpn_Rifle_T1 = t.load("shared/Assets/Combat").Wpn_Rifle_T1
			local hulls = t.load("shared/Config/EquipmentHulls")
			local available = table.clone(models)
			local gray = "Eq_Tank_01" -- 설치 전/모델 누락 상황을 재현한다.
			available[gray] = nil
			local base = rules.registries(roster, vehicles, rifles, weapons, hulls, dimensions, specs, available)
			local direct, fallback = "Eq_Tank_04", "Eq_Tank_02"
			expect(base.Appearances[direct]).toBe(direct)
			expect(base.Appearances[fallback]).toBe(direct)
			expect(base.Appearances[gray]).toBeNil()
			local corrections = {}
			corrections[direct] = { Scale = 1.1, Yaw = 90 }
			corrections[fallback] = { Scale = 1.2 }
			corrections[gray] = { Scale = 1.2 }
			local updated = rules.registries(
				roster,
				vehicles,
				rifles,
				weapons,
				hulls,
				dimensions,
				specs,
				available,
				nil,
				corrections
			)
			-- D-388: 제원이 있으면 한 배율(제원 ÷ 방향을 맞춘 모델 크기의 기하평균)로만 맞춘다. 수동 Scale 은 중복 적용하지 않고 방향(Yaw)은 반영한다.
			local rotated = rules.orientedSize(hulls.Shapes[direct].Size, 90)
			for _, id in { direct, fallback } do -- 공유 외형이라 방향(Yaw 90)은 둘 다 같고, 배율은 각 차량의 제원으로 정한다
				local factor = rules.fitFactor(rotated, rules.vehicleSize(dimensions, id, false, "Tank"))
				for axis = 1, 3 do
					expect(updated.Geometry[id].Size[axis]).toBeNear(rotated[axis] * factor)
				end
			end
			expect(math.abs(updated.Geometry[direct].Size[3] - base.Geometry[direct].Size[3]) > 0.01).toBe(true)
			expect(updated.Geometry[gray].Size[3]).toBe(base.Geometry[gray].Size[3])
		end
	)

	t.test("기본 군 장비 외형과 로터 부품은 설치된 외형에서 확인할 수 있다", function()
		local models = t.load("shared/Data/EquipmentModels")
		local equipment = t.load("shared/Config/Equipment")
		for base, id in equipment.BaseAppearances do
			local group = equipment.LegacyGroups[base]
			expect(models[id]).toBe(true)
			expect(fs.isFile("assets/equipment/" .. group .. "/" .. id .. ".rbxm")).toBe(true)
		end
		for id, rotors in t.load("shared/Config/Helicopter").Rotors.Models do
			local asset = roblox.deserializeModel(fs.readFile("assets/equipment/Helicopter/" .. id .. ".rbxm"))[1]
			local parts = {}
			for _, part in asset:GetDescendants() do
				if part:IsA("BasePart") then
					parts[part:GetAttribute("EquipmentPartId")] = true
				end
			end
			for _, rotor in rotors do
				for _, partId in rotor.Parts do
					expect(parts[partId]).toBe(true)
				end
			end
		end
	end)

	t.test("Meshy 헬기 세 종은 업로드된 차체·로터에 같은 텍스처를 유지한다", function()
		for id, count in { Eq_Helicopter_03 = 2, Eq_Helicopter_11 = 3, Eq_Helicopter_15 = 3 } do
			local model = roblox.deserializeModel(fs.readFile("assets/equipment/Helicopter/" .. id .. ".rbxm"))[1]
			local meshes = {}
			local texture
			for _, part in model:GetDescendants() do
				if part:IsA("MeshPart") then
					local uri = part.MeshContent.Uri
					expect(uri:match("^rbxassetid://%d+$") ~= nil).toBe(true)
					expect(meshes[uri]).toBeNil()
					meshes[uri] = true
					texture = texture or part.TextureContent.Uri
					expect(part.TextureContent.Uri).toBe(texture)
				end
			end
			local distinct = 0
			for _ in meshes do
				distinct += 1
			end
			expect(distinct).toBe(count)
			expect(texture:match("^rbxassetid://%d+$") ~= nil).toBe(true)
		end
		local coaxial = t.load("shared/Config/Helicopter").Rotors.Models.Eq_Helicopter_15
		expect(coaxial[1].Axis).toBe("Y")
		expect(coaxial[2].Axis).toBe("Y")
		expect(coaxial[2].Reverse).toBe(true)
	end)

	t.test("장갑차·자주포 측정 포신은 원본 외형에 존재한다", function()
		local rigConfig = t.load("shared/Config/EquipmentRig")
		local rigLogic = t.load("shared/Logic/EquipmentRig")
		for id, rig in rigConfig.Measured do
			local group = id:match("^Eq_(%w+)_")
			if group == "Apc" or group == "Artillery" then
				expect(rigLogic.validate(rig, rigConfig)).toBe(true)
				local model =
					roblox.deserializeModel(fs.readFile("assets/equipment/" .. group .. "/" .. id .. ".rbxm"))[1]
				local ids = {}
				for _, part in model:GetDescendants() do
					local partId = part:GetAttribute(rigConfig.PartAttribute)
					if part:IsA("BasePart") and partId then
						ids[partId] = true
					end
				end
				for _, mount in rig.Groups do
					expect(#mount.Barrel > 0).toBe(true)
					for _, parts in { mount.Barrel, mount.Turret } do
						for _, partId in parts do
							expect(ids[partId]).toBe(true)
						end
					end
				end
			end
		end
	end)

	t.test("편성 104종은 고유 ID이며 가격표의 모든 단계에 장비가 있다", function()
		expect(#roster).toBe(104)
		expect(#registry.Vehicles.List - #vehicles.List).toBe(89)
		expect(#registry.Rifles.List - #rifles.List).toBe(15)
		local seen = {}
		local tiers = {}
		for _, entry in roster do
			expect(seen[entry.Id]).toBeNil()
			seen[entry.Id] = true
			tiers[entry.Group] = tiers[entry.Group] or {}
			tiers[entry.Group][entry.Tier] = true
			expect(registry.Items[entry.Id].Faction).toBe("Military")
			expect(config.Shop.Prices[entry.Id]).toBe(first[entry.Group][entry.Tier])
		end
		for group, prices in first do
			expect(#prices >= 4 and #prices <= 6).toBe(true)
			for i, price in prices do
				expect(tiers[group][i]).toBe(true)
				if i > 1 then
					expect(price).toBeGreaterThan(prices[i - 1])
				end
			end
		end
	end)

	t.test("Meshy 대상은 이전에 외형이 없던 20개 단계의 대표 장비다", function()
		local targets = t.load("shared/Data/EquipmentMeshyTargets")
		local models = t.load("shared/Data/EquipmentModels")
		local count, totals = 0, {}
		for _, entry in roster do
			local tier = entry.Group .. ":" .. entry.Tier
			totals[tier] = (totals[tier] or 0) + 1
		end
		for _, entry in roster do
			if targets[entry.Id] then
				count += 1
				expect(totals[entry.Group .. ":" .. entry.Tier]).toBe(1)
			elseif
				not rules.appearance(roster, entry, function(candidate)
					return models[candidate.Id] == true
				end)
			then
				error("Meshy 대상 밖의 회색 장비 " .. entry.Id)
			end
		end
		expect(count).toBe(20)
		expect(targets.Eq_Rifle_12).toBeNil()
		local shop = t.load("shared/Logic/Shop")
		for _, id in
			{
				"Eq_Tank_13",
				"Eq_Artillery_05",
				"Eq_Artillery_07",
				"Eq_Artillery_08",
				"Eq_Artillery_14",
				"Eq_Helicopter_01",
				"Eq_Helicopter_04",
				"Eq_Helicopter_14",
				"Eq_Launcher_04",
				"Eq_Ship_07",
				"Eq_Ship_12",
				"Eq_Fighter_10",
				"Eq_Fighter_12",
			}
		do
			expect(registry.Items[id]).toBeNil()
			expect(shop.isUnlocked({ Catalog = registry }, { Unlocked = { [id] = true } }, id)).toBe(false)
		end
		for id, name in { Eq_Radar_06 = "SCR-270", Eq_Ship_16 = "USS Iowa", Eq_Bomber_17 = "Il-28" } do
			expect(registry.ById[id].Name).toBe(name)
		end
	end)

	t.test("M4A1은 M16A1 외형을 사용하고 0.838m 길이로 장착된다", function()
		local models = t.load("shared/Data/EquipmentModels")
		local dimensions = t.load("shared/Config/EquipmentDimensions")
		local corrections = t.load("shared/Config/EquipmentCorrections")
		local specs = util.deepCopy(t.load("shared/Assets/Vehicles"))
		for id, spec in t.load("shared/Config/MilitaryVehiclePlaceholders") do
			specs[id] = spec
		end
		specs.Wpn_Rifle_T1 = t.load("shared/Assets/Combat").Wpn_Rifle_T1
		local geometry = rules.registries(
			roster,
			vehicles,
			rifles,
			weapons,
			t.load("shared/Config/EquipmentHulls"),
			dimensions,
			specs,
			models,
			nil,
			corrections
		)
		local source, target = "Eq_Rifle_09", "Eq_Rifle_12"
		local studsPerMeter = dimensions.ReferenceHeightStuds / dimensions.ReferenceHeightMeters
		expect(geometry.Appearances[target]).toBe(source)
		expect(geometry.Rifles.Info[target].AssetId).toBe(target)
		expect(geometry.Items[target].EquipmentTier).toBe(4)
		expect(geometry.Geometry[target].Size[3]).toBeNear(0.838 * studsPerMeter)
		expect(geometry.Geometry[source].Size[3]).toBeNear(
			dimensions.Length[source] * studsPerMeter * corrections[source].Scale
		)
	end)

	t.test(
		"검토에서 제외한 장비는 등록하지 않고 선택한 외형은 기존 ID에 연결한다",
		function()
			local reviews = serde.decode("json", fs.readFile("assets/equipment-analysis/review-decisions.json"))
			local picks = serde.decode("json", fs.readFile("assets/equipment-analysis/pick-decisions.json"))
			local assets = serde.decode("json", fs.readFile("assets/equipment-analysis/alternatives.json"))
			for id, review in reviews do
				local pick = picks[id]
				if pick and pick.Decision == "Pick" then
					expect(registry.Items[id]).never.toBeNil()
					expect(assets[id].AssetId).toBe(pick.Asset)
				elseif review.Decision ~= "Keep" then
					expect(registry.Items[id]).toBeNil()
					expect(registry.Vehicles.Info[id]).toBeNil()
					expect(registry.Rifles.Info[id]).toBeNil()
					expect(config.Shop.Prices[id]).toBeNil()
				end
			end
			for id, base in
				{ Eq_Radar_06 = "Mil_RadarTruck_T1", Eq_Ship_16 = "Mil_Battleship_T1", Eq_Bomber_17 = "Mil_Bomber_T1" }
			do
				expect(registry.Vehicles.Info[id].EquipmentBase).toBe(base)
				expect(registry.Items[id].DefaultUnlocked).toBe(false)
			end
		end
	)

	t.test(
		"첫 단계 가격 순서와 같은 가격대, 전투기 여섯 가격, 망원경 가격을 지킨다",
		function()
			local last = 0
			for _, group in
				{ "Rifle", "Apc", "Tank", "Artillery", "Helicopter", "Launcher", "Radar", "Ship", "Bomber", "Fighter" }
			do
				expect(first[group][1] >= last).toBe(true)
				last = first[group][1]
			end
			expect(first.Tank[1]).toBe(first.Artillery[1])
			expect(first.Launcher[1]).toBe(first.Radar[1])
			expect(first.Radar[1]).toBe(first.Ship[1])
			expect(first.Fighter).toEqual({ 2500, 4500, 6500, 8500, 11500, 15000 })
			expect(config.Shop.Prices.Mil_Binoculars_T1).toBe(first.Rifle[1])
		end
	)

	t.test("동급은 동일 설정을 쓰며 같은 종류의 상위 단계가 더 강하다", function()
		local seen = {}
		for _, entry in roster do
			local id = entry.Id
			local vehicle = registry.Vehicles.Info[id]
			local movement = vehicle
				and (config.Aircraft.Stats[id] or config.Ship.Stats[id] or config.Vehicle.Stats[id].Drive)
			local stat = if vehicle
				then {
					Health = config.Vehicle.Stats[id].MaxHealth,
					Speed = movement.MaxSpeed,
					-- D-400·D-401: 공중 표적 유도탄(전투기 슬롯 3·지상 발사차 슬롯 2)은 기종별 탑재 수량이라 같은 단계 안에서도 다를 수 있다. 기본 무장 슬롯만 동급 비교에 쓴다
					Weapons = if vehicle.Weapons ~= nil
						then (function()
							local kept = {}
							for _, slot in vehicle.Weapons do
								if
									not string.find(slot.WeaponId, "^VWpn_AirToAir_T1")
									and not string.find(slot.WeaponId, "^VWpn_SurfaceToAir_T1")
								then
									table.insert(kept, slot)
								end
							end
							return kept
						end)()
						else nil,
				}
				else { Damage = config.Weapons[id].Damage }
			local group = seen[entry.Group] or {}
			seen[entry.Group] = group
			if group[entry.Tier] then
				expect(stat).toEqual(group[entry.Tier])
			end
			local previous = group[entry.Tier - 1]
			if previous then
				if vehicle then
					expect(stat.Health).toBeGreaterThan(previous.Health)
					expect(stat.Speed).toBeGreaterThan(previous.Speed)
				else
					expect(stat.Damage).toBeGreaterThan(previous.Damage)
				end
			end
			group[entry.Tier] = stat
		end
	end)

	t.test(
		"항모 별칭은 한 척으로 교체하고 미사일·레이더 동작은 기본 장비에서 이어받는다",
		function()
			local v = registry.Vehicles
			local owned = {
				{ Key = "carrier", VehicleId = "Mil_Carrier_T1" },
				{ Key = "tank", VehicleId = "Eq_Tank_01" },
			}
			expect(vehicleRules.planResummon(v, owned, "Eq_Ship_15")).toEqual({ "carrier" })
			expect(v.Info.Eq_Ship_15.Deck).toEqual(vehicles.Info.Mil_Carrier_T1.Deck)
			expect(v.Info.Eq_Radar_06.Radar).toBe("Ground")
			expect(config.VehicleWeapons[v.Info.Eq_Launcher_01.Weapons[1].WeaponId].Targeting.TurnRate).toBeGreaterThan(
				0
			)
			expect(config.Weapons.Wpn_Rifle_T1).toEqual(
				rifles.Info.Wpn_Rifle_T1 and t.load("shared/Config/Weapons").Wpn_Rifle_T1
			)
		end
	)

	t.test("외형이 없으면 같은 단계에서만 찾는다", function()
		local target = registry.ById.Eq_Fighter_17
		expect(rules.appearance(roster, target, function(e)
			return e.Id == "Eq_Fighter_20"
		end).Id).toBe("Eq_Fighter_20")
		expect(rules.appearance(roster, target, function(e)
			return e.Id == "Eq_Fighter_16"
		end)).toBeNil()
	end)

	t.test(
		"복원 차량의 차체와 좌석을 조정하고 동급 외형 대체와 성능을 보존한다",
		function()
			local hulls = t.load("shared/Config/EquipmentHulls")
			local fitted = rules.registries(roster, vehicles, rifles, weapons, hulls)
			local tank = fitted.Vehicles.Info.Eq_Tank_05
			local resized = rules.resizeSpec(t.load("shared/Assets/Vehicles").Mil_Tank_T1, tank.Geometry)
			expect(resized.Size).toEqual(hulls.Shapes.Eq_Tank_05.Size)
			expect(resized.Parts[1].Offset).toEqual(hulls.Shapes.Eq_Tank_05.Seats.SeatDriver)
			expect(resized.Parts[3].Offset).toEqual(rules.hullPoint(tank.Geometry, { 0, 2, -8.5 }))
			expect(tank.Weapons).toEqual(registry.Vehicles.Info.Eq_Tank_05.Weapons)
			for _, id in { "Eq_Tank_04", "Eq_Tank_11", "Eq_Launcher_10" } do
				expect(hulls.Shapes[id]).never.toBeNil()
			end
			expect(fitted.Vehicles.Info.Eq_Fighter_18.Geometry).toEqual(hulls.Shapes.Eq_Fighter_17)
			expect(t.load("shared/Config/Vehicle").Windows.Military).toBe(false)
			local jet = fitted.Vehicles.Info.Eq_Fighter_17.Geometry
			expect(jet.Windows[1].Offset[2]).toBeNear(jet.Size[2] / 2)
		end
	)

	t.test(
		"길이 기준과 예외가 명시되고 장비별 차체·좌석·창문이 같은 배율을 따른다",
		function()
			local cfg = t.load("shared/Config/EquipmentDimensions")
			local hulls = t.load("shared/Config/EquipmentHulls")
			local entries = 0
			for _ in cfg.Length do
				entries += 1
			end
			expect(entries).toBe(#roster)
			for _, item in roster do
				expect(cfg.Length[item.Id] ~= nil).toBe(true)
			end
			expect(rules.lengthStuds(cfg, registry.ById.Eq_Fighter_17)).toBeNear(
				18.9 / cfg.ReferenceHeightMeters * cfg.ReferenceHeightStuds
			)
			expect(rules.lengthStuds(cfg, registry.ById.Eq_Ship_15)).toBeNear(
				332.8 / cfg.ReferenceHeightMeters * cfg.ReferenceHeightStuds * 0.4
			)
			expect(rules.lengthStuds(cfg, registry.ById.Eq_Bomber_16)).toBeNil()
			local before = hulls.Shapes.Eq_Fighter_17
			local fitted =
				rules.scaleHull(before, before.Size, 18.9 / cfg.ReferenceHeightMeters * cfg.ReferenceHeightStuds)
			local factor = fitted.Size[3] / before.Size[3]
			expect(fitted.Seats.SeatDriver[3]).toBeNear(before.Seats.SeatDriver[3] * factor)
			expect(fitted.Windows[1].Size[2]).toBeNear(before.Windows[1].Size[2] * factor)
			local corrected = rules.scaleHull(
				before,
				before.Size,
				18.9 / cfg.ReferenceHeightMeters * cfg.ReferenceHeightStuds,
				{ Scale = 1.05, Seats = { SeatDriver = { 1, 2, 3 } } }
			)
			expect(corrected.Size[3]).toBeNear(18.9 / cfg.ReferenceHeightMeters * cfg.ReferenceHeightStuds * 1.05)
			expect(corrected.Seats.SeatDriver).toEqual({ 1, 2, 3 })
		end
	)

	t.test("상세 외형은 진입·이탈 거리와 가까운 순서 및 파트 예산을 지킨다", function()
		local settings = { EnterDistance = 80, ExitDistance = 100, MaxLiveParts = 12 }
		local selected = rules.selectDetail({
			{ Key = "outside", Distance = 101, Parts = 1, Active = true },
			{ Key = "middleInactive", Distance = 90, Parts = 1, Active = false },
			{ Key = "middleActive", Distance = 90, Parts = 2, Active = true },
			{ Key = "far", Distance = 76, Parts = 4, Active = true },
			{ Key = "near", Distance = 30, Parts = 10, Active = false },
		}, settings)
		expect(selected).toEqual({ near = true, middleActive = true })
	end)

	t.test(
		"차량 파트 최악치는 가장 큰 종류부터 전체와 종류별 상한을 동시에 채운다",
		function()
			expect(performance.vehiclePartUpperBound(10, { Ground = 9, Air = 3, Ship = 2, Bomber = 1 }, {
				Ground = 3,
				Air = 5,
				Ship = 13,
				Bomber = 4,
			})).toBe(2 * 13 + 3 * 5 + 4 + 4 * 3)
		end
	)

	t.test("Rojo 외형은 비충돌 기하만 포함하며 종류별 파트 상한을 지킨다", function()
		local checked = 0
		for _, entry in roster do
			local path = `assets/equipment/{entry.Group}/{entry.Id}.rbxm`
			if not fs.isFile(path) then
				continue
			end
			local models = roblox.deserializeModel(fs.readFile(path))
			expect(#models).toBe(1)
			expect(models[1].Name).toBe(entry.Id)
			local count = #models[1]:GetChildren()
			local cap = config.Equipment.MaxParts[entry.Group] or config.Equipment.MaxParts.Vehicle
			expect(count <= cap).toBe(true)
			expect(models[1]:GetAttribute("EquipmentPartCount")).toBe(count)
			for _, part in models[1]:GetChildren() do
				expect(part:IsA("BasePart") and not part:IsA("Seat") and not part:IsA("VehicleSeat")).toBe(true)
				expect(part.Anchored or part.CanCollide or part.CanTouch or part.CanQuery or not part.Massless).toBe(
					false
				)
				if part:IsA("MeshPart") then
					expect(part.RenderFidelity).toBe(roblox.Enum.RenderFidelity.Automatic)
				end
				for _, child in part:GetChildren() do
					expect(child:IsA("SpecialMesh") and #child:GetChildren() == 0).toBe(true)
				end
			end
			checked += 1
		end
		expect(checked).toBeGreaterThan(0)
	end)
end
