--// Roblox Aimbot + ESP — Rivals
--// Load via: loadstring(game:HttpGet("YOUR_RAW_URL"))()
--// GUI: ScreenGui parented to CoreGui, draggable, F1 toggle
--// Coordinate system: Roblox Y-up, left-handed, CFrame row-major
--// Aimbot: mousemoverel (executor function) — works with game camera, not against it
assert(mousemoverel, "Your executor doesn't support mousemoverel — aimbot won't work")

---------------------------------------------------------------------------
-- CLEANUP PREVIOUS INSTANCE
---------------------------------------------------------------------------
if getgenv and getgenv().aimbot_cleanup then
    pcall(getgenv().aimbot_cleanup)
end

---------------------------------------------------------------------------
-- CONFIG
---------------------------------------------------------------------------
local Config = {
    -- Aimbot
    AimbotEnabled = true,
    ActivationKey = Enum.UserInputType.MouseButton2,
    ToggleKey     = Enum.KeyCode.F1,
    TargetBone    = "Head",
    MaxFovDeg     = 90,
    MaxDistStuds  = 1000,
    Smoothing     = 1.0,       -- UNCALIBRATED — 1.0 = snap, lower = smoother
    Prediction    = true,      -- lead moving/falling targets
    PredictScale  = 1.2,       -- UNCALIBRATED — multiplier on velocity-dt, >1 overleads slightly to compensate input lag
    TeamCheck     = true,
    VisCheck      = false,     -- OFF by default: lock through walls
    AliveCheck    = true,

    -- ESP
    EspEnabled    = true,
    EspBoxes      = true,
    EspNames      = true,
    EspHealth     = true,
    EspTracers    = true,
    EspTeamCheck  = true,
    EspMaxDist    = 2000,

    -- Visuals
    ShowFovCircle  = true,
    FovCircleColor = Color3.fromRGB(255, 50, 100),
    EspBoxColor    = Color3.fromRGB(255, 50, 100),
    EspNameColor   = Color3.fromRGB(255, 255, 255),
    EspTracerColor = Color3.fromRGB(255, 50, 100),
}

---------------------------------------------------------------------------
-- SERVICES
---------------------------------------------------------------------------
local Players          = game:GetService("Players")
local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService     = game:GetService("TweenService")
local Workspace        = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer

---------------------------------------------------------------------------
-- STATE
---------------------------------------------------------------------------
local holding       = false
local currentTgt    = nil
local guiOpen       = true
local connections   = {}
local espObjects    = {}
local velTrack      = {}  -- [player] = {pos, time, vel}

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
    -- Rivals uses TeamColor, not the Teams service
    if LocalPlayer.TeamColor == player.TeamColor
        and LocalPlayer.TeamColor ~= BrickColor.new("White") then
        -- both have the same non-default TeamColor = teammates
        return true
    end
    -- fallback: Teams service if it exists
    if LocalPlayer.Team and player.Team then
        return LocalPlayer.Team == player.Team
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

    -- VisCheck OFF = lock through walls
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
-- VELOCITY PREDICTION
---------------------------------------------------------------------------
local EMA_ALPHA = 0.4  -- exponential moving average weight for smoothing velocity

local function updateVelocity(player, bonePos)
    local now = tick()
    local data = velTrack[player]

    if not data then
        velTrack[player] = {pos = bonePos, time = now, vel = Vector3.zero}
        return Vector3.zero
    end

    local dt = now - data.time
    if dt < 0.001 then return data.vel end  -- same frame, reuse last

    local rawVel = (bonePos - data.pos) / dt

    -- reject teleport spikes (> 200 studs/s ≈ impossible normal movement)
    if rawVel.Magnitude > 200 then
        data.pos = bonePos
        data.time = now
        data.vel = Vector3.zero
        return Vector3.zero
    end

    -- EMA smooth so jitter doesn't whip the crosshair around
    data.vel = data.vel:Lerp(rawVel, EMA_ALPHA)
    data.pos = bonePos
    data.time = now

    return data.vel
end

local function predictPosition(player, bonePos)
    if not Config.Prediction then return bonePos end

    local vel = updateVelocity(player, bonePos)
    if vel.Magnitude < 0.5 then return bonePos end  -- basically still, skip

    -- dt ≈ one frame; PredictScale lets user tune for their latency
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

        -- Box
        if esp.box then
            esp.box.Visible = Config.EspBoxes
            esp.box.Size = Vector2.new(boxWidth, boxHeight)
            esp.box.Position = Vector2.new(boxX, boxY)
            esp.box.Color = Config.EspBoxColor
        end

        -- Name + distance
        if esp.nameTag then
            esp.nameTag.Visible = Config.EspNames
            esp.nameTag.Text = player.DisplayName .. " [" .. math.floor(dist) .. "m]"
            esp.nameTag.Position = Vector2.new(topScreen.X, boxY - 16)
            esp.nameTag.Color = Config.EspNameColor
        end

        -- Health bar (left side)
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

        -- Tracer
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
-- GUI
---------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "AimbotGUI_" .. tostring(math.random(100000, 999999))
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

local ok = pcall(function() gui.Parent = game:GetService("CoreGui") end)
if not ok then gui.Parent = LocalPlayer:WaitForChild("PlayerGui") end

local Colors = {
    bg        = Color3.fromRGB(25, 25, 35),
    header    = Color3.fromRGB(255, 50, 100),
    surface   = Color3.fromRGB(35, 35, 50),
    text      = Color3.fromRGB(230, 230, 240),
    textDim   = Color3.fromRGB(150, 150, 170),
    accent    = Color3.fromRGB(255, 80, 120),
    toggleOn  = Color3.fromRGB(255, 50, 100),
    toggleOff = Color3.fromRGB(60, 60, 80),
    slider    = Color3.fromRGB(255, 50, 100),
    sliderBg  = Color3.fromRGB(50, 50, 70),
}

local mainFrame = Instance.new("Frame")
mainFrame.Name = "MainFrame"
mainFrame.Size = UDim2.new(0, 260, 0, 0)
mainFrame.Position = UDim2.new(0, 20, 0, 20)
mainFrame.BackgroundColor3 = Colors.bg
mainFrame.BorderSizePixel = 0
mainFrame.Parent = gui

Instance.new("UICorner", mainFrame).CornerRadius = UDim.new(0, 8)
local uiStroke = Instance.new("UIStroke", mainFrame)
uiStroke.Color = Color3.fromRGB(60, 60, 80)
uiStroke.Thickness = 1

local uiLayout = Instance.new("UIListLayout", mainFrame)
uiLayout.SortOrder = Enum.SortOrder.LayoutOrder
uiLayout.Padding = UDim.new(0, 0)

uiLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
    mainFrame.Size = UDim2.new(0, 260, 0, uiLayout.AbsoluteContentSize.Y)
end)

-- Header
local header = Instance.new("Frame")
header.Size = UDim2.new(1, 0, 0, 36)
header.BackgroundColor3 = Colors.header
header.BorderSizePixel = 0
header.LayoutOrder = 0
header.Parent = mainFrame
Instance.new("UICorner", header).CornerRadius = UDim.new(0, 8)

local hMask = Instance.new("Frame", header)
hMask.Size = UDim2.new(1, 0, 0, 10)
hMask.Position = UDim2.new(0, 0, 1, -10)
hMask.BackgroundColor3 = Colors.header
hMask.BorderSizePixel = 0

local titleLbl = Instance.new("TextLabel", header)
titleLbl.Size = UDim2.new(1, -40, 1, 0)
titleLbl.Position = UDim2.new(0, 12, 0, 0)
titleLbl.BackgroundTransparency = 1
titleLbl.Text = "Rivals"
titleLbl.TextColor3 = Color3.new(1, 1, 1)
titleLbl.TextSize = 15
titleLbl.Font = Enum.Font.GothamBold
titleLbl.TextXAlignment = Enum.TextXAlignment.Left

local closeBtn = Instance.new("TextButton", header)
closeBtn.Size = UDim2.new(0, 30, 0, 30)
closeBtn.Position = UDim2.new(1, -33, 0, 3)
closeBtn.BackgroundTransparency = 1
closeBtn.Text = "—"
closeBtn.TextColor3 = Color3.new(1, 1, 1)
closeBtn.TextSize = 16
closeBtn.Font = Enum.Font.GothamBold
closeBtn.MouseButton1Click:Connect(function()
    guiOpen = false
    mainFrame.Visible = false
end)

-- Dragging
local dragging, dragStart, startPos = false, nil, nil
header.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
    or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        dragStart = input.Position
        startPos = mainFrame.Position
    end
end)
header.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
    or input.UserInputType == Enum.UserInputType.Touch then
        dragging = false
    end
end)
table.insert(connections, UserInputService.InputChanged:Connect(function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch) then
        local delta = input.Position - dragStart
        mainFrame.Position = UDim2.new(
            startPos.X.Scale, startPos.X.Offset + delta.X,
            startPos.Y.Scale, startPos.Y.Offset + delta.Y
        )
    end
end))

---------------------------------------------------------------------------
-- GUI FACTORIES
---------------------------------------------------------------------------
local orderCounter = 0
local function nextOrder() orderCounter += 1 return orderCounter end

local function addSection(text)
    local f = Instance.new("Frame")
    f.Size = UDim2.new(1, 0, 0, 28)
    f.BackgroundTransparency = 1
    f.LayoutOrder = nextOrder()
    f.Parent = mainFrame
    local l = Instance.new("TextLabel", f)
    l.Size = UDim2.new(1, -16, 1, 0)
    l.Position = UDim2.new(0, 12, 0, 0)
    l.BackgroundTransparency = 1
    l.Text = text
    l.TextColor3 = Colors.textDim
    l.TextSize = 11
    l.Font = Enum.Font.GothamBold
    l.TextXAlignment = Enum.TextXAlignment.Left
end

local function addToggle(text, default, callback)
    local state = default
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 32)
    row.BackgroundTransparency = 1
    row.LayoutOrder = nextOrder()
    row.Parent = mainFrame

    local l = Instance.new("TextLabel", row)
    l.Size = UDim2.new(1, -60, 1, 0)
    l.Position = UDim2.new(0, 16, 0, 0)
    l.BackgroundTransparency = 1
    l.Text = text
    l.TextColor3 = Colors.text
    l.TextSize = 13
    l.Font = Enum.Font.Gotham
    l.TextXAlignment = Enum.TextXAlignment.Left

    local tf = Instance.new("Frame", row)
    tf.Size = UDim2.new(0, 36, 0, 18)
    tf.Position = UDim2.new(1, -50, 0.5, -9)
    tf.BackgroundColor3 = state and Colors.toggleOn or Colors.toggleOff
    tf.BorderSizePixel = 0
    Instance.new("UICorner", tf).CornerRadius = UDim.new(0, 9)

    local knob = Instance.new("Frame", tf)
    knob.Size = UDim2.new(0, 14, 0, 14)
    knob.Position = state and UDim2.new(1, -16, 0.5, -7) or UDim2.new(0, 2, 0.5, -7)
    knob.BackgroundColor3 = Color3.new(1, 1, 1)
    knob.BorderSizePixel = 0
    Instance.new("UICorner", knob).CornerRadius = UDim.new(0, 7)

    local btn = Instance.new("TextButton", tf)
    btn.Size = UDim2.new(1, 0, 1, 0)
    btn.BackgroundTransparency = 1
    btn.Text = ""
    btn.MouseButton1Click:Connect(function()
        state = not state
        tf.BackgroundColor3 = state and Colors.toggleOn or Colors.toggleOff
        TweenService:Create(knob, TweenInfo.new(0.15), {
            Position = state and UDim2.new(1, -16, 0.5, -7) or UDim2.new(0, 2, 0.5, -7)
        }):Play()
        if callback then callback(state) end
    end)
end

local function addSlider(text, min, max, default, step, callback)
    local value = default
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 44)
    row.BackgroundTransparency = 1
    row.LayoutOrder = nextOrder()
    row.Parent = mainFrame

    local l = Instance.new("TextLabel", row)
    l.Size = UDim2.new(0.6, 0, 0, 18)
    l.Position = UDim2.new(0, 16, 0, 2)
    l.BackgroundTransparency = 1
    l.Text = text
    l.TextColor3 = Colors.text
    l.TextSize = 13
    l.Font = Enum.Font.Gotham
    l.TextXAlignment = Enum.TextXAlignment.Left

    local vl = Instance.new("TextLabel", row)
    vl.Size = UDim2.new(0.3, 0, 0, 18)
    vl.Position = UDim2.new(0.65, 0, 0, 2)
    vl.BackgroundTransparency = 1
    vl.Text = tostring(default)
    vl.TextColor3 = Colors.accent
    vl.TextSize = 13
    vl.Font = Enum.Font.GothamBold
    vl.TextXAlignment = Enum.TextXAlignment.Right

    local track = Instance.new("Frame", row)
    track.Size = UDim2.new(1, -32, 0, 6)
    track.Position = UDim2.new(0, 16, 0, 28)
    track.BackgroundColor3 = Colors.sliderBg
    track.BorderSizePixel = 0
    Instance.new("UICorner", track).CornerRadius = UDim.new(0, 3)

    local fill = Instance.new("Frame", track)
    fill.Size = UDim2.new((default - min) / (max - min), 0, 1, 0)
    fill.BackgroundColor3 = Colors.slider
    fill.BorderSizePixel = 0
    Instance.new("UICorner", fill).CornerRadius = UDim.new(0, 3)

    local slideDragging = false
    local sb = Instance.new("TextButton", track)
    sb.Size = UDim2.new(1, 0, 1, 10)
    sb.Position = UDim2.new(0, 0, 0, -5)
    sb.BackgroundTransparency = 1
    sb.Text = ""

    local function update(inputX)
        local rel = math.clamp((inputX - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
        local raw = min + rel * (max - min)
        if step then raw = math.round(raw / step) * step end
        value = math.clamp(raw, min, max)
        vl.Text = step and step >= 1 and tostring(math.round(value)) or string.format("%.2f", value)
        fill.Size = UDim2.new((value - min) / (max - min), 0, 1, 0)
        if callback then callback(value) end
    end

    sb.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            slideDragging = true
            update(input.Position.X)
        end
    end)
    sb.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            slideDragging = false
        end
    end)
    table.insert(connections, UserInputService.InputChanged:Connect(function(input)
        if slideDragging and (input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch) then
            update(input.Position.X)
        end
    end))
end

local function addDropdown(text, options, default, callback)
    local selected = default
    local expanded = false
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 32)
    row.BackgroundTransparency = 1
    row.LayoutOrder = nextOrder()
    row.ClipsDescendants = false
    row.Parent = mainFrame

    local l = Instance.new("TextLabel", row)
    l.Size = UDim2.new(0.5, 0, 0, 32)
    l.Position = UDim2.new(0, 16, 0, 0)
    l.BackgroundTransparency = 1
    l.Text = text
    l.TextColor3 = Colors.text
    l.TextSize = 13
    l.Font = Enum.Font.Gotham
    l.TextXAlignment = Enum.TextXAlignment.Left

    local db = Instance.new("TextButton", row)
    db.Size = UDim2.new(0, 110, 0, 24)
    db.Position = UDim2.new(1, -126, 0, 4)
    db.BackgroundColor3 = Colors.surface
    db.BorderSizePixel = 0
    db.Text = "  " .. default .. "  ▾"
    db.TextColor3 = Colors.text
    db.TextSize = 12
    db.Font = Enum.Font.Gotham
    Instance.new("UICorner", db).CornerRadius = UDim.new(0, 4)

    local dl = Instance.new("Frame", row)
    dl.Size = UDim2.new(0, 110, 0, #options * 24)
    dl.Position = UDim2.new(1, -126, 0, 30)
    dl.BackgroundColor3 = Colors.surface
    dl.BorderSizePixel = 0
    dl.Visible = false
    dl.ZIndex = 10
    Instance.new("UICorner", dl).CornerRadius = UDim.new(0, 4)
    local dls = Instance.new("UIStroke", dl)
    dls.Color = Color3.fromRGB(60, 60, 80)
    dls.Thickness = 1

    for i, opt in ipairs(options) do
        local ob = Instance.new("TextButton", dl)
        ob.Size = UDim2.new(1, 0, 0, 24)
        ob.Position = UDim2.new(0, 0, 0, (i - 1) * 24)
        ob.BackgroundTransparency = 1
        ob.Text = opt
        ob.TextColor3 = Colors.text
        ob.TextSize = 12
        ob.Font = Enum.Font.Gotham
        ob.ZIndex = 11
        ob.MouseButton1Click:Connect(function()
            selected = opt
            db.Text = "  " .. opt .. "  ▾"
            dl.Visible = false
            expanded = false
            if callback then callback(opt) end
        end)
    end
    db.MouseButton1Click:Connect(function()
        expanded = not expanded
        dl.Visible = expanded
    end)
end

local function addSpacer(h)
    local s = Instance.new("Frame")
    s.Size = UDim2.new(1, 0, 0, h or 8)
    s.BackgroundTransparency = 1
    s.LayoutOrder = nextOrder()
    s.Parent = mainFrame
end

---------------------------------------------------------------------------
-- BUILD GUI
---------------------------------------------------------------------------
addSection("AIMBOT")

addToggle("Enabled", Config.AimbotEnabled, function(v)
    Config.AimbotEnabled = v
    if fovCircle then fovCircle.Visible = Config.ShowFovCircle and v end
end)

addDropdown("Target Bone", {"Head", "UpperTorso", "HumanoidRootPart"}, Config.TargetBone, function(v)
    Config.TargetBone = v
end)

addSlider("FOV", 10, 180, Config.MaxFovDeg, 5, function(v) Config.MaxFovDeg = v end)
addSlider("Smoothing", 0.05, 1.0, Config.Smoothing, 0.05, function(v) Config.Smoothing = v end)

addToggle("Prediction", Config.Prediction, function(v) Config.Prediction = v end)
addSlider("Predict Scale", 0.5, 3.0, Config.PredictScale, 0.1, function(v) Config.PredictScale = v end)

addToggle("Team Check", Config.TeamCheck, function(v) Config.TeamCheck = v end)
addToggle("Wall Check", Config.VisCheck, function(v) Config.VisCheck = v end)
addToggle("FOV Circle", Config.ShowFovCircle, function(v)
    Config.ShowFovCircle = v
    if fovCircle then fovCircle.Visible = v and Config.AimbotEnabled end
end)

addSpacer(4)
addSection("ESP")

addToggle("Enabled", Config.EspEnabled, function(v)
    Config.EspEnabled = v
    if not v then
        for _, esp in pairs(espObjects) do
            for _, obj in pairs(esp) do
                if obj then obj.Visible = false end
            end
        end
    end
end)

addToggle("Boxes", Config.EspBoxes, function(v) Config.EspBoxes = v end)
addToggle("Names", Config.EspNames, function(v) Config.EspNames = v end)
addToggle("Health Bars", Config.EspHealth, function(v) Config.EspHealth = v end)
addToggle("Tracers", Config.EspTracers, function(v) Config.EspTracers = v end)
addToggle("Team Check", Config.EspTeamCheck, function(v) Config.EspTeamCheck = v end)
addSlider("Max Distance", 100, 5000, Config.EspMaxDist, 100, function(v) Config.EspMaxDist = v end)

addSpacer(4)

local sf = Instance.new("Frame")
sf.Size = UDim2.new(1, 0, 0, 24)
sf.BackgroundTransparency = 1
sf.LayoutOrder = nextOrder()
sf.Parent = mainFrame
local sl = Instance.new("TextLabel", sf)
sl.Size = UDim2.new(1, -16, 1, 0)
sl.Position = UDim2.new(0, 12, 0, 0)
sl.BackgroundTransparency = 1
sl.Text = "RMB to aim · F1 to toggle GUI"
sl.TextColor3 = Colors.textDim
sl.TextSize = 10
sl.Font = Enum.Font.Gotham
sl.TextXAlignment = Enum.TextXAlignment.Left
addSpacer(4)

---------------------------------------------------------------------------
-- INPUT
---------------------------------------------------------------------------
table.insert(connections, UserInputService.InputBegan:Connect(function(input, gp)
    if gp then return end
    if input.UserInputType == Config.ActivationKey then
        holding = true
    end
    if input.KeyCode == Config.ToggleKey then
        guiOpen = not guiOpen
        mainFrame.Visible = guiOpen
    end
end))

table.insert(connections, UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Config.ActivationKey then
        holding = false
        currentTgt = nil
    end
end))

table.insert(connections, UserInputService.WindowFocusReleased:Connect(function()
    holding = false
    currentTgt = nil
end))

---------------------------------------------------------------------------
-- MAIN LOOP
---------------------------------------------------------------------------
local BINDNAME = "AimbotRenderStep_" .. tostring(math.random(100000, 999999))

RunService:BindToRenderStep(BINDNAME, Enum.RenderPriority.Camera.Value + 1, function()
    -- FOV circle
    if fovCircle then
        local c = screenCenter()
        fovCircle.Position = c
        fovCircle.Radius   = fovRadiusPx()
        fovCircle.Visible  = Config.ShowFovCircle and Config.AimbotEnabled
    end

    -- ESP
    updateEsp()

    -- Aimbot (mousemoverel approach — works WITH game camera, not against it)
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

    -- Predict where the target will be next frame (leads falling/moving targets)
    local aimPos = predictPosition(currentTgt, targetBone.Position)

    -- Project predicted position to screen, compute pixel offset from crosshair
    local screenPos, onScreen = cam:WorldToViewportPoint(aimPos)
    if not onScreen then return end

    local center = screenCenter()
    local dx = screenPos.X - center.X
    local dy = screenPos.Y - center.Y

    -- Apply smoothing: lower = slower tracking, 1 = snap
    local alpha = math.clamp(Config.Smoothing, 0.01, 1.0)
    dx = dx * alpha
    dy = dy * alpha

    -- Only move if offset is meaningful (> 1 pixel)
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

    if gui then
        pcall(function() gui:Destroy() end)
    end

    Config.AimbotEnabled = false
    holding = false
    currentTgt = nil
end

if getgenv then
    getgenv().aimbot_cleanup = cleanup
end
