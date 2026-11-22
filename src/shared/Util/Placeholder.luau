--!strict
-- [Roblox] 플레이스홀더 생성기: 명세(Spec)대로 회색 박스/원기둥 + 이름표(BillboardGui)를 만든다.
-- 명세에 없는 모양이나 디자인은 만들지 않는다. 실제 모델 교체 방법은 docs/ASSET_GUIDE.md 참고.
--
-- 만들어지는 구조:  Model(이름 = 에셋 ID, PrimaryPart = Body)
--   ├ Body (Part)  ── Nameplate(BillboardGui) / Attachment 들
--   └ Spec.Parts 에 적힌 하위 파트들(Body 에 WeldConstraint 로 고정)
-- 파트는 앵커되지 않은 상태로 반환한다(앵커/물리 설정은 호출한 쪽 책임).
-- 이름표: Spec.ShowLabel == false 인 에셋(건물·도로·나무처럼 수가 아주 많은 것)은 Options.Labels 와 무관하게 이름표를 만들지 않는다(생략하면 켜짐).
-- buildPart(3b, D-072): 맵 파트(수천 개)용 단일 Part. Model·Body 두 겹 대신 Part 하나로 만든다(자식 파트·Attachment 는 만들지 않는다).

local CollectionService = game:GetService("CollectionService")

local Shared = script.Parent.Parent
local AssetSpec = require(Shared:WaitForChild("Logic"):WaitForChild("AssetSpec"))
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))

type Spec = AssetSpec.Spec
type PartSpec = AssetSpec.PartSpec

export type Options = {
	Labels: boolean?, -- 이름표 표시(기본 true). Spec.ShowLabel == false 이면 이것과 상관없이 이름표 없음
	LabelMaxDistance: number?, -- 이름표가 보이는 최대 거리(studs)
}

-- buildPart 옵션
export type PartOptions = {
	Size: Vector3?, -- "세운 좌표계" 크기(x, 높이 y, z). 원기둥은 (지름, 높이, 지름). 생략하면 Spec.Size
	Label: string?, -- 이름표 글자(생략하면 Spec.Label)
	Labels: boolean?, -- 이름표 표시(기본 true). Spec.ShowLabel == false 이면 이것과 상관없이 이름표 없음
	LabelMaxDistance: number?,
}

local Placeholder = {}

local DEFAULT_COLOR = { 128, 128, 128 }
local DEFAULT_PART_SIZE = Vector3.new(2, 1, 2)
local LABEL_MARGIN = 3 -- 이름표를 몸체 위쪽에 띄우는 여유(studs)
local labelConfig = Config.Debug

local function toVector3(t: { number }): Vector3
	return Vector3.new(t[1], t[2], t[3])
end

local function toColor3(t: { number }?): Color3
	local c = t or DEFAULT_COLOR
	return Color3.fromRGB(c[1], c[2], c[3])
end

local function styleBase(part: BasePart, color: Color3)
	part.Color = color
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
end

-- 몸체. 원기둥은 Roblox 원기둥(X축이 길이)을 세워서 만들고, PivotOffset 으로 "세워진 좌표계"가 모델 기준이 되게 한다.
-- (그래서 model:PivotTo(CFrame.new(위치)) 만 해도 원기둥이 똑바로 선다.)
local function makeBody(spec: Spec): Part
	local body = Instance.new("Part")
	body.Name = "Body"
	styleBase(body, toColor3(spec.Color))
	if spec.Shape == "Cylinder" and spec.Axis == "Z" then
		-- D-399: 앞뒤(-Z)로 누운 원통(무기 발사관). Roblox 원통은 X 가 길이라 Y 로 90도 돌려 길이를 Z 에 맞추고, 피벗은 돌리지 않은 좌표계로 되돌린다.
		body.Shape = Enum.PartType.Cylinder
		body.Size = Vector3.new(spec.Size[3], spec.Size[2], spec.Size[1])
		body.CFrame = CFrame.Angles(0, math.rad(90), 0)
		body.PivotOffset = CFrame.Angles(0, -math.rad(90), 0)
	elseif spec.Shape == "Cylinder" then
		body.Shape = Enum.PartType.Cylinder
		body.Size = Vector3.new(spec.Size[2], spec.Size[1], spec.Size[3])
		body.CFrame = CFrame.Angles(0, 0, math.rad(90))
		body.PivotOffset = CFrame.Angles(0, 0, -math.rad(90))
	else
		body.Shape = Enum.PartType.Block
		body.Size = toVector3(spec.Size)
	end
	return body
end

local function makeNameplate(label: string, bodyHeight: number, maxDistance: number): BillboardGui
	local gui = Instance.new("BillboardGui")
	gui.Name = "Nameplate"
	gui.Enabled = false
	gui.Size = UDim2.fromOffset(table.unpack(labelConfig.PlaceholderLabelSize))
	gui.StudsOffsetWorldSpace = Vector3.new(0, bodyHeight / 2 + LABEL_MARGIN, 0)
	gui.AlwaysOnTop = false
	gui.MaxDistance = maxDistance
	gui.LightInfluence = 0
	CollectionService:AddTag(gui, Names.Tag.PlaceholderNameplate)

	local text = Instance.new("TextLabel")
	text.Name = "Text"
	text.Size = UDim2.fromScale(1, 1)
	text.BackgroundColor3 = Color3.new(0, 0, 0)
	text.BackgroundTransparency = 0.45
	text.TextColor3 = Color3.new(1, 1, 1)
	text.TextSize = labelConfig.PlaceholderLabelTextSize
	text.TextTruncate = Enum.TextTruncate.AtEnd
	text.Text = label
	text.Parent = gui
	return gui
end

local function addExtraPart(model: Model, body: Part, partSpec: PartSpec, labelOptions: Options)
	-- Offset 은 "세워진 좌표계(= 모델 피벗)" 기준이다.
	local worldCFrame = body:GetPivot() * CFrame.new(toVector3(partSpec.Offset))

	if partSpec.Kind == "Attachment" then
		local attachment = Instance.new("Attachment")
		attachment.Name = partSpec.Name
		attachment.CFrame = body.CFrame:ToObjectSpace(worldCFrame)
		attachment.Parent = body
		return
	end

	local part: BasePart
	if partSpec.Kind == "Seat" then
		part = Instance.new("Seat")
	elseif partSpec.Kind == "VehicleSeat" then
		part = Instance.new("VehicleSeat")
	else
		part = Instance.new("Part")
	end
	part.Name = partSpec.Name
	local partSize = if partSpec.Size then toVector3(partSpec.Size) else DEFAULT_PART_SIZE
	part.CFrame = worldCFrame * CFrame.Angles(0, math.rad(partSpec.Yaw or 0), 0)
	if partSpec.Shape == "Cylinder" and partSpec.Kind == "Part" then
		-- D-403: 세운 원통(Size = {지름, 높이, 지름}). Roblox 원통은 길이 축이 X 라서 크기를 (높이, 지름, 지름)으로 만들고 Z 로 90도 눕혀 세운다
		part.Shape = Enum.PartType.Cylinder
		part.Size = Vector3.new(partSize.Y, partSize.X, partSize.Z)
		part.CFrame = part.CFrame * CFrame.Angles(0, 0, math.rad(90))
	else
		part.Size = partSize
	end
	styleBase(part, toColor3(nil))
	if partSpec.CanCollide == false then
		part.CanCollide = false -- 7b: 항모 갑판 패드·표식(이륙·보행을 방해하지 않는 표시용 박스)
	end
	if partSpec.Label ~= nil and labelOptions.Labels ~= false then
		local nameplate = makeNameplate(
			partSpec.Label,
			part.Size.Y,
			labelOptions.LabelMaxDistance or labelConfig.PlaceholderLabelMaxDistance
		)
		nameplate.Adornee = part
		nameplate.Parent = part
	end
	part.Parent = model

	local weld = Instance.new("WeldConstraint")
	weld.Part0 = body
	weld.Part1 = part
	weld.Parent = part
end

function Placeholder.build(id: string, spec: Spec, options: Options?): Model
	local opts = options or {}
	local model = Instance.new("Model")
	model.Name = id

	local body = makeBody(spec)
	body.Parent = model
	model.PrimaryPart = body

	for _, partSpec in spec.Parts or {} do
		addExtraPart(model, body, partSpec, opts)
	end

	if opts.Labels ~= false and spec.ShowLabel ~= false then
		local nameplate =
			makeNameplate(spec.Label, spec.Size[2], opts.LabelMaxDistance or labelConfig.PlaceholderLabelMaxDistance)
		nameplate.Adornee = body
		nameplate.Parent = body
	end

	model:SetAttribute("AssetId", id)
	model:SetAttribute("IsPlaceholder", true)
	return model
end

-- 단일 Part 플레이스홀더(맵 건물·도로·나무·기지 구조물). Name = id, 부모 없음, 앵커·충돌·그림자·위치는 호출한 쪽(MapBuilder) 책임이다.
-- 원기둥은 Roblox 원기둥의 길이 축이 X 라서 Size = (높이, 지름, 지름) 으로 만든다. 세우는 회전(* CFrame.Angles(0, 0, rad(90)))은 배치하는 쪽이 한다.
function Placeholder.buildPart(id: string, spec: Spec, options: PartOptions?): Part
	local opts = options or {}
	local size = opts.Size or toVector3(spec.Size)

	local part = Instance.new("Part")
	part.Name = id
	styleBase(part, toColor3(spec.Color))
	if spec.Shape == "Cylinder" then
		part.Shape = Enum.PartType.Cylinder
		part.Size = Vector3.new(size.Y, size.X, size.Z)
	else
		part.Shape = Enum.PartType.Block
		part.Size = size
	end

	if opts.Labels ~= false and spec.ShowLabel ~= false then
		local nameplate = makeNameplate(
			opts.Label or spec.Label,
			size.Y,
			opts.LabelMaxDistance or labelConfig.PlaceholderLabelMaxDistance
		)
		nameplate.Adornee = part
		nameplate.Parent = part
	end
	return part
end

return Placeholder
