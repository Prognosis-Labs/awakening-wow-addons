# RaidRelay

A small WoW Forever addon for the raid leader or master looter. It passes two things to guild chat, where our Discord bridge carries them to the [loot bot](../../wow-addons):

```
[LOOT] Onyxia: [Nemesis Skullcap] (id 16929)
[AWARD] [Nemesis Skullcap] (id 16929) -> Vekro (MS)
```

That's all it sends. From 3.0.0 it no longer tracks attendance or gear:

| What | Where the bot gets it |
|---|---|
| Boss drops and loot awards | RaidRelay |
| Who came, late or left early | Warcraft Logs (the raid's uploaded log) |
| Consumables (flask or elixir, food) | Warcraft Logs |
| Gear | Blizzard's API |

## Install

Copy the `RaidRelay` folder into `World of Warcraft\_forever_\Interface\AddOns\` and reload, or install **Awakening RaidRelay** from CurseForge. Only one person in the raid needs to run it, normally the raid leader or the master looter.

## Sync

This client only lets addons post in guild chat straight from a click or a key press, and not during combat. So RaidRelay collects drops and awards as they happen and sends them when you **Sync**. After a boss, once you're out of combat, a small box pops up with a coin sound ("Drakkisath dropped 3 items… Sync with the loot bot?"):

- **Sync** sends the lines (up to 12 per press).
- **Later** hides the box until something new comes in.
- **Clear** throws the waiting lines away without sending them (click it twice).

You can also Sync from the menu, by right-clicking the minimap button, or with a key you bind (Key Bindings > AddOns > RaidRelay). Waiting lines are kept across a reload and dropped after 12 hours. Only the boss corpse's own loot (the first batch of drops after a kill) is credited to the boss; later drops are "Trash".

## Loot

- **Send boss drops.** Each item at or above the chosen quality (rare by default) is posted as `[LOOT] Boss: [item] (id N)`, once per corpse. With master loot, drops come from the master looter's loot window. With group loot or need before greed, they come from the roll window every member gets, and the winner is posted as `[AWARD] ... -> Name (need roll)` or `(greed roll)`.
- **Send awards.** Untick it and RaidRelay sends only drops, never who got what. The bot then learns of awards only if Gargul is set to announce them in guild chat itself, or an officer enters them.
- **From Gargul.** Every award Gargul records becomes `[AWARD] [item] (id N) -> Name @time`, whichever window it came from: the roll pane, the Award window, loot council or an item handed out from your bags. It's read from Gargul's own award record (3.4.0), because Gargul's guild-chat line only goes out when the winner is in the raid and their guild shows. Gargul's raid-chat line for the same award is skipped as already sent. The bot records an award once even if it also hears Gargul's guild line.
- **Resend recent awards.** This button queues every award Gargul recorded in the last 36 hours, each stamped with its award time. Press Sync to send them. Use it when the bot missed awards; ones it already has are skipped.
- **Send disenchants.** Gargul's `[item] will be disenchanted by Name` in raid chat becomes `[DE] [item] (id N) by Name`. Gargul never puts that line in guild chat itself, so this works whether or not awards are sent.
- **Mark off-spec awards.** Gargul's chat lines don't say main or off spec, so RaidRelay reads the off-spec flag from Gargul's own award record. With awards off, it sends `[OS] [item] (id N) -> Name` after Gargul's guild-chat line. With awards on, `(OS)` goes on the award line. Main-spec awards send nothing extra.
- **From RCLootCouncil's announcements.** `<name> was awarded with <item> for <response>!` becomes `[AWARD] [item] (id N) -> Name (Response)`. 
- **Looting isn't an award with master loot.** When the loot master collects the drops to hand out later, nothing is sent; only Gargul's or RCLootCouncil's announcement counts. With group loot and the other methods, where looting an item means you won it, the winner is still sent.

## The menu

Left-click the minimap button. At the top, **I run loot** shows everything; **I don't run loot** means your copy never sends anything. Below that: status (ready, or what is stopping it and how to fix it), who relays (group leader, master looter, or anyone running it), the loot options above, **Sync now**, **Clear waiting lines** and **Send test line**. Anyone can tick **Hide RaidRelay's lines in my chat window**; the lines still go to guild chat and on to Discord.

## Limits

- The Gargul and RCLootCouncil patterns are the English ones.
- Tested in a mock client (`tests/`), and in game for drops and awards.
