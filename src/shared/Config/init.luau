--!strict
-- [Config 집계 모듈 · Roblox 전용]
-- 같은 폴더의 모든 섹션(ModuleScript)을 읽어 { 섹션이름 = 테이블 } 로 합친 뒤 통째로 얼린다(런타임 변경 금지).
--
-- 사용법:  local Config = require(ReplicatedStorage.Shared.Config);  Config.Game.MaxPlayers
-- 섹션 추가: 이 폴더에 새 .luau 파일을 만들면 자동으로 포함된다(별도 등록 불필요).
-- 섹션 파일 규칙: 순수 데이터만(require 금지, Roblox API 금지). 모든 수치에 "임시값" 주석.
-- Lune 테스트에서는 이 파일 대신 섹션 파일을 직접 require 한다. 예) require("../src/shared/Config/Game")

local function deepFreeze(value: any): any
	if type(value) == "table" and not table.isfrozen(value) then
		for _, child in value do
			deepFreeze(child)
		end
		table.freeze(value)
	end
	return value
end

local Config: { [string]: any } = {}

for _, child in script:GetChildren() do
	if child:IsA("ModuleScript") then
		Config[child.Name] = require(child)
	end
end

local shared = script.Parent
local data = shared:WaitForChild("Data")
local equipment = require(shared:WaitForChild("Logic"):WaitForChild("Equipment"))
local roster = require(data:WaitForChild("EquipmentRoster"))
equipment.extendConfig(Config, roster, require(data:WaitForChild("Vehicles")))
local dynamics = require(shared:WaitForChild("Logic"):WaitForChild("VehicleDynamics"))
dynamics.apply(Config, roster)

return deepFreeze(Config)
