-- dEnzCreator V2 - Defense integration update
-- Added: MountEiger AntiGrab (escape behavior), preserving existing Defense modules.
print("[dEnzCreator] Loader entered.")
local WHITELIST_URL =
    "https://raw.githubusercontent.com/dEnzETW/EatTheWorld/refs/heads/main/WhiteList.lua"
local whitelistOK, whitelistResult = pcall(function()
    local source = game:HttpGet(WHITELIST_URL)
    assert(type(source) == "string" and #source > 0,
        "Whitelist file kosong")
    local chunk, compileError = loadstring(source)
    assert(chunk, compileError or "Whitelist compilation failed")
    return chunk()
end)
if not whitelistOK or whitelistResult ~= true then
    warn("[dEnzCreator] WHITELIST DENIED / LOAD FAILED")
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", {
            Title = "dEnzCreator",
            Text = "Whitelist failed or access denied.",
            Duration = 5
        })
    end)
    return
end
print("[dEnzCreator] Whitelist passed; initializing V2 panel.")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local VirtualUser = game:GetService("VirtualUser")
local Workspace = game:GetService("Workspace")
local player = Players.LocalPlayer
if not player then return end
local afkProtectionEnabled = false
local afkProtectionConnection = player.Idled:Connect(function()
    if not afkProtectionEnabled then return end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new(0, 0))
    end)
end)
local CFG = {
    Farm = false,
    AutoEat = false,
    AutoSkipAfterSell = true,
    UseMappedSkipRemote = true,
}
local running, lastMap = true, ""
local grabEatPhase = "grab"
local nextGrabEatActionAt = 0
local GRAB_DELAY_BASE = 0.02
local POST_GRAB_DELAY_BASE = 0.02
local DELAY_ACCELERATION = 12
local GRAB_DELAY = GRAB_DELAY_BASE / DELAY_ACCELERATION
local POST_GRAB_DELAY = POST_GRAB_DELAY_BASE / DELAY_ACCELERATION
local lastSellAttempt = 0
local wasFull = false
local skipSentForCycle = false
local lastSize = nil
local lastBarProgress = nil
local pendingLandingMap = nil
local landingConfirmedAt = nil
local lastLandingAttempt = 0
local missingActionSince = nil
local missingActionSkipSent = false
local cycleStartedAt = nil
local completedCycleSeconds = 0
local actualTimeSeconds = 0 -- MountEiger-style duration of the most recently completed eat/sell cycle
local noFoodSkipSentForMap = false
local noFoodMapKey = ""
local noFoodSince = nil
local noFoodChunksRoot = nil
local chunksReadySince = nil
local lastFoodScanAt = 0
local lastMissingActionMap = ""
local hiddenMapsEnabled = false
local hiddenMapOriginals = setmetatable({}, {__mode = "k"})
local workspaceMapConnection = nil
local characterTransitionEnabled = false
local transitionBoundCharacter = nil
local transitionDisabledScripts = {}
local characterTransitionConnection = nil
local function setCharacterScriptDisabled(scriptObject, disabled)
    if not scriptObject or not scriptObject:IsA("LocalScript") then return end
    if transitionDisabledScripts[scriptObject] == nil then
        transitionDisabledScripts[scriptObject] = scriptObject.Disabled
    end
    pcall(function()
        scriptObject.Disabled = disabled
    end)
end
local function applyCharacterTransitionToCharacter(char, hum)
    if not characterTransitionEnabled or not char then return end
    if transitionBoundCharacter ~= char then
        transitionBoundCharacter = char
    end
    setCharacterScriptDisabled(char:FindFirstChild("LocalChunkManager"), true)
    setCharacterScriptDisabled(char:FindFirstChild("Animate"), true)
end
local function restoreCharacterTransition()
    characterTransitionEnabled = false
    transitionBoundCharacter = nil
    for scriptObject, wasDisabled in pairs(transitionDisabledScripts) do
        if scriptObject then
            pcall(function()
                scriptObject.Disabled = wasDisabled
            end)
        end
    end
    table.clear(transitionDisabledScripts)
end
local function setCharacterTransition(enabled)
    characterTransitionEnabled = enabled and true or false
    if not characterTransitionEnabled then
        restoreCharacterTransition()
        return
    end
    local char, hum = player.Character, nil
    if char then hum = char:FindFirstChildOfClass("Humanoid") end
    applyCharacterTransitionToCharacter(char, hum)
end
local function norm(v)
    return string.lower(tostring(v or "")):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
end
local worldRootsDetached = false
local detachedWorldRoots = {Map = {}, Chunks = {}}
local latestDetachedMapRoot = nil
local function detachWorldRoot(root)
    if not root or (root.Name ~= "Map" and root.Name ~= "Chunks") then return end
    local bucket = detachedWorldRoots[root.Name]
    for _, saved in ipairs(bucket) do
        if saved == root then return end
    end
    table.clear(bucket)
    table.insert(bucket, root)
    if root.Name == "Map" then latestDetachedMapRoot = root end
    pcall(function() root.Parent = nil end)
end
local function detachCurrentWorldRoots()
    worldRootsDetached = true
    local mapRoot = Workspace:FindFirstChild("Map")
    local chunksRoot = Workspace:FindFirstChild("Chunks")
    if mapRoot then detachWorldRoot(mapRoot) end
    if chunksRoot then detachWorldRoot(chunksRoot) end
end
local function restoreWorldRoots()
    worldRootsDetached = false
    for _, rootName in ipairs({"Map", "Chunks"}) do
        local bucket = detachedWorldRoots[rootName]
        for _, root in ipairs(bucket) do
            if root then
                pcall(function()
                    if root.Parent == nil then root.Parent = Workspace end
                end)
            end
        end
        table.clear(bucket)
    end
    latestDetachedMapRoot = nil
end
local function getMapName()
    local candidates = {}
    local settings = ReplicatedStorage:FindFirstChild("ServerSettings")
    if settings then
        for _, key in ipairs({"MapName", "CurrentMap"}) do
            local obj = settings:FindFirstChild(key)
            if obj then pcall(function() table.insert(candidates, obj.Value) end) end
        end
    end
    local map = Workspace:FindFirstChild("Map") or latestDetachedMapRoot
    if map then
        table.insert(candidates, map.Name)
        local value = map:FindFirstChild("MapName")
        if value and value:IsA("ValueBase") then table.insert(candidates, value.Value) end
    end
    local playerMap = player:FindFirstChild("CurrentMap")
    if playerMap then pcall(function() table.insert(candidates, playerMap.Value) end) end
    for _, value in ipairs(candidates) do
        if norm(value) ~= "" and norm(value) ~= "map" then
            return tostring(value), norm(value)
        end
    end
    return "Unknown", ""
end
local function getParts()
    local char = player.Character
    if not char then return end
    local hum = char:FindFirstChildOfClass("Humanoid")
    local root = char:FindFirstChild("HumanoidRootPart")
    local events = char:FindFirstChild("Events")
    if hum and root then return char, hum, root, events end
end
local FARM_FLOOR_NAME = "dEnzCreator_FarmFloor"
local FARM_FLOOR_SIZE = Vector3.new(2048, 10, 2048)
local FARM_FLOOR_HALF_HEIGHT = FARM_FLOOR_SIZE.Y / 2
local FARM_LANDING_X = 0
local FARM_LANDING_Z = 100
local FARM_SURFACE_SCAN_INTERVAL = 0.20
local FARM_SURFACE_RAY_TOP = 10000
local FARM_SURFACE_RAY_LENGTH = 20000
local farmFloor = nil
local farmSurfaceMapKey = ""
local farmSurfaceTopY = nil
local lastFarmSurfaceScan = 0
local function lockFarmFloor(floor)
    if not floor or not floor:IsA("BasePart") then return nil end
    if floor.Size ~= FARM_FLOOR_SIZE then
        floor.Size = FARM_FLOOR_SIZE
    end
    if not floor.Anchored then floor.Anchored = true end
    if not floor.CanCollide then floor.CanCollide = true end
    if not floor.CanTouch then floor.CanTouch = true end
    if not floor.CanQuery then floor.CanQuery = true end
    return floor
end
local function ensureFarmFloor()
    if farmFloor and farmFloor.Parent == Workspace then
        return lockFarmFloor(farmFloor)
    end
    local existing = Workspace:FindFirstChild(FARM_FLOOR_NAME)
    if existing and existing:IsA("BasePart") then
        farmFloor = existing
        return lockFarmFloor(farmFloor)
    end
    local floor = Instance.new("Part")
    floor.Name = FARM_FLOOR_NAME
    floor.CastShadow = false
    floor.Color = Color3.fromRGB(5, 5, 7)
    floor.Material = Enum.Material.SmoothPlastic
    floor.TopSurface = Enum.SurfaceType.Studs
    floor.BottomSurface = Enum.SurfaceType.Smooth
    floor.Parent = Workspace
    farmFloor = floor
    return lockFarmFloor(farmFloor)
end
local function detectMapSurfaceTopY()
    local mapRoot = Workspace:FindFirstChild("Map")
    if not mapRoot then return nil end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Include
    params.FilterDescendantsInstances = {mapRoot, Workspace.Terrain}
    params.IgnoreWater = true
    local offsets = {
        {0, 0}, {4, 0}, {-4, 0}, {0, 4}, {0, -4},
        {8, 8}, {-8, 8}, {8, -8}, {-8, -8}
    }
    local heights = {}
    for _, offset in ipairs(offsets) do
        local origin = Vector3.new(FARM_LANDING_X + offset[1], FARM_SURFACE_RAY_TOP,
            FARM_LANDING_Z + offset[2])
        local result = Workspace:Raycast(origin,
            Vector3.new(0, -FARM_SURFACE_RAY_LENGTH, 0), params)
        if result and result.Normal.Y >= 0.82 then
            local hit = result.Instance
            local acceptable = hit == Workspace.Terrain
            if hit:IsA("BasePart") then
                acceptable = hit.CanCollide and hit.CanQuery
                    and hit.CFrame.UpVector.Y >= 0.82
                    and hit.Size.X >= 12 and hit.Size.Z >= 12
            end
            if acceptable then table.insert(heights, result.Position.Y) end
        end
    end
    if #heights == 0 then return nil end
    table.sort(heights)
    local middle = math.floor((#heights + 1) / 2)
    if #heights % 2 == 0 then
        return (heights[middle] + heights[middle + 1]) / 2
    end
    return heights[middle]
end
local function positionFarmFloorForMap(mapKey, floor)
    if farmSurfaceMapKey ~= mapKey then
        farmSurfaceMapKey = mapKey
        farmSurfaceTopY = nil
        lastFarmSurfaceScan = 0
    end
    if farmSurfaceTopY ~= nil then return true end
    local now = os.clock()
    if now - lastFarmSurfaceScan < FARM_SURFACE_SCAN_INTERVAL then return false end
    lastFarmSurfaceScan = now
    local mapTopY = detectMapSurfaceTopY()
    if mapTopY == nil then return false end
    farmSurfaceTopY = mapTopY + 0.05
    floor = floor or ensureFarmFloor()
    floor.CFrame = CFrame.new(0, farmSurfaceTopY - FARM_FLOOR_HALF_HEIGHT, 0)
    floor.Anchored = true
    print("[dEnzCreator] Raycast floor matched map surface:", mapKey,
        "topY:", math.floor(farmSurfaceTopY * 100 + 0.5) / 100)
    return true
end
local function removeFarmFloor()
    if farmFloor then
        pcall(function() farmFloor:Destroy() end)
        farmFloor = nil
    end
    farmSurfaceMapKey = ""
    farmSurfaceTopY = nil
    lastFarmSurfaceScan = 0
    local existing = Workspace:FindFirstChild(FARM_FLOOR_NAME)
    if existing then pcall(function() existing:Destroy() end) end
end
local function farmAnchor()
    local char, hum, root = getParts()
    if not char then return false end
    local mapName, key = getMapName()
    local z = FARM_LANDING_Z
    local mapChanged = mapName ~= lastMap
    if mapChanged then
        lastMap = mapName
        pendingLandingMap = mapName
        landingConfirmedAt = nil
        noFoodMapKey = key
        noFoodChunksRoot = nil
        chunksReadySince = nil
        noFoodSince = nil
        noFoodSkipSentForMap = false
        lastFoodScanAt = 0
        lastLandingAttempt = 0
        print("[dEnzCreator] Map transition detected; keeping map Hidden and preparing farm:", mapName)
    end
    local floor = ensureFarmFloor()
    local newSurfaceReady = positionFarmFloorForMap(key, floor)
    if not newSurfaceReady then
        local safeTop = floor.Position.Y + floor.Size.Y / 2
        local safeRootY = safeTop + hum.HipHeight + root.Size.Y / 2 + 0.08
        local p = root.Position
        local horizontalDrift = (Vector3.new(p.X, 0, p.Z)
            - Vector3.new(FARM_LANDING_X, 0, z)).Magnitude
        if horizontalDrift > 2.0 or p.Y < safeRootY - 3.0 or p.Y > safeRootY + 8.0 then
            root.CFrame = CFrame.new(FARM_LANDING_X, safeRootY, z)
            root.AssemblyLinearVelocity = Vector3.zero
            root.AssemblyAngularVelocity = Vector3.zero
            lastLandingAttempt = os.clock()
        end
        return false
    end
    local floorTop = floor.Position.Y + floor.Size.Y / 2
    local targetY = floorTop + hum.HipHeight + root.Size.Y / 2 + 0.08
    local targetCFrame = CFrame.new(FARM_LANDING_X, targetY, z)
    local position = root.Position
    local horizontalDrift = (Vector3.new(position.X, 0, position.Z)
        - Vector3.new(FARM_LANDING_X, 0, z)).Magnitude
    local verticalDrift = math.abs(position.Y - targetY)
    if mapChanged or horizontalDrift > 2.0 or verticalDrift > 0.35 then
        root.CFrame = targetCFrame
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
        pcall(function()
            hum:ChangeState(Enum.HumanoidStateType.GettingUp)
        end)
        lastLandingAttempt = os.clock()
    else
        local velocity = root.AssemblyLinearVelocity
        if math.abs(velocity.Y) > 0.5 then
            root.AssemblyLinearVelocity = Vector3.new(velocity.X, 0, velocity.Z)
        end
        if root.AssemblyAngularVelocity.Magnitude > 0.5 then
            root.AssemblyAngularVelocity = Vector3.zero
        end
    end
    return true
end
local function fire(obj)
    if not obj then return end
    pcall(function()
        if obj:IsA("RemoteEvent") then obj:FireServer()
        elseif obj:IsA("BindableEvent") then obj:Fire() end
    end)
end
local function requestSkip(forceNoEatSkip)
    if (not forceNoEatSkip and not CFG.AutoSkipAfterSell) or not CFG.UseMappedSkipRemote then
        return false
    end
    local folder = ReplicatedStorage:FindFirstChild("Events")
    local remote = folder and folder:FindFirstChild("SetServerSettings")
    if not remote or not remote:IsA("RemoteEvent") then
        warn("[dEnzCreator V3.3.6] SetServerSettings RemoteEvent not found.")
        return false
    end
    local ok, err = pcall(function()
        local args = {{MapTime = -1, Paused = false}}
        remote:FireServer(unpack(args))
    end)
    if ok then
        print("[dEnzCreator V3.3.6] AutoSkip request sent (timer not paused).")
        return true
    end
    warn("[dEnzCreator V3.3.6] AutoSkip error:", err)
    return false
end
local function monitorGrabEatAvailability()
    local char = player.Character
    if not char then return end
    local mapName, key = getMapName()
    if key ~= lastMissingActionMap then
        lastMissingActionMap = key
        missingActionSince = nil
        missingActionSkipSent = false
    end
    local events = char:FindFirstChild("Events")
    local grab = events and events:FindFirstChild("Grab")
    local eat = events and events:FindFirstChild("Eat")
    local ready = grab ~= nil and eat ~= nil
    if ready then
        missingActionSince = nil
        missingActionSkipSent = false
        return
    end
    if not missingActionSince then
        missingActionSince = os.clock()
        return
    end
    if not missingActionSkipSent and os.clock() - missingActionSince >= 3.0 then
        warn("[dEnzCreator V3.3.6] Grab/Eat missing on", mapName,
            "- requesting automatic map skip.")
        missingActionSkipSent = true
        requestSkip()
    end
end
local function getSellBarProgress()
    local pg = player:FindFirstChildOfClass("PlayerGui")
    if not pg then return nil end
    local label
    for _, obj in ipairs(pg:GetDescendants()) do
        if (obj:IsA("TextLabel") or obj:IsA("TextButton")) then
            if norm(obj.Text):find("klik untuk menjual", 1, true) then
                label = obj
                break
            end
        end
    end
    if not label then return nil end
    local labelY = label.AbsolutePosition.Y + label.AbsoluteSize.Y / 2
    local ancestor = label.Parent
    for _ = 1, 7 do
        if not ancestor then break end
        if ancestor:IsA("GuiObject") and ancestor.AbsoluteSize.X >= 250 then
            local trackWidth = ancestor.AbsoluteSize.X
            local bestRatio = nil
            for _, obj in ipairs(ancestor:GetDescendants()) do
                if obj:IsA("GuiObject") and obj.Visible
                    and obj.AbsoluteSize.X >= 80 and obj.AbsoluteSize.Y >= 8 then
                    local centerY = obj.AbsolutePosition.Y + obj.AbsoluteSize.Y / 2
                    local nearBar = math.abs(centerY - labelY) <= 90
                    local c = obj.BackgroundColor3
                    local green = c.G > c.R * 1.15 and c.G > c.B * 1.08
                    if nearBar and green then
                        local ratio = math.clamp(obj.AbsoluteSize.X / trackWidth, 0, 1)
                        if not bestRatio or ratio > bestRatio then
                            bestRatio = ratio
                        end
                    end
                end
            end
            if bestRatio then
                return bestRatio
            end
        end
        ancestor = ancestor.Parent
    end
    return nil
end
local function getCapacityState(char)
    local sizeObj = char and char:FindFirstChild("Size")
    local upgrades = player:FindFirstChild("Upgrades")
    local maxObj = upgrades and upgrades:FindFirstChild("MaxSize")
    local size = sizeObj and tonumber(sizeObj.Value) or nil
    local maxSize = maxObj and tonumber(maxObj.Value) or nil
    local numericFull = size ~= nil and maxSize ~= nil and maxSize > 0
        and size >= maxSize
    return size, maxSize, numericFull
end
local function sendAutoSell(events)
    local sell = events and events:FindFirstChild("Sell")
    if not sell then
        warn("[dEnzCreator V3.3.6] Character.Events.Sell not found.")
        return false
    end
    if not sell:IsA("RemoteEvent") then
        warn("[dEnzCreator V3.3.6] Sell exists but is not a RemoteEvent:", sell.ClassName)
        return false
    end
    local ok, err = pcall(function()
        sell:FireServer()
    end)
    if not ok then
        warn("[dEnzCreator V3.3.6] AutoSell error:", err)
        return false
    end
    print("[dEnzCreator V3.3.6] AutoSell request sent; waiting for sale confirmation.")
    return true
end
local NO_FOOD_CONFIRM_SECONDS = 3.0
local NO_FOOD_SCAN_INTERVAL = 0.35
local function getActiveChunksRoot()
    local live = Workspace:FindFirstChild("Chunks")
    if live then return live end
    if worldRootsDetached then
        local bucket = detachedWorldRoots.Chunks
        return bucket and bucket[#bucket] or nil
    end
    return nil
end
local lootCoinsCandyEnabled = false

-- MountEiger Loot Cube + Candy + Ornaments collector.
-- Each target set registers existing Workspace descendants and newly added objects.
-- Candy and local-player-owned Ornaments count only after a touched item leaves Workspace.
local LOOT_SCAN_DELAY = 0.35
local LOOT_TOUCH_COOLDOWN = 0.8
local lastCubeLootScanAt = 0
local lastCandyLootScanAt = 0
local lootTouchWarned = false
local cubeLootTargets = {}
local candyLootTargets = {}
local cubeLootLastTouch = setmetatable({}, {__mode = "k"})
local candyLootLastTouch = setmetatable({}, {__mode = "k"})
local pendingCandyPickup = setmetatable({}, {__mode = "k"})
-- Keep Ornaments state inside the existing Candy state table. This avoids
-- adding more top-level locals to the already large main chunk.
pendingCandyPickup.ornamentsTargets = {}
pendingCandyPickup.ornamentsLastTouch = setmetatable({}, {__mode = "k"})
pendingCandyPickup.ornamentsPending = setmetatable({}, {__mode = "k"})
pendingCandyPickup.ornamentsLastScanAt = 0
pendingCandyPickup.ornamentsEarnedTotal = 0
local lootAddedConnection
local lootRemovingConnection
local candyEarnedTotal = 0
local farmCycleTotal = 0

local function isCubeLoot(obj)
    return obj and obj:IsA("BasePart") and obj.Name == "Cube"
end

local function isCandyLoot(obj)
    return obj and obj:IsA("BasePart") and obj.Name == "Candy"
end

local function registerLoot(obj)
    if isCubeLoot(obj) then
        cubeLootTargets[obj] = true
    elseif isCandyLoot(obj) then
        candyLootTargets[obj] = true
    elseif obj and obj:IsA("BasePart") and obj.Name == "Ornament" then
        pendingCandyPickup.ornamentsTargets[obj] = true
    end
end

local function unregisterLoot(obj)
    if cubeLootTargets[obj] then
        cubeLootTargets[obj] = nil
        cubeLootLastTouch[obj] = nil
    end

    if candyLootTargets[obj] then
        candyLootTargets[obj] = nil
        candyLootLastTouch[obj] = nil
        if pendingCandyPickup[obj] then
            pendingCandyPickup[obj] = nil
            candyEarnedTotal = candyEarnedTotal + 1
        end
    end

    if pendingCandyPickup.ornamentsTargets[obj] then
        pendingCandyPickup.ornamentsTargets[obj] = nil
        pendingCandyPickup.ornamentsLastTouch[obj] = nil
        if pendingCandyPickup.ornamentsPending[obj] then
            pendingCandyPickup.ornamentsPending[obj] = nil
            pendingCandyPickup.ornamentsEarnedTotal = pendingCandyPickup.ornamentsEarnedTotal + 1
        end
    end
end

for _, obj in ipairs(Workspace:GetDescendants()) do
    registerLoot(obj)
end
lootAddedConnection = Workspace.DescendantAdded:Connect(registerLoot)
lootRemovingConnection = Workspace.DescendantRemoving:Connect(unregisterLoot)

local function canCollectLoot(item, expectedName)
    if not item or not item:IsA("BasePart") or not item.Parent
        or item.Name ~= expectedName then
        return false
    end

    -- Collect detected loot regardless of who owns it.
    -- Owner and TimeLeft do not filter Cube, Candy, or Ornament targets.
    return true
end

local function lootCoinsCandyStep()
    if not lootCoinsCandyEnabled then return end

    local now = os.clock()
    local char = player.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not root then return end

    if type(firetouchinterest) ~= "function" then
        if not lootTouchWarned then
            lootTouchWarned = true
            warn("[dEnzCreator] Loot Cube & Candy requires firetouchinterest support in the executor.")
        end
        return
    end

    -- Cube collector: global Workspace registry, matching MountEiger.
    if now - lastCubeLootScanAt >= LOOT_SCAN_DELAY then
        lastCubeLootScanAt = now
        for item in pairs(cubeLootTargets) do
            if item.Parent and canCollectLoot(item, "Cube") then
                local previous = cubeLootLastTouch[item] or 0
                if now - previous >= LOOT_TOUCH_COOLDOWN then
                    cubeLootLastTouch[item] = now
                    pcall(function()
                        firetouchinterest(root, item, 0)
                        firetouchinterest(root, item, 1)
                    end)
                end
            elseif not item.Parent then
                unregisterLoot(item)
            end
        end
    end

    -- Candy collector remains independent so its counter is not mixed with Cube.
    if now - lastCandyLootScanAt >= LOOT_SCAN_DELAY then
        lastCandyLootScanAt = now
        for item in pairs(candyLootTargets) do
            if item.Parent and canCollectLoot(item, "Candy") then
                local previous = candyLootLastTouch[item] or 0
                if now - previous >= LOOT_TOUCH_COOLDOWN then
                    candyLootLastTouch[item] = now
                    local touched = pcall(function()
                        firetouchinterest(root, item, 0)
                        firetouchinterest(root, item, 1)
                    end)
                    if touched then
                        pendingCandyPickup[item] = true
                    end
                end
            elseif not item.Parent then
                unregisterLoot(item)
            end
        end
    end

    -- Ornament: only touch and count items explicitly owned by the local player.
    -- Keep the same touch/cooldown/removal confirmation pattern as Candy.
    if now - pendingCandyPickup.ornamentsLastScanAt >= LOOT_SCAN_DELAY then
        pendingCandyPickup.ornamentsLastScanAt = now
        for item in pairs(pendingCandyPickup.ornamentsTargets) do
            local owner = item and item:FindFirstChild("Owner")
            local ownerValue = owner and owner.Value
            local isLocalOwner = ownerValue == player.Name
                or (typeof(ownerValue) == "Instance" and ownerValue.Name == player.Name)

            if item.Parent and canCollectLoot(item, "Ornament") and isLocalOwner then
                local previous = pendingCandyPickup.ornamentsLastTouch[item] or 0
                if now - previous >= LOOT_TOUCH_COOLDOWN then
                    pendingCandyPickup.ornamentsLastTouch[item] = now
                    local touched = pcall(function()
                        firetouchinterest(root, item, 0)
                        firetouchinterest(root, item, 1)
                    end)
                    if touched then
                        pendingCandyPickup.ornamentsPending[item] = true
                    end
                end
            elseif not item.Parent then
                unregisterLoot(item)
            end
        end
    end
end
local function findNearbyFood(root)
    local chunks = getActiveChunksRoot()
    if not chunks then
        return nil -- nil means map/chunks are not ready; do not start/count timer
    end
    local ok, descendants = pcall(function() return chunks:GetDescendants() end)
    if not ok then return nil end
    for _, obj in ipairs(descendants) do
        if obj:IsA("BasePart") and obj.Parent and obj:IsDescendantOf(chunks) then
            return true
        end
    end
    return false
end
local function monitorLandingEatProgress(hum, root)
    local chunks = getActiveChunksRoot()
    if not chunks then
        noFoodSince = nil
        noFoodChunksRoot = nil
        chunksReadySince = nil
        landingConfirmedAt = nil
        return false
    end
    local mapName, key = getMapName()
    local identity = key ~= "" and ("map:" .. key) or chunks
    local changed = false
    if typeof(identity) == "Instance" then
        changed = noFoodChunksRoot ~= identity
    else
        changed = noFoodMapKey ~= identity
    end
    if changed then
        noFoodMapKey = typeof(identity) == "string" and identity or ""
        noFoodChunksRoot = typeof(identity) == "Instance" and identity or chunks
        chunksReadySince = os.clock()
        noFoodSince = nil
        landingConfirmedAt = nil
        noFoodSkipSentForMap = false
        lastFoodScanAt = 0
        pendingLandingMap = mapName
        print("[dEnzCreator] AutoSkip: Chunks/map changed; waiting for stable map:", mapName)
        return false
    end
    if noFoodSkipSentForMap then
        return false
    end
    local now = os.clock()
    if not chunksReadySince then
        chunksReadySince = now
        return false
    end
    if now - chunksReadySince < 1.5 then
        return false
    end
    if now - lastFoodScanAt < NO_FOOD_SCAN_INTERVAL then
        return false
    end
    lastFoodScanAt = now
    local foodState = findNearbyFood(root)
    if foodState == nil then
        noFoodSince = nil
        return false
    elseif foodState then
        noFoodSince = nil
        pendingLandingMap = nil
        return false
    end
    if not noFoodSince then
        noFoodSince = now
        print("[dEnzCreator] AutoSkip: no food detected; starting 3-second timer:", mapName)
        return false
    end
    if now - noFoodSince >= NO_FOOD_CONFIRM_SECONDS then
        if requestSkip(true) then
            noFoodSkipSentForMap = true
            pendingLandingMap = nil
            warn("[dEnzCreator] AutoSkip: map empty for 3 seconds; skip request sent:", mapName)
        else
            noFoodSince = now
            warn("[dEnzCreator] AutoSkip: request failed; retrying after 3 seconds:", mapName)
        end
    end
    return false
end
local GRAB_ANIMATION_SPEED = 5.0
local EAT_ANIMATION_SPEED = 5.0
local function accelerateActionAnimations(hum)
    if not hum then return end
    local ok, tracks = pcall(function()
        return hum:GetPlayingAnimationTracks()
    end)
    if not ok or type(tracks) ~= "table" then return end
    for _, track in ipairs(tracks) do
        local trackName = string.lower(tostring(track.Name or ""))
        local speed = nil
        if trackName:find("grab", 1, true) then
            speed = GRAB_ANIMATION_SPEED
        elseif trackName:find("eat", 1, true) then
            speed = EAT_ANIMATION_SPEED
        end
        if speed then
            pcall(function()
                track:AdjustSpeed(speed)
            end)
        end
    end
end
local function farmStep()
    local char, hum, root, events = getParts()
    if not char then return end
    applyCharacterTransitionToCharacter(char, hum)
    local surfaceReady = farmAnchor()
    if surfaceReady and CFG.Farm then
        detachCurrentWorldRoots()
    end
    accelerateActionAnimations(hum)
    monitorLandingEatProgress(hum, root)
    if events then
        local now = os.clock()
        local grabEvent = events:FindFirstChild("Grab")
        local eatEvent = events:FindFirstChild("Eat")
        if grabEvent and eatEvent and now >= nextGrabEatActionAt then
            if grabEatPhase == "grab" then
                fire(grabEvent)
                grabEatPhase = "eat"
                nextGrabEatActionAt = now + POST_GRAB_DELAY
            else
                if cycleStartedAt == nil then
                    cycleStartedAt = now
                    completedCycleSeconds = 0
                    print("[dEnzCreator] Season Time started: first Eat action.")
                end
                fire(eatEvent)
                grabEatPhase = "grab"
                nextGrabEatActionAt = now + GRAB_DELAY
            end
        end
    end
    local size, maxSize, numericFull = getCapacityState(char)
    local previousBarProgress = lastBarProgress
    local barProgress = getSellBarProgress()
    lastBarProgress = barProgress
    local full
    local barFull = barProgress ~= nil and barProgress >= 0.985
    if size ~= nil and maxSize ~= nil and maxSize > 0 then
        full = numericFull or (barFull and size >= maxSize * 0.97)
    else
        full = barFull
    end
    if full then
        if not wasFull then
            wasFull = true
            skipSentForCycle = false
            lastSellAttempt = os.clock()
            sendAutoSell(events)
            skipSentForCycle = requestSkip()
            print("[dEnzCreator] FULL detected | Sell sent, then Skip sent with no added delay.")
        elseif os.clock() - lastSellAttempt >= 1.75 then
            lastSellAttempt = os.clock()
            sendAutoSell(events)
        end
    end
    local sizeDropAfterFull = size ~= nil and maxSize ~= nil and lastSize ~= nil
        and lastSize >= maxSize * 0.90 and size < lastSize * 0.50
    local sizeReset = size ~= nil and maxSize ~= nil and size <= maxSize * 0.05
        and lastSize ~= nil and lastSize > size
    local barDropAfterFull = barProgress ~= nil and previousBarProgress ~= nil
        and previousBarProgress >= 0.985 and barProgress < 0.90
    local saleConfirmed = sizeDropAfterFull or sizeReset or barDropAfterFull
    if saleConfirmed then
        if cycleStartedAt ~= nil or wasFull then
            farmCycleTotal = farmCycleTotal + 1
            print("[dEnzCreator] Farm Cycle completed:", farmCycleTotal)
        end
        if cycleStartedAt ~= nil then
            completedCycleSeconds = math.max(0, os.clock() - cycleStartedAt)
            actualTimeSeconds = completedCycleSeconds
            cycleStartedAt = nil
            print("[dEnzCreator] Season Time stopped and saved: sale/reset confirmed (AutoSell or manual Sell).")
        end
        if wasFull then
            print("[dEnzCreator V3.3.6] Sale/reset detected; requesting AutoSkip.")
            if not skipSentForCycle then
                skipSentForCycle = requestSkip()
            end
        end
        wasFull = false
        lastSellAttempt = 0
        print("[dEnzCreator] Sale/reset detected; next Season Time will start on the next Eat action.")
    end
    if size ~= nil then
        lastSize = size
    end
end

-- Independent Auto Eat mode: normal map/character state, Grab/Eat only.
-- It deliberately does NOT anchor/teleport the player, hide/detach map roots,
-- apply the AutoFarm character transition, or create the AutoFarm floor.
-- AutoFarm owns the complete farm cycle; this worker idles while AutoFarm runs
-- to prevent duplicate Grab/Eat remote calls.
local autoEatPhase = "grab"
local nextAutoEatActionAt = 0

local modeGlitchEnabled = false
-- Standalone Mode Glitch engine.
-- Remote paths are taken from the supplied ETW source:
-- player.Character.Events.{Grab,Eat,Throw}

-- Match TESTPACK's configured animation and action gaps.
local MODE_GLITCH_ANIMATION_SPEED = 10
local MODE_GLITCH_AFTER_GRAB_GAP = 0.5 -- Grab -> Eat 1
local MODE_GLITCH_EAT_GAP = 0.25      -- Eat 1 -> Eat 2
local MODE_GLITCH_THROW_GAP = 0.25    -- Eat 2 -> Throw
local MODE_GLITCH_AFTER_THROW_GAP = 0.2 -- restored to previous faster timing
local MODE_GLITCH_TELEPORT_MIN_DELAY = 4.0 -- randomized delay after Throw
local MODE_GLITCH_TELEPORT_MAX_DELAY = 5.0
local MODE_GLITCH_TELEPORT_SETTLE_GAP = 0.2 -- brief settle after teleport before next Grab

-- Teleport is queued after Throw, then executed only at a safe cycle boundary.
-- Its delay is randomized from 4.0 to 5.0 seconds. All destinations stay inside a fixed 360-degree circle.
local MODE_GLITCH_TELEPORT_RADIUS = 15 -- radius 15 studs = diameter 30 studs
local MODE_GLITCH_TELEPORT_ATTEMPTS = 96 -- roughly one full clockwise orbit of 1-stud steps
local MODE_GLITCH_TELEPORT_STEP = 1 -- arc distance between successive orbit points (studs)
local MODE_GLITCH_TELEPORT_DROP_PER_LAP = 2 -- lower the next lap by 2 studs
-- Orbit state: clockwise around the fixed center, then descend 2 studs per full lap.
local modeGlitchOrbitAngle = 0
local modeGlitchOrbitLap = 0
local modeGlitchOrbitBaseY = nil

local modeGlitchPhase = "grab"
local modeGlitchNextActionAt = 0
local modeGlitchNextTeleportAt = 0
local modeGlitchTeleportPending = false
local modeGlitchTeleportCenter = nil -- refreshed when the active map changes
local modeGlitchMapKey = nil
local modeGlitchMapRootRef = nil
local modeGlitchChunksRootRef = nil
local MODE_GLITCH_TELEPORT_RETRY_GAP = 1.0
local modeGlitchWarned = {}

local function setGlitchStatus(message)
    print("[dEnzCreator Mode Glitch] " .. tostring(message))
end

local function modeGlitchWarnOnce(key, message)
    if modeGlitchWarned[key] then return end
    modeGlitchWarned[key] = true
    warn("[dEnzCreator Mode Glitch] " .. message)
    setGlitchStatus(message)
end

local function getModeGlitchParts()
    local character = player.Character
    if not character then return nil end
    local humanoid = character:FindFirstChildOfClass("Humanoid")
    local events = character:FindFirstChild("Events")
    if not humanoid or humanoid.Health <= 0 or not events then return nil end

    local grab = events:FindFirstChild("Grab")
    local eat = events:FindFirstChild("Eat")
    local throw = events:FindFirstChild("Throw")
    return character, humanoid, grab, eat, throw
end

local function modeGlitchFire(remote, actionLabel, remoteName)
    remoteName = remoteName or actionLabel
    if not remote then
        modeGlitchWarnOnce("missing_" .. remoteName, "Character.Events." .. remoteName .. " was not found. Cycle paused; toggle OFF and ON to retry.")
        return false
    end
    if not remote:IsA("RemoteEvent") then
        modeGlitchWarnOnce("type_" .. remoteName, remoteName .. " is not a RemoteEvent (" .. remote.ClassName .. "). Cycle paused; toggle OFF and ON to retry.")
        return false
    end
    local ok, err = pcall(function()
        remote:FireServer()
    end)
    if not ok then
        warn("[dEnzCreator Mode Glitch] " .. actionLabel .. " FireServer failed: " .. tostring(err))
        setGlitchStatus(actionLabel .. " failed to send")
        return false
    end
    print("[dEnzCreator Mode Glitch] " .. actionLabel .. " sent (local invocation).")
    setGlitchStatus(actionLabel .. " sent")
    return true
end

local function modeGlitchAdjustAnimations(humanoid)
    local ok, tracks = pcall(function()
        return humanoid:GetPlayingAnimationTracks()
    end)
    if not ok then return end

    for _, track in ipairs(tracks) do
        local name = string.lower(tostring(track.Name or ""))
        if name:find("grab", 1, true) or name:find("eat", 1, true)
            or name:find("throw", 1, true) then
            pcall(function()
                track:AdjustSpeed(MODE_GLITCH_ANIMATION_SPEED)
            end)
        end
    end
end

local function modeGlitchClockwiseTeleport(character, humanoid, root, center)
    if not character or not humanoid or not root or not center then return false end

    local rayParams = RaycastParams.new()
    rayParams.FilterType = Enum.RaycastFilterType.Exclude
    rayParams.FilterDescendantsInstances = { character }
    rayParams.IgnoreWater = true
    -- Ask the raycaster to prefer physically collidable geometry, not visual-only props.
    rayParams.RespectCanCollide = true

    local overlapParams = OverlapParams.new()
    overlapParams.FilterType = Enum.RaycastFilterType.Exclude
    overlapParams.FilterDescendantsInstances = { character }
    overlapParams.RespectCanCollide = true

    local standingOffset = humanoid.HipHeight + (root.Size.Y * 0.5) + 0.35
    local bodyHeight = math.max(4.5, humanoid.HipHeight * 2 + root.Size.Y + 0.5)
    local clearanceSize = Vector3.new(root.Size.X + 0.8, bodyHeight, root.Size.Z + 0.8)
    local maxRadius = MODE_GLITCH_TELEPORT_RADIUS

    -- Walk the circumference in a clockwise sequence. One teleport advances
    -- approximately 1 stud along the 15-stud orbit; invalid spots are skipped
    -- only by continuing forward around the same direction.
    local angleStep = MODE_GLITCH_TELEPORT_STEP / maxRadius

    for attempt = 1, MODE_GLITCH_TELEPORT_ATTEMPTS do
        local previousAngle = modeGlitchOrbitAngle
        modeGlitchOrbitAngle = (modeGlitchOrbitAngle + angleStep) % (math.pi * 2)
        if modeGlitchOrbitAngle < previousAngle and modeGlitchOrbitBaseY then
            modeGlitchOrbitLap = modeGlitchOrbitLap + 1
        end
        -- Roblox top-view coordinates: increasing this angle moves clockwise.
        local offset = Vector3.new(
            math.cos(modeGlitchOrbitAngle) * maxRadius,
            0,
            math.sin(modeGlitchOrbitAngle) * maxRadius
        )
        local sampleXZ = center + offset

        local targetY = nil
        if modeGlitchOrbitLap > 0 and modeGlitchOrbitBaseY then
            targetY = modeGlitchOrbitBaseY - (MODE_GLITCH_TELEPORT_DROP_PER_LAP * modeGlitchOrbitLap)
        end

        -- First lap may select elevated building floors. On later laps, start
        -- just above the requested lower level so surfaces above that level
        -- are not selected again.
        local rayOriginY = targetY and (targetY + 0.5) or (center.Y + 500)
        local rayDepth = targetY and 1000 or 1000
        local probe = Vector3.new(sampleXZ.X, rayOriginY, sampleXZ.Z)
        local hit = Workspace:Raycast(probe, Vector3.new(0, -rayDepth, 0), rayParams)

        if hit and hit.Normal.Y >= 0.45 then
            local hitPart = hit.Instance
            local walkableSurface = hitPart == Workspace.Terrain
                or (hitPart:IsA("BasePart") and hitPart.CanCollide)

            if walkableSurface then
                local destination = hit.Position + Vector3.new(0, standingOffset, 0)
                local horizontalFromCenter = Vector3.new(
                    destination.X - center.X,
                    0,
                    destination.Z - center.Z
                ).Magnitude

                if horizontalFromCenter <= maxRadius + 0.1 then
                    local clearanceCenter = hit.Position + Vector3.new(0, 0.15 + bodyHeight * 0.5, 0)
                    local overlaps = Workspace:GetPartBoundsInBox(
                        CFrame.new(clearanceCenter),
                        clearanceSize,
                        overlapParams
                    )

                    if #overlaps == 0 then
                        local targetCFrame = CFrame.new(destination) * root.CFrame.Rotation
                        local ok = pcall(function()
                            character:PivotTo(targetCFrame)
                        end)

                        if ok then
                            if not modeGlitchOrbitBaseY then
                                modeGlitchOrbitBaseY = destination.Y
                            end
                            setGlitchStatus(string.format(
                                "Orbit CW %.1f/15 stud | putaran %d",
                                horizontalFromCenter,
                                modeGlitchOrbitLap + 1
                            ))
                            return true
                        end
                    end
                end
            end
        end
    end

    setGlitchStatus("Teleport cancelled - no floor found within the orbit radius")
    return false
end

local function modeGlitchStep()
    if not modeGlitchEnabled then return end

    local ok, err = pcall(function()
        local character, humanoid, grab, eat, throw = getModeGlitchParts()
        if not character then
            modeGlitchWarnOnce("character", "Character/Events are not ready; waiting.")
            return
        end

        modeGlitchAdjustAnimations(humanoid)
        local root = character:FindFirstChild("HumanoidRootPart")
        local now = os.clock()
        if not root then return end

        -- Detect map transitions even when Roblox does not respawn the character.
        -- Include both the reported map key and live Map/Chunks instances because
        -- some transitions replace world roots without changing the character.
        local mapName, mapKey = getMapName()
        local mapRoot = Workspace:FindFirstChild("Map")
        local chunksRoot = Workspace:FindFirstChild("Chunks")
        local currentMapKey = mapKey ~= "" and mapKey or string.lower(tostring(mapName))

        local mapChanged = modeGlitchMapKey ~= nil and (
            currentMapKey ~= modeGlitchMapKey
            or mapRoot ~= modeGlitchMapRootRef
            or chunksRoot ~= modeGlitchChunksRootRef
        )

        if mapChanged then
            modeGlitchTeleportCenter = root.Position
            modeGlitchOrbitAngle = 0
            modeGlitchOrbitLap = 0
            modeGlitchOrbitBaseY = nil
            modeGlitchTeleportPending = true
            local delayMs = math.random(
                math.floor(MODE_GLITCH_TELEPORT_MIN_DELAY * 100),
                math.floor(MODE_GLITCH_TELEPORT_MAX_DELAY * 100)
            )
            modeGlitchNextTeleportAt = now + delayMs / 100
            setGlitchStatus("New map: orbit center updated; teleport scheduled")
        end
        modeGlitchMapKey = currentMapKey
        modeGlitchMapRootRef = mapRoot
        modeGlitchChunksRootRef = chunksRoot

        if now < modeGlitchNextActionAt then return end

        -- Teleport may only happen at the boundary before a new Grab.
        -- If its timer expires during Eat/Throw, it waits until the next safe boundary.
        if modeGlitchPhase == "grab" and modeGlitchTeleportPending
            and now >= modeGlitchNextTeleportAt and now >= modeGlitchNextActionAt then
            if root and modeGlitchClockwiseTeleport(character, humanoid, root, modeGlitchTeleportCenter) then
                modeGlitchTeleportPending = false
                modeGlitchNextActionAt = now + MODE_GLITCH_TELEPORT_SETTLE_GAP
                return
            else
                -- Keep the request queued and retry after a short cooldown.
                -- A failed floor probe must not permanently disable teleport.
                modeGlitchTeleportPending = true
                modeGlitchNextTeleportAt = now + MODE_GLITCH_TELEPORT_RETRY_GAP
            end
        end

        -- Satu fase diproses pada setiap Heartbeat yang memenuhi jadwal.
        if modeGlitchPhase == "grab" then
            if modeGlitchFire(grab, "Grab") then
                modeGlitchPhase = "eat1"
                modeGlitchNextActionAt = now + MODE_GLITCH_AFTER_GRAB_GAP
            end
        elseif modeGlitchPhase == "eat1" then
            if modeGlitchFire(eat, "Eat 1", "Eat") then
                modeGlitchPhase = "eat2"
                modeGlitchNextActionAt = now + MODE_GLITCH_EAT_GAP
            end
        elseif modeGlitchPhase == "eat2" then
            if modeGlitchFire(eat, "Eat 2", "Eat") then
                modeGlitchPhase = "throw"
                modeGlitchNextActionAt = now + MODE_GLITCH_THROW_GAP
            end
        elseif modeGlitchPhase == "throw" then
            if modeGlitchFire(throw, "Throw") then
                modeGlitchPhase = "grab"
                modeGlitchNextActionAt = now + MODE_GLITCH_AFTER_THROW_GAP
                if not modeGlitchTeleportPending then
                    modeGlitchTeleportPending = true
                    local delayMs = math.random(
                        math.floor(MODE_GLITCH_TELEPORT_MIN_DELAY * 100),
                        math.floor(MODE_GLITCH_TELEPORT_MAX_DELAY * 100)
                    )
                    modeGlitchNextTeleportAt = now + delayMs / 100
                end
            end
        end
    end)

    if not ok then
        warn("[dEnzCreator Mode Glitch] Step error: " .. tostring(err))
        setGlitchStatus("ERROR - check the log")
    end
end


local function startModeGlitchEngine()
    local character = player.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    modeGlitchTeleportCenter = root and root.Position or nil
    local mapName, mapKey = getMapName()
    modeGlitchMapKey = mapKey ~= "" and mapKey or string.lower(tostring(mapName))
    modeGlitchMapRootRef = Workspace:FindFirstChild("Map")
    modeGlitchChunksRootRef = Workspace:FindFirstChild("Chunks")
    modeGlitchOrbitAngle = 0
    modeGlitchOrbitLap = 0
    modeGlitchOrbitBaseY = nil
    modeGlitchPhase = "grab"
    modeGlitchNextActionAt = 0
    modeGlitchNextTeleportAt = 0
    modeGlitchTeleportPending = false
    modeGlitchWarned = {}
    setGlitchStatus("ON - Orbit CW 1 stud / turun 2 per putaran")
end

local function stopModeGlitchEngine()
    modeGlitchPhase = "grab"
    modeGlitchNextActionAt = 0
    modeGlitchTeleportPending = false
    modeGlitchNextTeleportAt = 0
    modeGlitchTeleportCenter = nil
    modeGlitchMapKey = nil
    modeGlitchMapRootRef = nil
    modeGlitchChunksRootRef = nil
    modeGlitchOrbitAngle = 0
    modeGlitchOrbitLap = 0
    modeGlitchOrbitBaseY = nil
    setGlitchStatus("OFF")
end

local function setModeGlitchEnabled(enabled)
    modeGlitchEnabled = enabled == true
    if modeGlitchEnabled then
        if CFG.Farm then
            warn("[dEnzCreator Mode Glitch] Auto Farm is active; Glitch Mode is waiting for Auto Farm to turn OFF.")
        end
        startModeGlitchEngine()
    else
        stopModeGlitchEngine()
    end
end

local modeGlitchCharacterConnection = player.CharacterAdded:Connect(function()
    if modeGlitchEnabled then
        task.wait(0.5)
        if modeGlitchEnabled then
            startModeGlitchEngine()
        end
    end
end)


-- Independent Auto Eat remains the original one-bite Grab/Eat helper.
-- It stays inactive while AutoFarm or Glitch Mode owns the action cycle.
local function autoEatStep()
    if not CFG.AutoEat or CFG.Farm or modeGlitchEnabled then return end
    local char, hum, root, events = getParts()
    if not char or not events then return end

    accelerateActionAnimations(hum)
    local grabEvent = events:FindFirstChild("Grab")
    local eatEvent = events:FindFirstChild("Eat")
    local now = os.clock()
    if not grabEvent or not eatEvent or now < nextAutoEatActionAt then return end

    if autoEatPhase == "grab" then
        fire(grabEvent)
        autoEatPhase = "eat"
        nextAutoEatActionAt = now + POST_GRAB_DELAY
    else
        fire(eatEvent)
        autoEatPhase = "grab"
        nextAutoEatActionAt = now + GRAB_DELAY
    end
end

-- ===== MountEiger Emotes module (integrated; source logic retained) =====
local actionPackEnabled = false
local actionPackGeneration = 0
local actionPackGui = nil
local actionPackConnections = {}
local actionPackInputConnection = nil
local function disconnectActionPack()
    actionPackEnabled = false
    actionPackGeneration += 1
    local ContextActionService = game:GetService("ContextActionService")
    pcall(function() ContextActionService:UnbindCoreAction("Emote Menu") end)
    if actionPackInputConnection then
        pcall(function() actionPackInputConnection:Disconnect() end)
        actionPackInputConnection = nil
    end
    for _, connection in ipairs(actionPackConnections) do
        if connection and connection.Connected then
            pcall(function() connection:Disconnect() end)
        end
    end
    table.clear(actionPackConnections)
    if actionPackGui then
        pcall(function() actionPackGui:Destroy() end)
        actionPackGui = nil
    else
        pcall(function()
            local old = game:GetService("CoreGui"):FindFirstChild("Emotes")
            if old then old:Destroy() end
        end)
    end
end

local function loadCustomEmotes()
    if actionPackEnabled then return end
    disconnectActionPack()
    actionPackEnabled = true
    actionPackGeneration += 1
    local thisGeneration = actionPackGeneration
    game:GetService("StarterGui"):SetCore("SendNotification", {
        Title = "Wait!",
        Text = "Please Wait, it just loading the button",
        Duration = 15
    })
    task.wait(0.15)
    if not actionPackEnabled or thisGeneration ~= actionPackGeneration then return end
    local ContextActionService = game:GetService("ContextActionService")
    local HttpService = game:GetService("HttpService")
    local GuiService = game:GetService("GuiService")
    local CoreGui = game:GetService("CoreGui")
    local MarketplaceService = game:GetService("MarketplaceService")
    local Players = game:GetService("Players")
    local StarterGui = game:GetService("StarterGui")
    local UserInputService = game:GetService("UserInputService")
    local LoadedEmotes, Emotes = {}, {}
    local FavoriteOff = "rbxassetid://10651060677"
    local FavoriteOn = "rbxassetid://10651061109"
    local FavoritedEmotes = {}
    local ScreenGui = Instance.new("ScreenGui")
    ScreenGui.Name = "Emotes"
    ScreenGui.DisplayOrder = 2
    ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    ScreenGui.Enabled = true
    actionPackGui = ScreenGui
    local BackFrame = Instance.new("Frame")
    BackFrame.Size = UDim2.new(0.9, 0, 0.5, 0)
    BackFrame.AnchorPoint = Vector2.new(0.5, 0.5)
    BackFrame.Position = UDim2.new(0.5, 0, 0.5, 0)
    BackFrame.SizeConstraint = Enum.SizeConstraint.RelativeYY
    BackFrame.BackgroundTransparency = 1
    BackFrame.BorderSizePixel = 0
    BackFrame.Parent = ScreenGui
    local Open = Instance.new("TextButton")
    Open.Name = "Open"
    Open.Parent = ScreenGui
    Open.Draggable = true
    Open.Size = UDim2.new(0.05, 0, 0.114, 0)
    Open.Position = UDim2.new(0.05, 0, 0.25, 0)
    Open.Text = "Close"
    Open.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
    Open.TextColor3 = Color3.fromRGB(255, 255, 255)
    Open.TextScaled = true
    Open.TextSize = 20
    Open.Visible = true
    Open.BackgroundTransparency = 0.5
    local UICorner = Instance.new("UICorner")
    UICorner.Name = "UICorner"
    UICorner.Parent = Open
    UICorner.CornerRadius = UDim.new(1, 0)
    Open.MouseButton1Up:Connect(function()
        if Open.Text == "Open" then
            Open.Text = "Close"
            BackFrame.Visible = true
        elseif Open.Text == "Close" then
            Open.Text = "Open"
            BackFrame.Visible = false
        end
    end)
    local EmoteName = Instance.new("TextLabel")
    EmoteName.Name = "EmoteName"
    EmoteName.TextScaled = true
    EmoteName.AnchorPoint = Vector2.new(0.5, 0.5)
    EmoteName.Position = UDim2.new(-0.1, 0, 0.5, 0)
    EmoteName.Size = UDim2.new(0.2, 0, 0.2, 0)
    EmoteName.SizeConstraint = Enum.SizeConstraint.RelativeYY
    EmoteName.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
    EmoteName.TextColor3 = Color3.new(1, 1, 1)
    EmoteName.BorderSizePixel = 0
    EmoteName.Parent = BackFrame
    local Corner = Instance.new("UICorner")
    Corner.Parent = EmoteName
    local Loading = Instance.new("TextLabel", BackFrame)
    Loading.AnchorPoint = Vector2.new(0.5, 0.5)
    Loading.Text = "Loading.."
    Loading.TextColor3 = Color3.new(1, 1, 1)
    Loading.BackgroundColor3 = Color3.new(0, 0, 0)
    Loading.TextScaled = true
    Loading.BackgroundTransparency = 0.5
    Loading.Size = UDim2.fromScale(0.2, 0.1)
    Loading.Position = UDim2.fromScale(0.5, 0.2)
    Corner:Clone().Parent = Loading
    local Frame = Instance.new("ScrollingFrame")
    Frame.Size = UDim2.new(1, 0, 1, 0)
    Frame.CanvasSize = UDim2.new(0, 0, 0, 0)
    Frame.AutomaticCanvasSize = Enum.AutomaticSize.Y
    Frame.ScrollingDirection = Enum.ScrollingDirection.Y
    Frame.AnchorPoint = Vector2.new(0.5, 0.5)
    Frame.Position = UDim2.new(0.5, 0, 0.5, 0)
    Frame.BackgroundTransparency = 1
    Frame.ScrollBarThickness = 5
    Frame.BorderSizePixel = 0
    Frame.Parent = BackFrame
    Frame.MouseLeave:Connect(function()
        EmoteName.Text = "Select an Emote"
    end)
    local Grid = Instance.new("UIGridLayout")
    Grid.CellSize = UDim2.new(0.105, 0, 0, 0)
    Grid.CellPadding = UDim2.new(0.006, 0, 0.006, 0)
    Grid.SortOrder = Enum.SortOrder.LayoutOrder
    Grid.Parent = Frame
    local FavoritesFrame = Instance.new("Frame")
    FavoritesFrame.Visible = false
    FavoritesFrame.BorderSizePixel = 0
    FavoritesFrame.Position = UDim2.new(1, 5, -0.125, 0)
    FavoritesFrame.Size = UDim2.new(0.2, 0, 0, 0)
    FavoritesFrame.AutomaticSize = Enum.AutomaticSize.Y
    FavoritesFrame.BackgroundTransparency = 1
    Corner:Clone().Parent = FavoritesFrame
    FavoritesFrame.Parent = BackFrame
    local FavoritesList = Instance.new("UIListLayout")
    FavoritesList.Padding = UDim.new(0.02, 0)
    FavoritesList.HorizontalAlignment = Enum.HorizontalAlignment.Center
    FavoritesList.VerticalAlignment = Enum.VerticalAlignment.Top
    FavoritesList.SortOrder = Enum.SortOrder.LayoutOrder
    FavoritesList.Parent = FavoritesFrame
    local function ToggleFavorites()
        local showFavorites = not FavoritesFrame.Visible
        FavoritesFrame.Visible = showFavorites
        Open.Text = "Open"
        for _, button in pairs(Frame:GetChildren()) do
            if button:IsA("ImageButton") and button.Name ~= "Random" then
                local emoteId = tonumber(button.Name)
                local isFavorited = emoteId and table.find(FavoritedEmotes, emoteId)
                button.Visible = not showFavorites or isFavorited
            end
        end
    end
    local FavoritesButton = Instance.new("TextButton")
    FavoritesButton.BorderSizePixel = 0
    FavoritesButton.AnchorPoint = Vector2.new(0.5, 0.5)
    FavoritesButton.Position = UDim2.new(0.925, -5, -0.075, 0)
    FavoritesButton.Size = UDim2.new(0.15, 0, 0.1, 0)
    FavoritesButton.TextScaled = true
    FavoritesButton.TextColor3 = Color3.new(1, 1, 1)
    FavoritesButton.BackgroundColor3 = Color3.new(0, 0, 0)
    FavoritesButton.BackgroundTransparency = 0.3
    FavoritesButton.Text = "Favorites"
    FavoritesButton.Parent = BackFrame
    Corner:Clone().Parent = FavoritesButton
    FavoritesButton.MouseButton1Click:Connect(ToggleFavorites)
    local CloseButton = Instance.new("TextButton")
    CloseButton.BorderSizePixel = 0
    CloseButton.AnchorPoint = Vector2.new(0.5, 0.5)
    CloseButton.Position = UDim2.new(0.075, 0, -0.075, 0)
    CloseButton.Size = UDim2.new(0.15, 0, 0.1, 0)
    CloseButton.TextScaled = true
    CloseButton.TextColor3 = Color3.new(1, 1, 1)
    CloseButton.BackgroundColor3 = Color3.new(0.5, 0, 0)
    CloseButton.BackgroundTransparency = 0.3
    CloseButton.Text = "Close"
    CloseButton.Parent = BackFrame
    Corner:Clone().Parent = CloseButton
    CloseButton.MouseButton1Click:Connect(function()
        disconnectActionPack()
    end)
    local SearchBar = Instance.new("TextBox")
    SearchBar.BorderSizePixel = 0
    SearchBar.AnchorPoint = Vector2.new(0.5, 0.5)
    SearchBar.Position = UDim2.new(0.5, 0, -0.075, 0)
    SearchBar.Size = UDim2.new(0.55, 0, 0.1, 0)
    SearchBar.TextScaled = true
    SearchBar.PlaceholderText = "Search"
    SearchBar.TextColor3 = Color3.new(1, 1, 1)
    SearchBar.BackgroundColor3 = Color3.new(0, 0, 0)
    SearchBar.BackgroundTransparency = 0.3
    SearchBar.Parent = BackFrame
    Corner:Clone().Parent = SearchBar
    SearchBar:GetPropertyChangedSignal("Text"):Connect(function()
        local text = SearchBar.Text:lower()
        local buttons = Frame:GetChildren()
        if text ~= text:sub(1, 50) then
            SearchBar.Text = SearchBar.Text:sub(1, 50)
            text = SearchBar.Text:lower()
        end
        for _, button in pairs(buttons) do
            if button:IsA("GuiButton") then
                local name = button:GetAttribute("name")
                if name then
                    if text == "" or name:lower():match(text) then
                        button.Visible = true
                    else
                        button.Visible = false
                    end
                end
            end
        end
    end)
    local function openEmotesMenu(name, state, input)
        if state == Enum.UserInputState.Begin then
            BackFrame.Visible = not BackFrame.Visible
            Open.Text = "Open"
        end
    end
    ContextActionService:BindCoreActionAtPriority(
        "Emote Menu",
        openEmotesMenu,
        true,
        2001,
        Enum.KeyCode.Comma
    )
    table.insert(actionPackConnections, ScreenGui:GetPropertyChangedSignal("Enabled"):Connect(function()
        if BackFrame.Visible == false then
            EmoteName.Text = "Select an Emote"
            SearchBar.Text = ""
            GuiService:SetEmotesMenuOpen(false)
            actionPackInputConnection = UserInputService.InputBegan:Connect(function(input, processed)
                if not processed and input.UserInputType == Enum.UserInputType.MouseButton1 then
                    BackFrame.Visible = false
                    Open.Text = "Open"
                end
            end)
        else
            if actionPackInputConnection then
                actionPackInputConnection:Disconnect()
                actionPackInputConnection = nil
            end
        end
    end))
    table.insert(actionPackConnections, GuiService.EmotesMenuOpenChanged:Connect(function(isOpen)
        if isOpen then
            BackFrame.Visible = false
            Open.Text = "Open"
        end
    end))
    table.insert(actionPackConnections, GuiService.MenuOpened:Connect(function()
        BackFrame.Visible = false
        Open.Text = "Open"
    end))
    if not game:IsLoaded() then
        game.Loaded:Wait()
    end
    if not actionPackEnabled or thisGeneration ~= actionPackGeneration then
        pcall(function() ScreenGui:Destroy() end)
        return
    end
    local SynV3 = syn and DrawingImmediate
    if (not is_sirhurt_closure) and (not SynV3) and (syn and syn.protect_gui) then
        syn.protect_gui(ScreenGui)
        ScreenGui.Parent = CoreGui
    elseif get_hidden_gui or gethui then
        local hiddenUI = get_hidden_gui or gethui
        ScreenGui.Parent = hiddenUI()
    else
        ScreenGui.Parent = CoreGui
    end
    local function SendNotification(title, text)
        if syn and syn.toast_notification then
            syn.toast_notification({
                Type = ToastType.Error,
                Title = title,
                Content = text
            })
        else
            StarterGui:SetCore("SendNotification", {
                Title = title,
                Text = text
            })
        end
    end
    local LocalPlayer = Players.LocalPlayer
    local function PlayEmote(name, id)
        BackFrame.Visible = false
        Open.Text = "Open"
        SearchBar.Text = ""
        local Character = LocalPlayer.Character
        if not Character then return end
        local Humanoid = Character:FindFirstChildOfClass("Humanoid")
        local Description = Humanoid and Humanoid:FindFirstChildOfClass("HumanoidDescription")
        if not Description then
            SendNotification("Error", "HumanoidDescription not found")
            return
        end
        if Humanoid.RigType ~= Enum.HumanoidRigType.R6 then
            local success, err = pcall(function()
                Humanoid:PlayEmoteAndGetAnimTrackById(id)
            end)
            if not success then
                local addSuccess, addErr = pcall(function()
                    Description:AddEmote(name, id)
                    Humanoid:PlayEmoteAndGetAnimTrackById(id)
                end)
                if not addSuccess then
                    SendNotification("Error", "Failed to play emote: " .. tostring(addErr))
                end
            end
        else
            SendNotification("r6? lol", "you gotta be r15 dude")
        end
    end
    local function WaitForChildOfClass(parent, class)
        local child = parent:FindFirstChildOfClass(class)
        while not child or child.ClassName ~= class do
            child = parent.ChildAdded:Wait()
        end
        return child
    end
    local function addEmote(name, id, price, date)
        local months = {
            Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6,
            Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11, Dec = 12
        }
        local function dateToUnix(d)
            local mon, day, year = d:match("(%a+)%s+(%d+),%s*(%d+)")
            if not mon or not day or not year then return os.time() end
            return os.time({
                year = tonumber(year),
                month = months[mon],
                day = tonumber(day),
                hour = 0,
                min = 0,
                sec = 0
            })
        end
        table.insert(Emotes, {
            name = name,
            id = id,
            icon = "rbxthumb://type=Asset&id=" .. id .. "&w=150&h=150",
            price = price or 0,
            lastupdated = dateToUnix(date),
            sort = {}
        })
    end
addEmote("PARROT PARTY DANCE", 121067808279598, 39, "Aug 08, 2025")
addEmote("stretch-like-this", 126017588998166, 39, "Aug 08, 2025")
addEmote("High-Bird-Flight-SMOOTH-READ-DESC", 106894076202843, 39, "Aug 08, 2025")
addEmote("Cry-For-Me-OG", 98263064912190, 39, "Aug 08, 2025")
addEmote("BEST-Chinese-Military-Dance-Pose", 131258378669186, 39, "Aug 08, 2025")
addEmote("Zero-Two-Dance-V2", 95385842020103, 39, "Aug 08, 2025")
addEmote("I-Want-Money", 89114994401113, 39, "Aug 08, 2025")
addEmote("Reze-Dance-Iris-Out", 91032553512904, 39, "Aug 08, 2025")
addEmote("Nya-San", 118688124889191, 39, "Aug 08, 2025")
addEmote("Chinese-Dance-Da-Koto-Nai-BEST", 104539498095025, 39, "Aug 08, 2025")
addEmote("Caramelldansen-Caramell-Kawaii-Dance", 97847706148165, 39, "Aug 08, 2025")
addEmote("Jumping-Spider-Emote", 111427367473754, 39, "Aug 08, 2025")
addEmote("Hornets-Spider-Dance", 74716792202343, 39, "Aug 08, 2025")
addEmote("Cat-Nap", 105016815489641, 39, "Aug 08, 2025")
addEmote("Cute-Sit", 72947568152049, 39, "Aug 08, 2025")
addEmote("cutest-sitting-kitty-idle-pose", 137700239155449, 39, "Aug 08, 2025")
addEmote("Big-Guy-Ice-Spice-x-Spongebob", 107708114415320, 39, "Aug 08, 2025")
addEmote("Pumpkin-King", 105381637724646, 39, "Aug 08, 2025")
addEmote("Ghost-Floating", 75911227509248, 39, "Aug 08, 2025")
addEmote("Kid-tantrum", 121911959295081, 39, "Aug 08, 2025")
addEmote("Peter-Griffins-Death-Pose", 99005087791705, 39, "Aug 08, 2025")
addEmote("intrusive-awkward-wave", 85665834724929, 39, "Aug 08, 2025")
addEmote("Lush-Life", 82727664018494, 39, "Aug 08, 2025")
addEmote("BEST-Its-Gangnam-Style", 104142334418357, 39, "Aug 08, 2025")
addEmote("Casual-Sitting", 113039466758343, 39, "Aug 08, 2025")
addEmote("Cute-Feet-Kicking", 78224683906191, 39, "Aug 08, 2025")
addEmote("pain-and-suffering", 93195109588878, 39, "Aug 08, 2025")
addEmote("hip-sway", 80963950541052, 39, "Aug 08, 2025")
addEmote("Bouncy-Cute-Girl-Anime-Idle", 74193679388896, 39, "Aug 08, 2025")
addEmote("Neck-Roll", 93641632427451, 39, "Aug 08, 2025")
addEmote("cute-sitting-with-legs-out", 139076155588413, 39, "Aug 08, 2025")
addEmote("Bubbly-Sit", 112758073578333, 39, "Aug 08, 2025")
addEmote("MM2-Fake-Dead", 132384701706046, 39, "Aug 08, 2025")
addEmote("Tall-Scary-Creature", 79216795769647, 39, "Aug 08, 2025")
addEmote("Wigglepillar-exe", 73276701013534, 39, "Aug 08, 2025")
addEmote("Relax-Flying-Anime-Floating-Emote", 131950236025472, 39, "Aug 08, 2025")
addEmote("Cute-Kawaii-Posing", 94064805002669, 39, "Aug 08, 2025")
addEmote("Cat-Girl-Cute-Sit", 80706795731202, 39, "Aug 08, 2025")
addEmote("MM2-Fake-Dead-2", 95407766746448, 39, "Aug 08, 2025")
addEmote("Sit-Pose-Forward", 118492862930593, 39, "Aug 08, 2025")
addEmote("Just-be-competent", 124041369408613, 39, "Aug 08, 2025")
addEmote("BEST-Nightmail-jig-crossing-the-border-dance", 136328385086605, 39, "Aug 08, 2025")
addEmote("SHAKE-THAT-THANG", 83128545542582, 39, "Aug 08, 2025")
addEmote("Tornado", 82995540773684, 39, "Aug 08, 2025")
addEmote("WOOF-BARK-WOOF", 88859617281337, 39, "Aug 08, 2025")
addEmote("disco-spin", 93818150150183, 39, "Aug 08, 2025")
addEmote("Be-Tall-Skinwalker-Dog", 81694095869045, 39, "Aug 08, 2025")
addEmote("invisible-me", 94292601332790, 39, "Aug 08, 2025")
addEmote("Swaying-Sit", 120565455646158, 39, "Aug 08, 2025")
addEmote("Floating-Sit", 83475540437708, 39, "Aug 08, 2025")
addEmote("Basketball-Head", 107282826166809, 39, "Aug 08, 2025")
addEmote("Feeling-Cute", 112540347880956, 39, "Aug 08, 2025")
addEmote("Jumpstyle-dance", 133248139921782, 39, "Aug 08, 2025")
addEmote("cute-shy-withdrawn-sit", 81204065393762, 39, "Aug 08, 2025")
addEmote("Car-Pose-Tokyo-Lean", 118859160373597, 39, "Aug 08, 2025")
addEmote("MEGA-POOP-SNIFF-AURA", 82904146092287, 39, "Aug 08, 2025")
addEmote("Helicopter", 140547238892659, 39, "Aug 08, 2025")
addEmote("Accurate-Admin-Fly", 97830214926142, 39, "Aug 08, 2025")
addEmote("Floating-in-Love", 97164262994588, 39, "Aug 08, 2025")
addEmote("Endless-Aura-Floating", 106708015414624, 39, "Aug 08, 2025")
addEmote("Nonchalant-Sit", 85092320680319, 39, "Aug 08, 2025")
addEmote("Get-Sturdy", 127480853388432, 39, "Aug 08, 2025")
addEmote("Floating-Upside-Down", 95999178112240, 39, "Aug 08, 2025")
addEmote("DARE-Gorillaz", 136648387080677, 39, "Aug 08, 2025")
addEmote("Wall-Aura-Farm-Pose", 118853736905967, 39, "Aug 08, 2025")
addEmote("TV-Time-Dance", 75017857395637, 39, "Aug 08, 2025")
addEmote("cute-dancy-dance", 83917238288783, 39, "Aug 08, 2025")
addEmote("Emperor-Of-The-Auraverse-Aura", 133594786690861, 39, "Aug 08, 2025")
addEmote("Flying-Superhero-Emote", 71574925787532, 39, "Aug 08, 2025")
addEmote("Realy-strange-Hornets-Spider", 114530046828576, 39, "Aug 08, 2025")
addEmote("Springtrapped-Face-Animated", 125974779288821, 39, "Aug 08, 2025")
addEmote("MM2-Fake-Dead-3", 79297779614324, 39, "Aug 08, 2025")
addEmote("Original-Gangnam-Style", 116468071022853, 39, "Aug 08, 2025")
addEmote("Hakari-Dance", 122147154162464, 39, "Aug 08, 2025")
addEmote("Cute-Bouncy-Hip-Shake-Dance", 87963462118126, 39, "Aug 08, 2025")
addEmote("Take-The-L", 82405492529515, 39, "Aug 08, 2025")
addEmote("R6-Otsukare-Summer", 82461557511288, 39, "Aug 08, 2025")
addEmote("Sukuna-Aura-Farming", 73532860571147, 39, "Aug 08, 2025")
addEmote("Party-Rocker", 96443347889042, 39, "Aug 08, 2025")
addEmote("Vampire-Pose", 113919169704818, 39, "Aug 08, 2025")
addEmote("Make-You-Mine", 97092824850945, 39, "Aug 08, 2025")
addEmote("Gojo-Floating-Pose-The-Honored-One", 103040723950430, 39, "Aug 08, 2025")
addEmote("Possessed-Glitcher", 106370760824973, 39, "Aug 08, 2025")
addEmote("Cute-Sit", 90244178386698, 39, "Aug 08, 2025")
addEmote("KATSEYE-GNARLY", 133685484220846, 39, "Aug 08, 2025")
addEmote("Yungblud-Happier-Jump", 15610015346, 39, "Aug 08, 2025")
addEmote("Floating", 70615023659736, 39, "Aug 08, 2025")
addEmote("MJ-P-Y-T-Pretty-Young-Thing", 137234266130963, 39, "Aug 08, 2025")
addEmote("Obby-Emote", 76394392186917, 39, "Aug 08, 2025")
addEmote("Effortless-Aura-Pose", 101573394483995, 39, "Aug 08, 2025")
addEmote("Demon-Slayer-Douma-Sit", 96606489351695, 39, "Aug 08, 2025")
addEmote("Michael-Myers-Bounce", 99068367180942, 39, "Aug 08, 2025")
addEmote("curiously-cute-sitting-pose", 76261461321661, 39, "Aug 08, 2025")
addEmote("Spiderman-Hang", 108635834286627, 39, "Aug 08, 2025")
addEmote("Sonic-Adventure-Profile-Pose", 104721659176603, 39, "Aug 08, 2025")
addEmote("Floating-Idle-animation", 117134539591727, 39, "Aug 08, 2025")
addEmote("e-fly", 93511411593120, 39, "Aug 08, 2025")
addEmote("Fairy-sit-floating-anime-girl-pose", 132152702263080, 39, "Aug 08, 2025")
addEmote("MASSIVE-POOP", 83417429144154, 39, "Aug 08, 2025")
addEmote("cute-halloween-magical-witch-idle-pose", 96252923654843, 39, "Aug 08, 2025")
addEmote("Godly-Aura-fly-pose-idle", 76361248833307, 39, "Aug 08, 2025")
addEmote("Floating", 139058906415119, 39, "Aug 08, 2025")
addEmote("MM2-Fake-Dead-Pose", 83548980186247, 39, "Aug 08, 2025")
addEmote("Michael-Myers-Goofy-Shake-Dance", 120627499048953, 39, "Aug 08, 2025")
addEmote("Race-Car", 121936817462716, 39, "Aug 08, 2025")
addEmote("Sweet-Fluffy-Bunny", 96134340818599, 39, "Aug 08, 2025")
addEmote("Stylish-Floating", 88425531063616, 39, "Aug 08, 2025")
addEmote("Ironmouse-Cry-For-Me", 118394958773258, 39, "Aug 08, 2025")
addEmote("Choso", 119042829278898, 39, "Aug 08, 2025")
addEmote("The-Mimic-SPOOKY-SCARY-HALLOWEEN", 71350324794436, 39, "Aug 08, 2025")
addEmote("Cute-kawaii-girly-idle-Profile-pose", 138515241510970, 39, "Aug 08, 2025")
addEmote("Furry-Running", 127131085046464, 39, "Aug 08, 2025")
addEmote("RiRiRi-Happy-Halloween", 98464793617142, 39, "Aug 08, 2025")
addEmote("Hear-Me-Now", 133307355099075, 39, "Aug 08, 2025")
addEmote("Around-the-Head", 114502615688717, 39, "Aug 08, 2025")
addEmote("Trip-Out", 101289807932349, 39, "Aug 08, 2025")
addEmote("kawaii-whimsy-airplane-profile-pose", 122803615354190, 39, "Aug 08, 2025")
addEmote("Take-The-L", 73593666217037, 39, "Aug 08, 2025")
addEmote("Needy-Cartwheel-Split", 91490872407594, 39, "Aug 08, 2025")
addEmote("Hakari-Dance-V2", 77666131363559, 39, "Aug 08, 2025")
addEmote("TYLA-Chanel-Kpop-Trendy-Dance", 80341701361363, 39, "Aug 08, 2025")
addEmote("Courtly-bow", 72613272882226, 39, "Aug 08, 2025")
addEmote("cute-floating-headless-head-aura-emote", 98728517497209, 39, "Aug 08, 2025")
addEmote("SHAKE-THAT-SILLY-THANG", 101532601304772, 39, "Aug 08, 2025")
addEmote("Sit", 132738611207490, 39, "Aug 08, 2025")
addEmote("Reze-Dance-HQ", 87471384477488, 39, "Aug 08, 2025")
addEmote("Sad-Depressed-Crying-Sit-Sitting", 95339652051393, 39, "Aug 08, 2025")
addEmote("Sturdy-Dance-Ice-Spice-CHEAP", 72333659132786, 39, "Aug 08, 2025")
addEmote("Internet-Girl-Katseye-Eat-Zucchini", 120642998230445, 39, "Aug 08, 2025")
addEmote("Sturdy-R6", 92335786854446, 39, "Aug 08, 2025")
addEmote("SpiderMan-Original", 130987133773478, 39, "Aug 08, 2025")
addEmote("Korean-Greeting-Annyeong", 135719167611495, 39, "Aug 08, 2025")
addEmote("Charming-Cute-Look-Pose", 101275066718933, 39, "Aug 08, 2025")
addEmote("Pangya-Dance", 89439360145889, 39, "Aug 08, 2025")
addEmote("Spice-On-Floor", 126837474178236, 39, "Aug 08, 2025")
addEmote("Kawaii-Bouncy-Anime-Girl-Dance", 130855166586798, 39, "Aug 08, 2025")
addEmote("Sukuna-Aura-Farming-Pose", 134893423132417, 39, "Aug 08, 2025")
addEmote("FF-Push-Up", 73630423562709, 39, "Aug 08, 2025")
addEmote("Asian-Squat", 87939646671209, 39, "Aug 08, 2025")
addEmote("Fling-emote-V2", 123929740439299, 39, "Aug 08, 2025")
addEmote("Baby-Queen-Bouncy-Twirl", 14353423348, 39, "Aug 08, 2025")
addEmote("KATSEYE-Gabriela-Megan", 98012296914799, 39, "Aug 08, 2025")
addEmote("Flying-Pose-Emote", 97130179011866, 39, "Aug 08, 2025")
addEmote("unnamed", 4849502101, 39, "Aug 08, 2025")
addEmote("Stranger-Things-Vecna-Kill-Emote", 80981189893654, 39, "Aug 08, 2025")
addEmote("OG-Ishowspeed-Shake-Dance", 138386881919239, 39, "Aug 08, 2025")
addEmote("Hear-Me-Now", 98466571496349, 39, "Aug 08, 2025")
addEmote("Da-Hood-Stomp", 92237689732858, 39, "Aug 08, 2025")
addEmote("Ya-Ya-Ying-Dance", 130850357238599, 39, "Aug 08, 2025")
addEmote("Sweet-Hug-Pose-V2-MATCHING", 79076692213299, 39, "Aug 08, 2025")
addEmote("baby-boo-dance", 78428722915978, 39, "Aug 08, 2025")
addEmote("I-came-to-GROOVE-A-peanut-butter-house-410", 85913265750993, 39, "Aug 08, 2025")
addEmote("Honor-Knight-Kneel-Dark-Souls", 89198573930777, 39, "Aug 08, 2025")
addEmote("Cut-Water-Summer-Dance", 71825767065274, 39, "Aug 08, 2025")
addEmote("griddy", 129149402922241, 39, "Aug 08, 2025")
addEmote("adorable-dolly-pose", 89104845724058, 39, "Aug 08, 2025")
addEmote("Lets-Get-Sturdy", 119341017234649, 39, "Aug 08, 2025")
addEmote("La-Detone-Dance", 103768845612667, 39, "Aug 08, 2025")
addEmote("Blue-Top-Rock", 101572357319427, 39, "Aug 08, 2025")
addEmote("BEST-Dougie-Everybody-Loves-Me", 114756515400742, 39, "Aug 08, 2025")
addEmote("Cute-Pretty-Girly-Girl-Fierce-Slay-Idle-Pose", 135853357333509, 39, "Aug 08, 2025")
addEmote("The-coolest-standing-pose-in-the-world", 110330632237517, 39, "Aug 08, 2025")
addEmote("Spice-Jersey-Bounce", 126529053628312, 39, "Aug 08, 2025")
addEmote("Needy-Stretch", 130329103860361, 39, "Aug 08, 2025")
addEmote("Hear-Me-Now", 113116746603315, 39, "Aug 08, 2025")
addEmote("Will-has-power-STRANGER-THINGS-5", 93772541546815, 39, "Aug 08, 2025")
addEmote("Michael-Myers-Bounce-NEW-VERSION", 139749659598065, 39, "Aug 08, 2025")
addEmote("Relax-Coin-Flip", 128000234046934, 39, "Aug 08, 2025")
addEmote("NO-HANDS", 95664256018756, 39, "Aug 08, 2025")
addEmote("Hype-Boy-NewJeans", 105324347192111, 39, "Aug 08, 2025")
addEmote("beautiful-dance", 104077918384157, 39, "Aug 08, 2025")
addEmote("AY-MI-GATITO-DANCE-cheap", 88373786916619, 39, "Aug 08, 2025")
addEmote("Street-Glide", 137284968787523, 39, "Aug 08, 2025")
addEmote("Heavy-Sword-Stance", 109863797124787, 39, "Aug 08, 2025")
addEmote("Hey-Ya-Move", 104338766814874, 39, "Aug 08, 2025")
addEmote("zesty-sturdy", 117229339270317, 39, "Aug 08, 2025")
addEmote("headless-koblox-kind-of", 110170230382247, 39, "Aug 08, 2025")
addEmote("Money-Hop-Switch", 134222090358172, 39, "Aug 08, 2025")
addEmote("Goku-SSJ-Rage", 73708713364616, 39, "Aug 08, 2025")
addEmote("Brazilian-Funk-Footwork", 88693910954718, 39, "Aug 08, 2025")
addEmote("Kawaii-Groove", 94792423330715, 39, "Aug 08, 2025")
addEmote("Vecna-Stranger-Things-Fly-Animation-Emote-Bone", 90555063826230, 39, "Aug 08, 2025")
addEmote("GNARLY-DANCEBREAK-KATSEYE", 92036309063784, 39, "Aug 08, 2025")
addEmote("Zombie-Run-Lag", 100868777466223, 39, "Aug 08, 2025")
addEmote("Spice-Keep-Bouncing", 121347449465835, 39, "Aug 08, 2025")
addEmote("A-Rose", 91739079549341, 39, "Aug 08, 2025")
addEmote("adidas-aura-farm", 93031389900156, 39, "Aug 08, 2025")
addEmote("Street-Flow-Bounce", 91773089278851, 39, "Aug 08, 2025")
addEmote("Wally-Speedster-Run", 133948663586698, 39, "Aug 08, 2025")
addEmote("Jabba-Switchway", 103538719480738, 39, "Aug 08, 2025")
addEmote("Michael-Myers-Shake", 114873215991554, 39, "Aug 08, 2025")
addEmote("Vem-Ca-N-nem-roblox-dance", 107356594223985, 39, "Aug 08, 2025")
addEmote("Slow-Dembow", 73236219340808, 39, "Aug 08, 2025")
addEmote("Smooth-Rizz-Rose", 83362314681140, 39, "Aug 08, 2025")
addEmote("Jamal-Dance", 72213123467340, 39, "Aug 08, 2025")
addEmote("unnamed", 3360692915, 39, "Aug 08, 2025")
addEmote("unnamed", 3360689775, 39, "Aug 08, 2025")
addEmote("unnamed", 5915779043, 39, "Aug 08, 2025")
addEmote("Popular", 71302743123422, 39, "Aug 08, 2025")
addEmote("Raiden-Punching-Armstrong-Loop", 115203580644128, 39, "Aug 08, 2025")
addEmote("silly-jumping-dog-dance", 119411579938196, 39, "Aug 08, 2025")
addEmote("Feral-Hip-Sway", 117752311882154, 39, "Aug 08, 2025")
addEmote("Brazillian-Vibe", 112528616743393, 39, "Aug 08, 2025")
addEmote("Spicy-Flow-Vibes", 124212021234700, 39, "Aug 08, 2025")
addEmote("OG-BADDIE-BOUNCE", 116938844814178, 39, "Aug 08, 2025")
addEmote("Kissy-Roblox-Profile-Pose", 73398162799786, 39, "Aug 08, 2025")
addEmote("baddie", 125699260461610, 39, "Aug 08, 2025")
addEmote("Dance-All-Night", 97139559228653, 39, "Aug 08, 2025")
addEmote("Trip-Out", 75483681450871, 39, "Aug 08, 2025")
addEmote("Big-Hand-Wave", 105209959441169, 39, "Aug 08, 2025")
addEmote("Sweet-Hug-Pose-V1-MATCHING", 100597438247721, 39, "Aug 08, 2025")
addEmote("Orange-Justice", 110064349530772, 39, "Aug 08, 2025")
addEmote("BEST-Invisiblity", 130371895389423, 39, "Aug 08, 2025")
addEmote("Spice-Spotlight", 123516494450935, 39, "Aug 08, 2025")
addEmote("Stranger-Things-Vecna-Power-Draw", 90431837142164, 39, "Aug 08, 2025")
addEmote("OG-bunny-party-dance", 104922087218459, 39, "Aug 08, 2025")
addEmote("Hug", 88712283515515, 39, "Aug 08, 2025")
addEmote("Baby-Queen-Face-Frame", 14353421343, 39, "Aug 08, 2025")
addEmote("silly-jumping-spider-dance", 89157328525577, 39, "Aug 08, 2025")
addEmote("Jumpstyle-Dance", 89614983665331, 39, "Aug 08, 2025")
addEmote("Gangnam-style", 80923445784018, 39, "Aug 08, 2025")
addEmote("Speed-Mirage", 108946079729323, 39, "Aug 08, 2025")
addEmote("Fake-Lag-Disconnect-TROLL", 97523498583729, 39, "Aug 08, 2025")
addEmote("unnamed", 3576686446, 39, "Aug 08, 2025")
addEmote("unnamed", 3576968026, 39, "Aug 08, 2025")
addEmote("Sturdy-NYC-Dance", 122687759897103, 39, "Aug 08, 2025")
addEmote("Spider-Man-Hanging-2", 139402543978841, 39, "Aug 08, 2025")
addEmote("Russian-Dance", 74608751145756, 39, "Aug 08, 2025")
addEmote("z-sturdy-actual-original", 120702604995324, 39, "Aug 08, 2025")
addEmote("Diva-Aura", 118846519181951, 39, "Aug 08, 2025")
addEmote("ORIGINAL-Electro-Shuffle", 140499299581464, 39, "Aug 08, 2025")
addEmote("I-Like-It-Stray-kids", 84540347604763, 39, "Aug 08, 2025")
addEmote("No-Hands", 106472603343742, 39, "Aug 08, 2025")
addEmote("Spice-N-Slide", 103814076459025, 39, "Aug 08, 2025")
addEmote("Sit", 101743582461626, 39, "Aug 08, 2025")
addEmote("cute-ponpon-dance-og", 114462336086965, 39, "Aug 08, 2025")
addEmote("unnamed", 3360686498, 39, "Aug 08, 2025")
addEmote("Jamals-Passinho-TikTok-dance", 75125571025711, 39, "Aug 08, 2025")
addEmote("Relaxed-Sit", 111231236978253, 39, "Aug 08, 2025")
addEmote("Dougie", 93675237485386, 39, "Aug 08, 2025")
addEmote("Exotic-APEX-Emote-Sols-RNG", 106674068664046, 39, "Aug 08, 2025")
addEmote("Trendy-Nicki-Leg-Pose", 92846015938931, 39, "Aug 08, 2025")
addEmote("apple-store-girl-do-you-want-me", 86591723458333, 39, "Aug 08, 2025")
addEmote("Dance-If-Youre-The-Best-Dia-Delicia-Dance", 117033010486869, 39, "Aug 08, 2025")
addEmote("Moon-Walk", 79127989560307, 39, "Aug 08, 2025")
addEmote("unnamed", 3576823880, 39, "Aug 08, 2025")
addEmote("Spice-Floor-Call", 103399717097173, 39, "Aug 08, 2025")
addEmote("cute-n-timid-idle-profile-pose", 110252467018810, 39, "Aug 08, 2025")
addEmote("KATSEYE-Debut", 134531479515970, 39, "Aug 08, 2025")
addEmote("For-Eman", 86748908374413, 39, "Aug 08, 2025")
addEmote("Red-Carpet-Walk-Fortnite", 108683274449989, 39, "Aug 08, 2025")
addEmote("unnamed", 5104377791, 39, "Aug 08, 2025")
addEmote("KATSEYE-Gabriela", 115661091136535, 39, "Aug 08, 2025")
addEmote("unnamed", 5230661597, 39, "Aug 08, 2025")
addEmote("Victory-Dance", 77727141076962, 39, "Aug 08, 2025")
addEmote("Scary-tall-creature-transformation", 93875137466223, 39, "Aug 08, 2025")
addEmote("67-Emote-Meme", 85409308399700, 39, "Aug 08, 2025")
addEmote("Nope-Finger-emote", 77206866044608, 39, "Aug 08, 2025")
addEmote("feelin-myself-sway", 74941409284905, 39, "Aug 08, 2025")
addEmote("Coffin-Walkout", 117302755748327, 39, "Aug 08, 2025")
addEmote("Scene-Profile-Idle-Pose-Y2K", 125386993330077, 39, "Aug 08, 2025")
addEmote("SpiderMan-Hanging-Pose-Original", 110511723808460, 39, "Aug 08, 2025")
addEmote("Hear-Me-Now-Emote", 91110020647774, 39, "Aug 08, 2025")
addEmote("L-Dance", 114846964045392, 39, "Aug 08, 2025")
addEmote("SUIIIIII", 72049728640815, 39, "Aug 08, 2025")
addEmote("Stray-Kids-Do-It", 95256633886548, 39, "Aug 08, 2025")
addEmote("NewJeans-ETA", 94694691436126, 39, "Aug 08, 2025")
addEmote("Making-Faces", 89535391366809, 39, "Aug 08, 2025")
addEmote("e-dance2", 124072098165199, 39, "Aug 08, 2025")
addEmote("Springlock-animation", 132844034228766, 39, "Aug 08, 2025")
addEmote("Default-Dance-OG", 80877772569772, 39, "Aug 08, 2025")
addEmote("AURA-FARM-YN-Wall-Lean", 71556328869803, 39, "Aug 08, 2025")
addEmote("The-Tylil-Dance-Kai-Cenat-Dance", 107010273569673, 39, "Aug 08, 2025")
addEmote("Elton-John-Heart-Skip", 122501033570482, 39, "Aug 08, 2025")
addEmote("Get-The-Money-Flipping", 73264759706085, 39, "Aug 08, 2025")
addEmote("Vecna-Kill-from-Stranger-Things", 117380845844824, 39, "Aug 08, 2025")
addEmote("Be-tall-creature", 87939300658851, 39, "Aug 08, 2025")
addEmote("Sleeping-Angel", 100885431049593, 39, "Aug 08, 2025")
addEmote("Night-mail-Jig-You-Vs-Homer-Song", 84538571583014, 39, "Aug 08, 2025")
addEmote("Dancing-Like-Crazy", 123143445959707, 39, "Aug 08, 2025")
addEmote("HOT-Spinning-Cat", 75739251269771, 39, "Aug 08, 2025")
addEmote("Helicopter", 110553756436163, 39, "Aug 08, 2025")
addEmote("sharps-aware-of-it", 129802318248541, 39, "Aug 08, 2025")
addEmote("Hotel-Transylvania-macarena-dance", 81808860196321, 39, "Aug 08, 2025")
addEmote("FaSHioN-CORTIS", 118850907110385, 39, "Aug 08, 2025")
addEmote("Pasinho-do-Jamal", 71286446361487, 39, "Aug 08, 2025")
addEmote("STURDY", 120302905807132, 39, "Aug 08, 2025")
addEmote("IShowSpeed-Bounce-Dance", 140269876098643, 39, "Aug 08, 2025")
addEmote("Iconic-Pose", 107391441166760, 39, "Aug 08, 2025")
addEmote("Front-Flip", 116728799092339, 39, "Aug 08, 2025")
addEmote("cute-bouncy-anime-dance", 108845097487486, 39, "Aug 08, 2025")
addEmote("BEST-Keep-The-Money-Flipping", 106656731585855, 39, "Aug 08, 2025")
addEmote("Biblically-Accurate-Angel", 70544785852547, 39, "Aug 08, 2025")
addEmote("Nyan-Nyan", 73796726960568, 39, "Aug 08, 2025")
addEmote("LE-SSERAFIM-Spaghetti", 81216108771843, 39, "Aug 08, 2025")
addEmote("Baby-Boo-Head-Shake", 106259138660626, 39, "Aug 08, 2025")
addEmote("Sukuna-Aura-Farming", 73325949423853, 39, "Aug 08, 2025")
addEmote("Possessed", 102610758906338, 39, "Aug 08, 2025")
addEmote("Halloween-Headless-Floating-Aura", 73723042388431, 39, "Aug 08, 2025")
addEmote("Bruno-Best-Prime", 78395047278790, 39, "Aug 08, 2025")
addEmote("Trim-Boat-Dance", 115215660256998, 39, "Aug 08, 2025")
addEmote("kawai-shy-sit-idle-pose", 105933851371838, 39, "Aug 08, 2025")
addEmote("Headless", 74738520664045, 39, "Aug 08, 2025")
addEmote("Jojo-Torture-Dance", 82910305160190, 39, "Aug 08, 2025")
addEmote("Aura-Gainer", 125717501705233, 39, "Aug 08, 2025")
addEmote("Ice-Spice-Big-Guy-from-The-SpongeBob-Movie", 98380505334463, 39, "Aug 08, 2025")
addEmote("Snoops-Walk", 112458012124991, 39, "Aug 08, 2025")
addEmote("Stateside-PinkPantheress-Zara-Larsson", 85028685451071, 39, "Aug 08, 2025")
addEmote("Baby-Boo", 78477807923302, 39, "Aug 08, 2025")
addEmote("Emote-Loading-Please-Wait-spinning-Robloxian", 84511772437190, 39, "Aug 08, 2025")
addEmote("cutesie-shy-idle", 120389512169914, 39, "Aug 08, 2025")
addEmote("Da-Problem-Solva", 113967765277024, 39, "Aug 08, 2025")
addEmote("BEST-Sukuna-Aura-Farming", 122364140351186, 39, "Aug 08, 2025")
addEmote("L-Lawliet", 139435106875573, 39, "Aug 08, 2025")
addEmote("upside-down-kawaii-dance", 76649288846699, 39, "Aug 08, 2025")
addEmote("Best-All-Might-Victory-Pose-R6", 100416618991324, 39, "Aug 08, 2025")
addEmote("Low-Cortisol-Uma-Musume", 131650813068362, 39, "Aug 08, 2025")
addEmote("NO-NO-PLEASE-SIT-EMOTE", 87936851262558, 39, "Aug 08, 2025")
addEmote("Runny-Dance", 126226506101092, 39, "Aug 08, 2025")
addEmote("Gameboy-Katseye", 117453574553102, 39, "Aug 08, 2025")
addEmote("R6-Peanut-Butter-Jelly-Die-Of-Death", 100267888506831, 39, "Aug 08, 2025")
addEmote("Olivia-Rodrigo-Head-Bop-CHEAP", 79580284786292, 39, "Aug 08, 2025")
addEmote("apple-store-girl-do-you-want-me", 136290878980267, 39, "Aug 08, 2025")
addEmote("Just-Feeling-It", 134842828741769, 39, "Aug 08, 2025")
addEmote("Thank-You-Bow-Ladies-and-Gentlemen", 132566708912466, 39, "Aug 08, 2025")
addEmote("Louisiana-Jigg", 75625820126017, 39, "Aug 08, 2025")
addEmote("SHAKE", 132367660388476, 39, "Aug 08, 2025")
addEmote("Finger-Gun", 138671863009472, 39, "Aug 08, 2025")
addEmote("Rat-Dance-Meme", 79460913196046, 39, "Aug 08, 2025")
addEmote("Dance-If-Youre-The-Best-Dia-Delicia-Dance", 70955237174596, 39, "Aug 08, 2025")
addEmote("Follow-My-Attitude", 121555252693094, 39, "Aug 08, 2025")
addEmote("Fake-R15-Zombie-Run-Lag", 106878897156217, 39, "Aug 08, 2025")
addEmote("Sonic-the-Hedgehog-Super-Smash-Bro-Profile-Pose", 129850521517715, 39, "Aug 08, 2025")
addEmote("Tell-Me-Tell-Me-Wonder-Girls", 112118419325053, 39, "Aug 08, 2025")
addEmote("Baby-boo", 77019604823252, 39, "Aug 08, 2025")
addEmote("sitting-squat-idle-pose", 113960239878969, 39, "Aug 08, 2025")
addEmote("TYLA-CHANEL", 103284570577508, 39, "Aug 08, 2025")
addEmote("Cute-Baddie-Profile-Pose-3-0", 136040668407140, 39, "Aug 08, 2025")
addEmote("Hug-Player-1", 102303622774230, 39, "Aug 08, 2025")
addEmote("Jotaro-Pose-aura", 104330991197585, 39, "Aug 08, 2025")
addEmote("Sassy-Fashion-Twirl", 103924340632445, 39, "Aug 08, 2025")
addEmote("MM2-Dead-Troll-Front", 87240345883758, 39, "Aug 08, 2025")
addEmote("Become-Tall", 74601470677586, 39, "Aug 08, 2025")
addEmote("Louisiana-Jigg-2", 125646873823019, 39, "Aug 08, 2025")
addEmote("Dropkick", 127764273000599, 39, "Aug 08, 2025")
addEmote("Floating-Aura", 79795305221612, 39, "Aug 08, 2025")
addEmote("Cute-Kawaii-Shy-Doll-Stance", 78712622250645, 39, "Aug 08, 2025")
addEmote("Proud-Heel-Stretch", 137746067965316, 39, "Aug 08, 2025")
addEmote("sit", 120512834137418, 39, "Aug 08, 2025")
addEmote("67-Emote-Dynamic", 92707729249136, 39, "Aug 08, 2025")
addEmote("Show-work", 138056642423260, 39, "Aug 08, 2025")
addEmote("Tail-Wag-Happy-Idle", 71980669913244, 39, "Aug 08, 2025")
addEmote("unnamed", 4646306583, 39, "Aug 08, 2025")
addEmote("Vibing-Community-Animation-Aura-Idle", 70508706371253, 39, "Aug 08, 2025")
addEmote("Sukuna-Levitating", 127504816844209, 39, "Aug 08, 2025")
addEmote("Big-Back-Baby-Boo", 122461225964217, 39, "Aug 08, 2025")
addEmote("candy-cookie-chocolate-miku-teto", 121463501824419, 39, "Aug 08, 2025")
addEmote("67", 136415352218982, 39, "Aug 08, 2025")
addEmote("KATSEYE-TOUCH-CHEAP", 75916539353418, 39, "Aug 08, 2025")
addEmote("Gojo-Floating-JJK-The-Honored-One", 91085159191582, 39, "Aug 08, 2025")
addEmote("Aura-RNG-Fly-Idle", 78755795767408, 39, "Aug 08, 2025")
addEmote("super-shy-girly-idle-pose", 132436768198498, 39, "Aug 08, 2025")
addEmote("Hug", 102822553233176, 39, "Aug 08, 2025")
addEmote("Chubibi-Dance", 76881316748390, 39, "Aug 08, 2025")
addEmote("Hear-Me-Now", 78286660563122, 39, "Aug 08, 2025")
addEmote("Little-jumping-spider", 113184956127341, 39, "Aug 08, 2025")
addEmote("Tank", 85076031433488, 39, "Aug 08, 2025")
addEmote("Invisible-Glitch-Under", 83522304666655, 39, "Aug 08, 2025")
addEmote("Ninja-Run", 130349209708136, 39, "Aug 08, 2025")
addEmote("cute-gasp", 132029163919678, 39, "Aug 08, 2025")
addEmote("Fashionable-CHEAP", 93285483814710, 39, "Aug 08, 2025")
addEmote("Liberian-Girl-Dance", 105669548816007, 39, "Aug 08, 2025")
addEmote("Vogue-Crouch-Hop", 134741005624382, 39, "Aug 08, 2025")
addEmote("Spongebob", 123043305808890, 39, "Aug 08, 2025")
addEmote("Michael-Myers-dance", 83430340523948, 39, "Aug 08, 2025")
addEmote("Omni-Mark-Fly-Invincible", 123347895201748, 39, "Aug 08, 2025")
addEmote("Griddy-BEST", 77017926307035, 39, "Aug 08, 2025")
addEmote("unnamed", 4689362868, 39, "Aug 08, 2025")
addEmote("Panic-Run", 79338722896418, 39, "Aug 08, 2025")
addEmote("Lag-Troll", 129699021535316, 39, "Aug 08, 2025")
addEmote("AFK-Aura-Farm", 124573843932871, 39, "Aug 08, 2025")
addEmote("how-did-he-hit-every-beat", 134311528115559, 39, "Aug 08, 2025")
addEmote("Gojo-Pose-Floating", 125866557084286, 39, "Aug 08, 2025")
addEmote("Alibi-TikTok-Dance", 140278625941166, 39, "Aug 08, 2025")
addEmote("L-Sitting-Pose", 140187771377253, 39, "Aug 08, 2025")
addEmote("Sabrina-Carpenter-s-Manchild-Emote", 77684969500159, 39, "Aug 08, 2025")
addEmote("FORSAKEN-John-Doe-Pose", 104072580597361, 39, "Aug 08, 2025")
addEmote("Sweet-Sit-Pose-Ledge-sitting", 103541659586127, 39, "Aug 08, 2025")
addEmote("Headless", 118305672904748, 39, "Aug 08, 2025")
addEmote("R6-Califorina-Girls-Forsaken", 84430246447182, 39, "Aug 08, 2025")
addEmote("Slow-Run", 75638863960888, 39, "Aug 08, 2025")
addEmote("Invisibility", 101801833201272, 39, "Aug 08, 2025")
addEmote("Low-Cortisol", 74477507917814, 39, "Aug 08, 2025")
addEmote("Cute-kicking-Feet-Sit", 130253041293561, 39, "Aug 08, 2025")
addEmote("Sleeping-Soundly", 104024961010344, 39, "Aug 08, 2025")
addEmote("Koto-Nai-Meme-Dance", 91927498467600, 39, "Aug 08, 2025")
addEmote("Smooth-Moonwalk", 105106008516273, 39, "Aug 08, 2025")
addEmote("Fake-MM2-Death", 107498554725527, 39, "Aug 08, 2025")
addEmote("Gangster-Delinquent-Crouch", 137201675761037, 39, "Aug 08, 2025")
addEmote("Catwalk-Walk-Emote-FIRST-OG", 138140141577966, 39, "Aug 08, 2025")
addEmote("Jason-Vorhees-Dance", 105465965520487, 39, "Aug 08, 2025")
addEmote("KATSEYE-Better-in-Denim-GAP", 86184456144623, 39, "Aug 08, 2025")
addEmote("Leaning-Against-Wall-Arms-Crossed", 77806145358673, 39, "Aug 08, 2025")
addEmote("Golden-dance-best", 77945789109199, 39, "Aug 08, 2025")
addEmote("Garrys-Dance-GMOD", 129861012882037, 39, "Aug 08, 2025")
addEmote("Cool-Backflip", 117168959477820, 39, "Aug 08, 2025")
addEmote("Car-Transforming", 79360981055415, 39, "Aug 08, 2025")
addEmote("Take-The-L", 112884830175040, 39, "Aug 08, 2025")
addEmote("Signature-Shuffle", 81442470330880, 39, "Aug 08, 2025")
addEmote("MM2-Fake-Dead-1", 103683627346536, 39, "Aug 08, 2025")
addEmote("Number-Groove", 99563926183536, 39, "Aug 08, 2025")
addEmote("Springtrap-Dance", 132007669525235, 39, "Aug 08, 2025")
addEmote("Fake-Dead-MM2-Troll", 80977642444765, 39, "Aug 08, 2025")
addEmote("Money-Hop-Spin", 126821507055878, 39, "Aug 08, 2025")
addEmote("Glitch-through-walls-phase", 132366431744296, 39, "Aug 08, 2025")
addEmote("xaviersobased", 139371349828009, 39, "Aug 08, 2025")
addEmote("Arona-Dance-Meme", 113818946774721, 39, "Aug 08, 2025")
addEmote("soft-elegant-stance", 90478555055303, 39, "Aug 08, 2025")
addEmote("Shuffling", 115925652377890, 39, "Aug 08, 2025")
addEmote("Im-Talm-Bout-Innit-OG", 117301403779781, 39, "Aug 08, 2025")
addEmote("Ketlin-Dance", 120769095541981, 39, "Aug 08, 2025")
addEmote("Logan-Paul-Splits-V2", 95567185677058, 39, "Aug 08, 2025")
addEmote("Macarena", 73946479113094, 39, "Aug 08, 2025")
addEmote("cute-floating-headless-head-aura-emote", 120175769260063, 39, "Aug 08, 2025")
addEmote("Party-Rock-Anthem", 105248382902194, 39, "Aug 08, 2025")
addEmote("Needy-Bouncy-Circle-Shake-Dance", 82054421592571, 39, "Aug 08, 2025")
addEmote("Gerakan-sholat-prayer-movement", 98257825446724, 39, "Aug 08, 2025")
addEmote("Flopping-Fish", 133142324349281, 39, "Aug 08, 2025")
addEmote("KATSEYE-Touch", 139021427684680, 39, "Aug 08, 2025")
addEmote("Funny-Goofy-Wiggle", 74277551575520, 39, "Aug 08, 2025")
addEmote("Sit", 90221568176994, 39, "Aug 08, 2025")
addEmote("Not-Cute-Anymore-Head-Grab", 107309201170195, 39, "Aug 08, 2025")
addEmote("BEST-Not-Cute-Anymore-KPop-Dance-ILLIT", 107753335763254, 39, "Aug 08, 2025")
addEmote("Cozy-Hug-Pose-V2-MATCHING", 135268727910642, 39, "Aug 08, 2025")
addEmote("Catwalk-Walk", 120380776076922, 39, "Aug 08, 2025")
addEmote("Sukuna-Aura-Pose", 138453007205351, 39, "Aug 08, 2025")
addEmote("Floating-on-clouds", 111426928948833, 39, "Aug 08, 2025")
addEmote("Run-R15-Fake-lag", 100297498958164, 39, "Aug 08, 2025")
addEmote("Childish-Tantrum", 130575801528647, 39, "Aug 08, 2025")
addEmote("La-anguila-hip-MEME", 103386082503086, 39, "Aug 08, 2025")
addEmote("Obby-Head-Emote", 122814100170962, 39, "Aug 08, 2025")
addEmote("Piccolo-Aura-Farm", 109174054880976, 39, "Aug 08, 2025")
addEmote("Freak-me", 137894800082618, 39, "Aug 08, 2025")
addEmote("NASA-ATEEZ", 85281009926245, 39, "Aug 08, 2025")
addEmote("PangYa-Dance-3-0", 95926267112611, 39, "Aug 08, 2025")
addEmote("Speed-Glitch", 137006085779408, 39, "Aug 08, 2025")
addEmote("Emergency-Hamburg-Fake-Dead", 117316258600620, 39, "Aug 08, 2025")
addEmote("chiwawa-just-dance", 81562978486917, 39, "Aug 08, 2025")
addEmote("Lush-Life-Zara-Larsson", 86074761718343, 39, "Aug 08, 2025")
addEmote("Belly-Dance", 76700167742736, 39, "Aug 08, 2025")
addEmote("Cry-For-Me", 109431734388411, 39, "Aug 08, 2025")
addEmote("OG-BEST-Missed-and-needy", 74359676673985, 39, "Aug 08, 2025")
addEmote("Throw-it-in-a-circle", 109933662337071, 39, "Aug 08, 2025")
addEmote("Rose-Gift", 132380943956928, 39, "Aug 08, 2025")
addEmote("Golden-Freddy-Pose", 71363859760586, 39, "Aug 08, 2025")
addEmote("Drop-It-Like-Its-Hot", 102620328010077, 39, "Aug 08, 2025")
addEmote("Upside-down-floating-AURA", 89468381929192, 39, "Aug 08, 2025")
addEmote("Rambunctious", 108128682361404, 39, "Aug 08, 2025")
addEmote("BEST-KATSEYE-TOUCH-CHEAP", 89292402527476, 39, "Aug 08, 2025")
addEmote("cute-doll-ballerina-music-box-spin", 111332667359868, 39, "Aug 08, 2025")
addEmote("DARE-Gorillaz", 88840501982686, 39, "Aug 08, 2025")
addEmote("Needy-Circle-Shake", 122412637906665, 39, "Aug 08, 2025")
addEmote("Kick", 108296873775004, 39, "Aug 08, 2025")
addEmote("Xaviersobased-Emote", 131763631172236, 39, "Aug 08, 2025")
addEmote("Sonic-Youre-Too-Slow-Animated-Face", 103737097131582, 39, "Aug 08, 2025")
addEmote("Godly-Aura-floating-Emote", 102392888934746, 39, "Aug 08, 2025")
addEmote("Shyest-Dolly-Wave-Pose", 78547057385680, 39, "Aug 08, 2025")
addEmote("Aura-Fly-Sitting", 72450410210932, 39, "Aug 08, 2025")
addEmote("Guts-Blackpowder-G-B-Soldier-Death-Infection", 140076995437875, 39, "Aug 08, 2025")
addEmote("Side-Sit", 85370173309996, 39, "Aug 08, 2025")
addEmote("Tokyo-Drift", 132117078415509, 39, "Aug 08, 2025")
addEmote("Jump-Spin-Animation", 99410306126683, 39, "Aug 08, 2025")
addEmote("CHROMATIC-Emote-Sols-RNG", 82019787808682, 39, "Aug 08, 2025")
addEmote("sharps-French-Confidence", 113927348020837, 39, "Aug 08, 2025")
addEmote("Needy-Shake-A-lot", 136972355790968, 39, "Aug 08, 2025")
addEmote("Ultra-Needy-Hula-Bouncing", 98265102369819, 39, "Aug 08, 2025")
addEmote("Uzi-What-You-Saying-Top-Rock", 89056890697781, 39, "Aug 08, 2025")
addEmote("Cute-crouch", 120224229260879, 39, "Aug 08, 2025")
addEmote("Biblically-Accurate-Emote", 118314972618293, 39, "Aug 08, 2025")
addEmote("Angel-Idle", 102042356672772, 39, "Aug 08, 2025")
addEmote("Secret-Handshake-Dance", 120642514156293, 39, "Aug 08, 2025")
addEmote("BOO-Emote-MATCHING-Version-1", 137681302976475, 39, "Aug 08, 2025")
addEmote("unnamed", 3716636630, 39, "Aug 08, 2025")
addEmote("Crossed-Arm-Hip-Sway", 122545939134570, 39, "Aug 08, 2025")
addEmote("Shy-Doll-Cute-Standing-Idle-Profile-Pose", 115140876718590, 39, "Aug 08, 2025")
addEmote("Cute-Sit", 82254629180336, 39, "Aug 08, 2025")
addEmote("sharps-No-Hands-dance", 130809010930827, 39, "Aug 08, 2025")
addEmote("Cut-Water-Summer-Dance", 133057926120618, 39, "Aug 08, 2025")
addEmote("Jumpstyle", 92031196891153, 39, "Aug 08, 2025")
addEmote("MM2-fake-dead-troll", 131830337253229, 39, "Aug 08, 2025")
addEmote("I-CAME-TO-GROOVE", 126910355078348, 39, "Aug 08, 2025")
addEmote("Stranger-Things-Vecna-Kill-Animation-Emote-Bone", 127869514812004, 39, "Aug 08, 2025")
addEmote("Golden-freddy-idle", 140677562143416, 39, "Aug 08, 2025")
addEmote("Gangnam-Style", 130998336536045, 39, "Aug 08, 2025")
addEmote("Heart", 84396003438766, 39, "Aug 08, 2025")
addEmote("Baby-Queen-Strut", 14353425085, 39, "Aug 08, 2025")
addEmote("Scene-Pose", 139344101676103, 39, "Aug 08, 2025")
addEmote("Mesmerizer", 92707348383277, 39, "Aug 08, 2025")
addEmote("Victory-Dance", 15506503658, 39, "Aug 08, 2025")
addEmote("Vecna-Ascension", 140009431016962, 39, "Aug 08, 2025")
addEmote("Vecna-Kill-Stranger-Things", 92263625511322, 39, "Aug 08, 2025")
addEmote("Cute-Needy-Shake-Dance", 101044624010591, 39, "Aug 08, 2025")
addEmote("Hide-INVISIBLE", 75549480144700, 39, "Aug 08, 2025")
addEmote("Aura-Float", 114469314321726, 39, "Aug 08, 2025")
addEmote("Inactivity-With-Arms-Crossed", 108771805233715, 39, "Aug 08, 2025")
addEmote("Lush-Life", 138629137053256, 39, "Aug 08, 2025")
addEmote("ORIGINAL-I-Want-Money-What-You-Want-EMOVA", 128258195574116, 39, "Aug 08, 2025")
addEmote("Cute-n-shy-Idle-Emote-Profile-Pose", 135994700702758, 39, "Aug 08, 2025")
addEmote("Parkour-Dance", 107950776282890, 39, "Aug 08, 2025")
addEmote("Very-Honored-One-Gojo-Pose-Emote", 116282660846752, 39, "Aug 08, 2025")
addEmote("Cute-Bouncy-Hip-Shake-Dance", 136548585666220, 39, "Aug 08, 2025")
addEmote("Jiggly-Shake-Dance", 112601777763518, 39, "Aug 08, 2025")
addEmote("Umamusume-Dance", 130838810836830, 39, "Aug 08, 2025")
addEmote("Fashionable-Pretty-Posing", 74039811415098, 39, "Aug 08, 2025")
addEmote("BEST-Rakai-Emote", 88486801093777, 39, "Aug 08, 2025")
addEmote("Street-Walks", 86016661283748, 39, "Aug 08, 2025")
addEmote("Back-Dance-Trend", 80242782087423, 39, "Aug 08, 2025")
addEmote("Hug", 90892690280238, 39, "Aug 08, 2025")
addEmote("Horse-Riding", 139922355534092, 39, "Aug 08, 2025")
addEmote("Head-Pat-High-Matching-Set", 120833029935011, 39, "Aug 08, 2025")
addEmote("Backflip", 91583499354581, 39, "Aug 08, 2025")
addEmote("I-see-Kareem-Groove", 75367995814880, 39, "Aug 08, 2025")
addEmote("cute-knee-sit-idle-pose", 72753598082403, 39, "Aug 08, 2025")
addEmote("V-Pose-Tommy-Hilfiger", 10214418283, 39, "Aug 08, 2025")
addEmote("Sit", 139621472081340, 39, "Aug 08, 2025")
addEmote("Sonic-Waiting-Idle-Foot-Tapping", 111788328933019, 39, "Aug 08, 2025")
addEmote("CUTE-Catwalk-Walk-Girly", 131907146446807, 39, "Aug 08, 2025")
addEmote("Realistic-Fake-Dead", 126053460371393, 39, "Aug 08, 2025")
addEmote("Spice-Happy-Jumping", 133319600812587, 39, "Aug 08, 2025")
addEmote("Vector-Dance-Oh-Yeah", 114992341935228, 39, "Aug 08, 2025")
addEmote("California-Girls", 130248288787333, 39, "Aug 08, 2025")
addEmote("cutesy-leaning-in-pose", 136029517194508, 39, "Aug 08, 2025")
addEmote("KSI-Wake-Up-Call", 107043196201393, 39, "Aug 08, 2025")
addEmote("Shake-That-THANG", 105348176695291, 39, "Aug 08, 2025")
addEmote("Floating-Throne-Aura-Pose", 93443111556634, 39, "Aug 08, 2025")
addEmote("Boogie-Down", 139570238573569, 39, "Aug 08, 2025")
addEmote("e-orbit", 91729309021707, 39, "Aug 08, 2025")
addEmote("cute-kawaii-hugging-and-kicking-feet", 117617643410205, 39, "Aug 08, 2025")
addEmote("invisible-me", 116830785054323, 39, "Aug 08, 2025")
addEmote("Denji-Dance", 126177445687241, 39, "Aug 08, 2025")
addEmote("the-moons-majestic-float", 100291371371, 39, "Aug 08, 2025")
addEmote("Stylish-Sit", 112035743224829, 39, "Aug 08, 2025")
addEmote("Hands-Up", 108894965141226, 39, "Aug 08, 2025")
addEmote("Needy-Balance", 128495402778736, 39, "Aug 08, 2025")
addEmote("True-Heart", 103168660352906, 39, "Aug 08, 2025")
addEmote("Hakari-Dance-FORSAKEN", 98901420955781, 39, "Aug 08, 2025")
addEmote("Needy-Circle-Shake-OG", 120674455567362, 39, "Aug 08, 2025")
addEmote("10K-Full-Masked-Mark-Pose-Day-3-Invincible", 100184686550276, 39, "Aug 08, 2025")
addEmote("Angel-Flying", 102256275785620, 39, "Aug 08, 2025")
addEmote("Agnes-Tachyons-Low-Cortisol-Dance-In-Tempo", 112396548575695, 39, "Aug 08, 2025")
addEmote("Boxing", 117648669357990, 39, "Aug 08, 2025")
addEmote("Arms-Crossed-Arms-Emote", 120083676685180, 39, "Aug 08, 2025")
addEmote("TWICE-The-Feels", 12874468267, 39, "Aug 08, 2025")
addEmote("KATSEYE-Gnarly-Dance-Break", 115663351458368, 39, "Aug 08, 2025")
addEmote("Wall-Lean", 88969192102242, 39, "Aug 08, 2025")
addEmote("Another-Jersey-Dance", 70992911118180, 39, "Aug 08, 2025")
addEmote("New-Jeans-Hype-Boy-Dance", 77813688815637, 39, "Aug 08, 2025")
addEmote("Gojo-Dead", 123470584988273, 39, "Aug 08, 2025")
addEmote("MM2-Dead", 139859849852362, 39, "Aug 08, 2025")
addEmote("unnamed", 3762654854, 39, "Aug 08, 2025")
addEmote("Upside-down-Floating-Aura", 115701544797833, 39, "Aug 08, 2025")
addEmote("unnamed", 5917570207, 39, "Aug 08, 2025")
addEmote("Michael-Myers-Pull-Dont-Hide-SHAKE-THAT-THANG", 116910531688978, 39, "Aug 08, 2025")
addEmote("cutest-doll-alive-idle-pose", 120609908538791, 39, "Aug 08, 2025")
addEmote("Strutting-fashion-catwalk", 96086661098597, 39, "Aug 08, 2025")
addEmote("Reze-Demon-bomb-Irish-Out-dance", 78554908864502, 39, "Aug 08, 2025")
addEmote("Freddy-Fazbear", 77781675717382, 39, "Aug 08, 2025")
addEmote("Katseye-Gnarly-Pop-Dance-Emote", 100829635809504, 39, "Aug 08, 2025")
addEmote("Triple-Roundhouse-Kick", 107652660092239, 39, "Aug 08, 2025")
addEmote("NEW-MM2-Fake-Dead-Emote", 94192417394459, 39, "Aug 08, 2025")
addEmote("unnamed", 3823158750, 39, "Aug 08, 2025")
addEmote("Speakerman-Dance", 116622848811955, 39, "Aug 08, 2025")
addEmote("Rakai-Emote", 135686271244127, 39, "Aug 08, 2025")
addEmote("BIGGEST-TALLEST-Ancient-Robloxian-GLITCH", 137432224827301, 39, "Aug 08, 2025")
addEmote("meow-kitty-cat-pose-3", 79458008243992, 39, "Aug 08, 2025")
addEmote("Gokus-Warmup", 108013663975520, 39, "Aug 08, 2025")
addEmote("Columbina-Banner-Cute-Pose-Genshin", 113128453547919, 39, "Aug 08, 2025")
addEmote("Sleeping-Sideways", 113546798537900, 39, "Aug 08, 2025")
addEmote("Hype-Boy-NewJeans", 122829513155529, 39, "Aug 08, 2025")
addEmote("kawaii-cute-pose", 99820024190123, 39, "Aug 08, 2025")
addEmote("BEST-Cry-for-me-IronMouse-Emote", 107250395265289, 39, "Aug 08, 2025")
addEmote("Cute-Head-Tilt-Idle-Pose", 114854634677146, 39, "Aug 08, 2025")
addEmote("Big-G-Bounce", 70975021709810, 39, "Aug 08, 2025")
addEmote("Coco-Chanel-Dance", 77712734819728, 39, "Aug 08, 2025")
addEmote("Gojo-Aka-Stance", 87282253113789, 39, "Aug 08, 2025")
addEmote("Luffy-Gear-5-Laugh-High-Quality", 106008592717540, 39, "Aug 08, 2025")
addEmote("Electro-Shuffle", 96426537876059, 39, "Aug 08, 2025")
addEmote("Honor-Knight-Kneel", 103663987050338, 39, "Aug 08, 2025")
addEmote("Folks-Drop-Moves", 108148450243742, 39, "Aug 08, 2025")
addEmote("Low-Cortisol-Dance-Pill", 125822752810863, 39, "Aug 08, 2025")
addEmote("e-dance1", 122117255044047, 39, "Aug 08, 2025")
addEmote("Baby-Queen-Face-Frame", 82960976595139, 39, "Aug 08, 2025")
addEmote("Eleven-Stranger-Things-5", 129735512772535, 39, "Aug 08, 2025")
addEmote("cute-nezuko-kicks-in-air", 100382290818719, 39, "Aug 08, 2025")
addEmote("Dare", 105777132167560, 39, "Aug 08, 2025")
addEmote("Sit-Comfy-Idle", 91223337249721, 39, "Aug 08, 2025")
addEmote("R15-Lag-Run-In-Place", 135972207788206, 39, "Aug 08, 2025")
addEmote("Creepy-Ventriloquist-Puppet", 95800106960533, 39, "Aug 08, 2025")
addEmote("withered-animatronic-glitching", 82811393594073, 39, "Aug 08, 2025")
addEmote("Bubbly-Sit-3-0", 82070133181200, 39, "Aug 08, 2025")
addEmote("Jumpstyle-Dance", 75044579039280, 39, "Aug 08, 2025")
addEmote("KATSEYE-TOUCH", 73240117461226, 39, "Aug 08, 2025")
addEmote("Sonic-Adventure-Pose", 134310009143544, 39, "Aug 08, 2025")
addEmote("FNaF-Jumpscare", 114306032029835, 39, "Aug 08, 2025")
addEmote("i-dle-Good-Thing-Miyeon", 79310701050039, 39, "Aug 08, 2025")
addEmote("OG-Military-Dance", 79318911527752, 39, "Aug 08, 2025")
addEmote("Like-Jennie-Dance-from-JENNIE", 92224509275999, 39, "Aug 08, 2025")
addEmote("Toot-it-up-big-boogie", 90195580843776, 39, "Aug 08, 2025")
addEmote("Invisibility", 128595337792281, 39, "Aug 08, 2025")
addEmote("cute-bossy-girl-pose", 135078245258688, 39, "Aug 08, 2025")
addEmote("Druski-Dance", 120990801438458, 39, "Aug 08, 2025")
addEmote("Sponge-Dance", 127562928814775, 39, "Aug 08, 2025")
addEmote("murder-drone-gun-shooting", 100945028567309, 39, "Aug 08, 2025")
addEmote("Relaxed-Sit", 99568437064777, 39, "Aug 08, 2025")
addEmote("Druski-Pop-Out", 98405298116702, 39, "Aug 08, 2025")
addEmote("kawaii-plushie-hug-idle-pose", 110116680249979, 39, "Aug 08, 2025")
addEmote("Hands-in-pockets-Idle-pose", 73197645333580, 39, "Aug 08, 2025")
addEmote("Push-Up", 98401523334482, 39, "Aug 08, 2025")
addEmote("Atmosphere-Fortnite-FISHER-Kita-Alexander", 115155833649719, 39, "Aug 08, 2025")
addEmote("Forsaken-Mafiaso-Pose", 121613692928115, 39, "Aug 08, 2025")
addEmote("Hug", 125491951751014, 39, "Aug 08, 2025")
addEmote("Aura-Floating-Anime-BEST", 117275009351711, 39, "Aug 08, 2025")
addEmote("BEST-Big-Guy-Spongebob-Emote", 111199044176736, 39, "Aug 08, 2025")
addEmote("Nicki-Minaj-Boom-Boom-Boom", 104447515130416, 39, "Aug 08, 2025")
addEmote("Deltarune-Tenna-Kick", 111434734435321, 39, "Aug 08, 2025")
addEmote("Frosty-Flair-Tommy-Hilfiger", 10214406616, 39, "Aug 08, 2025")
addEmote("Graceful-idle-stand", 121368094576793, 39, "Aug 08, 2025")
addEmote("Shake-A-lot", 126757061236585, 39, "Aug 08, 2025")
addEmote("Billy-Bounce", 93450937830334, 39, "Aug 08, 2025")
addEmote("Rakai-Dance", 132617851151069, 39, "Aug 08, 2025")
addEmote("RAPID-FIRE-Gun-Morph", 73562814360939, 39, "Aug 08, 2025")
addEmote("Sitting-Sad", 124300863605270, 39, "Aug 08, 2025")
addEmote("flawless-stretch", 108365468911712, 39, "Aug 08, 2025")
addEmote("SPIDERMAN-POSE", 112354510576428, 39, "Aug 08, 2025")
addEmote("Silly-Animals-Dance", 70888470847518, 39, "Aug 08, 2025")
addEmote("Swinging", 103664927117916, 39, "Aug 08, 2025")
addEmote("Dancing-with-your-eyes-closed", 129637389787927, 39, "Aug 08, 2025")
addEmote("Angel-Sleeping-On-Clouds-floating-matching", 73154622529656, 39, "Aug 08, 2025")
addEmote("Ronaldo-Siuuu-Celebration", 107447321843426, 39, "Aug 08, 2025")
addEmote("Confident-Needy-Hip-Shake-Dance", 104185522465141, 39, "Aug 08, 2025")
addEmote("I-See-Kareem-Ice-Cream-Dance", 114627981853628, 39, "Aug 08, 2025")
addEmote("get-in-dea-bow-dance-trend-OG", 111102342306593, 39, "Aug 08, 2025")
addEmote("Head-scratches-Head-pats", 123663633846435, 39, "Aug 08, 2025")
addEmote("head-spin", 140466682449054, 39, "Aug 08, 2025")
addEmote("Waist-Mover", 84963773283176, 39, "Aug 08, 2025")
addEmote("Bang-Head-on-Wall", 90144236147420, 39, "Aug 08, 2025")
addEmote("Hands-Behind-Back", 113307296054375, 39, "Aug 08, 2025")
addEmote("MEGA-POOPING-AURA", 106880906271071, 39, "Aug 08, 2025")
addEmote("Cute-Kneeling-Down-Pose", 111296244825220, 39, "Aug 08, 2025")
addEmote("Make-You-Mine", 104485625389237, 39, "Aug 08, 2025")
addEmote("cute-sit", 131875333242836, 39, "Aug 08, 2025")
addEmote("Honored-Gojo-Idle", 128399543093532, 39, "Aug 08, 2025")
addEmote("Floating-Goddess-Matching-Floating-Adonis", 106454952665088, 39, "Aug 08, 2025")
addEmote("The-Weeknd-Starboy-Strut", 93848080698617, 39, "Aug 08, 2025")
addEmote("e-fling-BEST", 77917153071278, 39, "Aug 08, 2025")
addEmote("Vogue-Dip", 110881393097630, 39, "Aug 08, 2025")
addEmote("Scene-Roblox-Profile-Pose", 108221503648290, 39, "Aug 08, 2025")
addEmote("Needy-Bouncy-Circle-Shake-Dance", 84829262714821, 39, "Aug 08, 2025")
addEmote("OG-shake-dat", 78257055566260, 39, "Aug 08, 2025")
addEmote("Reze-Head-Drop", 106319524593169, 39, "Aug 08, 2025")
addEmote("Needy-Bouncy-Circle-Shake-Dance", 130734690490694, 39, "Aug 08, 2025")
addEmote("Metro-Man-arm-swings", 136271269847411, 39, "Aug 08, 2025")
addEmote("Kawaii-Headless-Holding-Head-Idle-Emote", 101446789686277, 39, "Aug 08, 2025")
addEmote("Obby-Head-Original-Emote", 119008007290744, 39, "Aug 08, 2025")
addEmote("BEST-Chinese-Dance", 97873619254796, 39, "Aug 08, 2025")
addEmote("e-sit", 129668542320076, 39, "Aug 08, 2025")
addEmote("I-See-Kareem-Dance", 100738069927436, 39, "Aug 08, 2025")
addEmote("R6-Happy-Halloween-Junky-Dance", 99824709685353, 39, "Aug 08, 2025")
addEmote("Levitation-Idle-Emote-2", 111499780397123, 39, "Aug 08, 2025")
addEmote("Ya-Ya-Ying-Emote", 112401736043867, 39, "Aug 08, 2025")
addEmote("Real-Drill-Emote", 84358634772535, 39, "Aug 08, 2025")
addEmote("Catwalk-Walk", 90842406727178, 39, "Aug 08, 2025")
addEmote("zesty-sturdy", 136037836393259, 39, "Aug 08, 2025")
addEmote("Happy-Hula", 113863828896103, 39, "Aug 08, 2025")
addEmote("Slow-Mo-Backflip-IShowSpeed-Flip-NEW", 86617727183442, 39, "Aug 08, 2025")
addEmote("Chk-Chk-Boom-Stray-kids", 95574717600502, 39, "Aug 08, 2025")
addEmote("Nagi-Seishiros-Celebration", 94925651501842, 39, "Aug 08, 2025")
addEmote("e-fly", 90385667351403, 39, "Aug 08, 2025")
addEmote("Sturdy-Dance", 85608190427964, 39, "Aug 08, 2025")
addEmote("color-mixing-3-0-OG", 95881746966543, 39, "Aug 08, 2025")
addEmote("Vem-ca-nenem", 114625666693684, 39, "Aug 08, 2025")
addEmote("KAPOW-boxing-fighting-punching", 126475463257664, 39, "Aug 08, 2025")
addEmote("TYLA-CHANEL-TIKTOK-DANCE", 131260558736428, 39, "Aug 08, 2025")
addEmote("Laughing-It-Up-Emote", 122240620529815, 39, "Aug 08, 2025")
addEmote("Halloween-Headless-Effortless-Aura", 94684994062212, 39, "Aug 08, 2025")
addEmote("Uzi-Quickstep-Top-Rock", 89982755945108, 39, "Aug 08, 2025")
addEmote("Iconic-Fashion-Model-Idle-Pose", 80004965633316, 39, "Aug 08, 2025")
addEmote("BEST-Rampage-Dance", 130425635204539, 39, "Aug 08, 2025")
addEmote("Floating-Aura-Pose", 99436360152977, 39, "Aug 08, 2025")
addEmote("Buss-It", 131407261984740, 39, "Aug 08, 2025")
addEmote("Mm2-Fake-Dead", 115791293073752, 39, "Aug 08, 2025")
addEmote("Car-Pose-Crossed-Arms-Lean-1-0", 91750347528761, 39, "Aug 08, 2025")
addEmote("R6-Die-of-Death-Squingle-Emote", 120729591181174, 39, "Aug 08, 2025")
addEmote("Michael-Jackson", 122773107025712, 39, "Aug 08, 2025")
addEmote("No-Head-Aura-Headless", 119380772256211, 39, "Aug 08, 2025")
addEmote("Cute-Needy-Jiggly-Shake-Dance", 94282969676283, 39, "Aug 08, 2025")
addEmote("Bust-A-Move", 80984120283465, 39, "Aug 08, 2025")
addEmote("Otsukare-summer", 111032510525800, 39, "Aug 08, 2025")
addEmote("CHEAP-Baby-Boo-Dance", 102762688954029, 39, "Aug 08, 2025")
addEmote("Absolute-Sadness", 92893440808720, 39, "Aug 08, 2025")
addEmote("CRY-FOR-ME-WA-WA-WA-ironmouse", 137589172925342, 39, "Aug 08, 2025")
addEmote("Tall", 104614476333324, 39, "Aug 08, 2025")
addEmote("KATSEYE-Debut", 87052392132964, 39, "Aug 08, 2025")
addEmote("Miss-The-Quiet-BEST", 136936175263593, 39, "Aug 08, 2025")
addEmote("Matching-Hug-1", 83878498166514, 39, "Aug 08, 2025")
addEmote("Big-G-Rilla-Step", 78512766320761, 39, "Aug 08, 2025")
addEmote("Breaking-News", 86357701927495, 39, "Aug 08, 2025")
addEmote("7-Rings-Dance", 127478024269658, 39, "Aug 08, 2025")
addEmote("FF-LOL-Laugh", 129709531895539, 39, "Aug 08, 2025")
addEmote("Mae-Stephens-Piano-Hands", 16553249658, 39, "Aug 08, 2025")
addEmote("NEW-Runway-Diva", 110724441263151, 39, "Aug 08, 2025")
addEmote("Angry-Idle", 91171596265030, 39, "Aug 08, 2025")
addEmote("67-Six-Seven", 92118471015650, 39, "Aug 08, 2025")
addEmote("Vem-Ca-N-nem-roblox-dance", 95077257202379, 39, "Aug 08, 2025")
addEmote("Popular", 90880350857136, 39, "Aug 08, 2025")
addEmote("Dont-Start-Now-Dua-Lipa", 72150908678645, 39, "Aug 08, 2025")
addEmote("Deep-Handstand", 126841464304530, 39, "Aug 08, 2025")
addEmote("FNAF-Burger-King-BK-Worker-Cringe-Poses", 126292183096601, 39, "Aug 08, 2025")
addEmote("Griddy", 106715239721951, 39, "Aug 08, 2025")
addEmote("MM2-Fake-Dead-8", 112853235929871, 39, "Aug 08, 2025")
addEmote("Spin-Around-with-a-Friend-Matching-Original", 74809337211634, 39, "Aug 08, 2025")
addEmote("Cute-Floating-Fly", 138591023414678, 39, "Aug 08, 2025")
addEmote("Big-Guy-Ice-Spice-Spongebob-Emote", 88312828363279, 39, "Aug 08, 2025")
addEmote("Needy-Circle-Shake-OG", 138909713751559, 39, "Aug 08, 2025")
addEmote("Aura-Idle", 82096188761745, 39, "Aug 08, 2025")
addEmote("Confess-to-Me", 105722319548703, 39, "Aug 08, 2025")
addEmote("Cute-Cat-Pose-Stretching", 83317461794376, 39, "Aug 08, 2025")
addEmote("headless", 72085274202521, 39, "Aug 08, 2025")
addEmote("Go-Mufasa", 94118707925458, 39, "Aug 08, 2025")
addEmote("e-Fly-Admin-Troll", 86509596528246, 39, "Aug 08, 2025")
addEmote("Piggyback-Ride-V1-MATCHING", 123355126614341, 39, "Aug 08, 2025")
addEmote("Voy-todo-de-LV", 135700126407255, 39, "Aug 08, 2025")
addEmote("Sukuna-Aura-Pose", 122409062451923, 39, "Aug 08, 2025")
addEmote("Six-Little-Eggs-Groove", 123988879773845, 39, "Aug 08, 2025")
addEmote("OneyPlays-Dance", 111085939371731, 39, "Aug 08, 2025")
addEmote("Metal-Sonic-Idle-Foot-Tapping", 94335035674143, 39, "Aug 08, 2025")
addEmote("Lightning-kicks", 73314763197767, 39, "Aug 08, 2025")
addEmote("Hugh-Morris-I-feel-a-bit-more-like-myself", 77844281301509, 39, "Aug 08, 2025")
addEmote("JUMPSTYLE-FALL-FROM-THE-SKY", 85528043259864, 39, "Aug 08, 2025")
addEmote("Naruto-Run", 120668080412453, 39, "Aug 08, 2025")
addEmote("Chill-Sit", 79192067640111, 39, "Aug 08, 2025")
addEmote("Ima-sit-back-Baddie-Emote", 74726067041025, 39, "Aug 08, 2025")
addEmote("Cuco-Levitate", 15698511500, 39, "Aug 08, 2025")
addEmote("Skeleton-Banging-Shield-FULL-VER", 84422432225920, 39, "Aug 08, 2025")
addEmote("Rakai-Emote", 116926550255088, 39, "Aug 08, 2025")
addEmote("BEST-Bakugo-Victory-Pose-R6", 73367008285102, 39, "Aug 08, 2025")
addEmote("Worm-Spin-Idle-Endless", 85901237132360, 39, "Aug 08, 2025")
addEmote("kawaii-cute-cat-girl-pose-idle", 138487798883208, 39, "Aug 08, 2025")
addEmote("cute-standing-idle-pose", 82392144297414, 39, "Aug 08, 2025")
addEmote("Michael-Myers-Goofy-Shake-Dance-ORIGINAL", 122090251208106, 39, "Aug 08, 2025")
addEmote("Take-The-L-Meme-Emote", 133545170540942, 39, "Aug 08, 2025")
addEmote("Say-The-Word-On-Beat", 124952219762093, 39, "Aug 08, 2025")
addEmote("Bouncy-anime-shake", 98451334551447, 39, "Aug 08, 2025")
addEmote("LIMITED-Cute-Bubbly-Sit-Kawaii-Love-Sway", 71020762961324, 39, "Aug 08, 2025")
addEmote("Michael-Jackson-Anti-Gravity-Lean", 104974397351883, 39, "Aug 08, 2025")
addEmote("Body-Phone", 107521111297353, 39, "Aug 08, 2025")
addEmote("Logan-Paul-Splits", 135583314999205, 39, "Aug 08, 2025")
addEmote("Eleven-Wipes-Blood", 106321426291108, 39, "Aug 08, 2025")
addEmote("unnamed", 3576717965, 39, "Aug 08, 2025")
addEmote("Stranger-things", 100135446186821, 39, "Aug 08, 2025")
addEmote("Hug-Player-2", 105879715898474, 39, "Aug 08, 2025")
addEmote("Mikus-Mesmerizer", 83716500004313, 39, "Aug 08, 2025")
addEmote("sponge-dance", 76566714680805, 39, "Aug 08, 2025")
addEmote("cute-bossy-sassy-girl-idle-pose", 137909901344953, 39, "Aug 08, 2025")
addEmote("Arthur-Morgan-Coughing", 84293478473291, 39, "Aug 08, 2025")
addEmote("Sit", 127998433031434, 39, "Aug 08, 2025")
addEmote("Michael-Myers", 111606146189778, 39, "Aug 08, 2025")
addEmote("Meow-Meow", 71666111389227, 39, "Aug 08, 2025")
addEmote("e-invisible", 81231476708586, 39, "Aug 08, 2025")
addEmote("OG-brooklyn-pop-kawaii-hip-swing-dance", 104060042886647, 39, "Aug 08, 2025")
addEmote("Billy-Bounce-2-0", 79167827943499, 39, "Aug 08, 2025")
addEmote("MM2-Dead-Troll", 95877955786500, 39, "Aug 08, 2025")
addEmote("I-WANNA-RUN-AWAY", 96361347184349, 39, "Aug 08, 2025")
addEmote("Mannrobics-TF2", 83702306317443, 39, "Aug 08, 2025")
addEmote("MM2-fake-dead-troll", 110508042978165, 39, "Aug 08, 2025")
addEmote("Naoyas-Hair-Flick-Jujutsu-Kaisen", 133934304718353, 39, "Aug 08, 2025")
addEmote("Nonchalant-Aura-Filled-Dance", 80035199697503, 39, "Aug 08, 2025")
addEmote("unnamed", 4849499887, 39, "Aug 08, 2025")
addEmote("walk-LAG", 139238382218654, 39, "Aug 08, 2025")
addEmote("Chinese-Dance", 120605439830304, 39, "Aug 08, 2025")
addEmote("Alo-Yoga-Pose-Lotus-Position", 12507097350, 39, "Aug 08, 2025")
addEmote("True-Heart", 109608096496039, 39, "Aug 08, 2025")
addEmote("Work-It", 127422170075608, 39, "Aug 08, 2025")
addEmote("MM2-Dead-Troll-Back-V2", 98656161779096, 39, "Aug 08, 2025")
addEmote("Cat-Pose", 83894207122751, 39, "Aug 08, 2025")
addEmote("Baby-Queen-Bouncy-Twirl", 105545983526812, 39, "Aug 08, 2025")
addEmote("67", 120007956256550, 39, "Aug 08, 2025")
addEmote("Springlock-Animatronic", 93454485169561, 39, "Aug 08, 2025")
addEmote("unnamed", 7466046574, 39, "Aug 08, 2025")
addEmote("JOJO-Pose-Jotaro", 104929891852793, 39, "Aug 08, 2025")
addEmote("e-Dance2-R6", 114061214009705, 39, "Aug 08, 2025")
addEmote("Forsaken-Guest-666-Furry-Old-Running-Animation", 128650099590921, 39, "Aug 08, 2025")
addEmote("Guts-Blackpowder-G-B-Soldier-Broken-Leg", 139358744018569, 39, "Aug 08, 2025")
addEmote("Yuji-Itadori-vs-Mahito-Skyfall-Walk-Sukuna-Gojo", 107775678918392, 39, "Aug 08, 2025")
addEmote("Forsaken-c00lkidd-Walk", 103108206614856, 39, "Aug 08, 2025")
addEmote("Knife-ENHYPEN", 103137318710787, 39, "Aug 08, 2025")
addEmote("Gnarly-Gang-Gang-Gang-Dance", 79596845539490, 39, "Aug 08, 2025")
addEmote("Cute-Bouncy-Needy-Shake-Dance", 92213847369194, 39, "Aug 08, 2025")
addEmote("R6-Subject-Three-Forsaken", 95568556018445, 39, "Aug 08, 2025")
addEmote("LIMITED-Relaxed-Float-Aura", 110591390100768, 39, "Aug 08, 2025")
addEmote("Stranger-Things", 71912141865439, 39, "Aug 08, 2025")
addEmote("Spicy-Needy-Shake-Dance", 100235448908778, 39, "Aug 08, 2025")
addEmote("Laying-Down-Splits-Pose", 119973148778428, 39, "Aug 08, 2025")
addEmote("Headless-Aura-fly-pose-idle", 89463618231199, 39, "Aug 08, 2025")
addEmote("Halloween-Ghost-Float", 82736455463728, 39, "Aug 08, 2025")
addEmote("Dab-Classic", 10293847566547, 39, "Aug 08, 2025")
    local function EmotesLoaded()
        for _, loaded in pairs(LoadedEmotes) do
            if not loaded then
                return false
            end
        end
        return true
    end
    while not EmotesLoaded() do
        task.wait()
    end
    Loading:Destroy()
    table.sort(Emotes, function(a, b)
        return a.name:lower() < b.name:lower()
    end)

    -- Thumbnail audit is performed per tile below. The previous bulk audit
    -- matched callback content IDs against the original rbxthumb URL, which
    -- can differ in format and let failed/blank thumbnails slip through.
    -- Keep the Emotes data list intact; only unusable visual tiles are skipped.
    if isfile("FavoritedEmotes.txt") then
        local success, data = pcall(function()
            return HttpService:JSONDecode(readfile("FavoritedEmotes.txt"))
        end)
        if success and data then
            FavoritedEmotes = data
        else
            FavoritedEmotes = {}
        end
    else
        writefile("FavoritedEmotes.txt", HttpService:JSONEncode(FavoritedEmotes))
    end
    local UpdatedFavorites = {}
    for _, id in pairs(FavoritedEmotes) do
        if typeof(id) == "number" then
            table.insert(UpdatedFavorites, id)
        elseif typeof(id) == "string" then
            for _, emote in pairs(Emotes) do
                if emote.name == id then
                    table.insert(UpdatedFavorites, emote.id)
                    break
                end
            end
        end
    end
    if #UpdatedFavorites > 0 then
        FavoritedEmotes = UpdatedFavorites
        writefile("FavoritedEmotes.txt", HttpService:JSONEncode(FavoritedEmotes))
    end
    local thumbnailLoadWorkers = 0
    local MAX_THUMBNAIL_WORKERS = 12
    local ContentProvider = game:GetService("ContentProvider")

    -- Keep visible emote numbers synchronized with the actual UIGridLayout order.
    -- Random and non-emote controls are excluded; failed thumbnails never consume a number.
    local function renumberVisibleEmotes()
        local buttons = {}
        for _, child in ipairs(Frame:GetChildren()) do
            if child:IsA("ImageButton") and child:FindFirstChild("number") then
                table.insert(buttons, child)
            end
        end
        table.sort(buttons, function(a, b)
            if a.LayoutOrder == b.LayoutOrder then
                return a.Name < b.Name
            end
            return a.LayoutOrder < b.LayoutOrder
        end)
        local number = 0
        for _, button in ipairs(buttons) do
            if button.Visible then
                number = number + 1
                button.number.Text = tostring(number)
            end
        end
    end

    local function CharacterAdded(Character)
        if not actionPackEnabled or thisGeneration ~= actionPackGeneration then return end
        for _, v in pairs(Frame:GetChildren()) do
            if not v:IsA("UIGridLayout") then
                v:Destroy()
            end
        end
        local Humanoid = WaitForChildOfClass(Character, "Humanoid")
        local Description = Humanoid:WaitForChild("HumanoidDescription", 5) or Instance.new("HumanoidDescription", Humanoid)
        if not actionPackEnabled or thisGeneration ~= actionPackGeneration then return end
        local randomButton = Instance.new("TextButton")
        local ratio = Instance.new("UIAspectRatioConstraint")
        ratio.AspectType = Enum.AspectType.ScaleWithParentSize
        ratio.Parent = randomButton
        randomButton.LayoutOrder = 0
        randomButton.TextColor3 = Color3.new(1, 1, 1)
        randomButton.BorderSizePixel = 0
        randomButton.BackgroundTransparency = 0.5
        randomButton.BackgroundColor3 = Color3.new(0, 0, 0)
        randomButton.TextScaled = true
        randomButton.Text = "Random"
        randomButton:SetAttribute("name", "")
        Corner:Clone().Parent = randomButton
        randomButton.MouseButton1Click:Connect(function()
            if #Emotes > 0 then
                local randomEmote = Emotes[math.random(1, #Emotes)]
                PlayEmote(randomEmote.name, randomEmote.id)
            end
        end)
        randomButton.MouseEnter:Connect(function()
            EmoteName.Text = "Random"
        end)
        randomButton.Parent = Frame
        for i, Emote in ipairs(Emotes) do
            if not actionPackEnabled or thisGeneration ~= actionPackGeneration then return end
            pcall(function()
                Description:AddEmote(Emote.name, Emote.id)
            end)
            local EmoteButton = Instance.new("ImageButton")
            local IsFavorited = table.find(FavoritedEmotes, Emote.id)
            EmoteButton.LayoutOrder = i + ((IsFavorited and 0) or #Emotes)
            EmoteButton.Name = tostring(Emote.id)
            EmoteButton:SetAttribute("name", Emote.name)
            Corner:Clone().Parent = EmoteButton
            EmoteButton.Image = Emote.icon
            EmoteButton.BackgroundTransparency = 1
            EmoteButton.BackgroundColor3 = Color3.new(0, 0, 0)
            EmoteButton.BorderSizePixel = 0
            ratio:Clone().Parent = EmoteButton
            local EmoteNumber = Instance.new("TextLabel")
            EmoteNumber.Name = "number"
            EmoteNumber.TextScaled = true
            EmoteNumber.BackgroundTransparency = 1
            EmoteNumber.TextColor3 = Color3.new(1, 1, 1)
            EmoteNumber.BorderSizePixel = 0
            EmoteNumber.AnchorPoint = Vector2.new(0.5, 0.5)
            EmoteNumber.Size = UDim2.new(0.2, 0, 0.2, 0)
            EmoteNumber.Position = UDim2.new(0.1, 0, 0.9, 0)
            EmoteNumber.Text = tostring(i)
            EmoteNumber.TextXAlignment = Enum.TextXAlignment.Center
            EmoteNumber.TextYAlignment = Enum.TextYAlignment.Center
            local UIStroke = Instance.new("UIStroke")
            UIStroke.Transparency = 0.5
            UIStroke.Parent = EmoteNumber
            EmoteNumber.Parent = EmoteButton
            -- Preload each thumbnail before adding its tile to the grid.
            -- Failed/blank fetches never occupy a UIGridLayout cell.
            -- Limit concurrent requests to keep mobile memory/network load bounded.
            task.spawn(function()
                while thumbnailLoadWorkers >= MAX_THUMBNAIL_WORKERS do
                    if not actionPackEnabled or thisGeneration ~= actionPackGeneration then
                        pcall(function() EmoteButton:Destroy() end)
                        return
                    end
                    task.wait(0.05)
                end
                thumbnailLoadWorkers = thumbnailLoadWorkers + 1
                local fetchStatus = nil
                local preloadOK = pcall(function()
                    ContentProvider:PreloadAsync({Emote.icon}, function(_, status)
                        fetchStatus = status
                    end)
                end)
                thumbnailLoadWorkers = math.max(0, thumbnailLoadWorkers - 1)
                if preloadOK and fetchStatus == Enum.AssetFetchStatus.Success
                    and actionPackEnabled and thisGeneration == actionPackGeneration then
                    EmoteButton.BackgroundTransparency = 0.5
                    EmoteButton.Parent = Frame
                    renumberVisibleEmotes()
                else
                    pcall(function() EmoteButton:Destroy() end)
                end
            end)
            EmoteButton.MouseButton1Click:Connect(function()
                PlayEmote(Emote.name, Emote.id)
            end)
            EmoteButton.MouseEnter:Connect(function()
                EmoteName.Text = Emote.name
            end)
            local Favorite = Instance.new("ImageButton")
            Favorite.Name = "favorite"
            Favorite.Image = IsFavorited and FavoriteOn or FavoriteOff
            Favorite.AnchorPoint = Vector2.new(0.5, 0.5)
            Favorite.Size = UDim2.new(0.4, 0, 0.4, 0)
            Favorite.Position = UDim2.new(0.9, 0, 0.9, 0)
            Favorite.BorderSizePixel = 0
            Favorite.BackgroundTransparency = 1
            Favorite.Parent = EmoteButton
            Favorite.MouseButton1Click:Connect(function()
                local index = table.find(FavoritedEmotes, Emote.id)
                if index then
                    table.remove(FavoritedEmotes, index)
                    Favorite.Image = FavoriteOff
                    EmoteButton.LayoutOrder = i + #Emotes
                else
                    table.insert(FavoritedEmotes, Emote.id)
                    Favorite.Image = FavoriteOn
                    EmoteButton.LayoutOrder = i
                end
                pcall(function()
                    writefile("FavoritedEmotes.txt", HttpService:JSONEncode(FavoritedEmotes))
                end)
                if FavoritesFrame.Visible then
                    EmoteButton.Visible = table.find(FavoritedEmotes, Emote.id) ~= nil
                end
                renumberVisibleEmotes()
            end)
        end
        -- Empty filler tiles removed; only real emote buttons are displayed.
    end
    if LocalPlayer.Character then
        CharacterAdded(LocalPlayer.Character)
    end
    table.insert(actionPackConnections, LocalPlayer.CharacterAdded:Connect(function(newCharacter)
        if actionPackEnabled and thisGeneration == actionPackGeneration then
            CharacterAdded(newCharacter)
        end
    end))
    task.wait(0.15)
    if not actionPackEnabled or thisGeneration ~= actionPackGeneration then
        pcall(function() ScreenGui:Destroy() end)
        return
    end
    if actionPackGui and actionPackGui.Parent then
        actionPackGui.Enabled = true
    end
    game:GetService("StarterGui"):SetCore("SendNotification", {
        Title = "Done!",
        Text = "Emotes gui is here!",
        Duration = 10
    })
    pcall(function()
        game.Players.LocalPlayer.PlayerGui.ContextActionGui:Destroy()
    end)
end

local hiddenMapRoot = nil
local hiddenMapAddedConnection = nil
local hiddenMapGeneration = 0
local hiddenChunksRoot = nil
local hiddenChunksAddedConnection = nil
local hiddenChunksGeneration = 0
local HIDDEN_MAP_BATCH_SIZE = 160
local HIDDEN_CHUNKS_BATCH_SIZE = 160
local function isProtectedMapObject(obj, mapRoot)
    local current = obj
    while current and current ~= mapRoot do
        local n = norm(current.Name)
        if n:find("food", 1, true)
            or n:find("collect", 1, true)
            or n:find("fruit", 1, true)
            or n:find("snack", 1, true)
            or n:find("eat", 1, true)
            or n == "chunks" or n == "chunk" then
            return true
        end
        current = current.Parent
    end
    return false
end
local function hideMapObject(obj, mapRoot)
    if not hiddenMapsEnabled or not obj or obj == mapRoot then return end
    if isProtectedMapObject(obj, mapRoot) then return end
    pcall(function()
        if obj:IsA("BasePart") then
            if hiddenMapOriginals[obj] == nil then
                hiddenMapOriginals[obj] = {kind = "part", value = obj.LocalTransparencyModifier}
            end
            obj.LocalTransparencyModifier = 1
        elseif obj:IsA("Decal") or obj:IsA("Texture") then
            if hiddenMapOriginals[obj] == nil then
                hiddenMapOriginals[obj] = {kind = "texture", value = obj.Transparency}
            end
            obj.Transparency = 1
        elseif obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Beam") then
            if hiddenMapOriginals[obj] == nil then
                hiddenMapOriginals[obj] = {kind = "effect", value = obj.Enabled}
            end
            obj.Enabled = false
        end
    end)
end
local function hideFoodVisual(obj)
    if not hiddenMapsEnabled or not obj then return end
    pcall(function()
        if obj:IsA("BasePart") then
            if hiddenMapOriginals[obj] == nil then
                hiddenMapOriginals[obj] = {kind = "part", value = obj.LocalTransparencyModifier}
            end
            obj.LocalTransparencyModifier = 1
        elseif obj:IsA("Decal") or obj:IsA("Texture") then
            if hiddenMapOriginals[obj] == nil then
                hiddenMapOriginals[obj] = {kind = "texture", value = obj.Transparency}
            end
            obj.Transparency = 1
        elseif obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Beam") then
            if hiddenMapOriginals[obj] == nil then
                hiddenMapOriginals[obj] = {kind = "effect", value = obj.Enabled}
            end
            obj.Enabled = false
        end
    end)
end
local function scanTreeInBatches(root, isCurrent, hideCallback, batchSize)
    task.spawn(function()
        local stack = {}
        local ok, children = pcall(function() return root:GetChildren() end)
        if ok and children then
            for i = #children, 1, -1 do
                stack[#stack + 1] = children[i]
            end
        end
        local processed = 0
        while #stack > 0 do
            if not isCurrent() then break end
            local obj = stack[#stack]
            stack[#stack] = nil
            if obj and obj.Parent then
                hideCallback(obj)
                local childrenOk, descendants = pcall(function() return obj:GetChildren() end)
                if childrenOk and descendants then
                    for i = #descendants, 1, -1 do
                        stack[#stack + 1] = descendants[i]
                    end
                end
            end
            processed = processed + 1
            if processed >= batchSize then
                processed = 0
                RunService.Heartbeat:Wait()
            end
        end
    end)
end
local function bindHiddenChunks(chunksArg)
    local chunks = chunksArg or Workspace:FindFirstChild("Chunks")
    if not chunks then return false end
    if hiddenChunksRoot == chunks then return true end
    if hiddenChunksAddedConnection then
        pcall(function() hiddenChunksAddedConnection:Disconnect() end)
        hiddenChunksAddedConnection = nil
    end
    hiddenChunksRoot = chunks
    hiddenChunksGeneration = hiddenChunksGeneration + 1
    local generation = hiddenChunksGeneration
    hiddenChunksAddedConnection = chunks.DescendantAdded:Connect(function(obj)
        if hiddenMapsEnabled and hiddenChunksRoot == chunks
            and hiddenChunksGeneration == generation then
            hideFoodVisual(obj)
        end
    end)
    scanTreeInBatches(chunks,
        function()
            return hiddenMapsEnabled and hiddenChunksRoot == chunks
                and hiddenChunksGeneration == generation
        end,
        function(obj)
            hideFoodVisual(obj)
        end,
        HIDDEN_CHUNKS_BATCH_SIZE
    )
    return true
end
local function disconnectHiddenMapRoot()
    if hiddenMapAddedConnection then
        pcall(function() hiddenMapAddedConnection:Disconnect() end)
        hiddenMapAddedConnection = nil
    end
    hiddenMapGeneration = hiddenMapGeneration + 1
    hiddenMapRoot = nil
end
local function disconnectHiddenChunksRoot()
    if hiddenChunksAddedConnection then
        pcall(function() hiddenChunksAddedConnection:Disconnect() end)
        hiddenChunksAddedConnection = nil
    end
    hiddenChunksGeneration = hiddenChunksGeneration + 1
    hiddenChunksRoot = nil
end
local function restoreHiddenMap()
    hiddenMapsEnabled = false
    disconnectHiddenMapRoot()
    disconnectHiddenChunksRoot()
    for obj, saved in pairs(hiddenMapOriginals) do
        if obj then
            pcall(function()
                if saved.kind == "part" then
                    obj.LocalTransparencyModifier = saved.value
                elseif saved.kind == "floor" then
                    obj.LocalTransparencyModifier = saved.transparency
                    obj.Color = saved.color
                    obj.Material = saved.material
                elseif saved.kind == "texture" then
                    obj.Transparency = saved.value
                elseif saved.kind == "effect" then
                    obj.Enabled = saved.value
                end
            end)
        end
    end
    table.clear(hiddenMapOriginals)
end
local function bindHiddenMapRoot(mapRoot)
    if not hiddenMapsEnabled or not mapRoot then return false end
    if hiddenMapRoot == mapRoot then return true end
    disconnectHiddenMapRoot()
    hiddenMapRoot = mapRoot
    hiddenMapGeneration = hiddenMapGeneration + 1
    local generation = hiddenMapGeneration
    hiddenMapAddedConnection = mapRoot.DescendantAdded:Connect(function(obj)
        if hiddenMapsEnabled and hiddenMapRoot == mapRoot
            and hiddenMapGeneration == generation then
            hideMapObject(obj, mapRoot)
        end
    end)
    scanTreeInBatches(mapRoot,
        function()
            return hiddenMapsEnabled and hiddenMapRoot == mapRoot
                and hiddenMapGeneration == generation
        end,
        function(obj)
            hideMapObject(obj, mapRoot)
        end,
        HIDDEN_MAP_BATCH_SIZE
    )
    return true
end
local function applyHiddenMap()
    if not hiddenMapsEnabled then return false end
    local mapRoot = Workspace:FindFirstChild("Map")
    if not mapRoot then return false end
    return bindHiddenMapRoot(mapRoot)
end
local function setHiddenMaps(enabled)
    if enabled then
        hiddenMapsEnabled = true
        applyHiddenMap()
        bindHiddenChunks()
        print("[dEnzCreator STAGE 7] Hidden Maps ON. New map objects are hidden immediately; existing objects are processed in background batches.")
    else
        restoreHiddenMap()
        print("[dEnzCreator STAGE 7] Hidden Maps OFF. Original map/chunk visuals restored.")
    end
end


-- ===== MountEiger Hide Maps (STEP 1 engine) =====
-- Detaches the Map/Chunks roots and creates the original grey replacement floor.
local mountEigerMapHidden = false
local mountEigerMapRoot = nil
local mountEigerChunksRoot = nil
local mountEigerBedrock = nil

local function setMountEigerHideMap(enabled)
    if enabled then
        if CFG.Farm then
            warn("[dEnzCreator Hide Maps] Turn Auto Farm OFF before using standalone Hide Maps.")
            return false
        end
        if mountEigerMapHidden then return true end

        mountEigerMapRoot = Workspace:FindFirstChild("Map")
        mountEigerChunksRoot = Workspace:FindFirstChild("Chunks")

        if mountEigerMapRoot then
            mountEigerMapRoot.Parent = nil
        end
        if mountEigerChunksRoot then
            mountEigerChunksRoot.Parent = nil
        end

        mountEigerBedrock = Instance.new("Part")
        mountEigerBedrock.Name = "HiddenEnvironmentBedrock"
        mountEigerBedrock.Anchored = true
        mountEigerBedrock.Size = Vector3.new(8192, 2, 8192)
        mountEigerBedrock.Position = Vector3.new(0, 0, 0)
        mountEigerBedrock.BrickColor = BrickColor.new("grey")
        mountEigerBedrock.Parent = Workspace

        mountEigerMapHidden = true
        print("[dEnzCreator Hide Maps] MountEiger environment hidden.")
        return true
    end

    if mountEigerMapRoot then
        pcall(function()
            mountEigerMapRoot.Parent = Workspace
        end)
    end
    if mountEigerChunksRoot then
        pcall(function()
            mountEigerChunksRoot.Parent = Workspace
        end)
    end
    if mountEigerBedrock and mountEigerBedrock.Parent then
        pcall(function()
            mountEigerBedrock:Destroy()
        end)
    end

    mountEigerMapRoot = nil
    mountEigerChunksRoot = nil
    mountEigerBedrock = nil
    mountEigerMapHidden = false
    print("[dEnzCreator Hide Maps] Environment restored.")
    return true
end

local gui = Instance.new("ScreenGui")
gui.Name = "dEnzCreator_ETW"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 999
gui.Enabled = true
gui.Parent = player:WaitForChild("PlayerGui")
print("[dEnzCreator] Main ScreenGui parented to PlayerGui.")
local frame = Instance.new("Frame")
frame.Name = "Main"
frame.Size = UDim2.fromOffset(140, 0)
frame.AutomaticSize = Enum.AutomaticSize.Y
frame.Position = UDim2.new(0, 12, 0.42, 0)
frame.BackgroundColor3 = Color3.fromRGB(20, 22, 38)
frame.BorderSizePixel = 0
frame.Parent = gui
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 10)
local frameStroke = Instance.new("UIStroke", frame)
frameStroke.Color = Color3.fromRGB(104, 93, 160)
frameStroke.Thickness = 1
local padding = Instance.new("UIPadding", frame)
padding.PaddingTop = UDim.new(0, 3)
padding.PaddingBottom = UDim.new(0, 3)
padding.PaddingLeft = UDim.new(0, 6)
padding.PaddingRight = UDim.new(0, 6)
local layout = Instance.new("UIListLayout", frame)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Padding = UDim.new(0, 3)
local header = Instance.new("Frame")
header.LayoutOrder = 1
header.Size = UDim2.new(1, 0, 0, 26)
header.BackgroundColor3 = Color3.fromRGB(37, 39, 62)
header.BackgroundTransparency = 0
header.BorderSizePixel = 0
header.Parent = frame
Instance.new("UICorner", header).CornerRadius = UDim.new(0, 7)
local headerStroke = Instance.new("UIStroke", header)
headerStroke.Color = Color3.fromRGB(125, 105, 195)
headerStroke.Thickness = 1
local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -52, 1, 0)
title.Position = UDim2.fromOffset(6, 0)
title.BackgroundTransparency = 1
title.Text = "dEnzCreator V2"
title.TextColor3 = Color3.new(1, 1, 1)
title.TextSize = 12
title.Font = Enum.Font.GothamBold
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = header
local minimize = Instance.new("TextButton")
minimize.Size = UDim2.fromOffset(18, 18)
minimize.Position = UDim2.new(1, -40, 0, 4)
minimize.Text = "-"
minimize.TextSize = 11
minimize.Font = Enum.Font.GothamBold
minimize.TextColor3 = Color3.new(1, 1, 1)
minimize.BackgroundColor3 = Color3.fromRGB(49, 48, 76)
minimize.Parent = header
Instance.new("UICorner", minimize).CornerRadius = UDim.new(1, 0)
local close = Instance.new("TextButton")
close.Size = UDim2.fromOffset(18, 18)
close.Position = UDim2.new(1, -20, 0, 4)
close.Text = "X"
close.TextSize = 11
close.Font = Enum.Font.GothamBold
close.TextColor3 = Color3.new(1, 1, 1)
close.BackgroundColor3 = Color3.fromRGB(49, 48, 76)
close.Parent = header
Instance.new("UICorner", close).CornerRadius = UDim.new(1, 0)
local function makeAccordionHeader(name, order, labelText, initiallyExpanded)
    local bar = Instance.new("Frame")
    bar.Name = name .. "Header"
    bar.LayoutOrder = order
    bar.Size = UDim2.new(1, 0, 0, 25)
    bar.BackgroundColor3 = Color3.fromRGB(49, 48, 76)
    bar.BorderSizePixel = 0
    bar.Parent = frame
    Instance.new("UICorner", bar).CornerRadius = UDim.new(0, 6)

    local label = Instance.new("TextLabel")
    label.Name = name .. "Label"
    label.Size = UDim2.new(1, -34, 1, 0)
    label.Position = UDim2.fromOffset(8, 0)
    label.BackgroundTransparency = 1
    label.Text = labelText
    label.TextColor3 = Color3.new(1, 1, 1)
    label.TextSize = 13
    label.Font = Enum.Font.GothamBold
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Parent = bar

    local toggle = Instance.new("TextButton")
    toggle.Name = name .. "ExpandButton"
    toggle.Size = UDim2.fromOffset(22, 24)
    toggle.Position = UDim2.new(1, -25, 0, 3)
    toggle.BackgroundColor3 = Color3.fromRGB(62, 60, 91)
    toggle.BorderSizePixel = 0
    toggle.Text = initiallyExpanded and "-" or "+"
    toggle.TextColor3 = Color3.new(1, 1, 1)
    toggle.TextSize = 13
    toggle.Font = Enum.Font.GothamBold
    toggle.Parent = bar
    Instance.new("UICorner", toggle).CornerRadius = UDim.new(0, 5)
    return bar, toggle
end

local statusFolderHeader, statusFolderButton = makeAccordionHeader("Status", 2, "Status", false)
local STATUS_ACCENT = Color3.fromRGB(54, 125, 170) -- blue/teal category color
statusFolderHeader.BackgroundColor3 = STATUS_ACCENT
statusFolderButton.BackgroundColor3 = STATUS_ACCENT

local statusContent = Instance.new("Frame")
statusContent.Name = "StatusContent"
statusContent.LayoutOrder = 3
statusContent.Size = UDim2.new(1, 0, 0, 0)
statusContent.AutomaticSize = Enum.AutomaticSize.Y
statusContent.BackgroundColor3 = Color3.fromRGB(37, 39, 62)
statusContent.BackgroundTransparency = 0
statusContent.BorderSizePixel = 0
statusContent.Visible = false
statusContent.Parent = frame
Instance.new("UICorner", statusContent).CornerRadius = UDim.new(0, 6)
local statusPadding = Instance.new("UIPadding", statusContent)
statusPadding.PaddingLeft = UDim.new(0, 6)
statusPadding.PaddingRight = UDim.new(0, 6)
statusPadding.PaddingTop = UDim.new(0, 0)
statusPadding.PaddingBottom = UDim.new(0, 0)

local runtimeBlock = Instance.new("TextLabel")
runtimeBlock.Name = "RuntimeBlock"
runtimeBlock.Size = UDim2.new(1, 0, 0, 77)
runtimeBlock.BackgroundTransparency = 1
runtimeBlock.BorderSizePixel = 0
runtimeBlock.RichText = true
runtimeBlock.Text = '<font size="9">Runtime: 0m 0s</font>\n<font size="9">Season Time: 0m 0s</font>\n<font size="9">Actual Time: 0m 0s</font>\n<font size="9">Farm Cycle: 0</font>\n<font size="9">Candy Count: 0</font>\n<font size="9">Ornament Count: 0</font>\n<font size="9">Daily Earning: --</font>'
runtimeBlock.TextColor3 = Color3.fromRGB(240, 243, 248)
runtimeBlock.TextSize = 9
runtimeBlock.Font = Enum.Font.GothamMedium
runtimeBlock.TextXAlignment = Enum.TextXAlignment.Left
runtimeBlock.TextYAlignment = Enum.TextYAlignment.Center
runtimeBlock.Parent = statusContent

-- Battle folder: same scoped accordion construction pattern as Defense.
do
    local BATTLE_ACCENT = Color3.fromRGB(174, 105, 65)
    local battleHeader, battleButton = makeAccordionHeader("Battle", 4, "Battle", false)
    battleHeader.BackgroundColor3 = BATTLE_ACCENT
    battleButton.BackgroundColor3 = BATTLE_ACCENT

    local battleContent = Instance.new("Frame")
    battleContent.Name = "BattleContent"
    battleContent.LayoutOrder = 5
    battleContent.Size = UDim2.new(1, 0, 0, 0)
    battleContent.AutomaticSize = Enum.AutomaticSize.Y
    battleContent.BackgroundTransparency = 1
    battleContent.Visible = false
    battleContent.Parent = frame

    local battleLayout = Instance.new("UIGridLayout", battleContent)
    battleLayout.SortOrder = Enum.SortOrder.LayoutOrder
    battleLayout.CellSize = UDim2.new(0.5, -2, 0, 25)
    battleLayout.CellPadding = UDim2.fromOffset(4, 4)
    battleLayout.FillDirectionMaxCells = 2
    battleLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
    battleLayout.VerticalAlignment = Enum.VerticalAlignment.Top

    local battleExpanded = false
    battleContent:SetAttribute("Expanded", false)
    battleButton.Activated:Connect(function()
        battleExpanded = not battleExpanded
        battleContent:SetAttribute("Expanded", battleExpanded)
        battleContent.Visible = battleExpanded
        battleButton.Text = battleExpanded and "-" or "+"
    end)
    -- PlayerGrab implementation (standalone behavior, scoped to Battle).
    do
        -- dEnzCreator | PlayerGrab standalone test
        -- Source method: MountEiger.lua (6).txt, PlayerGrab implementation.
        -- Standalone wrapper only: supplies the services/theme and launches the UI.
        -- Behavior retained from source: player roster, manual target selection,
        -- one-shot 360-degree positioning, then the game's Grab event.

        local Players = game:GetService("Players")
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local CoreGui = game:GetService("CoreGui")
        local UserInputService = game:GetService("UserInputService")
        local LocalPlayer = Players.LocalPlayer
        local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
        local TweenService = game:GetService("TweenService")

        local UI = { Theme = {
            Background = Color3.fromRGB(7, 10, 27),
            Header = Color3.fromRGB(7, 10, 27),
            Border = Color3.fromRGB(83, 99, 226),
            Text = Color3.fromRGB(245, 247, 255),
            Muted = Color3.fromRGB(190, 197, 220),
            Off = Color3.fromRGB(15, 20, 43),
            Auto = Color3.fromRGB(17, 103, 190),
            Row = Color3.fromRGB(17, 22, 48),
        } }

        local grabPlayerUI = nil

        local function CreatePlayerGrabUI()
            if grabPlayerUI then
                pcall(function() grabPlayerUI:Destroy() end)
                grabPlayerUI = nil
            end

            local GUI_NAME = "dEnzCreator_PlayerGrab_MANUAL"
            local GRAB_RADIUS_GAP = 1.0 -- clear space between the two character body bounds
            local C = {
                bg = UI.Theme.Background,
                panel = UI.Theme.Background,
                header = UI.Theme.Header,
                row = UI.Theme.Row,
                on = UI.Theme.Auto,
                off = UI.Theme.Off,
                text = UI.Theme.Text,
                muted = UI.Theme.Muted,
                stroke = UI.Theme.Border,
                warn = Color3.fromRGB(255, 180, 90),
                execute = Color3.fromRGB(30, 145, 88),
            }

            local function make(className, props, parentObject)
                local obj = Instance.new(className)
                for key, value in pairs(props) do obj[key] = value end
                obj.Parent = parentObject
                return obj
            end
            local function round(obj, radius)
                make("UICorner", {CornerRadius = UDim.new(0, radius)}, obj)
            end

            pcall(function()
                local old = CoreGui:FindFirstChild(GUI_NAME) or PlayerGui:FindFirstChild(GUI_NAME)
                if old then old:Destroy() end
            end)

            local gui = Instance.new("ScreenGui")
            gui.Name = GUI_NAME
            gui.ResetOnSpawn = false
            gui.IgnoreGuiInset = true
            gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    local parentOK = pcall(function() gui.Parent = CoreGui end)
    if not parentOK or not gui.Parent then gui.Parent = PlayerGui end

            -- Match PlayerGrab width to the dEnzCreator V2 main panel's X offset.
            local panel = make("Frame", {
                Name = "PlayerGrabPanel",
                Size = UDim2.fromOffset(140, 200),
                Position = UDim2.new(0, 18, 0.27, 0),
                BackgroundColor3 = C.panel,
                BorderSizePixel = 0,
                ClipsDescendants = true,
            }, gui)
            round(panel, 11)
            make("UIStroke", {Color = C.stroke, Thickness = 2, Transparency = 0.12}, panel)

            local header = make("Frame", {
                Name = "Header", Size = UDim2.new(1, 0, 0, 34),
                BackgroundColor3 = C.header, BorderSizePixel = 0, Active = true,
            }, panel)
            round(header, 10)
            make("Frame", {
                Position = UDim2.new(0, 0, 1, -9), Size = UDim2.new(1, 0, 0, 9),
                BackgroundColor3 = C.header, BorderSizePixel = 0,
            }, header)
            make("TextLabel", {
                BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 0),
                Size = UDim2.new(1, -83, 1, 0), Font = Enum.Font.GothamBold,
                Text = "PlayerGrab", TextColor3 = C.text, TextSize = 11,
                TextXAlignment = Enum.TextXAlignment.Left,
            }, header)
            local refresh = make("TextButton", {
                Position = UDim2.new(1, -65, 0, 5), Size = UDim2.fromOffset(35, 24),
                BackgroundColor3 = C.row, BorderSizePixel = 0, Text = "Refresh",
                TextColor3 = C.text, Font = Enum.Font.GothamMedium, TextSize = 8,
            }, header)
            round(refresh, 6)
            local close = make("TextButton", {
                Position = UDim2.new(1, -28, 0, 5), Size = UDim2.fromOffset(23, 24),
                BackgroundColor3 = C.row, BorderSizePixel = 0, Text = "X",
                TextColor3 = C.text, Font = Enum.Font.GothamBold, TextSize = 15,
            }, header)
            round(close, 7)

            -- Status line removed to maximize visible player rows.
            local status = nil
            local list = make("ScrollingFrame", {
                Name = "PlayerList", Position = UDim2.fromOffset(8, 39),
                Size = UDim2.new(1, -16, 0, 154), BackgroundColor3 = C.row,
                BackgroundTransparency = 0, BorderSizePixel = 0,
                ScrollBarThickness = 2, ScrollBarImageColor3 = C.muted,
                CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
            }, panel)
            round(list, 6)
            local listLayout = make("UIListLayout", {
                Padding = UDim.new(0, 1), SortOrder = Enum.SortOrder.LayoutOrder,
            }, list)
            make("UIPadding", {
                PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 2),
                PaddingLeft = UDim.new(0, 3), PaddingRight = UDim.new(0, 3),
            }, list)

        -- Fixed floating Grab control: black translucent circle, oversized silver gesture icon,
        -- and dEnzCreator-purple double ring. Position is intentionally locked.
        local grabPurple = Color3.fromRGB(157, 105, 255)
        local floatingOuterRing = make("Frame", {
            Name = "FloatingGrabOuterPurpleRing", AnchorPoint = Vector2.new(1, 0),
            Position = UDim2.new(1, -8, 0.24, 0), Size = UDim2.fromOffset(56, 56),
            BackgroundTransparency = 1, BorderSizePixel = 0,
            ZIndex = 19, Active = false, Selectable = false,
        }, gui)
        round(floatingOuterRing, 28)
        make("UIStroke", {
            Color = grabPurple, Thickness = 2, Transparency = 0.08,
        }, floatingOuterRing)

        local floating = make("TextButton", {
            Name = "FloatingExecuteButton", AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(50, 50),
            -- Plain orange fill; purple double-ring provides the dEnzCreator accent.
            -- No emoji/text glyph, avoiding broken-font characters on mobile.
            BackgroundColor3 = Color3.fromRGB(174, 105, 65), BackgroundTransparency = 0.08,
            BorderSizePixel = 0, Text = "",
            AutoButtonColor = false, ZIndex = 20,
        }, floatingOuterRing)
        round(floating, 25)
        make("UIStroke", {
            Color = grabPurple, Thickness = 2, Transparency = 0,
        }, floating)

            local reopen = make("TextButton", {
                Name = "ReopenPlayerGrab", Position = UDim2.fromOffset(18, 70),
                Size = UDim2.fromOffset(92, 28), BackgroundColor3 = C.header,
                BorderSizePixel = 0, Text = "PlayerGrab", TextColor3 = C.text,
                Font = Enum.Font.GothamBold, TextSize = 10, Visible = false,
            }, gui)
            round(reopen, 8)

            local selectedTarget, rowButtons = nil, {}
            local busy = false
            local runGeneration = 0
            local lastGrabAt = 0
            local GRAB_DEBOUNCE = 0.25
            local connections = {}
            local function track(connection)
                table.insert(connections, connection)
                return connection
            end
            local function setStatus(message, color)
                -- Status text is intentionally hidden; the compact list keeps room for 8 players.
            end
            local function setTarget(player)
                selectedTarget = player
                for userId, button in pairs(rowButtons) do
                    if button and button.Parent then
                        local active = player and userId == player.UserId
                        button.BackgroundColor3 = active and C.on or C.off
                        button.Text = active and "ON" or "OFF"
                    end
                end
                if player then setStatus("Target: @" .. player.Name, C.on)
                else setStatus("OFF | Choose a player", C.muted) end
            end
            local function getAliveCharacter(player)
                local char = player and player.Character
                if not char then return nil, nil, nil end
                local hum = char:FindFirstChildOfClass("Humanoid")
                local root = char:FindFirstChild("HumanoidRootPart")
                if not hum or not root or hum.Health <= 0 then return nil, nil, nil end
                return char, hum, root
            end

            local function executeOnce()
                if busy then setStatus("Grab request is processing", C.warn); return end
                if os.clock() - lastGrabAt < GRAB_DEBOUNCE then
                    setStatus("Short cooldown | select target again", C.warn)
                    return
                end
                local target = selectedTarget
                if not target or target.Parent ~= Players then
                    setStatus("Turn ON one player first", C.warn); return
                end
                local myChar, myHum, myRoot = getAliveCharacter(LocalPlayer)
                local targetChar, targetHum, targetRoot = getAliveCharacter(target)
                if not myChar or not myHum or not myRoot or not targetChar or not targetHum or not targetRoot then
                    setStatus("Your character / target is not ready", C.warn); return
                end

                local characterEvents = myChar:FindFirstChild("Events")
                local remoteGrab = characterEvents and characterEvents:FindFirstChild("Grab")
                local localEvents = ReplicatedStorage:FindFirstChild("LocalEvents")
                local localGrab = localEvents and localEvents:FindFirstChild("Grab")
                local useRemote = remoteGrab and remoteGrab:IsA("RemoteEvent")
                local useLocal = localGrab and localGrab:IsA("BindableEvent")
                if not useRemote and not useLocal then
                    setStatus("Grab event not found", C.warn); return
                end

                -- 360-degree placement: choose a fresh horizontal angle on every press.
                -- Keep a 1-stud clear gap between the projected body bounds, regardless of direction.
                local angle = math.random() * (math.pi * 2)
                local radial = Vector3.new(math.cos(angle), 0, math.sin(angle))
                local function projectedHalfExtent(size, direction)
                    return (math.abs(direction.X) * size.X + math.abs(direction.Z) * size.Z) * 0.5
                end
                local bodyDistance = projectedHalfExtent(targetRoot.Size, radial)
                    + projectedHalfExtent(myRoot.Size, radial)
                    + GRAB_RADIUS_GAP
                local destination = targetRoot.Position + radial * bodyDistance
                local targetFootY = targetRoot.Position.Y - targetHum.HipHeight - (targetRoot.Size.Y * 0.5)
                local myStandingHeight = myHum.HipHeight + (myRoot.Size.Y * 0.5)
                local desiredPosition = Vector3.new(destination.X, targetFootY + myStandingHeight, destination.Z)
                local desiredCFrame = CFrame.lookAt(desiredPosition, targetRoot.Position, Vector3.yAxis)
                local pivotRelativeToRoot = myRoot.CFrame:ToObjectSpace(myChar:GetPivot())
                local desiredPivot = desiredCFrame * pivotRelativeToRoot

                runGeneration += 1
                local thisRun = runGeneration
                busy = true
                lastGrabAt = os.clock()
                setStatus("360Ãƒâ€šÃ‚Â° positioning | @" .. target.Name, C.on)
                local moved, moveError = pcall(function() myChar:PivotTo(desiredPivot) end)
                if not moved then
                    busy = false
                    setStatus("Teleport positioning failed: " .. tostring(moveError), C.warn)
                    return
                end

                -- One-shot action: random 360Ãƒâ€šÃ‚Â° placement at a 1-stud body gap, then Grab.
                -- No origin save, return teleport, wait loop, follow loop, or automatic retry.
                if thisRun ~= runGeneration or not gui.Parent then busy = false; return end
                local fired, fireError = pcall(function()
                    if useRemote then
                        remoteGrab:FireServer(false, false, true)
                    else
                        localGrab:Fire()
                    end
                end)
                busy = false
                if fired then
                    local path = useRemote and "Character.Events RemoteEvent" or "LocalEvents BindableEvent fallback"
                    setStatus("Grab sent | @" .. target.Name .. " (" .. path .. ")", useRemote and C.on or C.warn)
                else
                    setStatus("Grab trigger failed: " .. tostring(fireError), C.warn)
                end
            end

            local function updatePanelHeight()
                -- Fixed 140ÃƒÆ’Ã¢â‚¬â€200 outer dimensions; the player list scrolls when needed.
                panel.Size = UDim2.fromOffset(140, 200)
                list.Size = UDim2.new(1, -16, 0, 154)
                list.CanvasPosition = Vector2.new(0, 0)
            end

            local function refreshPlayers()
                for _, child in ipairs(list:GetChildren()) do
                    if child ~= listLayout and not child:IsA("UIPadding") and child:IsA("GuiObject") then
                        child:Destroy()
                    end
                end
                rowButtons = {}
                local roster, seenUserIds = {}, {}
                for _, player in ipairs(Players:GetPlayers()) do
                    if player ~= LocalPlayer and not seenUserIds[player.UserId] then
                        seenUserIds[player.UserId] = true
                        table.insert(roster, player)
                    end
                end
                table.sort(roster, function(a, b)
                    local an, bn = a.Name:lower(), b.Name:lower()
                    if an == bn then return a.UserId < b.UserId end
                    return an < bn
                end)
                if selectedTarget and selectedTarget.Parent ~= Players then selectedTarget = nil end
                updatePanelHeight()
                if #roster == 0 then
                    make("TextLabel", {
                        Name = "EmptyLabel", Size = UDim2.new(1, -4, 0, 24),
                        BackgroundTransparency = 1, Text = "No other players",
                        TextColor3 = C.muted, Font = Enum.Font.Gotham, TextSize = 9,
                    }, list)
                    setTarget(nil)
                    return
                end
                for index, player in ipairs(roster) do
                    local row = make("Frame", {
                        Name = "Player_" .. player.UserId, Size = UDim2.new(1, -4, 0, 16),
                        BackgroundColor3 = C.row, BorderSizePixel = 0, LayoutOrder = index,
                    }, list)
                    round(row, 6)
                    make("TextLabel", {
                        BackgroundTransparency = 1, Position = UDim2.fromOffset(7, 0),
                        Size = UDim2.new(1, -42, 1, 0), Font = Enum.Font.GothamMedium,
                        Text = player.DisplayName .. "  (@" .. player.Name .. ")",
                        TextColor3 = C.text, TextSize = 8,
                        TextTruncate = Enum.TextTruncate.AtEnd,
                        TextXAlignment = Enum.TextXAlignment.Left,
                    }, row)
                    local toggle = make("TextButton", {
                        Position = UDim2.new(1, -34, 0, 1), Size = UDim2.fromOffset(29, 14),
                        BackgroundColor3 = selectedTarget == player and C.on or C.off,
                        BorderSizePixel = 0, Text = selectedTarget == player and "ON" or "OFF",
                        TextColor3 = C.text, Font = Enum.Font.GothamBold, TextSize = 8,
                        AutoButtonColor = true,
                    }, row)
                    round(toggle, 12)
                    rowButtons[player.UserId] = toggle
                    track(toggle.Activated:Connect(function()
                        if selectedTarget == player then setTarget(nil) else setTarget(player) end
                    end))
                end
                if selectedTarget then setStatus("Target: @" .. selectedTarget.Name, C.on)
                else setStatus("OFF | Choose a player", C.muted) end
            end

            track(refresh.Activated:Connect(refreshPlayers))
        track(floating.Activated:Connect(executeOnce))
                track(close.Activated:Connect(function()
                    reopen.Position = panel.Position
                    panel.Visible = false
                    reopen.Visible = true
                end))

            -- The minimized PlayerGrab chip is draggable too. Dragging it moves
            -- the restored panel's anchor; a click without movement reopens it.
            local reopenDragging = false
            local reopenDragInput = nil
            local reopenDragStart = nil
            local reopenStartPosition = nil
            local reopenWasDragged = false

            track(reopen.InputBegan:Connect(function(input)
                if input.UserInputType ~= Enum.UserInputType.MouseButton1
                    and input.UserInputType ~= Enum.UserInputType.Touch then
                    return
                end
                reopenDragging = true
                reopenWasDragged = false
                reopenDragInput = input
                reopenDragStart = input.Position
                reopenStartPosition = reopen.Position
            end))

            track(UserInputService.InputChanged:Connect(function(input)
                if not reopenDragging then return end
                if input == reopenDragInput
                    or input.UserInputType == Enum.UserInputType.MouseMovement then
                    local delta = input.Position - reopenDragStart
                    if math.abs(delta.X) > 4 or math.abs(delta.Y) > 4 then
                        reopenWasDragged = true
                    end
                    local movedPosition = UDim2.new(
                        reopenStartPosition.X.Scale,
                        reopenStartPosition.X.Offset + delta.X,
                        reopenStartPosition.Y.Scale,
                        reopenStartPosition.Y.Offset + delta.Y
                    )
                    reopen.Position = movedPosition
                    panel.Position = movedPosition
                end
            end))

            track(UserInputService.InputEnded:Connect(function(input)
                if input == reopenDragInput
                    or input.UserInputType == Enum.UserInputType.MouseButton1 then
                    reopenDragging = false
                    reopenDragInput = nil
                end
            end))

            track(reopen.Activated:Connect(function()
                if reopenWasDragged then
                    reopenWasDragged = false
                    return
                end
                panel.Position = reopen.Position
                panel.Visible = true
                reopen.Visible = false
            end))

            -- The player panel header remains draggable; the floating EXEC button stays fixed.
            local dragging, dragStart, startPosition = false, nil, nil
            track(header.InputBegan:Connect(function(input)
                if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                    dragging = true
                    dragStart = input.Position
                    startPosition = panel.Position
                    track(input.Changed:Connect(function()
                        if input.UserInputState == Enum.UserInputState.End then dragging = false end
                    end))
                end
            end))
            track(UserInputService.InputChanged:Connect(function(input)
                if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
                    local delta = input.Position - dragStart
                    panel.Position = UDim2.new(startPosition.X.Scale, startPosition.X.Offset + delta.X,
                        startPosition.Y.Scale, startPosition.Y.Offset + delta.Y)
                end
            end))
            track(gui.Destroying:Connect(function()
                runGeneration += 1
                busy = false
                selectedTarget = nil
                for _, connection in ipairs(connections) do
                    if connection and connection.Connected then pcall(function() connection:Disconnect() end) end
                end
                table.clear(connections)
            end))

            refreshPlayers()
            grabPlayerUI = gui
            return gui
        end
            local function TogglePlayerGrabUI(enabled)
                if enabled then
                    if not grabPlayerUI then
                        CreatePlayerGrabUI()
                    end
                elseif grabPlayerUI then
                    local oldGui = grabPlayerUI
                    grabPlayerUI = nil
                    pcall(function()
                        oldGui:Destroy()
                    end)
                end
            end

        local playerGrabEnabled = false
        local playerGrabToggle = Instance.new("TextButton")
        playerGrabToggle.Name = "PlayerGrabToggle"
        playerGrabToggle.LayoutOrder = 1
        playerGrabToggle.Size = UDim2.new(0.5, -2, 0, 25)
        playerGrabToggle.BackgroundColor3 = Color3.fromRGB(54, 52, 76)
        playerGrabToggle.BorderSizePixel = 0
        playerGrabToggle.Text = "PlayerGrab"
        playerGrabToggle.TextColor3 = Color3.new(1, 1, 1)
        playerGrabToggle.TextSize = 9
        playerGrabToggle.Font = Enum.Font.GothamSemibold
        playerGrabToggle.TextWrapped = true
        playerGrabToggle.Parent = battleContent
        Instance.new("UICorner", playerGrabToggle).CornerRadius = UDim.new(0, 7)

        local function setPlayerGrabEnabled(enabled)
            playerGrabEnabled = enabled == true
            playerGrabToggle.BackgroundColor3 = playerGrabEnabled and BATTLE_ACCENT or Color3.fromRGB(54, 52, 76)
            if playerGrabEnabled then
                local ok, err = pcall(function() TogglePlayerGrabUI(true) end)
                if not ok then
                    playerGrabEnabled = false
                    playerGrabToggle.BackgroundColor3 = Color3.fromRGB(54, 52, 76)
                    warn("[dEnzCreator] PlayerGrab open failed: " .. tostring(err))
                end
            else
                pcall(function() TogglePlayerGrabUI(false) end)
            end
        end

        playerGrabToggle.Activated:Connect(function()
            setPlayerGrabEnabled(not playerGrabEnabled)
        end)

        gui.Destroying:Connect(function()
            playerGrabEnabled = false
            pcall(function() TogglePlayerGrabUI(false) end)
        end)
    end

    -- Blink Grab: MountEiger REV5 BLINKGRAB_PANEL_FIX implementation.
    -- Kept in its own scope so it cannot overwrite PlayerGrab's private variables.
    do
        local Players = game:GetService("Players")
        local CoreGui = game:GetService("CoreGui")
        local RunService = game:GetService("RunService")
        local UserInputService = game:GetService("UserInputService")
        local LocalPlayer = Players.LocalPlayer

        local UI = { Theme = {
            Background = Color3.fromRGB(7, 10, 27),
            Header = Color3.fromRGB(7, 10, 27),
            Border = Color3.fromRGB(83, 99, 226),
            Text = Color3.fromRGB(245, 247, 255),
            Muted = Color3.fromRGB(190, 197, 220),
            Off = Color3.fromRGB(15, 20, 43),
            Auto = Color3.fromRGB(17, 103, 190),
            Row = Color3.fromRGB(17, 22, 48),
        } }

        local teleportGrabUI = nil
        local teleportGrabStop = nil
        local teleportGrabCleanup = nil

        -- Original MountEiger Blink Grab panel and follow/grab cycle.
        local function CreateTeleportGrabUI()
            if teleportGrabUI then
                teleportGrabUI:Destroy()
                teleportGrabUI = nil
            end
            local FOLLOW_CLEARANCE = 1.0 -- jarak kosong adaptif antar badan
            local GRAB_RETRY_INTERVAL = 0.12 -- uji respons cepat; satu request per interval
            local SAFETY_TIMEOUT = 45
            local RETURN_TO_ORIGIN = true
            local GUI_NAME = "DENZ_TP_GRAB_AUTO_V19"

            pcall(function()
                local old = (gethui and gethui():FindFirstChild(GUI_NAME))
                    or CoreGui:FindFirstChild(GUI_NAME)
                    or LocalPlayer:WaitForChild("PlayerGui"):FindFirstChild(GUI_NAME)
                if old then old:Destroy() end
            end)

            local gui = Instance.new("ScreenGui")
            gui.Name = GUI_NAME
            gui.ResetOnSpawn = false
            gui.IgnoreGuiInset = true
            local parented = false
            pcall(function()
                if type(gethui) == "function" then
                    local h = gethui()
                    if typeof(h) == "Instance" then
                        gui.Parent = h
                        parented = gui.Parent == h
                    end
                end
            end)
            if not parented then
                pcall(function()
                    gui.Parent = CoreGui
                    parented = gui.Parent == CoreGui
                end)
            end
            if not parented then gui.Parent = LocalPlayer:WaitForChild("PlayerGui") end

            local panel = Instance.new("Frame")
            panel.Name = "BlinkGrabPanel"
            panel.Size = UDim2.fromOffset(140, 200)
            panel.Position = UDim2.new(0, 18, 0.27, 0)
            panel.BackgroundColor3 = UI.Theme.Background
            panel.BorderSizePixel = 0
            panel.ClipsDescendants = true
            panel.Parent = gui
            Instance.new("UICorner", panel).CornerRadius = UDim.new(0, 11)
            local stroke = Instance.new("UIStroke")
            stroke.Color = UI.Theme.Border
            stroke.Thickness = 2
            stroke.Transparency = 0.12
            stroke.Parent = panel

            -- Match PlayerGrab's 34px header, title treatment, and close control.
            local header = Instance.new("Frame")
            header.Name = "Header"
            header.Size = UDim2.new(1, 0, 0, 34)
            header.BackgroundColor3 = UI.Theme.Header
            header.BorderSizePixel = 0
            header.Active = true
            header.Parent = panel
            Instance.new("UICorner", header).CornerRadius = UDim.new(0, 10)
            local headerFill = Instance.new("Frame")
            headerFill.Position = UDim2.new(0, 0, 1, -9)
            headerFill.Size = UDim2.new(1, 0, 0, 9)
            headerFill.BackgroundColor3 = UI.Theme.Header
            headerFill.BorderSizePixel = 0
            headerFill.Parent = header

            local reopen = Instance.new("TextButton")
            reopen.Name = "ReopenBlinkGrab"
            reopen.Position = UDim2.fromOffset(18, 70)
            reopen.Size = UDim2.fromOffset(92, 28)
            reopen.BackgroundColor3 = UI.Theme.Header
            reopen.BorderSizePixel = 0
            reopen.Text = "Blink Grab"
            reopen.TextColor3 = UI.Theme.Text
            reopen.Font = Enum.Font.GothamBold
            reopen.TextSize = 10
            reopen.Visible = false
            reopen.Parent = gui
            Instance.new("UICorner", reopen).CornerRadius = UDim.new(0, 8)

            local title = Instance.new("TextLabel")
            title.Name = "Title"
            title.BackgroundTransparency = 1
            title.Position = UDim2.fromOffset(10, 0)
            title.Size = UDim2.new(1, -83, 1, 0)
            title.Text = "Blink Grab"
            title.TextColor3 = UI.Theme.Text
            title.TextSize = 11
            title.Font = Enum.Font.GothamBold
            title.TextXAlignment = Enum.TextXAlignment.Left
            title.Parent = header

            local refresh = Instance.new("TextButton")
            refresh.Name = "RefreshButton"
            refresh.Position = UDim2.new(1, -65, 0, 5)
            refresh.Size = UDim2.fromOffset(35, 24)
            refresh.BackgroundColor3 = UI.Theme.Row
            refresh.BorderSizePixel = 0
            refresh.Text = "Refresh"
            refresh.TextColor3 = UI.Theme.Text
            refresh.Font = Enum.Font.GothamMedium
            refresh.TextSize = 8
            refresh.Parent = header
            Instance.new("UICorner", refresh).CornerRadius = UDim.new(0, 6)

            local close = Instance.new("TextButton")
            close.Name = "CloseButton"
            close.Position = UDim2.new(1, -28, 0, 5)
            close.Size = UDim2.fromOffset(23, 24)
            close.BackgroundColor3 = UI.Theme.Row
            close.BorderSizePixel = 0
            close.Text = "X"
            close.TextColor3 = UI.Theme.Text
            close.Font = Enum.Font.GothamBold
            close.TextSize = 15
            close.Parent = header
            Instance.new("UICorner", close).CornerRadius = UDim.new(0, 7)

            local playerList = Instance.new("ScrollingFrame")
            playerList.Name = "PlayerList"
            playerList.Size = UDim2.new(1, -16, 0, 154)
            playerList.Position = UDim2.fromOffset(8, 39)
            playerList.BackgroundColor3 = UI.Theme.Row
            playerList.BorderSizePixel = 0
            playerList.ScrollBarThickness = 2
            playerList.AutomaticCanvasSize = Enum.AutomaticSize.Y
            playerList.CanvasSize = UDim2.new()
            playerList.Parent = panel
            Instance.new("UICorner", playerList).CornerRadius = UDim.new(0, 6)
            local layout = Instance.new("UIListLayout")
            layout.Padding = UDim.new(0, 1)
            layout.SortOrder = Enum.SortOrder.LayoutOrder
            layout.Parent = playerList
            local listPadding = Instance.new("UIPadding")
            listPadding.PaddingTop = UDim.new(0, 2)
            listPadding.PaddingBottom = UDim.new(0, 2)
            listPadding.PaddingLeft = UDim.new(0, 3)
            listPadding.PaddingRight = UDim.new(0, 3)
            listPadding.Parent = playerList

            local selectedTarget, running, runToken = nil, false, 0
            local followConnection = nil
            local targetButtons = {}
            local NORMAL_ROW_COLOR = UI.Theme.Off
            local ACTIVE_ROW_COLOR = UI.Theme.Auto

            local function updateTargetRowColors()
                for player, button in pairs(targetButtons) do
                    if button and button.Parent then
                        local active = running and player == selectedTarget
                        button.BackgroundColor3 = active and ACTIVE_ROW_COLOR or NORMAL_ROW_COLOR
                        button.Text = active and "ON" or "OFF"
                    end
                end
            end
            local cycleState = "OFF"
            local grabSentAt = 0
            local targetYBeforeGrab = nil
            local successPauseUntil = 0
            local GRAB_SUCCESS_RISE = 1.25
            local GRAB_SUCCESS_WINDOW = 0.55
            local SUCCESS_PAUSE = 0.20
            local CYCLE_RETRY_DELAY = GRAB_RETRY_INTERVAL

            -- Status text intentionally omitted to match PlayerGrab's compact layout.
            local function setStatus(message, color)
                -- No visible status label; keep the original worker flow unchanged.
            end

            local function getAliveCharacter(who)
                local character = who and who.Character
                if not character then return nil, nil, nil end
                local humanoid = character:FindFirstChildOfClass("Humanoid")
                local root = character:FindFirstChild("HumanoidRootPart")
                if not humanoid or not root or humanoid.Health <= 0 then return nil, nil, nil end
                return character, humanoid, root
            end

            local function stopFollow()
                if followConnection then
                    followConnection:Disconnect()
                    followConnection = nil
                end
            end

            local originPivot = nil
            local huntStartedAt = 0

            local function stopRun(reason)
                running = false
                runToken += 1
                stopFollow()
                cycleState = "OFF"
                if RETURN_TO_ORIGIN and originPivot then
                    local currentCharacter = LocalPlayer.Character
                    if currentCharacter then
                        pcall(function()
                            currentCharacter:PivotTo(originPivot)
                        end)
                    end
                end
                originPivot = nil
                updateTargetRowColors()
                setStatus(reason or "OFF", Color3.fromRGB(255, 180, 90))
            end

            teleportGrabStop = stopRun

            local dragging = false
            local dragMoved = false
            local dragInput = nil
            local dragStart = nil
            local panelStartPosition = nil
            local reopenStartPosition = nil
            local inputChangedConnection = nil
            local inputEndedConnection = nil

            local function beginPanelDrag(input, source)
                if input.UserInputType ~= Enum.UserInputType.MouseButton1
                    and input.UserInputType ~= Enum.UserInputType.Touch then
                    return
                end
                dragging = true
                dragMoved = false
                dragInput = input
                dragStart = input.Position
                panelStartPosition = panel.Position
                reopenStartPosition = reopen.Position
            end

            -- Drag the full panel from its header. Refresh and X retain their click actions.
            header.InputBegan:Connect(function(input)
                beginPanelDrag(input, "panel")
            end)

            -- The minimized chip is also a drag handle; moving it repositions the restored panel.
            reopen.InputBegan:Connect(function(input)
                beginPanelDrag(input, "reopen")
            end)

            inputChangedConnection = UserInputService.InputChanged:Connect(function(input)
                if not dragging then return end
                if input == dragInput
                    or input.UserInputType == Enum.UserInputType.MouseMovement then
                    local delta = input.Position - dragStart
                    if math.abs(delta.X) > 4 or math.abs(delta.Y) > 4 then
                        dragMoved = true
                    end
                    panel.Position = UDim2.new(
                        panelStartPosition.X.Scale,
                        panelStartPosition.X.Offset + delta.X,
                        panelStartPosition.Y.Scale,
                        panelStartPosition.Y.Offset + delta.Y
                    )
                    reopen.Position = UDim2.new(
                        panelStartPosition.X.Scale,
                        panelStartPosition.X.Offset + delta.X,
                        panelStartPosition.Y.Scale,
                        panelStartPosition.Y.Offset + delta.Y
                    )
                end
            end)

            inputEndedConnection = UserInputService.InputEnded:Connect(function(input)
                if input == dragInput
                    or input.UserInputType == Enum.UserInputType.MouseButton1 then
                    dragging = false
                    dragInput = nil
                end
            end)

            local closeConnection = close.Activated:Connect(function()
                if running then
                    stopRun("OFF | Blink Grab panel closed")
                end
                reopen.Position = panel.Position
                panel.Visible = false
                reopen.Visible = true
            end)
            local reopenConnection = reopen.Activated:Connect(function()
                if dragMoved then
                    dragMoved = false
                    return
                end
                panel.Position = reopen.Position
                panel.Visible = true
                reopen.Visible = false
            end)

            local function sendGrabRequest()
                local replicatedStorage = game:GetService("ReplicatedStorage")
                local localEvents = replicatedStorage:FindFirstChild("LocalEvents")
                local grabEvent = localEvents and localEvents:FindFirstChild("Grab")

                if not grabEvent or not grabEvent:IsA("BindableEvent") then
                    return false, "ReplicatedStorage.LocalEvents.Grab (BindableEvent) tidak ditemukan"
                end

                local ok, err = pcall(function()
                    grabEvent:Fire()
                end)
                if not ok then return false, tostring(err) end
                return true
            end

            local function beginTarget(target)
                selectedTarget = target
                setStatus("Target dipilih | follow aktif", Color3.fromRGB(100, 220, 150))
            end

            local function startHunt()
                local target = selectedTarget
                if not target then
                    setStatus("Pilih target dahulu", Color3.fromRGB(255, 180, 90))
                    return
                end

                local _, _, myRoot = getAliveCharacter(LocalPlayer)
                local _, _, targetRoot = getAliveCharacter(target)
                if not myRoot or not targetRoot then
                    setStatus("Character / target belum siap", Color3.fromRGB(255, 180, 90))
                    return
                end

                running = true
                runToken += 1
                local token = runToken
                originPivot = LocalPlayer.Character:GetPivot()
                huntStartedAt = os.clock()
                cycleState = "FOLLOW"
                grabSentAt = 0
                targetYBeforeGrab = nil
                successPauseUntil = 0
                updateTargetRowColors()
                setStatus("ON | memburu @" .. target.Name, Color3.fromRGB(100, 220, 150))

                followConnection = RunService.Heartbeat:Connect(function()
                    if not running or token ~= runToken then return end
                    if not target or target.Parent ~= Players then
                        stopRun("Target keluar | OFF")
                        return
                    end

                    local targetCharacter, targetHumanoid, currentTargetRoot = getAliveCharacter(target)
                    local myCharacter, myHumanoid, currentMyRoot = getAliveCharacter(LocalPlayer)
                    if not targetCharacter or not targetHumanoid or not currentTargetRoot
                        or not myCharacter or not myHumanoid or not currentMyRoot then
                        stopRun("Character hilang / mati | OFF")
                        return
                    end

                    local now = os.clock()
                    if SAFETY_TIMEOUT > 0 and now - huntStartedAt >= SAFETY_TIMEOUT then
                        stopRun("Safety timeout | OFF")
                        return
                    end

                    -- Setelah target terangkat, hentikan follow dan Grab sejenak,
                    -- lalu mulai siklus berburu target yang sama selama ON.
                    if cycleState == "SUCCESS_PAUSE" then
                        if now < successPauseUntil then
                            return
                        end
                        cycleState = "FOLLOW"
                        grabSentAt = 0
                        targetYBeforeGrab = nil
                        setStatus("ON | berburu ulang @" .. target.Name,
                            Color3.fromRGB(100, 220, 150))
                    end

                    -- Konfirmasi praktis: target naik setidaknya 1.25 stud
                    -- dalam 1.4 detik setelah request Grab. Ini indikator visual,
                    -- bukan konfirmasi server resmi.
                    if cycleState == "WAIT_RESULT" then
                        local rise = currentTargetRoot.Position.Y - targetYBeforeGrab
                        if rise >= GRAB_SUCCESS_RISE then
                            cycleState = "SUCCESS_PAUSE"
                            successPauseUntil = now + SUCCESS_PAUSE
                            setStatus("GRAB terdeteksi | lanjut berburu",
                                Color3.fromRGB(100, 220, 150))
                            return
                        elseif now - grabSentAt >= GRAB_SUCCESS_WINDOW then
                            cycleState = "FOLLOW"
                            targetYBeforeGrab = nil
                            setStatus("Belum terdeteksi | follow + retry",
                                Color3.fromRGB(255, 180, 90))
                        end
                        -- Sengaja tidak return: karakter tetap mengikuti target
                        -- selama menunggu hasil Grab.
                    end

                    if cycleState == "FOLLOW" or cycleState == "WAIT_RESULT" then
                        -- Jarak adaptif: setengah kedalaman kedua HumanoidRootPart
                        -- ditambah clearance 1 stud antar badan.
                        local adaptiveDistance =
                            (currentMyRoot.Size.Z * 0.5)
                            + (currentTargetRoot.Size.Z * 0.5)
                            + FOLLOW_CLEARANCE

                        -- Prediksi pendek agar posisi follow tidak tertinggal
                        -- ketika target sedang bergerak.
                        local targetVelocity = currentTargetRoot.AssemblyLinearVelocity
                        local predictionTime = 0.10
                        local predictedTargetPosition =
                            currentTargetRoot.Position + targetVelocity * predictionTime

                        local behindPosition = predictedTargetPosition
                            - currentTargetRoot.CFrame.LookVector * adaptiveDistance

                        -- Tanpa Raycast: ikuti ketinggian target secara langsung.
                        -- Ini menghindari status tertahan karena ground tidak terdeteksi.
                        local targetFootY = currentTargetRoot.Position.Y
                            - targetHumanoid.HipHeight
                            - (currentTargetRoot.Size.Y * 0.5)

                        local myStandingHeight = myHumanoid.HipHeight
                            + (currentMyRoot.Size.Y * 0.5)

                        local followRootY = targetFootY + myStandingHeight

                        local desiredRootPosition = Vector3.new(
                            behindPosition.X,
                            followRootY,
                            behindPosition.Z
                        )
                        local desiredRootCFrame = CFrame.lookAt(
                            desiredRootPosition,
                            desiredRootPosition + currentTargetRoot.CFrame.LookVector,
                            Vector3.yAxis
                        )
                        local pivotRelativeToRoot = currentMyRoot.CFrame:ToObjectSpace(myCharacter:GetPivot())
                        local desiredPivot = desiredRootCFrame * pivotRelativeToRoot

                        local moved = pcall(function()
                            myCharacter:PivotTo(desiredPivot)
                        end)
                        if not moved then
                            setStatus("PivotTo gagal | Follow tertahan",
                                Color3.fromRGB(255, 180, 90))
                            return
                        end

                        -- Grab segera setelah posisi follow diperbarui, lalu retry
                        -- tiap 0.12 detik. Follow tetap berjalan selama menunggu.
                        if grabSentAt == 0 or now - grabSentAt >= GRAB_RETRY_INTERVAL then
                            grabSentAt = now
                            targetYBeforeGrab = currentTargetRoot.Position.Y
                            local sent, reason = sendGrabRequest()
                            if sent then
                                cycleState = "WAIT_RESULT"
                                setStatus("INSTANT GRAB | follow aktif",
                                    Color3.fromRGB(100, 220, 150))
                            else
                                setStatus("Remote error: " .. tostring(reason),
                                    Color3.fromRGB(255, 120, 100))
                            end
                        end
                    end
                end)
            end

            local function toggleTarget(target)
                if running and selectedTarget == target then
                    stopRun("OFF | @" .. target.Name)
                    return
                end

                if running then
                    stopRun("Target diganti")
                end

                beginTarget(target)
                startHunt()
            end

            local function refreshPlayers()
                for _, child in ipairs(playerList:GetChildren()) do
                    if child:IsA("GuiObject") and child ~= layout and child ~= listPadding then
                        child:Destroy()
                    end
                end
                table.clear(targetButtons)
                local targets = {}
                local seenUserIds = {}
                for _, player in ipairs(Players:GetPlayers()) do
                    if player ~= LocalPlayer and not seenUserIds[player.UserId] then
                        seenUserIds[player.UserId] = true
                        table.insert(targets, player)
                    end
                end
                table.sort(targets, function(a, b)
                    local an, bn = string.lower(a.Name), string.lower(b.Name)
                    if an == bn then return a.UserId < b.UserId end
                    return an < bn
                end)
                if selectedTarget and selectedTarget.Parent ~= Players then
                    selectedTarget = nil
                    if running then stopRun("Target keluar | posisi dikembalikan") end
                end
                if #targets == 0 then
                    local empty = Instance.new("TextLabel")
                    empty.Name = "EmptyLabel"
                    empty.Size = UDim2.new(1, -4, 0, 24)
                    empty.BackgroundTransparency = 1
                    empty.Text = "No other players"
                    empty.TextColor3 = UI.Theme.Muted
                    empty.Font = Enum.Font.Gotham
                    empty.TextSize = 9
                    empty.Parent = playerList
                    return
                end
                for index, target in ipairs(targets) do
                    local row = Instance.new("Frame")
                    row.Name = "Player_" .. target.UserId
                    row.Size = UDim2.new(1, -4, 0, 16)
                    row.BackgroundColor3 = UI.Theme.Row
                    row.BorderSizePixel = 0
                    row.LayoutOrder = index
                    row.Parent = playerList
                    Instance.new("UICorner", row).CornerRadius = UDim.new(0, 6)

                    local name = Instance.new("TextLabel")
                    name.BackgroundTransparency = 1
                    name.Position = UDim2.fromOffset(7, 0)
                    name.Size = UDim2.new(1, -42, 1, 0)
                    name.Font = Enum.Font.GothamMedium
                    name.Text = target.DisplayName .. "  (@" .. target.Name .. ")"
                    name.TextColor3 = UI.Theme.Text
                    name.TextSize = 8
                    name.TextTruncate = Enum.TextTruncate.AtEnd
                    name.TextXAlignment = Enum.TextXAlignment.Left
                    name.Parent = row

                    local button = Instance.new("TextButton")
                    button.Position = UDim2.new(1, -34, 0, 1)
                    button.Size = UDim2.fromOffset(29, 14)
                    button.BackgroundColor3 = (running and selectedTarget == target)
                        and ACTIVE_ROW_COLOR or NORMAL_ROW_COLOR
                    button.BorderSizePixel = 0
                    button.Text = (running and selectedTarget == target) and "ON" or "OFF"
                    button.TextColor3 = UI.Theme.Text
                    button.Font = Enum.Font.GothamBold
                    button.TextSize = 8
                    button.Parent = row
                    Instance.new("UICorner", button).CornerRadius = UDim.new(0, 12)
                    targetButtons[target] = button
                    button.Activated:Connect(function()
                        toggleTarget(target)
                        updateTargetRowColors()
                    end)
                end
                updateTargetRowColors()
            end

            refresh.Activated:Connect(refreshPlayers)
            local playerAddedConnection = Players.PlayerAdded:Connect(function()
                task.defer(refreshPlayers)
            end)
            local playerRemovingConnection = Players.PlayerRemoving:Connect(function(leaving)
                if leaving == selectedTarget and running then
                    stopRun("Target keluar | posisi dikembalikan")
                end
                task.defer(refreshPlayers)
            end)

            teleportGrabCleanup = function()
                dragging = false
                dragMoved = false
                dragInput = nil
                if inputChangedConnection then
                    inputChangedConnection:Disconnect()
                    inputChangedConnection = nil
                end
                if inputEndedConnection then
                    inputEndedConnection:Disconnect()
                    inputEndedConnection = nil
                end
                if closeConnection then
                    closeConnection:Disconnect()
                    closeConnection = nil
                end
                if reopenConnection then
                    reopenConnection:Disconnect()
                    reopenConnection = nil
                end
                if inputChangedConnection then
                    inputChangedConnection:Disconnect()
                    inputChangedConnection = nil
                end
                if playerAddedConnection then
                    playerAddedConnection:Disconnect()
                    playerAddedConnection = nil
                end
                if playerRemovingConnection then
                    playerRemovingConnection:Disconnect()
                    playerRemovingConnection = nil
                end
            end

            refreshPlayers()
            teleportGrabUI = gui
            return gui
        end

        local BLINK_OFF_COLOR = Color3.fromRGB(54, 52, 76)
        local blinkGrabEnabled = false

        local blinkGrabToggle = Instance.new("TextButton")
        blinkGrabToggle.Name = "BlinkGrabToggle"
        blinkGrabToggle.LayoutOrder = 2
        blinkGrabToggle.Size = UDim2.new(0.5, -2, 0, 25)
        blinkGrabToggle.BackgroundColor3 = BLINK_OFF_COLOR
        blinkGrabToggle.BorderSizePixel = 0
        blinkGrabToggle.Text = "Blink Grab"
        blinkGrabToggle.TextColor3 = Color3.new(1, 1, 1)
        blinkGrabToggle.TextSize = 9
        blinkGrabToggle.Font = Enum.Font.GothamSemibold
        blinkGrabToggle.TextWrapped = true
        blinkGrabToggle.Parent = battleContent
        Instance.new("UICorner", blinkGrabToggle).CornerRadius = UDim.new(0, 7)

        local function setBlinkGrabEnabled(enabled)
            enabled = enabled == true
            if blinkGrabEnabled == enabled then return end
            blinkGrabEnabled = enabled
            blinkGrabToggle.BackgroundColor3 = blinkGrabEnabled and BATTLE_ACCENT or BLINK_OFF_COLOR

            if blinkGrabEnabled then
                local ok, err = pcall(CreateTeleportGrabUI)
                if not ok then
                    blinkGrabEnabled = false
                    blinkGrabToggle.BackgroundColor3 = BLINK_OFF_COLOR
                    warn("[dEnzCreator] Blink Grab open failed: " .. tostring(err))
                end
            else
                if teleportGrabStop then
                    pcall(teleportGrabStop, "OFF | Blink Grab ditutup")
                end
                if teleportGrabCleanup then
                    pcall(teleportGrabCleanup)
                end
                teleportGrabStop = nil
                teleportGrabCleanup = nil
                if teleportGrabUI then
                    local oldGui = teleportGrabUI
                    teleportGrabUI = nil
                    pcall(function() oldGui:Destroy() end)
                end
            end
        end

        blinkGrabToggle.Activated:Connect(function()
            setBlinkGrabEnabled(not blinkGrabEnabled)
        end)

        -- Closing the main dEnzCreator window also stops the external Blink Grab panel/worker.
        gui.Destroying:Connect(function()
            blinkGrabEnabled = false
            if teleportGrabStop then
                pcall(teleportGrabStop, "OFF | dEnzCreator ditutup")
            end
            if teleportGrabCleanup then
                pcall(teleportGrabCleanup)
            end
            teleportGrabStop = nil
            teleportGrabCleanup = nil
            if teleportGrabUI then
                local oldGui = teleportGrabUI
                teleportGrabUI = nil
                pcall(function() oldGui:Destroy() end)
            end
        end)
    end

    -- ConstantGrab: isolated MountEiger REV5 grab-forward behavior.
    -- Floating execution control is 50x50, purple outer layer + orange dC button.
    do
        local Players = game:GetService("Players")
        local LocalPlayer = Players.LocalPlayer
        local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
        local CoreGui = game:GetService("CoreGui")

        local constantGrabEnabled = false
        local constantGrabUI = nil

        local function grabForwardObject()
            local character = LocalPlayer.Character
            if not character then return end
            local events = character:FindFirstChild("Events")
            if not events then return end
            local grabEvent = events:FindFirstChild("Grab")
            if not grabEvent then return end
            grabEvent:FireServer(false, false, true)
        end

        local function createConstantGrabUI()
            if constantGrabUI then
                pcall(function() constantGrabUI:Destroy() end)
                constantGrabUI = nil
            end

            local screen = Instance.new("ScreenGui")
            screen.Name = "dEnzCreator_ConstantGrab"
            screen.ResetOnSpawn = false
            screen.IgnoreGuiInset = true
            screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
            local parented = pcall(function() screen.Parent = CoreGui end)
            if not parented or not screen.Parent then screen.Parent = PlayerGui end

            local outer = Instance.new("Frame")
            outer.Name = "ConstantGrabFrame"
            outer.Size = UDim2.fromOffset(50, 50)
            outer.AnchorPoint = Vector2.new(0.5, 0.5)
            -- Fixed position matching the upper-right placement in the user's screenshot.
            outer.Position = UDim2.new(0.955, 0, 0.315, 0)
            outer.BackgroundColor3 = Color3.fromRGB(120, 78, 190)
            outer.BorderSizePixel = 0
            outer.Active = true
            outer.Parent = screen
            local outerCorner = Instance.new("UICorner")
            outerCorner.CornerRadius = UDim.new(0, 11)
            outerCorner.Parent = outer
            local purpleStroke = Instance.new("UIStroke")
            purpleStroke.Color = Color3.fromRGB(164, 119, 235)
            purpleStroke.Thickness = 1.5
            purpleStroke.Parent = outer

            local button = Instance.new("TextButton")
            button.Name = "ConstantGrabExecute"
            button.Size = UDim2.new(1, -6, 1, -6)
            button.Position = UDim2.fromOffset(3, 3)
            button.BackgroundColor3 = Color3.fromRGB(235, 133, 43)
            button.BorderSizePixel = 0
            button.Text = "dC"
            button.TextColor3 = Color3.new(1, 1, 1)
            button.TextSize = 16
            button.Font = Enum.Font.GothamBold
            button.AutoButtonColor = false
            button.ZIndex = 2
            button.Parent = outer
            local buttonCorner = Instance.new("UICorner")
            buttonCorner.CornerRadius = UDim.new(0, 8)
            buttonCorner.Parent = button

            -- Fixed control: dragging is intentionally disabled.
            button.Activated:Connect(function()
                if constantGrabEnabled then
                    grabForwardObject()
                end
            end)
            constantGrabUI = screen
            return screen
        end

        local constantGrabToggle = Instance.new("TextButton")
        constantGrabToggle.Name = "ConstantGrabToggle"
        constantGrabToggle.LayoutOrder = 3
        constantGrabToggle.Size = UDim2.new(0.5, -2, 0, 25)
        constantGrabToggle.BackgroundColor3 = Color3.fromRGB(54, 52, 76)
        constantGrabToggle.BorderSizePixel = 0
        constantGrabToggle.Text = "ConstantGrab"
        constantGrabToggle.TextColor3 = Color3.new(1, 1, 1)
        constantGrabToggle.TextSize = 9
        constantGrabToggle.Font = Enum.Font.GothamSemibold
        constantGrabToggle.TextWrapped = true
        constantGrabToggle.Parent = battleContent
        Instance.new("UICorner", constantGrabToggle).CornerRadius = UDim.new(0, 7)

        local function setConstantGrabEnabled(enabled)
            constantGrabEnabled = enabled == true
            constantGrabToggle.BackgroundColor3 = constantGrabEnabled and BATTLE_ACCENT or Color3.fromRGB(54, 52, 76)
            if constantGrabEnabled then
                local ok, err = pcall(createConstantGrabUI)
                if not ok then
                    constantGrabEnabled = false
                    constantGrabToggle.BackgroundColor3 = Color3.fromRGB(54, 52, 76)
                    warn("[dEnzCreator] ConstantGrab open failed: " .. tostring(err))
                end
            elseif constantGrabUI then
                local oldUI = constantGrabUI
                constantGrabUI = nil
                pcall(function() oldUI:Destroy() end)
            end
        end

        constantGrabToggle.Activated:Connect(function()
            setConstantGrabEnabled(not constantGrabEnabled)
        end)
        gui.Destroying:Connect(function()
            constantGrabEnabled = false
            if constantGrabUI then
                local oldUI = constantGrabUI
                constantGrabUI = nil
                pcall(function() oldUI:Destroy() end)
            end
        end)
    end

    -- Flight: MountEiger-style single feature block with compact editable speed field.
    do
        local UserInputService = game:GetService("UserInputService")
        local flightEnabled = false
        local flightSpeed = 100
        local flyBodyVelocity = nil
        local flyBodyGyro = nil

        local function clearFlightForces()
            if flyBodyVelocity then
                pcall(function() flyBodyVelocity:Destroy() end)
                flyBodyVelocity = nil
            end
            if flyBodyGyro then
                pcall(function() flyBodyGyro:Destroy() end)
                flyBodyGyro = nil
            end
        end

        local flightToggle = Instance.new("TextButton")
        flightToggle.Name = "FlightToggle"
        flightToggle.LayoutOrder = 4
        flightToggle.Size = UDim2.new(0.5, -2, 0, 25)
        flightToggle.BackgroundColor3 = Color3.fromRGB(54, 52, 76)
        flightToggle.BorderSizePixel = 0
        flightToggle.Text = ""
        flightToggle.AutoButtonColor = false
        flightToggle.Parent = battleContent
        Instance.new("UICorner", flightToggle).CornerRadius = UDim.new(0, 7)

        local flightLabel = Instance.new("TextLabel")
        flightLabel.Name = "FlightLabel"
        flightLabel.BackgroundTransparency = 1
        flightLabel.Position = UDim2.new(0, 6, 0, 0)
        flightLabel.Size = UDim2.new(1, -42, 1, 0)
        flightLabel.Font = Enum.Font.GothamSemibold
        flightLabel.Text = "Flight"
        flightLabel.TextColor3 = Color3.new(1, 1, 1)
        flightLabel.TextSize = 9
        flightLabel.TextXAlignment = Enum.TextXAlignment.Left
        flightLabel.Parent = flightToggle

        local flightSpeedBox = Instance.new("TextBox")
        flightSpeedBox.Name = "FlightSpeedValue"
        flightSpeedBox.Size = UDim2.new(0, 29, 0, 21)
        flightSpeedBox.Position = UDim2.new(1, -32, 0.5, -10)
        flightSpeedBox.BackgroundColor3 = Color3.fromRGB(38, 38, 52)
        flightSpeedBox.BorderSizePixel = 0
        flightSpeedBox.Text = "100"
        flightSpeedBox.PlaceholderText = "100"
        flightSpeedBox.TextColor3 = Color3.new(1, 1, 1)
        flightSpeedBox.TextSize = 9
        flightSpeedBox.Font = Enum.Font.GothamBold
        flightSpeedBox.ClearTextOnFocus = false
        flightSpeedBox.MultiLine = false
        flightSpeedBox.TextXAlignment = Enum.TextXAlignment.Center
        flightSpeedBox.ZIndex = flightToggle.ZIndex + 1
        flightSpeedBox.Parent = flightToggle
        Instance.new("UICorner", flightSpeedBox).CornerRadius = UDim.new(0, 5)

        local flightSpeedStroke = Instance.new("UIStroke")
        flightSpeedStroke.Color = Color3.fromRGB(104, 93, 160)
        flightSpeedStroke.Thickness = 1
        flightSpeedStroke.Transparency = 0.25
        flightSpeedStroke.Parent = flightSpeedBox

        flightSpeedBox.Focused:Connect(function()
            -- Keep editing the numeric field from toggling Flight.
            flightToggle:SetAttribute("EditingSpeed", true)
        end)
        flightSpeedBox.FocusLost:Connect(function()
            flightToggle:SetAttribute("EditingSpeed", false)
            local entered = tonumber(flightSpeedBox.Text)
            if entered then flightSpeed = math.clamp(math.floor(entered), 1, 1000) end
            flightSpeedBox.Text = tostring(flightSpeed)
        end)

        local function setFlightEnabled(enabled)
            flightEnabled = enabled == true
            flightToggle.BackgroundColor3 = flightEnabled and BATTLE_ACCENT or Color3.fromRGB(54, 52, 76)
            if not flightEnabled then
                clearFlightForces()
                local character = player.Character
                local humanoid = character and character:FindFirstChildOfClass("Humanoid")
                if humanoid and humanoid.PlatformStand then
                    humanoid.PlatformStand = false
                    humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
                end
            end
        end

        flightToggle.Activated:Connect(function()
            if flightSpeedBox:IsFocused() then return end
            setFlightEnabled(not flightEnabled)
        end)

        task.spawn(function()
            while gui and gui.Parent do
                local character = player.Character
                local root = character and character:FindFirstChild("HumanoidRootPart")
                local humanoid = character and character:FindFirstChildOfClass("Humanoid")

                if flightEnabled and root and humanoid and humanoid.Health > 0 then
                    humanoid.PlatformStand = true
                    if not flyBodyVelocity or flyBodyVelocity.Parent ~= root then
                        clearFlightForces()
                        flyBodyVelocity = Instance.new("BodyVelocity")
                        flyBodyVelocity.Name = "GELUT_FlightVelocity"
                        flyBodyVelocity.MaxForce = Vector3.new(9e9, 9e9, 9e9)
                        flyBodyVelocity.Velocity = Vector3.zero
                        flyBodyVelocity.Parent = root
                        flyBodyGyro = Instance.new("BodyGyro")
                        flyBodyGyro.Name = "GELUT_FlightGyro"
                        flyBodyGyro.MaxTorque = Vector3.new(9e9, 9e9, 9e9)
                        flyBodyGyro.P = 50000
                        flyBodyGyro.D = 500
                        flyBodyGyro.CFrame = root.CFrame
                        flyBodyGyro.Parent = root
                    end

                    local camera = Workspace.CurrentCamera
                    local cameraCFrame = camera and camera.CFrame or root.CFrame
                    local targetVelocity = Vector3.zero
                    local worldMove = humanoid.MoveDirection
                    if worldMove.Magnitude > 0.05 then
                        targetVelocity = worldMove.Unit * flightSpeed
                    end
                    if not UserInputService.TouchEnabled then
                        if UserInputService:IsKeyDown(Enum.KeyCode.Space) then
                            targetVelocity += Vector3.new(0, flightSpeed, 0)
                        end
                        if UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
                            or UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then
                            targetVelocity -= Vector3.new(0, flightSpeed, 0)
                        end
                    elseif humanoid.Jump then
                        targetVelocity += Vector3.new(0, flightSpeed * 0.8, 0)
                    end
                    flyBodyVelocity.Velocity = targetVelocity
                    flyBodyGyro.CFrame = cameraCFrame
                else
                    clearFlightForces()
                    if humanoid and humanoid.PlatformStand then
                        humanoid.PlatformStand = false
                        humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
                    end
                end
                task.wait()
            end
            setFlightEnabled(false)
            clearFlightForces()
        end)

        gui.Destroying:Connect(function()
            flightEnabled = false
            clearFlightForces()
        end)
    end

    -- Ragdoll: ported from MountEiger REV5 (ragdollCharacter / unragdollCharacter).
    -- One compact feature block; preserves the existing Battle grid dimensions.
    do
        local ragdollEnabled = false
        local ragdollAttachments = {}
        local ragdollConstraints = {}
        local ragdollMotors = {}

        local ragdollToggle = Instance.new("TextButton")
        ragdollToggle.Name = "RagdollToggle"
        ragdollToggle.LayoutOrder = 5
        ragdollToggle.Size = UDim2.new(0.5, -2, 0, 25)
        ragdollToggle.BackgroundColor3 = Color3.fromRGB(54, 52, 76)
        ragdollToggle.BorderSizePixel = 0
        ragdollToggle.Text = "Ragdoll"
        ragdollToggle.TextColor3 = Color3.new(1, 1, 1)
        ragdollToggle.TextSize = 9
        ragdollToggle.Font = Enum.Font.GothamSemibold
        ragdollToggle.TextWrapped = true
        ragdollToggle.AutoButtonColor = false
        ragdollToggle.Parent = battleContent
        Instance.new("UICorner", ragdollToggle).CornerRadius = UDim.new(0, 7)

        local function restoreRagdoll()
            local character = player.Character
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            if humanoid then
                humanoid.AutoRotate = true
                humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
            end
            for _, constraint in ipairs(ragdollConstraints) do
                if constraint and constraint.Parent then pcall(function() constraint:Destroy() end) end
            end
            for _, attachment in ipairs(ragdollAttachments) do
                if attachment and attachment.Parent then pcall(function() attachment:Destroy() end) end
            end
            for _, motor in ipairs(ragdollMotors) do
                if motor and motor.Parent then pcall(function() motor.Enabled = true end) end
            end
            table.clear(ragdollConstraints)
            table.clear(ragdollAttachments)
            table.clear(ragdollMotors)
        end

        local function applyRagdoll()
            local character = player.Character
            if not character then return end
            local humanoid = character:FindFirstChildOfClass("Humanoid")
            if humanoid then
                humanoid:ChangeState(Enum.HumanoidStateType.Physics)
                humanoid.AutoRotate = false
            end
            for _, motor in ipairs(character:GetDescendants()) do
                if motor:IsA("Motor6D") and motor.Part0 and motor.Part1 and motor.Enabled then
                    local a0 = Instance.new("Attachment")
                    local a1 = Instance.new("Attachment")
                    a0.CFrame = motor.C0
                    a1.CFrame = motor.C1
                    a0.Parent = motor.Part0
                    a1.Parent = motor.Part1

                    local socket = Instance.new("BallSocketConstraint")
                    socket.Attachment0 = a0
                    socket.Attachment1 = a1
                    socket.LimitsEnabled = true
                    socket.TwistLimitsEnabled = true
                    socket.UpperAngle = 45
                    socket.TwistLowerAngle = -45
                    socket.TwistUpperAngle = 45
                    socket.Parent = motor.Part0

                    table.insert(ragdollAttachments, a0)
                    table.insert(ragdollAttachments, a1)
                    table.insert(ragdollConstraints, socket)
                    table.insert(ragdollMotors, motor)
                    motor.Enabled = false
                end
            end
        end

        local function setRagdollEnabled(enabled)
            ragdollEnabled = enabled == true
            if ragdollEnabled then
                applyRagdoll()
            else
                restoreRagdoll()
            end
            ragdollToggle.BackgroundColor3 = ragdollEnabled and BATTLE_ACCENT or Color3.fromRGB(54, 52, 76)
        end

        ragdollToggle.Activated:Connect(function()
            setRagdollEnabled(not ragdollEnabled)
        end)

        gui.Destroying:Connect(function()
            ragdollEnabled = false
            restoreRagdoll()
        end)
    end


    -- Velocity: MountEiger REV5 Speed logic, display name only changed to Velocity.
    -- Keep the original Heartbeat movement calculation and editable default value 100.
    do
        local velocityEnabled = false
        local velocityValue = 100
        local velocityConnection = nil
        -- Declare before the callback so the function captures this local button.
        local velocityToggle

        local function setVelocityEnabled(enabled)
            velocityEnabled = enabled == true
            if velocityConnection then
                velocityConnection:Disconnect()
                velocityConnection = nil
            end

            if velocityEnabled then
                velocityConnection = RunService.Heartbeat:Connect(function(delta)
                    if not gui or not gui.Parent or not velocityEnabled then
                        return
                    end

                    local character = player.Character
                    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
                    local root = character and character:FindFirstChild("HumanoidRootPart")

                    if humanoid and root and humanoid.Health > 0 then
                        root.Anchored = false
                        local moveDirection = humanoid.MoveDirection
                        if moveDirection.Magnitude > 0 then
                            local nextPosition = root.Position + moveDirection * velocityValue * delta
                            root.CFrame = CFrame.new(nextPosition, nextPosition + root.CFrame.LookVector)
                        end
                    end
                end)
            end

            velocityToggle.BackgroundColor3 = velocityEnabled and BATTLE_ACCENT or Color3.fromRGB(54, 52, 76)
        end

        velocityToggle = Instance.new("TextButton")
        velocityToggle.Name = "VelocityToggle"
        velocityToggle.LayoutOrder = 6
        velocityToggle.Size = UDim2.new(0.5, -2, 0, 25)
        velocityToggle.BackgroundColor3 = Color3.fromRGB(54, 52, 76)
        velocityToggle.BorderSizePixel = 0
        velocityToggle.Text = ""
        velocityToggle.AutoButtonColor = false
        velocityToggle.Parent = battleContent
        Instance.new("UICorner", velocityToggle).CornerRadius = UDim.new(0, 7)

        local velocityLabel = Instance.new("TextLabel")
        velocityLabel.Name = "VelocityLabel"
        velocityLabel.BackgroundTransparency = 1
        velocityLabel.Position = UDim2.new(0, 5, 0, 0)
        velocityLabel.Size = UDim2.new(1, -36, 1, 0)
        velocityLabel.Font = Enum.Font.GothamSemibold
        velocityLabel.Text = "Velocity"
        velocityLabel.TextColor3 = Color3.new(1, 1, 1)
        velocityLabel.TextSize = 9
        velocityLabel.TextXAlignment = Enum.TextXAlignment.Left
        velocityLabel.Parent = velocityToggle

        local velocityBox = Instance.new("TextBox")
        velocityBox.Name = "VelocityValue"
        velocityBox.Size = UDim2.new(0, 29, 0, 21)
        velocityBox.Position = UDim2.new(1, -32, 0.5, -10)
        velocityBox.BackgroundColor3 = Color3.fromRGB(38, 38, 52)
        velocityBox.BorderSizePixel = 0
        velocityBox.Text = tostring(velocityValue)
        velocityBox.PlaceholderText = "100"
        velocityBox.TextColor3 = Color3.new(1, 1, 1)
        velocityBox.TextSize = 9
        velocityBox.Font = Enum.Font.GothamBold
        velocityBox.ClearTextOnFocus = false
        velocityBox.MultiLine = false
        velocityBox.TextXAlignment = Enum.TextXAlignment.Center
        velocityBox.ZIndex = velocityToggle.ZIndex + 1
        velocityBox.Parent = velocityToggle
        Instance.new("UICorner", velocityBox).CornerRadius = UDim.new(0, 5)

        local velocityStroke = Instance.new("UIStroke")
        velocityStroke.Color = Color3.fromRGB(104, 93, 160)
        velocityStroke.Thickness = 1
        velocityStroke.Transparency = 0.25
        velocityStroke.Parent = velocityBox

        velocityBox.Focused:Connect(function()
            velocityToggle:SetAttribute("EditingValue", true)
        end)
        velocityBox.FocusLost:Connect(function()
            velocityToggle:SetAttribute("EditingValue", false)
            local entered = tonumber(velocityBox.Text)
            if entered and entered >= 0 and entered < math.huge then
                velocityValue = entered
            end
            velocityBox.Text = tostring(velocityValue)
        end)

        velocityToggle.Activated:Connect(function()
            if velocityBox:IsFocused() then return end
            setVelocityEnabled(not velocityEnabled)
        end)

        gui.Destroying:Connect(function()
            velocityEnabled = false
            if velocityConnection then
                velocityConnection:Disconnect()
                velocityConnection = nil
            end
        end)
    end

end

local autoFolderHeader, controlsFolderButton = makeAccordionHeader("Auto", 6, "Auto", false)
-- AUTO category accent: green text + green-tinted folder background.
local AUTO_ACCENT = Color3.fromRGB(35, 150, 112) -- same green as Auto Eat
-- Keep the AUTO folder and its expand control on the exact Auto Eat green.
autoFolderHeader.BackgroundColor3 = AUTO_ACCENT
local autoHeaderLabel = autoFolderHeader:FindFirstChild("AutoLabel")
if autoHeaderLabel then autoHeaderLabel.TextColor3 = Color3.new(1, 1, 1) end
controlsFolderButton.BackgroundColor3 = AUTO_ACCENT

local controlsContent = Instance.new("Frame")
controlsContent.Name = "ControlsContent"
controlsContent.LayoutOrder = 7
controlsContent.Size = UDim2.new(1, 0, 0, 0)
controlsContent.AutomaticSize = Enum.AutomaticSize.Y
controlsContent.BackgroundTransparency = 1
controlsContent.Visible = false
controlsContent.Parent = frame
local controlsLayout = Instance.new("UIGridLayout", controlsContent)
controlsLayout.SortOrder = Enum.SortOrder.LayoutOrder
controlsLayout.CellSize = UDim2.new(0.5, -2, 0, 25)
controlsLayout.CellPadding = UDim2.fromOffset(4, 4)
controlsLayout.FillDirectionMaxCells = 2
controlsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
controlsLayout.VerticalAlignment = Enum.VerticalAlignment.Top
local toggleOffColor = Color3.fromRGB(54, 52, 76)
local characterFolderHeader, characterFolderButton = makeAccordionHeader("Character", 8, "Character", false)
local CHARACTER_ACCENT = Color3.fromRGB(202, 158, 54) -- gold/yellow category color
characterFolderHeader.BackgroundColor3 = CHARACTER_ACCENT
characterFolderButton.BackgroundColor3 = CHARACTER_ACCENT
local characterContent = Instance.new("Frame")
characterContent.Name = "CharacterContent"
characterContent.LayoutOrder = 9
characterContent.Size = UDim2.new(1, 0, 0, 0)
characterContent.AutomaticSize = Enum.AutomaticSize.Y
characterContent.BackgroundTransparency = 1
characterContent.Visible = false
characterContent.Parent = frame
local characterLayout = Instance.new("UIGridLayout", characterContent)
characterLayout.SortOrder = Enum.SortOrder.LayoutOrder
characterLayout.CellSize = UDim2.new(0.5, -2, 0, 25)
characterLayout.CellPadding = UDim2.fromOffset(4, 4)
characterLayout.FillDirectionMaxCells = 2
characterLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
characterLayout.VerticalAlignment = Enum.VerticalAlignment.Top

-- Defense folder + Anti Fall integration. Keep the implementation scoped so
-- it does not add a large set of locals to the main script chunk.
do
    local DEFENSE_ACCENT = Color3.fromRGB(132, 38, 58) -- maroon
    local defenseHeader, defenseButton = makeAccordionHeader("Defense", 10, "Defense", false)
    defenseHeader.BackgroundColor3 = DEFENSE_ACCENT
    defenseButton.BackgroundColor3 = DEFENSE_ACCENT

    local defenseContent = Instance.new("Frame")
    defenseContent.Name = "DefenseContent"
    defenseContent.LayoutOrder = 11
    defenseContent.Size = UDim2.new(1, 0, 0, 0)
    defenseContent.AutomaticSize = Enum.AutomaticSize.Y
    defenseContent.BackgroundTransparency = 1
    defenseContent.Visible = false
    defenseContent.Parent = frame

    local defenseLayout = Instance.new("UIGridLayout", defenseContent)
    defenseLayout.SortOrder = Enum.SortOrder.LayoutOrder
    defenseLayout.CellSize = UDim2.new(0.5, -2, 0, 25)
    defenseLayout.CellPadding = UDim2.fromOffset(4, 4)
    defenseLayout.FillDirectionMaxCells = 2
    defenseLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
    defenseLayout.VerticalAlignment = Enum.VerticalAlignment.Top

    local defenseExpanded = false
    defenseContent:SetAttribute("Expanded", false)
    defenseButton.Activated:Connect(function()
        defenseExpanded = not defenseExpanded
        defenseContent:SetAttribute("Expanded", defenseExpanded)
        defenseContent.Visible = defenseExpanded
        defenseButton.Text = defenseExpanded and "-" or "+"
    end)

    -- Anti Fall engine: based on the separately tested MountEiger logic.
    local antiFallEnabled = false
    local antiFallConnection = nil
    local antiFallCharacterConnection = nil
    local antiFallButton = Instance.new("TextButton")
    antiFallButton.Name = "AntiFallToggle"
    antiFallButton.LayoutOrder = 1
    antiFallButton.Size = UDim2.new(0.5, -2, 0, 25)
    antiFallButton.BackgroundColor3 = toggleOffColor
    antiFallButton.BorderSizePixel = 0
    antiFallButton.Text = "Anti Fall"
    antiFallButton.TextColor3 = Color3.new(1, 1, 1)
    antiFallButton.TextSize = 9
    antiFallButton.Font = Enum.Font.GothamSemibold
    antiFallButton.TextWrapped = true
    antiFallButton.Parent = defenseContent
    Instance.new("UICorner", antiFallButton).CornerRadius = UDim.new(0, 7)

    -- Anti Anchor: follows the MountEiger/GELUT RenderStepped pattern.
    -- Only unanchors BaseParts belonging to the local player's current character.
    local antiAnchorEnabled = false
    local antiAnchorConnection = nil
    local antiAnchorButton = Instance.new("TextButton")
    antiAnchorButton.Name = "AntiAnchorToggle"
    antiAnchorButton.LayoutOrder = 2
    antiAnchorButton.Size = UDim2.new(0.5, -2, 0, 25)
    antiAnchorButton.BackgroundColor3 = toggleOffColor
    antiAnchorButton.BorderSizePixel = 0
    antiAnchorButton.Text = "Anti Anchor"
    antiAnchorButton.TextColor3 = Color3.new(1, 1, 1)
    antiAnchorButton.TextSize = 9
    antiAnchorButton.Font = Enum.Font.GothamSemibold
    antiAnchorButton.TextWrapped = true
    antiAnchorButton.Parent = defenseContent
    Instance.new("UICorner", antiAnchorButton).CornerRadius = UDim.new(0, 7)

    local function setAntiAnchorEnabled(enabled)
        antiAnchorEnabled = enabled == true
        if antiAnchorConnection then
            antiAnchorConnection:Disconnect()
            antiAnchorConnection = nil
        end

        if antiAnchorEnabled then
            antiAnchorConnection = RunService.RenderStepped:Connect(function()
                if not antiAnchorEnabled or not gui.Parent then return end
                local currentCharacter = player.Character
                if not currentCharacter or not currentCharacter.Parent then return end
                for _, part in ipairs(currentCharacter:GetDescendants()) do
                    if part:IsA("BasePart") and part.Anchored then
                        part.Anchored = false
                    end
                end
            end)
            antiAnchorButton.Text = "Anti Anchor"
            antiAnchorButton.BackgroundColor3 = DEFENSE_ACCENT
        else
            antiAnchorButton.Text = "Anti Anchor"
            antiAnchorButton.BackgroundColor3 = toggleOffColor
        end
    end

    antiAnchorButton.Activated:Connect(function()
        setAntiAnchorEnabled(not antiAnchorEnabled)
    end)

    -- Platform: adapted from MountEiger's GELUT Big Platform mechanism.
    -- Keeps the original dimensions, position, collision, transparency, and material.
    local platformEnabled = false
    local bigPlatformPart = nil
    local platformButton = Instance.new("TextButton")
    platformButton.Name = "PlatformToggle"
    platformButton.LayoutOrder = 3
    platformButton.Size = UDim2.new(0.5, -2, 0, 25)
    platformButton.BackgroundColor3 = toggleOffColor
    platformButton.BorderSizePixel = 0
    platformButton.Text = "Platform"
    platformButton.TextColor3 = Color3.new(1, 1, 1)
    platformButton.TextSize = 9
    platformButton.Font = Enum.Font.GothamSemibold
    platformButton.TextWrapped = true
    platformButton.Parent = defenseContent
    Instance.new("UICorner", platformButton).CornerRadius = UDim.new(0, 7)

    local function removeBigPlatform()
        if bigPlatformPart then
            pcall(function() bigPlatformPart:Destroy() end)
            bigPlatformPart = nil
        end
    end

    local function createBigPlatform()
        if bigPlatformPart and bigPlatformPart.Parent then return end

        -- Remove only an older copy with this feature's exact object name.
        local oldPlatform = Workspace:FindFirstChild("ETW_DRAMA_BigPlatform")
        if oldPlatform then
            pcall(function() oldPlatform:Destroy() end)
        end

        local part = Instance.new("Part")
        part.Name = "ETW_DRAMA_BigPlatform"
        part.Size = Vector3.new(180000, 10, 180000)
        part.Anchored = true
        part.CanCollide = true
        part.Transparency = 1
        part.Material = Enum.Material.Fabric
        part.Position = Vector3.new(0, -6, 0)
        part.Parent = Workspace
        bigPlatformPart = part
    end

    local function setPlatformEnabled(enabled)
        platformEnabled = enabled == true
        if platformEnabled then
            createBigPlatform()
            platformButton.Text = "Platform"
            platformButton.BackgroundColor3 = DEFENSE_ACCENT
        else
            removeBigPlatform()
            platformButton.Text = "Platform"
            platformButton.BackgroundColor3 = toggleOffColor
        end
    end

    platformButton.Activated:Connect(function()
        setPlatformEnabled(not platformEnabled)
    end)

    -- PlatGuard: compact state table to keep the panel scope's local count low.
    local platGuard = {
        part = nil,
        highlight = nil,
        followConnection = nil,
        characterConnection = nil,
        enabled = false,
        y = -500,
        size = 2500000,
        thickness = 10,
        color = Color3.fromRGB(38, 59, 145),
        transparency = 0.75,
        aura = Color3.fromRGB(105, 145, 255),
    }

    platGuard.button = Instance.new("TextButton")
    platGuard.button.Name = "PlatGuardToggle"
    platGuard.button.LayoutOrder = 4
    platGuard.button.Size = UDim2.new(0.5, -2, 0, 25)
    platGuard.button.BackgroundColor3 = toggleOffColor
    platGuard.button.BorderSizePixel = 0
    platGuard.button.Text = "PlatGuard"
    platGuard.button.TextColor3 = Color3.new(1, 1, 1)
    platGuard.button.TextSize = 9
    platGuard.button.Font = Enum.Font.GothamSemibold
    platGuard.button.TextWrapped = true
    platGuard.button.Parent = defenseContent
    Instance.new("UICorner", platGuard.button).CornerRadius = UDim.new(0, 7)

    platGuard.remove = function()
        if platGuard.followConnection then
            pcall(function() platGuard.followConnection:Disconnect() end)
            platGuard.followConnection = nil
        end
        if platGuard.part then
            pcall(function() platGuard.part:Destroy() end)
            platGuard.part = nil
        end
        platGuard.highlight = nil
    end

    platGuard.create = function()
        local character = player.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        if not root then return false end

        platGuard.remove()
        local part = Instance.new("Part")
        part.Name = "dEnzCreator_PlatformSafety_AddOn"
        part.Size = Vector3.new(platGuard.size, platGuard.thickness, platGuard.size)
        part.Position = Vector3.new(root.Position.X, platGuard.y, root.Position.Z)
        part.Anchored = true
        part.CanCollide = true
        part.CanTouch = false
        part.CanQuery = false
        part.CastShadow = false
        part.Color = platGuard.color
        part.Material = Enum.Material.Neon
        part.Transparency = platGuard.transparency
        part.Parent = Workspace

        local highlight = Instance.new("Highlight")
        highlight.Name = "dEnzCreator_PlatformSafetyAura_AddOn"
        highlight.Adornee = part
        highlight.FillColor = platGuard.aura
        highlight.FillTransparency = 0.82
        highlight.OutlineColor = platGuard.aura
        highlight.OutlineTransparency = 0.12
        highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
        highlight.Parent = part

        platGuard.part = part
        platGuard.highlight = highlight
        platGuard.followConnection = RunService.Heartbeat:Connect(function()
            if not platGuard.enabled then return end
            local currentCharacter = player.Character
            local currentRoot = currentCharacter and currentCharacter:FindFirstChild("HumanoidRootPart")
            if not currentRoot or not platGuard.part or not platGuard.part.Parent then return end
            platGuard.part.Position = Vector3.new(currentRoot.Position.X, platGuard.y, currentRoot.Position.Z)
        end)
        return true
    end

    platGuard.setEnabled = function(enabled)
        platGuard.enabled = enabled == true
        if platGuard.enabled then
            if platGuard.create() then
                platGuard.button.Text = "PlatGuard"
                platGuard.button.BackgroundColor3 = DEFENSE_ACCENT
            else
                platGuard.enabled = false
                platGuard.button.Text = "PlatGuard"
                platGuard.button.BackgroundColor3 = toggleOffColor
            end
        else
            platGuard.remove()
            platGuard.button.Text = "PlatGuard"
            platGuard.button.BackgroundColor3 = toggleOffColor
        end
    end

    platGuard.button.Activated:Connect(function()
        platGuard.setEnabled(not platGuard.enabled)
    end)

    platGuard.characterConnection = player.CharacterAdded:Connect(function(newCharacter)
        platGuard.remove()
        if platGuard.enabled then
            task.spawn(function()
                local root = newCharacter:WaitForChild("HumanoidRootPart", 8)
                if platGuard.enabled and root and player.Character == newCharacter then
                    platGuard.create()
                end
            end)
        end
    end)

    -- SkyWalk: MountEiger GELUT V13 behavior, integrated into dEnzCreator Defense.
    -- Save the activation transform, teleport +4000 studs, create the same
    -- transparent 250000 x 10 x 250000 walkable platform, keep normal Humanoid
    -- movement/joystick control, and restore the saved transform on OFF.
    local skyWalk = {
        enabled = false,
        savedPivot = nil,
        savedPosition = nil,
        platform = nil,
        heartbeat = nil,
        characterConnection = nil,
        button = nil,
        teleportHeight = 4000,
    }

    skyWalk.button = Instance.new("TextButton")
    skyWalk.button.Name = "SkyWalkToggle"
    skyWalk.button.LayoutOrder = 5
    skyWalk.button.Size = UDim2.new(0.5, -2, 0, 25)
    skyWalk.button.BackgroundColor3 = toggleOffColor
    skyWalk.button.BorderSizePixel = 0
    skyWalk.button.Text = "SkyWalk"
    skyWalk.button.TextColor3 = Color3.new(1, 1, 1)
    skyWalk.button.TextSize = 9
    skyWalk.button.Font = Enum.Font.GothamSemibold
    skyWalk.button.TextWrapped = true
    skyWalk.button.Parent = defenseContent
    Instance.new("UICorner", skyWalk.button).CornerRadius = UDim.new(0, 7)

    skyWalk.clear = function()
        if skyWalk.heartbeat then
            pcall(function() skyWalk.heartbeat:Disconnect() end)
            skyWalk.heartbeat = nil
        end
        if skyWalk.platform then
            pcall(function() skyWalk.platform:Destroy() end)
            skyWalk.platform = nil
        end
    end

    skyWalk.stop = function(restoreOrigin)
        skyWalk.enabled = false
        skyWalk.clear()

        local character = player.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if restoreOrigin and character and skyWalk.savedPivot then
            pcall(function()
                character:PivotTo(skyWalk.savedPivot)
                local root = character:FindFirstChild("HumanoidRootPart")
                if root then
                    root.AssemblyLinearVelocity = Vector3.zero
                    root.AssemblyAngularVelocity = Vector3.zero
                end
            end)
        end
        if humanoid then
            humanoid.PlatformStand = false
            humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
        end
        skyWalk.savedPivot = nil
        skyWalk.savedPosition = nil
    end

    skyWalk.start = function()
        local character = player.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if not character or not root or not humanoid or humanoid.Health <= 0 then
            warn("SKYWALK: character is not ready.")
            return false
        end

        skyWalk.clear()
        skyWalk.savedPivot = character:GetPivot()
        skyWalk.savedPosition = root.Position
        local targetPivot = skyWalk.savedPivot + Vector3.new(0, skyWalk.teleportHeight, 0)
        local moved = pcall(function() character:PivotTo(targetPivot) end)
        if not moved then
            skyWalk.savedPivot = nil
            skyWalk.savedPosition = nil
            return false
        end

        root = character:FindFirstChild("HumanoidRootPart")
        humanoid = character:FindFirstChildOfClass("Humanoid")
        if not root or not humanoid then
            skyWalk.stop(false)
            return false
        end

        local thickness = 10
        local footOffset = humanoid.HipHeight + (root.Size.Y * 0.5)
        local platformTopY = root.Position.Y - footOffset
        local part = Instance.new("Part")
        part.Name = "dEnzCreator_SkyWalkPlatform"
        part.Anchored = true
        part.Size = Vector3.new(250000, thickness, 250000)
        part.CFrame = CFrame.new(root.Position.X, platformTopY - (thickness * 0.5), root.Position.Z)
        part.Transparency = 1
        part.CanCollide = true
        part.CanTouch = false
        part.CanQuery = false
        part.CastShadow = false
        part.Parent = Workspace
        skyWalk.platform = part

        humanoid.PlatformStand = false
        humanoid.AutoRotate = true
        humanoid.Sit = false
        humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero

        skyWalk.enabled = true
        skyWalk.heartbeat = RunService.Heartbeat:Connect(function()
            if not skyWalk.enabled then return end
            local currentCharacter = player.Character
            local currentRoot = currentCharacter and currentCharacter:FindFirstChild("HumanoidRootPart")
            local currentHumanoid = currentCharacter and currentCharacter:FindFirstChildOfClass("Humanoid")
            if not currentRoot or not currentHumanoid or currentHumanoid.Health <= 0 or not skyWalk.platform then
                skyWalk.stop(false)
                skyWalk.button.Text = "SkyWalk"
                skyWalk.button.BackgroundColor3 = toggleOffColor
            end
        end)
        return true
    end

    skyWalk.setEnabled = function(enabled)
        if enabled then
            if skyWalk.start() then
                skyWalk.button.Text = "SkyWalk"
                skyWalk.button.BackgroundColor3 = DEFENSE_ACCENT
            else
                skyWalk.enabled = false
                skyWalk.button.Text = "SkyWalk"
                skyWalk.button.BackgroundColor3 = toggleOffColor
            end
        else
            skyWalk.stop(true)
            skyWalk.button.Text = "SkyWalk"
            skyWalk.button.BackgroundColor3 = toggleOffColor
        end
    end

    skyWalk.button.Activated:Connect(function()
        skyWalk.setEnabled(not skyWalk.enabled)
    end)

    skyWalk.characterConnection = player.CharacterAdded:Connect(function()
        if skyWalk.enabled or skyWalk.platform or skyWalk.heartbeat then
            skyWalk.enabled = false
            skyWalk.clear()
            skyWalk.savedPivot = nil
            skyWalk.savedPosition = nil
            skyWalk.button.Text = "SkyWalk"
            skyWalk.button.BackgroundColor3 = toggleOffColor
        end
    end)

    -- GroundWalk: MountEiger GELUT V13 behavior, integrated into dEnzCreator Defense.
    -- Save the activation transform, move 4000 studs downward, create a transparent
    -- 250000 x 10 x 250000 local platform, anchor the character, and restore origin on OFF.
    local GROUND_TELEPORT_DEPTH = 4000
    local groundWalk = {
        enabled = false,
        savedPivot = nil,
        savedPosition = nil,
        platform = nil,
        heartbeat = nil,
        rootWasAnchored = nil,
        characterConnection = nil,
        button = nil,
    }

    groundWalk.button = Instance.new("TextButton")
    groundWalk.button.Name = "GroundWalkToggle"
    groundWalk.button.LayoutOrder = 6
    groundWalk.button.Size = UDim2.new(0.5, -2, 0, 25)
    groundWalk.button.BackgroundColor3 = toggleOffColor
    groundWalk.button.BorderSizePixel = 0
    groundWalk.button.Text = "GroundWalk"
    groundWalk.button.TextColor3 = Color3.new(1, 1, 1)
    groundWalk.button.TextSize = 9
    groundWalk.button.Font = Enum.Font.GothamSemibold
    groundWalk.button.TextWrapped = true
    groundWalk.button.Parent = defenseContent
    Instance.new("UICorner", groundWalk.button).CornerRadius = UDim.new(0, 7)

    groundWalk.clear = function()
        if groundWalk.heartbeat then
            pcall(function() groundWalk.heartbeat:Disconnect() end)
            groundWalk.heartbeat = nil
        end
        if groundWalk.platform then
            pcall(function() groundWalk.platform:Destroy() end)
            groundWalk.platform = nil
        end
    end

    groundWalk.stop = function(restoreOrigin)
        groundWalk.enabled = false
        groundWalk.clear()

        local character = player.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if character and restoreOrigin and groundWalk.savedPivot then
            pcall(function()
                local root = character:FindFirstChild("HumanoidRootPart")
                if root then
                    root.Anchored = false
                    root.AssemblyLinearVelocity = Vector3.zero
                    root.AssemblyAngularVelocity = Vector3.zero
                end
                character:PivotTo(groundWalk.savedPivot)
                if root and groundWalk.rootWasAnchored ~= nil then
                    root.Anchored = groundWalk.rootWasAnchored
                end
            end)
        end
        if humanoid then
            humanoid.PlatformStand = false
            humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
        end
        groundWalk.savedPivot = nil
        groundWalk.savedPosition = nil
        groundWalk.rootWasAnchored = nil
        if groundWalk.button then
            groundWalk.button.Text = "GroundWalk"
            groundWalk.button.BackgroundColor3 = toggleOffColor
        end
    end

    groundWalk.start = function()
        local character = player.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if not character or not root or not humanoid or humanoid.Health <= 0 then
            warn("GROUNDWALK: character is not ready.")
            return false
        end

        groundWalk.clear()
        groundWalk.savedPivot = character:GetPivot()
        groundWalk.savedPosition = root.Position
        groundWalk.rootWasAnchored = root.Anchored

        local targetPivot = groundWalk.savedPivot + Vector3.new(0, -GROUND_TELEPORT_DEPTH, 0)
        local moved = pcall(function() character:PivotTo(targetPivot) end)
        if not moved then
            groundWalk.savedPivot = nil
            groundWalk.savedPosition = nil
            groundWalk.rootWasAnchored = nil
            return false
        end

        root = character:FindFirstChild("HumanoidRootPart")
        humanoid = character:FindFirstChildOfClass("Humanoid")
        if not root or not humanoid then
            groundWalk.stop(false)
            return false
        end

        local platformThickness = 10
        local footOffset = humanoid.HipHeight + (root.Size.Y * 0.5)
        local platformTopY = root.Position.Y - footOffset
        local part = Instance.new("Part")
        part.Name = "dEnzCreator_GroundWalkPlatform"
        part.Anchored = true
        part.Size = Vector3.new(250000, platformThickness, 250000)
        part.CFrame = CFrame.new(root.Position.X, platformTopY - (platformThickness * 0.5), root.Position.Z)
        part.Transparency = 1
        part.CanCollide = true
        part.CanTouch = false
        part.CanQuery = false
        part.CastShadow = false
        part.Parent = Workspace
        groundWalk.platform = part

        -- Preserve MountEiger's tested GroundWalk behavior: lock the root at the lower level.
        humanoid.PlatformStand = false
        humanoid.Sit = false
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
        root.Anchored = true

        groundWalk.enabled = true
        groundWalk.heartbeat = RunService.Heartbeat:Connect(function()
            if not groundWalk.enabled then return end
            local currentCharacter = player.Character
            local currentRoot = currentCharacter and currentCharacter:FindFirstChild("HumanoidRootPart")
            local currentHumanoid = currentCharacter and currentCharacter:FindFirstChildOfClass("Humanoid")
            if not currentRoot or not currentHumanoid or currentHumanoid.Health <= 0 or not groundWalk.platform then
                groundWalk.stop(false)
            end
        end)
        return true
    end

    groundWalk.setEnabled = function(enabled)
        if enabled then
            if groundWalk.start() then
                groundWalk.button.Text = "GroundWalk"
                groundWalk.button.BackgroundColor3 = DEFENSE_ACCENT
            else
                groundWalk.enabled = false
                groundWalk.button.Text = "GroundWalk"
                groundWalk.button.BackgroundColor3 = toggleOffColor
            end
        else
            groundWalk.stop(true)
        end
    end

    groundWalk.button.Activated:Connect(function()
        groundWalk.setEnabled(not groundWalk.enabled)
    end)

    groundWalk.characterConnection = player.CharacterAdded:Connect(function()
        if groundWalk.enabled or groundWalk.platform or groundWalk.heartbeat then
            groundWalk.enabled = false
            groundWalk.clear()
            groundWalk.savedPivot = nil
            groundWalk.savedPosition = nil
            groundWalk.rootWasAnchored = nil
            groundWalk.button.Text = "GroundWalk"
            groundWalk.button.BackgroundColor3 = toggleOffColor
        end
    end)

    -- Gravity Lock: MountEiger source behavior, integrated into dEnzCreator Defense.
    -- Save the current gravity before activation and restore that exact value on OFF.
    local gravityLock = {
        enabled = false,
        previousGravity = nil,
        worker = nil,
        button = nil,
    }

    gravityLock.button = Instance.new("TextButton")
    gravityLock.button.Name = "GravityLockToggle"
    gravityLock.button.LayoutOrder = 7
    gravityLock.button.Size = UDim2.new(0.5, -2, 0, 25)
    gravityLock.button.BackgroundColor3 = toggleOffColor
    gravityLock.button.BorderSizePixel = 0
    gravityLock.button.Text = "Gravity Lock"
    gravityLock.button.TextColor3 = Color3.new(1, 1, 1)
    gravityLock.button.TextSize = 9
    gravityLock.button.Font = Enum.Font.GothamSemibold
    gravityLock.button.TextWrapped = true
    gravityLock.button.Parent = defenseContent
    Instance.new("UICorner", gravityLock.button).CornerRadius = UDim.new(0, 7)

    gravityLock.setEnabled = function(enabled)
        if enabled then
            if gravityLock.enabled then return end

            local readOK, currentGravity = pcall(function()
                return Workspace.Gravity
            end)
            if readOK and type(currentGravity) == "number" then
                gravityLock.previousGravity = currentGravity
            else
                gravityLock.previousGravity = nil
            end

            gravityLock.enabled = true
            gravityLock.worker = task.spawn(function()
                while gravityLock.enabled do
                    pcall(function()
                        Workspace.Gravity = 99999999
                    end)
                    task.wait(0.1)
                end
            end)
            gravityLock.button.BackgroundColor3 = DEFENSE_ACCENT
        else
            gravityLock.enabled = false
            if gravityLock.worker then
                pcall(task.cancel, gravityLock.worker)
                gravityLock.worker = nil
            end

            if gravityLock.previousGravity ~= nil then
                local restoreValue = gravityLock.previousGravity
                gravityLock.previousGravity = nil
                pcall(function()
                    Workspace.Gravity = restoreValue
                end)
            end
            gravityLock.button.BackgroundColor3 = toggleOffColor
        end
    end

    gravityLock.button.Activated:Connect(function()
        gravityLock.setEnabled(not gravityLock.enabled)
    end)

    -- AntiGrab: retain MountEiger's escape behavior. When another living player
    -- comes within 20 studs, move the local character to a randomized horizontal
    -- position 120-260 studs away. Recent destinations are avoided to reduce repeats.
    local antiGrab = {
        enabled = false,
        busy = false,
        lastAt = 0,
        recentPositions = {},
        connection = nil,
        button = nil,
        triggerDistance = 20,
        cooldown = 0.15,
        minRadius = 120,
        maxRadius = 260,
        recentLimit = 6,
    }

    antiGrab.button = Instance.new("TextButton")
    antiGrab.button.Name = "AntiGrabToggle"
    antiGrab.button.LayoutOrder = 8
    antiGrab.button.Size = UDim2.new(0.5, -2, 0, 25)
    antiGrab.button.BackgroundColor3 = toggleOffColor
    antiGrab.button.BorderSizePixel = 0
    antiGrab.button.Text = "AntiGrab"
    antiGrab.button.TextColor3 = Color3.new(1, 1, 1)
    antiGrab.button.TextSize = 9
    antiGrab.button.Font = Enum.Font.GothamSemibold
    antiGrab.button.TextWrapped = true
    antiGrab.button.Parent = defenseContent
    Instance.new("UICorner", antiGrab.button).CornerRadius = UDim.new(0, 7)

    antiGrab.choosePosition = function(origin)
        local chosen = nil
        for _ = 1, 16 do
            local angle = math.random() * math.pi * 2
            local radius = antiGrab.minRadius + math.random() * (antiGrab.maxRadius - antiGrab.minRadius)
            local candidate = origin + Vector3.new(math.cos(angle) * radius, 0, math.sin(angle) * radius)
            local isRecent = false
            for _, previous in ipairs(antiGrab.recentPositions) do
                if (candidate - previous).Magnitude < 45 then
                    isRecent = true
                    break
                end
            end
            if not isRecent then
                chosen = candidate
                break
            end
        end
        chosen = chosen or (origin + Vector3.new(antiGrab.maxRadius, 0, 0))
        table.insert(antiGrab.recentPositions, chosen)
        while #antiGrab.recentPositions > antiGrab.recentLimit do
            table.remove(antiGrab.recentPositions, 1)
        end
        return chosen
    end

    antiGrab.step = function()
        if not antiGrab.enabled or antiGrab.busy then return end
        local now = os.clock()
        if now - antiGrab.lastAt < antiGrab.cooldown then return end

        local character = player.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if not root or not humanoid or humanoid.Health <= 0 then return end

        for _, otherPlayer in ipairs(game:GetService("Players"):GetPlayers()) do
            if otherPlayer ~= player then
                local otherCharacter = otherPlayer.Character
                local otherRoot = otherCharacter and otherCharacter:FindFirstChild("HumanoidRootPart")
                local otherHumanoid = otherCharacter and otherCharacter:FindFirstChildOfClass("Humanoid")
                if otherRoot and otherHumanoid and otherHumanoid.Health > 0
                    and (otherRoot.Position - root.Position).Magnitude <= antiGrab.triggerDistance then
                    antiGrab.busy = true
                    antiGrab.lastAt = now
                    local destination = antiGrab.choosePosition(root.Position)
                    local rotation = root.CFrame - root.Position
                    local ok, err = pcall(function()
                        character:PivotTo(CFrame.new(destination) * rotation)
                    end)
                    antiGrab.busy = false
                    if not ok then
                        warn("[dEnzCreator AntiGrab] Escape attempt failed: " .. tostring(err))
                    end
                    return
                end
            end
        end
    end

    antiGrab.setEnabled = function(enabled)
        antiGrab.enabled = enabled == true
        if antiGrab.connection then
            antiGrab.connection:Disconnect()
            antiGrab.connection = nil
        end
        antiGrab.busy = false
        antiGrab.lastAt = 0
        table.clear(antiGrab.recentPositions)

        if antiGrab.enabled then
            antiGrab.connection = RunService.Heartbeat:Connect(function()
                local ok, err = pcall(antiGrab.step)
                if not ok then
                    antiGrab.busy = false
                    warn("[dEnzCreator AntiGrab] Worker error: " .. tostring(err))
                end
            end)
            antiGrab.button.BackgroundColor3 = DEFENSE_ACCENT
        else
            antiGrab.button.BackgroundColor3 = toggleOffColor
        end
    end

    antiGrab.button.Activated:Connect(function()
        antiGrab.setEnabled(not antiGrab.enabled)
    end)

    local platformCharacterConnection = player.CharacterAdded:Connect(function()
        if platformEnabled then
            task.defer(createBigPlatform)
        end
    end)

    local function stopAntiFall()
        if antiFallConnection then
            antiFallConnection:Disconnect()
            antiFallConnection = nil
        end
    end

    local function getAntiFallRespawnPosition()
        local baseplate = Workspace:FindFirstChild("Baseplate")
        if baseplate then
            return baseplate.Position + Vector3.new(0, 40, 0), baseplate.Position.Y
        end
        return Vector3.new(0, 40, 0), 0
    end

    local function startAntiFall(character)
        stopAntiFall()
        if not character then return end
        antiFallConnection = RunService.Heartbeat:Connect(function()
            if not antiFallEnabled or not character or not character.Parent then return end
            local root = character:FindFirstChild("HumanoidRootPart")
            local humanoid = character:FindFirstChildOfClass("Humanoid")
            if not root or not humanoid or humanoid.Health <= 0 then return end
            local respawnPosition, baseY = getAntiFallRespawnPosition()
            if root.Position.Y < baseY then
                root.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
                root.AssemblyAngularVelocity = Vector3.new(0, 0, 0)
                character:PivotTo(CFrame.new(respawnPosition))
            end
        end)
    end

    local function setAntiFallEnabled(enabled)
        antiFallEnabled = enabled and true or false
        if antiFallEnabled then
            local character = player.Character
            if character and character.Parent then
                startAntiFall(character)
            end
            antiFallButton.Text = "Anti Fall"
            antiFallButton.BackgroundColor3 = DEFENSE_ACCENT
        else
            stopAntiFall()
            antiFallButton.Text = "Anti Fall"
            antiFallButton.BackgroundColor3 = toggleOffColor
        end
    end

    antiFallButton.Activated:Connect(function()
        setAntiFallEnabled(not antiFallEnabled)
    end)

    antiFallCharacterConnection = player.CharacterAdded:Connect(function(newCharacter)
        task.wait(0.5)
        if antiFallEnabled then
            startAntiFall(newCharacter)
        end
    end)

    -- Disconnect background listeners when the main dEnzCreator GUI is closed.
    gui.Destroying:Connect(function()
        antiAnchorEnabled = false
        if antiAnchorConnection then
            antiAnchorConnection:Disconnect()
            antiAnchorConnection = nil
        end
        antiFallEnabled = false
        stopAntiFall()
        platformEnabled = false
        removeBigPlatform()
        platGuard.enabled = false
        platGuard.remove()
        skyWalk.stop(false)
        groundWalk.stop(false)
        gravityLock.setEnabled(false)
        antiGrab.setEnabled(false)
        if groundWalk.characterConnection then
            groundWalk.characterConnection:Disconnect()
            groundWalk.characterConnection = nil
        end
        if skyWalk.characterConnection then
            skyWalk.characterConnection:Disconnect()
            skyWalk.characterConnection = nil
        end
        if platGuard.characterConnection then
            platGuard.characterConnection:Disconnect()
            platGuard.characterConnection = nil
        end
        if platformCharacterConnection then
            platformCharacterConnection:Disconnect()
            platformCharacterConnection = nil
        end
        if antiFallCharacterConnection then
            antiFallCharacterConnection:Disconnect()
            antiFallCharacterConnection = nil
        end
    end)
end

local emotesEnabled = false
local emotesToggle = Instance.new("TextButton")
emotesToggle.Name = "EmotesToggle"
emotesToggle.LayoutOrder = 1
emotesToggle.Size = UDim2.new(0.5, -2, 0, 25)
emotesToggle.BackgroundColor3 = toggleOffColor
emotesToggle.BorderSizePixel = 0
emotesToggle.Text = "Emotes"
emotesToggle.TextColor3 = Color3.new(1, 1, 1)
emotesToggle.TextSize = 10
emotesToggle.Font = Enum.Font.GothamSemibold
emotesToggle.Parent = characterContent
Instance.new("UICorner", emotesToggle).CornerRadius = UDim.new(0, 7)
emotesToggle.Activated:Connect(function()
    emotesEnabled = not emotesEnabled
    emotesToggle.BackgroundColor3 = emotesEnabled and CHARACTER_ACCENT or toggleOffColor
    if emotesEnabled then
        task.spawn(function()
            local ok, err = pcall(loadCustomEmotes)
            if not ok then
                emotesEnabled = false
                emotesToggle.BackgroundColor3 = toggleOffColor
                warn("[dEnzCreator Emotes] Load failed: " .. tostring(err))
                pcall(function()
                    game:GetService("StarterGui"):SetCore("SendNotification", {
                        Title = "dEnzCreator Emotes", Text = "Failed to load Emotes. Check the executor/log.", Duration = 5
                    })
                end)
            end
        end)
    else
        pcall(disconnectActionPack)
    end
end)


-- ===== MountEiger GELUT Wall Clip core (integrated) =====
-- Preserve every part's original CanCollide value and restore it on OFF.
-- The worker stays alive across respawns; old-character parts are restored.
local wallClipEnabled = false
local wallClipConnection = nil
local wallClipOriginal = setmetatable({}, {__mode = "k"})
local wallClipCharacterConnection = nil

local function restoreWallClipParts()
    for part, originalValue in pairs(wallClipOriginal) do
        if part and part.Parent then
            pcall(function()
                part.CanCollide = originalValue
            end)
        end
        wallClipOriginal[part] = nil
    end
end

local function setWallClipEnabled(enabled)
    wallClipEnabled = enabled == true

    if wallClipConnection then
        pcall(function() wallClipConnection:Disconnect() end)
        wallClipConnection = nil
    end

    if not wallClipEnabled then
        restoreWallClipParts()
        return
    end

    wallClipConnection = RunService.Stepped:Connect(function()
        if not running or not gui or not gui.Parent or not wallClipEnabled then
            return
        end

        local currentCharacter = player.Character
        if not currentCharacter then return end

        for _, part in ipairs(currentCharacter:GetDescendants()) do
            if part:IsA("BasePart") then
                if wallClipOriginal[part] == nil then
                    wallClipOriginal[part] = part.CanCollide
                end
                if part.CanCollide then
                    part.CanCollide = false
                end
            end
        end
    end)
end

-- Match MountEiger respawn behavior: restore old parts; worker applies to new character.
wallClipCharacterConnection = player.CharacterAdded:Connect(function()
    restoreWallClipParts()
end)


local wallClipToggle = Instance.new("TextButton")
wallClipToggle.Name = "WallClipToggle"
wallClipToggle.LayoutOrder = 2
wallClipToggle.Size = UDim2.new(0.5, -2, 0, 25)
wallClipToggle.BackgroundColor3 = toggleOffColor
wallClipToggle.BorderSizePixel = 0
wallClipToggle.Text = "WallClip"
wallClipToggle.TextColor3 = Color3.new(1, 1, 1)
wallClipToggle.TextSize = 10
wallClipToggle.Font = Enum.Font.GothamSemibold
wallClipToggle.Parent = characterContent
Instance.new("UICorner", wallClipToggle).CornerRadius = UDim.new(0, 7)
wallClipToggle.MouseButton1Click:Connect(function()
    local enabled = not wallClipEnabled
    setWallClipEnabled(enabled)
    wallClipToggle.BackgroundColor3 = enabled and CHARACTER_ACCENT or toggleOffColor
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", {
            Title = "WallClip",
            Text = enabled and "WallClip enabled" or "WallClip disabled",
            Duration = 2
        })
    end)
end)

-- Character grid: row 1 Emotes + WallClip; row 2 Hide Maps placeholder + ESP.
local hideMapsPlaceholder = Instance.new("TextButton")
hideMapsPlaceholder.Name = "HideMapsPlaceholder"
hideMapsPlaceholder.LayoutOrder = 3
hideMapsPlaceholder.Size = UDim2.new(0.5, -2, 0, 25)
hideMapsPlaceholder.BackgroundColor3 = toggleOffColor
hideMapsPlaceholder.BorderSizePixel = 0
hideMapsPlaceholder.Text = "Hide Maps"
hideMapsPlaceholder.TextColor3 = Color3.new(1, 1, 1)
hideMapsPlaceholder.TextSize = 10
hideMapsPlaceholder.Font = Enum.Font.GothamSemibold
hideMapsPlaceholder.Parent = characterContent
Instance.new("UICorner", hideMapsPlaceholder).CornerRadius = UDim.new(0, 7)
hideMapsPlaceholder.Activated:Connect(function()
    local enabled = not mountEigerMapHidden
    local ok = setMountEigerHideMap(enabled)
    if ok then
        hideMapsPlaceholder.BackgroundColor3 = enabled and CHARACTER_ACCENT or toggleOffColor
        pcall(function()
            game:GetService("StarterGui"):SetCore("SendNotification", {
                Title = "Hide Maps",
                Text = enabled and "Environment hidden; replacement floor created."
                    or "Environment restored.",
                Duration = 2
            })
        end)
    else
        hideMapsPlaceholder.BackgroundColor3 = toggleOffColor
    end
end)

local espToggle = Instance.new("TextButton")
espToggle.Name = "ESPToggle"
espToggle.LayoutOrder = 4
espToggle.Size = UDim2.new(0.5, -2, 0, 25)
espToggle.BackgroundColor3 = toggleOffColor
espToggle.BorderSizePixel = 0
espToggle.Text = "ESP"
espToggle.TextColor3 = Color3.new(1, 1, 1)
espToggle.TextSize = 10
espToggle.Font = Enum.Font.GothamSemibold
espToggle.Parent = characterContent
Instance.new("UICorner", espToggle).CornerRadius = UDim.new(0, 7)

local characterExpanded, minimized
local setESPPanelVisible = function() end

-- ===== dEnzCreator ESP + Player List (embedded in the existing V2 UI) =====
local cleanupStandaloneESP = (function()
local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer
local espConnections = {}
local function trackESPConnection(connection)
    espConnections[#espConnections + 1] = connection
    return connection
end

-- ESP Player List is embedded in the existing dEnzCreator ScreenGui and main frame.
-- It is shown below the Character accordion only when the ESP button is enabled.
local panel = Instance.new("Frame")
panel.Name = "ESPPlayerListPanel"
panel.LayoutOrder = 8
-- Floating panel stays inside the EXISTING dEnzCreator ScreenGui, not a second GUI.
panel.Size = UDim2.new(0, frame.AbsoluteSize.X, 0, 190)
-- Keep Player List exactly as wide as the main dEnzV2 panel.
frame:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
    panel.Size = UDim2.new(0, frame.AbsoluteSize.X, 0, 190)
end)
panel.AnchorPoint = Vector2.new(0, 0)
panel.BackgroundColor3 = Color3.fromRGB(18, 21, 36)
panel.BackgroundTransparency = 0.08
panel.BorderSizePixel = 0
panel.Visible = false
panel.ZIndex = 20
panel.Parent = gui
-- Start beside the main dEnzV2 panel when possible; otherwise keep it on-screen.
task.defer(function()
    local camera = Workspace.CurrentCamera
    local viewport = camera and camera.ViewportSize or Vector2.new(360, 640)
    local mainPos, mainSize = frame.AbsolutePosition, frame.AbsoluteSize
    local startX = mainPos.X + mainSize.X + 8
    local panelWidth = frame.AbsoluteSize.X
    if startX + panelWidth > viewport.X - 8 then
        startX = math.max(8, viewport.X - panelWidth - 8)
    end
    local startY = math.clamp(mainPos.Y, 8, math.max(8, viewport.Y - 198))
    panel.Position = UDim2.fromOffset(startX, startY)
end)
Instance.new("UICorner", panel).CornerRadius = UDim.new(0, 7)
local outline = Instance.new("UIStroke", panel)
outline.Color = Color3.fromRGB(83, 99, 160)
outline.Thickness = 1

local header = Instance.new("TextLabel")
header.Size = UDim2.new(1, -12, 0, 22)
header.Position = UDim2.fromOffset(6, 2)
header.BackgroundTransparency = 1
header.Text = "ESP  |  PLAYER LIST"
header.TextColor3 = Color3.fromRGB(245, 247, 255)
header.Font = Enum.Font.GothamBold
header.TextSize = 10
header.TextXAlignment = Enum.TextXAlignment.Left
header.Active = true
header.ZIndex = 21
header.Parent = panel

local function makeButton(name, text, posY, color)
    local b = Instance.new("TextButton")
    b.Name = name
    b.Size = UDim2.new(1, -12, 0, 23)
    b.Position = UDim2.fromOffset(6, posY)
    b.BackgroundColor3 = color
    b.BorderSizePixel = 0
    b.Text = text
    b.TextColor3 = Color3.fromRGB(245, 247, 255)
    b.Font = Enum.Font.GothamSemibold
    b.TextSize = 9
    b.AutoButtonColor = true
    b.ZIndex = 21
    b.Parent = panel
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 5)
    return b
end

local allButton = makeButton("AllPlayers", "ALL PLAYERS", 27, Color3.fromRGB(50, 67, 145))
local listTitle = Instance.new("TextLabel")
listTitle.Size = UDim2.new(1, -12, 0, 16)
listTitle.Position = UDim2.fromOffset(6, 53)
listTitle.BackgroundTransparency = 1
listTitle.Text = "SELECT A PLAYER"
listTitle.TextColor3 = Color3.fromRGB(185, 194, 225)
listTitle.Font = Enum.Font.GothamBold
listTitle.TextSize = 8
listTitle.TextXAlignment = Enum.TextXAlignment.Left
listTitle.ZIndex = 21
listTitle.Parent = panel

local list = Instance.new("ScrollingFrame")
list.Name = "PlayerList"
list.Size = UDim2.new(1, -12, 0, 91)
list.Position = UDim2.fromOffset(6, 70)
list.BackgroundColor3 = Color3.fromRGB(20, 24, 43)
list.BackgroundTransparency = 0.1
list.BorderSizePixel = 0
list.ScrollBarThickness = 2
list.ZIndex = 21
list.CanvasSize = UDim2.new(0, 0, 0, 0)
list.Parent = panel
Instance.new("UICorner", list).CornerRadius = UDim.new(0, 5)
local listLayout = Instance.new("UIListLayout")
listLayout.Padding = UDim.new(0, 3)
listLayout.SortOrder = Enum.SortOrder.LayoutOrder
listLayout.Parent = list
local listPadding = Instance.new("UIPadding")
listPadding.PaddingTop = UDim.new(0, 4)
listPadding.PaddingBottom = UDim.new(0, 4)
listPadding.PaddingLeft = UDim.new(0, 4)
listPadding.PaddingRight = UDim.new(0, 4)
listPadding.Parent = list

local status = Instance.new("TextLabel")
status.Size = UDim2.new(1, -12, 0, 17)
status.Position = UDim2.fromOffset(6, 165)
status.BackgroundTransparency = 1
status.Text = "Target: All Players"
status.TextColor3 = Color3.fromRGB(170, 180, 210)
status.Font = Enum.Font.Gotham
status.TextSize = 8
status.TextXAlignment = Enum.TextXAlignment.Left
status.Active = true
status.ZIndex = 21
status.Parent = panel

-- Both the header and footer/status strip are drag handles (mouse + touch).
local draggingESPPanel = false
local dragStartPosition = nil
local panelStartPosition = nil
local function beginESPPanelDrag(input)
    if input.UserInputType ~= Enum.UserInputType.MouseButton1
        and input.UserInputType ~= Enum.UserInputType.Touch then return end
    draggingESPPanel = true
    dragStartPosition = input.Position
    panelStartPosition = panel.Position
end
local function endESPPanelDrag(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        draggingESPPanel = false
    end
end
trackESPConnection(header.InputBegan:Connect(beginESPPanelDrag))
trackESPConnection(status.InputBegan:Connect(beginESPPanelDrag))
trackESPConnection(UserInputService.InputChanged:Connect(function(input)
    if not draggingESPPanel then return end
    if input.UserInputType ~= Enum.UserInputType.MouseMovement
        and input.UserInputType ~= Enum.UserInputType.Touch then return end
    local delta = input.Position - dragStartPosition
    panel.Position = UDim2.new(
        panelStartPosition.X.Scale, panelStartPosition.X.Offset + delta.X,
        panelStartPosition.Y.Scale, panelStartPosition.Y.Offset + delta.Y
    )
end))
trackESPConnection(UserInputService.InputEnded:Connect(endESPPanelDrag))

trackESPConnection(listLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
    list.CanvasSize = UDim2.new(0, 0, 0, listLayout.AbsoluteContentSize.Y + 10)
end))


local playerESPEnabled = false
setESPPanelVisible = function(visible) panel.Visible = visible == true and playerESPEnabled end
local selectedPlayer = nil -- nil = All Players
local espObjects = {}

local function isPlayerSelected(targetPlayer)
    return selectedPlayer == nil or selectedPlayer == targetPlayer
end

local function readUpgradeLevel(player, upgradeName)
    local upgrades = player:FindFirstChild("Upgrades")
    if not upgrades then return nil end
    local upgrade = upgrades:FindFirstChild(upgradeName)
    if not upgrade then return nil end
    local ok, value = pcall(function() return upgrade.Value end)
    if ok and typeof(value) == "number" then return value end
    return nil
end

local function formatESPNumber(value)
    if value == nil then return "N/A" end
    if math.abs(value - math.floor(value)) < 0.000001 then
        local raw = tostring(math.floor(value))
        local formatted = raw:reverse():gsub("(%d%d%d)", "%1,"):reverse()
        return formatted:gsub("^,", "")
    end
    return string.format("%.1f", value):gsub("%.0$", "")
end

-- Same effective-value formulas used by the standalone V2.2 module.
local function getEffectiveESPValue(upgradeName, level)
    if level == nil then return nil end
    if upgradeName == "MaxSize" then
        return math.floor(((level + 0.5) ^ 2 - 0.25) / 2 * 100)
    elseif upgradeName == "Multiplier" then
        return math.floor(level)
    elseif upgradeName == "Speed" then
        return math.floor(level * 2 + 10)
    elseif upgradeName == "EatSpeed" then
        return math.floor((1 + (level - 1) * 0.2) * 10) / 10
    end
    return nil
end

local function espStatText(player, upgradeName)
    local level = readUpgradeLevel(player, upgradeName)
    if level == nil then return upgradeName .. ": N/A" end
    local effective = getEffectiveESPValue(upgradeName, level)
    if effective == nil then return upgradeName .. ": " .. formatESPNumber(level) end
    return upgradeName .. ": " .. formatESPNumber(effective)
        .. "  (Lv. " .. formatESPNumber(level) .. ")"
end

local function removePlayerStatsESP(targetPlayer)
    local entry = espObjects[targetPlayer]
    if entry then
        if entry.billboard then pcall(function() entry.billboard:Destroy() end) end
        espObjects[targetPlayer] = nil
    end
end

local function createPlayerStatsESP(targetPlayer)
    if targetPlayer == LocalPlayer then return end
    local character = targetPlayer.Character
    if not character then return end
    local adornee = character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart")
    if not adornee then return end

    removePlayerStatsESP(targetPlayer)

    local billboard = Instance.new("BillboardGui")
    billboard.Name = "dEnzCreator_PlayerESP_V22"
    billboard.Adornee = adornee
    billboard.AlwaysOnTop = true
    billboard.LightInfluence = 0
    billboard.Size = UDim2.fromOffset(160, 65)
    billboard.StudsOffset = Vector3.new(0, 3.3, 0)
    billboard.MaxDistance = 10000
    billboard.Enabled = playerESPEnabled and isPlayerSelected(targetPlayer)
    billboard.Parent = character

    local background = Instance.new("Frame")
    background.Name = "Card"
    background.Size = UDim2.fromScale(1, 1)
    background.BackgroundColor3 = Color3.fromRGB(7, 10, 27)
    background.BackgroundTransparency = 0.32
    background.BorderSizePixel = 0
    background.Parent = billboard
    Instance.new("UICorner", background).CornerRadius = UDim.new(0, 9)

    local stroke = Instance.new("UIStroke")
    stroke.Color = Color3.fromRGB(83, 99, 226)
    stroke.Thickness = 1
    stroke.Transparency = 0.12
    stroke.Parent = background

    local avatar = Instance.new("ImageLabel")
    avatar.Name = "Avatar"
    avatar.Size = UDim2.fromOffset(47, 47)
    avatar.Position = UDim2.fromOffset(3, 9)
    avatar.BackgroundColor3 = Color3.fromRGB(17, 22, 48)
    avatar.BackgroundTransparency = 0
    avatar.BorderSizePixel = 0
    avatar.ScaleType = Enum.ScaleType.Crop
    avatar.Parent = background
    Instance.new("UICorner", avatar).CornerRadius = UDim.new(1, 0)
    local avatarStroke = Instance.new("UIStroke")
    avatarStroke.Color = Color3.fromRGB(83, 99, 226)
    avatarStroke.Thickness = 1
    avatarStroke.Parent = avatar

    task.spawn(function()
        local ok, imageUrl = pcall(function()
            return Players:GetUserThumbnailAsync(targetPlayer.UserId,
                Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)
        end)
        if ok and avatar.Parent then avatar.Image = imageUrl end
    end)

    local nameLabel = Instance.new("TextLabel")
    nameLabel.Name = "PlayerName"
    nameLabel.Size = UDim2.new(1, -56, 0, 14)
    nameLabel.Position = UDim2.fromOffset(51, 2)
    nameLabel.BackgroundTransparency = 1
    nameLabel.TextColor3 = Color3.fromRGB(245, 247, 255)
    nameLabel.Font = Enum.Font.GothamBold
    nameLabel.TextSize = 12
    nameLabel.TextXAlignment = Enum.TextXAlignment.Left
    nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
    nameLabel.Parent = background

    local usernameLabel = Instance.new("TextLabel")
    usernameLabel.Name = "Username"
    usernameLabel.Size = UDim2.new(1, -56, 0, 13)
    usernameLabel.Position = UDim2.fromOffset(51, 15)
    usernameLabel.BackgroundTransparency = 1
    usernameLabel.TextColor3 = Color3.fromRGB(190, 197, 220)
    usernameLabel.Font = Enum.Font.Gotham
    usernameLabel.TextSize = 11
    usernameLabel.TextXAlignment = Enum.TextXAlignment.Left
    usernameLabel.TextTruncate = Enum.TextTruncate.AtEnd
    usernameLabel.Parent = background

    local stats = Instance.new("TextLabel")
    stats.Name = "Stats"
    stats.Size = UDim2.new(1, -53, 0, 37)
    stats.Position = UDim2.fromOffset(51, 27)
    stats.BackgroundTransparency = 1
    stats.TextColor3 = Color3.fromRGB(245, 247, 255)
    stats.TextStrokeTransparency = 0.85
    stats.Font = Enum.Font.Gotham
    stats.TextSize = 9
    stats.TextXAlignment = Enum.TextXAlignment.Left
    stats.TextYAlignment = Enum.TextYAlignment.Top
    stats.TextWrapped = false
    stats.Parent = background

    espObjects[targetPlayer] = {
        billboard = billboard,
        nameLabel = nameLabel,
        usernameLabel = usernameLabel,
        statsLabel = stats,
        character = character
    }
end

local function updatePlayerStatsESP(targetPlayer)
    if targetPlayer == LocalPlayer then return end
    local character = targetPlayer.Character
    if not character then
        removePlayerStatsESP(targetPlayer)
        return
    end
    local entry = espObjects[targetPlayer]
    if not entry or entry.character ~= character or not entry.billboard or not entry.billboard.Parent then
        createPlayerStatsESP(targetPlayer)
        entry = espObjects[targetPlayer]
    end
    if not entry then return end

    entry.nameLabel.Text = targetPlayer.DisplayName
    entry.usernameLabel.Text = "@" .. targetPlayer.Name
    entry.statsLabel.Text = table.concat({
        espStatText(targetPlayer, "MaxSize"),
        espStatText(targetPlayer, "Multiplier"),
        espStatText(targetPlayer, "Speed"),
        espStatText(targetPlayer, "EatSpeed")
    }, "\n")
    entry.billboard.Enabled = playerESPEnabled and isPlayerSelected(targetPlayer)
end

local function setSelectedPlayer(targetPlayer)
    if targetPlayer ~= nil and targetPlayer == LocalPlayer then return end
    selectedPlayer = targetPlayer
    for otherPlayer, entry in pairs(espObjects) do
        if entry.billboard then
            entry.billboard.Enabled = playerESPEnabled and isPlayerSelected(otherPlayer)
        end
    end
    if playerESPEnabled then
        if selectedPlayer then
            updatePlayerStatsESP(selectedPlayer)
        else
            for _, otherPlayer in ipairs(Players:GetPlayers()) do
                if otherPlayer ~= LocalPlayer then updatePlayerStatsESP(otherPlayer) end
            end
        end
    end
end

-- Safety Guard V2: ESP update loop runs only while the existing toggle is ON.
-- A generation token prevents duplicate/stale loops after rapid toggle changes.
local ESP_UPDATE_INTERVAL = 1.5
local espLoopGeneration = 0

local function startPlayerESPUpdateLoop()
    espLoopGeneration = espLoopGeneration + 1
    local thisGeneration = espLoopGeneration

    task.spawn(function()
        while playerESPEnabled and thisGeneration == espLoopGeneration do
            for _, targetPlayer in ipairs(Players:GetPlayers()) do
                if not playerESPEnabled or thisGeneration ~= espLoopGeneration then
                    break
                end
                updatePlayerStatsESP(targetPlayer)
            end
            if playerESPEnabled and thisGeneration == espLoopGeneration then
                task.wait(ESP_UPDATE_INTERVAL)
            end
        end
    end)
end

local function setPlayerESPEnabled(enabled)
    local nextEnabled = enabled == true
    if playerESPEnabled == nextEnabled then return end

    playerESPEnabled = nextEnabled
    if playerESPEnabled then
        for _, targetPlayer in ipairs(Players:GetPlayers()) do
            updatePlayerStatsESP(targetPlayer)
        end
        startPlayerESPUpdateLoop()
    else
        -- Invalidates the active loop immediately; it exits at its next check.
        espLoopGeneration = espLoopGeneration + 1
        for _, entry in pairs(espObjects) do
            if entry.billboard then entry.billboard.Enabled = false end
        end
    end
end

trackESPConnection(Players.PlayerAdded:Connect(function(targetPlayer)
    trackESPConnection(targetPlayer.CharacterAdded:Connect(function()
        task.wait(0.5)
        if playerESPEnabled then updatePlayerStatsESP(targetPlayer) end
    end))
    if playerESPEnabled then updatePlayerStatsESP(targetPlayer) end
end))
trackESPConnection(Players.PlayerRemoving:Connect(removePlayerStatsESP))
for _, targetPlayer in ipairs(Players:GetPlayers()) do
    if targetPlayer ~= LocalPlayer then
        trackESPConnection(targetPlayer.CharacterAdded:Connect(function()
            task.wait(0.5)
            if playerESPEnabled then updatePlayerStatsESP(targetPlayer) end
        end))
    end
end

-- The ESP loop is started/stopped by setPlayerESPEnabled; no idle polling loop.

local function refreshPlayerList()
    for _, child in ipairs(list:GetChildren()) do
        if child:IsA("TextButton") then child:Destroy() end
    end
    local currentPlayers = Players:GetPlayers()
    table.sort(currentPlayers, function(a, b) return a.Name:lower() < b.Name:lower() end)
    for index, target in ipairs(currentPlayers) do
        if target ~= LocalPlayer then
            local item = Instance.new("TextButton")
            item.Name = "Player_" .. target.UserId
            item.Size = UDim2.new(1, -2, 0, 25)
            item.BackgroundColor3 = target == selectedPlayer and Color3.fromRGB(66, 91, 190) or Color3.fromRGB(34, 40, 65)
            item.BorderSizePixel = 0
            item.Text = target.DisplayName .. "  (@" .. target.Name .. ")"
            item.TextColor3 = Color3.fromRGB(240, 243, 255)
            item.Font = Enum.Font.Gotham
            item.TextSize = 10
            item.TextTruncate = Enum.TextTruncate.AtEnd
            item.ZIndex = 22
            item.LayoutOrder = index
            item.Parent = list
            Instance.new("UICorner", item).CornerRadius = UDim.new(0, 5)
            item.MouseButton1Click:Connect(function()
                setSelectedPlayer(target)
                status.Text = "Target: @" .. target.Name
                refreshPlayerList()
            end)
        end
    end
end

trackESPConnection(allButton.MouseButton1Click:Connect(function()
    setSelectedPlayer(nil)
    status.Text = "Target: All Players"
    refreshPlayerList()
end))
trackESPConnection(espToggle.Activated:Connect(function()
    setPlayerESPEnabled(not playerESPEnabled)
    setESPPanelVisible(characterExpanded and not minimized)
    espToggle.BackgroundColor3 = playerESPEnabled and CHARACTER_ACCENT or toggleOffColor
end))
trackESPConnection(Players.PlayerAdded:Connect(refreshPlayerList))
trackESPConnection(Players.PlayerRemoving:Connect(function(target)
    if selectedPlayer == target then
        selectedPlayer = nil
        status.Text = "Target: All Players"
    end
    task.defer(refreshPlayerList)
end))
refreshPlayerList()



return function()
    draggingESPPanel = false
    pcall(setPlayerESPEnabled, false)
    for index = #espConnections, 1, -1 do
        local connection = espConnections[index]
        if connection then pcall(function() connection:Disconnect() end) end
        espConnections[index] = nil
    end
    if panel and panel.Parent then pcall(function() panel:Destroy() end) end
    if espToggle and espToggle.Parent then
        espToggle.BackgroundColor3 = toggleOffColor
    end
end

end)()
-- ===== End embedded ESP module =====

local safetyGuardEnabled = false
local safetyGuardMissingSince = nil
local SAFETY_GUARD_TIMEOUT = 8
local autoFarmToggle = nil

local function safetyGuardStep()
    if not safetyGuardEnabled or not CFG.Farm then
        safetyGuardMissingSince = nil
        return
    end

    local char = player.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local events = char and char:FindFirstChild("Events")
    local grab = events and events:FindFirstChild("Grab")
    local eat = events and events:FindFirstChild("Eat")
    local ready = hum and hum.Health > 0 and root and grab and eat

    if ready then
        safetyGuardMissingSince = nil
        return
    end

    safetyGuardMissingSince = safetyGuardMissingSince or os.clock()
    if os.clock() - safetyGuardMissingSince < SAFETY_GUARD_TIMEOUT then
        return
    end

    -- Fail safe: stop farming; do not attempt to bypass or conceal game checks.
    CFG.Farm = false
    lootCoinsCandyEnabled = false
    afkProtectionEnabled = false
    safetyGuardEnabled = false
    safetyGuardMissingSince = nil
    lastCubeLootScanAt = 0
    lastCandyLootScanAt = 0
    local playerScripts = player:FindFirstChild("PlayerScripts")
    local cubeVis = playerScripts and playerScripts:FindFirstChild("CubeVis")
    if cubeVis then cubeVis.Enabled = true end
    if autoFarmToggle then
        autoFarmToggle.Text = "Auto Farm"
        autoFarmToggle.BackgroundColor3 = toggleOffColor
    end
    setCharacterTransition(false)
    restoreWorldRoots()
    setHiddenMaps(false)
    removeFarmFloor()
    pendingLandingMap = nil
    landingConfirmedAt = nil
    safetyGuardMissingSince = nil
    warn("[dEnzCreator Protect] Safety Guard stopped AutoFarm: required character components unavailable.")
end

local function makeToggle(label, order, color, initial, callback)
    local b = Instance.new("TextButton")
    b.Name = label:gsub("%s+", "") .. "Toggle"
    b.LayoutOrder = order
    b.Size = UDim2.new(0.5, -2, 0, 30)
    b.BackgroundColor3 = initial and color or toggleOffColor
    b.BorderSizePixel = 0
    b.Text = label
    b.TextColor3 = Color3.new(1, 1, 1)
    b.TextSize = 9
    b.Font = Enum.Font.GothamSemibold
    b.TextWrapped = true
    b.Parent = controlsContent
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 7)
    local enabled = initial
    b.Activated:Connect(function()
        enabled = not enabled
        b.BackgroundColor3 = enabled and color or toggleOffColor
        callback(enabled)
    end)
    return b
end

local autoEatToggle = makeToggle("Auto Eat", 1, AUTO_ACCENT, CFG.AutoEat, function(on)
    CFG.AutoEat = on
    -- Loot collection follows either active farming mode.
    -- Auto Eat in public mode must collect Cube + Candy too.
    lootCoinsCandyEnabled = on or CFG.Farm or modeGlitchEnabled
    lastCubeLootScanAt = 0
    lastCandyLootScanAt = 0
    autoEatPhase = "grab"
    nextAutoEatActionAt = 0
    if not on then
        -- Stop any in-progress automatic Grab/Eat phase cleanly.
        autoEatPhase = "grab"
        nextAutoEatActionAt = 0
    end
    -- Auto Eat is intentionally a public-mode Grab/Eat helper only.
    -- No AutoFarm floor, map hiding, root detaching, teleport anchor, or
    -- character transition is activated by this toggle.
    if on and not CFG.Farm then
        pcall(autoEatStep)
    end
    print("[dEnzCreator Auto Eat]", on and "ON" or "OFF")
end)

autoFarmToggle = makeToggle("Auto Farm", 2, AUTO_ACCENT, CFG.Farm, function(on)
    if on and mountEigerMapHidden then
        setMountEigerHideMap(false)
        if hideMapsPlaceholder then
            hideMapsPlaceholder.BackgroundColor3 = toggleOffColor
        end
    end
    CFG.Farm = on
    -- Keep loot collection running if Auto Eat remains enabled.
    lootCoinsCandyEnabled = on or CFG.AutoEat or modeGlitchEnabled
    afkProtectionEnabled = on
    safetyGuardEnabled = on
    safetyGuardMissingSince = nil
    lastCubeLootScanAt = 0
    lastCandyLootScanAt = 0
    local playerScripts = player:FindFirstChild("PlayerScripts")
    local cubeVis = playerScripts and playerScripts:FindFirstChild("CubeVis")
    if cubeVis then cubeVis.Enabled = not on end
    if on then
        ensureFarmFloor()
        setHiddenMaps(true)
        setCharacterTransition(true)
        pendingLandingMap = getMapName()
        landingConfirmedAt = nil
        noFoodMapKey = select(2, getMapName())
        noFoodSkipSentForMap = false
        lastFoodScanAt = 0
        lastLandingAttempt = 0
        pcall(farmStep)
    else
        -- Always release AutoFarm-only character/world changes when Farm turns OFF.
        -- AutoEat does not need LocalChunkManager/Animate disabled or detached map roots.
        setCharacterTransition(false)
        setMountEigerHideMap(false)
        restoreWorldRoots()
        setHiddenMaps(false)
        removeFarmFloor()

        -- Discard the old farm action schedule so manual Grab/Eat is not left
        -- waiting on a stale phase/timestamp from the previous farm session.
        grabEatPhase = "grab"
        nextGrabEatActionAt = 0
        autoEatPhase = "grab"
        nextAutoEatActionAt = 0
        pendingLandingMap = nil
        landingConfirmedAt = nil
        noFoodSince = nil
        chunksReadySince = nil
        noFoodSkipSentForMap = false
    end
    print("[dEnzCreator AutoFarm]", on and "ON" or "OFF")
end)

local autoClaimEnabled = false
local lastRewardClaim = 0
local lastSpinRequest = 0
local function claimRewardsStep()
    if not autoClaimEnabled or os.clock() - lastRewardClaim < 1 then return end
    lastRewardClaim = os.clock()
    local events = ReplicatedStorage:FindFirstChild("Events")
    if not events then return end
    local timedRewards = player:FindFirstChild("TimedRewards")
    local rewardEvent = events:FindFirstChild("RewardEvent")
    if timedRewards and rewardEvent then
        for _, reward in ipairs(timedRewards:GetChildren()) do
            local value
            pcall(function() value = tonumber(reward.Value) end)
            if value and value > 0 then
                pcall(function() rewardEvent:FireServer(reward) end)
            end
        end
    end
    local spinEvent = events:FindFirstChild("SpinEvent")
    if spinEvent and os.clock() - lastSpinRequest >= 10 then
        lastSpinRequest = os.clock()
        pcall(function() spinEvent:FireServer() end)
    end
end
makeToggle("Rewards", 3, AUTO_ACCENT, false, function(on)
    autoClaimEnabled = on
    -- Rewards also enables the existing loot collector: Cube + Candy + local-player Ornaments.
    -- Keep collection alive when another mode still needs it after Rewards is turned OFF.
    lootCoinsCandyEnabled = on or CFG.AutoEat or CFG.Farm or modeGlitchEnabled
    lastCubeLootScanAt = 0
    lastCandyLootScanAt = 0
    pendingCandyPickup.ornamentsLastScanAt = 0
end)

-- Glitch Mode owns its Grab > Eat 1 > Eat 2 > Throw + clockwise spiral teleport cycle.
local glitchModeToggle = makeToggle("Glitch Mode", 4, AUTO_ACCENT, false, function(on)
    setModeGlitchEnabled(on)
    lootCoinsCandyEnabled = on or CFG.AutoEat or CFG.Farm
    lastCubeLootScanAt = 0
    lastCandyLootScanAt = 0
    autoEatPhase = "grab"
    nextAutoEatActionAt = 0
    print("[dEnzCreator Glitch Mode]", on and "ON" or "OFF",
        on and "Grab > Eat 1 > Eat 2 > Throw + Clockwise Spiral" or "disabled")
end)
local controlsExpanded = false
characterExpanded = false
local statusExpanded = false
minimized = false

characterFolderButton.Activated:Connect(function()
    characterExpanded = not characterExpanded
    characterContent.Visible = characterExpanded
    setESPPanelVisible(characterExpanded and not minimized)
    characterFolderButton.Text = characterExpanded and "-" or "+"
end)

controlsFolderButton.Activated:Connect(function()
    controlsExpanded = not controlsExpanded
    controlsContent.Visible = controlsExpanded
    controlsFolderButton.Text = controlsExpanded and "-" or "+"
end)

statusFolderButton.Activated:Connect(function()
    statusExpanded = not statusExpanded
    statusContent.Visible = statusExpanded
    statusFolderButton.Text = statusExpanded and "-" or "+"
end)

minimize.Activated:Connect(function()
    minimized = not minimized
    autoFolderHeader.Visible = not minimized
    controlsContent.Visible = not minimized and controlsExpanded
    if frame:FindFirstChild("BattleHeader") then
        frame:FindFirstChild("BattleHeader").Visible = not minimized
    end
    if frame:FindFirstChild("BattleContent") then
        frame:FindFirstChild("BattleContent").Visible =
            not minimized and frame:FindFirstChild("BattleContent"):GetAttribute("Expanded") == true
    end
    characterFolderHeader.Visible = not minimized
    characterContent.Visible = not minimized and characterExpanded
    setESPPanelVisible(not minimized and characterExpanded)
    if frame:FindFirstChild("DefenseHeader") then
        frame:FindFirstChild("DefenseHeader").Visible = not minimized
    end
    if frame:FindFirstChild("DefenseContent") then
        frame:FindFirstChild("DefenseContent").Visible =
            not minimized and frame:FindFirstChild("DefenseContent"):GetAttribute("Expanded") == true
    end
    statusFolderHeader.Visible = not minimized
    statusContent.Visible = not minimized and statusExpanded
    minimize.Text = minimized and "+" or "-"
end)
close.Activated:Connect(function()
    running, CFG.Farm = false, false
    afkProtectionEnabled = false
    if afkProtectionConnection then afkProtectionConnection:Disconnect(); afkProtectionConnection = nil end
    autoClaimEnabled = false
    lootCoinsCandyEnabled = false
    emotesEnabled = false
    pcall(disconnectActionPack)
    pcall(cleanupStandaloneESP)
    pcall(setWallClipEnabled, false)
    local playerScripts = player:FindFirstChild("PlayerScripts")
    local cubeVis = playerScripts and playerScripts:FindFirstChild("CubeVis")
    if cubeVis then cubeVis.Enabled = true end
    setMountEigerHideMap(false)
    restoreWorldRoots()
    setHiddenMaps(false)
    removeFarmFloor()
    setCharacterTransition(false)
    gui:Destroy()
end)
local scriptStartedAt = os.clock()
local function formatDuration(seconds)
    seconds = math.max(0, math.floor(tonumber(seconds) or 0))
    local hours = math.floor(seconds / 3600)
    local minutes = math.floor((seconds % 3600) / 60)
    local secs = seconds % 60
    if hours > 0 then
        return string.format("%dh %dm %ds", hours, minutes, secs)
    end
    return string.format("%dm %ds", minutes, secs)
end
local function formatThousands(value)
    local number = math.max(0, math.floor(tonumber(value) or 0))
    local digits = tostring(number)
    local reversed = digits:reverse():gsub("(%d%d%d)", "%1.")
    local formatted = reversed:reverse():gsub("^%.", "")
    return formatted
end
local function updateRuntimeMonitor()
    local now = os.clock()
    local candyText = formatThousands(candyEarnedTotal)
    local ornamentsText = formatThousands(pendingCandyPickup.ornamentsEarnedTotal)
    local upgrades = player:FindFirstChild("Upgrades")
    local maxSizeObject = upgrades and upgrades:FindFirstChild("MaxSize")
    local multiplierObject = upgrades and upgrades:FindFirstChild("Multiplier")
    local maxSize = maxSizeObject and tonumber(maxSizeObject.Value)
    local multiplier = multiplierObject and tonumber(multiplierObject.Value)
    local dailyEarning = "--"
    if maxSize and maxSize > 0 and multiplier and multiplier > 0 then
        local sizeAdd = multiplier / 100
        local sellTime = sizeAdd > 0 and (maxSize / sizeAdd) / 2 or 0
        if sellTime > 0 then
            local secondEarn = math.floor((((maxSize + 0.5) ^ 2 - 0.25) / 2 * 100) / sellTime)
            dailyEarning = formatThousands(secondEarn * 60 * 60 * 24)
        end
    end
    runtimeBlock.Text = string.format(
        '<font size="9">Runtime: %s</font>\n<font size="9">Season Time: %s</font>\n<font size="9">Actual Time: %s</font>\n<font size="9">Farm Cycle: %s</font>\n<font size="9">Candy Count: %s</font>\n<font size="9">Ornament Count: %s</font>\n<font size="9">Daily Earning: %s</font>',
        formatDuration(now - scriptStartedAt),
        formatDuration(cycleStartedAt and (now - cycleStartedAt) or completedCycleSeconds),
        formatDuration(actualTimeSeconds),
        formatThousands(farmCycleTotal), candyText, ornamentsText, dailyEarning
    )
end
characterTransitionConnection = player.CharacterAdded:Connect(function(char)
    if not characterTransitionEnabled then return end
    task.defer(function()
        if characterTransitionEnabled and player.Character == char then
            local hum = char:WaitForChild("Humanoid", 5)
            applyCharacterTransitionToCharacter(char, hum)
        end
    end)
end)
workspaceMapConnection = Workspace.ChildAdded:Connect(function(child)
    if child.Name ~= "Map" and child.Name ~= "Chunks" then return end
    if hiddenMapsEnabled then
        if child.Name == "Map" then
            bindHiddenMapRoot(child)
        else
            bindHiddenChunks(child)
        end
    end
    if CFG.Farm and worldRootsDetached then
        if child.Name == "Chunks" then
            detachWorldRoot(child)
        end
    end
end)
local dragging, dragInput, dragStart, startPos = false, nil, nil, nil
frame.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        dragging, dragStart, startPos = true, input.Position, frame.Position
        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then dragging = false end
        end)
    end
end)
frame.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
        dragInput = input
    end
end)
local inputChangedConnection = UserInputService.InputChanged:Connect(function(input)
    if dragging and input == dragInput then
        local delta = input.Position - dragStart
        frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X,
            startPos.Y.Scale, startPos.Y.Offset + delta.Y)
    end
end)
local connection = RunService.Heartbeat:Connect(function()
    if not running then return end
    pcall(updateRuntimeMonitor)
    pcall(safetyGuardStep)
    pcall(claimRewardsStep)
    pcall(lootCoinsCandyStep)
    if CFG.Farm then
        pcall(monitorGrabEatAvailability)
        pcall(farmStep)
    elseif modeGlitchEnabled then
        pcall(modeGlitchStep)
    elseif CFG.AutoEat then
        pcall(autoEatStep)
    end
end)
gui.AncestryChanged:Connect(function(_, parent)
    if parent == nil then
        running, CFG.Farm, CFG.AutoEat, modeGlitchEnabled = false, false, false, false
        afkProtectionEnabled = false
        if afkProtectionConnection then afkProtectionConnection:Disconnect(); afkProtectionConnection = nil end
        autoClaimEnabled = false
        lootCoinsCandyEnabled = false
        emotesEnabled = false
        pcall(disconnectActionPack)
        pcall(setWallClipEnabled, false)
        pcall(cleanupStandaloneESP)
        if wallClipCharacterConnection then
            wallClipCharacterConnection:Disconnect()
            wallClipCharacterConnection = nil
        end
        restoreWallClipParts()
        stopModeGlitchEngine()
        if modeGlitchCharacterConnection then
            modeGlitchCharacterConnection:Disconnect()
            modeGlitchCharacterConnection = nil
        end
        local playerScripts = player:FindFirstChild("PlayerScripts")
        local cubeVis = playerScripts and playerScripts:FindFirstChild("CubeVis")
        if cubeVis then cubeVis.Enabled = true end
        if lootAddedConnection then lootAddedConnection:Disconnect(); lootAddedConnection = nil end
        if lootRemovingConnection then lootRemovingConnection:Disconnect(); lootRemovingConnection = nil end
        setCharacterTransition(false)
        restoreWorldRoots()
        setHiddenMaps(false)
        removeFarmFloor()
        if workspaceMapConnection then workspaceMapConnection:Disconnect() end
        if characterTransitionConnection then characterTransitionConnection:Disconnect() end
        if inputChangedConnection then inputChangedConnection:Disconnect() end
        connection:Disconnect()
    end
end)
print("[dEnzCreator STAGE 8 RAYCAST FLOOR] LocalChunkManager/Animate transition handling; Raycast detects map surface before Map/Chunks detach; roots restored when AutoFarm turns OFF; Grab/Eat animation 5x; Grab/post-Grab delays 0.02s/12.")
print("[dEnzCreator V5] Auto Eat, Auto Farm, Rewards, Glitch Mode, Character > Emotes + WallClip + MountEiger Hide Maps + ESP Player List loaded.")
print("[dEnzCreator] V2 UI and MountEiger feature modules initialized.")
