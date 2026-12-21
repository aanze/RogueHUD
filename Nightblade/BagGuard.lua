-- Bag guard: no bag flash when our own buttons give a spell its item target.
--
-- In the gamepad interface the game's combined bag frame listens to
-- CURRENT_SPELL_CAST_CHANGED: while a spell waits for an item to target
-- (SpellCanTargetItem) it opens every bag, so the player can choose with the
-- pad, and closes them when the spell no longer waits (Blizzard's
-- ContainerFrame.lua, gamepad initialisation). Our lockpick and poison
-- buttons give the target in the same click, so the bags only flashed open.
--
-- For the short time of our own click that frame stops listening to the
-- event, then listens again. Nothing else changes: an item the player uses
-- by hand still opens the bags as the game intends.
-- db.bagGuard (default on). Out of combat only (our buttons are inert in
-- combat anyway). Diag: diag.bagGuard (what the event showed after a click).
local ADDON, ns = ...
local G = {}
ns.modules.BagGuard = G

local Call, Bool = ns.Call, ns.Bool

G.EVENT = "CURRENT_SPELL_CAST_CHANGED"
G.FRAMES = { "ContainerFrameCombinedBags" }
G.HOLD = 0.3          -- seconds the game's rule stays paused after a click
G.WATCH = 2           -- seconds after a click during which the event is journalled

local paused = {}
local lastClick, lastSource = -100, nil
local token = 0

local function note(event, extra)
    if not (NightbladeDB and NightbladeDB.diag) then return end
    local db = NightbladeDB.diag
    db.bagGuard = db.bagGuard or {}
    local e = { t = GetTime(), ev = event }
    if extra then for k, v in pairs(extra) do e[k] = v end end
    if #db.bagGuard >= 40 then table.remove(db.bagGuard, 1) end
    db.bagGuard[#db.bagGuard + 1] = e
end

function G.Paused() return #paused end

function G.End(why)
    if #paused == 0 then return end
    for _, f in ipairs(paused) do pcall(f.RegisterEvent, f, G.EVENT) end
    paused = {}
    note("resumed", { why = why })
end

-- Called from the PreClick of our own secure buttons.
function G.Begin(source)
    lastClick, lastSource = GetTime(), source
    if ns.db and ns.db.bagGuard == false then note("click", { source = source, guard = "off" }) return false end
    if ns.InCombat() then return false end
    local n = 0
    for _, name in ipairs(G.FRAMES) do
        local f = _G[name]
        if type(f) == "table" and f.IsEventRegistered and f.UnregisterEvent and f.RegisterEvent
            and Bool(Call(f.IsEventRegistered, f, G.EVENT)) == true then
            if pcall(f.UnregisterEvent, f, G.EVENT) then
                paused[#paused + 1] = f
                n = n + 1
            end
        end
    end
    note("click", { source = source, paused = n, already = #paused - n })
    token = token + 1
    local mine = token
    C_Timer.After(G.HOLD, function() if mine == token then G.End("timer") end end)
    return n > 0
end

-- What the game's rule would have seen: journalled only just after a click.
ns.On(G.EVENT, function()
    local dt = GetTime() - lastClick
    if dt > G.WATCH then return end
    note("cast changed", {
        dt = dt, source = lastSource, paused = #paused,
        waitsForItem = Bool(Call(SpellCanTargetItem)),
        targeting = Bool(Call(SpellIsTargeting)),
    })
end)
