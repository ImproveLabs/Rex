Median of all batches (range), 3 process(es) per column.

| Measurement | NodeSwift add-on (Bun) | Rexc, generated Node half (Bun) | NodeSwift add-on (Node) | Rexc, generated Node half (Node) |
|---|---|---|---|---|
| load library (first, in process) [ms] | 5.61 (4.05–6.49) | 6.11 (5.22–10.0) | 6.13 (3.70–13.5) | 2.40 (1.65–3.50) |
| add(1, 2) [ns/call] | 4456 (3858–7263) | 123 (107–216) | 4325 (3839–12326) | 112 (91.0–282) |
| echo 16 B [ns/call] | 3571 (3079–6379) | 209 (179–502) | 3117 (2994–5447) | 255 (160–458) |
| echo 1 KB [ns/call] | 4791 (3452–13292) | 423 (333–626) | 3525 (3363–7749) | 466 (352–832) |
| state as JSON + JSON.parse [ns/call] | 10270 (4866–53247) | 3096 (2756–5141) | 6422 (5111–11541) | 4151 (3275–8015) |
| async: one at a time [µs/call] | 71.4 (28.7–150) | 15.2 (10.2–29.1) | 73.6 (21.9–204) | 20.5 (10.1–30.7) |
| async echo 16 B: one at a time [µs/call] | 71.0 (33.2–204) | 21.4 (11.5–32.4) | 65.3 (19.2–123) | 29.6 (10.4–41.9) |
| async: 1 in flight [k calls/s] | 13.8 (8.68–54.0) | 67.4 (23.8–90.8) | 14.3 (5.43–30.4) | 38.7 (25.7–103) |
| async: 16 in flight [k calls/s] | 61.0 (25.7–92.9) | 352 (145–520) | 41.8 (16.5–57.0) | 159 (88.7–336) |
| async: 256 in flight [k calls/s] | 93.3 (77.8–99.3) | 595 (416–789) | 59.4 (25.2–85.7) | 345 (182–415) |
| main-actor hop: one at a time (pumped) [µs/call] | 13.2 (11.9–15.1) | 35.4 (19.2–103) | n/a | n/a |
| 100k events from another thread [ms] | 493 (459–761) | 60.4 (48.6–77.7) | 1221 (525–2117) | 139 (79.3–260) |
| RSS at the end [MB] | 388 (366–390) | 48.9 (46.8–49.9) | 154 (116–949) | 116 (110–117) |
| state as a record [ns/call] | n/a | 636 (548–920) | n/a | 1640 (1133–5674) |
