-- Health Trail: a lingering "health lost" bar behind any nameplate health bar.
-- Works with secret health values: the trail never compares or does math on health.
-- Health values are only stored and passed to StatusBar:SetMinMaxValues/SetValue.
-- Health ticks are placed by the game via invisible StatusBars, so they never read health either.

local _, ns = ... -- shared with Options.lua and Minimap.lua

local DB_VERSION = 3

local DEFAULTS = {
    linger = 0.6,                        -- seconds the lost chunk holds before draining
    trailColor = { 1, 0.85, 0.5, 0.9 },    -- pale gold
    bgColor = { 0, 0, 0, 0.6 },            -- replaces the host bar's background
    tickColor = { 0.25, 0.25, 0.25, 0.7 }, -- thin lines: dark grey
    majorTickColor = { 0.2, 0.2, 0.2, 0.9 }, -- thick lines: slightly darker grey
    minimap = { hide = false, angle = 225 }, -- angle in degrees around the minimap
    maxTickLines = 100,                    -- thin lines made per bar (coverage vs. frames)
    majorEvery = 4,                        -- a thick line every N thin lines: 10, 4 or 2
    autoLevelSpacing = true,               -- re-apply the level spacing table on level up
    -- Per frame group (see ns.FRAME_GROUPS): which get a trail, and which get
    -- health ticks (vertical divider lines). Each can be on without the other.
    frames = { nameplates = true, player = true, target = true, party = true, raid = true, boss = true },
    ticks = { nameplates = true, player = true, target = true, party = true, raid = true, boss = true },
    -- Per mob type: preset = "default" or a percent of the default spacing
    -- ("10" .. "1000", see ns.TICK_PRESETS), or "custom" (uses `custom`).
    -- These set the THICK line spacing; thin = thick / majorEvery.
    tickSpacing = {
        player = { preset = "default", custom = 1000 },
        normal = { preset = "default", custom = 1000 },
        elite  = { preset = "default", custom = 10000 },
        boss   = { preset = "default", custom = 100000 },
    },
}
ns.DEFAULTS = DEFAULTS

local function Copy(v)
    if type(v) ~= "table" then return v end
    local c = {}
    for k, x in pairs(v) do c[k] = Copy(x) end
    return c
end

-- Fill missing keys (recursively) without overwriting saved values.
local function ApplyDefaults(target, defaults)
    for k, v in pairs(defaults) do
        if target[k] == nil then
            target[k] = Copy(v)
        elseif type(v) == "table" and type(target[k]) == "table" and #v == 0 then
            ApplyDefaults(target[k], v) -- nested settings table (not a colour array)
        end
    end
end

-- Default thick-line spacing by mob type. Thin lines split each thick
-- interval into majorEvery parts.
local TICK_BASE = { player = 1000, normal = 1000, elite = 10000, boss = 100000 }
ns.TICK_BASE = TICK_BASE
ns.TICK_KINDS = { "player", "normal", "elite", "boss" } -- display order
ns.TICK_PRESETS = {
    ["10"] = 0.1, ["25"] = 0.25, ["50"] = 0.5, default = 1,
    ["200"] = 2, ["400"] = 4, ["1000"] = 10,
}
ns.MAX_CUSTOM_SPACING = 10000000
ns.MIN_TICK_LINES, ns.MAX_TICK_LINES = 50, 500
ns.MAJOR_EVERY_CHOICES = { 10, 4, 2 }

-- Frame groups that can be turned on and off, in display order.
ns.FRAME_GROUPS = {
    { key = "nameplates", label = "Nameplates" },
    { key = "player",     label = "Player" },
    { key = "target",     label = "Target & focus" },
    { key = "party",      label = "Party" },
    { key = "raid",       label = "Raid" },
    { key = "boss",       label = "Boss" },
}

-- Thin lines per thick line, from the saved setting (falls back to the default).
function ns.MajorEvery()
    local n = ns.db.majorEvery
    for _, choice in ipairs(ns.MAJOR_EVERY_CHOICES) do
        if n == choice then return n end
    end
    return DEFAULTS.majorEvery
end

-- Thick-line spacing for normal mobs by character level. The last row also
-- covers every level above it. Other mob types use LEVEL_RATIO times this.
local LEVEL_SPACING = {
    { maxLevel = 10, normal = 100 },
    { maxLevel = 20, normal = 200 },
    { maxLevel = 30, normal = 400 },
    { maxLevel = 40, normal = 800 },
    { maxLevel = 50, normal = 1500 },
    { maxLevel = 60, normal = 2500 },
}
local LEVEL_RATIO = { player = 1, normal = 1, elite = 4, boss = 10 }

-- { player = n, normal = n, elite = n, boss = n } thick spacing for a level.
function ns.LevelSpacing(level)
    level = tonumber(level) or 1
    local row = LEVEL_SPACING[#LEVEL_SPACING]
    for _, r in ipairs(LEVEL_SPACING) do
        if level <= r.maxLevel then row = r; break end
    end
    local spacing = {}
    for kind, ratio in pairs(LEVEL_RATIO) do spacing[kind] = row.normal * ratio end
    return spacing
end

-- The character's level (a plain number for the player; guarded anyway).
function ns.PlayerLevel()
    local level = UnitLevel("player")
    if issecretvalue and issecretvalue(level) then return nil end
    return tonumber(level)
end

-- Set every mob type to Custom with the spacing for `level` (default: the
-- character's current level), then redraw. Returns the level used.
function ns.ApplyLevelSpacing(level)
    level = tonumber(level) or ns.PlayerLevel()
    if not level then return end
    for kind, thick in pairs(ns.LevelSpacing(level)) do
        local s = ns.db.tickSpacing[kind]
        s.preset = "custom"
        s.custom = thick
    end
    if ns.Refresh then ns.Refresh() end
    return level
end

-- Thin and thick line spacing for a mob type from the saved settings.
-- The preset/custom value is the thick spacing; thin = thick / majorEvery,
-- which may be fractional (e.g. 250 / 4 = 62.5) - StatusBars accept that.
function ns.TickSpacing(kind)
    local s = ns.db.tickSpacing[kind] -- ns.db: this is defined above `local db`
    local base = TICK_BASE[kind]
    local major
    if s.preset == "custom" then
        major = math.floor(tonumber(s.custom) or base)
        major = math.max(1, math.min(major, ns.MAX_CUSTOM_SPACING))
    else
        major = math.floor(base * (ns.TICK_PRESETS[s.preset] or 1) + 0.5)
    end
    return major / ns.MajorEvery(), major
end

local TICK_WIDTH = 1        -- pixels
local MAJOR_TICK_WIDTH = 2  -- pixels

local db
-- [owner] = { bar, host, unit, group, token, pending, timerRunning, tickTier }
-- The owner is a nameplate or a unit frame.
local trails = {}
local unitTrails = {} -- [unit] = { [trail] = true }: every trail showing that unit
local deferredTicks = {} -- [trail] = true: ticks to build once combat ends
local hostTicks = {} -- [host] = { holder, mask, lines = { { bar, tex, hp }, ... } }
local tickErrorShown = false -- report a tick drawing error once per session
local EASE = Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.ExponentialEaseOut

---------------------------------------------------------------------------
-- Finding the health bar
---------------------------------------------------------------------------

-- Some frames on a plate (e.g. Blizzard aura buttons that Platynator shows)
-- report IsForbidden() == false yet still error when inspected by an addon,
-- so every check on another addon's frame is wrapped in pcall.
local function CheckStatusBar(obj)
    return obj.GetObjectType and obj:GetObjectType() == "StatusBar"
end

local function IsStatusBar(obj)
    if type(obj) ~= "table" then return false end
    local ok, result = pcall(CheckStatusBar, obj)
    return ok and result or false
end

local function Usable(bar)
    return IsStatusBar(bar) and not bar:IsForbidden() and bar:IsVisible() and not bar.isHealthTrail
end

-- Platynator hides Blizzard's frame and adds its own display to the plate:
-- a frame with a `widgets` list, where the health widget (details.kind ==
-- "health") holds the real bar in `statusBar`. Its bars are unnamed and it has
-- invisible absorb/cutaway bars of the same size, so the scan can't tell them
-- apart. Its background and border mask live on the widget, not the bar.
-- Returns the bar and info, or nil plus `true` if this is a Platynator plate
-- without a usable health bar (so the generic scan shouldn't guess).
local function PlatynatorDisplayBar(display)
    if display:IsForbidden() or type(display.widgets) ~= "table" then return end
    if not display:IsVisible() then return nil, true end
    for _, w in ipairs(display.widgets) do
        local d = type(w) == "table" and w.details
        if type(d) == "table" and d.kind == "health" and Usable(w.statusBar) then
            return w.statusBar, {
                layout = "Platynator",
                bg = w.background,
                clipMask = w.mask,
                followRange = true, -- its max includes absorb shields
            }
        end
    end
    return nil, true
end

local function PlatynatorHealthBar(plate)
    local isPlatynator = false
    for _, display in ipairs({ plate:GetChildren() }) do
        local ok, bar, info = pcall(PlatynatorDisplayBar, display)
        if ok and bar then return bar, info end
        if ok and info == true then isPlatynator = true end
    end
    return nil, isPlatynator
end

-- Threat Plates keeps its frame in plate.TPFrame and the bar in
-- visual.Healthbar. It restyles the bar when combat starts or ends (normal ->
-- tank/dps styles: new texture, size and frame level) and hides it in
-- name-only mode, so the bar is used even while hidden and watched for changes.
local function ThreatPlatesHealthBar(plate)
    local tp = plate.TPFrame
    if type(tp) ~= "table" or not tp.IsForbidden or tp:IsForbidden() or not tp:IsVisible() then return end
    local bar = type(tp.visual) == "table" and tp.visual.Healthbar
    if IsStatusBar(bar) and not bar:IsForbidden() then
        return bar, { layout = "Threat Plates", bg = bar.Background, followStyle = true }
    end
end

-- Smooth Animated Bars draws a liquid over Blizzard's plate bars, cut to the
-- bar's rounded corners by a mask of its own (Media\PlateMask, stretched over
-- the whole bar). The square trail and background poked out past those
-- corners, so with it loaded they take the same mask (and so do the ticks).
-- Its liquid sits two levels above the bar and its shading three, over ticks
-- drawn on the bar, so the ticks go on a frame of their own above both
-- (tickRaise). The liquid's wavy front dips behind the bar's fill edge, which
-- showed the trail under it, so the trail is only drawn past that edge
-- (pastFill).
local SAB_PLATE_MASK = "Interface\\AddOns\\SmoothAnimatedBars\\Media\\PlateMask"
local SAB_TICK_RAISE = 4
local plateMasks = {} -- [Blizzard plate bar] = its mask

local function SmoothAnimatedBarsLoaded()
    local loaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
    if not loaded then return false end
    local ok, on = pcall(loaded, "SmoothAnimatedBars")
    return ok and on and true or false
end

-- No followRange/followStyle: Blizzard's bars are never hooked.
local function BlizzardPlateInfo(bar)
    if not SmoothAnimatedBarsLoaded() then return nil end
    local mask = plateMasks[bar]
    if not mask then
        mask = bar:CreateMaskTexture()
        mask:SetTexture(SAB_PLATE_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        mask:SetAllPoints(bar)
        plateMasks[bar] = mask
    end
    return { layout = "Blizzard (Smooth Animated Bars)", clipMask = mask, pastFill = true,
             tickRaise = SAB_TICK_RAISE }
end

-- Known layouts first (checked for visibility, so a hidden Blizzard frame
-- underneath a replacement addon is ignored).
-- Returns the bar and optional extras: { layout, bg, clipMask, followRange, followStyle }.
local function KnownHealthBar(plate)
    local bar, info = PlatynatorHealthBar(plate)
    if bar then return bar, info end
    if info == true then return nil, nil, true end -- Platynator plate, no health bar shown
    bar, info = ThreatPlatesHealthBar(plate)
    if bar then return bar, info end
    if plate.unitFrame and Usable(plate.unitFrame.healthBar) then -- Plater
        return plate.unitFrame.healthBar
    end
    -- Blizzard default. Only while it's still on the plate: some addons hide it
    -- by unparenting it, which leaves it "visible" but off screen.
    if plate.UnitFrame and plate.UnitFrame:GetParent() == plate then
        local bar = plate.UnitFrame.healthBar
        if not Usable(bar) then
            local c = plate.UnitFrame.HealthBarsContainer
            bar = c and c.healthBar
        end
        if Usable(bar) then return bar, BlizzardPlateInfo(bar) end
    end
end

-- Fallback for other addons: the widest visible status bar on the plate
-- that isn't obviously a cast or power bar.
local ScanForHealthBar

local function ScanChild(child, depth, best)
    if child:IsForbidden() or child.isHealthTrail then return best end
    if Usable(child) then
        local name = (child:GetName() or ""):lower()
        if not name:find("cast") and not name:find("power") then
            if not best or child:GetWidth() > best:GetWidth() then
                best = child
            end
        end
    end
    return ScanForHealthBar(child, depth + 1, best)
end

function ScanForHealthBar(frame, depth, best)
    if depth > 5 then return best end
    for _, child in ipairs({ frame:GetChildren() }) do
        -- A child that errors when inspected is skipped (see IsStatusBar).
        local ok, result = pcall(ScanChild, child, depth, best)
        if ok then best = result end
    end
    return best
end

-- Some region properties (e.g. draw layer of heal-prediction textures on
-- Blizzard plates) come back as secret values, which can't be compared.
local IsSecret = issecretvalue or function() return false end

local function Plain(v)
    if IsSecret(v) then return nil end
    return v
end

-- Named background textures used by known nameplate layouts.
local KNOWN_BG_KEYS = { "bgTexture", "background", "Background", "bg" }

-- Hide the host bar's own background textures so the trail behind shows through.
local function HideHostBackground(host, info)
    -- drawOnHost: the trail is drawn on the bar, above its background.
    if info and info.drawOnHost then return end
    if info and info.bg and info.bg.SetAlpha then
        info.bg:SetAlpha(0)
        return
    end
    local found = false
    for _, key in ipairs(KNOWN_BG_KEYS) do
        local tex = host[key]
        if type(tex) == "table" and tex.SetAlpha and tex ~= host then
            tex:SetAlpha(0)
            found = true
        end
    end
    if found then return end

    -- Fallback: scan regions, skipping anything whose properties are secret.
    local fill = host:GetStatusBarTexture()
    for _, region in ipairs({ host:GetRegions() }) do
        if region ~= fill
            and Plain(region:GetObjectType()) == "Texture"
            and Plain(region:GetDrawLayer()) == "BACKGROUND" then
            region:SetAlpha(0)
        end
    end
end

---------------------------------------------------------------------------
-- Health ticks
-- Health values are secret, so line positions are never calculated. Each line
-- is an invisible StatusBar covering the health bar, with min/max set to the
-- unit's (secret) max health and its value set to a fixed amount (100, 200...).
-- The line is drawn at the right edge of that bar's fill, so the game places
-- it. A mask matching the health bar's fill limits the lines to current health
-- (lines beyond max health clamp to the right edge and are hidden by it too).
-- The line textures belong to the health bar itself, just above its fill, so
-- the bar's text (a higher layer or a child frame) stays on top of them.
---------------------------------------------------------------------------

local function SetPixelWidth(tex, px)
    if PixelUtil and PixelUtil.SetWidth then
        PixelUtil.SetWidth(tex, px, px)
    else
        tex:SetWidth(px)
    end
end

-- Mob type for line spacing (unit type isn't secret, health amount is).
local function UnitKind(unit)
    if UnitIsPlayer(unit) then return "player" end
    local class = Plain(UnitClassification(unit))
    local level = Plain(UnitLevel(unit))
    if class == "worldboss" or (level == -1 and (class == "elite" or class == "rareelite")) then
        return "boss"
    end
    if class == "elite" or class == "rareelite" then return "elite" end
    return "normal"
end

-- Spacing and line count for a unit, from the saved settings.
local function TierForUnit(unit)
    local kind = UnitKind(unit)
    local minor, major = ns.TickSpacing(kind)
    local lines = math.floor(tonumber(db.maxTickLines) or 100)
    lines = math.max(ns.MIN_TICK_LINES, math.min(lines, ns.MAX_TICK_LINES))
    return { kind = kind, minor = minor, major = major, every = ns.MajorEvery(), lines = lines }
end

local WHITE = "Interface\\Buttons\\WHITE8X8"

-- Draw layer for the lines: just above the host's fill texture, below text.
local function LineLayer(host)
    local fill = host:GetStatusBarTexture()
    if fill then
        local layer, sub = fill:GetDrawLayer()
        layer, sub = Plain(layer), Plain(sub)
        if layer and sub then return layer, math.min(sub + 1, 7) end
    end
    return "ARTWORK", 7
end

-- Lines on their own frame (info.tickRaise) take its top layer instead.
local function TickLayer(ticks, host)
    if ticks.top then return "OVERLAY", 7 end
    return LineLayer(host)
end

-- raise: draw the lines on a frame this many levels above the bar, for an
-- addon that covers the bar with frames of its own (Smooth Animated Bars).
local function GetTicks(host, clipMask, raise)
    local ticks = hostTicks[host]
    if ticks and ticks.clipMask ~= clipMask then
        -- Layout changed for this bar: swap the shape mask on existing lines.
        for _, line in ipairs(ticks.lines) do
            if ticks.clipMask then line.tex:RemoveMaskTexture(ticks.clipMask) end
            if clipMask then line.tex:AddMaskTexture(clipMask) end
        end
        ticks.clipMask = clipMask
    end
    if not ticks then
        -- Holder for the invisible positioning bars (nothing visible in it).
        local holder = CreateFrame("Frame", nil, host)
        holder:SetAllPoints(host)
        -- Mask to the bar's fill (current health), so lines only show on the
        -- filled part. Also hides lines clamped past max health.
        local mask = host:CreateMaskTexture()
        mask:SetTexture(WHITE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        -- clipMask: the host's own bar-shape mask (e.g. Platynator's rounded
        -- borders), so lines don't poke out past the corners.
        ticks = { holder = holder, mask = mask, clipMask = clipMask, lines = {} }
        if raise then
            ticks.top = CreateFrame("Frame", nil, host)
            ticks.top:SetAllPoints(host)
        end
        hostTicks[host] = ticks
    end
    -- The bar's level can change while it's pooled, so set it each time.
    local level = ticks.top and Plain(host:GetFrameLevel())
    if level and raise then ticks.top:SetFrameLevel(level + raise) end
    return ticks
end

local function GetLine(ticks, host, i)
    local line = ticks.lines[i]
    if not line then
        local bar = CreateFrame("StatusBar", nil, ticks.holder)
        bar:SetAllPoints(host)
        bar:SetStatusBarTexture(WHITE)
        bar:SetStatusBarColor(0, 0, 0, 0) -- invisible; only its fill edge is used
        local fill = bar:GetStatusBarTexture()
        local layer, sublevel = TickLayer(ticks, host)
        local tex = (ticks.top or host):CreateTexture(nil, layer, nil, sublevel)
        tex:SetTexture(WHITE) -- a file texture (not a color texture) so the mask applies
        tex:AddMaskTexture(ticks.mask)
        if ticks.clipMask then tex:AddMaskTexture(ticks.clipMask) end
        line = { bar = bar, tex = tex, fill = fill }
        ticks.lines[i] = line
    end
    return line
end

local function HideTicks(host)
    local ticks = host and hostTicks[host]
    if not ticks then return end
    for _, line in ipairs(ticks.lines) do line.tex:Hide() end
end

-- The health bar's own (possibly secret) max. Not always UnitHealthMax:
-- Platynator, for one, adds absorb shields to the bar's max. Read from the
-- bar so the trail and ticks always line up with what it draws.
local function HostMax(t, unit)
    local _, max = t.host:GetMinMaxValues()
    -- Only a plain value may be compared; a secret max is always usable.
    if not IsSecret(max) and max == nil then max = UnitHealthMax(unit) end
    return max
end

-- Pass a (possibly secret) max health to every line; no math on it.
-- The value is reapplied after the range, since StatusBars clamp on SetValue.
local function SetTicksMax(t, unit)
    local ticks = t.host and hostTicks[t.host]
    if not ticks or not t.tickTier then return end
    local max = HostMax(t, unit)
    for i = 1, t.tickTier.lines do
        local line = ticks.lines[i]
        line.bar:SetMinMaxValues(0, max)
        line.bar:SetValue(line.hp)
    end
end

-- Each frame group has its own trail and ticks settings. A group is attached
-- when either is on; with the trail off its fill is hidden (see ShowTrailFill).
local function TicksWanted(t)
    return db.ticks[t.group] and true or false
end

local function GroupWanted(group)
    return (db.frames[group] or db.ticks[group]) and true or false
end

-- Lines are anchored for a bar that fills left to right.
local function GetFill(host)
    return host:GetOrientation(), host:GetReverseFill()
end

local function FillsLeftToRight(host)
    local ok, orientation, reverse = pcall(GetFill, host)
    if not ok then return true end
    return Plain(orientation) ~= "VERTICAL" and not Plain(reverse)
end

local function SetupTicks(t, unit)
    local host = t.host
    if not TicksWanted(t) or not FillsLeftToRight(host) then
        t.tickTier = nil
        deferredTicks[t] = nil
        HideTicks(host)
        return
    end
    local tier = TierForUnit(unit)
    -- Blizzard unit frames are secure: make new frames on them only out of
    -- combat. Existing lines can be reused in combat.
    if t.group ~= "nameplates" and InCombatLockdown() then
        local existing = hostTicks[host]
        if not existing or #existing.lines < tier.lines then
            t.tickTier = nil
            deferredTicks[t] = true
            HideTicks(host)
            return
        end
    end
    deferredTicks[t] = nil
    local ticks = GetTicks(host, t.info and t.info.clipMask, t.info and t.info.tickRaise)
    t.tickTier = tier

    -- Re-anchor each time: some addons swap the fill texture when restyling.
    local fill = host:GetStatusBarTexture()
    ticks.mask:ClearAllPoints()
    ticks.mask:SetAllPoints(fill or host)

    for i, line in ipairs(ticks.lines) do
        if i > tier.lines then line.bar:Hide(); line.tex:Hide() end
    end
    -- The fill's layer can change with a restyle; keep lines just above it.
    local layer, sublevel = TickLayer(ticks, host)
    for i = 1, tier.lines do
        local line = GetLine(ticks, host, i)
        line.tex:SetDrawLayer(layer, sublevel)
        -- Every `every`-th line is thick. Computed from the whole-number thick
        -- spacing, since thin spacing can be fractional.
        local hp = i * tier.major / tier.every
        local isMajor = i % tier.every == 0
        line.tex:SetVertexColor(unpack(isMajor and db.majorTickColor or db.tickColor))
        SetPixelWidth(line.tex, isMajor and MAJOR_TICK_WIDTH or TICK_WIDTH)
        -- Thick lines span the full height; thin lines only the top half.
        line.tex:ClearAllPoints()
        line.tex:SetPoint("TOPLEFT", line.fill, "TOPRIGHT")
        line.tex:SetPoint("BOTTOMLEFT", line.fill, isMajor and "BOTTOMRIGHT" or "RIGHT")
        line.hp = hp
        line.bar:Show()
        line.tex:Show()
    end
    SetTicksMax(t, unit) -- sets range, then each line's value
end

---------------------------------------------------------------------------
-- Trail bars
---------------------------------------------------------------------------

-- Keep the trail's range in step with its host bar. Some addons (Platynator)
-- change the bar's max when absorb shields come and go; the values are passed
-- straight through, so they may be secret.
local hostTrail = {}   -- [host] = trail currently attached to it
local hookedHosts = {} -- [host] = { range = true, style = true } hooks already added

local function OnHostRange(host, lo, hi)
    local t = hostTrail[host]
    if t and t.unit and t.host == host then
        t.bar:SetMinMaxValues(lo, hi)
    end
end

local function SetTrailClipMask(t, mask)
    if t.clipMask == mask then return end
    local fill, bg = t.bar:GetStatusBarTexture(), t.bar.bg
    if t.clipMask then
        fill:RemoveMaskTexture(t.clipMask)
        bg:RemoveMaskTexture(t.clipMask)
    end
    if mask then
        fill:AddMaskTexture(mask)
        bg:AddMaskTexture(mask)
    end
    t.clipMask = mask
end

-- Put the trail directly behind its host bar (same size, strata, one level down).
local function PlaceTrail(t)
    local bar, host = t.bar, t.host
    bar:SetParent(host:GetParent())
    bar:ClearAllPoints()
    bar:SetAllPoints(host)
    bar:SetFrameStrata(host:GetFrameStrata())
    bar:SetFrameLevel(math.max(host:GetFrameLevel() - 1, 0))
    -- Drain the same way the host fills (e.g. vertical raid frame bars).
    local ok, orientation, reverse = pcall(GetFill, host)
    if ok then
        orientation, reverse = Plain(orientation), Plain(reverse)
        if orientation then bar:SetOrientation(orientation) end
        if reverse ~= nil then bar:SetReverseFill(reverse and true or false) end
    end
end

-- (Re)draw a trail's ticks; reports an error once per session.
local function DrawTicks(t, unit)
    HideTicks(t.host)
    local ok, err = pcall(SetupTicks, t, unit)
    if not ok and not tickErrorShown then
        tickErrorShown = true
        print("Health Trail: could not draw ticks: " .. tostring(err))
    end
end

-- Redo placement, background and ticks after the host addon restyled its bar.
local function Resync(t)
    t.resyncQueued = false
    if not t.unit then return end
    PlaceTrail(t)
    t.bar:SetShown(t.host:IsShown())
    HideHostBackground(t.host, t.info)
    DrawTicks(t, t.unit)
end

-- A restyle calls several of the hooked methods in a row; resync once, a
-- frame later, after the addon has finished.
local function OnHostRestyle(host)
    local t = hostTrail[host]
    if not t or not t.unit or t.host ~= host or t.resyncQueued then return end
    t.resyncQueued = true
    C_Timer.After(0, function()
        if t.host == host then Resync(t) else t.resyncQueued = false end
    end)
end

-- Hooks only on addon bars that need them (never Blizzard's secure bars).
local function HookHost(host, info)
    if not info then return end
    local hooks = hookedHosts[host]
    if not hooks then
        hooks = {}
        hookedHosts[host] = hooks
    end
    if info.followRange and not hooks.range then
        hooks.range = true
        hooksecurefunc(host, "SetMinMaxValues", OnHostRange)
    end
    if info.followStyle and not hooks.style then
        hooks.style = true
        hooksecurefunc(host, "SetStatusBarTexture", OnHostRestyle)
        hooksecurefunc(host, "SetSize", OnHostRestyle)
        hooksecurefunc(host, "Show", OnHostRestyle)
        hooksecurefunc(host, "Hide", OnHostRestyle)
    end
end

-- The atlas of the host's fill, for info.matchFill (nil if it has none).
local function FillAtlas(host)
    local fill = host:GetStatusBarTexture()
    if not fill or not fill.GetAtlas then return nil end
    local ok, atlas = pcall(fill.GetAtlas, fill)
    atlas = ok and Plain(atlas) or nil
    if type(atlas) ~= "string" or atlas == "" then return nil end
    return atlas
end

-- Colours, and for info.matchFill the shape: Blizzard's player and target
-- bars use shaped artwork with transparent edges, so a plain rectangle shows
-- past them. The trail and its background then use the same atlas,
-- desaturated and tinted with the trail and background colours.
local function ApplyTrailLook(t)
    local fill, bg = t.bar:GetStatusBarTexture(), t.bar.bg
    local atlas = t.info and t.info.matchFill and FillAtlas(t.host) or nil
    if atlas ~= t.shapeAtlas then
        t.shapeAtlas = atlas
        if atlas then
            fill:SetAtlas(atlas)
            bg:SetAtlas(atlas)
        else
            fill:SetTexture(WHITE)
            bg:SetTexture(WHITE)
        end
        fill:SetDesaturated(atlas and true or false)
        bg:SetDesaturated(atlas and true or false)
    end
    t.bar:SetStatusBarColor(unpack(db.trailColor))
    bg:SetVertexColor(unpack(db.bgColor))
end

local function GetTrail(owner, host, info)
    local t = trails[owner]
    if not t then
        local bar = CreateFrame("StatusBar")
        bar.isHealthTrail = true
        bar:SetStatusBarTexture(WHITE)
        local bg = bar:CreateTexture(nil, "BACKGROUND")
        bg:SetTexture(WHITE)
        bg:SetAllPoints()
        bar.bg = bg
        t = { bar = bar, token = 0, owner = owner }
        trails[owner] = t
    end

    if t.host and t.host ~= host then
        HideTicks(t.host)
        if hostTrail[t.host] == t then hostTrail[t.host] = nil end
    end
    t.host = host
    t.info = info
    ApplyTrailLook(t)
    hostTrail[host] = t
    HookHost(host, info)
    SetTrailClipMask(t, info and info.clipMask)
    PlaceTrail(t)
    return t
end

local function Snap(t, unit)
    t.token = t.token + 1          -- cancels any pending drain
    t.timerRunning = false
    t.pending = nil
    t.bar:SetMinMaxValues(0, HostMax(t, unit))
    t.bar:SetValue(UnitHealth(unit))
    t.bar:SetShown(t.host:IsShown()) -- e.g. Threat Plates' name-only mode hides the bar
end

-- Keep unitTrails in step with t.unit.
local function SetTrailUnit(t, unit)
    if t.unit == unit then return end
    local old = t.unit and unitTrails[t.unit]
    if old then old[t] = nil end
    t.unit = unit
    if unit then
        local set = unitTrails[unit]
        if not set then
            set = {}
            unitTrails[unit] = set
        end
        set[t] = true
    end
end

-- For info.drawOnHost: a texture on the host bar, just below its fill, that
-- covers the (invisible) trail bar's fill, so it drains with it. Placed by the
-- game, like the ticks, so it never reads health.
local function HostTrailTexture(t)
    local host, tex = t.host, t.hostTex
    if tex and t.hostTexOn ~= host then
        tex:Hide()
        tex = nil
    end
    if not tex then
        tex = host:CreateTexture(nil, "ARTWORK")
        tex:SetAllPoints(t.bar:GetStatusBarTexture())
        t.hostTex, t.hostTexOn = tex, host
    end
    local layer, sub = "ARTWORK", -1
    local fill = host:GetStatusBarTexture()
    if fill then
        local l, s = fill:GetDrawLayer()
        l, s = Plain(l), Plain(s)
        if l and s then layer, sub = l, math.max(s - 1, -8) end
    end
    tex:SetDrawLayer(layer, sub)
    return tex
end

-- For info.pastFill: a texture covering the (invisible) trail bar's fill, in a
-- frame clipped to the part of the bar past the host's fill edge, so it only
-- shows where the trail is ahead of current health. Placed by the game, so it
-- never reads health.
local function PastFillTexture(t)
    local past = t.past
    if not past then
        local clip = CreateFrame("Frame", nil, t.bar)
        clip:SetClipsChildren(true)
        local holder = CreateFrame("Frame", nil, clip)
        holder:SetAllPoints(t.bar)
        local tex = holder:CreateTexture(nil, "ARTWORK")
        tex:SetTexture(WHITE) -- a file texture (not a color texture) so masks apply
        tex:SetAllPoints(t.bar:GetStatusBarTexture())
        past = { clip = clip, holder = holder, tex = tex }
        t.past = past
    end
    local host = t.host
    past.clip:ClearAllPoints()
    past.clip:SetPoint("TOPLEFT", host:GetStatusBarTexture() or host, "TOPRIGHT")
    past.clip:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT")
    -- Children start a level above their parent; keep them at the trail's.
    local level = Plain(t.bar:GetFrameLevel())
    if level then
        past.clip:SetFrameLevel(level)
        past.holder:SetFrameLevel(level)
    end
    if past.mask ~= t.clipMask then
        if past.mask then past.tex:RemoveMaskTexture(past.mask) end
        if t.clipMask then past.tex:AddMaskTexture(t.clipMask) end
        past.mask = t.clipMask
    end
    return past.tex
end

-- Show or hide the trail itself (its group's trail setting). With the trail
-- off, a trail bar keeps its background (it stands in for the host's hidden
-- one) but its fill is invisible.
local function ShowTrailFill(t)
    local on = db.frames[t.group] and true or false
    local fill = t.bar:GetStatusBarTexture()
    if t.info and t.info.drawOnHost then
        fill:SetAlpha(0)       -- the trail bar only positions the texture
        t.bar.bg:SetAlpha(0)   -- the frame's own background stays
        local tex = HostTrailTexture(t)
        tex:SetColorTexture(unpack(db.trailColor))
        tex:SetShown(on)
        if t.past then t.past.tex:Hide() end
    elseif t.info and t.info.pastFill then
        fill:SetAlpha(0)       -- the trail bar only positions the texture
        t.bar.bg:SetAlpha(1)
        local tex = PastFillTexture(t)
        tex:SetVertexColor(unpack(db.trailColor))
        tex:SetShown(on)
        if t.hostTex then t.hostTex:Hide() end
    else
        fill:SetAlpha(on and 1 or 0)
        t.bar.bg:SetAlpha(1)
        if t.hostTex then t.hostTex:Hide() end
        if t.past then t.past.tex:Hide() end
    end
end

-- Put a trail behind `host` showing `unit`, for a nameplate or unit frame.
local function AttachTo(owner, host, info, unit, group)
    local t = GetTrail(owner, host, info)
    t.group = group
    ShowTrailFill(t)
    SetTrailUnit(t, unit)
    HideHostBackground(host, info)
    Snap(t, unit)
    DrawTicks(t, unit)
    return t
end

local function DetachFrom(owner)
    local t = owner and trails[owner]
    if not t then return end
    t.token = t.token + 1
    t.timerRunning = false
    SetTrailUnit(t, nil)
    t.bar:Hide()
    t.tickTier = nil
    deferredTicks[t] = nil
    HideTicks(t.host)
    if t.hostTex then t.hostTex:Hide() end
end

local function Attach(unit)
    if not GroupWanted("nameplates") then return end
    local plate = C_NamePlate.GetNamePlateForUnit(unit)
    if not plate or plate:IsForbidden() then return end

    local host, info, noScan = KnownHealthBar(plate)
    if not host and not noScan then host = ScanForHealthBar(plate, 1, nil) end
    if not host then return end

    AttachTo(plate, host, info, unit, "nameplates")
end

local function Detach(unit)
    DetachFrom(C_NamePlate.GetNamePlateForUnit(unit))
end

local function OnTrailHealth(t, unit, event)
    if t.group == "nameplates" then
        HideHostBackground(t.host, t.info) -- some addons re-show their background
    end
    t.bar:SetMinMaxValues(0, HostMax(t, unit))
    t.pending = UnitHealth(unit)   -- stored, never compared
    if event == "UNIT_MAXHEALTH" or event == "UNIT_ABSORB_AMOUNT_CHANGED" then
        -- The bar's max may include shields. Wait a frame so the nameplate
        -- addon has updated its bar before reading the range from it.
        C_Timer.After(0, function()
            if t.unit == unit then SetTicksMax(t, unit) end
        end)
        if event == "UNIT_ABSORB_AMOUNT_CHANGED" then return end -- health unchanged
    end

    if t.timerRunning then return end
    t.timerRunning = true
    local token = t.token

    C_Timer.After(db.linger, function()
        if t.token ~= token then return end -- plate was reused or removed
        t.timerRunning = false
        if EASE then
            t.bar:SetValue(t.pending, EASE)
        else
            t.bar:SetValue(t.pending)
        end
    end)
end

-- A unit can be on several frames at once (e.g. player frame and party frame).
local function OnHealth(unit, event)
    local set = unitTrails[unit]
    if not set then return end
    for t in pairs(set) do
        if t.unit == unit then OnTrailHealth(t, unit, event) end
    end
end

---------------------------------------------------------------------------
-- Blizzard unit frames
-- These frames are secure: Health Trail only reads their fields, never writes
-- to them or hooks their methods. A trail's frames are first made out of
-- combat; a frame that needs one in combat gets it when combat ends.
---------------------------------------------------------------------------

local BAR_KEYS = { "healthbar", "HealthBar", "healthBar" }

-- The health bar of a Blizzard unit frame, or `fallback` (a global name).
local function FindFrameBar(frame, fallback)
    for _, key in ipairs(BAR_KEYS) do
        local bar = frame[key]
        if IsStatusBar(bar) then return bar end
    end
    local c = frame.HealthBarsContainer
    if type(c) == "table" and IsStatusBar(c.HealthBar) then return c.HealthBar end
    local bar = fallback and _G[fallback]
    if IsStatusBar(bar) then return bar end
end

-- Blizzard's player, target, focus, party and boss bars are taller than they
-- look: a HealthBarMask (on the bar's container, or on the bar itself) shapes
-- the fill. The trail and ticks are clipped to the same mask, so they don't
-- show above or below the bar. Read only; nothing is hooked or changed.
local staticInfo = setmetatable({}, { __mode = "k" }) -- [host] = info
local function StaticFrameInfo(host)
    local info = staticInfo[host]
    if info then return info end
    local mask
    for _, holder in ipairs({ host, host:GetParent() }) do
        local m = type(holder) == "table" and holder.HealthBarMask
        if type(m) == "table" and m.GetObjectType and not m:IsForbidden()
            and Plain(m:GetObjectType()) == "MaskTexture" then
            mask = m
            break
        end
    end
    if not mask then return nil end
    info = { layout = "Blizzard unit frame", clipMask = mask, matchFill = true }
    staticInfo[host] = info
    return info
end

-- { frame, group, barName } for each fixed Blizzard unit frame that exists.
local function StaticFrames()
    local list = {}
    local function add(frame, group, barName)
        if type(frame) == "table" then list[#list + 1] = { frame = frame, group = group, barName = barName } end
    end
    add(PlayerFrame, "player", "PlayerFrameHealthBar")
    add(TargetFrame, "target", "TargetFrameHealthBar")
    add(FocusFrame, "target", "FocusFrameHealthBar")
    for i = 1, 4 do
        local frame = type(PartyFrame) == "table" and PartyFrame["MemberFrame" .. i] or _G["PartyMemberFrame" .. i]
        add(frame, "party", "PartyMemberFrame" .. i .. "HealthBar")
    end
    for i = 1, 8 do
        add(_G["Boss" .. i .. "TargetFrame"], "boss", "Boss" .. i .. "TargetFrameHealthBar")
    end
    return list
end

-- Compact (raid-style) party and raid frames, met through the hooks below.
-- Blizzard nameplates are CompactUnitFrames too: they're named NamePlate...,
-- so the name check leaves them out.
local compactFrames = {} -- [frame] = "party" | "raid"

local function CompactGroup(frame)
    local name = frame:GetName()
    if type(name) ~= "string" then return end
    if name:find("^CompactParty") then return "party" end
    if name:find("^CompactRaid") then return "raid" end
end

local function FrameUnit(frame, ...)
    for i = 1, select("#", ...) do
        local unit = Plain(frame[select(i, ...)])
        if type(unit) == "string" and unit ~= "" and not unit:find("^nameplate") then return unit end
    end
end

local attachAfterCombat = false

-- Attach, keep, re-snap (force) or detach one unit frame's trail.
-- info: only ever { layout, drawOnHost or clipMask } here, so no hooks go on
-- Blizzard's bars.
local function UpdateUnitFrame(frame, host, unit, group, force, info)
    if not (host and unit and GroupWanted(group) and UnitExists(unit)) then
        DetachFrom(frame)
        return
    end
    local t = trails[frame]
    if t and t.unit == unit and t.host == host and not force then return end
    if not t and InCombatLockdown() then
        attachAfterCombat = true
        return
    end
    AttachTo(frame, host, info, unit, group)
end

-- Compact (raid-style) frames: the bar shares the unit frame's level, and so
-- does the raid group's border panel behind the members. A trail one level
-- below the bar is covered by that panel and by the frame's own background,
-- so the trail is drawn on the bar instead (see ShowTrailFill).
local COMPACT_INFO = { layout = "Blizzard compact", drawOnHost = true }

local function CheckStaticFrame(entry, force)
    local frame = entry.frame
    if frame:IsForbidden() then return end
    local unit = FrameUnit(frame, "unit")
    local resnap = unit and (force[unit] or (force.roster and entry.group == "party"))
    local host = FindFrameBar(frame, entry.barName)
    UpdateUnitFrame(frame, host, unit, entry.group, resnap, host and StaticFrameInfo(host))
end

local function CheckCompactFrame(frame, group, force)
    if frame:IsForbidden() then return end
    local unit = FrameUnit(frame, "displayedUnit", "unit")
    local host = IsStatusBar(frame.healthBar) and frame.healthBar or nil
    UpdateUnitFrame(frame, host, unit, group, force.roster or (unit and force[unit]), COMPACT_INFO)
end

-- Check every unit frame. force: { [unit] = true, roster = true } re-snaps
-- trails whose unit token now means someone else (new target, roster change).
local function ScanUnitFrames(force)
    force = force or {}
    for _, entry in ipairs(StaticFrames()) do
        local ok, err = pcall(CheckStaticFrame, entry, force)
        if not ok and not tickErrorShown then
            tickErrorShown = true
            print("Health Trail: could not attach to a unit frame: " .. tostring(err))
        end
    end
    for frame, group in pairs(compactFrames) do
        pcall(CheckCompactFrame, frame, group, force)
    end
end

-- Many events can arrive together; scan once, a frame later, once the
-- unit frames have updated.
local scanQueued, scanForce = false, {}
local function QueueScan(forceUnit)
    if forceUnit then scanForce[forceUnit] = true end
    if scanQueued then return end
    scanQueued = true
    C_Timer.After(0, function()
        scanQueued = false
        local force = scanForce
        scanForce = {}
        ScanUnitFrames(force)
    end)
end

local function OnCompactFrameChanged(frame)
    if type(frame) ~= "table" or compactFrames[frame] then
        if compactFrames[frame] then QueueScan() end
        return
    end
    local ok, group = pcall(CompactGroup, frame)
    if ok and group then
        compactFrames[frame] = group
        QueueScan()
    end
end

local function HookCompactFrames()
    if CompactUnitFrame_SetUnit then hooksecurefunc("CompactUnitFrame_SetUnit", OnCompactFrameChanged) end
    if CompactUnitFrame_UpdateAll then hooksecurefunc("CompactUnitFrame_UpdateAll", OnCompactFrameChanged) end
end

local function OnCombatEnded()
    if attachAfterCombat then
        attachAfterCombat = false
        ScanUnitFrames()
    end
    local waiting = {}
    for t in pairs(deferredTicks) do waiting[#waiting + 1] = t end
    for _, t in ipairs(waiting) do
        deferredTicks[t] = nil
        if t.unit then DrawTicks(t, t.unit) end
    end
end

---------------------------------------------------------------------------
-- API for the options window and minimap button
---------------------------------------------------------------------------

-- Re-apply colours and ticks to every active nameplate after a setting changes.
function ns.Refresh()
    for _, t in pairs(trails) do
        if t.host then ApplyTrailLook(t) end
        if t.group then ShowTrailFill(t) end
        if t.unit then DrawTicks(t, t.unit) end
    end
    if ns.RefreshOptions then ns.RefreshOptions() end
end

-- Attach to every nameplate on screen, or detach from all of them.
local function RescanNameplates()
    local wanted = GroupWanted("nameplates")
    for owner, t in pairs(trails) do
        if t.group == "nameplates" and not wanted then DetachFrom(owner) end
    end
    if not wanted then return end
    for i = 1, 40 do
        local unit = "nameplate" .. i
        if UnitExists(unit) then Attach(unit) end
    end
end

-- Attach or detach a group's frames after its settings change, then redraw.
local function ApplyGroup(group)
    if group == "nameplates" then RescanNameplates() else ScanUnitFrames() end
    ns.Refresh()
end

-- Turn the trail on or off for a frame group (a key of ns.FRAME_GROUPS).
function ns.SetFrameGroup(group, on)
    db.frames[group] = on and true or false
    ApplyGroup(group)
end

-- Turn health ticks on or off for a frame group.
function ns.SetGroupTicks(group, on)
    db.ticks[group] = on and true or false
    ApplyGroup(group)
end

-- Refresh shortly after the last call (for sliders being dragged).
local refreshToken = 0
function ns.QueueRefresh()
    refreshToken = refreshToken + 1
    local token = refreshToken
    C_Timer.After(0.25, function()
        if token == refreshToken then ns.Refresh() end
    end)
end

-- Nameplate ticks (the /healthtrail ticks command and the minimap button).
function ns.SetShowTicks(on)
    ns.SetGroupTicks("nameplates", on)
end

-- Reset everything except the minimap button's position and visibility.
function ns.ResetDefaults()
    for k, v in pairs(DEFAULTS) do
        if k ~= "minimap" then db[k] = Copy(v) end
    end
    RescanNameplates()
    ScanUnitFrames()
    -- Level spacing is on by default: start from the spacing for this level.
    if not (db.autoLevelSpacing and ns.ApplyLevelSpacing()) then ns.Refresh() end
end

---------------------------------------------------------------------------
-- Setup window (Options.lua): the per-group trail and tick toggles, and the
-- level spacing question if it hasn't been asked. Shown once on a
-- character's first start (db.setupPending = "new") and once after an update
-- that added settings ("update"). db.setupPending and db.autoLevelAsked
-- aren't in DEFAULTS, so "Reset to defaults" doesn't show it again.
---------------------------------------------------------------------------

-- The UI is hidden during cinematics (a new character's intro, for one), and
-- Escape skips them, which would also close the window unseen.
local function UIHidden()
    if InCinematic and InCinematic() then return true end
    if IsInCinematicScene and IsInCinematicScene() then return true end
    return UIParent ~= nil and not UIParent:IsVisible()
end

local function MaybeShowSetup()
    local reason, askLevel = db.setupPending, not db.autoLevelAsked
    if not (reason or askLevel) or not ns.ShowSetup then return end
    if UIHidden() then
        C_Timer.After(2, MaybeShowSetup) -- try again once the UI is back
        return
    end
    local ok, shown = pcall(ns.ShowSetup, reason or "new", askLevel)
    if not ok then
        print("Health Trail: could not open the setup window: " .. tostring(shown))
        return
    end
    if shown then
        db.setupPending = nil   -- only once it was actually seen
        db.autoLevelAsked = true
    end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("NAME_PLATE_UNIT_ADDED")
f:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
f:RegisterEvent("UNIT_HEALTH")
f:RegisterEvent("UNIT_MAXHEALTH")
f:RegisterEvent("UNIT_ABSORB_AMOUNT_CHANGED")
f:RegisterEvent("PLAYER_LEVEL_UP")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("PLAYER_REGEN_ENABLED")
-- Unit frame changes. Not every client has every event, so each is optional.
local UNIT_FRAME_EVENTS = {
    "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED", "GROUP_ROSTER_UPDATE",
    "INSTANCE_ENCOUNTER_ENGAGE_UNIT", "UNIT_TARGETABLE_CHANGED",
    "UNIT_ENTERED_VEHICLE", "UNIT_EXITED_VEHICLE",
}
for _, event in ipairs(UNIT_FRAME_EVENTS) do pcall(f.RegisterEvent, f, event) end
local askedThisSession = false
local applyLevelAtLogin = false -- first start: level spacing is on by default

f:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= "HealthTrail" then return end
        -- Settings are per character (HealthTrailCharDB). HealthTrailDB holds
        -- the settings from before that change, account wide: a character
        -- with no settings of its own starts from a copy of them.
        local firstStart = type(HealthTrailCharDB) ~= "table" and type(HealthTrailDB) ~= "table"
        if type(HealthTrailCharDB) ~= "table" then
            HealthTrailCharDB = type(HealthTrailDB) == "table" and Copy(HealthTrailDB) or {}
        end
        db = HealthTrailCharDB
        -- Setup window: on first start, and after updating from before the
        -- per-group trail and tick toggles (settings version 3).
        if firstStart then
            db.setupPending = "new"
            applyLevelAtLogin = true -- the player's level isn't known yet
        elseif (db.version or 0) < 3 and not db.setupPending then
            db.setupPending = "update"
        end
        if not db.version then
            -- Pre-options builds saved black tick colours; start from the new grey.
            db.tickColor, db.majorTickColor = nil, nil
        end
        if (db.version or 0) < 2 and type(db.tickSpacing) == "table" then
            -- Version 1 saved custom values as THIN spacing; convert to thick.
            local every = db.majorEvery
            if every ~= 10 and every ~= 4 and every ~= 2 then every = 10 end
            for _, s in pairs(db.tickSpacing) do
                if type(s) == "table" and tonumber(s.custom) then
                    s.custom = math.floor(tonumber(s.custom) * every)
                end
            end
        end
        if (db.version or 0) < 3 and type(db.ticks) ~= "table" then
            -- Version 2 had one tick switch for nameplates (showTicks) and
            -- one for every unit frame group (unitFrameTicks).
            local plates, unitFrames = db.showTicks ~= false, db.unitFrameTicks ~= false
            db.ticks = {}
            for _, g in ipairs(ns.FRAME_GROUPS) do
                if g.key == "nameplates" then db.ticks[g.key] = plates else db.ticks[g.key] = unitFrames end
            end
        end
        db.showTicks, db.unitFrameTicks = nil, nil
        db.version = DB_VERSION
        ApplyDefaults(db, DEFAULTS)
        ns.db = db
        f:UnregisterEvent("ADDON_LOADED")

        if ns.InitOptions then ns.InitOptions() end
        if ns.InitMinimap then ns.InitMinimap() end
        HookCompactFrames()
    elseif not db then
        return
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        -- Defer one frame so the nameplate addon has built/shown its bar.
        local unit = arg1
        C_Timer.After(0, function()
            if UnitExists(unit) then Attach(unit) end
        end)
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        Detach(arg1)
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- Every loading screen: frames and their units may have changed.
        QueueScan("roster")
        if applyLevelAtLogin then
            applyLevelAtLogin = false
            if db.autoLevelSpacing then ns.ApplyLevelSpacing() end
        end
        if not askedThisSession then
            -- Once per session, a moment after the loading screen.
            askedThisSession = true
            C_Timer.After(3, MaybeShowSetup)
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        OnCombatEnded()
    elseif event == "PLAYER_TARGET_CHANGED" then
        QueueScan("target")
    elseif event == "PLAYER_FOCUS_CHANGED" then
        QueueScan("focus")
    elseif event == "GROUP_ROSTER_UPDATE" then
        QueueScan("roster") -- party/raid tokens may now be different people
    elseif event == "INSTANCE_ENCOUNTER_ENGAGE_UNIT" then
        for i = 1, 8 do QueueScan("boss" .. i) end
    elseif event == "UNIT_TARGETABLE_CHANGED" or event == "UNIT_ENTERED_VEHICLE"
        or event == "UNIT_EXITED_VEHICLE" then
        if type(arg1) == "string" and not arg1:find("^nameplate") then QueueScan(arg1) end
    elseif event == "PLAYER_LEVEL_UP" then
        -- arg1 is the new level (UnitLevel may not have caught up yet).
        if db.autoLevelSpacing then
            local level = ns.ApplyLevelSpacing(arg1)
            if level then
                print(("Health Trail: tick spacing updated for level %d."):format(level))
            end
        end
    elseif type(arg1) == "string" then -- UNIT_HEALTH, UNIT_MAXHEALTH, UNIT_ABSORB_AMOUNT_CHANGED
        OnHealth(arg1, event)
    end
end)

---------------------------------------------------------------------------
-- /healthtrail <seconds>
---------------------------------------------------------------------------

SLASH_HEALTHTRAIL1 = "/healthtrail"
SlashCmdList.HEALTHTRAIL = function(msg)
    msg = strtrim(msg or ""):lower()
    if msg == "debug frames" then
        local function name(frame)
            local ok, n = pcall(frame.GetName, frame)
            return ok and n or "<unnamed>"
        end
        print("Health Trail debug: unit frames" .. (InCombatLockdown() and " (in combat)" or ""))
        local count = 0
        for owner, t in pairs(trails) do
            if t.group ~= "nameplates" and t.unit then
                count = count + 1
                local tier = t.tickTier
                print(("  %s: %s on %s, bar %s, ticks %s"):format(t.group, t.unit, name(owner), name(t.host),
                    tier and (tier.kind .. " " .. tier.lines .. " lines")
                        or (deferredTicks[t] and "after combat") or "off"))
                -- Draw order: what could hide the trail.
                local function plain(v) local p = Plain(v); return p == nil and "?" or tostring(p) end
                local onHost = ""
                if t.info and t.info.drawOnHost and t.hostTex then
                    local layer, sub = t.hostTex:GetDrawLayer()
                    onHost = (", drawn on bar: visible %s, layer %s %s"):format(plain(t.hostTex:IsVisible()),
                        plain(layer), plain(sub))
                end
                print(("    levels: frame %s, bar %s, trail %s; strata: bar %s, trail %s; trail visible %s, fill alpha %s%s")
                    :format(plain(owner:GetFrameLevel()), plain(t.host:GetFrameLevel()), plain(t.bar:GetFrameLevel()),
                        plain(t.host:GetFrameStrata()), plain(t.bar:GetFrameStrata()), plain(t.bar:IsVisible()),
                        plain(t.bar:GetStatusBarTexture():GetAlpha()), onHost))
            end
        end
        if count == 0 then print("  none attached") end
        -- Raid-style frames seen through Blizzard's hooks but without a trail.
        for frame, group in pairs(compactFrames) do
            local t = trails[frame]
            if not (t and t.unit) then
                local ok, unit = pcall(FrameUnit, frame, "displayedUnit", "unit")
                local shown = Plain(frame:IsShown())
                print(("  %s: %s seen, not attached (unit %s, shown %s)"):format(group, name(frame),
                    ok and tostring(unit) or "?", tostring(shown)))
            end
        end
        local groups = {}
        for _, g in ipairs(ns.FRAME_GROUPS) do
            local on = {}
            if db.frames[g.key] then on[#on + 1] = "trail" end
            if db.ticks[g.key] then on[#on + 1] = "ticks" end
            groups[#groups + 1] = g.key .. " " .. (#on > 0 and table.concat(on, "+") or "off")
        end
        print("  settings: " .. table.concat(groups, ", "))
        return
    end

    if msg == "debug" then
        local function show(v)
            if IsSecret(v) then return "<secret>" end
            return tostring(v)
        end
        local plate = C_NamePlate.GetNamePlateForUnit("target")
        if not plate then print("Health Trail debug: target has no nameplate"); return end
        local t = trails[plate]
        if not t or not t.host then print("Health Trail debug: no health bar attached to target's plate"); return end
        local host, unit = t.host, t.unit
        local fill = host:GetStatusBarTexture()
        local ticks = hostTicks[host]
        print("Health Trail debug:")
        print("  unit:", show(unit), " health bar:", show(host:GetName() or "<unnamed>"),
            " layout:", t.info and t.info.layout or "generic")
        if unit then
            print("  health:", show(UnitHealth(unit)), " max:", show(UnitHealthMax(unit)))
        end
        print("  bar width:", show(host:GetWidth()), " fill width:", fill and show(fill:GetWidth()) or "<no fill>")
        if unit then
            print("  player:", show(UnitIsPlayer(unit)), " classification:", show(UnitClassification(unit)),
                " level:", show(UnitLevel(unit)))
        end
        local tier = t.tickTier
        print("  ticks:", show(db.ticks.nameplates), " trail:", show(db.frames.nameplates), " type:", tier and tier.kind or "nil",
            " spacing:", tier and (tier.minor .. "/" .. tier.major) or "nil",
            " lines:", tier and tier.lines or 0)
        if ticks then
            local first = ticks.lines[1]
            if first then
                local layer, sub = first.tex:GetDrawLayer()
                print("  first line visible:", show(first.tex:IsVisible()), " width:", show(first.tex:GetWidth()),
                    " layer:", show(layer), show(sub))
            end
            local fill = host:GetStatusBarTexture()
            if fill then
                local layer, sub = fill:GetDrawLayer()
                print("  bar fill layer:", show(layer), show(sub))
            end
            for _, region in ipairs({ host:GetRegions() }) do
                if Plain(region:GetObjectType()) == "FontString" then
                    local layer, sub = region:GetDrawLayer()
                    print("  text on bar:", show(region:GetText()), " layer:", show(layer), show(sub))
                end
            end
        end
        return
    end

    local tickArg = msg:match("^ticks?%s*(%a*)$")
    if tickArg then
        local on
        if tickArg == "on" then
            on = true
        elseif tickArg == "off" then
            on = false
        elseif tickArg == "" then
            on = not db.ticks.nameplates
        else
            print("Health Trail: usage /healthtrail ticks [on|off]")
            return
        end
        print("Health Trail: nameplate health ticks " .. (on and "on" or "off"))
        ns.SetShowTicks(on)
        return
    end

    if msg == "setup" then
        if not ns.ShowSetup then return end
        local ok, err = pcall(ns.ShowSetup, db.setupPending or "new", not db.autoLevelAsked)
        if not ok then print("Health Trail: could not open the setup window: " .. tostring(err)) end
        return
    end

    if msg == "" or msg == "options" or msg == "config" then
        if ns.ToggleOptions then ns.ToggleOptions() end
        return
    end

    if msg == "minimap" then
        if ns.SetMinimapShown then
            ns.SetMinimapShown(db.minimap.hide) -- hidden -> show, shown -> hide
            print("Health Trail: minimap button " .. (db.minimap.hide and "hidden" or "shown"))
        end
        return
    end

    local n = tonumber(msg)
    if n and n >= 0 and n <= 5 then
        db.linger = n
        if ns.RefreshOptions then ns.RefreshOptions() end
        print(("Health Trail: linger set to %.2f s"):format(n))
    else
        print(("Health Trail: linger is %.2f s, nameplate ticks are %s."):format(db.linger,
            db.ticks.nameplates and "on" or "off"))
        print("  /healthtrail - open options")
        print("  /healthtrail <0-5> - set linger seconds")
        print("  /healthtrail ticks [on|off] - health tick lines on nameplates")
        print("  /healthtrail minimap - show/hide the minimap button")
        print("  /healthtrail debug - diagnose the target's nameplate")
        print("  /healthtrail debug frames - list unit frames with a trail")
        print("  /healthtrail setup - open the setup window (trail and ticks per frame)")
    end
end
