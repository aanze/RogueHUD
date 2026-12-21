-- Translations. Every text the player sees is written in English in the
-- code and looked up through ns.L at the moment it is shown:
--     local L = ns.L
--     label:SetText(L["Health bars"])
--     say(L("%d left", n))            -- L(key, ...) = string.format(L[key], ...)
-- English is the default language; French lives in Locales\fr_*.lua
-- (ns.AddLocale("fr", { ["Health bars"] = "Barres de vie", ... })). A key
-- with no translation shows in English. The language is NightbladeDB.lang
-- ("en" or "fr", setting « Language »); a change needs a /reload, since most
-- labels are written once when the frames are built.
--
-- Rules for the code:
--   * Look up when shown, never at file load (the saved language is not
--     known yet then): constant tables keep the English key and the display
--     code calls L[...] on it.
--   * Spell, item and unit names come from the game, already in the
--     client's language: never through L.
--   * The journal (NightbladeDB.diag) is for the developer: English, not L.
local ADDON, ns = ...

ns.LOCALES = { en = {}, fr = {} }
ns.LANGUAGES = { { "en", "English" }, { "fr", "Français" } }

function ns.AddLocale(lang, entries)
    local t = ns.LOCALES[lang]
    if not t then t = {} ns.LOCALES[lang] = t end
    for k, v in pairs(entries) do t[k] = v end
end

function ns.Lang()
    if ns.langOverride then return ns.langOverride end
    local db = ns.db or (type(NightbladeDB) == "table" and NightbladeDB) or nil
    local lang = db and db.lang
    if lang and ns.LOCALES[lang] then return lang end
    return "en"
end

ns.L = setmetatable({}, {
    __index = function(_, key)
        local t = ns.LOCALES[ns.Lang()]
        local v = t and t[key]
        if v == nil then return key end
        return v
    end,
    __call = function(self, key, ...)
        local s = self[key]
        if select("#", ...) > 0 then return string.format(s, ...) end
        return s
    end,
})
