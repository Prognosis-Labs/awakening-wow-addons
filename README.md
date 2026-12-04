# Awakening WoW addons

Addons made for the **Awakening** guild on WoW: Forever.

## RaidRelay

The in-game half of our loot council setup. The raid leader runs it: after a boss a small **Sync** box pops up, and one click sends that boss's drops and loot awards (from Gargul or RCLootCouncil) to guild chat, where our Discord bridge and loot bot pick them up. Attendance and consumables come from Warcraft Logs and gear from Blizzard's API, so RaidRelay only sends drops and awards.

**Not running loot?** Install it, left-click the minimap button, pick **I don't run loot** at the top (your copy then never sends anything), and tick **Hide RaidRelay's lines in my chat window** if you don't want to see them.

### Install

- **CurseForge / WowUp:** search for **Awakening RaidRelay** and you'll get updates automatically. Every new version is uploaded there automatically, at the same time as the GitHub release.
- **By hand:** download the zip from the newest [release](../../releases), unzip it, and put the `RaidRelay` folder in `World of Warcraft/_forever_/Interface/AddOns/`.

Everything is in the menu (left-click the minimap button). See [RaidRelay/README.md](RaidRelay/README.md) for the details.

### Tests

`RaidRelay/tests/` runs the addon against a fake WoW client: `pip install lupa`, then `cd RaidRelay/tests` and `python3 rr_post_test.py ../RaidRelay.lua` (and the other `rr_*_test.py` files).

## Awakening Recruiter

For officers recruiting in game. Left-click its minimap button:

- **Find players:** tick the classes you want and a level range, then press **Search**. Each click runs the next `/who` (the game only allows one per click) and lists players **with no guild**. If a search hits the game's 50-player limit, it splits that search by race so nobody is missed.
- **Whisper** sends that player the message for their class (hover the button to see it), with a 3-second gap between whispers. **Invite** sends a guild invite; **Hide** drops someone from the list for good.
- **Messages:** edit the message each class gets. `{first}` becomes their first name, `{name}` their full name.
- **Messaged:** everyone you've whispered, including whispers you typed yourself, and who replied. People you've messaged are marked in the search list, and you can hide them.

Install by hand: put the `AwakeningRecruiter` folder in `World of Warcraft/_forever_/Interface/AddOns/`. Tests: `cd AwakeningRecruiter/tests && python3 ar_test.py ../AwakeningRecruiter.lua`.

## That's My BiS sync (Claude skill)

For officers: a Claude skill that runs the That's My BiS ↔ loot bot loop in your browser. See [thatsmybis-sync-claude-skill](thatsmybis-sync-claude-skill/).

## Bugs and ideas

Open an issue, or ask in the guild Discord.
