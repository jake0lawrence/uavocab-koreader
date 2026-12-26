-- Tests for the plugin's pure logic. From packages/koreader-plugin:
--   luajit spec/run.lua
-- The sample definitions follow dmklinger/ukrainian (CC BY-SA 3.0).
package.path = "uavocab.koplugin/?.lua;" .. package.path
local Core = require("uavocab_core")
local Client = require("uavocab_client")
local Store = require("uavocab_store")

local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1
    else failed = failed + 1; print("FAIL " .. name .. "\n  " .. tostring(err)) end
end
local function eq(a, b, what)
    if a ~= b then error((what or "value") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end
local function has(s, part)
    if not s:find(part, 1, true) then error("missing " .. part .. " in: " .. s, 2) end
end

test("apostrophe glyphs fold to the list's one", function()
    for _, a in ipairs({ "'", "’", "ʼ", "`", "‘", "′", "´", "＇", "ʹ" }) do
        eq(Core.cleanWord("п" .. a .. "ять"), "п’ять", a)
    end
end)

test("stress marks, soft hyphens and zero width marks are dropped", function()
    eq(Core.cleanWord("опера\204\129ція"), "операція")
    eq(Core.cleanWord("опе\194\173ра\226\128\139ція"), "операція")
end)

test("punctuation around the word is trimmed", function()
    eq(Core.cleanWord("«Замок»,"), "Замок")
    eq(Core.cleanWord("— що?!… "), "що")
    eq(Core.cleanWord("’місто’"), "місто")
    eq(Core.cleanWord("будь-який"), "будь-який")
end)

test("Latin look-alikes inside a Cyrillic word are repaired", function()
    eq(Core.cleanWord("мiсто"), "місто")
    eq(Core.cleanWord("Kиїв"), "Київ")
end)

test("only one word ever leaves the device", function()
    for _, bad in ipairs({ "два слова", "Він прийшов додому.", "а,б", "рік2", "", "   ", "word", "—",
                           string.rep("а", 41), "місто\nзамок" }) do
        eq(Core.cleanWord(bad), nil, bad)
    end
end)

test("lower case and URL encoding", function()
    eq(Core.lower("ЇЖАК Ґава ЄВШАН ABC"), "їжак ґава євшан abc")
    eq(Core.urlEncode("що"), "%D1%89%D0%BE")
end)

local function sentence(prev, word, nxt)
    local s = Core.sentence(prev, word, nxt)
    return s.before .. "[" .. s.word .. "]" .. s.after
end

test("the sentence stops at its own ends", function()
    eq(sentence("Перше речення. Він побачив старий ", "замок", " на горі. Потім пішов."),
        "Він побачив старий [замок] на горі.")
    eq(sentence("", "Замок", " стояв на горі! Далі."), "[Замок] стояв на горі!")
    eq(sentence("Кінець. ", "Замок", " стояв"), "[Замок] стояв")
end)

test("a word attached to punctuation keeps its spacing", function()
    eq(sentence("Це ", "замок", ", а це ні."), "Це [замок], а це ні.")
    eq(sentence("Він сказав «", "так", "» і пішов."), "Він сказав «[так]» і пішов.")
end)

test("dialogue, initials and short forms do not cut the sentence", function()
    eq(sentence("Далі. «Ти куди?» — спитав ", "батько", ". Я мовчав."),
        "«Ти куди?» — спитав [батько].")
    eq(sentence("Читав М. ", "Коцюбинського", " і ст. 5 закону."), "Читав М. [Коцюбинського] і ст. 5 закону.")
end)

test("a paragraph break ends a sentence", function()
    eq(sentence("Розділ 1\nВін ", "прийшов", " додому\nДругий абзац."), "Він [прийшов] додому")
end)

test("a very long sentence is cut at word boundaries", function()
    local long = string.rep("слово ", 100)
    local s = Core.sentence(long, "замок", " " .. long)
    assert(Core.length(s.before .. s.word .. s.after) <= Core.MAX_SENTENCE_LETTERS + 4)
    has(s.before, "…слово")
    has(s.after, "слово…")
end)

-- the exact splits KOReader produced for these words
local function joined(prev, word, nxt)
    local p, w, n = Core.rejoin(prev, word, nxt)
    return p .. "[" .. w .. "]" .. n
end

test("an apostrophe word selected in halves is put back together", function()
    eq(joined("Мені було ", "п", "'ять років."), "Мені було [п'ять] років.")
    eq(joined("Мені було п'", "ять", " років."), "Мені було [п'ять] років.")
    eq(joined("Їй було ", "п", "’ять років."), "Їй було [п’ять] років.")
    eq(joined("Їй було ", "п’", "ять років."), "Їй було [п’ять] років.")
end)

test("a hyphenated word selected in halves is put back together", function()
    eq(joined("Я мовчав. ", "Будь", "-який українець"), "Я мовчав. [Будь-який] українець")
    eq(joined("Я мовчав. Будь-", "який", " українець"), "Я мовчав. [Будь-який] українець")
end)

test("punctuation selected with the word goes back into the sentence", function()
    local p, w, n = Core.rejoin("Лікарі почали операцію ", "вночі.", "«Ти куди?» — спитав батько.")
    eq(w, "вночі")
    eq(sentence(p, w, n), "Лікарі почали операцію [вночі].")
    eq(sentence("", "Київ", ".Потім він пішов."), "[Київ].")
end)

test("quotes and dashes do not glue words together", function()
    eq(joined("він сказав ‘", "так", "’ і пішов"), "він сказав ‘[так]’ і пішов")
    eq(joined("слово'", "за", " слово"), "слово'[за] слово")
    eq(joined("Київ — ", "місто", " - столиця"), "Київ — [місто] - столиця")
end)

-- shapes as the API returns them
local castle = {
    rank = 1917, lemma = "замок", pos = "NOUN", level = "A2", gloss = "castle",
    stress = { form = "за́мок", variants = { "за́мок", "замо́к" }, status = "homograph" },
    dictionary = {
        { head = "за́мок", pos = "noun", defs = { "castle (fortified building)" } },
        { head = "замо́к", pos = "noun", defs = { "lock (something used for fastening)" } },
    },
}
local operation = {
    rank = 435, lemma = "операція", pos = "NOUN", level = "B1", gloss = "operation",
    stress = { form = "опера́ція", variants = {}, status = "dictionary" },
    dictionary = { { head = "опера́ція", pos = "noun", defs = { "operation", "surgery" } } },
}

test("JSON null in any shape is ignored", function()
    local nulls = { function() end, newproxy and newproxy() or function() end }
    for _, null in ipairs(nulls) do
        local e = Core.parseAnswer({ entries = { { rank = 1, lemma = "х", level = null, gloss = null,
            stress = { form = null, variants = null }, dictionary = null } } })[1]
        eq(e.level, nil); eq(e.gloss, nil); eq(e.stress, "х")
    end
    eq(Core.parseAnswer({ error = "x" }), nil)
    eq(Core.parseAnswer("<html>"), nil)
end)

test("a homograph shows both stresses and both senses", function()
    local text = Core.screenText("замок", Core.parseAnswer({ entries = { castle } }))
    has(text, "за́мок")
    has(text, "also замо́к")
    has(text, "A2")
    has(text, "lock (something used for fastening)")
end)

test("a card: sentence on the front, stress and credit on the back", function()
    local card = Core.card({ word = "операцію", entries = Core.parseAnswer({ entries = { operation } }),
        sentence = Core.sentence("Почали ", "операцію", " вночі."), book = "Книга <1>" })
    eq(card.id, "uavocab-ko-r435")
    eq(card.front, "<span lang=\"uk\">Почали <b>операцію</b> вночі.</span>")
    has(card.back, "опера́ція"); has(card.back, "B1"); has(card.back, "operation")
    has(card.back, "PULS, puls.peremova.org (CC BY-NC-SA 4.0)")
    has(card.back, "Gloss: uavocab.org")
    has(card.back, "not for sale")
    has(card.back, "Книга &lt;1&gt;")
    assert(not card.back:find("dmklinger", 1, true), "credits a source it did not use")
    eq(card.tags, "uavocab koreader uavocab::B1")
end)

test("dictionary text on a card carries its own license", function()
    local e = Core.parseAnswer({ entries = { castle } })
    has(Core.card({ word = "замок", entries = e }).back, "dmklinger/ukrainian, Daniel Klinger (CC BY-SA 3.0)")
end)

test("an unlisted word still makes a card, with no level or credit claimed", function()
    local card = Core.card({ word = "Мавка", entries = {} })
    has(card.id, "uavocab-ko-w-")
    eq(Core.cardId("мавка", {}), card.id)
    assert(not card.back:find("PULS", 1, true))
    has(card.tags, "uavocab::unlisted")
end)

test("the TSV cannot be broken by book text", function()
    local card = Core.card({ word = "так", entries = {},
        sentence = { before = "a\tb\n\"<i>\" ", word = "так", after = "" } })
    local file = Core.tsv({ card })
    local _, tabs = file:match("\nuavocab[^\n]*"):gsub("\t", "")
    eq(tabs, 3)
    has(file, "#separator:tab\n#html:true\n#guid column:1\n#notetype:Basic\n#deck:UA Vocab::From books\n#tags column:4\n")
    assert(not file:find("\"<i>", 1, true))
end)

local function client(responses, clock)
    local calls = {}
    local c = Client.new{
        now = function() return clock and clock.t or 0 end,
        decode = function(body) if body == "bad" then error("parse") end return body end,
        fetch = function(url)
            calls[#calls + 1] = url
            local r = table.remove(responses, 1)
            return r[1], r[2], r[3]
        end,
    }
    return c, calls
end

test("the request carries the word and nothing else", function()
    local c, calls = client({ { 200, { entries = { operation } } } })
    local r = c:lookup("«опера\204\129цію»,")
    eq(r.ok, true)
    eq(calls[1], Client.ENDPOINT .. Core.urlEncode("операцію"))
    local none = c:lookup("два слова")
    eq(none.reason, "not_a_word"); eq(#calls, 1)
end)

test("a repeated word is answered from the cache, in any case", function()
    local c, calls = client({ { 200, { entries = { operation } } } })
    c:lookup("Операція")
    eq(c:lookup("операція").cached, true)
    eq(#calls, 1)
end)

test("an unlisted word is remembered for a month, then asked again", function()
    local clock = { t = 1000 }
    local c, calls = client({ { 200, { entries = {} } }, { 200, { entries = {} } } }, clock)
    eq(#c:lookup("мавка").entries, 0)
    eq(c:lookup("мавка").cached, true)
    clock.t = clock.t + 31 * 24 * 3600
    eq(c:lookup("мавка").cached, nil)
    eq(#calls, 2)
end)

test("rate limit: honors Retry-After and asks nothing meanwhile", function()
    local clock = { t = 100 }
    local c, calls = client({ { 429, "", "30" }, { 200, { entries = { operation } } } }, clock)
    local r = c:lookup("операція")
    eq(r.reason, "rate_limited"); eq(r.wait, 30)
    clock.t = 110
    eq(c:lookup("замок").wait, 20); eq(#calls, 1)
    clock.t = 131
    eq(c:lookup("операція").ok, true)
end)

test("offline, slow, server error, bad body and cancel are told apart", function()
    local c = client({ { "host or service not provided" }, { "sink timeout" }, { "wantread" }, { 502, "" }, { 200, "bad" }, {} })
    for _, want in ipairs({ "offline", "slow", "slow", "server", "bad_answer", "cancelled" }) do
        eq(c:lookup("замок").reason, want)
    end
    has(Client.message({ reason = "rate_limited", wait = 5 }), "5 seconds")
end)

-- ---------- the files ----------

local TMP = os.tmpname()
os.remove(TMP)

local function slurp(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end
local function spit(path, s, mode)
    local f = assert(io.open(path, mode or "wb"))
    f:write(s)
    f:close()
end

local function files(name)
    local o = { store = TMP .. name .. ".store", export = TMP .. name .. ".tsv" }
    os.remove(o.store); os.remove(o.export)
    return o, function() return Store.Cards.new{ store = o.store, export = o.export } end
end

local function card(n, front)
    return { id = "uavocab-ko-r" .. n, front = front or ("f" .. n), back = "b", tags = "uavocab" }
end

test("a new card appends one line to both files", function()
    local o, open = files("add")
    local cards = open()
    eq(select(2, cards:put(card(1))), "added")
    local before = slurp(o.export)
    eq(select(2, cards:put(card(2))), "added")
    eq(slurp(o.export), before .. Core.tsvLine(card(2)) .. "\n")
    eq(slurp(o.export), Core.tsv({ card(1), card(2) }))
    eq(open():count(), 2)
end)

test("saving the same word again replaces its card, in place", function()
    local o, open = files("update")
    local cards = open()
    cards:put(card(1)); cards:put(card(10)); cards:put(card(2))
    eq(select(2, cards:put(card(10, "new"))), "updated")
    eq(select(2, cards:put(card(1, "first"))), "updated")
    eq(select(2, cards:put(card(1, "first"))), "unchanged")
    eq(cards:count(), 3)
    eq(slurp(o.export), Core.tsv({ card(1, "first"), card(10, "new"), card(2) }))
end)

test("the file for Anki is rebuilt if it was deleted or cut short", function()
    local o, open = files("repair")
    local cards = open()
    cards:put(card(1))
    os.remove(o.export)
    cards:put(card(2))
    eq(slurp(o.export), Core.tsv({ card(1), card(2) }))
    spit(o.export, "half a li", "ab")
    eq(open():repair(), true)
    eq(slurp(o.export), Core.tsv({ card(1), card(2) }))
end)

test("a line cut short by a power loss is dropped, and saving goes on", function()
    local o, open = files("torn")
    open():put(card(1))
    spit(o.store, "uavocab-ko-r2\tf2\tb", "ab")
    local cards = open()
    eq(cards:count(), 1)
    cards:put(card(3))
    eq(slurp(o.export), Core.tsv({ card(1), card(3) }))
end)

test("removing the last card, down to none", function()
    local o, open = files("remove")
    local cards = open()
    cards:put(card(1)); cards:put(card(2))
    eq(cards:removeLast(), true)
    eq(slurp(o.export), Core.tsv({ card(1) }))
    cards:removeLast()
    eq(cards:count(), 0); eq(slurp(o.export), Core.tsv({}))
    eq(cards:removeLast(), false)
end)

test("a file that cannot be written is reported", function()
    local cards = Store.Cards.new{ store = TMP .. "/no/such/store", export = TMP .. "/no/such/tsv" }
    eq(cards:put(card(1)), false)
end)

-- entries are stored by number here; KOReader hands in its JSON codec
local kept = {}
local function cache(path)
    return Store.Cache.new{
        path = path,
        encode = function(v) kept[#kept + 1] = v return tostring(#kept) end,
        decode = function(s) return assert(kept[tonumber(s)]) end,
    }
end

test("the cache survives a restart, and a torn or damaged line", function()
    local path = TMP .. ".cache"
    os.remove(path)
    cache(path):put("а", { { lemma = "а" } }, 5)
    eq(cache(path):get("а", 6)[1].lemma, "а")
    spit(path, "junk\nб\t5\t999999\nв\t5\t", "ab")
    local c = cache(path)
    eq(c:get("а", 6)[1].lemma, "а")
    eq(c:get("б", 6), nil)
    c:put("г", { { lemma = "г" } }, 7)
    eq(cache(path):get("г", 8)[1].lemma, "г")
end)

test("the cache stays bounded, and keeps the newest words", function()
    local path = TMP .. ".bounded"
    os.remove(path)
    local c = cache(path)
    c.MAX, c.SLACK = 10, 2
    for i = 1, 100 do c:put("w" .. i, { { lemma = "x" } }, i) end
    local lines = select(2, slurp(path):gsub("\n", ""))
    assert(lines <= 12, "file grew to " .. lines)
    local again = cache(path)
    eq(again:get("w1", 101), nil)
    assert(again:get("w100", 101))
end)

test("a remembered word still makes the same card and screen", function()
    for _, raw in ipairs({ castle, operation }) do
        local extra = {}
        for k, v in pairs(raw) do extra[k] = v end
        extra.dictionary = { raw.dictionary[1], raw.dictionary[2], { head = "x", pos = "verb", defs = { "a", "b", "c" } } }
        for _, gloss in ipairs({ raw.gloss, false }) do
            extra.gloss = gloss or nil
            local e = Core.parseAnswer({ entries = { extra } })
            local small = Core.compact(e)
            eq(Core.screenText("w", small), Core.screenText("w", e))
            eq(Core.card({ word = "w", entries = small }).back, Core.card({ word = "w", entries = e }).back)
        end
    end
end)

test("each sense of a homograph has its own line, under a marked headword", function()
    local text = Core.screenText("замок", Core.parseAnswer({ entries = { castle } }), function(s) return "*" .. s .. "*" end)
    has(text, "*за́мок*\n")
    has(text, "\nзамо́к: lock")
end)

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
