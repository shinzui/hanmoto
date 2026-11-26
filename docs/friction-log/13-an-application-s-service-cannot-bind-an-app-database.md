---
type: Friction Entry
title: "An application's service cannot bind an app database"
description: "Nagare refuses an app database binding on an Application's service, so the API reads the runtime Secret through an external Secret dependency."
generated:
  by: "claude-code/claude-fable-5-2"
  at: "2026-11-26T17:10:57Z"
frictionId: FRIC-13
status: logged
impact: detour
kind: interface
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/nagare/okf/user-documentation/concepts/DOC-48"
affectedVersion: "0.29.0"
plan: "docs/plans/7-deploy-hanmoto-and-prove-the-publication-use-cases.md"
workaround: "The service sets DATABASE_URL from Secret hanmoto-pg-runtime with EnvSecretRef, and app deploy names standalone:appdb-hanmoto-pg/hanmoto-pg/runtime-credential with --env-secret-resource. The hook keeps its app database binding."
tags:
  - "deployment"
  - "database"
---
# An application's service cannot bind an app database

## Attempted

Deploy nagare/Config.hs to the labs intranet with nagarectl 0.29.0 app deploy. The service and the release hook both carried appDatabases = [hanmoto-pg]. app check and app render accepted the declaration.

## Encountered

The review was refused with app-database-not-bindable-from-application. Only an application's pre-deploy hooks bind an app database. Referencing the runtime Secret instead was then refused with unsupported-application-intent until the review named it with --env-secret-resource.

```text
an application's workloads bind only the databases the application declares; deploy the workload as a Deployment or Worker to bind an app database
```

## Workaround

The service sets DATABASE_URL from Secret hanmoto-pg-runtime with EnvSecretRef, and app deploy names standalone:appdb-hanmoto-pg/hanmoto-pg/runtime-credential with --env-secret-resource. The hook keeps its app database binding.
