--!nonstrict
-- tools/check/lib/RequireGraph (require 정적 점검)의 스펙. 가짜 입력(문자열로 만든 가상 파일 목록)만 쓴다.
-- 실제 저장소 점검은 `lune run tools/check/requires`(scripts/check 의 requires 단계)가 한다.
local RequireGraph = require("../../../tools/check/lib/RequireGraph")

return function(t)
	-- default.project.json 과 같은 모양의 가짜 프로젝트
	local PROJECT = {
		name = "Fake",
		tree = {
			["$className"] = "DataModel",
			ReplicatedStorage = {
				["$className"] = "ReplicatedStorage",
				Shared = { ["$path"] = "src/shared" },
			},
			ServerScriptService = {
				["$className"] = "ServerScriptService",
				Server = { ["$path"] = "src/server" },
			},
			ServerStorage = {
				["$className"] = "ServerStorage",
				Models = { ["$path"] = "models" },
			},
			StarterPlayer = {
				["$className"] = "StarterPlayer",
				StarterPlayerScripts = {
					["$className"] = "StarterPlayerScripts",
					Client = { ["$path"] = "src/client" },
				},
			},
			Workspace = { ["$className"] = "Workspace", ["$properties"] = { StreamingEnabled = true } },
			Players = { ["$className"] = "Players" },
		},
	}

	local NAMES = "src/shared/Names.luau"
	local LOG = "src/shared/Util/Log.luau"
	local SIGNAL = "src/shared/Util/Signal.luau"
	local PROBE = "src/server/Services/Probe.luau" -- 시험할 코드를 넣는 서비스 파일

	-- 줄들을 합쳐서 한 소스로(줄 번호를 눈으로 세기 쉽게)
	local function lines(...)
		return table.concat({ ... }, "\n")
	end

	-- 프로젝트 파일이 가리키는 디렉터리(파일이 하나도 없어도 존재하는 폴더로 취급한다)
	local MAPPED_DIRS = { "src/shared", "src/server", "src/client", "models" }

	local function analyze(files, dirs)
		return RequireGraph.analyze({ Project = PROJECT, Files = files, Dirs = dirs or MAPPED_DIRS })
	end

	local function buildTree(files, dirs, project)
		return RequireGraph.buildTree(project or PROJECT, files, dirs or MAPPED_DIRS)
	end

	-- 기본 공용 모듈 몇 개가 있는 저장소. extra 의 경로는 덮어쓴다.
	local function repo(extra)
		local files = {
			[NAMES] = "return {}",
			[LOG] = "return {}",
			[SIGNAL] = "return {}",
			["src/shared/Logic/Rules.luau"] = "return {}",
			["src/shared/Config/init.luau"] = "return {}",
			["src/shared/Config/Game.luau"] = "return {}",
		}
		for path, source in extra or {} do
			files[path] = source
		end
		return files
	end

	-- 진단을 "종류@파일:줄" 문자열 목록으로(이미 파일·줄 순으로 정렬되어 있다)
	local function summary(result)
		local list = {}
		for _, diagnostic in result.Diagnostics do
			table.insert(list, string.format("%s@%s:%d", diagnostic.Kind, diagnostic.File, diagnostic.Line))
		end
		return list
	end

	-- 해석된 의존 관계를 "파일 -> 대상" 문자열 목록으로
	local function edgeList(result)
		local list = {}
		for from, targets in result.Edges do
			for to in targets do
				table.insert(list, from .. " -> " .. to)
			end
		end
		table.sort(list)
		return list
	end

	-- file 이 require 하는 대상 파일들(이름순)
	local function edgesFrom(result, file)
		local list = {}
		for to in result.Edges[file] or {} do
			table.insert(list, to)
		end
		table.sort(list)
		return list
	end

	-- 정렬한 복사본(기대값의 순서를 신경 쓰지 않으려고)
	local function sorted(list)
		local copy = table.clone(list)
		table.sort(copy)
		return copy
	end

	local function nodeAt(tree, path)
		return RequireGraph.getNode(tree, path)
	end

	-- 구문 분석이 끝까지 되어야 하는 소스(실패하면 줄 번호와 이유를 알려 준다)
	local function mustParse(source)
		local ok, result = pcall(RequireGraph.scan, source)
		if not ok then
			if type(result) == "table" then
				error(
					string.format("구문 분석 실패(줄 %s): %s", tostring(result.Line), tostring(result.Message)),
					0
				)
			end
			error(tostring(result), 0)
		end
		return result
	end

	-- 구문 오류로 거부되어야 하는 소스: { 줄, 이유 } 를 돌려준다
	local function mustReject(source)
		local ok, result = pcall(RequireGraph.scan, source)
		if ok then
			error("구문 오류인데 통과했다: " .. source, 0)
		end
		if type(result) ~= "table" or result.ParseError ~= true then
			error("ParseError 가 아닌 오류: " .. tostring(result), 0)
		end
		return result
	end

	local function globalNames(source)
		local names = {}
		for _, use in mustParse(source).Globals do
			table.insert(names, use.Name)
		end
		return names
	end

	t.describe("require 정적 점검", function()
		----------------------------------------------------------------
		t.describe("가상 인스턴스 트리 (Rojo 규칙)", function()
			t.test("디렉터리는 Folder, *.luau 는 ModuleScript 가 된다", function()
				local tree = buildTree({ ["src/shared/Util/Log.luau"] = "return {}" })
				t.expect(nodeAt(tree, "ReplicatedStorage.Shared").Class).toBe("Folder")
				t.expect(nodeAt(tree, "ReplicatedStorage.Shared.Util").Class).toBe("Folder")
				local log = nodeAt(tree, "ReplicatedStorage.Shared.Util.Log")
				t.expect(log.Class).toBe("ModuleScript")
				t.expect(log.File).toBe("src/shared/Util/Log.luau")
			end)

			t.test(".lua 확장자도 같은 규칙으로 ModuleScript/Script/LocalScript 가 된다", function()
				local tree = buildTree({
					["src/shared/Old.lua"] = "return {}",
					["src/shared/Boot.server.lua"] = "",
					["src/shared/Gui.client.lua"] = "",
				})
				t.expect(nodeAt(tree, "ReplicatedStorage.Shared.Old").Class).toBe("ModuleScript")
				t.expect(nodeAt(tree, "ReplicatedStorage.Shared.Boot").Class).toBe("Script")
				t.expect(nodeAt(tree, "ReplicatedStorage.Shared.Gui").Class).toBe("LocalScript")
			end)

			t.test(
				"*.server.luau 는 Script, *.client.luau 는 LocalScript 이고 이름에서 .server/.client 가 빠진다",
				function()
					local tree = buildTree({
						["src/shared/Boot.server.luau"] = "",
						["src/shared/Gui.client.luau"] = "",
					})
					local boot = nodeAt(tree, "ReplicatedStorage.Shared.Boot")
					t.expect(boot.Class).toBe("Script")
					t.expect(boot.File).toBe("src/shared/Boot.server.luau")
					t.expect(nodeAt(tree, "ReplicatedStorage.Shared.Gui").Class).toBe("LocalScript")
					t.expect(nodeAt(tree, "ReplicatedStorage.Shared.Boot.server")).toBeNil()
				end
			)

			t.test(
				"init.luau 가 있는 디렉터리는 폴더 자체가 ModuleScript 가 되고 나머지 파일은 그 자식이 된다",
				function()
					local tree = buildTree({
						["src/shared/Config/init.luau"] = "return {}",
						["src/shared/Config/Game.luau"] = "return {}",
					})
					local config = nodeAt(tree, "ReplicatedStorage.Shared.Config")
					t.expect(config.Class).toBe("ModuleScript")
					t.expect(config.File).toBe("src/shared/Config/init.luau")
					t.expect(#config.Children).toBe(1)
					t.expect(nodeAt(tree, "ReplicatedStorage.Shared.Config.Game").Class).toBe("ModuleScript")
					t.expect(nodeAt(tree, "ReplicatedStorage.Shared.Config.init")).toBeNil()
				end
			)

			t.test(
				"init.server.luau / init.client.luau 가 있는 디렉터리는 Script / LocalScript 가 된다",
				function()
					local tree = buildTree({
						["src/server/init.server.luau"] = "",
						["src/server/Services/A.luau"] = "return {}",
						["src/client/init.client.luau"] = "",
						["src/client/Controllers/B.luau"] = "return {}",
					})
					local server = nodeAt(tree, "ServerScriptService.Server")
					t.expect(server.Class).toBe("Script")
					t.expect(server.File).toBe("src/server/init.server.luau")
					t.expect(nodeAt(tree, "ServerScriptService.Server.Services.A").Class).toBe("ModuleScript")
					local client = nodeAt(tree, "StarterPlayer.StarterPlayerScripts.Client")
					t.expect(client.Class).toBe("LocalScript")
					t.expect(nodeAt(tree, "StarterPlayer.StarterPlayerScripts.Client.Controllers.B")).never.toBeNil()
				end
			)

			t.test(
				"$path 노드의 이름은 디렉터리 이름이 아니라 프로젝트 파일의 키를 따른다",
				function()
					local tree = buildTree({ ["src/shared/A.luau"] = "return {}" })
					t.expect(nodeAt(tree, "ReplicatedStorage.Shared")).never.toBeNil()
					t.expect(nodeAt(tree, "ReplicatedStorage.shared")).toBeNil()
				end
			)

			t.test(
				"*.json 은 ModuleScript 이고 *.meta.json 과 init.meta.json 은 인스턴스를 만들지 않는다",
				function()
					local tree = buildTree({
						["src/shared/Data/items.json"] = "{}",
						["src/shared/Data/items.meta.json"] = "{}",
						["src/shared/Data/init.meta.json"] = "{}",
					})
					local data = nodeAt(tree, "ReplicatedStorage.Shared.Data")
					t.expect(data.Class).toBe("Folder")
					t.expect(#data.Children).toBe(1)
					local items = nodeAt(tree, "ReplicatedStorage.Shared.Data.items")
					t.expect(items.Class).toBe("ModuleScript")
					t.expect(items.File).toBe("src/shared/Data/items.json")
				end
			)

			t.test(
				".gitkeep 같은 점 파일과 알 수 없는 확장자는 무시하지만 폴더는 만들어진다",
				function()
					local tree = buildTree({
						["src/server/Services/.gitkeep"] = "",
						["src/server/Services/notes.md"] = "",
						["src/server/Services/image.png"] = "",
					})
					local services = nodeAt(tree, "ServerScriptService.Server.Services")
					t.expect(services.Class).toBe("Folder")
					t.expect(#services.Children).toBe(0)
				end
			)

			t.test("모델·텍스트·번역 파일은 스크립트가 아닌 인스턴스가 된다", function()
				local tree = buildTree({
					["models/Tank.rbxm"] = "",
					["models/Tower.rbxmx"] = "",
					["src/shared/Thing.model.json"] = "{}",
					["src/shared/note.txt"] = "",
					["src/shared/strings.csv"] = "",
				})
				t.expect(nodeAt(tree, "ServerStorage.Models.Tank").Class).toBe("Model")
				t.expect(nodeAt(tree, "ServerStorage.Models.Tower").Class).toBe("Model")
				t.expect(nodeAt(tree, "ReplicatedStorage.Shared.Thing").Class).toBe("Model")
				t.expect(nodeAt(tree, "ReplicatedStorage.Shared.note").Class).toBe("StringValue")
				t.expect(nodeAt(tree, "ReplicatedStorage.Shared.strings").Class).toBe("LocalizationTable")
				t.expect(nodeAt(tree, "ReplicatedStorage.Shared.note").File).toBeNil()
			end)

			t.test("$className 만 있는 노드는 컨테이너(서비스)다", function()
				local tree = buildTree({})
				t.expect(nodeAt(tree, "ReplicatedStorage").Class).toBe("ReplicatedStorage")
				t.expect(nodeAt(tree, "StarterPlayer.StarterPlayerScripts").Class).toBe("StarterPlayerScripts")
				t.expect(tree.Root.Class).toBe("DataModel")
			end)

			t.test("$className 가 없는 DataModel 직속 노드는 이름을 클래스로 본다", function()
				local project = { tree = { ["$className"] = "DataModel", Lighting = {} } }
				local tree = buildTree({}, nil, project)
				t.expect(nodeAt(tree, "Lighting").Class).toBe("Lighting")
			end)

			t.test("프로젝트 노드에 선언한 자식 노드가 $path 의 내용과 함께 있다", function()
				local project = {
					tree = {
						["$className"] = "DataModel",
						ReplicatedStorage = {
							["$className"] = "ReplicatedStorage",
							Shared = { ["$path"] = "src/shared", Extra = { ["$className"] = "Folder" } },
						},
					},
				}
				local tree = buildTree({ ["src/shared/A.luau"] = "return {}" }, nil, project)
				t.expect(nodeAt(tree, "ReplicatedStorage.Shared.A")).never.toBeNil()
				t.expect(nodeAt(tree, "ReplicatedStorage.Shared.Extra").Class).toBe("Folder")
			end)

			t.test("$path 가 파일을 가리키면 그 파일 하나가 인스턴스가 된다", function()
				local project = {
					tree = {
						["$className"] = "DataModel",
						ReplicatedStorage = {
							["$className"] = "ReplicatedStorage",
							Single = { ["$path"] = "src/single.luau" },
						},
					},
				}
				local tree = buildTree({ ["src/single.luau"] = "return {}" }, nil, project)
				local single = nodeAt(tree, "ReplicatedStorage.Single")
				t.expect(single.Class).toBe("ModuleScript")
				t.expect(single.File).toBe("src/single.luau")
			end)

			t.test("파일이 없는 빈 폴더도 Dirs 로 알려 주면 Folder 가 된다", function()
				local tree = buildTree({}, { "src/shared/Empty" })
				t.expect(nodeAt(tree, "ReplicatedStorage.Shared.Empty").Class).toBe("Folder")
			end)

			t.test("존재하지 않는 $path 는 프로젝트 문제로 보고한다", function()
				local result = analyze({ ["src/shared/A.luau"] = "return {}" })
				local project = {
					tree = {
						["$className"] = "DataModel",
						ReplicatedStorage = {
							["$className"] = "ReplicatedStorage",
							Missing = { ["$path"] = "src/missing" },
						},
					},
				}
				local broken = RequireGraph.analyze({ Project = project, Files = {} })
				t.expect(#result.Diagnostics).toBe(0)
				t.expect(summary(broken)).toEqual({ "project@default.project.json:1" })
				t.expect(broken.Diagnostics[1].Message).toContain("src/missing")
			end)

			t.test("경로의 역슬래시와 ./ 접두어를 정리한다(Windows 경로)", function()
				local tree = buildTree({ ["src\\shared\\Util\\Log.luau"] = "return {}" })
				t.expect(nodeAt(tree, "ReplicatedStorage.Shared.Util.Log").File).toBe("src/shared/Util/Log.luau")
			end)

			t.test("스크립트 노드 목록에는 분석 대상(.luau/.lua)만 담긴다", function()
				local tree = buildTree({
					["src/shared/A.luau"] = "return {}",
					["src/shared/B.lua"] = "return {}",
					["src/shared/data.json"] = "{}",
					["src/shared/C.model.json"] = "{}",
				})
				local files = {}
				for _, node in tree.ScriptNodes do
					table.insert(files, node.File)
				end
				table.sort(files)
				t.expect(files).toEqual({ "src/shared/A.luau", "src/shared/B.lua" })
				t.expect(tree.NodeByFile["src/shared/data.json"]).never.toBeNil()
			end)

			t.test(
				"프로젝트에 매핑되지 않은 폴더(tests, tools)의 파일은 분석하지 않는다",
				function()
					local result = analyze({
						["src/shared/A.luau"] = "return {}",
						["tests/unit/x.spec.luau"] = "이것은 Luau 가 아니다 ((( require(",
						["tools/check/y.luau"] = "local = =",
					})
					t.expect(result.Diagnostics).toEqual({})
					t.expect(result.Stats.Scripts).toBe(1)
				end
			)
		end)

		----------------------------------------------------------------
		t.describe("어휘 분석", function()
			t.test("주석 안의 require 는 호출로 세지 않는다", function()
				local scanned = mustParse(
					lines(
						"-- require(script.Foo)",
						"--[[ require(script.Bar) ]]",
						"--[==[ require(script.Baz)",
						"require(script.Qux) ]==]",
						"local a = 1"
					)
				)
				t.expect(#scanned.Requires).toBe(0)
			end)

			t.test(
				"문자열 안의 require 는 호출로 세지 않는다(따옴표, 긴 문자열, 보간 문자열의 글자 부분)",
				function()
					local scanned = mustParse(
						lines(
							[=[local a = "require(script.Foo)"]=],
							[=[local b = 'require(script.Foo)']=],
							[=[local c = [[require(script.Foo)]]]=],
							[=[local d = [==[require(script.Foo)]]]==]]=],
							[=[local e = `require(script.Foo)`]=]
						)
					)
					t.expect(#scanned.Requires).toBe(0)
				end
			)

			t.test("보간 문자열 안의 {식} 은 코드로 읽는다", function()
				local scanned = mustParse("local a = `값: {require(script.Foo)} 끝`")
				t.expect(#scanned.Requires).toBe(1)
				local names = globalNames("local a = `x {task.wait()} y {Instance.new('Part')}`")
				t.expect(names).toContain("task")
				t.expect(names).toContain("Instance")
			end)

			t.test("보간 문자열 안의 중괄호와 중첩 보간도 올바르게 짝을 맞춘다", function()
				mustParse([=[local a = `a{ ({1, 2})[1] }b{ `inner {x}` }c`]=])
				mustParse([=[local b = `{ (function() return {1} end)()[1] }`]=])
				local scanned = mustParse([=[local c = `{ ({ x = 1 }).x }` .. require(script.Foo)]=])
				t.expect(#scanned.Requires).toBe(1)
			end)

			t.test("블록 주석·긴 문자열·이스케이프 줄바꿈 뒤에도 줄 번호가 맞다", function()
				local viaComment = mustParse("--[[\nline2\nline3\n]]\nlocal a = require(script.Foo)")
				t.expect(viaComment.Requires[1].Line).toBe(5)
				local viaLongString = mustParse("local s = [[\na\nb\n]]\nlocal a = require(script.Foo)")
				t.expect(viaLongString.Requires[1].Line).toBe(5)
				local viaEscape = mustParse('local s = "a\\\nb"\nlocal a = require(script.Foo)')
				t.expect(viaEscape.Requires[1].Line).toBe(3)
				local viaZ = mustParse('local s = "a\\z\n\n   b"\nlocal a = require(script.Foo)')
				t.expect(viaZ.Requires[1].Line).toBe(4)
			end)

			t.test("CRLF 줄바꿈과 UTF-8 BOM 이 있어도 줄 번호가 맞다", function()
				local scanned = mustParse("\239\187\191local a = 1\r\n-- c\r\nlocal b = require(script.Foo)\r\n")
				t.expect(scanned.Requires[1].Line).toBe(3)
			end)

			t.test(
				"숫자 리터럴(16진수, 2진수, 지수, 밑줄 구분자)을 한 토큰으로 읽는다",
				function()
					local tokens = RequireGraph.tokenize("0x1F 0b101 1e5 1.5e-3 .5 5. 1_000 0xFF_FF").Tokens
					local values = {}
					for _, token in tokens do
						if token.k == "num" then
							table.insert(values, token.v)
						end
					end
					t.expect(values).toEqual({ "0x1F", "0b101", "1e5", "1.5e-3", ".5", "5.", "1_000", "0xFF_FF" })
				end
			)

			t.test('문자열 이스케이프를 푼다(\\n, \\x41, \\u{48}, \\065, \\z, \\")', function()
				local tokens = RequireGraph.tokenize([=["a\x41\u{48}\065\n\\\"b\z
					c"]=]).Tokens
				t.expect(tokens[1].k).toBe("str")
				t.expect(tokens[1].v).toBe('aAHA\n\\"bc')
			end)

			t.test("이스케이프를 푼 이름으로 경로를 찾는다", function()
				local result = analyze(repo({
					[PROBE] = [=[return require(game.ReplicatedStorage["Sha\x72ed"].Names)]=],
				}))
				t.expect(result.Diagnostics).toEqual({})
				t.expect(edgeList(result)).toContain(PROBE .. " -> " .. NAMES)
			end)

			t.test("연산자를 가장 긴 것부터 읽는다(..., ..=, //=, ::, ->)", function()
				local tokens = RequireGraph.tokenize("a ..= b ... c //= d :: T -> U .. e").Tokens
				local operators = {}
				for _, token in tokens do
					if token.k == "op" then
						table.insert(operators, token.v)
					end
				end
				t.expect(operators).toEqual({ "..=", "...", "//=", "::", "->", ".." })
			end)

			t.test(
				"requires:ignore 가 들어 있는 주석의 줄을 기록한다(블록 주석은 걸친 모든 줄)",
				function()
					local lexed = RequireGraph.tokenize(
						lines(
							"local a = 1 -- requires:ignore",
							"local b = 2",
							"--[[ requires:ignore",
							"두 번째 줄 ]]",
							"local c = 3"
						)
					)
					t.expect(lexed.IgnoredLines[1]).toBe(true)
					t.expect(lexed.IgnoredLines[2]).toBeNil()
					t.expect(lexed.IgnoredLines[3]).toBe(true)
					t.expect(lexed.IgnoredLines[4]).toBe(true)
					t.expect(lexed.IgnoredLines[5]).toBeNil()
				end
			)

			t.test("문자열 안의 requires:ignore 는 예외 표시가 아니다", function()
				local lexed = RequireGraph.tokenize([=[local a = "-- requires:ignore"]=])
				t.expect(lexed.IgnoredLines[1]).toBeNil()
			end)

			t.test("닫히지 않은 문자열·주석은 줄 번호와 함께 ParseError 로 알린다", function()
				t.expect(mustReject('local a = 1\nlocal s = "abc').Line).toBe(2)
				t.expect(mustReject("local a = 1\n--[[ 닫히지 않음").Line).toBe(2)
				t.expect(mustReject("local s = [==[ 닫히지 않음 ]]").Line).toBe(1)
				t.expect(mustReject("local s = `닫히지 않음").Line).toBe(1)
				t.expect(mustReject("local s = `{x").Line).toBe(1)
				t.expect(mustReject("local a = $").Line).toBe(1)
			end)
		end)

		----------------------------------------------------------------
		t.describe("구문 분석", function()
			local VALID_SOURCES = {
				{
					"타입 표기(변수, 인자, 반환, 옵셔널, 유니온, 교집합)",
					[=[
					local a: number, b: string? = 1, nil
					local c: { number } = {}
					local d: { [string]: { x: number, y: number } } = {}
					local function f(x: number | string, y: (number) -> string, ...: any): (boolean, number?) return true end
					type U = "a" | "b" | nil
					type I = { x: number } & { y: number }
				]=],
				},
				{
					"타입 별칭·제네릭·함수 타입·타입 팩",
					[=[
					export type Fn<T, U = number> = (self: T, value: U, ...any) -> ...string
					type Pack<T...> = (T...) -> (T...)
					type G = <T>(T) -> T
					local function id<T>(x: T): T return x end
					local function many<T, U...>(a: T, ...: U...): (T, U...) return a, ... end
				]=],
				},
				{
					"테이블 타입(read/write 한정자, 인덱서, 메서드)",
					[=[
					type T = { read x: number, write y: string, z: number?, [string]: any, f: (self: T) -> () }
					type A = { number } type B = { [number]: string } type C = {}
				]=],
				},
				{
					"typeof 와 타입 단언",
					[=[
					local a = {} :: { x: number }
					local b = (a :: any).x
					local c: typeof(a) = a
					type D = typeof(setmetatable({} :: { x: number }, {}))
					local e = f() :: string
				]=],
				},
				{
					"if 식(중첩, elseif)",
					[=[
					local a = if x then 1 elseif y then 2 else 3
					local b = if p then (if q then 1 else 2) else if r then 3 else 4
					local c = { v = if x then 1 else 2, w = 3 }
				]=],
				},
				{
					"보간 문자열",
					[=[
					local a = `hello {name}!`
					local b = `{a}{b}` .. `plain` .. `{ ({1, 2})[1] }`
				]=],
				},
				{
					"복합 대입, continue, 숫자 for, 일반화된 for",
					[=[
					local x = 0
					x += 1 x -= 1 x *= 2 x /= 2 x //= 2 x %= 2 x ^= 2
					local s = "a" s ..= "b"
					for i = 10, 1, -1 do if i % 2 == 0 then continue end end
					for k, v in {} do end
					for _, v in ipairs({}) do end
				]=],
				},
				{
					"함수 속성(@native)과 메서드 정의",
					[=[
					local obj = {}
					@native function obj.fast(x: number): number return x end
					@native local function g() end
					function obj:method() return self end
					function obj.a.b.c() end
				]=],
				},
				{
					"명시적 타입 인스턴스화 f<<T>>(…)와 괄호로 시작하는 문장",
					[=[
					local ref = React.useRef<<ScrollingFrame?>>(nil)
					local ctx = React.createContext<<{ [string]: number }, Ref<GuiObject>?>>({});
					(setmetatable({}, {})).x = 1;
					("x"):rep(3);
					(function() end)()
				]=],
				},
				{
					"문자열·테이블 호출 문법과 체인",
					[=[
					foo "a" foo { 1 } foo [[long]]
					obj:method "x" obj:method { y = 1 }
					a.b.c:d(1):e(2).f = 3
				]=],
				},
				{
					"연산자 우선순위와 단항 연산자",
					[=[
					local a = not b and -c or #d
					local e = a .. b .. c ^ d ^ e // f % g * h / i + j - k
					local z = a == b or c ~= d or e < f or g > h or i <= j or k >= l
				]=],
				},
				{
					"다중 반환·varargs·세미콜론·빈 문장",
					[=[
					local function v(...) local a, b = ... return select("#", ...), {...}, ... end
					local t = { n = select("#", ...), ... }
					local a, b = 1, 2; local c = 3;
					do end repeat local z = 1 until z == 1
				]=],
				},
				{
					"여러 줄 호출과 주석이 끼어든 인자",
					[=[
					call(
						-- 설명
						a, -- 뒤쪽 설명
						b
					)
				]=],
				},
			}

			for _, case in VALID_SOURCES do
				t.test("올바른 구문을 오류 없이 읽는다: " .. case[1], function()
					mustParse(case[2])
				end)
			end

			t.test("잘못된 구문은 ParseError 로 줄 번호를 알린다", function()
				t.expect(mustReject("local x = = 1").Line).toBe(1)
				t.expect(mustReject("local function f()\nreturn 1").Line).toBe(2)
				t.expect(mustReject("local t = { 1, 2").Line).toBe(1)
				t.expect(mustReject("local a = 1\nfoo(").Line).toBe(2)
				t.expect(mustReject("x = ").Line).toBe(1)
				t.expect(mustReject("if x then").Line).toBe(1)
				t.expect(mustReject("x = 1 +").Line).toBe(1)
				t.expect(mustReject("local a = 1\n5").Line).toBe(2)
				t.expect(mustReject("local x: = 5").Line).toBe(1)
				t.expect(mustReject("for i = 1 do end").Line).toBe(1)
				t.expect(mustReject("foo\n").Line).toBe(2)
				t.expect(mustReject("end").Line).toBe(1)
			end)

			t.test(
				"임의 위치에서 잘린 소스도 오류 표(ParseError)만 던지고 죽지 않는다",
				function()
					local source = lines(
						"local Shared = game:GetService('ReplicatedStorage'):WaitForChild('Shared')",
						"local Log = require(Shared.Util.Log)",
						"export type T<X> = { read a: X?, [string]: (self: T<X>) -> ...any }",
						"local function f<Y>(x: Y, ...: any): Y",
						"	for i, v in pairs({ `a{x}b` }) do if v then continue end end",
						"	return if x then 1 else 2",
						"end",
						"return f"
					)
					for cut = 1, #source do
						local ok, err = pcall(RequireGraph.scan, string.sub(source, 1, cut))
						if not ok then
							t.expect(type(err)).toBe("table")
							t.expect(err.ParseError).toBe(true)
						end
					end
				end
			)
		end)

		----------------------------------------------------------------
		t.describe("지역 변수 범위와 전역 사용 판정", function()
			t.test(
				"지역 변수·함수 인자·반복 변수·지역 함수 이름은 전역 사용이 아니다",
				function()
					local names = globalNames(
						lines(
							"local task = 1",
							"local function game(a) return a end",
							"local function f(Instance, ...) return Instance end",
							"for _, Enum in {} do print(Enum) end",
							"return task, game, f"
						)
					)
					t.expect(names).never.toContain("task")
					t.expect(names).never.toContain("game")
					t.expect(names).never.toContain("Instance")
					t.expect(names).never.toContain("Enum")
					t.expect(names).toContain("print")
				end
			)

			t.test("함수 안의 지역 변수는 함수 밖에서는 가려지지 않는다", function()
				local names =
					globalNames(lines("local function f() local task = 1 return task end", "return task.spawn"))
				t.expect(names).toContain("task")
			end)

			t.test(
				"지역 변수의 오른쪽 식은 같은 이름의 바깥 변수(전역)를 가리킨다",
				function()
					local uses = mustParse("local task = task\nreturn task").Globals
					t.expect(#uses).toBe(1)
					t.expect(uses[1].Line).toBe(1)
				end
			)

			t.test("repeat 의 until 조건에서는 본문의 지역 변수가 보인다", function()
				local names = globalNames("repeat local done = true until done")
				t.expect(names).never.toContain("done")
			end)

			t.test("필드 이름·메서드 이름·테이블 키는 전역 사용이 아니다", function()
				local names = globalNames(
					lines(
						"local t = { Vector3 = 1, task = 2 }",
						"local a = t.Vector3 + t.task",
						"t:Instance()",
						"return a"
					)
				)
				t.expect(names).never.toContain("Vector3")
				t.expect(names).never.toContain("task")
				t.expect(names).never.toContain("Instance")
			end)

			t.test("대괄호 키 안의 이름은 값이라서 전역 사용이다", function()
				local names = globalNames("local t = { [Vector3] = 1 }")
				t.expect(names).toContain("Vector3")
			end)

			t.test(
				"타입 표기(::, 변수·인자·반환 타입, 타입 별칭)는 전역 사용이 아니다",
				function()
					local names = globalNames(
						lines(
							"local a: Vector3? = nil",
							"local b = a :: CFrame",
							"local function f(x: Instance, ...: Color3): UDim2 return x :: any end",
							"type T = { v: Vector3, [Enum]: UDim2, f: (Instance) -> Vector3? }",
							"export type U<X> = X | Random",
							"return b, f"
						)
					)
					for _, name in { "Vector3", "CFrame", "Instance", "Color3", "UDim2", "Enum", "Random" } do
						t.expect(names).never.toContain(name)
					end
				end
			)

			t.test("typeof(식) 안의 식은 값이라서 전역 사용이다", function()
				local names = globalNames("type T = typeof(Vector3.new())")
				t.expect(names).toContain("Vector3")
			end)

			t.test("대입 대상과 전역 함수 정의의 머리 이름도 전역 사용이다", function()
				local names = globalNames("Foo = 1\nfunction task.spawn() end")
				t.expect(names).toContain("Foo")
				t.expect(names).toContain("task")
			end)

			t.test("require 를 값으로 넘기는 것도 전역 require 사용으로 기록한다", function()
				local names = globalNames("local ok = pcall(require, x)")
				t.expect(names).toContain("require")
			end)

			t.test("지역 변수 require 는 전역 require 가 아니다", function()
				local scanned = mustParse("local require = function(x) return x end\nreturn require(1)")
				t.expect(#scanned.Requires).toBe(0)
			end)

			t.test("options.GlobalFilter 가 있으면 그 이름만 기록한다", function()
				local scanned = RequireGraph.scan("print(task, game)", { GlobalFilter = { task = true } })
				t.expect(#scanned.Globals).toBe(1)
				t.expect(scanned.Globals[1].Name).toBe("task")
			end)

			t.test("require 호출의 줄과 여러 줄 호출의 끝 줄, 인자 원문을 기록한다", function()
				local scanned = mustParse(lines("local a = 1", "local b = require(", "	script.Parent", "		.Foo", ")"))
				t.expect(#scanned.Requires).toBe(1)
				t.expect(scanned.Requires[1].Line).toBe(2)
				t.expect(scanned.Requires[1].EndLine).toBe(5)
				t.expect(scanned.Requires[1].ArgText).toBe("script.Parent .Foo")
			end)
		end)

		----------------------------------------------------------------
		t.describe("require 경로 평가", function()
			-- 이름, 시험 파일 경로, 소스, 가리켜야 하는 대상
			local SUPPORTED = {
				{
					"game:GetService(서비스) 와 점 접근",
					PROBE,
					[=[return require(game:GetService("ReplicatedStorage").Shared.Names)]=],
					NAMES,
				},
				{
					"game.서비스 점 접근",
					PROBE,
					[=[return require(game.ReplicatedStorage.Shared.Names)]=],
					NAMES,
				},
				{
					'game["서비스"] 대괄호 접근',
					PROBE,
					[=[return require(game["ReplicatedStorage"]["Shared"]["Names"])]=],
					NAMES,
				},
				{
					":WaitForChild(이름)",
					PROBE,
					[=[return require(game.ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Names"))]=],
					NAMES,
				},
				{
					":WaitForChild(이름, 제한 시간)",
					PROBE,
					[=[return require(game.ReplicatedStorage:WaitForChild("Shared", 5):WaitForChild("Names", 5))]=],
					NAMES,
				},
				{
					":FindFirstChild(이름)",
					PROBE,
					[=[return require(game.ReplicatedStorage:FindFirstChild("Shared"):FindFirstChild("Names"))]=],
					NAMES,
				},
				{
					":FindFirstChild(이름, true) 하위 전체 검색",
					PROBE,
					[=[return require(game.ReplicatedStorage.Shared:FindFirstChild("Log", true))]=],
					LOG,
				},
				{
					":FindFirstChildOfClass(클래스)",
					PROBE,
					[=[return require(game.ReplicatedStorage.Shared.Util:FindFirstChildOfClass("ModuleScript"))]=],
					LOG,
				},
				{
					":FindFirstChildWhichIsA(상위 클래스)",
					PROBE,
					[=[return require(game.ReplicatedStorage.Shared.Util:FindFirstChildWhichIsA("LuaSourceContainer"))]=],
					LOG,
				},
				{
					"script.Parent 로 올라가기",
					PROBE,
					[=[return require(script.Parent.Parent.Parent.Parent.ReplicatedStorage.Shared.Names)]=],
					NAMES,
				},
				{
					"같은 폴더의 형제 모듈(script.Parent.이름)",
					"src/shared/Util/Probe.luau",
					[=[return require(script.Parent.Log)]=],
					LOG,
				},
				{
					"한 단계 위 폴더의 모듈(script.Parent.Parent.이름)",
					"src/shared/Util/Probe.luau",
					[=[return require(script.Parent.Parent.Names)]=],
					NAMES,
				},
				{
					"init 모듈의 script 는 폴더 자체이므로 script.이름 이 자식이다",
					"src/shared/Config/init.luau",
					[=[return require(script.Game)]=],
					"src/shared/Config/Game.luau",
				},
				{
					"조상 이름으로 찾기(:FindFirstAncestor)",
					"src/shared/Util/Probe.luau",
					[=[return require(script:FindFirstAncestor("Shared").Names)]=],
					NAMES,
				},
				{
					"별칭 체인(local Rs = game:GetService → Shared → require)",
					PROBE,
					lines(
						[=[local ReplicatedStorage = game:GetService("ReplicatedStorage")]=],
						[=[local Shared = ReplicatedStorage:WaitForChild("Shared")]=],
						[=[local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))]=],
						"return Log"
					),
					LOG,
				},
				{
					"별칭의 별칭(폴더 별칭을 다시 별칭으로)",
					PROBE,
					lines(
						[=[local Shared = game.ReplicatedStorage.Shared]=],
						[=[local Util = Shared.Util]=],
						[=[local Alias = Util]=],
						[=[return require(Alias.Log)]=]
					),
					LOG,
				},
				{
					"여러 줄에 걸친 호출과 경로",
					PROBE,
					lines(
						[=[local Shared = game:GetService("ReplicatedStorage")]=],
						[=[	:WaitForChild("Shared")]=],
						[=[local Names = require(]=],
						[=[	Shared]=],
						[=[		:WaitForChild("Names")]=],
						[=[)]=],
						"return Names"
					),
					NAMES,
				},
				{
					"타입 단언(::)은 무시한다",
					PROBE,
					lines(
						[=[local Shared = game.ReplicatedStorage:WaitForChild("Shared") :: Folder]=],
						[=[return require(Shared:WaitForChild("Names") :: ModuleScript)]=]
					),
					NAMES,
				},
				{
					"괄호와 assert 로 감싼 식",
					PROBE,
					lines(
						[=[local Shared = (game.ReplicatedStorage).Shared]=],
						[=[return require(assert(Shared:FindFirstChild("Names")))]=]
					),
					NAMES,
				},
				{
					"문자열 상수 별칭을 이름으로 쓴다",
					PROBE,
					lines(
						[=[local NAME = "Names"]=],
						[=[local Shared = game.ReplicatedStorage.Shared]=],
						[=[return require(Shared[NAME]), require(Shared:WaitForChild(NAME))]=]
					),
					NAMES,
				},
				{
					"다른 노드의 .Name 문자열을 이름으로 쓴다",
					"src/shared/Util/Probe.luau",
					[=[return require(script.Parent[script.Parent.Log.Name])]=],
					LOG,
				},
				{
					"함수 안·테이블 안의 require 도 찾는다",
					PROBE,
					lines(
						[=[local Shared = game.ReplicatedStorage.Shared]=],
						[=[return { Load = function() return require(Shared.Names) end }]=]
					),
					NAMES,
				},
			}

			for _, case in SUPPORTED do
				t.test("지원하는 표현: " .. case[1], function()
					local result = analyze(repo({ [case[2]] = case[3] }))
					t.expect(result.Diagnostics).toEqual({})
					t.expect(edgeList(result)).toContain(case[2] .. " -> " .. case[4])
				end)
			end

			t.test(
				"지역 변수 별칭은 함수 안에서도 쓸 수 있고 함수 안의 지역 별칭은 그 함수에서만 보인다",
				function()
					local result = analyze(repo({
						[PROBE] = lines(
							"local Shared = game.ReplicatedStorage.Shared",
							"local function lazyLog()",
							"	local Util = Shared.Util",
							"	return require(Util.Log)",
							"end",
							"return function() return require(Shared.Names) end, lazyLog"
						),
					}))
					t.expect(result.Diagnostics).toEqual({})
					t.expect(edgesFrom(result, PROBE)).toEqual(sorted({ LOG, NAMES }))
				end
			)

			t.test(
				"안쪽 별칭이 같은 이름의 바깥 별칭을 가리고, 범위를 벗어나면 바깥 별칭이 다시 보인다",
				function()
					local result = analyze(repo({
						[PROBE] = lines(
							"local Folder = game.ReplicatedStorage.Shared",
							"local function inner()",
							"	local Folder = game.ReplicatedStorage.Shared.Util",
							"	return require(Folder.Log)",
							"end",
							"return require(Folder.Names), inner"
						),
					}))
					t.expect(result.Diagnostics).toEqual({})
					t.expect(edgesFrom(result, PROBE)).toEqual(sorted({ LOG, NAMES }))
				end
			)

			t.test("형제 범위의 같은 이름 지역 변수는 각자 자기 값을 쓴다", function()
				local result = analyze(repo({
					[PROBE] = lines(
						"local function a()",
						"	local Folder = game.ReplicatedStorage.Shared.Util",
						"	return require(Folder.Log)",
						"end",
						"local function b()",
						"	local Folder = game.ReplicatedStorage.Shared",
						"	return require(Folder.Names)",
						"end",
						"return a, b"
					),
				}))
				t.expect(result.Diagnostics).toEqual({})
				t.expect(edgesFrom(result, PROBE)).toEqual(sorted({ LOG, NAMES }))
			end)

			t.test(
				"오른쪽 식의 이름은 새로 선언하는 변수가 아니라 바깥 변수를 가리킨다",
				function()
					local result = analyze(repo({
						[PROBE] = lines(
							"local Shared = game.ReplicatedStorage.Shared",
							"do",
							"	local Shared = Shared.Util",
							"	return require(Shared.Log)",
							"end"
						),
					}))
					t.expect(result.Diagnostics).toEqual({})
					t.expect(edgesFrom(result, PROBE)).toEqual({ LOG })
				end
			)

			t.test("if/while 블록 안의 지역 별칭은 그 블록 밖에서는 보이지 않는다", function()
				local result = analyze(repo({
					[PROBE] = lines(
						"if getFlag() then",
						"	local Shared = game.ReplicatedStorage.Shared",
						"	require(Shared.Names)",
						"end",
						"require(Shared.Util.Log)"
					),
				}))
				t.expect(summary(result)).toEqual({ "unresolved@" .. PROBE .. ":5" })
				t.expect(edgesFrom(result, PROBE)).toEqual({ NAMES })
			end)

			t.test(
				"함수 인자와 for 변수는 같은 이름의 바깥 별칭을 가려서 해석 불가가 된다",
				function()
					local result = analyze(repo({
						[PROBE] = lines(
							"local Shared = game.ReplicatedStorage.Shared",
							"local function viaParam(Shared) return require(Shared.Names) end",
							"for _, Shared in { 1 } do require(Shared.Names) end",
							"return require(Shared.Names), viaParam"
						),
					}))
					t.expect(summary(result))
						.toEqual({ "unresolved@" .. PROBE .. ":2", "unresolved@" .. PROBE .. ":3" })
					t.expect(edgesFrom(result, PROBE)).toEqual({ NAMES })
				end
			)

			t.test("값을 나중에 한 번 대입하는 지역 변수는 그 값으로 해석한다", function()
				local result = analyze(repo({
					[PROBE] = lines(
						"local Shared",
						"Shared = game.ReplicatedStorage.Shared",
						"return require(Shared.Names)"
					),
				}))
				t.expect(result.Diagnostics).toEqual({})
				t.expect(edgesFrom(result, PROBE)).toEqual({ NAMES })
			end)

			t.test("다시 대입되는 별칭은 값을 알 수 없으므로 해석 불가로 보고한다", function()
				local result = analyze(repo({
					[PROBE] = lines(
						"local Shared = game.ReplicatedStorage.Shared",
						"Shared = something()",
						"return require(Shared.Names)"
					),
				}))
				t.expect(summary(result)).toEqual({ "unresolved@" .. PROBE .. ":3" })
				t.expect(result.Diagnostics[1].Message).toContain("다시 대입")
			end)

			t.test(
				"for 반복에서 :GetChildren() 의 원소를 require 하면 그 폴더의 모든 ModuleScript 를 require 한 것으로 본다",
				function()
					local result = analyze(repo({
						[PROBE] = lines(
							"local Util = game.ReplicatedStorage.Shared.Util",
							"for _, child in Util:GetChildren() do",
							"	if child:IsA('ModuleScript') then",
							"		require(child)",
							"	end",
							"end"
						),
					}))
					t.expect(result.Diagnostics).toEqual({})
					t.expect(edgesFrom(result, PROBE)).toEqual(sorted({ LOG, SIGNAL }))
				end
			)

			t.test(
				":GetDescendants() 의 원소를 require 하면 하위 폴더의 ModuleScript 까지 모두 require 한 것으로 본다",
				function()
					local result = analyze(repo({
						["src/shared/Util/Deep/Inner.luau"] = "return {}",
						[PROBE] = lines(
							"for _, child in game.ReplicatedStorage.Shared.Util:GetDescendants() do",
							"	if child:IsA('ModuleScript') then require(child) end",
							"end"
						),
					}))
					t.expect(result.Diagnostics).toEqual({})
					t.expect(edgesFrom(result, PROBE))
						.toEqual(sorted({ LOG, SIGNAL, "src/shared/Util/Deep/Inner.luau" }))
				end
			)

			t.test("ipairs/pairs 로 감싼 반복과 children 을 담아 둔 지역 변수도 해석한다", function()
				local result = analyze(repo({
					[PROBE] = lines(
						"local Util = game.ReplicatedStorage.Shared.Util",
						"for _, a in ipairs(Util:GetChildren()) do require(a) end",
						"local list = Util:GetChildren()",
						"for _, b in list do require(b) end"
					),
				}))
				t.expect(result.Diagnostics).toEqual({})
				t.expect(edgesFrom(result, PROBE)).toEqual(sorted({ LOG, SIGNAL }))
			end)

			t.test(
				"init 모듈이 script:GetChildren() 을 반복하며 require 하는 집계 패턴을 해석한다",
				function()
					local result = analyze(repo({
						["src/shared/Config/init.luau"] = lines(
							"local Config = {}",
							"for _, child in script:GetChildren() do",
							"	if child:IsA('ModuleScript') then",
							"		Config[child.Name] = require(child)",
							"	end",
							"end",
							"return Config"
						),
					}))
					t.expect(result.Diagnostics).toEqual({})
					t.expect(edgeList(result)).toEqual({ "src/shared/Config/init.luau -> src/shared/Config/Game.luau" })
				end
			)

			t.test(
				"반복 변수가 하나뿐이면(인덱스) 원소를 알 수 없으므로 해석 불가다",
				function()
					local result = analyze(repo({
						[PROBE] = lines(
							"local Util = game.ReplicatedStorage.Shared.Util",
							"for index in Util:GetChildren() do require(index) end"
						),
					}))
					t.expect(summary(result)).toEqual({ "unresolved@" .. PROBE .. ":2" })
				end
			)

			t.test(
				"이름 목록(테이블)을 반복하며 경로를 만드는 동적 require 는 해석 불가다",
				function()
					local result = analyze(repo({
						[PROBE] = lines(
							"local Util = game.ReplicatedStorage.Shared.Util",
							"for _, name in { 'Log', 'Signal' } do require(Util[name]) end"
						),
					}))
					t.expect(summary(result)).toEqual({ "unresolved@" .. PROBE .. ":2" })
				end
			)

			t.test(
				"존재하지 않는 경로는 줄 번호와 없는 이름·부모 경로를 보고한다",
				function()
					local result = analyze(repo({
						[PROBE] = lines(
							"local Shared = game.ReplicatedStorage.Shared",
							"local Ok = require(Shared.Names)",
							"local Bad = require(Shared:WaitForChild('Nope'))",
							"return Ok, Bad"
						),
					}))
					t.expect(summary(result)).toEqual({ "missing@" .. PROBE .. ":3" })
					local message = result.Diagnostics[1].Message
					t.expect(message).toContain("Nope")
					t.expect(message).toContain("ReplicatedStorage.Shared")
					t.expect(edgesFrom(result, PROBE)).toEqual({ NAMES })
				end
			)

			t.test("경로 중간이 없으면 처음 없는 이름을 보고한다", function()
				local result = analyze(repo({
					[PROBE] = "return require(game.ReplicatedStorage.Shared.Nope.Deeper.Names)",
				}))
				t.expect(summary(result)).toEqual({ "missing@" .. PROBE .. ":1" })
				t.expect(result.Diagnostics[1].Message).toContain("'Nope'")
				t.expect(result.Diagnostics[1].Message).never.toContain("'Deeper'")
			end)

			t.test("대소문자가 다르면 다른 이름이다(없는 경로)", function()
				local result = analyze(repo({ [PROBE] = "return require(game.ReplicatedStorage.Shared.names)" }))
				t.expect(summary(result)).toEqual({ "missing@" .. PROBE .. ":1" })
			end)

			t.test("require 대상이 ModuleScript 가 아니면(폴더, 스크립트) 보고한다", function()
				local result = analyze(repo({
					["src/server/init.server.luau"] = "",
					[PROBE] = lines(
						"local a = require(game.ReplicatedStorage.Shared.Util)",
						"local b = require(game.ServerScriptService.Server)",
						"return a, b"
					),
				}))
				t.expect(summary(result)).toEqual({ "notModule@" .. PROBE .. ":1", "notModule@" .. PROBE .. ":2" })
				t.expect(result.Diagnostics[1].Message).toContain("Folder")
				t.expect(result.Diagnostics[2].Message).toContain("Script")
			end)

			t.test("최상위를 넘어 Parent 로 올라가면 해석 불가다", function()
				local result = analyze(repo({
					[PROBE] = "return require(script.Parent.Parent.Parent.Parent.Parent.Names)",
				}))
				t.expect(summary(result)).toEqual({ "unresolved@" .. PROBE .. ":1" })
			end)

			local UNRESOLVABLE = {
				{ "함수 호출의 결과", "return require(getModule())" },
				{ "함수 인자", "return function(module) return require(module) end" },
				{ "알 수 없는 전역", "return require(Modules.Names)" },
				{ "숫자(에셋 ID)", "return require(123456)" },
				{ "문자열 경로", [=[return require("./Names")]=] },
				{ "인자 없음", "return require()" },
				{
					"이름을 알 수 없는 WaitForChild",
					[=[return function(name) return require(game.ReplicatedStorage.Shared:WaitForChild(name)) end]=],
				},
				{
					"이름을 알 수 없는 대괄호",
					"local key = getKey() return require(game.ReplicatedStorage.Shared[key])",
				},
				{
					"이항 연산이 섞인 식",
					[=[return require(game.ReplicatedStorage.Shared.Names or game.ReplicatedStorage.Shared.Util.Log)]=],
				},
				{ "초기화되지 않은 지역 변수", "local Shared return require(Shared.Names)" },
				{
					"런타임에 내용이 정해지는 Players",
					"return require(game.Players.LocalPlayer.PlayerScripts.Foo)",
				},
				{ "Workspace 안", "return require(workspace.Folder.Foo)" },
				{
					"프로젝트에 선언되지 않은 서비스",
					[=[return require(game:GetService("Lighting").Foo)]=],
				},
				{ "지원하지 않는 메서드", [=[return require(game.ReplicatedStorage.Shared:Clone())]=] },
				{
					"GetService 가 game 이 아닌 곳에서",
					[=[return require(game.ReplicatedStorage:GetService("Shared"))]=],
				},
				{ "문자열 값을 모듈로", [=[return require(game.ReplicatedStorage.Shared.Name)]=] },
			}
			for _, case in UNRESOLVABLE do
				t.test("해석할 수 없는 식은 오류로 보고한다: " .. case[1], function()
					local result = analyze(repo({ [PROBE] = case[2] }))
					t.expect(#result.Diagnostics).toBe(1)
					t.expect(result.Diagnostics[1].Kind).toBe("unresolved")
					t.expect(result.Diagnostics[1].File).toBe(PROBE)
					t.expect(result.Diagnostics[1].Message).toContain("requires:ignore")
				end)
			end

			t.test("해석 불가 메시지에는 require 인자 원문이 들어 있다", function()
				local result = analyze(repo({ [PROBE] = "return require(getModule(\n\t'x'))" }))
				t.expect(result.Diagnostics[1].Message).toContain("getModule( 'x')")
			end)

			t.test("여러 줄 require 의 오류 줄은 require 가 시작하는 줄이다", function()
				local result = analyze(repo({
					[PROBE] = lines(
						"local a = 1",
						"local b = require(",
						"	game.ReplicatedStorage.Shared.Nope",
						")",
						"return a, b"
					),
				}))
				t.expect(summary(result)).toEqual({ "missing@" .. PROBE .. ":2" })
			end)

			t.test(
				"값으로만 쓰는 지역 별칭의 경로가 없어도 require 에 쓰지 않으면 오류가 아니다",
				function()
					local result = analyze(repo({
						[PROBE] = lines(
							"local Runtime = game.ReplicatedStorage.Remotes.Folder",
							"local Dynamic = getFolder()",
							"return Runtime, Dynamic"
						),
					}))
					t.expect(result.Diagnostics).toEqual({})
				end
			)

			t.test(
				"지역 변수 require 별칭(local req = require)은 호출로 보지 않는다(도구의 한계)",
				function()
					local result = analyze(repo({
						[PROBE] = "local req = require\nreturn req(game.ReplicatedStorage.Shared.Nope)",
					}))
					t.expect(result.Diagnostics).toEqual({})
				end
			)

			t.test(
				"해석한 의존 관계를 파일 → 파일 로, 첫 번째 require 줄과 함께 돌려준다",
				function()
					local result = analyze(repo({
						[PROBE] = lines(
							"local Shared = game.ReplicatedStorage.Shared",
							"local A = require(Shared.Names)",
							"local B = require(Shared.Names)",
							"return A, B"
						),
					}))
					t.expect(result.Edges[PROBE][NAMES]).toBe(2)
					t.expect(result.Stats.Edges).toBe(1)
					t.expect(result.Stats.Requires).toBe(2)
				end
			)
		end)

		----------------------------------------------------------------
		t.describe("requires:ignore 예외", function()
			t.test("해당 줄의 require 는 해석·의존 관계에서 빠진다", function()
				local result = analyze(repo({
					[PROBE] = lines(
						"local A = require(game.ReplicatedStorage.Shared.Nope) -- requires:ignore",
						"local B = require(game.ReplicatedStorage.Shared.Names)",
						"return A, B"
					),
				}))
				t.expect(result.Diagnostics).toEqual({})
				t.expect(edgesFrom(result, PROBE)).toEqual({ NAMES })
			end)

			t.test(
				"예외 주석은 그 줄에만 적용되고 다음 줄의 오류는 그대로 보고한다",
				function()
					local result = analyze(repo({
						[PROBE] = lines(
							"local A = 1 -- requires:ignore",
							"local B = require(game.ReplicatedStorage.Shared.Nope)",
							"return A, B"
						),
					}))
					t.expect(summary(result)).toEqual({ "missing@" .. PROBE .. ":2" })
				end
			)

			t.test("여러 줄 호출은 걸친 줄 중 어느 줄에 주석이 있어도 예외가 된다", function()
				local result = analyze(repo({
					[PROBE] = lines(
						"local B = require(",
						"	game.ReplicatedStorage.Shared.Nope -- requires:ignore",
						")",
						"return B"
					),
				}))
				t.expect(result.Diagnostics).toEqual({})
			end)

			t.test("블록 주석 형태 --[[ requires:ignore ]] 도 예외가 된다", function()
				local result = analyze(repo({
					[PROBE] = "return require(game.ReplicatedStorage.Shared.Nope) --[[ requires:ignore ]]",
				}))
				t.expect(result.Diagnostics).toEqual({})
			end)

			t.test("문자열 안의 requires:ignore 는 효력이 없다", function()
				local result = analyze(repo({
					[PROBE] = [=[local s = "requires:ignore" return require(game.ReplicatedStorage.Shared.Nope)]=],
				}))
				t.expect(summary(result)).toEqual({ "missing@" .. PROBE .. ":1" })
			end)

			t.test("예외 줄의 해석 불가 require 도 보고하지 않는다", function()
				local result = analyze(repo({
					[PROBE] = "return require(getModule()) -- requires:ignore",
				}))
				t.expect(result.Diagnostics).toEqual({})
			end)
		end)

		----------------------------------------------------------------
		t.describe("순환 require (Tarjan)", function()
			t.test("순환이 없는 그래프(사슬, 다이아몬드)는 비어 있다", function()
				t.expect(RequireGraph.findCycles({})).toEqual({})
				t.expect(RequireGraph.findCycles({ a = { "b" }, b = { "c" } })).toEqual({})
				t.expect(RequireGraph.findCycles({ a = { "b", "c" }, b = { "d" }, c = { "d" } })).toEqual({})
			end)

			t.test("서로 가리키는 두 정점은 하나의 순환이다", function()
				t.expect(RequireGraph.findCycles({ a = { "b" }, b = { "a" } })).toEqual({ { "a", "b" } })
			end)

			t.test("자기 자신을 가리키면 크기 1 의 순환이다", function()
				t.expect(RequireGraph.findCycles({ a = { "a" } })).toEqual({ { "a" } })
			end)

			t.test("순환에 이어진 꼬리 정점은 순환에 포함되지 않는다", function()
				local cycles = RequireGraph.findCycles({ a = { "b" }, b = { "c" }, c = { "a", "d" } })
				t.expect(cycles).toEqual({ { "a", "b", "c" } })
			end)

			t.test("겹치는 순환은 하나의 강연결 요소로 묶는다", function()
				local cycles = RequireGraph.findCycles({ a = { "b" }, b = { "a", "c" }, c = { "b" } })
				t.expect(cycles).toEqual({ { "a", "b", "c" } })
			end)

			t.test("독립된 순환은 따로 돌려주고 이름순으로 정렬한다", function()
				local cycles =
					RequireGraph.findCycles({ x = { "y" }, y = { "x" }, a = { "b" }, b = { "a" }, m = { "a" } })
				t.expect(cycles).toEqual({ { "a", "b" }, { "x", "y" } })
			end)

			t.test("키가 아닌 정점(대상으로만 나오는 것)도 처리한다", function()
				t.expect(RequireGraph.findCycles({ a = { "z" } })).toEqual({})
			end)

			t.test("깊은 사슬 끝에서 처음으로 돌아오는 큰 순환도 찾는다", function()
				local graph = {}
				local size = 300
				for index = 1, size do
					graph[string.format("n%04d", index)] = { string.format("n%04d", index % size + 1) }
				end
				local cycles = RequireGraph.findCycles(graph)
				t.expect(#cycles).toBe(1)
				t.expect(#cycles[1]).toBe(size)
			end)

			t.test(
				"서로 require 하는 두 파일은 순환으로 보고하고 두 파일을 함께 보여 준다",
				function()
					local result = analyze({
						["src/shared/A.luau"] = lines("local x = 1", "local B = require(script.Parent.B)", "return B"),
						["src/shared/B.luau"] = "local A = require(script.Parent.A)\nreturn A",
					})
					t.expect(summary(result)).toEqual({ "cycle@src/shared/A.luau:2" })
					local message = result.Diagnostics[1].Message
					t.expect(message).toContain("src/shared/A.luau → src/shared/B.luau → src/shared/A.luau")
				end
			)

			t.test("세 파일의 순환은 경로 전체를 보여 준다", function()
				local result = analyze({
					["src/shared/A.luau"] = "return require(script.Parent.B)",
					["src/shared/B.luau"] = "return require(script.Parent.C)",
					["src/shared/C.luau"] = "return require(script.Parent.A)",
				})
				t.expect(#result.Diagnostics).toBe(1)
				t.expect(result.Diagnostics[1].Message)
					.toContain("src/shared/A.luau → src/shared/B.luau → src/shared/C.luau → src/shared/A.luau")
			end)

			t.test(
				"순환 안에 더 큰 강연결 요소가 있으면 포함된 파일 수와 목록도 보여 준다",
				function()
					local result = analyze({
						["src/shared/A.luau"] = "return require(script.Parent.B)",
						["src/shared/B.luau"] = "return { require(script.Parent.A), require(script.Parent.C) }",
						["src/shared/C.luau"] = "return require(script.Parent.B)",
					})
					t.expect(#result.Diagnostics).toBe(1)
					t.expect(result.Diagnostics[1].Message).toContain("파일 3개")
					t.expect(result.Diagnostics[1].Message).toContain("src/shared/C.luau")
				end
			)

			t.test("자기 자신을 require 하면 순환이다", function()
				local result = analyze({ ["src/shared/A.luau"] = "return require(script)" })
				t.expect(summary(result)).toEqual({ "cycle@src/shared/A.luau:1" })
			end)

			t.test("다이아몬드 의존(A→B, A→C, B→D, C→D)은 순환이 아니다", function()
				local result = analyze({
					["src/shared/A.luau"] = "return { require(script.Parent.B), require(script.Parent.C) }",
					["src/shared/B.luau"] = "return require(script.Parent.D)",
					["src/shared/C.luau"] = "return require(script.Parent.D)",
					["src/shared/D.luau"] = "return {}",
				})
				t.expect(result.Diagnostics).toEqual({})
			end)

			t.test("init 모듈과 자식 모듈이 서로 require 하면 순환이다", function()
				local result = analyze({
					["src/shared/Feature/init.luau"] = "return require(script.Part)",
					["src/shared/Feature/Part.luau"] = "return require(script.Parent)",
				})
				t.expect(#result.Diagnostics).toBe(1)
				t.expect(result.Diagnostics[1].Kind).toBe("cycle")
			end)

			t.test(
				"순환을 이루는 한 줄에 requires:ignore 를 달면 그 간선이 빠져 순환이 사라진다",
				function()
					local result = analyze({
						["src/shared/A.luau"] = "return require(script.Parent.B)",
						["src/shared/B.luau"] = "return require(script.Parent.A) -- requires:ignore",
					})
					t.expect(result.Diagnostics).toEqual({})
				end
			)

			t.test("서로 다른 두 순환은 각각 한 번씩 보고한다", function()
				local result = analyze({
					["src/shared/A.luau"] = "return require(script.Parent.B)",
					["src/shared/B.luau"] = "return require(script.Parent.A)",
					["src/shared/X.luau"] = "return require(script.Parent.Y)",
					["src/shared/Y.luau"] = "return require(script.Parent.X)",
				})
				t.expect(summary(result)).toEqual({ "cycle@src/shared/A.luau:1", "cycle@src/shared/X.luau:1" })
			end)
		end)

		----------------------------------------------------------------
		t.describe("계층 규칙", function()
			t.test("Services 폴더의 모듈끼리 직접 require 하면 오류다", function()
				local result = analyze({
					["src/server/Services/AService.luau"] = "return require(script.Parent.BService)",
					["src/server/Services/BService.luau"] = "return {}",
				})
				t.expect(summary(result)).toEqual({ "layer@src/server/Services/AService.luau:1" })
				local message = result.Diagnostics[1].Message
				t.expect(message).toContain("서비스")
				t.expect(message).toContain("AService → BService")
				t.expect(message).toContain("ctx.Services.BService")
			end)

			t.test("Controllers 폴더의 모듈끼리 직접 require 하면 오류다", function()
				local result = analyze({
					["src/client/Controllers/AController.luau"] = "return require(script.Parent.BController)",
					["src/client/Controllers/BController.luau"] = "return {}",
				})
				t.expect(summary(result)).toEqual({ "layer@src/client/Controllers/AController.luau:1" })
				t.expect(result.Diagnostics[1].Message).toContain("컨트롤러")
				t.expect(result.Diagnostics[1].Message).toContain("ctx.Controllers.BController")
			end)

			t.test(
				"서비스끼리 서로 require 하면 계층 위반 둘과 순환 하나를 함께 보고한다",
				function()
					local result = analyze({
						["src/server/Services/AService.luau"] = "return require(script.Parent.BService)",
						["src/server/Services/BService.luau"] = "return require(script.Parent.AService)",
					})
					t.expect(sorted(summary(result))).toEqual({
						"cycle@src/server/Services/AService.luau:1",
						"layer@src/server/Services/AService.luau:1",
						"layer@src/server/Services/BService.luau:1",
					})
				end
			)

			t.test("서비스가 공용(shared) 모듈을 require 하는 것은 허용된다", function()
				local result = analyze(repo({
					["src/server/Services/AService.luau"] = lines(
						"local Shared = game.ReplicatedStorage.Shared",
						"return require(Shared.Names), require(Shared.Util.Log)"
					),
				}))
				t.expect(result.Diagnostics).toEqual({})
			end)

			t.test(
				"서비스가 자기 init 폴더 안의 내부 모듈을 require 하는 것은 허용된다",
				function()
					local result = analyze({
						["src/server/Services/Faction/init.luau"] = "return require(script.Helper)",
						["src/server/Services/Faction/Helper.luau"] = "return {}",
					})
					t.expect(result.Diagnostics).toEqual({})
				end
			)

			t.test("다른 서비스의 내부 모듈을 require 하는 것은 위반이다", function()
				local result = analyze({
					["src/server/Services/Faction/init.luau"] = "return {}",
					["src/server/Services/Faction/Helper.luau"] = "return {}",
					["src/server/Services/OtherService.luau"] = "return require(script.Parent.Faction.Helper)",
				})
				t.expect(summary(result)).toEqual({ "layer@src/server/Services/OtherService.luau:1" })
			end)

			t.test(
				"서비스 폴더 안의 일반 폴더에 둔 공용 도우미는 여러 서비스가 함께 써도 된다",
				function()
					local result = analyze({
						["src/server/Services/Common/Helper.luau"] = "return {}",
						["src/server/Services/AService.luau"] = "return require(script.Parent.Common.Helper)",
						["src/server/Services/BService.luau"] = "return require(script.Parent.Common.Helper)",
					})
					t.expect(result.Diagnostics).toEqual({})
				end
			)

			t.test(
				"이름이 Services 여도 폴더가 아니라 init 모듈이면 서비스 폴더가 아니다",
				function()
					local result = analyze({
						["src/shared/Services/init.luau"] = "return {}",
						["src/shared/Services/A.luau"] = "return require(script.Parent.B)",
						["src/shared/Services/B.luau"] = "return {}",
					})
					t.expect(result.Diagnostics).toEqual({})
				end
			)

			t.test("Services/Controllers 가 아닌 폴더의 모듈끼리는 제한이 없다", function()
				local result = analyze({
					["src/server/Handlers/A.luau"] = "return require(script.Parent.B)",
					["src/server/Handlers/B.luau"] = "return {}",
				})
				t.expect(result.Diagnostics).toEqual({})
			end)

			t.test("서버 전용 모듈(ServerScriptService)을 공용 코드가 require 하면 오류다", function()
				local result = analyze({
					["src/server/Services/AService.luau"] = "return {}",
					["src/shared/Foo.luau"] = "return require(game.ServerScriptService.Server.Services.AService)",
				})
				t.expect(summary(result)).toEqual({ "serverOnly@src/shared/Foo.luau:1" })
				t.expect(result.Diagnostics[1].Message).toContain("ServerScriptService")
			end)

			t.test(
				"클라이언트 코드가 서버 전용 모듈을 require 하면 오류이고 서버가 공용을 require 하는 것은 허용된다",
				function()
					local result = analyze({
						["src/server/Services/AService.luau"] = "return require(game.ReplicatedStorage.Shared.Names)",
						["src/shared/Names.luau"] = "return {}",
						["src/client/Controllers/BController.luau"] = "return require(game.ServerScriptService.Server.Services.AService)",
					})
					t.expect(summary(result)).toEqual({ "serverOnly@src/client/Controllers/BController.luau:1" })
				end
			)
		end)

		----------------------------------------------------------------
		t.describe("순수 파일 규칙", function()
			local function pureResult(path, source)
				return analyze({ [path] = source })
			end

			t.test("Logic 파일의 require 는 오류다", function()
				local result = pureResult(
					"src/shared/Logic/Rules.luau",
					lines("local a = 1", 'local Other = require("./Other")', "return Other")
				)
				t.expect(summary(result)).toEqual({ "pureRequire@src/shared/Logic/Rules.luau:2" })
				t.expect(result.Diagnostics[1].Message).toContain("Logic")
			end)

			t.test(
				"Logic 파일이 require(script.Parent.X) 로 가져오면 require 와 script 사용을 모두 보고한다",
				function()
					local result =
						pureResult("src/shared/Logic/Rules.luau", "local Other = require(script.Parent.Other)")
					t.expect(sorted(summary(result))).toEqual({
						"pureGlobal@src/shared/Logic/Rules.luau:1",
						"pureRequire@src/shared/Logic/Rules.luau:1",
					})
				end
			)

			t.test(
				"Logic 파일의 require 는 경로를 해석하지 않으므로 해석 불가 오류가 겹치지 않는다",
				function()
					local result = pureResult("src/shared/Logic/Rules.luau", "return require(getModule())")
					t.expect(summary(result)).toEqual({ "pureRequire@src/shared/Logic/Rules.luau:1" })
				end
			)

			t.test(
				"require 를 값으로 넘기는 것(pcall(require, x))도 순수 파일에서는 위반이다",
				function()
					local result = pureResult("src/shared/Logic/Rules.luau", "return pcall(require, 1)")
					t.expect(summary(result)).toEqual({ "pureRequire@src/shared/Logic/Rules.luau:1" })
				end
			)

			local ROBLOX_VALUE_USES = {
				"return game",
				"return workspace",
				"return script",
				"return Instance.new('Part')",
				"return Vector3.new(1, 2, 3)",
				"return Vector2.zero",
				"return CFrame.new()",
				"return Color3.new()",
				"return UDim2.new()",
				"return Enum.Material.Wood",
				"return task.wait(1)",
				"return Random.new()",
				"return RaycastParams.new()",
				"return tick()",
				"return wait(1)",
				"return DateTime.now()",
			}
			for _, source in ROBLOX_VALUE_USES do
				t.test("Logic 파일에서 Roblox 전역 값 사용은 오류다: " .. source, function()
					local result = pureResult("src/shared/Logic/Rules.luau", source)
					t.expect(#result.Diagnostics).toBe(1)
					t.expect(result.Diagnostics[1].Kind).toBe("pureGlobal")
					t.expect(result.Diagnostics[1].Line).toBe(1)
				end)
			end

			t.test(
				"Roblox 전역 오류 메시지에는 전역 이름과 순수 파일 종류가 들어 있다",
				function()
					local result = pureResult("src/shared/Data/Items.luau", "return Vector3.new()")
					t.expect(result.Diagnostics[1].Message).toContain("Vector3")
					t.expect(result.Diagnostics[1].Message).toContain("Data")
				end
			)

			t.test("Data, Config 섹션, Assets 섹션도 순수 파일이다", function()
				for _, path in
					{ "src/shared/Data/Items.luau", "src/shared/Config/Game.luau", "src/shared/Assets/Debug.luau" }
				do
					local result = pureResult(path, "return Vector3.new()")
					t.expect(summary(result)).toEqual({ "pureGlobal@" .. path .. ":1" })
				end
			end)

			t.test(
				"Config/init 과 Assets/init 은 집계 모듈이라서 Roblox 전용 코드가 허용된다",
				function()
					local files = {
						["src/shared/Config/init.luau"] = "for _, c in script:GetChildren() do require(c) end",
						["src/shared/Config/Game.luau"] = "return {}",
						["src/shared/Assets/init.luau"] = "return Instance.new('Folder')",
						["src/shared/Assets/Debug.luau"] = "return {}",
					}
					t.expect(analyze(files).Diagnostics).toEqual({})
				end
			)

			t.test("Logic 의 init 파일은 예외가 아니다", function()
				local result = pureResult("src/shared/Logic/init.luau", "return game")
				t.expect(summary(result)).toEqual({ "pureGlobal@src/shared/Logic/init.luau:1" })
			end)

			t.test("첫 5줄 안에 [순수] 표시가 있는 Util 파일은 순수 파일이다", function()
				local result = pureResult(
					"src/shared/Util/Pure.luau",
					lines("--!strict", "-- [순수] 시험용 유틸", "local x = 1", "", "return task")
				)
				t.expect(summary(result)).toEqual({ "pureGlobal@src/shared/Util/Pure.luau:5" })
				t.expect(result.Diagnostics[1].Message).toContain("Util")
			end)

			t.test("[순수] 표시가 5번째 줄에 있으면 순수 파일이다(경계)", function()
				local result = pureResult(
					"src/shared/Util/Edge.luau",
					lines(
						"--!strict",
						"-- 설명",
						"-- 설명",
						"-- 설명",
						"-- [순수] 마지막으로 허용되는 줄",
						"return task"
					)
				)
				t.expect(summary(result)).toEqual({ "pureGlobal@src/shared/Util/Edge.luau:6" })
			end)

			t.test("[순수] 표시가 6번째 줄에 있으면 순수 파일이 아니다", function()
				local result = pureResult(
					"src/shared/Util/Late.luau",
					lines(
						"--!strict",
						"-- 설명",
						"-- 설명",
						"-- 설명",
						"-- 설명",
						"-- [순수] 너무 늦은 표시",
						"return task"
					)
				)
				t.expect(result.Diagnostics).toEqual({})
			end)

			t.test("[Roblox] 표시가 있거나 표시가 없는 Util 파일은 순수 파일이 아니다", function()
				t.expect(pureResult("src/shared/Util/R.luau", "--!strict\n-- [Roblox] 도구\nreturn game").Diagnostics)
					.toEqual({})
				t.expect(pureResult("src/shared/Util/N.luau", "return game").Diagnostics).toEqual({})
			end)

			t.test(
				"순수 폴더 밖의 공용 파일(Names, Net)과 서비스는 전역과 require 를 자유롭게 쓴다",
				function()
					local files = repo({
						["src/shared/Net.luau"] = "local Log = require(script.Parent.Util.Log)\nreturn game, task, Log",
						[PROBE] = "return game, task, workspace",
					})
					t.expect(analyze(files).Diagnostics).toEqual({})
				end
			)

			t.test("주석과 문자열(긴 문자열 포함) 안의 이름은 검사하지 않는다", function()
				local result = pureResult(
					"src/shared/Logic/Rules.luau",
					lines(
						"-- game, workspace, require(x), Instance.new",
						"--[[ Vector3, task.wait() ]]",
						[=[local a = "game require Instance"]=],
						[=[local b = 'Vector3.new()']=],
						[=[local c = [[task.wait(); require(x)]]]=],
						[=[local d = [==[ Enum.Material ]==]]=],
						[=[local e = `{a} Instance`]=],
						"return a, b, c, d, e"
					)
				)
				t.expect(result.Diagnostics).toEqual({})
			end)

			t.test("타입 표기에 쓴 Roblox 타입 이름은 위반이 아니다", function()
				local result = pureResult(
					"src/shared/Logic/Rules.luau",
					lines(
						"local a: Vector3? = nil",
						"local b = a :: CFrame",
						"local function f(x: Instance, ...: Color3): UDim2 return x :: any end",
						"export type T = { v: Vector3, [Enum]: UDim2, f: (Instance) -> Vector3? }",
						"return b, f"
					)
				)
				t.expect(result.Diagnostics).toEqual({})
			end)

			t.test("필드 이름·메서드 이름·테이블 키는 위반이 아니다", function()
				local result = pureResult(
					"src/shared/Logic/Rules.luau",
					lines("local t = { task = 1, Instance = 2 }", "t.game = t.task", "t:script()", "return t.Enum")
				)
				t.expect(result.Diagnostics).toEqual({})
			end)

			t.test(
				"같은 이름의 지역 변수·인자·반복 변수는 전역을 가리므로 위반이 아니다",
				function()
					local result = pureResult(
						"src/shared/Logic/Rules.luau",
						lines(
							"local function schedule(task, delay) return task, delay end",
							"local game = {}",
							"for _, time in { 1, 2 } do print(time) end",
							"return schedule, game"
						)
					)
					t.expect(result.Diagnostics).toEqual({})
				end
			)

			t.test("지역 변수의 범위 밖에서 쓴 같은 이름은 전역이라서 위반이다", function()
				local result = pureResult(
					"src/shared/Logic/Rules.luau",
					lines("local function f() local task = 1 return task end", "return task")
				)
				t.expect(summary(result)).toEqual({ "pureGlobal@src/shared/Logic/Rules.luau:2" })
			end)

			t.test("같은 줄의 같은 전역은 한 번만, 다른 전역은 각각 보고한다", function()
				local result = pureResult(
					"src/shared/Logic/Rules.luau",
					lines("return task.spawn(task.defer)", "return game, workspace")
				)
				t.expect(#result.Diagnostics).toBe(3)
				t.expect(summary(result)).toEqual({
					"pureGlobal@src/shared/Logic/Rules.luau:1",
					"pureGlobal@src/shared/Logic/Rules.luau:2",
					"pureGlobal@src/shared/Logic/Rules.luau:2",
				})
			end)

			t.test(
				"requires:ignore 가 있는 줄의 위반은 보고하지 않고 다른 줄은 보고한다",
				function()
					local result = pureResult(
						"src/shared/Util/Pure.luau",
						lines(
							"--!strict",
							"-- [순수] 시험",
							"local spawner = task :: any -- requires:ignore",
							"local other = task"
						)
					)
					t.expect(summary(result)).toEqual({ "pureGlobal@src/shared/Util/Pure.luau:4" })
				end
			)

			t.test("순수 파일의 구문 오류는 구문 오류로만 보고한다", function()
				local result = pureResult("src/shared/Logic/Rules.luau", "local = game")
				t.expect(summary(result)).toEqual({ "parse@src/shared/Logic/Rules.luau:1" })
			end)

			t.test("pureReason 은 폴더별 이유를 돌려주고 순수가 아니면 nil 이다", function()
				t.expect(RequireGraph.pureReason("src/shared/Logic/A.luau", "")).toBe("Logic")
				t.expect(RequireGraph.pureReason("src/shared/Data/A.luau", "")).toBe("Data")
				t.expect(RequireGraph.pureReason("src/shared/Config/A.luau", "")).toBe("Config")
				t.expect(RequireGraph.pureReason("src/shared/Config/init.luau", "")).toBeNil()
				t.expect(RequireGraph.pureReason("src/shared/Assets/init.server.luau", "")).toBeNil()
				t.expect(RequireGraph.pureReason("src/shared/Names.luau", "")).toBeNil()
				t.expect(RequireGraph.pureReason("src/server/Services/A.luau", "")).toBeNil()
				t.expect(RequireGraph.pureReason("src\\shared\\Logic\\A.luau", "")).toBe("Logic")
			end)
		end)

		----------------------------------------------------------------
		t.describe("보고 형식과 종합", function()
			t.test("진단은 '파일:줄 메시지' 한 줄로 만든다", function()
				local text = RequireGraph.formatDiagnostic({
					File = "src/shared/A.luau",
					Line = 12,
					Kind = "missing",
					Message = "존재하지 않는 require 경로: x",
				})
				t.expect(text).toBe("src/shared/A.luau:12 존재하지 않는 require 경로: x")
			end)

			t.test("진단은 파일 이름순, 같은 파일은 줄 번호순으로 정렬된다", function()
				local result = analyze({
					["src/shared/B.luau"] = "return require(script.Parent.Nope1)",
					["src/shared/A.luau"] = lines(
						"local a = 1",
						"local b = 2",
						"return require(script.Parent.Nope2), require(script.Parent.Nope3)"
					),
					["src/shared/C.luau"] = lines("local a = 1", "return require(script.Parent.Nope4)"),
				})
				local order = {}
				for _, diagnostic in result.Diagnostics do
					table.insert(order, diagnostic.File .. ":" .. diagnostic.Line)
				end
				t.expect(order).toEqual({
					"src/shared/A.luau:3",
					"src/shared/A.luau:3",
					"src/shared/B.luau:1",
					"src/shared/C.luau:2",
				})
			end)

			t.test(
				"구문 오류가 있는 파일은 구문 오류만 보고하고 다른 파일은 계속 점검한다",
				function()
					local result = analyze({
						["src/shared/Broken.luau"] = "local x = require(\nreturn",
						["src/shared/Bad.luau"] = "return require(script.Parent.Nope)",
						["src/shared/Good.luau"] = "return {}",
					})
					t.expect(summary(result))
						.toEqual({ "missing@src/shared/Bad.luau:1", "parse@src/shared/Broken.luau:2" })
					t.expect(result.Diagnostics[2].Message).toContain("구문")
				end
			)

			t.test("깨끗한 저장소는 진단이 없고 통계를 돌려준다", function()
				local result = analyze(repo({
					["src/shared/Net.luau"] = "return require(script.Parent.Util.Log)",
				}))
				t.expect(result.Diagnostics).toEqual({})
				t.expect(result.Stats.Scripts).toBe(7)
				t.expect(result.Stats.Requires).toBe(1)
				t.expect(result.Stats.Edges).toBe(1)
			end)

			t.test(
				"실제 저장소와 같은 모양(서버 부트스트랩·서비스·공용 모듈·클라이언트 컨트롤러)이 오탐 없이 통과한다",
				function()
					local result = analyze({
						["src/server/init.server.luau"] = lines(
							"local ReplicatedStorage = game:GetService('ReplicatedStorage')",
							"local Shared = ReplicatedStorage:WaitForChild('Shared')",
							"local Config = require(Shared:WaitForChild('Config'))",
							"local Log = require(Shared:WaitForChild('Util'):WaitForChild('Log'))",
							"local servicesFolder = script:FindFirstChild('Services')",
							"for _, module in servicesFolder:GetChildren() do",
							"	local ok, result = xpcall(require, debug.traceback, module)",
							"end"
						),
						["src/server/Services/FactionService.luau"] = lines(
							"local Players = game:GetService('Players')",
							"local ReplicatedStorage = game:GetService('ReplicatedStorage')",
							"local Shared = ReplicatedStorage:WaitForChild('Shared')",
							"local Config = require(Shared:WaitForChild('Config'))",
							"local Rules = require(Shared:WaitForChild('Logic'):WaitForChild('Rules'))",
							"local Log = require(Shared:WaitForChild('Util'):WaitForChild('Log'))",
							"return { Name = 'FactionService', Players = Players, Config = Config, Rules = Rules, Log = Log }"
						),
						["src/client/init.client.luau"] = lines(
							"local Shared = game:GetService('ReplicatedStorage'):WaitForChild('Shared')",
							"return require(Shared:WaitForChild('Config'))"
						),
						["src/client/Controllers/UiController.luau"] = lines(
							"local Shared = game:GetService('ReplicatedStorage'):WaitForChild('Shared')",
							"local Names = require(Shared:WaitForChild('Names'))",
							"local View = require(script.Parent.Parent:WaitForChild('Ui'):WaitForChild('View'))",
							"return { Names = Names, View = View }"
						),
						["src/client/Ui/View.luau"] = "return require(game:GetService('ReplicatedStorage').Shared.Util.Log)",
						["src/shared/Config/init.luau"] = lines(
							"local Config = {}",
							"for _, child in script:GetChildren() do",
							"	if child:IsA('ModuleScript') then Config[child.Name] = require(child) end",
							"end",
							"return Config"
						),
						["src/shared/Config/Game.luau"] = "return { MaxPlayers = 100 }",
						["src/shared/Names.luau"] = "return {}",
						["src/shared/Logic/Rules.luau"] = "local function rule(a: number): number return a end\nreturn rule",
						["src/shared/Util/Log.luau"] = "--!strict\n-- [순수] 로그\nreturn { warn = warn }",
						["src/shared/Util/Placeholder.luau"] = lines(
							"-- [Roblox] 플레이스홀더",
							"local Rules = require(script.Parent.Parent:WaitForChild('Logic'):WaitForChild('Rules'))",
							"return Instance.new('Part'), Rules"
						),
					})
					t.expect(result.Diagnostics).toEqual({})
				end
			)
		end)
	end)
end
