--!strict
-- [Roblox 전용 집계 · 서버/클라이언트 공용] 상품 카탈로그. Data/Unlocks 의 섹션 파일(순수 데이터)을 모두 읽어
-- Logic/Catalog.build(순수 검증·색인)로 합친 뒤 통째로 얼린다. Assets/init, Config/init 과 같은 "섹션 파일 + 집계" 패턴.
--
-- 사용:  local Catalog = require(Shared.UnlockCatalog)   -- Catalog.Items[id], Catalog.Order, Catalog.ByFaction[faction]
-- 섹션 추가 = Data/Unlocks 에 파일 하나 추가(별도 등록 불필요). 검증에 실패하면(ID 중복·진영 오타·가격 누락 등) 이 모듈이 오류를 던지므로
-- 서버·클라이언트 부팅 로그에 크게 드러난다. 계약: docs/stages/stage-2a.md §3.1

local Shared = script.Parent
local Config = require(Shared:WaitForChild("Config"))
local Factions = require(Shared:WaitForChild("Data"):WaitForChild("Factions"))
local Catalog = require(Shared:WaitForChild("Logic"):WaitForChild("Catalog"))
local EquipmentData = require(Shared:WaitForChild("EquipmentData"))
local TableUtil = require(Shared:WaitForChild("Util"):WaitForChild("TableUtil"))

local unlocksFolder = Shared:WaitForChild("Data"):WaitForChild("Unlocks")

local sections: { [string]: { [string]: any } } = {}
for _, child in unlocksFolder:GetChildren() do
	if child:IsA("ModuleScript") then
		sections[child.Name] = require(child) :: any
	end
end

sections.Equipment = EquipmentData.Items
if sections.Military then
	local military = table.clone(sections.Military)
	for id in EquipmentData.Legacy do
		local item = table.clone(military[id])
		item.EquipmentLegacy = true
		military[id] = item
	end
	sections.Military = military
end

local built, reason = Catalog.build(sections, Factions, Config.Shop.Prices)
if built == nil then
	error("UnlockCatalog: 상품 카탈로그가 올바르지 않다: " .. tostring(reason), 0)
end

return TableUtil.deepFreeze(built)
