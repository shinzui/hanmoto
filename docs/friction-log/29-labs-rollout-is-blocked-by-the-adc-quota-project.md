---
type: Friction Entry
title: "Labs rollout is blocked by the ADC quota project"
description: "The Nagare context guard refuses deployment operations because the shared Application Default Credentials bill the other Google Cloud project."
generated:
  by: "codex-cli/gpt-6.2-sol"
  at: "2026-12-18T04:22:43Z"
frictionId: FRIC-29
status: logged
impact: blocked
kind: environment
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/nagare"
plan: "docs/plans/33-render-store-and-serve-a-thumbnail-of-each-revision.md"
---
# Labs rollout is blocked by the ADC quota project

## Attempted

Check the intranet context guard with its own kubeconfig and gcloud configuration before preparing a renderer diagnostic pod or application release.

## Encountered

Kubernetes is reachable, but the Nagare context guard requires ADC quota attribution to tan-ng-labs.

```text
Application Default Credentials attribute API quota to project 'tan-ng', not the selected context's project 'tan-ng-labs'.
```
