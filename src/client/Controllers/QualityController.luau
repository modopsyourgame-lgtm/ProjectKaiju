--!strict
-- [Roblox · 클라이언트] 그래픽 품질 컨트롤러 (Priority 12, DataController 10 다음·다른 컨트롤러 Init 전). 계약: docs/stages/stage-12-13.md §3.4·§7, 결정 D-306~D-308.
-- 사양: "모바일은 그래픽 품질과 표시 거리를 낮추는 설정을 Config로 둔다." 기본은 모바일 Low·PC High(Config.Platform.Quality.Default), 설정 화면에서 Low/Medium/High 를 고른다.
-- 이 컨트롤러는 클라이언트 로컬 렌더 설정만 다룬다(서버 상태·리모트·저장 없음: 게임을 나가면 기본값으로 돌아간다).
-- 프리셋 적용: Lighting.GlobalShadows · Lighting.FogEnd(0 = 처음 읽은 값으로 복원) · workspace.Terrain.Decoration 을 각각 pcall 로 쓴다(클라이언트 쓰기가 막혀 있을 수 있다 —
--   실패하면 Config.Quality.ApplyRetrySeconds 간격으로 ApplyRetryAttempts 번 다시 시도하고, 그래도 안 되면 경고 로그를 한 번만 남긴다). 바뀐 키만 쓴다(QualityRules.changedKeys).
-- 소비자(DebrisController·CombatFx·ProjectileFx·ProjectileController)는 getDebrisScale/getEffectCap 을 "쓸 때마다" 읽는다(레벨 변경이 바로 반영).
-- 수명주기: Init 에서 기본 레벨을 정하고(대기·서버 통신 없음), Start 에서 View 를 만들고 프리셋을 적용한다. Heartbeat 연결은 만들지 않는다(재시도는 task.delay).
-- 공개: getLevel · getPreset · setLevel(level) → boolean · getEffectCap(base) · getDebrisScale() · Changed(level, preset) · 시험용 getState()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local QualityRules = require(Shared:WaitForChild("Logic"):WaitForChild("QualityRules"))
local QualityUiState = require(Shared:WaitForChild("Logic"):WaitForChild("QualityUiState"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local CombatFx = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("CombatFx"))
local QualitySettingsView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("QualitySettingsView"))

type Preset = QualityRules.Preset

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type State = {
	janitor: Janitor.Janitor,
	config: any,
	cfg: any, -- Config.Platform.Quality
	player: Player,
	mobile: boolean,
	level: string,
	preset: Preset,
	applied: Preset?, -- 마지막으로 "요청한" 프리셋(바뀐 키 계산용)
	pending: { [string]: any }, -- 아직 못 쓴 키 → 값
	attemptsLeft: number,
	retryThread: thread?,
	generation: number, -- 재시도 예약이 낡았는지 가리는 번호
	warned: boolean, -- 적용 실패 경고를 이미 남겼는가
	originalFogEnd: number?, -- 처음 읽은 Lighting.FogEnd (FogEnd = 0 일 때 복원)
	view: QualitySettingsView.View?,
	open: boolean,
	started: boolean,
	cameraConnection: RBXScriptConnection?,
	waitTimeout: number,
	destroyed: boolean,
}

local LOG_TAG = "Quality"

local state: State? = nil
local changed = Signal.new() -- Changed(level, preset): 모듈 하나가 하나만 갖는다(Init 을 다시 불러도 구독이 유지된다)
local setLevelInternal: (level: any) -> boolean -- View 신호가 부르므로 앞에서 선언한다(아래에서 채운다)

----------------------------------------------------------------------
-- 읽기 도우미
----------------------------------------------------------------------

-- 터치 UI 를 켤지 판정: 터치가 되고, 키보드와 마우스를 "둘 다" 갖춘 PC 형태가 아닐 때(다른 컨트롤러와 같은 규칙)
local function isMobile(): boolean
	return UserInputService.TouchEnabled and not (UserInputService.KeyboardEnabled and UserInputService.MouseEnabled)
end

local function requiredNumber(section: any, key: string, min: number, where: string): number
	local value: any = if type(section) == "table" then section[key] else nil
	assert(
		Validate.number(value, min),
		"QualityController: " .. where .. "." .. key .. " 는 " .. tostring(min) .. " 이상의 숫자여야 한다"
	)
	return value :: number
end

local function getLighting(): any?
	local ok, service = pcall(function()
		return game:GetService("Lighting")
	end)
	if ok then
		return service
	end
	return nil
end

local function getTerrain(): any?
	local ok, terrain = pcall(function()
		return (workspace :: any).Terrain
	end)
	if ok then
		return terrain
	end
	return nil
end

----------------------------------------------------------------------
-- 프리셋 적용 (Lighting·Terrain 은 클라이언트에서 안 먹을 수 있다 → 키마다 pcall)
----------------------------------------------------------------------

-- 키 하나를 쓴다. 성공하면 true.
local function writeKey(s: State, key: string, value: any): boolean
	if key == "ShadowsEnabled" then
		local lighting = getLighting()
		if lighting == nil then
			return false
		end
		return (pcall(function()
			lighting.GlobalShadows = value
		end))
	elseif key == "FogEnd" then
		local lighting = getLighting()
		if lighting == nil then
			return false
		end
		local target: any = value
		if target == 0 then
			target = s.originalFogEnd -- 0 = 원래 값 유지(복원)
			if target == nil then
				return true -- 원래 값을 읽은 적이 없으면 손댄 적도 없다
			end
		end
		return (pcall(function()
			lighting.FogEnd = target
		end))
	elseif key == "TerrainDecoration" then
		local terrain = getTerrain()
		if terrain == nil then
			return false
		end
		return (pcall(function()
			terrain.Decoration = value
		end))
	end
	return true -- DebrisScale·EffectCapScale 은 쓰는 쪽이 읽는다(엔진에 쓸 것이 없다)
end

local scheduleRetry: (s: State) -> ()

-- pending 의 키를 모두 한 번 써 본다. 성공한 키는 빼고, 남은 게 있으면 재시도를 예약하거나(횟수 소진) 경고를 남긴다.
local function flushPending(s: State)
	for key, value in table.clone(s.pending) do
		if writeKey(s, key, value) then
			s.pending[key] = nil
		end
	end
	if next(s.pending) == nil then
		s.attemptsLeft = 0
		return
	end
	scheduleRetry(s)
end

function scheduleRetry(s: State)
	if s.attemptsLeft <= 0 then
		if not s.warned then
			s.warned = true
			local keys = {}
			for key in s.pending do
				table.insert(keys, key)
			end
			table.sort(keys)
			Log.warn(
				LOG_TAG,
				"클라이언트에서 쓰지 못한 품질 설정이 있다: %s",
				table.concat(keys, ", ")
			)
		end
		table.clear(s.pending)
		return
	end
	s.attemptsLeft -= 1
	local generation = s.generation
	s.retryThread = task.delay(requiredNumber(s.config.Quality, "ApplyRetrySeconds", 0, "Config.Quality"), function()
		s.retryThread = nil
		if s.destroyed or s.generation ~= generation then
			return
		end
		flushPending(s)
	end)
end

-- 새 프리셋에서 바뀐 키를 적용한다(처음이면 전부). 이전 재시도는 취소하고 새 값 기준으로 다시 센다.
local function applyPreset(s: State)
	local changedKeys = QualityRules.changedKeys(s.applied, s.preset)
	s.applied = table.clone(s.preset)
	for key, value in changedKeys do
		s.pending[key] = value
	end
	s.generation += 1
	local thread = s.retryThread
	if thread ~= nil then
		s.retryThread = nil
		pcall(task.cancel, thread)
	end
	s.attemptsLeft = requiredNumber(s.config.Quality, "ApplyRetryAttempts", 0, "Config.Quality")
	s.warned = false
	flushPending(s)
end

----------------------------------------------------------------------
-- 화면
----------------------------------------------------------------------

local function refreshView(s: State)
	local view = s.view
	if view == nil then
		return
	end
	view:Render(QualityUiState.compute(s.config.Quality, s.config.Strings.Quality, s.cfg, {
		Level = s.level,
		Open = s.open,
		Mobile = s.mobile,
	}))
end

local function applyLayout(s: State)
	local view = s.view
	local camera = workspace.CurrentCamera
	if view == nil or camera == nil then
		return
	end
	local size = camera.ViewportSize
	s.mobile = isMobile()
	view:SetLayout({ w = size.X, h = size.Y }, s.mobile)
	refreshView(s)
end

local function watchCamera(s: State)
	local previous = s.cameraConnection
	if previous ~= nil then
		previous:Disconnect()
		s.cameraConnection = nil
	end
	local camera = workspace.CurrentCamera
	if camera ~= nil then
		s.cameraConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			applyLayout(s)
		end)
	end
	applyLayout(s)
end

local function setOpen(s: State, open: boolean)
	if s.open == open then
		return
	end
	s.open = open
	refreshView(s)
end

local function setupView(s: State, playerGui: Instance)
	local view = QualitySettingsView.new({ Parent = playerGui, Config = s.config })
	s.view = view
	s.janitor:Add(view)
	s.janitor:Add(view.OpenRequested:Connect(function()
		setOpen(s, true)
	end))
	s.janitor:Add(view.CloseRequested:Connect(function()
		setOpen(s, false)
	end))
	s.janitor:Add(view.LevelSelected:Connect(function(level: any)
		if setLevelInternal(level) then
			-- 고른 뒤에도 패널은 열어 둔다(바로 비교해 볼 수 있게). 닫기는 닫기 버튼·막으로.
			refreshView(s)
		end
	end))
	s.janitor:Add(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		watchCamera(s)
	end))
	watchCamera(s)
	refreshView(s)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	s.generation += 1
	local thread = s.retryThread
	if thread ~= nil then
		s.retryThread = nil
		pcall(task.cancel, thread)
	end
	local connection = s.cameraConnection
	if connection ~= nil then
		s.cameraConnection = nil
		connection:Disconnect()
	end
	s.janitor:Cleanup()
	if state == s then
		state = nil
	end
end

local QualityController = {
	Name = "QualityController",
	Priority = 12,
}

function setLevelInternal(level: any): boolean
	local s = state
	if s == nil or s.destroyed or not QualityRules.isValidLevel(s.cfg, level) then
		return false
	end
	if level == s.level then
		return true
	end
	local preset = QualityRules.resolve(s.cfg, level)
	if preset == nil then
		return false
	end
	s.level = level
	s.preset = preset
	applyPreset(s)
	refreshView(s)
	changed:Fire(level, table.clone(preset))
	return true
end

function QualityController.Init(ctx: Context)
	if state ~= nil then
		teardown(state) -- Init 을 다시 불러도 연결이 겹치지 않게
	end
	local player = Players.LocalPlayer
	assert(player ~= nil, "QualityController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local platform: any = config.Platform
	assert(
		type(platform) == "table" and type(platform.Quality) == "table",
		"QualityController: Config.Platform.Quality 가 없다"
	)
	assert(type(config.Quality) == "table", "QualityController: Config.Quality 가 없다")
	assert(
		type(config.Strings) == "table" and type(config.Strings.Quality) == "table",
		"QualityController: Config.Strings.Quality 가 없다"
	)
	requiredNumber(config.Quality, "ApplyRetrySeconds", 0, "Config.Quality")
	requiredNumber(config.Quality, "ApplyRetryAttempts", 0, "Config.Quality")
	local waitTimeout = requiredNumber(config.Quality, "WaitForChildTimeout", 0, "Config.Quality")
	local cfg: any = platform.Quality

	local mobile = isMobile()
	local level: string
	local problems = QualityRules.validate(cfg)
	local preset: Preset?
	if #problems > 0 then
		Log.warn(
			LOG_TAG,
			"Config.Platform.Quality 에 문제가 있어 High 로 둔다: %s",
			table.concat(problems, " / ")
		)
		level = "High"
		preset = QualityRules.resolve(cfg, level)
	else
		level = QualityRules.defaultLevel(cfg, mobile)
		preset = QualityRules.resolve(cfg, level)
	end
	if preset == nil then
		-- 설정 표가 심하게 망가져 High 도 없다: 아무것도 바꾸지 않는 기본 프리셋(상한 배율 1)으로 둔다
		preset = {
			ShadowsEnabled = true,
			TerrainDecoration = true,
			FogEnd = 0,
			DebrisScale = 1,
			EffectCapScale = 1,
		}
	end

	local janitor = Janitor.new()
	local s: State = {
		janitor = janitor,
		config = config,
		cfg = cfg,
		player = player,
		mobile = mobile,
		level = level,
		preset = preset :: Preset,
		applied = nil,
		pending = {},
		attemptsLeft = 0,
		retryThread = nil,
		generation = 0,
		warned = false,
		originalFogEnd = nil,
		view = nil,
		open = false,
		started = false,
		cameraConnection = nil,
		waitTimeout = waitTimeout,
		destroyed = false,
	}
	state = s
	-- CombatFx 는 CombatController 가 만들어서 상한 함수를 넘길 수 없다 → 모듈에 등록한다(사용 시점마다 읽힌다)
	CombatFx.setEffectCapProvider(function(base: number): number
		if state ~= nil and not state.destroyed then
			return QualityController.getEffectCap(base)
		end
		return base
	end)
	janitor:Add(function()
		CombatFx.setEffectCapProvider(nil)
	end)
	janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))
end

function QualityController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed or s.started then
		return
	end
	s.started = true
	-- 처음 값을 저장해 둔다(FogEnd = 0 인 프리셋에서 복원)
	local lighting = getLighting()
	if lighting ~= nil then
		local ok, fogEnd = pcall(function()
			return lighting.FogEnd
		end)
		if ok and type(fogEnd) == "number" then
			s.originalFogEnd = fogEnd
		end
	end
	applyPreset(s)

	if s.view == nil then
		local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
		if playerGui == nil then
			Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 설정 화면을 만들 수 없다")
			return
		end
		if s.destroyed then
			return
		end
		setupView(s, playerGui)
	end
end

----------------------------------------------------------------------
-- 공개 API
----------------------------------------------------------------------

function QualityController.getLevel(): string
	local s = state
	assert(s ~= nil, "QualityController.getLevel: Init 전이다")
	return s.level
end

function QualityController.getPreset(): Preset
	local s = state
	assert(s ~= nil, "QualityController.getPreset: Init 전이다")
	return table.clone(s.preset)
end

function QualityController.setLevel(level: string): boolean
	return setLevelInternal(level)
end

-- 이펙트 상한(기본값)에 지금 프리셋의 배율을 곱한다. 사용 시점마다 부른다.
function QualityController.getEffectCap(base: number): number
	local s = state
	assert(s ~= nil, "QualityController.getEffectCap: Init 전이다")
	return QualityRules.scaledCap(s.cfg, base, s.preset.EffectCapScale)
end

function QualityController.getDebrisScale(): number
	local s = state
	assert(s ~= nil, "QualityController.getDebrisScale: Init 전이다")
	return s.preset.DebrisScale
end

-- 레벨이 바뀌면 (level, preset) 으로 불린다.
QualityController.Changed = changed

-- Init 이 끝났는가(소비자가 사용 전에 확인한다: 컨트롤러가 없거나 초기화 전이면 기본값을 쓴다)
function QualityController.isReady(): boolean
	local s = state
	return s ~= nil and not s.destroyed
end

-- 시험·점검용 읽기 전용 접근
function QualityController.getState(): {
	Level: string,
	Open: boolean,
	Pending: number,
	AttemptsLeft: number,
	Warned: boolean,
}?
	local s = state
	if s == nil then
		return nil
	end
	local pending = 0
	for _ in s.pending do
		pending += 1
	end
	return { Level = s.level, Open = s.open, Pending = pending, AttemptsLeft = s.attemptsLeft, Warned = s.warned }
end

function QualityController.getView(): QualitySettingsView.View?
	local s = state
	return if s ~= nil then s.view else nil
end

return QualityController
