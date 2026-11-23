--!nonstrict
-- tools/release/lib/ReleasePlace(게시용 장소 파일 만들기·검사, D-412) 스펙. 가짜 장소(메모리에서 만든 DataModel)와 임시 폴더의 가짜 프로젝트만 쓴다(Studio·rojo 없음).
-- 실제 저장소 소스와 맞는지는 `lune run scripts/build_release` 가 결과 파일에서 같은 검사(verify)를 한다.
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local ReleasePlace = require("../../../tools/release/lib/ReleasePlace")

return function(t)
	local expect = t.expect

	local BIG = string.rep("g", ReleasePlace.MIN_TERRAIN_BYTES + 10)
	local PHYS = string.rep("p", 100)

	local function newPlace(grid: string?, attributes: { [string]: any }?): any
		local game = roblox.Instance.new("DataModel")
		local workspace = game:GetService("Workspace")
		local terrain = roblox.Instance.new("Terrain")
		terrain.Parent = workspace
		if grid ~= nil then
			terrain.SmoothGrid = grid
			terrain.PhysicsGrid = PHYS
		end
		for name, value in attributes or {} do
			workspace:SetAttribute(name, value)
		end
		return game
	end

	local function addModule(game, service: string, folder: string?, name: string, source: string)
		local parent = game:GetService(service)
		if folder ~= nil then
			local existing = parent:FindFirstChild(folder)
			if existing == nil then
				existing = roblox.Instance.new("Folder")
				existing.Name = folder
				existing.Parent = parent
			end
			parent = existing
		end
		local module = roblox.Instance.new("ModuleScript")
		module.Name = name
		module.Source = source
		module.Parent = parent
		return module
	end

	local function bakedPlace()
		return newPlace(BIG, { MapPlanHash = "plan1", TerrainBakeKey = "key1" })
	end

	local function tempRoot()
		local unique = string.sub(serde.hash("sha256", tostring(os.clock()) .. tostring(math.random())), 1, 12)
		local root = "build/release-spec-" .. unique
		if not fs.isDir("build") then
			fs.writeDir("build")
		end
		fs.writeDir(root)
		return root
	end

	local function contains(problems: { string }, text: string): boolean
		for _, problem in problems do
			if string.find(problem, text, 1, true) ~= nil then
				return true
			end
		end
		return false
	end

	t.describe("구운 파일 확인(checkBaked)", function()
		local function setup()
			local info = ReleasePlace.terrainInfo(bakedPlace())
			local current = { PlanHash = "plan1", BakeKey = "key1" }
			local manifest = {
				PlanHash = "plan1",
				BakeKey = "key1",
				SmoothGridSha256 = info.SmoothGridSha256,
				PhysicsGridSha256 = info.PhysicsGridSha256,
			}
			return info, current, manifest
		end

		t.test("모두 맞으면 문제 없다", function()
			local info, current, manifest = setup()
			expect(ReleasePlace.checkBaked(info, current, manifest)).toEqual({})
		end)

		t.test("Terrain 이 없거나 너무 작으면 잡는다", function()
			local _, current, manifest = setup()
			expect(contains(ReleasePlace.checkBaked(nil, current, manifest), "Terrain 이 없다")).toBe(true)
			local small = ReleasePlace.terrainInfo(newPlace("abc", { MapPlanHash = "plan1", TerrainBakeKey = "key1" }))
			expect(contains(ReleasePlace.checkBaked(small, current, manifest), "너무 작다")).toBe(true)
		end)

		t.test(
			"계획 해시·열쇠가 지금 소스와 다르면 잡는다(맵·지형 설정이 바뀐 뒤 안 구움)",
			function()
				local info, _, manifest = setup()
				local otherPlan = ReleasePlace.checkBaked(info, { PlanHash = "other", BakeKey = "key1" }, manifest)
				local otherKey = ReleasePlace.checkBaked(info, { PlanHash = "plan1", BakeKey = "other" }, manifest)
				expect(contains(otherPlan, "계획 해시")).toBe(true)
				expect(contains(otherKey, "열쇠")).toBe(true)
			end
		)

		t.test("굽기 요청 속성이 남은 파일(굽다 만 파일)을 잡는다", function()
			local place = newPlace(BIG, { MapPlanHash = "plan1", TerrainBakeKey = "key1", KaijuBakeRequest = true })
			local info = ReleasePlace.terrainInfo(place)
			local _, current, manifest = setup()
			expect(contains(ReleasePlace.checkBaked(info, current, manifest), "KaijuBakeRequest")).toBe(true)
		end)

		t.test("manifest 가 없거나 다른 파일의 것이면 잡는다(지형 데이터 지문 포함)", function()
			local info, current, manifest = setup()
			expect(contains(ReleasePlace.checkBaked(info, current, nil), "manifest")).toBe(true)
			local other = table.clone(manifest)
			other.SmoothGridSha256 = "다름"
			expect(contains(ReleasePlace.checkBaked(info, current, other), "지문과 다르다")).toBe(true)
			local noPrint = table.clone(manifest)
			noPrint.SmoothGridSha256 = nil
			expect(contains(ReleasePlace.checkBaked(info, current, noPrint), "지문")).toBe(true)
			local wrongKey = table.clone(manifest)
			wrongKey.BakeKey = "엉뚱"
			expect(contains(ReleasePlace.checkBaked(info, current, wrongKey), "다른 때에 구운")).toBe(true)
		end)
	end)

	t.describe("지형 옮기기(mergeTerrain)", function()
		t.test(
			"지형 데이터·열쇠만 옮기고 새 장소의 스크립트는 그대로 둔다(저장·다시 읽어도 같다)",
			function()
				local baked = bakedPlace()
				addModule(baked, "ReplicatedStorage", "Shared", "Old", "return 'old'")
				baked:GetService("Workspace"):SetAttribute("KaijuBakeRequest", true) -- 옮기지 않아야 한다
				local fresh = newPlace(nil, nil)
				addModule(fresh, "ReplicatedStorage", "Shared", "New", "return 'new'")
				ReleasePlace.mergeTerrain(baked, fresh)
				local back = roblox.deserializePlace(roblox.serializePlace(fresh))
				local workspace = back:GetService("Workspace")
				local terrain = workspace:FindFirstChildOfClass("Terrain")
				expect(terrain.SmoothGrid == BIG).toBe(true)
				expect(terrain.PhysicsGrid == PHYS).toBe(true)
				expect(workspace:GetAttribute("MapPlanHash")).toBe("plan1")
				expect(workspace:GetAttribute("TerrainBakeKey")).toBe("key1")
				expect(workspace:GetAttribute("KaijuBakeRequest")).toBeNil()
				expect(back:GetService("ReplicatedStorage").Shared:FindFirstChild("Old")).toBeNil() -- 옛 스크립트는 안 온다
				expect(back:GetService("ReplicatedStorage").Shared.New.Source).toBe("return 'new'")
			end
		)
	end)

	t.describe("지금 소스의 스크립트 목록(expectedScripts)", function()
		t.test(
			"rojo 규칙(init·.server·.client·하위 폴더·단일 파일)을 따라 경로와 소스를 만든다",
			function()
				local root = tempRoot()
				fs.writeDir(root .. "/src")
				fs.writeDir(root .. "/src/shared")
				fs.writeDir(root .. "/src/shared/Sub")
				fs.writeDir(root .. "/src/shared/Pkg")
				fs.writeFile(root .. "/src/shared/A.luau", "return 'a'")
				fs.writeFile(root .. "/src/shared/Sub/B.luau", "return 'b'")
				fs.writeFile(root .. "/src/shared/Pkg/init.luau", "return 'pkg'")
				fs.writeFile(root .. "/src/shared/Pkg/C.luau", "return 'c'")
				fs.writeFile(root .. "/src/shared/note.txt", "무시")
				fs.writeFile(root .. "/src/shared/Run.server.luau", "print('s')")
				fs.writeFile(root .. "/src/shared/Gui.client.luau", "print('c')")
				fs.writeFile(root .. "/src/Health.server.luau", "print('h')")
				local project = {
					tree = {
						ReplicatedStorage = { Shared = { ["$path"] = "src/shared" } },
						StarterPlayer = {
							StarterCharacterScripts = { Health = { ["$path"] = "src/Health.server.luau" } },
						},
					},
				}
				local expected, roots = ReleasePlace.expectedScripts(project, root)
				fs.removeDir(root)
				expect(expected["ReplicatedStorage.Shared.A"]).toBe("return 'a'")
				expect(expected["ReplicatedStorage.Shared.Sub.B"]).toBe("return 'b'")
				expect(expected["ReplicatedStorage.Shared.Pkg"]).toBe("return 'pkg'")
				expect(expected["ReplicatedStorage.Shared.Pkg.C"]).toBe("return 'c'")
				expect(expected["ReplicatedStorage.Shared.Run"]).toBe("print('s')")
				expect(expected["ReplicatedStorage.Shared.Gui"]).toBe("print('c')")
				expect(expected["StarterPlayer.StarterCharacterScripts.Health"]).toBe("print('h')")
				expect(expected["ReplicatedStorage.Shared.Pkg.init"]).toBeNil()
				expect(expected["ReplicatedStorage.Shared.note"]).toBeNil()
				local count = 0
				for _ in expected do
					count += 1
				end
				expect(count).toBe(7)
				expect(table.find(roots, "ReplicatedStorage.Shared") ~= nil).toBe(true)
				expect(table.find(roots, "StarterPlayer.StarterCharacterScripts.Health") ~= nil).toBe(true)
			end
		)

		t.test("실제 저장소: 알려진 스크립트가 있고 소스가 파일과 같다", function()
			local project = serde.decode("json", fs.readFile("default.project.json"))
			local expected, roots = ReleasePlace.expectedScripts(project, ".")
			local streamGuard = expected["ReplicatedStorage.Shared.Config.StreamGuard"]
			expect(streamGuard).toBe(fs.readFile("src/shared/Config/StreamGuard.luau"))
			expect(expected["ReplicatedStorage.Shared.Config.Debug"] ~= nil).toBe(true)
			expect(expected["StarterPlayer.StarterPlayerScripts.Client.Controllers.ShopController"] ~= nil).toBe(true)
			expect(expected["StarterPlayer.StarterCharacterScripts.Health"] ~= nil).toBe(true)
			expect(#roots >= 4).toBe(true)
		end)
	end)

	t.describe("결과 검사(verify)", function()
		local DEBUG_OFF = "return { DevTools = { Enabled = false } }"

		local function fixture()
			local root = tempRoot()
			fs.writeDir(root .. "/src")
			fs.writeFile(root .. "/src/A.luau", "return 'a'")
			fs.writeDir(root .. "/src/Config")
			fs.writeFile(root .. "/src/Config/Debug.luau", DEBUG_OFF)
			local project = {
				tree = {
					ReplicatedStorage = { Shared = { ["$path"] = "src" } },
					Workspace = {
						["$className"] = "Workspace",
						["$properties"] = { StreamingEnabled = true, SignalBehavior = "Deferred" },
					},
				},
			}
			local place = newPlace(BIG, { MapPlanHash = "plan1", TerrainBakeKey = "key1" })
			addModule(place, "ReplicatedStorage", "Shared", "A", "return 'a'")
			local config = roblox.Instance.new("Folder")
			config.Name = "Config"
			config.Parent = place:GetService("ReplicatedStorage").Shared
			local debug = roblox.Instance.new("ModuleScript")
			debug.Name = "Debug"
			debug.Source = DEBUG_OFF
			debug.Parent = config
			local workspace = place:GetService("Workspace")
			workspace.StreamingEnabled = true
			workspace.SignalBehavior = roblox.Enum.SignalBehavior.Deferred
			local baked = ReleasePlace.terrainInfo(bakedPlace())
			return {
				Place = place,
				Options = function(_self, release)
					return { Place = place, Project = project, Root = root, Baked = baked, Release = release }
				end,
				Done = function()
					fs.removeDir(root)
				end,
			}
		end

		t.test("소스와 같은 결과는 통과한다", function()
			local f = fixture()
			local problems = ReleasePlace.verify(f:Options(true))
			f.Done()
			expect(problems).toEqual({})
		end)

		t.test("스크립트 내용이 옛 것이면 잡는다(옛 스크립트가 게시되는 사고)", function()
			local f = fixture()
			f.Place:GetService("ReplicatedStorage").Shared.A.Source = "return 'OLD'"
			local problems = ReleasePlace.verify(f:Options(false))
			f.Done()
			expect(contains(problems, "다르다: ReplicatedStorage.Shared.A")).toBe(true)
		end)

		t.test("스크립트가 빠졌거나 소스에 없는 스크립트가 남아 있으면 잡는다", function()
			local f = fixture()
			f.Place:GetService("ReplicatedStorage").Shared.A:Destroy()
			addModule(f.Place, "ReplicatedStorage", "Shared", "Stale", "return 1")
			local problems = ReleasePlace.verify(f:Options(false))
			f.Done()
			expect(contains(problems, "없다: ReplicatedStorage.Shared.A")).toBe(true)
			expect(
				contains(problems, "소스에 없는 스크립트가 결과에 있다: ReplicatedStorage.Shared.Stale")
			).toBe(true)
		end)

		t.test("프로젝트 설정(SignalBehavior 등)이 안 들어 있으면 잡는다", function()
			local f = fixture()
			f.Place:GetService("Workspace").SignalBehavior = roblox.Enum.SignalBehavior.Immediate
			f.Place:GetService("Workspace").StreamingEnabled = false
			local problems = ReleasePlace.verify(f:Options(false))
			f.Done()
			expect(contains(problems, "Workspace.SignalBehavior")).toBe(true)
			expect(contains(problems, "Workspace.StreamingEnabled")).toBe(true)
		end)

		t.test(
			"지형 데이터·열쇠가 구운 파일과 다르거나 굽기 요청이 남아 있으면 잡는다",
			function()
				local f = fixture()
				local workspace = f.Place:GetService("Workspace")
				workspace:FindFirstChildOfClass("Terrain").SmoothGrid = string.rep("z", 20)
				workspace:SetAttribute("TerrainBakeKey", "엉뚱")
				workspace:SetAttribute("KaijuBakeRequest", true)
				local problems = ReleasePlace.verify(f:Options(false))
				f.Done()
				expect(contains(problems, "지형 데이터가 구운 파일과 다르다")).toBe(true)
				expect(contains(problems, "열쇠")).toBe(true)
				expect(contains(problems, "KaijuBakeRequest")).toBe(true)
			end
		)

		t.test(
			"출시 파일: DevTools 가 있거나 스위치가 켜져 있으면 잡고, 일반 파일은 DevTools 가 있어도 된다",
			function()
				local f = fixture()
				local folder = roblox.Instance.new("Folder")
				folder.Name = "DevTools"
				folder.Parent = f.Place:GetService("ReplicatedStorage").Shared
				local release = ReleasePlace.verify(f:Options(true))
				local normal = ReleasePlace.verify(f:Options(false))
				folder:Destroy()
				f.Place:GetService("ReplicatedStorage").Shared.Config.Debug.Source =
					"return { DevTools = { Enabled = true } }"
				local switchOn = ReleasePlace.verify(f:Options(true))
				f.Done()
				expect(contains(release, "DevTools 가 남아 있다")).toBe(true)
				expect(contains(normal, "DevTools 가 남아 있다")).toBe(false)
				expect(contains(switchOn, "Enabled 가 false 가 아니다")).toBe(true)
			end
		)
	end)
end
