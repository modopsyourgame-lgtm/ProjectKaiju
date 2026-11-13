--!nonstrict
local serde = require("@lune/serde")

local function triangles(bytes)
	assert(#bytes >= 20 and bytes:sub(1, 4) == "glTF", "GLB 헤더를 읽을 수 없습니다")
	local version, length, jsonLength, chunk = string.unpack("<I4I4I4I4", bytes, 5)
	assert(version == 2 and length == #bytes and chunk == 0x4E4F534A and jsonLength <= #bytes - 20, "잘못된 GLB")
	local model = serde.decode("json", bytes:sub(21, 20 + jsonLength))
	local counts = {}
	for i, mesh in model.meshes or {} do
		local count = 0
		for _, primitive in mesh.primitives do
			assert((primitive.mode or 4) == 4, "GLB를 삼각형 목록으로 다시 내보내세요")
			local index = primitive.indices or primitive.attributes.POSITION
			local vertices = model.accessors[index + 1].count
			assert(vertices > 0 and vertices % 3 == 0, "GLB 삼각형 수가 올바르지 않습니다")
			count += vertices / 3
		end
		counts[i] = count
	end
	local total = 0
	-- 반복 인스턴스도 각각 예산에 포함한다. 내보낸 모든 노드를 확인한다.
	for _, node in model.nodes or {} do
		if node.mesh ~= nil then
			total += assert(counts[node.mesh + 1], "GLB 메시 참조를 찾을 수 없습니다")
		end
	end
	assert(total > 0, "GLB에 삼각형 메시가 없습니다")
	return total
end

return triangles
