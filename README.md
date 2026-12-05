# Furied Loadout Manager

A retail World of Warcraft addon for storing more talent builds than the default client allows.

## Current state (v0.4.0)

- Adds a scrollable **Talent Builds** panel on the left of the Talents tab. While that tab is showing, the window is widened by the panel's width and the tree is shifted right, so the panel never covers talent nodes. Other tabs and inspect use Blizzard's normal layout.
- Lists the current spec's Blizzard loadouts. The applied loadout has a gold bar; the loadout the tree is currently showing has a tinted background.
- **Click** a loadout to preview it read-only, using Blizzard's talent-link view. Nothing changes on the character, so there are no pending changes or prompts. Click the loadout you're using to open it in the normal, editable tree (pending edits are kept).
- **Edit a preview** by clicking any talent in it, or the **Edit Build** button. The previewed loadout opens on the live tree as pending changes; **Apply Changes** saves the edits into that loadout and switches to it. (WoW can only save a loadout by applying it.) Until then, the applied build is unchanged.
- **Double-click** a loadout to end the preview, then load and apply it, exactly like picking it from the loadout dropdown.
- Hovering a loadout shows a **gear** button (opens Blizzard's loadout settings: rename, action bar options, delete) and a **+** button (placeholder, behavior TBD).
- Lists builds stored by the addon (`FuriedLoadoutManagerDB.builds[specID]`) under **Stored Builds**. Saving builds from the UI is not implemented yet.

## Install

Copy this folder into `World of Warcraft\_retail_\Interface\AddOns\FuriedLoadoutManager`.

## Files

- `FuriedLoadoutManager.toc`: addon manifest
- `Core.lua`: saved variables and data access helpers
- `LoadoutString.lua`: import-string helpers (adds free/granted nodes that saved loadouts omit)
- `BuildList.xml`: row template
- `BuildList.lua`: the scrollable panel attached to `PlayerSpellsFrame.TalentsFrame`
