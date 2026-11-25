# Bundle Update Log

## 2026-11-25

* **Addition**: FRIC-4 records detour tooling friction with mori://shinzui/unkai: Unkai release bounds exclude the retained runtime dependencies


* **Update**: FRIC-3 accepted: The published metadata admits the retained scope and preserves upstream tests.


* **Addition**: FRIC-3 records detour tooling friction with https://github.com/NixOS/nixpkgs: Pinned Nix metadata predates the Unicode normalization bounds revision


* **Update**: FRIC-2 accepted: The server and migration outputs both build using separate bin outputs.


* **Update**: FRIC-1 accepted: Verified the no-drift condition by comparing the gitignore content.


* **Addition**: FRIC-2 records detour tooling friction with https://github.com/NixOS/nixpkgs: Static Nix migration executable retains a GHC reference


* **Addition**: FRIC-1 records detour tooling friction with mori://shinzui/seihou-modules/seihou/modules/haskell-keiro-project: Keiro seed preview reports a byte-identical gitignore as modified

* **Adoption**: Adopt the `friction-log` profile (`coordination.frictionLog`) from https://raw.githubusercontent.com/shinzui/okf-profiles/v0.23.0/package.dhall.
