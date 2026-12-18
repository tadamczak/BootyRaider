# BootyRaider

Raid and loot management for **WoW 1.12**, standalone or in **BootySuite**.

- Record raid sessions, attendance, loot and Soft Reserves.
- Use **Fix SR** to approve individual Soft Reserves that require loot-rights exceptions.
- Use **New Raid** to start a separate session, up to 10 active sessions. Join a shared session by name from **Active Raids** after its first sync. Downloaded sessions can be reopened while updates are pending.
- Run loot rolls and Master Loot with raid-specific rules and presets. SR winners must be online when the roll ends.
- Silverback Bank uses Silverback loot rules. Officer Wukong uses the loot rank in Officer's Note and defaults to Chimp.
- View Raid Stats and CSR. Raid Synchronization shows who is receiving data. Officers sync their group's active raid and guild CSR rules while raiding. Sync for other raids resumes after leaving the raid group.
- Replace the built-in Raid tab with BootyRaider's group view.

Install **BootyRaider** and [BootyLib](https://github.com/tadamczak/BootyLib) 1.1.0 or later in `Interface/AddOns`. Use `/br` for commands or `/br config` for settings.

To reset the local database, close WoW and move `BootyRaider.lua` and `BootyRaider.lua.bak` out of `WTF/Account/<account>/SavedVariables`. Enabled synchronization can repopulate shared data.

## Recent releases

- **2.2.1** · New Raid remains available during officer sync. Incoming sessions appear in Active Raids and unrelated raid transfers wait while grouped.
- **2.2.0** · Shared CSR rules and action log, live CSR and raid sync, faster session deletion sync, and newest-first Raid Stats.
- **2.1.0** · Raid and dialog themes, settings profile import, faster officer sync and better raid recovery. Added Soft Reserve review and improved raid comparisons, Raid Log and Master Loot retries.

See the [changelog](CHANGELOG.md) for all releases.
