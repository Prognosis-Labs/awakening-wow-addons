---
name: awakening-loot-sync
description: Run the Awakening guild's loot loop in the browser: That's My BiS exports into the loot bot via Discord slash commands, awards back into That's My BiS, and wishlist audits.
---

# Awakening loot sync (That's My BiS + Discord)

Drives two websites in the user's browser, both signed in as the user:

- **That's My BiS (TMB):** `https://thatsmybis.com/26789/awakening/`. Wishlists, officer prios, raid groups, received loot.
- **Discord:** the Awakening server, officer channel **#loot-council**, where the loot bot's slash commands run.

Use the browser the session prefers (normally the built-in browser pane). Load the browser skill first if one is listed. Work in your own tabs: one for TMB, one for Discord.

## Ground rules

- **Never sign in for the user.** If either site shows a login screen, stop and ask them to sign in, then continue.
- **Confirm once at the start of each run** that it's OK to run the bot's commands in #loot-council as them. Say which commands you'll run. The bot's replies are only visible to the user, but it's their account.
- **The user clicks every final Submit on TMB.** Fill the form, show what's about to be saved, and let them press it.
- **Never post a normal message in Discord** (anything other than the bot's slash commands) unless the user asked for that exact message.
- **Don't touch the WoW client.** Anything in game (pasting into Gargul) is the user's step: hand them the text and say where it goes.
- **Keep exports out of git and out of chat.** They hold player and Discord names. Store them in the scratchpad only.

## TMB pages

| What | Path (after the guild prefix) |
|---|---|
| Gargul export | `export/gargul`: text in `textarea#exportData`; wishlist picker checkboxes `#gargul_wishlist_1`..`10` |
| Raid groups CSV | `export/raid-groups/csv` |
| Wishlists / prios / received CSV | `export/loot/csv/wishlist`, `.../prio`, `.../received` |
| Attendance CSV | `export/attendance/csv` |
| Assign loot (record awards) | `assign-loot`: button "Import Loot From CSV", textarea `#importTextarea` (max 150 rows), button "Load Data" |
| Assigned loot history | `assign-loot/list` |
| Forever raid loot tables | `loot/barrow-deeps-forever`, `loot/hyjal-summit-forever`, `loot/onyxias-lair-forever` |

Read CSV/JSON exports from a TMB tab with `await fetch('/26789/awakening/<path>', {credentials: 'include'}).then(r => r.text())`. That's the user's own session, the same as Download.

## Moving text between the sites

Discord's page can't fetch from TMB, so data passes through you.

1. **Read in chunks.** Long values must be read in slices of about 7,000 characters (`value.slice(i, i + 7000)`). Tool results have a size limit. Save the chunks to the scratchpad and join them.
2. **Check it.** Compute the SHA-256 of the full text in the source page (`crypto.subtle.digest`) and of your joined copy. They must match before you use it.
3. **Write in chunks.** In the target page, rebuild it as `window.__tmb = []`, push each chunk, `join('')`, and check the SHA-256 again.
4. **Attach as a file.** Make `new File([text], 'name.txt', {type: 'text/plain'})`, put it on the page's `input[type=file]` with a `DataTransfer`, and dispatch `change`.

## Running a bot command in Discord

1. Open the Awakening server's **#loot-council** channel (find it from the server list if there's no saved link).
2. Click the message box, type the command name (e.g. `/tmbimport`), and wait for the command picker. Pick the entry from the loot bot (not another bot), then fill its options.
   - **File options** (`export:`): once the option is selected, Discord shows an upload area. Find its `input[type=file]` and attach the file as described above.
   - **Text options** (`since:`): type the value.
3. Press Enter to run it.
4. Read the reply. It's the newest message, marked "Only you can see this". Read the text and any code block, and quote the bot's result (counts, errors) back to the user.
5. If the command doesn't appear in the picker, the bot may be restarting after an update. Wait a minute and try once more, then tell the user.

## Flow A: before raid (pull)

1. **TMB:** open `export/gargul`. Read `#exportData` in chunks and verify it. If it's under about 100 characters, no one has a wishlist yet: say so and stop.
2. **TMB:** fetch `export/raid-groups/csv`.
3. **Discord:** run `/tmbimport` with the Gargul text attached as `tmb-gargul.txt`. Report "Imported N list entries…".
4. **Discord:** run `/groupsimport` with the CSV attached as `tmb-raid-groups.csv`.
5. Optional: run `/raidpreview` and summarize the top items and who they'd go to.
6. Tell the user their in-game step: paste the same Gargul text into Gargul with `/gl tmb` (or Gargul minimap → Import). If they'd rather Gargul showed the bot's ranked order, run `/gargulexport` and hand them that file instead.

## Flow B: after raid (push awards to TMB)

1. **Discord:** run `/tmbloot since:<YYYY-MM-DD>` (the raid date; ask if unsure). Read the CSV from the reply's code block. If it's attached as `tmb-loot.csv` instead, open the attachment and read it. Header: `character,date,itemID,itemName,note`, where `note` = `OS` marks offspec.
2. If there are no awards, say so and stop.
3. **TMB:** open `assign-loot`. Choose the raid group (ask if unclear) and the raid, if TMB has one for that night.
4. Click **Import Loot From CSV**, paste the CSV into `#importTextarea` (150 rows at most per batch), and click **Load Data**. That clears anything already on the page.
5. Check the loaded rows. Flag any name TMB doesn't recognize (it would create a new character), which is usually a spelling difference. Fix or ask before going on.
6. Ask whether to tick "Delete assigned items from each character's wishlist" and "... prio list" (usually yes for both).
7. Show the user the filled form and let them click **Submit**. The form expires after 8 hours.

## Flow C: wishlist audit

1. **TMB:** fetch `export/raid-groups/csv` and `export/loot/csv/wishlist`.
2. List, per raid group, the characters with no wishlist rows. Also list characters with wishlists but no raid group.
3. Draft a reminder naming them, with the TMB link. Post it only if the user asks.

## Flow D: full loop

When asked to "run the loot sync" without more detail: if a raid has happened since the last push, run Flow B first, then Flow A, then a short Flow C summary. Otherwise run Flow A and Flow C.

## Wrap-up

End with one short summary: what was imported where (with the bot's counts), what's waiting for the user (TMB Submit, Gargul paste), and anything odd (unknown names, empty exports, command errors).

## Reference

- The loot bot's commands used here: `/tmbimport`, `/groupsimport`, `/tmbloot`, `/gargulexport` and `/raidpreview`.
- The Gargul export is JSON with a `wishlists` table, usually zlib-compressed and base64-encoded. If `/tmbimport` rejects it, TMB changed the format and the bot's reader needs updating: don't edit the export.
