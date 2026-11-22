--!strict
-- [Data 레지스트리 · 순수] 12-나 터치 조작 전수 점검표: PC 조작(키·마우스) ↔ 터치 대응 요소. 계약 docs/stages/stage-12-13.md §3·§9.
-- 구조적 사실만 둔다(수치 없음). Logic/TouchParity.audit 가 이 표를 읽어 (1) PC 키가 Config 에 실제로 있는지 (2) 터치 대응 요소의 소스·표지 문자열이 실제 파일에 있는지 (3) 터치 버튼은 HudLayout 요소 ID 가 있는지를 정적으로 검사한다.
-- 새 PC 조작을 만들면 반드시 여기에 한 줄을 더한다(스펙이 "컨트롤러가 읽는 Config 키 이름" 목록과 표를 대조해 빠진 것을 잡는다 — Pc.ConfigPath 가 있는 키 기준).
--
-- 항목 모양:
--   Id        "<영역>.<동작>"
--   Context   언제 쓰는 조작인가: "Walk"(걷는 인간) | "Monster" | "Vehicle" | "Aircraft" | "Ship" | "Menu"(열기·패널) | "Any"
--   Pc        { Kind = "Key", ConfigPath = "Build.Client.OpenKey" }     Config 값이 Enum.KeyCode 이름 문자열인 키(경로는 점으로 이어 쓴다. 배열이면 모든 원소)
--             { Kind = "Key", Literal = "R", Source = "경로" }        코드에 박힌 키(Source 파일에 "Enum.KeyCode.<Literal>"(뒤에 식별자 문자 없음) 또는 따옴표 친 "<Literal>"(키 이름 표)이 있어야 한다)
--             { Kind = "Mouse", Note = "왼쪽 클릭" }                  마우스 조작(키 아님)
--             { Kind = "Prompt", ConfigPath = "Farm.Prompt.PromptKey" } ProximityPrompt(터치에서도 화면 탭으로 동작)
--   Touch     { Kind = "Button", Element = "<HudLayout 요소 ID>", Source = "<View 소스 경로>", Marker = "<소스에 있는 버튼 이름 문자열>" }
--             { Kind = "Auto", Note = "..." }                       별도 UI 없이 터치로 동작(Roblox 기본 이동 스틱·점프, ProximityPrompt 탭, 카메라 드래그)
--             { Kind = "None", Waiver = "사유" }                    터치 대응 없음 — 사유가 있어야 하고, 스펙이 개수를 PROGRESS.md 에 보고하도록 센다(0 이 목표)

local TouchActions = {}

TouchActions.List = {
	{
		Id = "Desktop.Scope",
		Context = "Vehicle",
		Pc = { Kind = "Key", ConfigPath = "DesktopControls.ScopeKey" },
		Touch = {
			Kind = "Auto",
			Note = "모바일은 Roblox 기본 핀치로 카메라 확대. Shift FOV 확대는 PC 전용.",
		},
	},
	{
		Id = "Desktop.Cursor",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "DesktopControls.CursorKey" },
		Touch = {
			Kind = "Auto",
			Note = "터치에서는 마우스를 잠그지 않아 메뉴 버튼을 바로 탭한다.",
		},
	},
	{
		Id = "Monster.SkymantaCursor",
		Context = "Monster",
		Pc = { Kind = "Key", ConfigPath = "Monster.Flight.CursorRelease.Key" },
		Touch = { Kind = "Auto", Note = "마우스 잠금 없이 바로 화면을 탭한다." },
	},
	{
		Id = "Guided.CycleTarget",
		Context = "Vehicle",
		Pc = { Kind = "Key", ConfigPath = "Radar.FireControl.CycleKey" },
		Touch = { Kind = "Auto", Note = "사격 방식 버튼을 탭해 레이더를 선택한다." },
	},
	{
		Id = "Binocular.Share",
		Context = "Walk",
		Pc = { Kind = "Key", ConfigPath = "Radar.Binoculars.SendKey" },
		Touch = { Kind = "Auto", Note = "망원경을 보는 동안 좌표 공유 버튼을 탭한다." },
	},
	-- 걷는 인간: 전투(4단계)
	{
		Id = "Combat.Fire",
		Context = "Walk",
		Pc = { Kind = "Mouse", Note = "왼쪽 클릭(누르고 있는 동안 연사)" },
		Touch = {
			Kind = "Button",
			Element = "Combat.Fire",
			Source = "src/client/Ui/CombatHudView.luau",
			Marker = "FireButton",
		},
	},
	{
		Id = "Combat.Reload",
		Context = "Walk",
		Pc = { Kind = "Key", Literal = "R", Source = "src/client/Controllers/CombatController.luau" },
		Touch = {
			Kind = "Button",
			Element = "Combat.Reload",
			Source = "src/client/Ui/CombatHudView.luau",
			Marker = "ReloadButton",
		},
	},
	{
		Id = "Combat.Switch",
		Context = "Walk",
		Pc = { Kind = "Mouse", Note = "마우스 휠로 다음 무기" },
		Touch = {
			Kind = "Button",
			Element = "Combat.Switch",
			Source = "src/client/Ui/CombatHudView.luau",
			Marker = "SwitchButton",
		},
	},
	{
		Id = "Combat.Slot",
		Context = "Walk",
		Pc = { Kind = "Key", Literal = "One", Source = "src/client/Controllers/CombatController.luau" }, -- 숫자키 1~9 (NUMBER_KEY_NAMES)
		Touch = {
			Kind = "Button",
			Element = "Combat.SlotBar",
			Source = "src/client/Ui/CombatHudView.luau",
			Marker = "SlotBar",
		},
	},
	{
		Id = "Combat.Aim",
		Context = "Walk",
		Pc = { Kind = "Mouse", Note = "마우스 이동 = 시점" },
		Touch = {
			Kind = "Auto",
			Note = "화면 드래그 = 카메라(Roblox 기본). 발사 방향은 카메라 가운데",
		},
	},
	-- 걷는 인간: 이동·점프는 Roblox 기본 조작
	{
		Id = "Move.Walk",
		Context = "Any",
		Pc = { Kind = "Mouse", Note = "WASD·Space(Roblox 기본 조작 모듈)" },
		Touch = {
			Kind = "Auto",
			Note = "Roblox 기본 이동 스틱·점프 버튼(Config.Ui.Combat.ThumbstickReserve·JumpReserve 가 자리를 비워 둔다)",
		},
	},
	-- 괴수(5a·5b)
	{
		Id = "Monster.Attack",
		Context = "Monster",
		Pc = { Kind = "Mouse", Note = "왼쪽 클릭 = 근접 공격" },
		Touch = {
			Kind = "Button",
			Element = "MonsterHud.Attack",
			Source = "src/client/Ui/MonsterHudView.luau",
			Marker = "AttackButton",
		},
	},
	{
		Id = "Monster.Ability",
		Context = "Monster",
		Pc = { Kind = "Key", ConfigPath = "KaijuAbilities.Key" },
		Touch = {
			Kind = "Button",
			Element = "MonsterHud.Ability",
			Source = "src/client/Controllers/KaijuAbilityController.luau",
			Marker = "KaijuAbilityButton",
		},
	},
	{
		Id = "Monster.Submerge",
		Context = "Monster",
		Pc = { Kind = "Key", ConfigPath = "KaijuAbilities.SubmergeKey" },
		Touch = {
			Kind = "Button",
			Element = "MonsterHud.Submerge",
			Source = "src/client/Controllers/KaijuAbilityController.luau",
			Marker = "KaijuSubmergeButton",
		},
	},
	{
		Id = "Monster.FlightToggle",
		Context = "Monster",
		Pc = { Kind = "Key", ConfigPath = "Monster.Flight.Keys.Toggle" },
		Touch = {
			Kind = "Button",
			Element = "FlightHud.Toggle",
			Source = "src/client/Ui/FlightHudView.luau",
			Marker = "ToggleButton",
		},
	},
	{
		Id = "Monster.Ascend",
		Context = "Monster",
		Pc = { Kind = "Key", ConfigPath = "Monster.Flight.Keys.Ascend" },
		Touch = {
			Kind = "Button",
			Element = "FlightHud.Up",
			Source = "src/client/Ui/FlightHudView.luau",
			Marker = "AscendButton",
		},
	},
	{
		Id = "Monster.Descend",
		Context = "Monster",
		Pc = { Kind = "Key", ConfigPath = "Monster.Flight.Keys.Descend" },
		Touch = {
			Kind = "Button",
			Element = "FlightHud.Down",
			Source = "src/client/Ui/FlightHudView.luau",
			Marker = "DescendButton",
		},
	},
	{
		Id = "Monster.SelectOpen",
		Context = "Menu",
		Pc = { Kind = "Mouse", Note = "'괴수 선택' 버튼 클릭(키 없음)" },
		Touch = {
			Kind = "Button",
			Element = "MonsterSelectOpen.Open",
			Source = "src/client/Ui/MonsterSelectView.luau",
			Marker = "OpenButtonSize",
		},
	},
	{
		Id = "Helicopter.Ascend",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Helicopter.Keys.Ascend" },
		Touch = {
			Kind = "Button",
			Element = "Helicopter.LeftStick",
			Source = "src/client/Controllers/HelicopterController.luau",
			Marker = "HelicopterControls",
		},
	},
	{
		Id = "Helicopter.Descend",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Helicopter.Keys.Descend" },
		Touch = {
			Kind = "Button",
			Element = "Helicopter.LeftStick",
			Source = "src/client/Controllers/HelicopterController.luau",
			Marker = "HelicopterControls",
		},
	},
	{
		Id = "Helicopter.YawLeft",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Helicopter.Keys.YawLeft" },
		Touch = {
			Kind = "Button",
			Element = "Helicopter.LeftStick",
			Source = "src/client/Controllers/HelicopterController.luau",
			Marker = "HelicopterControls",
		},
	},
	{
		Id = "Helicopter.YawRight",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Helicopter.Keys.YawRight" },
		Touch = {
			Kind = "Button",
			Element = "Helicopter.LeftStick",
			Source = "src/client/Controllers/HelicopterController.luau",
			Marker = "HelicopterControls",
		},
	},
	{
		Id = "Helicopter.PitchForward",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Helicopter.Keys.PitchForward" },
		Touch = {
			Kind = "Button",
			Element = "Helicopter.RightStick",
			Source = "src/client/Controllers/HelicopterController.luau",
			Marker = "HelicopterControls",
		},
	},
	{
		Id = "Helicopter.PitchBack",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Helicopter.Keys.PitchBack" },
		Touch = {
			Kind = "Button",
			Element = "Helicopter.RightStick",
			Source = "src/client/Controllers/HelicopterController.luau",
			Marker = "HelicopterControls",
		},
	},
	{
		Id = "Helicopter.RollLeft",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Helicopter.Keys.RollLeft" },
		Touch = {
			Kind = "Button",
			Element = "Helicopter.RightStick",
			Source = "src/client/Controllers/HelicopterController.luau",
			Marker = "HelicopterControls",
		},
	},
	{
		Id = "Helicopter.RollRight",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Helicopter.Keys.RollRight" },
		Touch = {
			Kind = "Button",
			Element = "Helicopter.RightStick",
			Source = "src/client/Controllers/HelicopterController.luau",
			Marker = "HelicopterControls",
		},
	},
	{
		Id = "Helicopter.Gear",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Helicopter.Keys.Gear" },
		Touch = {
			Kind = "Button",
			Element = "AircraftHud.Up",
			Source = "src/client/Controllers/HelicopterController.luau",
			Marker = "HelicopterControls",
		},
	},
	{
		Id = "Helicopter.CycleWeapon",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Helicopter.Keys.CycleWeapon" },
		Touch = {
			Kind = "Button",
			Element = "AircraftHud.Switch",
			Source = "src/client/Controllers/HelicopterController.luau",
			Marker = "HelicopterControls",
		},
	},
	{
		Id = "Helicopter.Fire",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Helicopter.Keys.Fire" },
		Touch = {
			Kind = "Button",
			Element = "VehicleWeaponHud.Fire",
			Source = "src/client/Controllers/HelicopterController.luau",
			Marker = "HelicopterControls",
		},
	},
	{
		Id = "Helicopter.PreviousTarget",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Helicopter.Keys.PreviousTarget" },
		Touch = {
			Kind = "Button",
			Element = "AircraftHud.Down",
			Source = "src/client/Controllers/HelicopterController.luau",
			Marker = "HelicopterControls",
		},
	},
	{
		Id = "Helicopter.NextTarget",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Helicopter.Keys.NextTarget" },
		Touch = {
			Kind = "Button",
			Element = "AircraftHud.Down",
			Source = "src/client/Controllers/HelicopterController.luau",
			Marker = "HelicopterControls",
		},
	},
	-- 차량 공통·지상(6a·6b)
	{
		Id = "Vehicle.SummonOpen",
		Context = "Menu",
		Pc = { Kind = "Key", Literal = "V", Source = "src/client/Controllers/VehicleController.luau" },
		Touch = {
			Kind = "Button",
			Element = "VehicleSummonOpen.Open",
			Source = "src/client/Ui/VehicleSummonView.luau",
			Marker = "OpenButtonSize",
		},
	},
	{
		Id = "Vehicle.Board",
		Context = "Walk",
		Pc = { Kind = "Key", ConfigPath = "Vehicle.Board.DriverKey" },
		Touch = {
			Kind = "Button",
			Element = "Boarding.Driver",
			Source = "src/client/Controllers/VehicleBoardingController.luau",
			Marker = "buttons.Driver",
		},
	},
	{
		Id = "Vehicle.Passenger",
		Context = "Vehicle",
		Pc = { Kind = "Key", ConfigPath = "Vehicle.Board.PassengerKey" },
		Touch = {
			Kind = "Button",
			Element = "Boarding.Passenger",
			Source = "src/client/Controllers/VehicleBoardingController.luau",
			Marker = "buttons.Passenger",
		},
	},
	{
		Id = "Vehicle.Drive",
		Context = "Vehicle",
		Pc = { Kind = "Mouse", Note = "WASD = 운전석 VehicleSeat 입력" },
		Touch = {
			Kind = "Auto",
			Note = "Roblox 기본 이동 스틱이 운전석 입력(ThrottleFloat·SteerFloat)을 채운다",
		},
	},
	{
		Id = "Vehicle.Exit",
		Context = "Vehicle",
		Pc = {
			Kind = "Key",
			ConfigPath = "Strings.Vehicle.ExitKey",
			Note = "Space(Roblox 기본 점프 = 하차, 표시 전용 키 이름)",
		},
		Touch = {
			Kind = "Button",
			Element = "VehicleHud.Exit",
			Source = "src/client/Ui/VehicleHudView.luau",
			Marker = "ExitButton",
		},
	},
	{
		Id = "VehicleWeapon.Fire",
		Context = "Vehicle",
		Pc = {
			Kind = "Key",
			ConfigPath = "Strings.VehicleWeapon.FireKey",
			Note = "왼쪽 클릭(표시 전용 입력 이름)",
		},
		Touch = {
			Kind = "Button",
			Element = "VehicleWeaponHud.Fire",
			Source = "src/client/Ui/VehicleWeaponHudView.luau",
			Marker = "FireButton",
		},
	},
	{
		Id = "VehicleWeapon.Reload",
		Context = "Vehicle",
		Pc = { Kind = "Key", ConfigPath = "Strings.VehicleWeapon.ReloadKey" },
		Touch = {
			Kind = "Button",
			Element = "VehicleWeaponHud.Reload",
			Source = "src/client/Ui/VehicleWeaponHudView.luau",
			Marker = "ReloadButton",
		},
	},
	{
		Id = "VehicleWeapon.Aim",
		Context = "Vehicle",
		Pc = { Kind = "Mouse", Note = "마우스 이동 = 조준" },
		Touch = { Kind = "Auto", Note = "카메라 방향이 조준점(화면 드래그로 카메라 이동)" },
	},
	-- 전차·자주포 자유 시점(D-393): PC 우클릭을 누르는 동안 = 모바일 '자유 시점' 버튼을 누르는 동안(카메라만 돌고 포탑·포신은 마지막 목표 방향 유지). 정밀 조준(확대)은 PC Shift(Desktop.Scope)
	{
		Id = "VehicleWeapon.FreeLook",
		Context = "Vehicle",
		Pc = { Kind = "Mouse", Note = "우클릭을 누르는 동안 자유 시점(전차·자주포)" },
		Touch = {
			Kind = "Button",
			Element = "GunFreeLook.FreeLook",
			Source = "src/client/Ui/GunReticleView.luau",
			Marker = "FreeLookButton",
		},
	},
	-- 지상 발사차 무기 전환(D-401): PC 키 Config.GroundWeaponSwitch.Key(Q) = 모바일 '무기 전환' 버튼(슬롯이 둘 이상인 지상 차량 운전석에서만)
	{
		Id = "VehicleWeapon.Switch",
		Context = "Vehicle",
		Pc = { Kind = "Key", ConfigPath = "GroundWeaponSwitch.Key" },
		Touch = {
			Kind = "Button",
			Element = "GroundSwitch.Switch",
			Source = "src/client/Ui/GroundWeaponSwitchView.luau",
			Marker = "GroundSwitchButton",
		},
	},
	-- 전투기·폭격기 플레어(D-394): PC 키 Config.Flare.Key(C) = 모바일 '플레어' 버튼(남은 개수·재사용 대기 글자 포함, 같은 요소가 PC 에서는 알약)
	{
		Id = "Aircraft.Flare",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Flare.Key" },
		Touch = {
			Kind = "Button",
			Element = "AircraftFlare.Flare",
			Source = "src/client/Ui/FlareView.luau",
			Marker = "FlareButton",
		},
	},
	-- 항공(6c)
	{
		Id = "Aircraft.Ascend",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Aircraft.Client.Keys.Ascend" },
		Touch = {
			Kind = "Button",
			Element = "AircraftHud.Up",
			Source = "src/client/Ui/AircraftHudView.luau",
			Marker = "UpButton",
		},
	},
	{
		Id = "Aircraft.Descend",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Aircraft.Client.Keys.Descend" },
		Touch = {
			Kind = "Button",
			Element = "AircraftHud.Down",
			Source = "src/client/Ui/AircraftHudView.luau",
			Marker = "DownButton",
		},
	},
	{
		Id = "Fighter.NoseUp",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Aircraft.Fighter.Keys.NoseUp" },
		Touch = {
			Kind = "Button",
			Element = "AircraftHud.Up",
			Source = "src/client/Ui/AircraftHudView.luau",
			Marker = '"UpButton"',
		},
	},
	{
		Id = "Fighter.NoseDown",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Aircraft.Fighter.Keys.NoseDown" },
		Touch = {
			Kind = "Button",
			Element = "AircraftHud.Down",
			Source = "src/client/Ui/AircraftHudView.luau",
			Marker = '"DownButton"',
		},
	},
	{
		Id = "Fighter.Look",
		Context = "Aircraft",
		Pc = { Kind = "Mouse", Note = "우클릭 유지 중 마우스로 둘러보기" },
		Touch = { Kind = "Auto", Note = "기본 터치 카메라에서 드래그로 둘러보기" },
	},
	{
		Id = "Fighter.Level",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Aircraft.Fighter.Keys.Level" },
		Touch = { Kind = "Auto", Note = "터치 조종은 기수·선회 입력을 놓으면 수평 복귀한다" },
	},
	{
		Id = "Aircraft.Wheel",
		Context = "Aircraft",
		Pc = { Kind = "Mouse", Note = "마우스 휠로 무기 슬롯을 앞뒤로 전환한다" },
		Touch = {
			Kind = "Button",
			Element = "AircraftHud.Switch",
			Source = "src/client/Ui/AircraftHudView.luau",
			Marker = '"SwitchButton"',
		},
	},
	{
		Id = "Aircraft.Exit",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Aircraft.Client.Keys.Exit" },
		Touch = {
			Kind = "Button",
			Element = "VehicleHud.Exit",
			Source = "src/client/Ui/VehicleHudView.luau",
			Marker = "ExitButton",
		},
	},
	{
		Id = "Aircraft.SlotSelect",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Aircraft.Client.Keys.Slot" },
		Touch = {
			Kind = "Button",
			Element = "AircraftHud.Switch",
			Source = "src/client/Ui/AircraftHudView.luau",
			Marker = "SwitchButton",
		},
	},
	{
		Id = "Aircraft.SlotCycle",
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Aircraft.Client.Keys.CycleSlot" },
		Touch = {
			Kind = "Button",
			Element = "AircraftHud.Switch",
			Source = "src/client/Ui/AircraftHudView.luau",
			Marker = "SwitchButton",
		},
	},
	-- 함선(7a)
	{
		Id = "Ship.SlotSelect",
		Context = "Ship",
		Pc = { Kind = "Key", ConfigPath = "Ship.Client.Keys.Slot" },
		Touch = {
			Kind = "Button",
			Element = "ShipHud.Switch",
			Source = "src/client/Ui/ShipHudView.luau",
			Marker = "SwitchButton",
		},
	},
	{
		Id = "Ship.SlotCycle",
		Context = "Ship",
		Pc = { Kind = "Key", ConfigPath = "Ship.Client.Keys.CycleSlot" },
		Touch = {
			Kind = "Button",
			Element = "ShipHud.Switch",
			Source = "src/client/Ui/ShipHudView.luau",
			Marker = "SwitchButton",
		},
	},
	-- 항모 스폰 선택(7b)
	{
		Id = "Spawn.ChoiceOpen",
		Context = "Menu",
		Pc = { Kind = "Key", ConfigPath = "Carrier.Client.OpenKey" },
		Touch = {
			Kind = "Button",
			Element = "SpawnChoiceOpen.Open",
			Source = "src/client/Ui/SpawnChoiceView.luau",
			Marker = "OpenButtonSize",
		},
	},
	-- 파밍·차고(10a)
	{
		Id = "Farm.Interact",
		Context = "Walk",
		Pc = { Kind = "Prompt", ConfigPath = "Farm.Site.PromptKey" },
		Touch = { Kind = "Auto", Note = "ProximityPrompt 는 화면 탭으로도 동작한다" },
	},
	-- 정제소(D-403): 정제소에 다가가 상호작용하면 창이 열린다
	{
		Id = "Refinery.Interact",
		Context = "Walk",
		Pc = { Kind = "Prompt", ConfigPath = "Refinery.Interact.PromptKey" },
		Touch = { Kind = "Auto", Note = "ProximityPrompt 는 화면 탭으로도 동작한다" },
	},
	{
		Id = "Farm.GarageOpen",
		Context = "Menu",
		Pc = { Kind = "Key", ConfigPath = "Farm.Client.OpenKey" },
		Touch = {
			Kind = "Button",
			Element = "FarmGarageOpen.Open",
			Source = "src/client/Ui/FarmGarageView.luau",
			Marker = "OpenButtonSize",
		},
	},
	-- 건설(10b)
	{
		Id = "Build.Open",
		Context = "Menu",
		Pc = { Kind = "Key", ConfigPath = "Build.Client.OpenKey" },
		Touch = {
			Kind = "Button",
			Element = "BuildOpen.Open",
			Source = "src/client/Ui/BuildMenuView.luau",
			Marker = "BuildMenuOpen",
		},
	},
	{
		Id = "Build.Place",
		Context = "Walk",
		Pc = { Kind = "Key", ConfigPath = "Build.Client.PlaceKey" },
		Touch = {
			Kind = "Button",
			Element = "BuildModeBar.Place",
			Source = "src/client/Ui/BuildMenuView.luau",
			Marker = "PlaceButton",
		},
	},
	{
		Id = "Build.Rotate",
		Context = "Walk",
		Pc = { Kind = "Key", ConfigPath = "Build.Client.RotateKey" },
		Touch = {
			Kind = "Button",
			Element = "BuildModeBar.Rotate",
			Source = "src/client/Ui/BuildMenuView.luau",
			Marker = "RotateButton",
		},
	},
	{
		Id = "Build.Demolish",
		Context = "Walk",
		Pc = { Kind = "Key", ConfigPath = "Build.Client.DemolishKey" },
		Touch = {
			Kind = "Button",
			Element = "BuildModeBar.Demolish",
			Source = "src/client/Ui/BuildMenuView.luau",
			Marker = "DemolishButton",
		},
	},
	{
		Id = "Vehicle.Prepare",
		Context = "Vehicle",
		Pc = { Kind = "Key", ConfigPath = "FirePreparation.HoldKey" },
		Touch = {
			Kind = "Button",
			Element = "FirePreparation.Prepare",
			Source = "src/client/Controllers/VehiclePreparationController.luau",
			Marker = 'button.Name = "Prepare"',
		},
	},
	{
		Id = "Clan.Share",
		Context = "Any",
		Pc = { Kind = "Mouse", Note = "내 위치 공유 클릭" },
		Touch = {
			Kind = "Button",
			Element = "ClanCoordination.Share",
			Source = "src/client/Controllers/ClanCoordinationController.luau",
			Marker = 'button("Share"',
		},
	},
}

-- PC는 추력·선회·롤을 별도 키로 조절하고 터치는 기존 스틱으로 추력과 선회에 따른 롤을 조절한다.
for _, key in { "Accelerate", "Brake", "BankLeft", "BankRight", "TurnLeft", "TurnRight" } do
	table.insert(TouchActions.List, {
		Id = "Fighter." .. key,
		Context = "Aircraft",
		Pc = { Kind = "Key", ConfigPath = "Aircraft.Fighter.Keys." .. key },
		Touch = { Kind = "Auto", Note = "기존 이동 스틱으로 추력과 선회·기울기를 조절한다" },
	})
end

-- 별도 입력표를 쓰거나 PC에서만 제공하는 키는 역방향 검사에서 제외한다.
TouchActions.IgnoreConfigKeys = {
	"DesktopControls.ScopeAlternateKey", -- 좌우 Shift는 같은 확대 조작이다.
	"Monster.Flight.CursorRelease.AlternateKey", -- 좌우 Ctrl은 같은 커서 조작이다.
	"Data.ProbeKey",
	"Radio.Client.PanelKey", -- 비활성화된 구 무전 호환 자료
	"Radio.Client.TalkKey",
	"MapBuild.Run.SpawnGateKey",
	"Aircraft.Fighter.Keys.Gear", -- G 착륙장치 조작은 PC 전투기 요청에 따른 키다.
	"Debug.DevTools.PanelKey", -- 출시 전 제거하는 별도 테스트 패널의 터치 버튼은 README에 기록한다.
}

return TouchActions
