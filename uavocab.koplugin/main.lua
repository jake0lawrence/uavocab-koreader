-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Jake Lawrence
--[[--
UA Vocab: hold a Ukrainian word, see its stress, level and a short gloss, and
save it with its sentence to a file Anki can import.

Only the word is sent to uavocab.org. The sentence and the book title are read
and stored on the device and are never part of a request.

@module koplugin.uavocab
--]]--

local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local TextBoxWidget = require("ui/widget/textboxwidget")
local InfoMessage = require("ui/widget/infomessage")
local LuaSettings = require("luasettings")
local NetworkMgr = require("ui/network/manager")
local Notification = require("ui/widget/notification")
local TextViewer = require("ui/widget/textviewer")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local ffiUtil = require("ffi/util")
local T = ffiUtil.template

local Core = require("uavocab_core")
local Client = require("uavocab_client")
local Store = require("uavocab_store")

local CONTEXT_WORDS = 40
local USER_AGENT = "uavocab-koplugin/0.2"
local EXPORT_DIR = DataStorage:getDataDir() .. "/uavocab"
local TSV_PATH = EXPORT_DIR .. "/uavocab-koreader.tsv"

local UAVocab = WidgetContainer:extend{
    name = "uavocab",
    is_doc_only = true,
}

-- Runs in a subprocess so a slow network never freezes the reader.
local function request(url)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socket = require("socket")
    local socketutil = require("socketutil")
    local chunks = {}
    socketutil:set_timeout(5, 12)
    local code, headers = socket.skip(1, http.request{
        url = url,
        method = "GET",
        -- KOReader's default names the device model; this request does not.
        headers = { ["user-agent"] = USER_AGENT, ["accept"] = "application/json" },
        sink = socketutil.table_sink(chunks),
    })
    socketutil:reset_timeout()
    local retry_after = type(headers) == "table" and headers["retry-after"] or nil
    if type(code) ~= "number" then code = tostring(code) end
    return code, table.concat(chunks), retry_after
end

function UAVocab:init()
    local settings_dir = DataStorage:getSettingsDir()
    self.settings = LuaSettings:open(settings_dir .. "/uavocab.lua")
    -- neither file is read until a word is looked up or saved
    self.cards = Store.Cards.new{
        store = settings_dir .. "/uavocab_cards.tsv",
        export = TSV_PATH,
        sync = ffiUtil.fsyncOpenedFile,
    }
    local json
    local function codec() json = json or require("json") return json end
    self.client = Client.new{
        cache = Store.Cache.new{
            path = settings_dir .. "/uavocab_cache.tsv",
            encode = function(value) return codec().encode(value) end,
            decode = function(text) return codec().decode(text) end,
        },
        now = os.time,
        decode = function(body) return codec().decode(body) end,
        fetch = function(url)
            -- loaded here so that each forked request starts with them
            pcall(require, "socket.http")
            pcall(require, "ssl.https")
            pcall(require, "socketutil")
            local completed, code, body, retry_after = Trapper:dismissableRunInSubprocess(function()
                return request(url)
            end, self.waiting_widget)
            if not completed then return nil end
            if code == nil then
                logger.warn("uavocab: the request process returned nothing")
                return "no response"
            end
            if type(code) ~= "number" then logger.info("uavocab: network error:", code) end
            return code, body, retry_after
        end,
    }
    self.ui.menu:registerToMainMenu(self)
    self:hookHighlightDialog()
    self:hookDictionaryPopup()
    self:hookWordHold()
end

-- ---------- where the button lives ----------

function UAVocab:hookHighlightDialog()
    if not self.ui.highlight then return end
    self.ui.highlight:addToHighlightDialog("13_uavocab", function(this)
        return {
            text = _("UA Vocab"),
            show_in_highlight_dialog_func = function()
                local sel = this.selected_text
                return sel ~= nil and Core.cleanWord(sel.text) ~= nil
            end,
            callback = function()
                local word = this.selected_text.text
                local full, context = self:captureContext(this, word)
                this:onClose()
                self:lookUp(full or word, context)
            end,
        }
    end)
end

local function popupButton(plugin)
    return function(popup)
        local word = popup.word or popup.lookupword
        local full, context = plugin:captureContext(popup.highlight, word)
        -- saving is the end of it, so the dictionary popup closes with it
        plugin:lookUp(full or word, context, nil, function() popup:onClose() end)
    end
end

function UAVocab:hookDictionaryPopup()
    if not (self.ui.dictionary and self.ui.dictionary.addToDictButtons) then return end
    self.ui.dictionary:addToDictButtons({
        id = "uavocab",
        conditional = true,
        text = _("UA Vocab"),
        show_func = function(popup)
            return not popup.is_wiki and Core.cleanWord(popup.word or popup.lookupword) ~= nil
        end,
        callback = popupButton(self),
    })
end

-- KOReader releases before addToDictButtons announce the popup's buttons as
-- an event instead.
function UAVocab:onDictButtonsReady(popup, buttons)
    if self.ui.dictionary and self.ui.dictionary.addToDictButtons then return end
    if popup.is_wiki_fullpage or popup.is_wiki then return end
    if not Core.cleanWord(popup.word or popup.lookupword) then return end
    local press = popupButton(self)
    table.insert(buttons, { { id = "uavocab", text = _("UA Vocab"), callback = function() press(popup) end } })
end

-- Optional, off by default: holding a Ukrainian word opens UA Vocab directly
-- in place of the dictionary popup.
function UAVocab:hookWordHold()
    local dictionary = self.ui.dictionary
    if not dictionary or dictionary.uavocab_original then return end
    local original = dictionary.onLookupWord
    dictionary.uavocab_original = original
    dictionary.onLookupWord = function(this, word, is_sane, boxes, highlight, link, close_callback)
        if highlight and not link and self.settings:isTrue("on_hold") and Core.cleanWord(word) then
            local full, context = self:captureContext(highlight, word)
            highlight:clear()
            self:lookUp(full or word, context, function()
                original(this, word, is_sane, nil, nil, nil, close_callback)
            end)
            return true
        end
        return original(this, word, is_sane, boxes, highlight, link, close_callback)
    end
end

-- ---------- the sentence ----------

-- Read now, while the selection is still there. Returns the whole word (the
-- engine may have selected only part of it) and its sentence; nil, nil when
-- the word being looked up is not the one selected on the page.
function UAVocab:captureContext(highlight, word)
    local selected = highlight and highlight.selected_text
    if not selected or not selected.text then return nil, nil end
    local a, b = Core.cleanWord(selected.text), Core.cleanWord(word)
    if not a or not b or Core.wordKey(a) ~= Core.wordKey(b) then return nil, nil end
    local prev, nxt = highlight:getSelectedWordContext(CONTEXT_WORDS)
    if not prev and not nxt then return nil, nil end
    -- The PDF and DjVu engine leaves out the space on each side of the word.
    if self.ui.paging then
        prev = prev and (prev .. " ")
        nxt = nxt and (" " .. nxt)
    end
    local full
    prev, full, nxt = Core.rejoin(prev, util.cleanupSelectedText(selected.text), nxt)
    return full, Core.sentence(prev, full, nxt)
end

local function bookTitle(self)
    if self.settings:isTrue("no_book_title") then return nil end
    local props = self.ui.doc_props
    return props and props.display_title or nil
end

-- ---------- lookup ----------

function UAVocab:lookUp(raw, context, open_dictionary, after_save)
    local word = Core.cleanWord(raw)
    if not word then
        UIManager:show(InfoMessage:new{ text = _("Select one Ukrainian word.") })
        return
    end
    -- Only asks whether there is a network. isOnline() would resolve a host
    -- name first, on the reading thread; the request finds out by itself.
    if not self.client:cached(word) and not NetworkMgr:isConnected() then
        self:offerLater(word, context, _("You are offline."), function()
            NetworkMgr:runWhenOnline(function() self:lookUp(word, context, open_dictionary, after_save) end)
        end, open_dictionary)
        return
    end
    Trapper:wrap(function()
        local waiting
        if not self.client:cached(word) then
            waiting = InfoMessage:new{ text = T(_("Looking up %1…\nTap to cancel."), word) }
            UIManager:show(waiting)
            UIManager:forceRePaint()
        end
        self.waiting_widget = waiting
        local result = self.client:lookup(word)
        self.waiting_widget = nil
        if waiting then UIManager:close(waiting) end
        if result.ok then
            self:showResult(word, context, result.entries, open_dictionary, after_save)
        elseif result.reason ~= "cancelled" then
            logger.info("uavocab: lookup failed:", result.reason)
            self:offerLater(word, context, Client.message(result), nil, open_dictionary)
        end
    end)
end

function UAVocab:offerLater(word, context, message, connect, open_dictionary)
    local box = {
        text = T(_("%1\n\nKeep “%2” and its sentence on this device and look it up later?"), message, word),
        ok_text = _("Keep for later"),
        cancel_text = _("Close"),
        ok_callback = function() self:queue(word, context) end,
    }
    local extra = {}
    if connect then extra[#extra + 1] = { text = _("Connect now"), callback = connect } end
    if open_dictionary then extra[#extra + 1] = { text = _("Dictionary"), callback = open_dictionary } end
    if #extra > 0 then box.other_buttons = { extra } end
    UIManager:show(ConfirmBox:new(box))
end

local function bold(s)
    return TextBoxWidget.PTF_BOLD_START .. s .. TextBoxWidget.PTF_BOLD_END
end

function UAVocab:showResult(word, context, entries, open_dictionary, after_save)
    local viewer
    local buttons = { {
        {
            text = _("Close"),
            callback = function() UIManager:close(viewer) end,
        },
    } }
    -- With the setting on, a listed word is saved as it is shown.
    local auto = self.settings:isTrue("auto_save") and #entries > 0
    if not auto then
        table.insert(buttons[1], 1, {
            text = _("Save"),
            callback = function()
                UIManager:close(viewer)
                if self:save(word, context, entries, bookTitle(self)) and after_save then after_save() end
            end,
        })
    end
    if open_dictionary then
        table.insert(buttons[1], #buttons[1], {
            text = _("Dictionary"),
            callback = function()
                UIManager:close(viewer)
                open_dictionary()
            end,
        })
    end
    local text = TextBoxWidget.PTF_HEADER .. Core.screenText(word, entries, bold)
    if #entries > 0 then
        text = text .. "\n\n" .. _("Stress: uavocab.org. Level: PULS (CC BY-NC-SA 4.0). Definitions: dmklinger/ukrainian (CC BY-SA 3.0).")
    end
    viewer = TextViewer:new{
        title = _("UA Vocab"),
        text = text,
        text_type = "lookup",
        buttons_table = buttons,
    }
    UIManager:show(viewer)
    if auto then self:save(word, context, entries, bookTitle(self)) end
end

-- ---------- saving ----------

function UAVocab:cannotWrite(err)
    logger.warn("uavocab: cannot write", TSV_PATH, err)
    UIManager:show(InfoMessage:new{ text = T(_("Could not write %1. Try saving again."), TSV_PATH) })
end

function UAVocab:addCard(word, context, entries, book)
    util.makePath(EXPORT_DIR)
    local ok, what = self.cards:put(Core.card{ word = word, sentence = context, entries = entries, book = book })
    if not ok then self:cannotWrite(what) end
    return ok, what
end

function UAVocab:save(word, context, entries, book)
    local ok, what = self:addCard(word, context, entries, book)
    if not ok then return false end
    local message = what == "added" and _("Saved “%1”. %2 cards in the file.")
        or what == "updated" and _("Updated “%1”. %2 cards in the file.")
        or _("“%1” is already saved. %2 cards in the file.")
    UIManager:show(Notification:new{ text = T(message, word, self.cards:count()) })
    return true
end

-- ---------- words waiting for a connection ----------

function UAVocab:queue(word, context)
    local queue = self.settings:readSetting("queue") or {}
    local key = Core.wordKey(word)
    for i = #queue, 1, -1 do
        if Core.wordKey(queue[i].word) == key then table.remove(queue, i) end
    end
    queue[#queue + 1] = { word = word, sentence = context, book = bookTitle(self) }
    self.settings:saveSetting("queue", queue)
    self.settings:flush()
    UIManager:show(Notification:new{ text = T(_("Kept. %1 waiting."), #queue) })
end

function UAVocab:fillQueue()
    local queue = self.settings:readSetting("queue") or {}
    if #queue == 0 then return end
    if NetworkMgr:willRerunWhenOnline(function() self:fillQueue() end) then return end
    Trapper:wrap(function()
        local filled, stopped = 0, nil
        local total = #queue
        -- one message for the whole run: a new one per word would flash an
        -- e-ink screen twice for each
        local waiting = InfoMessage:new{ text = T(_("Looking up %1 waiting words…\nTap to stop."), total) }
        UIManager:show(waiting)
        UIManager:forceRePaint()
        while queue[1] do
            local item = queue[1]
            self.waiting_widget = waiting
            local result = self.client:lookup(item.word)
            self.waiting_widget = nil
            if not result.ok then
                if result.reason ~= "cancelled" then stopped = Client.message(result) end
                break
            end
            if not self:addCard(item.word, item.sentence, result.entries, item.book) then break end
            table.remove(queue, 1)
            self.settings:saveSetting("queue", queue)
            self.settings:flush()
            filled = filled + 1
        end
        UIManager:close(waiting)
        local text = T(_("%1 of %2 saved. %3 still waiting."), filled, total, #queue)
        if stopped then text = stopped .. "\n" .. text end
        UIManager:show(InfoMessage:new{ text = text })
    end)
end

-- ---------- menu ----------

function UAVocab:addToMainMenu(menu_items)
    menu_items.uavocab = {
        text = _("UA Vocab"),
        sorting_hint = "search",
        sub_item_table = {
            {
                text = _("Hold a Ukrainian word to open UA Vocab"),
                help_text = _("Off: holding a word opens the dictionary as usual, with a UA Vocab button on it."),
                checked_func = function() return self.settings:isTrue("on_hold") end,
                callback = function()
                    self.settings:flipNilOrFalse("on_hold")
                    self.settings:flush()
                end,
            },
            {
                text = _("Save every listed word as it is shown"),
                help_text = _("No Save button to tap: looking a word up makes its card. A word that is not in the list still asks."),
                checked_func = function() return self.settings:isTrue("auto_save") end,
                callback = function()
                    self.settings:flipNilOrFalse("auto_save")
                    self.settings:flush()
                end,
            },
            {
                text = _("Put the book title on cards"),
                checked_func = function() return not self.settings:isTrue("no_book_title") end,
                callback = function()
                    self.settings:flipNilOrFalse("no_book_title")
                    self.settings:flush()
                end,
            },
            {
                text_func = function()
                    return T(_("Look up waiting words (%1)"), #(self.settings:readSetting("queue") or {}))
                end,
                enabled_func = function() return #(self.settings:readSetting("queue") or {}) > 0 end,
                keep_menu_open = true,
                callback = function() self:fillQueue() end,
            },
            {
                text_func = function()
                    return T(_("Saved cards (%1): where is the file?"), self.cards:count())
                end,
                keep_menu_open = true,
                callback = function()
                    if self.cards:count() > 0 then
                        util.makePath(EXPORT_DIR)
                        local ok, err = self.cards:repair()
                        if not ok then return self:cannotWrite(err) end
                    end
                    UIManager:show(InfoMessage:new{
                        -- on an e-reader the data folder is "."; show the full path
                        text = T(_("%1\n\nCopy it to your computer and open it with File > Import in Anki."), ffiUtil.realpath(TSV_PATH) or TSV_PATH),
                    })
                end,
            },
            {
                text = _("Remove the last saved card"),
                enabled_func = function() return self.cards:count() > 0 end,
                keep_menu_open = true,
                callback = function()
                    UIManager:show(ConfirmBox:new{
                        text = _("Remove the last saved card from the file? A note already imported into Anki stays there."),
                        ok_text = _("Remove"),
                        ok_callback = function()
                            util.makePath(EXPORT_DIR)
                            local ok, err = self.cards:removeLast()
                            if not ok then self:cannotWrite(err) end
                        end,
                    })
                end,
            },
            {
                text = _("Privacy and sources"),
                keep_menu_open = true,
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = _("Only the word you look up is sent to uavocab.org. The sentence and book title stay on this device.\n\nStress and rank: uavocab.org (CC BY-SA 4.0, CC BY 4.0). Levels: PULS (CC BY-NC-SA 4.0). Definitions: dmklinger/ukrainian (CC BY-SA 3.0). Cards are for your own study, not for sale.\n\nPlugin license: AGPL-3.0-or-later."),
                    })
                end,
            },
        },
    }
end

return UAVocab
