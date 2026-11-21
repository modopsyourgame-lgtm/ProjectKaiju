--!nonstrict
-- 10b단계 스캐폴딩 정합 시험(설계자 작성, 통과 중·읽기 전용): 건설·경보·개조 Config·Names·Data·Assets·Strings·Ui·Net·순수 모듈 시그니처가 서로 맞는지 본다.
-- 구현자는 이 스펙을 깨지 않는다(값은 자기 구역만 조정, 키 추가·삭제는 요청). 계약: docs/stages/stage-10b.md §3·§4·§5·§6.
return function(t)
	local Names = t.load("shared/Names")
	local Build = t.load("shared/Config/Build")
	local Mod = t.load("shared/Config/Mod")
	local Net = t.load("shared/Config/Net")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Debug = t.load("shared/Config/Debug")
	local Farm = t.load("shared/Config/Farm")
	local Carrier = t.load("shared/Config/Carrier")
	local Destruction = t.load("shared/Config/Destruction")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local BuildKinds = t.load("shared/Data/BuildKinds")
	local Mods = t.load("shared/Data/Mods")
	local Vehicles = t.load("shared/Data/Vehicles")
	local WeaponData = t.load("shared/Data/Weapons")
	local VehicleWeaponData = t.load("shared/Data/VehicleWeapons")
	local Civilian = t.load("shared/Data/Unlocks/Civilian")
	local AssetsBuild = t.load("shared/Assets/Build")
	local AssetsVehicles = t.load("shared/Assets/Vehicles")
	local AssetSpec = t.load("shared/Logic/AssetSpec")
	local FarmSummon = t.load("shared/Logic/FarmSummon")
	local BuildLedger = t.load("shared/Logic/BuildLedger")
	local BuildPlacement = t.load("shared/Logic/BuildPlacement")
	local AlarmTrigger = t.load("shared/Logic/AlarmTrigger")
	local ModLedger = t.load("shared/Logic/ModLedger")
	local ModRules = t.load("shared/Logic/ModRules")
	local CamoSample = t.load("shared/Logic/CamoSample")
	local BuildUiState = t.load("shared/Logic/BuildUiState")
	local ModUiState = t.load("shared/Logic/ModUiState")
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")

	local function isPositive(value)
		return type(value) == "number" and value == value and value > 0 and value < math.huge
	end

	local function isPositiveInteger(value)
		return isPositive(value) and value == math.floor(value)
	end

	local function hasFunctions(module, names)
		for _, name in names do
			if type(module[name]) ~= "function" then
				error("함수가 없다: " .. name, 0)
			end
		end
	end

	local function sortedKeys(tbl)
		local keys = {}
		for key in tbl do
			table.insert(keys, key)
		end
		table.sort(keys)
		return keys
	end

	local function sortedCopy(list)
		local copy = table.clone(list)
		table.sort(copy)
		return copy
	end

	t.describe("10b 이름(Names)", function()
		t.test("Attr·Tag·Remote·Folder 가 있다", function()
			t.expect(Names.Attr.BuildId).toBe("BuildId")
			t.expect(Names.Attr.BuildKind).toBe("BuildKind")
			t.expect(Names.Attr.BuildHpRatio).toBe("BuildHpRatio")
			t.expect(Names.Attr.VehicleMods).toBe("VehicleMods")
			t.expect(Names.Attr.MountedWeapon).toBe("MountedWeapon")
			t.expect(Names.Attr.CamoColor).toBe("CamoColor")
			t.expect(Names.Attr.CamoMaterial).toBe("CamoMaterial")
			t.expect(Names.Tag.PlayerBuild).toBe("PlayerBuild")
			t.expect(Names.Folder.PlayerBuilds).toBe("PlayerBuilds")
			t.expect(Names.Remote.BuildGetState).toBe("Build.GetState")
			t.expect(Names.Remote.BuildPlace).toBe("Build.Place")
			t.expect(Names.Remote.BuildRemove).toBe("Build.Remove")
			t.expect(Names.Remote.BuildAlarm).toBe("Build.Alarm")
			t.expect(Names.Remote.ModGetState).toBe("Mod.GetState")
			t.expect(Names.Remote.ModInstall).toBe("Mod.Install")
		end)

		t.test("Names.BuildKind 값은 Data/BuildKinds.List 와 같다", function()
			local values = {}
			for _, value in Names.BuildKind do
				table.insert(values, value)
			end
			t.expect(sortedCopy(values)).toEqual(sortedCopy(BuildKinds.List))
			t.expect(sortedKeys(BuildKinds.Info)).toEqual(sortedCopy(BuildKinds.List))
		end)

		t.test("순수 모듈이 쓰는 문자열이 Names·Data 와 같다", function()
			t.expect(BuildPlacement.FACTION).toBe(Names.Faction.Civilian)
			t.expect(ModRules.FACTION).toBe(Names.Faction.Civilian)
			t.expect(ModRules.Source.Unlocked).toBe(FarmSummon.SourceKind.Unlocked)
			t.expect(ModRules.Source.Farmed).toBe(FarmSummon.SourceKind.Farmed)
			t.expect(ModLedger.Source.Unlocked).toBe(FarmSummon.SourceKind.Unlocked)
			t.expect(ModLedger.Source.Farmed).toBe(FarmSummon.SourceKind.Farmed)
			t.expect(sortedKeys(AlarmTrigger.Mode)).toEqual(sortedCopy(BuildKinds.AlarmModes))
			t.expect(sortedCopy(BuildUiState.Directions)).toEqual(sortedKeys(Strings.Build.Directions))
		end)

		t.test("Data/Mods 는 민간 상품 Kind Mod 전부이고 Sort·효과가 맞는다", function()
			local fromUnlocks = {}
			for id, def in Civilian do
				if def.Kind == "Mod" then
					table.insert(fromUnlocks, id)
				end
			end
			t.expect(sortedCopy(Mods.List)).toEqual(sortedCopy(fromUnlocks))
			t.expect(sortedKeys(Mods.Info)).toEqual(sortedCopy(Mods.List))
			local last = -math.huge
			for _, id in Mods.List do
				t.expect(Mods.Info[id].Sort).toBe(Civilian[id].Sort)
				t.expect(Mods.Info[id].Sort > last).toBe(true)
				last = Mods.Info[id].Sort
				t.expect(table.find(Mods.Effects, Mods.Info[id].Effect) ~= nil).toBe(true)
				t.expect(type(Strings.Items[id].Name)).toBe("string")
				t.expect(type(Strings.Items[id].Desc)).toBe("string")
				t.expect(Names.Item[id]).toBe(id)
			end
			t.expect(Mods.Info.Mod_WeaponMount.Options).toBe(true)
		end)
	end)

	t.describe("Config.Build", function()
		t.test("종류·크기·HP·개수 상한이 Data/BuildKinds 와 맞는다", function()
			t.expect(sortedKeys(Build.Structures)).toEqual(sortedCopy(BuildKinds.List))
			t.expect(sortedKeys(Build.Limits.PerPlayerKind)).toEqual(sortedCopy(BuildKinds.List))
			local last = -math.huge
			for _, kind in BuildKinds.List do
				local info = BuildKinds.Info[kind]
				t.expect(info.Sort > last).toBe(true)
				last = info.Sort
				t.expect(table.find(BuildKinds.Classes, info.Class) ~= nil).toBe(true)
				if info.Class == "Alarm" then
					t.expect(table.find(BuildKinds.AlarmModes, info.Alarm) ~= nil).toBe(true)
				else
					t.expect(info.Alarm).toBeNil()
				end
				local def = Build.Structures[kind]
				t.expect(isPositive(def.Footprint.w) and isPositive(def.Footprint.d) and isPositive(def.Footprint.h))
					.toBe(true)
				t.expect(isPositive(def.Hp) and isPositive(def.PivotHeight)).toBe(true)
				t.expect(isPositiveInteger(Build.Limits.PerPlayerKind[kind])).toBe(true)
			end
			t.expect(isPositiveInteger(Build.Limits.MaxAlarmTotal) and isPositiveInteger(Build.Limits.MaxTotal))
				.toBe(true)
			t.expect(Build.Limits.MaxAlarmTotal <= Build.Limits.MaxTotal).toBe(true)
			-- 트립와이어: 기둥 안쪽 여유가 반폭보다 작아야 선분 길이가 양수다
			local tripwire = Build.Structures.Tripwire
			t.expect(tripwire.PostInset >= 0 and tripwire.PostInset < tripwire.Footprint.w / 2).toBe(true)
		end)

		t.test("Assets/Build 모양이 Footprint 와 맞고 명세 검사를 통과한다", function()
			for id, spec in AssetsBuild do
				local ok, why = AssetSpec.validate(id, spec)
				if not ok then
					error(why, 0)
				end
			end
			for _, kind in { "Wall", "PressurePlate" } do
				local f = Build.Structures[kind].Footprint
				t.expect(AssetsBuild[BuildKinds.Info[kind].AssetId].Size).toEqual({ f.w, f.h, f.d })
			end
			local f = Build.Structures.Tripwire.Footprint
			local span = f.w - 2 * Build.Structures.Tripwire.PostInset
			local wire = AssetsBuild[BuildKinds.Info.Tripwire.AssetId]
			t.expect(wire.Size[1]).toBe(span)
			local posts = {}
			for _, part in wire.Parts do
				posts[part.Name] = part
			end
			t.expect(posts.PostA.Offset[1]).toBe(-span / 2)
			t.expect(posts.PostB.Offset[1]).toBe(span / 2)
			t.expect(posts.PostA.Size[2]).toBe(f.h)
			t.expect(AssetsBuild[Mod.WeaponMount.VisualAsset] ~= nil).toBe(true)
			for _, kind in BuildKinds.List do
				t.expect(AssetsBuild[BuildKinds.Info[kind].AssetId] ~= nil).toBe(true)
			end
		end)

		t.test(
			"피해 종류 규칙: 중화기·근접만, 소총·방공 포탄·환경은 무피해(9a 폭발 규칙과 같다)",
			function()
				t.expect(sortedKeys(Build.DamageKinds)).toEqual(sortedKeys(Names.DamageKind))
				t.expect(Build.DamageKinds.Heavy).toBe(true)
				t.expect(Build.DamageKinds.Melee).toBe(true)
				t.expect(Build.DamageKinds.Bullet).toBe(false)
				t.expect(Build.DamageKinds.Explosion).toBe(false)
				t.expect(Build.DamageKinds.Environment).toBe(false)
				t.expect(Build.DamageKinds.Heavy).toBe(Destruction.Blast.Kinds.Heavy)
				t.expect(Build.DamageKinds.Explosion).toBe(Destruction.Blast.Kinds.Explosion)
				for _, key in { "DamageMultiplier", "MaxStructuresPerAttack", "RangePadding" } do
					t.expect(type(Build.Melee[key])).toBe("number") -- StructureMelee 가 읽는 키(Config.Base.Melee 와 같은 이름)
				end
			end
		)

		t.test("설치·경보 수치는 상식 범위다", function()
			local place = Build.Place
			for _, key in
				{
					"Cooldown",
					"MaxDistance",
					"MaxHeightGap",
					"RayStartHeight",
					"RayLength",
					"YawStep",
					"BaseKeepOut",
					"SpawnKeepOut",
					"GridCellSize",
					"RootToFoot",
					"CharacterClearance",
				}
			do
				t.expect(isPositive(place[key])).toBe(true)
			end
			t.expect(place.MinNormalY > 0 and place.MinNormalY <= 1).toBe(true)
			t.expect(place.OverlapMargin >= 0).toBe(true)
			t.expect(place.RayLength > place.RayStartHeight).toBe(true)
			t.expect(360 % place.YawStep).toBe(0)
			t.expect(Build.Remove.MaxDistance >= place.MaxDistance).toBe(true)
			local alarm = Build.Alarm
			t.expect(isPositive(alarm.CheckInterval) and alarm.CheckInterval < alarm.DeviceCooldown).toBe(true)
			t.expect(isPositive(alarm.NotifyMinInterval) and isPositive(alarm.TeleportDistance)).toBe(true)
			for _, class in { "Human", "Monster" } do
				local def = alarm.Candidates[class]
				t.expect(isPositive(def.Radius) and isPositive(def.ReachAbove) and def.ReachBelow >= 0).toBe(true)
			end
			t.expect(alarm.Candidates.Monster.Radius >= alarm.Candidates.Human.Radius).toBe(true)
		end)

		t.test("경보 소리 슬롯은 두 장치에 따로 있으며 문자열 ID 를 받는다", function()
			t.expect(sortedKeys(Build.Alarm.Sounds)).toEqual({ "Laser", "PressurePlate" })
			for _, sound in Build.Alarm.Sounds do
				t.expect(type(sound.SoundId)).toBe("string")
				t.expect(isPositive(sound.Volume)).toBe(true)
			end
		end)

		t.test("클라이언트 키는 기존 키·서로와 겹치지 않는다", function()
			local used = {
				V = true,
				B = true,
				R = true,
				E = true,
				G = true,
				Q = true,
				X = true,
				Space = true,
				LeftControl = true,
			}
			for digit = 1, 9 do
				used[({ "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine" })[digit]] = true
			end
			used[Farm.Client.OpenKey] = true
			used[Carrier.Client.OpenKey] = true
			local seen = {}
			for _, key in { "OpenKey", "PlaceKey", "RotateKey", "DemolishKey" } do
				local value = Build.Client[key]
				t.expect(type(value)).toBe("string")
				t.expect(used[value]).toBeNil()
				t.expect(seen[value]).toBeNil()
				seen[value] = true
				t.expect(type(Strings.Build.KeyNames[value])).toBe("string")
			end
			t.expect(Build.Client.SnapshotPollSeconds >= 1).toBe(true) -- 서버 호출 제한 1/초보다 길게
			t.expect(isPositiveInteger(Build.Client.MaxVisible) and isPositive(Build.Client.ToastSeconds)).toBe(true)
			t.expect(Build.Client.GhostForward <= Build.Place.MaxDistance).toBe(true)
		end)
	end)

	t.describe("Config.Mod · 거치 무기", function()
		t.test("효과 배율: 체력·속도는 1 초과, 반사판 감지 배율은 0 초과 1 미만", function()
			t.expect(Mod.Effects.HealthScale > 1).toBe(true)
			t.expect(Mod.Effects.SpeedScale > 1).toBe(true)
			t.expect(Mod.Effects.DetectionScale > 0 and Mod.Effects.DetectionScale < 1).toBe(true)
			t.expect(Mod.Install.TargetFaction).toBe(Names.Faction.Civilian)
			t.expect(isPositive(Mod.Install.Range) and isPositive(Mod.Install.Cooldown)).toBe(true)
		end)

		t.test(
			"무기 거치: 민간 무기 4종 전부 ↔ 거치 차량 무기 4종(MountList), 설정·이름이 있다",
			function()
				local civilianWeapons = {} -- 거치는 민간 무기 4종만(D-399 군 로켓 발사기는 거치하지 않는다)
				for _, id in WeaponData.List do
					if WeaponData.Info[id].Faction == Names.Faction.Civilian then
						table.insert(civilianWeapons, id)
					end
				end
				t.expect(sortedKeys(Mod.WeaponMount.Allowed)).toEqual(sortedCopy(civilianWeapons))
				local mounts = {}
				for item, mountId in Mod.WeaponMount.Allowed do
					t.expect(Civilian[item].Kind).toBe("Weapon")
					t.expect(table.find(VehicleWeaponData.MountList, mountId) ~= nil).toBe(true)
					t.expect(mounts[mountId]).toBeNil()
					mounts[mountId] = true
				end
				t.expect(#VehicleWeaponData.MountList).toBe(4)
				t.expect(Mod.WeaponMount.VehicleDamageMultiplier).toBe(1.0)
				local pivot = Mod.WeaponMount.VisualOffset
				for _, mountId in VehicleWeaponData.MountList do
					local info = VehicleWeaponData.Info[mountId]
					t.expect(info.Kind).toBe("Explosion") -- 건물·건설물을 부수지 않는다(Bullet 은 ProjectileService 가 거절, Heavy 는 부순다)
					t.expect(info.Turret).toBe(true)
					t.expect(VehicleWeapons[mountId].Kind).toBe(info.Kind)
					t.expect(Build.DamageKinds[info.Kind]).toBe(false)
					t.expect(Destruction.Blast.Kinds[info.Kind]).toBe(false)
					t.expect(type(Strings.VehicleWeapon.Names[mountId])).toBe("string")
					local found = false
					for _, value in Names.VehicleWeapon do
						found = found or value == mountId
					end
					t.expect(found).toBe(true)
					t.expect(VehicleWeapons[mountId].Mount.PivotOffset).toEqual({ pivot[1], pivot[2], pivot[3] })
					-- 어느 차량의 정적 Weapons 슬롯에도 없다(개조가 인스턴스에 붙인다)
					for _, vehicleId in Vehicles.List do
						for _, entry in Vehicles.Info[vehicleId].Weapons or {} do
							t.expect(entry.WeaponId ~= mountId).toBe(true)
						end
					end
				end
				t.expect(type(Mod.WeaponMount.RequireOwned)).toBe("boolean")
			end
		)

		t.test("거치대는 두 민간 차량의 지붕 위·좌석 밖에 놓인다", function()
			local offset = Mod.WeaponMount.VisualOffset
			local visual = AssetsBuild[Mod.WeaponMount.VisualAsset].Size
			for _, vehicleId in Vehicles.List do
				if Vehicles.Info[vehicleId].Faction == "Civilian" then
					local spec = AssetsVehicles[vehicleId]
					t.expect(offset[2] - visual[2] / 2 >= spec.Size[2] / 2 - 1).toBe(true) -- 지붕 윗면 근처 이상
					t.expect(math.abs(offset[3]) + visual[3] / 2 <= spec.Size[3] / 2 + 1).toBe(true) -- 차체 길이 안
					for _, part in spec.Parts do
						if part.Kind == "Seat" or part.Kind == "VehicleSeat" then
							local overlapX = math.abs(offset[1] - part.Offset[1]) < (visual[1] + part.Size[1]) / 2
							local overlapY = math.abs(offset[2] - part.Offset[2]) < (visual[2] + part.Size[2]) / 2
							local overlapZ = math.abs(offset[3] - part.Offset[3]) < (visual[3] + part.Size[3]) / 2
							t.expect(overlapX and overlapY and overlapZ).toBe(false)
						end
					end
				end
			end
		end)

		t.test("위장막 수치와 허용 재질 표", function()
			local camo = Mod.Camo
			for _, key in
				{
					"SampleInterval",
					"ForceInterval",
					"MinMoveDistance",
					"TickInterval",
					"RayStartHeight",
					"RayLength",
					"ColorStep",
					"ChangeEpsilon",
					"TweenSeconds",
				}
			do
				t.expect(isPositive(camo[key])).toBe(true)
			end
			t.expect(isPositiveInteger(camo.MaxPerTick)).toBe(true)
			t.expect(camo.BlendRatio > 0 and camo.BlendRatio <= 1).toBe(true)
			t.expect(camo.TickInterval <= camo.SampleInterval and camo.SampleInterval <= camo.ForceInterval).toBe(true)
			t.expect(type(camo.FallbackMaterial)).toBe("string")
			t.expect(#sortedKeys(camo.Materials) >= 1).toBe(true)
			local function isColor(color)
				for index = 1, 3 do
					if
						type(color[index]) ~= "number"
						or color[index] < 0
						or color[index] > 255
						or color[index] ~= math.floor(color[index])
					then
						return false
					end
				end
				return #color == 3
			end
			t.expect(isColor(camo.DefaultColor)).toBe(true)
			for _, color in camo.Materials do
				t.expect(isColor(color)).toBe(true)
			end
		end)

		t.test("클라이언트 수치", function()
			t.expect(Mod.Client.SnapshotPollSeconds >= 1).toBe(true)
			t.expect(isPositiveInteger(Mod.Client.MaxIdLength)).toBe(true)
		end)
	end)

	t.describe("Net · Strings · Ui · Debug", function()
		t.test(
			"Net 호출 제한이 새 리모트 5종에 있고 조회 간격이 호출 제한 안에 든다",
			function()
				for _, remote in
					{
						Names.Remote.BuildGetState,
						Names.Remote.BuildPlace,
						Names.Remote.BuildRemove,
						Names.Remote.ModGetState,
						Names.Remote.ModInstall,
					}
				do
					local limit = Net.RateLimitOverrides[remote]
					t.expect(limit ~= nil).toBe(true)
					t.expect(isPositive(limit.PerSecond) and isPositive(limit.Burst)).toBe(true)
				end
				t.expect(
					Net.RateLimitOverrides[Names.Remote.BuildGetState].PerSecond * Build.Client.SnapshotPollSeconds >= 1
				)
					.toBe(true)
				t.expect(
					Net.RateLimitOverrides[Names.Remote.ModGetState].PerSecond * Mod.Client.SnapshotPollSeconds >= 1
				)
					.toBe(true)
				t.expect(Net.RateLimitOverrides[Names.Remote.BuildPlace].PerSecond >= 1 / Build.Place.Cooldown)
					.toBe(true)
				t.expect(Net.RateLimitOverrides[Names.Remote.ModInstall].PerSecond >= 1 / Mod.Install.Cooldown)
					.toBe(true)
			end
		)

		t.test("Strings.Build: 종류·결과·경보·방향 문구가 다 있다", function()
			for _, kind in BuildKinds.List do
				t.expect(type(Strings.Build.Kinds[kind].Name)).toBe("string")
				t.expect(type(Strings.Build.Kinds[kind].Desc)).toBe("string")
				if BuildKinds.Info[kind].Class == "Alarm" then
					t.expect(type(Strings.Build.Alarm[kind])).toBe("string")
				end
			end
			t.expect(type(Strings.Build.Alarm.Unknown)).toBe("string")
			for code in BuildPlacement.Code do
				if code ~= "Ok" then
					t.expect(type(Strings.Build.Results[code])).toBe("string")
				end
			end
			for code in BuildPlacement.RemoveCode do
				if code ~= "Ok" then
					t.expect(type(Strings.Build.Results[code])).toBe("string")
				end
			end
			t.expect(type(Strings.Build.Results.Error)).toBe("string")
			for _, key in
				{
					"OpenButton",
					"MenuTitle",
					"PlaceButton",
					"RotateButton",
					"CancelButton",
					"DemolishButton",
					"OkPlaced",
					"OkRemoved",
				}
			do
				t.expect(type(Strings.Build[key])).toBe("string")
			end
		end)

		t.test("Strings.Mod: 결과 문구가 ModRules.Code(Ok 제외) 전부 + Error 를 덮는다", function()
			for code in ModRules.Code do
				if code ~= "Ok" then
					t.expect(type(Strings.Mod.Results[code])).toBe("string")
				end
			end
			t.expect(type(Strings.Mod.Results.Error)).toBe("string")
			for _, key in
				{
					"TabGarage",
					"TabMods",
					"NoTarget",
					"InstallButton",
					"StatusReady",
					"StatusInstalled",
					"StatusNoTarget",
					"StatusNoPart",
					"StatusUnknown",
					"StatusCooldown",
					"SourceUnlocked",
					"SourceFarmed",
					"SourceNone",
					"OkMessage",
					"Target",
				}
			do
				t.expect(type(Strings.Mod[key])).toBe("string")
			end
		end)

		t.test(
			"Ui: 터치 버튼은 높이 44 이상이고 열기 버튼은 군인 스폰 위치 버튼 자리 안이다",
			function()
				t.expect(Ui.BuildMenu.OpenButtonSize[2] >= 44).toBe(true)
				t.expect(Ui.BuildMenu.OpenButtonSize[1] <= Ui.SpawnChoice.OpenButtonSize[1]).toBe(true)
				t.expect(Ui.BuildMenu.OpenButtonSize[2] <= Ui.SpawnChoice.OpenButtonSize[2]).toBe(true)
				t.expect(Ui.BuildMenu.OpenButtonGap).toBe(Ui.SpawnChoice.OpenButtonGap)
				t.expect(Ui.BuildMenu.ModeBarButtonSize[2] >= 44).toBe(true)
				t.expect(Ui.BuildMenu.SelectButtonSize[2] >= 44 and Ui.BuildMenu.CloseButtonSize[2] >= 44).toBe(true)
				t.expect(Ui.ModTab.TabButtonSize[2] >= 44 and Ui.ModTab.InstallButtonSize[2] >= 44).toBe(true)
				t.expect(Ui.ModTab.OptionRowHeight >= 44).toBe(true)
				for _, key in { "Size", "AnchorGap", "Gap", "ScreenMargin", "MinWidth", "FadeSeconds" } do
					t.expect(Ui.BuildToast[key]).toEqual(Ui.BaseToast[key])
				end
				t.expect(Ui.BuildToast.FadeSeconds < Build.Client.ToastSeconds).toBe(true)
			end
		)

		t.test("Debug 스위치는 라이브 기본값이다", function()
			t.expect(Debug.Build.VerboseLog).toBe(false)
			t.expect(Debug.Build.IgnoreKeepOut).toBe(false)
			t.expect(Debug.Build.AlarmCooldownScale).toBe(1)
			t.expect(Debug.Mod.VerboseLog).toBe(false)
			t.expect(Debug.Mod.FreeInstall).toBe(false)
		end)
	end)

	t.describe("순수 모듈 시그니처(스텁)", function()
		t.test("계약의 함수가 모두 있다", function()
			hasFunctions(BuildLedger, {
				"new",
				"canAdd",
				"add",
				"remove",
				"removeOwner",
				"damage",
				"get",
				"ownerOf",
				"kindOf",
				"hp",
				"ratio",
				"count",
				"alarmCount",
				"idsOf",
				"ids",
				"countsOf",
				"damageAllowed",
			})
			hasFunctions(BuildPlacement, {
				"precheck",
				"evaluate",
				"snapYaw",
				"footprint",
				"bounds",
				"overlaps",
				"distanceToBox",
				"keepOutHit",
				"wireEnds",
				"checkRemove",
			})
			hasFunctions(AlarmTrigger, {
				"plateHit",
				"wireHit",
				"hit",
				"deviceBounds",
				"candidateBounds",
				"scan",
				"teleported",
				"recipients",
				"notifyDue",
				"candidateClass",
			})
			hasFunctions(
				ModLedger,
				{ "new", "add", "has", "get", "list", "remove", "vehicleCount", "modCount", "keys" }
			)
			hasFunctions(
				ModRules,
				{ "vehicleCheck", "resolveOption", "check", "pickTarget", "effects", "modsAttr", "parseModsAttr" }
			)
			hasFunctions(
				CamoSample,
				{ "sample", "quantize", "distance", "blend", "decide", "due", "pickDue", "lerpColor", "paintable" }
			)
			hasFunctions(BuildUiState, {
				"parseSnapshot",
				"acceptSnapshot",
				"parseAlarm",
				"bearing",
				"alarmMessage",
				"toastCompute",
				"openButtonRect",
				"menuCompute",
				"ghostPoint",
				"rotateYaw",
				"ghostCompute",
				"modeBarRects",
				"panelRect",
			})
			hasFunctions(
				ModUiState,
				{ "parseSnapshot", "acceptSnapshot", "tabCompute", "resultMessage", "panelRect", "tabRects" }
			)
			hasFunctions(VehicleWeapon, { "weaponsOfMounted", "weaponAtMounted" })
		end)

		t.test("코드 표가 이름 형식(영문)이다", function()
			for _, codes in
				{
					BuildLedger.Code,
					BuildLedger.DamageCode,
					BuildPlacement.Code,
					BuildPlacement.RemoveCode,
					ModLedger.Code,
					ModRules.Code,
				}
			do
				for key, value in codes do
					t.expect(key).toBe(value)
				end
			end
		end)
	end)
end
