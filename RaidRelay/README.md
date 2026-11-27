# RaidRelay

> **Everything goes up with a Sync press (WoW: Forever).** This client only lets addons post in guild chat straight from a click or a key press, and not at all during combat; lines sent on their own are silently dropped. So RaidRelay keeps collecting on its own (boss kills, drops, awards, who joins and leaves, gear scans) but only sends when you **Sync**. After a boss, once you're out of combat, a small box pops up with a coin sound when drops or awards are waiting ("Drakkisath dropped 3 items… Sync with the loot bot?"). Anything else can be sent with **Sync now** in the menu, by right-clicking the minimap button, or with a key you bind (Key Bindings > AddOns > RaidRelay). One Sync checks who joined or left, sends every waiting line (up to 12 per press), and starts a gear scan if the last one is over 10 minutes old; that scan's changes go up with the next Sync. The box has three buttons: **Sync** sends the lines; **Later** hides the box until something new comes in (it won't pop up again for the same lines, even after you log out and back in); **Clear** throws the waiting lines away without sending them (click it twice). The menu also has **Clear waiting lines**. Waiting lines are kept across a reload and dropped after 12 hours. Attendance lines carry their own times, so syncing late keeps attendance accurate. Only the boss corpse's own loot (the first batch of drops after a kill) is credited to the boss; later drops are "Trash".

> **Hiding the lines in game.** Like Questie, RaidRelay hides its own lines (`[LOOT]`, `[AWARD]`, `[ROSTER]`, `[CHANGE]`, `[RAIDEND]`, `[GEAR]`, test lines) in your chat window; they still go to guild chat and on to Discord. Only people running RaidRelay stop seeing them, so guildmates who don't want the noise can just install it: hiding is on by default ("Hide RaidRelay's lines in my chat window"). If they don't run loot, they can also tick **Never send anything from my copy** at the top of the menu (left-click the minimap button), so their copy never posts even if they lead a raid. The two checkboxes are separate: one is about what you see, the other about what your copy sends.

A small WoW Forever addon for the raid leader and master looter. It records who is in the raid through the night, each boss drop and each award, and posts them to guild chat in a fixed format. With guild chat bridged to Discord, the [loot council bot](../loot-council-bot) reads those lines and works out attendance, including people who came late or left early, and compares it with Raid-Helper signups.

It replaces LootRelay and AttendanceRelay: one addon for attendance, boss drops and loot awards.

```
[ROSTER] Onyxia (1/2): Big Brute, Leaver, Prognosis, ... @1800061200 Prognosis
[CHANGE] Boss Three: +Late Guy, -Leaver @1800064800 Prognosis
[RAIDEND] 2026-12-09 @1800068400 Prognosis
```

## Install

Copy the `RaidRelay` folder into `World of Warcraft\_forever_\Interface\AddOns\` and reload. Only one person in the raid should run it, normally the raid leader. If you still have a `LootRelay` or `AttendanceRelay` folder, delete it.

## How attendance is tracked

- **The raid night starts** at the first boss kill, or when you press **Start raid night** in the menu. The whole raid is posted once.
- **A check runs** at every boss kill and, by default, every 20 minutes. It posts a line only if someone joined or left since the last check, so a stable raid adds nothing to guild chat.
- **The raid night ends** when you press **End raid night** or leave the raid. A later boss kill the same night resumes it.
- Each line carries the time it was made and who relayed it, so the bot gets the timing right even if the lines reach Discord late or are pasted in by hand, and two raids running at once (two 10-mans, each with its own relayer) stay separate.

The bot turns this into a share of the night for each raider. Someone who joins an hour into a four hour raid gets 75%.

## Loot

Both are on by default, so the bot can suggest who should get each item while the council is still deciding.

- **Announce boss drops.** Each rare-or-better item is posted to guild chat as `[LOOT] Boss: [item] (id N)`, once per corpse. The bot then posts its suggested order in the officers' channel. With master loot, drops come from the master looter's loot window (if they run this addon, even when someone else relays attendance). With group loot or need before greed, drops come from the roll window every member gets, so the relayer (the raid leader by default) doesn't have to open the corpse; the winner is posted as `[AWARD] [item] (id N) -> Name (need roll)` or `(greed roll)`. With RCLootCouncil's Group Loot mode (everyone running RC passes, the leader wins the roll and RC runs the council), the leader's roll win is skipped and RC's award announcement is posted instead.
- **Pass on Gargul's award announcements.** Gargul announces awards in raid or party chat as `[item] was awarded to Name. Congrats!` (or `... to Name for MS. Congrats!`). This addon reposts that to guild chat as `[AWARD] [item] (id N) -> Name (MS)`. Gargul's own "announce in guild chat" option can stay off.
- **Pass on RCLootCouncil's award announcements.** RCLootCouncil, with its stock settings, announces awards in raid chat as `<name> was awarded with <item> for <response>!`. This addon reposts that to guild chat as `[AWARD] [item] (id N) -> Name (Response)`, so nobody has to change RCLootCouncil's settings. Without RCLootCouncil, an `[AWARD]` line is posted when someone loots an announced item.

## Gear

So the bot never suggests an item someone already wears or has beaten, the relayer's RaidRelay inspects raiders within inspect range (about 28 yards) three times a night: everyone at the first boss kill (so it records raid gear, not the offspec or farming gear people may wear while gathering), anyone who joins later, and everyone again when the night ends (to catch loot equipped tonight). Inspecting is silent. A line goes to guild chat only for a raider whose gear changed since the bot last heard about them:

    [GEAR] Xel: 1=12952 11=13098 12=0

The very first scan sends everyone's full set once (one line per raider). After that a typical night posts a handful of lines, and none for raiders who changed nothing. Slot numbers are the game's inventory slots and 0 means empty. It doesn't inspect in combat or while you have someone's inspect window open. Automatic scanning is off by default, because the bot now gets everyone's gear from Blizzard's API. Tick **Scan gear automatically** to scan at those three points, or press **Scan raid gear now** to scan once (for example while everyone is stacked at the entrance).

## The menu

Left-click the minimap button, or type `/rr`. Everything is in the menu:

- Status: ready, or the one thing stopping it and how to fix it.
- Who relays: group leader (default), master looter, or anyone running it.
- The attendance and loot options above.
- **Start raid night / Post a check now**, **End raid night**, **Tonight's attendance** and **Send test line**.

**Tonight's attendance** (also right-click on the minimap button) lists everyone seen tonight with the share of the raid they were there for. Its **Show posted lines to copy** button gives you tonight's lines as text. If the guild chat bridge fails, paste them into the Discord guild-chat channel and the bot reads them the same way.

Everything is also kept in the `RaidRelayDB` saved variable, for the last 20 raid nights.

## Limits

- Timing is as fine as the checks: boss kills and every 20 minutes. Someone who leaves between checks is counted as present until the next one.
- A raider who disconnects but stays in the raid group counts as present.
- The Gargul and RCLootCouncil patterns are the English ones.
- Tested in a mock client only, not yet in a real raid.
