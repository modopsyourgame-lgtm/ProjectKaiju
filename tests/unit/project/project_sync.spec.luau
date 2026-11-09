--!nonstrict
-- default.project.json 의 Workspace 속성(스트리밍)이 Config/Game 과 일치하는지 검사한다.
-- (Roblox 는 스트리밍 설정을 스크립트에서 바꿀 수 없어서 프로젝트 파일에 값이 따로 들어간다.)
local serde = require("@lune/serde")

return function(t)
	local Game = t.load("shared/Config/Game")

	local project = serde.decode("json", t.readFile("default.project.json"))
	local workspaceProps = project.tree.Workspace["$properties"]

	t.describe("프로젝트 파일 동기화", function()
		t.test("StreamingEnabled 가 켜져 있다", function()
			t.expect(workspaceProps.StreamingEnabled).toBe(true)
		end)

		t.test("스트리밍 반경이 Config.Game.Streaming 과 같다", function()
			t.expect(workspaceProps.StreamingMinRadius).toBe(Game.Streaming.MinRadius)
			t.expect(workspaceProps.StreamingTargetRadius).toBe(Game.Streaming.TargetRadius)
		end)

		t.test("Rojo 매핑: Shared / Server / Client 경로가 존재한다", function()
			t.expect(project.tree.ReplicatedStorage.Shared["$path"]).toBe("src/shared")
			t.expect(project.tree.ServerScriptService.Server["$path"]).toBe("src/server")
			t.expect(project.tree.StarterPlayer.StarterPlayerScripts.Client["$path"]).toBe("src/client")
		end)
	end)
end
