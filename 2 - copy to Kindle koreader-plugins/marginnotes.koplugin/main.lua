--[[--
Margin notes: today's page (weather, classes, a news story, a word game) as an interactive KOReader screen.

- Downloads the page and today's data from your GitHub Pages site when the Kindle is online.
- Downloads the full news article on the Kindle itself, for reading here.
- Uses the page as KOReader's sleep screen, and opens it when you wake the Kindle.
]]

local ButtonDialog = require("ui/widget/buttondialog")
local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local LuaSettings = require("luasettings")
local NetworkMgr = require("ui/network/manager")
local Notification = require("ui/widget/notification")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")

local Article = require("mn_article")
local Game = require("mn_game")
local Page = require("mn_page")
local json = require("mn_json")

-- Your GitHub Pages address (ends with a slash).
local BASE = "https://hims-m.github.io/kindle_always-on_display/"

local PLUGIN_DIR = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local DIR = DataStorage:getDataDir() .. "/margin-notes"
local PNG = DIR .. "/page.png"
local JSON = DIR .. "/today.json"

-- Shared across FileManager/Reader instances of the plugin.
local Shared = { page = nil, refreshing = false, started = false, retry_token = 0 }

local MarginNotes = WidgetContainer:extend{
    name = "marginnotes",
    is_doc_only = false,
}

local function readfile(p)
    local f = io.open(p, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function writefile(p, data)
    local tmp = p .. ".tmp"
    local f = assert(io.open(tmp, "wb"))
    f:write(data)
    f:close()
    assert(os.rename(tmp, p))
end

local function today() return os.date("%Y-%m-%d") end

function MarginNotes:init()
    if lfs.attributes(DIR, "mode") ~= "directory" then lfs.mkdir(DIR) end
    self.state = LuaSettings:open(DIR .. "/state.lua")
    self.ui.menu:registerToMainMenu(self)
    if not Shared.started then
        Shared.started = true
        if G_reader_settings:nilOrTrue("marginnotes_sleep_screen") then self:applySleepScreen() end
        -- First start: open the page and try to refresh in the background.
        UIManager:scheduleIn(1, function()
            if G_reader_settings:nilOrTrue("marginnotes_open_on_wake") then self:showPage() end
            self:refreshWithRetries()
        end)
    end
end

-- ---------------------------------------------------------------- data

function MarginNotes:loadData()
    local s = readfile(JSON)
    return s and json.decode(s) or nil
end

function MarginNotes:isStale()
    local d = self:loadData()
    if not d or d.date ~= today() then return true end
    local fetched = self.state:readSetting("fetched_at") or 0
    return os.time() - fetched > 4 * 3600 -- pick up the midday rebuild (weather, classes)
end

--- Downloads today's page and data, and the full article. Blocking, a few seconds.
function MarginNotes:refresh(quiet)
    if Shared.refreshing then return false end
    if not NetworkMgr:isOnline() then
        if not quiet then UIManager:show(Notification:new{ text = _("Not online. Turn on Wi-Fi and try again.") }) end
        return false
    end
    Shared.refreshing = true
    local msg = InfoMessage:new{ text = _("Updating today's page…"), dismissable = false }
    UIManager:show(msg)
    UIManager:forceRePaint()

    local ok, err = pcall(function()
        local stamp = "?t=" .. os.time()
        local body, e1 = Article.fetch(BASE .. "today.json" .. stamp)
        if not body then error("today.json: " .. tostring(e1)) end
        local data = json.decode(body)
        if type(data) ~= "table" or not data.date then error("today.json isn't valid") end
        local png, e2 = Article.fetch(BASE .. "kindle.png" .. stamp)
        if not png or png:sub(2, 4) ~= "PNG" then error("page image: " .. tostring(e2 or "not a PNG")) end
        writefile(PNG, png)
        writefile(JSON, body)
        self.state:saveSetting("fetched_at", os.time())
        local story = data.story
        if story and story.link and self.state:readSetting("article_link") ~= story.link then
            self:downloadArticle(story)
        end
        self.state:flush()
    end)

    UIManager:close(msg)
    Shared.refreshing = false
    if not ok then
        logger.warn("MarginNotes: refresh failed:", err)
        if not quiet then
            UIManager:show(InfoMessage:new{ text = _("Couldn't update the page:\n") .. tostring(err), timeout = 6 })
        end
        return false
    end
    if G_reader_settings:nilOrTrue("marginnotes_sleep_screen") then self:applySleepScreen() end
    if Shared.page then Shared.page:reload(PNG, self:loadData()) end
    return true
end

function MarginNotes:downloadArticle(story)
    local html, err = Article.fetch(story.link)
    local text = html and Article.extract(html)
    if text then
        self.state:saveSetting("article_link", story.link)
        self.state:saveSetting("article_text", text)
        self.state:flush()
        return text
    end
    logger.warn("MarginNotes: article download failed:", err or "no readable text")
    return nil
end

--- After waking, Wi-Fi takes a moment to reconnect: try a few times, quietly.
function MarginNotes:refreshWithRetries()
    Shared.retry_token = Shared.retry_token + 1
    local token = Shared.retry_token
    local delays = { 2, 8, 20, 45 }
    local function attempt(i)
        if token ~= Shared.retry_token then return end
        if not self:isStale() then return end
        if NetworkMgr:isOnline() then
            self:refresh(true)
        elseif delays[i + 1] then
            UIManager:scheduleIn(delays[i + 1], function() attempt(i + 1) end)
        end
    end
    UIManager:scheduleIn(delays[1], function() attempt(1) end)
end

-- ---------------------------------------------------------------- screens

function MarginNotes:showPage()
    if Shared.page then return end
    if lfs.attributes(PNG, "mode") ~= "file" then
        UIManager:show(InfoMessage:new{
            text = _("No page downloaded yet. Connect to Wi-Fi, then open Margin notes → Refresh now."),
            timeout = 6,
        })
        return
    end
    Shared.page = Page:new{
        file = PNG,
        data = self:loadData(),
        on_read = function() self:openArticle() end,
        on_play = function() self:openGame() end,
        on_hold = function() self:showOptions() end,
    }
    local close = Shared.page.onClose
    Shared.page.onClose = function(w)
        Shared.page = nil
        return close(w)
    end
    UIManager:show(Shared.page, "full")
end

function MarginNotes:openArticle()
    local data = self:loadData()
    local story = data and data.story
    if not story then
        UIManager:show(InfoMessage:new{ text = _("There's no story today. Try Refresh now later."), timeout = 4 })
        return
    end
    local text = (self.state:readSetting("article_link") == story.link) and self.state:readSetting("article_text")
    if not text and NetworkMgr:isOnline() then
        local msg = InfoMessage:new{ text = _("Downloading the story…"), dismissable = false }
        UIManager:show(msg)
        UIManager:forceRePaint()
        text = self:downloadArticle(story)
        UIManager:close(msg)
    end
    if not text then
        text = story.summary .. "\n\n" ..
            _("(Only the summary is here: the full story couldn't be downloaded. It may be for subscribers, or the Kindle was offline.)")
    end
    UIManager:show(TextViewer:new{
        title = story.title,
        text = string.upper(story.source .. "  ·  " .. story.section) .. "\n\n" .. text ..
            "\n\n—\n" .. story.link,
        text_type = "book_info",
    })
end

function MarginNotes:openGame()
    local data = self:loadData()
    if not (data and data.answer) then return end
    local saved = self.state:readSetting("game") or {}
    local guesses = (saved.date == data.date) and saved.guesses or {}
    UIManager:show(Game:new{
        answer = data.answer,
        valid = self:validWords(),
        guesses = guesses,
        on_change = function(g)
            self.state:saveSetting("game", { date = data.date, guesses = g })
            self.state:flush()
        end,
    }, "full")
end

function MarginNotes:validWords()
    if self._valid then return self._valid end
    local set = {}
    local s = readfile(PLUGIN_DIR .. "/words.txt")
    if s then
        for w in s:gmatch("%a+") do set[w:lower()] = true end
    else
        set = nil -- no list: accept any five letters
    end
    self._valid = set
    return set
end

function MarginNotes:showOptions()
    local dialog
    dialog = ButtonDialog:new{
        title = _("Margin notes"),
        buttons = {
            { { text = _("Refresh now"), callback = function() UIManager:close(dialog) self:refresh(false) end } },
            { { text = _("Close the page"), callback = function()
                UIManager:close(dialog)
                if Shared.page then Shared.page:onClose() end
            end } },
        },
    }
    UIManager:show(dialog)
end

function MarginNotes:applySleepScreen()
    if lfs.attributes(PNG, "mode") ~= "file" then return end
    G_reader_settings:saveSetting("screensaver_type", "document_cover")
    G_reader_settings:saveSetting("screensaver_document_cover", PNG)
    G_reader_settings:saveSetting("screensaver_img_background", "white")
end

-- ---------------------------------------------------------------- events & menu

function MarginNotes:onResume()
    if G_reader_settings:nilOrTrue("marginnotes_open_on_wake") then
        UIManager:scheduleIn(0.5, function() self:showPage() end)
    end
    self:refreshWithRetries()
end

function MarginNotes:addToMainMenu(menu_items)
    menu_items.margin_notes = {
        text = _("Margin notes"),
        sorting_hint = "more_tools",
        sub_item_table = {
            { text = _("Open today's page"), callback = function() self:showPage() end },
            { text = _("Refresh now"), callback = function() self:refresh(false) end },
            {
                text = _("Open the page when the Kindle wakes"),
                checked_func = function() return G_reader_settings:nilOrTrue("marginnotes_open_on_wake") end,
                callback = function() G_reader_settings:flipNilOrTrue("marginnotes_open_on_wake") end,
            },
            {
                text = _("Use the page as the sleep screen"),
                checked_func = function() return G_reader_settings:nilOrTrue("marginnotes_sleep_screen") end,
                callback = function()
                    G_reader_settings:flipNilOrTrue("marginnotes_sleep_screen")
                    if G_reader_settings:nilOrTrue("marginnotes_sleep_screen") then
                        self:applySleepScreen()
                    else
                        G_reader_settings:saveSetting("screensaver_type", "disable")
                    end
                end,
            },
        },
    }
end

return MarginNotes
