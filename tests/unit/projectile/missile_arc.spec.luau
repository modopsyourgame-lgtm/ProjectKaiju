--!nonstrict
-- 눈에 보이는 미사일 호(D-398)의 순수 함수(Logic/Projectile.arcPeak·arcPosition·arcStartDirection) 시험 + 변이 시험.
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local Projectile = t.load("shared/Logic/Projectile")
	local Config = t.load("shared/Config/FirePreparation")
	local cfg = Config.LaunchPaths.Lofted

	local function length(v)
		return math.sqrt(v.x ^ 2 + v.y ^ 2 + v.z ^ 2)
	end

	t.describe("arcPeak: 거리 x PeakFraction 을 [MinPeak, MaxPeak] 로 자른다", function()
		t.test("범위 안은 거리의 15%, 아래는 MinPeak, 위는 MaxPeak", function()
			expect(Projectile.arcPeak(1000, cfg)).toBeNear(150, 1e-9)
			expect(Projectile.arcPeak(2000, cfg)).toBeNear(300, 1e-9)
			expect(Projectile.arcPeak(10, cfg)).toBe(cfg.MinPeak)
			expect(Projectile.arcPeak(0, cfg)).toBe(cfg.MinPeak)
			expect(Projectile.arcPeak(100000, cfg)).toBe(cfg.MaxPeak)
			-- 경계: 정확히 MinPeak / MaxPeak 에 해당하는 거리
			expect(Projectile.arcPeak(cfg.MinPeak / cfg.PeakFraction, cfg)).toBeNear(cfg.MinPeak, 1e-9)
			expect(Projectile.arcPeak(cfg.MaxPeak / cfg.PeakFraction, cfg)).toBeNear(cfg.MaxPeak, 1e-9)
		end)

		t.test("비정상 거리(NaN·무한대·음수)는 MinPeak", function()
			expect(Projectile.arcPeak(0 / 0, cfg)).toBe(cfg.MinPeak)
			expect(Projectile.arcPeak(math.huge, cfg)).toBe(cfg.MinPeak)
			expect(Projectile.arcPeak(-500, cfg)).toBe(cfg.MinPeak)
		end)

		t.test("사용자 규칙: 설정 PeakFraction 은 0.15 이고 최소·최대가 있다", function()
			expect(cfg.PeakFraction).toBe(0.15)
			expect(cfg.MinPeak).toBeGreaterThan(0)
			expect(cfg.MaxPeak).toBeGreaterThan(cfg.MinPeak)
		end)
	end)

	local ORIGIN = { x = 10, y = 20, z = 30 }
	local GOAL = { x = 1010, y = 60, z = -970 }

	t.describe("arcPosition: 표적 직선 위로 솟는 포물선 모양 호", function()
		t.test("t = 0 은 출발점, t = 1 은 정확히 표적(호가 표적에 닿는다)", function()
			local start = Projectile.arcPosition(ORIGIN, GOAL, 300, 0)
			local finish = Projectile.arcPosition(ORIGIN, GOAL, 300, 1)
			expect(start.x).toBeNear(ORIGIN.x, 1e-9)
			expect(start.y).toBeNear(ORIGIN.y, 1e-9)
			expect(start.z).toBeNear(ORIGIN.z, 1e-9)
			expect(finish.x).toBeNear(GOAL.x, 1e-9)
			expect(finish.y).toBeNear(GOAL.y, 1e-9)
			expect(finish.z).toBeNear(GOAL.z, 1e-9)
		end)

		t.test("t = 0.5 에서 표적 직선 중점 위로 정확히 peak 만큼 솟는다(꼭대기)", function()
			local mid = Projectile.arcPosition(ORIGIN, GOAL, 300, 0.5)
			expect(mid.x).toBeNear((ORIGIN.x + GOAL.x) / 2, 1e-9)
			expect(mid.z).toBeNear((ORIGIN.z + GOAL.z) / 2, 1e-9)
			expect(mid.y).toBeNear((ORIGIN.y + GOAL.y) / 2 + 300, 1e-9)
		end)

		t.test("어느 t 에서도 꼭대기를 넘지 않고(최대 peak) 좌우 대칭이다", function()
			for index = 0, 20 do
				local s = index / 20
				local point = Projectile.arcPosition(ORIGIN, GOAL, 300, s)
				local mirror = Projectile.arcPosition(ORIGIN, GOAL, 300, 1 - s)
				local lineY = ORIGIN.y + (GOAL.y - ORIGIN.y) * s
				expect(point.y - lineY).toBeLessThan(300 + 1e-9)
				expect(point.y - lineY).toBeGreaterThan(-1e-9)
				local mirrorLine = ORIGIN.y + (GOAL.y - ORIGIN.y) * (1 - s)
				expect(point.y - lineY).toBeNear(mirror.y - mirrorLine, 1e-9)
			end
		end)

		t.test("t 가 범위 밖이면 끝점으로 자른다(표적을 지나치지 않는다)", function()
			local before = Projectile.arcPosition(ORIGIN, GOAL, 300, -1)
			local after = Projectile.arcPosition(ORIGIN, GOAL, 300, 2)
			expect(before.x).toBeNear(ORIGIN.x, 1e-9)
			expect(after.x).toBeNear(GOAL.x, 1e-9)
			expect(after.y).toBeNear(GOAL.y, 1e-9)
		end)

		t.test("peak 0 이면 표적 직선 그대로", function()
			local point = Projectile.arcPosition(ORIGIN, GOAL, 0, 0.5)
			expect(point.y).toBeNear((ORIGIN.y + GOAL.y) / 2, 1e-9)
		end)
	end)

	t.describe("arcStartDirection: t = 0 접선", function()
		t.test("작은 t 로 뻗은 호의 방향과 같다(접선)", function()
			local direction = Projectile.arcStartDirection(ORIGIN, GOAL, 300)
			local near = Projectile.arcPosition(ORIGIN, GOAL, 300, 1e-6)
			local difference = { x = near.x - ORIGIN.x, y = near.y - ORIGIN.y, z = near.z - ORIGIN.z }
			local size = length(difference)
			expect(difference.x / size).toBeNear(direction.x, 1e-6)
			expect(difference.y / size).toBeNear(direction.y, 1e-6)
			expect(difference.z / size).toBeNear(direction.z, 1e-6)
			expect(length(direction)).toBeNear(1, 1e-12)
		end)

		t.test("peak 가 클수록 더 위로 든다(표적 직선보다 위)", function()
			local flat = Projectile.arcStartDirection(ORIGIN, GOAL, 0)
			local high = Projectile.arcStartDirection(ORIGIN, GOAL, 300)
			expect(high.y).toBeGreaterThan(flat.y)
		end)

		t.test("비정상 입력(NaN·같은 점에서 peak 0)은 nil", function()
			expect(Projectile.arcStartDirection({ x = 0 / 0, y = 0, z = 0 }, GOAL, 100)).toBeNil()
			expect(Projectile.arcStartDirection(ORIGIN, { x = 0, y = math.huge, z = 0 }, 100)).toBeNil()
			expect(Projectile.arcStartDirection(ORIGIN, GOAL, 0 / 0)).toBeNil()
			expect(Projectile.arcStartDirection(ORIGIN, ORIGIN, 0)).toBeNil()
		end)
	end)

	----------------------------------------------------------------------
	-- 변이 시험
	----------------------------------------------------------------------
	local PATH = "src/shared/Logic/Projectile.luau"

	local function battery(module)
		local failures = {}
		local function check(name, condition)
			if not condition then
				table.insert(failures, name)
			end
		end
		local ok, err = pcall(function()
			check("15% 높이", math.abs(module.arcPeak(1000, cfg) - 150) < 1e-9)
			check("최소 높이", module.arcPeak(10, cfg) == cfg.MinPeak)
			check("최대 높이", module.arcPeak(100000, cfg) == cfg.MaxPeak)
			check("비정상 거리", module.arcPeak(0 / 0, cfg) == cfg.MinPeak)
			local mid = module.arcPosition(ORIGIN, GOAL, 300, 0.5)
			check("꼭대기 = peak", math.abs(mid.y - ((ORIGIN.y + GOAL.y) / 2 + 300)) < 1e-9)
			local finish = module.arcPosition(ORIGIN, GOAL, 300, 1)
			check("끝점 = 표적", math.abs(finish.x - GOAL.x) < 1e-9 and math.abs(finish.y - GOAL.y) < 1e-9)
			local past = module.arcPosition(ORIGIN, GOAL, 300, 2)
			check("t 자르기", math.abs(past.x - GOAL.x) < 1e-9)
			local direction = module.arcStartDirection(ORIGIN, GOAL, 300)
			local flat = module.arcStartDirection(ORIGIN, GOAL, 0)
			check("출발 접선이 위로 든다", direction ~= nil and flat ~= nil and direction.y > flat.y)
			check("단위 방향", direction ~= nil and math.abs(length(direction) - 1) < 1e-12)
			check("비정상 입력은 nil", module.arcStartDirection(ORIGIN, ORIGIN, 0) == nil)
		end)
		if not ok then
			table.insert(failures, "오류: " .. string.sub(tostring(err), 1, 80))
		end
		return failures
	end

	t.describe("변이 시험(arc 순수 함수)", function()
		t.test("원본은 모든 점검을 통과한다", function()
			expect(battery(Projectile)).toEqual({})
		end)

		for _, case in
			{
				{
					"최소·최대 자르기 삭제",
					"return math.clamp(distance * cfg.PeakFraction, cfg.MinPeak, cfg.MaxPeak)",
					"return distance * cfg.PeakFraction",
				},
				{
					"15% 비율 무시",
					"return math.clamp(distance * cfg.PeakFraction, cfg.MinPeak, cfg.MaxPeak)",
					"return math.clamp(distance * 0.5, cfg.MinPeak, cfg.MaxPeak)",
				},
				{
					"꼭대기 높이 절반(4 → 2)",
					"local lift = 4 * peak * s * (1 - s)",
					"local lift = 2 * peak * s * (1 - s)",
				},
				{
					"t 자르기 삭제",
					"local s = math.clamp(t, 0, 1)\n\tlocal lift = 4 * peak",
					"local s = t\n\tlocal lift = 4 * peak",
				},
				{
					"호가 아래로 휜다",
					"y = origin.y + (goal.y - origin.y) * s + lift,",
					"y = origin.y + (goal.y - origin.y) * s - lift,",
				},
				{
					"출발 접선에서 peak 제외",
					"local x, y, z = goal.x - origin.x, goal.y - origin.y + 4 * peak, goal.z - origin.z",
					"local x, y, z = goal.x - origin.x, goal.y - origin.y, goal.z - origin.z",
				},
				{
					"비정상 거리 검사 삭제",
					"if not isFinite(distance) or distance < 0 then\n\t\treturn cfg.MinPeak\n\tend\n\treturn math.clamp",
					"return math.clamp",
				},
			}
		do
			t.test("변이를 잡는다: " .. case[1], function()
				local module = Mutate.load(PATH, case[2], case[3])
				expect(#battery(module)).toBeGreaterThan(0)
			end)
		end
	end)
end
