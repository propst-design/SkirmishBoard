# SkirmishBoard

A lightweight, live World of Warcraft nameplate tactical board for PvP and open-world combat.

SkirmishBoard scans active nameplates within **30m** (configurable `15–60m`) and splits nearby units into **Hostiles** and **Friendlies**, showing each unit's **health bar**, **current target** (`> Name` or `> YOU`), and **incoming attacker count** (`x1`, `x2`, `x3+`). Whoever is getting piled on floats to the top with a highlight and a **PEEL / KILL** alert strip so you can see at a glance who is around you and who is getting focused.

## Why It Doesn't Freeze in Combat

Many roster addons couple their visual rows directly to `SecureActionButtonTemplate` frames, forcing them to freeze the entire board during `InCombatLockdown()`. SkirmishBoard **decouples** the non-secure visual board from pre-allocated `SecureActionButtonTemplate` click overlays:
- **Left-Click** any bound row to **Target** (`Shift + Left-Click` to **Focus**).
- During combat, bound rows stay pinned in their slots so clicking a row **always** targets the exact unit shown, while HP bars, targets (`> Name` / `> YOU`), pile-on heat (`x2`/`x3+`), `PEEL:`/`KILL:` alerts, and newly arriving units continue updating live every `0.2s` with **zero combat taint**.
- Leaving combat immediately re-sorts and binds newly arrived rows. (Can be toggled off via **Click-to-Target Rows** in `/sb`.)

## Features

- **Live Combat Updates:** Non-secure frames + pre-allocated row pools — never freezes in combat.
- **Hostiles vs. Friendlies:** Side-by-side or stacked layout; supports players, hostile wild mobs, neutral mobs (amber tint), and optional friendly NPCs.
- **Maximum Legal 360° Awareness:** Combines active `nameplate1..40`, group tokens (`party`/`raid`), extra live tokens (`target`, `focus`, `mouseover`, `targettarget`, `partyNtarget`/`raidNtarget` to spot enemies behind your camera via teammates), and passive **open-world combat-log sightings** (`COMBAT_LOG_EVENT_UNFILTERED`, non-instance only) to catch players casting/fighting behind you or with friendly nameplates off.
- **Focus-Fire & Pile-On Tracking:** `x2` / `x3+` heat badges, left-edge alert bars, and a `PEEL:` / `KILL:` top strip.
- **Secret-Value Safe (12.0 / Midnight & Forever 1.60.1):** All unit probes are `pcall`-wrapped and `issecretvalue`-guarded; secret names and health values are passed straight to C-side widgets.
- **Anti-Flicker Hold:** Configurable grace period (default `1.5s`) fades units briefly before removing them when they strafe across the range boundary.
- **Standalone Minimap Button:** Draggable around the minimap border (`Left-Click` Options, `Right-Click` Show/Hide, `Shift+Left` Lock/Click-Through, `Shift+Right` Test Preview).
- **Customizable UI:** Scale, background opacity, font size, row height, column width, HP bar fills, title bar toggle, and out-of-combat fade.

## Installation

1. Download or clone this repository into your WoW `Interface/AddOns/` directory as a folder named `SkirmishBoard`:
   ```text
   Interface/AddOns/SkirmishBoard/
   ├── SkirmishBoard.toc
   ├── Core.lua
   ├── Scanner.lua
   ├── Board.lua
   ├── Minimap.lua
   └── Options.lua
   ```
2. Restart World of Warcraft and enable **SkirmishBoard** in the AddOns menu.
3. Make sure **Enemy Nameplates (`V`)** and (for solo world PvP friendlies) **Friendly Nameplates (`Shift+V`)** are enabled.

## Updating

SkirmishBoard includes a zero-dependency Windows auto-updater right inside the addon folder:

- **One-click update:** Double-click `Update-SkirmishBoard.cmd` inside `Interface/AddOns/SkirmishBoard/`. It checks GitHub Releases, verifies the download checksum, and updates the addon in place without touching your settings (`WTF/SavedVariables`).
- **Automatic updates on sign-in:** When `Update-SkirmishBoard.cmd` finishes, press **A** to toggle automatic background updates on Windows sign-in (adds/removes a standard Startup shortcut — no admin rights needed).
- **CLI flags** (optional): `Update-SkirmishBoard.cmd -Check` (check only), `-Force` (reinstall), `-EnableAuto`, `-DisableAuto`, or `-Auto` (silent mode; logs to `updater.log`).

## Slash Commands

| Command | Action |
|---|---|
| `/sb` | Open the 2-tab options window |
| `/sb toggle` | Show or hide the board |
| `/sb lock` | Lock / unlock dragging (click-through when locked) |
| `/sb layout` | Switch between Side-by-Side and Stacked layout |
| `/sb swap` | Swap Hostiles / Friendlies order in either layout |
| `/sb range <15-60>` | Set scan range in yards (default `30`) |
| `/sb npcs` | Toggle scanning hostile & neutral wild mobs |
| `/sb minimap` | Show or hide the minimap button |
| `/sb test` | Toggle a fake 5v5 PvP skirmish preview |
| `/sb debug` | Print active nameplates and range probe results to chat |
| `/sb reset` | Reset all settings and board position to defaults |
