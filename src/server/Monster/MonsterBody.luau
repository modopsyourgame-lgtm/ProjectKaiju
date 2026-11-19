--!strict
-- [Roblox · 서버] MonsterBody: ModelFactory 모델 → 괴수 몸(루트·Humanoid·태그·Attribute). 계약: docs/stages/stage-5a.md §3.8, 결정 D-109·D-111.
-- Services 폴더 밖이라 서비스로 자동 로드되지 않는다(MonsterService 가 읽어 쓴다). 3D 디자인은 만들지 않는다: 모양은 Assets/Monsters 의 회색 박스 + 이름표(ModelFactory)이고,
-- 여기서는 그 모델에 HumanoidRootPart 가 없으면 만들어 붙이고 Humanoid·충돌·태그·Attribute 를 설정할 뿐이다. 반환하는 Model 의 Parent 는 비어 있다(SpawnService 가 둔다).
-- 몸 크기는 측정값(measure)이라서 실제 모델로 교체돼도 HipHeight·스폰 높이 계산이 그대로 맞다. 모든 수치는 Config.Monster(Body·Camera).

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ModelFactory = require(Shared:WaitForChild("ModelFactory"))
local Names = require(Shared:WaitForChild("Names"))
local MonsterStats = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterStats"))
local Rig = require(Shared:WaitForChild("Logic"):WaitForChild("KaijuRig"))
local KaijuJoints = require(Shared:WaitForChild("Logic"):WaitForChild("KaijuJoints"))
local JointData = require(Shared:WaitForChild("Data"):WaitForChild("KaijuJoints"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

-- 관절 위치: 보정 데이터(Data/KaijuJoints, F8 "관절 보정" 결과)가 있으면 조각 중심에서 크기 비율로 정한 점, 없으면 PivotOffset(모델에 구워진 값), 그것도 없으면 이웃 조각 쪽 가장자리 근처
local function segmentPivot(monsterId: string, root: BasePart, parent: BasePart, part: BasePart): CFrame
	local calibrated = (JointData :: any)[monsterId]
	local fraction = if calibrated ~= nil then calibrated[part.Name] else nil
	if fraction ~= nil and parent ~= root then
		local offset = KaijuJoints.localOffset({ part.Size.X, part.Size.Y, part.Size.Z }, fraction)
		return CFrame.new(part.CFrame:PointToWorldSpace(Vector3.new(offset[1], offset[2], offset[3])))
			* root.CFrame.Rotation
	end
	if part.PivotOffset ~= CFrame.identity then
		return CFrame.new(part:GetPivot().Position) * root.CFrame.Rotation
	end
	if parent == root then
		return root.CFrame
	end
	local offset = part.CFrame:PointToObjectSpace(parent.Position)
	local reach = part.Size * Config.KaijuAbilities.Animation.HingeInset
	local localPivot = Vector3.new(
		math.clamp(offset.X, -reach.X, reach.X),
		math.clamp(offset.Y, -reach.Y, reach.Y),
		math.clamp(offset.Z, -reach.Z, reach.Z)
	)
	return CFrame.new(part.CFrame:PointToWorldSpace(localPivot)) * root.CFrame.Rotation
end

local function connectSegments(monsterId: string, model: Model, root: BasePart, body: BasePart?)
	if model:GetAttribute("IsPlaceholder") ~= false or body == nil or body == root then
		return
	end
	local segments: { [BasePart]: boolean } = {}
	local byName: { [string]: BasePart } = {}
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part ~= root then
			segments[part] = true
			byName[part.Name] = part
		end
	end
	for _, joint in model:GetDescendants() do
		if joint:IsA("WeldConstraint") or joint:IsA("JointInstance") then
			if segments[joint.Part0] or segments[joint.Part1] then
				joint:Destroy()
			end
		end
	end
	for part in segments do
		local kind = Rig.segment(part.Name)
		if part ~= body and not kind then
			local weld = Instance.new("WeldConstraint")
			weld.Part0, weld.Part1 = body, part
			weld.Parent = part
			continue
		end
		local parentName = Rig.parentName(part.Name)
		local parent = if part == body then root else (parentName and byName[parentName]) or body
		local pivot = if part == body or kind == "Ring"
			then CFrame.new(part:GetPivot().Position) * root.CFrame.Rotation
			else segmentPivot(monsterId, root, parent, part)
		local joint = Instance.new("Motor6D")
		joint.Name = "KaijuSegment"
		joint.Part0, joint.Part1 = parent, part
		joint.C0 = parent.CFrame:ToObjectSpace(pivot)
		joint.C1 = part.CFrame:ToObjectSpace(pivot)
		joint.Parent = part
	end
end

local MonsterBody = {}

export type Info = { Family: string, Habitat: string, Tier: number }

local ROOT_NAME = "HumanoidRootPart"
local LOG_TAG = "Monster"

-- 에셋 ID → 몸 측정에서 나온 기하(스폰 위치 공급자가 캐릭터를 만들기 전에 높이를 알아야 해서 따로 캐시한다)
local geometryCache: { [string]: MonsterStats.Geometry } = {}

local function rootOf(model: Model): BasePart?
	local found = model:FindFirstChild(ROOT_NAME)
	if found ~= nil and found:IsA("BasePart") then
		return found
	end
	return nil
end

-- 몸 높이·루트 높이·루트 아랫면이 몸 바닥보다 얼마나 위인가. 계산은 모델 경계 상자의 지역 좌표에서 한다(회전한 모델도 같은 값).
function MonsterBody.measure(model: Model): MonsterStats.Measure
	local root = rootOf(model) or model.PrimaryPart
	if root == nil then
		error("MonsterBody.measure: 모델에 HumanoidRootPart 도 PrimaryPart 도 없다", 2)
	end
	local boxCFrame, boxSize = model:GetBoundingBox()
	local rootCenterY = boxCFrame:ToObjectSpace(root.CFrame).Position.Y
	return {
		ModelHeight = boxSize.Y,
		RootHeight = root.Size.Y,
		RootBottomAboveModelBottom = rootCenterY - root.Size.Y / 2 + boxSize.Y / 2,
	}
end

-- 루트를 보장한다: 이미 있으면 그대로, 없으면 Body.DefaultRootSize 로 몸 중심에 만들어 몸에 WeldConstraint 로 붙인다.
local function ensureRoot(model: Model): BasePart
	local existing = rootOf(model)
	if existing ~= nil then
		return existing
	end
	local anchor = model.PrimaryPart
	if anchor == nil then
		anchor = model:FindFirstChildWhichIsA("BasePart", true)
	end
	if anchor == nil then
		error("MonsterBody: 모델에 BasePart 가 하나도 없다")
	end
	local size = Config.Monster.Body.DefaultRootSize
	local boxCFrame = model:GetBoundingBox()
	local root = Instance.new("Part")
	root.Name = ROOT_NAME
	root.Size = Vector3.new(size[1], size[2], size[3])
	root.CFrame = boxCFrame
	root.Parent = model
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = anchor
	weld.Part1 = root
	weld.Parent = root
	return root
end

-- 모든 BasePart 에 물리·태그 설정(루트와 몸을 구분한다)
local function configureParts(model: Model, root: BasePart)
	local body = Config.Monster.Body
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.Anchored = false
			descendant.CanQuery = true
			CollectionService:AddTag(descendant, Names.Tag.MonsterBody)
			if descendant == root then
				descendant.CanCollide = body.RootCanCollide
				descendant.Transparency = body.RootTransparency
			else
				descendant.CanCollide = body.BodyCanCollide
				descendant.Massless = body.BodyMassless
			end
		end
	end
end

local function configureHumanoid(model: Model, stats: MonsterStats.Stats, geometry: MonsterStats.Geometry): Humanoid
	local body = Config.Monster.Body
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		humanoid = Instance.new("Humanoid")
		humanoid.Name = "Humanoid"
		humanoid.Parent = model
	end
	local h = humanoid :: Humanoid
	h.HipHeight = geometry.HipHeight
	h.AutoRotate = body.AutoRotate
	h.RequiresNeck = body.RequiresNeck
	h.BreakJointsOnDeath = body.BreakJointsOnDeath
	h.UseJumpPower = body.UseJumpPower
	h.JumpPower = stats.JumpPower
	h.WalkSpeed = stats.WalkSpeed
	h.MaxHealth = stats.MaxHealth
	h.Health = stats.MaxHealth
	h.CameraOffset = Vector3.new(0, geometry.CameraOffsetY, 0)
	if body.ShowHumanoidName == false then
		h.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		h.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	end
	return h
end

local function configureAttributes(model: Model, monsterId: string, stats: MonsterStats.Stats, info: Info)
	local attr = Names.Attr
	model:SetAttribute(attr.MonsterId, monsterId)
	model:SetAttribute(attr.MonsterFamily, info.Family)
	model:SetAttribute(attr.MonsterHabitat, info.Habitat)
	model:SetAttribute(attr.MonsterTier, info.Tier)
	model:SetAttribute(attr.DetectionRange, stats.DetectionRange)
	model:SetAttribute(attr.MonsterAttackCooldown, stats.AttackCooldown)
	model:SetAttribute(attr.MonsterOffWater, false)
	model:SetAttribute(attr.MonsterAttackSeq, 0)
	CollectionService:AddTag(model, Names.Tag.Monster)
end

-- 괴수 몸을 만든다. 돌려주는 값: (부모 없는 Model, 기하). 에셋 오류 등으로 실패하면 (nil, nil) + 경고 로그(만들던 모델은 파괴한다).
function MonsterBody.create(monsterId: string, stats: MonsterStats.Stats, info: Info): (Model?, MonsterStats.Geometry?)
	local model: Model? = nil
	local ok, geometryOrError = pcall(function(): MonsterStats.Geometry
		local made = ModelFactory.create(monsterId)
		model = made
		if made:GetAttribute("IsPlaceholder") == false then
			made:SetAttribute(Names.Attr.MonsterBodySize, made:GetExtentsSize())
		end
		local namedBody = made:FindFirstChild("Body", true)
		local body = if namedBody and namedBody:IsA("BasePart")
			then namedBody
			else made.PrimaryPart or made:FindFirstChildWhichIsA("BasePart", true)
		local root = ensureRoot(made)
		made.PrimaryPart = root
		configureParts(made, root)
		connectSegments(monsterId, made, root, body)
		local geometry = MonsterStats.geometry(Config.Monster, MonsterBody.measure(made))
		configureHumanoid(made, stats, geometry)
		configureAttributes(made, monsterId, stats, info)
		return geometry
	end)
	if not ok then
		Log.warn(LOG_TAG, "%s 몸을 만들지 못했다: %s", tostring(monsterId), tostring(geometryOrError))
		if model ~= nil then
			(model :: Model):Destroy()
		end
		return nil, nil
	end
	return model, geometryOrError :: any
end

-- 괴수 ID 의 몸 기하(HipHeight·SpawnLift·CameraOffsetY)를 에셋 ID 별로 한 번만 재서 캐시한다(만든 임시 모델은 바로 파괴한다). 실패하면 nil + 경고.
-- 스폰 위치 공급자가 쓴다: 위치는 캐릭터를 만들기 전에 정해지므로 높이를 미리 알아야 한다.
function MonsterBody.geometryOf(monsterId: string): MonsterStats.Geometry?
	local cached = geometryCache[monsterId]
	if cached ~= nil then
		return cached
	end
	local probe: Model? = nil
	local ok, result = pcall(function(): MonsterStats.Geometry
		local made = ModelFactory.create(monsterId)
		probe = made
		local root = ensureRoot(made)
		made.PrimaryPart = root
		return MonsterStats.geometry(Config.Monster, MonsterBody.measure(made))
	end)
	if probe ~= nil then
		(probe :: Model):Destroy()
	end
	if not ok then
		Log.warn(LOG_TAG, "%s 몸을 재지 못했다: %s", tostring(monsterId), tostring(result))
		return nil
	end
	geometryCache[monsterId] = result :: any
	return result :: any
end

return MonsterBody
