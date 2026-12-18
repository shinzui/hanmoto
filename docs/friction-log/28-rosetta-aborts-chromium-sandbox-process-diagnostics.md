---
type: Friction Entry
title: "Rosetta aborts Chromium sandbox process diagnostics"
description: "The amd64 Apple container rendered the fixture but Rosetta aborted while the isolated driver inspected the browser's Linux process state."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-12-18T04:16:44Z"
frictionId: FRIC-28
status: "accepted"
impact: detour
kind: environment
origin: "mori://shinzui/hanmoto"
affects: "https://developer.apple.com/documentation/virtualization/running-intel-binaries-in-linux-vms-with-rosetta"
plan: "docs/plans/33-render-store-and-serve-a-thumbnail-of-each-revision.md"
workaround: "Run the packaged diagnostic in a native amd64 Linux environment."
resolution: "Use native amd64 Linux for process sandbox diagnostics when Rosetta cannot read proc in the nested PID namespace."
amended:
  - by: "codex-cli/gpt-6.2-sol"
    at: "2026-12-18T04:24:59Z"
    change: "Kept the native x86_64 check as the representative image test."
---
# Rosetta aborts Chromium sandbox process diagnostics

## Attempted

Run the sandbox and process diagnostics under the production launcher in an amd64 Apple container as UID 65532.

## Encountered

The driver reached the asset checks, then Rosetta aborted during the proc diagnostics.

```text
Could not readlinkat /proc/1/exe (ThreadContextFcntl.cpp:142 was_rosetta_process_invoked_directly)
```

## Workaround

Run the packaged diagnostic in a native amd64 Linux environment.
