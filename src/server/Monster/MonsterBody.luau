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
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))

local function connectSegments(model: Model, root: BasePart)
	if model:GetAttribute("IsPlaceholder") ~= false then
		return
	end
	local rig = require(Shared:WaitForChild("Logic"):WaitForChild("KaijuRig"))
	local segments = {}
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part ~= root and rig.segment(part.Name) then
			segments[part] = true
		end
	end
	for _, joint in model:GetDescendants() do
		if joint:IsA("WeldConstraint") or joint:IsA("JointInstance") then
			if segments[joint.Part0] or segments[joint.Part1] then
				joint:Destroy()
			end
		end
	end
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part ~= root then
			if segments[part] then
				local joint = Instance.new("Motor6D")
				joint.Name = "KaijuSegment"
				joint.Part0, joint.Part1 = root, part
				joint.C0 = root.CFrame:ToObjectSpace(part:GetPivot())
				joint.C1 = part.PivotOffset
				joint.Parent = part
			else
				local weld = Instance.new("WeldConstraint")
				weld.Part0, weld.Part1 = root, part
				weld.Parent = part
			end
		end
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
		local root = ensureRoot(made)
		made.PrimaryPart = root
		configureParts(made, root)
		connectSegments(made, root)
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
