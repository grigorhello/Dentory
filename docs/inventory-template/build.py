"""Builds site/downloads/dental-supply-inventory-template.xlsx, the free template
offered at https://dentory.ca/dental-supply-inventory-template.

    python3 docs/inventory-template/build.py          # needs openpyxl
    soffice --headless --convert-to xlsx ...          # see README.md: caches the values

Plain formulas only (IF, MINIFS, COUNTIF, SUMIFS, INDEX, MATCH, TODAY), so the file
works in Excel 2019 or later, Excel for the web, Google Sheets, Numbers and
LibreOffice. The words follow the app: Low, Out of stock, Expiring, Missing expiry,
To buy, minimum and target.
"""
import sys
from pathlib import Path

from openpyxl import Workbook
from openpyxl.formatting.rule import FormulaRule
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.worksheet.datavalidation import DataValidation

OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[2] / "site/downloads/dental-supply-inventory-template.xlsx"

INK, MUTED, BLUE, CREAM, CARD, LINE = "201515", "6B6763", "1A63D6", "FFFEFB", "F8F4F0", "E6E0DA"
WARN, WARN_BG, DANGER, DANGER_BG = "8A5A12", "FDF3E2", "A8281B", "FBE9E7"

FIRST, LAST = 6, 305            # Inventory rows
B_FIRST, B_LAST = 5, 504        # Batches rows
T_FIRST, T_LAST = 5, 104        # To buy rows

# Product, category, supplier, counted in, received as, units per pack, on hand,
# minimum, target, unit cost, expires. Sample rows: the clinic types over them.
PRODUCTS = [
    ("Lidocaine 2% with epinephrine 1:100,000", "Anesthetic", "Supplier A", "cartridges", "box", 50, 120, 100, 250, 0.80, "Yes"),
    ("Articaine 4% with epinephrine 1:100,000", "Anesthetic", "Supplier A", "cartridges", "box", 50, 40, 50, 150, 1.10, "Yes"),
    ("Mepivacaine 3% plain", "Anesthetic", "Supplier A", "cartridges", "box", 50, 60, 25, 100, 0.90, "Yes"),
    ("Topical anesthetic gel 20%", "Anesthetic", "Supplier A", "jars", "jar", 1, 2, 1, 3, 9.50, "Yes"),
    ("Needles 27G long", "Anesthetic", "Supplier A", "needles", "box", 100, 180, 100, 300, 0.12, "Yes"),
    ("Needles 30G short", "Anesthetic", "Supplier A", "needles", "box", 100, 0, 100, 300, 0.12, "Yes"),
    ("Nitrile gloves, medium", "Infection control", "Supplier B", "gloves", "box", 200, 900, 600, 2000, 0.06, "Yes"),
    ("Nitrile gloves, small", "Infection control", "Supplier B", "gloves", "box", 200, 300, 400, 1200, 0.06, "Yes"),
    ("Procedure masks, level 3", "Infection control", "Supplier B", "masks", "box", 50, 250, 150, 500, 0.15, "No"),
    ("Surface disinfectant wipes", "Infection control", "Supplier B", "canisters", "canister", 1, 4, 3, 8, 11.00, "Yes"),
    ("Sterilization pouches 3.5 x 10 in", "Infection control", "Supplier B", "pouches", "box", 200, 700, 400, 1200, 0.04, "No"),
    ("Patient bibs", "Infection control", "Supplier B", "bibs", "case", 500, 900, 500, 1500, 0.03, "No"),
    ("Saliva ejectors", "Infection control", "Supplier B", "ejectors", "bag", 100, 350, 200, 600, 0.04, "No"),
    ("HVE suction tips", "Infection control", "Supplier B", "tips", "bag", 100, 90, 100, 300, 0.09, "No"),
    ("Composite A2, syringe", "Restorative", "Supplier A", "syringes", "syringe", 1, 6, 4, 10, 28.00, "Yes"),
    ("Composite A3, syringe", "Restorative", "Supplier A", "syringes", "syringe", 1, 3, 4, 10, 28.00, "Yes"),
    ("Universal bonding agent", "Restorative", "Supplier A", "bottles", "bottle", 1, 2, 1, 3, 95.00, "Yes"),
    ("Etchant gel 37%", "Restorative", "Supplier A", "syringes", "pack", 4, 5, 4, 12, 6.50, "Yes"),
    ("Glass ionomer capsules", "Restorative", "Supplier A", "capsules", "box", 50, 60, 50, 150, 1.60, "Yes"),
    ("Temporary filling material", "Restorative", "Supplier A", "jars", "jar", 1, 2, 1, 3, 22.00, "Yes"),
    ("Prophy paste, medium", "Preventive", "Supplier B", "cups", "box", 200, 300, 200, 600, 0.18, "Yes"),
    ("Fluoride varnish 5%", "Preventive", "Supplier B", "unit doses", "box", 50, 70, 50, 150, 1.20, "Yes"),
    ("Disposable prophy angles", "Preventive", "Supplier B", "angles", "box", 100, 150, 100, 300, 0.35, "No"),
    ("Endodontic files 25 mm, assorted", "Endodontic", "Supplier A", "files", "pack", 6, 18, 12, 36, 2.00, "No"),
    ("Paper points, assorted", "Endodontic", "Supplier A", "points", "box", 200, 400, 200, 600, 0.02, "Yes"),
    ("Gutta-percha points, assorted", "Endodontic", "Supplier A", "points", "box", 120, 200, 120, 360, 0.05, "Yes"),
    ("Sodium hypochlorite 5.25%", "Endodontic", "Supplier A", "bottles", "bottle", 1, 2, 1, 3, 8.00, "Yes"),
    ("Alginate impression material", "Impression", "Supplier A", "bags", "bag", 1, 2, 1, 4, 14.00, "Yes"),
    ("Retraction cord #00", "Impression", "Supplier A", "bottles", "bottle", 1, 2, 1, 3, 24.00, "Yes"),
    ("Cotton rolls #2", "General", "Supplier B", "rolls", "bag", 2000, 1500, 1000, 4000, 0.005, "No"),
    ("Gauze sponges 2 x 2 in", "General", "Supplier B", "sponges", "sleeve", 200, 600, 400, 1600, 0.01, "No"),
]

# Product, lot, days from today, quantity. Lots are written SAMPLE-<lot> and dates are
# TODAY()+N so the sample stays readable whenever the file is opened; Start here and
# the Batches note tell the clinic to delete every sample batch before its own.
BATCHES = [
    ("Lidocaine 2% with epinephrine 1:100,000", "LD24117", 26, 50),
    ("Lidocaine 2% with epinephrine 1:100,000", "LD25032", 300, 70),
    ("Articaine 4% with epinephrine 1:100,000", "AR25210", 410, 40),
    ("Mepivacaine 3% plain", "MP24398", 75, 60),
    ("Topical anesthetic gel 20%", "TG8841", 190, 2),
    ("Needles 27G long", "N27-5512", 900, 180),
    ("Nitrile gloves, medium", "GM2311", 620, 900),
    ("Nitrile gloves, small", "GS2309", 600, 300),
    ("Surface disinfectant wipes", "W77120", 240, 4),
    ("Composite A2, syringe", "CA2-1187", 48, 2),
    ("Composite A2, syringe", "CA2-1302", 380, 4),
    ("Composite A3, syringe", "CA3-1290", 350, 3),
    ("Universal bonding agent", "UB5520", 140, 2),
    ("Etchant gel 37%", "ET0931", 260, 5),
    ("Glass ionomer capsules", "GI4471", 12, 60),
    ("Temporary filling material", "TF2208", 320, 2),
    ("Prophy paste, medium", "PP7713", 410, 300),
    ("Fluoride varnish 5%", "FV3390", 85, 70),
    ("Paper points, assorted", "PT1180", 700, 400),
    ("Gutta-percha points, assorted", "GP6620", 520, 200),
    ("Sodium hypochlorite 5.25%", "SH0412", 160, 1),
    ("Alginate impression material", "AL9031", 210, 2),
]

thin = Side(style="thin", color=LINE)
BORDER = Border(bottom=thin)
HEAD_FONT = Font(name="Arial", bold=True, color="FFFFFF", size=10)
HEAD_FILL = PatternFill("solid", fgColor=INK)
TITLE_FONT = Font(name="Arial", bold=True, color=INK, size=16)
NOTE_FONT = Font(name="Arial", color=MUTED, size=10)
BODY_FONT = Font(name="Arial", color=INK, size=10)
CALC_FILL = PatternFill("solid", fgColor=CARD)
WRAP = Alignment(wrap_text=True, vertical="top")
MONEY, DATE, INT = '"$"#,##0.00', "yyyy-mm-dd", "#,##0"


def header(ws, row, labels, widths):
    for i, (label, width) in enumerate(zip(labels, widths), start=1):
        c = ws.cell(row=row, column=i, value=label)
        c.font, c.fill = HEAD_FONT, HEAD_FILL
        c.alignment = Alignment(wrap_text=True, vertical="center")
        ws.column_dimensions[c.column_letter].width = width
    ws.row_dimensions[row].height = 30


def tint(ws, ref, formula, color, fill):
    ws.conditional_formatting.add(ref, FormulaRule(formula=[formula], font=Font(color=color, bold=True), fill=PatternFill("solid", fgColor=fill, bgColor=fill)))


wb = Workbook()

# Start here ---------------------------------------------------------------------
st = wb.active
st.title = "Start here"
st.sheet_view.showGridLines = False
st.column_dimensions["A"].width = 4
st.column_dimensions["B"].width = 96
lines = [
    ("Dental supply inventory template", TITLE_FONT),
    ("Free from Dentory · dentory.ca", NOTE_FONT),
    ("", None),
    ("How to use it", Font(name="Arial", bold=True, color=INK, size=12)),
    ("1. Inventory: one row per product, named as written on the box. Every row in it is a sample: type over it or delete it.", BODY_FONT),
    ("   Before you start, delete every row on Batches: they are sample lots (SAMPLE-...), linked to the sample product names.", BODY_FONT),
    ("2. Counted in is the unit you use (cartridges). Received as is how it comes (box), with how many units are in one.", BODY_FONT),
    ("3. Minimum is the level that means order now. Target is how many you want after the order arrives.", BODY_FONT),
    ("4. Count the shelf and type On hand. Status shows Low at or below the minimum, and Out of stock at 0.", BODY_FONT),
    ("5. To buy fills itself: every Low or Out of stock product, with packs to order to get back to target.", BODY_FONT),
    ("6. Batches: one row per lot with its expiry date and quantity. Inventory then shows the nearest expiry.", BODY_FONT),
    ("   Expiring means within 90 days. Missing expiry means a product in stock with no batch date: set Expires to No for supplies", BODY_FONT),
    ("   that do not expire, such as bibs or cotton rolls.", BODY_FONT),
    ("", None),
    ("Shaded columns are formulas. Type only in the white columns. To buy prints its first 40 items.", NOTE_FONT),
    ("Works in Excel, Google Sheets (File, Import), Numbers and LibreOffice.", NOTE_FONT),
    ("", None),
    ("When the spreadsheet stops keeping up", Font(name="Arial", bold=True, color=INK, size=12)),
    ("A spreadsheet is only as right as the last count. Dentory, an iPhone and iPad app for small clinics, keeps it right without counting:", BODY_FONT),
    ("the assistant taps the procedure being started and its supplies come off stock, the To buy list fills itself, and a delivery is", BODY_FONT),
    ("received by photographing the supplier's invoice, lots and expiry dates included. 3 months free, no card.", BODY_FONT),
    ("See it in use: https://dentory.ca/demo", Font(name="Arial", color=BLUE, size=10, underline="single")),
]
for i, (text, font) in enumerate(lines, start=2):
    c = st.cell(row=i, column=2, value=text)
    if font:
        c.font = font
st["B23"].hyperlink = "https://dentory.ca/demo"

# Inventory ----------------------------------------------------------------------
inv = wb.create_sheet("Inventory")
inv.sheet_view.showGridLines = False
inv["A1"] = "Inventory"
inv["A1"].font = TITLE_FONT
r = f"${FIRST}:${LAST}"
summary = [
    ("A", "To buy", f'=COUNTIF(J{FIRST}:J{LAST},"Low")+COUNTIF(J{FIRST}:J{LAST},"Out of stock")', INT),
    ("C", "Expiring in 90 days", f"=COUNTIF(R{FIRST}:R{LAST},\"Expiring\")+COUNTIF(R{FIRST}:R{LAST},\"Expired\")", INT),
    ("F", "Missing expiry", f'=COUNTIF(R{FIRST}:R{LAST},"Missing expiry")', INT),
    ("H", "Inventory value", f"=SUM(N{FIRST}:N{LAST})", MONEY),
    ("K", "At risk in 90 days", f"=SUM(Batches!H{B_FIRST}:H{B_LAST})", MONEY),
]
for col, label, formula, fmt in summary:
    inv[f"{col}2"] = label
    inv[f"{col}2"].font = NOTE_FONT
    inv[f"{col}3"] = formula
    inv[f"{col}3"].font = Font(name="Arial", bold=True, color=BLUE, size=14)
    inv[f"{col}3"].number_format = fmt
    inv[f"{col}3"].alignment = Alignment(horizontal="left")

labels = ["Product", "Category", "Supplier", "Counted in", "Received as", "Units per pack", "On hand", "Minimum", "Target",
          "Status", "To buy (units)", "To buy (packs)", "Unit cost", "Stock value", "Expires", "Nearest expiry", "Days left",
          "Expiry", "Last counted", "To buy order"]
widths = [38, 16, 14, 12, 12, 9, 9, 9, 9, 13, 9, 9, 10, 11, 8, 12, 8, 14, 12, 6]
header(inv, 5, labels, widths)
inv.freeze_panes = "B6"
for n in range(FIRST, LAST + 1):
    p = PRODUCTS[n - FIRST] if n - FIRST < len(PRODUCTS) else None
    if p:
        name, cat, sup, unit, pack, per, onhand, mn, tg, cost, exp = p
        for col, v in zip("ABCDEFGHI", (name, cat, sup, unit, pack, per, onhand, mn, tg)):
            inv[f"{col}{n}"] = v
        inv[f"M{n}"] = cost
        inv[f"O{n}"] = exp
    inv[f"J{n}"] = f'=IF(A{n}="","",IF(G{n}="","",IF(G{n}<=0,"Out of stock",IF(G{n}<=H{n},"Low","Healthy"))))'
    inv[f"K{n}"] = f'=IF(OR(J{n}="Low",J{n}="Out of stock"),MAX(0,I{n}-G{n}),"")'
    inv[f"L{n}"] = f'=IF(K{n}="","",IF(F{n}>0,ROUNDUP(K{n}/F{n},0),K{n}))'
    inv[f"N{n}"] = f'=IF(OR(G{n}="",M{n}=""),"",G{n}*M{n})'
    inv[f"P{n}"] = (f'=IF(A{n}="","",IF(_xlfn.MINIFS(Batches!$C${B_FIRST}:$C${B_LAST},Batches!$A${B_FIRST}:$A${B_LAST},A{n},'
                    f'Batches!$D${B_FIRST}:$D${B_LAST},">0")=0,"",_xlfn.MINIFS(Batches!$C${B_FIRST}:$C${B_LAST},'
                    f'Batches!$A${B_FIRST}:$A${B_LAST},A{n},Batches!$D${B_FIRST}:$D${B_LAST},">0")))')
    inv[f"Q{n}"] = f'=IF(P{n}="","",P{n}-TODAY())'
    inv[f"R{n}"] = (f'=IF(A{n}="","",IF(P{n}="",IF(AND(O{n}<>"No",N(G{n})>0),"Missing expiry",""),'
                    f'IF(Q{n}<0,"Expired",IF(Q{n}<=90,"Expiring",""))))')
    inv[f"T{n}"] = f'=IF(K{n}="","",COUNTIF(K${FIRST}:K{n},">=0"))'
    for col in "ABCDEFGHIJKLMNOPQRST":
        c = inv[f"{col}{n}"]
        c.font, c.border = BODY_FONT, BORDER
        if col in "JKLNPQRT":
            c.fill = CALC_FILL
    for col in "GHIKL":
        inv[f"{col}{n}"].number_format = INT
    inv[f"M{n}"].number_format = '"$"#,##0.00#'
    inv[f"N{n}"].number_format = MONEY
    inv[f"P{n}"].number_format = DATE
    inv[f"S{n}"].number_format = DATE
inv.column_dimensions["T"].hidden = True
inv.auto_filter.ref = f"A5:S{LAST}"
tint(inv, f"J{FIRST}:J{LAST}", f'$J{FIRST}="Low"', WARN, WARN_BG)
tint(inv, f"J{FIRST}:J{LAST}", f'$J{FIRST}="Out of stock"', DANGER, DANGER_BG)
tint(inv, f"R{FIRST}:R{LAST}", f'OR($R{FIRST}="Expired",AND($R{FIRST}="Expiring",$Q{FIRST}<=30))', DANGER, DANGER_BG)
tint(inv, f"R{FIRST}:R{LAST}", f'OR($R{FIRST}="Missing expiry",AND($R{FIRST}="Expiring",$Q{FIRST}>30))', WARN, WARN_BG)
yesno = DataValidation(type="list", formula1='"Yes,No"', allow_blank=True)
inv.add_data_validation(yesno)
yesno.add(f"O{FIRST}:O{LAST}")

# Batches ------------------------------------------------------------------------
bt = wb.create_sheet("Batches")
bt.sheet_view.showGridLines = False
bt["A1"] = "Batches"
bt["A1"].font = TITLE_FONT
bt["A2"] = "One row per lot. Pick the product, type the lot, expiry date and how many are left. Set a used-up lot to 0. The SAMPLE rows are examples: delete them all first."
bt["A2"].font = NOTE_FONT
header(bt, 4, ["Product", "Lot", "Expiry date", "Quantity", "Days left", "Status", "Unit cost", "Value at risk (90 days)"],
       [38, 14, 13, 10, 10, 16, 10, 14])
bt.freeze_panes = "A5"
for n in range(B_FIRST, B_LAST + 1):
    b = BATCHES[n - B_FIRST] if n - B_FIRST < len(BATCHES) else None
    if b:
        bt[f"A{n}"], bt[f"B{n}"], bt[f"C{n}"], bt[f"D{n}"] = b[0], f"SAMPLE-{b[1]}", f"=TODAY()+{b[2]}", b[3]
    bt[f"E{n}"] = f'=IF(C{n}="","",C{n}-TODAY())'
    bt[f"F{n}"] = f'=IF(OR(A{n}="",C{n}=""),"",IF(N(D{n})<=0,"Used up",IF(E{n}<0,"Expired",IF(E{n}<=90,"Expiring",""))))'
    bt[f"G{n}"] = f'=IF(A{n}="","",IFERROR(INDEX(Inventory!$M${FIRST}:$M${LAST},MATCH(A{n},Inventory!$A${FIRST}:$A${LAST},0)),""))'
    bt[f"H{n}"] = f'=IF(OR(F{n}="Expiring",F{n}="Expired"),N(D{n})*N(G{n}),"")'
    for col in "ABCDEFGH":
        c = bt[f"{col}{n}"]
        c.font, c.border = BODY_FONT, BORDER
        if col in "EFGH":
            c.fill = CALC_FILL
    bt[f"C{n}"].number_format = DATE
    bt[f"D{n}"].number_format = INT
    bt[f"G{n}"].number_format = '"$"#,##0.00#'
    bt[f"H{n}"].number_format = MONEY
bt.auto_filter.ref = f"A4:F{B_LAST}"
tint(bt, f"F{B_FIRST}:F{B_LAST}", f'OR($F{B_FIRST}="Expired",AND($F{B_FIRST}="Expiring",$E{B_FIRST}<=30))', DANGER, DANGER_BG)
tint(bt, f"F{B_FIRST}:F{B_LAST}", f'AND($F{B_FIRST}="Expiring",$E{B_FIRST}>30)', WARN, WARN_BG)
pick = DataValidation(type="list", formula1=f"=Inventory!$A${FIRST}:$A${LAST}", allow_blank=True)
pick.showErrorMessage = False
bt.add_data_validation(pick)
pick.add(f"A{B_FIRST}:A{B_LAST}")

# To buy -------------------------------------------------------------------------
tb = wb.create_sheet("To buy")
tb.sheet_view.showGridLines = False
tb["A1"] = "To buy"
tb["A1"].font = TITLE_FONT
tb["A2"] = "Fills itself from Inventory: every product at or below its minimum, with what to order to reach its target. Print it or read it to your supplier."
tb["A2"].font = NOTE_FONT
header(tb, 4, ["#", "Product", "Supplier", "Order (packs)", "Pack", "Units", "On hand", "Minimum", "Target"],
       [5, 38, 14, 10, 10, 10, 9, 9, 9])
tb.freeze_panes = "A5"
src = {"B": "A", "C": "C", "D": "L", "E": "E", "F": "K", "G": "G", "H": "H", "I": "I"}
for n in range(T_FIRST, T_LAST + 1):
    k = n - T_FIRST + 1
    tb[f"A{n}"] = f'=IF(B{n}="","",{k})'
    for col, s in src.items():
        tb[f"{col}{n}"] = f'=IFERROR(INDEX(Inventory!${s}${FIRST}:${s}${LAST},MATCH({k},Inventory!$T${FIRST}:$T${LAST},0)),"")'
    for col in "ABCDEFGHI":
        c = tb[f"{col}{n}"]
        c.font, c.border = BODY_FONT, BORDER
        if col in "DFGHI":
            c.number_format = INT
    tb[f"D{n}"].font = Font(name="Arial", bold=True, color=INK, size=10)
tb.print_title_rows = "4:4"
tb.print_area = f"A1:I{T_FIRST + 39}"
tb.page_setup.orientation = "landscape"
tb.page_setup.fitToWidth = 1
tb.sheet_properties.pageSetUpPr.fitToPage = True
tb.page_setup.fitToHeight = 1

wb.active = 1
wb.properties.title = "Dental supply inventory template"
wb.properties.creator = "Dentory"
OUT.parent.mkdir(parents=True, exist_ok=True)
wb.save(OUT)
print(OUT)
