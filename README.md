# Furied Loadout Manager

A retail World of Warcraft addon for storing more talent builds than the default client allows.

## Current state (v0.5.7)

- Adds a scrollable **Talent Builds** panel on the left of the Talents tab. While that tab is showing, the window is widened by the panel's width and the tree is shifted right, so the panel never covers talent nodes. Other tabs and inspect use Blizzard's normal layout.
- Lists the current spec's Blizzard loadouts. The applied loadout has a gold bar; the loadout the tree is currently showing has a tinted background.
- **Click** a loadout to open it in the normal, editable tree without applying it (staged as pending changes, no prompt). **Apply Changes** saves your edits into that loadout and switches to it. (WoW can only save a loadout by applying it.) Click the loadout you're using to go back to it and drop staged edits. Switching between loadouts only asks to confirm if you actually edited the open one.
- **Double-click** a loadout to save and switch to it.
- Hovering a loadout shows a **gear** button (opens Blizzard's loadout settings: rename, action bar options, delete) and a **+** button (placeholder, behavior TBD).
- Lists builds stored by the addon (`FuriedLoadoutManagerDB.builds[specID]`) under **Stored Builds**. Saving builds from the UI is not implemented yet.

## Install

Copy this folder into `World of Warcraft\_retail_\Interface\AddOns\FuriedLoadoutManager`.

## Files

- `FuriedLoadoutManager.toc`: addon manifest
- `Core.lua`: saved variables and data access helpers
- `BuildList.xml`: row template
- `BuildList.lua`: the scrollable panel attached to `PlayerSpellsFrame.TalentsFrame`
