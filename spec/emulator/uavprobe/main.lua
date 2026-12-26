-- SPDX-License-Identifier: AGPL-3.0-or-later
-- TEST ONLY: drives the UA Vocab plugin inside a desktop KOReader with real
-- gesture events, then quits. See spec/emulator/run.sh.
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local DataStorage = require("datastorage")
local Screen = require("device").screen
local time = require("ui/time")

local OUT = os.getenv("UAV_OUT")
local Probe = WidgetContainer:extend{ name = "uavprobe", is_doc_only = true }

local function say(...)
    io.stdout:write("PROBE ", table.concat({ ... }, " "), "\n")
    io.stdout:flush()
end

local function gesture(ges, pos)
    UIManager:sendEvent(Event:new("Gesture", { ges = ges, pos = Geom:new{ x = pos.x, y = pos.y, w = 0, h = 0 }, time = time.now() }))
end

local function top()
    local stack = UIManager._window_stack
    return stack[#stack] and stack[#stack].widget
end

local function shot(name)
    UIManager:forceRePaint()
    Screen:shot(OUT .. "/" .. name .. ".png")
end

local function read(path)
    local f = io.open(path, "rb")
    if not f then return "(no file)" end
    local s = f:read("*a")
    f:close()
    return s
end

-- Find a button by label anywhere in the top widget, and tap it.
local function find_button(widget, label, seen)
    seen = seen or {}
    if type(widget) ~= "table" or seen[widget] then return end
    seen[widget] = true
    if widget.text == label and widget.callback and widget.dimen then return widget end
    for k, v in pairs(widget) do
        if type(v) == "table" and k ~= "show_parent" and k ~= "ui" then
            local found = find_button(v, label, seen)
            if found then return found end
        end
    end
end

local function tap(label)
    local widget = top()
    local button = widget and find_button(widget, label)
    if not button then say("NO BUTTON", label) return false end
    local d = button.dimen
    gesture("tap", { x = d.x + d.w / 2, y = d.y + d.h / 2 })
    say("tapped", label)
    return true
end

function Probe:words()
    local found = {}
    local doc = self.ui.document
    for y = 5, Screen:getHeight() - 5, 6 do
        for x = 5, Screen:getWidth() - 5, 9 do
            -- PDF and DjVu want page coordinates; EPUB takes the screen's.
            local pos = { x = x, y = y, page = 1 }
            if self.ui.paging then pos = self.ui.view:screenToPageTransform(pos) end
            local ok, w = false, nil
            if pos then ok, w = pcall(doc.getWordFromPosition, doc, pos, true) end
            if ok and w and w.word and w.word ~= "" and not found[w.word] and w.sbox then
                found[w.word] = { x = x, y = y }
                table.insert(found, w.word)
            end
        end
    end
    return found
end

function Probe:close_all()
    while top() and top() ~= self.ui do UIManager:close(top()) end
end

function Probe:hold(words, word)
    self:close_all()
    local pos = words[word]
    if not pos then say("NO WORD", word) return false end
    gesture("hold", pos)
    gesture("hold_release", pos)
    return true
end

-- UAV_MODE=extra: a PDF, and cancelling a lookup that hangs.
function Probe:extra(step, run)
    local plugin, words
    step(2, function()
        plugin = self.ui.uavocab
        self:close_all()
        words = self:words()
        say("words on page:", table.concat(words, " | "))
    end)
    for _, word in ipairs({ "замок", "п", "який", "горі" }) do
        step(0.5, function()
            -- the paged engine may hand back the whole word
            for _, w in ipairs(words) do
                if w == word or (word == "горі" and w:find("^горі")) or (word == "п" and w:find("ять")) or (word == "який" and w:find("який")) then
                    say("holding", w)
                    return self:hold(words, w)
                end
            end
            say("NO WORD", word)
        end)
        step(2, function() tap("UA Vocab") end)
        step(5, function()
            say("pdf top text:", (tostring(top() and top().text):gsub("\n", " / ")))
            tap("Save")
        end)
        step(1, function() end)
    end
    local started
    step(0.5, function()
        require("uavocab_client").ENDPOINT = "http://127.0.0.1:8765/?q="
        plugin.client.cache.map, plugin.client.cache.path = {}, nil
        self:hold(words, words[1])
    end)
    step(2, function() started = os.time() tap("UA Vocab") end)
    step(2, function()
        shot("40-waiting")
        say("waiting:", (tostring(top() and top().text):gsub("\n", " / ")))
        gesture("tap", { x = Screen:getWidth() / 2, y = Screen:getHeight() / 2 })
    end)
    step(1, function()
        say("after tap, seconds:", tostring(os.time() - started), "waiting widget:", tostring(plugin.waiting_widget), "top:", (tostring(top() and top().text):gsub("\n", " / ")))
        self:close_all()
        say("TSV follows")
        io.stdout:write(read(DataStorage:getDataDir() .. "/uavocab/uavocab-koreader.tsv"), "TSV END\n")
    end)
    run()
end

function Probe:onReaderReady()
    if not OUT then return end
    local steps, i = {}, 0
    local function step(delay, fn) steps[#steps + 1] = { delay, fn } end
    local function next_step()
        i = i + 1
        local s = steps[i]
        if not s then say("DONE") os.exit(0) end
        UIManager:scheduleIn(s[1], function()
            local ok, err = xpcall(s[2], debug.traceback)
            if not ok then say("ERROR", err) os.exit(1) end
            next_step()
        end)
    end

    if os.getenv("UAV_MODE") == "extra" then return self:extra(step, next_step) end

    local plugin, words
    step(1, function()
        plugin = self.ui.uavocab
        -- macOS kills a forked process that uses the network, so on this
        -- test machine only, the request runs in the reader's own process.
        if require("ffi").os == "OSX" then
            require("ui/trapper").dismissableRunInSubprocess = function(_, task) return true, task() end
        end
        -- record every address the plugin asks for
        local http = require("socket.http")
        local real_request = http.request
        http.request = function(req, ...)
            if type(req) == "table" then say("request:", req.url) end
            return real_request(req, ...)
        end
        self:close_all() -- first-run notices
        say("plugin loaded:", tostring(plugin ~= nil))
        words = self:words()
        say("words on page:", table.concat(words, " | "))
        shot("00-page")
        for _, w in ipairs(words) do
            if w:find("отека", 1, true) or w:find("бібл", 1, true) then
                self.ui.highlight:onHold(nil, { pos = Geom:new{ x = words[w].x, y = words[w].y } })
                local sel = self.ui.highlight.selected_text
                local prev, nxt = self.ui.highlight:getSelectedWordContext(6)
                say("lastword", w, "sel[" .. tostring(sel and sel.text) .. "] next[" .. tostring(nxt) .. "]")
                self.ui.highlight:clear()
            end
        end
        -- what the engine selects, and what it hands over as context
        for _, w in ipairs(words) do
            if w == "п" or w == "п'" or w == "ять" or w == "п’" or w:find("удь", 1, true) or w:find("який", 1, true) then
                self.ui.highlight:onHold(nil, { pos = Geom:new{ x = words[w].x, y = words[w].y } })
                local sel = self.ui.highlight.selected_text
                local prev, nxt = self.ui.highlight:getSelectedWordContext(6)
                say("select", w, (("=> [" .. tostring(sel and sel.text) .. "] prev[" .. tostring(prev) .. "] next[" .. tostring(nxt) .. "]"):gsub("\n", " ")))
                self.ui.highlight:clear()
            end
        end
    end)

    local function lookup_and_save(name, word)
        step(0.5, function() self:hold(words, word) end)
        step(2, function()
            shot(name .. "-1-popup")
            tap("UA Vocab")
        end)
        step(5, function()
            shot(name .. "-2-result")
            say(name, "word:", word, "top text:", (tostring(top() and top().text):gsub("\n", " / ")))
            tap("Save")
        end)
        step(1, function()
            local popups = 0
            for _, w in ipairs(UIManager._window_stack) do
                if w.widget.lookupword ~= nil then popups = popups + 1 end
            end
            say(name, "dictionary popups left open:", tostring(popups))
        end)
    end

    for n, w in ipairs({ { "castle", "замок" }, { "apostrophe", "п" }, { "apostrophe2", "ять" },
                         { "hyphen", "який" },
                         { "stressed", "опера́цію" }, { "unlisted", "Квазімодорівна" }, { "softhyphen", "бібліотека" },
                         { "dialogue", "батько" } }) do
        lookup_and_save(string.format("%02d-%s", n, w[1]), w[2])
    end

    -- holding directly, with the setting on
    step(0.5, function()
        plugin.settings:saveSetting("on_hold", true)
        self:hold(words, "місто")
    end)
    step(6, function()
        shot("20-onhold")
        say("onhold top text:", tostring(top() and top().text):gsub("\n", " / "))
        tap("Save")
    end)
    step(1, function() plugin.settings:saveSetting("on_hold", false) end)

    -- the highlight menu, reached by selecting more than the dictionary does
    step(0.5, function()
        self:close_all()
        self.ui.highlight:onHold(nil, { pos = Geom:new{ x = words["вночі."].x, y = words["вночі."].y } })
        self.ui.highlight.is_word_selection = false
        self.ui.highlight:onShowHighlightMenu()
    end)
    step(1.5, function()
        shot("25-highlight-menu")
        tap("UA Vocab")
    end)
    step(5, function()
        say("highlight menu top text:", (tostring(top() and top().text):gsub("\n", " / ")))
        tap("Save")
    end)

    -- no connection: keep the word, then fill it in
    step(0.5, function()
        local Client = require("uavocab_client")
        self.saved_endpoint = Client.ENDPOINT
        Client.ENDPOINT = "https://unreachable.invalid/?q="
        self:hold(words, "горі")
    end)
    step(2, function() tap("UA Vocab") end)
    step(6, function()
        shot("30-offline")
        tap("Keep for later")
    end)
    step(1, function()
        say("queue:", tostring(#(plugin.settings:readSetting("queue") or {})))
    end)
    step(1, function()
        self:close_all()
        require("uavocab_client").ENDPOINT = self.saved_endpoint
        plugin:queue("вода", nil)
        plugin:queue("місто", nil)
        plugin:fillQueue()
    end)
    step(8, function()
        shot("31-filled")
        say("queue after fill:", tostring(#(plugin.settings:readSetting("queue") or {})))
        say("TSV follows")
        io.stdout:write(read(DataStorage:getDataDir() .. "/uavocab/uavocab-koreader.tsv"), "TSV END\n")
        self:close_all()
        plugin.client.blocked_until = os.time() + 45
        plugin:lookUp("пішли", nil)
    end)
    step(2, function()
        shot("32-rate-limited")
        say("rate limited top text:", (tostring(top() and top().text):gsub("\n", " / ")))
        self:close_all()
        plugin.client.blocked_until = 0
        local menu = {}
        plugin:addToMainMenu(menu)
        local labels = {}
        for _, item in ipairs(menu.uavocab.sub_item_table) do
            labels[#labels + 1] = item.text or item.text_func()
        end
        say("menu:", table.concat(labels, " | "))
        menu.uavocab.sub_item_table[5].callback()
        say("file dialog:", (tostring(top() and top().text):gsub("\n", " / ")))
    end)

    -- saved as it is shown, with no Save button to tap
    step(0.5, function()
        plugin.settings:saveSetting("auto_save", true)
        self:close_all()
        self.ui.highlight:clear()
        os.remove(DataStorage:getSettingsDir() .. "/uavocab_cards.tsv")
        plugin.cards.ids = nil
        plugin:lookUp("замок", nil)
    end)
    step(3, function()
        shot("40-auto-save")
        say("auto save: cards", tostring(plugin.cards:count()), "Save button:", tostring(find_button(top(), "Save") ~= nil))
    end)

    -- what was kept on disk is what a new start reads back
    step(0.5, function()
        local Store = require("uavocab_store")
        local cache = Store.Cache.new{ path = plugin.client.cache.path, decode = plugin.client.cache.decode }
        local hit = cache:get("замок", os.time())
        say("cache read back:", tostring(hit and hit[1].stress), "bytes", tostring(#read(plugin.client.cache.path)))
    end)
    next_step()
end

return Probe
