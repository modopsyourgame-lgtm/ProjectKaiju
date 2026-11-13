--!nonstrict
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local review = require("../../src/shared/DevTools/QualityReview")
local models = require("../../src/shared/Data/EquipmentModels")
local directory = process.args[1] or (assert(process.env.LOCALAPPDATA, "LOCALAPPDATA 없음") .. "/Roblox/logs")
assert(fs.isDir(directory), "Studio 로그 폴더를 찾을 수 없습니다")
local selected = {}
for _, file in fs.readDir(directory) do
	if file:match("_Studio_.+%.log$") then
		local ok, contents = pcall(fs.readFile, directory .. "/" .. file)
		if not ok then
			warn("읽지 못한 Studio 로그 " .. file)
		else
			review.collect(contents, models, selected, file)
		end
	end
end
local ids = {}
for id in selected do
	table.insert(ids, id)
end
table.sort(ids)
for _, id in ids do
	local record = selected[id]
	print(string.format("%s %s %s", id, record.Decision, record.Time))
end
if not fs.isDir("build") then
	fs.writeDir("build")
end
fs.writeFile("build/equipment-review.json", serde.encode("json", selected, true))
print(string.format("고유 외형 %d개 검토값 수집", #ids))
