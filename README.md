# Health Trail

A World of Warcraft Forever Addon.

A lingering **"health lost"** trail for nameplates and unit frames. When a mob takes damage, its health bar drops instantly, but the chunk it just lost stays visible as a pale bar for a moment, then drains away smoothly, a classic fighting-game health bar effect.

## Features

*   **Works with any nameplate addon.** Plater, Platynator, Threat Plates and Blizzard's default nameplates are supported directly (including with Smooth Animated Bars' rounded liquid bars); most other nameplate addons are detected automatically.

![The health trail on a mob's nameplate](https://media.forgecdn.net/attachments/2212/663/wowscrnshot_111426_224114-jpg.jpg)

*   **Unit frames too.** The trail and health ticks also show on Blizzard's player, target, focus, party, raid and boss frames. In the options window, the trail and the ticks can each be turned on or off separately for nameplates and for each group of frames.

![The health trail and ticks on party frames](https://media.forgecdn.net/attachments/2388/448/healthtrail_party_frames-webp.webp)

*   **Your current health is always accurate.** Only the trail lingers; the real health bar updates instantly.
*   **Health ticks.** Thin half-height and thick full-height vertical lines on the filled part of the health bar make it easy to read how much health a target has left. By default there's a thick line every 1,000 health on players and normal mobs, every 10,000 on elites and every 100,000 on bosses, with 4 thin lines making up each gap. In the options window, each mob type's thick-line spacing can be set to 10%, 25%, 50%, 200%, 400% or 1000% of the default, or any whole number, and the gap between thick lines can be split into 10, 4 or 2 thin lines.

![Health ticks on a nameplate's health bar](https://media.forgecdn.net/attachments/2220/898/wowscrnshot_111626_200857-jpg.jpg)

*   **Spacing for your level.** One click sets tick spacing to suit your character's level (from 100 at levels 1–10 up to 2,500 at 51 and above for players and normal mobs; elites 4×, bosses 10×), and by default it updates automatically every time you level up.
*   **Options window and minimap button.** Change the linger time, colours, tick spacing and how many tick lines each bar gets, without typing commands.

![The Health Trail options window](https://media.forgecdn.net/attachments/2388/441/healthtrail_options_v3-webp.webp)

*   **Lightweight.** No libraries.

## Usage

Install and play - no setup needed. The first time a character logs in, and once after an update that adds new settings, a short setup window lets you choose which frames get the trail and the ticks. To change settings later, left-click the minimap button, type `/healthtrail`, or find Health Trail in the game's AddOns settings. Settings are saved per character.

Minimap button: **left-click** opens options, **right-click** toggles nameplate health ticks, **drag** moves it around the minimap.

*   `/healthtrail` - open the options window
*   `/healthtrail 1.2` - set how many seconds the lost chunk holds before draining (0–5, saved between sessions)
*   `/healthtrail ticks` - turn the health tick lines on nameplates on or off (or `/healthtrail ticks on` / `off`)
*   `/healthtrail minimap` - show or hide the minimap button
*   `/healthtrail debug frames` - list the unit frames that have a trail
*   `/healthtrail setup` - open the setup window again
*   `/healthtrail help` - list commands

## Notes

*   In dungeons and raids, addons can't modify friendly players' nameplates, so they won't show the trail or ticks there. Enemy nameplates work just fine, and friendly nameplates still work in battlegrounds.
*   The trail replaces the health bar's background, so the empty part of the bar shows a dark background with the trail on top.
*   Unit frame support covers Blizzard's default frames. Frames from unit frame addons (ElvUI, Cell and others) aren't supported yet.
*   Ticks aren't drawn on bars that fill vertically or right to left; the trail still is.
*   Under sustained damage the trail steps down once per linger interval so it never falls too far behind.

## Something not working?

If the trail is missing or misplaced with a particular nameplate addon, leave a comment naming the addon and I'll add support for it.
