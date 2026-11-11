--!strict
-- 플레이스홀더 이름표만 터치 화면에서 작고 가까이 보이게 한다.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))

local PlaceholderNameplateController = { Name = "PlaceholderNameplateController" }

type Original = { Size: UDim2, MaxDistance: number, AlwaysOnTop: boolean }

function PlaceholderNameplateController.Start(ctx: { Config: any })
	local tag = Names.Tag.PlaceholderNameplate
	local mobile = ctx.Config.Platform.Mobile
	local size = UDim2.fromOffset(mobile.NameplateSize[1], mobile.NameplateSize[2])
	local originals: { [BillboardGui]: Original } = {}
	local touch = false

	local function restore(instance: Instance)
		if not instance:IsA("BillboardGui") then
			return
		end
		local original = originals[instance]
		if original ~= nil then
			originals[instance] = nil
			instance.Size = original.Size
			instance.MaxDistance = original.MaxDistance
			instance.AlwaysOnTop = original.AlwaysOnTop
		end
	end

	local function apply(instance: Instance)
		if not touch or not instance:IsA("BillboardGui") or originals[instance] ~= nil then
			return
		end
		originals[instance] = {
			Size = instance.Size,
			MaxDistance = instance.MaxDistance,
			AlwaysOnTop = instance.AlwaysOnTop,
		}
		instance.Size = size
		instance.MaxDistance = math.min(instance.MaxDistance, mobile.NameplateMaxDistance)
		instance.AlwaysOnTop = false
	end

	local function refresh()
		touch = UserInputService.TouchEnabled
			and not (UserInputService.KeyboardEnabled and UserInputService.MouseEnabled)
		for _, instance in CollectionService:GetTagged(tag) do
			if touch then
				apply(instance)
			else
				restore(instance)
			end
		end
	end

	CollectionService:GetInstanceAddedSignal(tag):Connect(apply)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(restore)
	for _, property in { "TouchEnabled", "KeyboardEnabled", "MouseEnabled" } do
		UserInputService:GetPropertyChangedSignal(property):Connect(refresh)
	end
	refresh()
end

return PlaceholderNameplateController
