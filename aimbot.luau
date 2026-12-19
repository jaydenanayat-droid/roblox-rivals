--// Roblox Aimbot + ESP + Backstab — Rivals
--// Load via: loadstring(game:HttpGet("YOUR_RAW_URL"))()
--// GUI: Rayfield Gen2
--// Coordinate system: Roblox Y-up, left-handed, CFrame row-major
--// Aimbot: mousemoverel (executor function) — works with game camera, not against it
--// Backstab: teleport behind nearest enemy in small steps, then knife
assert(mousemoverel, "Your executor doesn't support mousemoverel — aimbot won't work")

---------------------------------------------------------------------------
-- CLEANUP PREVIOUS INSTANCE
---------------------------------------------------------------------------
if getgenv and getgenv().aimbot_cleanup then
    pcall(getgenv().aimbot_cleanup)
end

---------------------------------------------------------------------------
-- SERVICES
---------------------------------------------------------------------------
local Players          = game:GetService("Players")
local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace        = game:GetService("Workspace")
local VirtualInputManager = game:GetService("VirtualInputManager")

local LocalPlayer = Players.LocalPlayer

---------------------------------------------------------------------------
-- CONFIG
---------------------------------------------------------------------------
local Config = {
    -- Aimbot
    AimbotEnabled = true,
    ActivationKey = Enum.UserInputType.MouseButton2,
    TargetBone    = "Head",
    MaxFovDeg     = 90,
    MaxDistStuds  = 1000,
    Smoothing     = 1.0,
    Prediction    = true,
    PredictScale  = 1.2,
    TeamCheck     = true,
    VisCheck      = false,
    AliveCheck    = true,

    -- ESP
    EspEnabled    = true,
    EspBoxes      = true,
    EspNames      = true,
    EspHealth     = true,
    EspTracers    = true,
    EspTeamCheck  = true,
    EspMaxDist    = 2000,

    -- Backstab
    BackstabEnabled = false,
    BackstabKey     = Enum.KeyCode.X,
    BackstabDist    = 5,
    BackstabStepSize = 10,
    BackstabDelay   = 0.03,
    BackstabCooldown = 1.5,

    -- Visuals
    ShowFovCircle  = true,
    FovCircleColor = Color3.fromRGB(255, 50, 100),
    EspBoxColor    = Color3.fromRGB(255, 50, 100),
    EspNameColor   = Color3.fromRGB(255, 255, 255),
    EspTracerColor = Color3.fromRGB(255, 50, 100),
}

---------------------------------------------------------------------------
-- STATE
---------------------------------------------------------------------------
local holding       = false
local currentTgt    = nil
local connections   = {}
local espObjects    = {}
local velTrack      = {}

local backstabHolding  = false
local backstabBusy     = false
local lastBackstabTime = 0

---------------------------------------------------------------------------
-- RAYFIELD GUI
---------------------------------------------------------------------------
print("[Rivals] Loading Rayfield...")
local rfOk, Rayfield = pcall(function()
    return loadstring(game:HttpGet("https://sirius.menu/gen2"))()
end)
if not rfOk or not Rayfield then
    warn("[Rivals] Rayfield failed to load: " .. tostring(Rayfield))
    return
end
print("[Rivals] Rayfield loaded!")

local Window = Rayfield:CreateWindow({
    Name = "Rivals",
    Icon = "crosshair",
    LoadingTitle = "Rivals Script",
    LoadingSubtitle = "by wrench~",
    Theme = "Default",
    DisableRayfieldPrompts = false,
    DisableBuildWarnings = false,
    ConfigurationSaving = {
        Enabled = false,
    },
})
print("[Rivals] Window created!")

---------------------------------------------------------------------------
-- FOV CIRCLE
---------------------------------------------------------------------------
local fovCircle = nil
do
    local ok, circle = pcall(function()
        local c = Drawing.new("Circle")
        c.Thickness    = 1.5
        c.Filled       = false
        c.Transparency = 0.7
        c.Color        = Config.FovCircleColor
        c.Visible      = Config.ShowFovCircle and Config.AimbotEnabled
        return c
    end)
    if ok then fovCircle = circle end
end

---------------------------------------------------------------------------
-- DRAWING HELPERS
---------------------------------------------------------------------------
local function newDrawing(class, props)
    local ok, obj = pcall(function()
        local d = Drawing.new(class)
        for k, v in pairs(props) do
            d[k] = v
        end
        return d
    end)
    return ok and obj or nil
end

local function removeDrawing(obj)
    if obj then pcall(function() obj:Remove() end) end
end

---------------------------------------------------------------------------
-- ESP OBJECT MANAGEMENT
---------------------------------------------------------------------------
local function createEspForPlayer(player)
    if espObjects[player] then return end
    espObjects[player] = {
        box       = newDrawing("Square", {Thickness = 1.5, Filled = false, Color = Config.EspBoxColor, Visible = false}),
        nameTag   = newDrawing("Text", {Size = 13, Center = true, Outline = true, OutlineColor = Color3.new(0,0,0), Color = Config.EspNameColor, Visible = false, Font = 2}),
        healthBg  = newDrawing("Line", {Thickness = 3, Color = Color3.fromRGB(40, 40, 40), Visible = false}),
        healthBar = newDrawing("Line", {Thickness = 2, Color = Color3.fromRGB(0, 255, 0), Visible = false}),
        tracer    = newDrawing("Line", {Thickness = 1.5, Color = Config.EspTracerColor, Visible = false}),
    }
end

local function removeEspForPlayer(player)
    local esp = espObjects[player]
    if not esp then return end
    for _, obj in pairs(esp) do
        removeDrawing(obj)
    end
    espObjects[player] = nil
end

local function clearAllEsp()
    for player, _ in pairs(espObjects) do
        removeEspForPlayer(player)
    end
    espObjects = {}
end

---------------------------------------------------------------------------
-- HELPERS
---------------------------------------------------------------------------
local function worldToScreen(worldPos)
    local cam = Workspace.CurrentCamera
    if not cam then return nil, false end
    local sp, onScreen = cam:WorldToViewportPoint(worldPos)
    return Vector3.new(sp.X, sp.Y, sp.Z), onScreen
end

local function screenCenter()
    local cam = Workspace.CurrentCamera
    if not cam then return Vector2.new(0, 0) end
    return Vector2.new(cam.ViewportSize.X / 2, cam.ViewportSize.Y / 2)
end

local function distFromCenter(screenPt)
    local c = screenCenter()
    return (Vector2.new(screenPt.X, screenPt.Y) - c).Magnitude
end

local function fovRadiusPx()
    local cam = Workspace.CurrentCamera
    if not cam then return 100 end
    local halfFovRad = math.rad(Config.MaxFovDeg / 2)
    return math.tan(halfFovRad) * (cam.ViewportSize.Y / 2)
end

local function isVisible(targetPos)
    local cam = Workspace.CurrentCamera
    if not cam then return false end
    local origin = cam.CFrame.Position
    local dir = targetPos - origin
    local dist = dir.Magnitude
    if dist < 0.1 then return true end

    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local filterList = {}
    if LocalPlayer.Character then
        table.insert(filterList, LocalPlayer.Character)
    end
    params.FilterDescendantsInstances = filterList

    return Workspace:Raycast(origin, dir.Unit * (dist - 0.5), params) == nil
end

local function isSameTeam(player)
    local myTeam = LocalPlayer:GetAttribute("TeamID")
    local theirTeam = player:GetAttribute("TeamID")
    if myTeam and theirTeam and myTeam ~= "" and theirTeam ~= "" then
        return myTeam == theirTeam
    end
    return false
end

local function isValidAimbotTarget(player)
    if player == LocalPlayer then return false, nil end

    local char = player.Character
    if not char then return false, nil end

    local humanoid = char:FindFirstChildOfClass("Humanoid")
    if Config.AliveCheck then
        if not humanoid or humanoid.Health <= 0 then return false, nil end
    end

    local bone = char:FindFirstChild(Config.TargetBone)
        or char:FindFirstChild("HumanoidRootPart")
    if not bone or not bone:IsA("BasePart") then return false, nil end

    local cam = Workspace.CurrentCamera
    if not cam then return false, nil end
    if (bone.Position - cam.CFrame.Position).Magnitude > Config.MaxDistStuds then
        return false, nil
    end

    if Config.TeamCheck and isSameTeam(player) then
        return false, nil
    end

    local scrPos, onScreen = worldToScreen(bone.Position)
    if not scrPos or not onScreen then return false, nil end
    if distFromCenter(scrPos) > fovRadiusPx() then return false, nil end

    if Config.VisCheck and not isVisible(bone.Position) then
        return false, nil
    end

    return true, bone
end

local function getBestTarget()
    local bestPlayer, bestBone, bestDist = nil, nil, math.huge
    for _, player in Players:GetPlayers() do
        local valid, bone = isValidAimbotTarget(player)
        if valid and bone then
            local sp = worldToScreen(bone.Position)
            if sp then
                local d = distFromCenter(sp)
                if d < bestDist then
                    bestDist, bestPlayer, bestBone = d, player, bone
                end
            end
        end
    end
    return bestPlayer, bestBone
end

---------------------------------------------------------------------------
-- BACKSTAB: find nearest enemy (ignores FOV, uses world distance)
---------------------------------------------------------------------------
local function getNearestEnemy()
    local myChar = LocalPlayer.Character
    if not myChar then return nil end
    local myRoot = myChar:FindFirstChild("HumanoidRootPart")
    if not myRoot then return nil end

    local bestPlayer, bestDist = nil, math.huge

    for _, player in Players:GetPlayers() do
        if player == LocalPlayer then continue end
        if Config.TeamCheck and isSameTeam(player) then continue end

        local char = player.Character
        if not char then continue end

        local humanoid = char:FindFirstChildOfClass("Humanoid")
        if not humanoid or humanoid.Health <= 0 then continue end

        local root = char:FindFirstChild("HumanoidRootPart")
        if not root then continue end

        local dist = (root.Position - myRoot.Position).Magnitude
        if dist < bestDist then
            bestDist = dist
            bestPlayer = player
        end
    end

    return bestPlayer
end

---------------------------------------------------------------------------
-- BACKSTAB: walk-to in small steps (avoids position kick)
---------------------------------------------------------------------------
local function walkTo(targetPos)
    local myChar = LocalPlayer.Character
    if not myChar then return false end
    local myRoot = myChar:FindFirstChild("HumanoidRootPart")
    if not myRoot then return false end

    local startPos = myRoot.Position
    local dir = targetPos - startPos
    local totalDist = dir.Magnitude

    if totalDist < 1 then return true end

    local unitDir = dir.Unit
    local steps = math.ceil(totalDist / Config.BackstabStepSize)

    for i = 1, steps do
        myChar = LocalPlayer.Character
        if not myChar then return false end
        myRoot = myChar:FindFirstChild("HumanoidRootPart")
        if not myRoot then return false end

        local stepTarget
        if i == steps then
            stepTarget = targetPos
        else
            stepTarget = startPos + unitDir * (Config.BackstabStepSize * i)
        end

        myRoot.CFrame = CFrame.new(
            stepTarget.X,
            myRoot.Position.Y,
            stepTarget.Z
        ) * CFrame.Angles(0, math.atan2(-unitDir.X, -unitDir.Z), 0)

        if Config.BackstabDelay > 0 then
            task.wait(Config.BackstabDelay)
        end
    end

    return true
end

---------------------------------------------------------------------------
-- BACKSTAB: knife attack
---------------------------------------------------------------------------
--[[
    !! UNKNOWN REMOTE !!
    The actual knife/melee remote for Rivals is build-dependent.
    Simulates a left-click as fallback. If Rivals uses a RemoteEvent
    for melee damage, replace the body with:
        local remote = game:FindFirstChild("REMOTE_NAME_HERE", true)
        if remote then remote:FireServer(ARGS_HERE) end

    To find it: equip knife, run remote dumper or Cobalt, swing it,
    paste the dump and I'll wire it up.
]]
local function doKnifeAttack()
    pcall(function()
        VirtualInputManager:SendMouseButtonEvent(0, 0, 0, true, game, 1)
        task.wait(0.05)
        VirtualInputManager:SendMouseButtonEvent(0, 0, 0, false, game, 1)
    end)
end

---------------------------------------------------------------------------
-- BACKSTAB: main coroutine
---------------------------------------------------------------------------
local function performBackstab()
    if backstabBusy then
        print("[Backstab] busy, skipping")
        return
    end
    if tick() - lastBackstabTime < Config.BackstabCooldown then
        print("[Backstab] on cooldown")
        return
    end

    backstabBusy = true
    lastBackstabTime = tick()

    task.spawn(function()
        local ok, err = pcall(function()
            local target = getNearestEnemy()
            if not target then
                print("[Backstab] no enemy found!")
                backstabBusy = false
                return
            end

            print("[Backstab] target: " .. target.Name)

            local targetChar = target.Character
            if not targetChar then
                print("[Backstab] target has no character")
                backstabBusy = false
                return
            end

            local targetRoot = targetChar:FindFirstChild("HumanoidRootPart")
            if not targetRoot then
                print("[Backstab] target has no HumanoidRootPart")
                backstabBusy = false
                return
            end

            local behindPos = targetRoot.Position - targetRoot.CFrame.LookVector * Config.BackstabDist
            print("[Backstab] teleporting to behind " .. target.Name .. " at " .. tostring(behindPos))

            local reached = walkTo(behindPos)
            print("[Backstab] walkTo result: " .. tostring(reached))

            if reached then
                local myChar = LocalPlayer.Character
                local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")
                if myRoot and targetRoot then
                    local lookDir = (targetRoot.Position - myRoot.Position)
                    if lookDir.Magnitude > 0.1 then
                        myRoot.CFrame = CFrame.new(myRoot.Position, Vector3.new(
                            targetRoot.Position.X,
                            myRoot.Position.Y,
                            targetRoot.Position.Z
                        ))
                    end
                end

                task.wait(0.05)
                doKnifeAttack()
                print("[Backstab] knife attack fired!")
            end
        end)

        if not ok then
            warn("[Backstab] error: " .. tostring(err))
        end

        backstabBusy = false
    end)
end

---------------------------------------------------------------------------
-- VELOCITY PREDICTION
---------------------------------------------------------------------------
local EMA_ALPHA = 0.4

local function updateVelocity(player, bonePos)
    local now = tick()
    local data = velTrack[player]

    if not data then
        velTrack[player] = {pos = bonePos, time = now, vel = Vector3.zero}
        return Vector3.zero
    end

    local dt = now - data.time
    if dt < 0.001 then return data.vel end

    local rawVel = (bonePos - data.pos) / dt

    if rawVel.Magnitude > 200 then
        data.pos = bonePos
        data.time = now
        data.vel = Vector3.zero
        return Vector3.zero
    end

    data.vel = data.vel:Lerp(rawVel, EMA_ALPHA)
    data.pos = bonePos
    data.time = now

    return data.vel
end

local function predictPosition(player, bonePos)
    if not Config.Prediction then return bonePos end

    local vel = updateVelocity(player, bonePos)
    if vel.Magnitude < 0.5 then return bonePos end

    local dt = (1 / 60) * Config.PredictScale
    return bonePos + vel * dt
end

---------------------------------------------------------------------------
-- ESP UPDATE
---------------------------------------------------------------------------
local function updateEsp()
    local cam = Workspace.CurrentCamera
    if not cam then return end
    local vpSize = cam.ViewportSize

    for _, player in Players:GetPlayers() do
        if player == LocalPlayer then continue end

        createEspForPlayer(player)
        local esp = espObjects[player]
        if not esp then continue end

        local char = player.Character
        local humanoid = char and char:FindFirstChildOfClass("Humanoid")
        local rootPart = char and char:FindFirstChild("HumanoidRootPart")
        local head = char and char:FindFirstChild("Head")

        local shouldShow = Config.EspEnabled
            and char ~= nil
            and rootPart ~= nil
            and humanoid ~= nil
            and humanoid.Health > 0

        if shouldShow and Config.EspTeamCheck and isSameTeam(player) then
            shouldShow = false
        end

        if shouldShow then
            local dist = (rootPart.Position - cam.CFrame.Position).Magnitude
            if dist > Config.EspMaxDist then shouldShow = false end
        end

        if not shouldShow then
            for _, obj in pairs(esp) do
                if obj then obj.Visible = false end
            end
            continue
        end

        local rootPos = rootPart.Position
        local headPos = head and head.Position or (rootPos + Vector3.new(0, 2, 0))

        local topWorld = headPos + Vector3.new(0, 1, 0)
        local botWorld = rootPos - Vector3.new(0, 3, 0)

        local topScreen, topOn = worldToScreen(topWorld)
        local botScreen, botOn = worldToScreen(botWorld)

        if not topScreen or not botScreen or (not topOn and not botOn) then
            for _, obj in pairs(esp) do
                if obj then obj.Visible = false end
            end
            continue
        end

        local boxHeight = math.abs(botScreen.Y - topScreen.Y)
        local boxWidth = boxHeight * 0.55
        local boxX = topScreen.X - boxWidth / 2
        local boxY = topScreen.Y
        local dist = (rootPos - cam.CFrame.Position).Magnitude

        if esp.box then
            esp.box.Visible = Config.EspBoxes
            esp.box.Size = Vector2.new(boxWidth, boxHeight)
            esp.box.Position = Vector2.new(boxX, boxY)
            esp.box.Color = Config.EspBoxColor
        end

        if esp.nameTag then
            esp.nameTag.Visible = Config.EspNames
            esp.nameTag.Text = player.DisplayName .. " [" .. math.floor(dist) .. "m]"
            esp.nameTag.Position = Vector2.new(topScreen.X, boxY - 16)
            esp.nameTag.Color = Config.EspNameColor
        end

        if esp.healthBg and esp.healthBar and humanoid then
            local healthPct = math.clamp(humanoid.Health / humanoid.MaxHealth, 0, 1)
            local barX = boxX - 5
            local barTop = boxY
            local barBot = boxY + boxHeight
            local barFillBot = barBot - (boxHeight * healthPct)

            esp.healthBg.Visible = Config.EspHealth
            esp.healthBg.From = Vector2.new(barX, barTop)
            esp.healthBg.To = Vector2.new(barX, barBot)

            esp.healthBar.Visible = Config.EspHealth
            esp.healthBar.From = Vector2.new(barX, barFillBot)
            esp.healthBar.To = Vector2.new(barX, barBot)
            local r = 1 - healthPct
            local g = healthPct
            esp.healthBar.Color = Color3.new(math.min(r * 2, 1), math.min(g * 2, 1), 0)
        end

        if esp.tracer then
            esp.tracer.Visible = Config.EspTracers
            esp.tracer.From = Vector2.new(vpSize.X / 2, vpSize.Y)
            esp.tracer.To = Vector2.new(topScreen.X, boxY + boxHeight)
            esp.tracer.Color = Config.EspTracerColor
        end
    end
end

---------------------------------------------------------------------------
-- PLAYER REMOVAL
---------------------------------------------------------------------------
table.insert(connections, Players.PlayerRemoving:Connect(function(player)
    removeEspForPlayer(player)
    velTrack[player] = nil
    if currentTgt == player then currentTgt = nil end
end))

---------------------------------------------------------------------------
-- RAYFIELD TABS
---------------------------------------------------------------------------

-- ============ AIMBOT TAB ============
local AimbotTab = Window:CreateTab("Aimbot", "crosshair")

AimbotTab:CreateToggle({
    Name = "Aimbot Enabled",
    CurrentValue = Config.AimbotEnabled,
    Flag = "AimbotEnabled",
    Callback = function(v)
        Config.AimbotEnabled = v
        if fovCircle then fovCircle.Visible = Config.ShowFovCircle and v end
    end,
})

AimbotTab:CreateDropdown({
    Name = "Target Bone",
    Options = {"Head", "UpperTorso", "HumanoidRootPart"},
    CurrentOption = {Config.TargetBone},
    Flag = "TargetBone",
    Callback = function(v)
        Config.TargetBone = v[1] or v
    end,
})

AimbotTab:CreateSlider({
    Name = "FOV",
    Range = {10, 180},
    Increment = 5,
    CurrentValue = Config.MaxFovDeg,
    Flag = "FOV",
    Callback = function(v) Config.MaxFovDeg = v end,
})

AimbotTab:CreateSlider({
    Name = "Smoothing",
    Range = {5, 100},
    Increment = 5,
    Suffix = "%",
    CurrentValue = Config.Smoothing * 100,
    Flag = "Smoothing",
    Callback = function(v) Config.Smoothing = v / 100 end,
})

AimbotTab:CreateToggle({
    Name = "Prediction",
    CurrentValue = Config.Prediction,
    Flag = "Prediction",
    Callback = function(v) Config.Prediction = v end,
})

AimbotTab:CreateSlider({
    Name = "Predict Scale",
    Range = {5, 30},
    Increment = 1,
    Suffix = "/10",
    CurrentValue = Config.PredictScale * 10,
    Flag = "PredictScale",
    Callback = function(v) Config.PredictScale = v / 10 end,
})

AimbotTab:CreateToggle({
    Name = "Team Check",
    CurrentValue = Config.TeamCheck,
    Flag = "AimTeamCheck",
    Callback = function(v) Config.TeamCheck = v end,
})

AimbotTab:CreateToggle({
    Name = "Wall Check",
    CurrentValue = Config.VisCheck,
    Flag = "VisCheck",
    Callback = function(v) Config.VisCheck = v end,
})

AimbotTab:CreateToggle({
    Name = "FOV Circle",
    CurrentValue = Config.ShowFovCircle,
    Flag = "FovCircle",
    Callback = function(v)
        Config.ShowFovCircle = v
        if fovCircle then fovCircle.Visible = v and Config.AimbotEnabled end
    end,
})

-- ============ ESP TAB ============
local EspTab = Window:CreateTab("ESP", "eye")

EspTab:CreateToggle({
    Name = "ESP Enabled",
    CurrentValue = Config.EspEnabled,
    Flag = "EspEnabled",
    Callback = function(v)
        Config.EspEnabled = v
        if not v then
            for _, esp in pairs(espObjects) do
                for _, obj in pairs(esp) do
                    if obj then obj.Visible = false end
                end
            end
        end
    end,
})

EspTab:CreateToggle({
    Name = "Boxes",
    CurrentValue = Config.EspBoxes,
    Flag = "EspBoxes",
    Callback = function(v) Config.EspBoxes = v end,
})

EspTab:CreateToggle({
    Name = "Names",
    CurrentValue = Config.EspNames,
    Flag = "EspNames",
    Callback = function(v) Config.EspNames = v end,
})

EspTab:CreateToggle({
    Name = "Health Bars",
    CurrentValue = Config.EspHealth,
    Flag = "EspHealth",
    Callback = function(v) Config.EspHealth = v end,
})

EspTab:CreateToggle({
    Name = "Tracers",
    CurrentValue = Config.EspTracers,
    Flag = "EspTracers",
    Callback = function(v) Config.EspTracers = v end,
})

EspTab:CreateToggle({
    Name = "Team Check",
    CurrentValue = Config.EspTeamCheck,
    Flag = "EspTeamCheck",
    Callback = function(v) Config.EspTeamCheck = v end,
})

EspTab:CreateSlider({
    Name = "Max Distance",
    Range = {100, 5000},
    Increment = 100,
    Suffix = " studs",
    CurrentValue = Config.EspMaxDist,
    Flag = "EspMaxDist",
    Callback = function(v) Config.EspMaxDist = v end,
})

-- ============ BACKSTAB TAB ============
local BackstabTab = Window:CreateTab("Backstab", "swords")

BackstabTab:CreateToggle({
    Name = "Backstab Enabled",
    CurrentValue = Config.BackstabEnabled,
    Flag = "BackstabEnabled",
    Callback = function(v) Config.BackstabEnabled = v end,
})

BackstabTab:CreateLabel("Hold X to teleport behind nearest enemy and knife")

BackstabTab:CreateSlider({
    Name = "TP Distance Behind",
    Range = {3, 10},
    Increment = 1,
    Suffix = " studs",
    CurrentValue = Config.BackstabDist,
    Flag = "BackstabDist",
    Callback = function(v) Config.BackstabDist = v end,
})

BackstabTab:CreateSlider({
    Name = "Step Size",
    Range = {5, 20},
    Increment = 1,
    Suffix = " studs",
    CurrentValue = Config.BackstabStepSize,
    Flag = "BackstabStepSize",
    Callback = function(v) Config.BackstabStepSize = v end,
})

BackstabTab:CreateSlider({
    Name = "Cooldown",
    Range = {5, 50},
    Increment = 5,
    Suffix = "/10s",
    CurrentValue = Config.BackstabCooldown * 10,
    Flag = "BackstabCooldown",
    Callback = function(v) Config.BackstabCooldown = v / 10 end,
})

BackstabTab:CreateButton({
    Name = "Backstab Now",
    Callback = function()
        if Config.BackstabEnabled then
            performBackstab()
        else
            Rayfield:Notify({
                Title = "Backstab",
                Content = "Enable backstab first!",
                Duration = 3,
            })
        end
    end,
})

---------------------------------------------------------------------------
-- INPUT (aimbot hold + backstab key)
---------------------------------------------------------------------------
table.insert(connections, UserInputService.InputBegan:Connect(function(input, gp)
    -- backstab fires even when GUI is focused (gp = true)
    if input.KeyCode == Config.BackstabKey and Config.BackstabEnabled then
        backstabHolding = true
        print("[Backstab] X pressed, attempting backstab...")
        performBackstab()
    end

    if gp then return end
    if input.UserInputType == Config.ActivationKey then
        holding = true
    end
end))

table.insert(connections, UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Config.ActivationKey then
        holding = false
        currentTgt = nil
    end
    if input.KeyCode == Config.BackstabKey then
        backstabHolding = false
    end
end))

table.insert(connections, UserInputService.WindowFocusReleased:Connect(function()
    holding = false
    currentTgt = nil
    backstabHolding = false
end))

---------------------------------------------------------------------------
-- MAIN LOOP
---------------------------------------------------------------------------
local BINDNAME = "AimbotRenderStep_" .. tostring(math.random(100000, 999999))

RunService:BindToRenderStep(BINDNAME, Enum.RenderPriority.Camera.Value + 1, function()
    if fovCircle then
        local c = screenCenter()
        fovCircle.Position = c
        fovCircle.Radius   = fovRadiusPx()
        fovCircle.Visible  = Config.ShowFovCircle and Config.AimbotEnabled
    end

    updateEsp()

    if not Config.AimbotEnabled or not holding then return end

    local cam = Workspace.CurrentCamera
    if not cam then return end

    local targetBone = nil

    if currentTgt then
        local valid, bone = isValidAimbotTarget(currentTgt)
        if valid and bone then
            targetBone = bone
        else
            currentTgt = nil
        end
    end

    if not currentTgt then
        local player, bone = getBestTarget()
        if player and bone then
            currentTgt = player
            targetBone = bone
        end
    end

    if not targetBone then return end

    local aimPos = predictPosition(currentTgt, targetBone.Position)

    local screenPos, onScreen = cam:WorldToViewportPoint(aimPos)
    if not onScreen then return end

    local center = screenCenter()
    local dx = screenPos.X - center.X
    local dy = screenPos.Y - center.Y

    local alpha = math.clamp(Config.Smoothing, 0.01, 1.0)
    dx = dx * alpha
    dy = dy * alpha

    if math.abs(dx) > 1 or math.abs(dy) > 1 then
        mousemoverel(math.floor(dx), math.floor(dy))
    end
end)

---------------------------------------------------------------------------
-- CLEANUP
---------------------------------------------------------------------------
local function cleanup()
    pcall(function() RunService:UnbindFromRenderStep(BINDNAME) end)

    for _, conn in connections do
        pcall(function() conn:Disconnect() end)
    end
    connections = {}

    clearAllEsp()
    velTrack = {}

    if fovCircle then
        pcall(function() fovCircle:Remove() end)
        fovCircle = nil
    end

    pcall(function() Rayfield:Destroy() end)

    Config.AimbotEnabled = false
    Config.BackstabEnabled = false
    holding = false
    backstabHolding = false
    currentTgt = nil
end

if getgenv then
    getgenv().aimbot_cleanup = cleanup
end
