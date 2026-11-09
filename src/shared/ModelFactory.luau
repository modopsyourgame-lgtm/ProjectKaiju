--!strict
-- [Roblox] 모델 생성 창구. 게임 코드는 모델이 필요할 때 항상 ModelFactory.create(에셋ID)만 호출한다.
--
-- 1순위: ServerStorage/Models (또는 ReplicatedStorage/Models) 안의 "에셋ID와 같은 이름" 실제 모델을 복제
--        → 실제 모델 교체 = 그 이름으로 모델을 넣기만 하면 된다 (repo 의 models/ 폴더는 ServerStorage/Models 로 동기화됨)
-- 2순위: Placeholder (회색 박스/원기둥 + 이름표)
--
-- 반환한 모델의 속성: AssetId(string), IsPlaceholder(boolean)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = script.Parent
local Assets = require(Shared:WaitForChild("Assets"))
local Config = require(Shared:WaitForChild("Config"))
local Placeholder = require(Shared:WaitForChild("Util"):WaitForChild("Placeholder"))

local ModelFactory = {}

local function findRealModel(id: string): Model?
	local serverModels = ServerStorage:FindFirstChild("Models")
	if serverModels then
		local found = serverModels:FindFirstChild(id)
		if found and found:IsA("Model") then
			return found
		end
	end
	local sharedModels = ReplicatedStorage:FindFirstChild("Models")
	if sharedModels then
		local found = sharedModels:FindFirstChild(id)
		if found and found:IsA("Model") then
			return found
		end
	end
	return nil
end

-- 이 ID 의 실제 모델(ServerStorage/Models 또는 ReplicatedStorage/Models)이 있는가. 없으면 false(플레이스홀더를 쓴다).
-- 맵 생성(3b MapBuilder)이 에셋 ID 별로 "단일 Part 플레이스홀더 / 실제 모델 복제"를 고르는 데 쓴다. 등록 여부는 보지 않는다(create 가 본다).
function ModelFactory.hasReal(id: string): boolean
	return findRealModel(id) ~= nil
end

-- 에셋 ID 로 새 모델을 만든다(부모는 비어 있다). 등록되지 않은 ID 면 오류.
function ModelFactory.create(id: string): Model
	local spec = Assets.get(id)

	local real = findRealModel(id)
	if real then
		local clone = real:Clone()
		clone.Name = id
		clone:SetAttribute("AssetId", id)
		clone:SetAttribute("IsPlaceholder", false)
		return clone
	end

	return Placeholder.build(id, spec, {
		Labels = Config.Debug.ShowPlaceholderLabels,
		LabelMaxDistance = Config.Debug.PlaceholderLabelMaxDistance,
	})
end

return ModelFactory
