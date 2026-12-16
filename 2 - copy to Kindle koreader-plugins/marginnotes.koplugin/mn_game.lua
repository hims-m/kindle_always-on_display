-- Five letters: a six-try word game drawn for e-ink, with its own on-screen keyboard.
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Screen = Device.screen

local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local LIGHT, MID, DARK = Blitbuffer.COLOR_LIGHT_GRAY, Blitbuffer.COLOR_GRAY, Blitbuffer.COLOR_DARK_GRAY

local ROWS = { "QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM" }
local RANK = { miss = 1, near = 2, hit = 3 }

local Logic = {}

--- Wordle scoring with repeated letters handled properly.
function Logic.score(guess, answer)
    local res, left = {}, {}
    for i = 1, 5 do
        local g, a = guess:sub(i, i), answer:sub(i, i)
        if g == a then res[i] = "hit" else res[i] = "miss"; left[a] = (left[a] or 0) + 1 end
    end
    for i = 1, 5 do
        local g = guess:sub(i, i)
        if res[i] ~= "hit" and (left[g] or 0) > 0 then
            res[i] = "near"
            left[g] = left[g] - 1
        end
    end
    return res
end

local Game = InputContainer:extend{
    name = "MarginNotesGame",
    answer = nil,       -- "DRIVE"
    valid = nil,        -- set of lowercase words
    guesses = nil,      -- list of uppercase guesses (restored progress)
    on_change = nil,    -- function(guesses) to save progress
    covers_fullscreen = true,
}
Game.Logic = Logic

local function face(px, bold_font)
    -- Font:getFace scales by DPI; undo that so px means screen pixels.
    local scale = Screen:scaleBySize(1000) / 1000
    return Font:getFace(bold_font and "tfont" or "cfont", math.floor(px / scale + 0.5))
end

function Game:init()
    self.W, self.H = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.W, h = self.H }
    self.guesses = self.guesses or {}
    self.current = ""
    self.message = nil
    self:layout()
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
    }
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
    end
    self:updateMessage()
end

function Game:layout()
    local u = self.W / 1236
    self.u = u
    self.cell = math.floor(124 * u)
    self.gap = math.floor(12 * u)
    local gw = 5 * self.cell + 4 * self.gap
    self.gx = math.floor((self.W - gw) / 2)
    self.gy = math.floor(170 * u)
    self.msg_y = self.gy + 6 * self.cell + 5 * self.gap + math.floor(24 * u)
    -- keyboard
    local m, g = math.floor(22 * u), math.floor(10 * u)
    local kh = math.floor(138 * u)
    local kw = math.floor((self.W - 2 * m - 9 * g) / 10)
    local ky = self.H - math.floor(40 * u) - 3 * kh - 2 * g
    self.keys = {}
    for r, row in ipairs(ROWS) do
        local y = ky + (r - 1) * (kh + g)
        local n = #row
        local extra = (r == 3) and 2 or 0
        local wide = math.floor(kw * 1.5 + g * 0.5)
        local total = n * kw + (n - 1) * g + (extra > 0 and 2 * (wide + g) or 0)
        local x = math.floor((self.W - total) / 2)
        if r == 3 then
            table.insert(self.keys, { id = "ENTER", label = "Enter", x = x, y = y, w = wide, h = kh })
            x = x + wide + g
        end
        for i = 1, n do
            local ch = row:sub(i, i)
            table.insert(self.keys, { id = ch, label = ch, x = x, y = y, w = kw, h = kh })
            x = x + kw + g
        end
        if r == 3 then
            table.insert(self.keys, { id = "DEL", label = "Del", x = x, y = y, w = wide, h = kh })
        end
    end
    self.close_box = Geom:new{ x = self.W - math.floor(260 * u), y = 0, w = math.floor(260 * u), h = math.floor(140 * u) }
    self.faces = {
        title = face(math.floor(58 * u), true),
        small = face(math.floor(30 * u)),
        cell = face(math.floor(64 * u), true),
        key = face(math.floor(44 * u), true),
        keysmall = face(math.floor(32 * u), true),
        msg = face(math.floor(36 * u), true),
    }
end

function Game:finished()
    local last = self.guesses[#self.guesses]
    return last == self.answer or #self.guesses >= 6
end

function Game:keyStates()
    local st = {}
    for _, g in ipairs(self.guesses) do
        local sc = Logic.score(g, self.answer)
        for i = 1, 5 do
            local ch, s = g:sub(i, i), sc[i]
            if not st[ch] or RANK[s] > RANK[st[ch]] then st[ch] = s end
        end
    end
    return st
end

function Game:updateMessage(text)
    if text then self.message = text return end
    local n = #self.guesses
    if n > 0 and self.guesses[n] == self.answer then
        local words = { "Genius!", "Magnificent!", "Impressive!", "Splendid!", "Great!", "Phew!" }
        self.message = words[n] .. "  Solved in " .. n .. (n == 1 and " try." or " tries.")
    elseif n >= 6 then
        self.message = "Out of tries. The word was " .. self.answer .. "."
    else
        self.message = (6 - n) .. (6 - n == 1 and " try left." or " tries left.")
    end
end

local function text(bb, str, f, cx, cy, color, align_left)
    local tw = TextWidget:new{ text = str, face = f, fgcolor = color or BLACK, padding = 0 }
    local sz = tw:getSize()
    local x = align_left and cx or math.floor(cx - sz.w / 2)
    tw:paintTo(bb, x, math.floor(cy - sz.h / 2))
    tw:free()
end

local function dashed(bb, x, y, w, h, t, color)
    local dash = math.max(6, math.floor(w / 7))
    local i = 0
    while i < w do
        local len = math.min(dash, w - i)
        bb:paintRect(x + i, y, len, t, color)
        bb:paintRect(x + i, y + h - t, len, t, color)
        i = i + dash * 2
    end
    i = 0
    while i < h do
        local len = math.min(dash, h - i)
        bb:paintRect(x, y + i, t, len, color)
        bb:paintRect(x + w - t, y + i, t, len, color)
        i = i + dash * 2
    end
end

function Game:paintCell(bb, x, y, ch, state)
    local c, t = self.cell, math.max(2, math.floor(3 * self.u))
    if state == "hit" then
        bb:paintRect(x, y, c, c, BLACK)
        text(bb, ch, self.faces.cell, x + c / 2, y + c / 2, WHITE)
    elseif state == "near" then
        bb:paintRect(x, y, c, c, WHITE)
        dashed(bb, x, y, c, c, math.max(4, math.floor(6 * self.u)), BLACK)
        text(bb, ch, self.faces.cell, x + c / 2, y + c / 2, BLACK)
    elseif state == "miss" then
        bb:paintRect(x, y, c, c, LIGHT)
        text(bb, ch, self.faces.cell, x + c / 2, y + c / 2, DARK)
    else
        bb:paintRect(x, y, c, c, WHITE)
        bb:paintBorder(x, y, c, c, ch ~= "" and t * 2 or t, ch ~= "" and BLACK or MID)
        if ch ~= "" then text(bb, ch, self.faces.cell, x + c / 2, y + c / 2, BLACK) end
    end
end

function Game:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local u = self.u
    bb:paintRect(x, y, self.W, self.H, WHITE)
    -- header
    bb:paintRect(x + math.floor(40 * u), y + math.floor(30 * u), self.W - math.floor(80 * u), math.floor(5 * u), BLACK)
    text(bb, "Five letters", self.faces.title, x + math.floor(40 * u), y + math.floor(95 * u), BLACK, true)
    text(bb, "Close  ✕", self.faces.small, x + self.W - math.floor(130 * u), y + math.floor(95 * u), BLACK)
    -- grid
    for r = 1, 6 do
        local g = self.guesses[r]
        local sc = g and Logic.score(g, self.answer)
        local typing = (not g) and (r == #self.guesses + 1) and not self:finished()
        for i = 1, 5 do
            local cx = x + self.gx + (i - 1) * (self.cell + self.gap)
            local cy = y + self.gy + (r - 1) * (self.cell + self.gap)
            if g then
                self:paintCell(bb, cx, cy, g:sub(i, i), sc[i])
            else
                self:paintCell(bb, cx, cy, typing and self.current:sub(i, i) or "", nil)
            end
        end
    end
    -- message
    if self.message then
        text(bb, self.message, self.faces.msg, x + self.W / 2, y + self.msg_y + math.floor(20 * u), BLACK)
    end
    -- keyboard
    local st = self:keyStates()
    for _, k in ipairs(self.keys) do
        local s = st[k.id]
        local kx, ky = x + k.x, y + k.y
        local f = (#k.label > 1) and self.faces.keysmall or self.faces.key
        if s == "hit" then
            bb:paintRect(kx, ky, k.w, k.h, BLACK)
            text(bb, k.label, f, kx + k.w / 2, ky + k.h / 2, WHITE)
        elseif s == "near" then
            bb:paintRect(kx, ky, k.w, k.h, WHITE)
            dashed(bb, kx, ky, k.w, k.h, math.max(4, math.floor(5 * u)), BLACK)
            text(bb, k.label, f, kx + k.w / 2, ky + k.h / 2, BLACK)
        elseif s == "miss" then
            bb:paintRect(kx, ky, k.w, k.h, LIGHT)
            text(bb, k.label, f, kx + k.w / 2, ky + k.h / 2, MID)
        else
            bb:paintRect(kx, ky, k.w, k.h, WHITE)
            bb:paintBorder(kx, ky, k.w, k.h, math.max(2, math.floor(3 * u)), DARK)
            text(bb, k.label, f, kx + k.w / 2, ky + k.h / 2, BLACK)
        end
    end
end

function Game:press(id)
    if self:finished() then return false end
    if id == "DEL" then
        if #self.current == 0 then return false end
        self.current = self.current:sub(1, -2)
        self:updateMessage()
    elseif id == "ENTER" then
        if #self.current < 5 then
            self:updateMessage("Five letters, please.")
            return true
        end
        if self.valid and not self.valid[self.current:lower()] then
            self:updateMessage(self.current .. " isn't in the word list.")
            return true
        end
        table.insert(self.guesses, self.current)
        self.current = ""
        self:updateMessage()
        if self.on_change then self.on_change(self.guesses) end
        return "scored"
    else
        if #self.current >= 5 then return false end
        self.current = self.current .. id
        self:updateMessage()
    end
    return true
end

function Game:onTap(_, ges)
    local p = ges.pos
    if self.close_box:contains(p) then
        self:onClose()
        return true
    end
    for _, k in ipairs(self.keys) do
        if p.x >= k.x and p.x < k.x + k.w and p.y >= k.y and p.y < k.y + k.h then
            local changed = self:press(k.id)
            if changed then
                -- typing uses the fast e-ink mode; scoring a row gets a cleaner refresh
                UIManager:setDirty(self, changed == "scored" and "ui" or "fast")
            end
            return true
        end
    end
    return true
end

function Game:onClose()
    UIManager:close(self, "full")
    return true
end

function Game:onShow()
    UIManager:setDirty(self, "full")
    return true
end

return Game
