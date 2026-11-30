---
type: Improvement Request
title: Control analytics per publication and tag page views with their publication
description: The Kansoku export is all or nothing and page views carry the publication only inside the URL; add an owner-controlled per-publication analytics flag and publication and revision properties on exported page views.
timestamp: "2026-11-30T06:04:03Z"
generated:
  by: claude-code/claude-opus-5-5
  at: "2026-11-30T00:11:22Z"
requestId: IR-2
status: proposed
targetPlan: mori://shinzui/hanmoto/plans/23-control-publication-analytics-and-identify-publications-and-revisions-in-page-views
origin: mori://shinzui/hanmoto-ui/plans/6-show-kansoku-view-analytics-for-publications
acceptanceCriteria:
  - id: AC-1
    statement: PublicationDetail exposes the publication's analytics setting, and a caller with manage can change it through the management API.
    verification: As an owner, turn analytics off for a publication; GET /v1/publications/{publication} reports it off, and a viewer's attempt to change it answers 403.
  - id: AC-2
    statement: A publication with analytics off produces no page_view events, while other publications in the same deployment still do.
    verification: With the deployment export on, open revisions of one publication with analytics off and one with it on; Kansoku receives page_view events only for the second.
  - id: AC-3
    statement: Every exported page_view carries publication and revision properties that Kansoku accepts as scalar group-by dimensions.
    verification: Query Kansoku's /metrics/page-views with groupBy=prop:publication and a prop:publication eq filter, and get one group per publication without parsing routes.
  - id: AC-4
    statement: Changing the setting is recorded in the publication's activity feed.
    verification: Turn analytics off and on; GET /v1/publications/{publication}/activity lists both changes with their actor.
links:
  - mori://shinzui/hanmoto/masterplans/4-add-optional-kansoku-analytics-for-hanmoto-artifact-views
---

# Control analytics per publication and tag page views with their publication

## Context

Hanmoto's content gateway exports a `page_view` to Kansoku for every completed revision entry
once an operator turns on the deployment-wide export
(`mori://shinzui/hanmoto/masterplans/4-add-optional-kansoku-analytics-for-hanmoto-artifact-views`,
`hanmoto-server/gateway/Hanmoto/Gateway/Kansoku.hs`). The Hanmoto web console
(`mori://shinzui/hanmoto-ui`) shows those counts to a publication's managers and to
administrators (its ADR 0004). An owner cannot keep a publication out of analytics, and a
consumer can find one publication's views only by URL shape.

## Requested change

1. An optional, owner-controlled analytics flag per publication, exposed on `PublicationDetail`
   and set through the management API (authorized by `manage`). The gateway exports `page_view`
   only for publications with the flag on (or not off, if the deployment default is on), and the
   activity feed records each change.
2. `publication` and `revision` properties on each exported `page_view`, registered in Kansoku's
   event catalog, so consumers can `groupBy=prop:publication` and filter on it.

## Current workaround

The console selects a publication's views with
`filter={"dimension":"route","op":"contains","value":"/publications/<id>/"}` plus `source_service`
and `host` filters, and parses each route with `^/publications/(pub_…)/revisions/(rev_…)$`. It
depends on the viewer URL's shape, cannot honour an owner's opt-out, and ranks deployment-wide
publications from per-route totals, which Kansoku may refuse as `metric_result_too_large` for long
periods on large deployments.
