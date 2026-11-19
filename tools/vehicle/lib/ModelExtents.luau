--!nonstrict
-- 차량 외형 크기 읽기(D-388): 원본 GLB 경계 상자, 게임 모델(.rbxm) 경계 상자, 비율 비교. 도구(tools/vehicle/auditModels)와 시험(equipment_proportions.spec)이 같이 쓴다.
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

-- GLB 경계 상자(노드 변환 포함, 단위는 GLB 그대로). 읽을 수 없으면 nil.
local function glbExtents(path)
	if not fs.isFile(path) then
		return nil
	end
	local bytes = fs.readFile(path)
	if #bytes < 20 or bytes:sub(1, 4) ~= "glTF" then
		return nil
	end
	local _, _, jsonLength = string.unpack("<I4I4I4", bytes, 5)
	local doc = serde.decode("json", bytes:sub(21, 20 + jsonLength))
	local low, high = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
	local function matrixOf(node)
		if node.matrix then
			return node.matrix
		end
		local t = node.translation or { 0, 0, 0 }
		local q = node.rotation or { 0, 0, 0, 1 }
		local s = node.scale or { 1, 1, 1 }
		local x, y, z, w = q[1], q[2], q[3], q[4]
		local r00 = 1 - 2 * (y * y + z * z)
		local r01 = 2 * (x * y - z * w)
		local r02 = 2 * (x * z + y * w)
		local r10 = 2 * (x * y + z * w)
		local r11 = 1 - 2 * (x * x + z * z)
		local r12 = 2 * (y * z - x * w)
		local r20 = 2 * (x * z - y * w)
		local r21 = 2 * (y * z + x * w)
		local r22 = 1 - 2 * (x * x + y * y)
		-- 열 우선 4x4
		return {
			r00 * s[1],
			r10 * s[1],
			r20 * s[1],
			0,
			r01 * s[2],
			r11 * s[2],
			r21 * s[2],
			0,
			r02 * s[3],
			r12 * s[3],
			r22 * s[3],
			0,
			t[1],
			t[2],
			t[3],
			1,
		}
	end
	local function multiply(a, b)
		local out = table.create(16, 0)
		for col = 0, 3 do
			for row = 0, 3 do
				local sum = 0
				for k = 0, 3 do
					sum += a[k * 4 + row + 1] * b[col * 4 + k + 1]
				end
				out[col * 4 + row + 1] = sum
			end
		end
		return out
	end
	local IDENTITY = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }
	local function visit(index, parent)
		local node = doc.nodes[index + 1]
		local world_ = multiply(parent, matrixOf(node))
		if node.mesh ~= nil then
			for _, primitive in doc.meshes[node.mesh + 1].primitives do
				local accessor = doc.accessors[primitive.attributes.POSITION + 1]
				if accessor.min and accessor.max then
					for _, x in { accessor.min[1], accessor.max[1] } do
						for _, y in { accessor.min[2], accessor.max[2] } do
							for _, z in { accessor.min[3], accessor.max[3] } do
								local p = {
									world_[1] * x + world_[5] * y + world_[9] * z + world_[13],
									world_[2] * x + world_[6] * y + world_[10] * z + world_[14],
									world_[3] * x + world_[7] * y + world_[11] * z + world_[15],
								}
								for axis = 1, 3 do
									low[axis] = math.min(low[axis], p[axis])
									high[axis] = math.max(high[axis], p[axis])
								end
							end
						end
					end
				end
			end
		end
		for _, child in node.children or {} do
			visit(child, world_)
		end
	end
	local scene = doc.scenes[(doc.scene or 0) + 1]
	for _, root in scene.nodes do
		visit(root, IDENTITY)
	end
	if low[1] == math.huge then
		return nil
	end
	return { high[1] - low[1], high[2] - low[2], high[3] - low[3] }
end

-- 게임 모델(.rbxm)의 부품 경계 상자(모델 좌표축 기준, 보이는 부품만)
local function modelExtents(path)
	if not fs.isFile(path) then
		return nil
	end
	local model = roblox.deserializeModel(fs.readFile(path))[1]
	local low, high = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
	local count = 0
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part.Transparency < 1 then
			count += 1
			for _, sx in { -1, 1 } do
				for _, sy in { -1, 1 } do
					for _, sz in { -1, 1 } do
						local p = part.CFrame:PointToWorldSpace(
							roblox.Vector3.new(part.Size.X / 2 * sx, part.Size.Y / 2 * sy, part.Size.Z / 2 * sz)
						)
						low = { math.min(low[1], p.X), math.min(low[2], p.Y), math.min(low[3], p.Z) }
						high = { math.max(high[1], p.X), math.max(high[2], p.Y), math.max(high[3], p.Z) }
					end
				end
			end
		end
	end
	if count == 0 then
		return nil
	end
	return { high[1] - low[1], high[2] - low[2], high[3] - low[3] }, count
end

local function sortedRatios(size)
	local sorted = { size[1], size[2], size[3] }
	table.sort(sorted, function(a, b)
		return a > b
	end)
	return { 1, sorted[2] / sorted[1], sorted[3] / sorted[1] }
end

local function worstDifference(a, b)
	local worst = 0
	for index = 1, 3 do
		worst = math.max(worst, math.abs(a[index] - b[index]) / math.max(b[index], 1e-9))
	end
	return worst
end

return {
	glbExtents = glbExtents,
	modelExtents = modelExtents,
	sortedRatios = sortedRatios,
	worstDifference = worstDifference,
}
