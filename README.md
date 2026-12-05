# Furied Loadout Manager

A retail World of Warcraft addon for storing more talent builds than the default client allows.

## Current state (v0.1.0)

- Adds a scrollable **Talent Builds** panel on the left of the Talents tab. While that tab is showing, the window is widened by the panel's width and the tree is shifted right, so the panel never covers talent nodes. Other tabs and inspect use Blizzard's normal layout.
- Lists the current spec's Blizzard loadouts and highlights the active one.
- Lists builds stored by the addon (`FuriedLoadoutManagerDB.builds[specID]`) under **Stored Builds**. Saving builds from the UI is not implemented yet.

## Install

Copy this folder into `World of Warcraft\_retail_\Interface\AddOns\FuriedLoadoutManager`.

## Files

- `FuriedLoadoutManager.toc`: addon manifest
- `Core.lua`: saved variables and data access helpers
- `BuildList.xml`: row template
- `BuildList.lua`: the scrollable panel attached to `PlayerSpellsFrame.TalentsFrame`
