# Versioning & Release Policy

The BT Bridge project follows [Semantic Versioning 2.0.0](https://semver.org/). This document is
the versioning policy for **`bt-bridge-agent-ios`**; the canonical cross-project copy lives in
[`bt-bridge-broker/docs/VERSIONING.md`](https://github.com/ColdBoreBallistics/bt-bridge-broker/blob/main/docs/VERSIONING.md)
and this repo conforms to it.

## 1. Version format

`MAJOR.MINOR.PATCH`, optionally with a pre-release suffix (`-rc1`, `-beta1`).

| Component | Increment when |
|---|---|
| **MAJOR** | A backward-incompatible change to the agent wire protocol (`PROTOCOL.md` in `bt-bridge-broker`) or a breaking change to on-device behavior contracts. |
| **MINOR** | Backward-compatible new functionality (new template field-type support, new command/event handling, UI capability). |
| **PATCH** | Backward-compatible bug fixes and internal changes. |

### The 0.x pre-release phase

While the version is **`0.y.z`** the app is pre-1.0 and behavior is not frozen — a `0.MINOR` bump
may include breaking changes. **`1.0.0`** is the gate to a stable contract and (per project policy)
the transition from pre-production to production posture.

## 2. Version source of truth

When the app is implemented, the version is the **marketing version (`MARKETING_VERSION` /
`CFBundleShortVersionString`)** in the Xcode project / target build settings. This is the SemVer
string and must equal the git release tag (without the `v` prefix).

The build number (`CURRENT_PROJECT_VERSION` / `CFBundleVersion`) is a **separate monotonic integer**
for App Store / TestFlight build ordering — it is incremented on every upload and is **not** the
SemVer version. Do not conflate them.

## 3. Tags & releases

- **Tag format:** `v<version>` (e.g. `v0.9.0`), annotated, created only from `main`.
- A release = git tag + GitHub Release; release notes come from `CHANGELOG.md`.
- Published tags are immutable — never move/delete; cut a new patch instead.

## 4. Branching & release flow

- `main` is always releasable (CI green).
- Work on short-lived topic branches (`feat/...`, `fix/...`) → reviewed PR → squash-merge to `main`.
- Release: set the marketing version, finalize the `CHANGELOG.md` `[<version>]` section, merge to
  `main`, tag `v<version>`, push.
- The protocol is shared with `bt-bridge-broker`: a MAJOR/MINOR protocol change must be released in
  coordination so a deployed broker and agent stay compatible (see the canonical policy §7).

## 5. iOS / Android parity

The iOS agent is the functional equivalent of the Android agent and speaks the **same wire
protocol**. The two need not share an identical version number, but their supported protocol
versions must overlap. Where practical, track the Android agent's feature set and version cadence.

---

*Conforms to the canonical BT Bridge versioning policy in `bt-bridge-broker/docs/VERSIONING.md`.*
