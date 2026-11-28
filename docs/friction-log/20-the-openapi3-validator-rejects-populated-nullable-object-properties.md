---
type: Friction Entry
title: "The openapi3 validator rejects populated nullable object properties"
description: "Data.OpenApi.validateJSON checks a value inside the anyOf [$ref, null] wrapper that Hanmoto's nullableProperties emits against the empty wrapper, so populated nested DTOs cannot be validated in place."
generated:
  by: "claude-code/claude-opus-5-5"
  at: "2026-11-28T20:42:55Z"
frictionId: FRIC-20
status: logged
impact: detour
kind: tooling
origin: "mori://shinzui/hanmoto"
affects: "https://hackage.haskell.org/package/openapi3"
plan: "docs/plans/6-associate-mori-projects-and-deliver-publication-events.md"
workaround: "Validate AssociationView, AssociationFailure and AssociationRequest as their own components and validate the outer DTOs with the nested field absent."
---
# The openapi3 validator rejects populated nullable object properties

## Attempted

Validating PublishResult, AssociationResult and PublicationSummary with a populated association against the published schemas in hanmoto-api/test/OpenApiTest.hs

## Encountered

Every AssociationView field was reported as not mentioned in the OpenAPI schema, although the component schema declares them.

```text
property "moriUri" is found in JSON value, but it is not mentioned in OpenAPI schema
```

## Workaround

Validate AssociationView, AssociationFailure and AssociationRequest as their own components and validate the outer DTOs with the nested field absent.
