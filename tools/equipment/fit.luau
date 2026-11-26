--!nonstrict
-- Lune: fit [output folder] [sanitized Studio place]. Source models
-- and the Studio place stay outside the shipped Rojo tree.
local fs = require("@lune/fs")
local rbx = require("@lune/roblox")
local serde = require("@lune/serde")
local Config = require("../../src/shared/Config/Equipment")
local Geometry = require("./lib/Geometry")
local fsProcess = require("@lune/process")
local Equipment = require("../../src/shared/Logic/Equipment")
local resize = Config.Resize
local dimensions = require("../../src/shared/Config/EquipmentDimensions")
local excludedMeshes = if fs.isFile("build/equipment-fit-mesh-failures.json")
	then serde.decode("json", fs.readFile("build/equipment-fit-mesh-failures.json"))
	else {}
local roster = require("../../src/shared/Data/EquipmentRoster")
local specs = table.clone(require("../../src/shared/Assets/Vehicles"))
for id, spec in require("../../src/shared/Config/MilitaryVehiclePlaceholders") do
	specs[id] = spec
end
specs.Wpn_Rifle_T1 = require("../../src/shared/Assets/Combat").Wpn_Rifle_T1

local Vector3, CFrame = rbx.Vector3, rbx.CFrame
local function vector(values)
	return Vector3.new(table.unpack(values))
end

local function components(v)
	return { v.X, v.Y, v.Z }
end

local function targetBounds(spec)
	local boxes = { { Size = vector(spec.Size), CFrame = CFrame.identity } }
	for _, part in spec.Parts or {} do
		if part.Kind ~= "Attachment" then
			table.insert(boxes, { Size = vector(part.Size), CFrame = CFrame.new(vector(part.Offset)) })
		end
	end
	return Geometry.bounds(boxes, CFrame.identity)
end

local function fit(parts, spec, entry, driver)
	local low, high = targetBounds(spec)
	local oldSize = high - low
	local reference = resize.Reference[entry.Group] or components(oldSize)
	local best = { Error = math.huge }
	local id = entry.Id
	local look = if driver then driver.CFrame.LookVector else nil
	local yawOverride = if look then math.deg(math.atan2(look.X, -look.Z)) else resize.YawById[id]
	local yaws = if yawOverride then { yawOverride } else { 0, 90 }
	for _, yaw in yaws do
		local rotation = CFrame.Angles(0, math.rad(yaw), 0)
		local sourceLow, sourceHigh = Geometry.bounds(parts, rotation)
		local size = sourceHigh - sourceLow
		local targetLength = Equipment.lengthStuds(dimensions, entry) or reference[3]
		local scale = if size.Z > 0 then targetLength / size.Z else nil
		local difference = if scale
			then math.abs(math.log(size.X / size.Z / (reference[1] / reference[3]))) + math.abs(
				math.log(size.Y / size.Z / (reference[2] / reference[3]))
			)
			else math.huge
		if
			(scale ~= nil and best.Scale == nil) or ((scale ~= nil) == (best.Scale ~= nil) and difference < best.Error)
		then
			best = {
				Error = difference,
				Scale = scale,
				Rotation = rotation,
				Yaw = yaw,
				Source = (sourceHigh + sourceLow) * 0.5,
				SourceSize = sourceHigh - sourceLow,
				OldSize = oldSize,
				OldCenter = (high + low) * 0.5,
				Reference = reference,
			}
		end
	end
	return best
end

local function seatPositions(spec, boxes, oldCenter, positionScale)
	local seats = {}
	for _, seat in spec.Parts or {} do
		if seat.Kind ~= "Seat" and seat.Kind ~= "VehicleSeat" then
			continue
		end
		local mapped = (vector(seat.Offset) - oldCenter) * positionScale
		local roof = nil
		for _, box in boxes do
			local low, high = box.Low, box.High
			if
				mapped.X >= low.X
				and mapped.X <= high.X
				and mapped.Z >= low.Z
				and mapped.Z <= high.Z
				and high.X - low.X >= seat.Size[1] * 0.5
				and high.Z - low.Z >= seat.Size[3] * 0.5
			then
				roof = if roof then math.max(roof, high.Y) else high.Y
			end
		end
		if roof then
			seats[seat.Name] = { mapped.X, roof - seat.Size[2] * 0.5, mapped.Z }
		end
	end
	return seats
end

local function windowRegions(boxes, size, id)
	local regions = {}
	for _, box in boxes do
		local aliases = resize.WindowNames[id]
		if box.Part.Name ~= "Window" and not (aliases and aliases[box.Part.Name]) then
			continue
		end
		local center = components((box.Low + box.High) * 0.5)
		local extents = components(box.High - box.Low)
		local half = components(size * 0.5)
		local axis = 1
		for i = 2, 3 do
			if half[i] - math.abs(center[i]) < half[axis] - math.abs(center[axis]) then
				axis = i
			end
		end
		center[axis] = if center[axis] >= 0 then half[axis] else -half[axis]
		extents[axis] = resize.WindowThickness
		table.insert(regions, { Offset = center, Size = extents })
	end
	return regions
end

local root = fsProcess.args[1] or "build/equipment-fit-preview"
fs.writeDir(root)
local place = rbx.deserializePlace(fs.readFile(fsProcess.args[2] or "build/EquipmentImport.rbxl"))
local states = assert(place:GetService("ServerStorage"):FindFirstChild("ImportedEquipment"), "Missing Studio import")
assert(states:GetAttribute("Done"), "Studio import is still running")
local originalResults = place:GetService("ServerStorage"):FindFirstChild("SlowImport")
local baseline = serde.decode("json", fs.readFile("build/equipment-export-result.json"))
local report = {}
local hulls = {}
local raw = place:GetService("ServerStorage"):FindFirstChild("LocalEquipment")
local seatsPath = "build/equipment-source-seats.json"
local captured = if fs.isFile(seatsPath) then serde.decode("json", fs.readFile(seatsPath)) else {}

local function originals(id, original)
	local seats = {}
	if original then
		for _, item in original:GetDescendants() do
			if item:IsA("Seat") or item:IsA("VehicleSeat") then
				table.insert(seats, { Name = item.Name, Class = item.ClassName, CFrame = item.CFrame })
			end
		end
	else
		for _, item in captured[id] or {} do
			table.insert(seats, { Name = item.Name, Class = item.Class, CFrame = CFrame.new(table.unpack(item.Frame)) })
		end
	end
	table.sort(seats, function(a, b)
		return a.Name < b.Name
	end)
	local driver, count = nil, 0
	for _, seat in seats do
		if seat.Class == "VehicleSeat" then
			driver = seat
			count += 1
		end
	end
	return seats, if count == 1 then driver else nil
end

local function fitSeats(spec, alignment, seats, driver, fallback)
	if not driver then
		return fallback, {}
	end
	local map, yawBySeat, nextPassenger = table.clone(fallback), {}, 1
	local passengers = {}
	for _, seat in seats do
		if seat ~= driver then
			table.insert(passengers, seat)
		end
	end
	for _, seat in spec.Parts or {} do
		local source
		if seat.Kind == "VehicleSeat" then
			source = driver
		elseif seat.Kind == "Seat" then
			source = passengers[nextPassenger]
			nextPassenger += 1
		end
		if source then
			local rotated = alignment.Rotation * source.CFrame
			local position = (rotated.Position - alignment.Source) * alignment.Scale
			local look = rotated.LookVector
			map[seat.Name] = components(position)
			yawBySeat[seat.Name] = math.deg(math.atan2(-look.X, -look.Z))
		end
	end
	return map, yawBySeat
end

local function alignToOriginal(model, original, id)
	for _, part in model:GetChildren() do
		local match
		for _, candidate in original:GetDescendants() do
			if
				candidate.ClassName == part.ClassName
				and candidate.Name == part.Name
				and (candidate.Size - part.Size).Magnitude < 0.001
			then
				if match then
					match = nil
					break
				end
				match = candidate
			end
		end
		if match then
			local restore = match.CFrame * part.CFrame:Inverse()
			for _, item in model:GetChildren() do
				item.CFrame = restore * item.CFrame
			end
			return
		end
	end
	error("Could not recover the orientation of " .. id)
end

for _, entry in roster do
	local state = states:FindFirstChild(entry.Id)
	if state and state:GetAttribute("Status") == "TimedOut" and originalResults then
		state = originalResults:FindFirstChild(entry.Id) or state
	end
	local result = if state then state:GetAttributes() else { Status = "RosterHold" }
	result.OriginalSize = nil
	report[entry.Id] = result
	local model = if state then state:FindFirstChild(entry.Id) else nil
	if result.MeshValidation == "Failed" or result.MeshValidation == "TimedOut" then
		result.Status = "MeshFailed"
	end
	if excludedMeshes[entry.Id] then
		result.Status = "MeshFailed"
		result.MeshDetails = excludedMeshes[entry.Id]
	end
	if baseline[entry.Id].Status ~= "Aspect" and baseline[entry.Id].Status ~= "Applied" then
		report[entry.Id] = baseline[entry.Id]
		continue
	end
	if result.Status ~= "Imported" or not model then
		continue
	end
	local directory = root .. "/" .. entry.Group
	fs.writeDir(directory)
	local target = directory .. "/" .. entry.Id .. ".rbxm"
	local original = raw:FindFirstChild(entry.Id)
	if original then
		alignToOriginal(model, original, entry.Id)
	end
	local parts = {}
	for _, part in model:GetChildren() do
		assert(part:IsA("BasePart") and not part:IsA("Seat") and not part:IsA("VehicleSeat"), "Invalid visual geometry")
		assert(
			not part.CanCollide and not part.CanTouch and not part.CanQuery and part.Massless and not part.Anchored,
			"Part must be visual only"
		)
		for _, child in part:GetChildren() do
			assert(child:IsA("SpecialMesh") and #child:GetChildren() == 0, "Unexpected visual part child")
			assert(
				child.MeshType ~= rbx.Enum.MeshType.FileMesh,
				"Convert FileMesh to MeshPart in Studio before fitting"
			)
		end
		if part:IsA("MeshPart") then
			assert(
				part.RenderFidelity == rbx.Enum.RenderFidelity.Automatic,
				"MeshPart must use Automatic RenderFidelity"
			)
		end
		local signBacking = entry.Id == "Eq_Launcher_10"
			and part.Name == "Part"
			and math.abs(part.Size.X - 2.5396788) < 0.001
		if signBacking then
			result.Decorations ..= "\nPart S-400 sign backing"
		end
		if part.Transparency >= 1 or signBacking then
			part:Destroy()
		else
			table.insert(parts, part)
		end
	end
	if #parts == 0 then
		result.Status = "NoVisual"
		continue
	end
	local limit = Config.MaxTriangles[entry.Group] or Config.MaxTriangles.Vehicle
	assert(result.Triangles <= limit, "Triangle limit exceeded")
	local originalSeats, driver = originals(entry.Id, original)
	result.OriginalSeatCount = #originalSeats
	result.SeatCalibrationNeeded = entry.Group ~= "Rifle" and driver == nil
	local alignment = fit(parts, assert(specs[entry.Base], "Missing base chassis"), entry, driver)
	result.AspectError = alignment.Error
	result.SourceSize = components(alignment.SourceSize)
	if not alignment.Scale then
		result.Status = "Aspect"
		continue
	end
	if entry.Id == "Eq_Launcher_07" or entry.Id == "Eq_Radar_04" then
		-- The source entries contain several vehicles and have no verified single hull.
		result.Status = "MultipleHulls"
		continue
	end
	local partLimit = Config.MaxParts[entry.Group] or Config.MaxParts.Vehicle
	local originalCount = #parts
	local removed, possible = Geometry.prune(parts, partLimit, Config.Decoration)
	if removed == nil then
		result.Status = "Parts"
		result.Minimum = possible
		result.Cap = partLimit
		continue
	end
	parts = Geometry.parts(model)
	local scale = alignment.Scale
	for _, part in parts do
		local rotated = alignment.Rotation * part.CFrame
		part.CFrame = CFrame.new((rotated.Position - alignment.Source) * scale) * rotated.Rotation
		part.Size *= scale
		for _, mesh in part:GetChildren() do
			mesh.Offset *= scale
			if mesh.MeshType == rbx.Enum.MeshType.FileMesh then
				mesh.Scale *= scale
			end
		end
	end
	model.WorldPivotData = CFrame.identity
	model:SetAttribute("EquipmentPartCount", #parts)
	local low, high = Geometry.bounds(parts, CFrame.identity)
	local size = high - low
	local fittedSize = components(size)
	local boxes = {}
	for _, part in parts do
		local partLow, partHigh = Geometry.bounds({ part }, CFrame.identity)
		table.insert(boxes, { Part = part, Low = partLow, High = partHigh })
	end
	local windows = windowRegions(boxes, size, entry.Id)
	result.Before = originalCount
	result.Removed = removed
	result.Reference = alignment.Reference
	result.FittedSize = fittedSize
	result.WindowCount = #windows
	if entry.Group ~= "Rifle" then
		local positionScale = size / alignment.OldSize
		local spec = specs[entry.Base]
		local seats, seatYaw = fitSeats(
			spec,
			alignment,
			originalSeats,
			driver,
			seatPositions(spec, boxes, alignment.OldCenter, positionScale)
		)
		hulls[entry.Id] = {
			Size = fittedSize,
			Center = components(alignment.OldCenter),
			Scale = components(positionScale),
			Seats = seats,
			SeatYaw = seatYaw,
			Windows = windows,
		}
	end
	fs.writeFile(target, rbx.serializeModel({ model }))
	result.Status = "Applied"
	result.Parts = #parts
	result.Yaw = alignment.Yaw
end
fs.writeFile("build/equipment-fit-result.json", serde.encode("json", report, true))
fs.writeFile("build/equipment-fit-hulls.json", serde.encode("json", hulls, true))
