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

		t.test(
			"StreamingIntegrityMode 가 Config.Game.Streaming.IntegrityMode 와 같고 Enum.StreamingIntegrityMode 의 알려진 항목이다 (3b, D-075)",
			function()
				t.expect(workspaceProps.StreamingIntegrityMode).toBe(Game.Streaming.IntegrityMode)
				-- Enum.StreamingIntegrityMode 의 항목 이름(roblox.yml 에서 확인: Default · Disabled · MinimumRadiusPause · PauseOutsideLoadedArea). 오타를 막는다.
				local known = {
					Default = true,
					Disabled = true,
					MinimumRadiusPause = true,
					PauseOutsideLoadedArea = true,
				}
				t.expect(known[workspaceProps.StreamingIntegrityMode]).toBe(true)
				t.expect(Game.Streaming.IntegrityMode).toBe("PauseOutsideLoadedArea") -- 공식 가이드 권장값(사용자가 바꾸면 이 줄도 같이)
			end
		)

		t.test("Rojo 매핑: Shared / Server / Client 경로가 존재한다", function()
			t.expect(project.tree.ReplicatedStorage.Shared["$path"]).toBe("src/shared")
			t.expect(project.tree.ServerScriptService.Server["$path"]).toBe("src/server")
			t.expect(project.tree.StarterPlayer.StarterPlayerScripts.Client["$path"]).toBe("src/client")
		end)
	end)
end
