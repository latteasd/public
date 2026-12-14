--[[
 ════════════════════════════════════════════════════════════════════════
  AURORA · steal an egg — full-auto farm
  place 107778070777162 · network paths verified against PlaceVersion 447
  movement: walk (safe) · humtween (self-degrades on rollback) · no anchors
  hotkeys: F2 pause · F3 cycle move mode · F4 hide panel · F5 server hop
 ════════════════════════════════════════════════════════════════════════
]]

local Players      = game:GetService("Players")
local RS           = game:GetService("ReplicatedStorage")
local RunService   = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Pathfinding  = game:GetService("PathfindingService")
local Teleport     = game:GetService("TeleportService")
local UIS          = game:GetService("UserInputService")
local VirtualUser  = game:GetService("VirtualUser")
local HttpService  = game:GetService("HttpService")

local Player   = Players.LocalPlayer
local PLACE_ID = 107778070777162

-- ── re-execution guard ────────────────────────────────────────────────
local G = (getgenv and getgenv()) or _G
if G.AURORA_STOP then pcall(G.AURORA_STOP) end

-- ── config ────────────────────────────────────────────────────────────
local Config = {
    -- targeting
    Area = "ALL",
    PickOrder = "earning",     -- earning | rarest | nearest
    PreferMutated = false,
    GrabDropped = true,
    RespectGuardSpeed = true,
    SpeedSafety = 0.85,
    PreferBest = true,
    MinEggRate = 0,
    ChainGrab = 5,
    AutoServerHop = false,
    HopInterval = 45,
    PauseWhenFull = true,
    TrainWhenIdle = true,

    -- defense
    AntiHit = true,
    AntiRagdoll = true,

    -- travel
    GlideSpeed = 120,
    GlideHeight = 14,

    -- player
    Noclip = false,
    InfiniteJump = false,
    CtrlGlide = false,

    -- visuals
    EggESP = false,
    PlayerESP = false,
    Fullbright = false,

    -- economy
    MoneyReserve = "0",
    ClaimRewards = true,
    AutoUpgradeBase = true,
    AutoTrails = false,
    KeepMutated = true,

    -- base pipeline
    AutoPlace = true,
    AutoHatch = true,
    AutoEquip = true,
    AutoSell = false,          -- AskSale unverified, off by default
    KeepAbove = 0,
    KeepExtra = 0,
    TendEvery = 3,

    -- speed / upgrades
    RideTreadmill = true,
    TreadmillSeconds = 20,
    MinSpeedToSteal = 1.15,
    CollectFirst = true,
    UpgradeTreadmill = true,
    MaxTreadmillPrice = 0,

    -- movement
    MoveMode = "humtween",
    MoveFallback = "walk",     -- never resolves back to humtween
    HumTweenSpeed = 0,
    HumTweenSpeedMul = 2.0,
    HumTweenStep = 18,
    StealViaRemote = true,

    -- misc
    ShowUI = true,
    UIDraggable = true,
    SurviveTeleport = true,
    SourceUrl = nil,
    AntiAFK = true,
    PerfMode = false,
    FpsBoost = false,
}

local PRESETS = {
    safe     = { MoveMode = "walk",     ChainGrab = 3 },
    balanced = { MoveMode = "humtween", HumTweenSpeedMul = 2.0, ChainGrab = 5 },
    fast     = { MoveMode = "humtween", HumTweenSpeed = 450,    ChainGrab = 8 },
}

local userCfg = (type(G.EggConfig) == "table") and G.EggConfig or {}
local presetName = tostring(userCfg.Preset or "balanced")
for k, v in pairs(PRESETS[presetName] or PRESETS.balanced) do Config[k] = v end
for k, v in pairs(userCfg) do if k ~= "Preset" then Config[k] = v end end
if Config.MoveFallback == "humtween" then Config.MoveFallback = "walk" end

-- ── guard speeds per area (walkspeed gates entry) ─────────────────────
local AREA_GUARD = {
    Forest = 16, Lake = 35, Desert = 62, Jungle = 82, Snow = 98,
    Volcano = 113, ["Abyss Ocean"] = 130, Prehistoric = 152,
    Cosmic = 200, ["Cherry Blossom"] = 222, ["Titan Temple"] = 229.5,
}
local AREA_ORDER = {}
for name in pairs(AREA_GUARD) do AREA_ORDER[#AREA_ORDER + 1] = name end
table.sort(AREA_ORDER, function(a, b) return AREA_GUARD[a] < AREA_GUARD[b] end)

-- ── theme ─────────────────────────────────────────────────────────────
local Theme = {
    bg      = Color3.fromRGB(16, 17, 22),
    panel   = Color3.fromRGB(24, 25, 33),
    raised  = Color3.fromRGB(32, 34, 44),
    line    = Color3.fromRGB(52, 55, 70),
    text    = Color3.fromRGB(235, 236, 240),
    dim     = Color3.fromRGB(150, 152, 165),
    accentA = Color3.fromRGB(255, 196, 92),   -- yolk
    accentB = Color3.fromRGB(255, 122, 161),  -- shell pink
    ok      = Color3.fromRGB(126, 222, 158),
    warn    = Color3.fromRGB(255, 170, 80),
    err     = Color3.fromRGB(255, 107, 107),
}

-- ── state ─────────────────────────────────────────────────────────────
local running   = false
local paused    = false
local stopping  = false
local state     = "IDLE"
local stats     = { eggs = 0, value = 0, trips = 0, startedAt = 0 }
local logLines  = {}
local carriedUid        -- declared here: movement heartbeat reads it (anti-hit gate)
local placedUids = {}   -- uid -> true once deposited in pen
local pendingPets = {}  -- pet uids awaiting equip
local emptyCycles = 0
local lastHopAt  = 0
local lastTrainAt = 0
local placeFails = 0

-- ── small utils ───────────────────────────────────────────────────────
local function fmt(n)
    n = tonumber(n) or 0
    local a = math.abs(n)
    if a >= 1e15 then return string.format("%.2fq", n / 1e15) end
    if a >= 1e12 then return string.format("%.2ft", n / 1e12) end
    if a >= 1e9  then return string.format("%.2fb", n / 1e9)  end
    if a >= 1e6  then return string.format("%.2fm", n / 1e6)  end
    if a >= 1e3  then return string.format("%.1fk", n / 1e3)  end
    return string.format("%.0f", n)
end

local function parseAmount(v)
    if type(v) == "number" then return v end
    if type(v) ~= "string" then return 0 end
    local num, suffix = v:match("^([%d%.]+)%s*([kKmMbBtTqQ]?)")
    if not num then return 0 end
    local mult = ({ k = 1e3, m = 1e6, b = 1e9, t = 1e12, q = 1e15 })[(suffix:lower() or "")] or 1
    return tonumber(num, 10) * mult
end

local function toVec3(v)
    if typeof(v) == "Vector3" then return v end
    if typeof(v) == "CFrame" then return v.Position end
    if type(v) == "table" then
        local x = v.X or v.x
        local y = v.Y or v.y
        local z = v.Z or v.z
        if x and y and z then return Vector3.new(tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0) end
        if v.Position then return toVec3(v.Position) end
    end
    return nil
end

local function sanitize(v, depth)
    depth = depth or 0
    if depth > 4 then return "<deep>" end
    local t = typeof(v)
    if t == "Vector3" then return { X = v.X, Y = v.Y, Z = v.Z } end
    if t == "CFrame" then return { pos = sanitize(v.Position, depth + 1) } end
    if t == "table" then
        local out, n = {}, 0
        for k, val in pairs(v) do
            n = n + 1
            if n > 40 then out["__more"] = "truncated"; break end
            out[tostring(k)] = sanitize(val, depth + 1)
        end
        return out
    end
    if t == "function" or t == "userdata" or t == "thread" then return "<" .. t .. ">" end
    return v
end

local function pick(tbl, keys)
    if type(tbl) ~= "table" then return nil end
    for _, k in ipairs(keys) do
        local v = tbl[k]
        if v ~= nil then return v end
    end
    return nil
end

-- ── logging ───────────────────────────────────────────────────────────
local LEVEL_COLOR = {
    info = Theme.text, ok = Theme.ok, warn = Theme.warn,
    err = Theme.err, sys = Theme.dim,
}
local function Log(msg, level)
    level = level or "info"
    local line = string.format("[%s] %s", os.date("%H:%M:%S"), tostring(msg))
    logLines[#logLines + 1] = { text = line, level = level, color = LEVEL_COLOR[level] or Theme.text }
    if #logLines > 120 then table.remove(logLines, 1) end
    if G.AURORA_APPEND_LOG then G.AURORA_APPEND_LOG(line, LEVEL_COLOR[level] or Theme.text) end
end

-- ── remote layer ──────────────────────────────────────────────────────
local remoteCache = {}

local function netRoot()
    local pk = RS:FindFirstChild("Packages")
    if pk then
        local n = pk:FindFirstChild("Networking")
        if n then return n end
    end
    return RS:FindFirstChild("Network")
end

local function resolveRemote(parts)
    local root = netRoot()
    if not root then return nil end
    local slash = table.concat(parts, "/")
    local direct = root:FindFirstChild(slash)
    if direct and (direct:IsA("RemoteFunction") or direct:IsA("RemoteEvent")) then return direct end
    local node, ok = root, true
    for _, p in ipairs(parts) do
        node = node:FindFirstChild(p)
        if not node then ok = false; break end
    end
    if ok and node and (node:IsA("RemoteFunction") or node:IsA("RemoteEvent")) then return node end
    -- deep scan: match leaf name, prefer ancestry containing the category
    local best, bestScore = nil, -1
    for _, d in ipairs(root:GetDescendants()) do
        if d.Name == parts[#parts] and (d:IsA("RemoteFunction") or d:IsA("RemoteEvent")) then
            local score = 0
            local node2 = d.Parent
            while node2 do
                if node2.Name == parts[2] then score = score + 2 end
                node2 = node2.Parent
            end
            if score > bestScore then best, bestScore = d, score end
        end
    end
    return best
end

local function remote(path)
    if remoteCache[path] ~= nil then
        if remoteCache[path] == false then
            remoteCache[path] = resolveRemote(path) or false
        end
        return remoteCache[path] or nil
    end
    local parts = {}
    for seg in path:gmatch("[^/]+") do parts[#parts + 1] = seg end
    local r = resolveRemote(parts)
    remoteCache[path] = r or false
    return r
end

local lastInvoke = 0
local function invoke(path, args)
    local rem = remote(path)
    if not rem then return nil, "remote missing: " .. path end
    local gap = 0.05 + math.random() * 0.09      -- human-ish spacing
    local now = os.clock()
    if now - lastInvoke < gap then task.wait(gap - (now - lastInvoke)) end
    lastInvoke = os.clock()
    local ok, res = pcall(function()
        return rem:InvokeServer(table.unpack(args or {}))
    end)
    if not ok then
        Log(path .. " failed: " .. tostring(res), "err")
        return nil, res
    end
    return res
end

-- ── data layer ────────────────────────────────────────────────────────
local eggDataCache

local function eggData()
    if eggDataCache ~= nil then return eggDataCache end
    local holder = RS:FindFirstChild("Data") or RS:FindFirstChild("Directory")
    if not holder then eggDataCache = false; return false end
    local mod = holder:FindFirstChild("Eggs") or holder:FindFirstChild("Egg")
    if not mod then eggDataCache = false; return false end
    if mod:IsA("ModuleScript") then
        local ok, data = pcall(require, mod)
        eggDataCache = (ok and type(data) == "table") and data or false
    else
        eggDataCache = false
    end
    return eggDataCache
end

local RATE_KEYS = { "EarningRate", "MoneyPerSecond", "Income", "Rate", "Earnings", "PerSecond", "MoneyRate" }

local rateMemo = {}
local function rateFor(categoryId, depth)
    if not categoryId then return nil end
    local key = tostring(categoryId):lower()
    if rateMemo[key] ~= nil then
        return (rateMemo[key] ~= false) and rateMemo[key] or nil
    end
    local data = eggData()
    if not data or (depth or 0) > 5 then return nil end
    local function walk(node, d)
        if type(node) ~= "table" or d > 5 then return nil end
        for k, v in pairs(node) do
            if type(k) == "string" and k:lower() == key then
                if type(v) == "number" then return v end
                if type(v) == "table" then
                    for _, rk in ipairs(RATE_KEYS) do
                        if type(v[rk]) == "number" then return v[rk] end
                    end
                end
            end
        end
        for _, v in pairs(node) do
            if type(v) == "table" then
                local found = walk(v, d + 1)
                if found then return found end
            end
        end
        return nil
    end
    local r = walk(data, 0)
    rateMemo[key] = r or false
    return r
end

local mutModule
local function mutations()
    if mutModule ~= nil then return mutModule or nil end
    for _, path in ipairs({ { "Shared", "Modules", "Mutations" }, { "Library", "Modules", "Mutations" } }) do
        local node = RS
        for _, seg in ipairs(path) do
            node = node and node:FindFirstChild(seg)
        end
        if node and node:IsA("ModuleScript") then
            local ok, m = pcall(require, node)
            if ok and type(m) == "table" then mutModule = m; return m end
        end
    end
    mutModule = false
    return nil
end

local function mutationMult(record)
    local m = mutations()
    if not m then return 1 end
    local list = pick(record, { "Mutations", "MutationList", "Mutation" }) or record
    local fn = m.EarningsFor or m.GetTotalMutationsEarningMulti
    if type(fn) ~= "function" then return 1 end
    local ok, res = pcall(fn, list)
    if ok and type(res) == "number" and res > 0 then return res end
    if type(record) == "table" then
        ok, res = pcall(fn, record)
        if ok and type(res) == "number" and res > 0 then return res end
    end
    return 1
end

-- egg record: uid / category / scale / area / mutations / position
local function parseEgg(rec)
    if type(rec) ~= "table" then return nil end
    local uid = pick(rec, { "Uid", "UUID", "uuid", "Id", "GUID", "Guid" })
    if uid == nil then return nil end
    local category = pick(rec, { "Category", "EggId", "Egg", "Type", "Name" })
    local scale = tonumber(pick(rec, { "Scale", "Size", "Weight", "Multiplier" })) or 1
    local area = pick(rec, { "Area", "Zone", "Biome", "Region" }) or "Forest"
    local pos = toVec3(pick(rec, { "Pos", "Position", "CFrame", "Location" }))
    local directRate = tonumber(pick(rec, RATE_KEYS))
    local rate = directRate or rateFor(category)
    local muts = pick(rec, { "Mutations", "MutationList", "Mutation" })
    local mult = mutationMult(rec)
    local value = (rate or 0) * (scale ^ 1.85) * mult
    return {
        uid = tostring(uid),
        raw = rec,
        category = tostring(category or "unknown"),
        scale = scale,
        area = tostring(area),
        pos = pos,
        rate = rate,
        mult = mult,
        value = value,
        mutations = muts,
        ready = pick(rec, { "IsReadyToHatch", "ReadyToHatch", "HatchReady" }) == true,
    }
end

local function snapshot()
    local res = invoke("RF/EggWorld/AskFieldEggSnapshot")
    if type(res) ~= "table" then return {} end
    local list = pick(res, { "Eggs", "List", "Data", "Snapshot", "Field" }) or res
    if type(list) ~= "table" then return {} end
    local out = {}
    for _, rec in ipairs(list) do
        local egg = parseEgg(rec)
        if egg then out[#out + 1] = egg end
    end
    if #out == 0 then
        for _, rec in pairs(list) do
            local egg = parseEgg(rec)
            if egg then out[#out + 1] = egg end
        end
    end
    return out
end

_G.EggDebugSnapshot = function()
    local eggs = snapshot()
    Log("snapshot: " .. # eggs .. " eggs", "sys")
    if eggs[1] then
        Log("sample: " .. HttpService:JSONEncode(sanitize(eggs[1].raw)), "sys")
        local known = 0
        for _, e in ipairs(eggs) do if e.rate then known = known + 1 end end
        Log(string.format("rates resolved: %d/%d", known, #eggs), known == #eggs and "ok" or "warn")
    end
    return eggs
end

-- ── area helpers ──────────────────────────────────────────────────────
local function guardFor(area)
    if AREA_GUARD[area] then return AREA_GUARD[area] end
    for name, sp in pairs(AREA_GUARD) do
        if area:lower():find(name:lower(), 1, true) then return sp end
    end
    return nil
end

local function areaAllowed(area)
    if Config.Area == "ALL" then return true end
    if type(Config.Area) == "table" then
        for _, a in ipairs(Config.Area) do
            if tostring(a):lower() == area:lower() then return true end
        end
        return false
    end
    return tostring(Config.Area):lower() == area:lower()
end

-- ── workspace layer ───────────────────────────────────────────────────
local plotCache

local function findPlot()
    if plotCache and plotCache.Parent then return plotCache end
    plotCache = nil
    local markers = {}
    for _, d in ipairs(workspace:GetDescendants()) do
        if d.Name == "CenterPoint" or d.Name == "TreadmillBottom" or d.Name == "PetArea" then
            markers[#markers + 1] = d
        end
    end
    local best, bestScore = nil, -1
    for _, m in ipairs(markers) do
        local node, score = m, 0
        while node and node ~= workspace do
            if node:IsA("Model") then
                local owner = node:GetAttribute("Owner") or node:GetAttribute("OwnerUserId")
                if owner and (tostring(owner) == Player.Name or tostring(owner) == tostring(Player.UserId)) then
                    score = score + 10
                end
                if node.Name:lower():find(Player.Name:lower(), 1, true) then score = score + 8 end
            end
            node = node.Parent
        end
        if score > bestScore then best, bestScore = m, score end
    end
    if not best then return nil end
    local node = best
    while node and node ~= workspace and not node:IsA("Model") do node = node.Parent end
    plotCache = (node and node ~= workspace) and node or nil
    return plotCache
end

local function plotPart(name)
    local plot = findPlot()
    if not plot then return nil end
    local found
    for _, d in ipairs(plot:GetDescendants()) do
        if d.Name == name and (d:IsA("BasePart") or d:IsA("Folder")) then found = d; break end
    end
    if not found then return nil end
    if found:IsA("BasePart") then return found end
    local part
    for _, d in ipairs(found:GetDescendants()) do
        if d:IsA("BasePart") then part = d; break end
    end
    return part or found
end

local function petAreaPos()
    local pa = plotPart("PetArea")
    if not pa then return nil end
    if pa:IsA("BasePart") then return pa.Position, pa.Size end
    return pa:GetPivot().Position, Vector3.new(10, 6, 10)
end

local eggFolders

local function eggContainer()
    if eggFolders then
        for i = #eggFolders, 1, -1 do
            if not eggFolders[i].Parent then table.remove(eggFolders, i) end
        end
        if #eggFolders > 0 then return eggFolders end
        eggFolders = nil
    end
    local names = { "EggWorld", "FieldEggs", "Field", "Eggs", "EggSpawns" }
    local found = {}
    for _, n in ipairs(names) do
        for _, d in ipairs(workspace:GetChildren()) do
            if d.Name == n then found[#found + 1] = d end
        end
        if #found > 0 then break end
    end
    if #found == 0 then
        for _, d in ipairs(workspace:GetChildren()) do
            if d:IsA("Folder") and d:GetAttribute("EggWorld") then found[#found + 1] = d end
        end
    end
    eggFolders = found
    return found
end

local function findEggModel(uid, pos)
    local folders = eggContainer()
    if #folders == 0 then return nil end
    local uidStr = tostring(uid)
    local nearest, nearestD = nil, math.huge
    for _, folder in ipairs(folders) do
        for _, d in ipairs(folder:GetDescendants()) do
            if d:IsA("Model") or d:IsA("BasePart") then
                local a = d:GetAttribute("Uid") or d:GetAttribute("UUID") or d:GetAttribute("Id")
                if a and tostring(a) == uidStr then return d end
                if pos then
                    local p = d:IsA("Model") and d:GetPivot().Position or d.Position
                    local dist = (p - pos).Magnitude
                    if dist < nearestD then nearest, nearestD = d, dist end
                end
            end
        end
    end
    if nearest and nearestD < 8 then return nearest end
    return nil
end

local function promptFor(model)
    if not model then return nil end
    local p = model:FindFirstChildWhichIsA("ProximityPrompt", true)
    if p then return p end
    local folders = eggContainer()
    local best, bestD = nil, 9
    local origin = model:IsA("Model") and model:GetPivot().Position or model.Position
    for _, folder in ipairs(folders) do
        for _, d in ipairs(folder:GetDescendants()) do
            if d:IsA("ProximityPrompt") then
                local dist = (d.WorldPosition - origin).Magnitude
                if dist < bestD then best, bestD = d, dist end
            end
        end
    end
    return best
end

-- ── character layer ───────────────────────────────────────────────────
local origWalkSpeed, origJumpPower = nil, nil
local controlsMod

local function humanoid()
    local char = Player.Character
    return char and char:FindFirstChildOfClass("Humanoid")
end

local function hrp()
    local char = Player.Character
    return char and char:FindFirstChild("HumanoidRootPart")
end

local function getControls()
    if controlsMod then return controlsMod end
    local ok, pm = pcall(function()
        return require(Player:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule", 5))
    end)
    if ok and pm then
        local ok2, c = pcall(function() return pm:GetControls() end)
        if ok2 then controlsMod = c; return c end
    end
    return nil
end

local function disableControls()
    local c = getControls()
    if c then pcall(function() c:Disable() end) end
end

local function enableControls()
    local c = getControls()
    if c then pcall(function() c:Enable() end) end
end

local function snapshotCharacter()
    local hum = humanoid()
    if hum then
        origWalkSpeed = origWalkSpeed or hum.WalkSpeed
        origJumpPower = origJumpPower or hum.JumpPower
    end
end

local function restoreCharacter()
    local hum = humanoid()
    if hum then
        if origWalkSpeed then pcall(function() hum.WalkSpeed = origWalkSpeed end) end
        if origJumpPower then pcall(function() hum.JumpPower = origJumpPower end) end
        pcall(function() hum.AutoRotate = true end)
    end
    local root = hrp()
    if root then pcall(function() root.Anchored = false end) end
    enableControls()
end

-- humanoid swap: drops whatever state the game's detection holds on the old rig
local function swapHumanoid()
    local hum = humanoid()
    if not hum then return nil end
    snapshotCharacter()
    local ok, clone = pcall(function() return hum:Clone() end)
    if not ok or not clone then return hum end
    clone.Name = hum.Name
    clone.WalkSpeed = 0
    clone.JumpPower = origJumpPower or hum.JumpPower
    clone.AutoRotate = false
    local ok2 = pcall(function()
        clone.Parent = hum.Parent
        hum:Destroy()
    end)
    if not ok2 then pcall(function() clone:Destroy() end); return hum end
    Log("rig swapped — old detection links dropped", "sys")
    return clone
end

-- ── movement engine ───────────────────────────────────────────────────
local Move = {
    mode      = Config.MoveMode,
    fallback  = Config.MoveFallback,
    mult      = Config.HumTweenSpeedMul,
    strikes   = 0,
    degraded  = false,
    swapped   = false,
    lastWrite = nil,
}

local MOVEMENT_EPS   = 3.5     -- studs of server displacement before a strike
local STRIKE_LIMIT   = 3       -- strikes before permanent fallback
local MIN_MULT       = 1.15
local BLOCK_TIMEOUT  = 3.0     -- no progress seconds → pathfind
local REACH_DIST     = 4.0

local function effSpeed()
    local hum = humanoid()
    local base = origWalkSpeed or (hum and hum.WalkSpeed) or 16
    if Config.HumTweenSpeed > 0 then return Config.HumTweenSpeed end
    return base * Move.mult
end

local function groundInfo(pos)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local char = Player.Character
    params.FilterDescendantsInstances = char and { char } or {}
    local hit = workspace:Raycast(pos + Vector3.new(0, 12, 0), Vector3.new(0, -60, 0), params)
    if hit then return hit.Position.Y end
    return nil
end

local function footOffset()
    local root = hrp()
    if not root then return 3 end
    local gy = groundInfo(root.Position)
    if gy then return root.Position.Y - gy end
    return 3
end

local function registerStrike(reason)
    Move.strikes = Move.strikes + 1
    Log(string.format("rollback detected (%s) · strike %d/%d", reason, Move.strikes, STRIKE_LIMIT), "warn")
    Move.mult = math.max(MIN_MULT, Move.mult * 0.7)
    if Move.mult <= MIN_MULT + 0.01 or Move.strikes >= STRIKE_LIMIT then
        if Move.mode ~= Move.fallback then
            Move.mode = Move.fallback
            Move.degraded = true
            local hum = humanoid()
            if hum and origWalkSpeed then pcall(function() hum.WalkSpeed = origWalkSpeed end) end
            Log("movement degraded to '" .. Move.fallback .. "' — humtween retired", "warn")
            if G.AURORA_REFRESH_UI then G.AURORA_REFRESH_UI() end
        end
    end
end

local function writeCFrame(cf)
    local root = hrp()
    if not root then return false end
    if Move.lastWrite then
        local seen = root.Position
        local drift = (seen - Move.lastWrite).Magnitude
        if drift > MOVEMENT_EPS then
            registerStrike(string.format("%.1f studs", drift))
        end
    end
    root.CFrame = cf
    pcall(function()
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
    end)
    Move.lastWrite = cf.Position
    return true
end

local function moveWait(target, timeout)
    local root, hum = hrp(), humanoid()
    if not root or not hum then return false end
    local deadline = os.clock() + (timeout or 12)
    local lastPos = root.Position
    local stagnant = 0
    while os.clock() < deadline do
        if stopping then return false end
        local flat = Vector3.new(root.Position.X, 0, root.Position.Z)
        local goal = Vector3.new(target.X, 0, target.Z)
        if (flat - goal).Magnitude <= REACH_DIST then return true end
        if Move.mode == "walk" then
            hum:MoveTo(target)
        end
        task.wait(0.1)
        local moved = (root.Position - lastPos).Magnitude
        if moved < 0.4 then
            stagnant = stagnant + 0.1
            if stagnant >= BLOCK_TIMEOUT then return false end
        else
            stagnant = 0
        end
        lastPos = root.Position
    end
    local flat = Vector3.new(root.Position.X, 0, root.Position.Z)
    local goal = Vector3.new(target.X, 0, target.Z)
    return (flat - goal).Magnitude <= REACH_DIST
end

local function pathFollow(target)
    local root, hum = hrp(), humanoid()
    if not root or not hum then return false end
    local path = Pathfinding:CreatePath({
        AgentRadius = 3, AgentHeight = 5,
        AgentCanJump = true, AgentCanClimb = false,
    })
    local ok = pcall(function() path:ComputeAsync(root.Position, target) end)
    if not ok or path.Status ~= Enum.PathStatus.Success then return false end
    local waypoints = path:GetWaypoints()
    for i = 2, math.min(#waypoints, 40) do
        if stopping then return false end
        local wp = waypoints[i]
        if wp.Action == Enum.PathWaypointAction.Jump and hum then hum.Jump = true end
        if not moveWait(wp.Position, 6) then
            if i < #waypoints then return false end
        end
    end
    local flat = Vector3.new(root.Position.X, 0, root.Position.Z)
    local goal = Vector3.new(target.X, 0, target.Z)
    return (flat - goal).Magnitude <= REACH_DIST * 2
end

local function walkTo(target, timeout)
    disableControls()
    if moveWait(target, timeout) then return true end
    if pathFollow(target) then
        return moveWait(target, 8)
    end
    return moveWait(target, 6)
end

local function humTweenTo(target, timeout)
    local root, hum = hrp(), humanoid()
    if not root or not hum then return false end
    if not Move.swapped then
        local newHum = swapHumanoid()
        Move.swapped = true
        hum = newHum or hum
    end
    pcall(function() hum.WalkSpeed = 0 end)
    local foff = footOffset()
    local speed = effSpeed()
    local deadline = os.clock() + (timeout or 20)
    local step = math.clamp(Config.HumTweenStep, 4, 40)
    local jitter = 0

    while os.clock() < deadline do
        if stopping then return false end
        root = hrp(); hum = humanoid()
        if not root or not hum then return false end
        if Move.mode ~= "humtween" then return walkTo(target, timeout) end

        local flatNow = Vector3.new(root.Position.X, 0, root.Position.Z)
        local flatGoal = Vector3.new(target.X, 0, target.Z)
        local dist = (flatGoal - flatNow).Magnitude
        if dist <= REACH_DIST then
            pcall(function() if origWalkSpeed then hum.WalkSpeed = origWalkSpeed end end)
            return true
        end

        local dir = (flatGoal - flatNow).Unit
        local legLen = math.min(step, dist)
        local nextFlat = flatNow + dir * legLen
        local gy = groundInfo(nextFlat)
        local y = gy and (gy + foff) or root.Position.Y
        local nextPos = Vector3.new(nextFlat.X, y, nextFlat.Z)

        local legTime = legLen / math.max(speed, 10)
        local frames = math.max(1, math.ceil(legTime / (1 / 60)))
        local wrote = false
        for f = 1, frames do
            if stopping or Move.mode ~= "humtween" then break end
            local alpha = f / frames
            local p = root.Position:Lerp(nextPos, math.min(alpha, 1))
            local cf = CFrame.lookAt(p, p + dir)
            if not writeCFrame(cf) then return false end
            wrote = true
            RunService.Heartbeat:Wait()
        end
        if not wrote then return false end

        jitter = jitter + 1
        if jitter % 4 == 0 then
            task.wait(math.random() * 0.07)   -- human cadence between legs
        end
    end
    local flatNow = Vector3.new(root.Position.X, 0, root.Position.Z)
    local flatGoal = Vector3.new(target.X, 0, target.Z)
    return (flatGoal - flatNow).Magnitude <= REACH_DIST * 1.5
end

local function glideTo(target, timeout)
    local root = hrp()
    if not root then return false end
    local deadline = os.clock() + (timeout or 25)
    local speed = math.max(Config.GlideSpeed, 30)
    local height = math.max(Config.GlideHeight, 4)
    while os.clock() < deadline do
        if stopping then return false end
        root = hrp()
        if not root then return false end
        if Move.mode ~= "glide" then return walkTo(target, timeout) end
        local flatNow = Vector3.new(root.Position.X, 0, root.Position.Z)
        local flatGoal = Vector3.new(target.X, 0, target.Z)
        local dist = (flatGoal - flatNow).Magnitude
        if dist <= REACH_DIST * 1.5 then return true end
        local dir = (flatGoal - flatNow).Unit
        local gy = groundInfo(flatNow)
        local wantedY = (gy or root.Position.Y) + height
        local dt = RunService.Heartbeat:Wait()
        local p = root.Position
        local advance = math.min(speed * dt, dist)
        local nextFlat = flatNow + dir * advance
        local y = p.Y + math.clamp(wantedY - p.Y, -speed * dt, speed * dt)
        local gy2 = groundInfo(nextFlat)
        if gy2 and y < gy2 + 3 then y = gy2 + 3 end
        local nextP = Vector3.new(nextFlat.X, y, nextFlat.Z)
        if not writeCFrame(CFrame.lookAt(nextP, nextP + dir)) then return false end
        if math.random() < 0.02 then task.wait(math.random() * 0.05) end
    end
    local flatNow = Vector3.new(root.Position.X, 0, root.Position.Z)
    local flatGoal = Vector3.new(target.X, 0, target.Z)
    return (flatGoal - flatNow).Magnitude <= REACH_DIST * 2
end

local function MoveTo(target, timeout)
    if not target then return false end
    timeout = timeout or 25
    local ok, res
    if Move.mode == "glide" and not Move.degraded then
        ok, res = pcall(glideTo, target, timeout)
        if ok and res then return true end
        if ok and not res then
            Log("glide inconclusive — retrying via walk", "warn")
            return walkTo(target, timeout)
        end
        registerStrike("glide engine error")
        return walkTo(target, timeout)
    end
    if Move.mode == "humtween" and not Move.degraded then
        ok, res = pcall(humTweenTo, target, timeout)
        if ok and res then return true end
        if ok and not res then
            Log("humtween inconclusive — retrying via walk", "warn")
            return walkTo(target, timeout)
        end
        registerStrike("engine error")
        return walkTo(target, timeout)
    end
    ok, res = pcall(walkTo, target, timeout)
    return ok and res or false
end

-- ── player defense / movement extras ──────────────────────────────────
local ctrlHeld = false
local threat = false
local threatAcc = 0

UIS.InputBegan:Connect(function(input, gpe)
    if gpe then return end
    if input.KeyCode == Enum.KeyCode.LeftControl or input.KeyCode == Enum.KeyCode.RightControl then
        ctrlHeld = true
    end
end)
UIS.InputEnded:Connect(function(input)
    if input.KeyCode == Enum.KeyCode.LeftControl or input.KeyCode == Enum.KeyCode.RightControl then
        ctrlHeld = false
    end
end)
UIS.JumpRequest:Connect(function()
    if Config.InfiniteJump then
        local hum = humanoid()
        if hum then pcall(function() hum:ChangeState(Enum.HumanoidStateType.Jumping) end) end
    end
end)

local function scanThreat()
    local char = Player.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not root then return false end
    local function hot(d)
        if not d:IsA("Model") or d == char then return false end
        local h = d:FindFirstChildOfClass("Humanoid")
        local hr = d:FindFirstChild("HumanoidRootPart")
        if h and hr and h.Health > 0 and h.WalkSpeed > 0
            and not Players:GetPlayerFromCharacter(d)
            and (hr.Position - root.Position).Magnitude < 12 then
            return true
        end
        return false
    end
    for _, d in ipairs(workspace:GetChildren()) do
        if hot(d) then return true end
        if d:IsA("Folder") or d:IsA("Model") then
            for _, c in ipairs(d:GetChildren()) do
                if hot(c) then return true end
            end
        end
    end
    return false
end

-- one heartbeat drives: anchor guard · anti-hit · anti-ragdoll · noclip · ctrl-glide
RunService.Heartbeat:Connect(function(dt)
    dt = math.min(dt or 0.016, 0.1)
    local char = Player.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChildOfClass("Humanoid")

    if running and root then
        if root.Anchored then pcall(function() root.Anchored = false end) end

        -- threat scan is throttled: full workspace walk 3×/s max
        threatAcc = threatAcc + dt
        if threatAcc >= 0.3 then
            threatAcc = 0
            threat = carriedUid ~= nil and scanThreat() or false
        end

        if Config.AntiHit and threat and root then
            pcall(function()
                root.AssemblyLinearVelocity = Vector3.zero
                root.AssemblyAngularVelocity = Vector3.zero
            end)
        end

        if Config.AntiRagdoll and hum then
            local st = hum:GetState()
            if st == Enum.HumanoidStateType.PlatformStanding
                or st == Enum.HumanoidStateType.Physics then
                pcall(function() hum:ChangeState(Enum.HumanoidStateType.GettingUp) end)
            end
        end
    end

    if Config.CtrlGlide and ctrlHeld and root and hum and hum.Health > 0 then
        local cam = workspace.CurrentCamera
        local look = cam.CFrame.LookVector
        local p = root.Position + look * Config.GlideSpeed * dt
        pcall(function()
            root.CFrame = CFrame.lookAt(p, p + look)
            root.AssemblyLinearVelocity = Vector3.zero
            root.AssemblyAngularVelocity = Vector3.zero
        end)
    end

    if Config.Noclip and char then
        for _, part in ipairs(char:GetDescendants()) do
            if part:IsA("BasePart") and part.CanCollide then
                part.CanCollide = false
            end
        end
    end
end)

-- ── carrying detection ────────────────────────────────────────────────
carriedUid = nil
local activeEgg = nil
local reclaimTries = 0

local function isCarrying()
    local char = Player.Character
    if not char then return false end
    for _, attr in ipairs({ "CarryingEgg", "Carrying", "HoldingEgg", "CarryEgg" }) do
        local v = char:GetAttribute(attr)
        if v ~= nil then
            if v == false or v == "" then return false end
            return true, v
        end
    end
    if carriedUid then
        for _, d in ipairs(char:GetDescendants()) do
            local a = d:GetAttribute("Uid") or d:GetAttribute("UUID") or d:GetAttribute("Id")
            if a and tostring(a) == carriedUid then return true end
            if d:IsA("Tool") and d.Name:lower():find("egg", 1, true) then return true end
        end
    end
    for _, d in ipairs(char:GetDescendants()) do
        if d:IsA("Tool") and d.Name:lower():find("egg", 1, true) then return true end
    end
    return nil    -- unknown: server never told us
end

-- ── egg selection ─────────────────────────────────────────────────────
local function hasMutations(egg)
    local m = egg.mutations
    if m == nil then return false end
    if type(m) == "table" then return next(m) ~= nil end
    if type(m) == "boolean" then return m end
    if type(m) == "number" then return m > 0 end
    if type(m) == "string" then return m ~= "" and m ~= "none" end
    return false
end

local function pickEgg(eggs)
    local hum = humanoid()
    local mySpeed = hum and hum.WalkSpeed or 0
    local plotPos = petAreaPos()
    local best, bestScore = nil, -1
    local order = Config.PickOrder or "earning"
    for _, egg in ipairs(eggs) do
        if areaAllowed(egg.area) then
            local ok = true
            local guard = guardFor(egg.area)
            if Config.RespectGuardSpeed and guard then
                if mySpeed < guard * Config.SpeedSafety then ok = false end
            end
            if ok and Config.MinEggRate > 0 and (egg.rate or 0) < Config.MinEggRate then ok = false end
            if ok and not egg.pos then
                local model = findEggModel(egg.uid, nil)
                if model then
                    egg.pos = model:IsA("Model") and model:GetPivot().Position or model.Position
                end
            end
            if ok and egg.pos then
                local dist = plotPos and (egg.pos - plotPos).Magnitude or 100
                local score
                if order == "rarest" then
                    score = (egg.rate or egg.value) * (Config.PreferBest and 1 or 1)
                elseif order == "nearest" then
                    score = 100000 / math.max(dist, 50)
                else
                    score = Config.PreferBest and egg.value or (egg.value / math.max(dist, 50))
                end
                if Config.PreferMutated and hasMutations(egg) then score = score * 4 end
                if score > bestScore then best, bestScore = egg, score end
            end
        end
    end
    -- dropped eggs: on the floor, not in the snapshot
    if not best and Config.GrabDropped then
        local folders = eggContainer()
        for _, folder in ipairs(folders) do
            for _, d in ipairs(folder:GetDescendants()) do
                if (d:IsA("Model") or d:IsA("BasePart")) and d:GetAttribute("Dropped") then
                    local p = d:IsA("Model") and d:GetPivot().Position or d.Position
                    local uid = d:GetAttribute("Uid") or d:GetAttribute("UUID") or d:GetAttribute("Id")
                    if uid then
                        best = {
                            uid = tostring(uid), category = "dropped", scale = 1,
                            area = "dropped", pos = p, rate = 0, value = 0,
                            mult = 1, mutations = nil, raw = {}, ready = false,
                        }
                        break
                    end
                end
            end
            if best then break end
        end
    end
    return best
end

-- ── actions ───────────────────────────────────────────────────────────
local function doSteal(egg)
    if Config.StealViaRemote then
        local res = invoke("RF/EggWorld/AskFieldEggCarry", { { Uid = egg.uid } })
        if res == nil then
            local res2 = invoke("RF/EggWorld/AskFieldEggCarry", { egg.uid })
            res = res2
        end
        if res ~= false then
            carriedUid = egg.uid; activeEgg = egg
            Log("carry claimed via remote · " .. egg.category .. " x" .. string.format("%.2f", egg.scale), "ok")
            return true
        end
        Log("remote refused carry — prompt fallback", "warn")
    end
    -- prompt fallback: the real 1.2s hold
    local model = findEggModel(egg.uid, egg.pos)
    local prompt = promptFor(model)
    if not prompt then
        Log("no prompt found for " .. egg.uid, "err")
        return false
    end
    local pPos = prompt.WorldPosition
    local approach = pPos + Vector3.new(2.5, 0, 2.5)
    if not MoveTo(approach, 15) then return false end
    pcall(function() prompt:InputHoldBegin() end)
    local hold = math.clamp(prompt.HoldDuration > 0 and prompt.HoldDuration or 1.2, 0.5, 3)
    task.wait(hold + 0.15)
    pcall(function() prompt:InputHoldEnd() end)
    task.wait(0.3)
    local carrying = isCarrying()
    if carrying == false then
        Log("prompt did not start a carry", "err")
        return false
    end
    carriedUid = egg.uid; activeEgg = egg
    Log("carry claimed via prompt · " .. egg.category, "ok")
    return true
end

local function carryHome()
    local pos, size = petAreaPos()
    if not pos then
        Log("plot not found — cannot return", "err")
        return false
    end
    local offset = Vector3.new(
        (math.random() - 0.5) * (size.X * 0.5),
        0,
        (math.random() - 0.5) * (size.Z * 0.5)
    )
    if not MoveTo(pos + offset, 45) then
        Log("return trip timed out", "warn")
        return false
    end
    -- dropped on the way? (guard hit, bat, trap) — grab it back
    if isCarrying() == false then
        local here = hrp()
        local nearHome = here and (here.Position - pos).Magnitude < 40
        if not nearHome and activeEgg and reclaimTries < 2 then
            reclaimTries = reclaimTries + 1
            Log("egg dropped — reclaiming (" .. reclaimTries .. "/2)", "warn")
            if doSteal(activeEgg) then
                if not MoveTo(pos + offset, 45) then return false end
            else
                return false
            end
        elseif not nearHome then
            Log("egg lost for good", "err")
            return false
        end
    end
    -- wait for server to convert carry → egg record
    for _ = 1, 20 do
        local carrying = isCarrying()
        if carrying == false then
            placedUids[tostring(carriedUid or "")] = nil
            carriedUid = nil
            return true
        end
        task.wait(0.2)
    end
    if isCarrying() == nil then
        carriedUid = nil
        return true    -- unknown state, proceed — server-side claim is authoritative
    end
    return true
end

local function doPlace(egg)
    if not Config.AutoPlace then return nil end
    local uid = egg and egg.uid or carriedUid
    if not uid then return nil end
    local center = plotPart("CenterPoint")
    local pa, size = petAreaPos()
    if not center or not pa then return nil end
    local base = center:IsA("BasePart") and center.CFrame or center:GetPivot()
    local off = CFrame.new(
        (math.random() - 0.5) * math.max((size and size.X or 8) * 0.4, 4),
        1.5,
        (math.random() - 0.5) * math.max((size and size.Z or 8) * 0.4, 4)
    )
    local res = invoke("RF/EggWorld/AskPlaceEgg", { { Uid = uid, LocalCFrame = base:Inverse() * (pa.CFrame and pa.CFrame * off or base * off) } })
    if res == nil then
        res = invoke("RF/EggWorld/AskPlaceEgg", { { Uid = uid, LocalCFrame = off } })
    end
    if res == false then
        Log("place refused — pen may be full", "warn")
        return false
    end
    placedUids[tostring(uid)] = true
    Log("placed egg " .. tostring(uid):sub(1, 8), "ok")
    return true
end

local function doHatch()
    if not Config.AutoHatch then return end
    for uid in pairs(placedUids) do
        local res = invoke("RF/EggWorld/AskHatch", { { Uid = uid } })
        if res then
            local fin = invoke("RF/EggWorld/AskFinishHatch", { { Uid = uid } })
            local pet = type(fin) == "table" and (pick(fin, { "Uid", "PetUid", "Id" })) or nil
            if pet then pendingPets[#pendingPets + 1] = tostring(pet) end
            placedUids[uid] = nil
            Log("hatched " .. uid:sub(1, 8), "ok")
        end
        if stopping then return end
    end
end

local function doEquip()
    if not Config.AutoEquip then return end
    local n = #pendingPets
    if n == 0 then return end
    for i = n, 1, -1 do
        local pet = pendingPets[i]
        local res = invoke("RF/PenRoster/AskWear", { { Uid = pet } })
        if res ~= nil then
            table.remove(pendingPets, i)
            Log("equipped pet " .. pet:sub(1, 8), "ok")
        end
        if stopping then return end
    end
end

local function doSell()
    if not Config.AutoSell then return end
    local res = invoke("RF/PenRoster/AskSale", { { KeepMutated = Config.KeepMutated } })
    if res ~= nil then Log("AskSale returned " .. tostring(res), "sys") end
end

local function trainSession()
    local bottom = plotPart("TreadmillBottom")
    if not bottom then
        Log("no treadmill found", "warn")
        return false
    end
    lastTrainAt = os.clock()
    local pos = bottom:IsA("BasePart") and bottom.Position or bottom:GetPivot().Position
    state = "TRAIN"
    if not MoveTo(pos, 30) then return false end
    Log(string.format("training %ds", Config.TreadmillSeconds), "sys")
    local deadline = os.clock() + Config.TreadmillSeconds
    while os.clock() < deadline and running and not paused do
        local root, hum = hrp(), humanoid()
        if root and hum then
            local gy = groundInfo(root.Position)
            if gy then writeCFrame(CFrame.new(root.Position.X, gy + footOffset(), root.Position.Z)) end
            hum:Move(root.CFrame.LookVector * 0.05)
        end
        task.wait(0.25)
    end
    if Config.UpgradeTreadmill then
        local args = {}
        if Config.MaxTreadmillPrice > 0 then args = { MaxPrice = Config.MaxTreadmillPrice } end
        local res = invoke("RF/Treadmill/AskTierRaise", { args })
        if res then Log("treadmill tier raised", "ok") end
    end
    restoreCharacter()
    return true
end

local function claimOffline()
    for _, path in ipairs({ "RF/AwayEarnings/AskClaim", "RF/OfflineAssets/AskClaim" }) do
        if remote(path) then
            local res = invoke(path, { {} })
            if res then Log("offline earnings claimed", "ok"); return end
        end
    end
end

-- ── economy: claims, base upgrades, trails ────────────────────────────
local function readMoney()
    local ls = Player:FindFirstChild("leaderstats")
    if ls then
        for _, k in ipairs({ "Money", "Cash", "Coins", "Gold", "Bank" }) do
            local v = ls:FindFirstChild(k)
            if v and type(v.Value) == "number" then return v.Value end
        end
        for _, v in ipairs(ls:GetChildren()) do
            if v:IsA("NumberValue") or v:IsA("IntValue") then return v.Value end
        end
    end
    for _, k in ipairs({ "Money", "Cash", "Coins" }) do
        local a = Player:GetAttribute(k)
        if type(a) == "number" then return a end
    end
    return nil
end

local function reserveOk()
    local reserve = parseAmount(Config.MoneyReserve)
    if reserve <= 0 then return true end
    local money = readMoney()
    if money == nil then return true end    -- unreadable → never block the farm
    return money > reserve
end

local CLAIM_PATHS = {
    "RF/AwayEarnings/AskClaim", "RF/OfflineAssets/AskClaim",
    "RF/Almanac/AskClaim", "RF/Homestead/AskIndexClaim",
    "RF/Quests/AskClaimAll", "RF/Quests/AskClaim",
    "RF/Rewards/AskGroup", "RF/Group/AskClaim",
    "RF/Wheel/AskSpin", "RF/Wheel/AskFreeSpin",
}

local function doClaims()
    if not Config.ClaimRewards then return end
    for _, p in ipairs(CLAIM_PATHS) do
        if stopping then return end
        if remote(p) then
            local res = invoke(p, { {} })
            if res then Log("claimed · " .. p:match("[^/]+$"), "ok") end
        end
    end
end

local function doBaseUpgrade()
    if not Config.AutoUpgradeBase or not reserveOk() then return end
    local paths = {
        "RF/Homestead/AskBaseRaise", "RF/Homestead/AskUpgrade",
        "RF/Plots/AskBaseRaise", "RF/Homestead/AskPenRaise",
    }
    for _, p in ipairs(paths) do
        if stopping then return end
        if remote(p) then
            local args = {}
            if Config.MaxTreadmillPrice > 0 then args = { MaxPrice = Config.MaxTreadmillPrice } end
            local res = invoke(p, { args })
            if res then Log("base upgraded · " .. p:match("[^/]+$"), "ok"); return end
        end
    end
end

local function doTrails()
    if not Config.AutoTrails or not reserveOk() then return end
    for _, p in ipairs({ "RF/Trails/AskBuy", "RF/Trails/AskEquipBest", "RF/Trail/AskBuyBest" }) do
        if stopping then return end
        if remote(p) then
            local res = invoke(p, { {} })
            if res then Log("trail · " .. p:match("[^/]+$"), "ok") end
        end
    end
end

local function serverHop()
    if os.clock() - lastHopAt < 20 then return end
    lastHopAt = os.clock()
    if Config.SurviveTeleport and Config.SourceUrl and typeof(queue_on_teleport) == "function" then
        pcall(function()
            queue_on_teleport(("loadstring(game:HttpGet(%q))()"):format(Config.SourceUrl))
        end)
    end
    Log("hopping to a fresh server…", "sys")
    pcall(function() Teleport:Teleport(PLACE_ID) end)
end

-- ── farm state machine ────────────────────────────────────────────────
local function waitForNetwork()
    local deadline = os.clock() + 15
    while os.clock() < deadline do
        if remote("RF/EggWorld/AskFieldEggSnapshot") then return true end
        task.wait(0.5)
    end
    return false
end

local function gateOk()
    local hum = humanoid()
    if not hum then return false end
    local mySpeed = hum.WalkSpeed
    for _, area in ipairs(AREA_ORDER) do
        local guard = AREA_GUARD[area]
        if mySpeed >= guard * Config.MinSpeedToSteal then
            return area    -- deepest area we can outrun on the way back
        end
    end
    return nil
end

local function farmCycle()
    -- 1. snapshot the field
    state = "SCAN"
    local eggs = snapshot()
    if #eggs == 0 then
        emptyCycles = emptyCycles + 1
        Log("field empty (" .. emptyCycles .. ")", "warn")
        if Config.AutoServerHop and emptyCycles >= 3 then serverHop() end
        task.wait(2)
        return
    end
    emptyCycles = 0

    local target = pickEgg(eggs)
    if not target then
        local deepest = gateOk()
        if Config.RideTreadmill and (not deepest or not Config.CollectFirst) then
            trainSession()
            return
        end
        if Config.TrainWhenIdle and Config.RideTreadmill and os.clock() - lastTrainAt > 60 then
            trainSession()   -- nothing stealable right now → train while waiting
            return
        end
        if Config.AutoServerHop then serverHop() end
        Log("no egg passes the filter", "warn")
        task.wait(2)
        return
    end

    -- 2. speed gate before leaving safety
    local hum = humanoid()
    local guard = guardFor(target.area)
    if Config.RespectGuardSpeed and guard and hum and hum.WalkSpeed < guard * Config.SpeedSafety then
        if Config.RideTreadmill then
            Log(string.format("speed %d < gate %d — training", hum.WalkSpeed, math.floor(guard * Config.SpeedSafety)), "sys")
            trainSession()
            return
        end
    end

    -- 3. go get it
    state = "TRAVEL"
    local here = hrp()
    if not here or not target.pos then
        task.wait(1)
        return
    end
    if not MoveTo(target.pos, 40) then
        Log("could not reach " .. target.category, "warn")
        task.wait(1)
        return
    end

    state = "STEAL"
    reclaimTries = 0
    if not doSteal(target) then
        task.wait(1.5)
        return
    end

    state = "RETURN"
    stats.trips = stats.trips + 1
    if not carryHome() then
        Log("lost the trip home", "warn")
        carriedUid = nil
        task.wait(1)
        return
    end
    stats.eggs = stats.eggs + 1
    stats.value = stats.value + target.value
    Log(string.format("banked %s · %s x%.2f · trip #%d", fmt(target.value), target.category, target.scale, stats.eggs), "ok")

    -- 4. pen pipeline
    state = "BASE"
    if Config.AutoPlace then
        local placed = doPlace(target)
        if placed == false then
            placeFails = placeFails + 1
            if Config.PauseWhenFull and placeFails >= 3 then
                Log("pen looks full — cooling down 45s", "warn")
                state = "PEN FULL"
                task.wait(45)
                placeFails = 0
            end
        elseif placed == true then
            placeFails = 0
        end
    end
    if stats.trips % math.max(Config.TendEvery, 1) == 0 then
        doHatch()
        doEquip()
        doSell()
        doClaims()
        doBaseUpgrade()
        doTrails()
    else
        doHatch()
    end
end

local function farmLoop()
    Log("aurora online · mode=" .. Move.mode .. " · preset=" .. presetName, "ok")
    claimOffline()
    if not waitForNetwork() then
        Log("network never replicated — check executor HttpEnabled", "err")
    end
    stats.startedAt = os.clock()

    while running and not stopping do
        if paused then
            state = "PAUSED"
            task.wait(0.25)
        else
            local ok, err = pcall(farmCycle)
            if not ok then
                Log("cycle error: " .. tostring(err), "err")
                task.wait(2)
            end
        end
        task.wait(0.15)
    end
    state = "IDLE"
end

-- ── anti-afk ──────────────────────────────────────────────────────────
local afkConn
local function startAntiAFK()
    if not Config.AntiAFK or afkConn then return end
    afkConn = Player.Idled:Connect(function()
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:Button2Down(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
            task.wait(1)
            VirtualUser:Button2Up(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
        end)
        Log("anti-afk pulse", "sys")
    end)
end

local function stopAntiAFK()
    if afkConn then afkConn:Disconnect(); afkConn = nil end
end

-- ── perf ──────────────────────────────────────────────────────────────
local function applyPerf()
    if Config.PerfMode then
        pcall(function()
            settings().Rendering.QualityLevel = 1
            game:GetService("Lighting").GlobalShadows = false
            for _, e in ipairs(workspace:GetDescendants()) do
                if e:IsA("ParticleEmitter") or e:IsA("Beam") or e:IsA("Trail") then
                    e.Enabled = false
                end
            end
        end)
    end
    if Config.FpsBoost and typeof(setfpscap) == "function" then
        pcall(setfpscap, 60)
    end
end

-- ── visuals ───────────────────────────────────────────────────────────
local gui          -- declared here so espLoop can see it; table filled at GUI build
local espRegistry = {}   -- target instance -> { hl, bb, tl }
local ESP_TTL = 2

local function tierColor(v)
    if v >= 1e9 then return Color3.fromRGB(255, 214, 92) end
    if v >= 1e6 then return Color3.fromRGB(196, 122, 255) end
    if v >= 1e4 then return Color3.fromRGB(92, 178, 255) end
    return Color3.fromRGB(126, 222, 158)
end

local function espLabel(inst, text, color)
    local part = inst
    if inst:IsA("Model") then
        part = inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart")
    end
    if not part then return nil, nil end
    local bb = Instance.new("BillboardGui")
    bb.Size = UDim2.fromOffset(160, 22)
    bb.StudsOffset = Vector3.new(0, 2.5, 0)
    bb.AlwaysOnTop = true
    bb.MaxDistance = 350
    bb.Parent = part
    local tl = Instance.new("TextLabel")
    tl.Size = UDim2.fromScale(1, 1)
    tl.BackgroundColor3 = Color3.fromRGB(12, 13, 17)
    tl.BackgroundTransparency = 0.3
    tl.Font = Enum.Font.GothamBold
    tl.TextSize = 12
    tl.TextColor3 = color or Theme.text
    tl.Text = text
    tl.Parent = bb
    local c = Instance.new("UICorner"); c.CornerRadius = UDim.new(0, 6); c.Parent = tl
    return bb, tl
end

local function evictEsp(inst)
    local obj = espRegistry[inst]
    if not obj then return end
    if obj.hl then pcall(function() obj.hl:Destroy() end) end
    if obj.bb then pcall(function() obj.bb:Destroy() end) end
    espRegistry[inst] = nil
end

local function refreshESP()
    local seen = {}
    local myRoot = hrp()

    if Config.EggESP then
        local byUid = {}
        if remote("RF/EggWorld/AskFieldEggSnapshot") then
            for _, e in ipairs(snapshot()) do byUid[e.uid] = e end
        end
        for _, folder in ipairs(eggContainer()) do
            for _, d in ipairs(folder:GetDescendants()) do
                if d:IsA("Model") and d.PrimaryPart then
                    local uid = d:GetAttribute("Uid") or d:GetAttribute("UUID") or d:GetAttribute("Id")
                    local e = uid and byUid[tostring(uid)]
                    seen[d] = true
                    if not espRegistry[d] then
                        local val = e and e.value or 0
                        local name = e and e.category or d.Name
                        local hl = Instance.new("Highlight")
                        hl.FillColor = tierColor(val)
                        hl.FillTransparency = 0.5
                        hl.OutlineColor = Theme.accentA
                        hl.OutlineTransparency = 0.1
                        hl.Parent = d
                        local bb, tl = espLabel(d, string.format("%s · %s", name, fmt(val)), tierColor(val))
                        espRegistry[d] = { hl = hl, bb = bb, tl = tl }
                    end
                end
            end
        end
    end

    if Config.PlayerESP then
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= Player and plr.Character then
                local hr = plr.Character:FindFirstChild("HumanoidRootPart")
                if hr then
                    seen[plr.Character] = true
                    local dist = myRoot and math.floor((hr.Position - myRoot.Position).Magnitude) or 0
                    local text = string.format("%s · %dm", plr.Name, dist)
                    local obj = espRegistry[plr.Character]
                    if obj and obj.tl then
                        obj.tl.Text = text
                    elseif not obj then
                        local bb, tl = espLabel(plr.Character, text, Theme.accentB)
                        espRegistry[plr.Character] = { hl = nil, bb = bb, tl = tl }
                    end
                end
            end
        end
    end

    for inst in pairs(espRegistry) do
        if not seen[inst] or not inst.Parent then evictEsp(inst) end
    end
end

local function clearAllEsp()
    for inst in pairs(espRegistry) do evictEsp(inst) end
end

local function espLoop()
    while gui.root and gui.root.Parent do
        if Config.EggESP or Config.PlayerESP then
            local ok, err = pcall(refreshESP)
            if not ok then Log("esp: " .. tostring(err), "warn") end
        else
            clearAllEsp()
        end
        task.wait(ESP_TTL)
    end
    clearAllEsp()
end

-- fullbright
local savedLight = nil
local function applyFullbright(on)
    local L = game:GetService("Lighting")
    if on and not savedLight then
        savedLight = {
            Brightness = L.Brightness, ClockTime = L.ClockTime,
            FogStart = L.FogStart, FogEnd = L.FogEnd,
            GlobalShadows = L.GlobalShadows,
        }
        L.Brightness = 2
        L.ClockTime = 14
        L.FogStart = 0
        L.FogEnd = 1000000
        L.GlobalShadows = false
        Log("fullbright on", "sys")
    elseif not on and savedLight then
        for k, v in pairs(savedLight) do pcall(function() L[k] = v end) end
        savedLight = nil
        Log("fullbright off", "sys")
    end
end

-- ── GUI ───────────────────────────────────────────────────────────────
gui = {}

local function New(class, props)
    local inst = Instance.new(class)
    local parent = props.Parent
    for k, v in pairs(props) do
        if k ~= "Parent" then inst[k] = v end
    end
    if parent then inst.Parent = parent end
    return inst
end

local function corner(inst, r)
    return New("UICorner", { CornerRadius = UDim.new(0, r or 10), Parent = inst })
end

local function stroke(inst, color, thickness, transparency)
    return New("UIStroke", {
        Color = color or Theme.line,
        Thickness = thickness or 1,
        Transparency = transparency or 0,
        Parent = inst,
    })
end

local function pad(inst, px)
    return New("UIPadding", {
        PaddingTop = UDim.new(0, px), PaddingBottom = UDim.new(0, px),
        PaddingLeft = UDim.new(0, px), PaddingRight = UDim.new(0, px),
        Parent = inst,
    })
end

local function label(parent, text, size, color, bold)
    return New("TextLabel", {
        BackgroundTransparency = 1,
        Font = bold and Enum.Font.GothamBold or Enum.Font.GothamMedium,
        Text = text,
        TextSize = size or 13,
        TextColor3 = color or Theme.text,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = parent,
    })
end

local function mkWindow()
    local sg = New("ScreenGui", {
        Name = "AuroraSAE",
        ResetOnSpawn = false,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        DisplayOrder = 999999999,
        Parent = game:GetService("CoreGui"),
    })

    local root = New("Frame", {
        Size = UDim2.fromOffset(560, 460),
        Position = UDim2.fromScale(0.5, 0.5),
        AnchorPoint = Vector2.new(0.5, 0.5),
        BackgroundColor3 = Theme.bg,
        Parent = sg,
    })
    corner(root, 14)
    stroke(root, Theme.line, 1, 0.25)

    local grad = New("UIGradient", {
        Color = ColorSequence.new(Theme.accentA, Theme.accentB),
        Rotation = 90,
        Parent = root,
    })
    -- gradient only on the top hairline
    local hairline = New("Frame", {
        Size = UDim2.new(1, 0, 0, 2),
        BackgroundTransparency = 0,
        BackgroundColor3 = Theme.accentA,
        Parent = root,
    })
    New("UIGradient", { Color = ColorSequence.new(Theme.accentA, Theme.accentB), Parent = hairline })
    grad:Destroy()

    -- title bar
    local titleBar = New("Frame", {
        Size = UDim2.new(1, 0, 0, 46),
        BackgroundTransparency = 1,
        Parent = root,
    })
    local eggIcon = label(titleBar, "🥚", 20, nil, false)
    eggIcon.Size = UDim2.fromOffset(28, 24)
    eggIcon.Position = UDim2.fromOffset(14, 11)
    eggIcon.TextXAlignment = Enum.TextXAlignment.Center

    local title = label(titleBar, "AURORA", 16, Theme.text, true)
    title.Size = UDim2.fromOffset(90, 20)
    title.Position = UDim2.fromOffset(46, 8)
    local sub = label(titleBar, "steal an egg · auto farm", 11, Theme.dim, false)
    sub.Size = UDim2.fromOffset(220, 14)
    sub.Position = UDim2.fromOffset(46, 27)

    local statePill = New("Frame", {
        Size = UDim2.fromOffset(92, 24),
        Position = UDim2.new(1, -122, 0, 11),
        BackgroundColor3 = Theme.raised,
        Parent = titleBar,
    })
    corner(statePill, 12)
    stroke(statePill, Theme.line, 1, 0.4)
    local stateText = label(statePill, "IDLE", 11, Theme.dim, true)
    stateText.Size = UDim2.fromScale(1, 1)
    stateText.TextXAlignment = Enum.TextXAlignment.Center

    local minBtn = New("TextButton", {
        Size = UDim2.fromOffset(24, 24),
        Position = UDim2.new(1, -34, 0, 11),
        BackgroundColor3 = Theme.raised,
        Text = "–",
        TextSize = 16,
        Font = Enum.Font.GothamBold,
        TextColor3 = Theme.dim,
        Parent = titleBar,
    })
    corner(minBtn, 12)

    -- tabs
    local tabBar = New("Frame", {
        Size = UDim2.new(1, -28, 0, 30),
        Position = UDim2.fromOffset(14, 52),
        BackgroundTransparency = 1,
        Parent = root,
    })
    New("UIListLayout", {
        FillDirection = Enum.FillDirection.Horizontal,
        Padding = UDim.new(0, 6),
        Parent = tabBar,
    })
    gui.tabBar = tabBar

    -- content
    local content = New("ScrollingFrame", {
        Size = UDim2.new(1, -28, 0, 216),
        Position = UDim2.fromOffset(14, 88),
        BackgroundColor3 = Theme.panel,
        BorderSizePixel = 0,
        ScrollBarThickness = 4,
        ScrollBarImageColor3 = Theme.line,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        Parent = root,
    })
    corner(content, 10)
    pad(content, 8)
    New("UIListLayout", {
        Padding = UDim.new(0, 6),
        SortOrder = Enum.SortOrder.LayoutOrder,
        Parent = content,
    })

    -- status chips
    local statusBar = New("Frame", {
        Size = UDim2.new(1, -28, 0, 26),
        Position = UDim2.fromOffset(14, 310),
        BackgroundTransparency = 1,
        Parent = root,
    })
    New("UIListLayout", {
        FillDirection = Enum.FillDirection.Horizontal,
        Padding = UDim.new(0, 6),
        Parent = statusBar,
    })

    local chips = {}
    for _, key in ipairs({ "MODE", "SPD", "TRIPS", "EGGS", "VAL" }) do
        local chip = New("Frame", {
            Size = UDim2.fromOffset(96, 24),
            BackgroundColor3 = Theme.raised,
            Parent = statusBar,
        })
        corner(chip, 8)
        stroke(chip, Theme.line, 1, 0.5)
        local t = label(chip, key, 10, Theme.dim, true)
        t.Size = UDim2.fromScale(1, 1)
        t.TextXAlignment = Enum.TextXAlignment.Center
        chips[key] = t
    end

    -- log
    local logFrame = New("ScrollingFrame", {
        Size = UDim2.new(1, -28, 0, 78),
        Position = UDim2.fromOffset(14, 374),
        BackgroundColor3 = Color3.fromRGB(12, 13, 17),
        BorderSizePixel = 0,
        ScrollBarThickness = 4,
        ScrollBarImageColor3 = Theme.line,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        Parent = root,
    })
    corner(logFrame, 8)
    pad(logFrame, 6)
    New("UIListLayout", {
        Padding = UDim.new(0, 2),
        SortOrder = Enum.SortOrder.LayoutOrder,
        Parent = logFrame,
    })

    gui.sg, gui.root, gui.titleBar = sg, root, titleBar
    gui.stateText, gui.statePill = stateText, statePill
    gui.minBtn, gui.content, gui.statusBar = minBtn, content, statusBar
    gui.logFrame, gui.chips, gui.sub = logFrame, chips, sub
    return sg
end

-- row + controls -------------------------------------------------------
local ROW_ORDER = 0

local function row(tab, text)
    ROW_ORDER = ROW_ORDER + 1
    local r = New("Frame", {
        Size = UDim2.new(1, -4, 0, 30),
        BackgroundColor3 = Theme.raised,
        LayoutOrder = ROW_ORDER,
        Parent = gui.content,
    })
    corner(r, 8)
    local t = label(r, text, 12, Theme.text, false)
    t.Size = UDim2.new(1, -140, 1, 0)
    t.Position = UDim2.fromOffset(10, 0)
    r:SetAttribute("Tab", tab)
    r.Visible = (tab == "farm")
    gui.rows = gui.rows or {}
    gui.rows[tab] = gui.rows[tab] or {}
    table.insert(gui.rows[tab], r)
    return r
end

local function addToggle(r, key, onChange)
    local btn = New("TextButton", {
        Size = UDim2.fromOffset(44, 22),
        Position = UDim2.new(1, -54, 0.5, -11),
        BackgroundColor3 = Config[key] and Theme.accentA or Theme.line,
        Text = "",
        Parent = r,
    })
    corner(btn, 11)
    local knob = New("Frame", {
        Size = UDim2.fromOffset(16, 16),
        Position = Config[key] and UDim2.fromOffset(25, 3) or UDim2.fromOffset(3, 3),
        BackgroundColor3 = Theme.bg,
        Parent = btn,
    })
    corner(knob, 8)
    local on = Config[key] and true or false
    btn.MouseButton1Click:Connect(function()
        on = not on
        Config[key] = on
        TweenService:Create(btn, TweenInfo.new(0.15), {
            BackgroundColor3 = on and Theme.accentA or Theme.line,
        }):Play()
        TweenService:Create(knob, TweenInfo.new(0.15), {
            Position = on and UDim2.fromOffset(25, 3) or UDim2.fromOffset(3, 3),
        }):Play()
        if onChange then onChange(on) end
    end)
    return btn
end

local function addDropdown(r, key, options, getLabel)
    local btn = New("TextButton", {
        Size = UDim2.fromOffset(128, 22),
        Position = UDim2.new(1, -138, 0.5, -11),
        BackgroundColor3 = Theme.bg,
        Text = (getLabel and getLabel(Config[key])) or tostring(Config[key]),
        TextSize = 11,
        Font = Enum.Font.GothamMedium,
        TextColor3 = Theme.text,
        Parent = r,
    })
    corner(btn, 7)
    stroke(btn, Theme.line, 1, 0.4)
    local list = New("Frame", {
        Size = UDim2.fromOffset(128, 0),
        Position = UDim2.new(1, -138, 0, 26),
        BackgroundColor3 = Theme.panel,
        Visible = false,
        ZIndex = 20,
        Parent = r,
    })
    corner(list, 8)
    stroke(list, Theme.line, 1, 0.2)
    New("UIListLayout", { Padding = UDim.new(0, 2), Parent = list })
    pad(list, 4)
    local function build()
        for _, c in ipairs(list:GetChildren()) do
            if c:IsA("TextButton") then c:Destroy() end
        end
        for _, opt in ipairs(options) do
            local ob = New("TextButton", {
                Size = UDim2.new(1, -4, 0, 22),
                BackgroundColor3 = Theme.raised,
                Text = tostring(opt),
                TextSize = 11,
                Font = Enum.Font.GothamMedium,
                TextColor3 = Theme.text,
                ZIndex = 21,
                Parent = list,
            })
            corner(ob, 6)
            ob.MouseButton1Click:Connect(function()
                Config[key] = opt
                btn.Text = tostring(opt)
                list.Visible = false
                list.Size = UDim2.fromOffset(128, 0)
            end)
        end
        list.Size = UDim2.fromOffset(128, #options * 24 + 10)
    end
    btn.MouseButton1Click:Connect(function()
        if list.Visible then
            list.Visible = false
            list.Size = UDim2.fromOffset(128, 0)
            r.ZIndex = 1
        else
            build()
            list.Visible = true
            r.ZIndex = 30
        end
    end)
    return btn
end

local function addSlider(r, key, minV, maxV, step, format)
    local track = New("Frame", {
        Size = UDim2.fromOffset(120, 6),
        Position = UDim2.new(1, -150, 0.5, -3),
        BackgroundColor3 = Theme.line,
        Parent = r,
    })
    corner(track, 3)
    local fill = New("Frame", {
        Size = UDim2.fromScale(math.clamp((Config[key] - minV) / (maxV - minV), 0, 1), 1),
        BackgroundColor3 = Theme.accentA,
        Parent = track,
    })
    corner(fill, 3)
    local val = label(r, format and format(Config[key]) or tostring(Config[key]), 11, Theme.dim, true)
    val.Size = UDim2.fromOffset(36, 14)
    val.Position = UDim2.new(1, -26, 0.5, -7)
    val.TextXAlignment = Enum.TextXAlignment.Right

    local dragging = false
    local function apply(x)
        local rel = math.clamp((x - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
        local v = minV + rel * (maxV - minV)
        v = math.floor(v / step + 0.5) * step
        v = math.clamp(v, minV, maxV)
        Config[key] = v
        fill.Size = UDim2.fromScale(rel, 1)
        val.Text = format and format(v) or tostring(v)
    end
    track.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 then
            dragging = true
            apply(input.Position.X)
        end
    end)
    UIS.InputChanged:Connect(function(input)
        if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
            apply(input.Position.X)
        end
    end)
    UIS.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
    end)
    return track
end

local function addButton(r, text, cb, accent)
    local btn = New("TextButton", {
        Size = UDim2.fromOffset(96, 22),
        Position = UDim2.new(1, -106, 0.5, -11),
        BackgroundColor3 = accent or Theme.bg,
        Text = text,
        TextSize = 11,
        Font = Enum.Font.GothamBold,
        TextColor3 = accent and Theme.bg or Theme.text,
        Parent = r,
    })
    corner(btn, 7)
    stroke(btn, accent or Theme.line, 1, accent and 0 or 0.4)
    btn.MouseButton1Click:Connect(cb)
    return btn
end

-- ── build UI ──────────────────────────────────────────────────────────
if Config.ShowUI then mkWindow() end

local TABS = { "farm", "target", "move", "visuals", "base", "sys" }
local TAB_LABEL = {
    farm = "🥚 Farm", target = "🎯 Target", move = "🏃 Move",
    visuals = "👁 Visuals", base = "🏠 Base", sys = "⚙ Sys",
}
local activeTab = "farm"

local tabsOk, tabsErr = pcall(function()
    if not gui.root then return end
    for i, tab in ipairs(TABS) do
        local tb = New("TextButton", {
            Size = UDim2.fromOffset(80, 26),
            BackgroundColor3 = tab == activeTab and Theme.accentA or Theme.raised,
            Text = TAB_LABEL[tab],
            TextSize = 12,
            Font = Enum.Font.GothamBold,
            TextColor3 = tab == activeTab and Theme.bg or Theme.dim,
            Parent = gui.tabBar,
        })
        tb.LayoutOrder = i
        corner(tb, 8)
        tb.MouseButton1Click:Connect(function()
            activeTab = tab
            for _, c in ipairs((gui.content or {}):GetChildren()) do
                if c:IsA("Frame") and c:GetAttribute("Tab") then
                    c.Visible = (c:GetAttribute("Tab") == tab)
                end
            end
            for _, b in ipairs(gui.tabBar:GetChildren()) do
                if b:IsA("TextButton") and b:GetAttribute("IsTab") then
                    local isActive = b:GetAttribute("Tab") == tab
                    b.BackgroundColor3 = isActive and Theme.accentA or Theme.raised
                    b.TextColor3 = isActive and Theme.bg or Theme.dim
                end
            end
        end)
        tb:SetAttribute("IsTab", true)
        tb:SetAttribute("Tab", tab)
    end
end)
if not tabsOk then Log("BOOT ERROR (tabs): " .. tostring(tabsErr), "err") end

-- rows -----------------------------------------------------------------
local rowsOk, rowsErr = pcall(function()
    if not gui.root then return end
    -- farm
    local rf1 = row("farm", "Steal via remote (skips 1.2s hold)")
    addToggle(rf1, "StealViaRemote")
    local rf2 = row("farm", "Auto place into pen")
    addToggle(rf2, "AutoPlace")
    local rf3 = row("farm", "Auto hatch when ready")
    addToggle(rf3, "AutoHatch")
    local rf4 = row("farm", "Chain grabs per trip")
    addSlider(rf4, "ChainGrab", 1, 12, 1, function(v) return tostring(v) end)
    local rf5 = row("farm", "Base work every N trips")
    addSlider(rf5, "TendEvery", 1, 10, 1, function(v) return tostring(v) end)

    -- target
    local rt1 = row("target", "Area filter")
    addDropdown(rt1, "Area", (function()
        local o = { "ALL" }
        for _, a in ipairs(AREA_ORDER) do o[#o + 1] = a end
        return o
    end)())
    local rt2 = row("target", "Respect guard speed gate")
    addToggle(rt2, "RespectGuardSpeed")
    local rt3 = row("target", "Safety ratio vs guard")
    addSlider(rt3, "SpeedSafety", 0.5, 1.5, 0.05, function(v) return string.format("%.2f", v) end)
    local rt4 = row("target", "Prefer highest value egg")
    addToggle(rt4, "PreferBest")
    local rt5 = row("target", "Auto server hop when dry")
    addToggle(rt5, "AutoServerHop")
    local rt6 = row("target", "Hop after N empty scans")
    addSlider(rt6, "HopInterval", 10, 120, 5, function(v) return v .. "s" end)
    local rt7 = row("target", "Pick order")
    addDropdown(rt7, "PickOrder", { "earning", "rarest", "nearest" })
    local rt8 = row("target", "Prefer mutated eggs (×4 score)")
    addToggle(rt8, "PreferMutated")
    local rt9 = row("target", "Grab dropped eggs")
    addToggle(rt9, "GrabDropped")
    local rt10 = row("target", "Pause when pen is full")
    addToggle(rt10, "PauseWhenFull")

    -- move
    local rm1 = row("move", "Movement mode")
    addDropdown(rm1, "MoveMode", { "walk", "humtween", "glide" })
    local rm2 = row("move", "Fallback on detection")
    addDropdown(rm2, "MoveFallback", { "walk" })
    local rm3 = row("move", "Tween speed multiplier")
    addSlider(rm3, "HumTweenSpeedMul", 1.0, 6.0, 0.5, function(v) return string.format("%.1fx", v) end)
    local rm4 = row("move", "Tween leg length (studs)")
    addSlider(rm4, "HumTweenStep", 4, 40, 2, function(v) return v .. "s" end)
    local rm5 = row("move", "Anti-AFK")
    addToggle(rm5, "AntiAFK", function(on)
        if on then startAntiAFK() else stopAntiAFK() end
    end)
    local rm6 = row("move", "Anti-hit · hold ground near guards")
    addToggle(rm6, "AntiHit")
    local rm7 = row("move", "Anti-ragdoll · force get-up")
    addToggle(rm7, "AntiRagdoll")
    local rm8 = row("move", "Noclip")
    addToggle(rm8, "Noclip")
    local rm9 = row("move", "Infinite jump")
    addToggle(rm9, "InfiniteJump")
    local rm10 = row("move", "Ctrl + hold to glide (manual)")
    addToggle(rm10, "CtrlGlide")
    local rm11 = row("move", "Glide travel speed")
    addSlider(rm11, "GlideSpeed", 40, 300, 10, function(v) return tostring(v) end)
    local rm12 = row("move", "Glide travel height")
    addSlider(rm12, "GlideHeight", 4, 60, 2, function(v) return v .. "s" end)

    -- visuals
    local rv1 = row("visuals", "Egg ESP · highlight + value")
    addToggle(rv1, "EggESP")
    local rv2 = row("visuals", "Player ESP · name + distance")
    addToggle(rv2, "PlayerESP")
    local rv3 = row("visuals", "Fullbright · no fog")
    addToggle(rv3, "Fullbright", applyFullbright)

    -- base
    local rb1 = row("base", "Auto equip hatched pets")
    addToggle(rb1, "AutoEquip")
    local rb2 = row("base", "Auto sell pets (AskSale unverified)")
    addToggle(rb2, "AutoSell")
    local rb3 = row("base", "Train on treadmill when too slow")
    addToggle(rb3, "RideTreadmill")
    local rb4 = row("base", "Training seconds per session")
    addSlider(rb4, "TreadmillSeconds", 5, 60, 5, function(v) return v .. "s" end)
    local rb5 = row("base", "Buy treadmill tier when affordable")
    addToggle(rb5, "UpgradeTreadmill")
    local rb6 = row("base", "Low graphics while farming")
    addToggle(rb6, "PerfMode", function(on)
        if on then applyPerf() end
    end)
    local rb7 = row("base", "Train while nothing is stealable")
    addToggle(rb7, "TrainWhenIdle")
    local rb8 = row("base", "Auto claim rewards · index, quest, wheel")
    addToggle(rb8, "ClaimRewards")
    local rb9 = row("base", "Auto upgrade base")
    addToggle(rb9, "AutoUpgradeBase")
    local rb10 = row("base", "Auto buy fastest trails")
    addToggle(rb10, "AutoTrails")
    local rb11 = row("base", "Keep mutated pets when selling")
    addToggle(rb11, "KeepMutated")

    -- money reserve: cycle presets (button, not slider — amounts jump by 10×)
    local RESERVE_STEPS = { "0", "100k", "1m", "10m", "100m", "1b" }
    local rbReserve = row("base", "Money reserve · upgrades skip below")
    local reserveBtn = addButton(rbReserve, "now: " .. Config.MoneyReserve, function()
        local idx = 1
        for i, v in ipairs(RESERVE_STEPS) do
            if v == Config.MoneyReserve then idx = i end
        end
        local nextV = RESERVE_STEPS[(idx % #RESERVE_STEPS) + 1]
        Config.MoneyReserve = nextV
        reserveBtn.Text = "now: " .. nextV
    end)

    -- sys
    local rs1 = row("sys", "Copy JobId to clipboard")
    addButton(rs1, "COPY", function()
        if typeof(setclipboard) == "function" then
            setclipboard(tostring(game.JobId))
            Log("jobid copied · " .. tostring(game.JobId), "ok")
        else
            Log("jobid · " .. tostring(game.JobId), "sys")
        end
    end)
    local rs2 = row("sys", "Rejoin this server")
    addButton(rs2, "REJOIN", function()
        Log("rejoining…", "sys")
        pcall(function()
            game:GetService("TeleportService"):TeleportToPlaceInstance(game.PlaceId, game.JobId, Player)
        end)
    end, Theme.warn)
    local rs3 = row("sys", "Save current settings as profile")
    addButton(rs3, "SAVE", function()
        if typeof(writefile) ~= "function" then
            Log("executor has no file api", "warn")
            return
        end
        local ok, err = pcall(function()
            writefile("aurora_profile.json", HttpService:JSONEncode(Config))
        end)
        Log(ok and "profile saved" or ("save failed: " .. tostring(err)), ok and "ok" or "err")
    end)
    local rs4 = row("sys", "Load saved profile")
    addButton(rs4, "LOAD", function()
        if typeof(readfile) ~= "function" then
            Log("executor has no file api", "warn")
            return
        end
        local ok, data = pcall(readfile, "aurora_profile.json")
        if not ok then
            Log("no profile saved", "warn")
            return
        end
        local ok2, tbl = pcall(function() return HttpService:JSONDecode(data) end)
        if ok2 and type(tbl) == "table" then
            if _G.EggSet then _G.EggSet(tbl) end
            Log("profile loaded", "ok")
        else
            Log("profile corrupt", "err")
        end
    end)
    local rs5 = row("sys", "Anti-AFK (dup for easy reach)")
    addToggle(rs5, "AntiAFK", function(on)
        if on then startAntiAFK() else stopAntiAFK() end
    end)
end)
if not rowsOk then Log("BOOT ERROR (rows): " .. tostring(rowsErr), "err") end
if (not tabsOk or not rowsOk) and gui.stateText then
    gui.stateText.Text = "BOOT ERR"
    gui.stateText.TextColor3 = Theme.err
end

-- buttons --------------------------------------------------------------
local startBtn, stopBtn, hopBtn, releaseBtn

local function buildButtons()
    if not gui.root then return end
    local bar = New("Frame", {
        Size = UDim2.new(1, -28, 0, 26),
        Position = UDim2.fromOffset(14, 342),
        BackgroundTransparency = 1,
        Parent = gui.root,
    })
    New("UIListLayout", {
        FillDirection = Enum.FillDirection.Horizontal,
        Padding = UDim.new(0, 6),
        Parent = bar,
    })
    local function mk(text, accent)
        local b = New("TextButton", {
            Size = UDim2.fromOffset(84, 24),
            BackgroundColor3 = accent or Theme.raised,
            Text = text,
            TextSize = 11,
            Font = Enum.Font.GothamBold,
            TextColor3 = accent and Theme.bg or Theme.text,
            Parent = bar,
        })
        corner(b, 8)
        stroke(b, accent or Theme.line, 1, accent and 0 or 0.4)
        return b
    end
    startBtn  = mk("START", Theme.accentA)
    stopBtn   = mk("STOP", Theme.err)
    hopBtn    = mk("HOP")
    releaseBtn = mk("RELEASE")
end

-- status + log rendering ------------------------------------------------
local function renderLog()
    if not gui.logFrame then return end
    for _, c in ipairs(gui.logFrame:GetChildren()) do
        if c:IsA("TextLabel") then c:Destroy() end
    end
    for i, line in ipairs(logLines) do
        local t = New("TextLabel", {
            Size = UDim2.new(1, -4, 0, 14),
            BackgroundTransparency = 1,
            Font = Enum.Font.Gotham,
            Text = line.text,
            TextSize = 11,
            TextColor3 = line.color,
            TextXAlignment = Enum.TextXAlignment.Left,
            LayoutOrder = i,
            Parent = gui.logFrame,
        })
        t.TextTruncate = Enum.TextTruncate.AtEnd
    end
    if gui.logFrame.CanvasSize.Y > 0 then
        gui.logFrame.CanvasPosition = Vector2.new(0, gui.logFrame.CanvasSize.Y)
    end
end

G.AURORA_APPEND_LOG = function()
    if gui.logFrame then renderLog() end
end

local STATE_COLOR = {
    IDLE = Theme.dim, SCAN = Theme.dim, TRAVEL = Theme.accentA,
    STEAL = Theme.accentB, RETURN = Theme.accentA, BASE = Theme.ok,
    TRAIN = Theme.warn, PAUSED = Theme.warn,
}

local function refreshStatus()
    if not gui.root then return end
    gui.stateText.Text = state
    gui.stateText.TextColor3 = STATE_COLOR[state] or Theme.text
    gui.chips.MODE.Text = "MODE " .. Move.mode:upper()
    local hum = humanoid()
    gui.chips.SPD.Text = "SPD " .. tostring(hum and math.floor(hum.WalkSpeed) or 0)
    gui.chips.TRIPS.Text = "TRIPS " .. stats.trips
    gui.chips.EGGS.Text = "EGGS " .. stats.eggs
    gui.chips.VAL.Text = "VAL " .. fmt(stats.value)
end

G.AURORA_REFRESH_UI = function()
    if gui.root then refreshStatus() end
end

-- drag + minimize -------------------------------------------------------
local function wireWindow()
    if not gui.root then return end
    if Config.UIDraggable then
        local dragging, dragStart, startPos
        gui.titleBar.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 then
                dragging = true
                dragStart = input.Position
                startPos = gui.root.Position
            end
        end)
        UIS.InputChanged:Connect(function(input)
            if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
                local delta = input.Position - dragStart
                gui.root.Position = UDim2.new(
                    startPos.X.Scale, startPos.X.Offset + delta.X,
                    startPos.Y.Scale, startPos.Y.Offset + delta.Y
                )
            end
        end)
        UIS.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
        end)
    end
    local minimized = false
    gui.minBtn.MouseButton1Click:Connect(function()
        minimized = not minimized
        gui.minBtn.Text = minimized and "+" or "–"
        local target = minimized and UDim2.fromOffset(560, 46) or UDim2.fromOffset(560, 460)
        TweenService:Create(gui.root, TweenInfo.new(0.2, Enum.EasingStyle.Quad), { Size = target }):Play()
        for _, f in ipairs({ gui.content, gui.statusBar, gui.logFrame }) do
            if f then f.Visible = not minimized end
        end
    end)
end

-- hotkeys ---------------------------------------------------------------
local function wireHotkeys()
    UIS.InputBegan:Connect(function(input, processed)
        if processed then return end
        if input.KeyCode == Enum.KeyCode.F2 then
            if G.AURORA_TOGGLE_PAUSE then G.AURORA_TOGGLE_PAUSE() end
        elseif input.KeyCode == Enum.KeyCode.F3 then
            if G.AURORA_CYCLE_MODE then G.AURORA_CYCLE_MODE() end
        elseif input.KeyCode == Enum.KeyCode.F4 and gui.root then
            gui.sg.Enabled = not gui.sg.Enabled
        elseif input.KeyCode == Enum.KeyCode.F5 then
            serverHop()
        end
    end)
end

-- ── controls ──────────────────────────────────────────────────────────
local function togglePause()
    if not running then return end
    paused = not paused
    Log(paused and "paused" or "resumed", "sys")
    refreshStatus()
end

local function cycleMode()
    local order = { "walk", "humtween", "glide" }
    local idx = 1
    for i, m in ipairs(order) do
        if m == Move.mode then idx = i end
    end
    Move.mode = order[(idx % #order) + 1]
    Move.degraded = (Move.mode == Move.fallback)
    if Move.mode ~= "humtween" then
        local hum = humanoid()
        if hum and origWalkSpeed then
            pcall(function() hum.WalkSpeed = origWalkSpeed end)
        end
    else
        Move.swapped = false
        Move.strikes = 0
    end
    Config.MoveMode = Move.mode
    Log("move mode → " .. Move.mode, "sys")
    refreshStatus()
end

local function startFarm()
    if running then
        if paused then togglePause() end
        return
    end
    running, paused, stopping = true, false, false
    Move.mode = Config.MoveMode
    Move.degraded = (Move.mode == Move.fallback)
    Move.swapped = false
    Move.strikes = 0
    Move.mult = Config.HumTweenSpeedMul
    Move.lastWrite = nil
    stats = { eggs = 0, value = 0, trips = 0, startedAt = os.clock() }
    placedUids, pendingPets = {}, {}
    emptyCycles = 0
    snapshotCharacter()
    applyPerf()
    if Config.AntiAFK then startAntiAFK() end
    if startBtn then startBtn.Text = "RUNNING" end
    task.spawn(farmLoop)
end

local function stopFarm()
    if stopping then return end
    stopping = true
    running = false
    paused = false
    stopAntiAFK()
    restoreCharacter()
    Move.swapped = false
    Move.lastWrite = nil
    state = "IDLE"
    if startBtn then startBtn.Text = "START" end
    Log("aurora stopped", "sys")
    refreshStatus()
end

G.AURORA_TOGGLE_PAUSE = togglePause
G.AURORA_CYCLE_MODE   = cycleMode
G.AURORA_STOP         = stopFarm

-- button callbacks are bound after buildButtons() at boot

-- respawn handling --------------------------------------------------------
Player.CharacterAdded:Connect(function()
    task.wait(1)
    snapshotCharacter()
    Move.swapped = false
    Move.lastWrite = nil
    if running then disableControls() end
    Log("respawned — state reset", "sys")
end)

-- console API --------------------------------------------------------------
_G.EggStart   = startFarm
_G.EggStop    = stopFarm
_G.EggPause   = togglePause
_G.EggMode    = function(m)
    if m and (m == "walk" or m == "humtween" or m == "glide") then
        Move.mode = m
        Config.MoveMode = m
        Move.degraded = (m == Move.fallback)
        if m ~= "humtween" then
            local hum = humanoid()
            if hum and origWalkSpeed then
                pcall(function() hum.WalkSpeed = origWalkSpeed end)
            end
        end
        refreshStatus()
    else
        cycleMode()
    end
end
_G.EggSet = function(t)
    if type(t) ~= "table" then return end
    for k, v in pairs(t) do Config[k] = v end
    if t.MoveMode then Move.mode = t.MoveMode end
    if t.HumTweenSpeedMul then Move.mult = t.HumTweenSpeedMul end
    Log("config updated (" .. tostring((function()
        local n = 0
        for _ in pairs(t) do n = n + 1 end
        return n
    end)()) .. " keys)", "sys")
end
_G.EggGoTo = function(v3)
    if typeof(v3) ~= "Vector3" then return end
    task.spawn(function()
        local wasRunning, wasPaused = running, paused
        if running then paused = true end
        MoveTo(v3, 40)
        if wasRunning then paused = wasPaused end
    end)
end
_G.EggRelease = function()
    restoreCharacter()
    Move.swapped = false
    Move.lastWrite = nil
end

-- ── boot ──────────────────────────────────────────────────────────────
local bootOk, bootErr = pcall(function()
    wireWindow()
    wireHotkeys()
    buildButtons()
    if startBtn then
        startBtn.MouseButton1Click:Connect(startFarm)
        stopBtn.MouseButton1Click:Connect(stopFarm)
        hopBtn.MouseButton1Click:Connect(serverHop)
        releaseBtn.MouseButton1Click:Connect(function()
            restoreCharacter()
            Move.swapped = false
            Log("character state released", "sys")
        end)
    end

    if game.PlaceId ~= PLACE_ID then
        Log("warning: running outside place " .. PLACE_ID, "warn")
    end

    snapshotCharacter()
    refreshStatus()
    renderLog()

    -- live status: state chip + counters tick while the panel is open
    task.spawn(function()
        while gui.root and gui.root.Parent do
            refreshStatus()
            task.wait(0.5)
        end
    end)

    -- esp rebuild loop
    task.spawn(espLoop)

    if Config.ShowUI then
        Log("panel up · F2 pause · F3 mode · F4 hide · F5 hop", "sys")
    end

    -- auto-start unless told not to
    if userCfg.AutoStart ~= false then
        task.defer(startFarm)
    end

    G.AURORA_RUNNING = true
end)

if not bootOk then
    Log("BOOT ERROR: " .. tostring(bootErr), "err")
    if gui.stateText then
        gui.stateText.Text = "BOOT ERR"
        gui.stateText.TextColor3 = Theme.err
    end
end








