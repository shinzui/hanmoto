---
type: Friction Entry
title: "Unkai cannot read a workload identity federation credential"
description: "Unkai 0.1.0.1 rejects the external_account configuration Nagare gives a bucket workload, so Hanmoto exchanges the token itself."
generated:
  by: "claude-code/claude-fable-5-2"
  at: "2026-11-26T14:40:00Z"
frictionId: FRIC-12
status: logged
impact: detour
kind: interface
origin: "mori://shinzui/hanmoto"
affects: "mori://shinzui/unkai"
affectedVersion: "0.1.0.1"
plan: "docs/plans/7-deploy-hanmoto-and-prove-the-publication-use-cases.md"
workaround: "Hanmoto.Publication.Storage.Federation exchanges the subject token at STS, impersonates the bound account through IAM Credentials, and feeds Unkai through FromTokenFile with a private token file that a background thread replaces ten minutes before expiry."
tags:
  - "gcs"
  - "workload-identity"
---
# Unkai cannot read a workload identity federation credential

## Attempted

Bind the Nagare cloud bucket from the API and gateway. Nagare sets GOOGLE_APPLICATION_CREDENTIALS to an external_account configuration whose subject token is a projected file, with a service_account_impersonation_url. Both executables built their SDK environment with Unkai.newEnv.

## Encountered

Unkai's Application Default Credentials parser accepts only service_account and authorized_user documents. Its Credentials type has no federation variant. The work is Milestone 3 of mori://shinzui/unkai/plans/1-modernize-google-cloud-authentication, which has not started.

## Workaround

Hanmoto.Publication.Storage.Federation exchanges the subject token at STS, impersonates the bound account through IAM Credentials, and feeds Unkai through FromTokenFile with a private token file that a background thread replaces ten minutes before expiry.
