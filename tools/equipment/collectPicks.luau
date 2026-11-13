--!nonstrict
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local candidates = require("../../src/shared/DevTools/EquipmentCandidates")
local review = require("../../src/shared/DevTools/QualityReview")
local directory = process.args[1] or (assert(process.env.LOCALAPPDATA, "LOCALAPPDATA 없음") .. "/Roblox/logs")
local selected = {}
for _, file in fs.readDir(directory) do
	if file:match("_Studio_.+%.log$") then
		local ok, contents = pcall(fs.readFile, directory .. "/" .. file)
		if ok then
			review.collectPicks(contents, candidates, selected, file)
		else
			warn("읽지 못한 Studio 로그 " .. file)
		end
	end
end
if not fs.isDir("build") then
	fs.writeDir("build")
end
fs.writeFile("build/equipment-picks.json", serde.encode("json", selected, true))
local count = 0
for id, record in selected do
	print(id, record.Decision, record.Asset)
	count += 1
end
print(string.format("후보 결정 %d개 수집", count))
