--!strict
-- [Roblox · 클라이언트] 위장막 칠하기 컨트롤러 (Priority 80, BuildController 79 뒤). 계약: docs/stages/stage-10b.md §3.9, 결정 D-275.
-- 사양: "위장막(길리슈트처럼 주변과 동화되어 보이게 하는 시각 효과만 있다. 차량 아래 지형·바닥 재질을 주기적으로 샘플링해 위장막 색과 재질을 맞춘다. 다른 게임 효과는 없다.)"
-- 하는 일: Tag.Vehicle 차량 Model 마다 서버가 쓴 Attribute(Attr.CamoColor·CamoMaterial, 그리고 Attr.VehicleMods 에 Mod_Camo)를 지켜보고, 셋이 다 맞으면 차체 파트(CamoSample.paintable)의 색·재질을
--          이 클라이언트에서만 바꾼다(서버 파트는 건드리지 않는다 — 복제되지 않는 로컬 변경). 새 색이 오면 Config.Mod.Camo.TweenSeconds 동안 CamoSample.lerpColor 로 부드럽게 옮긴다.
--          속성이 지워지거나(차량 해제·개조 없음) 차량이 사라지면 처음 기억해 둔 색·재질로 되돌린다. 스트리밍으로 나타난 차량도 같다(Tag 추가 시그널).
-- 하지 않는 일: 샘플링·색 결정(서버 ModService + Logic/CamoSample), 서버로 아무것도 보내지 않는다(입력·리모트 없음), 거치대(Attr AssetId 가 있는 하위 Model)와 좌석·장식 파트는 칠하지 않는다.
-- 알려진 한계: 이 클라이언트가 칠한 뒤에 스트리밍으로 늦게 도착한 파트는 다음 속성 갱신(서버가 색이 바뀔 때마다 쓴다) 때 칠해진다. 서버가 파트 색을 바꾸는 시각(체력 표시 등)은 칠한 색을 덮어쓸 수 있다(Studio 확인 필요, D-275).
-- 외부에 공개하는 함수는 없다(시험용 getState 만).
--
-- 수명주기: Init 에서 Tag 시그널·기존 차량 연결(대기·서버 통신 없음). Heartbeat 연결은 "색이 옮겨 가는 중인 차량이 있는 동안만" 하나이고 끝나면 끊는다. 연결은 전부 Janitor.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local CamoSample = require(Shared:WaitForChild("Logic"):WaitForChild("CamoSample"))
local ModRules = require(Shared:WaitForChild("Logic"):WaitForChild("ModRules"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type Color = CamoSample.Color

-- 칠하기 전 원래 모습(복원용)
type Original = { Color: Color3, Material: any }

type Entry = {
	Model: Model,
	Janitor: Janitor.Janitor,
	Originals: { [BasePart]: Original }, -- 지금 칠해 둔 파트의 원래 색·재질
	Starts: { [BasePart]: Color }, -- 보간 시작 색(0~255)
	Target: Color?, -- 지금 칠하는 목표 색(0~255). nil 이면 칠하지 않은 상태
	Material: string?, -- 지금 적용한 재질 이름
	Elapsed: number, -- 보간 경과 시간(초)
	Tweening: boolean,
}

type State = {
	player: Player,
	janitor: Janitor.Janitor,
	tweenSeconds: number,
	maxIdLength: number,
	entries: { [Model]: Entry },
	tweeningCount: number,
	heartbeat: RBXScriptConnection?,
	destroyed: boolean,
}

local state: State? = nil

-- 칠하지 않을 파트 이름 표(거치대·이름표 파트는 이름이 아니라 구조로 거른다 — 아래 isMountPart). 이름으로 거를 것이 생기면 여기에 둔다.
local SKIP_NAMES: { [string]: boolean } = {}

----------------------------------------------------------------------
-- 읽기 도우미
----------------------------------------------------------------------

-- Color3(0~1) → { r, g, b }(0~255)
local function toColor(value: Color3): Color
	return { r = value.R * 255, g = value.G * 255, b = value.B * 255 }
end

-- { r, g, b }(0~255) → Color3
local function fromColor(value: Color): Color3
	return Color3.new(value.r / 255, value.g / 255, value.b / 255)
end

-- 차량 Model 밑에서 거치대(Attr AssetId 가 있는 하위 Model) 안의 파트인가. 거치대는 칠하지 않는다(서버가 붙인 장식).
local function isMountPart(model: Model, part: Instance): boolean
	local current = part.Parent
	while current ~= nil and current ~= model do
		if current:IsA("Model") and current:GetAttribute("AssetId") ~= nil then
			return true
		end
		current = current.Parent
	end
	return false
end

-- 지금 이 차량에 칠해야 하는 목표 (색, 재질 이름). 속성이 모자라거나 Mod_Camo 가 없으면 nil.
local function wantedPaint(s: State, model: Model): (Color?, string?)
	local colorValue = model:GetAttribute(Names.Attr.CamoColor)
	local materialValue = model:GetAttribute(Names.Attr.CamoMaterial)
	if typeof(colorValue) ~= "Color3" or not Validate.string(materialValue, nil, 1) then
		return nil, nil
	end
	local mods = ModRules.parseModsAttr(model:GetAttribute(Names.Attr.VehicleMods), s.maxIdLength)
	if mods[Names.Item.Mod_Camo] ~= true then
		return nil, nil
	end
	return toColor(colorValue :: Color3), materialValue :: string
end

-- 재질 이름 → Enum.Material 항목. 모르는 이름이면 nil(서버가 허용 표의 키만 보내지만 방어한다).
local function materialOf(name: string): any
	local ok, item = pcall(function()
		return (Enum.Material :: any)[name]
	end)
	if ok then
		return item
	end
	return nil
end

----------------------------------------------------------------------
-- 칠하기·복원
----------------------------------------------------------------------

local syncHeartbeat: (s: State) -> ()

local function setTweening(s: State, entry: Entry, tweening: boolean)
	if entry.Tweening == tweening then
		return
	end
	entry.Tweening = tweening
	s.tweeningCount += if tweening then 1 else -1
	syncHeartbeat(s)
end

-- 원래 색·재질로 되돌린다(칠한 것이 없으면 아무 일도 없다).
local function restore(s: State, entry: Entry)
	setTweening(s, entry, false)
	for part, original in entry.Originals do
		part.Color = original.Color
		part.Material = original.Material
	end
	table.clear(entry.Originals)
	table.clear(entry.Starts)
	entry.Target = nil
	entry.Material = nil
	entry.Elapsed = 0
end

-- 목표 색을 현재 칠한 파트들에 적용한다(보간 중이면 현재 색에서 다시 시작).
local function paint(s: State, entry: Entry, target: Color, materialName: string)
	local material = materialOf(materialName)
	local parts: { BasePart } = {}
	for _, descendant in entry.Model:GetDescendants() do
		if
			descendant:IsA("BasePart")
			and CamoSample.paintable(descendant.Name, descendant.ClassName, SKIP_NAMES)
			and not isMountPart(entry.Model, descendant)
		then
			table.insert(parts, descendant)
		end
	end
	for _, part in parts do
		if entry.Originals[part] == nil then
			entry.Originals[part] = { Color = part.Color, Material = part.Material }
		end
		entry.Starts[part] = toColor(part.Color) -- 지금 보이는 색에서 시작
		if material ~= nil and part.Material ~= material then
			part.Material = material -- 재질은 바로 바꾼다(보간 대상이 아니다)
		end
	end
	entry.Target = target
	entry.Material = materialName
	entry.Elapsed = 0
	if s.tweenSeconds <= 0 then
		for part in entry.Starts do
			part.Color = fromColor(target)
		end
		setTweening(s, entry, false)
	else
		setTweening(s, entry, true)
	end
end

-- 속성을 읽어 칠하거나 되돌린다. 같은 목표를 다시 받으면 아무 일도 하지 않는다(서버가 쓴 값이 안 바뀌었으면 오지도 않는다).
local function evaluate(s: State, entry: Entry)
	if s.destroyed then
		return
	end
	local target, materialName = wantedPaint(s, entry.Model)
	if target == nil or materialName == nil then
		restore(s, entry)
		return
	end
	local current = entry.Target
	if
		current ~= nil
		and entry.Material == materialName
		and current.r == target.r
		and current.g == target.g
		and current.b == target.b
	then
		return
	end
	paint(s, entry, target, materialName)
end

----------------------------------------------------------------------
-- Heartbeat 보간(색이 옮겨 가는 차량이 있는 동안만)
----------------------------------------------------------------------

local function stepTween(s: State, entry: Entry, dt: number)
	local target = entry.Target
	if target == nil then
		setTweening(s, entry, false)
		return
	end
	entry.Elapsed += dt
	local alpha = if s.tweenSeconds > 0 then math.min(1, entry.Elapsed / s.tweenSeconds) else 1
	for part, start in entry.Starts do
		part.Color = fromColor(CamoSample.lerpColor(start, target, alpha))
	end
	if alpha >= 1 then
		setTweening(s, entry, false)
	end
end

local function onHeartbeat(s: State, dt: number)
	if s.destroyed then
		return
	end
	for _, entry in s.entries do
		if entry.Tweening then
			stepTween(s, entry, dt)
		end
	end
end

syncHeartbeat = function(s: State)
	if s.destroyed or s.tweeningCount <= 0 then
		local connection = s.heartbeat
		if connection ~= nil then
			s.heartbeat = nil
			connection:Disconnect()
		end
		return
	end
	if s.heartbeat == nil then
		s.heartbeat = RunService.Heartbeat:Connect(function(dt: number)
			onHeartbeat(s, dt)
		end)
	end
end

----------------------------------------------------------------------
-- 차량 연결·해제
----------------------------------------------------------------------

local function unbindVehicle(s: State, model: Instance)
	local entry = s.entries[model :: Model]
	if entry == nil then
		return
	end
	s.entries[model :: Model] = nil
	restore(s, entry)
	entry.Janitor:Cleanup()
end

local function bindVehicle(s: State, instance: Instance)
	if s.destroyed or not instance:IsA("Model") or s.entries[instance] ~= nil then
		return
	end
	local model = instance :: Model
	local entry: Entry = {
		Model = model,
		Janitor = Janitor.new(),
		Originals = {},
		Starts = {},
		Target = nil,
		Material = nil,
		Elapsed = 0,
		Tweening = false,
	}
	s.entries[model] = entry
	for _, attribute in { Names.Attr.CamoColor, Names.Attr.CamoMaterial, Names.Attr.VehicleMods } do
		entry.Janitor:Add(model:GetAttributeChangedSignal(attribute):Connect(function()
			evaluate(s, entry)
		end))
	end
	entry.Janitor:Add(model.Destroying:Connect(function()
		unbindVehicle(s, model)
	end))
	evaluate(s, entry)
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	for model in table.clone(s.entries) do
		unbindVehicle(s, model)
	end
	s.destroyed = true
	syncHeartbeat(s)
	s.janitor:Cleanup()
end

local CamoController = {
	Name = "CamoController",
	Priority = 80,
}

function CamoController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "CamoController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local camo: any = if type(config.Mod) == "table" then config.Mod.Camo else nil
	local client: any = if type(config.Mod) == "table" then config.Mod.Client else nil
	assert(
		type(camo) == "table" and Validate.number(camo.TweenSeconds, 0),
		"CamoController: Config.Mod.Camo.TweenSeconds 는 0 이상의 숫자여야 한다"
	)
	assert(
		type(client) == "table" and Validate.number(client.MaxIdLength, 1),
		"CamoController: Config.Mod.Client.MaxIdLength 가 없다"
	)

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		tweenSeconds = camo.TweenSeconds,
		maxIdLength = client.MaxIdLength,
		entries = {},
		tweeningCount = 0,
		heartbeat = nil,
		destroyed = false,
	}
	state = s

	-- 차량(Tag.Vehicle)마다 속성을 지켜본다. 스트리밍으로 나타나고 사라지는 차량도 같은 시그널로 들어온다.
	s.janitor:Add(CollectionService:GetInstanceAddedSignal(Names.Tag.Vehicle):Connect(function(instance: Instance)
		bindVehicle(s, instance)
	end))
	s.janitor:Add(CollectionService:GetInstanceRemovedSignal(Names.Tag.Vehicle):Connect(function(instance: Instance)
		unbindVehicle(s, instance)
	end))
	for _, instance in CollectionService:GetTagged(Names.Tag.Vehicle) do
		bindVehicle(s, instance)
	end
	s.janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))
end

function CamoController.Start(_ctx: Context) end

-- 시험·점검용 읽기 전용 접근
function CamoController.getState(): { Vehicles: number, Painted: number, Tweening: number, Ticking: boolean }?
	local s = state
	if s == nil then
		return nil
	end
	local vehicles, painted = 0, 0
	for _, entry in s.entries do
		vehicles += 1
		if entry.Target ~= nil then
			painted += 1
		end
	end
	return { Vehicles = vehicles, Painted = painted, Tweening = s.tweeningCount, Ticking = s.heartbeat ~= nil }
end

return CamoController
