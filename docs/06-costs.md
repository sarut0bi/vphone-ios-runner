# 6. Costs

All prices **excluding VAT**, December 2026, 1 USD ≈ 0.90 EUR. Check the providers' pages before relying
on them; GitHub's macOS rate appeared as both $0.062 and $0.08 per minute in our sources.

## Per hour

| | This runner (Hetzner CPX62) | Rented Mac mini M4 (Scaleway) | GitHub-hosted macOS runner |
|---|---|---|---|
| Machine hour | 0.21 € | 0.22 € | 3.35 – 4.30 € |
| Minimum billing | 1 hour | **24 hours** (Apple's licence) | 1 minute |
| One job (35-scenario suite) | 28 min (measured) | ≈ 10 min, simulator kept booted (estimate) | ≈ 18 min with set-up (measured) |
| Jobs per hour, one machine | ≈ 2 | ≈ 6 – 18 (1 – 3 simulators in parallel) | ≈ 3 |
| Cost per job | ≈ 0.10 € | ≈ 0.04 € (when kept busy) | 1.00 – 1.30 € |
| Builds the app (Xcode) | no | yes | yes |
| Apple licence | **to be validated** | yes | yes |

Other Hetzner types: CCX43 (16 dedicated vCPU) 0.45 €/h; CAX41 (16 ARM vCPU) 0.066 €/h, untested (needs an
arm64 build of the image; ARM does not make the emulation native, see
[07-limits-and-next-steps.md](07-limits-and-next-steps.md)).

## Per month, by volume

A Mac mini rented all month costs 149 € (≈ 5 €/day). That buys ≈ 700 hours of CPX62, ≈ 1 500 of our jobs.

| Volume | This runner, servers created on demand | Rented Mac mini | Cheaper |
|---|---|---|---|
| 5 jobs/day | ≈ 16 €/month | 149 €/month | this runner |
| 20 jobs/day | ≈ 64 €/month | 149 €/month | this runner |
| 50 jobs/day | ≈ 150 €/month | 149 €/month | even |
| 100+ jobs/day | ≈ 300+ €/month | 149 €/month (one Mac handles ≈ 150-400 jobs/day) | Mac mini |

## Reading

- Against GitHub's macOS runners, this runner is about 10× cheaper per job.
- Against a rented Mac mini at steady volume, the Mac wins: same hourly price, 3–9× the throughput, it
  builds the app, and its licence is clear.
- This runner's niche: low or bursty volume (hourly billing, no 24-hour minimum), and tests on a real iOS
  build rather than a simulator — *if* the licence question is settled.

## KVM on ARM bare metal: when it pays (December 2026)

Baseline: TCG on a Google Cloud c4d-standard-48, 6 jobs at once, ≈ 20 jobs/h of the light suite:
≈ 2.3 $/h on demand (≈ 0.12 $/job), ≈ 0.95 $/h spot (≈ 0.05 $/job).

| ARM bare metal with pointer authentication | Price | Break-even vs c4d on demand | vs c4d spot |
|---|---|---|---|
| Google Cloud c4a-highmem-96-metal (Axion, 96 cores) — the only metal type in europe-west4 and us-central1 | ≈ 5.7 $/h | ≥ 47 jobs/h | ≥ 115 jobs/h |
| AWS c7g.metal (Graviton3, 64 cores, 128 GB) — price to confirm, account not opened | ≈ 2.3 $/h | ≥ 19 jobs/h | ≥ 46 jobs/h |

TCG alone gives 50 jobs/h on the c4a metal (12 jobs, see measurements), so KVM only pays if it clearly
beats that, which the next metal session must measure once the counter fix works. Graviton2, Ampere Altra
(Hetzner CAX, Oracle A1) have no pointer authentication: no KVM for iOS there.
