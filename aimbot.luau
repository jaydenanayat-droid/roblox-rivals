--// Roblox Aimbot with GUI — executor script (Luau)
--// Load via: loadstring(game:HttpGet("YOUR_RAW_URL"))()
--// GUI: ScreenGui parented to CoreGui, draggable, toggle with F1
--// Coordinate system: Roblox Y-up, left-handed, CFrame row-major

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
    Enabled       = true,
    ActivationKey = Enum.UserInputType.MouseButton2,
    ToggleKey     = Enum.KeyCode.F1,

    TargetBone    = "Head",
    MaxFovDeg     = 90,
    MaxDistStuds  = 1000,
    Smoothing     = 1.0,       -- UNCALIBRATED — 1.0 = snap, lower = smoother

    ShowFovCircle = true,
    FovCircleColor = Color3.fromRGB(255, 50, 100),

    TeamCheck     = true,
    VisCheck      = true,
    AliveCheck    = true,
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
local holding    = false
local currentTgt = nil
local guiOpen    = true
local connections = {}  -- store all connections for cleanup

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
        c.Visible      = Config.ShowFovCircle and Config.Enabled
        return c
    end)
    if ok then fovCircle = circle end
end

---------------------------------------------------------------------------
-- HELPERS (same core logic, cleaned up)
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

local function isValidTarget(player)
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

    if Config.TeamCheck and LocalPlayer.Team and player.Team
        and LocalPlayer.Team == player.Team then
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
        local valid, bone = isValidTarget(player)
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
-- GUI BUILDER
---------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "AimbotGUI_" .. tostring(math.random(100000, 999999))
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

-- parent to CoreGui (executor privilege) or fallback to PlayerGui
local ok = pcall(function()
    gui.Parent = game:GetService("CoreGui")
end)
if not ok then
    gui.Parent = LocalPlayer:WaitForChild("PlayerGui")
end

-- Colors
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

-- Main frame
local mainFrame = Instance.new("Frame")
mainFrame.Name = "MainFrame"
mainFrame.Size = UDim2.new(0, 260, 0, 0) -- height auto
mainFrame.Position = UDim2.new(0, 20, 0, 20)
mainFrame.BackgroundColor3 = Colors.bg
mainFrame.BorderSizePixel = 0
mainFrame.Parent = gui

local mainCorner = Instance.new("UICorner")
mainCorner.CornerRadius = UDim.new(0, 8)
mainCorner.Parent = mainFrame

local mainStroke = Instance.new("UIStroke")
mainStroke.Color = Color3.fromRGB(60, 60, 80)
mainStroke.Thickness = 1
mainStroke.Parent = mainFrame

-- Layout
local layout = Instance.new("UIListLayout")
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Padding = UDim.new(0, 0)
layout.Parent = mainFrame

-- Auto-resize main frame height
layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
    mainFrame.Size = UDim2.new(0, 260, 0, layout.AbsoluteContentSize.Y)
end)

-- Header (draggable)
local header = Instance.new("Frame")
header.Name = "Header"
header.Size = UDim2.new(1, 0, 0, 36)
header.BackgroundColor3 = Colors.header
header.BorderSizePixel = 0
header.LayoutOrder = 0
header.Parent = mainFrame

local headerCorner = Instance.new("UICorner")
headerCorner.CornerRadius = UDim.new(0, 8)
headerCorner.Parent = header

-- Bottom mask so header only rounds on top
local headerMask = Instance.new("Frame")
headerMask.Size = UDim2.new(1, 0, 0, 10)
headerMask.Position = UDim2.new(0, 0, 1, -10)
headerMask.BackgroundColor3 = Colors.header
headerMask.BorderSizePixel = 0
headerMask.Parent = header

local titleLabel = Instance.new("TextLabel")
titleLabel.Size = UDim2.new(1, -40, 1, 0)
titleLabel.Position = UDim2.new(0, 12, 0, 0)
titleLabel.BackgroundTransparency = 1
titleLabel.Text = "Aimbot"
titleLabel.TextColor3 = Color3.new(1, 1, 1)
titleLabel.TextSize = 15
titleLabel.Font = Enum.Font.GothamBold
titleLabel.TextXAlignment = Enum.TextXAlignment.Left
titleLabel.Parent = header

-- Close / minimize button
local closeBtn = Instance.new("TextButton")
closeBtn.Size = UDim2.new(0, 30, 0, 30)
closeBtn.Position = UDim2.new(1, -33, 0, 3)
closeBtn.BackgroundTransparency = 1
closeBtn.Text = "—"
closeBtn.TextColor3 = Color3.new(1, 1, 1)
closeBtn.TextSize = 16
closeBtn.Font = Enum.Font.GothamBold
closeBtn.Parent = header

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
-- GUI COMPONENT FACTORIES
---------------------------------------------------------------------------
local orderCounter = 0

local function nextOrder()
    orderCounter += 1
    return orderCounter
end

--- Section header
local function addSection(text)
    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(1, 0, 0, 28)
    frame.BackgroundTransparency = 1
    frame.LayoutOrder = nextOrder()
    frame.Parent = mainFrame

    local label = Instance.new("TextLabel")
    label.Size = UDim2.new(1, -16, 1, 0)
    label.Position = UDim2.new(0, 12, 0, 0)
    label.BackgroundTransparency = 1
    label.Text = text
    label.TextColor3 = Colors.textDim
    label.TextSize = 11
    label.Font = Enum.Font.GothamBold
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Parent = frame

    return frame
end

--- Toggle row: returns a function to read current state
local function addToggle(text, default, callback)
    local state = default

    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 32)
    row.BackgroundTransparency = 1
    row.LayoutOrder = nextOrder()
    row.Parent = mainFrame

    local label = Instance.new("TextLabel")
    label.Size = UDim2.new(1, -60, 1, 0)
    label.Position = UDim2.new(0, 16, 0, 0)
    label.BackgroundTransparency = 1
    label.Text = text
    label.TextColor3 = Colors.text
    label.TextSize = 13
    label.Font = Enum.Font.Gotham
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Parent = row

    local toggleFrame = Instance.new("Frame")
    toggleFrame.Size = UDim2.new(0, 36, 0, 18)
    toggleFrame.Position = UDim2.new(1, -50, 0.5, -9)
    toggleFrame.BackgroundColor3 = state and Colors.toggleOn or Colors.toggleOff
    toggleFrame.BorderSizePixel = 0
    toggleFrame.Parent = row

    local tCorner = Instance.new("UICorner")
    tCorner.CornerRadius = UDim.new(0, 9)
    tCorner.Parent = toggleFrame

    local knob = Instance.new("Frame")
    knob.Size = UDim2.new(0, 14, 0, 14)
    knob.Position = state and UDim2.new(1, -16, 0.5, -7) or UDim2.new(0, 2, 0.5, -7)
    knob.BackgroundColor3 = Color3.new(1, 1, 1)
    knob.BorderSizePixel = 0
    knob.Parent = toggleFrame

    local kCorner = Instance.new("UICorner")
    kCorner.CornerRadius = UDim.new(0, 7)
    kCorner.Parent = knob

    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(1, 0, 1, 0)
    btn.BackgroundTransparency = 1
    btn.Text = ""
    btn.Parent = toggleFrame

    btn.MouseButton1Click:Connect(function()
        state = not state
        toggleFrame.BackgroundColor3 = state and Colors.toggleOn or Colors.toggleOff
        TweenService:Create(knob, TweenInfo.new(0.15), {
            Position = state and UDim2.new(1, -16, 0.5, -7) or UDim2.new(0, 2, 0.5, -7)
        }):Play()
        if callback then callback(state) end
    end)

    return function() return state end
end

--- Slider row: returns a function to read current value
local function addSlider(text, min, max, default, step, callback)
    local value = default

    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 44)
    row.BackgroundTransparency = 1
    row.LayoutOrder = nextOrder()
    row.Parent = mainFrame

    local label = Instance.new("TextLabel")
    label.Size = UDim2.new(0.6, 0, 0, 18)
    label.Position = UDim2.new(0, 16, 0, 2)
    label.BackgroundTransparency = 1
    label.Text = text
    label.TextColor3 = Colors.text
    label.TextSize = 13
    label.Font = Enum.Font.Gotham
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Parent = row

    local valLabel = Instance.new("TextLabel")
    valLabel.Size = UDim2.new(0.3, 0, 0, 18)
    valLabel.Position = UDim2.new(0.65, 0, 0, 2)
    valLabel.BackgroundTransparency = 1
    valLabel.Text = tostring(default)
    valLabel.TextColor3 = Colors.accent
    valLabel.TextSize = 13
    valLabel.Font = Enum.Font.GothamBold
    valLabel.TextXAlignment = Enum.TextXAlignment.Right
    valLabel.Parent = row

    -- Track
    local track = Instance.new("Frame")
    track.Size = UDim2.new(1, -32, 0, 6)
    track.Position = UDim2.new(0, 16, 0, 28)
    track.BackgroundColor3 = Colors.sliderBg
    track.BorderSizePixel = 0
    track.Parent = row

    local trackCorner = Instance.new("UICorner")
    trackCorner.CornerRadius = UDim.new(0, 3)
    trackCorner.Parent = track

    local fill = Instance.new("Frame")
    fill.Size = UDim2.new((default - min) / (max - min), 0, 1, 0)
    fill.BackgroundColor3 = Colors.slider
    fill.BorderSizePixel = 0
    fill.Parent = track

    local fillCorner = Instance.new("UICorner")
    fillCorner.CornerRadius = UDim.new(0, 3)
    fillCorner.Parent = fill

    -- Slider interaction
    local slideDragging = false

    local sliderBtn = Instance.new("TextButton")
    sliderBtn.Size = UDim2.new(1, 0, 1, 10)
    sliderBtn.Position = UDim2.new(0, 0, 0, -5)
    sliderBtn.BackgroundTransparency = 1
    sliderBtn.Text = ""
    sliderBtn.Parent = track

    local function updateSlider(inputX)
        local trackAbsPos = track.AbsolutePosition.X
        local trackAbsSize = track.AbsoluteSize.X
        local rel = math.clamp((inputX - trackAbsPos) / trackAbsSize, 0, 1)
        local raw = min + rel * (max - min)
        -- snap to step
        if step then
            raw = math.round(raw / step) * step
        end
        value = math.clamp(raw, min, max)

        -- round for display
        local display = step and step >= 1 and tostring(math.round(value))
            or string.format("%.2f", value)
        valLabel.Text = display
        fill.Size = UDim2.new((value - min) / (max - min), 0, 1, 0)

        if callback then callback(value) end
    end

    sliderBtn.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            slideDragging = true
            updateSlider(input.Position.X)
        end
    end)

    sliderBtn.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            slideDragging = false
        end
    end)

    table.insert(connections, UserInputService.InputChanged:Connect(function(input)
        if slideDragging and (input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch) then
            updateSlider(input.Position.X)
        end
    end))

    return function() return value end
end

--- Dropdown for bone selection
local function addDropdown(text, options, default, callback)
    local selected = default
    local expanded = false

    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 32)
    row.BackgroundTransparency = 1
    row.LayoutOrder = nextOrder()
    row.ClipsDescendants = false
    row.Parent = mainFrame

    local label = Instance.new("TextLabel")
    label.Size = UDim2.new(0.5, 0, 0, 32)
    label.Position = UDim2.new(0, 16, 0, 0)
    label.BackgroundTransparency = 1
    label.Text = text
    label.TextColor3 = Colors.text
    label.TextSize = 13
    label.Font = Enum.Font.Gotham
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Parent = row

    local dropBtn = Instance.new("TextButton")
    dropBtn.Size = UDim2.new(0, 110, 0, 24)
    dropBtn.Position = UDim2.new(1, -126, 0, 4)
    dropBtn.BackgroundColor3 = Colors.surface
    dropBtn.BorderSizePixel = 0
    dropBtn.Text = "  " .. default .. "  ▾"
    dropBtn.TextColor3 = Colors.text
    dropBtn.TextSize = 12
    dropBtn.Font = Enum.Font.Gotham
    dropBtn.Parent = row

    local dbCorner = Instance.new("UICorner")
    dbCorner.CornerRadius = UDim.new(0, 4)
    dbCorner.Parent = dropBtn

    -- Dropdown list (positioned below, overlapping other elements)
    local dropList = Instance.new("Frame")
    dropList.Size = UDim2.new(0, 110, 0, #options * 24)
    dropList.Position = UDim2.new(1, -126, 0, 30)
    dropList.BackgroundColor3 = Colors.surface
    dropList.BorderSizePixel = 0
    dropList.Visible = false
    dropList.ZIndex = 10
    dropList.Parent = row

    local dlCorner = Instance.new("UICorner")
    dlCorner.CornerRadius = UDim.new(0, 4)
    dlCorner.Parent = dropList

    local dlStroke = Instance.new("UIStroke")
    dlStroke.Color = Color3.fromRGB(60, 60, 80)
    dlStroke.Thickness = 1
    dlStroke.Parent = dropList

    for i, opt in ipairs(options) do
        local optBtn = Instance.new("TextButton")
        optBtn.Size = UDim2.new(1, 0, 0, 24)
        optBtn.Position = UDim2.new(0, 0, 0, (i - 1) * 24)
        optBtn.BackgroundTransparency = 1
        optBtn.Text = opt
        optBtn.TextColor3 = Colors.text
        optBtn.TextSize = 12
        optBtn.Font = Enum.Font.Gotham
        optBtn.ZIndex = 11
        optBtn.Parent = dropList

        optBtn.MouseButton1Click:Connect(function()
            selected = opt
            dropBtn.Text = "  " .. opt .. "  ▾"
            dropList.Visible = false
            expanded = false
            if callback then callback(opt) end
        end)
    end

    dropBtn.MouseButton1Click:Connect(function()
        expanded = not expanded
        dropList.Visible = expanded
    end)

    return function() return selected end
end

--- Spacer / padding
local function addSpacer(height)
    local s = Instance.new("Frame")
    s.Size = UDim2.new(1, 0, 0, height or 8)
    s.BackgroundTransparency = 1
    s.LayoutOrder = nextOrder()
    s.Parent = mainFrame
end

---------------------------------------------------------------------------
-- BUILD THE GUI
---------------------------------------------------------------------------
addSection("GENERAL")

addToggle("Enabled", Config.Enabled, function(v)
    Config.Enabled = v
    if fovCircle then
        fovCircle.Visible = Config.ShowFovCircle and v
    end
end)

addSpacer(4)
addSection("TARGETING")

addDropdown("Target Bone", {"Head", "UpperTorso", "HumanoidRootPart"}, Config.TargetBone, function(v)
    Config.TargetBone = v
end)

addSlider("FOV", 10, 180, Config.MaxFovDeg, 5, function(v)
    Config.MaxFovDeg = v
end)

addSlider("Max Distance", 100, 5000, Config.MaxDistStuds, 50, function(v)
    Config.MaxDistStuds = v
end)

addSlider("Smoothing", 0.05, 1.0, Config.Smoothing, 0.05, function(v)
    Config.Smoothing = v
end)

addSpacer(4)
addSection("CHECKS")

addToggle("Team Check", Config.TeamCheck, function(v)
    Config.TeamCheck = v
end)

addToggle("Visibility Check", Config.VisCheck, function(v)
    Config.VisCheck = v
end)

addToggle("Alive Check", Config.AliveCheck, function(v)
    Config.AliveCheck = v
end)

addSpacer(4)
addSection("VISUALS")

addToggle("FOV Circle", Config.ShowFovCircle, function(v)
    Config.ShowFovCircle = v
    if fovCircle then
        fovCircle.Visible = v and Config.Enabled
    end
end)

addSpacer(8)

---------------------------------------------------------------------------
-- STATUS LABEL (bottom of GUI)
---------------------------------------------------------------------------
local statusFrame = Instance.new("Frame")
statusFrame.Size = UDim2.new(1, 0, 0, 24)
statusFrame.BackgroundTransparency = 1
statusFrame.LayoutOrder = nextOrder()
statusFrame.Parent = mainFrame

local statusLabel = Instance.new("TextLabel")
statusLabel.Size = UDim2.new(1, -16, 1, 0)
statusLabel.Position = UDim2.new(0, 12, 0, 0)
statusLabel.BackgroundTransparency = 1
statusLabel.Text = "RMB to aim · F1 to toggle GUI"
statusLabel.TextColor3 = Colors.textDim
statusLabel.TextSize = 10
statusLabel.Font = Enum.Font.Gotham
statusLabel.TextXAlignment = Enum.TextXAlignment.Left
statusLabel.Parent = statusFrame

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
-- BindToRenderStep AFTER the camera (priority Camera.Value + 1)
-- so we override Rivals' camera script, not the other way around
---------------------------------------------------------------------------
local BINDNAME = "AimbotRenderStep_" .. tostring(math.random(100000, 999999))

RunService:BindToRenderStep(BINDNAME, Enum.RenderPriority.Camera.Value + 1, function()
    -- Update FOV circle
    if fovCircle then
        local c = screenCenter()
        fovCircle.Position = c
        fovCircle.Radius   = fovRadiusPx()
        fovCircle.Visible  = Config.ShowFovCircle and Config.Enabled
    end

    if not Config.Enabled or not holding then return end

    local cam = Workspace.CurrentCamera
    if not cam then return end

    -- Acquire or keep target
    local targetBone = nil

    if currentTgt then
        local valid, bone = isValidTarget(currentTgt)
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

    local goalCF = CFrame.lookAt(cam.CFrame.Position, targetBone.Position)
    local alpha  = math.clamp(Config.Smoothing, 0.01, 1.0)
    cam.CFrame   = cam.CFrame:Lerp(goalCF, alpha)
end)

---------------------------------------------------------------------------
-- CLEANUP
---------------------------------------------------------------------------
local function cleanup()
    -- Unbind the render step
    pcall(function() RunService:UnbindFromRenderStep(BINDNAME) end)

    for _, conn in connections do
        pcall(function() conn:Disconnect() end)
    end
    connections = {}

    if fovCircle then
        pcall(function() fovCircle:Remove() end)
        fovCircle = nil
    end

    if gui then
        pcall(function() gui:Destroy() end)
    end

    Config.Enabled = false
    holding = false
    currentTgt = nil
end

if getgenv then
    getgenv().aimbot_cleanup = cleanup
end
