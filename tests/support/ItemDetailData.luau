--!nonstrict
-- 상세 정보(Logic/ItemDetail) 시험용 환경 만들기(D-396). 진짜 게임이 쓰는 집계(Config/init + Equipment.extendConfig + VehicleDynamics.apply, EquipmentData, UnlockCatalog,
-- src/shared/ItemDetailSource)와 같은 순서·같은 입력으로 Roblox 없이 만든다. Config 는 섹션마다 깊은 복사본이라 시험이 마음대로 바꿔도 다른 스펙에 영향이 없다.
--   local ItemDetailData = require("../../support/ItemDetailData")
--   local data = ItemDetailData.new(t)           -- { Env, Config, Catalog, Registry, Roster, Rules, Logic, Detail(kind, id), Ids() }
--   ItemDetailData.new(t, { ItemDetail = 변이본 })   -- 변이 시험: 같은 데이터에 다른 Logic/ItemDetail 을 쓴다
-- 환경이 어긋나지 않게 tests/unit/shop/itemdetail_source.spec 이 src/shared/ItemDetailSource.luau 의 이름과 이 파일의 이름이 같은지 검사한다.

local ItemDetailData = {}

function ItemDetailData.new(t, options)
	local TableUtil = t.load("shared/Util/TableUtil")
	local Equipment = t.load("shared/Logic/Equipment")
	-- options.ItemDetail = 변이시킨 Logic/ItemDetail 사본(변이 시험용). 없으면 진짜 모듈.
	local ItemDetail = if options ~= nil and options.ItemDetail ~= nil
		then options.ItemDetail
		else t.load("shared/Logic/ItemDetail")

	-- 1) 집계 Config: 섹션 파일 전부 + 장비 확장 + 차량 동역학(Config/init.luau 와 같은 순서)
	local config = {}
	for _, path in t.listFiles("src/shared/Config", ".luau") do
		local name = string.match(path, "src/shared/Config/([%w_]+)%.luau$")
		if name ~= nil and name ~= "init" then
			config[name] = TableUtil.deepCopy(t.load("shared/Config/" .. name))
		end
	end
	-- options.Roster = 명부 대체(D-383 시험: 실제 최고 속도 칸을 채운 명부). 없으면 진짜 명부.
	local roster = if options ~= nil and options.Roster ~= nil
		then options.Roster
		else t.load("shared/Data/EquipmentRoster")
	local vehiclesData = t.load("shared/Data/Vehicles")
	Equipment.extendConfig(config, roster, vehiclesData)
	t.load("shared/Logic/VehicleDynamics").apply(config, roster)

	-- 2) 장비 레지스트리(EquipmentData.luau 와 같은 입력)
	local specs = table.clone(t.load("shared/Assets/Vehicles"))
	for id, spec in t.load("shared/Config/MilitaryVehiclePlaceholders") do
		specs[id] = spec
	end
	specs.Wpn_Rifle_T1 = t.load("shared/Assets/Combat").Wpn_Rifle_T1
	local yaws = table.clone(t.load("shared/Data/EquipmentAutoYaw"))
	for id, grip in t.load("shared/Data/EquipmentGrips") do
		if grip.Yaw ~= nil then
			yaws[id] = grip.Yaw
		end
	end
	local registry = Equipment.registries(
		roster,
		vehiclesData,
		t.load("shared/Data/Weapons"),
		t.load("shared/Data/VehicleWeapons"),
		t.load("shared/Config/EquipmentHulls"),
		t.load("shared/Config/EquipmentDimensions"),
		specs,
		t.load("shared/Data/EquipmentModels"),
		yaws,
		t.load("shared/Config/EquipmentCorrections"),
		t.load("shared/Config/Vehicle").Windows.Placeholder
	)

	-- 3) 상품 카탈로그(UnlockCatalog.luau 와 같은 순서)
	local sections = {
		Monsters = TableUtil.deepCopy(t.load("shared/Data/Unlocks/Monsters")),
		Military = TableUtil.deepCopy(t.load("shared/Data/Unlocks/Military")),
		Civilian = TableUtil.deepCopy(t.load("shared/Data/Unlocks/Civilian")),
		Equipment = registry.Items,
	}
	local military = table.clone(sections.Military)
	for id in registry.Legacy do
		local item = table.clone(military[id])
		item.EquipmentLegacy = true
		military[id] = item
	end
	sections.Military = military
	local catalog, reason = t.load("shared/Logic/Catalog")
		.build(sections, t.load("shared/Data/Factions"), config.Shop.Prices)
	assert(catalog ~= nil, tostring(reason))

	-- 4) env(ItemDetailSource.envOf 와 같은 이름)
	local rules = {
		VehicleRules = t.load("shared/Logic/VehicleRules"),
		VehicleDrive = t.load("shared/Logic/VehicleDrive"),
		ShipDrive = t.load("shared/Logic/ShipDrive"),
		AircraftDrive = t.load("shared/Logic/AircraftDrive"),
		VehicleWeapon = t.load("shared/Logic/VehicleWeapon"),
		WeaponRules = t.load("shared/Logic/WeaponRules"),
		Ballistics = t.load("shared/Logic/Ballistics"),
		MonsterStats = t.load("shared/Logic/MonsterStats"),
		Habitat = t.load("shared/Logic/Habitat"),
		Flight = t.load("shared/Logic/Flight"),
		Wading = t.load("shared/Logic/Wading"),
		Flare = t.load("shared/Logic/Flare"),
		ModRules = t.load("shared/Logic/ModRules"),
		GunReticle = t.load("shared/Logic/GunReticle"),
		Speed = t.load("shared/Logic/Speed"),
	}
	local env = ItemDetail.newEnv({
		Config = config,
		Data = {
			Catalog = catalog,
			Vehicles = registry.Vehicles,
			Weapons = registry.Rifles,
			Habitats = t.load("shared/Data/Habitats"),
			Mods = t.load("shared/Data/Mods"),
			KaijuDesign = t.load("shared/Data/KaijuDesign"),
		},
		Rules = rules,
	})

	local data = {
		Env = env,
		Config = config,
		Catalog = catalog,
		Registry = registry,
		Roster = roster,
		Rules = rules,
		Logic = ItemDetail,
	}

	-- 항목 하나의 상세(없으면 nil)
	function data.Detail(kind, id)
		return ItemDetail.build(env, kind, id)
	end

	-- 상점·소환·해금·괴수 선택 화면에 나오는 모든 항목 [{ Kind, Id, From }] — 하드코딩 목록이 아니라 실제 목록에서 모은다:
	--   카탈로그(상점 상품: 군·민간·괴수) + 차량 레지스트리(소환 창·차고 줄) + 개조 레지스트리(차고 개조 탭)
	function data.Ids()
		local out, seen = {}, {}
		local function push(kind, id, from)
			if seen[id] == nil then
				seen[id] = true
				table.insert(out, { Kind = kind, Id = id, From = from })
			end
		end
		for _, id in catalog.Order do
			push(catalog.Items[id].Kind, id, "Catalog")
		end
		for _, id in registry.Vehicles.List do
			push(registry.Vehicles.Info[id].Class == "Air" and "Aircraft" or "Vehicle", id, "Vehicles")
		end
		for _, id in t.load("shared/Data/Mods").List do
			push("Mod", id, "Mods")
		end
		return out
	end

	return data
end

return ItemDetailData
