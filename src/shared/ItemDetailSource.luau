--!strict
-- [Roblox 전용 집계 · 서버/클라이언트 공용] 상세 정보 생성에 필요한 실제 데이터·Config·규칙 함수를 모아 Logic/ItemDetail 에 넘긴다(D-396).
-- EquipmentData·UnlockCatalog 와 같은 "집계" 모듈이다: 순수 모듈(Logic/ItemDetail)은 require 를 못 하므로 여기서 진짜 모듈을 require 해서 env 로 묶는다.
-- 모든 소환·해금·구매·괴수 선택 화면(Ui/ShopView · VehicleSummonView · FarmGarageView · MonsterSelectView)이 이 한 곳을 거쳐 같은 상세 정보를 만든다.
--
-- 사용:  local ItemDetailSource = require(Shared.ItemDetailSource)
--        local detail = ItemDetailSource.build(config, "Vehicle", "Eq_Tank_05")   -- config = 집계 Config(화면이 받은 Options.Config)
-- 모든 require 는 이 파일을 불러올 때 한 번에 한다(이미 상점·소환 화면이 읽는 모듈이라 추가 비용이 없고, 상세 정보를 만드는 순간에는 파일을 읽지 않는다).
-- 상품 목록(카탈로그)은 UnlockCatalog 를 다시 만들지 않고 같은 섹션 데이터(Data/Unlocks · 장비 항목)를 합쳐서 쓴다: 상세 정보는 항목의 종류·괴수 계열·서식지·단계만 읽는다.
-- env 는 Config 표마다 한 번만 만든다. 시험(tests/support/ItemDetailData)이 같은 이름의 env 를 Roblox 없이 만든다. 이름이 어긋나면 tests/unit/shop/itemdetail_source.spec 이 잡는다.

local Shared = script.Parent
local Logic = Shared:WaitForChild("Logic")
local Data = Shared:WaitForChild("Data")
local Unlocks = Data:WaitForChild("Unlocks")

local ItemDetail = require(Logic:WaitForChild("ItemDetail"))
local equipment = require(Shared:WaitForChild("EquipmentData"))
local Habitats = require(Data:WaitForChild("Habitats"))
local Mods = require(Data:WaitForChild("Mods"))
local KaijuDesign = require(Data:WaitForChild("KaijuDesign"))
local Monsters = require(Unlocks:WaitForChild("Monsters"))
local Military = require(Unlocks:WaitForChild("Military"))
local Civilian = require(Unlocks:WaitForChild("Civilian"))

local Rules = {
	VehicleRules = require(Logic:WaitForChild("VehicleRules")),
	VehicleDrive = require(Logic:WaitForChild("VehicleDrive")),
	ShipDrive = require(Logic:WaitForChild("ShipDrive")),
	AircraftDrive = require(Logic:WaitForChild("AircraftDrive")),
	VehicleWeapon = require(Logic:WaitForChild("VehicleWeapon")),
	WeaponRules = require(Logic:WaitForChild("WeaponRules")),
	Ballistics = require(Logic:WaitForChild("Ballistics")),
	MonsterStats = require(Logic:WaitForChild("MonsterStats")),
	Habitat = require(Logic:WaitForChild("Habitat")),
	Flight = require(Logic:WaitForChild("Flight")),
	Wading = require(Logic:WaitForChild("Wading")),
	Flare = require(Logic:WaitForChild("Flare")),
	ModRules = require(Logic:WaitForChild("ModRules")),
	GunReticle = require(Logic:WaitForChild("GunReticle")),
	Speed = require(Logic:WaitForChild("Speed")),
}

local ItemDetailSource = {}

local envByConfig: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any

-- 상품 목록: 군·민간·괴수 섹션과 장비 항목을 한 표로 합친다(ID 는 섹션끼리 겹치지 않는다 — Logic/Catalog.build 가 검사한다)
local function mergedItems(): { [string]: any }
	local items: { [string]: any } = {}
	for _, section in { Monsters, Military, Civilian, equipment.Items } do
		for id, item in section :: any do
			items[id] = item
		end
	end
	return items
end

-- config 로 env 를 만든다(같은 config 는 캐시). 이 표의 이름은 Logic/ItemDetail 머리말의 env 와 같다.
function ItemDetailSource.envOf(config: any): any
	local cached = envByConfig[config]
	if cached ~= nil then
		return cached
	end
	local env = ItemDetail.newEnv({
		Config = config,
		Data = {
			Catalog = { Items = mergedItems() },
			Vehicles = equipment.Vehicles,
			Weapons = equipment.Rifles,
			Habitats = Habitats,
			Mods = Mods,
			KaijuDesign = KaijuDesign,
		},
		Rules = Rules,
	})
	envByConfig[config] = env
	return env
end

-- 상세 정보(Logic/ItemDetail.Detail). kind 는 카탈로그 Kind 이고 nil 이면 데이터로 정한다. 알 수 없는 항목이면 nil.
function ItemDetailSource.build(config: any, kind: string?, id: string): any?
	return ItemDetail.build(ItemDetailSource.envOf(config), kind, id)
end

return ItemDetailSource
