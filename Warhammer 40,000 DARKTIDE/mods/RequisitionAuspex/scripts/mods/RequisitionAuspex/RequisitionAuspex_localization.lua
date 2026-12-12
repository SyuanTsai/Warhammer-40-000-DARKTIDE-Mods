return {
    upgrade_awareness = { en = "Upgrade Awareness" },
    upgrade_awareness_description = { en = "Find better rolls even after a desired quantity is reached. Compares with the weakest of your best target-sized set. Does not buy automatically. Off by default." },
    multiple_offer_choices = { en = "Show All Matching Offers" },
    multiple_offer_choices_description = { en = "Show every eligible offer as a separate choice in View Matches, even if only one more Curio is needed. Each purchase is rechecked against current stock. Off by default." },
    ca_compact_open = { en = "VIEW MATCHES" },
    ca_compact_close = { en = "CLOSE AUSPEX" },
    ca_compact_prev = { en = "PREV" },
    ca_compact_next = { en = "NEXT" },
    ca_compact_empty = { en = "No offers match your Curio targets." },
    ca_inbox_scanning = { en = "Checking the stores…" },
    ca_inbox_close = { en = "CLOSE MATCHES" },
    ca_inbox_armoury = { en = "ARMOURY" },
    ca_rail_title = { en = "CURIOS AUSPEX" },
    ca_inbox_melk = { en = "SIRE MELK'S" },
    mod_description = {
        en = "Tracks Curio stock and scans the Armoury Exchange and Sire Melk for every operative.",
    },

    group_stores = {
        en = "Stores",
    },
    group_stores_description = {
        en = "Choose which requisition stores Curios Auspex watches. Each store is rescanned only when Darktide reports that store's rotation has expired.",
    },
    scan_armoury = {
        en = "Armoury Exchange",
    },
    scan_armoury_description = {
        en = "Watch each operative's Armoury Exchange. Curios Auspex follows Darktide's actual store rotation timestamp instead of polling the store repeatedly.",
    },
    scan_melk = {
        en = "Sire Melk - Limited Time Acquisitions",
    },
    scan_melk_description = {
        en = "Watch each operative's Sire Melk Limited Time Acquisitions. Melk's rotation is tracked independently from the Armoury Exchange.",
    },

    store_refresh_notifications = {
        en = "Store Refresh Notifications",
    },
    store_refresh_notifications_description = {
        en = "Show an in-game notification after a tracked store refresh is confirmed. If a store refreshes while you are in a mission, Curios Auspex waits and reports the refreshed stock when you return to the Mourningstar. Enabled by default.",
    },
    hub_widget_enabled = {
        en = "Mourningstar Store Widget",
    },
    hub_widget_enabled_description = {
        en = "Show a compact Curios Auspex widget while in the Mourningstar. It follows your active operative and displays live Armoury/Sire Melk countdowns plus any Curios that currently match that operative's targets. Enabled by default.",
    },
    hub_widget_custom_hud = {
        en = "Custom HUD Positioning",
    },
    hub_widget_custom_hud_description = {
        en = "When Custom HUD is installed and enabled, let it control the Mourningstar widget position. Curios Auspex stops rewriting the widget coordinates so Custom HUD can drag, nudge, snap and save it normally. The X/Y settings below remain the fallback when Custom HUD is unavailable or this option is Off. Enabled by default.",
    },
    hub_widget_scale = {
        en = "Widget Scale",
    },
    hub_widget_scale_description = {
        en = "Resize the entire Mourningstar widget while preserving its proportions. Custom HUD can continue to control the widget position independently. Default: 100%%.",
    },
    widget_scale_50 = { en = "50%%" },
    widget_scale_60 = { en = "60%%" },
    widget_scale_70 = { en = "70%%" },
    widget_scale_80 = { en = "80%%" },
    widget_scale_90 = { en = "90%%" },
    widget_scale_100 = { en = "100%%" },
    widget_scale_110 = { en = "110%%" },
    widget_scale_120 = { en = "120%%" },
    widget_scale_130 = { en = "130%%" },
    widget_scale_140 = { en = "140%%" },
    widget_scale_150 = { en = "150%%" },
    character_select_panel_side = {
        en = "Character Select Panel Side",
    },
    character_select_panel_side_description = {
        en = "Choose where the Character Select Curios Auspex rail appears. Auto picks a safe side. Left and Right are placement preferences; if the requested side cannot fit without covering Darktide's portrait column, Auspex safely uses the opposite side.",
    },
    character_panel_side_auto = {
        en = "Auto",
    },
    character_panel_side_left = {
        en = "Left",
    },
    character_panel_side_right = {
        en = "Right",
    },
    hub_widget_x = {
        en = "Widget Horizontal Position",
    },
    hub_widget_x_description = {
        en = "Move the Mourningstar widget left or right. 0 is the far left and 100 is the far right.",
    },
    hub_widget_y = {
        en = "Widget Vertical Position",
    },
    hub_widget_y_description = {
        en = "Move the Mourningstar widget up or down. 0 is the top and 100 is the bottom.",
    },
    hub_widget_interact_key = {
        en = "Hold to Interact with Widget",
    },
    hub_widget_interact_key_description = {
        en = "While in the Mourningstar, hold this key to expand available matches, filter upgrades or wishlist offers, and click BUY / CONFIRM. Release to collapse and restore normal camera control. Assign a key such as Left Ctrl.",
    },

    group_curio_wishlist = {
        en = "Curio Stock Targets",
    },
    group_curio_wishlist_description = {
        en = "Use the arrow selectors to choose the minimum primary roll you will accept and how many qualifying Curios you want each operative to own. A minimum of 15%% Toughness, for example, accepts 15%%, 16%%, or 17%%. Set Desired Quantity to 0 to ignore a Curio type.",
    },
    minimum_toughness = {
        en = "Toughness - Minimum Roll",
    },
    minimum_toughness_description = {
        en = "Lowest Toughness blessing Curios Auspex should accept. Higher rolls also qualify. Default is the endgame maximum of 17%%.",
    },
    target_toughness = {
        en = "Toughness - Desired Quantity",
    },
    target_toughness_description = {
        en = "How many Toughness Curios meeting your Minimum Roll you want each operative to own. Default: 3. Set to 0 to stop watching Toughness.",
    },
    minimum_health = {
        en = "Health - Minimum Roll",
    },
    minimum_health_description = {
        en = "Lowest Health blessing Curios Auspex should accept. Higher rolls also qualify. Default is the endgame maximum of 21%%.",
    },
    target_health = {
        en = "Health - Desired Quantity",
    },
    target_health_description = {
        en = "How many Health Curios meeting your Minimum Roll you want each operative to own. Default: 3. Set to 0 to stop watching Health.",
    },
    minimum_stamina = {
        en = "Stamina - Minimum Roll",
    },
    minimum_stamina_description = {
        en = "Lowest Stamina blessing Curios Auspex should accept: +1, +2, or +3. Higher rolls also qualify.",
    },
    target_stamina = {
        en = "Stamina - Desired Quantity",
    },
    target_stamina_description = {
        en = "How many Stamina Curios meeting your Minimum Roll you want each operative to own. Default: 3. Set to 0 to stop watching Stamina.",
    },
    target_wounds = {
        en = "Wound - Desired Quantity",
    },
    target_wounds_description = {
        en = "How many +1 Wound Curios you want each operative to own. Wound Curios have no variable primary roll, so only quantity is needed. Default: 0 (opt-in).",
    },
    percent_symbol = {
        en = "%%",
    },

    roll_5_percent = {
        en = "5%%",
    },
    roll_6_percent = {
        en = "6%%",
    },
    roll_7_percent = {
        en = "7%%",
    },
    roll_8_percent = {
        en = "8%%",
    },
    roll_9_percent = {
        en = "9%%",
    },
    roll_10_percent = {
        en = "10%%",
    },
    roll_11_percent = {
        en = "11%%",
    },
    roll_12_percent = {
        en = "12%%",
    },
    roll_13_percent = {
        en = "13%%",
    },
    roll_14_percent = {
        en = "14%%",
    },
    roll_15_percent = {
        en = "15%%",
    },
    roll_16_percent = {
        en = "16%%",
    },
    roll_17_percent = {
        en = "17%%",
    },
    roll_18_percent = {
        en = "18%%",
    },
    roll_19_percent = {
        en = "19%%",
    },
    roll_20_percent = {
        en = "20%%",
    },
    roll_21_percent = {
        en = "21%%",
    },
    roll_plus_1 = {
        en = "+1",
    },
    roll_plus_2 = {
        en = "+2",
    },
    roll_plus_3 = {
        en = "+3",
    },
    quantity_0 = {
        en = "0",
    },
    quantity_1 = {
        en = "1",
    },
    quantity_2 = {
        en = "2",
    },
    quantity_3 = {
        en = "3",
    },
    quantity_4 = {
        en = "4",
    },
    quantity_5 = {
        en = "5",
    },
    quantity_6 = {
        en = "6",
    },
    quantity_7 = {
        en = "7",
    },
    quantity_8 = {
        en = "8",
    },
    quantity_9 = {
        en = "9",
    },
    quantity_10 = {
        en = "10",
    },
    quantity_11 = {
        en = "11",
    },
    quantity_12 = {
        en = "12",
    },
    quantity_13 = {
        en = "13",
    },
    quantity_14 = {
        en = "14",
    },
    quantity_15 = {
        en = "15",
    },
    quantity_16 = {
        en = "16",
    },
    quantity_17 = {
        en = "17",
    },
    quantity_18 = {
        en = "18",
    },
    quantity_19 = {
        en = "19",
    },
    quantity_20 = {
        en = "20",
    },

    group_advanced = {
        en = "Advanced / Diagnostics",
    },
    group_advanced_description = {
        en = "Optional diagnostics for troubleshooting unusual store or Curio data. Leave these off during normal play unless you are investigating a problem.",
    },
    show_unclassified_max = {
        en = "Show unknown max-roll Curios",
    },
    show_unclassified_max_description = {
        en = "Flag an unknown result when a high-roll Curio cannot be classified confidently. Useful after game updates or when troubleshooting new Curio data; off by default.",
    },
    test_refresh_notification = {
        en = "Test Store Refresh Notification",
    },
    test_refresh_notification_description = {
        en = "Turn this On once to run a one-shot notification test using live Curios Auspex match data. The switch resets itself Off. In a mission, the test waits until you return to the Mourningstar, matching the real notification path.",
    },
    debug_logging = {
        en = "Detailed diagnostic logging",
    },
    debug_logging_description = {
        en = "Write detailed Auspex store, inventory, rotation, and Curio trait information to the Darktide console log. Useful for troubleshooting; off by default.",
    },
}
