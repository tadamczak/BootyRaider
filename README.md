<p align="center"><img src="https://raw.githubusercontent.com/tadamczak/BootyLib/master/Assets/readme-header.png" width="100%" alt="Sons of Mukla"></p>

# BootyRaider

Raid and loot management for **WoW 1.12**. Works standalone or inside **BootySuite**.

## Features

Configure the native Raid tab in **Settings → BootyRaider → Integrated UI → Raid**. In standalone Settings, **Integrated UI** appears directly in the menu. With the integrated Raid tab and **Use Booty logo** enabled, click the logo to open settings in standalone mode or BootySuite.

- Raid sessions, attendance and loot history, including players who leave early.
- Open **Active Raids** or **Saved Raids** next to **New Raid** to choose which sessions to see.
- **Active Raids** shows the ten latest active sessions in one list. Hover over the disabled **New Raid** button to see what is blocking it.
- Find **Sync status** at the bottom left of the raid lists. Open synchronization details with **Sync** on the toolbar.
- Use **Enable data synchronization** in **Settings → General** to share raids and CSR with authorized officers.
- Choose **Main background** for **Raid**, **Raid Stats** and **CSR** in **Settings → General**. In BootySuite, open **Settings → BootyRaider → General**. The gallery includes plain graphite **Default**, **Sons of Mukla 1–3**, **Battlefield**, **Dragon**, **Ragnaros**, **Black** and **Dark rough**. Active Blackwing Lair and Molten Core sessions keep their own artwork when rejoining or after a reload.
- Set **Header background** in the same section for the standalone BootyRaider title and tabs. Choose **Default**, **Black**, **Dark rough**, **Relief Sky** or **Battlefield Sky**.
- Set **Window background** and **Window header background** separately for dialogs and tool windows such as **Start New Raid**, **Raid synchronization** and **Loot Master Mode**. Both settings also apply while editing BootyRaider's Settings.
- **Dark rough** adapts its graphite texture to the full content area in raid views and dialogs.
- The raid action bar includes **Loot Master Mode**, **New Roll**, **Reycoin List**, **Raid Config**, **Share SR**, and **Share Rules**.
- Click **New Roll**, **Reycoin List**, **Share SR** or **Share Rules** again to close its window. Use **Share** in the sharing window to send a Raid Warning.
- **Loot Master Mode** takes over from the Raid window until you close it. Minimize it to keep its header at its current position.
- **About** in standalone shows the installed BootyRaider version over its coastal artwork. The standalone tabs share the BootyRaider banner and crossed-swords icon.
- After a master loot roll ends with no rolls, **Give Item to LM** awards the item to the current Loot Master.
- In **Master Loot**, right-click an item to choose a recipient. Click outside to close the picker. You can give a different item while a roll runs and select a new recipient after a rejected delivery.
- In **Reycoin list**, focus **Item** and Shift-click an item to enter its link. Linked items retain their color and tooltip in the list.
- Configure auto-loot presets and Loot Master window opacity in **Settings → BootyRaider → Addon UI → Raid → Loot Master Mode**. Each preset editor has **Add**, **Save** and **Delete** below its fields. Default preset inclusions cover MC cores and BWL Elementium Ore.
- Rank checkboxes grant extra rights; ordinary MS / OS / eligible Tmog rolls do not require them.
- Tmog uses equipment slots, including all main-hand, off-hand and ranged items.
- Soft Reserve import, matching for late arrivals and manual edits. Type a name or Shift-click an item into the focused field, then click **Add Item**. Missing and invalid SR checks include offline players and players who left. Players who opt out via **Fix Soft Reserve assignments** or submit an empty reservation appear as **No soft reserve** and clear the Missing SR warning for their character.
- A new import can put earlier manual changes up for review. Saving a reservation manually confirms that player's change. Use **Review** in the raid warning or **Review custom SR changes** in Import Soft Reserves for the remaining changes. **Apply selected** reapplies the checked changes and discards the others. **Select All** covers all pages.
- **Set Highly Contested Items** provides separate defaults for Blackwing Lair, Molten Core and Onyxia's Lair. Molten Core priority notes are shown in the list. **Share Rules** lists **Standard MS/OS** for ranks with standard rolling rights only.
- SR-only roll invitations list players with valid reserves, including explicit loot-rights exceptions.
- Raid Stats and CSR points from saved, ended raids. Select one raid and confirm **Remove** to remove its statistics and CSR from history. If the addon is still preparing local raid history, keep the confirmation open while the removal waits.
- Resize **Raid Log** to change the number of visible actions. Select an action to compare its **Before** and **After** values. Hover linked item names to see their tooltips.
- CSR can be read outside WoW from existing saved data using the shared Lua calculation.
- Open **CSR Rules** beside **CSR Test Lab** to configure rank points and archive days. Guild officers can save the rules for the guild. **Cancel** discards your edits.
- New raids capture the current rules. Select **Apply current rules to existing CSR** to recalculate history with the current settings.
- Open **CSR Log** for newly added raids, manual changes and rule updates. Click a row to see the details. CSR changes sync between officers independently of the open raid while data synchronization is enabled.
- CSR includes archived and awarded history by default; awarded entries have no expiry countdown.
- Officer synchronization, session recovery and Raid Log. Open **Sync** for transfer progress, measured speed and the Sync log. Resize Sync to show more rows. Hover over the gold officer count beside the tabs to see **Connection status** with each officer's live average round-trip time.
- Choose **Stop Sync** to stop sending and receiving on this character and notify connected officers. Use **Start Sync** to resume. **Retry Sync** sits beside this switch and is disabled until a retry is available.
- **Raid sync** starts checked in **New Raid**. For a private session, open **Raid Sync** and use **Enable Sync for this raid**. After you remove a reopened session, its completed raid remains **Ended** in Raid synchronization. Preserved unfinished copies are available in **Saved Raids**.
- Join a session shared by an officer in your current group from **Active Raids** after its current data arrives. This download takes precedence over unrelated raid history.
- Joining an active session applies your local auto-loot inclusion and exclusion presets for that raid type. Entries you entered manually stay in the lists.
- In **Compare independent raids**, click the selected option again to clear that decision. Open **Details** to review both values.
- Choose **Turbo 1.5×** or **Turbo 2×** to the right of the progress bar. Each officer opts in on their own client. The connection uses the lower chosen limit, and other officers can stay on **Normal**. Hover over the picker to see the agreed rates. Your choice lasts up to five minutes. Choose **Normal** to end it early.
- After seven unchanged days, completed raids use smaller technical history; saved raids, SR/CSR and officer actions remain available.
- Deleted unsaved sessions keep a small permanent deletion marker. Cleanup runs outside raids and combat.
- Updated officers exchange deletion updates for removed unsaved sessions without downloading their old rosters. Saved raids still synchronize.
- Recover current raid data first; earlier actions download in the background outside raids.
- Catch-up chooses between sending missing changes and transferring the current raid snapshot.
- Live changes take priority and are shared with connected officers without a separate payload copy per recipient.

## Installation

- Install **[BootyLib](https://github.com/tadamczak/BootyLib)** 1.1.0 or later and **BootyRaider** in `Interface/AddOns`.
- Enable both in the addon list and restart WoW. BootySuite is optional.
- SuperWoW and ClassicAPI are optional; use the matching updated BootyLib for native item icons.
- All synchronizing officers must use compatible BootyRaider builds. Keep a SavedVariables backup before upgrading; older builds cannot read the new compact journal.

## Commands

- `/br` — command list.
- `/br raid` — raid sessions.
- `/br stats` — raid statistics.
- `/br csr` — CSR balances.
- `/br config` — settings.
- `/br roll` — custom-roll syntax and options.

**Settings → Commands info** lists the command syntax and the `/bootyraider`
alias. **Profile → Import** applies a profile export as unsaved changes.
**Enable data synchronization** is on by default. A saved profile can opt out.
A clean installation starts on **Default**, with an identical protected
**BootyRaider Default** profile available to restore the shipped settings.
**Profile → Reset All Settings** restores the current profile context's
preferences to their defaults.

## Session basics

- **New Raid** starts a session, including before you join a group. Enter the **Raid ID**, select the raid type and click **Start**.
- Use **View** beside **Search** to switch between **List** and **Groups**. Class, guild rank and search apply in both views. Groups use a compact 2 × 4 grid by default. Drag a player onto a slot to place them there. Find **Group view** and **List view** directly under **Settings → BootyRaider → Addon UI → Raid**.
- Raid lists, history, CSR and loot tools reserve space for a narrow scrollbar when their contents overflow.
- **Active Raids** shows the member count and the raid capacity when the type has a defined limit.
- Find **Session** immediately left of **Raid Info**. In **List**, click a player to see their raid times and any recorded loot.
- New raids record roster changes and loot once the raid group is ready. The header shows **Recording** or **Not Recording**.
- **Session → Raid Log** records officer actions by default. Use **Stop Recording** at the top to pause and hide its entries. **Start Recording** in the same position resumes logging and shows the retained entries again.
- **Pending decision** in Raid Log means the action is waiting on a conflict decision. While Raid Log checks the statuses, the action descriptions stay readable.
- Use **Session → Resume recording** or **Start Recording** in the warning to refresh the roster and record with your current group.
- Minimize the recording warning to put it in the bottom dock, or close it for the current pause.
- Reloading or rejoining an active raid offers **Resume recording** once the raid group is ready.
- **Save Raid** saves while recording continues. Choose **Reload now** to write the save to disk and recover the same session after reload.
- **Leave Session** closes the session on your character. Rejoin it to resume recording.
- To copy a saved raid, use **Session → Save Raid** with a new **Raid ID**.
- **End & Save** saves and ends the shared raid; other officers can choose to continue. If the raid group just disbanded, the confirmed save waits for the remaining raid updates.
- **Session removed** means the saved snapshot remains; load it to start a new session.
- Removing a reopened, previously ended session keeps its saved raid **Ended**.
- After deleting the session and its snapshot, you can reuse the Raid ID. If Raid Stats still holds the old ID, save under another ID or remove the old statistics in Raid Stats first.
- Saved raids show the newest saves first; removed sessions stay out of the Sync list.
- Use the trash action in **Active Raids** to remove a live session and in **Saved Raids** to delete its saved snapshot. Raid Stats has its own removal action.
  Once the session deletion is confirmed, its active row disappears even while raid history is still synchronizing.
- Uncheck **Raid sync** for a private raid; previously shared copies remain.
- In the Sync window, **Start Sync** enables syncing for the character. A private raid has its own **Enable Sync for this raid** action once character sync is on.
- **Sync** shows the phase and the raid being transferred. The percentage covers the measured raid queue or one whole snapshot and stays visible between snapshot pages. Incompatible addons are reported next to the affected officer.
- Interrupted transfers resume automatically when the officer reconnects after a reload or instance transition.
- **Raid status** lists shared sessions and snapshots. Use it to review conflicts or compare an entry with the open raid. Resize the comparison to change how many differences fit per page. Open **Details** for side-by-side raid values and hover over an item name to see its tooltip. Available history can sync with a session open when you are outside combat and the raid group.
- **Sync log** groups related changes, reports history transfers, and names the officer and cause of a failed transfer.
- Use `/reload` or log out normally to write saved and received raid data to disk.

**Upgrading from old test builds:** pre-journal raid/CSR test data is cleared once; settings and current synchronized data are retained.
