--!nonstrict
-- [도구 라이브러리, Lune] 게시용 장소 파일 만들기·검사(D-412). scripts/build_release 가 쓰고, tests/unit/tools/release_place.spec 이 시험한다.
--
-- 왜: 구운 장소 파일(build/ProjectKaiju.baked.rbxl)은 굽던 때의 옛 스크립트를 담고 있어서, 사람이 Studio 에서 열어 Rojo 로 동기화하는 것을 빠뜨리면
-- 옛 스크립트가 게시된다(D-409~D-411 을 고친 뒤 이 위험이 드러났다). 그래서 "지금 소스로 새로 만든 장소 파일(rojo build)"에 "구운 파일의 지형 데이터와 열쇠"만 옮겨
-- 게시용 파일을 한 번에 만든다. 지형은 다시 굽지 않는다.
--
-- 순서가 계약이다: 구운 파일 확인(checkBaked) → 지형 옮기기(mergeTerrain) → 결과 검사(verify).
-- 이 모듈은 Studio 를 쓰지 않는다(Lune 의 roblox 라이브러리로 장소 파일을 읽고 쓴다).

local fs = require("@lune/fs")
local serde = require("@lune/serde")

local ReleasePlace = {}

-- 구운 파일에서 새 파일로 옮기는 Workspace 속성(굽기 요청 속성 KaijuBakeRequest 는 옮기지 않는다)
ReleasePlace.CARRIED_ATTRIBUTES = { "MapPlanHash", "TerrainBakeKey" }
ReleasePlace.MIN_TERRAIN_BYTES = 1000000 -- Terrain.SmoothGrid 가 이보다 작으면 지형이 안 구워진 것(scripts/bake_map 과 같다)

local function sha256(text: string): string
	return serde.hash("sha256", text)
end

local function terrainOf(place: any): any
	return place:GetService("Workspace"):FindFirstChildOfClass("Terrain")
end

----------------------------------------------------------------------
-- 구운 파일 읽기·확인
----------------------------------------------------------------------

-- 장소 파일의 지형 사실을 모은다. place = roblox.deserializePlace 결과. Terrain 이 없으면 nil.
function ReleasePlace.terrainInfo(place: any): any?
	local workspace = place:GetService("Workspace")
	local terrain = terrainOf(place)
	if terrain == nil then
		return nil
	end
	local smooth = terrain.SmoothGrid
	local physics = terrain.PhysicsGrid
	return {
		PlanHash = workspace:GetAttribute("MapPlanHash"),
		BakeKey = workspace:GetAttribute("TerrainBakeKey"),
		Request = workspace:GetAttribute("KaijuBakeRequest"),
		SmoothGridBytes = if type(smooth) == "string" then #smooth else 0,
		PhysicsGridBytes = if type(physics) == "string" then #physics else 0,
		SmoothGridSha256 = if type(smooth) == "string" then sha256(smooth) else "",
		PhysicsGridSha256 = if type(physics) == "string" then sha256(physics) else "",
	}
end

-- 구운 파일이 지금 소스·manifest 와 맞는지 본다. info = terrainInfo 결과, current = TerrainBakeData.compute 결과(PlanHash·BakeKey), manifest = baked/terrain.manifest.json 내용.
-- 반환: 문제 문장 목록(비어 있으면 통과). 문제가 있으면 다시 구워야 한다.
function ReleasePlace.checkBaked(info: any?, current: any, manifest: any?): { string }
	local problems = {}
	if info == nil then
		table.insert(problems, "구운 장소 파일에 Terrain 이 없다")
		return problems
	end
	if info.SmoothGridBytes < ReleasePlace.MIN_TERRAIN_BYTES then
		table.insert(problems, "Terrain 데이터가 비어 있거나 너무 작다(지형이 구워지지 않았다)")
	end
	if info.Request ~= nil then
		table.insert(
			problems,
			"굽기 요청 속성(KaijuBakeRequest)이 남아 있다(굽기가 끝나지 않은 파일이다)"
		)
	end
	if info.PlanHash ~= current.PlanHash then
		table.insert(
			problems,
			string.format(
				"구운 파일의 계획 해시(%s)가 지금 소스의 계획 해시(%s)와 다르다(맵 설정이 바뀐 뒤 안 구웠다)",
				tostring(info.PlanHash),
				tostring(current.PlanHash)
			)
		)
	end
	if info.BakeKey ~= current.BakeKey then
		table.insert(
			problems,
			string.format(
				"구운 파일의 열쇠(%s)가 지금 소스의 열쇠(%s)와 다르다(지형 설정이 바뀐 뒤 안 구웠다)",
				tostring(info.BakeKey),
				tostring(current.BakeKey)
			)
		)
	end
	if manifest == nil then
		table.insert(problems, "baked/terrain.manifest.json 이 없다")
		return problems
	end
	-- manifest 가 지금 소스의 지형(복셀 전체 요약 포함)과 같은지는 호출한 쪽이 TerrainBakeData.diff 로 따로 본다. 여기서는 구운 파일이 manifest 가 가리키는 파일인지 본다.
	if manifest.PlanHash ~= info.PlanHash or manifest.BakeKey ~= info.BakeKey then
		table.insert(
			problems,
			"구운 파일의 계획 해시·열쇠가 baked/terrain.manifest.json 과 다르다(다른 때에 구운 파일이다)"
		)
	end
	if manifest.SmoothGridSha256 == nil or manifest.PhysicsGridSha256 == nil then
		table.insert(
			problems,
			"baked/terrain.manifest.json 에 지형 데이터 지문(SmoothGridSha256·PhysicsGridSha256)이 없다(`lune run scripts/bake_map --from build/ProjectKaiju.baked.rbxl` 로 manifest 를 갱신한다)"
		)
	else
		if
			manifest.SmoothGridSha256 ~= info.SmoothGridSha256
			or manifest.PhysicsGridSha256 ~= info.PhysicsGridSha256
		then
			table.insert(
				problems,
				"구운 파일의 지형 데이터가 baked/terrain.manifest.json 의 지문과 다르다(manifest 를 쓴 때와 다른 파일이거나 지형 규칙 코드가 바뀐 뒤 안 구웠다)"
			)
		end
	end
	return problems
end

----------------------------------------------------------------------
-- 지형 옮기기
----------------------------------------------------------------------

-- 구운 장소(baked)의 지형 데이터와 열쇠 속성을 새 장소(fresh)로 옮긴다. 둘 다 roblox.deserializePlace 결과. 새 장소의 나머지(스크립트·설정·파트)는 그대로다.
function ReleasePlace.mergeTerrain(baked: any, fresh: any)
	local bakedTerrain = terrainOf(baked)
	local freshTerrain = terrainOf(fresh)
	assert(bakedTerrain ~= nil, "구운 장소에 Terrain 이 없다")
	assert(freshTerrain ~= nil, "새 장소에 Terrain 이 없다")
	freshTerrain.SmoothGrid = bakedTerrain.SmoothGrid
	freshTerrain.PhysicsGrid = bakedTerrain.PhysicsGrid
	local bakedWorkspace = baked:GetService("Workspace")
	local freshWorkspace = fresh:GetService("Workspace")
	for _, name in ReleasePlace.CARRIED_ATTRIBUTES do
		freshWorkspace:SetAttribute(name, bakedWorkspace:GetAttribute(name))
	end
	freshWorkspace:SetAttribute("KaijuBakeRequest", nil)
end

----------------------------------------------------------------------
-- 지금 소스가 만들 스크립트 목록(rojo 규칙을 따라 default.project.json 을 읽는다)
----------------------------------------------------------------------

local function stripExtension(name: string): (string?, string?)
	-- 반환: (인스턴스 이름, 종류). 스크립트 파일이 아니면 nil.
	local stem = string.match(name, "^(.*)%.server%.luau?$")
	if stem ~= nil then
		return stem, "server"
	end
	stem = string.match(name, "^(.*)%.client%.luau?$")
	if stem ~= nil then
		return stem, "client"
	end
	stem = string.match(name, "^(.*)%.luau?$")
	if stem ~= nil then
		return stem, "module"
	end
	return nil, nil
end

local function initSource(dir: string): string?
	for _, name in
		{ "init.luau", "init.server.luau", "init.client.luau", "init.lua", "init.server.lua", "init.client.lua" }
	do
		if fs.isFile(dir .. "/" .. name) then
			return fs.readFile(dir .. "/" .. name)
		end
	end
	return nil
end

local function addPath(fsPath: string, instancePath: string, out: { [string]: string }, roots: { string })
	if fs.isFile(fsPath) then
		local name = string.match(fsPath, "([^/\\]+)$")
		local stem = stripExtension(name)
		if stem ~= nil then
			out[instancePath] = fs.readFile(fsPath)
			table.insert(roots, instancePath)
		end
		return
	end
	if not fs.isDir(fsPath) then
		return
	end
	table.insert(roots, instancePath)
	local init = initSource(fsPath)
	if init ~= nil then
		out[instancePath] = init
	end
	for _, entry in fs.readDir(fsPath) do
		local child = fsPath .. "/" .. entry
		if fs.isDir(child) then
			addPath(child, instancePath .. "." .. entry, out, {})
		else
			local stem = stripExtension(entry)
			if stem ~= nil and string.sub(entry, 1, 5) ~= "init." then
				out[instancePath .. "." .. stem] = fs.readFile(child)
			end
		end
	end
end

-- project = default.project.json 을 읽은 표, root = 프로젝트 폴더. 반환: (스크립트 { [인스턴스 경로] = 소스 }, 소스가 올라오는 뿌리 경로 목록)
-- 인스턴스 경로는 "ReplicatedStorage.Shared.Util.Log" 처럼 서비스 이름부터 점으로 잇는다.
function ReleasePlace.expectedScripts(project: any, root: string): ({ [string]: string }, { string })
	local out = {}
	local roots = {}
	local function walk(node: any, path: string?)
		for key, child in node do
			if string.sub(key, 1, 1) ~= "$" and type(child) == "table" then
				local childPath = if path == nil then key else path .. "." .. key
				if type(child["$path"]) == "string" then
					addPath(root .. "/" .. child["$path"], childPath, out, roots)
				end
				walk(child, childPath)
			end
		end
	end
	walk(project.tree, nil)
	return out, roots
end

----------------------------------------------------------------------
-- 결과 파일 검사
----------------------------------------------------------------------

local function findByPath(place: any, path: string): any?
	local node = place
	local first = true
	for part in string.gmatch(path, "[^%.]+") do
		if first then
			node = place:FindFirstChild(part) or place:GetService(part)
			first = false
		else
			node = node:FindFirstChild(part)
		end
		if node == nil then
			return nil
		end
	end
	return node
end

local function isScript(instance: any): boolean
	return instance:IsA("LuaSourceContainer")
end

local function sameValue(actual: any, wanted: any): boolean
	if type(wanted) == "string" then
		if typeof(actual) == "EnumItem" then
			return actual.Name == wanted
		end
		return actual == wanted
	end
	return actual == wanted
end

-- 프로젝트 파일이 정한 속성($properties)이 결과 장소에 그대로 들어 있는지(서비스·Terrain 등)
local function propertyProblems(place: any, project: any, problems: { string })
	local function walk(node: any, path: string?)
		for key, child in node do
			if string.sub(key, 1, 1) ~= "$" and type(child) == "table" then
				local childPath = if path == nil then key else path .. "." .. key
				if type(child["$properties"]) == "table" then
					local instance = findByPath(place, childPath)
					if instance == nil then
						table.insert(problems, "프로젝트가 정한 인스턴스가 결과에 없다: " .. childPath)
					else
						for property, wanted in child["$properties"] do
							local ok, actual = pcall(function()
								return instance[property]
							end)
							if not ok then
								table.insert(problems, string.format("%s.%s 를 읽지 못했다", childPath, property))
							elseif not sameValue(actual, wanted) then
								table.insert(
									problems,
									string.format(
										"%s.%s 가 프로젝트 설정(%s)과 다르다: %s",
										childPath,
										property,
										tostring(wanted),
										tostring(actual)
									)
								)
							end
						end
					end
				end
				walk(child, childPath)
			end
		end
	end
	walk(project.tree, nil)
end

-- 게시용 결과 장소를 검사한다. 반환: 문제 문장 목록(비어 있으면 통과).
--   options = {
--     Place = roblox.deserializePlace 결과,
--     Project = default.project.json 표, Root = 프로젝트 폴더(스크립트 원본을 읽는다),
--     Baked = terrainInfo(구운 파일) — 결과의 지형 데이터·열쇠가 이것과 같아야 한다,
--     Release = true 면 DevTools 가 없고 Config.Debug 의 DevTools 스위치가 꺼져 있어야 한다. Root 가 출시 트리면 같은 트리를 가리킨다,
--   }
function ReleasePlace.verify(options: any): { string }
	local problems = {}
	local place = options.Place

	-- 1) 스크립트가 소스와 같다(내용이 한 글자라도 다르면 잡는다) + 결과에 낡은·남는 스크립트가 없다
	local expected, roots = ReleasePlace.expectedScripts(options.Project, options.Root)
	local count = 0
	for path, source in expected do
		count += 1
		local instance = findByPath(place, path)
		if instance == nil or not isScript(instance) then
			table.insert(problems, "스크립트가 결과에 없다: " .. path)
		elseif instance.Source ~= source then
			table.insert(problems, "스크립트 내용이 지금 소스와 다르다: " .. path)
		end
	end
	if count == 0 then
		table.insert(
			problems,
			"지금 소스에서 스크립트를 하나도 못 찾았다(프로젝트 파일을 읽지 못했다)"
		)
	end
	for _, rootPath in roots do
		local rootInstance = findByPath(place, rootPath)
		if rootInstance ~= nil then
			local candidates = rootInstance:GetDescendants()
			table.insert(candidates, rootInstance)
			for _, instance in candidates do
				if isScript(instance) then
					local fullName = instance:GetFullName()
					if expected[fullName] == nil then
						table.insert(problems, "소스에 없는 스크립트가 결과에 있다: " .. fullName)
					end
				end
			end
		end
	end

	-- 2) 프로젝트 설정(Workspace.SignalBehavior·StreamingEnabled 등)이 들어 있다
	propertyProblems(place, options.Project, problems)

	-- 3) 지형 데이터·열쇠가 구운 파일과 같고 굽기 요청 속성이 없다
	local info = ReleasePlace.terrainInfo(place)
	local baked = options.Baked
	if info == nil then
		table.insert(problems, "결과에 Terrain 이 없다")
	elseif baked ~= nil then
		if info.SmoothGridSha256 ~= baked.SmoothGridSha256 or info.PhysicsGridSha256 ~= baked.PhysicsGridSha256 then
			table.insert(problems, "결과의 지형 데이터가 구운 파일과 다르다")
		end
		if info.PlanHash ~= baked.PlanHash or info.BakeKey ~= baked.BakeKey then
			table.insert(
				problems,
				"결과의 계획 해시·열쇠(MapPlanHash·TerrainBakeKey)가 구운 파일과 다르다"
			)
		end
		if info.Request ~= nil then
			table.insert(problems, "결과에 굽기 요청 속성(KaijuBakeRequest)이 남아 있다")
		end
	end

	-- 4) 출시 파일: DevTools 가 없고 스위치가 꺼져 있다
	if options.Release then
		for _, instance in place:GetDescendants() do
			if string.lower(instance.Name) == "devtools" then
				table.insert(problems, "출시 파일에 DevTools 가 남아 있다: " .. instance:GetFullName())
			end
		end
		local debug = findByPath(place, "ReplicatedStorage.Shared.Config.Debug")
		if debug == nil or not isScript(debug) then
			table.insert(problems, "Config.Debug 를 결과에서 찾지 못했다")
		elseif string.find(debug.Source, "DevTools%s*=%s*{%s*Enabled%s*=%s*false") == nil then
			table.insert(problems, "출시 파일의 Config.Debug.DevTools.Enabled 가 false 가 아니다")
		end
	end

	return problems
end

return ReleasePlace
