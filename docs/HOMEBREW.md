# Homebrew Cask (macOS)

> **Status: not currently available.** There is **no working Homebrew tap for this fork**. The original
> `noopapp/mova` tap referenced by older releases is gone — the upstream `noopapp` GitHub org (and its
> `homebrew-mova` repo) no longer exists (#1069), so `brew tap noopapp/mova` fails outright.
>
> **Install MOVA on macOS by downloading `MOVA.app` directly from
> [Releases](https://github.com/evoveotech/mova/releases)** — Apple Silicon + Intel, drag to Applications.
> See **First launch on macOS** in the [README](../README.md#download) for the one-time Gatekeeper step
> (MOVA ships anonymously and isn't notarized, so macOS blocks it on first open until you clear the
> download quarantine flag).

The rest of this doc is a maintainer reference for **re-publishing** a tap under this fork, should that
happen later. Until a tap exists and this notice is removed, ignore any `brew …` commands below.

## Publishing a tap under this fork (maintainers)

A Homebrew cask lets macOS users install + auto-update with:

```bash
brew tap <org>/mova
brew trust <org>/mova      # required since Homebrew 6.0.0 (see note below)
brew install --cask mova
brew upgrade --cask mova   # later updates
```

To bring that back, a public `homebrew-mova` tap repo must be created under this fork's org (e.g.
`evoveotech/homebrew-mova`), holding `Casks/mova.rb` pointing at the macOS `.zip` attached to each release.
`Tools/update-homebrew-cask.sh` still automates the cask refresh, but it defaults to the dead `MovaApp`
tap — point it at the new repo via the `FORGE_ORG` / `FORGE_REPO` environment variables:

```bash
FORGE_ORG=evoveotech Tools/update-homebrew-cask.sh <version>   # e.g. … 1.95
```

That script computes the release zip's SHA256, regenerates `Casks/mova.rb`, and pushes it to the tap.
There is **no GitHub Actions workflow / repo secret** — releases are cut by hand, so the cask update
rides along with them.

> **Why `brew trust`?** Since **Homebrew 6.0.0** (June 2026), non-official taps must be explicitly
> trusted before Homebrew will load their code — otherwise you'll see
> `Error: Refusing to load cask <org>/mova/mova from untrusted tap`. Trust is a one-time, per-machine
> decision (publishers can't pre-trust their own tap — only Homebrew's official taps are trusted by
> default). Trust the whole tap with `brew trust <org>/mova`, or just the cask with
> `brew trust --cask <org>/mova/mova`. It's the Homebrew equivalent of the Gatekeeper right-click-Open:
> you're vouching for code you can read — the cask is one short file in the public tap, and the app's
> full source is in this repo.

> **Unsigned-app note.** MOVA ships anonymously with no Apple Developer ID, so it isn't notarized.
> Homebrew can't strip the quarantine flag for an un-notarized app, so on **first launch** Gatekeeper
> blocks it. On **macOS 15 Sequoia and later**: try to open MOVA once, then **System Settings →
> Privacy & Security**, scroll down, and click **"Open Anyway"** next to MOVA. (On macOS 14 and
> earlier you can right-click MOVA in `/Applications` → **Open** → **Open**.) Updates after that are
> just `brew upgrade`.

## Requirements (for a republished tap)

- A public `homebrew-mova` tap repo exists under the fork's org.
- A PAT with **Contents: Read and write** on that repo (the same one used to push releases), read from a
  local file and supplied through a transient git credential helper, so **the token never appears on a
  command line, in a remote URL, or in any output**.

## Anonymity checklist

- Tap repo + commits under an anonymous identity (the script commits with a configurable name/email).
- Token read from the local file only; never echoed. Scope it to the repos it needs and no more.
- The cask installs the **already-anonymized** release zip (scrubbed by `Tools/anonymize-macos-app.sh`
  at build time) — no new surface.
