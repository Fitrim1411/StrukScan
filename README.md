# StrukScan: Indonesian Receipt Scanner

Snap a receipt and the iOS app reads the store, date, items and total, then saves it to your spending history. Everything runs **on device** with Apple Vision, so there is no server and no internet.

The interesting part is the **benchmark**. Each change to the pipeline was measured against hand-labeled totals on real receipt photos, and two of the original ideas did not hold up.

## Results

Exact match of the receipt **total** on photos from a public receipt dataset ([Roboflow, MIT](https://universe.roboflow.com/mercury-nxonz/deteksi-struk-belanja-oc8mm)). The photos are crumpled, tilted, sideways and hand-held.

| Pipeline (Apple Vision OCR) | Dev: 43 receipts | Test: 17 held-out receipts |
|---|---|---|
| v1 parser (team) | 13/43 (30%) | **5/17 (29%)** |
| Row parser | 36/43 (84%) | **11/17 (65%)** |
| Row parser + NAFNet restoration | 35/43 (81%) | **9/17 (53%)** |

- **Dev vs test.** The parser was developed while looking at the dev photos only. The test photos are of *different receipts*. The dataset has the same receipt photographed several times across its splits, so 7 duplicates of dev receipts were removed from test. The drop from 84% to 65% is the honest overfitting gap, and 65% is the number to quote.
- **Restoration was removed.** The v1 app ran a 96 MB NAFNet model before OCR. It squeezes the photo to 512 px and softens the print, and OCR then misreads more totals (`114.473` read as `1.140`, `17.600` as `20.000`). It cost accuracy and about 1 s per scan, so it is no longer in the app.
- **The server was removed.** v1 sent photos to a Hugging Face Space that is now offline, which meant the app could not read receipts at all. Apple Vision now does the OCR on device.

## How it works

`StrukScan/Services/ReceiptReader.swift` is about 150 lines and has no UIKit, so the benchmark compiles the exact same file.

1. **OCR** with `VNRecognizeTextRequest` (accurate, no language correction, because receipts are codes and numbers).
2. **De-skew.** The median slope of the text boxes is removed, so a tilted photo still lines up word by word.
3. **Rows.** Boxes whose vertical centers overlap become one printed row. This is why `BERAS 5KG ... 68.000` stays together, where v1 paired names with the next number it found.
4. **Total.** Take a "total" row (tolerating OCR slips like `lotal` or `Grano`) that isn't subtotal, tax, cash paid or change. "Grand total", "total akhir" and "total belanja" win.
5. **Orientation.** If no total row is found, retry the other three rotations.

## Run

- **App:** open `StrukScan.xcodeproj` and run it on iOS 26+. It has no dependencies.
- **Benchmark (macOS):** `sh benchmark/run.sh` prints the table above and every miss. `sh benchmark/run.sh --dump benchmark/dev` shows OCR rows per photo.
- The restoration row needs the model from the NAFNet repo: `python benchmark/restore.py receipt_restoration.onnx`.

## Limits

The benchmark photos are 640×640 (the dataset was resized on export), which is harsher than a 12 MP camera photo. Very faded or blurred prints (e.g. `6.900` read as `Б, 900`) are OCR errors that no parser can fix. Item lists are extracted too, but only the total is benchmarked.

Team project from the Apple Developer Institute (AI/ML, Challenge 1). The v1 app, the NAFNet restoration model and the PaddleOCR experiments came from the team. This v2 (on-device OCR, row parser, benchmark) is by Fitri Maharani.
