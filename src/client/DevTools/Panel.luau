--!nonstrict
local Players = game:GetService("Players")
local Input = game:GetService("UserInputService")
local Actions = game:GetService("ContextActionService")
local RotationInput = require(script.Parent:WaitForChild("Ui"):WaitForChild("RotationInput"))
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local Radar = require(Shared:WaitForChild("Logic"):WaitForChild("Radar"))
local Catalog = require(Shared:WaitForChild("UnlockCatalog"))
local Vehicles = require(Shared:WaitForChild("EquipmentData")).Vehicles
local cfg = Config.Debug.DevTools
local player = Players.LocalPlayer

local Calibration = require(script.Parent:WaitForChild("Ui"):WaitForChild("Calibration"))
local FreeCamera = require(script.Parent:WaitForChild("Ui"):WaitForChild("FreeCamera"))
local QualityTour = require(script.Parent:WaitForChild("Ui"):WaitForChild("QualityTour"))
local Nameplates = require(script.Parent:WaitForChild("Ui"):WaitForChild("Nameplates"))

local Panel = {}

local function make(className, parent, props)
	local instance = Instance.new(className)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

local function button(parent, title, callback, props)
	props.Text = title
	props.BackgroundColor3 = Color3.fromRGB(39, 79, 119)
	props.TextColor3 = Color3.new(1, 1, 1)
	props.Font = Enum.Font.GothamMedium
	props.TextSize = 15
	props.TextWrapped = true
	local object = make("TextButton", parent, props)
	object.Activated:Connect(callback)
	return object
end

local function openPanel()
	local gui = make("ScreenGui", player:WaitForChild("PlayerGui"), {
		Name = "DevTools",
		ResetOnSpawn = false,
		DisplayOrder = 80,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
	})
	local panel = make("Frame", gui, {
		Name = "Panel",
		BackgroundColor3 = Color3.fromRGB(25, 28, 35),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.92, 0.92),
		Visible = false,
	})
	make("UISizeConstraint", panel, { MaxSize = Vector2.new(cfg.MaxPanelWidth, cfg.MaxPanelHeight) })
	local tourCfg = cfg.Calibration.Tour
	local axes = { { "Yaw", "수평" }, { "Roll", "롤" }, { "Pitch", "피치" } }
	local cameraRow = if Input.KeyboardEnabled then cfg.RowHeight else 0
	local function cameraControls(parent, top, primaryText, primary, reset)
		if cameraRow == 0 then
			return
		end
		button(parent, primaryText, primary, {
			Position = UDim2.fromOffset(0, top),
			Size = UDim2.new(0.24, -1, 0, cameraRow),
		})
		if reset then
			button(parent, "전체 보기", reset, {
				Position = UDim2.new(0.24, 0, 0, top),
				Size = UDim2.new(0.18, -1, 0, cameraRow),
			})
		end
		local hint = make("TextLabel", parent, {
			Text = "WASD 이동 · Space/C 위아래 · 우클릭 드래그 · Shift 천천히",
			Position = UDim2.new(if reset then 0.42 else 0.24, 0, 0, top),
			Size = UDim2.new(if reset then 0.58 else 0.76, 0, 0, cameraRow),
			BackgroundTransparency = 1,
			TextColor3 = Color3.new(1, 1, 1),
			TextScaled = true,
			TextWrapped = true,
		})
		make("UITextSizeConstraint", hint, { MaxTextSize = 14 })
	end
	local worldCamera = make("Frame", gui, {
		Name = "FreeCamera",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, tourCfg.HudGap),
		Size = UDim2.new(0.96, 0, 0, cameraRow),
		BackgroundColor3 = panel.BackgroundColor3,
		Visible = false,
	})
	make("UISizeConstraint", worldCamera, { MaxSize = Vector2.new(tourCfg.HudWidth, cameraRow) })
	local releaseWorldCamera
	local function closeWorldCamera()
		if releaseWorldCamera then
			releaseWorldCamera()
			releaseWorldCamera = nil
			panel.Visible = true
			worldCamera.Visible = false
		end
	end
	local function openWorldCamera()
		local camera = workspace.CurrentCamera
		if camera and not releaseWorldCamera then
			releaseWorldCamera = FreeCamera.start(camera, cfg.FreeCamera.WorldSize)
			worldCamera.Visible = true
			panel.Visible = false
		end
	end
	cameraControls(worldCamera, 0, "카메라 종료 (F8)", closeWorldCamera)
	local characterAdded = player.CharacterAdded:Connect(closeWorldCamera)
	local tourHeight = tourCfg.HeaderHeight + cfg.RowHeight * (1 + #axes) + cameraRow
	local tour = make("Frame", gui, {
		Name = "CalibrationTour",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, tourCfg.HudGap),
		Size = UDim2.new(0.96, 0, 0, tourHeight),
		BackgroundColor3 = panel.BackgroundColor3,
		Visible = false,
	})
	make("UISizeConstraint", tour, { MaxSize = Vector2.new(tourCfg.HudWidth, tourHeight) })
	local tourTitle = make("TextLabel", tour, {
		Name = "Progress",
		Size = UDim2.new(1, 0, 0, tourCfg.HeaderHeight),
		BackgroundTransparency = 1,
		TextWrapped = true,
		TextColor3 = Color3.new(1, 1, 1),
		TextSize = 14,
	})
	local progressText = ""
	local rigBar, rigTitle
	local calibration = Calibration.new(
		player,
		function(entry, index, count, saved, message)
			local wasVisible = tour.Visible
			tour.Visible = entry ~= nil
			if entry then
				panel.Visible = false
				progressText = string.format(
					"%s · %s · %d/%d · %s",
					entry.Model.Name,
					table.concat(entry.Uses, ", "),
					index,
					count,
					if saved then "저장됨" else "미저장"
				)
				tourTitle.Text = if message then progressText .. "\n" .. message else progressText
			elseif wasVisible then
				panel.Visible = true
			end
		end,
		tourHeight + tourCfg.HudGap,
		function()
			rigBar.Visible = false
			panel.Visible = true
		end
	)
	local controls = {
		{
			"이전",
			function()
				calibration.stepTour(-1)
			end,
		},
		{
			"다음",
			function()
				calibration.stepTour(1)
			end,
		},
		{
			"90°",
			function()
				tourTitle.Text = progressText .. "\n" .. calibration.rotate()
			end,
		},
		{
			"−",
			function()
				tourTitle.Text = progressText .. "\n" .. calibration.scale(-1)
			end,
		},
		{
			"+",
			function()
				tourTitle.Text = progressText .. "\n" .. calibration.scale(1)
			end,
		},
		{
			"저장",
			function()
				calibration.save()
			end,
		},
		{
			"종료",
			function()
				calibration.stop()
			end,
		},
	}
	for index, control in controls do
		button(tour, control[1], control[2], {
			Position = UDim2.new((index - 1) / #controls, 0, 0, tourCfg.HeaderHeight),
			Size = UDim2.new(1 / #controls, -1, 0, cfg.RowHeight),
		})
	end

	for rowIndex, axis in axes do
		for column, delta in
			{ cfg.Calibration.RotationStep, -cfg.Calibration.FineRotationStep, cfg.Calibration.FineRotationStep }
		do
			button(tour, axis[2] .. " " .. string.format("%+d°", delta), function()
				tourTitle.Text = progressText .. "\n" .. calibration.rotate(false, axis[1], delta)
			end, {
				Position = UDim2.new((column - 1) / 3, 0, 0, tourCfg.HeaderHeight + cfg.RowHeight * rowIndex),
				Size = UDim2.new(1 / 3, -1, 0, cfg.RowHeight),
			})
		end
	end
	cameraControls(tour, tourHeight - cameraRow, "자유 카메라", function()
		calibration.setFreeCamera(true)
	end, function()
		calibration.setFreeCamera(false)
	end)
	local reviewBar, quality
	local comparing = false
	local function toggle()
		if releaseWorldCamera then
			closeWorldCamera()
			return
		end
		if reviewBar and reviewBar.Visible then
			quality.stop()
			return
		end
		if rigBar and rigBar.Visible then
			if calibration.isTurretTour() then
				calibration.stop()
				return
			end
			calibration.turret()
			rigBar.Visible = false
			panel.Visible = true
			return
		end
		if tour.Visible then
			calibration.stop()
			return
		end
		panel.Visible = not panel.Visible
		if not panel.Visible then
			calibration.stop()
		end
	end
	local touchOpen = button(gui, "테스트", toggle, {
		Name = "TouchOpen",
		Visible = Input.TouchEnabled,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -8, 0.42, 0),
		Size = UDim2.fromOffset(62, cfg.RowHeight),
	})
	Input.InputBegan:Connect(function(input, consumed)
		if not consumed and input.KeyCode.Name == cfg.PanelKey then
			toggle()
		end
	end)

	local rowHeight = cfg.RowHeight
	make("TextLabel", panel, {
		Text = "테스트 도구",
		BackgroundTransparency = 1,
		TextColor3 = Color3.new(1, 1, 1),
		Position = UDim2.fromOffset(10, 0),
		Size = UDim2.new(1, -95, 0, rowHeight),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextSize = 18,
	})
	button(panel, "닫기", toggle, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -6, 0, 3),
		Size = UDim2.fromOffset(74, rowHeight - 6),
	})
	if cameraRow > 0 then
		button(panel, "자유 카메라", openWorldCamera, {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -84, 0, 3),
			Size = UDim2.fromOffset(120, cameraRow - 6),
		})
	end
	local status = make("TextLabel", panel, {
		Name = "Status",
		Text = "",
		BackgroundTransparency = 1,
		TextWrapped = true,
		TextColor3 = Color3.new(1, 1, 1),
		TextSize = 14,
		Size = UDim2.new(1, -16, 0, rowHeight),
		Position = UDim2.new(0, 8, 1, -rowHeight),
	})
	local scroll = make("ScrollingFrame", panel, {
		Name = "Commands",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		Size = UDim2.new(1, -12, 1, -2 * rowHeight),
		Position = UDim2.fromOffset(6, rowHeight),
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
	})
	make("UIListLayout", scroll, { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder })
	local order = 0
	local function row()
		order += 2
		return make("Frame", scroll, {
			LayoutOrder = order,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, -9, 0, rowHeight),
		})
	end
	local pending = false
	local function command(name, ...)
		if pending then
			return
		end
		pending = true
		local ok, message = Net.invokeServer("DevTools.Command", name, ...)
		pending = false
		status.TextColor3 = if ok then Color3.fromRGB(179, 236, 194) else Color3.fromRGB(255, 179, 162)
		status.Text = tostring(message or "잠시 후 다시 시도하세요")
	end
	local function action(parent, label, index, count, callback)
		return button(parent, label, callback, {
			Position = UDim2.fromScale((index - 1) / count, 0),
			Size = UDim2.new(1 / count, -3, 1, 0),
		})
	end
	local function box(parent, label, index, count)
		return make("TextBox", parent, {
			PlaceholderText = label,
			Text = "",
			TextSize = 15,
			ClearTextOnFocus = false,
			TextColor3 = Color3.new(1, 1, 1),
			PlaceholderColor3 = Color3.fromRGB(210, 220, 233),
			BackgroundColor3 = Color3.fromRGB(44, 47, 55),
			Position = UDim2.fromScale((index - 1) / count, 0),
			Size = UDim2.new(1 / count, -3, 1, 0),
		})
	end
	local function picker(parent, title, getOptions)
		local selected
		local selectButton
		local options
		local menu = make("ScrollingFrame", scroll, {
			LayoutOrder = order + 1,
			Visible = false,
			Size = UDim2.new(1, -9, 0, rowHeight * 3),
			CanvasSize = UDim2.fromOffset(0, 0),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			ScrollBarThickness = 6,
			BackgroundColor3 = Color3.fromRGB(32, 36, 44),
		})
		make("UIListLayout", menu, { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder })
		selectButton = action(parent, title, 1, 3, function()
			menu.Visible = not menu.Visible
			if not menu.Visible then
				return
			end
			for _, child in menu:GetChildren() do
				if child:IsA("TextButton") then
					child:Destroy()
				end
			end
			options = getOptions()
			for index, option in options do
				button(menu, option[1], function()
					selected = option[2]
					selectButton.Text = option[1]
					menu.Visible = false
				end, { LayoutOrder = index, Size = UDim2.new(1, -8, 0, rowHeight) })
			end
		end)
		return function()
			return selected
		end
	end

	local function showCalibration(message)
		if not message then
			return
		end
		if rigBar and rigBar.Visible then
			local progress = calibration.turretProgress()
			rigTitle.Text = if progress then progress .. "\n" .. message else message
			return
		end
		if tour.Visible then
			tourTitle.Text = progressText .. "\n" .. message
			return
		end
		status.TextColor3 = Color3.new(1, 1, 1)
		status.Text = message
	end
	local rigEditHeight = tourCfg.HeaderHeight + cfg.RowHeight
	local rigTourHeight = rigEditHeight + cfg.RowHeight + cameraRow
	rigBar = make("Frame", gui, {
		Name = "RigCalibration",
		Visible = false,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.new(0.96, 0, 0, rigEditHeight),
		ClipsDescendants = true,
		BackgroundColor3 = Color3.fromRGB(25, 28, 35),
	})
	make("UISizeConstraint", rigBar, { MaxSize = Vector2.new(tourCfg.HudWidth, rigTourHeight) })
	rigTitle = make("TextLabel", rigBar, {
		Size = UDim2.new(1, 0, 0, tourCfg.HeaderHeight),
		BackgroundTransparency = 1,
		TextColor3 = Color3.new(1, 1, 1),
		TextSize = 14,
		TextWrapped = true,
	})
	local rigActions = {
		{
			"부품/중심",
			function()
				showCalibration(calibration.turretMode())
			end,
		},
		{
			"다음 포탑",
			function()
				showCalibration(calibration.turretGroup())
			end,
		},
		{
			"회전 보기",
			function()
				showCalibration(calibration.turretPreview())
			end,
		},
		{
			"저장",
			function()
				if calibration.isTurretTour() then
					showCalibration(calibration.save())
					return
				end
				rigBar.Visible = false
				local message = calibration.save()
				if not tour.Visible then
					panel.Visible = true
				end
				showCalibration(message)
			end,
		},
		{
			"종료",
			toggle,
		},
	}
	for i, item in rigActions do
		button(rigBar, item[1], item[2], {
			Position = UDim2.new((i - 1) / #rigActions, 0, 0, tourCfg.HeaderHeight),
			Size = UDim2.new(1 / #rigActions, -1, 0, cfg.RowHeight),
		})
	end
	for column, label in { "이전 장비 (B)", "다음 장비 (N)" } do
		button(rigBar, label, function()
			showCalibration(calibration.stepTour(if column == 1 then -1 else 1))
		end, {
			Position = UDim2.new((column - 1) / 2, 0, 0, rigEditHeight),
			Size = UDim2.new(0.5, -1, 0, cfg.RowHeight),
		})
	end
	cameraControls(rigBar, rigEditHeight + cfg.RowHeight, "자유 카메라", function()
		calibration.setFreeCamera(true)
	end, function()
		calibration.setFreeCamera(false)
	end)
	local function showRigEditor(message)
		if calibration.isTurretEditing() or calibration.isTurretTour() then
			panel.Visible = false
			tour.Visible = false
			rigBar.Size = UDim2.new(0.96, 0, 0, if calibration.isTurretTour() then rigTourHeight else rigEditHeight)
			rigBar.Visible = true
		end
		showCalibration(message)
	end
	Input.InputBegan:Connect(function(input, consumed)
		if
			consumed
			or (not panel.Visible and not tour.Visible and not rigBar.Visible)
			or Input:GetFocusedTextBox() ~= nil
		then
			return
		end
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			local message = calibration.turretClick(input.Position)
			if message then
				showCalibration(message)
			end
			return
		end
		local key = input.KeyCode.Name
		if (tour.Visible or calibration.isTurretTour()) and (key == "N" or key == "B") then
			showCalibration(calibration.stepTour(if key == "N" then 1 else -1))
		elseif rigBar.Visible then
			return
		elseif key == "Minus" or key == "Equals" then
			local message = calibration.scale(if key == "Minus" then -1 else 1, true)
			if message then
				showCalibration(message)
			end
		else
			local moved, message = calibration.move(key)
			if moved then
				showCalibration(message)
			end
		end
	end)

	local reviewHeader = tourCfg.ReviewHeaderHeight
	local reviewHeight = reviewHeader + cfg.RowHeight + cameraRow
	reviewBar = make("Frame", gui, {
		Name = "EquipmentQualityReview",
		Visible = false,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, tourCfg.HudGap),
		Size = UDim2.new(0.96, 0, 0, reviewHeight),
		BackgroundColor3 = panel.BackgroundColor3,
	})
	make("UISizeConstraint", reviewBar, { MaxSize = Vector2.new(tourCfg.HudWidth, reviewHeight) })
	local reviewLabels = {}
	for index, name in { "Progress", "Reasons", "Uses" } do
		local label = make("TextLabel", reviewBar, {
			Name = name,
			Position = UDim2.fromOffset(0, (index - 1) * reviewHeader / 3),
			Size = UDim2.new(1, 0, 0, reviewHeader / 3),
			BackgroundTransparency = 1,
			TextColor3 = Color3.new(1, 1, 1),
			TextScaled = true,
		})
		make("UITextSizeConstraint", label, { MaxTextSize = tourCfg.ReviewTextSize })
		reviewLabels[name] = label
	end
	local decisionButtons = {}
	local reviewText = { "유지 (1)", "교체 (2)", "삭제 (3)" }
	local candidateText = { "이걸로 (1)", "다음 후보 (2)", "모두 별로 (3)" }
	quality = QualityTour.new(player, function(entry, index, count, message, candidate, candidateIndex, candidateCount)
		reviewBar.Visible = entry ~= nil
		panel.Visible = entry == nil
		if entry then
			reviewLabels.Progress.Text = string.format("%s · %d/%d", entry.Model.Name, index, count)
			reviewLabels.Reasons.Text = if #entry.Reasons > 0
				then table.concat(entry.Reasons, ", ")
				else "자동 의심 없음"
			reviewLabels.Uses.Text = table.concat(entry.Uses, ", ")
			for i, object in decisionButtons do
				object.Text = if candidate then candidateText[i] else reviewText[i]
			end
			if candidate then
				if candidate.Name then
					reviewLabels.Progress.Text = string.format("%s · %d/%d", candidate.Name, index, count)
				end
				reviewLabels.Reasons.Text = string.format(
					"후보 %d/%d · %s · %s",
					candidateIndex,
					candidateCount,
					if candidate.Creator then "@" .. candidate.Creator else "Creator Store #" .. candidate.Asset,
					if #candidate.Reasons == 0 then "자동 의심 없음" else table.concat(candidate.Reasons, ", ")
				)
			end
		else
			showCalibration(message)
		end
	end, reviewHeight + tourCfg.HudGap)
	local candidateKeys = { Keep = "Pick", Replace = "Next", Delete = "None" }
	local function choose(decision)
		quality.decide(if comparing then candidateKeys[decision] else decision)
	end
	local decisions = {
		{ "왼쪽 (Q)", -1 },
		{ "오른쪽 (E)", 1 },
		{ "유지 (1)", "Keep" },
		{ "교체 (2)", "Replace" },
		{ "삭제 (3)", "Delete" },
		{ "종료" },
	}
	for index, item in decisions do
		local object = button(reviewBar, item[1], function()
			if type(item[2]) == "number" then
				quality.rotate(item[2])
			elseif item[2] then
				choose(item[2])
			else
				quality.stop()
			end
		end, {
			Position = UDim2.new((index - 1) / #decisions, 0, 0, reviewHeader),
			Size = UDim2.new(1 / #decisions, -1, 0, cfg.RowHeight),
		})
		if index >= 3 and index <= 5 then
			decisionButtons[index - 2] = object
		end
	end
	cameraControls(reviewBar, reviewHeight - cameraRow, "자유 카메라", function()
		quality.setFreeCamera(true)
	end, function()
		quality.setFreeCamera(false)
	end)
	local decisionKeys = { One = "Keep", Two = "Replace", Three = "Delete" }
	Actions:BindActionAtPriority(
		"EquipmentQualityDecision",
		function(_, state, input)
			if not reviewBar.Visible or Input:GetFocusedTextBox() then
				return Enum.ContextActionResult.Pass
			end
			if state == Enum.UserInputState.Begin then
				local key = input.KeyCode
				if key == Enum.KeyCode.Q or key == Enum.KeyCode.E then
					quality.rotate(if key == Enum.KeyCode.Q then -1 else 1)
				else
					choose(decisionKeys[key.Name])
				end
			end
			return Enum.ContextActionResult.Sink
		end,
		false,
		cfg.Calibration.InputPriority,
		Enum.KeyCode.One,
		Enum.KeyCode.Two,
		Enum.KeyCode.Three,
		Enum.KeyCode.Q,
		Enum.KeyCode.E
	)

	local destroying = false
	local function refreshInputState()
		if destroying then
			return
		end
		local active = panel.Visible or tour.Visible or rigBar.Visible or reviewBar.Visible or worldCamera.Visible
		player:SetAttribute(Names.Attr.DevToolsInputActive, if active then true else nil)
		touchOpen.Visible = Input.TouchEnabled and not active
	end
	for _, surface in { panel, tour, rigBar, reviewBar, worldCamera } do
		surface:GetPropertyChangedSignal("Visible"):Connect(refreshInputState)
	end
	gui.Destroying:Connect(function()
		destroying = true
		characterAdded:Disconnect()
		closeWorldCamera()
		calibration.stop()
		quality.stop()
		player:SetAttribute(Names.Attr.DevToolsInputActive, nil)
	end)
	refreshInputState()

	Actions:BindActionAtPriority(
		"EquipmentCalibrationRotation",
		function(_, state, input)
			if
				not calibration.isActive()
				or rigBar.Visible
				or (not panel.Visible and not tour.Visible)
				or Input:GetFocusedTextBox()
			then
				return Enum.ContextActionResult.Pass
			end
			if state == Enum.UserInputState.Begin then
				local shift = Input:IsKeyDown(Enum.KeyCode.LeftShift) or Input:IsKeyDown(Enum.KeyCode.RightShift)
				local axis, delta = RotationInput.rotation(input.KeyCode.Name, shift, cfg.Calibration)
				if axis then
					showCalibration(calibration.rotate(true, axis, delta))
				end
			end
			return Enum.ContextActionResult.Sink
		end,
		false,
		cfg.Calibration.InputPriority,
		Enum.KeyCode.R,
		Enum.KeyCode.T,
		Enum.KeyCode.Y,
		Enum.KeyCode.Q,
		Enum.KeyCode.E
	)

	local peopleRow = row()
	local chosenPlayer = picker(peopleRow, "플레이어 목록", function()
		local options = {}
		for _, target in Players:GetPlayers() do
			if target ~= player then
				table.insert(options, { target.DisplayName .. " (@" .. target.Name .. ")", target.UserId })
			end
		end
		return options
	end)
	action(peopleRow, "옆으로 이동", 2, 3, function()
		command("Visit", chosenPlayer())
	end)
	action(peopleRow, "옆으로 호출", 3, 3, function()
		command("Bring", chosenPlayer())
	end)
	local coord = row()
	local x, z = box(coord, "X (000~999)", 1, 3), box(coord, "Z (000~999)", 2, 3)
	action(coord, "좌표 이동", 3, 3, function()
		command("Grid", x.Text, z.Text)
	end)
	local place = row()
	local landmark = picker(place, "지점 목록", function()
		local options = {}
		for index, entry in cfg.Landmarks do
			table.insert(options, { entry[1], index })
		end
		return options
	end)
	action(place, "지점 이동", 2, 3, function()
		command("Landmark", landmark())
	end)
	local faction = row()
	for i, team in { { "군대", "Military" }, { "민간인", "Civilian" }, { "괴수", "Monster" } } do
		action(faction, team[1], i, 4, function()
			command("Faction", team[2])
		end)
	end
	action(faction, "즉시 부활", 4, 4, function()
		command("Respawn")
	end)
	local money = row()
	local points = box(money, "포인트", 1, 3)
	action(money, "지급", 2, 3, function()
		command("Points", points.Text)
	end)
	action(money, "모두 해금", 3, 3, function()
		command("Unlock")
	end)
	local restore = row()
	local resetPending = false
	local reset
	reset = action(restore, "해금 초기화", 1, 3, function()
		if not resetPending then
			resetPending = true
			reset.Text = "다시 눌러 초기화"
			task.delay(cfg.InfoInterval * 3, function()
				resetPending = false
				reset.Text = "해금 초기화"
			end)
			return
		end
		resetPending = false
		reset.Text = "해금 초기화"
		command("Reset")
	end)
	action(restore, "무적 전환", 2, 3, function()
		command("God")
	end)
	action(restore, "체력·차량 회복", 3, 3, function()
		command("Heal")
	end)
	local summon = row()
	local vehicleId = picker(summon, "차량 목록", function()
		local options = {}
		for _, id in Catalog.Order do
			if Vehicles.Info[id] and not Catalog.Items[id].EquipmentLegacy then
				local label = Config.Strings.Items[id]
				table.insert(options, { if type(label) == "table" then label.Name or id else id, id })
			end
		end
		return options
	end)
	action(summon, "무료 소환 전환", 2, 3, function()
		command("Free")
	end)
	action(summon, "선택 차량 소환", 3, 3, function()
		command("Summon", vehicleId())
	end)
	local target = row()
	action(target, "괴수 표적 생성", 1, 2, function()
		command("Target")
	end)
	action(target, "시험 표적 제거", 2, 2, function()
		command("ClearTargets")
	end)
	local time = row()
	local speed = box(time, "시간 배율", 1, 3)
	action(time, "시간 배율 적용", 2, 3, function()
		command("Speed", speed.Text)
	end)
	action(time, "주변 정리", 3, 3, function()
		command("Cleanup")
	end)
	local fit = row()
	action(fit, "장비 보정 시작/종료", 1, 3, function()
		showCalibration(calibration.toggle())
	end)
	action(fit, "외형 90° 회전", 2, 3, function()
		showCalibration(calibration.rotate())
	end)
	action(fit, "순회 모드", 3, 3, function()
		showCalibration(calibration.startTour())
	end)
	local reviewRow = row()
	for index, label in { "품질 검토", "후보 비교" } do
		action(reviewRow, label, index, 2, function()
			calibration.stop()
			comparing = index == 2
			showCalibration(quality.start(comparing))
		end)
	end

	for _, axis in axes do
		local rotationRow = row()
		for column, delta in
			{ cfg.Calibration.RotationStep, -cfg.Calibration.FineRotationStep, cfg.Calibration.FineRotationStep }
		do
			action(rotationRow, axis[2] .. " " .. string.format("%+d°", delta), column, 3, function()
				showCalibration(calibration.rotate(false, axis[1], delta))
			end)
		end
	end

	local fitTurret = row()
	action(fitTurret, "포탑 지정 시작/종료", 1, 3, function()
		showRigEditor(calibration.turret())
	end)
	action(fitTurret, "부품/회전 중심", 2, 3, function()
		showCalibration(calibration.turretMode())
	end)
	action(fitTurret, "다음 포탑 그룹", 3, 3, function()
		showCalibration(calibration.turretGroup())
	end)
	local rigPreview = row()
	action(rigPreview, "포탑 회전 미리보기", 1, 2, function()
		showCalibration(calibration.turretPreview())
	end)
	action(rigPreview, "포탑 보정 순회", 2, 2, function()
		showRigEditor(calibration.startTurretTour())
	end)
	local segments = require(script.Parent.Ui.KaijuSegments).new(player)
	local kaijuRow = row()
	action(kaijuRow, "괴수 부위 지정", 1, 2, function()
		showCalibration(segments.toggle())
	end)
	action(kaijuRow, "부위 보정값 저장", 2, 2, function()
		showCalibration(segments.save())
	end)
	local joints = require(script.Parent.Ui.KaijuJointEditor).new(player)
	local jointRow = row()
	action(jointRow, "괴수 관절 보정", 1, 2, function()
		showCalibration(joints.toggle())
	end)
	action(jointRow, "관절 보정 저장", 2, 2, function()
		showCalibration(joints.save())
	end)
	local jointMove = row()
	for i, control in
		{
			{ "←", "Left" },
			{ "→", "Right" },
			{ "앞", "Forward" },
			{ "뒤", "Back" },
			{ "위", "Up" },
			{ "아래", "Down" },
		}
	do
		action(jointMove, "관절 " .. control[1], i, 6, function()
			showCalibration(joints.move(control[2]))
		end)
	end
	local jointCut = row()
	action(jointCut, "절단 경계 −", 1, 2, function()
		showCalibration(joints.cut(-1))
	end)
	action(jointCut, "절단 경계 +", 2, 2, function()
		showCalibration(joints.cut(1))
	end)
	local fitSeats = row()
	action(fitSeats, "다음 좌석", 1, 1, function()
		showCalibration(calibration.seat())
	end)
	local gripMove = row()
	for i, control in
		{
			{ "←", "Left" },
			{ "→", "Right" },
			{ "앞", "Up" },
			{ "뒤", "Down" },
			{ "위", "PageUp" },
			{
				"아래",
				"PageDown",
			},
		}
	do
		action(gripMove, "손잡이 " .. control[1], i, 6, function()
			local moved, message = calibration.move(control[2])
			if moved then
				showCalibration(message)
			end
		end)
	end
	local fitSize = row()
	action(fitSize, "크기 줄이기", 1, 3, function()
		showCalibration(calibration.scale(-1))
	end)
	action(fitSize, "크기 키우기", 2, 3, function()
		showCalibration(calibration.scale(1))
	end)
	action(fitSize, "보정값 저장", 3, 3, function()
		showCalibration(calibration.save())
	end)

	local info = make("TextLabel", gui, {
		Name = "Info",
		Visible = false,
		BackgroundColor3 = Color3.fromRGB(25, 28, 35),
		TextColor3 = Color3.new(1, 1, 1),
		TextSize = 14,
		TextWrapped = true,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -8, 0.58, 0),
		Size = UDim2.fromOffset(180, 66),
	})
	local elapsed, frames, infoBusy = 0, 0, false
	local heartbeat
	local options = row()
	local setNameplates = Nameplates.new()
	local showNameplates = false
	local nameplateButton
	nameplateButton = action(options, "이름표 표시: 꺼짐", 2, 2, function()
		showNameplates = not showNameplates
		setNameplates(showNameplates)
		nameplateButton.Text = if showNameplates then "이름표 표시: 켜짐" else "이름표 표시: 꺼짐"
	end)
	action(options, "화면 정보 전환", 1, 2, function()
		info.Visible = not info.Visible
		if not info.Visible then
			heartbeat:Disconnect()
			return
		end
		elapsed, frames = 0, 0
		heartbeat = RunService.RenderStepped:Connect(function(dt)
			elapsed += dt
			frames += 1
			if elapsed < cfg.InfoInterval or infoBusy then
				return
			end
			local fps = frames / elapsed
			elapsed, frames = 0, 0
			infoBusy = true
			task.spawn(function()
				local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
				local mx, mz, count
				if root then
					mx, mz = Radar.mapCell(Config.Map.Size, Config.Radar.GridScale, root.Position.X, root.Position.Z)
					count = #workspace:GetPartBoundsInRadius(root.Position, cfg.CleanupRadius)
				end
				local ok, memory = Net.invokeServer("DevTools.Command", "Info")
				info.Text = string.format(
					"X %03d  Z %03d  |  %.0f FPS\n서버 %s MB  |  근처 파트 %d",
					mx or 0,
					mz or 0,
					fps,
					if ok then string.format("%.0f", memory) else "—",
					count or 0
				)
				infoBusy = false
			end)
		end)
	end)
end

function Panel.Start(ctx)
	Net.onClientEvent("DevTools.ClearDebris", function(center)
		ctx.Controllers.DebrisController.clearNear(center, cfg.CleanupRadius)
	end)
	local connection
	local function showWhenAllowed()
		if player:GetAttribute("DevToolsAllowed") == true then
			connection:Disconnect()
			openPanel()
		end
	end
	connection = player:GetAttributeChangedSignal("DevToolsAllowed"):Connect(showWhenAllowed)
	showWhenAllowed()
end

return Panel
