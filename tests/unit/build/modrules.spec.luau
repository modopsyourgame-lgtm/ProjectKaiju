--!nonstrict
-- 10b단계 ModRules(차량 개조 설치 검증·효과 계산) 스펙. 계약: docs/stages/stage-10b.md §3.4, 결정 D-273~D-276.
-- 사양: "차량 개조(민간인만, 대상은 맵 기본 스폰 차량과 민간인이 소환한 차량): 체력 증가 / 속도 증가 / 차량 위 무기 거치(민간인이 얻을 수 있는 무기만) / 반사판 / 위장막", "군대는 건설과 개조를 할 수 없다".
-- 해금한 부품은 영구(소모 없음), 파밍한 부품은 설치하면 1개 소모. 규칙 시험은 고정 설정 표로 한다.
return function(t)
	local expect = t.expect
	local ModRules = t.load("shared/Logic/ModRules")
	local Registry = t.load("shared/Data/Mods")
	local RealConfig = t.load("shared/Config/Mod")
	local Names = t.load("shared/Names")

	local CFG = {
		Install = {
			Range = 20,
			Cooldown = 1,
			RequireEmpty = true,
			AllowOthersVehicles = false,
			TargetFaction = "Civilian",
		},
		Effects = { HealthScale = 1.5, SpeedScale = 1.25, DetectionScale = 0.6 },
		WeaponMount = {
			Allowed = { Wpn_Pistol_T1 = "VWpn_MountPistol_T1", Wpn_Smg_T1 = "VWpn_MountSmg_T1" },
			RequireOwned = true,
		},
	}

	local function overlay(base, extra)
		for key, value in extra or {} do
			base[key] = if value == "<nil>" then nil else value
		end
		return base
	end
	local function target(extra)
		return overlay(
			{ Alive = true, VehicleFaction = "Civilian", IsDefault = false, OwnerUserId = 7, Occupied = false },
			extra
		)
	end
	local function input(extra)
		return overlay({
			ModId = "Mod_Health",
			Faction = "Civilian",
			Alive = true,
			Ready = true,
			UserId = 7,
			Target = target(),
			Seated = false,
			Distance = 5,
			Now = 100,
			LastInstallAt = nil,
			Installed = false,
			Unlocked = true,
			FarmCount = 0,
			Option = nil,
			Owned = {},
		}, extra)
	end
	local function codeOf(extra)
		return (ModRules.check(CFG, Registry, input(extra)))
	end

	t.describe(
		"check 검사 순서: Invalid → WrongFaction → NotAlive → NotReady → NoTarget → WrongVehicle → NotYours → Seated → TooFar → Cooldown → Already → NoPart → BadOption",
		function()
			t.test(
				"모든 조건이 어긋난 입력을 하나씩 고쳐 가며 순서대로 코드가 바뀐다",
				function()
					local bad = input({
						ModId = "Nope",
						Faction = "Military",
						Alive = false,
						Ready = false,
						Target = "<nil>",
						Seated = true,
						Distance = 99,
						LastInstallAt = 99.5,
						Installed = true,
						Unlocked = false,
						FarmCount = 0,
						Option = "<nil>",
						Owned = {},
					})
					local steps = {
						{ "Invalid", { ModId = "Mod_WeaponMount" } },
						{ "WrongFaction", { Faction = "Civilian" } },
						{ "NotAlive", { Alive = true } },
						{ "NotReady", { Ready = true } },
						{ "NoTarget", { Target = target({ VehicleFaction = "Military", OwnerUserId = 8 }) } },
						{ "WrongVehicle", { Target = target({ OwnerUserId = 8 }) } },
						{ "NotYours", { Target = target() } },
						{ "Seated", { Seated = false } },
						{ "TooFar", { Distance = 5 } },
						{ "Cooldown", { LastInstallAt = "<nil>" } },
						{ "Already", { Installed = false } },
						{ "NoPart", { Unlocked = true } },
						{ "BadOption", { Option = "Wpn_Smg_T1", Owned = { Wpn_Smg_T1 = true } } },
					}
					for _, step in steps do
						expect((ModRules.check(CFG, Registry, bad))).toBe(step[1])
						overlay(bad, step[2])
					end
					local code, source, resolved = ModRules.check(CFG, Registry, bad)
					expect(code).toBe("Ok")
					expect(source).toBe("Unlocked")
					expect(resolved).toBe("VWpn_MountSmg_T1")
				end
			)

			t.test(
				"Invalid: 개조 ID 가 문자열이 아니거나 registry 에 없음(상품 ID 중 개조가 아닌 것 포함)",
				function()
					for _, mod in { "Nope", "Wpn_Pistol_T1", 5, true, "<nil>" } do
						expect(codeOf({ ModId = mod })).toBe("Invalid")
					end
				end
			)

			t.test("군인·괴수·진영 없음은 WrongFaction(사양: 군대는 개조할 수 없다)", function()
				for _, faction in { "Military", "Monster", "<nil>" } do
					expect(codeOf({ Faction = faction })).toBe("WrongFaction")
				end
			end)

			t.test("Alive·Ready 는 true 일 때만 통과", function()
				expect(codeOf({ Alive = "<nil>" })).toBe("NotAlive")
				expect(codeOf({ Ready = "<nil>" })).toBe("NotReady")
			end)

			t.test("TooFar 경계: Range 와 같으면 통과, 넘으면 거절, 비유한은 거절", function()
				expect(codeOf({ Distance = 20 })).toBe("Ok")
				expect(codeOf({ Distance = 20.01 })).toBe("TooFar")
				expect(codeOf({ Distance = 0 / 0 })).toBe("TooFar")
				expect(codeOf({ Distance = math.huge })).toBe("TooFar")
			end)

			t.test(
				"Cooldown 경계: 정확히 Cooldown 초가 지나면 통과, 직전은 거절, 처음은 통과",
				function()
					expect(codeOf({ LastInstallAt = 99 })).toBe("Ok")
					expect(codeOf({ LastInstallAt = 99.01 })).toBe("Cooldown")
					expect(codeOf({ LastInstallAt = "<nil>" })).toBe("Ok")
				end
			)

			t.test(
				"Seated: 내가 앉아 있거나 차량에 탑승자가 있으면 거절하고, RequireEmpty 가 꺼지면 허용",
				function()
					expect(codeOf({ Seated = true })).toBe("Seated")
					expect(codeOf({ Target = target({ Occupied = true }) })).toBe("Seated")
					local relaxed = { Install = overlay(table.clone(CFG.Install), { RequireEmpty = false }) }
					relaxed.Effects, relaxed.WeaponMount = CFG.Effects, CFG.WeaponMount
					expect((ModRules.check(relaxed, Registry, input({ Seated = true })))).toBe("Ok")
				end
			)

			t.test("Already: 이미 설치된 개조", function()
				expect(codeOf({ Installed = true })).toBe("Already")
			end)
		end
	)

	t.describe("Source: 해금 우선·파밍 소모(사양: 파밍한 것은 잃으면 사라진다)", function()
		local function sourceOf(extra)
			local code, source = ModRules.check(CFG, Registry, input(extra))
			return code, source
		end
		t.test("해금이 있으면 파밍 부품이 있어도 항상 Unlocked(소모 없음)", function()
			local code, source = sourceOf({ Unlocked = true, FarmCount = 3 })
			expect(code).toBe("Ok")
			expect(source).toBe("Unlocked")
			expect(select(2, sourceOf({ Unlocked = true, FarmCount = 0 }))).toBe("Unlocked")
		end)
		t.test("해금이 없고 파밍 부품이 1개 이상이면 Farmed", function()
			local code, source = sourceOf({ Unlocked = false, FarmCount = 1 })
			expect(code).toBe("Ok")
			expect(source).toBe("Farmed")
			expect(select(2, sourceOf({ Unlocked = false, FarmCount = 5 }))).toBe("Farmed")
		end)
		t.test("둘 다 없으면 NoPart(경계: 파밍 0·0.5 는 없는 것)", function()
			expect(sourceOf({ Unlocked = false, FarmCount = 0 })).toBe("NoPart")
			expect(sourceOf({ Unlocked = false, FarmCount = 0.5 })).toBe("NoPart")
			expect(sourceOf({ Unlocked = false, FarmCount = 0 / 0 })).toBe("NoPart")
			expect(sourceOf({ Unlocked = "yes", FarmCount = 0 })).toBe("NoPart")
		end)
		t.test(
			"FreeInstall(디버그)은 NoPart 만 건너뛰고 Source 는 Unlocked(소모 없음), 다른 검사는 그대로",
			function()
				local code, source = sourceOf({ Unlocked = false, FarmCount = 0, FreeInstall = true })
				expect(code).toBe("Ok")
				expect(source).toBe("Unlocked")
				expect(select(2, sourceOf({ Unlocked = false, FarmCount = 2, FreeInstall = true }))).toBe("Unlocked")
				expect(sourceOf({ Unlocked = false, FarmCount = 0, FreeInstall = true, Seated = true })).toBe("Seated")
			end
		)
		t.test("실패하면 Source·Resolved 는 nil", function()
			local code, source, resolved = ModRules.check(CFG, Registry, input({ Installed = true }))
			expect(code).toBe("Already")
			expect(source).toBeNil()
			expect(resolved).toBeNil()
		end)
	end)

	t.describe(
		"vehicleCheck: NoTarget → WrongVehicle → NotYours (맵 기본 차량 또는 내가 소환한 차량만)",
		function()
			t.test("표", function()
				local cases = {
					{ nil, "NoTarget" },
					{ target({ Alive = false }), "NoTarget" },
					{ target({ Alive = "<nil>" }), "NoTarget" },
					{ target({ VehicleFaction = "Military" }), "WrongVehicle" },
					{ target({ VehicleFaction = "<nil>" }), "WrongVehicle" },
					{ target({ OwnerUserId = 8 }), "NotYours" }, -- 남의 소환 차량
					{ target({ OwnerUserId = "<nil>" }), "NotYours" },
					{ target({ OwnerUserId = 8, IsDefault = true }), "Ok" }, -- 맵 기본 스폰 차량은 소유자와 무관
					{ target({ OwnerUserId = "<nil>", IsDefault = true }), "Ok" },
					{ target({ OwnerUserId = 7 }), "Ok" }, -- 내가 소환한 차량
				}
				for index, case in cases do
					expect({ index, ModRules.vehicleCheck(CFG, case[1], 7) }).toEqual({ index, case[2] })
				end
			end)
			t.test(
				"AllowOthersVehicles 가 켜지면 남의 소환 차량도 되지만 군 차량은 여전히 안 된다",
				function()
					local open = { Install = overlay(table.clone(CFG.Install), { AllowOthersVehicles = true }) }
					expect(ModRules.vehicleCheck(open, target({ OwnerUserId = 8 }), 7)).toBe("Ok")
					expect(ModRules.vehicleCheck(open, target({ VehicleFaction = "Military" }), 7)).toBe("WrongVehicle")
				end
			)
		end
	)

	t.describe("resolveOption (무기 거치는 민간인이 얻을 수 있는 무기만)", function()
		local owned = { Wpn_Smg_T1 = true, Wpn_Rifle_T1 = true }
		local function resolve(mod, option, ownedTable)
			local ok, resolved = ModRules.resolveOption(CFG, Registry, mod, option, ownedTable or owned)
			return { ok, resolved }
		end
		t.test("무기 거치: 허용 표의 키이고 보유 중이면 (true, 차량 무기 ID)", function()
			expect(resolve("Mod_WeaponMount", "Wpn_Smg_T1")).toEqual({ true, "VWpn_MountSmg_T1" })
		end)
		t.test(
			"허용 표에 없는 무기(보유했어도)·보유하지 않은 허용 무기·옵션 없음·문자열 아님은 거절",
			function()
				expect(resolve("Mod_WeaponMount", "Wpn_Rifle_T1")).toEqual({ false })
				expect(resolve("Mod_WeaponMount", "Wpn_Pistol_T1")).toEqual({ false })
				expect(resolve("Mod_WeaponMount", "VWpn_MountSmg_T1")).toEqual({ false }) -- 차량 무기 ID 를 직접 보낼 수 없다
				expect(resolve("Mod_WeaponMount", nil)).toEqual({ false })
				expect(resolve("Mod_WeaponMount", 5)).toEqual({ false })
				expect(resolve("Mod_WeaponMount", "Wpn_Smg_T1", { Wpn_Smg_T1 = false })).toEqual({ false })
			end
		)
		t.test("RequireOwned 가 꺼지면 보유와 무관하게 허용 표만 본다", function()
			local loose = { WeaponMount = { Allowed = CFG.WeaponMount.Allowed, RequireOwned = false } }
			local ok, resolved = ModRules.resolveOption(loose, Registry, "Mod_WeaponMount", "Wpn_Pistol_T1", {})
			expect(ok).toBe(true)
			expect(resolved).toBe("VWpn_MountPistol_T1")
		end)
		t.test("옵션이 없는 개조는 option 이 nil 이어야 한다. 모르는 개조는 거절", function()
			expect(resolve("Mod_Health", nil)).toEqual({ true })
			expect(resolve("Mod_Camo", "Wpn_Smg_T1")).toEqual({ false })
			expect(resolve("Mod_Speed", "")).toEqual({ false })
			expect(resolve("Nope", nil)).toEqual({ false })
			expect(resolve(5, nil)).toEqual({ false })
		end)
	end)

	t.describe("pickTarget (스냅샷 대상 = 가장 가까운 개조 가능 차량)", function()
		local function pick(list)
			local candidates = {}
			for _, item in list do
				table.insert(candidates, { Key = item[1], Distance = item[2], Eligible = item[3] ~= false })
			end
			return ModRules.pickTarget(CFG, candidates)
		end
		t.test("가장 가까운 것, 같으면 Key 사전순", function()
			expect(pick({ { "V3", 9 }, { "V1", 4 }, { "V2", 7 } })).toBe("V1")
			expect(pick({ { "V9", 4 }, { "V10", 4 }, { "V2", 4 } })).toBe("V10")
		end)
		t.test("개조 불가 차량은 더 가까워도 건너뛴다", function()
			expect(pick({ { "V1", 1, false }, { "V2", 15 } })).toBe("V2")
		end)
		t.test("경계: Range(20) 와 같으면 후보, 넘으면 아님, 비유한 거리는 아님", function()
			expect(pick({ { "V1", 20 } })).toBe("V1")
			expect(pick({ { "V1", 20.01 } })).toBeNil()
			expect(pick({ { "V1", 0 / 0 }, { "V2", 3 } })).toBe("V2")
			expect(pick({})).toBeNil()
			expect(pick({ { "V1", 1, false } })).toBeNil()
		end)
	end)

	t.describe("effects·modsAttr·parseModsAttr", function()
		t.test("개조가 없으면 모든 배율 1·거치 없음·위장막 없음", function()
			expect(ModRules.effects(CFG, Registry, {}, nil)).toEqual({
				HealthScale = 1,
				SpeedScale = 1,
				DetectionScale = 1,
				MountedWeapon = nil,
				Camo = false,
			})
		end)
		t.test("체력·속도·반사판은 해당 개조가 있을 때만 설정 배율, 나머지는 1", function()
			local effects = ModRules.effects(CFG, Registry, { "Mod_Health" }, nil)
			expect(effects.HealthScale).toBe(1.5)
			expect(effects.SpeedScale).toBe(1)
			expect(effects.DetectionScale).toBe(1)
			effects = ModRules.effects(CFG, Registry, { "Mod_Reflector", "Mod_Speed" }, nil)
			expect(effects.DetectionScale).toBe(0.6)
			expect(effects.SpeedScale).toBe(1.25)
			expect(effects.HealthScale).toBe(1)
		end)
		t.test(
			"무기 거치는 Mod_WeaponMount 가 있을 때만 mountedWeapon 을 돌려주고, 위장막은 Camo 표시",
			function()
				expect(ModRules.effects(CFG, Registry, { "Mod_WeaponMount" }, "VWpn_MountSmg_T1").MountedWeapon).toBe(
					"VWpn_MountSmg_T1"
				)
				expect(ModRules.effects(CFG, Registry, { "Mod_Health" }, "VWpn_MountSmg_T1").MountedWeapon).toBeNil()
				expect(ModRules.effects(CFG, Registry, { "Mod_WeaponMount" }, nil).MountedWeapon).toBeNil()
				expect(ModRules.effects(CFG, Registry, { "Mod_Camo" }, nil).Camo).toBe(true)
				expect(ModRules.effects(CFG, Registry, { "Mod_Health" }, nil).Camo).toBe(false)
			end
		)
		t.test("중복(배율이 곱해지지 않는다)·모르는 ID 는 무시", function()
			local effects = ModRules.effects(CFG, Registry, { "Mod_Health", "Mod_Health", "Nope", 5 }, nil)
			expect(effects.HealthScale).toBe(1.5)
			expect(effects.SpeedScale).toBe(1)
		end)
		t.test("modsAttr: registry.List 순서로 쉼표 연결, 중복·모르는 ID 무시, 비면 nil", function()
			expect(ModRules.modsAttr(Registry, { "Mod_Camo", "Mod_Health", "Mod_Camo", "Nope" })).toBe(
				"Mod_Health,Mod_Camo"
			)
			expect(ModRules.modsAttr(Registry, {})).toBeNil()
			expect(ModRules.modsAttr(Registry, { "Nope" })).toBeNil()
		end)
		t.test(
			"parseModsAttr: 쉼표로 나눠 길이 1..maxLength 문자열만 true, 문자열이 아니면 빈 표",
			function()
				expect(ModRules.parseModsAttr("Mod_Health,Mod_Camo", 64)).toEqual({ Mod_Health = true, Mod_Camo = true })
				expect(ModRules.parseModsAttr("a,,b,", 64)).toEqual({ a = true, b = true })
				expect(ModRules.parseModsAttr("abcd,abcde", 4)).toEqual({ abcd = true }) -- 경계: maxLength 와 같으면 통과
				expect(ModRules.parseModsAttr("", 64)).toEqual({})
				for _, value in { 5, true } do
					expect(ModRules.parseModsAttr(value, 64)).toEqual({})
				end
				expect(ModRules.parseModsAttr(nil, 64)).toEqual({})
			end
		)
		t.test("modsAttr → parseModsAttr 왕복", function()
			local attr = ModRules.modsAttr(Registry, Registry.List)
			local parsed = ModRules.parseModsAttr(attr, 64)
			for _, mod in Registry.List do
				expect(parsed[mod]).toBe(true)
			end
		end)
	end)

	t.describe("실제 Config.Mod 연결", function()
		t.test(
			"진영 문자열이 Names 와 같고, 실제 설정으로 5종을 모두 단 효과가 설정 배율이다",
			function()
				expect(ModRules.FACTION).toBe(Names.Faction.Civilian)
				expect(RealConfig.Install.TargetFaction).toBe(ModRules.FACTION)
				local effects = ModRules.effects(RealConfig, Registry, Registry.List, "VWpn_MountSmg_T1")
				expect(effects.HealthScale).toBe(RealConfig.Effects.HealthScale)
				expect(effects.SpeedScale).toBe(RealConfig.Effects.SpeedScale)
				expect(effects.DetectionScale).toBe(RealConfig.Effects.DetectionScale)
				expect(effects.MountedWeapon).toBe("VWpn_MountSmg_T1")
				expect(effects.Camo).toBe(true)
				-- 실제 허용 무기 4종 모두 보유하면 거치할 수 있다
				for item, vehicleWeapon in RealConfig.WeaponMount.Allowed do
					local ok, resolved =
						ModRules.resolveOption(RealConfig, Registry, "Mod_WeaponMount", item, { [item] = true })
					expect(ok).toBe(true)
					expect(resolved).toBe(vehicleWeapon)
				end
			end
		)
	end)
end
