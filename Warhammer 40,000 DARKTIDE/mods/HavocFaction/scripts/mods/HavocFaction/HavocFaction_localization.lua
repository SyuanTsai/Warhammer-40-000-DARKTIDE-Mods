local mod = get_mod("HavocFaction")

return {
    mod_name = {
        ["zh-tw"] = "浩劫敵方陣營",
        en = "Havoc Faction",
        ru = "Havoc Faction",
    },
    mod_description = {
        ["zh-tw"] = "在浩劫終端機的地圖名稱旁顯示下一項浩劫任務的敵方陣營（血痂、渣滓或混合）。資訊取自任務的陣營標記，出發前就能查看。",
        en = "Shows whether the next Havoc assignment is Scabs, Dregs or Mixed, next to the map name on the Havoc terminal. Read from the order's faction flag, so it is known before you launch.",
        ru = "Показывает, кто будет в следующем Havoc-задании — Скабы, Дреги или микс — рядом с названием карты на терминале Havoc. Берётся из faction-флага заказа, поэтому известно до старта.",
    },

    -- Faction labels (renegade = Scabs, cultist = Dregs).
    scabs = {
        ["zh-tw"] = "血痂",
        en = "Scabs",
        ru = "Скабы",
    },
    dregs = {
        ["zh-tw"] = "渣滓",
        en = "Dregs",
        ru = "Дреги",
    },
    mixed = {
        ["zh-tw"] = "混合",
        en = "Mixed",
        ru = "Микс",
    },
    unknown = {
        ["zh-tw"] = "混合？",
        en = "Mixed?",
        ru = "Микс?",
    },

    show_when_unknown = {
        ["zh-tw"] = "未指定陣營時仍顯示",
        en = "Show when faction not specified",
        ru = "Показывать, когда фракция не задана",
    },
    show_when_unknown_desc = {
        ["zh-tw"] = "若任務沒有陣營標記，則顯示「混合？」而不留白。",
        en = "If the order has no faction flag, show 'Mixed?' instead of nothing.",
        ru = "Если в заказе нет faction-флага — показывать «Микс?» вместо пустоты.",
    },

    cmd_faction_desc = {
        ["zh-tw"] = "顯示目前浩劫任務的敵方陣營（血痂／渣滓／混合）",
        en = "Show the current Havoc assignment faction (Scabs / Dregs / Mixed)",
        ru = "Показать фракцию текущего Havoc-задания (Скабы / Дреги / Микс)",
    },
    echo_faction_prefix = {
        ["zh-tw"] = "目前浩劫任務的敵方陣營：",
        en = "Current Havoc faction:",
        ru = "Текущая фракция Havoc:",
    },
    echo_faction_none = {
        ["zh-tw"] = "目前的浩劫任務沒有限制敵方陣營（混合或未指定）。",
        en = "Current Havoc order has no faction restriction (mixed / not specified).",
        ru = "У текущего Havoc-заказа нет ограничения по фракции (микс / не задано).",
    },
    echo_not_ready = {
        ["zh-tw"] = "浩劫服務尚未就緒。",
        en = "Havoc service is not ready yet.",
        ru = "Сервис Havoc ещё не готов.",
    },
    echo_error = {
        ["zh-tw"] = "無法取得浩劫資料。",
        en = "Failed to fetch Havoc data.",
        ru = "Не удалось получить данные Havoc.",
    },
}
