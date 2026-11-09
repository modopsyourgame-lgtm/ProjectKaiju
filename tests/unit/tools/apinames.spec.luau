--!nonstrict
-- 도구 B(tools/check/apinames)의 순수 로직 스펙: tools/check/lib/ApiNames.luau
-- 가짜 roblox.yml 구조와 가짜 소스 문자열로 검증한다. 저장소의 실제 소스 점검은 실행 스크립트(tools/check/apinames)가 하고,
-- 마지막 describe 만 실제 roblox.yml(있을 때)과 실제 허용 파일을 읽는다.
-- 계약: docs/stages/stage-1.md §11.2

local serde = require("@lune/serde")
local ApiNames = require("../../../tools/check/lib/ApiNames")

-- 실제 roblox.yml 과 같은 모양의 작은 가짜 파일(2칸 들여쓰기, '*' 항목, 부모 키와 같은 들여쓰기의 목록 표기)
local FAKE_YML = table.concat({
	"base: luau",
	"name: roblox",
	"globals:",
	"  Enum.Material.Plastic:",
	"    property: read-only",
	"  Vector3.new:",
	"    args:",
	"    - required: false",
	"      type: number",
	"    must_use: true",
	"  workspace:",
	"    struct: Workspace",
	"structs:",
	"  BasePart:",
	"    '*':",
	"      struct: Instance",
	"    Anchored:",
	"      property: override-fields",
	"    ApplyImpulse:",
	"      args:",
	"      - required: false",
	"        type: any",
	"      method: true",
	"    Touched:",
	"      struct: Event",
	"  Event:",
	"    Connect:",
	"      args:",
	"      - type: function",
	"      method: true",
	"lua_versions:",
	"- luau",
	"roblox_classes:",
	"  Part:",
	"    superclass: BasePart",
	"    events: []",
	"    properties:",
	"    - Shape",
	"  Players:",
	"    superclass: Instance",
	"    events:",
	"    - PlayerAdded",
	"    properties:",
	"    - CharacterAutoLoads",
}, "\n")

return function(t)
	-- 여러 줄 소스를 "\n" 으로 이어 붙인다
	local function src(...)
		return table.concat({ ... }, "\n")
	end

	local function file(path, source)
		return { Path = path, Source = source }
	end

	-- 접근 목록을 "종류이름@줄" 문자열 배열로 바꾼다(예: ".b@1", ":c@2")
	local function accessList(source)
		local list = {}
		for _, access in ApiNames.collectAccesses(source) do
			table.insert(list, access.Kind .. access.Name .. "@" .. access.Line)
		end
		return list
	end

	-- names 중 set 에 없는 이름(실패 메시지에 어느 이름이 빠졌는지 보이게)
	local function missingFrom(set, names)
		local missing = {}
		for _, name in names do
			if not set[name] then
				table.insert(missing, name)
			end
		end
		return missing
	end

	-- names 중 set 에 들어 있는 이름("정의가 아니다" 검증용)
	local function presentIn(set, names)
		local present = {}
		for _, name in names do
			if set[name] then
				table.insert(present, name)
			end
		end
		return present
	end

	local function countLines(text)
		local _, count = string.gsub(text, "\n", "")
		return count
	end

	local function sortedKeys(set)
		local list = {}
		for key in set do
			table.insert(list, key)
		end
		table.sort(list)
		return list
	end

	----------------------------------------------------------------------
	t.describe("알려진 이름 집합(roblox.yml 구조)", function()
		local std = serde.decode("yaml", FAKE_YML)
		local known = ApiNames.buildKnownNames(std)

		t.test("structs 의 구조체 이름과 모든 멤버 이름이 알려진 이름이다", function()
			t.expect(missingFrom(known, { "BasePart", "Event", "Anchored", "ApplyImpulse", "Touched", "Connect" }))
				.toEqual({})
		end)

		t.test(
			"structs 의 '*' 항목과 멤버의 args/method/property 같은 메타 키는 이름이 아니다",
			function()
				t.expect(presentIn(known, { "*", "struct", "args", "method", "property", "required", "must_use" }))
					.toEqual({})
			end
		)

		t.test("roblox_classes 의 events 와 properties 이름이 알려진 이름이다", function()
			t.expect(missingFrom(known, { "PlayerAdded", "CharacterAutoLoads", "Shape" })).toEqual({})
		end)

		t.test(
			"roblox_classes 의 클래스 이름도 알려진 이름이다(game.Players, character.Humanoid 같은 접근)",
			function()
				t.expect(missingFrom(known, { "Part", "Players" })).toEqual({})
				t.expect(presentIn(known, { "superclass", "events", "properties" })).toEqual({})
			end
		)

		t.test(
			"globals 는 점 뒤의 이름만 넣는다(Vector3.new → new, Enum.Material.Plastic → Material, Plastic)",
			function()
				t.expect(missingFrom(known, { "new", "Material", "Plastic" })).toEqual({})
				-- 첫 구간(Vector3, Enum)과 점 없는 전역(workspace)은 멤버 이름이 아니다
				t.expect(presentIn(known, { "Vector3", "Enum", "workspace" })).toEqual({})
			end
		)

		t.test("Luau 표준 라이브러리 이름은 yml 이 비어 있어도 알려진 이름이다", function()
			local onlyStd = ApiNames.buildKnownNames({ globals = {} })
			t.expect(missingFrom(onlyStd, {
				"format", -- string
				"insert", -- table
				"floor", -- math
				"clock", -- os
				"codepoint", -- utf8
				"band", -- bit32
				"wrap", -- coroutine
				"readu8", -- buffer
				"traceback", -- debug
				"pcall", -- 전역 함수
				"setmetatable",
				"typeof",
			})).toEqual({})
		end)

		t.test("YAML 로 읽은 결과는 같은 모양의 Lua 테이블과 같은 집합을 만든다", function()
			local plainStd = {
				globals = { ["Enum.Material.Plastic"] = {}, ["Vector3.new"] = {}, workspace = {} },
				structs = {
					BasePart = { ["*"] = {}, Anchored = {}, ApplyImpulse = {}, Touched = {} },
					Event = { Connect = {} },
				},
				roblox_classes = {
					Part = { superclass = "BasePart", events = {}, properties = { "Shape" } },
					Players = {
						superclass = "Instance",
						events = { "PlayerAdded" },
						properties = { "CharacterAutoLoads" },
					},
				},
			}
			t.expect(ApiNames.buildKnownNames(plainStd)).toEqual(known)
		end)

		t.test("형식이 완전히 다르면 nil 과 한국어 이유를 돌려준다", function()
			for _, bad in { "문자열", 42, { foo = "bar" }, {} } do
				local result, reason = ApiNames.buildKnownNames(bad)
				t.expect(result).toBeNil()
				t.expect(reason).toBeType("string")
				t.expect(reason).toContain("roblox.yml")
			end
			t.expect(select("#", ApiNames.buildKnownNames(nil))).toBe(2)
			t.expect((ApiNames.buildKnownNames(nil))).toBeNil()
		end)

		t.test("일부 섹션만 있어도 만든다(structs 만 / globals 만 / roblox_classes 만)", function()
			t.expect(ApiNames.buildKnownNames({ structs = { Foo = { Bar = {} } } }).Bar).toBe(true)
			t.expect(ApiNames.buildKnownNames({ globals = { ["Vector3.new"] = {} } }).new).toBe(true)
			t.expect(ApiNames.buildKnownNames({ roblox_classes = { Foo = { events = { "Bar" } } } }).Bar).toBe(true)
		end)

		t.test("식별자가 아닌 이름과 문자열이 아닌 항목은 무시한다", function()
			local weird = ApiNames.buildKnownNames({
				roblox_classes = {
					Foo = { events = { 1, true, "ok", "with space", "dash-name", "" }, properties = "nope" },
				},
				structs = { Bar = { ["two words"] = {}, fine = {} }, Baz = "not a table" },
			})
			t.expect(weird.ok).toBe(true)
			t.expect(weird.fine).toBe(true)
			t.expect(weird["with space"]).toBeNil()
			t.expect(weird["dash-name"]).toBeNil()
			t.expect(weird["two words"]).toBeNil()
			t.expect(weird[""]).toBeNil()
		end)

		t.test("표준 라이브러리 이름 집합은 호출마다 새 테이블이다", function()
			local first = ApiNames.standardLibraryNames()
			first.format = nil
			first.addedByTest = true
			local second = ApiNames.standardLibraryNames()
			t.expect(second.format).toBe(true)
			t.expect(second.addedByTest).toBeNil()
		end)
	end)

	----------------------------------------------------------------------
	t.describe("주석·문자열 제거", function()
		t.test("한 줄 주석 안의 .이름 과 :이름( 은 무시한다", function()
			t.expect(accessList(src("local a = b.c -- x.hidden y:hidden2()", "local d = e.f")))
				.toEqual({ ".c@1", ".f@2" })
		end)

		t.test("--[[ ]] 블록 주석은 무시한다(여러 줄, 뒤에 코드가 이어져도)", function()
			local source = src("local a = b.c --[[ y.hidden", "z:hidden2() ]] local d = e.f", "g.h")
			t.expect(accessList(source)).toEqual({ ".c@1", ".f@2", ".h@3" })
		end)

		t.test("--[==[ ]==] 블록 주석은 같은 레벨의 닫는 괄호에서만 끝난다", function()
			local source = src("a.b --[==[ c.hidden ]] d.hidden2", "e.hidden3 ]==] f.g")
			t.expect(accessList(source)).toEqual({ ".b@1", ".g@2" })
		end)

		t.test("--- 로 시작하는 줄은 블록 주석이 아니라 한 줄 주석이다", function()
			t.expect(accessList(src("---[[ x.hidden", "a.b"))).toEqual({ ".b@2" })
		end)

		t.test(
			"문자열 안의 .foo 는 무시한다(큰따옴표·작은따옴표·이스케이프된 따옴표)",
			function()
				local source =
					src('local s = "a.b" .. \'c:d()\' .. "esc \\" q.r" .. z.w', "local t = 'it\\'s e.f' .. g.h")
				t.expect(accessList(source)).toEqual({ ".w@1", ".h@2" })
			end
		)

		t.test("[[ ]] 긴 문자열 안은 무시한다", function()
			t.expect(accessList(src("local s = [[a.b", "c.d]] .. x.y"))).toEqual({ ".y@2" })
		end)

		t.test("[=[ ]=] 문자열은 안에 ]] 가 있어도 같은 레벨에서만 끝난다", function()
			t.expect(accessList("local s = [=[ i.j ]] k.l ]=] .. x.y")).toEqual({ ".y@1" })
		end)

		t.test(
			"문자열 안의 -- 는 주석이 아니고 주석 안의 따옴표는 문자열이 아니다",
			function()
				local source = src('local s = "--" .. a.b', "-- it's a.hidden", "local t = c.d")
				t.expect(accessList(source)).toEqual({ ".b@1", ".d@3" })
			end
		)

		t.test(
			"줄 번호가 보존된다(여러 줄 주석·긴 문자열·이스케이프된 줄바꿈 뒤에도)",
			function()
				local source = src("--[[", "x", "]]", "local s = [[", "y", "]]", 'local u = "a\\', 'b" .. a.b', "c.d")
				t.expect(accessList(source)).toEqual({ ".b@8", ".d@9" })
				t.expect(countLines(ApiNames.stripCommentsAndStrings(source))).toBe(countLines(source))
			end
		)

		t.test("\\z 뒤의 줄바꿈도 줄 번호를 세고 문자열은 거기서 끝나지 않는다", function()
			local source = src('local s = "a\\z', '   b.hidden" .. x.y')
			t.expect(accessList(source)).toEqual({ ".y@2" })
		end)

		t.test("보간 문자열은 글자 부분만 지우고 {식} 안의 코드는 남긴다", function()
			local source = src("local s = `hello a.hidden {player.Name} and {Foo:Bar()} z.hidden2`", "local t = x.y")
			t.expect(accessList(source)).toEqual({ ".Name@1", ":Bar@1", ".y@2" })
		end)

		t.test("중첩된 보간 문자열과 식 안의 중괄호·문자열을 처리한다", function()
			local source = 'local s = `a {`b {c.d}` .. "}" .. ({ e = 1 }).e} f.hidden`'
			t.expect(accessList(source)).toEqual({ ".d@1", ".e@1" })
		end)

		t.test("여러 줄 보간 문자열도 줄 번호를 보존한다", function()
			local source = src("local s = `a", "b.hidden {x.y}", "c`", "d.e")
			t.expect(accessList(source)).toEqual({ ".y@2", ".e@4" })
		end)

		t.test("닫히지 않은 주석·문자열도 오류 없이 끝까지 지운다", function()
			for _, broken in
				{ "a.b --[[ c.hidden", 'a.b "c.hidden', "a.b [[ c.hidden", "a.b `c.hidden", "a.b 'c.hidden\nd.e" }
			do
				t.expect(function()
					ApiNames.collectAccesses(broken)
				end).never
					.toThrow()
				t.expect(accessList(broken)[1]).toBe(".b@1")
			end
			-- 짧은 문자열은 줄 끝에서 끝나므로 다음 줄 코드는 살아 있다
			t.expect(accessList("a.b 'c.hidden\nd.e")).toEqual({ ".b@1", ".e@2" })
		end)

		t.test(
			'문자열은 빈 문자열 "" 로 남아서 :메서드"문자열" 호출 형태가 유지된다',
			function()
				t.expect(ApiNames.stripCommentsAndStrings('x:y"abc"')).toBe('x:y""')
				t.expect(ApiNames.stripCommentsAndStrings("a = [[b]] .. 'c'")).toBe('a = "" .. ""')
			end
		)

		t.test("주석은 공백 하나로 바뀌고 줄바꿈은 그대로다", function()
			t.expect(ApiNames.stripCommentsAndStrings("a--c\nb")).toBe("a \nb")
			t.expect(ApiNames.stripCommentsAndStrings("a--[[c\nd]]b")).toBe("a \nb")
		end)

		t.test("주석·문자열이 없는 소스는 그대로 돌려준다", function()
			local source = src("local a = b.c(d)", "return { x = a[1] }")
			t.expect(ApiNames.stripCommentsAndStrings(source)).toBe(source)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("메서드 호출과 멤버 접근 수집", function()
		t.test("a.b.c 는 b 와 c 를 줄 번호와 함께 모은다", function()
			t.expect(accessList(src("local x = a.b.c", "return x.d"))).toEqual({ ".b@1", ".c@1", ".d@2" })
		end)

		t.test("obj:method() 는 메서드 호출(종류 ':')로 모은다", function()
			local accesses = ApiNames.collectAccesses("obj:method()")
			t.expect(accesses).toEqual({ { Name = "method", Line = 1, Kind = ":" } })
		end)

		t.test('obj:method"문자열"·obj:method{…}·obj:method[[…]] 도 메서드 호출이다', function()
			t.expect(accessList(src('obj:m1"x"', "obj:m2{ 1 }", "obj:m3[[x]]", "obj:m4`x`")))
				.toEqual({ ":m1@1", ":m2@2", ":m3@3", ":m4@4" })
		end)

		t.test("여러 줄에 걸친 체인도 줄 번호를 정확히 센다", function()
			t.expect(accessList(src("foo", "\t:first()", "\t.second", "\t:third()")))
				.toEqual({ ":first@2", ".second@3", ":third@4" })
		end)

		t.test("숫자 리터럴(1.5)·..·... 는 멤버 접근이 아니다", function()
			local source = src(
				"local a = 1.5 + .5 + 0x1F + 1e-3 + 1_000.5 + 0b101 + 2E+2",
				"local b = x .. y .. z",
				"local c = f(...)",
				"local d = 1 .. 2",
				"local e = 3.",
				"local f2 = a..b",
				"local g = { ... }"
			)
			t.expect(accessList(source)).toEqual({})
		end)

		t.test(
			"숫자 바로 뒤의 점 접근도 숫자 리터럴로 읽어서 멤버 접근으로 세지 않는다",
			function()
				t.expect(accessList("local a = 3.\nb.c")).toEqual({ ".c@2" })
			end
		)

		t.test("타입 표기 x: T 는 메서드 호출이 아니다", function()
			local source = src(
				"local x: Foo = nil",
				"type T = { a: number, b: { c: string } }",
				"local function f(cb: (n: number) -> ()): number end",
				"local y: Foo? = nil"
			)
			t.expect(accessList(source)).toEqual({})
		end)

		t.test("타입 캐스트 :: 와 타입 표기 안의 Module.Type 은 멤버 접근이다", function()
			t.expect(accessList("local v = x :: Mod.Kind")).toEqual({ ".Kind@1" })
			t.expect(accessList("local x: Mod.State = y")).toEqual({ ".State@1" })
		end)

		t.test("값(이름·문자열·) ] })의 뒤에 오는 접근만 모은다", function()
			local source = src(
				'local a = ("x"):rep(2)',
				"local b = f().y",
				"local c = t[1].z",
				"local d = ({ 1 }).n",
				'local e = ("a").len'
			)
			t.expect(accessList(source)).toEqual({ ":rep@1", ".y@2", ".z@3", ".n@4", ".len@5" })
		end)

		t.test("이름 뒤에 ( 문자열 { 가 없는 : 는 메서드 호출이 아니다", function()
			t.expect(accessList("local x = a:b")).toEqual({})
		end)

		t.test(
			"function 선언의 이름 경로도 접근으로 모은다(정의로 인정되므로 보고되지는 않는다)",
			function()
				t.expect(accessList(src("function Mod.sub.run() end", "function Obj:method() end"))).toEqual({
					".sub@1",
					".run@1",
					":method@2",
				})
			end
		)

		t.test("토큰에는 종류와 줄 번호가 있다", function()
			local tokens = ApiNames.tokenize(ApiNames.stripCommentsAndStrings(src("a.b = 1.5 .. 'x'", "f(...)")))
			t.expect(tokens[1]).toEqual({ Kind = "name", Text = "a", Line = 1 })
			t.expect(tokens[2]).toEqual({ Kind = "op", Text = ".", Line = 1 })
			t.expect(tokens[5]).toEqual({ Kind = "number", Text = "1.5", Line = 1 })
			t.expect(tokens[6]).toEqual({ Kind = "op", Text = "..", Line = 1 })
			t.expect(tokens[7]).toEqual({ Kind = "string", Text = '""', Line = 1 })
			t.expect(tokens[10]).toEqual({ Kind = "op", Text = "...", Line = 2 })
		end)
	end)

	----------------------------------------------------------------------
	t.describe("저장소가 정의한 이름 수집", function()
		t.test("function X.y / function X:y / function y 의 모든 이름을 정의로 본다", function()
			local defined = ApiNames.collectDefinitions(
				src("function Mod.sub.run() end", "function Obj:method() end", "function plain() end")
			)
			t.expect(missingFrom(defined, { "Mod", "sub", "run", "Obj", "method", "plain" })).toEqual({})
		end)

		t.test(
			"local function 과 local 변수·여러 개 선언·타입 표기가 붙은 선언을 정의로 본다",
			function()
				local defined = ApiNames.collectDefinitions(
					src(
						"local function helper() end",
						"local a, b = 1, 2",
						"local c: number = 3",
						"local d: { [string]: number }, e: Foo = {}, nil"
					)
				)
				t.expect(missingFrom(defined, { "helper", "a", "b", "c", "d", "e" })).toEqual({})
				-- 타입 이름은 정의가 아니다
				t.expect(presentIn(defined, { "number", "string", "Foo" })).toEqual({})
			end
		)

		t.test("함수 매개변수(타입 표기·제네릭·가변 인자 포함)를 정의로 본다", function()
			local defined = ApiNames.collectDefinitions(
				src(
					"local function f<T>(p1, p2: number, p3: (n: number) -> (), ...: any) end",
					"local cb = function(q1: string): number return 1 end",
					"function Mod.gen<T, U>(g1: T, g2: { Foo }): U end"
				)
			)
			t.expect(missingFrom(defined, { "p1", "p2", "p3", "q1", "g1", "g2" })).toEqual({})
			t.expect(presentIn(defined, { "any", "number", "string", "Foo", "T", "U" })).toEqual({})
		end)

		t.test("for 반복 변수를 정의로 본다", function()
			local defined = ApiNames.collectDefinitions(src("for idx, val in pairs(t) do end", "for n = 1, 10 do end"))
			t.expect(missingFrom(defined, { "idx", "val", "n" })).toEqual({})
		end)

		t.test("type / export type / type function 이름을 정의로 본다", function()
			local defined = ApiNames.collectDefinitions(
				src(
					"type Alias = number",
					"export type Shape<T> = { a: T }",
					"type function transform(t) return t end",
					"local k = type(zzz)"
				)
			)
			t.expect(missingFrom(defined, { "Alias", "Shape", "transform" })).toEqual({})
			-- type(zzz) 호출은 타입 선언이 아니다
			t.expect(presentIn(defined, { "zzz" })).toEqual({})
		end)

		t.test("테이블 생성자 필드를 정의로 본다({ 첫 필드, 쉼표·세미콜론 뒤)", function()
			local defined = ApiNames.collectDefinitions(
				src("local cfg = {", "\tfirst = 1,", "\tsecond = 2; third = 3,", "\tnested = { inner = 4 },", "}")
			)
			t.expect(missingFrom(defined, { "first", "second", "third", "nested", "inner" })).toEqual({})
		end)

		t.test("비교 연산(==)은 생성자 필드가 아니다", function()
			local defined = ApiNames.collectDefinitions("foo({ a == b, c == d })")
			t.expect(presentIn(defined, { "a", "b", "c", "d" })).toEqual({})
		end)

		t.test("타입 필드를 정의로 본다(read/write 수식어 포함)", function()
			local defined =
				ApiNames.collectDefinitions("type Foo = { read a: number, write b: string, c: boolean, [string]: any }")
			t.expect(missingFrom(defined, { "Foo", "a", "b", "c" })).toEqual({})
		end)

		t.test(
			"이 파일에서 만든 테이블(또는 self)에 대한 대입 T.y = 값 은 y 를 정의한다",
			function()
				local defined = ApiNames.collectDefinitions(
					src(
						"local Signal = {}",
						"Signal.onError = function() end",
						"local typed: { [string]: any } = {}",
						"typed.fromTyped = 1",
						"local obj = setmetatable({}, Signal)",
						"obj.nested.fromMeta = 2",
						"function Signal:run() self.counter = 0 end"
					)
				)
				t.expect(missingFrom(defined, { "onError", "fromTyped", "fromMeta", "counter" })).toEqual({})
			end
		)

		t.test(
			"만든 적 없는 값에 대한 대입 part.Anchord = true 는 정의가 아니다(속성 오타가 스스로를 정의하지 못한다)",
			function()
				local defined = ApiNames.collectDefinitions(src("local part = workspace.Part", "part.Anchord = true"))
				t.expect(presentIn(defined, { "Anchord" })).toEqual({})
			end
		)

		t.test("복합 대입(+=)과 비교(==)는 정의가 아니다", function()
			local defined =
				ApiNames.collectDefinitions(src("local M = {}", "M.count += 1", "if M.flag == true then end"))
			t.expect(presentIn(defined, { "count", "flag" })).toEqual({})
		end)

		t.test(
			"앞에 . 이나 : 가 붙은 이름은 정의가 아니다(오타 난 중간 멤버가 스스로를 정의하지 못한다)",
			function()
				local defined = ApiNames.collectDefinitions(src("a.b:c()", "x.y = 1", "remote.OnServerEvnt:Connect(f)"))
				t.expect(presentIn(defined, { "b", "c", "y", "OnServerEvnt", "Connect" })).toEqual({})
			end
		)

		t.test(
			"파일 경로에서 모듈 이름을 뽑는다(폴더·파일 이름, init·.server·.client 처리)",
			function()
				t.expect(ApiNames.moduleNamesFromPath("src/shared/Config/Faction.luau"))
					.toEqual({ "src", "shared", "Config", "Faction" })
				t.expect(ApiNames.moduleNamesFromPath("src/server/init.server.luau")).toEqual({ "src", "server" })
				t.expect(ApiNames.moduleNamesFromPath("src/client/Controllers/Foo.client.luau")).toEqual({
					"src",
					"client",
					"Controllers",
					"Foo",
				})
				t.expect(ApiNames.moduleNamesFromPath("src\\shared\\X.lua")).toEqual({ "src", "shared", "X" })
				t.expect(ApiNames.moduleNamesFromPath("src/with-dash/ok.luau")).toEqual({ "src", "ok" })
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("허용 파일 파싱", function()
		t.test("허용 파일은 '이름  # 이유' 형식이다(# 이후는 주석, 빈 줄 무시)", function()
			local parsed = ApiNames.parseAllowList(
				src("# 머리말", "", "GetPlayers  # Players:GetPlayers", "  FireClient#RemoteEvent  ", "", "# 끝")
			)
			t.expect(parsed.Problems).toEqual({})
			t.expect(parsed.Names).toEqual({ GetPlayers = true, FireClient = true })
			t.expect(parsed.Entries).toEqual({
				{ Name = "GetPlayers", Line = 3, Reason = "Players:GetPlayers" },
				{ Name = "FireClient", Line = 4, Reason = "RemoteEvent" },
			})
		end)

		t.test("첫 # 이후는 모두 이유다(이유 안의 # 와 URL 은 그대로 둔다)", function()
			local parsed = ApiNames.parseAllowList("Name  # see https://example.com/a#frag # more")
			t.expect(parsed.Entries[1].Reason).toBe("see https://example.com/a#frag # more")
		end)

		t.test("CRLF 줄바꿈과 UTF-8 BOM 을 처리한다", function()
			local parsed = ApiNames.parseAllowList("\239\187\191# 머리말\r\nA # a\r\nB # b\r\n")
			t.expect(parsed.Problems).toEqual({})
			t.expect(parsed.Entries).toEqual({
				{ Name = "A", Line = 2, Reason = "a" },
				{ Name = "B", Line = 3, Reason = "b" },
			})
		end)

		t.test("마지막 줄에 줄바꿈이 없어도 읽는다", function()
			t.expect(ApiNames.parseAllowList("A # a").Names).toEqual({ A = true })
		end)

		t.test("빈 파일과 주석뿐인 파일은 빈 결과다", function()
			for _, text in { "", "\n\n", "# 주석만\n# 또 주석\n", "   \n\t\n" } do
				local parsed = ApiNames.parseAllowList(text)
				t.expect(parsed.Names).toEqual({})
				t.expect(parsed.Entries).toEqual({})
				t.expect(parsed.Problems).toEqual({})
				t.expect(parsed.Duplicates).toEqual({})
			end
		end)

		t.test("이유 주석이 없으면 오류다(# 만 있고 내용이 없어도)", function()
			local parsed = ApiNames.parseAllowList(src("Foo", "Bar #", "Baz # 이유"))
			t.expect(#parsed.Problems).toBe(2)
			t.expect(parsed.Problems[1].Line).toBe(1)
			t.expect(parsed.Problems[1].Message).toContain("Foo")
			t.expect(parsed.Problems[2].Line).toBe(2)
			t.expect(parsed.Names).toEqual({ Baz = true })
		end)

		t.test("이름이 식별자가 아니면 오류다(점·공백·숫자 시작·한글)", function()
			local parsed =
				ApiNames.parseAllowList(src("foo.bar # r", "two words # r", "9x # r", "한글 # r", "ok_name1 # r"))
			t.expect(#parsed.Problems).toBe(4)
			t.expect(parsed.Names).toEqual({ ok_name1 = true })
		end)

		t.test("같은 이름이 또 나오면 Duplicates 에만 기록하고 첫 항목을 유지한다", function()
			local parsed = ApiNames.parseAllowList(src("A # 첫째", "B # b", "A # 둘째"))
			t.expect(parsed.Problems).toEqual({})
			t.expect(#parsed.Entries).toBe(2)
			t.expect(parsed.Entries[1].Reason).toBe("첫째")
			t.expect(parsed.Duplicates).toEqual({ { Name = "A", Line = 3, Reason = "둘째" } })
		end)

		t.test("이름 앞뒤 공백과 탭은 무시한다", function()
			t.expect(ApiNames.parseAllowList("\t  Name \t # 이유").Names).toEqual({ Name = true })
		end)
	end)

	----------------------------------------------------------------------
	t.describe("의심 이름 보고", function()
		local known = { Anchored = true, GetService = true, Parent = true, Part = true }
		local allow = { GetPlayers = true }

		t.test("알려진 이름은 통과한다", function()
			local report = ApiNames.check(
				{ file("src/a.luau", "part.Anchored = true\nlocal p = part.Parent") },
				known,
				{}
			)
			t.expect(report.Problems).toEqual({})
		end)

		t.test("저장소에서 정의된 이름은 통과한다(다른 파일에서 정의해도)", function()
			local report = ApiNames.check({
				file(
					"src/a.luau",
					src("local M = {}", "function M.helper() end", "M.table = { field = 1 }", "return M")
				),
				file("src/b.luau", src("local M = require(x)", "M.helper()", "local v = M.table.field")),
			}, known, {})
			t.expect(report.Problems).toEqual({})
		end)

		t.test("허용 파일의 이름은 통과하고 없으면 보고한다", function()
			local files = { file("src/a.luau", "for _, p in Players:GetPlayers() do end") }
			t.expect(ApiNames.check(files, known, allow).Problems).toEqual({})
			t.expect(#ApiNames.check(files, known, {}).Problems).toBe(1)
		end)

		t.test("그 밖의 이름(오타)은 파일:줄 과 함께 보고한다", function()
			local report = ApiNames.check(
				{ file("src/a.luau", "local part = workspace.Part\npart.Anchord = true") },
				known,
				{}
			)
			t.expect(report.Problems).toEqual({ { Path = "src/a.luau", Line = 2, Kind = ".", Name = "Anchord" } })
		end)

		t.test("part.Anchord = true 는 보고하고 part.Anchored = true 는 통과한다", function()
			local source = src("local part = workspace.Part", "part.Anchord = true", "part.Anchored = true")
			local report = ApiNames.check({ file("src/a.luau", source) }, known, {})
			t.expect(#report.Problems).toBe(1)
			t.expect(report.Problems[1].Name).toBe("Anchord")
		end)

		t.test("메서드 호출은 :이름, 멤버 접근은 .이름 으로 보고한다", function()
			local report = ApiNames.check({ file("src/a.luau", src("x:Typo()", "x.Typo2")) }, known, {})
			t.expect(report.Problems).toEqual({
				{ Path = "src/a.luau", Line = 1, Kind = ":", Name = "Typo" },
				{ Path = "src/a.luau", Line = 2, Kind = ".", Name = "Typo2" },
			})
		end)

		t.test("같은 줄의 같은 이름은 한 번만, 다른 줄이면 각각 보고한다", function()
			local one = ApiNames.check({ file("src/a.luau", "a.bad .. b.bad") }, known, {})
			t.expect(#one.Problems).toBe(1)
			local two = ApiNames.check({ file("src/a.luau", "a.bad\nb.bad") }, known, {})
			t.expect(#two.Problems).toBe(2)
		end)

		t.test("여러 파일은 files 순서대로, 파일 안에서는 줄 순서대로 보고한다", function()
			local report = ApiNames.check({
				file("src/z.luau", "a.zeta1\nb.zeta2"),
				file("src/a.luau", "a.alpha1"),
			}, known, {})
			local order = {}
			for _, problem in report.Problems do
				table.insert(order, problem.Path .. ":" .. problem.Line .. ":" .. problem.Name)
			end
			t.expect(order).toEqual({ "src/z.luau:1:zeta1", "src/z.luau:2:zeta2", "src/a.luau:1:alpha1" })
		end)

		t.test(
			"파일 이름으로 접근하는 멤버는 통과한다(Config/Faction.luau → Config.Faction)",
			function()
				local report = ApiNames.check({
					file("src/shared/Config/Faction.luau", "return { MonsterCap = 10 }"),
					file("src/server/Services/FactionService.luau", "return {}"),
					file(
						"src/server/init.server.luau",
						"local cap = Config.Faction.MonsterCap\nlocal s = ctx.Services.FactionService"
					),
				}, known, {})
				t.expect(report.Problems).toEqual({})
			end
		)

		t.test("문자열·주석 안의 이름은 보고하지 않는다", function()
			local report = ApiNames.check(
				{ file("src/a.luau", 'local s = "a.typo" -- b.typo2\n--[[ c:typo3() ]]') },
				known,
				{}
			)
			t.expect(report.Problems).toEqual({})
		end)

		t.test("숫자 리터럴과 .. 연결은 보고하지 않는다", function()
			local report = ApiNames.check(
				{ file("src/a.luau", 'local a = 1.5 .. "x" .. 2 .. .5 .. f(...)') },
				known,
				{}
			)
			t.expect(report.Problems).toEqual({})
		end)

		t.test(
			"보고 한 줄은 '경로:줄 존재하지 않는 API 의심: .이름' 형식이다(메서드는 :이름)",
			function()
				t.expect(ApiNames.formatProblem({ Path = "src/a.luau", Line = 2, Kind = ".", Name = "Anchord" }))
					.toBe("src/a.luau:2 존재하지 않는 API 의심: .Anchord")
				t.expect(ApiNames.formatProblem({ Path = "src/b.luau", Line = 10, Kind = ":", Name = "Typo" }))
					.toBe("src/b.luau:10 존재하지 않는 API 의심: :Typo")
			end
		)

		t.test("점검할 파일이 없으면 문제도 없다", function()
			local report = ApiNames.check({}, known, allow)
			t.expect(report.Problems).toEqual({})
			t.expect(report.Used).toEqual({})
		end)

		t.test(
			"결과의 Used 는 접근된 모든 이름, Defined 는 저장소가 정의한 이름(파일 이름 포함)이다",
			function()
				local report = ApiNames.check({
					file("src/shared/Config/Faction.luau", "return { MonsterCap = 10 }"),
					file("src/a.luau", "local x = Config.Faction.MonsterCap\nx.Parent = nil"),
				}, known, {})
				t.expect(sortedKeys(report.Used)).toEqual({ "Faction", "MonsterCap", "Parent" })
				t.expect(missingFrom(report.Defined, { "Faction", "MonsterCap", "Config", "src", "shared" }))
					.toEqual({})
			end
		)

		t.test("이상한 입력(깨진 구문·잘린 소스)도 오류 없이 처리한다", function()
			local garbage = {
				"",
				'"',
				"'abc",
				"[[",
				"--[[",
				"`",
				"`{",
				"`{{",
				"}",
				"{",
				"a.",
				".",
				":",
				"a:",
				"a:b",
				"function",
				"function a.",
				"function a<",
				"function (",
				"local",
				"local x:",
				"for",
				"type",
				"type X",
				"export type",
				"x.y.z =",
				"\255\254\0",
				string.rep("(", 200) .. string.rep(")", 200),
				string.rep("a.", 1000) .. "b",
			}
			for _, source in garbage do
				t.expect(function()
					ApiNames.check({ file("src/g.luau", source) }, known, allow)
				end).never
					.toThrow()
			end
		end)

		t.test("큰 소스(약 2만 줄)도 5초 안에 처리한다", function()
			local lines = {}
			for i = 1, 5000 do
				table.insert(
					lines,
					"local value" .. i .. ' = part.Anchored and workspace:GetService("x") -- comment.hidden'
				)
				table.insert(
					lines,
					"function Mod.run" .. i .. "(a: number, b: { [string]: number }): number return a.b end"
				)
				table.insert(
					lines,
					"local s" .. i .. " = [[ long.hidden ]] .. 'x.hidden' .. `y {value" .. i .. ".Parent}`"
				)
				table.insert(lines, "local t" .. i .. " = { field" .. i .. " = 1.5e3, other = part.Parent }")
			end
			local startedAt = os.clock()
			local report = ApiNames.check({ file("src/big.luau", table.concat(lines, "\n")) }, known, {})
			t.expect(os.clock() - startedAt).toBeLessThan(5)
			t.expect(report.Problems).toEqual({})
		end)
	end)

	----------------------------------------------------------------------
	-- 설계로 받아들인 한계(오탐 0 을 위해 이름 집합을 넓게 잡는다)를 문서화한다. 도구를 더 엄격하게 바꾸면 이 테스트를 고친다.
	t.describe("알려진 한계", function()
		t.test(
			"저장소 어딘가에 같은 이름이 정의돼 있으면 통과한다(지역 변수 health 가 있으면 .health 오타도 통과)",
			function()
				local report = ApiNames.check({
					file("src/a.luau", "local health = 5"),
					file("src/b.luau", "humanoid.health = 0"),
				}, { Health = true }, {})
				t.expect(report.Problems).toEqual({})
			end
		)

		t.test(
			"값의 타입을 모르므로 이름이 어느 클래스의 것인지는 보지 않는다(known 에 있으면 어떤 값에 써도 통과)",
			function()
				local report = ApiNames.check(
					{ file("src/a.luau", "workspace:GetPlayers()") },
					{ GetPlayers = true },
					{}
				)
				t.expect(report.Problems).toEqual({})
			end
		)

		t.test(
			"정의가 전혀 없는 소문자 오타는 잡는다(위 한계는 같은 이름이 정의된 경우에만)",
			function()
				local report = ApiNames.check({ file("src/a.luau", "humanoid.health = 0") }, { Health = true }, {})
				t.expect(#report.Problems).toBe(1)
				t.expect(report.Problems[1].Name).toBe("health")
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("허용 목록 점검(참고용)", function()
		local entries = {
			{ Name = "GetPlayers", Line = 1, Reason = "r" },
			{ Name = "OldName", Line = 2, Reason = "r" },
			{ Name = "Anchored", Line = 3, Reason = "r" },
		}
		local known = { Anchored = true }

		t.test("코드가 접근하지 않는 허용 이름은 Unused 로 알려 준다", function()
			local audit = ApiNames.auditAllowList(entries, known, { GetPlayers = true })
			t.expect(audit.Unused).toEqual({ "OldName" })
		end)

		t.test("알려진 이름과 겹치는 허용 이름은 Redundant 로 알려 준다", function()
			local audit = ApiNames.auditAllowList(entries, known, { GetPlayers = true, Anchored = true })
			t.expect(audit.Redundant).toEqual({ "Anchored" })
		end)

		t.test("모두 쓰이고 모르는 이름이면 둘 다 빈 목록이다", function()
			local audit = ApiNames.auditAllowList({ entries[1] }, known, { GetPlayers = true })
			t.expect(audit).toEqual({ Unused = {}, Redundant = {} })
		end)
	end)

	----------------------------------------------------------------------
	t.describe("저장소 실물(있을 때만)", function()
		t.test("실제 허용 파일이 형식에 맞다(이름·이유 주석 필수, 중복 없음)", function()
			local parsed = ApiNames.parseAllowList(t.readFile("tools/check/apinames_allow.txt"))
			local messages = {}
			for _, problem in parsed.Problems do
				table.insert(messages, problem.Line .. ": " .. problem.Message)
			end
			t.expect(messages).toEqual({})
			t.expect(parsed.Duplicates).toEqual({})
			t.expect(#parsed.Entries).toBeGreaterThan(0)
		end)

		t.test(
			"실제 roblox.yml 의 구조가 예상과 같다(대표 이름이 모두 알려지고 수 초 안에 읽힌다)",
			function()
				local readable, text = pcall(t.readFile, "roblox.yml")
				if not readable then
					return -- roblox.yml 은 selene generate-roblox-std 가 만드는 생성물이라 없을 수 있다(scripts/check 가 만든다)
				end
				local startedAt = os.clock()
				local known, reason = ApiNames.buildKnownNames(serde.decode("yaml", text))
				local elapsed = os.clock() - startedAt
				t.expect(reason).toBeNil()
				t.expect(missingFrom(known, {
					"FindFirstChild", -- structs 멤버(Instance 메서드)
					"Connect", -- structs 의 Event
					"Anchored", -- structs 속성
					"PlayerAdded", -- roblox_classes events
					"CharacterAutoLoads", -- roblox_classes properties
					"Players", -- 클래스 이름
					"Material", -- globals 의 Enum.Material.*
					"new", -- globals 의 Vector3.new
					"format", -- 표준 라이브러리
				})).toEqual({})
				t.expect(elapsed).toBeLessThan(10)
			end
		)
	end)
end
