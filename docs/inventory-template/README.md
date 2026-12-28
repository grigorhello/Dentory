# Dental supply inventory template

The free spreadsheet offered at `https://dentory.ca/dental-supply-inventory-template` (`site/dental-supply-inventory-template.html`), served from `site/downloads/dental-supply-inventory-template.xlsx`.

Four sheets: Start here, Inventory (Status, To buy and the nearest expiry worked out per product, with five totals on top), Batches (one row per lot, Expiring within 90 days, value at risk) and To buy (fills itself from Inventory, printable). The sample rows use generic product names and Supplier A and B; sample lots are marked `SAMPLE-` and dated `TODAY()+N` so the sample reads the same whenever the file is opened; Start here tells the clinic to delete them first. Missing expiry shows for a product in stock with no dated batch unless Expires is No. To buy prints its first 40 items on one page. The status words match the app: Low at or below the minimum, Out of stock at 0, Expiring, Missing expiry.

Plain formulas only (`IF`, `MINIFS`, `COUNTIF`, `SUMIFS`, `INDEX`, `MATCH`, `TODAY`), so it works in Excel 2019 or later, Excel for the web, Google Sheets, Numbers and LibreOffice.

## Rebuild

```sh
python3 docs/inventory-template/build.py /tmp/tpl/raw.xlsx
soffice --headless --calc --convert-to xlsx --outdir /tmp/tpl/out /tmp/tpl/raw.xlsx
cp /tmp/tpl/out/raw.xlsx site/downloads/dental-supply-inventory-template.xlsx
```

The LibreOffice pass stores each formula's result in the file, so previews that do not calculate (Quick Look, the Files app, Mail on iPhone) still show the statuses and the To buy list. openpyxl writes `MINIFS` as `_xlfn.MINIFS`, which Excel needs to recognise it.
