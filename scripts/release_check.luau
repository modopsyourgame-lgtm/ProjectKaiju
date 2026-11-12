--!nonstrict
local fs = require("@lune/fs")
local process = require("@lune/process")
local Debug = require("../src/shared/Config/Debug")

local function findFolders(root, found)
	for _, name in fs.readDir(root) do
		local path = root .. "/" .. name
		if fs.isDir(path) then
			if name:lower() == "devtools" then
				table.insert(found, path)
			else
				findFolders(path, found)
			end
		end
	end
end

local problems = {}
if Debug.DevTools.Enabled ~= false then
	table.insert(problems, "Config.Debug.DevTools.Enabled를 false로 바꾸세요.")
end
findFolders("src", problems)
if #problems > 0 then
	table.sort(problems)
	print("출시 점검 실패\n" .. table.concat(problems, "\n"))
	process.exit(1)
end
print("출시 점검 통과")
