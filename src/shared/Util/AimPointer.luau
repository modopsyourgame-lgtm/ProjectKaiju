--!strict
local Input = game:GetService("UserInputService")
local Players = game:GetService("Players")
local Names = require(script.Parent.Parent:WaitForChild("Names"))

local AimPointer = {}

function AimPointer.usesPointer(desktop: any, touch: boolean): boolean
	return desktop ~= nil and desktop.Enabled and desktop.MouseAim and not touch
end

function AimPointer.visibleCursor(desktop: any, touch: boolean): boolean
	return AimPointer.usesPointer(desktop, touch)
		and Input.MouseBehavior ~= Enum.MouseBehavior.LockCenter
		and Input.MouseIconEnabled ~= false
end

function AimPointer.position(camera: Camera, desktop: any, touch: boolean): Vector2
	if AimPointer.usesPointer(desktop, touch) and Input.MouseBehavior ~= Enum.MouseBehavior.LockCenter then
		return Input:GetMouseLocation()
	end
	local viewport = camera.ViewportSize
	return Vector2.new(viewport.X / 2, viewport.Y / 2)
end

function AimPointer.ray(camera: Camera, desktop: any, touch: boolean): Ray
	local point = AimPointer.position(camera, desktop, touch)
	return camera:ViewportPointToRay(point.X, point.Y)
end

function AimPointer.scoped(): boolean
	local player = Players.LocalPlayer
	return player ~= nil and player:GetAttribute(Names.Attr.DesktopScoped) == true
end

return AimPointer
