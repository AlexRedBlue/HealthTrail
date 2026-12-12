-- Behaviour tests for HealthTrail.lua, run against the mock in wow_mock.lua.
-- Each test starts from a fresh mock and a freshly loaded addon.

return function(test)
    local LINGER = 0.6 -- DEFAULTS.linger

    -- Settings ---------------------------------------------------------------

    test("new characters get every frame group and unit frame ticks on", function(t)
        local ns = t.loadAddon()
        for _, g in ipairs(ns.FRAME_GROUPS) do
            t.eq(ns.db.frames[g.key], true, "frames." .. g.key)
        end
        t.eq(ns.db.unitFrameTicks, true, "unitFrameTicks")
    end)

    test("saved settings without frame groups are filled in", function(t)
        HealthTrailCharDB = { version = 2, linger = 1.5, frames = { raid = false } }
        local ns = t.loadAddon()
        t.eq(ns.db.linger, 1.5, "linger kept")
        t.eq(ns.db.frames.raid, false, "raid kept off")
        t.eq(ns.db.frames.player, true, "player filled in")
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

    test("nameplates off: no trail on new nameplates", function(t)
        local ns = t.loadAddon()
        ns.SetFrameGroup("nameplates", false)
        t.setUnit("nameplate1", 1000, 1000)
        local plate = t.nameplate("nameplate1")
        t.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        t.eq(t.trailFor(plate.UnitFrame.healthBar), nil, "trail")
    end)

    test("nameplate ticks follow showTicks, not the unit frame setting", function(t)
        local ns = t.loadAddon()
        t.setUnit("nameplate1", 5000, 5000)
        local plate = t.nameplate("nameplate1")
        t.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
        local host = plate.UnitFrame.healthBar
        t.ok(t.visibleTicks(host) > 0, "ticks shown")
        ns.SetUnitFrameTicks(false)
        t.ok(t.visibleTicks(host) > 0, "still shown with unit frame ticks off")
        ns.SetShowTicks(false)
        t.eq(t.visibleTicks(host), 0, "hidden with showTicks off")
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

    test("player frame gets ticks; unit frame ticks setting turns them off", function(t)
        local ns = t.loadAddon()
        t.setUnit("player", 5000, 5000, { isPlayer = true })
        local pf = t.unitFrame("PlayerFrame", "player")
        t.fire("PLAYER_ENTERING_WORLD")
        t.ok(t.visibleTicks(pf.healthbar) > 0, "ticks shown")
        ns.SetUnitFrameTicks(false)
        t.eq(t.visibleTicks(pf.healthbar), 0, "ticks hidden")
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

    test("turning a group off detaches its trails and stops updates", function(t)
        local ns = t.loadAddon()
        t.setUnit("raid1", 3000, 3000)
        local rf = t.compactFrame("CompactRaidFrame1")
        CompactUnitFrame_SetUnit(rf, "raid1")
        t.advance(0)
        local trail = t.trailFor(rf.healthBar)
        ns.SetFrameGroup("raid", false)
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
        ns.SetUnitFrameTicks(false)
        t.fire("PLAYER_ENTERING_WORLD")
        t.setCombat(true)
        ns.SetUnitFrameTicks(true)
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
