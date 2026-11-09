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

	-- 리모트별 예외. 형식: { ["Faction.Select"] = { PerSecond = 2, Burst = 4 } }
	RateLimitOverrides = {} :: { [string]: { PerSecond: number?, Burst: number? } },
}
