--!strict
-- [Config 섹션: Game] 서버/게임 공통 수치.
-- 규칙: 순수 데이터만(require 금지, Roblox API 금지). 모든 수치는 "임시값"이며 플레이 테스트하며 조정한다.

return {
	-- 서버 최대 인원. Creator Dashboard 의 "최대 인원"도 100 으로 맞춰야 한다(수동 설정).
	MaxPlayers = 100, -- 임시값

	-- StreamingEnabled 설정. default.project.json 의 Workspace 속성과 같아야 한다(tests/unit/project_sync.spec 가 검사).
	Streaming = {
		MinRadius = 128, -- 임시값 (studs)
		TargetRadius = 1024, -- 임시값 (studs)
		-- 3b: Enum.StreamingIntegrityMode 항목 이름(Workspace.StreamingIntegrityMode). 아직 불러오지 않은 영역에 들어가면 게임플레이를 일시정지한다(공식 가이드 권장, D-075). 사용자가 바꿀 수 있음.
		IntegrityMode = "PauseOutsideLoadedArea", -- 임시값
	},

	-- 월드 단위: 1 stud = 0.28 m (조각 분할 도구와 같은 기준)
	MetersPerStud = 0.28, -- 고정값(사양): 조정 대상이 아니다
}
