CURIOS AUSPEX v2.5
==================

Curios Auspex turns Character Select into a compact Curio shopping dashboard for every operative. It tracks owned Curios, scans the Armoury Exchange and Sire Melk, and shows which characters still have useful Curios available.


v2.5 - UPGRADE AWARENESS & MOURNINGSTAR EXPANSION
------------------------------------------------
Tested on Darktide 1.14.0-b840071 (December 11, 2026).

Mod Options > Curios Auspex > Curio Wishlist:
- Upgrade Awareness (off by default): once a stat goal is met, find offers strictly better than the weakest roll in your best target-sized set of qualifying owned Curios. Supports Toughness, Health and Stamina. Set a minimum below the maximum if you want to collect lower rolls and improve them later. Desired Quantity 0 disables that stat; Wounds are unchanged.
- Show All Matching Offers (off by default): expose every distinct eligible offer, even if only one more Curio is needed. Open VIEW MATCHES in Character Select or hold the Mourningstar interaction key. Both panels show four offers per page. The Character Select rail retains up to two BUY buttons per vendor.

Character Select: automatic left/right positioning based on native geometry, synchronized native-list scrolling, fixed rotation strip, aligned matches inbox, and BUY buttons clipped to the visible list area. Upgrade details are highlighted.

Mourningstar: compact timers and roster-wide match/upgrade counts; hold your assigned interaction key for the expanded list. Filter All / Upgrades / Wishlist, use PREV/NEXT, and release the key to collapse. Purchase feedback indicates buying, verifying, verified, incomplete verification or failure. Custom HUD positioning remains optional.

Upgrade-aware notifications report counts and prioritize upgrade-bearing entries. The shared manual BUY / CONFIRM path revalidates the exact offer, current eligibility, price, currency and wallet. A per-operative verification guard prevents overlapping purchases while an earlier one settles. No automatic buying, retries, bulk purchases or new backend request paths.

v2.4 RELEASE
------------
- Tested with Darktide 1.14.0 (build 837429), including Armoury and Sire Melk store discovery for the new dauntless archetype.
- Adds a read-only Compatibility Sentinel that reports the initial settled health state, changes, warnings and recovery; unchanged healthy scans remain quiet.
- Checks for unrecognized Curio primary traits during inventory-only refreshes and completed store cycles.
- Adds read-only purchase verification using existing inventory and targeted store refreshes. A purchased offer may remain in the catalogue as inactive or disappear entirely; both are valid store evidence when the inventory check also succeeds.
- Verification adds no backend requests and never retries or repeats a purchase.
- Retains the v2.3.1 percent-safe logging fix and existing purchase validation, scan timing, thresholds, UI layout and notifications.
- Resolution diagnostics report unavailable rather than substituting a misleading physical resolution.

v2.3.1 HOTFIX
--------------
- Fixes a crash when diagnostic logging encounters Curio labels or notification text containing a percent sign, such as 21% Health or 17% Toughness.
- Hardens Curios Auspex warning logging against the same percent-formatting failure.
- Purchase validation, store scanning, notifications, Character Select layout, Mourningstar widget behavior, and backend request timing are unchanged.

FEATURES
--------
- Per-operative qualifying Curio counts for Toughness, Health, Stamina, and Wound.
- Configurable inclusive minimum rolls and desired quantities for each Curio type.
- Green checkmarks on Character Select when an operative meets or exceeds a configured Curio target.
- One fixed Armoury / Sire Melk rotation strip above Character Select that remains visible while scrolling.
- Plain-English store results beside each operative, including exact matches or FOUND counts.
- Safe per-offer BUY -> CONFIRM purchasing from Character Select and actionable Mourningstar widget rows across monitored operatives.
- Multiple qualifying offers remain separate purchases; there is no bulk-buy path.
- Before currency is spent, the exact offer is fetched again and revalidated for availability, Curio type/roll, remaining target need or enabled upgrade eligibility, price, and wallet balance.
- Inventory and the affected store refresh after a successful purchase.
- Store-refresh notifications appear in the Mourningstar after a confirmed backend rotation. If a store refreshes during a mission, the notification waits until you return.
- Refresh notifications report the matching operative name, store, and Curio stat/roll across monitored operatives.
- Optional compact Mourningstar Store Widget showing current operative store countdowns, roster-wide match counts and a hold-to-expand matching offer panel.
- Widget scale from 50% to 150%.
- Optional Custom HUD positioning integration, with built-in X/Y positioning as a fallback.
- One-shot Store Refresh Notification test plus optional detailed diagnostics.

DEFAULTS
--------
Armoury scanning: On
Sire Melk scanning: On
Store refresh notifications: On
Upgrade Awareness: Off
Show All Matching Offers: Off
Mourningstar Store Widget: On
Custom HUD Positioning: On
Widget Scale: 100%
Hold to Interact with Widget: Unbound (bind a preferred key; Left Ctrl is a convenient suggested binding)
Toughness: 17% minimum, desired quantity 3
Health: 21% minimum, desired quantity 3
Stamina: +3 minimum, desired quantity 3
Wound: desired quantity 0 (opt-in)
Unknown/high-roll diagnostics: Off
Detailed diagnostic logging: Off

Minimum Roll is inclusive. For example, a 15% Toughness minimum accepts 15%, 16%, and 17%. Set Desired Quantity to 0 to ignore that Curio type.

MOURNINGSTAR WIDGET
-------------------
The compact widget is drawn only in the Mourningstar. It keeps both current operative store countdowns visible and shows counts of eligible offers and upgrades across the monitored roster. When matches are available, hold the interaction key to open a four-offer-per-page panel. Filter All, Upgrades or Wishlist; use PREV/NEXT to access more offers. Each row identifies its operative, vendor, roll, price and exact offer. Release the key to collapse. Refresh notifications no longer replace the countdowns; the compact status line reports the refresh.

To interact with purchase buttons, bind Hold to Interact with Widget in Mod Options. Hold that key to push Darktide's interactive HUD cursor, click BUY and CONFIRM, then release the key to immediately return to normal camera control. The key is unbound by default; Left Ctrl is a convenient test binding if it does not conflict with your controls.

Widget Scale resizes the full visual panel from 50% to 150%. When Custom HUD is installed and Custom HUD Positioning is enabled, Custom HUD owns the saved position while Curios Auspex owns the scale. If Custom HUD is unavailable or integration is disabled, the built-in Horizontal and Vertical Position settings are used instead.

CHARACTER SELECT / AFK
----------------------
While Character Select remains open, the mod checks for due store scans without requiring user input. This requires an active authenticated game session and enabled store scanning. Game disconnects, suspension or sleep can interrupt scanning. Refresh notifications are delivered in the Mourningstar, not as independent desktop alerts.
The Auspex side rail follows the native operative rows; it is not an independent scrollable list. Scroll over the native character list. Independent rail scrolling is not implemented in this release.

STORE REFRESH NOTIFICATIONS
---------------------------
Live notifications are sent only after Darktide's backend confirms that a tracked store has advanced to a new rotation. The countdown reaching zero by itself does not trigger a notification. If the refresh occurs while you are away from the Mourningstar, Auspex refreshes relevant data and reports it after you return. Eligible upgrades are counted explicitly and upgrade-bearing operative entries are listed first within each vendor.

For troubleshooting, Advanced / Diagnostics contains a one-shot Test Store Refresh Notification control that uses live Auspex data and the same notification path as a real refresh.

PURCHASE SAFETY
---------------
A BUY press arms one exact offer. The same button must be pressed again as CONFIRM within four seconds. This safety contract is shared by Character Select and the Mourningstar expanded panel BUY controls. Before purchase, Auspex re-fetches the target operative's store and revalidates that exact offer, including its offer id, Curio type, exact roll, remaining wishlist need or enabled upgrade eligibility, currency, price, and wallet balance. If any of those checks change or cannot be verified, nothing is purchased and the store is refreshed. Failed purchases are not automatically retried.

INSTALLATION / UPDATE
---------------------
Requires Darktide Mod Framework (DMF).

1. Extract the RequisitionAuspex folder into your Darktide mods directory, replacing the existing folder when updating.
2. Make sure RequisitionAuspex is present in mod_load_order.txt.
3. Launch Darktide and configure Curios Auspex from Mod Options.

The internal folder/mod ID remains RequisitionAuspex for update compatibility. The user-facing mod name is Curios Auspex.

OPTIONAL COMPATIBILITY
----------------------
Custom HUD is optional. If installed, Curios Auspex can hand Mourningstar widget positioning to Custom HUD. No additional mod is required for the core Curios Auspex scanner, Character Select UI, purchase controls, timers, or notifications.

COMPATIBILITY NOTE
------------------
Darktide backend/store formats can change with game patches. If a future update produces an unknown Curio result, Advanced / Diagnostics contains opt-in troubleshooting tools.
