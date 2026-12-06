# Furied Loadout Manager

A retail World of Warcraft addon for storing more talent builds than the default client allows.

## Current state (v0.6.22)

- Adds a scrollable **Talent Builds** panel on the left of the Talents tab. While that tab is showing, the window is widened by the panel's width and the tree is shifted right, so the panel never covers talent nodes. Other tabs and inspect use Blizzard's normal layout.
- Lists the current spec's Blizzard loadouts. The applied build has a gold bar; the build the tree is currently showing has a tinted background.
- **Click** a build to open it in the normal, editable tree without applying it (no prompt unless you've made edits). **Apply Changes** saves your edits into it and switches to it. (WoW can only save a loadout by applying it.) Click the applied build to go back to it.
- **Double-click** a build to save and switch to it.
- **Shift-click** a build or variation to link it in chat (the same talent build link Blizzard's "Link to Chat" makes, named after the build).
- Builds can't be clicked while talents are being changed. Loads are spaced out to avoid "You can't do that right now", and the tree fades in after a swap to hide Blizzard's rebuild flicker.

### Variations

- The **copy** button on a loadout creates a local **variation**: a copy of its build, stored by the addon, listed under the loadout in a collapsible tree. The copy button on a variation copies that variation.
- Variations behave like separate builds, but applying one saves its talents into the parent Blizzard loadout, so it **shares the parent's action bars**.
- The first variation also stores the parent's own talents as a hidden **base** build. Selecting the parent loads the base build, and the parent is shown as applied only when the base build is what it holds.
- The addon tracks which build each loadout holds. If a loadout's saved talents change outside the panel (Apply Changes after editing, Blizzard's dropdown, or while the addon was disabled), it matches them to one of its builds, or, if none match, saves them into the build that was active (with a chat notice for changes found at login).
- **Gear** on a loadout opens Blizzard's loadout settings. Variations have **rename** (pencil) and **delete** (trash) buttons instead. Only the variation applied to your character can't be deleted. Deleting one that's open drops back to the applied build; deleting one an unapplied loadout still holds leaves that loadout holding unnamed talents (never saved over its base build) until you apply one of its builds from the panel. Deleting a Blizzard loadout removes its variations.

## Commands

- `/flm debug`: toggle chat output for talent-change tracking (commit start/end, the talent-change cast's events, restores, and every talent API call with its caller, CONFIG_COMMIT_FAILED and UI errors). Saved between sessions. The last 3000 lines are also kept in the saved variables (`WTF\Account\<account>\SavedVariables\FuriedLoadoutManager.lua`, written on `/reload` or logout).
- `/flm debug clear`: empty that saved debug log.

## Install

Copy this folder into `World of Warcraft\_retail_\Interface\AddOns\FuriedLoadoutManager`.

## Files

- `FuriedLoadoutManager.toc`: addon manifest
- `Core.lua`: saved variables (per character) and variation records
- `Media/`: the rename (pencil) icon, gold and grey, drawn to match Blizzard's CommonIcons glyphs (regenerate with `tools/make_rename_icon.py Media`)
- `LoadoutString.lua`: talent string parsing, comparison, staging a build onto the live tree, and adding free (granted) nodes back for sharing
- `BuildList.xml`: row template
- `BuildList.lua`: the scrollable panel attached to `PlayerSpellsFrame.TalentsFrame`
