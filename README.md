# Furied Loadout Manager

A retail World of Warcraft addon for storing more talent builds than the default client allows.

## Current state (v0.1.0)

- Adds a scrollable **Talent Builds** panel along the left edge of the Talents tab (inside the talent frame, left of the class tree).
- Lists the current spec's Blizzard loadouts and highlights the active one.
- Lists builds stored by the addon (`FuriedLoadoutManagerDB.builds[specID]`) under **Stored Builds**. Saving builds from the UI is not implemented yet.
- Hidden while inspecting another player.

## Install

Copy this folder into `World of Warcraft\_retail_\Interface\AddOns\FuriedLoadoutManager`.

## Files

- `FuriedLoadoutManager.toc`: addon manifest
- `Core.lua`: saved variables and data access helpers
- `BuildList.xml`: row template
- `BuildList.lua`: the scrollable panel attached to `PlayerSpellsFrame.TalentsFrame`
