# Polestar Dungeon Route

A standalone companion addon for dungeon-associated quests. It requires the
matching Polestar build and uses only the documented `Polestar.API` surface.

## Install for in-game testing

1. Download the ZIP for the `feature/dual-mainline-companion-addon` branch.
2. Back up the existing `World of Warcraft/_retail_/Interface/AddOns/Polestar`
   folder.
3. Copy the ZIP's `addon/Polestar` folder into
   `World of Warcraft/_retail_/Interface/AddOns/`, replacing the existing
   `Polestar` folder.
4. Copy the ZIP's `addon/Polestar_DungeonRoute` folder into the same
   `AddOns` directory.
5. Keep your existing Codex / dungeon data-pack addons installed and enabled.
6. Enable **Polestar** and **Polestar Dungeon Route** in the AddOns list,
   reload the UI, then type `/pdr`.

The companion stores only its route selection in its own per-character saved
variables. It does not modify Polestar's guide window or saved variables.

## Commands

- `/pdr` — open or close the scrollable dungeon task panel
- `/pdr refresh` — refresh quest and level state
- `/pdr hide` — close the panel
- `/pdr reset` — restart route selection for this character

## In-game test checklist

1. Confirm the selected dungeon matches the character's faction and current
   level range.
2. Confirm dungeon quests, mandatory follow-ups, and outdoor prerequisites
   are visible; class-specific quests should not appear.
3. Confirm optional chain candidates are labelled as candidates and any-of
   prerequisites are labelled as alternatives.
4. Accept a prerequisite or dungeon quest and verify it remains tracked after
   a level-up.
5. Complete one task while another required task remains open. The route must
   stay on the same dungeon.
6. Complete every required task and prerequisite. Only then should the route
   advance to the next applicable dungeon.
7. After the last applicable dungeon is complete, confirm the terminal message
   appears and no more tasks are recommended.

If the panel reports that dungeon data is unavailable, check that Polestar's
Dungeons option and the Codex / dungeon data packs are enabled. Missing
journal or Codex records are shown as unresolved and must never be treated as
completed.

This is a draft test build. Do not merge the pull request until the automated
runtime tests and in-game checks on Forever 1.60.1 have passed.
