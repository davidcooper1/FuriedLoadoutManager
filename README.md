# Furied Loadout Manager

A retail World of Warcraft addon for storing more talent builds than the default client allows.

## Current state (v0.15.12)

- Adds a scrollable **Loadouts** panel on the left of the Talents tab. While that tab is showing, the window is widened by the panel's width and the tree is shifted right, so the panel never covers talent nodes. Other tabs and inspect use Blizzard's normal layout.
- Lists the current spec's Blizzard loadouts. The applied build has a gold bar; the build the tree is currently showing has a tinted background.
- **Click** a build to open it in the normal, editable tree without applying it (no prompt unless you've made edits). **Apply Changes** saves your edits into it and switches to it, even when the edits leave it with the same talents as your current build. (WoW can only save a loadout by applying it.) Click the applied build to go back to it.
- **Double-click** a build to save and switch to it.
- **Shift-click** a build or variation to link it in chat (the same talent build link Blizzard's "Link to Chat" makes, named after the build).
- Cancelling the talent-change cast keeps your pending changes in the tree, so you can apply them again.
- Builds can't be clicked while talents are being changed. Loads are spaced out to avoid "You can't do that right now", and the tree fades in after a swap to hide Blizzard's rebuild flicker.

### Variations

- The **copy** button on a loadout creates a local **variation**: a copy of its build, stored by the addon, listed under the loadout in a collapsible tree. The copy button on a variation copies that variation.
- Variations behave like separate builds, but applying one saves its talents into the parent Blizzard loadout, so it **shares the parent's action bars**.
- The first variation also stores the parent's own talents as a hidden **base** build. Selecting the parent loads the base build, and the parent is shown as applied only when the base build is what it holds.
- The addon tracks which build each loadout holds. If a loadout's saved talents change outside the panel (Apply Changes after editing, Blizzard's dropdown, or while the addon was disabled), it matches them to one of its builds, or, if none match, saves them into the build that was active (with a chat notice for changes found at login).
- **Gear** on a loadout opens Blizzard's loadout settings. Variations have **rename** (pencil) and **delete** (trash) buttons instead. Only the variation applied to your character can't be deleted. Deleting one that's open drops back to the applied build; deleting one an unapplied loadout still holds leaves that loadout holding unnamed talents (never saved over its base build) until you apply one of its builds from the panel. Deleting a Blizzard loadout removes its variations.

## New Loadout

**+ New Loadout** at the bottom of the panel opens a dialog in the style of Blizzard's loadout dialogs: a name, then **Copy Loadout** (the talents shown in the tree, including a previewed build that isn't applied) or **Import** (paste a string; it's checked as you type: invalid strings, strings for another spec or an older tree are refused, and strings that may be missing talents are flagged). Save creates the loadout through Blizzard's import, which then loads it, as the dropdown's Import does. It's unavailable at Blizzard's loadout limit and during talent changes.

## Search

The search box above the list filters it by name (case-insensitive). A variation that matches keeps its loadout listed (expanded, to keep the tree), and variations that don't match are hidden. The Starter Build row stays visible.

## Talent search

While the panel is shown, the talent search box (where the loadout dropdown was) is the addon's own, built from Blizzard's search templates and marking matches on the tree with Blizzard's markers. Blizzard's search box is hidden, and its search code isn't used or changed. (When inspecting or using a gamepad, Blizzard's is used.)

- **Fuzzy, ranked:** exact name, then names starting with the search, containing it, initials (`dt` → Divine Toll), word starts, a typo per word (`divne tol`), letters in order (`dvntl`), then descriptions. The preview under the box lists the best name matches first.
- **Defensives:** `dr`, `damage reduction`, `defensive(s)` or `mitigation`, or the **Defensives** suggestion under the empty box (next to Blizzard's **Missing from Action Bar**, which still works), marks talents that reduce damage taken, grant armor or damage absorbs (not heal absorbs, nor effects triggered by an absorb), or make a defensive cooldown prevent more damage (stronger, longer, more often); other effects tied to one, like extra healing taken while it's active, don't count.
- **Crowd Control:** `cc` or `crowd control`, or the **Crowd Control** suggestion, marks talents that teach a crowd control ability (stuns, incapacitates, disorients, fears, roots, silences, knockbacks, grips, ...), make one last longer or reach more, or bring one back sooner. Slows and interrupts don't count, nor crowd control on you (immunities, shorter effects on you).
- Both are found from talent descriptions (English client) plus per-class lists of defensive cooldowns and crowd control abilities (`SearchCategories.lua`, names read from the game); talents that don't say so plainly can be added there.

## Starter Build

When the spec has one, Blizzard's **Starter Build** sits at the bottom of the panel, above the line, outside the scrolling list. Double-click switches to it as Blizzard's dropdown does (it can't be previewed: the game only exposes it by switching). Applying a build from the panel while on it leaves it, like deviating from it by hand.

## Import and Copy

Next to **+ New Loadout**:

- **Import** (down-arrow icon): an **Import Loadout** dialog with the same checks as New Loadout. Import puts the build's talents on the tree as unsaved changes to the build shown; **Apply Changes** saves them, as for edits made by hand.
- **Copy** (clipboard icon): the import string of the talents shown in the tree (including a preview or edits). Blizzard's own "Copy to Clipboard" uses a function only Blizzard's code may call, so the string is shown selected; press Ctrl+C and the dialog closes with Blizzard's "copied" message.

The icons are drawn to match the rename icon (`tools/make_import_copy_icons.py Media`).

## Applied build tracking

The addon also stores which build is applied (per character and spec) with a fingerprint of its talents, so the game losing or resetting its own record doesn't lose it:

- **Talents unchanged:** the stored build stays applied. If the game's selected loadout was lost (Default Loadout) or changed to another loadout, the panel and the API still treat the stored build as applied. The game's own selection is left alone until you next apply a build: changing it in the background (e.g. after a loading screen) could update the action bars from addon code and taint them.
- **Talents changed:** the addon picks the build they match: the selected loadout's builds first, then any loadout's. If nothing matches, the selected loadout keeps its edits (as before).
- **Explicit choices** (double-click, the API, Blizzard's loadout dropdown) replace the stored build right away, even when the talents are the same.

Single-clicking a loadout with the same talents as the applied build now only previews it; double-click to switch.

## API

Other addons can list and apply builds through one global, the read-only table `FuriedLoadoutManagerAPI` (the addon's only other globals are its saved variables and its slash command). Add `## OptionalDeps: FuriedLoadoutManager` to your TOC, and check `FuriedLoadoutManagerAPI.version` (currently `1`).

A build is a Blizzard loadout's `configID` plus, for a variation, its `variationID` (`nil` means the loadout's own build).

| Function | Returns |
| --- | --- |
| `GetBuilds([specID])` | Array of builds for a spec (default: current), in panel order. Each is a new table: `configID`, `variationID`, `name`, `parentName` (variations), `isVariation`, `isApplied`, `specID`. |
| `GetAppliedBuild([specID])` | `configID, variationID, isKnown, isStarterBuild`. On Blizzard's Starter Build: `nil, nil, true, true`. `configID` is nil on Blizzard's Default Loadout; `isKnown` is false if the applied loadout's talents were edited and match none of its builds. |
| `FindBuild(name, [specID])` | `configID, variationID` for a build name (case-insensitive); a variation can also be given as `"Loadout/Variation"`. |
| `CanApplyBuild(configID, [variationID])` | `ok, reason`. Current spec only; not in combat or during another talent change. |
| `ApplyBuild(configID, [variationID])` | `true` once the change has started (or nothing needed changing), else `false, reason`. With the talent window open this is the same as double-clicking the build; with it closed the addon applies it directly. |
| `IsChangingTalents()` | `true` while any talent change is in progress. |
| `RegisterCallback(event, func, [owner])` / `UnregisterCallback(event, owner)` | Events: `BuildApplied (event, configID, variationID)` and `BuildApplyFailed (event, configID, variationID, reason)`. `owner` is any key (e.g. your addon table); it defaults to `func`. |

`ApplyBuild` starts the talent-change cast, which can still be cancelled; use the callbacks for the outcome.

```lua
local FLM = FuriedLoadoutManagerAPI
if FLM then
    local configID, variationID = FLM.FindBuild("Raid/Council")
    if configID then
        local ok, reason = FLM.ApplyBuild(configID, variationID)
        if not ok then print(reason) end
    end
    FLM.RegisterCallback("BuildApplied", function(_, configID, variationID)
        print("Applied", configID, variationID)
    end, MyAddon)
end
```

## Action bar taint

Previewing builds stages talents in Blizzard's talent tree from addon code, so the tree's own state carries this addon's taint. Blizzard code that reads it later runs tainted, and two parts of the talent window then change the action bars, which leaves them blocked in combat. `TaintGuard.lua` stops both:

- Hovering a talent lights up its action bar buttons with the addon's own highlight, which doesn't touch Blizzard's shared highlight table (`ON_BAR_HIGHLIGHT_MARKS`) or the buttons' stored values.
- Opening and closing the talent and spellbook window shows and hides the extra action bars' empty slots, as Blizzard does. If that ran tainted (e.g. "View Talents" from Inspect after a preview), the values it stored on the bars are cleared.

It also keeps the taint out of the spellbook, where it makes the game refuse clicks on spells until a `/reload`: when the window closes, its record of the open tab is cleared if tainted. Two routes aren't covered after a preview: going from someone's inspected talents to the spellbook without closing the window first, and viewing someone's talents in combat.

The same taint can block Blizzard from resizing and re-centering the window in combat when you switch to or from the spellbook. `TaintGuard.lua` does that layout with secure snippets in combat, and corrects the window's size and position when combat ends.

## Commands

- `/flm debug`: toggle chat output for talent-change tracking (commit start/end, the talent-change cast's events, restores, and every talent API call with its caller, CONFIG_COMMIT_FAILED and UI errors). Saved between sessions. The last 3000 lines are also kept in the saved variables (`WTF\Account\<account>\SavedVariables\FuriedLoadoutManager.lua`, written on `/reload` or logout).
- `/flm debug clear`: empty that saved debug log.
- `/flm taint`: count the saved taint reports and show whether the taint watch is on. If a blocked action (ADDON_ACTION_BLOCKED/FORBIDDEN) names this addon, the call stack and its recent debug lines are saved in `taintReports` in the same saved variables file. `/flm taint clear` empties them.
- `/flm taint watch`: toggle the taint watch (off by default; saved between sessions). While on, every action bar and stance bar update is checked for values this addon tainted, and the first one saves a report before anything is blocked. It runs on every action bar update, so turn it off when you're done; its hooks are only added once it's first turned on.
- `/flm taint alerts`: toggle a one-time chat line per session when a taint report is saved (off by default).

## Install

Copy this folder into `World of Warcraft\_retail_\Interface\AddOns\FuriedLoadoutManager`.

## Files

- `FuriedLoadoutManager.toc`: addon manifest
- `TaintWatch.lua`: saves a report when an action is blocked for this addon, or (with `/flm taint watch` on) when its code leaves the action bars or stance bar tainted
- `TaintGuard.lua`: keeps the talent window's taint away from the action bars, the spellbook and the window's own layout (see Action bar taint)
- `Core.lua`: saved variables (per character) and variation records
- `Media/`: the rename (pencil) icon, gold and grey, drawn to match Blizzard's CommonIcons glyphs (regenerate with `tools/make_rename_icon.py Media`)
- `LoadoutString.lua`: talent string parsing, comparison, staging a build onto the live tree, and adding free (granted) nodes back for sharing
- `BuildList.xml`: row template
- `BuildList.lua`: the scrollable panel attached to `PlayerSpellsFrame.TalentsFrame`
- `Applied.lua`: the stored applied build, used when the game's selection is lost
- `NewLoadout.lua`: the New Loadout dialog and import string checks
- `Media/Icon.tga`, `Media/Logo.png`: the addon list icon and the listing logo (`tools/make_logo.py Media`)
- `.pkgmeta`: CurseForge packaging; the release zip holds only the TOC, its Lua/XML files, `Media/*.tga` and `LICENSE` (`README.md`, `tools/` and `Media/Logo.png` are left out)
- `TalentSearch.lua`: the talent search
- `SearchCategories.lua`: data for the search's categories (Defensives, Crowd Control)
- `API.lua`: the public API (`FuriedLoadoutManagerAPI`)

## Development and releases

- Work happens on the `dev` branch; changes reach `main` through pull requests.
- Each push to `main` runs `.github/workflows/draft-release.yml`, which drafts a GitHub release for the version in the TOC (`v<version>`) with a generated changelog (commits since the last published release, plus GitHub's pull request notes). A new push replaces the draft for the same version; published versions are left alone, so bump `## Version` for each release. Review and publish the draft by hand (publishing creates the tag, which can also trigger CurseForge packaging).
- It can also be run by hand from the Actions tab (Draft release → Run workflow).

## License

MIT. See [LICENSE](LICENSE).
