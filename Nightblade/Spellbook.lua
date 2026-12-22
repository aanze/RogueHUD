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
local ADDON, ns = ...
local B = {}
ns.modules.Spellbook = B

local Call, Field, Num, Str = ns.Call, ns.Field, ns.Num, ns.Str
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

-- Reads the whole book. Returns true when something was read. Tells the
-- others with SPELLBOOK_READ(changed).
function B.Read()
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
    ns.Send("SPELLBOOK_READ", changed)
    return true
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
