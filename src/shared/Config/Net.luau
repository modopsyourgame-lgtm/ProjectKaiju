--!strict
-- [Config 섹션: Net] 리모트(클라이언트↔서버 통신) 관련 수치.

return {
	-- ReplicatedStorage 아래에 리모트를 모아 두는 폴더 이름
	RemotesFolderName = "Remotes",

	-- 클라이언트당·리모트별 호출 제한(토큰 버킷). 초과분은 서버가 조용히 버린다.
	RateLimit = {
		DefaultPerSecond = 20, -- 임시값: 초당 허용 호출 수
		DefaultBurst = 40, -- 임시값: 한 번에 몰아서 허용되는 최대 호출 수
	},

	-- 리모트별 예외. 키는 Names.Remote 의 값(tests/unit/faction/stage1_consistency.spec 가 존재를 검사).
	RateLimitOverrides = {
		["Faction.Select"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 진영 선택/전환 요청(전환마다 캐릭터가 제거되므로 낮게)
		["Faction.GetState"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 접속 시 초기 상태 조회
		["Shop.Purchase"] = { PerSecond = 2, Burst = 4 }, -- 임시값: 상품 구매(클릭 연타·잘못된 반복 요청 방지)
		["Shop.Upgrade"] = { PerSecond = 2, Burst = 4 }, -- 임시값: 괴수 업그레이드
		["Data.GetProfile"] = { PerSecond = 1, Burst = 3 }, -- 임시값: 접속 시 프로필 보기 조회
	} :: { [string]: { PerSecond: number?, Burst: number? } },
}
