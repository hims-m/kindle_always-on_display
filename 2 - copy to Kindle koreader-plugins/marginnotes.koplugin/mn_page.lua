-- Full-screen daily page. Tap the story to read it, tap the word game to play, tap the title to close.
-- Hold anywhere for more options.
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local Screen = Device.screen

local Page = InputContainer:extend{
    name = "MarginNotesPage",
    file = nil,        -- page.png
    data = nil,        -- today.json contents (zones, size)
    on_read = nil,
    on_play = nil,
    on_hold = nil,
    covers_fullscreen = true,
}

function Page:init()
    local W, H = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Hold = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
    end
    self:build()
end

function Page:build()
    local W, H = self.dimen.w, self.dimen.h
    if self[1] then self[1]:free() end
    self[1] = ImageWidget:new{
        file = self.file,
        file_do_cache = false,
        width = W,
        height = H,
        scale_factor = 0, -- fit the screen
    }
end

--- Reload after a refresh downloaded a new image.
function Page:reload(file, data)
    self.file, self.data = file, data
    self:build()
    UIManager:setDirty(self, "full")
end

function Page:zoneAt(pos)
    local d = self.data
    if not (d and d.zones and d.size) then return nil end
    local sx, sy = self.dimen.w / d.size[1], self.dimen.h / d.size[2]
    for _, name in ipairs({ "header", "read", "game" }) do
        local z = d.zones[name]
        if z and pos.x >= z[1] * sx and pos.x <= (z[1] + z[3]) * sx
               and pos.y >= z[2] * sy and pos.y <= (z[2] + z[4]) * sy then
            return name
        end
    end
    return nil
end

function Page:onTap(_, ges)
    local z = self:zoneAt(ges.pos)
    if z == "read" and self.on_read then
        self.on_read()
    elseif z == "game" and self.on_play then
        self.on_play()
    elseif z == "header" then
        self:onClose()
    end
    return true
end

function Page:onHold()
    if self.on_hold then self.on_hold() end
    return true
end

function Page:onClose()
    UIManager:close(self, "full")
    return true
end

function Page:onShow()
    UIManager:setDirty(self, "full")
    return true
end

function Page:onCloseWidget()
    if self[1] then self[1]:free() end
end

return Page
