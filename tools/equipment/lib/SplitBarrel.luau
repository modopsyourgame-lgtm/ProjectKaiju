--!nonstrict
-- 포탑·포신 분리 등록(D-389): Studio 에 올린 두 조각(Turret·Barrel)으로 외형 모델 파일의 합쳐진 부품을 바꾼다. Roblox 서비스를 쓰지 않는다(Lune 시험 가능).
-- 규칙: 원래 부품(partId)은 Turret 조각으로 바뀌고(같은 부품 ID 유지), Barrel 은 새 부품 ID(가장 큰 번호 + 1)를 받는다. 나머지 부품·색·재질·표면 속성은 원래 부품 복제본에서 그대로 온다.
-- 위치: 조각의 크기·중심 오프셋은 자르기 보고(split_report.json, 부품 좌표 기준)에서 온다. Studio 3D 가져오기는 GLB 를 StudioYaw(도)만큼 돌려 가져오므로(Config.EquipmentMeshyPreparation.StudioYaw) 그만큼 되돌린다.
local roblox = require("@lune/roblox")

local SplitBarrel = {}

local function nextPartId(model, attribute)
	local highest = 0
	for _, part in model:GetDescendants() do
		local id = part:GetAttribute(attribute)
		local number = if type(id) == "string" then tonumber(id:match("^p(%d+)$")) else nil
		if number then
			highest = math.max(highest, number)
		end
	end
	return string.format("p%03d", highest + 1)
end

-- 올린 메시 크기가 자르기 보고의 조각 크기와 같은지(배율·축 확인). 틀리면 이유 문자열, 맞으면 nil.
function SplitBarrel.sizeProblem(expected, actual, tolerance)
	for axis = 1, 3 do
		local want, got = expected[axis], actual[axis]
		if math.abs(got - want) > tolerance * math.max(want, got, 1e-6) then
			return string.format("축 %d 크기가 다름: 보고 %.3f, 올린 메시 %.3f", axis, want, got)
		end
	end
	return nil
end

-- model: 외형 모델(Instance), partId: 합쳐진 부품 ID, uploaded: { Turret = MeshPart, Barrel = MeshPart }
-- report: 자르기 보고 한 항목({ Pieces = { Turret = { Offset, Size }, Barrel = {...} } })
-- options: { PartAttribute, StudioYaw, SizeTolerance, CopyMesh = function(dst, src) }
-- 돌려주는 값: 새 포신 부품 ID. 문제가 있으면 error.
function SplitBarrel.apply(model, partId, uploaded, report, options)
	local attribute = options.PartAttribute
	local original
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part:GetAttribute(attribute) == partId then
			original = part
		end
	end
	assert(original, partId .. ": 모델에서 부품을 찾을 수 없음")
	assert(
		report and report.Pieces and report.Pieces.Turret and report.Pieces.Barrel,
		partId .. ": 자르기 보고에 조각 정보가 없음(자르기를 먼저 하세요)"
	)
	for _, name in { "Turret", "Barrel" } do
		assert(uploaded[name], partId .. ": 올린 모델에 " .. name .. " 메시가 없음")
		local size = uploaded[name].Size
		local problem =
			SplitBarrel.sizeProblem(report.Pieces[name].Size, { size.X, size.Y, size.Z }, options.SizeTolerance)
		assert(problem == nil, partId .. " " .. name .. ": " .. tostring(problem))
	end
	local newId = nextPartId(model, attribute)
	local ids = { Turret = partId, Barrel = newId }
	local parent = original.Parent
	local frame = original.CFrame
	local made = {}
	for _, name in { "Turret", "Barrel" } do
		local info = report.Pieces[name]
		local part = original:Clone()
		options.CopyMesh(part, uploaded[name])
		part.Size = uploaded[name].Size
		local center = frame:PointToWorldSpace(roblox.Vector3.new(info.Offset[1], info.Offset[2], info.Offset[3]))
		part.CFrame = roblox.CFrame.new(center)
			* (frame - frame.Position)
			* roblox.CFrame.Angles(0, -math.rad(options.StudioYaw), 0)
		part.Name = name .. "_1"
		part:SetAttribute(attribute, ids[name])
		made[name] = part
	end
	original:Destroy()
	for _, part in made do
		part.Parent = parent
	end
	local count = model:GetAttribute("EquipmentPartCount")
	if type(count) == "number" then
		model:SetAttribute("EquipmentPartCount", count + 1)
	end
	return newId
end

-- 통짜 메시를 둘로 나눈 조각 등록(발사관 분리): 올린 GLB 는 원래 등록된 GLB 와 같은 좌표계라 방향 보정이 없고, 크기는 원래 부품 크기에 맞춰 한 배율로 키운다.
-- report: { Center, Size, Pieces = { [이름] = { Offset, Size } } } (부품 좌표, 원본 GLB 단위). options.Names = { 첫째(원래 부품 ID 유지), 둘째(새 ID) }.
-- 올린 메시 크기 비율이 보고의 조각 크기 비율과 같아야 한다(배율은 상관없음).
function SplitBarrel.applyScaled(model, partId, uploaded, report, options)
	local attribute = options.PartAttribute
	local original
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part:GetAttribute(attribute) == partId then
			original = part
		end
	end
	assert(original, partId .. ": 모델에서 부품을 찾을 수 없음")
	assert(
		report and report.Pieces and report.Size,
		partId .. ": 자르기 보고에 조각 정보가 없음(자르기를 먼저 하세요)"
	)
	local first, second = options.Names[1], options.Names[2]
	for _, name in { first, second } do
		assert(report.Pieces[name], partId .. ": 자르기 보고에 " .. name .. " 가 없음")
		assert(uploaded[name], partId .. ": 올린 모델에 " .. name .. " 메시가 없음")
	end
	-- 원래 부품 크기 ÷ 보고 전체 크기 = 배율(세 축이 같아야 한다)
	local scale = original.Size.X / report.Size[1]
	local factors =
		{ original.Size.X / report.Size[1], original.Size.Y / report.Size[2], original.Size.Z / report.Size[3] }
	for axis = 1, 3 do
		assert(
			math.abs(factors[axis] - scale) <= options.SizeTolerance * scale,
			string.format(
				"%s: 원래 부품과 보고 크기의 배율이 축마다 다름(%.3f, %.3f, %.3f)",
				partId,
				factors[1],
				factors[2],
				factors[3]
			)
		)
	end
	for _, name in { first, second } do
		local size = uploaded[name].Size
		local expected = report.Pieces[name].Size
		local k = size.X / expected[1]
		for axis, value in { size.X, size.Y, size.Z } do
			assert(
				math.abs(value / expected[axis] - k) <= options.SizeTolerance * k,
				string.format("%s %s: 올린 메시 비율이 보고와 다름(축 %d)", partId, name, axis)
			)
		end
	end
	local newId = nextPartId(model, attribute)
	local ids = { [first] = partId, [second] = newId }
	local parent = original.Parent
	local frame = original.CFrame
	local made = {}
	for _, name in { first, second } do
		local info = report.Pieces[name]
		local part = original:Clone()
		options.CopyMesh(part, uploaded[name])
		part.Size = roblox.Vector3.new(info.Size[1] * scale, info.Size[2] * scale, info.Size[3] * scale)
		part.CFrame = roblox.CFrame.new(
			frame:PointToWorldSpace(
				roblox.Vector3.new(info.Offset[1] * scale, info.Offset[2] * scale, info.Offset[3] * scale)
			)
		) * (frame - frame.Position)
		part.Name = name .. "_1"
		part:SetAttribute(attribute, ids[name])
		made[name] = part
	end
	original:Destroy()
	for _, part in made do
		part.Parent = parent
	end
	local count = model:GetAttribute("EquipmentPartCount")
	if type(count) == "number" then
		model:SetAttribute("EquipmentPartCount", count + 1)
	end
	return newId
end

return SplitBarrel
