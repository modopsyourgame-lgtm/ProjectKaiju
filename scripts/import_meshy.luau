--!nonstrict
local fs = require("@lune/fs")
local process = require("@lune/process")
local rb = require("@lune/roblox")
local serde = require("@lune/serde")
local geometry = require("../tools/equipment/lib/Geometry")
local triangles = require("../tools/equipment/lib/MeshyGlb")
local equipment = require("../src/shared/Logic/Equipment")
local orientation = require("../src/shared/Logic/EquipmentOrientation")
local collision = require("../src/shared/Logic/EquipmentCollision")
local rig = require("../src/shared/Logic/EquipmentRig")
local cfg = require("../src/shared/Config/Equipment")
local orientationCfg = require("../src/shared/Config/EquipmentOrientation")
local collisionCfg = require("../src/shared/Config/EquipmentCollision")
local rigCfg = require("../src/shared/Config/EquipmentRig")
local targets = require("../src/shared/Data/EquipmentMeshyTargets")
local roster = require("../src/shared/Data/EquipmentRoster")
local registered = require("../src/shared/Data/EquipmentModels")
local dimensions = require("../src/shared/Config/EquipmentDimensions")
local lengths = require("../src/shared/Config/EquipmentMeshyLengths")
local preparation = require("../src/shared/Config/EquipmentMeshyPreparation")
local bases = require("../src/shared/Assets/Vehicles")
local placeholders = require("../src/shared/Config/MilitaryVehiclePlaceholders")

local raw = "assets_raw/meshy/"
local prepared = raw .. "prepared/"
local CFrame, Vector3 = rb.CFrame, rb.Vector3
local visualClasses = { Part = true, MeshPart = true, WedgePart = true, CornerWedgePart = true }

local function vector(v)
	return { v.X, v.Y, v.Z }
end

local function literal(value)
	if type(value) == "number" then
		return string.format("%.9g", value)
	elseif type(value) == "string" then
		return string.format("%q", value)
	end
	local entries = {}
	if #value > 0 then
		for _, item in value do
			table.insert(entries, literal(item))
		end
	else
		local keys = {}
		for key in value do
			table.insert(keys, key)
		end
		table.sort(keys)
		for _, key in keys do
			table.insert(entries, key .. " = " .. literal(value[key]))
		end
	end
	return "{ " .. table.concat(entries, ", ") .. " }"
end

local function preparedRig(joints)
	local turrets, barrels = {}, {}
	for _, part in joints do
		local n = part.Name:match("^Turret_(%d+)$")
		local b = part.Name:match("^Barrel_(%d+)$")
		if n then
			turrets[tonumber(n)] = part
		elseif b then
			barrels[tonumber(b)] = part
		end
	end
	local groups = {}
	for i = 1, rigCfg.MaxGroups do
		local t, b = turrets[i], barrels[i]
		if t and b then
			table.insert(groups, {
				Turret = { t.Id },
				Barrel = { b.Id },
				YawPivot = { (t.Lo[1] + t.Hi[1]) / 2, t.Lo[2], (t.Lo[3] + t.Hi[3]) / 2 },
				PitchPivot = { (b.Lo[1] + b.Hi[1]) / 2, (b.Lo[2] + b.Hi[2]) / 2, b.Hi[3] },
			})
		end
	end
	return { Groups = groups },
		if #groups > 0 then "전처리에서 분리한 포탑·포신" else "회전할 별도 파트 없음"
end

local function prepare(entry, file, metadata, triangleCount)
	local id = entry.Id
	local partCap = cfg.MaxParts[entry.Group] or cfg.MaxParts.Vehicle
	local triangleCap = cfg.MaxTriangles[entry.Group] or cfg.MaxTriangles.Vehicle
	assert(triangleCount <= triangleCap, id .. ": 삼각형 상한 초과")
	local roots = rb.deserializeModel(fs.readFile(file))
	assert(#roots == 1 and roots[1]:IsA("Model"), id .. ": 한 개의 Model로 묶어서 저장하세요")
	local model = rb.Instance.new("Model")
	model.Name = id
	local parts = {}
	for _, source in geometry.parts(roots[1]) do
		if source.Transparency >= 1 or source:IsA("Seat") or source:IsA("VehicleSeat") then
			continue
		end
		assert(visualClasses[source.ClassName], id .. ": 지원하지 않는 외형 파트 " .. source.ClassName)
		local part = source:Clone()
		for _, child in part:GetChildren() do
			assert(not child:IsA("DataModelMesh"), id .. ": Studio에서 MeshPart로 변환하세요")
			if not (source:IsA("MeshPart") and child:IsA("SurfaceAppearance")) then
				child:Destroy()
			else
				child:ClearAllChildren()
			end
		end
		for key in part:GetAttributes() do
			part:SetAttribute(key, nil)
		end
		for _, tag in part:GetTags() do
			part:RemoveTag(tag)
		end
		part.CanCollide, part.CanTouch, part.CanQuery = false, false, false
		part.Anchored, part.Massless = false, true
		part.PivotOffset = CFrame.identity
		if part:IsA("MeshPart") then
			assert(
				part.MeshContent.Uri and part.MeshContent.Uri:match("^rbxassetid://%d+$"),
				id .. ": 업로드된 메시 ID 필요"
			)
			part.RenderFidelity = rb.Enum.RenderFidelity.Automatic
		end
		part.Parent = model
		table.insert(parts, part)
	end
	assert(#parts > 0 and #parts <= partCap, id .. ": 외형 파트 수가 허용 범위를 벗어났습니다")
	local cues = {}
	for _, part in parts do
		local lo, hi = geometry.bounds({ part }, CFrame.identity)
		local name = part.Name:lower()
		table.insert(cues, {
			Lo = vector(lo),
			Hi = vector(hi),
			Glass = part.Material == rb.Enum.Material.Glass or part.Transparency > 0,
			Barrel = name:find("barrel", 1, true) ~= nil or name:find("muzzle", 1, true) ~= nil,
			Nose = name:find("nose", 1, true) ~= nil or name:find("radome", 1, true) ~= nil,
			Driver = name:find("driver", 1, true) ~= nil or name:find("windshield", 1, true) ~= nil,
		})
	end
	local detected, reason = orientation.infer(entry.Group, cues, orientationCfg)
	local yaw = metadata.Yaw or detected or 0
	assert(type(yaw) == "number" and yaw % 1 == 0 and math.abs(yaw) <= 360, id .. ": Yaw는 정수 각도입니다")
	local rotation = CFrame.Angles(0, math.rad(yaw), 0)
	local lo, hi = geometry.bounds(parts, rotation)
	local size, center = hi - lo, (hi + lo) / 2
	assert(size.X > 0 and size.Y > 0 and size.Z > 0 and size.Magnitude < math.huge, id .. ": 외형 경계 오류")
	local spec = bases[entry.Base] or placeholders[entry.Base]
	local meters = lengths[id] or dimensions.Length[id] or metadata.LengthMeters
	if not meters and entry.Group == "Radar" then
		-- 실물 구성이 특정되지 않은 레이더는 기존 기준 차체 길이를 유지한다.
		meters = cfg.Resize.Reference.Radar[3] * dimensions.ReferenceHeightMeters / dimensions.ReferenceHeightStuds
	end
	assert(
		type(meters) == "number" and meters > 0 and meters < math.huge,
		id .. ": JSON에 확인된 LengthMeters를 넣으세요"
	)
	local targetLength = equipment.lengthStuds({
		Length = { [id] = meters },
		ReferenceHeightMeters = dimensions.ReferenceHeightMeters,
		ReferenceHeightStuds = dimensions.ReferenceHeightStuds,
		ShipScale = dimensions.ShipScale,
	}, entry)
	local factor = targetLength / size.Z
	-- Studio reads the serialized optional property, not the runtime WorldPivot alias.
	model.WorldPivotData = CFrame.identity
	model:SetAttribute("EquipmentPartCount", #parts)
	local bounds, joints = {}, {}
	local unit = math.max(size.X, size.Z) * factor
	for index, part in parts do
		local rotated = rotation * part.CFrame
		part.CFrame = CFrame.new((rotated.Position - center) * factor) * rotated.Rotation
		part.Size *= factor
		local partId = string.format("p%03d", index)
		part:SetAttribute(rigCfg.PartAttribute, partId)
		local a, b = geometry.bounds({ part }, CFrame.identity)
		table.insert(bounds, { Lo = vector(a), Hi = vector(b) })
		table.insert(joints, { Id = partId, Name = part.Name, Lo = vector(a / unit), Hi = vector(b / unit) })
	end
	local fitted = size * factor
	local rigData = { Size = vector(fitted / unit), PartCount = #parts }
	if rigCfg.Groups[entry.Group] then
		local inferred, detail
		if metadata.Prepared then
			inferred, detail = preparedRig(joints)
		else
			inferred, detail = rig.infer(joints, collision.bounds(joints), rigCfg)
		end
		rigData.Groups, rigData.Reason = if inferred then inferred.Groups else {}, detail
		assert(rig.validate(rigData, rigCfg), id .. ": 포탑·포신 설정을 확인하세요")
		print(id, detail)
	end
	local result = {
		Entry = entry,
		Bytes = rb.serializeModel({ model }),
		Rig = rigData,
		Metrics = { Count = triangleCount, Source = "Import" },
	}
	if entry.Group ~= "Rifle" then
		local boxes = { { Size = Vector3.new(table.unpack(spec.Size)), CFrame = CFrame.identity } }
		for _, part in spec.Parts or {} do
			if part.Kind ~= "Attachment" then
				table.insert(boxes, {
					Size = Vector3.new(table.unpack(part.Size)),
					CFrame = CFrame.new(table.unpack(part.Offset)),
				})
			end
		end
		local baseLo, baseHi = geometry.bounds(boxes, CFrame.identity)
		result.Hull = {
			Center = vector((baseLo + baseHi) / 2),
			Scale = vector(fitted / (baseHi - baseLo)),
			Size = vector(fitted),
		}
		result.Collision =
			{ Source = "PartBounds", SourceSize = vector(fitted), Boxes = collision.partition(bounds, collisionCfg) }
	end
	print(
		id,
		triangleCount .. " 삼각형",
		#parts .. " 파트",
		if metadata.Yaw then "지정 각도" elseif detected then "자동 방향" else "Studio 방향 확인: " .. reason
	)
	return result
end

local selected, dryRun, studioPlace, replace
local index = 1
while index <= #process.args do
	local arg = process.args[index]
	if arg == "--dry-run" then
		dryRun = true
	elseif arg == "--replace" then
		replace = true
	elseif arg == "--studio-place" then
		index += 1
		studioPlace = assert(process.args[index], "Studio에서 저장한 .rbxl 경로가 필요합니다")
	else
		assert(
			not selected and targets[arg],
			"사용법: lune run scripts/import_meshy [장비ID] [--dry-run] [--replace] [--studio-place 경로]"
		)
		selected = arg
	end
	index += 1
end

if studioPlace then
	local workspace = rb.deserializePlace(fs.readFile(studioPlace)):GetService("Workspace")
	local models = {}
	for _, item in workspace:GetChildren() do
		local id = item.Name
		if targets[id] and (not selected or id == selected) and fs.isFile(prepared .. id .. ".glb") then
			assert(not models[id], id .. ": Workspace에 이름이 같은 모델이 두 개 이상입니다")
			if item:IsA("MeshPart") then
				local model = rb.Instance.new("Model")
				model.Name = id
				item:Clone().Parent = model
				item = model
			end
			assert(item:IsA("Model"), id .. ": Model 또는 MeshPart가 필요합니다")
			models[id] = rb.serializeModel({ item })
		end
	end
	for id in targets do
		if (not selected or id == selected) and fs.isFile(prepared .. id .. ".glb") then
			assert(models[id], id .. ": Workspace에서 Studio 가져오기 결과를 찾을 수 없습니다")
		end
	end
	for id, data in models do
		fs.writeFile(raw .. id .. ".rbxm", data)
	end
end

local updates, awaitingStudio = {}, false
for _, entry in roster do
	local id = entry.Id
	if not targets[id] or (selected and id ~= selected) then
		continue
	end
	local glb, rbxm, json = prepared .. id .. ".glb", raw .. id .. ".rbxm", raw .. id .. ".json"
	if not fs.isFile(glb) and not fs.isFile(rbxm) then
		continue
	end
	local metadata = if fs.isFile(json) then serde.decode("json", fs.readFile(json)) else {}
	if fs.isFile(glb) then
		metadata.Prepared = true
		metadata.Yaw = metadata.Yaw or preparation.StudioYaw
	end
	local count = if fs.isFile(glb) then triangles(fs.readFile(glb)) else metadata.Triangles
	assert(
		type(count) == "number" and count > 0 and count % 1 == 0,
		id .. ": 원본 GLB 또는 Studio 검증 삼각형 수 JSON이 필요합니다"
	)
	assert(count <= (cfg.MaxTriangles[entry.Group] or cfg.MaxTriangles.Vehicle), id .. ": 삼각형 상한 초과")
	if not fs.isFile(rbxm) then
		awaitingStudio = true
		print(id, "GLB 검증 통과. README의 Studio 절차로 같은 이름의 .rbxm을 저장하세요.")
	elseif registered[id] and not replace then
		print(id, "이미 적용됨")
	else
		table.insert(updates, prepare(entry, rbxm, metadata, count))
	end
end

if #updates == 0 or dryRun then
	print(string.format("검증된 RBXM %d개", #updates))
	if #updates == 0 and selected and not awaitingStudio and not registered[selected] then
		error("해당 장비의 입력 파일을 찾을 수 없습니다")
	end
	return
end

-- 전체 입력을 검증한 뒤 등록부와 판정 자료를 만든다.
local files = {}
local function insert(path, key, value, nested)
	local original = files[path] or fs.readFile(path)
	local marker = if nested then "\n\t},\n\tSources = {" else "\n}"
	local at = assert(if nested then original:find(marker, 1, true) else original:find("\n}%s*$"), path)
	local indent = if nested then "\t\t" else "\t"
	local entry = indent .. key .. " = " .. value .. ",\n"
	local first = original:find("\n" .. indent .. key .. " = ", 1, true)
	if first and first < at then
		local nextEntry = original:find("\n" .. indent .. "[%w]", first + 1)
		local following = math.min(nextEntry or at, at)
		files[path] = original:sub(1, first) .. entry .. original:sub(following + 1)
	else
		files[path] = original:sub(1, at) .. entry .. original:sub(at + 1)
	end
end
local references = "tools/equipment/triangle-reference.json"
local referenceData = serde.decode("json", fs.readFile(references))
for _, update in updates do
	local entry = update.Entry
	local id = entry.Id
	insert("src/shared/Data/EquipmentModels.luau", id, "true")
	insert("src/shared/Data/EquipmentRigs.luau", id, literal(update.Rig))
	if update.Hull then
		insert("src/shared/Config/EquipmentHulls.luau", id, literal(update.Hull), true)
		insert("src/shared/Config/EquipmentCollisionModels.luau", id, literal(update.Collision))
	end
	referenceData[id] = update.Metrics
	local folder = "assets/equipment/" .. entry.Group
	if not fs.isDir(folder) then
		fs.writeDir(folder)
	end
	files[folder .. "/" .. id .. ".rbxm"] = update.Bytes
end
files[references] = serde.encode("json", referenceData, true) .. "\n"
for path, contents in files do
	fs.writeFile(path, contents)
end
local executable = (process.env.USERPROFILE or process.env.HOME or "") .. "/.rokit/bin/stylua"
if process.os == "windows" then
	executable ..= ".exe"
end
local paths = {}
for path in files do
	if path:match("%.luau$") then
		table.insert(paths, path)
	end
end
local formatted = process.exec(if fs.isFile(executable) then executable else "stylua", paths)
assert(formatted.ok, formatted.stderr)
print(string.format("%d개 적용 완료. Studio에서 외형을 확인하세요.", #updates))
