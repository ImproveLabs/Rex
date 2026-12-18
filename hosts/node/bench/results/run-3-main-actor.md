# Run 3: main-actor members (Bun only)

After `@MainActor @Rexc` async members started their task on the main actor (no global-executor hop). The bench
member is `@MainActor @Rexc func onMain() async -> Bool { true }`; the NodeSwift add-on uses the same body through a
`mainActorPromise` helper. macOS, Apple silicon, release builds, Bun 1.4.5, a shared machine under load (load average
about 20 to 35).

Median of all batches (range), 3 process(es) per column.

| Measurement | NodeSwift add-on (Bun) | Rexc, generated Node half (Bun) |
|---|---|---|
| load library (first, in process) [ms] | 4.18 (3.65–5.37) | 4.02 (4.01–5.93) |
| add(1, 2) [ns/call] | 3897 (3791–4003) | 106 (102–110) |
| echo 16 B [ns/call] | 3060 (2981–3297) | 186 (179–231) |
| echo 1 KB [ns/call] | 3401 (3291–3568) | 337 (325–366) |
| state as JSON + JSON.parse [ns/call] | 4958 (4846–5452) | 2749 (2715–3001) |
| async: one at a time [µs/call] | 20.8 (19.3–37.0) | 9.69 (8.63–12.8) |
| async echo 16 B: one at a time [µs/call] | 22.2 (21.2–33.7) | 9.71 (8.85–11.7) |
| async: 1 in flight [k calls/s] | 49.3 (45.6–53.1) | 107 (97.7–116) |
| async: 16 in flight [k calls/s] | 92.5 (77.2–95.8) | 576 (535–625) |
| async: 256 in flight [k calls/s] | 93.7 (82.4–98.6) | 746 (692–790) |
| main-actor hop: one at a time (pumped) [µs/call] | 12.0 (11.7–12.7) | 1.96 (1.90–2.07) |
| 100k events from another thread [ms] | 449 (441–465) | 53.1 (50.6–80.1) |
| RSS at the end [MB] | 370 (368–373) | 51.0 (50.3–55.4) |
| state as a record [ns/call] | n/a | 599 (591–611) |
