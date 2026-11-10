--!strict
-- [Roblox · 서버] FarmSites: 파밍 지점(마을 집)의 Roblox 쪽 도우미. 계약: docs/stages/stage-10a.md §3.6 "지점 만들기", 결정 D-247.
-- Services 폴더 밖이라 서비스로 자동 로드되지 않는다(FarmService 가 읽어 쓴다, VehicleBody 와 같은 규약).
-- 하는 일은 둘뿐이다: (1) 3b 가 만든 집 프록시 파트(Tag.MapBuilding + Attr.BuildingId)를 Id 로 모은다 (2) 그 프록시에 파밍 ProximityPrompt 를 붙인다.
-- 새 파트는 만들지 않는다(파트 예산: 집 프록시 파트를 그대로 쓴다). 지점 상태·거리·진영·쿨다운 판정은 여기가 아니라 순수 규칙(Logic/FarmSite)과 FarmService 가 한다.
-- 모든 수치는 Config.Farm.Site, 문구는 Config.Strings.Farm.Prompt.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))

local FarmSites = {}

local PROMPT_NAME = "FarmPrompt"
FarmSites.PROMPT_NAME = PROMPT_NAME

-- 건물 프록시 파트를 계획 Id 로 모은다. 같은 Id 가 둘이면 먼저 찾은 것(DestructionService 의 SiteBuilder 와 같은 규칙).
function FarmSites.collectProxies(): { [string]: BasePart }
	local byId: { [string]: BasePart } = {}
	for _, instance in CollectionService:GetTagged(Names.Tag.MapBuilding) do
		if instance:IsA("BasePart") then
			local id = instance:GetAttribute(Names.Attr.BuildingId)
			if type(id) == "string" and byId[id] == nil then
				byId[id] = instance
			end
		end
	end
	return byId
end

-- 집 프록시에 파밍 프롬프트를 붙인다(Parent 는 마지막). enabled = 처음부터 켜 둘 것인가(집이 이미 부서져 있으면 false).
function FarmSites.createPrompt(proxy: BasePart, enabled: boolean): ProximityPrompt
	local site = Config.Farm.Site
	local text = Config.Strings.Farm.Prompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = PROMPT_NAME
	prompt.ActionText = text.Action
	prompt.ObjectText = text.Object
	prompt.HoldDuration = site.PromptHoldSeconds
	prompt.MaxActivationDistance = site.PromptActivationDistance
	prompt.KeyboardKeyCode = Enum.KeyCode[site.PromptKey]
	prompt.RequiresLineOfSight = site.PromptRequiresLineOfSight
	prompt.Enabled = enabled
	prompt.Parent = proxy
	return prompt
end

-- 프록시에 달린 지점 표식(태그)을 건다. 이미 붙어 있어도 안전하다.
function FarmSites.mark(proxy: BasePart)
	CollectionService:AddTag(proxy, Names.Tag.FarmSite)
end

-- 지점 표식을 뗀다(맵 재생성·Init 재호출 정리). 프록시가 이미 파괴됐어도 안전하다.
function FarmSites.unmark(proxy: BasePart)
	if proxy.Parent ~= nil then
		CollectionService:RemoveTag(proxy, Names.Tag.FarmSite)
	end
end

return FarmSites
