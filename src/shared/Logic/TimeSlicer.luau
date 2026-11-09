--!strict
-- [순수] 시간 분할기(3b단계 build-logic). 계약: docs/stages/stage-3b.md §3.5.
--
-- 무거운 반복(계획 생성·지형 쓰기·인스턴스 생성)이 서버를 멈추지 않도록, 일정 시간(Budget 초) 또는 일정 작업 수(MaxStepsPerSlice)를 일하면
-- Yield(task.wait)로 양보한다. 시계·양보 함수는 주입한다(Roblox: Clock = os.clock, Yield = task.wait. 시험: 가짜 시계·양보 횟수 세기).
-- 양보는 "한 조각의 끝"에서만 일어난다: step 을 부른 지점에서 Yield 가 불리므로, 호출자는 step 을 부르는 지점에서 상태가 일관돼야 한다.

local TimeSlicer = {}
TimeSlicer.__index = TimeSlicer

export type Options = {
	Budget: number, -- 한 조각의 최대 시간(초)(Config.MapBuild.Run.SliceBudgetSeconds)
	Clock: () -> number, -- 단조 시계(초)
	Yield: () -> (), -- 양보(Roblox: task.wait)
	MaxStepsPerSlice: number?, -- 시계와 별개의 작업 수 상한(Config.MapBuild.Parts.MaxPartsPerSlice 등). nil 이면 없음
}
export type Slicer = typeof(setmetatable(
	{} :: { Steps: number, Yields: number, _opts: Options, _sliceStart: number, _sliceSteps: number },
	TimeSlicer
))

local DEFAULT_STEPS = 1
local MIN_BATCH_SIZE = 1

-- Budget <= 0 이거나 Clock/Yield 가 함수가 아니면 error. 새 조각은 생성 시점에 시작한다.
function TimeSlicer.new(opts: Options): Slicer
	if type(opts) ~= "table" then
		error("TimeSlicer.new: 옵션 표가 필요하다", 2)
	end
	local budget = opts.Budget
	if type(budget) ~= "number" or not (budget > 0) then
		error(
			"TimeSlicer.new: Budget 은 0 보다 큰 수여야 한다(Config.MapBuild.Run.SliceBudgetSeconds, 값 "
				.. tostring(budget)
				.. ")",
			2
		)
	end
	if type(opts.Clock) ~= "function" then
		error("TimeSlicer.new: Clock 은 함수여야 한다", 2)
	end
	if type(opts.Yield) ~= "function" then
		error("TimeSlicer.new: Yield 는 함수여야 한다", 2)
	end
	local maxSteps = opts.MaxStepsPerSlice
	if maxSteps ~= nil and (type(maxSteps) ~= "number" or not (maxSteps >= MIN_BATCH_SIZE)) then
		error(
			"TimeSlicer.new: MaxStepsPerSlice 는 nil 이거나 1 이상이어야 한다(값 "
				.. tostring(maxSteps)
				.. ")",
			2
		)
	end
	return setmetatable({
		Steps = 0,
		Yields = 0,
		_opts = opts,
		_sliceStart = opts.Clock(),
		_sliceSteps = 0,
	}, TimeSlicer)
end

-- 양보하고 새 조각을 시작한다(시작 시각은 양보에서 돌아온 뒤의 시계)
local function yieldAndRestart(self: Slicer)
	self.Yields += 1
	self._opts.Yield()
	self._sliceStart = self._opts.Clock()
	self._sliceSteps = 0
end

-- 작업 steps(기본 1, 양수)개를 했다고 알린다. 누적 시간 >= Budget 또는 조각의 작업 수 >= MaxStepsPerSlice 이면 양보하고 새 조각을 시작한다. 양보했으면 true.
function TimeSlicer.step(self: Slicer, steps: number?): boolean
	local count = steps or DEFAULT_STEPS
	if type(count) ~= "number" or not (count > 0) then
		error("TimeSlicer.step: 작업 수는 양수여야 한다(값 " .. tostring(count) .. ")", 2)
	end
	self.Steps += count
	self._sliceSteps += count
	local opts = self._opts
	local overSteps = opts.MaxStepsPerSlice ~= nil and self._sliceSteps >= opts.MaxStepsPerSlice
	if overSteps or opts.Clock() - self._sliceStart >= opts.Budget then
		yieldAndRestart(self)
		return true
	end
	return false
end

-- 무조건 양보하고 새 조각을 시작한다(단계 사이 경계에서 쓴다).
function TimeSlicer.yieldNow(self: Slicer)
	yieldAndRestart(self)
end

-- total 개의 작업을 batchSize 개씩 나눈 [first, last] 구간 목록(1-기반, 마지막 구간은 작을 수 있다). total = 0 이면 {}. batchSize < 1 이면 error.
function TimeSlicer.batches(total: number, batchSize: number): { { number } }
	if type(batchSize) ~= "number" or not (batchSize >= MIN_BATCH_SIZE) then
		error("TimeSlicer.batches: batchSize 는 1 이상이어야 한다(값 " .. tostring(batchSize) .. ")", 2)
	end
	local size = math.floor(batchSize)
	local result: { { number } } = {}
	local count = math.floor(total)
	local first = 1
	while first <= count do
		table.insert(result, { first, math.min(first + size - 1, count) })
		first += size
	end
	return result
end

return TimeSlicer
