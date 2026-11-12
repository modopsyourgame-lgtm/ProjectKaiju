--!nonstrict
-- 모델을 정리하기 전에 원본 좌석을 기록한다.
-- lune run tools/equipment/captureSeats Eq_Tank_03 path/to/original.rbxm
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local Geometry = require("./lib/Geometry")

local id, file = table.unpack(process.args)
assert(id and file, "장비 ID와 정리 전 모델 경로를 입력하세요")
local seats, visuals = {}, {}
local function collect(item)
	if item:IsA("VehicleSeat") or item:IsA("Seat") then
		table.insert(seats, item)
	elseif item:IsA("BasePart") and item.Transparency < 1 then
		table.insert(visuals, item)
	end
end
for _, root in roblox.deserializeModel(fs.readFile(file)) do
	collect(root)
	for _, item in root:GetDescendants() do
		collect(item)
	end
end
assert(#visuals > 0, "원본 모델에 보이는 외형 파트가 없습니다")
local low, high = Geometry.bounds(visuals, roblox.CFrame.identity)
local origin = roblox.CFrame.new((low + high) * 0.5)
local result = {}
for _, seat in seats do
	table.insert(result, {
		Name = seat.Name,
		Class = seat.ClassName,
		Frame = { origin:ToObjectSpace(seat.CFrame):GetComponents() },
	})
end
local directory, path = "build", "build/equipment-source-seats.json"
fs.writeDir(directory)
local captured = if fs.isFile(path) then serde.decode("json", fs.readFile(path)) else {}
captured[id] = result
fs.writeFile(path, serde.encode("json", captured, true))
print(string.format("%s 원본 좌석 %d개 → %s", id, #result, path))
