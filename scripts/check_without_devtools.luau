--!nonstrict
-- 작업 트리는 그대로 두고 별도 복사본에서 출시 구성을 검증한다.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

local root = process.cwd .. "/build/release-" .. serde.hash("sha256", tostring(os.clock()) .. tostring(math.random()))
local function copyWithoutDevTools(source, destination)
	fs.writeDir(destination)
	for _, name in fs.readDir(source) do
		local path = source .. "/" .. name
		if fs.isDir(path) then
			if name:lower() ~= "devtools" then
				copyWithoutDevTools(path, destination .. "/" .. name)
			end
		else
			fs.copy(path, destination .. "/" .. name)
		end
	end
end

local function run(program, args)
	local path = (process.env.USERPROFILE or process.env.HOME or "") .. "/.rokit/bin/" .. program
	if process.os == "windows" then
		path ..= ".exe"
	end
	local result = process.exec(if fs.isFile(path) then path else program, args, { cwd = root })
	print(result.stdout .. result.stderr)
	assert(result.ok, program .. " 실패")
end

local ok, err = pcall(function()
	if not fs.isDir("build") then
		fs.writeDir("build")
	end
	fs.writeDir(root)
	copyWithoutDevTools("src", root .. "/src")
	for _, path in { "tests", "assets", "models", "tools", "scripts", "docs", "baked" } do
		fs.copy(path, root .. "/" .. path)
	end
	for _, path in { "default.project.json", "README.md", "AGENTS.md", "roblox.yml", "PROGRESS.md" } do
		fs.copy(path, root .. "/" .. path)
	end
	-- 스위치가 남은 상태에서도 폴더가 없으면 빌드·게임 코드에 의존성이 없어야 한다.
	run("rojo", { "build", "default.project.json", "-o", "NoDevTools.rbxl" })
	run("lune", { "run", "tests/run" })
	local debugPath = root .. "/src/shared/Config/Debug.luau"
	local debugSource = fs.readFile(debugPath)
	local disabled, changed = debugSource:gsub("(DevTools%s*=%s*{%s*Enabled%s*=%s*)true", "%1false", 1)
	assert(
		changed == 1 or string.find(debugSource, "DevTools%s*=%s*{%s*Enabled%s*=%s*false") ~= nil,
		"DevTools 출시 스위치를 찾지 못했습니다"
	)
	fs.writeFile(debugPath, disabled)
	run("lune", { "run", "scripts/release_check" })
end)
if fs.isDir(root) then
	fs.removeDir(root)
end
if not ok then
	print(tostring(err))
	process.exit(1)
end
