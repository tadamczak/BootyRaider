# Changelog

## 2.3.0-dev.8 — 2026-12-21

- Restore Loot Master settings and custom contested items when switching raid sessions.
- Gray out unavailable join buttons in active raid tables.

## 2.3.0-dev.7 — 2026-12-21

- Show the Active Raids table with just the join action in Switch Session.
- Close LM Config preset menus when clicking outside them.

## 2.3.0-dev.6 — 2026-12-20

- Switch between active raids without resuming recording or leaving the current session first.

## 2.3.0-dev.5 — 2026-12-20

- Align New Raid fields and add a loot rules preset selector to active raids.
- Enable SR and HCI only in the PuG preset.

## 2.3.0-dev.4 — 2026-12-20

- Recognize Renataki and Master Blacksmith Rolfen in Boss only LM.

## 2.3.0-dev.3 — 2026-12-20

- Switch to Master Loot on boss combat and keep it through the last boss loot slot.

## 2.3.0-dev.2 — 2026-12-20

- Add raid sync connections, current transfer partners, and remembered addon versions.

## 2.3.0-dev.1 — 2026-12-20

- Add Boss only LM, PuG loot rules for new raids, and four Edge of Madness exclusions to ZG.
- Label the New Raid synchronization checkbox Enable Raid Sync.

## 2.2.3-dev.1 — 2026-12-20

- Fix item-name hover and click targets in CSR without ClassicAPI.

## 2.2.2 — 2026-12-18

- Fix active raid rejoining, first sync after leaving, and shared deletions. Show the session name when joining and the recipient during sync. Skip obsolete snapshots for deleted raids.
- Approve selected loot-rights exceptions in Fix SR, clear obsolete SR import warnings, and exclude offline players from SR wins.
- Apply banker rank aliases and read Officer Wukong's loot rank from Officer's Note, with Chimp as the fallback.
- Clarify grouped sync status and keep minimized Loot Master Mode to its header.

## 2.2.1 — 2026-12-17

- Keep New Raid available during officer sync and ignore incomplete local session references.
- Show incoming sessions in Active Raids and defer unrelated raid transfers while grouped.

## 2.2.0 — 2026-12-17

- Add shared CSR Rules and CSR Log. Sync CSR during raids. Defaults are 90 days and 10 points for Silverback, with 0 for other ranks.
- Prioritize the group's active raid and show live sync in the footer. Share deletions without resending obsolete unsaved rosters.
- Apply local auto-loot presets when joining, sort Raid Stats newest first, and explain or disable unavailable raid actions.

## 2.1.0 — 2026-12-14

- Add raid and dialog backgrounds, Settings profile import and protected factory settings.
- Improve officer synchronization progress, retry and recovery. Add negotiated Turbo controls and keep preserved snapshots in the sync catalogue.
- Review custom Soft Reserve changes after imports and keep departed participants in validation and restored raid history.
- Improve raid comparison and Raid Log details, broaden Master Loot retry options and restore immediate deletion of eligible raids.

## 2.0.1 — 2026-12-06

- Use the BootyLib 0.2.0 component API for raid windows and artwork.
- Keep raid workflows and saved data compatible with the previous release.
- Accept a delayed sync receipt after retrying a transfer.

## 2.0.0 — 2026-12-04

- Prioritize live raid sync and compact settled history after seven days while preserving saved raids, loot, SR and CSR.
- Save during live recording and recover sessions and snapshots after reload.
- Apply item-specific rights and explicit exceptions to named SR roll invitations and rerolls.
- Configure CSR rank points and expiry. Import SR and see cached item icons on stock clients.
- Update all syncing officers together and back up your SavedVariables before upgrading.

## 1.0.4 — 2026-11-08

- Fix raid synchronization on clients without the coroutine library while retaining bounded processing.
- Show archived and awarded CSR by default; awarded entries are grey, keep their status color and show no expiry countdown.
- Identify synchronization failures by officer and cause without duplicate interruption logs.

## 1.0.3 — 2026-11-08

- Add Elementium Ore to default BWL inclusions; extend BWL, MC and Kara10 exclusions with formulas, plans, sacks and the two Kara10 hatchlings. Saved preset edits are retained.

## 1.0.2 — 2026-11-07

- Keep warning INFO windows open during refresh and explain HCI restrictions correctly.
- Keep saved raids in a stable order and retain Ended status when a reopened session is removed.
- Clarify that MS / OS / Tmog rolls do not require extra rank rights.
- Allow Tmog by equipment slot, including shields, holdables and relics.
- Requires BootyLib 0.1.0; existing saved data is retained.

## 1.0.1 — 2026-11-01

- Reduce loot-related memory churn and repeated UI work during long raids.
- Save recorded raids incrementally and avoid repeated synchronization attempts to offline officers.
- Copy large raids under a new Raid ID without replacing the original or exposing incomplete data.
- Clarify retained snapshots with **Session removed** and keep the README concise.
- Requires BootyLib 0.1.0. Update all synchronizing officers together; current saved data is retained.

## 1.0.0 — 2026-10-31

- First production release of raid sessions, loot tools, Soft Reserves, Raid Stats and CSR, standalone or in Booty Suite.
- Synchronize authorized officers, recover interrupted sessions and review saved-raid conflicts; private raids remain independent.
- Retain departed participants, named reserves and completed history, with compact CSR views and an isolated Test Lab.
- Bound background synchronization and hidden UI work. Preserve existing journal data and preferences.
- Requires BootyLib 0.1.0. Update all synchronizing officers together. Pre-journal test raid/CSR data is reset once.
