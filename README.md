# Awakening WoW addons

Addons made for the **Awakening** guild on WoW: Forever.

## RaidRelay

The in-game half of our loot council setup. The raid leader runs it: after a boss a small **Sync** box pops up, and one click sends that boss's drops, loot awards (from Gargul or RCLootCouncil) and attendance to guild chat, where our Discord bridge and loot bot pick them up.

**Not running loot?** Install it, left-click the minimap button, pick **I don't run loot** at the top (your copy then never sends anything), and tick **Hide RaidRelay's lines in my chat window** if you don't want to see them.

### Install

- **CurseForge / WowUp:** search for **Awakening RaidRelay** and you'll get updates automatically. Every new version is uploaded there automatically, at the same time as the GitHub release.
- **By hand:** download the zip from the newest [release](../../releases), unzip it, and put the `RaidRelay` folder in `World of Warcraft/_forever_/Interface/AddOns/`.

Everything is in the menu (left-click the minimap button). See [RaidRelay/README.md](RaidRelay/README.md) for the details.

### Tests

`RaidRelay/tests/` runs the addon against a fake WoW client: `pip install lupa`, then `cd RaidRelay/tests` and `python3 rr_post_test.py ../RaidRelay.lua` (and the other `rr_*_test.py` files).

## That's My BiS sync (Claude skill)

For officers: a Claude skill that runs the That's My BiS ↔ loot bot loop in your browser. See [thatsmybis-sync-claude-skill](thatsmybis-sync-claude-skill/).

## Bugs and ideas

Open an issue, or ask in the guild Discord.
