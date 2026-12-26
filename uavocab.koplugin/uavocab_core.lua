-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Jake Lawrence
-- Pure logic for the UA Vocab plugin: no KOReader modules, so it runs under
-- plain LuaJIT in the tests (spec/core_spec.lua).

local Core = {}

Core.MAX_WORD_LETTERS = 40
Core.MAX_SENTENCE_LETTERS = 300

local UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"

local function chars(s)
    local out = {}
    for c in s:gmatch(UTF8_CHAR) do out[#out + 1] = c end
    return out
end

local function codepoint(c)
    local b1, b2, b3, b4 = c:byte(1, 4)
    if b1 < 128 then return b1 end
    if b1 < 224 then return (b1 % 32) * 64 + (b2 % 64) end
    if b1 < 240 then return (b1 % 16) * 4096 + (b2 % 64) * 64 + (b3 % 64) end
    return (b1 % 8) * 262144 + (b2 % 64) * 4096 + (b3 % 64) * 64 + (b4 % 64)
end

local function utf8_from(cp)
    if cp < 128 then return string.char(cp) end
    if cp < 2048 then
        return string.char(192 + math.floor(cp / 64), 128 + cp % 64)
    end
    return string.char(224 + math.floor(cp / 4096), 128 + math.floor(cp / 64) % 64, 128 + cp % 64)
end

function Core.length(s)
    local n = 0
    for _ in s:gmatch(UTF8_CHAR) do n = n + 1 end
    return n
end

local function is_cyrillic(cp)
    return cp >= 0x0400 and cp <= 0x04FF and not (cp >= 0x0482 and cp <= 0x0489)
end

function Core.hasCyrillic(s)
    for c in tostring(s or ""):gmatch(UTF8_CHAR) do
        if is_cyrillic(codepoint(c)) then return true end
    end
    return false
end

function Core.lower(s)
    local out = {}
    for c in s:gmatch(UTF8_CHAR) do
        local cp = codepoint(c)
        if cp >= 65 and cp <= 90 then cp = cp + 32
        elseif cp >= 0x0410 and cp <= 0x042F then cp = cp + 32
        elseif cp >= 0x0400 and cp <= 0x040F then cp = cp + 80
        elseif cp == 0x0490 then cp = 0x0491
        end
        out[#out + 1] = utf8_from(cp)
    end
    return table.concat(out)
end

-- Every glyph books use for the Ukrainian apostrophe.
local APOSTROPHES = {
    ["'"] = true, ["`"] = true, ["\226\128\152"] = true, ["\226\128\153"] = true,
    ["\202\188"] = true, ["\202\185"] = true, ["\226\128\178"] = true,
    ["\194\180"] = true, ["\239\188\135"] = true,
}
local APOSTROPHE = "\226\128\153" -- U+2019, the list's own glyph

-- Stress marks and invisible characters that must not reach the server.
local DROP = {
    [0x00AD] = true, [0x0300] = true, [0x0301] = true, [0x200B] = true,
    [0x200C] = true, [0x200D] = true, [0x2060] = true, [0xFEFF] = true,
}

-- Latin letters that look like Cyrillic ones; scanned books mix them in.
local HOMOGLYPHS = {
    a = "а", c = "с", e = "е", i = "і", o = "о", p = "р", x = "х", y = "у",
    A = "А", B = "В", C = "С", E = "Е", H = "Н", I = "І", K = "К", M = "М",
    O = "О", P = "Р", T = "Т", X = "Х", ["ï"] = "ї",
}

local EDGE = {
    ["."] = true, [","] = true, [";"] = true, [":"] = true, ["!"] = true,
    ["?"] = true, ["\""] = true, ["("] = true, [")"] = true, ["["] = true,
    ["]"] = true, ["{"] = true, ["}"] = true, ["<"] = true, [">"] = true,
    ["-"] = true, ["*"] = true, ["/"] = true, [" "] = true, ["\t"] = true,
    ["\n"] = true, ["\r"] = true, ["\194\160"] = true, ["«"] = true, ["»"] = true,
    ["„"] = true, ["“"] = true, ["”"] = true, ["…"] = true, ["—"] = true,
    ["–"] = true, ["‐"] = true, ["·"] = true,
}

-- Turn a selection into the one word to send, or nil and a reason.
-- This is the privacy gate: nothing with a space, a digit or punctuation
-- inside it, and nothing longer than a word, ever leaves the device.
function Core.cleanWord(raw)
    local list = {}
    for c in tostring(raw or ""):gmatch(UTF8_CHAR) do
        local cp = codepoint(c)
        if not DROP[cp] then
            if APOSTROPHES[c] then c = APOSTROPHE end
            if cp == 0x2010 or cp == 0x2011 then c = "-" end
            list[#list + 1] = c
        end
    end
    local first, last = 1, #list
    while first <= last and (EDGE[list[first]] or list[first] == APOSTROPHE) do first = first + 1 end
    while last >= first and (EDGE[list[last]] or list[last] == APOSTROPHE) do last = last - 1 end
    if first > last then return nil, "empty" end

    local cyrillic = false
    for i = first, last do
        if is_cyrillic(codepoint(list[i])) then cyrillic = true break end
    end
    if not cyrillic then return nil, "not_ukrainian" end

    local out = {}
    for i = first, last do
        local c = HOMOGLYPHS[list[i]] or list[i]
        if not (is_cyrillic(codepoint(c)) or c == APOSTROPHE or c == "-") then
            return nil, "not_one_word"
        end
        out[#out + 1] = c
    end
    if #out > Core.MAX_WORD_LETTERS then return nil, "too_long" end
    return table.concat(out)
end

function Core.wordKey(word)
    return Core.lower(word)
end

function Core.urlEncode(s)
    return (s:gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", c:byte()) end))
end

-- ---------- the sentence around the word ----------

local TERMINATORS = { ["."] = true, ["!"] = true, ["?"] = true, ["…"] = true }
local CLOSERS = { ["»"] = true, ["\""] = true, ["”"] = true, ["“"] = true, [")"] = true, ["'"] = true, ["’"] = true }
local DASHES = { ["—"] = true, ["–"] = true, ["-"] = true }
local SPACES = { [" "] = true, ["\t"] = true, ["\194\160"] = true, ["\n"] = true, ["\r"] = true }
-- Short forms whose period does not end a sentence.
local ABBREVIATIONS = {
    ["т"] = true, ["ст"] = true, ["див"] = true, ["напр"] = true, ["проф"] = true,
    ["ім"] = true, ["св"] = true, ["вул"] = true, ["рр"] = true, ["пор"] = true,
    ["тис"] = true, ["млн"] = true, ["грн"] = true, ["та ін"] = true,
}

local function is_letter(c)
    if not c then return false end
    return c:match("^%a$") ~= nil or is_cyrillic(codepoint(c))
end

local function is_lower_letter(c)
    return is_letter(c) and Core.lower(c) == c
end

-- Is list[i] (a terminator) really the end of a sentence? Returns the index of
-- the last character belonging to that sentence, or nil.
local function sentence_end(list, i)
    local j = i
    while list[j + 1] and (TERMINATORS[list[j + 1]] or CLOSERS[list[j + 1]]) do j = j + 1 end
    local nxt = list[j + 1]
    -- Where two paragraphs meet, the text can arrive with no space between.
    if nxt and not SPACES[nxt] and not (nxt == "«" or nxt == "„" or DASHES[nxt]
            or (is_letter(nxt) and not is_lower_letter(nxt))) then
        return nil
    end
    local k = j + 1
    while list[k] and (SPACES[list[k]] or DASHES[list[k]] or list[k] == "«" or list[k] == "„") do k = k + 1 end
    -- "«Ти куди?» — спитав він." and "т. д. тощо" carry on in lower case.
    if list[k] and is_lower_letter(list[k]) then return nil end
    if list[i] == "." then
        local b = i - 1
        local token = {}
        while b >= 1 and is_letter(list[b]) do
            table.insert(token, 1, list[b])
            b = b - 1
        end
        local t = table.concat(token)
        -- an initial ("М. Коцюбинський") or a known short form
        if #token == 1 and not is_lower_letter(token[1]) then return nil end
        if ABBREVIATIONS[Core.lower(t)] then return nil end
    end
    return j
end

local function collapse(s)
    s = s:gsub("\194\160", " "):gsub("\194\173", ""):gsub("%s+", " ")
    return (s:gsub("^ ", ""):gsub(" $", ""))
end

local function tail(s, n)
    local list = chars(s)
    if #list <= n then return s end
    local from = #list - n + 1
    while from <= #list and list[from - 1] ~= " " do from = from + 1 end
    return "…" .. table.concat(list, "", from)
end

local function head(s, n)
    local list = chars(s)
    if #list <= n then return s end
    local to = n
    while to > 0 and list[to + 1] ~= " " do to = to - 1 end
    return table.concat(list, "", 1, to) .. "…"
end

-- prev and next are the running text before and after the word, as KOReader's
-- getSelectedWordContext returns them. Returns { before, word, after }, each
-- trimmed to the sentence the word stands in.
function Core.sentence(prev, word, nxt)
    word = collapse(tostring(word or ""))
    -- A line break is a paragraph break, which also ends a sentence.
    prev = tostring(prev or ""):gsub(".*[\r\n]", "")
    nxt = tostring(nxt or ""):gsub("[\r\n].*", "")

    local list = chars(prev)
    -- the word itself is needed to judge the last terminator before it
    local probe = {}
    for i = 1, #list do probe[i] = list[i] end
    for _, c in ipairs(chars(word)) do probe[#probe + 1] = c end
    local start = 1
    for i = 1, #list do
        if TERMINATORS[list[i]] then
            local j = sentence_end(probe, i)
            if j and j + 1 > start then start = j + 1 end
        end
    end
    local before = table.concat(list, "", start)

    local after_list = chars(nxt)
    local stop = #after_list
    for i = 1, #after_list do
        if TERMINATORS[after_list[i]] then
            local j = sentence_end(after_list, i)
            if j then stop = j break end
        end
    end
    local after = table.concat(after_list, "", 1, stop)

    local lead = before:gsub("\194\160", " "):match("%s$") and " " or ""
    local trail = after:gsub("\194\160", " "):match("^%s") and " " or ""
    before, after = collapse(before), collapse(after)
    local room = math.max(Core.MAX_SENTENCE_LETTERS - Core.length(word), 40)
    local half = math.floor(room / 2)
    local b, a = Core.length(before), Core.length(after)
    if b + a > room then
        if b <= half then after = head(after, room - b)
        elseif a <= half then before = tail(before, room - a)
        else before, after = tail(before, half), head(after, half) end
    end
    if before ~= "" then before = before .. lead end
    if after ~= "" then after = trail .. after end
    return { before = before, word = word, after = after }
end

-- ---------- words the reader's engine cuts in two ----------

-- KOReader selects "п" or "ять" out of "п'ять", and "будь" or "який" out of
-- "будь-який". prev and nxt are the text touching the selection.
local IOTATED = { ["я"] = true, ["ю"] = true, ["є"] = true, ["ї"] = true }

-- Ukrainian writes the apostrophe only before я, ю, є and ї, which also keeps
-- a closing quotation mark from gluing two words together.
local function joins(mark, after)
    if not mark or not after or not is_letter(after) then return false end
    if mark == "-" then return true end
    return APOSTROPHES[mark] == true and IOTATED[Core.lower(after)] == true
end

local function letter_or_mark(c)
    return c ~= nil and (is_letter(c) or c == "\204\129" or c == "\194\173")
end

-- Returns prev, word, nxt with the missing halves moved into the word.
function Core.rejoin(prev, word, nxt)
    local p, w, n = chars(tostring(prev or "")), chars(tostring(word or "")), chars(tostring(nxt or ""))
    -- A selection can carry its punctuation ("вночі."); give it back to the text.
    while #w > 0 and EDGE[w[1]] and w[1] ~= "-" do p[#p + 1] = table.remove(w, 1) end
    while #w > 0 and EDGE[w[#w]] and w[#w] ~= "-" do table.insert(n, 1, table.remove(w)) end
    local function pull_back()
        repeat table.insert(w, 1, table.remove(p)) until not letter_or_mark(p[#p])
    end
    local function push_forward()
        repeat w[#w + 1] = table.remove(n, 1) until not letter_or_mark(n[1])
    end
    for _ = 1, 4 do
        if #w == 0 then break end
        if is_letter(p[#p - 1] or " ") and joins(p[#p], w[1]) then
            -- "п'" + [ять]
            table.insert(w, 1, table.remove(p))
            pull_back()
        elseif joins(w[#w], n[1]) then
            -- [п'] + "ять"
            push_forward()
        elseif is_letter(w[#w]) and joins(n[1], n[2]) then
            -- [п] + "'ять"
            w[#w + 1] = table.remove(n, 1)
            push_forward()
        else
            break
        end
    end
    return table.concat(p), table.concat(w), table.concat(n)
end

-- ---------- the server's answer ----------

local function str(v)
    if type(v) == "string" and v ~= "" then return v end
    return nil
end

local function num(v)
    if type(v) == "number" then return v end
    return nil
end

-- Keep only what the card and the screen use. JSON null arrives as a userdata
-- or a function depending on the decoder, so every field is type checked.
function Core.parseAnswer(data)
    if type(data) ~= "table" or type(data.entries) ~= "table" then return nil end
    local entries = {}
    for _, e in ipairs(data.entries) do
        if type(e) == "table" and str(e.lemma) then
            local st = type(e.stress) == "table" and e.stress or {}
            local variants = {}
            if type(st.variants) == "table" then
                for _, v in ipairs(st.variants) do
                    if str(v) then variants[#variants + 1] = v end
                end
            end
            local dictionary = {}
            if type(e.dictionary) == "table" then
                for _, d in ipairs(e.dictionary) do
                    if type(d) == "table" and type(d.defs) == "table" then
                        local defs = {}
                        for _, x in ipairs(d.defs) do
                            if str(x) then defs[#defs + 1] = x end
                        end
                        if #defs > 0 then
                            dictionary[#dictionary + 1] = { head = str(d.head), pos = str(d.pos), defs = defs }
                        end
                    end
                end
            end
            entries[#entries + 1] = {
                rank = num(e.rank),
                lemma = e.lemma,
                pos = str(e.pos),
                level = str(e.level),
                gloss = str(e.gloss),
                stress = str(st.form) or e.lemma,
                status = str(st.status),
                variants = variants,
                dictionary = dictionary,
            }
        end
    end
    return entries
end

local POS = {
    NOUN = "noun", VERB = "verb", ADJ = "adjective", ADV = "adverb", PRON = "pronoun",
    DET = "determiner", ADP = "preposition", CCONJ = "conjunction", SCONJ = "conjunction",
    PART = "particle", NUM = "numeral", INTJ = "interjection", PROPN = "proper noun",
    AUX = "auxiliary", X = "other", SYM = "symbol",
}

function Core.posLabel(pos)
    return POS[pos or ""] or (pos and pos:lower()) or ""
end

local function short(s, n)
    if Core.length(s) <= n then return s end
    return head(s, n)
end

-- The dictionary's definitions for this entry: those under the same part of
-- speech when there are any.
local function matching_heads(e)
    local label = Core.posLabel(e.pos)
    local same = {}
    for _, d in ipairs(e.dictionary) do
        if d.pos == label then same[#same + 1] = d end
    end
    if #same > 0 then return same end
    return e.dictionary
end

-- A short gloss as a list of senses, and the source it used. A homograph lists
-- each stressed head with its own sense, because one gloss would pick one for
-- the reader.
function Core.senses(e)
    if e.status ~= "homograph" and e.gloss then
        return { e.gloss }, "course"
    end
    local heads = matching_heads(e)
    local parts = {}
    if e.status == "homograph" then
        for i, d in ipairs(heads) do
            if i > 3 then break end
            parts[#parts + 1] = (d.head and (d.head .. ": ") or "") .. short(d.defs[1], 80)
        end
    elseif heads[1] then
        for i, x in ipairs(heads[1].defs) do
            if i > 2 then break end
            parts[#parts + 1] = short(x, 80)
        end
    end
    if #parts > 0 then return parts, "dictionary" end
    if e.gloss then return { e.gloss }, "course" end
    return nil, nil
end

function Core.gloss(e)
    local senses, source = Core.senses(e)
    return senses and table.concat(senses, "; "), source
end

-- Only what gloss() can show, so a remembered word stays small.
function Core.compact(entries)
    local out = {}
    for n, e in ipairs(entries) do
        local copy = {}
        for k, v in pairs(e) do copy[k] = v end
        local dictionary = {}
        if e.status == "homograph" or not e.gloss then
            for i, d in ipairs(matching_heads(e)) do
                if i > (e.status == "homograph" and 3 or 1) then break end
                dictionary[i] = { head = d.head, pos = d.pos, defs = { d.defs[1], e.status ~= "homograph" and d.defs[2] or nil } }
            end
        end
        copy.dictionary = dictionary
        out[n] = copy
    end
    return out
end

local function other_stresses(e)
    local out = {}
    for _, v in ipairs(e.variants) do
        if v ~= e.stress then out[#out + 1] = v end
    end
    return out
end

local function meta_line(e)
    local parts = {}
    local pos = Core.posLabel(e.pos)
    if pos ~= "" then parts[#parts + 1] = pos end
    parts[#parts + 1] = e.level or "no level"
    if e.rank then parts[#parts + 1] = "rank " .. e.rank end
    return table.concat(parts, " · ")
end

-- The text on the reader's screen. bold, when given, marks a headword.
function Core.screenText(word, entries, bold)
    if not entries or #entries == 0 then
        return word .. "\n\nNot in the 12,000-word list. You can still save it with its sentence."
    end
    local blocks = {}
    for _, e in ipairs(entries) do
        local lines = { bold and bold(e.stress) or e.stress, meta_line(e) }
        local others = other_stresses(e)
        if #others > 0 then lines[#lines + 1] = "also " .. table.concat(others, ", ") end
        for _, sense in ipairs(Core.senses(e) or {}) do lines[#lines + 1] = sense end
        blocks[#blocks + 1] = table.concat(lines, "\n")
    end
    return table.concat(blocks, "\n\n")
end

-- ---------- cards ----------

local function esc(s)
    s = tostring(s or ""):gsub("[\t\r\n]+", " ")
    s = s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub("\"", "&quot;")
    return s
end

local function hex(s)
    return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

-- One id per word: saving another form or a newer sentence updates the card
-- instead of adding one. The "ko" keeps it apart from uavocab.org's own decks.
function Core.cardId(word, entries)
    if entries and #entries > 0 then
        local ranks = {}
        for _, e in ipairs(entries) do
            if e.rank then ranks[#ranks + 1] = e.rank end
        end
        if #ranks > 0 then
            table.sort(ranks)
            return "uavocab-ko-r" .. table.concat(ranks, "-")
        end
    end
    return "uavocab-ko-w-" .. hex(Core.wordKey(word))
end

local function attribution(used, has_entries)
    local lines = {}
    if has_entries then
        lines[#lines + 1] = "Stress and rank: uavocab.org (stress CC BY-SA 4.0; list CC BY 4.0)."
    end
    if used.level then lines[#lines + 1] = "Level: PULS, puls.peremova.org (CC BY-NC-SA 4.0)." end
    if used.course then lines[#lines + 1] = "Gloss: uavocab.org Learn Ukrainian (CC BY-NC-SA 4.0)." end
    if used.dictionary then lines[#lines + 1] = "Definitions: dmklinger/ukrainian, Daniel Klinger (CC BY-SA 3.0)." end
    if #lines > 0 then lines[#lines + 1] = "For your own study; not for sale." end
    return table.concat(lines, " ")
end

-- save = { word, sentence = { before, word, after } or nil, entries, book or nil }
function Core.card(save)
    local entries = save.entries or {}
    local listed = #entries > 0
    local front
    local s = save.sentence
    if s and (s.before ~= "" or s.after ~= "") then
        front = "<span lang=\"uk\">" .. esc(s.before) .. "<b>" .. esc(s.word) .. "</b>" .. esc(s.after) .. "</span>"
    else
        front = "<span lang=\"uk\"><b>" .. esc(save.word) .. "</b></span>"
    end

    local used = {}
    local blocks = {}
    for _, e in ipairs(entries) do
        local lines = { "<span lang=\"uk\"><b>" .. esc(e.stress) .. "</b></span>", "<small>" .. esc(meta_line(e)) .. "</small>" }
        local others = other_stresses(e)
        if #others > 0 then lines[#lines + 1] = "<small>also " .. esc(table.concat(others, ", ")) .. "</small>" end
        local g, source = Core.gloss(e)
        if g then
            lines[#lines + 1] = esc(g)
            used[source] = true
        end
        if e.level then used.level = true end
        blocks[#blocks + 1] = table.concat(lines, "<br>")
    end
    if not listed then
        blocks[1] = "<span lang=\"uk\"><b>" .. esc(save.word) .. "</b></span><br><small>Not in the 12,000-word list. Add your own gloss.</small>"
    end
    local back = table.concat(blocks, "<br><br>")
    if save.book and save.book ~= "" then
        back = back .. "<br><br><small><i>" .. esc(save.book) .. "</i></small>"
    end
    local credit = attribution(used, listed)
    if credit ~= "" then back = back .. "<br><small>" .. esc(credit) .. "</small>" end

    local tags = { "uavocab", "koreader" }
    local seen = {}
    for _, e in ipairs(entries) do
        if e.level and not seen[e.level] then
            seen[e.level] = true
            tags[#tags + 1] = "uavocab::" .. e.level
        end
    end
    if not listed then tags[#tags + 1] = "uavocab::unlisted" end
    return { id = Core.cardId(save.word, entries), front = front, back = back, tags = table.concat(tags, " ") }
end

function Core.tsvLine(c)
    return table.concat({ c.id, c.front, c.back, c.tags }, "\t")
end

-- cards is an array in the order first saved.
function Core.tsv(cards)
    local out = {
        "#separator:tab",
        "#html:true",
        "#guid column:1",
        "#notetype:Basic",
        "#deck:UA Vocab::From books",
        "#tags column:4",
    }
    for _, c in ipairs(cards) do
        out[#out + 1] = Core.tsvLine(c)
    end
    return table.concat(out, "\n") .. "\n"
end

return Core
