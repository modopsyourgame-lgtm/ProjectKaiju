--!nonstrict
-- 9a 스캐폴딩 정합 시험(설계자 작성, 통과 중·읽기 전용): 건물 파괴 런타임의 Config·Assets·Data·Names·Platform·Debug·순수 모듈 시그니처가 서로 맞는지 본다.
-- 구현자는 이 스펙을 깨지 않는다(값은 자기 구역만 조정, 키 추가·삭제는 요청). 계약: docs/stages/stage-9a.md §3·§4·§5·§9, 결정 D-218~D-229, 형식 docs/MANIFEST_FORMAT.md.
-- 사양 문장: "소총은 파괴하지 못한다" · "파괴된 건물은 30분 뒤 원상 복구한다" · "잔해는 일정 시간 뒤 제거한다" · "같은 manifest 형식으로 생성해서 나중에 실제 모델 조각으로 그대로 교체".
return function(t)
	local Names = t.load("shared/Names")
	local Cfg = t.load("shared/Config/Destruction")
	local BaseCfg = t.load("shared/Config/Base")
	local MapCfg = t.load("shared/Config/Map")
	local Faction = t.load("shared/Config/Faction")
	local AntiAirCfg = t.load("shared/Config/AntiAir")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local Platform = t.load("shared/Config/Platform")
	local Debug = t.load("shared/Config/Debug")
	local AssetsDestruction = t.load("shared/Assets/Destruction")
	local AssetSpec = t.load("shared/Logic/AssetSpec")
	local MapKinds = t.load("shared/Data/MapKinds")
	local BuildingModels = t.load("shared/Data/BuildingModels")
	local BuildingManifest = t.load("shared/Logic/BuildingManifest")

	local function isPositive(value)
		return type(value) == "number" and value == value and value > 0 and value < math.huge
	end

	local function hasFunctions(module, names)
		for _, name in names do
			if type(module[name]) ~= "function" then
				error("함수가 없다: " .. name, 0)
			end
		end
	end

	-- BuildingManifest.pieceCount 와 같은 공식(스텁이 아직 미구현이라 여기서 따로 계산): 층 × (둘레 2 nx + 2 nz + 코어 1)
	local function estimatedPieces(w, d, floors)
		local t0 = math.min(Cfg.Grid.WallThickness, math.min(w, d) / 3)
		local nx = math.ceil(w / Cfg.Grid.PieceWidth)
		local nz = math.ceil((d - 2 * t0) / Cfg.Grid.PieceWidth)
		return floors * (2 * nx + 2 * nz + 1)
	end

	t.describe("9a 스캐폴딩 정합: Config", function()
		t.test("복구 시간은 사양의 30분이고 점검 주기는 양수", function()
			t.expect(Cfg.RestoreSeconds).toBe(1800)
			t.expect(isPositive(Cfg.CheckInterval)).toBe(true)
			t.expect(Cfg.CheckInterval < Cfg.RestoreSeconds).toBe(true)
		end)

		t.test(
			"소총은 파괴하지 못한다: Blast.Kinds 키 = Names.DamageKind 전부, Bullet 거짓·Heavy 참",
			function()
				for _, kind in Names.DamageKind do
					t.expect({ kind, type(Cfg.Blast.Kinds[kind]) }).toEqual({ kind, "boolean" })
				end
				for kind in Cfg.Blast.Kinds do
					t.expect({ kind, Names.DamageKind[kind] ~= nil }).toEqual({ kind, true })
				end
				t.expect(Cfg.Blast.Kinds.Bullet).toBe(false)
				t.expect(Cfg.Blast.Kinds.Heavy).toBe(true)
			end
		)

		t.test(
			"8단계 방공 포탄 종류는 건물을 부수지 않고, 기지 구조물 피해 종류는 Heavy 를 허용한다",
			function()
				t.expect(Cfg.Blast.Kinds[AntiAirCfg.Weapon.Kind] == true).toBe(false)
				t.expect(BaseCfg.DamageKinds.Heavy).toBe(true)
				t.expect(BaseCfg.DamageKinds.Bullet).toBe(false)
			end
		)

		t.test(
			"중화기 무기는 폭발 피해·반경·전체 피해 반경 값을 가진다(구조물 HP 피해 계산 입력)",
			function()
				local count = 0
				for id, weapon in VehicleWeapons do
					if weapon.Kind == "Heavy" then
						count += 1
						local p = weapon.Projectile
						local ok = isPositive(p.ExplosionRadius)
							and isPositive(p.ExplosionDamage)
							and type(p.ExplosionFullRadius) == "number"
							and type(p.ExplosionEdgeRatio) == "number"
						t.expect({ id, ok }).toEqual({ id, true })
					end
				end
				t.expect(count > 0).toBe(true)
			end
		)

		t.test("Grid: 벽 구간 폭은 3a 예상 파트 수 가정과 같다", function()
			t.expect(Cfg.Grid.PieceWidth).toBe(MapCfg.Budget.PieceWidth)
			t.expect(isPositive(Cfg.Grid.WallThickness)).toBe(true)
			t.expect(Cfg.Grid.SupportSpread >= 0 and Cfg.Grid.SupportSpread == math.floor(Cfg.Grid.SupportSpread))
				.toBe(true)
			t.expect(isPositive(Cfg.Grid.StructureFloorHeight)).toBe(true)
		end)

		t.test("Manifest: 버전은 생성기 상수와 같고 상한이 양수", function()
			t.expect(Cfg.Manifest.Version).toBe(BuildingManifest.MANIFEST_VERSION)
			for _, key in { "MaxPieces", "MaxNameLength", "BoundsTolerance", "VolumeTolerance", "MaxErrors" } do
				t.expect({ key, isPositive(Cfg.Manifest[key]) }).toEqual({ key, true })
			end
		end)

		t.test(
			"가장 큰 플레이스홀더 건물·기지 구조물도 조각 수가 Manifest.MaxPieces 이하다",
			function()
				local worst = 0
				for kind, k in MapCfg.Cities.Kinds do
					local n = estimatedPieces(k.SideMax, k.SideMax, k.FloorsMax)
					worst = math.max(worst, n)
					t.expect({ kind, n <= Cfg.Manifest.MaxPieces }).toEqual({ kind, true })
				end
				local towns = MapCfg.Towns
				t.expect(
					estimatedPieces(towns.HouseSideMax, towns.HouseSideMax, towns.HouseFloorsMax)
						<= Cfg.Manifest.MaxPieces
				).toBe(true)
				for kindName, kind in MapCfg.BaseKinds do
					for _, s in kind.Structures do
						local floors = math.max(1, math.ceil(s.H / Cfg.Grid.StructureFloorHeight))
						local n = estimatedPieces(s.W, s.D, floors)
						t.expect({ kindName .. "/" .. s.Id, n <= Cfg.Manifest.MaxPieces })
							.toEqual({ kindName .. "/" .. s.Id, true })
					end
				end
				-- 가장 큰 건물 하나가 분할 합계 상한 안에 들어온다(상한이 건물 하나보다 작으면 분할 즉시 복구되는 모순)
				t.expect(worst <= Cfg.Fracture.MaxLivePieces).toBe(true)
			end
		)

		t.test("Fracture: 한 번에 만드는 한도 <= 합계 한도, 슬라이스·큐 값이 양수", function()
			local f = Cfg.Fracture
			t.expect(f.ImmediateMaxPieces <= f.MaxLivePieces).toBe(true)
			t.expect(f.MaxFracturedBuildings >= 1 and f.MaxQueuedJobs >= 1 and f.PiecesPerSlice >= 1).toBe(true)
			t.expect(isPositive(f.SliceBudgetSeconds)).toBe(true)
			t.expect(f.ProxyHiddenTransparency >= 0 and f.ProxyHiddenTransparency <= 1).toBe(true)
			t.expect(type(f.PieceCanCollide) == "boolean" and type(f.PieceCastShadow) == "boolean").toBe(true)
		end)

		t.test("Index·Melee·Contact·Blast·Base 값이 양수이고 서로 모순이 없다", function()
			t.expect(isPositive(Cfg.Index.CellSize)).toBe(true)
			t.expect(Cfg.Melee.RangePadding >= 0).toBe(true)
			t.expect(Cfg.Melee.MaxPiecesPerAttack >= 1 and Cfg.Melee.MaxSitesPerAttack >= 1).toBe(true)
			local c = Cfg.Contact
			t.expect(isPositive(c.TickInterval) and c.MaxMonsters >= 1 and c.MaxSitesPerMonster >= 1).toBe(true)
			t.expect(c.MaxMonsters >= Faction.MonsterCap).toBe(true)
			t.expect(c.MaxPiecesPerTick >= 1 and c.BoxPadding >= 0 and c.StillMoveEpsilon >= 0).toBe(true)
			t.expect(Cfg.Blast.MaxPiecesPerBlast >= 1 and Cfg.Blast.MaxSitesPerBlast >= 1).toBe(true)
			local b = Cfg.Base
			t.expect(isPositive(b.HeavyDamageMultiplier) and isPositive(b.FallbackExplosionDamage)).toBe(true)
			t.expect(b.FallbackFullRadiusRatio >= 0 and b.FallbackFullRadiusRatio <= 1).toBe(true)
			t.expect(b.FallbackEdgeRatio >= 0 and b.FallbackEdgeRatio <= 1).toBe(true)
			t.expect(b.MaxRemovePerEvent >= 1).toBe(true)
		end)

		t.test(
			"Debris: 이벤트·대기열·클라이언트 값이 양수이고 이벤트 한 번이 대기열보다 작다",
			function()
				local d = Cfg.Debris
				t.expect(isPositive(d.Seconds) and isPositive(d.FlushInterval)).toBe(true)
				t.expect(d.MaxPiecesPerEvent >= 1 and d.MaxEventsPerFlush >= 1).toBe(true)
				t.expect(d.MaxPiecesPerEvent <= d.MaxPendingPieces).toBe(true)
				t.expect(isPositive(d.RecipientRadius) and d.MaxRecipientsPerEvent >= 1).toBe(true)
				local c = d.Client
				for _, key in
					{
						"MaxLiveParts",
						"MaxPieceSize",
						"Gravity",
						"ImpulseSpeed",
						"SpeedScaleMin",
						"SpeedScaleMax",
						"UpSpeed",
						"SpreadSpeed",
						"SpinDegPerSecond",
						"FadeSeconds",
						"WaitForChildTimeout",
					}
				do
					t.expect({ key, isPositive(c[key]) }).toEqual({ key, true })
				end
				t.expect(c.SpeedScaleMin <= c.SpeedScaleMax).toBe(true)
				t.expect(c.FadeSeconds < d.Seconds).toBe(true)
				-- 이벤트 하나의 조각 상한이 모바일에서도 동시 잔해 상한 안에 든다
				t.expect(d.MaxPiecesPerEvent <= c.MaxLiveParts).toBe(true)
			end
		)

		t.test("Platform.DebrisScale: PC 1, 모바일은 0 초과 PC 이하", function()
			t.expect(Platform.Pc.DebrisScale).toBe(1)
			t.expect(Platform.Mobile.DebrisScale > 0 and Platform.Mobile.DebrisScale <= Platform.Pc.DebrisScale)
				.toBe(true)
		end)

		t.test("Debug.Destruction: 라이브 기본값", function()
			t.expect(Debug.Destruction.VerboseLog).toBe(false)
			t.expect(Debug.Destruction.Disabled).toBe(false)
			t.expect(Debug.Destruction.RestoreTimeScale).toBe(1)
		end)
	end)

	t.describe("9a 스캐폴딩 정합: Names · Assets · Data", function()
		t.test("Names: 조각 태그·폴더·리모트", function()
			t.expect(Names.Tag.BuildingPiece).toBe("BuildingPiece")
			t.expect(Names.Folder.BuildingPieces).toBe("BuildingPieces")
			t.expect(Names.Remote.DestructionDebris).toBe("Destruction.Debris")
			t.expect(
				Names.Tag.BuildingPiece ~= Names.Tag.MapBuilding and Names.Tag.BuildingPiece ~= Names.Tag.BaseStructure
			)
				.toBe(true)
		end)

		t.test("Assets: 조각 플레이스홀더는 유효한 회색 박스이고 이름표가 없다", function()
			local id = BuildingModels.PieceAsset
			local spec = AssetsDestruction[id]
			t.expect(spec ~= nil).toBe(true)
			local ok, why = AssetSpec.validate(id, spec)
			t.expect({ ok, why }).toEqual({ true, nil })
			t.expect(spec.Shape).toBe("Box")
			t.expect(spec.ShowLabel).toBe(false)
		end)

		t.test(
			"Data/BuildingModels: 키가 MapKinds 의 건물·구조물 종류와 같고 출처가 유효하다",
			function()
				local function keysOf(tbl)
					local list = {}
					for key in tbl do
						table.insert(list, key)
					end
					table.sort(list)
					return list
				end
				t.expect(keysOf(BuildingModels.Buildings)).toEqual(keysOf(MapKinds.BuildingKinds))
				t.expect(keysOf(BuildingModels.Structures)).toEqual(keysOf(MapKinds.StructureKinds))
				for _, group in { BuildingModels.Buildings, BuildingModels.Structures } do
					for kind, entry in group do
						t.expect({ kind, BuildingModels.Sources[entry.Source] ~= nil }).toEqual({ kind, true })
						if entry.Source == BuildingModels.Sources.Model then
							t.expect({ kind, type(entry.ModelName) == "string" and #entry.ModelName > 0 })
								.toEqual({ kind, true })
						end
					end
				end
				t.expect(#BuildingModels.ModelsFolder > 0 and #BuildingModels.ManifestInstanceName > 0).toBe(true)
			end
		)
	end)

	t.describe("9a 스캐폴딩 정합: 순수 모듈 시그니처", function()
		t.test(
			"BuildingManifest·Support·SpatialGrid·PieceSelect·RestorePlan·DebrisPlan 의 공개 함수가 있다",
			function()
				hasFunctions(BuildingManifest, {
					"validate",
					"index",
					"generateBox",
					"pieceCount",
					"signature",
					"specOfBuilding",
					"specOfStructure",
					"toLocal",
					"toWorld",
					"toLocalDir",
					"toLocalBox",
					"boundsDistance",
					"worldBoundsXZ",
				})
				hasFunctions(t.load("shared/Logic/Support"), {
					"newAlive",
					"unsupported",
					"remove",
					"aliveCount",
					"aliveVolume",
					"standingRatio",
				})
				hasFunctions(t.load("shared/Logic/SpatialGrid"), {
					"new",
					"insert",
					"remove",
					"queryCircle",
					"queryBox",
					"count",
					"has",
					"boundsOf",
					"clear",
				})
				hasFunctions(
					t.load("shared/Logic/PieceSelect"),
					{ "boxDistance", "byBlast", "byBox", "byFan", "forHpRatio" }
				)
				hasFunctions(t.load("shared/Logic/RestorePlan"), {
					"new",
					"markDamaged",
					"due",
					"release",
					"restoreAt",
					"remaining",
					"has",
					"count",
					"evictableCount",
					"evictableWeight",
					"ids",
					"clear",
				})
				hasFunctions(t.load("shared/Logic/DebrisPlan"), {
					"newQueue",
					"push",
					"flush",
					"recipients",
					"payload",
					"parsePayload",
					"budget",
					"launch",
					"state",
					"transparency",
				})
			end
		)
	end)
end
