# That's My BiS sync: a Claude skill for Awakening officers

A skill that lets Claude run our loot loop for you in your browser:

- **Before raid:** pulls wishlists, prios and raid groups from That's My BiS and loads them into the loot bot (`/tmbimport`, `/groupsimport`). It hands you the Gargul text to paste in game.
- **After raid:** gets the night's awards from the bot (`/tmbloot`) and fills in That's My BiS's Assign Loot import. You check it and click Submit.
- **Audit:** lists raiders with no wishlist and drafts a reminder.

It never signs in for you, asks before running bot commands as you, leaves every final Submit to you, and never touches the game.

## Install

- **Claude app (claude.ai or desktop):** zip the `awakening-loot-sync` folder, then add it under Settings → Capabilities → Skills.
- **Claude Code:** copy the `awakening-loot-sync` folder into `~/.claude/skills/` (or a project's `.claude/skills/`).

Then ask Claude things like "run the loot sync", "push last night's loot to That's My BiS" or "who hasn't done their wishlist?". You need to be signed in to That's My BiS and Discord in the browser Claude uses, and be an officer for the bot's commands to work.
