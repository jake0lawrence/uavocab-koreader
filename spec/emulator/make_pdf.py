#!/usr/bin/env python3
"""A one-page text PDF in Ukrainian, to exercise KOReader's paged engine.
Needs reportlab and the DejaVu fonts (Debian: python3-reportlab
fonts-dejavu-core). Usage: make_pdf.py out.pdf"""
import sys

from reportlab.lib.pagesizes import A5
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen import canvas

pdfmetrics.registerFont(TTFont("dv", "/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf"))
page = canvas.Canvas(sys.argv[1], pagesize=A5)
page.setFont("dv", 14)
for i, line in enumerate([
    "Вранці ми пішли в місто. Він побачив",
    "старий замок на горі. Потім повернувся.",
    "Мені було п'ять років. Будь-який",
    "українець це знає.",
]):
    page.drawString(36, A5[1] - 60 - 26 * i, line)
page.save()
