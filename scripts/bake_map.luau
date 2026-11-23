--!nonstrict
-- 맵 지형 굽기(D-407). 프로젝트 루트(ProjectKaiju)에서 실행한다:
--
--     lune run scripts/bake_map                 지형을 Studio 에서 한 번 만들어 장소 파일에 굽고 baked/terrain.manifest.json 을 갱신한다
--     lune run scripts/bake_map --from 파일.rbxl   Studio 단계 없이, 이미 구운 장소 파일을 검사하고 manifest 만 갱신한다
--
-- 왜: 서버가 켜질 때마다 지형을 만들면 약 100~120초가 걸린다(D-406 측정). 시드가 고정이라 지형은 늘 같으므로 미리 만들어 장소 파일에 넣어 두면
-- 서버는 "구운 지형 열쇠(Workspace Attr.TerrainBakeKey)가 지금 계획·지형 설정과 같다"만 확인하고 지형 생성을 건너뛴다(src/server/Map/TerrainPhase).
--
-- 하는 일(Windows + Roblox Studio 필요, 보통 2~4분):
--   1. rojo build 로 장소 파일을 만들고 Workspace 속성 KaijuBakeRequest = true 를 넣는다(build/bake/).
--   2. 굽기 플러그인(tools/map/bake/KaijuTerrainBake.plugin.luau)을 Studio 플러그인 폴더에 잠깐 복사한다(끝나면 지운다).
--   3. Studio 로 그 파일을 열면 플러그인이 편집 모드에서 계획 → 지형을 만들고(서버와 같은 코드) `[BAKE] DONE` 을 출력한다.
--   4. 이 스크립트가 Studio 창에 Ctrl+S 를 보내 저장하고 Studio 를 닫는다.
--   5. 저장된 파일을 읽어 Terrain 데이터와 열쇠를 검사하고, 지금 소스의 지형 지문(tools/map/lib/TerrainBakeData)과 맞는지 확인한 뒤 manifest 를 쓴다.
-- 결과 장소 파일: build/ProjectKaiju.baked.rbxl (git 에 넣지 않는다). 지형 보관용이다 — 스크립트는 굽던 때의 옛 것이라, 게시용 파일은 `lune run scripts/build_release` 로 만든다(D-412).
-- 맵 계획·시드·지형 설정(Config.Map, Config.MapBuild.Terrain)이나 지형 규칙 코드를 바꾸면 다시 구워야 하고, 안 구우면 `lune run scripts/check` 가 실패한다.
--
-- 조건: Roblox Studio 가 열려 있으면 안 된다(플러그인은 Studio 시작 때 읽힌다. 열려 있는 창을 닫지 않으려고 중단한다).

local datetime = require("@lune/datetime")
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local task = require("@lune/task")
local TerrainBakeData = require("../tools/map/lib/TerrainBakeData")

local IS_WINDOWS = process.os == "windows"
local HOME = process.env.USERPROFILE or process.env.HOME or ""
local ROKIT_BIN = HOME .. "/.rokit/bin"
local LOCAL_APP_DATA = process.env.LOCALAPPDATA or ""

local RAW_PLACE = "build/bake/ProjectKaiju.raw.rbxl"
local BAKED_PLACE = "build/ProjectKaiju.baked.rbxl"
local MANIFEST = "baked/terrain.manifest.json"
local PLUGIN_SOURCE = "tools/map/bake/KaijuTerrainBake.plugin.luau"
local PLUGIN_NAME = "KaijuTerrainBake.lua"

local BAKE_TIMEOUT_SECONDS = 900 -- 굽기 플러그인이 끝나기를 기다리는 최대 시간(보통 100초 안팎)
local SAVE_TIMEOUT_SECONDS = 180 -- 저장이 끝나기를 기다리는 최대 시간(보통 5초)
local POLL_SECONDS = 3
local MIN_TERRAIN_BYTES = 1000000 -- Terrain.SmoothGrid 가 이보다 작으면 지형이 안 구워진 것으로 본다(실제 약 2600만 바이트)

local function fail(message: string)
	print("굽기 실패: " .. message)
	process.exit(1)
end

local function tool(name: string): string
	local exe = ROKIT_BIN .. "/" .. name .. (IS_WINDOWS and ".exe" or "")
	if fs.isFile(exe) then
		return exe
	end
	return name
end

local function psRun(script: string): { ok: boolean, stdout: string, stderr: string }
	return process.exec(
		"powershell",
		{ "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script }
	)
end

local function now(): number
	return datetime.now().unixTimestampMillis / 1000
end

----------------------------------------------------------------------
-- 저장된 장소 파일 검사 + manifest
----------------------------------------------------------------------

local function inspectBaked(path: string): any
	if not fs.isFile(path) then
		fail("장소 파일이 없다: " .. path)
	end
	local game = roblox.deserializePlace(fs.readFile(path))
	local workspace = game:GetService("Workspace")
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if terrain == nil then
		fail("장소 파일에 Terrain 이 없다")
	end
	local grid = terrain.SmoothGrid
	local physicsGrid = terrain.PhysicsGrid
	if type(grid) ~= "string" or #grid < MIN_TERRAIN_BYTES then
		fail("Terrain 데이터가 비어 있거나 너무 작다(지형이 구워지지 않았다)")
	end
	return {
		PlanHash = workspace:GetAttribute("MapPlanHash"),
		BakeKey = workspace:GetAttribute("TerrainBakeKey"),
		Request = workspace:GetAttribute("KaijuBakeRequest"),
		SmoothGridBytes = #grid,
		PhysicsGridBytes = if type(physicsGrid) == "string" then #physicsGrid else 0,
		SmoothGridSha256 = serde.hash("sha256", grid),
		PhysicsGridSha256 = if type(physicsGrid) == "string" then serde.hash("sha256", physicsGrid) else "",
	}
end

local function writeManifest(placePath: string)
	local info = inspectBaked(placePath)
	if info.Request ~= nil then
		fail("장소 파일에 굽기 요청 속성(KaijuBakeRequest)이 남아 있다")
	end
	print("지금 소스의 지형 지문을 계산한다(약 30초) ...")
	local current = TerrainBakeData.compute()
	if info.PlanHash ~= current.PlanHash then
		fail(
			string.format(
				"구운 파일의 계획 해시(%s)가 지금 소스의 계획 해시(%s)와 다르다. 구운 뒤에 맵 설정이 바뀌었거나 Studio 와 Lune 의 계획이 어긋났다",
				tostring(info.PlanHash),
				current.PlanHash
			)
		)
	end
	if info.BakeKey ~= current.BakeKey then
		fail(
			string.format(
				"구운 파일의 열쇠(%s)가 지금 소스의 열쇠(%s)와 다르다. 지형 설정이 바뀌었는지 확인한다",
				tostring(info.BakeKey),
				current.BakeKey
			)
		)
	end
	local manifest = {
		Format = 1,
		PlanHash = current.PlanHash,
		BakeKey = current.BakeKey,
		VoxelDigest = current.VoxelDigest,
		SmoothGridSha256 = info.SmoothGridSha256, -- 구운 장소 파일의 Terrain 데이터 지문(scripts/build_release 가 "이 파일이 이 manifest 가 가리키는 구운 파일인가"를 확인한다)
		PhysicsGridSha256 = info.PhysicsGridSha256,
		Ops = current.Ops,
		Blocks = current.Blocks,
		VoxelChunks = current.VoxelChunks,
		VoxelCells = current.VoxelCells,
		BakedOn = datetime.now():formatLocalTime("%Y-%m-%d", "en-us"),
		Note = "scripts/bake_map 이 쓴다. tests/unit/map/terrain_bake.spec 이 지금 소스와 맞는지 검사한다. 맵 설정·지형 규칙을 바꿨으면 lune run scripts/bake_map 으로 다시 굽는다.",
	}
	if not fs.isDir("baked") then
		fs.writeDir("baked")
	end
	fs.writeFile(MANIFEST, serde.encode("json", manifest, true) .. "\n")
	print(
		string.format(
			"구운 지형 확인 완료: 계획 %s · 열쇠 %s · Terrain %.1f MB(+물리 %.1f MB) · 연산 %d · 칸 %d",
			current.PlanHash,
			current.BakeKey,
			info.SmoothGridBytes / 1048576,
			info.PhysicsGridBytes / 1048576,
			current.Ops,
			current.VoxelCells
		)
	)
	print("manifest: " .. MANIFEST)
end

----------------------------------------------------------------------
-- 입력 해석
----------------------------------------------------------------------

local args = process.args
if args[1] == "--from" then
	if args[2] == nil then
		print("사용법: lune run scripts/bake_map --from <구운 장소 파일.rbxl>")
		process.exit(2)
	end
	writeManifest(args[2])
	process.exit(0)
end
if args[1] ~= nil then
	print("사용법: lune run scripts/bake_map   |   lune run scripts/bake_map --from <구운 장소 파일.rbxl>")
	process.exit(2)
end

if not IS_WINDOWS then
	fail("굽기는 Windows 의 Roblox Studio 에서만 한다")
end

local running = psRun("(Get-Process RobloxStudioBeta -ErrorAction SilentlyContinue | Measure-Object).Count")
if tonumber(string.match(running.stdout, "%d+") or "0") > 0 then
	fail(
		"Roblox Studio 가 열려 있다. 열려 있는 Studio 를 모두 닫은 뒤 다시 실행한다(플러그인이 Studio 시작 때 읽히고, 열려 있는 창을 닫지 않으려는 안전장치)"
	)
end

local studio = psRun(
	'(Get-ChildItem "$env:LOCALAPPDATA\\Roblox\\Versions\\version-*\\RobloxStudioBeta.exe" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName'
)
local studioExe = string.gsub(studio.stdout, "%s+$", "")
if studioExe == "" then
	fail("Roblox Studio(RobloxStudioBeta.exe)를 찾지 못했다")
end

----------------------------------------------------------------------
-- 1. 굽기용 장소 파일
----------------------------------------------------------------------

if not fs.isDir("build") then
	fs.writeDir("build")
end
if not fs.isDir("build/bake") then
	fs.writeDir("build/bake")
end
print("1/5 장소 파일을 만든다(rojo build) ...")
local built = process.exec(tool("rojo"), { "build", "-o", RAW_PLACE })
if not built.ok then
	fail("rojo build 실패:\n" .. built.stdout .. built.stderr)
end
do
	local game = roblox.deserializePlace(fs.readFile(RAW_PLACE))
	game:GetService("Workspace"):SetAttribute("KaijuBakeRequest", true)
	fs.writeFile(BAKED_PLACE, roblox.serializePlace(game))
end
local startBytes = #fs.readFile(BAKED_PLACE)
local startStamp = fs.metadata(BAKED_PLACE).modifiedAt.unixTimestampMillis

----------------------------------------------------------------------
-- 2~4. 플러그인 설치 → Studio 열기 → 굽기 대기 → 저장 → 닫기
----------------------------------------------------------------------

local pluginDir = LOCAL_APP_DATA .. "/Roblox/Plugins"
local pluginTarget = pluginDir .. "/" .. PLUGIN_NAME
local logDir = LOCAL_APP_DATA .. "/Roblox/logs"
local studioPid: number? = nil

local function cleanup()
	if studioPid ~= nil then
		psRun(
			string.format(
				"$p = Get-Process -Id %d -ErrorAction SilentlyContinue; if ($p) { $null = $p.CloseMainWindow(); if (-not $p.WaitForExit(15000)) { $p.Kill() } }",
				studioPid
			)
		)
		studioPid = nil
	end
	if fs.isFile(pluginTarget) then
		fs.removeFile(pluginTarget)
	end
end

local function run()
	print("2/5 굽기 플러그인을 Studio 플러그인 폴더에 복사한다")
	if not fs.isDir(pluginDir) then
		fs.writeDir(pluginDir)
	end
	fs.writeFile(pluginTarget, fs.readFile(PLUGIN_SOURCE))

	local knownLogs = {}
	if fs.isDir(logDir) then
		for _, name in fs.readDir(logDir) do
			knownLogs[name] = true
		end
	end

	print("3/5 Studio 로 장소 파일을 열고 지형이 만들어지기를 기다린다(약 2분) ...")
	local started = psRun(
		string.format(
			"$p = Start-Process '%s' -ArgumentList '\"%s\"' -PassThru; $p.Id",
			studioExe,
			string.gsub(process.cwd .. BAKED_PLACE, "/", "\\")
		)
	)
	studioPid = tonumber(string.match(started.stdout, "%d+"))
	if studioPid == nil then
		fail("Studio 를 시작하지 못했다: " .. started.stdout .. started.stderr)
	end

	local deadline = now() + BAKE_TIMEOUT_SECONDS
	local logPath: string? = nil
	local finished = false
	local lastProgress = ""
	while now() < deadline do
		task.wait(POLL_SECONDS)
		if logPath == nil then
			for _, name in fs.readDir(logDir) do
				if knownLogs[name] == nil and string.find(name, "Studio", 1, true) ~= nil then
					local ok, text = pcall(fs.readFile, logDir .. "/" .. name)
					if ok and string.find(text, "[BAKE]", 1, true) ~= nil then
						logPath = logDir .. "/" .. name
					end
				end
			end
		end
		if logPath ~= nil then
			local ok, text = pcall(fs.readFile, logPath)
			if ok then
				local progress = string.match(text, ".*%[BAKE%] ([^\r\n]*)")
				if progress ~= nil and progress ~= lastProgress then
					lastProgress = progress
					print("   [BAKE] " .. progress)
				end
				if string.find(text, "[BAKE] FAILED", 1, true) ~= nil then
					fail("굽기 플러그인이 실패했다. Studio 로그: " .. logPath)
				end
				if string.find(text, "[BAKE] DONE", 1, true) ~= nil then
					finished = true
					break
				end
			end
		end
	end
	if not finished then
		fail(
			"굽기가 "
				.. BAKE_TIMEOUT_SECONDS
				.. "초 안에 끝나지 않았다(Studio 로그: "
				.. tostring(logPath)
				.. ")"
		)
	end

	print("4/5 장소 파일을 저장한다(Ctrl+S) ...")
	local sent = psRun(string.format(
		[[
Add-Type @"
using System; using System.Runtime.InteropServices;
public class KaijuWin { [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c); [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h); }
"@
Add-Type -AssemblyName System.Windows.Forms
$p = Get-Process -Id %d
[KaijuWin]::ShowWindow($p.MainWindowHandle, 9) | Out-Null
[KaijuWin]::SetForegroundWindow($p.MainWindowHandle) | Out-Null
Start-Sleep -Seconds 2
[System.Windows.Forms.SendKeys]::SendWait('^s')
'sent'
]],
		studioPid
	))
	if string.find(sent.stdout, "sent", 1, true) == nil then
		fail("Studio 창에 저장 키를 보내지 못했다: " .. sent.stdout .. sent.stderr)
	end

	local saveDeadline = now() + SAVE_TIMEOUT_SECONDS
	local lastSize = -1
	local stable = 0
	while now() < saveDeadline do
		task.wait(2)
		local stamp = fs.metadata(BAKED_PLACE).modifiedAt.unixTimestampMillis
		local size = #fs.readFile(BAKED_PLACE)
		if stamp > startStamp and size > startBytes and size == lastSize then
			stable += 1
		else
			stable = 0
		end
		lastSize = size
		if stable >= 3 then
			break
		end
	end
	if stable < 3 then
		fail("저장이 끝나지 않았다. Studio 창에 저장 대화상자가 떠 있는지 확인한다")
	end
end

local ok, err = pcall(run)
cleanup()
if not ok then
	fail(tostring(err))
end

print("5/5 구운 파일을 검사하고 manifest 를 쓴다 ...")
writeManifest(BAKED_PLACE)
print("")
print("완료. 구운 장소 파일: " .. BAKED_PLACE)
print(
	"게시하려면 이 파일을 직접 열지 말고 `lune run scripts/build_release` 로 게시용 파일(최신 스크립트 + 이 지형)을 만들어 그 파일을 Studio 에서 열고 게시한다(이 구운 파일의 스크립트는 굽던 때의 옛 것이다)."
)
