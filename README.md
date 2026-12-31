# BootyRaider

Raid and loot management for **WoW 1.12**, standalone or in **BootySuite**.

- Record raid sessions, attendance, loot and Soft Reserves. Loot tracking ignores roll messages and matches officers' receipts to Master Loot awards. Review uncertain matches in **Sync**.
- **Save** keeps the roster and loot at the time of saving, even with Raid Stats and CSR off. **End & Save** also picks up late loot awards and corrections from other officers.
- Use **Fix SR** to approve individual Soft Reserves that require loot-rights exceptions.
- Use **New Raid** to start a separate session, up to 10 active sessions. Join from **Active Raids** or **Session → Switch Session**. Downloaded sessions can be reopened while updates are pending. Returning to a session restores its local LM Config and contested items.
- Run loot rolls and Master Loot with raid-specific rules and presets. SR winners must be online when the roll ends.
- Use **Boss only LM** in **LM Config** to assign the raid leader as loot master on a boss pull and return to Group Loot after the last boss loot is distributed. This includes Renataki and Master Blacksmith Rolfen when the client provides their NPC IDs.
- Choose **Main Raid** for default loot rules or **PuG** for SR and HCI only. Switch presets during a session in **Set Loot Rules** and click **Save**.
- Silverback Bank uses Silverback loot rules. Officer Wukong uses the loot rank in Officer's Note and defaults to Chimp.
- View Raid Stats and CSR. Raid Synchronization shows who is receiving data. Officers sync their group's active raid and guild CSR rules while raiding. Sync for other raids resumes after leaving the raid group.
- Replace the built-in Raid tab with BootyRaider's group view.
- Open **Sync → Connections** to see known officers, their connection and transfer status, and their reported BootyRaider and BootyLib versions.
- In **Sync**, **Pending** or an asterisk marks a provisional conflict count. Wait for sync to finish before resolving conflicts. Keep officers on the same version for consistent results.

Install **BootyRaider** and [BootyLib](https://github.com/tadamczak/BootyLib) 1.1.1 or later in `Interface/AddOns`. ClassicAPI is optional. Use `/br` for commands or `/br config` for settings.

To reset the local database, close WoW and move `BootyRaider.lua` and `BootyRaider.lua.bak` out of `WTF/Account/<account>/SavedVariables`. Enabled synchronization can repopulate shared data.

## Recent releases

- **2.3.1** · Improved loot matching, SR and ReyCoin tracking, raid saves and sync after reloads. Reduced false conflicts and sped up loot updates for late arrivals.
- **2.3.0** · Boss only LM, per-session loot settings, Main Raid and PuG presets, session switching, and sync Connections.
- **2.2.2** · Fixed active raid rejoining and deleted raid sync. Added sync recipients, Fix SR exceptions, and improved officer loot ranks.

See the [changelog](CHANGELOG.md) for all releases.
