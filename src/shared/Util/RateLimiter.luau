--!strict
-- [순수] 토큰 버킷 레이트 리미터. 현재 시각(now)은 호출하는 쪽이 넣어 준다(테스트에서 시간을 조작할 수 있게).
-- 사용: local limiter = RateLimiter.new(초당허용, 버스트);  if limiter:allow(player, now) then ... end

local RateLimiter = {}
RateLimiter.__index = RateLimiter

type Bucket = { tokens: number, last: number }

export type RateLimiter = typeof(setmetatable(
	{} :: { perSecond: number, burst: number, buckets: { [any]: Bucket } },
	RateLimiter
))

function RateLimiter.new(perSecond: number, burst: number?): RateLimiter
	return setmetatable({
		perSecond = perSecond,
		burst = burst or perSecond,
		buckets = {},
	}, RateLimiter)
end

-- key(보통 Player)의 호출 1회(cost 만큼)를 허용하면 true. 처음 보는 key 는 버킷을 가득 채워서 시작한다.
function RateLimiter.allow(self: RateLimiter, key: any, now: number, cost: number?): boolean
	local price = cost or 1
	local bucket = self.buckets[key]
	if bucket == nil then
		bucket = { tokens = self.burst, last = now }
		self.buckets[key] = bucket
	else
		local elapsed = math.max(0, now - bucket.last)
		bucket.tokens = math.min(self.burst, bucket.tokens + elapsed * self.perSecond)
		bucket.last = now
	end
	if bucket.tokens >= price then
		bucket.tokens -= price
		return true
	end
	return false
end

-- key 의 기록을 지운다(플레이어가 나갔을 때).
function RateLimiter.forget(self: RateLimiter, key: any)
	self.buckets[key] = nil
end

return RateLimiter
