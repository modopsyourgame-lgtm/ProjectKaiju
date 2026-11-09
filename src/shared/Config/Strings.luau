--!strict
-- [Config 섹션: Strings] 화면에 표시하는 한국어 문자열 모음. 일반 TextLabel 텍스트로 표시해서 Roblox 자동 번역 대상이 되게 한다.
-- %d / %s 는 string.format 자리표시자다. 새 UI 문자열은 코드에 직접 쓰지 말고 여기에 추가한다.

return {
	-- 진영 표시 이름. 키는 Names.Faction.
	Faction = {
		Monster = "괴수",
		Military = "군대",
		Civilian = "민간인",
	},

	-- 진영 한 줄 설명(사양 요약)
	FactionDesc = {
		Monster = "건물을 부수고 인간을 처치한다",
		Military = "기지에서 출격한다. 소총과 무전기 지급",
		Civilian = "맵에서 파밍하고 건설한다",
	},

	FactionSelect = {
		Title = "진영을 선택하세요",
		ChangeButton = "진영 변경",
		Close = "닫기",
		Loading = "불러오는 중...",
		CurrentMarker = "현재 진영",
		FullMarker = "가득 참",
		SwitchWarning = "진영을 바꾸면 파밍 아이템이 사라지고 대기 후 새 진영으로 다시 시작합니다",
	},

	-- 카운트다운. %d = 남은 초(올림)
	Countdown = {
		Respawn = "부활까지 %d초",
		Switching = "진영 전환 중... %d초",
		Joining = "투입 준비 중... %d초",
	},

	-- 진영 선택 결과 메시지. 키는 FactionRules.Code 와 같고, Throttled 는 서버 응답이 없을 때(호출 제한) 클라이언트가 쓴다.
	SelectResult = {
		Ok = "",
		Same = "이미 선택한 진영입니다",
		Full = "인원이 가득 찼습니다",
		Invalid = "선택할 수 없는 진영입니다",
		Throttled = "잠시 후 다시 시도하세요",
	},
}
