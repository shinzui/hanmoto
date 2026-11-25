---
okf_version: "0.2"
---

# Files

- [profile.dhall](profile.dhall)

# Friction Entry

- [Keiro seed preview reports a byte-identical gitignore as modified](1-keiro-seed-preview-reports-a-byte-identical-gitignore-as-modified.md) - Repeated module previews reported a write, so the no-drift acceptance check required a Git object comparison.
- [Static Nix migration executable retains a GHC reference](2-static-nix-migration-executable-retains-a-ghc-reference.md) - The module example uses justStaticExecutables, but the embedded pg-migrate executable failed the compiler reference check.
- [Pinned Nix metadata predates the Unicode normalization bounds revision](3-pinned-nix-metadata-predates-the-unicode-normalization-bounds-revision.md) - The retained runtime selected newer Unicode tables and QuickCheck than the nixpkgs revision of the normalization library permitted.
- [Unkai release bounds exclude the retained runtime dependencies](4-unkai-release-bounds-exclude-the-retained-runtime-dependencies.md) - The released SDK initially failed in Cabal and the retained Keiro Nix scope because five declared dependency ranges exclude the versions already shared by the application.
