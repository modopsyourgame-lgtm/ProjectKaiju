--!nonstrict
-- [DevTools · 클라이언트] 괴수 "관절 보정"(D-384). 기존 장비 보정과 같은 방식: 관절을 구로 보여 주고 고른 뒤 옮기며, [JOINT] 로그로 내보낸다.
--   1) "괴수 관절 보정" 으로 켠다(내 캐릭터가 괴수면 그것, 아니면 카메라에서 가장 가까운 괴수).
--   2) 구를 클릭해 조각을 고른다(노란색). 6방향 버튼으로 관절 위치를 조각 크기의 일정 비율씩 옮긴다(화면에서 바로 보인다).
--   3) "절단 경계" 버튼은 고른 조각의 템플릿 구역 경계를 옮긴 값을 기록한다(Blender 절단을 다시 돌려야 모양에 반영된다).
--   4) "관절 보정 저장" 이 Output 에 [JOINT] <괴수 ID> {...} 한 줄을 남긴다. 반영은 "관절 반영해" 요청으로 tools/equipment/collectJoints --apply 가 한다.
-- 서버가 만든 Motor6D(KaijuSegment)의 C0/C1 을 이 클라이언트에서만 바꾼다(미리보기). 순수 계산은 Logic/KaijuJoints.
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local KaijuJoints = require(Shared:WaitForChild("Logic"):WaitForChild("KaijuJoints"))
local Design = require(Shared:WaitForChild("Data"):WaitForChild("KaijuDesign"))

local Editor = {}

local DIRECTIONS = {
	Left = Vector3.new(-1, 0, 0),
	Right = Vector3.new(1, 0, 0),
	Up = Vector3.new(0, 1, 0),
	Down = Vector3.new(0, -1, 0),
	Forward = Vector3.new(0, 0, -1),
	Back = Vector3.new(0, 0, 1),
}

function Editor.new(player)
	local settings = Config.Debug.DevTools.KaijuJoint
	local templates = Config.KaijuTemplates
	local mouse = player:GetMouse()
	local model, monsterId
	local balls = {} -- 조각 이름 → { Ball, Joint }
	local selected
	local edited = {} -- 조각 이름 → 비율
	local cuts = {} -- 구역 이름 → 절단 변경
	local click, follow
	local api = {}

	-- 관절을 움직이지 않은 자세(Transform = 0)의 조각 CFrame
	local function restCFrame(joint)
		return joint.Part0.CFrame * joint.C0 * joint.C1:Inverse()
	end

	local function fractionOf(joint)
		local rest = restCFrame(joint)
		local pivot = joint.Part0.CFrame * joint.C0
		local size = joint.Part1.Size
		local inPiece = rest:PointToObjectSpace(pivot.Position)
		return KaijuJoints.fractionOf({ size.X, size.Y, size.Z }, { inPiece.X, inPiece.Y, inPiece.Z })
	end

	local function colorOf(name)
		local rgb = if name == selected then settings.SelectedColor else settings.Color
		return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
	end

	local function stop()
		if click then
			click:Disconnect()
			click = nil
		end
		if follow then
			follow:Disconnect()
			follow = nil
		end
		for _, entry in balls do
			entry.Ball:Destroy()
		end
		table.clear(balls)
		model, monsterId, selected = nil, nil, nil
	end

	local function findModel()
		local own = player.Character
		if own and Design[own:GetAttribute(Names.Attr.MonsterId)] then
			return own
		end
		local camera = workspace.CurrentCamera
		local best, distance = nil, math.huge
		for _, candidate in CollectionService:GetTagged(Names.Tag.Monster) do
			local root = candidate:IsA("Model") and candidate.PrimaryPart
			if root and Design[candidate:GetAttribute(Names.Attr.MonsterId)] then
				local d = if camera then (camera.CFrame.Position - root.Position).Magnitude else 0
				if d < distance then
					best, distance = candidate, d
				end
			end
		end
		return best
	end

	local function status()
		local piece = selected or "(없음)"
		return string.format(
			"관절 보정 %s · 고른 조각 %s · 이동 %d · 절단 %d",
			monsterId or "-",
			piece,
			(function()
				local n = 0
				for _ in edited do
					n += 1
				end
				return n
			end)(),
			(function()
				local n = 0
				for _ in cuts do
					n += 1
				end
				return n
			end)()
		)
	end

	function api.toggle()
		if model then
			stop()
			return "관절 보정을 닫았습니다"
		end
		model = findModel()
		if not model then
			return "관절 보정: 괴수를 찾지 못했습니다(괴수로 플레이하거나 괴수 근처로 이동하세요)"
		end
		monsterId = model:GetAttribute(Names.Attr.MonsterId)
		table.clear(edited)
		table.clear(cuts)
		for _, joint in model:GetDescendants() do
			if joint:IsA("Motor6D") and joint.Name == "KaijuSegment" and joint.Part1 then
				local ball = Instance.new("Part")
				ball.Name = "KaijuJointBall"
				ball.Shape = Enum.PartType.Ball
				ball.Size = Vector3.one * settings.BallSize
				ball.Material = Enum.Material.Neon
				ball.Anchored = true
				ball.CanCollide = false
				ball.CanTouch = false
				ball.CanQuery = true
				ball:SetAttribute("Piece", joint.Part1.Name)
				ball.Parent = workspace
				balls[joint.Part1.Name] = { Ball = ball, Joint = joint }
			end
		end
		follow = RunService.RenderStepped:Connect(function()
			if not model or not model.Parent then
				stop()
				return
			end
			for name, entry in balls do
				local joint = entry.Joint
				if joint.Parent and joint.Part0 then
					entry.Ball.CFrame = CFrame.new((joint.Part0.CFrame * joint.C0).Position)
					entry.Ball.Color = colorOf(name)
				end
			end
		end)
		click = mouse.Button1Down:Connect(function()
			local target = mouse.Target
			local piece = target and target:GetAttribute("Piece")
			if piece and balls[piece] then
				selected = piece
				print("괴수 관절 선택", piece)
			end
		end)
		return status() .. " · 구를 클릭해 조각을 고르세요"
	end

	function api.move(direction)
		local entry = selected and balls[selected]
		local axis = DIRECTIONS[direction]
		if not entry or not axis then
			return "먼저 관절 구를 클릭하세요"
		end
		local joint = entry.Joint
		local rest = restCFrame(joint)
		local size = joint.Part1.Size
		local fraction = fractionOf(joint)
		local nextFraction = {
			math.clamp(fraction[1] + axis.X * settings.Step, -0.5, 0.5),
			math.clamp(fraction[2] + axis.Y * settings.Step, -0.5, 0.5),
			math.clamp(fraction[3] + axis.Z * settings.Step, -0.5, 0.5),
		}
		local offset = KaijuJoints.localOffset({ size.X, size.Y, size.Z }, nextFraction)
		local world = rest:PointToWorldSpace(Vector3.new(offset[1], offset[2], offset[3]))
		local pivot = CFrame.new(world) * (joint.Part0.CFrame * joint.C0).Rotation
		joint.C0 = joint.Part0.CFrame:ToObjectSpace(pivot)
		joint.C1 = rest:ToObjectSpace(pivot)
		edited[selected] = nextFraction
		return status()
	end

	function api.cut(delta)
		if not selected then
			return "먼저 관절 구를 클릭하세요"
		end
		local design = Design[monsterId]
		local template = templates.Templates[design and design.Template or "Other"]
		local zones = if template then template.Zones else {}
		local zone = KaijuJoints.zoneForPiece(zones, selected)
		local current = zone and cuts[zone.Name]
		local cut = KaijuJoints.cutFor(zones, selected, delta * settings.CutStep, current)
		if not cut then
			return "이 조각은 경계를 옮길 수 없습니다(몸통·구역 없음·범위 끝)"
		end
		cuts[cut.Zone] = cut
		local range = cut.T or cut.H or cut.S
		return string.format("%s 구역 경계 %.3f ~ %.3f · %s", cut.Zone, range[1], range[2], status())
	end

	function api.save()
		if not model then
			return "먼저 괴수 관절 보정을 여세요"
		end
		local joints = table.clone(edited)
		if next(joints) == nil and next(cuts) == nil then
			return "옮긴 관절이나 절단 경계가 없습니다"
		end
		print("[JOINT] " .. monsterId .. " " .. HttpService:JSONEncode(KaijuJoints.buildPayload(joints, cuts)))
		local id = monsterId
		stop()
		return id .. " 관절 보정값을 Output에 저장했습니다"
	end

	return api
end

return Editor
