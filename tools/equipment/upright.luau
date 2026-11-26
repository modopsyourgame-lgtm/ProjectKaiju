local fs = require("@lune/fs")
local r = require("@lune/roblox")
local serde = require("@lune/serde")
local process = require("@lune/process")
local G = require("./lib/Geometry")
local U = require("../../src/shared/Logic/EquipmentUpright")
local cfg = require("../../src/shared/Config/EquipmentImport")
local Equipment = require("../../src/shared/Logic/Equipment")
local dimensions = require("../../src/shared/Config/EquipmentDimensions")
local models = require("../../src/shared/Data/EquipmentModels")
local hulls = require("../../src/shared/Config/EquipmentHulls")
local sources =
	serde.decode("json", serde.decompress("gzip", fs.readFile("assets/equipment-analysis/source-frames.json.gz")))
local surfaces =
	serde.decode("json", serde.decompress("gzip", fs.readFile("assets/equipment-analysis/collision-surfaces.json.gz")))
local write = table.find(process.args, "--write") ~= nil
local function vec(v)
	return { v.X, v.Y, v.Z }
end
local function mesh(p)
	local ok, id = pcall(function()
		return p.MeshId
	end)
	if not ok then
		ok, id = pcall(function()
			return tostring(p.MeshContent):match("Uri=([^%)]+)")
		end)
	end
	return if ok then id or "" else ""
end
local function encode(value)
	if type(value) == "string" then
		return string.format("%q", value)
	end
	if type(value) == "number" then
		return string.format("%.9g", value)
	end
	local items = {}
	if #value > 0 then
		for _, v in value do
			table.insert(items, encode(v))
		end
	else
		local keys = {}
		for k in value do
			table.insert(keys, k)
		end
		table.sort(keys)
		for _, k in keys do
			table.insert(items, k .. " = " .. encode(value[k]))
		end
	end
	return "{ " .. table.concat(items, ", ") .. " }"
end
local report = {}
for _, entry in require("../../src/shared/Data/EquipmentRoster") do
	local rows = sources[entry.Id]
	if not rows or not models[entry.Id] then
		continue
	end
	local path = "assets/equipment/" .. entry.Group .. "/" .. entry.Id .. ".rbxm"
	local model = r.deserializeModel(fs.readFile(path))[1]
	local parts = G.parts(model)
	local votes = {}
	for _, p in parts do
		local choices = {}
		for _, raw in rows do
			if
				raw.Class ~= p.ClassName
				or raw.Name ~= p.Name
				or (p:IsA("MeshPart") and raw.Mesh ~= mesh(p))
				or not U.sameScale(vec(p.Size), raw.Size, cfg)
			then
				continue
			end
			table.insert(
				choices,
				vec((p.CFrame.Rotation * r.CFrame.new(table.unpack(raw.Frame)).Rotation:Inverse()).UpVector)
			)
		end
		local vote = U.consensus(choices, 1, cfg)
		if vote then
			table.insert(votes, vote)
		end
	end
	local up = U.consensus(votes, #parts, cfg)
	local row = {
		Name = entry.Name,
		Parts = #parts,
		Matches = #votes,
		Up = up,
		Status = if not up then "Ambiguous" elseif up[2] >= cfg.UpDotTolerance then "Upright" else "Rotated",
	}
	report[entry.Id] = row
	if row.Status == "Rotated" then
		local v = r.Vector3.new(table.unpack(up)).Unit
		local axis = v:Cross(r.Vector3.yAxis)
		if axis.Magnitude < cfg.ScaleTolerance then
			axis = r.Vector3.zAxis
		else
			axis = axis.Unit
		end
		local rotation = r.CFrame.fromAxisAngle(axis, math.acos(math.clamp(v.Y, -1, 1)))
		local low, high = G.bounds(parts, rotation)
		if high.X - low.X > high.Z - low.Z then
			rotation = r.CFrame.Angles(0, math.pi / 2, 0) * rotation
			low, high = G.bounds(parts, rotation)
		end
		local center = (low + high) / 2
		local factor = (Equipment.lengthStuds(dimensions, entry) or (high.Z - low.Z)) / (high.Z - low.Z)
		row.Rotation = { rotation:GetComponents() }
		row.Scale = factor
		for _, p in parts do
			local frame = rotation * p.CFrame
			p.CFrame = r.CFrame.new((frame.Position - center) * factor) * frame.Rotation
			p.Size *= factor
			for _, child in p:GetChildren() do
				if child:IsA("SpecialMesh") then
					child.Offset *= factor
					if child.MeshType == r.Enum.MeshType.FileMesh then
						child.Scale *= factor
					end
				end
			end
		end
		model.WorldPivotData = r.CFrame.identity
		low, high = G.bounds(parts, r.CFrame.identity)
		local size = high - low
		row.Size = vec(size)
		local old = hulls.Shapes[entry.Id]
		if old then
			local ratios = size / r.Vector3.new(table.unpack(old.Size))
			old.Size = vec(size)
			old.Scale = vec(r.Vector3.new(table.unpack(old.Scale)) * ratios)
			for name, position in old.Seats or {} do
				old.Seats[name] = vec(r.Vector3.new(table.unpack(position)) * ratios)
			end
			for _, window in old.Windows or {} do
				window.Offset = vec(r.Vector3.new(table.unpack(window.Offset)) * ratios)
				window.Size = vec(r.Vector3.new(table.unpack(window.Size)) * ratios)
			end
		end
		local sample = surfaces[entry.Id]
		if sample then
			for i, p in sample.Points do
				sample.Points[i] = vec((rotation * r.Vector3.new(table.unpack(p)) - center) * factor)
			end
			sample.Size = vec(size)
		end
		if write then
			fs.writeFile(path, r.serializeModel({ model }))
		end
		print(entry.Id, row.Status, row.Matches, row.Up)
	end
end
if write then
	fs.writeFile(
		"src/shared/Config/EquipmentHulls.luau",
		"--!strict\n-- 임시값: 보관 외형 경계. tools/equipment/fit 및 upright로 생성.\nreturn "
			.. encode(hulls)
			.. "\n"
	)
	fs.writeFile(
		"assets/equipment-analysis/collision-surfaces.json.gz",
		serde.compress("gzip", serde.encode("json", surfaces))
	)
	fs.writeFile("assets/equipment-analysis/upright-repair.json", serde.encode("json", report, true))
else
	fs.writeFile("build/upright-audit.json", serde.encode("json", report, true))
end
