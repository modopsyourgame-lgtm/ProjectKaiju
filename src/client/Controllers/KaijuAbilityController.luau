--!nonstrict
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Names = require(Shared.Names)
local Net = require(Shared.Net)
local Design = require(Shared.Data.KaijuDesign)
local Layout = require(Shared.Logic.HudLayout)

local Controller = { Name = "KaijuAbilityController", Priority = 97 }
local names = {
	Charge = "돌진",
	Wrap = "촉수 감기",
	Dive = "급강하",
	Slam = "지면 강타",
	Spikes = "가시 사격",
	Emp = "전자기 펄스",
	Phase = "위상 이동",
	Mimic = "변신",
}
local attr = Names.Attr

local function showMimicAllies(player, config)
	local markers = {}
	local namespec = config.Detection.Nameplate
	local function add(head)
		local marker = Instance.new("BillboardGui")
		marker.Name = "MimicAlly"
		marker.Adornee = head
		marker.Size = UDim2.fromOffset(namespec.Width, namespec.Height)
		marker.StudsOffsetWorldSpace = Vector3.new(0, namespec.Offset, 0)
		marker.MaxDistance = config.KaijuAbilities.Mimic.AllyLabelRange
		marker.ResetOnSpawn = false
		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.Text = "아군"
		label.TextColor3 = Color3.new(1, 1, 1)
		label.TextStrokeTransparency = 0
		label.TextSize = namespec.TextSize
		label.BackgroundTransparency = 1
		label.Parent = marker
		marker.Parent = player.PlayerGui
		markers[head] = marker
	end
	local elapsed = 0
	RunService.Heartbeat:Connect(function(dt)
		elapsed += dt
		if elapsed < config.Detection.ClientRefreshInterval then
			return
		end
		elapsed = 0
		local current = {}
		local own = player.Character
		if own and Design[own:GetAttribute(attr.MonsterId)] then
			for _, other in Players:GetPlayers() do
				local model = if other ~= player then other.Character else nil
				if model and model.Parent and model:GetAttribute(attr.KaijuDisguised) then
					local head = model:FindFirstChild("Head")
					if head then
						current[head] = true
						if not markers[head] then
							add(head)
						end
					end
				end
			end
		end
		for head, marker in markers do
			if not current[head] then
				marker:Destroy()
				markers[head] = nil
			end
		end
	end)
end

function Controller.Start(ctx)
	local config = ctx.Config
	local player = Players.LocalPlayer
	local gui = Instance.new("ScreenGui")
	gui.Name = "KaijuAbilityHud"
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = config.Ui.MonsterHud.DisplayOrder
	gui.ResetOnSpawn = false
	gui.Parent = player:WaitForChild("PlayerGui")
	showMimicAllies(player, config)
	local ui = config.Ui.MonsterHud
	local modules = {
		MapLoadingState = require(Shared.Logic.MapLoadingState),
		CombatUiState = require(Shared.Logic.CombatUiState),
		BuildUiState = require(Shared.Logic.BuildUiState),
		RadioUiState = require(Shared.Logic.RadioUiState),
		VehicleUiState = require(Shared.Logic.VehicleUiState),
		SpawnChoiceUiState = require(Shared.Logic.SpawnChoiceUiState),
		MonsterHudState = require(Shared.Logic.MonsterHudState),
		MonsterSelectState = require(Shared.Logic.MonsterSelectState),
	}
	local context = Layout.contextFor(config, modules)
	local function make(text, class)
		local button = Instance.new(class)
		button.BackgroundColor3 = Color3.fromRGB(table.unpack(ui.PanelColor))
		button.BackgroundTransparency = ui.PanelTransparency
		button.TextColor3 = Color3.fromRGB(table.unpack(ui.TextColor))
		button.TextScaled = true
		button.Text = text
		button.Visible = false
		button.Parent = gui
		return button
	end
	local ability = make("", "TextButton")
	local water = make("", "TextButton")
	ability.Name = "KaijuAbilityButton"
	water.Name = "KaijuSubmergeButton"
	local disruption = make("전자기 펄스", "TextLabel")
	local design
	local function send(action)
		if design then
			Net.fireServer(Names.Remote.KaijuAbility, action)
		end
	end
	ability.Activated:Connect(function()
		send("Activate")
	end)
	water.Activated:Connect(function()
		send("Submerge")
	end)
	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or UserInputService:GetFocusedTextBox() then
			return
		end
		local settings = config.KaijuAbilities
		if input.KeyCode == Enum.KeyCode[settings.Key] then
			send("Activate")
		elseif design and design.Ability == "Wrap" and input.KeyCode == Enum.KeyCode[settings.SubmergeKey] then
			send("Submerge")
		end
	end)
	local previousSize, previousTouch = nil, nil
	local rects
	local function place(item, rect)
		item.Position = UDim2.fromOffset(rect.x, rect.y)
		item.Size = UDim2.fromOffset(rect.w, rect.h)
	end
	RunService.RenderStepped:Connect(function()
		local character = player.Character
		local human = character and character:FindFirstChildOfClass("Humanoid")
		design = human and human.Health > 0 and Design[character:GetAttribute(attr.MonsterId)] or nil
		local time = workspace:GetServerTimeNow()
		local seat = human and human.SeatPart
		local vehicle = seat and seat:FindFirstAncestorOfClass("Model")
		disruption.Visible = vehicle ~= nil and (vehicle:GetAttribute(attr.KaijuEmpUntil) or 0) > time
		if disruption.Visible then
			disruption.AnchorPoint = Vector2.new(0.5, 0.5)
			disruption.Position = UDim2.fromScale(0.5, 0.45)
			disruption.Size = UDim2.fromOffset(table.unpack(ui.WarningSize))
			disruption.Rotation = math.sin(time * config.KaijuAbilities.EmpHudHz) * config.KaijuAbilities.EmpHudSwing
		end
		local size = gui.AbsoluteSize
		local touch = UserInputService.TouchEnabled
		if size ~= previousSize or touch ~= previousTouch then
			previousSize, previousTouch = size, touch
			if size.X > 0 and size.Y > 0 then
				local scale = if touch then config.Platform.Mobile.UiScale else config.Platform.Pc.UiScale
				rects = Layout.monsterRects(context, { w = size.X / scale, h = size.Y / scale }, touch, scale)
				if rects.Ability and rects.Submerge then
					for _, item in { { ability, rects.Ability }, { water, rects.Submerge } } do
						local rect = item[2]
						place(
							item[1],
							{ x = rect.x * scale, y = rect.y * scale, w = rect.w * scale, h = rect.h * scale }
						)
					end
				end
			end
		end
		ability.Visible = design ~= nil and touch and rects ~= nil and rects.Ability ~= nil
		water.Visible = ability.Visible and design.Ability == "Wrap"
		if ability.Visible then
			local remain = math.max(0, math.ceil((character:GetAttribute(attr.KaijuAbilityEndsAt) or 0) - time))
			local label = if character:GetAttribute(attr.KaijuDisguised) then "변신 해제" else names[design.Ability]
			ability.Text = if remain > 0 then label .. "\n" .. remain .. "초" else label
			water.Text = if character:GetAttribute(attr.KaijuSubmerged) then "부상" else "잠수"
		end
	end)
end

return Controller
