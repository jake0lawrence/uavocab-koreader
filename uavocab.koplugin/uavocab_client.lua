-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Jake Lawrence
-- The one network call, and what its failures mean. The transport and the
-- JSON decoder are handed in, so the tests run without a network.

local Core = require("uavocab_core")
local Cache = require("uavocab_store").Cache

local Client = {}
Client.__index = Client

Client.ENDPOINT = "https://uavocab.org/api/uk/lookup?q="

-- o.fetch(url) -> code (number, or a string on a network error), body, retry_after
-- o.decode(body) -> table
-- o.now() -> seconds
-- o.cache = a uavocab_store Cache; without one, words are kept in memory
function Client.new(o)
    o.cache = o.cache or Cache.new{ encode = function() return "-" end }
    o.blocked_until = 0
    return setmetatable(o, Client)
end

function Client:cached(word)
    return self.cache:get(Core.wordKey(word), self.now())
end

-- Returns { ok = true, entries } (entries may be empty: an unlisted word), or
-- { ok = false, reason, wait }. reason is one of "not_a_word", "rate_limited",
-- "offline", "slow", "server", "bad_answer", "cancelled".
function Client:lookup(raw)
    local word = Core.cleanWord(raw)
    if not word then return { ok = false, reason = "not_a_word" } end
    local hit = self:cached(word)
    if hit then return { ok = true, entries = hit, word = word, cached = true } end

    local now = self.now()
    if now < self.blocked_until then
        return { ok = false, reason = "rate_limited", wait = math.ceil(self.blocked_until - now), word = word }
    end

    local code, body, retry_after = self.fetch(self.ENDPOINT .. Core.urlEncode(word))
    if code == nil then return { ok = false, reason = "cancelled", word = word } end
    if type(code) == "string" then
        local slow = code:find("timeout") or code:find("wantread") or code:find("wantwrite")
        return { ok = false, reason = slow and "slow" or "offline", word = word }
    end
    if code == 429 then
        local wait = math.min(math.max(tonumber(retry_after) or 60, 1), 3600)
        self.blocked_until = now + wait
        return { ok = false, reason = "rate_limited", wait = wait, word = word }
    end
    if code ~= 200 then return { ok = false, reason = "server", code = code, word = word } end

    local ok, data = pcall(self.decode, body)
    local entries = ok and Core.parseAnswer(data)
    if not entries then return { ok = false, reason = "bad_answer", word = word } end
    entries = Core.compact(entries)
    self.cache:put(Core.wordKey(word), entries, self.now())
    return { ok = true, entries = entries, word = word }
end

local MESSAGES = {
    offline = "Could not reach uavocab.org.",
    slow = "uavocab.org took too long to answer.",
    server = "uavocab.org answered with an error.",
    bad_answer = "The answer from uavocab.org could not be read.",
    not_a_word = "Select one Ukrainian word.",
}

function Client.message(result)
    if result.reason == "rate_limited" then
        return string.format("Too many lookups for now. Try again in %d seconds.", result.wait or 60)
    end
    return MESSAGES[result.reason] or MESSAGES.server
end

return Client
