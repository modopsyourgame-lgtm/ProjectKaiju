--!strict
-- [Roblox · 서버 도우미] MapBuilder: 순수 파트 레코드 목록(Logic/MapBuildPlan.Result)을 Workspace.Map 아래 인스턴스로 만든다. 계약: docs/stages/stage-3b.md §3.8, 결정 D-072.
-- 서비스가 아니라 MapService 가 require 하는 도우미 모듈이다. 어디에 무엇을 놓을지는 MapBuildPlan 이 정했고, 여기서는 그대로 만들기만 한다(좌표·규칙 재계산 없음).
--
-- 규칙
--   · 폴더: result.Folders 순서대로(부모가 먼저) Instance.new("Folder"). 루트는 Workspace.Map(Names.Folder.Map).
--   · 파트: 에셋 ID 별로 ModelFactory.hasReal(asset)(실행 동안 캐시)가 거짓이면 단일 Part(Placeholder.buildPart), 참이면 ModelFactory.create 의 모델(크기 조정 없음, 모든 BasePart Anchored).
--     둘 다 Name = record.Name, 속성·태그 적용, Anchored = true, CanCollide·CastShadow 는 레코드 값.
--   · 배치: CFrame.new(Pos) * CFrame.Angles(0, rad(Yaw), 0). 원기둥은 Roblox 원기둥의 길이 축이 X 라서 * CFrame.Angles(0, 0, rad(90)) 를 더해 세운다.
--   · .Parent 는 모든 속성·속성값·태그를 정한 "마지막에" 지정한다(복제 전에 완성된 상태로 나가게).
--   · 배치 단위(Config.MapBuild.Parts.MaxPartsPerSlice)마다 env.Progress(done, total) 와 env.Slicer:step(배치 크기).
--
-- env(시험이 주입한다): {
--   workspace, Config, Names, Assets(get(id) → Spec), ModelFactory(hasReal·create), Placeholder(buildPart), CollectionService,
--   Slicer(step), Progress: (done, total) -> (), Log, Verbose: boolean? (Config.Debug.MapLogVerbose),
-- }

local MapBuilder = {}

export type Stats = {
	Seconds: number,
	Parts: number, -- 만든 파트(실제 모델이면 모델) 수 = 레코드 수
	Folders: number, -- Workspace.Map 루트를 제외한 폴더 수
	RealModels: number, -- 실제 모델로 만든 개수
}

local UPRIGHT_CYLINDER_DEGREES = 90 -- Roblox 원기둥(길이 축 X)을 세우는 Z 회전(도). 엔진 규약이라 게임플레이 수치가 아니다

local function standing(record: any): CFrame
	local placement = CFrame.new(record.Pos.x, record.Pos.y, record.Pos.z) * CFrame.Angles(0, math.rad(record.Yaw), 0)
	if record.Pitch ~= nil and record.Pitch ~= 0 then
		placement = placement * CFrame.Angles(math.rad(record.Pitch), 0, 0) -- 진행 방향 기울기(높이 지형의 도로·다리, D-377)
	end
	return placement
end

-- 이전 실행의 결과(Workspace.Map)를 지운다. 없으면 아무 일도 하지 않는다(멱등).
function MapBuilder.clear(env: any)
	local root = env.workspace:FindFirstChild(env.Names.Folder.Map)
	if root ~= nil then
		root:Destroy()
	end
end

-- 레코드의 속성·태그를 적용한다(Parent 지정 전에).
local function decorate(env: any, instance: Instance, record: any)
	if record.Attrs ~= nil then
		for name, value in record.Attrs do
			instance:SetAttribute(name, value)
		end
	end
	if record.Tags ~= nil then
		for _, tag in record.Tags do
			env.CollectionService:AddTag(instance, tag)
		end
	end
end

-- 실제 모델 경로: 복제한 모델을 배치만 한다(크기 조정 없음). 모든 BasePart 를 Anchored 로 하고 충돌·그림자는 레코드 값.
local function makeRealModel(env: any, record: any): Instance
	local model = env.ModelFactory.create(record.Asset)
	model.Name = record.Name
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			local part = descendant :: BasePart
			part.Anchored = true
			part.CanCollide = record.CanCollide
			part.CastShadow = record.CastShadow
		end
	end
	model:PivotTo(standing(record))
	decorate(env, model, record)
	return model
end

-- 플레이스홀더 경로: 단일 Part.
local function makePlaceholder(env: any, record: any, spec: any): Instance
	local debugConfig = env.Config.Debug
	local part = env.Placeholder.buildPart(record.Asset, spec, {
		Size = Vector3.new(record.Size.x, record.Size.y, record.Size.z),
		Label = record.Label,
		Labels = debugConfig.ShowPlaceholderLabels,
		LabelMaxDistance = debugConfig.PlaceholderLabelMaxDistance,
	})
	part.Name = record.Name
	part.Anchored = true
	part.CanCollide = record.CanCollide
	part.CastShadow = record.CastShadow
	local placement = standing(record)
	if spec.Shape == "Cylinder" then
		placement = placement * CFrame.Angles(0, 0, math.rad(UPRIGHT_CYLINDER_DEGREES))
	end
	part.CFrame = placement
	decorate(env, part, record)
	return part
end

-- result = MapBuildPlan.Result. 돌려주는 값은 통계. 오류는 그대로 올라간다(MapService 가 "Instances" 단계 실패로 처리).
function MapBuilder.build(env: any, result: any): Stats
	local startedAt = os.clock()
	MapBuilder.clear(env) -- 멱등: 다시 만들 때 같은 구조가 되게 이전 결과를 먼저 지운다

	local root = Instance.new("Folder")
	root.Name = env.Names.Folder.Map
	root.Parent = env.workspace

	-- 폴더: 경로("Buildings/Zone1")의 부모가 먼저 만들어져 있다(MapBuildPlan 이 보장).
	local folders: { [string]: Instance } = {}
	for _, path in result.Folders do
		local parentPath = string.match(path, "^(.*)/[^/]+$")
		local parent: Instance = root
		if parentPath ~= nil then
			local found = folders[parentPath]
			if found == nil then
				error(
					string.format(
						"MapBuilder: 폴더 '%s' 의 부모 '%s' 가 먼저 만들어지지 않았다",
						path,
						parentPath
					),
					0
				)
			end
			parent = found
		end
		local folder = Instance.new("Folder")
		folder.Name = string.match(path, "[^/]+$") :: string
		folder.Parent = parent
		folders[path] = folder
	end

	local records = result.Records
	local total = #records
	local batchSize = math.max(1, math.floor(env.Config.MapBuild.Parts.MaxPartsPerSlice))
	local realCache: { [string]: boolean } = {}
	local specCache: { [string]: any } = {}
	local realCount = 0
	local done = 0

	local first = 1
	while first <= total do
		local last = math.min(first + batchSize - 1, total)
		for index = first, last do
			local record = records[index]
			local parent = folders[record.Folder]
			if parent == nil then
				error(
					string.format(
						"MapBuilder: 레코드 '%s' 의 폴더 '%s' 가 Folders 에 없다",
						record.Name,
						record.Folder
					),
					0
				)
			end
			local asset: string = record.Asset
			local isReal = realCache[asset]
			if isReal == nil then
				isReal = env.ModelFactory.hasReal(asset)
				realCache[asset] = isReal
			end
			local instance: Instance
			if isReal then
				instance = makeRealModel(env, record)
				realCount += 1
			else
				local spec = specCache[asset]
				if spec == nil then
					spec = env.Assets.get(asset)
					specCache[asset] = spec
				end
				instance = makePlaceholder(env, record, spec)
			end
			instance.Parent = parent -- 마지막에
		end
		local count = last - first + 1
		done += count
		env.Progress(done, total)
		if env.Verbose then
			env.Log.debug("Map", "파트 %d~%d / %d 생성", first, last, total)
		end
		env.Slicer:step(count)
		first = last + 1
	end

	return { Seconds = os.clock() - startedAt, Parts = total, Folders = #result.Folders, RealModels = realCount }
end

return MapBuilder
