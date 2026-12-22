-- Small widgets in the addon's look (dark panel, bone text, gold accents,
-- satin highlight), built from plain frames: used by the edit mode and the
-- settings window (tab strip included). No Blizzard templates.
local ADDON, ns = ...
local W = {}
ns.modules.Widgets = W

local Call, Num = ns.Call, ns.Num
local C = ns.modules.Console
local COL = C.COLORS
local WHITE = C.WHITE

W.GOLD = COL.gold
W.PANEL = { 0.035, 0.043, 0.059, 0.94 }

-- Dark panel with a hairline border and a soft satin highlight at the top.
function W.Panel(parent, name)
    local f = CreateFrame("Frame", name, parent)
    f.bg = f:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    f.bg:SetTexture(WHITE)
    f.bg:SetVertexColor(W.PANEL[1], W.PANEL[2], W.PANEL[3], W.PANEL[4])
    f.sheen = f:CreateTexture(nil, "BORDER")
    f.sheen:SetTexture(WHITE)
    f.sheen:SetPoint("TOPLEFT", 1, -1)
    f.sheen:SetPoint("TOPRIGHT", -1, -1)
    f.sheen:SetHeight(1)
    f.sheen:SetVertexColor(1, 1, 1, 0.12)
    C.Border(f, { COL.gold[1], COL.gold[2], COL.gold[3], 0.45 })
    return f
end

function W.Header(parent, text)
    local fs = C.Font(parent, 14, COL.gold, "LEFT")
    fs:SetText(text)
    fs.rule = parent:CreateTexture(nil, "ARTWORK")
    fs.rule:SetTexture(WHITE)
    fs.rule:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3], 0.3)
    fs.rule:SetHeight(1)
    fs.rule:SetPoint("LEFT", fs, "RIGHT", 8, 0)
    fs.rule:SetPoint("RIGHT", parent, "RIGHT", -12, 0)
    return fs
end

function W.Label(parent, text, size, color)
    local fs = C.Font(parent, size or 12, color or COL.bone, "LEFT")
    fs:SetText(text or "")
    return fs
end

-- Flat button; selected = gold fill (choices).
function W.Button(parent, text, width, height, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width or 120, height or 22)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.bg:SetTexture(WHITE)
    b.hi = b:CreateTexture(nil, "BORDER")
    b.hi:SetTexture(WHITE)
    b.hi:SetPoint("TOPLEFT", 1, -1)
    b.hi:SetPoint("TOPRIGHT", -1, -1)
    b.hi:SetHeight(1)
    b.hi:SetVertexColor(1, 1, 1, 0.14)
    C.Border(b, { COL.gold[1], COL.gold[2], COL.gold[3], 0.5 })
    b.label = C.Font(b, 12, COL.bone, "CENTER")
    b.label:SetPoint("CENTER")
    b.label:SetText(text or "")
    function b.SetSelected(self, on)
        self.selected = on and true or false
        local a = self.opaque and 1 or nil
        if on then
            self.bg:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3], a or 0.9)
            self.label:SetTextColor(0.09, 0.075, 0.04, 1)
        else
            self.bg:SetVertexColor(0.09, 0.1, 0.13, a or 0.95)
            self.label:SetTextColor(COL.bone[1], COL.bone[2], COL.bone[3], 1)
        end
    end
    b:SetSelected(false)
    b:SetScript("OnEnter", function(self) if not self.selected then self.bg:SetVertexColor(0.16, 0.17, 0.21, self.opaque and 1 or 0.95) end end)
    b:SetScript("OnLeave", function(self) self:SetSelected(self.selected) end)
    if onClick then b:SetScript("OnClick", onClick) end
    return b
end

-- A row of mutually exclusive buttons. options = { { value, label }, ... }.
function W.Choice(parent, options, width, get, set)
    local row = CreateFrame("Frame", nil, parent)
    row.buttons = {}
    local x = 0
    for i, o in ipairs(options) do
        local b = W.Button(row, o[2], width or 90, 22, function()
            set(o[1])
            row:Refresh()
        end)
        b:SetPoint("LEFT", row, "LEFT", x, 0)
        b.value = o[1]
        row.buttons[i] = b
        x = x + (width or 90) + 4
    end
    row:SetSize(math.max(1, x - 4), 22)
    function row.Refresh()
        local v = get()
        for _, b in ipairs(row.buttons) do b:SetSelected(b.value == v) end
    end
    row:Refresh()
    return row
end

-- Check box: small square, gold when on.
function W.Check(parent, text, get, set)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(260, 20)
    b.box = b:CreateTexture(nil, "ARTWORK")
    b.box:SetTexture(WHITE)
    b.box:SetSize(14, 14)
    b.box:SetPoint("LEFT")
    b.frame = CreateFrame("Frame", nil, b)
    b.frame:SetAllPoints(b.box)
    C.Border(b.frame, { COL.gold[1], COL.gold[2], COL.gold[3], 0.7 })
    b.label = C.Font(b, 12, COL.bone, "LEFT")
    b.label:SetPoint("LEFT", b.box, "RIGHT", 8, 0)
    b.label:SetText(text)
    function b.Refresh()
        b.checked = get() and true or false
        if b.checked then b.box:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3], 1)
        else b.box:SetVertexColor(0.09, 0.1, 0.13, 1) end
    end
    b:SetScript("OnClick", function()
        set(not b.checked)
        b:Refresh()
    end)
    b:Refresh()
    return b
end

-- "−  value  +" stepper. Shift: ten steps.
function W.Stepper(parent, min, max, step, fmt, get, set)
    local row = CreateFrame("Frame", nil, parent)
    row:SetSize(130, 22)
    row.value = C.Font(row, 13, COL.bone, "CENTER")
    row.value:SetPoint("CENTER")
    local function bump(sign)
        local n = (Call(IsShiftKeyDown) and 10 or 1) * step * sign
        local v = (tonumber(get()) or min) + n
        v = math.floor(v / step + 0.5) * step
        if v < min then v = min elseif v > max then v = max end
        set(v)
        row:Refresh()
    end
    row.minus = W.Button(row, "-", 26, 22, function() bump(-1) end)
    row.minus:SetPoint("LEFT")
    row.plus = W.Button(row, "+", 26, 22, function() bump(1) end)
    row.plus:SetPoint("RIGHT")
    function row.Refresh()
        row.value:SetText(string.format(fmt, tonumber(get()) or min))
    end
    row:Refresh()
    return row
end

-- Upper case that also handles the accented letters of the French texts
-- (string.upper leaves UTF-8 bytes alone).
local UPPER = { ["à"] = "À", ["â"] = "Â", ["ç"] = "Ç", ["è"] = "È", ["é"] = "É", ["ê"] = "Ê", ["ë"] = "Ë",
                ["î"] = "Î", ["ï"] = "Ï", ["ô"] = "Ô", ["ù"] = "Ù", ["û"] = "Û", ["ü"] = "Ü" }
function W.Upper(s)
    s = string.upper(tostring(s or ""))
    return (s:gsub("\195[\160-\191]", UPPER))
end

-- Vertical gradient on a texture (top colour, bottom colour), when the
-- client has ColorMixin colours; otherwise the texture keeps its flat colour.
function W.Gradient(tex, top, bottom)
    if type(CreateColor) == "function" and tex.SetGradient then
        return pcall(tex.SetGradient, tex, "VERTICAL", CreateColor(bottom[1], bottom[2], bottom[3], bottom[4] or 1),
            CreateColor(top[1], top[2], top[3], top[4] or 1)) == true
    end
    return false
end

-- Tab strip, as in the settings mockup: small upper-case labels in the mute
-- colour, the selected one in bone with a gold underline. items = { { key,
-- label }, ... } (labels already translated); onSelect(key) on a click.
-- bar:Select(key) marks the selected tab; bar.byKey[key] is its button.
function W.Tabs(parent, items, height, onSelect)
    height = height or 30
    local bar = CreateFrame("Frame", nil, parent)
    bar.buttons, bar.byKey = {}, {}
    local x = 0
    for i, it in ipairs(items) do
        local b = CreateFrame("Button", nil, bar)
        b.key = it[1]
        b.label = C.Font(b, 12, COL.mute, "CENTER")
        b.label:SetPoint("CENTER", 0, 1)
        b.label:SetText(W.Upper(it[2]))
        local w = (Num(Call(b.label.GetStringWidth, b.label)) or 48) + 24
        if w < 56 then w = 56 end
        b:SetSize(w, height)
        b:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", x, 0)
        b.hover = b:CreateTexture(nil, "BACKGROUND")
        b.hover:SetTexture(WHITE)
        b.hover:SetAllPoints()
        b.hover:SetVertexColor(COL.bone[1], COL.bone[2], COL.bone[3], 0.04)
        b.hover:Hide()
        b.line = b:CreateTexture(nil, "ARTWORK")
        b.line:SetTexture(WHITE)
        b.line:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3], 1)
        b.line:SetPoint("BOTTOMLEFT", 0, 0)
        b.line:SetPoint("BOTTOMRIGHT", 0, 0)
        b.line:SetHeight(2)
        b.line:Hide()
        b:SetScript("OnEnter", function(self) if not self.selected then self.hover:Show() end end)
        b:SetScript("OnLeave", function(self) self.hover:Hide() end)
        b:SetScript("OnClick", function(self) if onSelect then onSelect(self.key) end end)
        bar.buttons[i] = b
        bar.byKey[b.key] = b
        x = x + w + 2
    end
    bar:SetSize(math.max(1, x - 2), height)
    function bar.Select(self, key)
        self.selected = key
        for _, b in ipairs(self.buttons) do
            b.selected = (b.key == key)
            local c = b.selected and COL.bone or COL.mute
            b.label:SetTextColor(c[1], c[2], c[3], 1)
            b.line:SetShown(b.selected)
            if b.selected then b.hover:Hide() end
        end
    end
    return bar
end

-- Caret / arrow texture (Media/caret.tga, points down; rotated for the
-- other directions): the game font has no "▾" (it showed an empty box).
W.CARET = C.MEDIA .. "caret"
W.ROT = { down = 0, up = math.pi, left = -math.pi / 2, right = math.pi / 2 }
function W.Caret(parent, dir, size)
    local t = parent:CreateTexture(nil, "OVERLAY")
    t:SetTexture(W.CARET)
    t:SetSize(size or 12, size or 12)
    t:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3])
    Call(t.SetRotation, t, W.ROT[dir or "down"] or 0)
    return t
end
-- Button with an arrow instead of a glyph.
function W.ArrowButton(parent, dir, width, height, onClick)
    local b = W.Button(parent, "", width, height, onClick)
    b.arrow = W.Caret(b, dir, math.min(width, height) - 4)
    b.arrow:SetPoint("CENTER")
    return b
end

-- The face of a drop-down: a flat button, its text on the left (cut before
-- the caret when too long), the caret on the right. Shared by W.Menu and the
-- rotation editor's condition button (1.7.0).
function W.DropButton(parent, width)
    local b = W.Button(parent, "", width or 150, 22)
    b.label:ClearAllPoints()
    b.label:SetPoint("LEFT", 6, 0)
    b.label:SetPoint("RIGHT", -18, 0)       -- the text never runs under the caret
    b.label:SetJustifyH("LEFT")
    b.arrow = W.Caret(b, "down", 10)
    b.arrow:SetPoint("RIGHT", -5, 0)
    return b
end

-- Drop-down menu: a button showing the current choice (its short label when
-- one is given: options = { { value, label [, shortLabel] }, ... } or a
-- function returning such a list); a click opens the shared popup.
-- 1.9.0: an option's fourth value is a second text, muted, at the right of
-- its item; its field "line" draws a hairline above it.
-- The popup is a top-level panel (FULLSCREEN_DIALOG, fully opaque, gold
-- hairline, as wide as its widest item, clamped to the screen), closed by a
-- choice, a click outside, Escape, its owner or the settings window hiding,
-- or scrolling the settings.
local popup, catcher
W.POPUP_MAX = 360
W.POPUP_ROWS = 24           -- 1.8.0: a longer list (every castable spell) goes on in another column
local function closePopup()
    if popup then popup:Hide() popup.owner = nil end
    if catcher then catcher:Hide() end
end
W.ClosePopup = closePopup
function W.Menu(parent, options, width, get, set)
    local b = W.DropButton(parent, width)
    local function list() return type(options) == "function" and options() or options end
    function b.Refresh()
        local v = get()
        for _, o in ipairs(list()) do
            if o[1] == v then b.label:SetText(o[3] or o[2]) return end
        end
        b.label:SetText("")
    end
    b:HookScript("OnHide", function(self) if popup and popup.owner == self then closePopup() end end)
    b:SetScript("OnClick", function(self)
        if not popup then
            popup = W.Panel(UIParent, "NightbladeMenuPopup")
            popup.bg:SetVertexColor(0.035, 0.043, 0.059) popup.bg:SetAlpha(1)    -- fully opaque
            popup:SetFrameStrata("FULLSCREEN_DIALOG")
            popup:SetFrameLevel(100)
            Call(popup.SetToplevel, popup, true)
            Call(popup.SetClampedToScreen, popup, true)
            Call(popup.EnableMouse, popup, true)
            popup.items = {}
            popup:SetScript("OnUpdate", function(p)
                -- Defensive: never left floating without its owner on screen.
                local o = p.owner
                if not o or not (Call(o.IsVisible, o)) then closePopup() end
            end)
            if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "NightbladeMenuPopup") end
            catcher = CreateFrame("Button", "NightbladeMenuCatcher", UIParent)
            catcher:SetAllPoints(UIParent)
            catcher:SetFrameStrata("FULLSCREEN_DIALOG")
            catcher:SetFrameLevel(90)
            Call(catcher.RegisterForClicks, catcher, "AnyUp")
            catcher:SetScript("OnClick", function() closePopup() end)
            catcher:Hide()
            W.popup, W.catcher = popup, catcher
        end
        if popup:IsShown() and popup.owner == self then closePopup() return end
        popup.owner = self
        local opts = list()
        local widest = Num(Call(self.GetWidth, self)) or 150
        for i, o in ipairs(opts) do
            local it = popup.items[i]
            if not it then
                it = W.Button(popup, "", 10, 20)
                it.opaque = true
                it.label:ClearAllPoints()
                it.label:SetPoint("LEFT", 8, 0)
                it.label:SetJustifyH("LEFT")
                popup.items[i] = it
            end
            it.label:SetText(o[2])
            local w = Num(Call(it.label.GetStringWidth, it.label))
            if o[4] and not it.side then
                it.side = C.Font(it, 12, COL.mute, "RIGHT")
                it.side:SetPoint("RIGHT", -8, 0)
            end
            if it.side then
                it.side:SetText(o[4] or "")
                it.side:SetShown(o[4] ~= nil)
                -- On the gold of the current choice, the label's dark.
                if o[1] == get() then it.side:SetTextColor(0.09, 0.075, 0.04, 1)
                else it.side:SetTextColor(COL.mute[1], COL.mute[2], COL.mute[3], 1) end
                local side = o[4] and Num(Call(it.side.GetStringWidth, it.side))
                if w and side then w = w + side + 14 end
            end
            if o.line and not it.line then
                it.line = it:CreateTexture(nil, "OVERLAY")
                it.line:SetTexture(WHITE)
                it.line:SetVertexColor(COL.gold[1], COL.gold[2], COL.gold[3], 0.5)
                it.line:SetPoint("TOPLEFT", 0, 0)
                it.line:SetPoint("TOPRIGHT", 0, 0)
                it.line:SetHeight(1)
            end
            if it.line then it.line:SetShown(o.line == true) end
            if w and w + 20 > widest then widest = w + 20 end
            it:SetSelected(o[1] == get())
            it:SetScript("OnClick", function() closePopup() set(o[1]) b:Refresh() end)
            it:Show()
        end
        if widest > W.POPUP_MAX then widest = W.POPUP_MAX end
        for i = 1, #opts do
            local it = popup.items[i]
            it:SetWidth(widest)
            it:ClearAllPoints()
            it:SetPoint("TOPLEFT", popup, "TOPLEFT", 1 + math.floor((i - 1) / W.POPUP_ROWS) * widest, -1 - ((i - 1) % W.POPUP_ROWS) * 20)
        end
        for i = #opts + 1, #popup.items do popup.items[i]:Hide() end
        popup:SetSize(math.max(1, math.ceil(#opts / W.POPUP_ROWS)) * widest + 2, math.min(#opts, W.POPUP_ROWS) * 20 + 2)
        popup:ClearAllPoints()
        popup:SetPoint("TOPLEFT", self, "BOTTOMLEFT", 0, -2)
        catcher:Show()
        popup:Show()
    end)
    b:Refresh()
    return b
end

-- One-line text field.
function W.EditBox(parent, width, onCommit)
    local e = CreateFrame("EditBox", nil, parent)
    e:SetSize(width or 180, 22)
    Call(e.SetAutoFocus, e, false)
    Call(e.SetFont, e, C.FONT, 13, "")
    Call(e.SetTextInsets, e, 6, 6, 0, 0)
    Call(e.SetMaxLetters, e, 40)
    e.bg = e:CreateTexture(nil, "BACKGROUND")
    e.bg:SetAllPoints()
    e.bg:SetTexture(WHITE)
    e.bg:SetVertexColor(0.07, 0.08, 0.1) e.bg:SetAlpha(0.95)
    C.Border(e, { COL.gold[1], COL.gold[2], COL.gold[3], 0.5 })
    e:SetScript("OnEnterPressed", function(self) onCommit(self:GetText()) Call(self.ClearFocus, self) end)
    e:SetScript("OnEscapePressed", function(self) Call(self.ClearFocus, self) end)
    e:SetScript("OnEditFocusLost", function(self) onCommit(self:GetText()) end)
    return e
end
