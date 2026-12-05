# Polestar Dungeon Route

A separate companion addon for dungeon-associated quests. It requires Polestar
and uses only the documented `Polestar.API` surface.

## Install

1. Use the matching Polestar build from this same branch. The companion
   requires the new `Polestar.API.Dungeons` API and will not load with an older
   Polestar release.
2. Back up the existing `Interface/AddOns/Polestar` folder, then copy this
   branch's `addon/Polestar` folder into `Interface/AddOns/Polestar`.
3. Copy the `Polestar_DungeonRoute` folder into
   `World of Warcraft/_retail_/Interface/AddOns/`.
4. Enable **Polestar** and **Polestar Dungeon Route** in the AddOns list.
5. Log in and type `/pdr` to open the companion's scrollable task panel.
6. Use `/pdr refresh` to refresh, `/pdr hide` to close the panel, or
   `/pdr reset` to restart route selection for this character.

The companion stores its selection in its own per-character saved variables.
It does not modify Polestar's guide window or saved variables.

## Status

This is an initial in-game-test build. The journal/Codex data packs must be
installed and enabled. Missing data is reported as unresolved and must never
be treated as completed. Do not merge the pull request until runtime tests
and in-game checks on Forever 1.60.1 have passed.
