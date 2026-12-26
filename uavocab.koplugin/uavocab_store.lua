-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Jake Lawrence
-- The saved cards and the looked-up words, as plain line files. Saving appends
-- one line however many there are, and nothing is read until it is needed, so
-- opening a book costs nothing. No KOReader modules: the tests run it as is.

local Core = require("uavocab_core")

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function size(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local n = f:seek("end")
    f:close()
    return n
end

-- Write whole or not at all. sync is called on the open file, when given.
local function replace(path, content, sync)
    local tmp = path .. ".tmp"
    local f, err = io.open(tmp, "wb")
    if not f then return false, err end
    local ok, werr = f:write(content)
    if ok and sync then sync(f) end
    local cok = f:close()
    if not ok or not cok then
        os.remove(tmp)
        return false, werr or "write failed"
    end
    return os.rename(tmp, path)
end

local function append(path, content, sync)
    local f, err = io.open(path, "ab")
    if not f then return false, err end
    local ok, werr = f:write(content)
    if ok and sync then sync(f) end
    local cok = f:close()
    if not ok or not cok then return false, werr or "write failed" end
    return true
end

-- ---------- cards ----------

-- store: one card per line, the source of truth. export: the same lines under
-- Anki's headers, the file the reader copies; it can be rebuilt at any time.
local Cards = {}
Cards.__index = Cards

local function card_id(line)
    return line:match("^(uavocab%-ko%-[^\t]+)\t[^\t]*\t[^\t]*\t[^\t]*$")
end

function Cards.new(o)
    return setmetatable(o, Cards)
end

-- Reads the ids once. A line cut short by a power loss is dropped.
function Cards:load()
    if self.ids then return true end
    local text = read(self.store)
    if not text then
        if size(self.store) then return false end
        text = ""
    end
    local ids, order, lines, damaged = {}, {}, {}, false
    for line, newline in text:gmatch("([^\n]*)(\n?)") do
        if line ~= "" then
            local id = card_id(line)
            if id and newline == "\n" and not ids[id] then
                ids[id] = true
                order[#order + 1] = id
                lines[#lines + 1] = line .. "\n"
            else
                damaged = true
            end
        end
    end
    if damaged then
        local ok = replace(self.store, table.concat(lines), self.sync)
        if not ok then return false end
    end
    self.ids, self.order = ids, order
    return true
end

function Cards:count()
    if not self:load() then return 0 end
    return #self.order
end

-- Rewrites the export when it is not exactly the headers plus the store.
function Cards:repair()
    if not self:load() then return false, "cannot read the saved cards" end
    local header = Core.tsv({})
    if size(self.export) == #header + (size(self.store) or 0) then return true end
    return replace(self.export, header .. (read(self.store) or ""))
end

local function rewrite(self, content)
    local ok, err = replace(self.store, content, self.sync)
    if not ok then return false, err end
    return replace(self.export, Core.tsv({}) .. content)
end

-- Returns true and "added", "updated" or "unchanged"; or false and why.
function Cards:put(card)
    if not self:load() then return false, "cannot read the saved cards" end
    local line = Core.tsvLine(card) .. "\n"
    if not self.ids[card.id] then
        -- the export is checked before the store grows, then both get one line
        local ok, err = self:repair()
        if not ok then return false, err end
        ok, err = append(self.store, line, self.sync)
        if not ok then
            self.ids = nil -- a partial line may be there: read again next time
            return false, err
        end
        self.ids[card.id] = true
        self.order[#self.order + 1] = card.id
        ok, err = append(self.export, line)
        if not ok then return false, err end
        return true, "added"
    end
    local text = read(self.store)
    if not text then return false, "cannot read the saved cards" end
    local prefix = card.id .. "\t"
    local from = 1
    if text:sub(1, #prefix) ~= prefix then
        local at = text:find("\n" .. prefix, 1, true)
        if not at then return false, "cannot find the saved card" end
        from = at + 1
    end
    local to = text:find("\n", from, true)
    if text:sub(from, to) == line then
        local ok, err = self:repair()
        if not ok then return false, err end
        return true, "unchanged"
    end
    local ok, err = rewrite(self, text:sub(1, from - 1) .. line .. text:sub(to + 1))
    if not ok then return false, err end
    return true, "updated"
end

function Cards:removeLast()
    if not self:load() or #self.order == 0 then return false, "no saved card" end
    local text = read(self.store)
    if not text then return false, "cannot read the saved cards" end
    local kept = text:sub(1, -2):match("^(.*\n)") or ""
    local ok, err = rewrite(self, kept)
    if not ok then
        self.ids = nil
        return false, err
    end
    self.ids[table.remove(self.order)] = nil
    return true
end

-- ---------- looked-up words ----------

-- One line per word: key, time, encoded entries. Losing it costs one request,
-- so nothing here is synced to disk. path is nil in memory-only use.
local Cache = {}
Cache.__index = Cache

Cache.MAX = 2000
Cache.SLACK = 200
-- A word the list does not have may arrive in a later release.
Cache.UNLISTED_SECONDS = 30 * 24 * 3600

function Cache.new(o)
    return setmetatable(o or {}, Cache)
end

function Cache:load()
    if self.map then return end
    local map, order = {}, {}
    local text = self.path and read(self.path) or ""
    for line in text:gmatch("([^\n]*)\n") do
        local key, at, body = line:match("^([^\t]+)\t(%d+)\t([^\t]+)$")
        if key then
            if not map[key] then order[#order + 1] = key end
            map[key] = { at = tonumber(at), body = body }
        end
    end
    self.map, self.order, self.lines = map, order, #order
    -- a torn last line would swallow the next one
    if text ~= "" and text:sub(-1) ~= "\n" then self:compact() end
end

local function record(key, item)
    return key .. "\t" .. item.at .. "\t" .. item.body .. "\n"
end

function Cache:compact()
    while #self.order > self.MAX do
        self.map[table.remove(self.order, 1)] = nil
    end
    if self.path then
        local out = {}
        for _, key in ipairs(self.order) do out[#out + 1] = record(key, self.map[key]) end
        replace(self.path, table.concat(out))
    end
    self.lines = #self.order
end

function Cache:get(key, now)
    self:load()
    local item = self.map[key]
    if not item then return nil end
    if item.entries == nil then
        local ok, entries = pcall(self.decode, item.body)
        item.entries = ok and type(entries) == "table" and entries or false
    end
    if not item.entries then return nil end
    if #item.entries == 0 and now - item.at > self.UNLISTED_SECONDS then return nil end
    return item.entries
end

function Cache:put(key, entries, now)
    self:load()
    local ok, body = pcall(self.encode, entries)
    if not ok or type(body) ~= "string" or body:find("[\t\n]") then return end
    if not self.map[key] then self.order[#self.order + 1] = key end
    local item = { at = now, body = body, entries = entries }
    self.map[key] = item
    self.lines = self.lines + 1
    if #self.order > self.MAX or self.lines > self.MAX + self.SLACK then
        -- drop a tenth at once, so this does not happen on every word
        while #self.order > self.MAX - self.SLACK do
            self.map[table.remove(self.order, 1)] = nil
        end
        self:compact()
    elseif self.path then
        append(self.path, record(key, item))
    end
end

return { Cards = Cards, Cache = Cache }
