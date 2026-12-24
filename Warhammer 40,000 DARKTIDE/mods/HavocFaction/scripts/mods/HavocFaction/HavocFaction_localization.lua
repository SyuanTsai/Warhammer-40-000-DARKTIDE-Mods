local mod = get_mod("HavocFaction")

return {
    mod_name = {
        en = "Havoc Faction",
        ru = "Havoc Faction",
    },
    mod_description = {
        en = "Shows whether the next Havoc assignment is Scabs, Dregs or Mixed, next to the map name on the Havoc terminal. Read from the order's faction flag, so it is known before you launch.",
        ru = "Показывает, кто будет в следующем Havoc-задании — Скабы, Дреги или микс — рядом с названием карты на терминале Havoc. Берётся из faction-флага заказа, поэтому известно до старта.",
    },

    -- Faction labels (renegade = Scabs, cultist = Dregs).
    scabs = {
        en = "Scabs",
        ru = "Скабы",
    },
    dregs = {
        en = "Dregs",
        ru = "Дреги",
    },
    mixed = {
        en = "Mixed",
        ru = "Микс",
    },
    unknown = {
        en = "Mixed?",
        ru = "Микс?",
    },

    show_when_unknown = {
        en = "Show when faction not specified",
        ru = "Показывать, когда фракция не задана",
    },
    show_when_unknown_desc = {
        en = "If the order has no faction flag, show 'Mixed?' instead of nothing.",
        ru = "Если в заказе нет faction-флага — показывать «Микс?» вместо пустоты.",
    },

    cmd_faction_desc = {
        en = "Show the current Havoc assignment faction (Scabs / Dregs / Mixed)",
        ru = "Показать фракцию текущего Havoc-задания (Скабы / Дреги / Микс)",
    },
    echo_faction_prefix = {
        en = "Current Havoc faction:",
        ru = "Текущая фракция Havoc:",
    },
    echo_faction_none = {
        en = "Current Havoc order has no faction restriction (mixed / not specified).",
        ru = "У текущего Havoc-заказа нет ограничения по фракции (микс / не задано).",
    },
    echo_not_ready = {
        en = "Havoc service is not ready yet.",
        ru = "Сервис Havoc ещё не готов.",
    },
    echo_error = {
        en = "Failed to fetch Havoc data.",
        ru = "Не удалось получить данные Havoc.",
    },
}
