-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Jake Lawrence
local _ = require("gettext")
return {
    fullname = _("UA Vocab"),
    version = "0.2.0",
    description = _([[Look up a Ukrainian word (stress, level, short gloss) and save it with its sentence to a file Anki can import. Only the word is sent to uavocab.org.]]),
}
