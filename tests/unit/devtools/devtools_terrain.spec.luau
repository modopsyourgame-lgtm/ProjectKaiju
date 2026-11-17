--!nonstrict
-- DevTools(서버) 높이 지형 시험(D-377 2단계). 공용 테스트 스폰·좌표 이동(Grid·Landmark)의 높이는 "그 자리의 지면 높이"여야 한다:
-- 새 맵은 평평하지 않아서(산 150~400, 기지 평탄지 8~176) 평지 GroundY 로 재면 캐릭터가 땅속에 묻히거나 레이 시작점이 산 정상보다 낮아질 수 있다.
-- 실제 DevTools.luau 소스를 가짜 환경(commands.spec 과 같은 방식)에서 불러 가짜 MapService.getGroundYAt 로 돌린다.
local luau = require("@lune/luau")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local expect = t.expect
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

	local debugConfig = table.clone(t.load("shared/Config/Debug"))
	debugConfig.DevTools = table.clone(debugConfig.DevTools)
	debugConfig.DevTools.Enabled = true
	local spawnConfig = t.load("shared/Config/Spawn")
	local radarConfig = t.load("shared/Config/Radar")
	local mapConfig = t.load("shared/Config/Map")
	local config = { Debug = debugConfig, Spawn = spawnConfig, Radar = radarConfig, Map = mapConfig }

	-- 동쪽으로 갈수록 높아지고(0.1 × (x + 5000)) 남쪽(+z)으로도 조금 오르는 지면(월드 Y). 같은 자리는 항상 같은 값이다.
	local function groundAt(x, z)
		return 20 + math.max(0, x + 5000) / 10 + math.max(0, z) / 100
	end

	-- opts: raycast = function(origin, direction) → { Position } | nil
	local function newTool(opts)
		opts = opts or {}
		local rays = {}
		local denials = {}
		local added = { Connect = function() end }
		local players = {
			PlayerAdded = added,
			PlayerRemoving = added,
			GetPlayers = function()
				return {}
			end,
		}
		local function node(key)
			return {
				Key = key,
				WaitForChild = function(_, name)
					return node(name)
				end,
			}
		end
		local modules = {
			Config = config,
			Rules = t.load("shared/DevTools/Rules"),
			SpawnPlacement = t.load("shared/Logic/SpawnPlacement"),
			Radar = t.load("shared/Logic/Radar"),
			EquipmentData = { Vehicles = {} },
			Net = { event = function() end, onServerInvoke = function() end },
		}
		local captured
		modules.Net.onServerInvoke = function(_, handler)
			captured = handler
		end
		local creatorType = { User = "User", Group = "Group" }
		local game = {
			CreatorType = creatorType.User,
			CreatorId = 456,
			GetService = function(_, name)
				if name == "Players" then
					return players
				elseif name == "RunService" then
					return {
						IsStudio = function()
							return true
						end,
					}
				end
				return node(name)
			end,
		}
		local fakeWorkspace = {
			Raycast = function(_, origin, direction)
				table.insert(rays, { Origin = origin, Direction = direction })
				if opts.raycast ~= nil then
					return opts.raycast(origin, direction)
				end
				return nil
			end,
		}
		local chunk = luau.load(t.readFile("src/server/DevTools/DevTools.luau"), {
			environment = {
				game = game,
				Enum = { CreatorType = creatorType },
				script = { Parent = { Parent = node("Server") } },
				require = function(module)
					return modules[module.Key] or {}
				end,
				warn = function(message)
					table.insert(denials, message)
				end,
				workspace = fakeWorkspace,
				RaycastParams = {
					new = function()
						return {}
					end,
				},
				Vector3 = Vector3,
				CFrame = CFrame,
			},
		})
		local tool = chunk()
		local ejected = 0
		local map = {
			isReady = function()
				return true
			end,
			getGroundY = function()
				return 20
			end,
			getGroundYAt = groundAt,
		}
		tool.Init({
			Services = { MapService = map, VehicleService = {
				eject = function()
					ejected += 1
				end,
			} },
		})
		return { Tool = tool, Rays = rays, Command = captured, Denials = denials, Players = players }
	end

	t.describe("공용 테스트 스폰: 슬롯마다 그 자리의 지면 높이 위에 선다", function()
		t.test("높이 = 슬롯 위치(x, z)의 지면 높이 + SpawnHeightOffset (슬롯마다 다르다)", function()
			local env = newTool()
			local spawn = config.Debug.TestSpawn
			expect(spawn.Enabled).toBe(true)
			local heights = {}
			local count = 0
			for index = 1, 6 do
				local player = { UserId = index }
				local cframe = env.Tool.getSpawnPlacement(player)
				expect(cframe).never.toBeNil()
				local position = cframe.Position
				expect(position.Y).toBeNear(groundAt(position.X, position.Z) + spawnConfig.SpawnHeightOffset, 1e-9)
				if heights[position.Y] == nil then
					heights[position.Y] = true
					count += 1
				end
			end
			-- 슬롯은 가운데에서 좌우로 퍼지므로 서로 다른 x → 다른 지면 높이(평지 가정이면 6 개가 전부 같다)
			expect(count).toBeGreaterThan(1)
		end)

		t.test("공급자가 꺼져 있거나 맵이 준비되지 않았으면 nil", function()
			local env = newTool()
			env.Tool.Init({
				Services = {
					MapService = {
						isReady = function()
							return false
						end,
						getGroundYAt = groundAt,
					},
					VehicleService = {},
				},
			})
			expect(env.Tool.getSpawnPlacement({ UserId = 1 })).toBeNil()
		end)
	end)

	t.describe(
		"좌표 이동(Grid·Landmark): 지면 레이는 그 자리의 지면 높이 위에서 쏜다",
		function()
			-- 가짜 캐릭터: 루트 파트·경계 상자·피벗(MapWorld 의 CFrame·Vector3)
			local function newPlayer()
				local pivot = CFrame.new(0, 50, 0)
				local root = {
					IsA = function()
						return true
					end,
				}
				local character = {
					FindFirstChild = function(_, name)
						return if name == "HumanoidRootPart" then root else nil
					end,
					GetBoundingBox = function()
						return pivot, Vector3.new(4, 6, 2)
					end, -- 발밑 = 피벗 y - 3
					GetPivot = function()
						return pivot
					end,
					PivotTo = function(_, cframe)
						pivot = cframe
					end,
				}
				return { Parent = nil, UserId = 1, Character = character }, function()
					return pivot.Position
				end
			end

			local function runGrid(env, gridX, gridZ, player)
				player.Parent = env.Players
				return env.Command(player, "Grid", gridX, gridZ)
			end

			t.test(
				"레이 시작 높이 = 그 자리의 지면 높이 + CoordinateProbeHeight (산 정상이어도 지면보다 위)",
				function()
					local env = newTool()
					local player = newPlayer()
					expect(runGrid(env, 900, 900, player)).toBe(true)
					expect(#env.Rays).toBe(1)
					local ray = env.Rays[1]
					local planned = groundAt(ray.Origin.X, ray.Origin.Z)
					expect(ray.Origin.Y).toBeNear(planned + radarConfig.CoordinateProbeHeight, 1e-9)
					expect(ray.Origin.Y > planned).toBe(true)
					-- 평지 고정 시작점(GroundY + CoordinateProbeHeight)이면 이 자리(지면 약 960)에서는 지면 아래에서 쏘게 된다
					expect(mapConfig.GroundY + radarConfig.CoordinateProbeHeight < planned).toBe(true)
					expect(ray.Direction.Y).toBe(-radarConfig.CoordinateProbeDepth)
				end
			)

			t.test(
				"레이가 못 맞추면 계획의 그 자리 지면 높이 위로 이동한다(평지 GroundY 가 아니다)",
				function()
					local env = newTool() -- Raycast 가 항상 nil
					local player, position = newPlayer()
					expect(runGrid(env, 900, 900, player)).toBe(true)
					local ray = env.Rays[1]
					-- 피벗 = 발밑 + 3(가짜 캐릭터의 발밑이 피벗 y - 3 이다)
					expect(position().X).toBeNear(ray.Origin.X, 1e-9)
					expect(position().Z).toBeNear(ray.Origin.Z, 1e-9)
					expect(position().Y).toBeNear(groundAt(ray.Origin.X, ray.Origin.Z) + 3, 1e-9)
					expect(position().Y > 20 + 3 + 100).toBe(true)
				end
			)

			t.test("레이가 지면을 맞추면 그 높이 위로 이동한다", function()
				local env = newTool({
					raycast = function(origin)
						return { Position = Vector3.new(origin.X, 777, origin.Z) }
					end,
				})
				local player, position = newPlayer()
				expect(runGrid(env, 100, 100, player)).toBe(true)
				expect(position().Y).toBeNear(777 + 3, 1e-9)
			end)
		end
	)
end
