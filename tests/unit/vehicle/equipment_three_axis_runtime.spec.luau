--!nonstrict
return function(t)
	local World = require("../../support/ServiceWorld")
	t.test("세 축 바닥 정렬과 LOD 공유 변환", function()
		local w = World.new({ services = {}, monster = true })
		local v = w.load("Shared/Util/EquipmentVisual")
		local m, parent, body, low = w.runSource([[
   local m=Instance.new('Model'); for i=1,3 do local p=Instance.new('Part');p.Name='p'..i;p.Size=Vector3.new(i,2,4+i);p.CFrame=CFrame.new(i-2,i-2,0);p.Parent=m end
   local parent=Instance.new('Model');local body=Instance.new('Part');body.CFrame=CFrame.new(30,10,20);body.Parent=parent
   local function low(s)
    local y=math.huge
    for _,p in s:GetDescendants() do if p:IsA('BasePart') then
     for _,x in {-1,1} do for _,b in {-1,1} do for _,z in {-1,1} do local q=body.CFrame:PointToObjectSpace(p.CFrame*(p.Size*Vector3.new(x,b,z)/2));y=math.min(y,q.Y) end end end
    end end; return y
   end
   return m,parent,body,low
  ]])
		local coarse = v.coarse(m, 1)
		for _, a in { { 0, 0, 0 }, { 355, 180, 5 }, { 43, 5, 91 }, { 90, 270, 180 } } do
			local full = v.attach(m, parent, body, 20, a[1], a[2], a[3], -3)
			local lod = v.attach(coarse, parent, body, 20, a[1], a[2], a[3], -3)
			t.expect(low(full)).toBeNear(-3, 1e-5)
			t.expect(lod:GetAttribute("EquipmentVisualLift")).toBeNear(full:GetAttribute("EquipmentVisualLift"), 1e-5)
			local p = lod:GetChildren()[1]
			t.expect((full:FindFirstChild(p.Name).CFrame.Position - p.CFrame.Position).Magnitude).toBeNear(0, 1e-5)
			full:Destroy()
			lod:Destroy()
		end
		t.expect(w.errors and w.errors[1]).toBeNil()
	end)
	t.test("방향을 돌린 외형을 폭·높이·길이에 맞추고 바닥 높이를 유지한다", function()
		local world = World.new({ services = {}, monster = true })
		local visual = world.load("Shared/Util/EquipmentVisual")
		local template, parent, body, size = world.runSource([[
			local model=Instance.new('Model')
			local part=Instance.new('Part'); part.Size=Vector3.new(3,4,10); part.Parent=model
			local parent=Instance.new('Model')
			local body=Instance.new('Part'); body.Parent=parent
			return model, parent, body, Vector3.new(30,8,6)
		]])
		local skin = visual.attach(template, parent, body, size.Z, 90, 0, 0, -4, size)
		local part = skin:FindFirstChildWhichIsA("BasePart")
		t.expect(part.Size.X).toBeNear(6)
		t.expect(part.Size.Y).toBeNear(8)
		t.expect(part.Size.Z).toBeNear(30)
		t.expect(part.Position.Y - part.Size.Y / 2).toBeNear(-4)
	end)
	if not require("@lune/fs").isFile("src/client/DevTools/Ui/RotationInput.luau") then
		return
	end
	t.test("F8 키와 Shift 조합", function()
		local input = t.load("client/DevTools/Ui/RotationInput")
		local cfg = t.load("shared/Config/Debug").DevTools.Calibration
		for _, r in
			{
				{ "R", false, "Yaw", 90 },
				{ "T", false, "Roll", 90 },
				{ "Y", false, "Pitch", 90 },
				{ "Q", false, "Yaw", -5 },
				{ "E", false, "Yaw", 5 },
				{ "Q", true, "Yaw", -1 },
				{ "E", true, "Yaw", 1 },
				{ "T", true, "Roll", 5 },
				{ "Y", true, "Pitch", 5 },
			}
		do
			local axis, delta = input.rotation(r[1], r[2], cfg)
			t.expect(axis).toBe(r[3])
			t.expect(delta).toBe(r[4])
		end
	end)
end
