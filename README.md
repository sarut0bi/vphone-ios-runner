# vphone-ios-runner

**A real iOS 26 iPhone, emulated on a plain Linux server, driven by the real WebDriverAgent and Appium's
official XCUITest driver: no Mac, no Xcode at run time, no simulator.**

This repository documents an end-to-end experiment (November–December 2026): from an empty Linux machine
to a Docker-based CI runner that boots an emulated iPhone (iOS 26.6.2, iPhone17,3) with
[vphone-linux](https://github.com/YahiaAngelo/vphone-linux), starts Appium's
[WebDriverAgent](https://github.com/appium/WebDriverAgent) inside it, and runs a 35-scenario Safari test suite.
It contains everything needed to redo it from scratch, every measurement, and every trap we hit.

> **Legal warning.** Apple's licence terms may not allow running iOS, or Xcode's developer disk image,
> outside Apple hardware. This is a research prototype. Get a legal review before any commercial use.
> This repository contains **no Apple software**: the scripts fetch the developer disk image and build
> WebDriverAgent from *your own* Xcode, in *your own private* repository (see [private-workflows/](private-workflows/)).
> Never publish the VM, the DDI, or a WebDriverAgent build.

## Results at a glance

| | vphone-linux (this repo) | iOS Simulator (GitHub macos-26) |
|---|---|---|
| Device | emulated **real** iOS 26.6.2 (iPhone17,3) | iPhone 17 Pro Max simulator, iOS 26.2 |
| Driver | real WebDriverAgent 16.15.3, directly or via Appium XCUITest 12.22.8 | same WebDriverAgent |
| the-internet suite (35 scenarios, Safari) | **34/35** | 29/35 |
| Suite duration | 1 256 s (≈ 2.3× slower) | 558 s |
| Host | Hetzner CPX62, 16 shared x86 vCPU, no GPU, no KVM | GitHub-hosted macOS |

The only vphone failure (`large-dom`) also fails on the simulator: WebKit does not expose that page to accessibility.

**Native apps work too.** Our own app ([testapp/](testapp/), built unsigned, installed with
`ci/install-ipa.js`) passes its test ([tests/testapp.mjs](tests/testapp.mjs): type, tap, read labels, navigate)
both through WebDriverAgent directly (43 s) and through Appium's XCUITest driver on Linux (47 s).

Cold start of a new runner host, measured: server created and ready to run jobs in **140 s**
(Docker image loaded from a volume, VM used in place through a copy-on-write overlay);
WebDriverAgent ready **≈ 5–6 min** after the job starts; from nothing to the end of the first 35-scenario
run: **≈ 28 min**. Details in [docs/04-measurements.md](docs/04-measurements.md).

## How it works

```
 Linux host (x86, no GPU, no KVM)
 └─ Docker container (vphone-ci image: QEMU + vphone-linux tools, no Apple content)
    ├─ QEMU (TCG) "vresearch101" machine ── iOS 26.6.2 guest (reference VM, copy-on-write overlay)
    │     ├─ vphoned (vsock 1339): RPC to install apps, run JavaScriptCore scripts, simulate location…
    │     ├─ /var/jb/Developer: Xcode's developer disk image, paths patched, re-signed ad hoc
    │     │     └─ testmanagerd (loaded with launchd at each boot)
    │     └─ WebDriverAgentRunner (XCUITest), launched through FrontBoard ── :8100
    ├─ hostfwd tcp 127.0.0.1:8100 → guest :8100
    └─ tests: WebDriver/W3C client (directly) or Appium XCUITest driver (webDriverAgentUrl)
```

## Repository map

| Path | What |
|---|---|
| [docs/01-story.md](docs/01-story.md) | How we got there, step by step, including dead ends |
| [docs/02-from-scratch.md](docs/02-from-scratch.md) | **The full reproduction guide** |
| [docs/03-webdriveragent.md](docs/03-webdriveragent.md) | Running the real WebDriverAgent without Xcode: the recipe and why each step exists |
| [docs/04-measurements.md](docs/04-measurements.md) | Every number we measured |
| [docs/05-pitfalls.md](docs/05-pitfalls.md) | Every trap and its workaround |
| [docs/06-costs.md](docs/06-costs.md) | Cost comparison: this runner vs a rented Mac mini vs GitHub macOS runners |
| [docs/07-limits-and-next-steps.md](docs/07-limits-and-next-steps.md) | What does not work, what to try next |
| [ddi/](ddi/) | Patch the developer disk image and install it in the guest |
| [wda/](wda/) | Prepare, install and configure WebDriverAgent for the guest |
| [ci/](ci/) | Runner Docker image, job script, WDA start-up script, vphoned client |
| [ci/provision/](ci/provision/) | Create a runner host on Hetzner Cloud in one command |
| [tests/](tests/) | The 35-scenario Safari suite and the native app test (WebDriverAgent or Appium mode) |
| [testapp/](testapp/) | A tiny SwiftUI app with accessibility ids, for native app tests |
| [.github/workflows/](.github/workflows/) | Simulator comparison, self-hosted vphone job, test-app build, optional image build |
| [private-workflows/](private-workflows/) | Workflows that produce Apple files: **private repository only** |

## Quick start (once the reference VM exists)

```bash
# On a Linux host with Docker, /dev/vhost-vsock and the store (reference VM + WDA config):
docker run --rm --device /dev/vhost-vsock --shm-size=12g --security-opt seccomp=unconfined \
  -v /path/to/store:/data:ro -v "$PWD/tests":/tests -v "$PWD/job":/tmp/vphone-job \
  vphone-ci node /tests/the-internet-wda.mjs
```

Building the reference VM is the long part: follow [docs/02-from-scratch.md](docs/02-from-scratch.md).

## Credits

- [vphone-linux](https://github.com/YahiaAngelo/vphone-linux) (MIT): QEMU machine, GPU, tools and vphoned
  that make iOS boot on Linux. This project only builds on it.
- [Appium WebDriverAgent](https://github.com/appium/WebDriverAgent) and the
  [Appium XCUITest driver](https://github.com/appium/appium-xcuitest-driver).
- [the-internet](https://the-internet.herokuapp.com) by Dave Haeffner, the public test playground.

Licence: MIT (this repository's code and docs only).
