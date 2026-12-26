#!/usr/bin/env python3
"""A tiny EPUB with the awkward cases: apostrophe glyphs, a homograph, stress
marks, a soft hyphen, dialogue and an unlisted name. Usage: make_book.py out.epub"""
import sys
import zipfile

PARAGRAPHS = [
    "Вранці ми пішли в місто. Він побачив старий замок на горі. Потім повернувся.",
    "Мені було п'ять років. Їй було п’ять років.",
    "Лікарі почали опера\u0301цію вночі.",
    "«Ти куди?» — спитав батько. Я мовчав.",
    "Будь-який українець це знає. Це пів-яблука.",
    "Уночі прийшла Квазімодорівна.",
    "Це була справжня біб\u00adліотека.",
]

XHTML = ('<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml" xml:lang="uk">'
         '<head><title>t</title></head><body>%s</body></html>' % "".join("<p>%s</p>" % p for p in PARAGRAPHS))
OPF = ('<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="i">'
       '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Пробна книжка</dc:title>'
       '<dc:language>uk</dc:language><dc:identifier id="i">probe</dc:identifier></metadata>'
       '<manifest><item id="c" href="c.xhtml" media-type="application/xhtml+xml"/></manifest>'
       '<spine><itemref idref="c"/></spine></package>')
CONTAINER = ('<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
             '<rootfiles><rootfile full-path="c.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')

with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("mimetype", "application/epub+zip")
    z.writestr("META-INF/container.xml", CONTAINER)
    z.writestr("c.opf", OPF)
    z.writestr("c.xhtml", XHTML)
