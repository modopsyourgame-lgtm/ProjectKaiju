--!strict
-- PC 비행 시점과 전차 확대. 메뉴·F8·하차에서 마우스와 카메라 소유권을 돌려준다.
local Players = game:GetService("Players")
local Input = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Vehicles = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Flight = require(Shared:WaitForChild("Logic"):WaitForChild("MouseFlight"))
local Controller = { Name = "DesktopControlController", Priority = 108 }
local reset: (() -> ())? = nil

function Controller.Init(ctx: { Config: any })
	if reset then
		reset()
	end
	local cfg = ctx.Config.DesktopControls
	if not cfg or not cfg.Enabled then
		return
	end
	local player = Players.LocalPlayer
	local camera: Camera? = nil
	local body: BasePart? = nil
	local previousType: Enum.CameraType? = nil
	local previousMouse = Input.MouseBehavior
	local previousIcon = Input.MouseIconEnabled
	local yaw, pitch, distance = 0, 0, 0
	local chaseHeading: number? = nil
	local cursorWasFree = false
	local fovCamera: Camera? = nil
	local fov: number? = nil
	local function restoreZoom()
		if fovCamera and fov then
			fovCamera.FieldOfView = fov
		end
		fovCamera, fov = nil, nil
	end
	local function restore()
		if camera and previousType and camera.CameraType == Enum.CameraType.Scriptable then
			camera.CameraType = previousType
		end
		if camera then
			Input.MouseBehavior, Input.MouseIconEnabled = previousMouse, previousIcon
		end
		camera, body, previousType = nil, nil, nil
		cursorWasFree = false
		chaseHeading = nil
	end
	reset = function()
		RunService:UnbindFromRenderStep("DesktopCombatCamera")
		restore()
		restoreZoom()
		player:SetAttribute(Names.Attr.DesktopScoped, nil)
	end
	local priority = if typeof(Enum.RenderPriority.Camera) == "EnumItem" then Enum.RenderPriority.Camera.Value else 200
	RunService:BindToRenderStep("DesktopCombatCamera", priority + 3, function(dt)
		local character = player.Character
		local human = if character then character:FindFirstChildOfClass("Humanoid") else nil
		local current = workspace.CurrentCamera
		local blocked = Input.TouchEnabled
			or Input:GetFocusedTextBox() ~= nil
			or GuiService.MenuIsOpen
			or player:GetAttribute(Names.Attr.DevToolsInputActive) == true
			or Input:IsKeyDown(Enum.KeyCode[cfg.CursorKey])
		local vehicle: Instance? = if human then human.SeatPart else nil
		local seated = vehicle ~= nil
		local driver = vehicle and vehicle:GetAttribute(Names.Attr.VehicleSeatRole) == "Driver"
		while vehicle and vehicle ~= workspace and not vehicle:GetAttribute(Names.Attr.VehicleId) do
			vehicle = vehicle.Parent
		end
		local id = if vehicle then vehicle:GetAttribute(Names.Attr.VehicleId) else nil
		local info = if type(id) == "string" then Vehicles.Info[id] else nil
		local fighter = driver
			and info
			and cfg.FighterKeys
			and ctx.Config.Aircraft.Fighter.Bases[info.EquipmentBase or id] == true
		local cursor = ctx.Config.Monster.Flight.CursorRelease
		local monsterId = if character then character:GetAttribute(Names.Attr.MonsterId) else nil
		local freeCursor = not driver
			and type(monsterId) == "string"
			and cursor.Monsters[monsterId]
			and (Input:IsKeyDown(Enum.KeyCode[cursor.Key]) or Input:IsKeyDown(Enum.KeyCode[cursor.AlternateKey]))
		local flying = fighter
			or cfg.MouseFlight
				and ((driver and info and info.FlightModel == "FixedWing") or (character and character:GetAttribute(
					Names.Attr.MonsterFlying
				) == true))
		local root = if flying
			then (if info
					and vehicle
					and vehicle:IsA("Model")
				then vehicle.PrimaryPart
				else (if character then character.PrimaryPart else nil))
			else nil
		if blocked or not human or human.Health <= 0 or not current or not root then
			restore()
		else
			if current ~= camera or body ~= root then
				restore()
				camera, body, previousType = current, root, current.CameraType
				previousMouse, previousIcon = Input.MouseBehavior, Input.MouseIconEnabled
				local look = current.CFrame.LookVector
				yaw, pitch =
					if fighter then 0 else math.atan2(-look.X, -look.Z),
					if fighter then 0 else math.asin(math.clamp(look.Y, -1, 1))
				local size = if character and not info
					then character:GetAttribute(Names.Attr.MonsterBodySize)
					else root.Size
				if typeof(size) ~= "Vector3" then
					size = root.Size
				end
				distance = math.max(cfg.CameraMinDistance, size.Magnitude * cfg.CameraDistanceRatio)
			end
			local smoothChase = fighter and cfg.SmoothChaseBases[info.EquipmentBase or id] == true
			local followAlpha = 1 - math.exp(-cfg.FollowResponse * dt)
			local orbiting = not freeCursor
				and (not fighter or Input:IsMouseButtonPressed(Enum.UserInputType.MouseButton2))
			Input.MouseBehavior = if freeCursor
				then Enum.MouseBehavior.Default
				elseif orbiting then Enum.MouseBehavior.LockCenter
				else previousMouse
			Input.MouseIconEnabled = freeCursor == true or (not orbiting and previousIcon)
			if orbiting and not cursorWasFree then
				local delta = Input:GetMouseDelta()
				yaw, pitch = Flight.orbit(yaw, pitch, delta.X, delta.Y, cfg.Sensitivity, cfg.PitchLimit)
			elseif smoothChase and not orbiting then
				yaw, pitch = yaw * (1 - followAlpha), pitch * (1 - followAlpha)
			elseif fighter and not orbiting then
				yaw, pitch = 0, 0
			end
			cursorWasFree = freeCursor == true
			local heading, elevation = yaw, pitch
			if fighter then
				local look = root.CFrame.LookVector
				local bodyHeading = math.atan2(-look.X, -look.Z)
				if smoothChase and chaseHeading ~= nil then
					local delta = bodyHeading - chaseHeading
					bodyHeading = chaseHeading + math.atan2(math.sin(delta), math.cos(delta)) * followAlpha
				end
				chaseHeading = bodyHeading
				heading += bodyHeading
				elevation = math.clamp(
					pitch + math.rad(cfg.FighterChasePitch),
					-math.rad(cfg.PitchLimit),
					math.rad(cfg.PitchLimit)
				)
			end
			local rotation = CFrame.Angles(0, heading, 0) * CFrame.Angles(elevation, 0, 0)
			local target = root.Position + Vector3.new(0, root.Size.Y * cfg.CameraHeightRatio, 0)
			local desired = CFrame.new(target - rotation.LookVector * distance) * rotation
			current.CameraType = Enum.CameraType.Scriptable
			-- 대형 기체는 위치 지연을 따로 두면 시선과 위치가 엇나가 화면이 흔들린다.
			local follow = if smoothChase
				then desired.Position
				else current.CFrame.Position + (desired.Position - current.CFrame.Position) * followAlpha
			current.CFrame = CFrame.new(follow) * rotation
			current.Focus = CFrame.new(target)
		end
		local held = if character then character:GetAttribute(Names.Attr.EquippedWeapon) else nil
		local armed = driver
			and vehicle
			and ((info and info.Weapons ~= nil) or vehicle:GetAttribute(Names.Attr.MountedWeapon) ~= nil)
		local aircraft = armed and info and info.Class == "Air"
		local gun = not seated and type(held) == "string" and ctx.Config.Weapons[held] ~= nil
		local aimPressed = if aircraft
			then Input:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
			else Input:IsKeyDown(Enum.KeyCode[cfg.ScopeKey]) or Input:IsKeyDown(
				Enum.KeyCode[cfg.ScopeAlternateKey]
			)
		local scope = current and not blocked and human and human.Health > 0 and (armed or gun) and aimPressed
		local zoom = scope and (not aircraft or info.FlightModel ~= "Rotary")
		if zoom and current then
			if fovCamera ~= current then
				restoreZoom()
				fovCamera, fov = current, current.FieldOfView
			end
			current.FieldOfView = math.min(fov :: number, if aircraft then cfg.AircraftScopeFov else cfg.ScopeFov)
		else
			restoreZoom()
		end
		local aimState = if scope then true else nil
		if player:GetAttribute(Names.Attr.DesktopScoped) ~= aimState then
			player:SetAttribute(Names.Attr.DesktopScoped, aimState)
		end
	end)
end

function Controller.Start() end

return Controller
