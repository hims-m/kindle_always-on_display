-- Downloads a news article on the Kindle and pulls out its readable text.
-- Tries the article's structured data ("articleBody", which The Hindu and the Times of India both publish),
-- then falls back to the page's paragraphs.
local json = require("mn_json")

local M = {}

local UA = "Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36"

local ENT = {
    amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " ", rsquo = "’", lsquo = "‘",
    ldquo = "“", rdquo = "”", mdash = "—", ndash = "–", hellip = "…", bull = "•", middot = "·",
    rupee = "₹", deg = "°",
}

local function utf8char(cp)
    if cp < 0x80 then return string.char(cp)
    elseif cp < 0x800 then return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    elseif cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
    end
    return string.char(0xF0 + math.floor(cp / 0x40000), 0x80 + math.floor(cp / 0x1000) % 0x40,
        0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

function M.entities(s)
    s = s:gsub("&#[xX](%x+);", function(h) return utf8char(tonumber(h, 16)) end)
    s = s:gsub("&#(%d+);", function(d) return utf8char(tonumber(d)) end)
    s = s:gsub("&(%a+);", function(n) return ENT[n] or ("&" .. n .. ";") end)
    return s
end

local function clean(s)
    s = s:gsub("<[Bb][Rr]%s*/?>", "\n")
    s = s:gsub("<[^>]->", "")
    s = M.entities(s)
    s = s:gsub("[ \t\r]+", " "):gsub(" *\n *", "\n")
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local BOILER = { "subscribe", "copyright", "published %-", "updated %-", "read more", "also read", "click here",
    "newsletter", "download the app", "follow us", "sign in", "log in", "this article is", "end of article" }

local function is_boiler(p)
    local l = p:lower()
    for _, b in ipairs(BOILER) do
        if l:find(b) then return true end
    end
    return false
end

-- Long text without line breaks is hard to read on e-ink: split into paragraphs of ~4 sentences.
local function paragraphise(text)
    if text:find("\n") then return text end
    local out, cur, n = {}, {}, 0
    for sentence in (text .. " "):gmatch("(.-[%.%?!][\"”’]?)%s+") do
        cur[#cur + 1] = sentence
        n = n + 1
        if n >= 4 then
            out[#out + 1] = table.concat(cur, " ")
            cur, n = {}, 0
        end
    end
    if #cur > 0 then out[#out + 1] = table.concat(cur, " ") end
    if #out == 0 then return text end
    return table.concat(out, "\n\n")
end

local function from_structured_data(html)
    local best = nil
    local pos = 1
    while true do
        local s, e = html:find('"articleBody"%s*:%s*"', pos)
        if not s then break end
        -- find the closing unescaped quote
        local j = e + 1
        while true do
            local q = html:find('["\\]', j)
            if not q then j = nil break end
            if html:sub(q, q) == "\\" then j = q + 2 else j = q break end
        end
        if not j then break end
        local body = json.decode_string_body(html:sub(e + 1, j - 1))
        if body then
            body = clean(body)
            if not best or #body > #best then best = body end
        end
        pos = j + 1
    end
    if best and #best >= 300 then return paragraphise(best) end
    return nil
end

local function from_paragraphs(html)
    local region = html
    for _, marker in ipairs({ "articlebodycontent", 'itemprop="articleBody"', "_s30J", "<article" }) do
        local k = html:find(marker, 1, true)
        if k then region = html:sub(k) break end
    end
    local paras = {}
    for inner in region:gmatch("<[Pp][^>]*>(.-)</[Pp]>") do
        local p = clean(inner)
        if #p >= 60 and not is_boiler(p) then paras[#paras + 1] = p end
    end
    if #paras >= 2 then return table.concat(paras, "\n\n") end
    return nil
end

--- Returns readable text or nil.
function M.extract(html)
    if not html or html == "" then return nil end
    return from_structured_data(html) or from_paragraphs(html)
end

--- Downloads a URL (following up to 4 redirects). Returns body or nil, err.
function M.fetch(url)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socket = require("socket")
    local socketutil = require("socketutil")
    for _ = 1, 5 do
        local sink = {}
        socketutil:set_timeout(15, 40)
        local code, headers = socket.skip(1, http.request{
            url = url,
            method = "GET",
            sink = socketutil.table_sink(sink),
            redirect = false,
            headers = { ["User-Agent"] = UA, ["Accept"] = "text/html,application/json;q=0.9,*/*;q=0.8",
                        ["Accept-Language"] = "en-IN,en;q=0.9" },
        })
        socketutil:reset_timeout()
        if type(code) ~= "number" then return nil, tostring(code) end
        if code >= 300 and code < 400 and headers and headers.location then
            local loc = headers.location
            if loc:sub(1, 1) == "/" then loc = url:match("^(https?://[^/]+)") .. loc end
            url = loc
        elseif code == 200 then
            return table.concat(sink)
        else
            return nil, "HTTP " .. code
        end
    end
    return nil, "too many redirects"
end

return M
