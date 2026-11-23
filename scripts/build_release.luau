--!nonstrict
-- 게시용 장소 파일 만들기(D-412). 프로젝트 루트(ProjectKaiju)에서 실행한다:
--
--     lune run scripts/build_release               build/ProjectKaiju.publish.rbxl 을 만든다(테스트 게시용: DevTools 포함, 지금 하던 방식 그대로)
--     lune run scripts/build_release --release     build/ProjectKaiju.release.rbxl 을 만든다(출시용: DevTools 폴더 제거 + Config.Debug.DevTools.Enabled = false)
--     옵션: --baked 파일.rbxl (구운 파일 위치, 기본 build/ProjectKaiju.baked.rbxl) · --out 파일.rbxl (결과 위치)
--
-- 왜: 구운 장소 파일(build/ProjectKaiju.baked.rbxl)은 굽던 때의 옛 스크립트를 담고 있다. 사람이 Studio 에서 열어 Rojo 로 동기화하는 것을 빠뜨리면 옛 스크립트가
-- 게시된다. 이 명령은 "지금 소스로 새로 rojo build 한 장소 파일"에 "구운 파일의 지형 데이터와 열쇠"만 옮겨, 그대로 열어서 게시하면 되는 파일을 만든다.
-- 지형은 다시 굽지 않는다(Studio 를 쓰지 않는다). 걸리는 시간은 약 1~2분(대부분 지금 소스의 지형 지문 계산).
--
-- 순서:
--   1. 구운 파일 확인: 계획 해시·열쇠·지형 데이터 지문이 지금 소스와 baked/terrain.manifest.json 에 맞는가. 안 맞으면 실패하고 다시 굽는 방법을 알려 준다.
--   2. 출시 점검: DevTools 폴더를 뺀 복사본에서 scripts/release_check(DevTools 스위치 꺼짐·폴더 없음)를 돌린다(테스트 게시용 파일을 만들 때도 출시 구성이 되는지 본다).
--   3. rojo build 로 새 장소 파일을 만든다(--release 면 DevTools 를 뺀 복사본에서).
--   4. 구운 파일의 지형을 새 장소 파일로 옮기고 저장한다.
--   5. 결과 파일을 다시 읽어 검사한다: 모든 스크립트가 지금 소스와 글자까지 같은가, 남는·빠진 스크립트가 없는가, 프로젝트 설정(SignalBehavior·스트리밍 등)이 들어 있는가,
--      지형 데이터·열쇠가 구운 파일과 같은가, 굽기 요청 속성이 없는가(--release 면 DevTools 가 없고 스위치가 꺼져 있는가).
-- 하나라도 실패하면 결과 파일을 남기지 않고 0 이 아닌 코드로 끝난다.

local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local ReleasePlace = require("../tools/release/lib/ReleasePlace")
local TerrainBakeData = require("../tools/map/lib/TerrainBakeData")

local IS_WINDOWS = process.os == "windows"
local HOME = process.env.USERPROFILE or process.env.HOME or ""
local ROKIT_BIN = HOME .. "/.rokit/bin"

local DEFAULT_BAKED = "build/ProjectKaiju.baked.rbxl"
local MANIFEST = "baked/terrain.manifest.json"
local PROJECT = "default.project.json"
local HOW_TO_REBAKE =
	"지형을 다시 굽는다: Roblox Studio 를 모두 닫은 뒤 `lune run scripts/bake_map` (약 3~4분) → baked/terrain.manifest.json 커밋 → 다시 `lune run scripts/build_release`."

local function fail(message: string)
	error({ Release = message }, 0)
end

local function tool(name: string): string
	local exe = ROKIT_BIN .. "/" .. name .. (IS_WINDOWS and ".exe" or "")
	if fs.isFile(exe) then
		return exe
	end
	return name
end

local function run(program: string, args: { string }, cwd: string?): { ok: boolean, output: string }
	local result = process.exec(tool(program), args, if cwd ~= nil then { cwd = cwd } else nil)
	return { ok = result.ok, output = result.stdout .. result.stderr }
end

local function lastLines(text: string, count: number): string
	local lines = string.split(text, "\n")
	local from = math.max(#lines - count + 1, 1)
	return table.concat(lines, "\n", from, #lines)
end

-- DevTools 폴더(이름이 devtools 인 폴더, 대소문자 무시)를 뺀 복사본을 만든다(scripts/check_without_devtools 와 같은 규칙).
local function copyWithoutDevTools(source: string, destination: string)
	fs.writeDir(destination)
	for _, name in fs.readDir(source) do
		local path = source .. "/" .. name
		if fs.isDir(path) then
			if string.lower(name) ~= "devtools" then
				copyWithoutDevTools(path, destination .. "/" .. name)
			end
		else
			fs.copy(path, destination .. "/" .. name)
		end
	end
end

-- 출시 구성 복사본: src(DevTools 제거, 스위치 꺼짐) + rojo build 에 필요한 폴더 + release_check 스크립트
local function makeReleaseTree(root: string)
	fs.writeDir(root)
	copyWithoutDevTools("src", root .. "/src")
	for _, path in { "assets", "models" } do
		if fs.isDir(path) then
			fs.copy(path, root .. "/" .. path)
		end
	end
	fs.writeDir(root .. "/scripts")
	fs.copy("scripts/release_check.luau", root .. "/scripts/release_check.luau")
	fs.copy(PROJECT, root .. "/" .. PROJECT)
	local debugPath = root .. "/src/shared/Config/Debug.luau"
	local source = fs.readFile(debugPath)
	local changed = 0
	source, changed = string.gsub(source, "(DevTools%s*=%s*{%s*Enabled%s*=%s*)true", "%1false", 1)
	if changed ~= 1 and string.find(source, "DevTools%s*=%s*{%s*Enabled%s*=%s*false") == nil then
		fail("Config.Debug 에서 DevTools 출시 스위치를 찾지 못했다")
	end
	fs.writeFile(debugPath, source)
end

local function parseArgs(args: { string }): { Release: boolean, Baked: string, Out: string? }
	local parsed = { Release = false, Baked = DEFAULT_BAKED, Out = nil }
	local index = 1
	while index <= #args do
		local arg = args[index]
		if arg == "--release" then
			parsed.Release = true
		elseif arg == "--baked" and args[index + 1] ~= nil then
			parsed.Baked = args[index + 1]
			index += 1
		elseif arg == "--out" and args[index + 1] ~= nil then
			parsed.Out = args[index + 1]
			index += 1
		else
			print(
				"사용법: lune run scripts/build_release [--release] [--baked 구운파일.rbxl] [--out 결과파일.rbxl]"
			)
			process.exit(2)
		end
		index += 1
	end
	return parsed
end

local options = parseArgs(process.args)
local outPath = options.Out
	or (if options.Release then "build/ProjectKaiju.release.rbxl" else "build/ProjectKaiju.publish.rbxl")
local kind = if options.Release then "출시용(DevTools 제거)" else "테스트 게시용(DevTools 포함)"

local workRoot = "build/release-"
	.. string.sub(serde.hash("sha256", tostring(os.clock()) .. tostring(math.random())), 1, 12)

local function build()
	if not fs.isFile(PROJECT) then
		fail("프로젝트 루트(default.project.json 이 있는 폴더)에서 실행한다")
	end
	if not fs.isDir("build") then
		fs.writeDir("build")
	end

	---- 1. 구운 파일 확인
	print(
		"1/5 구운 지형 파일을 확인한다 ("
			.. options.Baked
			.. ", 지금 소스의 지형 지문 계산 약 1~2분) ..."
	)
	if not fs.isFile(options.Baked) then
		fail("구운 장소 파일이 없다: " .. options.Baked .. "\n" .. HOW_TO_REBAKE)
	end
	if not fs.isFile(MANIFEST) then
		fail("baked/terrain.manifest.json 이 없다.\n" .. HOW_TO_REBAKE)
	end
	local baked = roblox.deserializePlace(fs.readFile(options.Baked))
	local bakedInfo = ReleasePlace.terrainInfo(baked)
	local manifest = serde.decode("json", fs.readFile(MANIFEST))
	local current = TerrainBakeData.compute()
	local problems = ReleasePlace.checkBaked(bakedInfo, current, manifest)
	for _, problem in TerrainBakeData.diff(manifest, current) do
		table.insert(problems, "manifest 가 지금 소스와 다르다: " .. tostring(problem))
	end
	if #problems > 0 then
		fail(
			"구운 지형이 지금 소스와 맞지 않는다:\n  - "
				.. table.concat(problems, "\n  - ")
				.. "\n"
				.. HOW_TO_REBAKE
		)
	end
	print(
		string.format(
			"   맞다: 계획 %s · 열쇠 %s · Terrain %.1f MB",
			tostring(bakedInfo.PlanHash),
			tostring(bakedInfo.BakeKey),
			bakedInfo.SmoothGridBytes / 1048576
		)
	)

	---- 2. 출시 점검 + (출시용이면) 출시 구성 복사본
	print("2/5 출시 점검을 한다(DevTools 를 뺀 복사본에서 scripts/release_check) ...")
	makeReleaseTree(workRoot)
	local checked = run("lune", { "run", "scripts/release_check" }, workRoot)
	if not checked.ok then
		fail("출시 점검 실패:\n" .. lastLines(checked.output, 30))
	end
	print("   " .. string.gsub(lastLines(string.gsub(checked.output, "%s+$", ""), 1), "%s+$", ""))

	---- 3. rojo build
	local sourceRoot = if options.Release then workRoot else "."
	print("3/5 지금 소스로 장소 파일을 만든다(rojo build, " .. kind .. ") ...")
	local freshPath = workRoot .. "/fresh.rbxl"
	local built = run(
		"rojo",
		{ "build", PROJECT, "-o", if options.Release then "fresh.rbxl" else freshPath },
		if options.Release then workRoot else nil
	)
	if not built.ok then
		fail("rojo build 실패:\n" .. lastLines(built.output, 30))
	end
	if not fs.isFile(freshPath) then
		fail("rojo build 결과 파일을 찾지 못했다: " .. freshPath)
	end

	---- 4. 지형 옮기기
	print("4/5 구운 지형을 새 장소 파일로 옮기고 저장한다 ...")
	local fresh = roblox.deserializePlace(fs.readFile(freshPath))
	ReleasePlace.mergeTerrain(baked, fresh)
	local tempOut = workRoot .. "/result.rbxl"
	fs.writeFile(tempOut, roblox.serializePlace(fresh))

	---- 5. 결과 검사(저장한 파일을 다시 읽어서)
	print("5/5 결과 파일을 다시 읽어 검사한다(스크립트·설정·지형) ...")
	local project = serde.decode("json", fs.readFile(sourceRoot .. "/" .. PROJECT))
	local result = roblox.deserializePlace(fs.readFile(tempOut))
	local scriptCount = 0
	for _ in ReleasePlace.expectedScripts(project, sourceRoot) do
		scriptCount += 1
	end
	local verifyProblems = ReleasePlace.verify({
		Place = result,
		Project = project,
		Root = sourceRoot,
		Baked = bakedInfo,
		Release = options.Release,
	})
	if #verifyProblems > 0 then
		local shown = {}
		for index = 1, math.min(#verifyProblems, 20) do
			shown[index] = verifyProblems[index]
		end
		fail(
			string.format("결과 파일 검사 실패(%d건):\n  - ", #verifyProblems)
				.. table.concat(shown, "\n  - ")
				.. (if #verifyProblems > #shown then "\n  - ... 외 " .. (#verifyProblems - #shown) .. "건" else "")
		)
	end

	if fs.isFile(outPath) then
		fs.removeFile(outPath)
	end
	fs.copy(tempOut, outPath)
	return { ScriptCount = scriptCount, Size = #fs.readFile(outPath), Info = bakedInfo }
end

local ok, result = pcall(build)
if fs.isDir(workRoot) then
	fs.removeDir(workRoot)
end
if not ok then
	if type(result) == "table" and result.Release ~= nil then
		print("게시용 파일 만들기 실패: " .. result.Release)
	else
		print("게시용 파일 만들기 실패(점검 스크립트 오류): " .. tostring(result))
	end
	process.exit(1)
end

print("")
print(
	string.format(
		"완료(%s): %s (%.1f MB) — 스크립트 %d개가 지금 소스와 같고, 지형은 구운 파일 그대로(계획 %s · 열쇠 %s)다.",
		kind,
		outPath,
		result.Size / 1048576,
		result.ScriptCount,
		tostring(result.Info.PlanHash),
		tostring(result.Info.BakeKey)
	)
)
print(
	"게시 방법: 이 파일을 Roblox Studio 에서 열고 → 게시(Publish) 한다. Rojo 동기화는 필요 없다(해도 무방)."
)
