--!nonstrict
-- 가짜 Terrain(Lune 전용). Roblox Terrain 의 FillBlock / WriteVoxels / Clear 호출을 기록하고, 시험이 호출 수 한도·지연·실패·최대 블록 크기를
-- 주입해서 "지형 쓰기" 코드(TerrainWriter, MapService)의 시간 분할·오류 처리·진행률을 시험한다. 실제 지형을 만들지는 않는다.
-- (연산을 복셀로 재생해 모양을 보려면 tests/support/VoxelSim 의 VoxelSim.attach 로 이 가짜의 호출을 흘려 준다.)
--
-- 사용:
--     local FakeTerrain = require("../../support/FakeTerrain")
--     local terrain = FakeTerrain.new({ MaxBlockSize = 512, Delay = 0.01, Shift = world.timeline.shift })
--     terrain:FillBlock(CFrame.new(0, -30, 0), Vector3.new(512, 20, 512), Enum.Material.Grass)
--     terrain.Calls[1].Kind == "FillBlock"   -- 기록(아래 "기록 형식")
--     terrain:Count("FillBlock")             -- 성공한 호출 수. Count() 는 모든 성공, Count(kind, status) 로 상태 지정
--
-- 옵션(전부 선택, 생성 뒤에도 terrain.Options.<이름> 을 바꿔서 도중에 주입할 수 있다):
--   MaxBlockSize   FillBlock 한 변(x·y·z)이 이 값을 넘으면 오류로 거절(Status = "Rejected"). 기본 nil = 제한 없음
--   MaxVoxelDim    WriteVoxels 한 변 칸 수가 이 값을 넘으면 거절. 기본 nil
--   MaxCalls       성공·실패를 합친 호출이 이 수를 넘는 순간부터 오류로 거절("호출 수 한도"). 기본 nil
--   Delay          호출 하나가 걸리는 시간(초): 숫자, 또는 function(kind, index, record) → 초. 기본 0
--   DelayMode      "Shift"(기본: 양보 없이 시계만 흘린다 = Shift(초)) 또는 "Yield"(Wait(초)로 호출 스레드를 멈춘다 — Terrain 호출이 yield 하는 경우)
--   Shift / Wait   지연 구현 주입. 쓰는 모드의 함수가 없으면 오류(조용히 무시하지 않는다). ServiceWorld 는 timeline.shift / task.wait 를 넣어 준다
--   Fail           실패 주입: { [호출 번호] = "오류 메시지" } 또는 function(kind, index, record) → 메시지 or nil. 지연이 지난 뒤 error(메시지)
--   OnCall         function(record, args) 호출이 성공할 때마다 부른다(기록 직후). WriteVoxels 의 materials·occupancy 는 args.Materials / args.Occupancy 로만
--                  볼 수 있다(기본은 메모리 때문에 기록에 보관하지 않는다 — KeepVoxelData 참고). VoxelSim.attach 가 이 자리를 쓴다
--   KeepVoxelData  true 면 기록에 Materials / Occupancy 참조를 남긴다(기본 false: 수백만 칸을 붙잡지 않는다)
--   RequireAligned 기본 true: WriteVoxels 영역이 4 studs 격자에 맞지 않거나 배열 크기가 영역과 다르면 오류(실제 엔진이 거절하는 잘못된 호출을 잡는다)
--
-- 기록 형식(terrain.Calls, 호출 순서대로. 오류로 끝난 호출도 남긴다):
--   공통  { Kind = "FillBlock"|"WriteVoxels"|"Clear", Index = 전체 호출 번호(1~), Status = "Ok"|"Rejected"|"Failed"|"Pending"(지연 중), Error = 메시지?, At = 호출 시작 때 Clock() }
--   FillBlock    + Center(Vector3) Size(Vector3) Material(EnumItem) Min / Max({x,y,z}, 회전 없는 상자 기준)
--   WriteVoxels  + Min / Max({x,y,z}) Resolution Dims({nx,ny,nz}) Cells(칸 수) NonEmptyCells(점유 > 0 인 칸 수) Materials? Occupancy?(KeepVoxelData)
-- 상태: terrain.ClearCount, terrain.DelayTotal(주입한 지연의 합), terrain.HasContent(Clear 뒤 비어 있다가 비어 있지 않은 호출이 한 번이라도 성공했는가),
--   terrain.MaxExtents(Region3int16 — 복셀 격자 좌표의 바운딩 상자, 비어 있으면 0,0,0 두 개: 실제 엔진 동작은 문서에 없어서 가짜의 가정이다),
--   terrain:CountCells()(비어 있지 않은 칸 수의 합 — 겹침은 중복해서 센다: 가짜의 근사).
-- terrain:resetLog() 는 기록만 비운다(내용 상태 HasContent·MaxExtents 는 유지 — "미리 지형이 들어 있는 장소 파일" 흉내에 쓴다).

local MapWorld = require("./MapWorld")

local FakeTerrain = {}

local VOXEL = 4 -- 고정값(엔진): Terrain 복셀 한 변(studs)
local ALIGN_EPSILON = 1e-6

local function isFiniteNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function snapshotVec(vector)
	return { x = vector.X, y = vector.Y, z = vector.Z }
end

local function isAligned(value)
	local cells = value / VOXEL
	return math.abs(cells - math.floor(cells + 0.5)) < ALIGN_EPSILON
end

-- 3차원 [x][y][z] 배열의 크기(없으면 nil)
local function arrayDims(array)
	local nx = #array
	local first = array[1]
	if type(first) ~= "table" then
		return nil
	end
	local ny = #first
	local firstY = first[1]
	if type(firstY) ~= "table" then
		return nil
	end
	return nx, ny, #firstY
end

local function checkDims(array, nx, ny, nz, label)
	local ax, ay, az = arrayDims(array)
	if ax ~= nx or ay ~= ny or az ~= nz then
		error(
			string.format(
				"WriteVoxels: %s 배열 크기 %s×%s×%s 가 영역 칸 수 %d×%d×%d 와 다르다",
				label,
				tostring(ax),
				tostring(ay),
				tostring(az),
				nx,
				ny,
				nz
			),
			3
		)
	end
	for ix = 1, nx do
		local plane = array[ix]
		if #plane ~= ny then
			error(string.format("WriteVoxels: %s[%d] 의 y 크기가 %d 가 아니다", label, ix, ny), 3)
		end
		for iy = 1, ny do
			if #plane[iy] ~= nz then
				error(string.format("WriteVoxels: %s[%d][%d] 의 z 크기가 %d 가 아니다", label, ix, iy, nz), 3)
			end
		end
	end
end

local methods = {}

-- 호출 하나를 공통 절차로 처리한다: 기록 → 호출 수 한도 → 검증(거절) → 지연 → 실패 주입 → 성공 처리.
local function run(self, record, validate, apply)
	local options = self.Options
	self._index += 1
	record.Index = self._index
	record.Status = "Pending" -- 지연 중(Yield 모드)에는 아직 성공으로 세지 않는다
	record.At = options.Clock and options.Clock() or nil
	table.insert(self.Calls, record)

	local function reject(status, message)
		record.Status = status
		record.Error = message
		error(message, 0)
	end

	if options.MaxCalls ~= nil and self._index > options.MaxCalls then
		reject("Rejected", string.format("%s: 호출 수 한도(MaxCalls = %d) 초과", record.Kind, options.MaxCalls))
	end
	local rejection = validate()
	if rejection ~= nil then
		reject("Rejected", rejection)
	end

	local delay = options.Delay
	if type(delay) == "function" then
		delay = delay(record.Kind, record.Index, record)
	end
	if delay ~= nil and delay > 0 then
		self.DelayTotal += delay
		if options.DelayMode == "Yield" then
			if options.Wait == nil then
				error('FakeTerrain: DelayMode = "Yield" 인데 Wait 가 주입되지 않았다', 2)
			end
			options.Wait(delay)
		else
			if options.Shift == nil then
				error("FakeTerrain: Delay 를 쓰려면 Shift(시계를 흘리는 함수)를 주입해야 한다", 2)
			end
			options.Shift(delay)
		end
	end

	local fail = options.Fail
	local message = nil
	if type(fail) == "function" then
		message = fail(record.Kind, record.Index, record)
	elseif type(fail) == "table" then
		message = fail[record.Index]
	end
	if message ~= nil then
		reject("Failed", tostring(message))
	end

	record.Status = "Ok"
	apply()
end

local function extendBounds(self, minX, minY, minZ, maxX, maxY, maxZ)
	local bounds = self._bounds
	if bounds == nil then
		self._bounds = { minX, minY, minZ, maxX, maxY, maxZ }
		return
	end
	bounds[1] = math.min(bounds[1], minX)
	bounds[2] = math.min(bounds[2], minY)
	bounds[3] = math.min(bounds[3], minZ)
	bounds[4] = math.max(bounds[4], maxX)
	bounds[5] = math.max(bounds[5], maxY)
	bounds[6] = math.max(bounds[6], maxZ)
end

function methods.FillBlock(self, cframe, size, material)
	if MapWorld.typeof(cframe) ~= "CFrame" then
		error("FillBlock: 첫 인자는 CFrame 이어야 한다(" .. MapWorld.typeof(cframe) .. ")", 2)
	end
	if MapWorld.typeof(size) ~= "Vector3" then
		error("FillBlock: 둘째 인자는 Vector3 여야 한다(" .. MapWorld.typeof(size) .. ")", 2)
	end
	if MapWorld.typeof(material) ~= "EnumItem" or material.EnumType.Name ~= "Material" then
		error("FillBlock: 셋째 인자는 Enum.Material 이어야 한다(" .. tostring(material) .. ")", 2)
	end
	local center = cframe.Position
	local half = size / 2
	local record = {
		Kind = "FillBlock",
		CFrame = cframe,
		Center = center,
		Size = size,
		Material = material,
		Min = snapshotVec(center - half),
		Max = snapshotVec(center + half),
	}
	run(self, record, function()
		for _, value in { size.X, size.Y, size.Z, center.X, center.Y, center.Z } do
			if not isFiniteNumber(value) then
				return "FillBlock: 위치·크기에 NaN 또는 무한대가 있다"
			end
		end
		if size.X <= 0 or size.Y <= 0 or size.Z <= 0 then
			return string.format("FillBlock: 크기가 0 이하다(%s)", tostring(size))
		end
		local limit = self.Options.MaxBlockSize
		if limit ~= nil and (size.X > limit or size.Y > limit or size.Z > limit) then
			return string.format(
				"FillBlock: 크기 %s 가 최대 블록 크기(MaxBlockSize = %d)를 넘었다",
				tostring(size),
				limit
			)
		end
		return nil
	end, function()
		if material.Name ~= "Air" then
			self.HasContent = true
			extendBounds(
				self,
				math.floor(record.Min.x / VOXEL),
				math.floor(record.Min.y / VOXEL),
				math.floor(record.Min.z / VOXEL),
				math.ceil(record.Max.x / VOXEL),
				math.ceil(record.Max.y / VOXEL),
				math.ceil(record.Max.z / VOXEL)
			)
			self._cells += math.max(1, math.floor((size.X / VOXEL) * (size.Y / VOXEL) * (size.Z / VOXEL) + 0.5))
		end
		if self.Options.OnCall ~= nil then
			self.Options.OnCall(record, { CFrame = cframe, Size = size, Material = material })
		end
	end)
end

function methods.WriteVoxels(self, region, resolution, materials, occupancy)
	if MapWorld.typeof(region) ~= "Region3" then
		error("WriteVoxels: 첫 인자는 Region3 이어야 한다(" .. MapWorld.typeof(region) .. ")", 2)
	end
	if type(materials) ~= "table" or type(occupancy) ~= "table" then
		error("WriteVoxels: materials 와 occupancy 는 3차원 배열(table)이어야 한다", 2)
	end
	local size = region.Size
	local nx, ny, nz = size.X / VOXEL, size.Y / VOXEL, size.Z / VOXEL
	local record = {
		Kind = "WriteVoxels",
		Region = region,
		Resolution = resolution,
		Min = snapshotVec(region.Min),
		Max = snapshotVec(region.Max),
		Dims = { nx = nx, ny = ny, nz = nz },
		Cells = nx * ny * nz,
		NonEmptyCells = 0,
	}
	run(self, record, function()
		if resolution ~= VOXEL then
			return "WriteVoxels: Resolution 은 4 여야 한다(" .. tostring(resolution) .. ")"
		end
		if self.Options.RequireAligned ~= false then
			for _, value in { region.Min.X, region.Min.Y, region.Min.Z, region.Max.X, region.Max.Y, region.Max.Z } do
				if not isFiniteNumber(value) or not isAligned(value) then
					return "WriteVoxels: 영역이 4 studs 격자에 맞지 않는다(" .. tostring(value) .. ")"
				end
			end
			if nx < 1 or ny < 1 or nz < 1 then
				return "WriteVoxels: 영역이 비어 있다"
			end
		end
		local limit = self.Options.MaxVoxelDim
		if limit ~= nil and (nx > limit or ny > limit or nz > limit) then
			return string.format(
				"WriteVoxels: 칸 수 %d×%d×%d 가 최대(MaxVoxelDim = %d)를 넘었다",
				nx,
				ny,
				nz,
				limit
			)
		end
		if self.Options.RequireAligned ~= false then
			local ok, err = pcall(function()
				checkDims(materials, nx, ny, nz, "materials")
				checkDims(occupancy, nx, ny, nz, "occupancy")
			end)
			if not ok then
				return tostring(err)
			end
		end
		return nil
	end, function()
		local nonEmpty = 0
		for ix = 1, #occupancy do
			local plane = occupancy[ix]
			for iy = 1, #plane do
				for _, value in plane[iy] do
					if value > 0 then
						nonEmpty += 1
					end
				end
			end
		end
		record.NonEmptyCells = nonEmpty
		if self.Options.KeepVoxelData then
			record.Materials = materials
			record.Occupancy = occupancy
		end
		if nonEmpty > 0 then
			self.HasContent = true
			extendBounds(
				self,
				math.floor(record.Min.x / VOXEL),
				math.floor(record.Min.y / VOXEL),
				math.floor(record.Min.z / VOXEL),
				math.ceil(record.Max.x / VOXEL),
				math.ceil(record.Max.y / VOXEL),
				math.ceil(record.Max.z / VOXEL)
			)
			self._cells += nonEmpty
		end
		if self.Options.OnCall ~= nil then
			self.Options.OnCall(record, {
				Region = region,
				Resolution = resolution,
				Materials = materials,
				Occupancy = occupancy,
			})
		end
	end)
end

function methods.Clear(self)
	local record = { Kind = "Clear" }
	run(self, record, function()
		return nil
	end, function()
		self.ClearCount += 1
		self.HasContent = false
		self._bounds = nil
		self._cells = 0
		if self.Options.OnCall ~= nil then
			self.Options.OnCall(record, {})
		end
	end)
end

function methods.CountCells(self)
	return self._cells
end

function methods.Count(self, kind, status)
	local count = 0
	for _, record in self.Calls do
		if (kind == nil or record.Kind == kind) and record.Status == (status or "Ok") then
			count += 1
		end
	end
	return count
end

-- 기록만 비운다(호출 번호도 처음부터 다시 센다). 지형 내용 상태(HasContent·MaxExtents·CountCells)와 ClearCount 는 그대로다.
function methods.resetLog(self)
	self.Calls = {}
	self._index = 0
	self.DelayTotal = 0
end

function FakeTerrain.new(options)
	local terrain = {
		Options = options or {},
		Calls = {},
		ClearCount = 0,
		DelayTotal = 0,
		HasContent = false,
		_index = 0,
		_cells = 0,
		_bounds = nil,
	}
	return setmetatable(terrain, {
		__index = function(self, key)
			if key == "MaxExtents" then
				local bounds = rawget(self, "_bounds")
				if bounds == nil then
					return MapWorld.Region3int16.new(
						MapWorld.Vector3int16.new(0, 0, 0),
						MapWorld.Vector3int16.new(0, 0, 0)
					)
				end
				return MapWorld.Region3int16.new(
					MapWorld.Vector3int16.new(bounds[1], bounds[2], bounds[3]),
					MapWorld.Vector3int16.new(bounds[4], bounds[5], bounds[6])
				)
			end
			return methods[key]
		end,
	})
end

-- 가짜 Instance(class "Terrain")에 이 가짜의 메서드·MaxExtents 를 연결한다. 인스턴스에서 terrain:FillBlock(...) 을 부르면 이 가짜가 받는다.
-- instance 는 ServiceWorld.newInstance 가 만든 것(속성 설정이 가능한 것)이어야 한다.
-- defineGetter(instance, 이름, fn) 이 주어지면 MaxExtents 를 읽을 때마다 가짜의 현재 값을 돌려주도록 연결한다(ServiceWorld 가 넘긴다).
function FakeTerrain.bind(instance, terrain, defineGetter)
	for name in methods do
		if name ~= "resetLog" and name ~= "Count" then
			instance[name] = function(_self, ...)
				return terrain[name](terrain, ...)
			end
		end
	end
	if defineGetter ~= nil then
		defineGetter(instance, "MaxExtents", function()
			return terrain.MaxExtents
		end)
	end
	instance.FakeTerrain = terrain
end

return FakeTerrain
