-- A small stand-in for the parts of the WoW API that HealthTrail.lua uses.
-- Not a full emulation: frames keep the state the addon sets and reads back.
-- Calling a method the mock doesn't have fails with "attempt to call a nil
-- value (method ...)", so a new API call in the addon shows up here.

local M = {}

unpack = unpack or table.unpack -- WoW runs Lua 5.1

---------------------------------------------------------------------------
-- Objects
---------------------------------------------------------------------------

local Region, Texture, Frame, StatusBar = {}, {}, {}, {}

-- Look a method up through a chain of method tables. Missing keys are nil,
-- as on real frames (the addon probes fields like frame.HealthBar).
local function Class(...)
    local chain = { ... }
    return {
        __index = function(_, key)
            for _, methods in ipairs(chain) do
                local fn = methods[key]
                if fn ~= nil then return fn end
            end
        end,
    }
end

local TextureMeta = Class(Texture, Region)
local FrameMeta = Class(Frame, Region)
local StatusBarMeta = Class(StatusBar, Frame, Region)

-- Region: shared by textures and frames
function Region:GetName() return self._name end
function Region:GetObjectType() return self._type end
function Region:IsForbidden() return false end
function Region:GetParent() return self._parent end
function Region:Show() self._shown = true end
function Region:Hide() self._shown = false end
function Region:SetShown(on) self._shown = on and true or false end
function Region:IsShown() return self._shown end
function Region:IsVisible()
    local r = self
    while r do
        if not r._shown then return false end
        r = r._parent
    end
    return true
end
function Region:SetPoint(...) self._points[#self._points + 1] = { ... } end
function Region:ClearAllPoints() self._points = {} end
function Region:SetAllPoints(target) self._points = { { "ALL", target } } end
function Region:SetWidth(w) self._width = w end
function Region:GetWidth() return self._width end
function Region:SetHeight(h) self._height = h end
function Region:SetSize(w, h) self._width, self._height = w, h end
function Region:SetAlpha(a) self._alpha = a end
function Region:GetAlpha() return self._alpha end

-- Texture
-- A texture shows either a file or an atlas; setting one clears the other.
function Texture:SetTexture(path) self._texture, self._atlas = path, nil end
function Texture:SetAtlas(atlas) self._atlas, self._texture = atlas, nil end
function Texture:GetAtlas() return self._atlas end
function Texture:SetDesaturated(on) self._desaturated = on and true or false end
function Texture:SetColorTexture(r, g, b, a) self._color = { r, g, b, a } end
function Texture:SetVertexColor(r, g, b, a) self._vertexColor = { r, g, b, a } end
function Texture:SetDrawLayer(layer, sub) self._layer, self._sublevel = layer, sub end
function Texture:GetDrawLayer() return self._layer, self._sublevel end
function Texture:AddMaskTexture(mask) self._masks[mask] = true end
function Texture:RemoveMaskTexture(mask) self._masks[mask] = nil end

local function NewRegion(meta, objType, parent, name)
    return setmetatable({
        _type = objType, _parent = parent, _name = name, _shown = true,
        _points = {}, _width = 100, _alpha = 1,
    }, meta)
end

local function NewTexture(parent, layer, sublevel)
    local t = NewRegion(TextureMeta, "Texture", parent)
    t._layer, t._sublevel, t._masks = layer or "ARTWORK", sublevel or 0, {}
    parent._regions[#parent._regions + 1] = t
    return t
end

-- Frame
function Frame:SetParent(parent)
    local old = self._parent
    if old then
        for i, c in ipairs(old._children) do
            if c == self then table.remove(old._children, i); break end
        end
    end
    self._parent = parent
    if parent then parent._children[#parent._children + 1] = self end
end
function Frame:GetChildren() return unpack(self._children) end
function Frame:GetRegions() return unpack(self._regions) end
function Frame:CreateTexture(_, layer, _, sublevel) return NewTexture(self, layer, sublevel) end
function Frame:CreateMaskTexture()
    local t = NewTexture(self, "ARTWORK", 0)
    t._type = "MaskTexture"
    return t
end
function Frame:SetFrameStrata(s) self._strata = s end
function Frame:SetClipsChildren(on) self._clips = on and true or false end
function Frame:GetFrameStrata() return self._strata end
function Frame:SetFrameLevel(l) self._level = l end
function Frame:GetFrameLevel() return self._level end
function Frame:SetScript(name, fn) self._scripts[name] = fn end
function Frame:GetScript(name) return self._scripts[name] end
function Frame:RegisterEvent(event) self._events[event] = true end
function Frame:UnregisterEvent(event) self._events[event] = nil end

-- StatusBar
function StatusBar:SetStatusBarTexture(path)
    if not self._fill then self._fill = NewTexture(self, "ARTWORK", 0) end
    self._fill._texture = path
end
function StatusBar:GetStatusBarTexture() return self._fill end
function StatusBar:SetStatusBarColor(r, g, b, a) self._barColor = { r, g, b, a } end
function StatusBar:SetMinMaxValues(lo, hi) self._min, self._max = lo, hi end
function StatusBar:GetMinMaxValues() return self._min, self._max end
function StatusBar:SetValue(v)
    -- StatusBars clamp to their range, as in the game.
    if type(v) == "number" and type(self._max) == "number" then
        v = math.max(self._min or 0, math.min(v, self._max))
    end
    self._value = v
end
function StatusBar:GetValue() return self._value end
function StatusBar:SetOrientation(o) self._orientation = o end
function StatusBar:GetOrientation() return self._orientation end
function StatusBar:SetReverseFill(r) self._reverse = r end
function StatusBar:GetReverseFill() return self._reverse end

local function CreateFrame(frameType, name, parent)
    local meta = frameType == "StatusBar" and StatusBarMeta or FrameMeta
    local f = NewRegion(meta, frameType, nil, name)
    f._children, f._regions, f._scripts, f._events = {}, {}, {}, {}
    f._strata, f._level = "MEDIUM", 1
    if frameType == "StatusBar" then
        f._min, f._max, f._value, f._orientation, f._reverse = 0, 1, 0, "HORIZONTAL", false
    end
    if parent then
        f:SetParent(parent)
        f._level = parent._level + 1
        f._strata = parent._strata
    end
    if name then _G[name] = f end
    M.frames[#M.frames + 1] = f
    return f
end

---------------------------------------------------------------------------
-- Game state: units, time, combat
---------------------------------------------------------------------------

-- Install fresh globals. Call before loading the addon in each test.
function M.reset()
    M.frames = {}
    M.units = {}       -- [token] = { health, max, isPlayer, classification, level }
    M.plates = {}      -- [nameplate token] = plate frame
    M.timers = {}      -- { at, fn }
    M.now = 0
    M.inCombat = false
    M.printed = {}
    M.bars = {}        -- { bar, unitOf }: host bars Blizzard would keep in step with a unit
    M.addons = {}      -- [addon name] = true for other addons that are loaded

    -- Saved variables start empty, like a new character.
    _G.HealthTrailDB, _G.HealthTrailCharDB = nil, nil
    _G.CreateFrame = CreateFrame
    _G.UIParent = CreateFrame("Frame", "UIParent")
    _G.issecretvalue = nil
    _G.Enum = {}
    _G.PixelUtil = nil
    _G.YES, _G.NO = "Yes", "No"
    _G.StaticPopupDialogs = {}
    _G.StaticPopup_Show = function() end
    _G.SlashCmdList = {}
    _G.strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
    _G.tinsert = table.insert
    _G.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        M.printed[#M.printed + 1] = table.concat(parts, " ")
    end

    _G.hooksecurefunc = function(a, b, c)
        local tbl, key, hook = a, b, c
        if type(a) == "string" then tbl, key, hook = _G, a, b end
        local original = tbl[key]
        assert(type(original) == "function", "mock: hooksecurefunc on a missing function " .. tostring(key))
        tbl[key] = function(...)
            local r = { original(...) }
            hook(...)
            return unpack(r)
        end
    end

    _G.C_Timer = {
        After = function(delay, fn)
            M.timers[#M.timers + 1] = { at = M.now + delay, fn = fn }
        end,
    }
    _G.InCombatLockdown = function() return M.inCombat end

    local function U(unit) return M.units[unit] end
    _G.UnitExists = function(unit) return U(unit) ~= nil end
    _G.UnitHealth = function(unit) return U(unit) and U(unit).health or 0 end
    _G.UnitHealthMax = function(unit) return U(unit) and U(unit).max or 0 end
    _G.UnitIsPlayer = function(unit) return U(unit) and U(unit).isPlayer or false end
    _G.UnitClassification = function(unit) return U(unit) and U(unit).classification or "normal" end
    _G.UnitLevel = function(unit) return U(unit) and U(unit).level or 1 end

    _G.C_AddOns = {
        IsAddOnLoaded = function(name) return M.addons[name] or false end,
    }

    _G.C_NamePlate = {
        GetNamePlateForUnit = function(unit) return M.plates[unit] end,
    }

    -- Blizzard's compact frame functions, so the addon can hook them.
    _G.CompactUnitFrame_SetUnit = function(frame, unit)
        frame.unit, frame.displayedUnit = unit, unit
        M.syncBars()
    end
    _G.CompactUnitFrame_UpdateAll = function() end
end

-- Advance the clock, running due timers in order (including ones they add).
function M.advance(seconds)
    local target = M.now + (seconds or 0)
    while true do
        local nextIndex
        for i, t in ipairs(M.timers) do
            if t.at <= target and (not nextIndex or t.at < M.timers[nextIndex].at) then nextIndex = i end
        end
        if not nextIndex then break end
        local t = table.remove(M.timers, nextIndex)
        M.now = math.max(M.now, t.at)
        t.fn()
    end
    M.now = target
end

function M.setCombat(on) M.inCombat = on end

-- Set every host bar's range and value from its unit, as Blizzard's frames
-- do on their own (before addons see the same health event).
function M.syncBars()
    for _, b in ipairs(M.bars) do
        local u = M.units[b.unitOf()]
        if u then
            b.bar:SetMinMaxValues(0, u.max)
            b.bar:SetValue(u.health)
        end
    end
end

-- Fire an event at every frame registered for it, then run 0-delay timers.
function M.fire(event, ...)
    M.syncBars()
    for _, f in ipairs(M.frames) do
        local handler = f._events[event] and f._scripts.OnEvent
        if handler then handler(f, event, ...) end
    end
    M.advance(0)
end

---------------------------------------------------------------------------
-- Builders for game frames
---------------------------------------------------------------------------

function M.setUnit(unit, health, max, extra)
    local u = extra or {}
    u.health, u.max = health, max
    M.units[unit] = u
    return u
end

-- Frame layouts below follow Blizzard's UI source for this client (the
-- `forever` branch of the Gethe/wow-ui-source mirror, 1.60.1): see the file
-- named in each comment. Most of these bars use useParentLevel="true", so
-- they share their parent's frame level.

-- A health bar on `parent`. unitOf() names the unit it shows, so syncBars can
-- keep it up to date. bgKey: field name of a background texture on the bar.
function M.healthBar(parent, unitOf, bgKey, name)
    local bar = CreateFrame("StatusBar", name, parent)
    bar:SetFrameLevel(parent:GetFrameLevel()) -- useParentLevel
    bar:SetStatusBarTexture("bar")
    if bgKey then bar[bgKey] = bar:CreateTexture(nil, "BACKGROUND") end
    bar:SetWidth(120)
    M.bars[#M.bars + 1] = { bar = bar, unitOf = unitOf }
    M.syncBars()
    return bar
end

-- A Blizzard nameplate (Blizzard_NamePlates.xml, BaseNamePlateUnitFrameTemplate):
-- plate.UnitFrame.HealthBarsContainer.healthBar, with a bgTexture background,
-- also stored as UnitFrame.healthBar (Blizzard_NamePlateUnitFrame.lua). The
-- UnitFrame comes from a frame pool, so it has no name.
function M.nameplate(unit)
    local plate = CreateFrame("Frame", nil, UIParent)
    local uf = CreateFrame("Button", nil, plate)
    plate.UnitFrame = uf
    local container = CreateFrame("Frame", nil, uf)
    container:SetFrameLevel(uf:GetFrameLevel())
    uf.HealthBarsContainer = container
    container.healthBar = M.healthBar(container, function() return unit end, "bgTexture")
    uf.healthBar = container.healthBar
    M.plates[unit] = plate
    return plate
end

-- A unit frame like PlayerFrame or TargetFrame (Mainline/TargetFrame.xml,
-- PlayerFrame.xml): the bar is HealthBarsContainer.HealthBar, shaped by a
-- HealthBarMask on its fill, with no background texture of its own.
-- UnitFrame_Initialize stores the unit and the bar as frame.unit and
-- frame.healthbar (Mainline/UnitFrame.lua).
function M.unitFrame(name, unit)
    local f = CreateFrame("Button", name, UIParent)
    f.unit = unit
    local container = CreateFrame("Frame", nil, f)
    container:SetFrameLevel(f:GetFrameLevel())
    f.HealthBarsContainer = container
    local bar = M.healthBar(container, function() return f.unit end)
    container.HealthBar = bar
    container.HealthBarMask = container:CreateMaskTexture()
    bar:GetStatusBarTexture():AddMaskTexture(container.HealthBarMask)
    f.healthbar = bar
    return f
end

-- A compact (raid-style) frame (Shared/CompactUnitFrame.xml): healthBar is
-- named $parentHealthBar, and the frame's own `background` texture fills the
-- whole frame. Its unit is set with CompactUnitFrame_SetUnit. Pass nil for
-- `name` to get an unnamed pooled frame, as Blizzard's nameplates use.
function M.compactFrame(name)
    local f = CreateFrame("Button", name, UIParent)
    f.background = f:CreateTexture(nil, "BACKGROUND")
    f.healthBar = M.healthBar(f, function() return f.displayedUnit end, nil, name and (name .. "HealthBar"))
    return f
end

-- Load the addon into the current mock. Returns its namespace table.
function M.loadAddon(root)
    local ns = {}
    local chunk = assert(loadfile((root or "") .. "HealthTrail.lua"))
    chunk("HealthTrail", ns)
    M.fire("ADDON_LOADED", "HealthTrail")
    return ns
end

---------------------------------------------------------------------------
-- Inspecting what the addon made
---------------------------------------------------------------------------

-- The trail bar behind `host` (a sibling flagged isHealthTrail), if any.
function M.trailFor(host)
    local parent = host:GetParent()
    for _, c in ipairs(parent._children) do
        if c.isHealthTrail and c._points[1] and c._points[1][2] == host then return c end
    end
end

-- Tick line textures on `host` that are currently shown.
function M.visibleTicks(host)
    local n = 0
    for _, r in ipairs(host._regions) do
        if r._type == "Texture" and r._texture == "Interface\\Buttons\\WHITE8X8" and r._shown then
            n = n + 1
        end
    end
    return n
end

return M
