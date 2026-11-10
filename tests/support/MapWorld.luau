--!nonstrict
-- 맵(3b) 시험용 가짜 Roblox 자료형 모음(Lune 전용). ServiceWorld·ClientWorld 와 스펙이 함께 쓰는 "값" 가짜들이다.
-- 상태가 없는 불변 값이라서 모듈 전역으로 하나만 둔다(세계마다 새로 만들 필요 없음). Roblox 의 필요한 일부만 흉내 낸다:
--   Vector3 · Vector3int16 · Vector2 · Region3 · Region3int16 · CFrame(new/Angles/곱/역/좌표 변환) · Color3 · UDim · UDim2 · Enum
--   + typeof(값의 종류) + CollectionService 가짜(태그).
-- 모든 값은 metatable.__rbxtype 에 Roblox 형 이름을 갖고(typeof 가 읽는다), 얼려 있어서 불변이다.
-- 흉내 내지 않는 것: 렌더링·물리·단위 변환 오차까지의 부동소수 일치. 비교는 정확한 값(__eq)이고 시험은 toBeNear 를 쓴다.
--
-- 사용:
--     local MapWorld = require("../../support/MapWorld")
--     local v = MapWorld.Vector3.new(1, 2, 3)
--     MapWorld.typeof(v) == "Vector3"
--     local cs = MapWorld.newCollectionService({ isLive = function(instance) return true end })

local MapWorld = {}

local luauTypeof = typeof

----------------------------------------------------------------------
-- Vector3 / Vector3int16 / Vector2
----------------------------------------------------------------------
local Vector3 = {}
local vector3Meta = { __rbxtype = "Vector3" }
local vector3Methods = {}

local function newVector3(x, y, z)
	return table.freeze(setmetatable({ X = x, Y = y, Z = z }, vector3Meta))
end

local function isVector3(value)
	return type(value) == "table" and getmetatable(value) == vector3Meta
end

function Vector3.new(x, y, z)
	return newVector3(x or 0, y or 0, z or 0)
end

Vector3.zero = newVector3(0, 0, 0)
Vector3.one = newVector3(1, 1, 1)
Vector3.xAxis = newVector3(1, 0, 0)
Vector3.yAxis = newVector3(0, 1, 0)
Vector3.zAxis = newVector3(0, 0, 1)

function vector3Methods.Dot(self, other)
	return self.X * other.X + self.Y * other.Y + self.Z * other.Z
end

function vector3Methods.Cross(self, other)
	return newVector3(
		self.Y * other.Z - self.Z * other.Y,
		self.Z * other.X - self.X * other.Z,
		self.X * other.Y - self.Y * other.X
	)
end

function vector3Methods.Lerp(self, other, alpha)
	return newVector3(
		self.X + (other.X - self.X) * alpha,
		self.Y + (other.Y - self.Y) * alpha,
		self.Z + (other.Z - self.Z) * alpha
	)
end

function vector3Methods.FuzzyEq(self, other, epsilon)
	epsilon = epsilon or 1e-5
	return math.abs(self.X - other.X) <= epsilon
		and math.abs(self.Y - other.Y) <= epsilon
		and math.abs(self.Z - other.Z) <= epsilon
end

function vector3Meta.__index(self, key)
	if key == "Magnitude" then
		return math.sqrt(self.X * self.X + self.Y * self.Y + self.Z * self.Z)
	elseif key == "Unit" then
		local length = math.sqrt(self.X * self.X + self.Y * self.Y + self.Z * self.Z)
		if length == 0 then
			return self
		end
		return newVector3(self.X / length, self.Y / length, self.Z / length)
	end
	return vector3Methods[key]
end

function vector3Meta.__add(a, b)
	return newVector3(a.X + b.X, a.Y + b.Y, a.Z + b.Z)
end

function vector3Meta.__sub(a, b)
	return newVector3(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
end

function vector3Meta.__mul(a, b)
	if type(a) == "number" then
		return newVector3(a * b.X, a * b.Y, a * b.Z)
	elseif type(b) == "number" then
		return newVector3(a.X * b, a.Y * b, a.Z * b)
	end
	return newVector3(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
end

function vector3Meta.__div(a, b)
	if type(b) == "number" then
		return newVector3(a.X / b, a.Y / b, a.Z / b)
	end
	return newVector3(a.X / b.X, a.Y / b.Y, a.Z / b.Z)
end

function vector3Meta.__unm(a)
	return newVector3(-a.X, -a.Y, -a.Z)
end

function vector3Meta.__eq(a, b)
	return a.X == b.X and a.Y == b.Y and a.Z == b.Z
end

function vector3Meta.__tostring(a)
	return string.format("%g, %g, %g", a.X, a.Y, a.Z)
end

local Vector3int16 = {}
local vector3int16Meta = { __rbxtype = "Vector3int16" }

function Vector3int16.new(x, y, z)
	return table.freeze(setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, vector3int16Meta))
end

function vector3int16Meta.__eq(a, b)
	return a.X == b.X and a.Y == b.Y and a.Z == b.Z
end

function vector3int16Meta.__tostring(a)
	return string.format("%d, %d, %d", a.X, a.Y, a.Z)
end

local Vector2 = {}
local vector2Meta = { __rbxtype = "Vector2" }

function Vector2.new(x, y)
	return table.freeze(setmetatable({ X = x or 0, Y = y or 0 }, vector2Meta))
end

function vector2Meta.__eq(a, b)
	return a.X == b.X and a.Y == b.Y
end

----------------------------------------------------------------------
-- CFrame (위치 + 3×3 회전 행렬, Roblox 규약: Angles(rx, ry, rz) = Rx · Ry · Rz)
----------------------------------------------------------------------
local CFrame = {}
local cframeMeta = { __rbxtype = "CFrame" }
local cframeMethods = {}

-- m = { r11, r12, r13, r21, r22, r23, r31, r32, r33 }(행 우선, GetComponents 의 R00~R22 와 같은 순서)
local function newCFrame(x, y, z, m)
	return table.freeze(setmetatable({ x = x, y = y, z = z, m = m }, cframeMeta))
end

local IDENTITY_ROTATION = table.freeze({ 1, 0, 0, 0, 1, 0, 0, 0, 1 })

local function matMul(a, b)
	local out = table.create(9, 0)
	for row = 0, 2 do
		for col = 0, 2 do
			local sum = 0
			for k = 0, 2 do
				sum += a[row * 3 + k + 1] * b[k * 3 + col + 1]
			end
			out[row * 3 + col + 1] = sum
		end
	end
	return out
end

local function matTranspose(a)
	return { a[1], a[4], a[7], a[2], a[5], a[8], a[3], a[6], a[9] }
end

local function rotateVector(m, x, y, z)
	return m[1] * x + m[2] * y + m[3] * z, m[4] * x + m[5] * y + m[6] * z, m[7] * x + m[8] * y + m[9] * z
end

function CFrame.new(a, b, c)
	if a == nil then
		return newCFrame(0, 0, 0, IDENTITY_ROTATION)
	elseif type(a) == "number" then
		return newCFrame(a, b or 0, c or 0, IDENTITY_ROTATION)
	elseif isVector3(a) and b == nil then
		return newCFrame(a.X, a.Y, a.Z, IDENTITY_ROTATION)
	end
	error("가짜 CFrame.new: 지원하지 않는 인자(숫자 3개 또는 Vector3 또는 없음만 지원)", 2)
end

CFrame.identity = newCFrame(0, 0, 0, IDENTITY_ROTATION)

function CFrame.Angles(rx, ry, rz)
	local cx, sx = math.cos(rx), math.sin(rx)
	local cy, sy = math.cos(ry), math.sin(ry)
	local cz, sz = math.cos(rz), math.sin(rz)
	local rotX = { 1, 0, 0, 0, cx, -sx, 0, sx, cx }
	local rotY = { cy, 0, sy, 0, 1, 0, -sy, 0, cy }
	local rotZ = { cz, -sz, 0, sz, cz, 0, 0, 0, 1 }
	return newCFrame(0, 0, 0, matMul(matMul(rotX, rotY), rotZ))
end

-- 9a: 축(Vector3, 길이는 무시) 둘레로 angle(라디안) 만큼 도는 회전(오른손 규칙, Roblox 의 CFrame.fromAxisAngle). 축이 0 이면 항등 회전.
function CFrame.fromAxisAngle(axis, angle)
	local length = math.sqrt(axis.X * axis.X + axis.Y * axis.Y + axis.Z * axis.Z)
	if length == 0 then
		return newCFrame(0, 0, 0, IDENTITY_ROTATION)
	end
	local kx, ky, kz = axis.X / length, axis.Y / length, axis.Z / length
	local c, s = math.cos(angle), math.sin(angle)
	local t = 1 - c
	return newCFrame(0, 0, 0, {
		c + kx * kx * t,
		kx * ky * t - kz * s,
		kx * kz * t + ky * s,
		ky * kx * t + kz * s,
		c + ky * ky * t,
		ky * kz * t - kx * s,
		kz * kx * t - ky * s,
		kz * ky * t + kx * s,
		c + kz * kz * t,
	})
end

function CFrame.fromEulerAnglesXYZ(rx, ry, rz)
	return CFrame.Angles(rx, ry, rz)
end

-- Y→X→Z 순서 회전(Roblox 의 fromOrientation). Yaw 만 쓰는 곳이 많아서 ry 만 의미가 있다.
function CFrame.fromOrientation(rx, ry, rz)
	local cx, sx = math.cos(rx), math.sin(rx)
	local cy, sy = math.cos(ry), math.sin(ry)
	local cz, sz = math.cos(rz), math.sin(rz)
	local rotX = { 1, 0, 0, 0, cx, -sx, 0, sx, cx }
	local rotY = { cy, 0, sy, 0, 1, 0, -sy, 0, cy }
	local rotZ = { cz, -sz, 0, sz, cz, 0, 0, 0, 1 }
	return newCFrame(0, 0, 0, matMul(matMul(rotY, rotX), rotZ))
end

function cframeMethods.Inverse(self)
	local transposed = matTranspose(self.m)
	local px, py, pz = rotateVector(transposed, -self.x, -self.y, -self.z)
	return newCFrame(px, py, pz, transposed)
end

function cframeMethods.ToWorldSpace(self, other)
	return self * other
end

function cframeMethods.ToObjectSpace(self, other)
	return cframeMethods.Inverse(self) * other
end

function cframeMethods.PointToWorldSpace(self, point)
	local x, y, z = rotateVector(self.m, point.X, point.Y, point.Z)
	return newVector3(x + self.x, y + self.y, z + self.z)
end

function cframeMethods.PointToObjectSpace(self, point)
	return cframeMethods.PointToWorldSpace(cframeMethods.Inverse(self), point)
end

function cframeMethods.VectorToWorldSpace(self, vector)
	local x, y, z = rotateVector(self.m, vector.X, vector.Y, vector.Z)
	return newVector3(x, y, z)
end

function cframeMethods.VectorToObjectSpace(self, vector)
	return cframeMethods.VectorToWorldSpace(cframeMethods.Inverse(self), vector)
end

function cframeMethods.GetComponents(self)
	local m = self.m
	return self.x, self.y, self.z, m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9]
end

-- Y→X→Z 순서 오일러 각(Roblox ToOrientation / ToEulerAnglesYXZ 와 같은 규약): rx, ry, rz
function cframeMethods.ToOrientation(self)
	local m = self.m
	local rx = math.asin(math.clamp(-m[6], -1, 1))
	local ry = math.atan2(m[3], m[9])
	local rz = math.atan2(m[4], m[5])
	return rx, ry, rz
end
cframeMethods.ToEulerAnglesYXZ = cframeMethods.ToOrientation

function cframeMethods.FuzzyEq(self, other, epsilon)
	epsilon = epsilon or 1e-5
	if
		math.abs(self.x - other.x) > epsilon
		or math.abs(self.y - other.y) > epsilon
		or math.abs(self.z - other.z) > epsilon
	then
		return false
	end
	for i = 1, 9 do
		if math.abs(self.m[i] - other.m[i]) > epsilon then
			return false
		end
	end
	return true
end

function cframeMeta.__index(self, key)
	if key == "Position" then
		return newVector3(self.x, self.y, self.z)
	elseif key == "X" then
		return self.x
	elseif key == "Y" then
		return self.y
	elseif key == "Z" then
		return self.z
	elseif key == "RightVector" then
		return newVector3(self.m[1], self.m[4], self.m[7])
	elseif key == "UpVector" then
		return newVector3(self.m[2], self.m[5], self.m[8])
	elseif key == "LookVector" then
		return newVector3(-self.m[3], -self.m[6], -self.m[9])
	end
	return cframeMethods[key]
end

function cframeMeta.__mul(a, b)
	if isVector3(b) then
		return cframeMethods.PointToWorldSpace(a, b)
	end
	local x, y, z = rotateVector(a.m, b.x, b.y, b.z)
	return newCFrame(a.x + x, a.y + y, a.z + z, matMul(a.m, b.m))
end

function cframeMeta.__add(a, b)
	return newCFrame(a.x + b.X, a.y + b.Y, a.z + b.Z, a.m)
end

function cframeMeta.__sub(a, b)
	return newCFrame(a.x - b.X, a.y - b.Y, a.z - b.Z, a.m)
end

function cframeMeta.__eq(a, b)
	if a.x ~= b.x or a.y ~= b.y or a.z ~= b.z then
		return false
	end
	for i = 1, 9 do
		if a.m[i] ~= b.m[i] then
			return false
		end
	end
	return true
end

function cframeMeta.__tostring(a)
	return string.format("%g, %g, %g", a.x, a.y, a.z)
end

----------------------------------------------------------------------
-- Region3 / Region3int16
----------------------------------------------------------------------
local Region3 = {}
local region3Meta = { __rbxtype = "Region3" }

function Region3.new(min, max)
	if not isVector3(min) or not isVector3(max) then
		error("가짜 Region3.new: 인자는 Vector3 두 개여야 한다", 2)
	end
	return table.freeze(setmetatable({
		Min = min,
		Max = max,
		Size = max - min,
		CFrame = CFrame.new((min + max) / 2),
	}, region3Meta))
end

local Region3int16 = {}
local region3int16Meta = { __rbxtype = "Region3int16" }

function Region3int16.new(min, max)
	return table.freeze(setmetatable({ Min = min, Max = max }, region3int16Meta))
end

----------------------------------------------------------------------
-- Color3 / UDim / UDim2
----------------------------------------------------------------------
local Color3 = {}
local color3Meta = { __rbxtype = "Color3" }

local function newColor3(r, g, b)
	return table.freeze(setmetatable({ R = r, G = g, B = b }, color3Meta))
end

function Color3.new(r, g, b)
	return newColor3(r or 0, g or 0, b or 0)
end

function Color3.fromRGB(r, g, b)
	return newColor3((r or 0) / 255, (g or 0) / 255, (b or 0) / 255)
end

function color3Meta.__eq(a, b)
	return a.R == b.R and a.G == b.G and a.B == b.B
end

local UDim = {}
local udimMeta = { __rbxtype = "UDim" }

function UDim.new(scale, offset)
	return table.freeze(setmetatable({ Scale = scale or 0, Offset = offset or 0 }, udimMeta))
end

function udimMeta.__eq(a, b)
	return a.Scale == b.Scale and a.Offset == b.Offset
end

local UDim2 = {}
local udim2Meta = { __rbxtype = "UDim2" }

local function newUDim2(xScale, xOffset, yScale, yOffset)
	local x, y = UDim.new(xScale, xOffset), UDim.new(yScale, yOffset)
	return table.freeze(setmetatable({ X = x, Y = y, Width = x, Height = y }, udim2Meta))
end

function UDim2.new(xScale, xOffset, yScale, yOffset)
	return newUDim2(xScale or 0, xOffset or 0, yScale or 0, yOffset or 0)
end

function UDim2.fromOffset(x, y)
	return newUDim2(0, x or 0, 0, y or 0)
end

function UDim2.fromScale(x, y)
	return newUDim2(x or 0, 0, y or 0, 0)
end

function udim2Meta.__eq(a, b)
	return a.X == b.X and a.Y == b.Y
end

----------------------------------------------------------------------
-- Enum: 항목은 이름으로 한 번만 만들어 같은 객체를 돌려준다(== 비교가 된다). 닫힌 열거형은 FromName 이 모르는 이름을 거절한다.
-- Enum.X.Y 는 닫혀 있지 않은 열거형이면 처음 읽을 때 항목을 만든다. 3b 가 쓰는 Material·PartType·SurfaceType 은 닫힌 목록이다.
----------------------------------------------------------------------
local CLOSED_ENUMS = {
	Material = {
		"Air",
		"Plastic",
		"SmoothPlastic",
		"Neon",
		"Wood",
		"WoodPlanks",
		"Marble",
		"Slate",
		"Concrete",
		"Granite",
		"Brick",
		"Pebble",
		"Cobblestone",
		"Rock",
		"Sandstone",
		"Basalt",
		"CrackedLava",
		"Limestone",
		"Pavement",
		"Metal",
		"CorrodedMetal",
		"DiamondPlate",
		"Foil",
		"Grass",
		"LeafyGrass",
		"Sand",
		"Fabric",
		"Snow",
		"Mud",
		"Ground",
		"Asphalt",
		"Salt",
		"Ice",
		"Glacier",
		"Glass",
		"ForceField",
		"Water",
	},
	PartType = { "Ball", "Block", "Cylinder", "Wedge", "CornerWedge" },
	SurfaceType = {
		"Smooth",
		"Glue",
		"Weld",
		"Studs",
		"Inlet",
		"Universal",
		"Hinge",
		"Motor",
		"SteppingMotor",
		"SmoothNoOutlines",
	},
}

local enumItemMeta = { __rbxtype = "EnumItem" }
function enumItemMeta.__tostring(item)
	return "Enum." .. item.EnumType.Name .. "." .. item.Name
end

local enumTypeMeta = { __rbxtype = "Enum" }
local Enum = {}

local function newEnumType(name)
	local enumType = { Name = name, _items = {}, _order = {}, _closed = CLOSED_ENUMS[name] ~= nil }
	setmetatable(enumType, enumTypeMeta)
	local function item(itemName)
		local found = enumType._items[itemName]
		if found == nil then
			found = setmetatable({ Name = itemName, Value = #enumType._order, EnumType = enumType }, enumItemMeta)
			table.freeze(found)
			enumType._items[itemName] = found
			table.insert(enumType._order, found)
		end
		return found
	end
	enumType._item = item
	for _, itemName in CLOSED_ENUMS[name] or {} do
		item(itemName)
	end
	return enumType
end

function enumTypeMeta.__index(self, key)
	if key == "FromName" then
		return function(_self, itemName)
			local found = rawget(self, "_items")[itemName]
			if found == nil then
				if rawget(self, "_closed") or type(itemName) ~= "string" then
					error(tostring(itemName) .. " is not a valid EnumItem of Enum." .. self.Name, 2)
				end
				found = rawget(self, "_item")(itemName)
			end
			return found
		end
	elseif key == "GetEnumItems" then
		return function(_self)
			return table.clone(rawget(self, "_order"))
		end
	end
	local found = rawget(self, "_items")[key]
	if found ~= nil then
		return found
	end
	if rawget(self, "_closed") then
		error(tostring(key) .. " is not a valid member of Enum." .. self.Name, 2)
	end
	return rawget(self, "_item")(key)
end

local enumTypes = {}
setmetatable(Enum, {
	__index = function(_, name)
		local found = enumTypes[name]
		if found == nil then
			found = newEnumType(name)
			enumTypes[name] = found
		end
		return found
	end,
})

----------------------------------------------------------------------
-- typeof: __rbxtype 가 있으면 그 이름, 없으면 Luau 기본 typeof
----------------------------------------------------------------------
local function fakeTypeof(value)
	if type(value) == "table" then
		local meta = getmetatable(value)
		if type(meta) == "table" then
			local name = rawget(meta, "__rbxtype")
			if name ~= nil then
				return name
			end
		end
	end
	return luauTypeof(value)
end

----------------------------------------------------------------------
-- CollectionService 가짜(태그): AddTag / RemoveTag / HasTag / GetTags / GetTagged
-- opts.isLive(instance) → 그 인스턴스가 세계(DataModel)에 붙어 있고 파괴되지 않았는가. GetTagged 는 살아 있는 것만 등록 순서대로 돌려준다
-- (실제 엔진도 DataModel 밖의 인스턴스는 GetTagged 에 나오지 않는다). 시험용 관찰: addCount(총 AddTag 호출 수), tagCount(tag).
----------------------------------------------------------------------
function MapWorld.newCollectionService(opts)
	local isLive = (opts or {}).isLive or function()
		return true
	end
	local service = { addCount = 0 }
	local tagsOf = setmetatable({}, { __mode = "k" }) -- 인스턴스 → { [tag] = 등록 순번 }
	local seq = 0

	local function checkArgs(instance, tag, level)
		if type(tag) ~= "string" then
			error("CollectionService: 태그는 문자열이어야 한다: " .. tostring(tag), level + 1)
		end
		if instance == nil then
			error("CollectionService: 인스턴스가 nil 이다", level + 1)
		end
	end

	function service.AddTag(_self, instance, tag)
		checkArgs(instance, tag, 2)
		service.addCount += 1
		local tags = tagsOf[instance]
		if tags == nil then
			tags = {}
			tagsOf[instance] = tags
		end
		if tags[tag] == nil then
			seq += 1
			tags[tag] = seq
		end
	end

	function service.RemoveTag(_self, instance, tag)
		checkArgs(instance, tag, 2)
		local tags = tagsOf[instance]
		if tags ~= nil then
			tags[tag] = nil
		end
	end

	function service.HasTag(_self, instance, tag)
		checkArgs(instance, tag, 2)
		local tags = tagsOf[instance]
		return tags ~= nil and tags[tag] ~= nil
	end

	function service.GetTags(_self, instance)
		local out = {}
		for tag in tagsOf[instance] or {} do
			table.insert(out, tag)
		end
		table.sort(out)
		return out
	end

	-- 같은 순서(등록 순서)를 보장하려고 인스턴스를 순번으로 정렬한다
	function service.GetTagged(_self, tag)
		if type(tag) ~= "string" then
			error("CollectionService:GetTagged: 태그는 문자열이어야 한다", 2)
		end
		local found = {}
		for instance, tags in tagsOf do
			local order = tags[tag]
			if order ~= nil and isLive(instance) then
				table.insert(found, { instance = instance, order = order })
			end
		end
		table.sort(found, function(a, b)
			return a.order < b.order
		end)
		local out = table.create(#found)
		for index, entry in found do
			out[index] = entry.instance
		end
		return out
	end

	-- 시험용: 태그를 가진 모든 인스턴스 수(살아 있지 않아도 센다)
	function service.tagCount(_self, tag)
		local count = 0
		for _, tags in tagsOf do
			if tags[tag] ~= nil then
				count += 1
			end
		end
		return count
	end

	return service
end

MapWorld.Vector3 = Vector3
MapWorld.Vector3int16 = Vector3int16
MapWorld.Vector2 = Vector2
MapWorld.CFrame = CFrame
MapWorld.Region3 = Region3
MapWorld.Region3int16 = Region3int16
MapWorld.Color3 = Color3
MapWorld.UDim = UDim
MapWorld.UDim2 = UDim2
MapWorld.Enum = Enum
MapWorld.typeof = fakeTypeof
MapWorld.isVector3 = isVector3

-- 가짜 환경에 넣을 전역 값 표(이미 있는 이름은 덮어쓰지 않는 쪽이 호출자의 선택)
function MapWorld.globals()
	return {
		Vector3 = Vector3,
		Vector3int16 = Vector3int16,
		Vector2 = Vector2,
		CFrame = CFrame,
		Region3 = Region3,
		Region3int16 = Region3int16,
		Color3 = Color3,
		UDim = UDim,
		UDim2 = UDim2,
		typeof = fakeTypeof,
	}
end

return MapWorld
