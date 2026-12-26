# UA Vocab for KOReader

Hold a Ukrainian word while you read. See its headword, stress, level and a
short gloss, and save it with its sentence to a file Anki can import. Lookups
come from [uavocab.org](https://uavocab.org), a free Ukrainian vocabulary site.

**Early release: it has not been run on a physical e-reader.** It was run in
desktop builds of KOReader (see "What was tested"). If you try it on a reader,
please [say how it went](https://github.com/jake0lawrence/uavocab-koreader/issues),
with the model and the KOReader version, whether it worked or not.

## Install

You need KOReader on your reader. It was run with KOReader 2026.07.1 and
2026.07.2 (desktop builds).

1. Download `uavocab.koplugin.zip` from the
   [latest release](https://github.com/jake0lawrence/uavocab-koreader/releases/latest)
   and unzip it.
2. Connect the reader to your computer with a USB cable.
3. Copy the whole `uavocab.koplugin` folder into KOReader's `plugins` folder:
   - Kindle: `koreader/plugins/`
   - Kobo: `.adds/koreader/plugins/`
   - PocketBook: `applications/koreader/plugins/`
4. Eject, then restart KOReader.

To update, do the same with the newer release and replace the folder. Your
saved words are kept outside it.

To remove it, delete that folder. To remove your saved words too, delete
`koreader/uavocab/` and `koreader/settings/uavocab*`.

## Use

- **Hold a word.** The dictionary popup opens as usual, with a **UA Vocab**
  button under it (no dictionary needs to be installed). Tap it.
- **Save** adds a card: the sentence on the front with your word in bold; the
  stressed headword, part of speech, level and gloss on the back. It closes the
  dictionary popup too; **Close** leaves the popup where it was.
- To skip the **Save** tap, turn on **Search menu > UA Vocab > Save every listed
  word as it is shown**. With the hold setting below, one hold makes a card.
- A word you have looked up before is answered from the reader itself, with no
  connection.
- If you would rather skip the dictionary popup, turn on **Search menu >
  UA Vocab > Hold a Ukrainian word to open UA Vocab**.
- **No connection, a slow one, or too many lookups:** choose **Keep for
  later**. When you are online, use **Look up waiting words**.
- A word that is not in the 12,000-word list can still be saved; write your own
  gloss in Anki.

## Get the cards into Anki

The file is `koreader/uavocab/uavocab-koreader.tsv` (on Kobo,
`.adds/koreader/uavocab/`). Copy it to your computer and choose **File >
Import** in Anki 2.1.55 or later. The file names the note type (Basic), the
deck (`UA Vocab::From books`) and a fixed id per word, so importing a newer
copy updates notes instead of duplicating them. Anki replaces a note's text
with the file's, so edits you made in Anki to a word you save again are lost.

## Privacy

- The only thing sent is the single word you look up, to
  `https://uavocab.org/api/uk/lookup`. A selection that is not one word is not
  sent. The request names the plugin, not your device.
- The sentence and the book title are stored on your reader and never sent.
- uavocab.org does not log the word. Like any website, its hosting provider
  keeps ordinary request logs, which include the address requested (so the
  word) and your IP address.

## Licenses

The plugin is **AGPL-3.0-or-later** (`uavocab.koplugin/LICENSE`), the same
family of license as KOReader, which it runs inside.

The words on your cards keep their own licenses, and each card says which it
used:

| What | Source | License |
|---|---|---|
| Stress | uavocab.org stress column | CC BY-SA 4.0 |
| Rank | uavocab.org frequency list | CC BY 4.0 |
| Level | PULS, puls.peremova.org | CC BY-NC-SA 4.0 |
| Short gloss | uavocab.org Learn Ukrainian | CC BY-NC-SA 4.0 |
| Definitions | dmklinger/ukrainian, Daniel Klinger | CC BY-SA 3.0 |

Keep the cards for your own study, free of charge. The non-commercial terms
(levels, course glosses) and the share-alike terms (stress, definitions) differ,
so check them before passing a deck of these cards to anyone else.

## What was tested

- The pure logic under LuaJIT: `luajit spec/run.lua`.
- The plugin inside a real desktop KOReader, driven by touch gestures against
  the live lookup: the official Linux release 2026.07.1 (EPUB, PDF, offline,
  tap to cancel) and the macOS build 2026.07.2 (EPUB):
  `spec/emulator/run.sh <KOReader's koreader directory> <output directory>`.
- The resulting file imported with Anki 25.9.5's own library.

**Not tested:** any physical e-reader. So these are unknown there: the popup
button, lookups over the reader's Wi-Fi, **Connect now** with Wi-Fi off, how the
screens read on e-ink, the file over USB into Anki, restart, sleep and power
loss during a save. DjVu books were not run at all.
KOReader releases older than 2026.07 use a second way of adding the popup
button, checked against the 2025.10 source and never run.

## Help

One person maintains this, as time allows. Reports go to
[Issues](https://github.com/jake0lawrence/uavocab-koreader/issues). Do not put a
book's text in a report beyond the word and sentence needed to show the problem.
