--!strict
-- 클랜 공유/발사 준비 버튼은 기존 HUD와 같은 빈자리 계산을 사용한다.
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Input = game:GetService("UserInputService")
local Layout = require(Shared:WaitForChild("Logic"):WaitForChild("HudLayout"))
local Names = require(Shared:WaitForChild("Names"))
local Vehicles = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Helper = {}
function Helper.new(config: any, player: Player): any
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
		mods[name] = require(Shared:WaitForChild("Logic"):WaitForChild(name)) -- requires:ignore 고정 HUD 모듈 목록
	end
	local context = Layout.contextFor(config, mods)
	local cache, rectangles = "", {}
	return function(buttons: { [string]: TextButton })
		local camera = workspace.CurrentCamera
		if not camera then
			return
		end
		local character = player.Character
		local h = if character then character:FindFirstChildOfClass("Humanoid") else nil
		local model: Instance? = if h then h.SeatPart else nil
		while model and model ~= workspace and not model:GetAttribute(Names.Attr.VehicleId) do
			model = model.Parent
		end
		local id = if model then model:GetAttribute(Names.Attr.VehicleId) else nil
		local info = if id then Vehicles.Info[id] else nil
		local faction = player:GetAttribute(Names.Attr.Faction)
		local scene = if faction == Names.Faction.Monster
			then (if character and character:GetAttribute(Names.Attr.MonsterFlying)
				then "MonsterFlying"
				else "MonsterGround")
			elseif faction == Names.Faction.Civilian then (if info then "CivilianVehicle" else "CivilianWalk")
			elseif not info then "MilitaryWalk"
			elseif info.Class == "Air" then (if info.FlightModel == "Rotary"
				then "MilitaryHelicopter"
				else "MilitaryAircraft")
			elseif info.Class == "Ship" then "MilitaryShip"
			else "MilitaryGroundVehicle"
		local key = scene .. tostring(camera.ViewportSize) .. tostring(Input.TouchEnabled)
		if key ~= cache then
			cache, rectangles = key, {}
			for _, definition in config.Hud.Scenes do
				if definition.Id == scene then
					local screen = { W = camera.ViewportSize.X, H = camera.ViewportSize.Y, Touch = Input.TouchEnabled }
					local scale = Layout.scaleOf(context, screen)
					for _, element in Layout.collect(context, definition.Groups, screen) do
						local r = element.Rect
						rectangles[element.Id] = { x = r.x * scale, y = r.y * scale, w = r.w * scale, h = r.h * scale }
					end
				end
			end
		end
		for name, button in buttons do
			local r = rectangles[name]
			if r then
				button.AnchorPoint = Vector2.zero
				button.Position = UDim2.fromOffset(r.x, r.y)
				button.Size = UDim2.fromOffset(r.w, r.h)
			end
		end
		return rectangles
	end
end
return Helper
