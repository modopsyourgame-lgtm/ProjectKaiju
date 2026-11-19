--!nonstrict
-- [Roblox · 클라이언트] 괴수 스킬 이펙트(D-385). 서버가 복제한 속성(KaijuAbilitySeq·KaijuSubmerged)이 바뀌면 그 스킬의 이펙트를 그 괴수 위치에 낸다.
-- 계획(언제·어디·어떤 색·크기)은 순수 Logic/KaijuSkillFx 가 Config.KaijuSkillFx + Config.KaijuAbilities 로 만든다. 게임 효과·판정은 건드리지 않는다(표시만).
-- 파트는 전부 로컬(Anchored·CanCollide/CanQuery/CanTouch false)이고 Workspace/KaijuSkillFx 폴더에 둔다. 동시 묶음(MaxActive × 품질 배율)·파트 수(MaxParts)·거리(FxDistance)를 넘으면 새 이펙트를 건너뛴다.
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Names = require(Shared.Names)
local Design = require(Shared.Data.KaijuDesign)
local KaijuSkillFx = require(Shared.Logic.KaijuSkillFx)
local Janitor = require(Shared.Util.Janitor)

local Controller = { Name = "KaijuSkillFxController", Priority = 100 }
local janitor = Janitor.new()
local FOLDER = "KaijuSkillFx"

local function colorOf(rgb)
	return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

function Controller.Start(ctx)
	local config = ctx.Config
	local fx = config.KaijuSkillFx
	local abilities = config.KaijuAbilities
	janitor:Cleanup()
	if not fx.Enabled then
		return
	end
	local old = workspace:FindFirstChild(FOLDER)
	if old then
		old:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = FOLDER
	folder.Parent = workspace
	janitor:Add(folder)

	local controllers = ctx.Controllers
	local function effectScale(base)
		local quality = if controllers then controllers.QualityController else nil
		if quality and (quality.isReady == nil or quality.isReady()) then
			return quality.getEffectCap(base)
		end
		return base
	end

	local groups = {} -- 살아 있는 이펙트 묶음
	local partCount = 0
	local tracked = {}

	local function newPart(name, parent)
		local part = Instance.new("Part")
		part.Name = name
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Parent = parent or folder
		partCount += 1
		return part
	end

	local function destroyPart(part)
		if part.Parent then
			part:Destroy()
			partCount -= 1
		end
	end

	-- 괴수 몸의 기준점: 몸 중심·바닥·머리(앞) 쪽
	local function anchorOf(model, at)
		local cframe, size = model:GetBoundingBox()
		if at == "Ground" then
			return Vector3.new(cframe.Position.X, cframe.Position.Y - size.Y / 2 + 0.2, cframe.Position.Z)
		elseif at == "Head" then
			local root = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
			local look = if root then root.CFrame.LookVector else Vector3.new(0, 0, -1)
			return cframe.Position + look * (size.Z / 2) + Vector3.new(0, size.Y * 0.15, 0)
		end
		return cframe.Position
	end

	local function emitterFor(preset, color, rate, scale)
		local spec = fx.Presets[preset or "Dust"]
		local part = newPart("Emitter")
		part.Transparency = 1
		part.Size = Vector3.one
		local attachment = Instance.new("Attachment")
		attachment.Parent = part
		local emitter = Instance.new("ParticleEmitter")
		emitter.Color = ColorSequence.new(colorOf(color))
		emitter.Size = NumberSequence.new(spec.Size * scale, spec.Size * scale * 1.8)
		emitter.Lifetime = NumberRange.new(spec.Lifetime * 0.7, spec.Lifetime)
		emitter.Speed = NumberRange.new(spec.Speed * 0.5, spec.Speed)
		emitter.SpreadAngle = Vector2.new(spec.Spread, spec.Spread)
		emitter.LightEmission = spec.Light
		emitter.Transparency = NumberSequence.new(spec.Transparency, 1)
		emitter.Rate = rate
		emitter.Enabled = rate > 0
		emitter.Parent = attachment
		return part, emitter, spec
	end

	local function particleFraction()
		local scaled = effectScale(100)
		return if scaled < 100 * fx.ParticleMinScale then fx.ParticleLowFraction else 1
	end

	-- 효과 하나를 시작한다(visual = 갱신·정리에 쓰는 표)
	local function start(group, effect)
		if partCount >= fx.MaxParts then
			return nil
		end
		local model = group.Model
		local _, size = model:GetBoundingBox()
		local scale = math.max(0.5, size.Magnitude / 40)
		local kind = effect.Kind
		local visual = { Effect = effect, Age = 0 }
		if kind == "Ring" then
			local part = newPart("Ring")
			part.Shape = Enum.PartType.Cylinder
			part.Material = Enum.Material.Neon
			part.Color = colorOf(effect.Color)
			visual.Part = part
			visual.Center = anchorOf(model, effect.At)
		elseif kind == "Pulse" then
			local part = newPart("Pulse")
			part.Shape = Enum.PartType.Ball
			part.Material = Enum.Material.Neon
			part.Color = colorOf(effect.Color)
			visual.Part = part
			visual.Center = anchorOf(model, effect.At)
		elseif kind == "Burst" or kind == "Stream" then
			local fraction = particleFraction()
			local part, emitter, spec =
				emitterFor(effect.Preset, effect.Color, if kind == "Stream" then effect.Rate * fraction else 0, scale)
			part.Position = anchorOf(model, effect.At)
			visual.Part, visual.Emitter, visual.Spec = part, emitter, spec
			if kind == "Burst" then
				emitter:Emit(math.max(1, math.floor(effect.Count * fraction)))
			end
		elseif kind == "Shards" then
			local root = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
			local forward = if root then root.CFrame.LookVector else Vector3.new(0, 0, -1)
			local origin = anchorOf(model, effect.At)
			local up = Vector3.yAxis
			local right = forward:Cross(up)
			if right.Magnitude < 1e-3 then
				right = Vector3.xAxis
			end
			right = right.Unit
			local count = math.max(1, math.floor(effect.Count))
			visual.Shards = {}
			for index = 1, count do
				if partCount >= fx.MaxParts then
					break
				end
				-- 원뿔 안에 고르게 흩뿌린다(황금각)
				local angle = index * 2.39996
				local radius = math.sqrt((index - 0.5) / count) * math.rad(effect.Cone / 2)
				local direction = (
					forward * math.cos(radius) + (right * math.cos(angle) + up * math.sin(angle)) * math.sin(radius)
				).Unit
				local part = newPart("Shard")
				part.Material = Enum.Material.Neon
				part.Color = colorOf(effect.Color)
				part.Size = Vector3.new(fx.Shard.Width, fx.Shard.Width, fx.Shard.Length)
				part.CFrame = CFrame.lookAt(origin, origin + direction)
				table.insert(visual.Shards, { Part = part, Origin = origin, Direction = direction })
			end
		end
		return visual
	end

	local function finish(visual)
		if visual.Part then
			if visual.Emitter then
				visual.Emitter.Enabled = false
				local lifetime = visual.Spec.Lifetime
				task.delay(lifetime, function()
					destroyPart(visual.Part)
				end)
			else
				destroyPart(visual.Part)
			end
		end
		if visual.Shards then
			for _, shard in visual.Shards do
				destroyPart(shard.Part)
			end
		end
	end

	local function update(group, visual, dt)
		local effect = visual.Effect
		visual.Age += dt
		local u = math.clamp(visual.Age / math.max(effect.Seconds, 1e-3), 0, 1)
		local kind = effect.Kind
		if kind == "Ring" then
			local diameter = math.max(0.5, 2 * effect.EndRadius * u)
			visual.Part.Size = Vector3.new(fx.Ring.Thickness, diameter, diameter)
			visual.Part.CFrame = CFrame.new(visual.Center) * CFrame.Angles(0, 0, math.pi / 2)
			visual.Part.Transparency = fx.Ring.StartTransparency + (1 - fx.Ring.StartTransparency) * u
		elseif kind == "Pulse" then
			local diameter = math.max(0.5, 2 * effect.EndRadius * u)
			visual.Part.Size = Vector3.one * diameter
			visual.Part.CFrame = CFrame.new(visual.Center)
			visual.Part.Transparency = fx.Pulse.StartTransparency + (1 - fx.Pulse.StartTransparency) * u
		elseif kind == "Stream" then
			if group.Model.Parent then
				visual.Part.Position = anchorOf(group.Model, effect.At)
			end
		elseif kind == "Shards" then
			local travel = math.min(effect.Range, fx.Shard.Speed * visual.Age)
			for _, shard in visual.Shards do
				shard.Part.CFrame = CFrame.lookAt(
					shard.Origin + shard.Direction * travel,
					shard.Origin + shard.Direction * (travel + 1)
				)
				shard.Part.Transparency = u
			end
		end
		return u >= 1
	end

	local function trigger(model, skill)
		local camera = workspace.CurrentCamera
		local root = model.PrimaryPart
		if not root then
			return
		end
		local distance = if camera then (camera.CFrame.Position - root.Position).Magnitude else 0
		if not KaijuSkillFx.canSpawn(#groups, effectScale(fx.MaxActive), distance, fx.FxDistance) then
			return
		end
		local design = Design[model:GetAttribute(Names.Attr.MonsterId)]
		if not design then
			return
		end
		local reach = if design.Texture then abilities.Tier2Reach else 1
		local tint = KaijuSkillFx.tint(if design.Tint then { design.Tint } else {}, fx)
		local plan = KaijuSkillFx.plan(fx, skill, abilities[skill] or {}, reach, tint)
		if plan then
			table.insert(groups, { Model = model, Plan = plan, Age = 0, Next = 1, Live = {} })
		end
	end

	local function add(model)
		if not model:IsA("Model") or tracked[model] then
			return
		end
		local attr = Names.Attr
		local row = {
			Seq = model:GetAttribute(attr.KaijuAbilitySeq) or 0,
			Submerged = model:GetAttribute(attr.KaijuSubmerged) == true,
		}
		tracked[model] = row
		row.SeqSignal = model:GetAttributeChangedSignal(attr.KaijuAbilitySeq):Connect(function()
			local seq = model:GetAttribute(attr.KaijuAbilitySeq) or 0
			if seq ~= row.Seq then
				row.Seq = seq
				local design = Design[model:GetAttribute(attr.MonsterId)]
				if design then
					trigger(model, design.Ability)
				end
			end
		end)
		row.WaterSignal = model:GetAttributeChangedSignal(attr.KaijuSubmerged):Connect(function()
			local now = model:GetAttribute(attr.KaijuSubmerged) == true
			if now ~= row.Submerged then
				row.Submerged = now
				trigger(model, "Submerge")
			end
		end)
	end

	local function remove(model)
		local row = tracked[model]
		if row then
			row.SeqSignal:Disconnect()
			row.WaterSignal:Disconnect()
			tracked[model] = nil
		end
	end

	janitor:Add(CollectionService:GetInstanceAddedSignal(Names.Tag.Monster):Connect(add))
	janitor:Add(CollectionService:GetInstanceRemovedSignal(Names.Tag.Monster):Connect(remove))
	for _, model in CollectionService:GetTagged(Names.Tag.Monster) do
		add(model)
	end
	janitor:Add(function()
		for model in table.clone(tracked) do
			remove(model)
		end
		for _, group in groups do
			for _, visual in group.Live do
				finish(visual)
			end
		end
		table.clear(groups)
	end)
	janitor:Add(RunService.Heartbeat:Connect(function(dt)
		for index = #groups, 1, -1 do
			local group = groups[index]
			group.Age += dt
			local effects = group.Plan.Effects
			while group.Next <= #effects and effects[group.Next].Start <= group.Age do
				local visual = start(group, effects[group.Next])
				if visual then
					table.insert(group.Live, visual)
				end
				group.Next += 1
			end
			for liveIndex = #group.Live, 1, -1 do
				local visual = group.Live[liveIndex]
				if update(group, visual, dt) then
					finish(visual)
					table.remove(group.Live, liveIndex)
				end
			end
			if group.Next > #effects and #group.Live == 0 then
				table.remove(groups, index)
			end
		end
	end))
end

return Controller
