--!nonstrict
local serde = require("@lune/serde")
local triangles = require("../../../tools/equipment/lib/MeshyGlb")

return function(t)
	local function glb(mode)
		local payload = serde.encode("json", {
			accessors = { { count = 9 } },
			meshes = { { primitives = { { mode = mode, indices = 0 } } } },
			nodes = { { mesh = 0 }, { mesh = 0 } },
		})
		return "glTF" .. string.pack("<I4I4I4I4", 2, #payload + 20, #payload, 0x4E4F534A) .. payload
	end
	t.test("GLB 예산은 반복 배치된 메시의 삼각형도 센다", function()
		t.expect(triangles(glb(4))).toBe(6)
	end)
	t.test("잘못된 GLB와 삼각형 목록이 아닌 기하는 거부한다", function()
		t.expect((pcall(triangles, "bad"))).toBe(false)
		t.expect((pcall(triangles, glb(5)))).toBe(false)
	end)
end
