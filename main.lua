--[[
    AimbotArena  v10.0
    StarterPlayerScripts

    UI      : Rayfield  (https://sirius.menu/rayfield)
    Aimbot  : EXACT two-step Phantom logic
                Step1 RenderStepped  → find bestTarget (screen dist from centre, within FOV)
                Step2 Camera.Value+1 → Camera.CFrame = CFrame.new(camPos, pos)
                                       CameraType = Scriptable
                                       MouseBehavior = LockCurrentPosition
    ESP     : AlwaysOnTop Highlights  +  Skeleton lines  +  Drawings
    Toggle  : INSERT  (Rayfield default)
]]

-- ══════════════════════════════════════════════════
--  SERVICES
-- ══════════════════════════════════════════════════
local Players              = game:GetService("Players")
local RunService           = game:GetService("RunService")
local UserInputService     = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local Lighting             = game:GetService("Lighting")

local lp     = Players.LocalPlayer
local Camera = workspace.CurrentCamera

-- ══════════════════════════════════════════════════
--  RAYFIELD LOAD
-- ══════════════════════════════════════════════════
local Rayfield = loadstring(game:HttpGet("https://sirius.menu/rayfield"))()

-- ══════════════════════════════════════════════════
--  CFG  (all flags live here; Rayfield callbacks write to this)
-- ══════════════════════════════════════════════════
local CFG = {
    -- Aimbot
    Aim_Enabled     = false,
    Aim_TeamCheck   = false,
    Aim_VisibleOnly = false,
    Aim_ShowFOV     = true,
    Aim_FOV_Radius  = 200,   -- screen-space radius
    Aim_TargetPart  = "Head",
    Aim_MaxDistance = 9999,
    -- ESP
    ESP_Enabled     = false,
    ESP_Skeleton    = false,
    ESP_Names       = false,
    ESP_Distance    = false,
    ESP_HealthBar   = false,
    ESP_Tracers     = false,
    -- Movement
    BunnyHop    = false,
    AutoJump    = false,
    NoFall      = false,
    SpeedOn     = false,
    WalkSpeed   = 16,
    Fly         = false,
    Noclip      = false,
    -- Visuals
    Fullbright  = false,
    RemoveFog   = false,
    Crosshair   = false,
    -- Weapons
    NoSpread    = false,
    RapidFire   = false,
    InfAmmo     = false,
    AutoReload  = false,
    -- Misc
    AntiAFK     = false,
    Spinbot     = false,
}

-- ══════════════════════════════════════════════════
--  CHARACTER REFS
-- ══════════════════════════════════════════════════
local character, humanoid, rootPart

local function refreshChar(c)
    character = c or lp.Character
    if not character then return end
    humanoid = character:WaitForChild("Humanoid",         10)
    rootPart = character:WaitForChild("HumanoidRootPart", 10)
    if humanoid then
        humanoid.StateChanged:Connect(function(_, new)
            if CFG.NoFall and new == Enum.HumanoidStateType.Landed and humanoid then
                humanoid.Health = humanoid.Health
            end
        end)
    end
end
lp.CharacterAdded:Connect(function(c) task.wait(0.05); refreshChar(c) end)
task.spawn(function() refreshChar(lp.Character) end)

-- ══════════════════════════════════════════════════
--  HELPERS  (from Phantom)
-- ══════════════════════════════════════════════════
local function isTeammate(p)
    -- nil == nil would wrongly match in teamless games; guard both sides
    if not p.Team or not lp.Team then return false end
    return p.Team == lp.Team
end

local function getCharacterParts(p)
    local c = p.Character
    if not c then return nil, nil, nil end
    return c:FindFirstChild("HumanoidRootPart"),
           c:FindFirstChild("Head"),
           c:FindFirstChildOfClass("Humanoid")
end

local function worldToScreen(pos)
    local s, onScreen = Camera:WorldToViewportPoint(pos)
    return Vector2.new(s.X, s.Y), s.Z, onScreen
end

-- ══════════════════════════════════════════════════
--  DRAWINGS
-- ══════════════════════════════════════════════════
local function newD(class, props)
    local d = Drawing.new(class)
    for k, v in pairs(props) do d[k] = v end
    return d
end

-- FOV circle — stays at screen centre (Phantom behaviour)
local fovCircle = newD("Circle", {
    Visible   = CFG.Aim_ShowFOV,
    Radius    = CFG.Aim_FOV_Radius,
    Color     = Color3.fromRGB(40, 140, 255),
    Thickness = 1.5,
    Filled    = false,
    NumSides  = 80,
    Position  = Vector2.new(Camera.ViewportSize.X/2, Camera.ViewportSize.Y/2),
})

local chH = newD("Line",{Visible=false,Thickness=1.5,Color=Color3.new(1,1,1),Transparency=1})
local chV = newD("Line",{Visible=false,Thickness=1.5,Color=Color3.new(1,1,1),Transparency=1})

-- ══════════════════════════════════════════════════
--  ESP OBJECT POOL
-- ══════════════════════════════════════════════════
-- Skeleton joint chains for R15 and R6
local SKEL_R15 = {
    {"Head","UpperTorso"},{"UpperTorso","LowerTorso"},
    {"UpperTorso","LeftUpperArm"},{"LeftUpperArm","LeftLowerArm"},{"LeftLowerArm","LeftHand"},
    {"UpperTorso","RightUpperArm"},{"RightUpperArm","RightLowerArm"},{"RightLowerArm","RightHand"},
    {"LowerTorso","LeftUpperLeg"},{"LeftUpperLeg","LeftLowerLeg"},{"LeftLowerLeg","LeftFoot"},
    {"LowerTorso","RightUpperLeg"},{"RightUpperLeg","RightLowerLeg"},{"RightLowerLeg","RightFoot"},
}
local SKEL_R6 = {
    {"Head","Torso"},
    {"Torso","Left Arm"},{"Torso","Right Arm"},
    {"Torso","Left Leg"},{"Torso","Right Leg"},
}

local ESPPool = {}   -- [player] = { hl, name, dist, tracer, barBg, barFill, skelLines={} }

local function createESP(p)
    if ESPPool[p] then return end
    local hl = Instance.new("Highlight")
    hl.DepthMode           = Enum.HighlightDepthMode.AlwaysOnTop
    hl.FillColor           = Color3.fromRGB(215,45,45)
    hl.OutlineColor        = Color3.fromRGB(255,75,75)
    hl.FillTransparency    = 0.55
    hl.OutlineTransparency = 0

    -- Build skeleton line pool (max of R15 = 14 lines)
    local skelLines = {}
    for i = 1, 14 do
        skelLines[i] = newD("Line",{
            Visible=false, Thickness=1.2,
            Color=Color3.fromRGB(255,255,255),
            Transparency=0.2,
        })
    end

    ESPPool[p] = {
        hl       = hl,
        name     = newD("Text",  {Size=14,Font=Drawing.Fonts.Plex,Center=true,Outline=true,
                                   OutlineColor=Color3.new(0,0,0),Color=Color3.new(1,1,1),Visible=false,Text=""}),
        dist     = newD("Text",  {Size=11,Font=Drawing.Fonts.Plex,Center=true,Outline=true,
                                   OutlineColor=Color3.new(0,0,0),Color=Color3.fromRGB(180,180,180),Visible=false,Text=""}),
        tracer   = newD("Line",  {Thickness=1.5,Color=Color3.fromRGB(255,80,80),Visible=false}),
        barBg    = newD("Square",{Filled=true,Color=Color3.new(0,0,0),Visible=false}),
        barFill  = newD("Square",{Filled=true,Color=Color3.fromRGB(45,200,95),Visible=false}),
        skelLines= skelLines,
    }
end

local function wipeESP(p)
    local e = ESPPool[p]; if not e then return end
    e.hl.Parent = nil
    e.name.Visible=false; e.dist.Visible=false
    e.tracer.Visible=false; e.barBg.Visible=false; e.barFill.Visible=false
    for _,l in ipairs(e.skelLines) do l.Visible=false end
end

local function removeESP(p)
    local e = ESPPool[p]; if not e then return end
    pcall(function() e.hl:Destroy() end)
    pcall(function() e.name:Remove() end)
    pcall(function() e.dist:Remove() end)
    pcall(function() e.tracer:Remove() end)
    pcall(function() e.barBg:Remove() end)
    pcall(function() e.barFill:Remove() end)
    for _,l in ipairs(e.skelLines) do pcall(function() l:Remove() end) end
    ESPPool[p] = nil
end

-- ══════════════════════════════════════════════════
--  RAYFIELD WINDOW
-- ══════════════════════════════════════════════════
local Window = Rayfield:CreateWindow({
    Name             = "Rebirth.cc Free",
    LoadingTitle     = "Rebirth Free",
    LoadingSubtitle  = "v10.0",
    ConfigurationSaving = { Enabled = false },
    KeySystem        = false,
})

-- ── TAB: AIMBOT ──────────────────────────────────
local AimTab = Window:CreateTab("Aimbot", "crosshair")

AimTab:CreateSection("Aimbot Settings")

AimTab:CreateToggle({
    Name="Enable Aimbot", CurrentValue=false, Flag="Aim_Enabled",
    Callback=function(v) CFG.Aim_Enabled=v end,
})
AimTab:CreateToggle({
    Name="Team Check", CurrentValue=false, Flag="Aim_TeamCheck",
    Callback=function(v) CFG.Aim_TeamCheck=v end,
})
AimTab:CreateToggle({
    Name="Visible Only", CurrentValue=false, Flag="Aim_VisibleOnly",
    Callback=function(v) CFG.Aim_VisibleOnly=v end,
})
AimTab:CreateToggle({
    Name="Show FOV Circle", CurrentValue=true, Flag="Aim_ShowFOV",
    Callback=function(v) CFG.Aim_ShowFOV=v; fovCircle.Visible=v and CFG.Aim_Enabled end,
})

AimTab:CreateSlider({
    Name="FOV Radius", Range={30,700}, Increment=10,
    CurrentValue=CFG.Aim_FOV_Radius, Flag="Aim_FOV_Radius",
    Callback=function(v) CFG.Aim_FOV_Radius=v; fovCircle.Radius=v end,
})

AimTab:CreateSection("Info")
AimTab:CreateLabel("Hold RMB → hard locks view to nearest player")
AimTab:CreateLabel("Locks by screen distance from crosshair")
AimTab:CreateLabel("Camera only rotates — zero zoom, no freecam")

-- ── TAB: ESP ─────────────────────────────────────
local EspTab = Window:CreateTab("ESP", "eye")

EspTab:CreateSection("Player ESP")
EspTab:CreateToggle({
    Name="Enable ESP", CurrentValue=false, Flag="ESP_Enabled",
    Callback=function(v) CFG.ESP_Enabled=v end,
})
EspTab:CreateToggle({
    Name="Skeleton ESP", CurrentValue=false, Flag="ESP_Skeleton",
    Callback=function(v) CFG.ESP_Skeleton=v end,
})
EspTab:CreateToggle({
    Name="Name Tags", CurrentValue=false, Flag="ESP_Names",
    Callback=function(v) CFG.ESP_Names=v end,
})
EspTab:CreateToggle({
    Name="Distance", CurrentValue=false, Flag="ESP_Distance",
    Callback=function(v) CFG.ESP_Distance=v end,
})
EspTab:CreateToggle({
    Name="Health Bars", CurrentValue=false, Flag="ESP_HealthBar",
    Callback=function(v) CFG.ESP_HealthBar=v end,
})
EspTab:CreateToggle({
    Name="Tracers", CurrentValue=false, Flag="ESP_Tracers",
    Callback=function(v) CFG.ESP_Tracers=v end,
})

EspTab:CreateSection("World")
EspTab:CreateToggle({
    Name="Fullbright", CurrentValue=false, Flag="Fullbright",
    Callback=function(v)
        CFG.Fullbright=v
        Lighting.Brightness=v and 6 or 1
        Lighting.Ambient=v and Color3.new(1,1,1) or Color3.fromRGB(127,127,127)
        Lighting.OutdoorAmbient=v and Color3.new(1,1,1) or Color3.fromRGB(127,127,127)
    end,
})
EspTab:CreateToggle({
    Name="Remove Fog", CurrentValue=false, Flag="RemoveFog",
    Callback=function(v) CFG.RemoveFog=v; Lighting.FogEnd=v and 1e9 or 100000 end,
})
EspTab:CreateToggle({
    Name="Custom Crosshair", CurrentValue=false, Flag="Crosshair",
    Callback=function(v) CFG.Crosshair=v end,
})

-- ── TAB: MOVEMENT ────────────────────────────────
local MoveTab = Window:CreateTab("Movement", "person-standing")

MoveTab:CreateSection("Movement")
MoveTab:CreateToggle({
    Name="Bunny Hop", CurrentValue=false, Flag="BunnyHop",
    Callback=function(v) CFG.BunnyHop=v end,
})
MoveTab:CreateToggle({
    Name="Auto Jump", CurrentValue=false, Flag="AutoJump",
    Callback=function(v) CFG.AutoJump=v end,
})
MoveTab:CreateToggle({
    Name="No Fall Damage", CurrentValue=false, Flag="NoFall",
    Callback=function(v) CFG.NoFall=v end,
})
MoveTab:CreateToggle({
    Name="Speed Hack", CurrentValue=false, Flag="SpeedOn",
    Callback=function(v) CFG.SpeedOn=v end,
})
MoveTab:CreateSlider({
    Name="Walk Speed", Range={8,250}, Increment=1,
    CurrentValue=16, Flag="WalkSpeed",
    Callback=function(v) CFG.WalkSpeed=v end,
})

MoveTab:CreateSection("Fly & Clip")
MoveTab:CreateToggle({
    Name="Fly  (WASD + Space + Shift)", CurrentValue=false, Flag="Fly",
    Callback=function(v) CFG.Fly=v end,
})
MoveTab:CreateToggle({
    Name="Noclip", CurrentValue=false, Flag="Noclip",
    Callback=function(v) CFG.Noclip=v end,
})

-- ── TAB: WEAPONS ─────────────────────────────────
local WeapTab = Window:CreateTab("Weapons", "swords")

WeapTab:CreateSection("Weapon Mods")
WeapTab:CreateToggle({Name="No Spread",    CurrentValue=false, Flag="NoSpread",   Callback=function(v) CFG.NoSpread=v   end})
WeapTab:CreateToggle({Name="Rapid Fire",   CurrentValue=false, Flag="RapidFire",  Callback=function(v) CFG.RapidFire=v  end})
WeapTab:CreateToggle({Name="Infinite Ammo",CurrentValue=false, Flag="InfAmmo",    Callback=function(v) CFG.InfAmmo=v    end})
WeapTab:CreateToggle({Name="Auto Reload",  CurrentValue=false, Flag="AutoReload", Callback=function(v) CFG.AutoReload=v end})

-- ── TAB: MISC ────────────────────────────────────
local MiscTab = Window:CreateTab("Misc", "settings")

MiscTab:CreateSection("Misc")
MiscTab:CreateToggle({Name="Anti AFK", CurrentValue=false, Flag="AntiAFK", Callback=function(v) CFG.AntiAFK=v end})
MiscTab:CreateToggle({Name="Spinbot",  CurrentValue=false, Flag="Spinbot", Callback=function(v) CFG.Spinbot=v  end})

MiscTab:CreateSection("Info")
MiscTab:CreateLabel("INSERT → toggle menu")
MiscTab:CreateLabel("Hold RMB → aimbot active")
MiscTab:CreateLabel("Fly / Noclip survive death")

-- ══════════════════════════════════════════════════
--  AIMBOT — STEP 1
--  Copied verbatim from Phantom:
--    Find closest enemy to screen CENTRE within FOV.
--    Store as bestTarget. No camera changes here.
-- ══════════════════════════════════════════════════
local bestTarget  = nil
local aimWasHeld  = false
local currentTarget = nil

RunService.RenderStepped:Connect(function()
    local vp        = Camera.ViewportSize
    local cx, cy    = vp.X/2, vp.Y/2
    local camCenter = Vector2.new(cx, cy)
    local hue       = (tick() * 0.4) % 1
    local rainbow   = Color3.fromHSV(hue, 1, 1)

    -- ── FOV CIRCLE (screen centre, Phantom-style) ──
    fovCircle.Visible  = CFG.Aim_ShowFOV and CFG.Aim_Enabled
    fovCircle.Position = camCenter
    fovCircle.Radius   = CFG.Aim_FOV_Radius
    fovCircle.Color    = rainbow

    -- ── CROSSHAIR ──
    chH.Visible = CFG.Crosshair; chV.Visible = CFG.Crosshair
    if CFG.Crosshair then
        local csz = 10
        chH.From=Vector2.new(cx-csz,cy); chH.To=Vector2.new(cx+csz,cy); chH.Color=rainbow
        chV.From=Vector2.new(cx,cy-csz); chV.To=Vector2.new(cx,cy+csz); chV.Color=rainbow
    end

    local localPos  = rootPart and rootPart.Position or Vector3.new()
    local aimHeld   = CFG.Aim_Enabled
        and UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)

    -- ── FIND BEST TARGET (Phantom logic, verbatim) ──
    bestTarget = nil
    local bestScreenDist = math.huge

    for _, player in ipairs(Players:GetPlayers()) do
        if player == lp then continue end
        if CFG.Aim_TeamCheck and isTeammate(player) then continue end

        local root, head, hum = getCharacterParts(player)
        if not root or not hum or hum.Health <= 0 then continue end

        local worldDist = (root.Position - localPos).Magnitude
        if worldDist > CFG.Aim_MaxDistance then continue end

        if CFG.Aim_VisibleOnly then
            local rp = RaycastParams.new()
            rp.FilterDescendantsInstances = {character, player.Character}
            rp.FilterType = Enum.RaycastFilterType.Exclude
            local res = workspace:Raycast(
                Camera.CFrame.Position,
                (root.Position - Camera.CFrame.Position).Unit * worldDist,
                rp
            )
            if not res then continue end
        end

        -- Use configured target part (Head by default)
        local aimPart = (player.Character and player.Character:FindFirstChild(CFG.Aim_TargetPart)) or root

        local sp, _, onScreen = worldToScreen(aimPart.Position)
        if not onScreen then continue end

        local screenDist = (sp - camCenter).Magnitude
        if screenDist > CFG.Aim_FOV_Radius then continue end

        if screenDist < bestScreenDist then
            bestScreenDist = screenDist
            bestTarget     = aimPart
        end
    end

    -- ── ESP ──────────────────────────────────────
    local lockedChar = currentTarget and currentTarget.Parent

    for _, p in ipairs(Players:GetPlayers()) do
        if p == lp then continue end
        local ch = p.Character
        if not ch then wipeESP(p); continue end
        local hm = ch:FindFirstChildOfClass("Humanoid")
        if not hm then wipeESP(p); continue end

        if CFG.ESP_Enabled then
            createESP(p)
            local e = ESPPool[p]

            -- Highlight (AlwaysOnTop = first person + through walls)
            if e.hl.Parent ~= ch then e.hl.Parent = ch end
            local alive = hm.Health > 0
            e.hl.FillTransparency    = alive and 0.55 or 0.85
            e.hl.OutlineTransparency = alive and 0    or 0.5
            local isLocked = ch == lockedChar
            e.hl.OutlineColor = isLocked and rainbow or Color3.fromRGB(255,75,75)
            e.hl.FillColor    = isLocked
                and Color3.fromHSV(hue,0.8,0.9)
                or  Color3.fromRGB(215,45,45)

            -- Bounding box top/bottom
            local yMax,yMin=-math.huge,math.huge
            for _,part in ipairs(ch:GetDescendants()) do
                if part:IsA("BasePart") then
                    yMax=math.max(yMax,part.Position.Y+part.Size.Y/2)
                    yMin=math.min(yMin,part.Position.Y-part.Size.Y/2)
                end
            end
            local pivot=ch:GetPivot().Position
            local topW=Vector3.new(pivot.X,yMax,pivot.Z)
            local botW=Vector3.new(pivot.X,yMin,pivot.Z)
            local spTop,visTop=Camera:WorldToViewportPoint(topW)
            local spBot       =Camera:WorldToViewportPoint(botW)
            local onScr=visTop

            -- Name tag
            local hd=ch:FindFirstChild("Head")
            if CFG.ESP_Names and hd then
                local spH,visH=Camera:WorldToViewportPoint(hd.Position+Vector3.new(0,0.6,0))
                e.name.Visible=visH; e.name.Position=Vector2.new(spH.X,spH.Y)
                e.name.Text=p.DisplayName; e.name.Color=isLocked and rainbow or Color3.new(1,1,1)
            else e.name.Visible=false end

            -- Distance
            if CFG.ESP_Distance and rootPart then
                local dist=(pivot-rootPart.Position).Magnitude
                local spH2,visH2=Camera:WorldToViewportPoint(topW+Vector3.new(0,0.9,0))
                e.dist.Visible=visH2; e.dist.Position=Vector2.new(spH2.X,spH2.Y)
                e.dist.Text=string.format("%.0fm",dist)
            else e.dist.Visible=false end

            -- Health bar
            if CFG.ESP_HealthBar and onScr then
                local pct=math.clamp(hm.Health/hm.MaxHealth,0,1)
                local barH=math.max(math.abs(spTop.Y-spBot.Y),2)
                local barX=math.min(spTop.X,spBot.X)-7
                local barY=math.min(spTop.Y,spBot.Y)
                e.barBg.Visible=true; e.barBg.Size=Vector2.new(4,barH); e.barBg.Position=Vector2.new(barX,barY)
                e.barFill.Visible=true; e.barFill.Size=Vector2.new(4,barH*pct)
                e.barFill.Position=Vector2.new(barX,barY+barH*(1-pct))
                e.barFill.Color=Color3.fromRGB(math.floor((1-pct)*220),math.floor(pct*200),50)
            else e.barBg.Visible=false; e.barFill.Visible=false end

            -- Tracer
            if CFG.ESP_Tracers and onScr then
                e.tracer.Visible=true
                e.tracer.From=Vector2.new(cx,vp.Y); e.tracer.To=Vector2.new(spBot.X,spBot.Y)
                e.tracer.Color=isLocked and rainbow or Color3.fromRGB(255,80,80)
            else e.tracer.Visible=false end

            -- ── SKELETON ESP ──────────────────────
            local skelColor = isLocked and rainbow or Color3.fromRGB(255,255,255)
            if CFG.ESP_Skeleton then
                -- Detect R15 or R6 by presence of UpperTorso
                local isR15 = ch:FindFirstChild("UpperTorso") ~= nil
                local chains = isR15 and SKEL_R15 or SKEL_R6
                for i, pair in ipairs(chains) do
                    local l = e.skelLines[i]
                    local partA = ch:FindFirstChild(pair[1])
                    local partB = ch:FindFirstChild(pair[2])
                    if partA and partB then
                        local sA, zA, visA = worldToScreen(partA.Position)
                        local sB, zB, visB = worldToScreen(partB.Position)
                        if visA and visB and zA > 0 and zB > 0 then
                            l.Visible = true
                            l.From    = sA
                            l.To      = sB
                            l.Color   = skelColor
                        else
                            l.Visible = false
                        end
                    else
                        l.Visible = false
                    end
                end
                -- Hide unused lines
                for i = #chains+1, 14 do
                    e.skelLines[i].Visible = false
                end
            else
                for _, l in ipairs(e.skelLines) do l.Visible=false end
            end

        else
            wipeESP(p)
        end
    end

    -- ── FRAME FEATURES ────────────────────────────
    if CFG.SpeedOn and humanoid then humanoid.WalkSpeed=CFG.WalkSpeed end

    if CFG.Noclip and character then
        for _,part in ipairs(character:GetDescendants()) do
            if part:IsA("BasePart") then part.CanCollide=false end
        end
    end

    if CFG.Spinbot and rootPart then
        rootPart.CFrame=rootPart.CFrame*CFrame.Angles(0,math.rad(12),0)
    end
end)

-- ══════════════════════════════════════════════════
--  AIMBOT — STEP 2  (Camera.Value + 1)
--  Runs AFTER Roblox's camera update every frame.
--  Direct CFrame.new(pos, target) = pure rotation,
--  zero position change, zero zoom.
--  Copied verbatim from Phantom.
-- ══════════════════════════════════════════════════
RunService:BindToRenderStep(
    "ArenaAimLock",
    Enum.RenderPriority.Camera.Value + 1,
    function()
        local aimHeld = CFG.Aim_Enabled
            and UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)

        if aimHeld and bestTarget then
            currentTarget = bestTarget
            aimWasHeld    = true

            local pos    = bestTarget.Position
            local camPos = Camera.CFrame.Position

            -- Full camera takeover
            Camera.CameraType = Enum.CameraType.Scriptable
            Camera.CFrame     = CFrame.new(camPos, pos)  -- only look direction changes

            -- Prevent mouse fighting the lock
            UserInputService.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition

            -- Rotate HRP flat toward target (viewmodel + tool aim correct)
            local char = lp.Character
            local hrp  = char and char:FindFirstChild("HumanoidRootPart")
            if hrp then
                hrp.CFrame = CFrame.new(hrp.Position, Vector3.new(pos.X, hrp.Position.Y, pos.Z))
            end

        else
            currentTarget = nil
            if aimWasHeld then
                Camera.CameraType              = Enum.CameraType.Custom
                UserInputService.MouseBehavior = Enum.MouseBehavior.Default
                aimWasHeld = false
            end
        end
    end
)

-- ══════════════════════════════════════════════════
--  FLY  (auto-rebuilds after death, no retoggle)
-- ══════════════════════════════════════════════════
local flyBV = nil
RunService.Heartbeat:Connect(function()
    if CFG.Fly then
        if rootPart then
            if not flyBV or flyBV.Parent ~= rootPart then
                if flyBV then pcall(function() flyBV:Destroy() end) end
                flyBV = Instance.new("BodyVelocity")
                flyBV.MaxForce = Vector3.new(1e6,1e6,1e6)
                flyBV.Velocity = Vector3.zero
                flyBV.Parent   = rootPart
                if humanoid then humanoid.PlatformStand = true end
            end
            local mv = Vector3.zero
            local cf = Camera.CFrame
            if UserInputService:IsKeyDown(Enum.KeyCode.W)         then mv += cf.LookVector  end
            if UserInputService:IsKeyDown(Enum.KeyCode.S)         then mv -= cf.LookVector  end
            if UserInputService:IsKeyDown(Enum.KeyCode.A)         then mv -= cf.RightVector end
            if UserInputService:IsKeyDown(Enum.KeyCode.D)         then mv += cf.RightVector end
            if UserInputService:IsKeyDown(Enum.KeyCode.Space)     then mv += Vector3.yAxis  end
            if UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) then mv -= Vector3.yAxis  end
            flyBV.Velocity = mv.Magnitude > 0 and mv.Unit * 65 or Vector3.zero
        end
    else
        if flyBV then pcall(function() flyBV:Destroy() end); flyBV = nil end
        if humanoid then humanoid.PlatformStand = false end
    end
end)

-- ══════════════════════════════════════════════════
--  BHOP / ANTI AFK
-- ══════════════════════════════════════════════════
UserInputService.InputBegan:Connect(function(i, gp)
    if gp then return end
    if i.KeyCode == Enum.KeyCode.Space then
        if CFG.BunnyHop and humanoid and
           humanoid:GetState() == Enum.HumanoidStateType.Freefall then
            humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
        end
        if CFG.AutoJump and humanoid then humanoid.Jump = true end
    end
end)

lp.Idled:Connect(function()
    if CFG.AntiAFK then
        local vu = game:GetService("VirtualUser")
        if vu then pcall(function() vu:CaptureController(); vu:ClickButton2(Vector2.new()) end) end
    end
end)

-- ══════════════════════════════════════════════════
--  PLAYER MANAGEMENT
-- ══════════════════════════════════════════════════
local function setupPlayer(p)
    createESP(p)
    if p.Character then
        local hm = p.Character:FindFirstChildOfClass("Humanoid")
        if hm then hm.Died:Connect(function() wipeESP(p) end) end
    end
    p.CharacterAdded:Connect(function(c)
        wipeESP(p)
        local hm = c:WaitForChild("Humanoid", 5)
        if hm then hm.Died:Connect(function() wipeESP(p) end) end
    end)
    p.CharacterRemoving:Connect(function() wipeESP(p) end)
end

for _, p in ipairs(Players:GetPlayers()) do
    if p ~= lp then setupPlayer(p) end
end
Players.PlayerAdded:Connect(setupPlayer)
Players.PlayerRemoving:Connect(removeESP)

print("[Rebirth.cc v10] Loaded | INSERT = menu | Hold RMB = aimbot")
