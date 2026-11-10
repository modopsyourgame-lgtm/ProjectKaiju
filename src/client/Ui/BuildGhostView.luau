--!strict
-- [Roblox · 클라이언트] 건설 고스트(View). 설치할 위치에 반투명 회색 박스 하나를 이 클라이언트에서만 보여 준다(서버에는 없다 — 설치 확정은 서버). 계약: docs/stages/stage-10b.md §3.9, 결정 D-277.
-- 3D 디자인을 만들지 않는다: 크기는 Config.Build.Structures[종류].Footprint 의 박스 그대로, 색은 BuildUiState.ghostCompute 결과(설치 가능·불가·철거 표시)다.
-- 판단은 하지 않는다: 어디에·무슨 색으로 보일지는 BuildController 가 정해서 Show 로 넘긴다. 박스는 충돌·조준·접촉이 없다(CanCollide·CanQuery·CanTouch = false, Anchored) — 플레이어·조준 Raycast·다른 건설 판정에 끼지 않는다.
-- 박스 Instance 는 처음 Show 할 때 한 번 만들고 계속 재사용한다(Hide = 부모를 비움). 바뀐 값만 대입한다.
-- 공개: new({ Parent }) · Show(size, cframe, color, transparency) · Hide() · IsVisible() · GetPart() · Destroy()

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))

export type Options = {
	Parent: Instance, -- 박스를 넣을 곳(보통 Workspace)
}

export type Color = { r: number, g: number, b: number }

type ViewFields = {
	_janitor: Janitor.Janitor,
	_part: Part,
	_parent: Instance,
	_visible: boolean,
	_destroyed: boolean,
}

local BuildGhostView = {}
BuildGhostView.__index = BuildGhostView

export type View = typeof(setmetatable({} :: ViewFields, BuildGhostView))

local PART_NAME = "BuildGhost"

-- 박스를 만든다(아직 부모 없음 = 안 보임). 대기하지 않는다.
function BuildGhostView.new(options: Options): View
	local part = Instance.new("Part")
	part.Name = PART_NAME
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
	part.Material = Enum.Material.SmoothPlastic
	part.Size = Vector3.new(1, 1, 1)

	local janitor = Janitor.new()
	janitor:Add(part)
	return setmetatable({
		_janitor = janitor,
		_part = part,
		_parent = options.Parent,
		_visible = false,
		_destroyed = false,
	}, BuildGhostView)
end

-- 박스를 size(Vector3)·cframe 에 색 color(0~255 { r, g, b })·투명도 transparency 로 보인다. 여러 번 불러도 안전하다(바뀐 값만 대입).
function BuildGhostView.Show(self: View, size: Vector3, cframe: CFrame, color: Color, transparency: number)
	if self._destroyed then
		return
	end
	local part = self._part
	if part.Size ~= size then
		part.Size = size
	end
	if part.CFrame ~= cframe then
		part.CFrame = cframe
	end
	local rgb = Color3.fromRGB(color.r, color.g, color.b)
	if part.Color ~= rgb then
		part.Color = rgb
	end
	if part.Transparency ~= transparency then
		part.Transparency = transparency
	end
	if not self._visible then
		self._visible = true
		part.Parent = self._parent
	end
end

function BuildGhostView.Hide(self: View)
	if self._destroyed or not self._visible then
		return
	end
	self._visible = false
	self._part.Parent = nil
end

function BuildGhostView.IsVisible(self: View): boolean
	return self._visible and not self._destroyed
end

-- 시험·조준 제외용(Raycast 필터에 이 박스를 넣는다)
function BuildGhostView.GetPart(self: View): Part
	return self._part
end

function BuildGhostView.Destroy(self: View)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._visible = false
	self._janitor:Cleanup()
end

return BuildGhostView
