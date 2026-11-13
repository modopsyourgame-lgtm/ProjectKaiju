--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Logic = Shared:WaitForChild("Logic")
local Boarding = require(Logic:WaitForChild("VehicleBoarding"))
local BoardingUtil = require(Shared:WaitForChild("Util"):WaitForChild("VehicleBoardingUtil"))
local HudLayout = require(Logic:WaitForChild("HudLayout"))
local EquipmentData = require(Shared:WaitForChild("EquipmentData"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Controller = { Name = "VehicleBoardingController", Priority = 70 }
local cleanup = Janitor.new()
local target: Model? = nil
local aim: Vector3? = nil
local busy = false
local notice, noticeUntil = "", 0
local settings: any = nil

function Controller.request(role: string)
	if not target or busy then
		return
	end
	busy = true
	local ok, accepted, code = pcall(Net.invokeServer, Names.Remote.VehicleBoard, target, role, aim)
	if not ok or not accepted then
		notice = settings.Messages[if ok then code else "Error"] or settings.Messages.Error
		noticeUntil = os.clock() + settings.NoticeSeconds
	end
	busy = false
end

function Controller.Start(ctx: any)
	cleanup:Cleanup()
	local config = ctx.Config
	settings = config.Vehicle.Board
	local ui = config.Ui.Boarding
	local player = Players.LocalPlayer
	local touch = UserInputService.TouchEnabled
		and not (UserInputService.KeyboardEnabled and UserInputService.MouseEnabled)
	local gui = Instance.new("ScreenGui")
	gui.Name = "VehicleBoarding"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.None
	gui.DisplayOrder = ui.DisplayOrder
	local scale = if touch then config.Platform.Mobile.UiScale else config.Platform.Pc.UiScale
	local uiScale = Instance.new("UIScale")
	uiScale.Scale = scale
	uiScale.Parent = gui
	local buttons: { [string]: TextButton } = {}
	for _, role in { "Driver", "Passenger" } do
		local button = Instance.new("TextButton")
		button.Name = role
		button.TextSize = ui.TextSize
		button.Font = Enum.Font.Gotham
		button.BackgroundColor3 = Color3.fromRGB(table.unpack(ui.Background))
		button.TextColor3 = Color3.fromRGB(table.unpack(ui.Foreground))
		button.TextWrapped = false
		button.TextTruncate = Enum.TextTruncate.AtEnd
		button.Visible = false
		button.Parent = gui
		buttons[role] = button
		cleanup:Add(button.Activated:Connect(function()
			Controller.request(role)
		end))
	end
	gui.Parent = player:WaitForChild("PlayerGui")
	cleanup:Add(gui)
	local mods = {}
	for _, name in
		{
			"MapLoadingState",
			"CombatUiState",
			"MonsterHudState",
			"MonsterSelectState",
			"FlightHudState",
			"VehicleUiState",
			"VehicleWeaponHudState",
			"AircraftHudState",
			"ShipHudState",
			"BuildUiState",
			"FarmUiState",
			"SpawnChoiceUiState",
			"BaseUiState",
			"RadioUiState",
		}
	do
		mods[name] = require(Logic:WaitForChild(name)) -- requires:ignore 고정된 HUD 모듈 목록
	end
	local layoutContext = HudLayout.contextFor(config, mods)
	local lastLayout = ""
	local function vehicleOf(part: Instance?): Model?
		local item = part
		while item and item ~= workspace do
			if item:IsA("Model") and item:GetAttribute(Names.Attr.VehicleId) then
				return item
			end
			item = item.Parent
		end
		return nil
	end
	local function refresh()
		for _, button in buttons do
			button.Visible = false
		end
		target, aim = nil, nil
		local character = player.Character
		local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
		local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
		local camera = workspace.CurrentCamera
		if
			not character
			or not humanoid
			or humanoid.Health <= 0
			or not root
			or not root:IsA("BasePart")
			or not camera
			or GuiService.MenuIsOpen
		then
			return
		end
		if settings.AllowedFactions[player:GetAttribute(Names.Attr.Faction)] ~= true then
			return
		end
		if ctx.Controllers.BuildController and ctx.Controllers.BuildController.isBarVisible() then
			return
		end
		local seated = humanoid.SeatPart ~= nil
		if seated then
			target = vehicleOf(humanoid.SeatPart)
		else
			local ray = camera:ViewportPointToRay(camera.ViewportSize.X / 2, camera.ViewportSize.Y / 2)
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = { character }
			local hit = workspace:Raycast(ray.Origin, ray.Direction * settings.AimRange, params)
			if hit then
				target = vehicleOf(hit.Instance)
				aim = hit.Position
			end
		end
		local vehicle = target
		if not vehicle or (not seated and BoardingUtil.distance(vehicle, root.Position) > settings.MaxDistance) then
			target = nil
			return
		end
		local seats = {}
		for _, part in vehicle:GetDescendants() do
			local role = part:GetAttribute(Names.Attr.VehicleSeatRole)
			if role and (part:IsA("Seat") or part:IsA("VehicleSeat")) then
				table.insert(seats, { Role = role, Occupied = part.Occupant ~= nil })
			end
		end
		local total, free, driverUsed = Boarding.count(seats)
		local id = vehicle:GetAttribute(Names.Attr.VehicleId)
		local info = EquipmentData.Vehicles.Info[id]
		local faction = player:GetAttribute(Names.Attr.Faction)
		local scene = if faction == Names.Faction.Civilian
			then (if seated then "CivilianVehicle" else "CivilianWalk")
			elseif not seated then "MilitaryWalk"
			elseif info and info.Class == "Air" then "MilitaryAircraft"
			elseif info and info.Class == "Ship" then "MilitaryShip"
			else "MilitaryGroundVehicle"
		local key = scene .. tostring(camera.ViewportSize) .. tostring(touch)
		if key ~= lastLayout then
			lastLayout = key
			local groups = {}
			for _, definition in config.Hud.Scenes do
				if definition.Id == scene then
					groups = definition.Groups
					break
				end
			end
			local elements = HudLayout.collect(
				layoutContext,
				groups,
				{ W = camera.ViewportSize.X, H = camera.ViewportSize.Y, Touch = touch }
			)
			for _, element in elements do
				if element.Group == "Boarding" then
					local button = buttons[element.Id:match("%.(.+)$")]
					if button then
						local r = element.Rect
						button.Position = UDim2.fromOffset(r.x, r.y)
						button.Size = UDim2.fromOffset(r.w, r.h)
					end
				end
			end
		end
		local label = if config.Strings.Items[id] then config.Strings.Items[id].Name else tostring(id)
		buttons.Driver.Text = (if touch then "" else settings.DriverKey .. " ")
			.. "운전석"
			.. (if driverUsed then " (사용 중)" else "")
			.. "\n"
			.. label
		buttons.Passenger.Text = string.format(
			"×%d (빈자리 %d)\n%s승객석",
			total,
			free,
			if touch then "" else settings.PassengerKey .. " "
		)
		buttons.Driver.Visible = not seated
		buttons.Passenger.Visible = total > 0
		if os.clock() < noticeUntil then
			(if seated or total > 0 then buttons.Passenger else buttons.Driver).Text = notice
		end
	end
	cleanup:Add(UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed or UserInputService:GetFocusedTextBox() or GuiService.MenuIsOpen then
			return
		end
		if input.KeyCode == Enum.KeyCode[settings.DriverKey] and buttons.Driver.Visible then
			Controller.request("Driver")
		elseif input.KeyCode == Enum.KeyCode[settings.PassengerKey] and buttons.Passenger.Visible then
			Controller.request("Passenger")
		end
	end))
	local elapsed = 0
	cleanup:Add(RunService.RenderStepped:Connect(function(dt)
		elapsed += dt
		if elapsed >= settings.RefreshSeconds then
			elapsed = 0
			refresh()
		end
	end))
	cleanup:Add(player.Destroying:Connect(function()
		cleanup:Cleanup()
	end))
end
return Controller
