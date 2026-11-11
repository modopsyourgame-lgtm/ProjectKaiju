--!strict
-- [Roblox · 서버 도우미] PieceFactory: 건물 조각 파트 생성(플레이스홀더 박스 또는 실제 모델 복제)·프록시 숨김/복원·실제 모델 manifest 읽기. 계약: docs/stages/stage-9a.md §3.10, 결정 D-218·D-220.
-- 서비스가 아니라 DestructionService 와 SiteBuilder 가 쓰는 도우미 모듈이다(서비스 폴더 밖 — MapService 의 server/Map/* 선례).
--
-- 규칙
--   · loadManifest(모델 이름): ServerStorage/Models/<Data.ModelsFolder>/<모델>/<Data.ManifestInstanceName>(StringValue) → HttpService:JSONDecode → BuildingManifest.validate.
--     어느 단계든 실패하면 Log.warn 후 nil(호출자가 플레이스홀더로 폴백한다). 읽기·검증은 사이트를 만들 때 크기별로 한 번만 한다(SiteBuilder 가 캐시).
--   · makePiece(사이트, manifest, 조각 번호, 부모 폴더, 위쪽 조각?):
--       Source Generated = Placeholder.buildPart(Data.PieceAsset, 에셋 명세, Labels = false), 색 = 프록시 Color(프록시가 없으면 에셋 기본색).
--         크기와 위치는 조각 하나 또는 맞닿은 위아래 두 조각의 합집합이다.
--       Source Model = 템플릿 폴더 안 <조각 이름> 파트 Clone. CFrame = 월드 자세 × (템플릿 폴더 피벗:ToObjectSpace(템플릿 파트.CFrame)). 템플릿에 그 파트가 없으면 그 조각만 플레이스홀더로 만든다.
--       공통: Name = 조각 이름, Anchored = true, CanCollide = Fracture.PieceCanCollide, CanQuery = true, CanTouch = false, CastShadow = Fracture.PieceCastShadow, Tag.BuildingPiece,
--         Attribute Attr.BuildingId(일반) 또는 Attr.StructureId(기지) = 사이트 Id. .Parent 는 모든 것을 정한 뒤 마지막에.
--   · hideProxy/showProxy: 프록시의 Transparency·CanCollide·CanQuery·CanTouch·CastShadow 를 보관하고(site.ProxyState) 숨기거나 되돌린다. 프록시가 nil 이면 아무 일도 안 한다.
--   · 모든 수치는 Config.Destruction 에서 읽는다(코드에 게임플레이 숫자 없음).

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Assets = require(Shared:WaitForChild("Assets"))
local BuildingModels = require(Shared:WaitForChild("Data"):WaitForChild("BuildingModels"))
local BuildingManifest = require(Shared:WaitForChild("Logic"):WaitForChild("BuildingManifest"))
local Util = Shared:WaitForChild("Util")
local Log = require(Util:WaitForChild("Log"))
local Placeholder = require(Util:WaitForChild("Placeholder"))

local PieceFactory = {}

local LOG_TAG = "Destruction"
local SOURCE_MODEL: string = BuildingModels.Sources.Model
local MODELS_ROOT_NAME = "Models" -- Rojo 가 models/ 를 ServerStorage.Models 로 놓는다(ModelFactory 와 같은 이름)
local DEFAULT_RGB = { 128, 128, 128 } -- 에셋에 색이 없을 때의 회색(Placeholder 의 기본색과 같은 값, 게임플레이 수치 아님)
local COLOR_MAX = 255 -- Color3 → 0~255 정수 변환 상수(엔진 규약)

-- 사이트 하나가 PieceFactory 에 요구하는 필드(SiteBuilder.Site 의 부분 집합)
export type SiteLike = {
	Id: string,
	IsBase: boolean,
	Proxy: BasePart?,
	Pose: BuildingManifest.Pose,
	Source: string,
	Template: Instance?,
	ProxyState: { [string]: any }?,
}

-- 템플릿 인스턴스 → { [조각 이름] = 템플릿 파트 }(템플릿이 바뀌면(다른 인스턴스) 새로 만든다)
local templateParts: { [Instance]: { [string]: BasePart } } = setmetatable({}, { __mode = "k" }) :: any

----------------------------------------------------------------------
-- 실제 모델 읽기
----------------------------------------------------------------------

-- ServerStorage/Models/<ModelsFolder>/<모델 이름>. 없으면 nil. 대기하지 않는다.
function PieceFactory.findModel(modelName: string): Instance?
	local models = ServerStorage:FindFirstChild(MODELS_ROOT_NAME)
	local folder = if models ~= nil then models:FindFirstChild(BuildingModels.ModelsFolder) else nil
	if folder == nil then
		return nil
	end
	return folder:FindFirstChild(modelName)
end

function PieceFactory.loadManifest(modelName: string): BuildingManifest.Manifest?
	local model = PieceFactory.findModel(modelName)
	if model == nil then
		Log.warn(
			LOG_TAG,
			"건물 모델 '%s' 가 ServerStorage/%s/%s 에 없다: 플레이스홀더로 대신한다",
			tostring(modelName),
			MODELS_ROOT_NAME,
			BuildingModels.ModelsFolder
		)
		return nil
	end
	local value = model:FindFirstChild(BuildingModels.ManifestInstanceName)
	if value == nil or not value:IsA("StringValue") then
		Log.warn(
			LOG_TAG,
			"건물 모델 '%s' 에 %s(StringValue)가 없다: 플레이스홀더로 대신한다",
			modelName,
			BuildingModels.ManifestInstanceName
		)
		return nil
	end
	local text: any = (value :: any).Value
	local decodedOk, decoded = pcall(function(): any
		return HttpService:JSONDecode(text)
	end)
	if not decodedOk then
		Log.warn(
			LOG_TAG,
			"건물 모델 '%s' 의 manifest 를 JSON 으로 읽지 못했다: %s",
			modelName,
			tostring(decoded)
		)
		return nil
	end
	local valid, errors = BuildingManifest.validate(Config.Destruction.Manifest, decoded)
	if not valid then
		Log.warn(
			LOG_TAG,
			"건물 모델 '%s' 의 manifest 가 올바르지 않다: %s",
			modelName,
			table.concat(errors, " / ")
		)
		return nil
	end
	return decoded :: BuildingManifest.Manifest
end

-- 템플릿 안의 조각 파트 이름 표(한 번만 만든다)
local function partsOf(template: Instance): { [string]: BasePart }
	local cached = templateParts[template]
	if cached ~= nil then
		return cached
	end
	local byName: { [string]: BasePart } = {}
	for _, descendant in template:GetDescendants() do
		if descendant:IsA("BasePart") and byName[descendant.Name] == nil then
			byName[descendant.Name] = descendant
		end
	end
	templateParts[template] = byName
	return byName
end

----------------------------------------------------------------------
-- 색
----------------------------------------------------------------------

-- 조각 색(0~255 정수 세 개): 프록시 Color, 프록시가 없으면 에셋 명세의 색, 그것도 없으면 회색
function PieceFactory.colorRgb(site: SiteLike): { number }
	local proxy = site.Proxy
	local proxyColor: any = if proxy ~= nil then proxy.Color else nil
	if proxyColor ~= nil then
		return {
			math.floor(proxyColor.R * COLOR_MAX + 0.5),
			math.floor(proxyColor.G * COLOR_MAX + 0.5),
			math.floor(proxyColor.B * COLOR_MAX + 0.5),
		}
	end
	local spec: any = Assets.get(BuildingModels.PieceAsset)
	local color: any = spec.Color
	if type(color) == "table" then
		return { color[1], color[2], color[3] }
	end
	return { DEFAULT_RGB[1], DEFAULT_RGB[2], DEFAULT_RGB[3] }
end

----------------------------------------------------------------------
-- 조각 파트
----------------------------------------------------------------------

local function poseFrame(pose: BuildingManifest.Pose): CFrame
	return CFrame.new(pose.X, pose.Y, pose.Z) * CFrame.Angles(0, math.rad(pose.Yaw), 0)
end

-- 인접 층의 같은 위치를 잇는 박스. 하나만 서 있으면 원래 조각의 크기와 위치를 쓴다.
function PieceFactory.setBoxGeometry(
	site: SiteLike,
	part: BasePart,
	piece: BuildingManifest.Piece,
	above: BuildingManifest.Piece?
)
	local size = piece.Size
	local center = piece.Center
	local extraHeight = if above ~= nil then above.Size.y else 0
	part.Name = piece.Name
	part.Size = Vector3.new(size.x, size.y + extraHeight, size.z)
	part.CFrame = poseFrame(site.Pose) * CFrame.new(center.x, center.y + extraHeight / 2, center.z)
end

local function makePlaceholder(site: SiteLike, piece: BuildingManifest.Piece, above: BuildingManifest.Piece?): BasePart
	local spec: any = Assets.get(BuildingModels.PieceAsset)
	local part: BasePart = Placeholder.buildPart(BuildingModels.PieceAsset, spec, { Labels = false })
	local proxyColor: any = if site.Proxy ~= nil then site.Proxy.Color else nil
	if proxyColor ~= nil then
		part.Color = proxyColor
	end
	PieceFactory.setBoxGeometry(site, part, piece, above)
	return part
end

local function makeFromTemplate(site: SiteLike, piece: BuildingManifest.Piece): BasePart?
	local template = site.Template
	if template == nil then
		return nil
	end
	local source = partsOf(template)[piece.Name]
	if source == nil then
		return nil
	end
	local part = source:Clone() :: BasePart
	local pivot = CFrame.new()
	if template:IsA("Model") then
		pivot = (template :: Model):GetPivot()
	end
	part.CFrame = poseFrame(site.Pose) * pivot:ToObjectSpace(source.CFrame)
	return part
end

-- 조각 하나를 만들어 parentFolder 아래에 둔다. 만들지 못하면 nil.
function PieceFactory.makePiece(
	site: SiteLike,
	manifest: BuildingManifest.Manifest,
	pieceIndex: number,
	parentFolder: Instance,
	above: BuildingManifest.Piece?
): BasePart?
	local piece = manifest.Pieces[pieceIndex]
	if piece == nil then
		return nil
	end
	local part: BasePart? = nil
	if site.Source == SOURCE_MODEL then
		part = makeFromTemplate(site, piece)
	end
	if part == nil then
		part = makePlaceholder(site, piece, above)
	end
	local built = part :: BasePart
	local fracture = Config.Destruction.Fracture
	built.Name = piece.Name
	built.Anchored = true
	built.CanCollide = fracture.PieceCanCollide
	built.CanQuery = true
	built.CanTouch = false
	built.CastShadow = fracture.PieceCastShadow
	built:SetAttribute(if site.IsBase then Names.Attr.StructureId else Names.Attr.BuildingId, site.Id)
	CollectionService:AddTag(built, Names.Tag.BuildingPiece)
	built.Parent = parentFolder -- 마지막
	return built
end

----------------------------------------------------------------------
-- 프록시(3b 단일 파트) 숨김·복원
----------------------------------------------------------------------

-- 이미 숨겼으면(보관된 원래 값이 있으면) 다시 보관하지 않는다.
function PieceFactory.hideProxy(site: SiteLike)
	local proxy = site.Proxy
	if proxy == nil or site.ProxyState ~= nil then
		return
	end
	site.ProxyState = {
		Transparency = proxy.Transparency,
		CanCollide = proxy.CanCollide,
		CanQuery = proxy.CanQuery,
		CanTouch = proxy.CanTouch,
		CastShadow = proxy.CastShadow,
	}
	proxy.Transparency = Config.Destruction.Fracture.ProxyHiddenTransparency
	proxy.CanCollide = false
	proxy.CanQuery = false
	proxy.CanTouch = false
	proxy.CastShadow = false
end

function PieceFactory.showProxy(site: SiteLike)
	local proxy = site.Proxy
	local saved = site.ProxyState
	site.ProxyState = nil
	if proxy == nil or saved == nil then
		return
	end
	proxy.Transparency = saved.Transparency
	proxy.CanCollide = saved.CanCollide
	proxy.CanQuery = saved.CanQuery
	proxy.CanTouch = saved.CanTouch
	proxy.CastShadow = saved.CastShadow
end

return PieceFactory
