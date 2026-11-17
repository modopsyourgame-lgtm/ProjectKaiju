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

		t.test("Rojo로 빌드하는 장소의 지형 장식은 기본 꺼짐이다", function()
			t.expect(project.tree.Workspace.Terrain["$properties"].Decoration).toBe(false)
		end)

		t.test("모바일 시작 화면은 좌우 가로 방향을 허용한다", function()
			t.expect(project.tree.StarterGui["$properties"].ScreenOrientation).toBe("LandscapeSensor")
		end)

		t.test(
			"Rojo로 빌드한 장소는 무전 TextSource를 등록할 수 있는 채팅 모드를 사용한다",
			function()
				local chat = project.tree.TextChatService
				t.expect(chat["$className"]).toBe("TextChatService")
				t.expect(chat["$properties"].ChatVersion).toBe("TextChatService")
			end
		)

		t.test(
			"음성은 Roblox 기본 근거리 음성 채팅만 켠다(D-376): 기본 음성 켜짐, 게임 안 무전기 서비스는 꺼짐",
			function()
				local voice = project.tree.VoiceChatService
				t.expect(voice["$className"]).toBe("VoiceChatService")
				t.expect(voice["$properties"].EnableDefaultVoice).toBe(true)
				-- 무전 서비스가 켜져 있으면 무전 음성 연결(AudioDeviceOutput·Wire)이 기본 근거리 음성과 섞인다
				local source = t.readFile("src/server/Services/RadioService.luau")
				t.expect(string.find(source, "RadioService.Enabled = false", 1, true) ~= nil).toBe(true)
			end
		)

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

		-- 4단계(D-087): Roblox 기본 자동 회복은 캐릭터에 들어가는 "Health" 스크립트다. StarterCharacterScripts 에 같은 이름의 빈 Script 가 있으면
		-- 들어가지 않는다고 알려져 있어서, 프로젝트 파일이 그 스크립트를 매핑해 둔다(지우면 기본 회복이 되살아나 CombatService 의 회복 규칙과 겹친다).
		t.test("StarterCharacterScripts 에 빈 Health Script 가 매핑돼 있다 (4단계, D-087)", function()
			local starter = project.tree.StarterPlayer.StarterCharacterScripts
			t.expect(starter["$className"]).toBe("StarterCharacterScripts")
			local health = starter.Health
			t.expect(health).never.toBeNil()
			local path = health["$path"]
			t.expect(path).toBe("src/starter/CharacterScripts/Health.server.luau")
			-- Script(서버)여야 한다: 파일 이름이 .server.luau (LocalScript 는 .client.luau, 모듈은 .luau)
			t.expect(string.sub(path, -#".server.luau")).toBe(".server.luau")
			local source = t.readFile(path)
			-- 비어 있어야 한다(기본 회복 스크립트를 막는 자리 표시자일 뿐 코드를 담지 않는다): 주석과 공백을 빼면 아무것도 남지 않는다
			local withoutComments = string.gsub(source, "%-%-[^\n]*", "")
			local code = string.gsub(withoutComments, "%s+", "")
			t.expect(code).toBe("")
		end)
	end)
end
