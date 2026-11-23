--!nonstrict
-- 복셀 재생기(Lune 전용). 지형 연산 목록(TerrainPlan 의 Block / Voxels, 또는 FakeTerrain 의 FillBlock / WriteVoxels 호출)을 순서대로 "다운샘플 복셀 열"에
-- 재생해서, 열마다 무엇이 있는지(육지 / 마른 바닥 / 물, 표면·수면·바닥 높이, 역할)를 질의한다. 연산이 올바른 지형을 만드는지를 Plan 의 정답과 비교하는 데 쓴다
-- (spec: tests/unit/map/voxelsim.spec, terrainplan_voxelsim.spec). 지형의 렌더링·물리·재질 색은 흉내 내지 않는다.
--
-- ■ 복셀 격자와 표본
--   복셀 = VoxelSize(4) studs 정육면체, 월드 원점에 정렬(경계가 VoxelSize 의 배수). 맵 한 변이 10000 이면 열이 2500×2500 개(층까지 1억 칸 이상)라서
--   Downsample = D 이면 복셀 열 D 개 중 하나만(x·z 둘 다 격자 시작점에서 D 의 배수 번째) "표본 열"로 저장한다. 표본 열은 정확한 복셀 열 하나이고(평균이 아니다),
--   그 열의 중심은 ((gx + 0.5) × VoxelSize, (gz + 0.5) × VoxelSize) 다(gx·gz = 월드 복셀 번호). D = 1 이면 전부 저장한다.
--   메모리 = 표본 열 수 × 층 수 × 2 바이트(buffer 두 개: 역할 · 점유). 기본 한도 MaxBytes 를 넘으면 error(권장 Downsample 을 알려 준다).
--
-- ■ 재생 규칙: 연산을 목록 순서대로 하나씩 덮어쓴다 = "뒤의 연산이 앞의 연산을 이긴다". 칸마다 (역할, 점유) 를 통째로 바꾼다.
--   Block  : [Min, Max) 상자 전체를 Role 로 채운다(점유: Air → 0, 그 밖 → 1). FillBlock Air = 파냄.
--   Voxels : chunkData(op) 의 Mat(칸마다 역할 1바이트)·Occ(칸마다 round(점유 × 255) 1바이트)를 그대로 쓴다. 칸 순서 x 바깥 → y → z 안쪽, 1-기반 인덱스
--            ((ix - 1) × ny + (iy - 1)) × nz + iz — TerrainPlan 머리말과 같다.
--   Min/Max/Dims 가 VoxelSize 격자에 맞지 않거나 바이트 길이가 Dims 와 다르면 error. 맵(Extent)·층 범위(Bottom ~ Top) 밖은 조용히 잘라 낸다(Stats.Clipped 에 센다).
--
-- ■ 사용
--     local sim = VoxelSim.new({ Size = 10000, Bottom = -60, Top = 20, Downsample = 4 })     -- 또는 Extent = { MinX, MaxX, MinZ, MaxZ }
--     sim:replay(result.Ops, function(op) return TerrainPlan.chunkData(tcfg, plan, kit, op) end)
--     local info = sim:column(x, z)    -- { X, Z(표본 열 중심), Class = "Empty"|"Land"|"Bed"|"Water", SurfaceY, WaterY?, BedY?, LandY? }
--     sim:classAt(x, z), sim:cell(x, y, z) → role, occupancy(0~1), sim:forEachColumn(fn(cx, cz)), sim:summary(), sim.Stats
--   FakeTerrain 와 함께(WriteVoxels 의 materials/occupancy 배열을 받아 재생): VoxelSim.attach(fakeTerrain, sim, { Grass = 1, Sand = 2, Water = 3, Air = 0 })
--
-- ■ 열 분류(Class): 위에서부터 첫 "비어 있지 않은 칸"(역할 ≠ Air 이고 점유 > 0)의 역할 — Water → "Water", Land → "Land", Bed → "Bed"(물 없는 마른 바닥), 없으면 "Empty".
--   SurfaceY = 그 칸의 윗면(칸 아랫면 + VoxelSize × 점유). Water 열이면 WaterY = SurfaceY 이고 그 아래의 첫 Bed/Land 칸 윗면이 BedY(없으면 nil).
--   Land 열은 LandY = SurfaceY, Bed 열은 BedY = SurfaceY.

local VoxelSim = {}
VoxelSim.__index = VoxelSim

-- 역할 코드. src/shared/Logic/TerrainPlan.luau 의 Role 과 같아야 한다(voxelsim.spec 이 일치를 검사한다).
VoxelSim.Role = { Air = 0, Land = 1, Bed = 2, Water = 3, Snow = 4, DeepBed = 5 }
VoxelSim.ClassOfRole = { [0] = "Empty", [1] = "Land", [2] = "Bed", [3] = "Water", [4] = "Land", [5] = "Bed" } -- D-408: 심해 바닥(DeepBed)도 물 바닥 열이다 -- D-405: 눈(Snow)도 육지 열이다

local ALIGN_EPSILON = 1e-6
local DEFAULT_MAX_BYTES = 256 * 1024 * 1024 -- 기본 메모리 한도(시험 안전장치)
local OCC_FULL = 255
local DEFAULT_MATERIAL_ROLES = { Air = 0, Grass = 1, Sand = 2, Water = 3, Snow = 4, Basalt = 5 } -- 재질 이름 → 역할(FakeTerrain 호출 재생용 기본값)

local function toCell(value, voxel, what)
	local cell = value / voxel
	local rounded = math.floor(cell + 0.5)
	if math.abs(cell - rounded) > ALIGN_EPSILON then
		error(
			string.format(
				"VoxelSim: %s = %s 가 복셀 크기 %d 의 배수가 아니다",
				what,
				tostring(value),
				voxel
			),
			3
		)
	end
	return rounded
end

-- 구간 [a, b) 안에 있는 표본 번호 범위(양끝 포함). 비면 nil
local function sampleRange(first, count, stride, a, b)
	local lo = math.max(0, math.ceil((a - first) / stride))
	local hi = math.min(count - 1, math.ceil((b - first) / stride) - 1)
	if hi < lo then
		return nil
	end
	return lo, hi
end

function VoxelSim.new(opts)
	local voxel = opts.VoxelSize or 4
	local downsample = opts.Downsample or 1
	if downsample < 1 or math.floor(downsample) ~= downsample then
		error("VoxelSim.new: Downsample 은 1 이상의 정수여야 한다", 2)
	end
	local minX, maxX, minZ, maxZ
	if opts.Extent ~= nil then
		minX, maxX, minZ, maxZ = opts.Extent.MinX, opts.Extent.MaxX, opts.Extent.MinZ, opts.Extent.MaxZ
	elseif opts.Size ~= nil then
		minX, maxX, minZ, maxZ = -opts.Size / 2, opts.Size / 2, -opts.Size / 2, opts.Size / 2
	else
		error("VoxelSim.new: Size 또는 Extent 가 필요하다", 2)
	end
	if opts.Bottom == nil or opts.Top == nil then
		error("VoxelSim.new: Bottom 과 Top(층 범위의 y)이 필요하다", 2)
	end
	local firstGx = math.floor(minX / voxel + ALIGN_EPSILON)
	local firstGz = math.floor(minZ / voxel + ALIGN_EPSILON)
	local lastGx = math.ceil(maxX / voxel - ALIGN_EPSILON) -- 끝(미포함)
	local lastGz = math.ceil(maxZ / voxel - ALIGN_EPSILON)
	local bottomCell = toCell(opts.Bottom, voxel, "Bottom")
	local topCell = toCell(opts.Top, voxel, "Top")
	if topCell <= bottomCell then
		error("VoxelSim.new: Top 이 Bottom 보다 커야 한다", 2)
	end
	local nx = math.ceil((lastGx - firstGx) / downsample)
	local nz = math.ceil((lastGz - firstGz) / downsample)
	local layers = topCell - bottomCell
	local bytes = nx * nz * layers
	local maxBytes = opts.MaxBytes or DEFAULT_MAX_BYTES
	if bytes * 2 > maxBytes then
		local needed = math.ceil(downsample * math.sqrt((bytes * 2) / maxBytes))
		error(
			string.format(
				"VoxelSim.new: 메모리 %d MB 가 한도 %d MB 를 넘는다(표본 열 %d×%d, 층 %d). Downsample 을 %d 이상으로 올려라",
				bytes * 2 / 1048576,
				maxBytes / 1048576,
				nx,
				nz,
				layers,
				needed
			),
			2
		)
	end
	local self = setmetatable({
		VoxelSize = voxel,
		Downsample = downsample,
		Bottom = opts.Bottom,
		Top = opts.Top,
		Layers = layers,
		NX = nx, -- 표본 열 수(x 방향 / z 방향)
		NZ = nz,
		FirstGx = firstGx, -- 표본 0 번의 월드 복셀 번호
		FirstGz = firstGz,
		LastGx = lastGx,
		LastGz = lastGz,
		_bottomCell = bottomCell,
		_mat = buffer.create(bytes),
		_occ = buffer.create(bytes),
		Stats = { Ops = 0, Blocks = 0, Voxels = 0, Clipped = 0, Clears = 0, Bytes = bytes * 2, Columns = nx * nz },
	}, VoxelSim)
	return self
end

-- 모든 칸을 Air 로 되돌린다(Terrain:Clear)
function VoxelSim.clear(self)
	buffer.fill(self._mat, 0, 0)
	buffer.fill(self._occ, 0, 0)
	self.Stats.Clears += 1
end

-- 상자 [min, max) (월드 studs, {x,y,z} 표) 를 role 로 채운다(점유: Air → 0, 그 밖 → occupancy 또는 1)
function VoxelSim.applyBlock(self, min, max, role, occupancy)
	local voxel = self.VoxelSize
	local gxa, gxb = toCell(min.x, voxel, "Min.x"), toCell(max.x, voxel, "Max.x")
	local gya, gyb = toCell(min.y, voxel, "Min.y"), toCell(max.y, voxel, "Max.y")
	local gza, gzb = toCell(min.z, voxel, "Min.z"), toCell(max.z, voxel, "Max.z")
	if gxb <= gxa or gyb <= gya or gzb <= gza then
		error("VoxelSim.applyBlock: 상자가 비어 있다(Max 가 Min 보다 커야 한다)", 2)
	end
	self.Stats.Ops += 1
	self.Stats.Blocks += 1
	local layerA = math.max(gya - self._bottomCell, 0)
	local layerB = math.min(gyb - self._bottomCell, self.Layers)
	local kxa, kxb = sampleRange(self.FirstGx, self.NX, self.Downsample, gxa, gxb)
	local kza, kzb = sampleRange(self.FirstGz, self.NZ, self.Downsample, gza, gzb)
	if layerB <= layerA or kxa == nil or kza == nil then
		self.Stats.Clipped += 1
		return
	end
	local occByte = if role == 0 then 0 else math.floor((occupancy or 1) * OCC_FULL + 0.5)
	local count = layerB - layerA
	local layers, nx = self.Layers, self.NX
	for kz = kza, kzb do
		for kx = kxa, kxb do
			local base = (kz * nx + kx) * layers + layerA
			buffer.fill(self._mat, base, role, count)
			buffer.fill(self._occ, base, occByte, count)
		end
	end
end

-- Voxels 연산 하나. op = { Min = {x,y,z}, Dims = {nx,ny,nz} }, data = { Mat = string, Occ = string }
function VoxelSim.applyBytes(self, op, data)
	local voxel = self.VoxelSize
	local dims = op.Dims
	local cells = dims.nx * dims.ny * dims.nz
	if #data.Mat ~= cells or #data.Occ ~= cells then
		error(
			string.format(
				"VoxelSim.applyBytes: 바이트 길이(Mat %d, Occ %d)가 Dims %d×%d×%d = %d 와 다르다",
				#data.Mat,
				#data.Occ,
				dims.nx,
				dims.ny,
				dims.nz,
				cells
			),
			2
		)
	end
	local gxa = toCell(op.Min.x, voxel, "Min.x")
	local gya = toCell(op.Min.y, voxel, "Min.y")
	local gza = toCell(op.Min.z, voxel, "Min.z")
	self.Stats.Ops += 1
	self.Stats.Voxels += 1
	local layerBase = gya - self._bottomCell -- 연산의 0 번 층이 시뮬레이터의 몇 번 층인가(음수 가능)
	local layerA = math.max(layerBase, 0)
	local layerB = math.min(layerBase + dims.ny, self.Layers)
	local kxa, kxb = sampleRange(self.FirstGx, self.NX, self.Downsample, gxa, gxa + dims.nx)
	local kza, kzb = sampleRange(self.FirstGz, self.NZ, self.Downsample, gza, gza + dims.nz)
	if layerB <= layerA or kxa == nil or kza == nil then
		self.Stats.Clipped += 1
		return
	end
	local layers, nx, ny, nz = self.Layers, self.NX, dims.ny, dims.nz
	local mat, occ = self._mat, self._occ
	local matBytes, occBytes = data.Mat, data.Occ
	for kz = kza, kzb do
		local iz = self.FirstGz + kz * self.Downsample - gza
		for kx = kxa, kxb do
			local ix = self.FirstGx + kx * self.Downsample - gxa
			local column = (kz * nx + kx) * layers
			local source = ix * ny * nz + iz + 1 -- iy = 0 일 때의 1-기반 인덱스
			for layer = layerA, layerB - 1 do
				local index = source + (layer - layerBase) * nz
				buffer.writeu8(mat, column + layer, string.byte(matBytes, index))
				buffer.writeu8(occ, column + layer, string.byte(occBytes, index))
			end
		end
	end
end

-- 연산 하나(TerrainPlan 의 BlockOp / VoxelsOp). Voxels 는 chunkData(op) → { Mat, Occ } 가 필요하다.
function VoxelSim.apply(self, op, chunkData)
	if op.Kind == "Block" then
		self:applyBlock(op.Min, op.Max, op.Role)
	elseif op.Kind == "Voxels" then
		if chunkData == nil then
			error("VoxelSim.apply: Voxels 연산에는 chunkData 함수가 필요하다", 2)
		end
		self:applyBytes(op, chunkData(op))
	else
		error("VoxelSim.apply: 알 수 없는 연산 종류: " .. tostring(op.Kind), 2)
	end
end

-- 연산 목록을 순서대로 재생한다(뒤가 이긴다)
function VoxelSim.replay(self, ops, chunkData)
	for _, op in ops do
		self:apply(op, chunkData)
	end
end

----------------------------------------------------------------------
-- 질의
----------------------------------------------------------------------
-- 월드 (x, z) 가 속한 표본 열 번호(0-기반). 맵 밖이면 nil. 표본 열은 (x, z) 가 있는 D×D 복셀 묶음의 "처음" 복셀 열이다(= 묶음의 최소 x·z 쪽).
function VoxelSim.sampleIndex(self, x, z)
	local gx = math.floor(x / self.VoxelSize)
	local gz = math.floor(z / self.VoxelSize)
	if gx < self.FirstGx or gz < self.FirstGz or gx >= self.LastGx or gz >= self.LastGz then
		return nil
	end
	return (gx - self.FirstGx) // self.Downsample, (gz - self.FirstGz) // self.Downsample
end

-- 표본 열의 중심 좌표
function VoxelSim.columnCenter(self, kx, kz)
	local voxel = self.VoxelSize
	return (self.FirstGx + kx * self.Downsample + 0.5) * voxel, (self.FirstGz + kz * self.Downsample + 0.5) * voxel
end

-- 월드 (x, z) 가 쓰이는 표본 열의 중심(= column(x, z) 가 실제로 보는 열). 맵 밖이면 nil
function VoxelSim.snap(self, x, z)
	local kx, kz = self:sampleIndex(x, z)
	if kx == nil then
		return nil, nil
	end
	return self:columnCenter(kx, kz)
end

function VoxelSim.forEachColumn(self, fn)
	for kz = 0, self.NZ - 1 do
		for kx = 0, self.NX - 1 do
			local cx, cz = self:columnCenter(kx, kz)
			fn(cx, cz, kx, kz)
		end
	end
end

-- 월드 (x, y, z) 의 칸: 역할, 점유(0~1). 표본 열 밖·층 밖이면 nil
function VoxelSim.cell(self, x, y, z)
	local kx, kz = self:sampleIndex(x, z)
	if kx == nil then
		return nil, nil
	end
	local layer = math.floor(y / self.VoxelSize) - self._bottomCell
	if layer < 0 or layer >= self.Layers then
		return nil, nil
	end
	local index = (kz * self.NX + kx) * self.Layers + layer
	return buffer.readu8(self._mat, index), buffer.readu8(self._occ, index) / OCC_FULL
end

-- 표본 열을 위에서부터 훑어 가장 위의 비어 있지 않은 칸을 찾는다. 돌려주는 값: 칸 번호(0-기반 층), 역할, 점유(0~1) — 없으면 nil
local function topCell(self, column)
	local mat, occ = self._mat, self._occ
	for layer = self.Layers - 1, 0, -1 do
		local role = buffer.readu8(mat, column + layer)
		if role ~= 0 then
			local occupancy = buffer.readu8(occ, column + layer)
			if occupancy > 0 then
				return layer, role, occupancy / OCC_FULL
			end
		end
	end
	return nil, nil, nil
end

function VoxelSim.classAt(self, x, z)
	local kx, kz = self:sampleIndex(x, z)
	if kx == nil then
		return nil
	end
	local _, role = topCell(self, (kz * self.NX + kx) * self.Layers)
	return VoxelSim.ClassOfRole[role or 0]
end

-- 열 정보(맵 밖이면 nil). X·Z 는 실제로 본 표본 열의 중심이다.
function VoxelSim.column(self, x, z)
	local kx, kz = self:sampleIndex(x, z)
	if kx == nil then
		return nil
	end
	local voxel = self.VoxelSize
	local column = (kz * self.NX + kx) * self.Layers
	local cx, cz = self:columnCenter(kx, kz)
	local layer, role, occupancy = topCell(self, column)
	local info = { X = cx, Z = cz, Class = "Empty" }
	if layer == nil then
		return info
	end
	local surface = (self._bottomCell + layer + occupancy) * voxel
	info.Class = VoxelSim.ClassOfRole[role]
	info.SurfaceY = surface
	if role == VoxelSim.Role.Land or role == VoxelSim.Role.Snow then
		info.LandY = surface
		info.Snow = role == VoxelSim.Role.Snow
	elseif role == VoxelSim.Role.Bed or role == VoxelSim.Role.DeepBed then
		info.BedY = surface
		info.DeepBed = role == VoxelSim.Role.DeepBed
	else
		info.WaterY = surface
		local mat, occ = self._mat, self._occ
		for below = layer - 1, 0, -1 do
			local belowRole = buffer.readu8(mat, column + below)
			local belowOcc = buffer.readu8(occ, column + below)
			if
				(
					belowRole == VoxelSim.Role.Bed
					or belowRole == VoxelSim.Role.DeepBed
					or belowRole == VoxelSim.Role.Land
				) and belowOcc > 0
			then
				info.BedY = (self._bottomCell + below + belowOcc / OCC_FULL) * voxel
				info.DeepBed = belowRole == VoxelSim.Role.DeepBed
				break
			end
		end
	end
	return info
end

-- 모든 표본 열의 분류별 개수: { Empty, Land, Bed, Water, Columns }
function VoxelSim.summary(self)
	local counts = { Empty = 0, Land = 0, Bed = 0, Water = 0, Columns = self.NX * self.NZ }
	local layers = self.Layers
	for column = 0, self.NX * self.NZ - 1 do
		local _, role = topCell(self, column * layers)
		counts[VoxelSim.ClassOfRole[role or 0]] += 1
	end
	return counts
end

----------------------------------------------------------------------
-- FakeTerrain 연결: 호출(FillBlock / WriteVoxels / Clear)을 받아 재생한다.
-- materialRoles = { [재질 이름] = 역할 코드 }(기본 Air 0, Grass 1, Sand 2, Water 3). 모르는 재질이면 error.
-- 이미 걸려 있던 OnCall 은 먼저 부른다. 돌려주는 값은 연결을 푸는 함수.
----------------------------------------------------------------------
function VoxelSim.applyCall(self, record, args, materialRoles)
	materialRoles = materialRoles or DEFAULT_MATERIAL_ROLES
	local function roleOf(material)
		local role = materialRoles[material.Name]
		if role == nil then
			error("VoxelSim: 역할을 모르는 재질: " .. tostring(material.Name), 3)
		end
		return role
	end
	if record.Kind == "Clear" then
		self:clear()
	elseif record.Kind == "FillBlock" then
		self:applyBlock(record.Min, record.Max, roleOf(args.Material))
	elseif record.Kind == "WriteVoxels" then
		local min = record.Min
		local dims = record.Dims
		local mat = buffer.create(dims.nx * dims.ny * dims.nz)
		local occ = buffer.create(dims.nx * dims.ny * dims.nz)
		local index = 0
		for ix = 1, dims.nx do
			for iy = 1, dims.ny do
				for iz = 1, dims.nz do
					local material = args.Materials[ix][iy][iz]
					local role = roleOf(material)
					local occupancy = args.Occupancy[ix][iy][iz]
					buffer.writeu8(mat, index, role)
					buffer.writeu8(occ, index, math.floor(occupancy * OCC_FULL + 0.5))
					index += 1
				end
			end
		end
		self:applyBytes({ Min = min, Dims = dims }, { Mat = buffer.tostring(mat), Occ = buffer.tostring(occ) })
	end
end

function VoxelSim.attach(terrain, sim, materialRoles)
	local previous = terrain.Options.OnCall
	terrain.Options.OnCall = function(record, args)
		if previous ~= nil then
			previous(record, args)
		end
		sim:applyCall(record, args, materialRoles)
	end
	return function()
		terrain.Options.OnCall = previous
	end
end

return VoxelSim
