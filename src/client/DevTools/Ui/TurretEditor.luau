--!nonstrict
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Visual = require(Shared:WaitForChild("Util"):WaitForChild("EquipmentVisual"))
local Rig = require(Shared:WaitForChild("Util"):WaitForChild("EquipmentRig"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local RunService = game:GetService("RunService")
local settings = Config.Debug.DevTools.Calibration.Turret
local Selection = require(script.Parent:WaitForChild("TurretSelection"))
local Editor = {}
local function copy(value)
	if type(value) ~= "table" then
		return value
	end
	local result = {}
	for k, v in value do
		result[k] = copy(v)
	end
	return result
end
function Editor.new(template, original, follow, id, length, yaw, initial, roll, pitch, launcherMode)
	local janitor = Janitor.new()
	local holder = Instance.new("Model")
	holder.Name = "TurretCalibrationPreview"
	local anchor = Instance.new("Part")
	anchor.Name = "Origin"
	anchor.Transparency = 1
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanTouch = false
	anchor.CanQuery = false
	anchor.CFrame = follow.CFrame
	anchor.Parent = holder
	local floorY = original:GetAttribute("EquipmentFloorY")
	local skin = Visual.attach(
		template,
		holder,
		anchor,
		length,
		yaw,
		roll,
		pitch,
		floorY,
		original:GetAttribute("EquipmentVisualSize")
	)
	local stretch = skin:GetAttribute("EquipmentVisualStretch") or Vector3.one
	holder.Parent = workspace
	janitor:Add(holder)
	local hidden = {}
	for _, p in original:GetDescendants() do
		if p:IsA("BasePart") then
			hidden[p] = p.LocalTransparencyModifier
			p.LocalTransparencyModifier = 1
		end
	end
	janitor:Add(function()
		for p, value in hidden do
			if p.Parent then
				p.LocalTransparencyModifier = value
			end
		end
	end)
	-- 발사관 모드(D-391): 포신처럼 부품을 눌러 발사관을 지정한다(빨강). 포탑·회전축은 없다.
	local definition =
		copy(initial or (if launcherMode then { Groups = {} } else Rig.definition(id)) or { Groups = {} })
	local launcher = definition.Launcher or {}
	definition = { Groups = definition.Groups or {} }
	local parts = {}
	for _, p in skin:GetDescendants() do
		if p:IsA("BasePart") then
			p.CanQuery = true
			parts[p:GetAttribute(Config.EquipmentRig.PartAttribute)] = p
		end
	end
	local markers = {}
	for _, kind in if launcherMode then {} else { "Yaw", "Pitch" } do
		local marker = Instance.new("Part")
		marker.Name = kind .. "Pivot"
		marker.Shape = Enum.PartType.Ball
		marker.Size = Vector3.one * settings.PivotSize
		marker.Color = Color3.fromRGB(table.unpack(settings[kind .. "Color"]))
		marker.Anchored = true
		marker.CanCollide = false
		marker.CanTouch = false
		marker.CanQuery = false
		marker.Parent = holder
		markers[kind] = marker
	end
	local groupIndex, mode = 1, "Parts"
	local liveRig = nil
	local alive = true
	local function group()
		definition.Groups[groupIndex] = definition.Groups[groupIndex]
			or { Turret = {}, Barrel = {}, YawPivot = { 0, 0, 0 }, PitchPivot = { 0, 0, 0 } }
		return definition.Groups[groupIndex]
	end
	local function draw()
		for _, p in parts do
			Selection.paint(p, Color3.fromRGB(table.unpack(settings.BodyColor)))
		end
		if launcherMode then
			for _, partId in launcher do
				if parts[partId] then
					Selection.paint(parts[partId], Color3.fromRGB(table.unpack(settings.BarrelColor)))
				end
			end
			return
		end
		local g = group()
		for _, field in { "Turret", "Barrel" } do
			for _, partId in g[field] do
				if parts[partId] then
					Selection.paint(parts[partId], Color3.fromRGB(table.unpack(settings[field .. "Color"])))
				end
			end
		end
	end
	local api = {}
	function api:Status()
		if launcherMode then
			return string.format(
				"발사관 %d개 · 부품 클릭: 빨강=발사관 / 회색=차체(다시 누르면 해제)",
				#launcher
			)
		end
		return string.format(
			"포탑 %d · %s · 파랑=포탑 / 빨강=포신 / 회색=차체",
			groupIndex,
			if mode == "Parts"
				then "부품 클릭"
				elseif mode == "YawPivot" then "좌우 회전 중심 클릭"
				else "상하 회전 중심 클릭"
		)
	end
	local function stopRotation()
		if liveRig then
			liveRig:Destroy(true)
			liveRig = nil
		end
	end
	function api:Pick(partId, position)
		local part = parts[partId]
		if not part then
			return false
		end
		stopRotation()
		if launcherMode then
			local found = table.find(launcher, partId)
			if found then
				table.remove(launcher, found)
			else
				table.insert(launcher, partId)
			end
			draw()
			return true
		end
		local g = group()
		if mode == "Parts" then
			Selection.cycle(definition.Groups, groupIndex, partId)
		else
			local inverse = Visual.rotation(yaw, roll, pitch):Inverse()
			local fitted = anchor.CFrame:PointToObjectSpace(position)
				- Vector3.yAxis * (skin:GetAttribute("EquipmentVisualLift") or 0)
			local point = inverse:VectorToWorldSpace(fitted / stretch) / Rig.scale(id, length, yaw, roll, pitch)
			g[mode] = { point.X, point.Y, point.Z }
		end
		draw()
		return true
	end
	function api:Click(position)
		local camera = workspace.CurrentCamera
		if not camera then
			return
		end
		local ray = camera:ScreenPointToRay(position.X, position.Y)
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { skin }
		local hit = workspace:Raycast(ray.Origin, ray.Direction * settings.RayDistance, params)
		if hit then
			self:Pick(hit.Instance:GetAttribute(Config.EquipmentRig.PartAttribute), hit.Position)
		end
	end
	function api:NextMode()
		if launcherMode then
			return "발사관은 부품만 지정합니다"
		end
		stopRotation()
		mode = if mode == "Parts" then "YawPivot" elseif mode == "YawPivot" then "PitchPivot" else "Parts"
		return self:Status()
	end
	function api:NextGroup()
		if launcherMode then
			return "발사관은 하나만 지정합니다"
		end
		stopRotation()
		groupIndex = groupIndex % Config.EquipmentRig.MaxGroups + 1
		mode = "Parts"
		draw()
		return self:Status()
	end
	function api:Preview()
		if launcherMode then
			return "발사관은 회전 보기가 없습니다(게임에서 H 로 전개를 확인하세요)"
		end
		stopRotation()
		liveRig = Rig.attach(skin, anchor, id, length, yaw, self:Values(), roll, pitch)
		if liveRig then
			liveRig:Apply(settings.PreviewYaw, settings.PreviewPitch)
		end
		return "회전 미리보기 · 다음 클릭으로 원위치"
	end
	function api:Values()
		if launcherMode then
			return { Groups = {}, Launcher = copy(launcher) }
		end
		local result = { Groups = {} }
		for _, g in definition.Groups do
			if #g.Turret + #g.Barrel > 0 then
				table.insert(result.Groups, copy(g))
			end
		end
		return result
	end
	function api:Destroy()
		if not alive then
			return
		end
		alive = false
		stopRotation()
		janitor:Cleanup()
	end
	janitor:Add(RunService.RenderStepped:Connect(function()
		if not follow.Parent or not original.Parent then
			api:Destroy()
			return
		end
		anchor.CFrame = follow.CFrame
		if launcherMode then
			return
		end
		local g = group()
		local rotation = Visual.rotation(yaw, roll, pitch)
		for kind, marker in markers do
			local localPoint = rotation:VectorToWorldSpace(
				Vector3.new(table.unpack(g[kind .. "Pivot"])) * Rig.scale(id, length, yaw, roll, pitch)
			) * stretch
			marker.CFrame = anchor.CFrame
				* CFrame.new(localPoint + Vector3.yAxis * (skin:GetAttribute("EquipmentVisualLift") or 0))
		end
	end))
	draw()
	return api
end
return Editor
