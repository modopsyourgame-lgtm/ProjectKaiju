--!nonstrict
-- Studio에서 업로드한 괴수 모델을 Rojo가 동기화할 개별 RBXM으로 저장한다.
local fs = require("@lune/fs")
local process = require("@lune/process")
local rb = require("@lune/roblox")
local serde = require("@lune/serde")
local designs = require("../src/shared/Data/KaijuDesign")
local limits = require("../src/shared/Config/KaijuAbilities").Segmentation
local geometry = require("../tools/equipment/lib/Geometry")

local file = process.args[1]
local dryRun = process.args[2] == "--dry-run"
assert(file and #process.args <= (if dryRun then 2 else 1), "lune run scripts/import_kaiju <Studio.rbxl> [--dry-run]")
local folder = "assets_raw/meshy/kaiju/prepared/"
local report = serde.decode("json", fs.readFile(folder .. "verification.json"))
local workspace = rb.deserializePlace(fs.readFile(file)):GetService("Workspace")

local function isUploaded(content)
	return content.Uri and content.Uri:match("^rbxassetid://%d+$") ~= nil
end

local function meshNames(id, counts)
	-- Studio reads glTF mesh names, which can differ from the Blender object names used for the rig.
	local glb = fs.readFile(folder .. id .. ".glb")
	local length = string.unpack("<I4", glb, 13)
	assert(glb:sub(1, 4) == "glTF" and glb:sub(17, 20) == "JSON", id .. ": GLB 헤더 오류")
	local doc = serde.decode("json", glb:sub(21, 20 + length))
	local names = {}
	for _, node in doc.nodes do
		if node.mesh ~= nil then
			local mesh = doc.meshes[node.mesh + 1]
			local triangles = counts[node.name]
			assert(
				triangles and triangles > 0 and triangles <= limits.MaxTriangles,
				id .. ": 삼각형 상한 확인 필요"
			)
			assert(mesh.name and not names[mesh.name], id .. ": 중복 메시 이름")
			names[mesh.name] = node.name
		end
	end
	return names
end

local function prepare(id, design, isVariant)
	local imported = workspace:FindFirstChild(id)
	assert(imported and imported:IsA("Model"), id .. ": Workspace에 업로드한 모델이 필요합니다")
	local names = meshNames(id, report[id].Triangles)
	local model = rb.Instance.new("Model")
	model.Name = id
	if isVariant then
		model:SetAttribute("KaijuVariantGeometry", true)
	end
	local parts = {}
	for _, source in geometry.parts(imported) do
		local name = names[source.Name]
		assert(
			name and source:IsA("MeshPart") and isUploaded(source.MeshContent),
			id .. ": 업로드 메시 불일치 " .. source.Name
		)
		names[source.Name] = nil
		local surface = source:FindFirstChildOfClass("SurfaceAppearance")
		assert(
			isUploaded(source.TextureContent) or (surface and isUploaded(surface.ColorMapContent)),
			id .. ": 업로드 색 텍스처 필요 " .. name
		)
		local part = source:Clone()
		for _, child in part:GetChildren() do
			if child:IsA("SurfaceAppearance") then
				child:ClearAllChildren()
			else
				child:Destroy()
			end
		end
		if design.Ability == "Emp" then
			-- 프리즘의 얇은 수평 고리와 중앙 수정. 나머지는 F8에서 부위를 확정할 수 있다.
			local nameMap = { Body = "Ring_1", Unassigned_4 = "Body" }
			name = nameMap[name] or (if name:match("^Wing_") then "Unassigned_" .. name else name)
		end
		part.Name = name
		part.Anchored, part.CanCollide, part.CanQuery, part.CanTouch = false, false, false, false
		part.Massless = true
		part.RenderFidelity = rb.Enum.RenderFidelity.Automatic
		part.CollisionFidelity = rb.Enum.CollisionFidelity.Hull
		part.Parent = model
		table.insert(parts, part)
	end
	assert(next(names) == nil, id .. ": Studio 사본에 빠진 메시가 있습니다")
	local low, high = geometry.bounds(parts, rb.CFrame.identity)
	local center = (low + high) / 2
	for _, part in parts do
		part.CFrame -= center
		part.PivotOffset = rb.CFrame.identity
	end
	local body = assert(model:FindFirstChild("Body"), id .. ": Body가 필요합니다")
	body.PivotOffset = body.CFrame:Inverse()
	model.PrimaryPart = body
	model.WorldPivotData = rb.CFrame.identity
	return rb.serializeModel({ model }), #parts
end

local pending = {}
for _, design in designs do
	local asset = design.Texture or design.Asset
	-- 일부 장비만 교체할 때에는 Studio 사본에 있는 모델만 적용한다.
	if workspace:FindFirstChild(asset) then
		local bytes, count = prepare(asset, design, design.Texture ~= nil)
		table.insert(pending, { Name = asset, Bytes = bytes, Parts = count })
	end
end
assert(#pending > 0, "Workspace에 등록 가능한 괴수 모델이 없습니다")
table.sort(pending, function(a, b)
	return a.Name < b.Name
end)
for _, result in pending do
	if not dryRun then
		fs.writeFile("models/" .. result.Name .. ".rbxm", result.Bytes)
	end
	print(result.Name, result.Parts)
end
