-- The player's spellbook (1.8.0): its tabs and castable spells, so that a
-- rotation line may name any spell the player knows, whatever the spec.
--
-- Measured on this client: only C_SpellBook answers (the older global
-- functions are gone); one entry per spell, its highest known rank; the
-- lines' offsets have gaps, so each line is read from its own offset.
-- Whether it can be read in combat is unknown: it is read out of combat only
-- (login, SPELLS_CHANGED, or once combat ends) and kept.
--
-- Keys of spells in a rotation: a spell of ns.SPELLS keeps its key there
-- ("hemo", "kick", ...); any other one is "#<spell id>", the id being the one
-- it had when it was picked. Everything that turns a rotation's key into a
-- spell goes through B.Entry / B.Name / B.Texture; ns.SPELLS itself never
-- gets "#" entries (other modules walk it).
--
-- 1.9.0: how long a spell's effect lasts, read in its description
-- (B.Duration), and whether that effect sits on the target (B.OnTarget).
local ADDON, ns = ...
local B = {}
ns.modules.Spellbook = B

local Call, Field, Num, Str, Bool = ns.Call, ns.Field, ns.Num, ns.Str, ns.Bool
local SPELL_ITEM = 1        -- itemType of a spell (not a flyout, not a future spell)

-- { { name, spells = { { id, name, rank, key }, ... } }, ... }: the tabs in
-- the game's order, castable spells only. Empty on a client without the API.
B.lines = {}
B.count = 0
local byId, byName = {}, {}
local resolved = {}         -- "#" key -> { known, ids }, until the next reading
local signature

local function readItem(index, bank)
    local it = Call(C_SpellBook.GetSpellBookItemInfo, index, bank)
    if Num(Field(it, "itemType")) ~= SPELL_ITEM then return nil end
    -- Only a flag that says "not passive" counts: a hidden one is no answer.
    if ns.Bool(ns.RawField(it, "isPassive")) ~= false then return nil end
    local id = Num(Field(it, "spellID"))
    local name = Str(Field(it, "name")) or ns.GameSpellName(id)
    if not (id and name) then return nil end
    local rank = Str(Field(it, "subName"))
    return { id = id, name = name, rank = rank ~= "" and rank or nil, key = ns.SPELL_KEY[id] or "#" .. id }
end

-- Reads the whole book: true when something was read, and whether it changed.
local function readBook()
    local api = C_SpellBook
    if not (api and api.GetNumSpellBookSkillLines and api.GetSpellBookSkillLineInfo and api.GetSpellBookItemInfo) then return false end
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
    local lines, ids, names, count, sig = {}, {}, {}, 0, {}
    for i = 1, Num(Call(api.GetNumSpellBookSkillLines)) or 0 do
        local info = Call(api.GetSpellBookSkillLineInfo, i)
        local offset, items = Num(Field(info, "itemIndexOffset")), Num(Field(info, "numSpellBookItems"))
        if offset and items then
            local line = { name = Str(Field(info, "name")) or tostring(i), spells = {} }
            lines[#lines + 1] = line
            sig[#sig + 1] = line.name
            for j = offset + 1, offset + items do
                local sp = readItem(j, bank)
                if sp then
                    line.spells[#line.spells + 1] = sp
                    ids[sp.id] = ids[sp.id] or sp
                    names[sp.name] = names[sp.name] or sp
                    count = count + 1
                    sig[#sig + 1] = sp.id .. (sp.rank or "")
                end
            end
        end
    end
    -- Not filled yet by the game (login): what was read before stays.
    if count == 0 then return false end
    B.lines, B.count, byId, byName = lines, count, ids, names
    resolved = {}
    sig = table.concat(sig, "|")
    local changed = sig ~= signature
    signature = sig
    return true, changed
end

---------------------------------------------------------------------------
-- Durations (1.9.0)
---------------------------------------------------------------------------
-- The words that make the number before them a time, in seconds.
local UNIT = { s = 1, sec = 1, secs = 1, second = 1, seconds = 1, seconde = 1, secondes = 1,
               min = 60, mins = 60, minute = 60, minutes = 60 }

-- Every time in a text, in seconds. The whole word after the number counts:
-- "5 sorts" is no time (nor is a word going on with an accented letter or an
-- apostrophe).
local function times(text)
    local out, pos = {}, 1
    while true do
        local a, b = text:find("%d+", pos)
        if not a then return out end
        local _, dec = text:find("^[.,]%d+", b + 1)
        b = dec or b
        local n = tonumber((text:sub(a, b):gsub(",", ".")))
        local word, after = text:match("^ *(%a+)(.?.?.?)", b + 1)
        local unit = word and UNIT[word]
        if unit and not after:find("^['\195\197]") and not after:find("^\226\128\153") and n and n > 0 then out[#out + 1] = n * unit end
        pos = b + 1
    end
end

-- A description's duration: five numbers when each of its lines "1 point: ..."
-- to "5 points: ..." says one time, else the longest time it says ("every 2 s
-- for 10 sec"), else nil.
function B.ParseDuration(d)
    if not d then return nil end
    d = string.lower((d:gsub("\194\160", " "):gsub("\226\128\175", " ")))
    local head, from = {}, 1
    for cp = 1, 5 do
        local a, b = d:find("%f[%d]" .. cp .. " points? ?:", from)
        if not a then head = nil break end
        head[cp] = { a, b }
        from = b + 1
    end
    if head then
        local out = {}
        for cp = 1, 5 do
            local line = d:sub(head[cp][2] + 1, head[cp + 1] and head[cp + 1][1] - 1 or -1):match("^[^\r\n]*")
            local t = times(line)
            if #t ~= 1 then break end
            out[cp] = t[1]
        end
        if #out == 5 then return out end
    end
    local longest
    for _, t in ipairs(times(d)) do if not longest or t > longest then longest = t end end
    return longest
end

-- Is the spell cast on enemies? true / false, or nil when nothing says so;
-- and the function that was asked.
local function harmful(id)
    local fn, name = C_Spell and C_Spell.IsSpellHarmful, "C_Spell.IsSpellHarmful"
    if type(fn) ~= "function" then fn, name = IsHarmfulSpell, "IsHarmfulSpell" end
    if type(fn) ~= "function" then return nil, "none" end
    return Bool(Call(fn, id)), name
end

-- spell id -> { dur, onTarget }. An empty or hidden description is no answer
-- (the game may load it late): what was read before stays, else it is asked
-- again next time, out of combat.
local effects = {}
local function readEffect(id)
    local d = Str(Call((C_Spell and C_Spell.GetSpellDescription) or GetSpellDescription, id))
    if d and d ~= "" then effects[id] = { dur = B.ParseDuration(d), onTarget = (harmful(id)) } end
    return effects[id]
end
local function effect(key)
    local id = B.Known(key)
    if not id then return nil end
    return effects[id] or (not ns.InCombat() and readEffect(id)) or nil
end

-- nil, a number of seconds, or the five of 1 to 5 combo points (not to be changed).
function B.Duration(key)
    local e = effect(key)
    return e and e.dur
end
-- Is the effect on the target, so forgotten with it? Unknown: yes.
-- 1.9.1: the game calls Slice and Dice harmful (it spends the target's combo
-- points; read in game, diag.effects), but its effect is on the rogue.
local ON_PLAYER = { snd = true }
function B.OnTarget(key)
    if ON_PLAYER[key] then return false end
    local e = effect(key)
    return not (e and e.onTarget == false)
end

-- The keys of the known spells, once each: the book's order, then the spells
-- of ns.SPELLS it did not list (all of them on a client without the API).
function B.Keys()
    local out, seen, rest = {}, {}, {}
    for _, line in ipairs(B.lines) do
        for _, sp in ipairs(line.spells) do
            if not seen[sp.key] then seen[sp.key] = true out[#out + 1] = sp.key end
        end
    end
    for key, s in pairs(ns.SPELLS) do if s.known and not seen[key] then rest[#rest + 1] = key end end
    table.sort(rest)
    for _, key in ipairs(rest) do out[#out + 1] = key end
    return out
end

-- With the book: every known spell's effect, and the journal of what was read.
local function readEffects()
    local list = {}
    for _, key in ipairs(B.Keys()) do
        local id = B.Known(key)
        local e = id and readEffect(id)
        if e and e.dur then
            local onTarget = e.onTarget
            if onTarget == nil then onTarget = "unknown" end
            list[#list + 1] = { key = key, id = id, name = B.Name(key), onTarget = onTarget,
                                read = type(e.dur) == "table" and table.concat(e.dur, "/") or e.dur }
        end
    end
    local d = ns.Diag and ns.Diag.Root and ns.Diag.Root()
    if d then d.effects = { harmful = select(2, harmful(0)), spells = list } end
end

-- Reads the book and its spells' durations. Returns true when the book was
-- read; tells the others with SPELLBOOK_READ(changed).
function B.Read()
    local ok, changed = readBook()
    readEffects()
    if ok then ns.Send("SPELLBOOK_READ", changed) end
    return ok
end

-- The id inside a "#" key, or nil for anything else.
function B.Id(key)
    if type(key) ~= "string" or #key > 10 then return nil end
    return tonumber(key:match("^#([1-9]%d*)$"))
end
-- May this be a spell's key in a saved rotation? (Known or not.)
function B.ValidKey(key)
    if type(key) ~= "string" then return false end
    return ns.SPELLS[key] ~= nil or B.Id(key) ~= nil
end

-- The spellbook's spell for an id: that one, or the rank it has now.
local function find(id)
    if byId[id] then return byId[id] end
    local name = ns.GameSpellName(id)
    return name and byName[name] or nil
end

-- What a key stands for: { known = <id to cast now, or nil>, ids = { ... } },
-- the shape of ns.SPELLS' entries; nil when it is no spell's key.
function B.Entry(key)
    if key == nil then return nil end
    if ns.SPELLS[key] then return ns.SPELLS[key] end
    local id = B.Id(key)
    if not id then return nil end
    local e = resolved[key]
    if not e then e = { ids = { id } } resolved[key] = e end
    if not e.known then
        local sp = find(id)
        e.known = sp and sp.id
    end
    return e
end
function B.Known(key)
    local e = B.Entry(key)
    return e and e.known or nil
end
function B.Name(key)
    local e = B.Entry(key)
    if not e then return key end
    local name = ns.SpellName(e.known or e.ids[1])
    if name then return name end
    return e.known and byId[e.known] and byId[e.known].name or key
end
function B.Texture(key)
    local e = B.Entry(key)
    return e and ns.SpellTexture(e.known or e.ids[1]) or 134400
end
-- "Rank 8", in the client's language; nil when the game gives none.
function B.Rank(key)
    local id = B.Known(key)
    return id and byId[id] and byId[id].rank or nil
end

-- The key a saved "#" key should have today: another rank was learned, or
-- the spell has entered ns.SPELLS since. Itself when nothing matches.
function B.CurrentKey(key)
    local id = B.Id(key)
    if not id then return key end
    if ns.SPELL_KEY[id] then return ns.SPELL_KEY[id] end
    local sp = find(id)
    return sp and sp.key or key
end
-- The key of a spell just cast (any rank), or nil: neither ours nor in the book.
function B.CastKey(id)
    if ns.SPELL_KEY[id] then return ns.SPELL_KEY[id] end
    local sp = find(id)
    return sp and sp.key or nil
end

local function read()
    if ns.isRogue then ns.OutOfCombat("spellbook", B.Read) end
end
ns.Listen("BUILT", read)
ns.On("SPELLS_CHANGED", read)
