Field Awareness 1.8.1 — December 11, 2026
Creator: joERodman

Changes since public version 1.7.3:
- Native enemy marks retain their intended colors over Field Awareness body outlines. Focus Target keeps its native yellow highlight by default.
- Disrupt Destiny now preserves its native purple target highlight and adds a matching purple diamond. The diamond floats above the health bar and the full debuff/stack display, with a gap above the highest row.
- Disrupt Destiny and Focus Target each have a separate On/Off control, both On by default, directly below Poxburster color flashes. Focus Target Off lets an enabled Field Awareness body outline use its configured color; it does not disable the native tag icon, talent benefits, or Input Mod automatic targeting.
- Added Flame weapon weak-spot range: Off, Highlight when in range, or Hide when out of range. Off is the default. Highlight keeps the dot visible but shows its border only within the wielded flame staff/flamethrower's calculated range; Hide removes the entire dot outside that range. Boss, Monstrosity and Daemonhost dots are unchanged. Other ranged weapons are unchanged. Distance is an aid, not a guarantee that aim, spread or obstructions permit a hit.
- Corrected recognition of the game's processed flame staff and flamethrower range profiles so both optional range modes apply correctly.
- Included a narrow clothing-color correction for affected trash mobs. Trash-mob outlines remain Off by default and under investigation; this is not a complete fix for every partial-body or missing-head case. Enable them only if you want to try the work in progress.
- Retained the Twins encounter/gas crash correction from 1.7.3.
- The public package excludes the private screenshot capture code, menu controls, key binding, Windows helpers and captured files. Development/performance recording options remain Off by default.

Field Awareness 1.8.1 — INSTALL / UPDATE
Creator: joERodman

Requires Darktide Mod Loader (DML) and Darktide Mod Framework (DMF).
1. Close Darktide and back up your current mod folder and saved preferences.
2. Extract this archive into the Darktide game root so its lowercase mods folder merges with the existing mods folder. Alternatively, copy the inner Field_Awareness folder into the game's mods folder. Choose Copy and Replace when prompted.
3. Keep Field_Awareness enabled exactly once in mod_load_order.txt. Preserve your other mod entries.
4. Keep your saved preferences; this download does not include a personal user_settings.config. We are attempting to preserve your settings for future updates. Defaults apply to new or reset settings.

Do not nest this archive's mods folder inside the game's existing mods folder.
Do not install a second versioned copy of the same mod beside the stable folder.
Each of joERodman's mods is independently usable; the other two are optional.
