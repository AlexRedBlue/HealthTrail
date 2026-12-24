-- Behaviour tests for HealthTrail.lua, run against the mock in wow_mock.lua.
-- Each test starts from a fresh mock and a freshly loaded addon.

return function(test)
    local LINGER = 0.6 -- DEFAULTS.linger

    -- Settings ---------------------------------------------------------------

    test("new characters get the trail and ticks on for every frame group", function(t)
        local ns = t.loadAddon()
        for _, g in ipairs(ns.FRAME_GROUPS) do
            t.eq(ns.db.frames[g.key], true, "frames." .. g.key)
            t.eq(ns.db.ticks[g.key], true, "ticks." .. g.key)
        end
    end)

    test("version 2 tick settings become per-group ticks", function(t)
        HealthTrailCharDB = { version = 2, showTicks = false, unitFrameTicks = true }
        local ns = t.loadAddon()
        t.eq(ns.db.ticks.nameplates, false, "nameplates from showTicks")
        t.eq(ns.db.ticks.player, true, "player from unitFrameTicks")
        t.eq(ns.db.ticks.raid, true, "raid from unitFrameTicks")
        t.eq(ns.db.showTicks, nil, "showTicks removed")
        t.eq(ns.db.unitFrameTicks, nil, "unitFrameTicks removed")
        t.eq(ns.db.version, 3, "version")
    end)

    test("version 2 with unit frame ticks off turns them off for every unit frame group", function(t)
        HealthTrailCharDB = { version = 2, unitFrameTicks = false }
        local ns = t.loadAddon()
        t.eq(ns.db.ticks.nameplates, true, "nameplates default on")
        for _, g in ipairs(ns.FRAME_GROUPS) do
            if g.key ~= "nameplates" then t.eq(ns.db.ticks[g.key], false, "ticks." .. g.key) end
        end
    end)

    test("saved settings without frame groups are filled in", function(t)
        HealthTrailCharDB = { version = 2, linger = 1.5, frames = { raid = false } }
        local ns = t.loadAddon()
        t.eq(ns.db.linger, 1.5, "linger kept")
        t.eq(ns.db.frames.raid, false, "raid kept off")
        t.eq(ns.db.frames.player, true, "player filled in")
    end)

    -- Setup window -----------------------------------------------------------

    -- Load the addon with a stand-in for Options.lua's setup window, log in,
    -- and return ns and the calls it got.
    local function loginWithSetup(t, shown)
        local ns = t.loadAddon()
        local calls = {}
        ns.ShowSetup = function(reason, askLevel)
            calls[#calls + 1] = { reason = reason, askLevel = askLevel }
            return shown ~= false
        end
        t.fire("PLAYER_ENTERING_WORLD")
        t.advance(3)
        return ns, calls
    end

    test("first start shows the setup window with the level question", function(t)
        local ns, calls = loginWithSetup(t)
        t.eq(#calls, 1, "shown once")
        t.eq(calls[1].reason, "new", "reason")
        t.eq(calls[1].askLevel, true, "level question")
        t.eq(ns.db.setupPending, nil, "no longer pending")
        t.eq(ns.db.autoLevelAsked, true, "level question asked")
    end)

    test("updating from version 2 shows the setup window once", function(t)
        HealthTrailCharDB = { version = 2, autoLevelAsked = true }
        local ns, calls = loginWithSetup(t)
        t.eq(#calls, 1, "shown")
        t.eq(calls[1].reason, "update", "reason")
        t.eq(calls[1].askLevel, false, "level question already asked")

        -- Next login with the saved settings: not shown again.
        local saved = ns.db
        t.reset()
        HealthTrailCharDB = saved
        local _, again = loginWithSetup(t)
        t.eq(#again, 0, "not shown again")
    end)

    test("a new character copying old account-wide settings counts as an update", function(t)
        HealthTrailDB = { version = 2, autoLevelAsked = true }
        local _, calls = loginWithSetup(t)
        t.eq(calls[1] and calls[1].reason, "update", "reason")
    end)

    test("new characters get level spacing, updated on level up, by default", function(t)
        t.setUnit("player", 100, 100, { isPlayer = true, level = 1 })
        local ns = t.loadAddon()
        t.eq(ns.db.autoLevelSpacing, true, "on by default")
        t.fire("PLAYER_ENTERING_WORLD")
        t.eq(ns.db.tickSpacing.normal.preset, "custom", "applied at first login")
        t.eq(ns.db.tickSpacing.normal.custom, ns.LevelSpacing(1).normal, "spacing for level 1")
    end)

    test("existing characters keep their level spacing choice and spacing", function(t)
        t.setUnit("player", 100, 100, { isPlayer = true, level = 30 })
        HealthTrailCharDB = { version = 3, autoLevelSpacing = false, autoLevelAsked = true,
            tickSpacing = { normal = { preset = "custom", custom = 1234 } } }
        local ns = t.loadAddon()
        t.fire("PLAYER_ENTERING_WORLD")
        t.eq(ns.db.autoLevelSpacing, false, "still off")
        t.eq(ns.db.tickSpacing.normal.custom, 1234, "custom spacing kept")
    end)

    test("reset to defaults turns level spacing on and applies it", function(t)
        t.setUnit("player", 100, 100, { isPlayer = true, level = 25 })
        HealthTrailCharDB = { version = 3, autoLevelSpacing = false, autoLevelAsked = true }
        local ns = t.loadAddon()
        ns.ResetDefaults()
        t.eq(ns.db.autoLevelSpacing, true, "on")
        t.eq(ns.db.tickSpacing.normal.custom, ns.LevelSpacing(25).normal, "spacing for level 25")
    end)

    test("setup waits for a new character's intro cinematic to end", function(t)
        local cinematic = true
        _G.InCinematic = function() return cinematic end
        local ns, calls = loginWithSetup(t)
        t.eq(#calls, 0, "not shown during the cinematic")
        t.eq(ns.db.setupPending, "new", "still pending")
        t.advance(4)
        t.eq(#calls, 0, "still waiting")
        cinematic = false
        t.advance(2)
        _G.InCinematic = nil
        t.eq(#calls, 1, "shown after the cinematic")
        t.eq(ns.db.setupPending, nil, "no longer pending")
    end)

    test("an error in the setup window is reported and it stays pending", function(t)
        local ns = t.loadAddon()
        ns.ShowSetup = function() error("boom") end
        t.fire("PLAYER_ENTERING_WORLD")
        t.advance(3)
        t.ok(table.concat(t.printed, "\n"):find("could not open the setup window", 1, true), "reported")
        t.eq(ns.db.setupPending, "new", "still pending")
    end)

    test("/healthtrail setup opens the setup window", function(t)
        local _, calls = loginWithSetup(t)
        SlashCmdList.HEALTHTRAIL("setup")
        t.eq(#calls, 2, "opened again")
    end)

    test("setup stays pending if the window couldn't be shown", function(t)
        local ns = loginWithSetup(t, false)
        t.eq(ns.db.setupPending, "new", "still pending")
        t.eq(ns.db.autoLevelAsked, nil, "level question not marked asked")
    end)

    test("reset to defaults doesn't bring the setup window back", function(t)
        local ns = loginWithSetup(t)
        ns.ResetDefaults()
        t.eq(ns.db.setupPending, nil, "not pending")
        t.eq(ns.db.autoLevelAsked, true, "still asked")
    end)

    -- Nameplates -------------------------------------------------------------

    test("nameplate trail holds, then drains to the new health", function(t)
        t.loadAddon()
        t.setUnit("nameplate1", 1000, 1000)
        local plate = t.nameplate("nameplate1")
        t.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        local trail = t.trailFor(plate.UnitFrame.HealthBarsContainer.healthBar)
        t.ok(trail, "trail attached")
        t.eq(trail:GetValue(), 1000, "starts full")

        t.units.nameplate1.health = 700
        t.fire("UNIT_HEALTH", "nameplate1")
        t.eq(trail:GetValue(), 1000, "holds during linger")
        t.advance(LINGER)
        t.eq(trail:GetValue(), 700, "drained after linger")
    end)

    test("nameplate background is hidden behind the trail", function(t)
        t.loadAddon()
        t.setUnit("nameplate1", 1000, 1000)
        local plate = t.nameplate("nameplate1")
        t.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        t.eq(plate.UnitFrame.healthBar.bgTexture:GetAlpha(), 0, "bgTexture alpha")
    end)

    test("with Smooth Animated Bars, nameplate trail and ticks take its rounded plate mask", function(t)
        t.loadAddon()
        t.addons.SmoothAnimatedBars = true
        t.setUnit("nameplate1", 1000, 1000)
        local plate = t.nameplate("nameplate1")
        t.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        local bar = plate.UnitFrame.healthBar
        local mask
        for _, r in ipairs(bar._regions) do
            if r._type == "MaskTexture" and r._texture == "Interface\\AddOns\\SmoothAnimatedBars\\Media\\PlateMask" then
                mask = r
            end
        end
        t.ok(mask, "mask made on the bar")
        local trail = t.trailFor(bar)
        t.ok(trail.bg._masks[mask], "trail background masked")
        t.eq(trail.bg:GetAlpha(), 1, "trail background shown")

        -- Its liquid covers the bar from two levels up and its shading from
        -- three, so the ticks are on a frame of their own above both.
        local top, masked, ticks = nil, 0, 0
        for _, child in ipairs({ bar:GetChildren() }) do
            for _, r in ipairs(child._regions) do
                if r._type == "Texture" and r._texture == "Interface\\Buttons\\WHITE8X8" and r._shown then
                    top = child
                    ticks = ticks + 1
                    if r._masks[mask] then masked = masked + 1 end
                end
            end
        end
        t.ok(ticks > 0, "ticks shown")
        t.eq(masked, ticks, "every tick masked")
        t.eq(t.visibleTicks(bar), 0, "no ticks left on the bar itself")
        t.eq(top:GetFrameLevel(), bar:GetFrameLevel() + 4, "ticks frame above the liquid and shading")

        -- The trail is only drawn past the bar's fill edge, in a clipping
        -- frame, so the liquid's wavy front never shows it underneath.
        t.eq(trail:GetStatusBarTexture():GetAlpha(), 0, "trail bar's own fill hidden")
        local clip
        for _, child in ipairs({ trail:GetChildren() }) do
            if child._clips then clip = child end
        end
        t.ok(clip, "clipping frame on the trail")
        local p1, p2 = clip._points[1], clip._points[2]
        t.eq(p1[2], bar:GetStatusBarTexture(), "clip starts at the bar's fill")
        t.eq(p1[3], "TOPRIGHT", "at the fill's right edge")
        t.eq(p2[2], bar, "clip ends at the bar's end")
        t.eq(clip:GetFrameLevel(), trail:GetFrameLevel(), "clip at the trail's level")
        local holder = clip:GetChildren()
        local tex = holder._regions[1]
        t.eq(tex._points[1][2], trail:GetStatusBarTexture(), "texture follows the trail's fill")
        t.ok(tex._masks[mask], "trail texture masked")
        t.ok(tex:IsShown(), "trail texture shown")

        -- The plate is reused: the same mask, not a new one each time.
        t.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
        t.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        local count = 0
        for _, r in ipairs(bar._regions) do
            if r._texture == mask._texture then count = count + 1 end
        end
        t.eq(count, 1, "one mask per bar")
    end)

    test("without Smooth Animated Bars, nameplate trail stays unmasked", function(t)
        t.loadAddon()
        t.setUnit("nameplate1", 1000, 1000)
        local plate = t.nameplate("nameplate1")
        t.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        local trail = t.trailFor(plate.UnitFrame.healthBar)
        t.eq(next(trail:GetStatusBarTexture()._masks), nil, "trail fill unmasked")
    end)

    test("nameplates off (trail and ticks): nothing on new nameplates", function(t)
        local ns = t.loadAddon()
        ns.SetFrameGroup("nameplates", false)
        ns.SetGroupTicks("nameplates", false)
        t.setUnit("nameplate1", 1000, 1000)
        local plate = t.nameplate("nameplate1")
        t.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        t.eq(t.trailFor(plate.UnitFrame.healthBar), nil, "trail")
    end)

    test("nameplate ticks follow their own group, not the unit frame groups", function(t)
        local ns = t.loadAddon()
        t.setUnit("nameplate1", 5000, 5000)
        local plate = t.nameplate("nameplate1")
        t.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        local host = plate.UnitFrame.healthBar
        t.ok(t.visibleTicks(host) > 0, "ticks shown")
        for _, g in ipairs(ns.FRAME_GROUPS) do
            if g.key ~= "nameplates" then ns.SetGroupTicks(g.key, false) end
        end
        t.ok(t.visibleTicks(host) > 0, "still shown with unit frame ticks off")
        ns.SetShowTicks(false)
        t.eq(t.visibleTicks(host), 0, "hidden with nameplate ticks off")
        t.eq(ns.db.ticks.nameplates, false, "SetShowTicks sets ticks.nameplates")
    end)

    test("/healthtrail ticks toggles nameplate ticks", function(t)
        local ns = t.loadAddon()
        SlashCmdList.HEALTHTRAIL("ticks")
        t.eq(ns.db.ticks.nameplates, false, "toggled off")
        SlashCmdList.HEALTHTRAIL("ticks on")
        t.eq(ns.db.ticks.nameplates, true, "on")
        t.eq(ns.db.ticks.player, true, "unit frame groups untouched")
    end)

    test("nameplate ticks with the trail off: ticks drawn, trail fill invisible", function(t)
        local ns = t.loadAddon()
        ns.SetFrameGroup("nameplates", false)
        t.setUnit("nameplate1", 5000, 5000)
        local plate = t.nameplate("nameplate1")
        t.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        local host = plate.UnitFrame.healthBar
        local trail = t.trailFor(host)
        t.ok(trail, "attached for the ticks")
        t.eq(trail:GetStatusBarTexture():GetAlpha(), 0, "trail fill hidden")
        t.ok(t.visibleTicks(host) > 0, "ticks shown")
        ns.SetFrameGroup("nameplates", true)
        t.eq(trail:GetStatusBarTexture():GetAlpha(), 1, "trail fill back")
    end)

    test("nameplates with trail and ticks both off get nothing", function(t)
        local ns = t.loadAddon()
        t.setUnit("nameplate1", 5000, 5000)
        local plate = t.nameplate("nameplate1")
        t.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        local host = plate.UnitFrame.healthBar
        local trail = t.trailFor(host)
        ns.SetFrameGroup("nameplates", false)
        t.eq(trail:IsShown(), true, "still attached for the ticks")
        ns.SetShowTicks(false)
        t.eq(trail:IsShown(), false, "detached")
        t.eq(t.visibleTicks(host), 0, "no ticks")
    end)

    -- Unit frames ------------------------------------------------------------

    test("player frame gets a trail that drains", function(t)
        t.loadAddon()
        t.setUnit("player", 2000, 2000, { isPlayer = true })
        local pf = t.unitFrame("PlayerFrame", "player")
        t.fire("PLAYER_ENTERING_WORLD")
        local trail = t.trailFor(pf.healthbar)
        t.ok(trail, "trail attached")

        t.units.player.health = 1500
        t.fire("UNIT_HEALTH", "player")
        t.eq(trail:GetValue(), 2000, "holds")
        t.advance(LINGER)
        t.eq(trail:GetValue(), 1500, "drained")
    end)

    test("player frame ticks turn off without affecting the target frame", function(t)
        local ns = t.loadAddon()
        t.setUnit("player", 5000, 5000, { isPlayer = true })
        t.setUnit("target", 5000, 5000)
        local pf = t.unitFrame("PlayerFrame", "player")
        local tf = t.unitFrame("TargetFrame", "target")
        t.fire("PLAYER_ENTERING_WORLD")
        t.ok(t.visibleTicks(pf.healthbar) > 0, "player ticks shown")
        ns.SetGroupTicks("player", false)
        t.eq(t.visibleTicks(pf.healthbar), 0, "player ticks hidden")
        t.ok(t.visibleTicks(tf.healthbar) > 0, "target ticks still shown")
        t.eq(t.trailFor(pf.healthbar):GetStatusBarTexture():GetAlpha(), 1, "player trail still shown")
    end)

    test("unit frame group with the trail off keeps its ticks", function(t)
        local ns = t.loadAddon()
        t.setUnit("target", 5000, 5000)
        local tf = t.unitFrame("TargetFrame", "target")
        t.fire("PLAYER_TARGET_CHANGED")
        ns.SetFrameGroup("target", false)
        local trail = t.trailFor(tf.healthbar)
        t.ok(trail and trail:IsShown(), "still attached")
        t.eq(trail:GetStatusBarTexture():GetAlpha(), 0, "trail fill hidden")
        t.ok(t.visibleTicks(tf.healthbar) > 0, "ticks shown")
        ns.SetGroupTicks("target", false)
        t.eq(trail:IsShown(), false, "detached with both off")
    end)

    test("player frame trail and ticks are clipped to the bar's HealthBarMask", function(t)
        t.loadAddon()
        t.setUnit("player", 5000, 5000, { isPlayer = true })
        local pf = t.unitFrame("PlayerFrame", "player")
        t.fire("PLAYER_ENTERING_WORLD")
        local mask = pf.HealthBarsContainer.HealthBarMask
        local trail = t.trailFor(pf.healthbar)
        t.ok(trail:GetStatusBarTexture()._masks[mask], "trail fill masked")
        t.ok(trail.bg._masks[mask], "trail background masked")
        local masked, ticks = 0, 0
        for _, r in ipairs(pf.healthbar._regions) do
            if r._type == "Texture" and r._texture == "Interface\\Buttons\\WHITE8X8" and r._shown then
                ticks = ticks + 1
                if r._masks[mask] then masked = masked + 1 end
            end
        end
        t.ok(ticks > 0, "ticks shown")
        t.eq(masked, ticks, "every tick masked")
    end)

    test("player frame trail uses the bar's own shaped artwork, tinted", function(t)
        local ns = t.loadAddon()
        t.setUnit("player", 5000, 5000, { isPlayer = true })
        local pf = t.unitFrame("PlayerFrame", "player")
        local ATLAS = "UI-HUD-UnitFrame-Player-PortraitOn-Bar-Health"
        pf.healthbar:GetStatusBarTexture():SetAtlas(ATLAS)
        t.fire("PLAYER_ENTERING_WORLD")
        local trail = t.trailFor(pf.healthbar)
        local fill = trail:GetStatusBarTexture()
        t.eq(fill._atlas, ATLAS, "trail fill atlas")
        t.eq(fill._desaturated, true, "trail fill desaturated")
        t.eq(trail.bg._atlas, ATLAS, "background atlas")
        t.eq(trail.bg._desaturated, true, "background desaturated")
        t.eq(trail._barColor[1], ns.db.trailColor[1], "tinted with the trail colour")
        t.eq(trail.bg._vertexColor[4], ns.db.bgColor[4], "tinted with the background colour")
    end)

    test("nameplate trails stay plain rectangles", function(t)
        t.loadAddon()
        t.setUnit("nameplate1", 1000, 1000)
        local plate = t.nameplate("nameplate1")
        plate.UnitFrame.healthBar:GetStatusBarTexture():SetAtlas("SomeNameplateAtlas")
        t.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        local trail = t.trailFor(plate.UnitFrame.healthBar)
        t.eq(trail:GetStatusBarTexture()._atlas, nil, "no atlas")
        t.eq(trail:GetStatusBarTexture()._texture, "Interface\\Buttons\\WHITE8X8", "plain texture")
    end)

    test("changing target mid-drain snaps the trail to the new target", function(t)
        t.loadAddon()
        t.setUnit("target", 1000, 1000)
        local tf = t.unitFrame("TargetFrame", "target")
        t.fire("PLAYER_TARGET_CHANGED")
        local trail = t.trailFor(tf.healthbar)
        t.ok(trail, "trail attached")

        t.units.target.health = 400
        t.fire("UNIT_HEALTH", "target")
        t.setUnit("target", 9000, 9000) -- a different mob
        t.fire("PLAYER_TARGET_CHANGED")
        t.eq(trail:GetValue(), 9000, "snapped to new target")
        t.advance(LINGER)
        t.eq(trail:GetValue(), 9000, "old drain cancelled")
    end)

    test("clearing the target detaches the trail", function(t)
        t.loadAddon()
        t.setUnit("target", 1000, 1000)
        local tf = t.unitFrame("TargetFrame", "target")
        t.fire("PLAYER_TARGET_CHANGED")
        local trail = t.trailFor(tf.healthbar)
        t.units.target = nil
        t.fire("PLAYER_TARGET_CHANGED")
        t.eq(trail:IsShown(), false, "trail hidden")
    end)

    test("compact raid frame gets a trail through the SetUnit hook", function(t)
        t.loadAddon()
        t.setUnit("raid1", 3000, 3000, { isPlayer = true })
        local rf = t.compactFrame("CompactRaidFrame1")
        CompactUnitFrame_SetUnit(rf, "raid1")
        t.advance(0)
        local trail = t.trailFor(rf.healthBar)
        t.ok(trail, "trail attached")
        t.units.raid1.health = 1000
        t.fire("UNIT_HEALTH", "raid1")
        t.advance(LINGER)
        t.eq(trail:GetValue(), 1000, "drained")
    end)

    test("Blizzard nameplate CompactUnitFrames are not treated as raid frames", function(t)
        t.loadAddon()
        t.setUnit("nameplate1", 1000, 1000)
        local np = t.compactFrame(nil) -- pooled nameplate unit frames have no name
        CompactUnitFrame_SetUnit(np, "nameplate1")
        t.advance(0)
        t.eq(t.trailFor(np.healthBar), nil, "no unit frame trail")
    end)

    test("same unit on two frames: both trails update", function(t)
        t.loadAddon()
        t.setUnit("player", 2000, 2000, { isPlayer = true })
        local pf = t.unitFrame("PlayerFrame", "player")
        local cf = t.compactFrame("CompactPartyFrameMember1")
        CompactUnitFrame_SetUnit(cf, "player")
        t.fire("PLAYER_ENTERING_WORLD")
        local a, b = t.trailFor(pf.healthbar), t.trailFor(cf.healthBar)
        t.ok(a and b, "both attached")
        t.units.player.health = 500
        t.fire("UNIT_HEALTH", "player")
        t.advance(LINGER)
        t.eq(a:GetValue(), 500, "player frame trail")
        t.eq(b:GetValue(), 500, "party frame trail")
    end)

    test("turning a group's trail and ticks off detaches it and stops updates", function(t)
        local ns = t.loadAddon()
        t.setUnit("raid1", 3000, 3000)
        local rf = t.compactFrame("CompactRaidFrame1")
        CompactUnitFrame_SetUnit(rf, "raid1")
        t.advance(0)
        local trail = t.trailFor(rf.healthBar)
        ns.SetFrameGroup("raid", false)
        t.eq(trail:IsShown(), true, "still attached for the ticks")
        ns.SetGroupTicks("raid", false)
        t.eq(trail:IsShown(), false, "trail hidden")
        t.units.raid1.health = 100
        t.fire("UNIT_HEALTH", "raid1")
        t.advance(LINGER)
        t.eq(trail:GetValue(), 3000, "no longer updated")

        ns.SetFrameGroup("raid", true)
        t.eq(trail:IsShown(), true, "shown again")
        t.eq(trail:GetValue(), 100, "snapped to current health")
    end)

    test("roster change re-snaps party trails (same token, new person)", function(t)
        t.loadAddon()
        t.setUnit("party1", 1000, 1000, { isPlayer = true })
        local cf = t.compactFrame("CompactPartyFrameMember2")
        CompactUnitFrame_SetUnit(cf, "party1")
        t.advance(0)
        local trail = t.trailFor(cf.healthBar)
        t.units.party1.health = 200
        t.fire("UNIT_HEALTH", "party1")
        t.setUnit("party1", 4000, 4000, { isPlayer = true })
        t.fire("GROUP_ROSTER_UPDATE")
        t.eq(trail:GetValue(), 4000, "snapped")
        t.advance(LINGER)
        t.eq(trail:GetValue(), 4000, "old drain cancelled")
    end)

    -- The texture drawn on a compact frame's bar for its trail, if any.
    local function hostTrail(t, host)
        local trail = t.trailFor(host)
        if not trail then return end
        for _, r in ipairs(host._regions) do
            if r._points[1] and r._points[1][2] == trail:GetStatusBarTexture() then return r, trail end
        end
    end

    test("compact frames draw the trail on the bar, below its fill", function(t)
        local ns = t.loadAddon()
        t.setUnit("raid4", 3000, 3000, { isPlayer = true })
        local rf = t.compactFrame("CompactRaidGroup1Member1")
        rf.background:SetAlpha(0.8)
        CompactUnitFrame_SetUnit(rf, "raid4")
        t.advance(0)
        local tex, trail = hostTrail(t, rf.healthBar)
        t.ok(tex, "texture on the bar follows the trail bar's fill")
        t.eq(tex:IsShown(), true, "shown")
        local fillLayer, fillSub = rf.healthBar:GetStatusBarTexture():GetDrawLayer()
        local layer, sub = tex:GetDrawLayer()
        t.eq(layer, fillLayer, "fill's layer")
        t.eq(sub, fillSub - 1, "just below the fill")
        t.eq(trail:GetStatusBarTexture():GetAlpha(), 0, "trail bar itself invisible")
        t.eq(trail.bg:GetAlpha(), 0, "trail bar background invisible")
        t.eq(rf.background:GetAlpha(), 0.8, "frame background left alone")

        t.units.raid4.health = 1000
        t.fire("UNIT_HEALTH", "raid4")
        t.advance(LINGER)
        t.eq(trail:GetValue(), 1000, "trail bar drains (the texture follows its fill)")

        ns.SetFrameGroup("raid", false)
        t.eq(tex:IsShown(), false, "hidden with the trail off")
        t.ok(t.visibleTicks(rf.healthBar) > 0, "ticks still shown")
        ns.SetFrameGroup("raid", true)
        t.eq(tex:IsShown(), true, "back on")
    end)

    test("compact frame trail texture hides when its unit leaves", function(t)
        t.loadAddon()
        t.setUnit("party1", 3000, 3000, { isPlayer = true })
        local pf = t.compactFrame("CompactPartyFrameMember1")
        CompactUnitFrame_SetUnit(pf, "party1")
        t.advance(0)
        local tex = hostTrail(t, pf.healthBar)
        t.ok(tex and tex:IsShown(), "shown")
        t.units.party1 = nil
        CompactUnitFrame_SetUnit(pf, nil)
        t.advance(0)
        t.eq(tex:IsShown(), false, "hidden")
    end)

    test("non-compact frames still use the trail bar's own fill", function(t)
        t.loadAddon()
        t.setUnit("player", 2000, 2000, { isPlayer = true })
        local pf = t.unitFrame("PlayerFrame", "player")
        t.fire("PLAYER_ENTERING_WORLD")
        local trail = t.trailFor(pf.healthbar)
        t.eq(trail:GetStatusBarTexture():GetAlpha(), 1, "fill visible")
        t.eq(hostTrail(t, pf.healthbar), nil, "nothing drawn on the bar")
    end)

    -- Combat -----------------------------------------------------------------

    test("frames that appear in combat get a trail when combat ends", function(t)
        t.loadAddon()
        t.setUnit("raid2", 3000, 3000)
        t.setCombat(true)
        local rf = t.compactFrame("CompactRaidFrame2")
        CompactUnitFrame_SetUnit(rf, "raid2")
        t.advance(0)
        t.eq(t.trailFor(rf.healthBar), nil, "no trail in combat")
        t.setCombat(false)
        t.fire("PLAYER_REGEN_ENABLED")
        t.ok(t.trailFor(rf.healthBar), "trail after combat")
    end)

    test("ticks needing new frames in combat wait until combat ends", function(t)
        local ns = t.loadAddon()
        t.setUnit("player", 5000, 5000, { isPlayer = true })
        local pf = t.unitFrame("PlayerFrame", "player")
        ns.SetGroupTicks("player", false)
        t.fire("PLAYER_ENTERING_WORLD")
        t.setCombat(true)
        ns.SetGroupTicks("player", true)
        t.eq(t.visibleTicks(pf.healthbar), 0, "no ticks in combat")
        t.setCombat(false)
        t.fire("PLAYER_REGEN_ENABLED")
        t.ok(t.visibleTicks(pf.healthbar) > 0, "ticks after combat")
    end)

    -- Bar shapes -------------------------------------------------------------

    test("vertical bars get a matching trail but no ticks", function(t)
        t.loadAddon()
        t.setUnit("raid3", 5000, 5000)
        local rf = t.compactFrame("CompactRaidFrame3")
        rf.healthBar:SetOrientation("VERTICAL")
        CompactUnitFrame_SetUnit(rf, "raid3")
        t.advance(0)
        local trail = t.trailFor(rf.healthBar)
        t.ok(trail, "trail attached")
        t.eq(trail:GetOrientation(), "VERTICAL", "trail orientation")
        t.eq(t.visibleTicks(rf.healthBar), 0, "no ticks")
    end)

    -- Slash command ----------------------------------------------------------

    test("/healthtrail debug frames lists attached frames", function(t)
        t.loadAddon()
        t.setUnit("player", 2000, 2000, { isPlayer = true })
        t.unitFrame("PlayerFrame", "player")
        t.fire("PLAYER_ENTERING_WORLD")
        SlashCmdList.HEALTHTRAIL("debug frames")
        local out = table.concat(t.printed, "\n")
        t.ok(out:find("player: player on PlayerFrame", 1, true), "lists the player frame:\n" .. out)
    end)
end
