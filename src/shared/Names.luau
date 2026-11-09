--!strict
-- [순수 데이터] 서버/클라이언트가 같이 쓰는 이름 상수. 문자열 오타를 막으려고 한 곳에 모은다.
-- 새 이름은 해당 섹션에 추가한다. 같은 섹션 안에서 값이 중복되면 tests/unit/names.spec 가 실패한다.

return {
	-- 진영 식별자. Config/Logic 의 표 키와 같은 문자열을 쓴다.
	Faction = {
		Monster = "Monster",
		Military = "Military",
		Civilian = "Civilian",
	},

	-- Player / Character / Instance 에 설정하는 Attribute 이름
	Attr = {
		Faction = "Faction", -- Player, Character: 현재 진영
	},

	-- CollectionService 태그
	Tag = {},

	-- 리모트 이름(Net.event / Net.func 에 사용). "영역.동작" 형식.
	Remote = {},

	-- Workspace 등에 만드는 폴더 이름
	Folder = {},
}
