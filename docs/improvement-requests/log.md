# Bundle Update Log

## 2026-12-31
* **Update**: Completed IR-7 after all four criteria passed on two standalone deployments with real Shomei and En.

## 2026-12-25

* **Add**: Propose IR-8 from `mori://shinzui/kawa/plans/36-consume-authorized-hanmoto-share-creation-and-revocation-activity`: publish share creation, share revocation and current-revision changes as activity envelopes on a topic Hanmoto owns, so Kawa binds the topic and holds no mapping of the `hanmoto.v1` facts.

* **Update**: Completed IR-6 after a recipient opened the original revision and lost access on revocation against real providers.
* **Update**: IR-6 now has CLI role commands and in-process acceptance coverage. Verification with the recipient’s own session is pending.

## 2026-12-18
* **Add**: Propose IR-7 for enrolling people and checking deployment membership through the Hanmoto CLI.

## 2026-12-17
* **Add**: Propose IR-6 for granting, verifying, and revoking named publication access through the Hanmoto CLI.

## 2026-12-07
* **Add**: Propose IR-5 from `mori://shinzui/kizashi/plans/63-route-resource-changes-to-shiori-followers`: carry the unpinned association reference current at commit time on every fact that makes a revision current, so Kizashi can route the change to Shiori followers through Kawa without calling Hanmoto.
* **Add**: Propose IR-4 from `mori://shinzui/shiori/plans/5-resolve-targets-through-their-owners`: map a Mori publication reference to its publication under the caller's own authority, with hidden and unknown publications indistinguishable, so Shiori can drop its indexer credential.

## 2026-12-06
* **Add**: Propose IR-3 from `mori://shinzui/kikan/plans/52-prove-inline-discussions-on-project-associated-hanmoto-publications`: serve publication descriptors, passage validation and passage resolution through Danwa's document-owner protocol (`mori://shinzui/danwa/okf/improvement-requests/concepts/IR-8`), addressed by Mori publication reference with contract version 2 records.

## 2026-12-02
* **Update**: Reconcile IR-1 status `proposed` → `completed` (completedAt 2026-11-30T21:19:33Z): ExecPlan 22 (`mori://shinzui/hanmoto/plans/22-list-share-links-across-publications-for-creators-and-administrators`, commit `0952d1a`) verifies all four criteria in `tests/acceptance/standalone-management.py` and `hanmoto-server/test/PaginationTest.hs`. Reconcile IR-2 status `proposed` → `completed` (completedAt 2026-12-02T01:45:28Z): ExecPlan 23 (`mori://shinzui/hanmoto/plans/23-control-publication-analytics-and-identify-publications-and-revisions-in-page-views`, commit `f00d4c3`, Kansoku `page_view` v2 in `mori://shinzui/kansoku` commit `9bbbe10`) verifies all four criteria in `hanmoto-server/test/ManagementTest.hs` and `tests/acceptance/artifact-analytics.py`; production rollout pending. Plan links unchanged. Audit date 2026-12-02.

## 2026-11-30

* **Update**: Linked IR-1 to ExecPlan 22 for cross-publication share listings and IR-2 to ExecPlan 23 for publication analytics controls and page-view properties.

* **Add**: Propose IR-1 from `mori://shinzui/hanmoto-ui/plans/4-share-publications-and-manage-who-can-open-them`: list share links across publications for their creators and for administrators, replacing the console's per-publication fan-out.
* **Add**: Propose IR-2 from `mori://shinzui/hanmoto-ui/plans/6-show-kansoku-view-analytics-for-publications`: an owner-controlled per-publication analytics flag and publication and revision properties on exported page views.
* **Adoption**: Adopt the `cross-repository-improvement-requests` profile (`coordination.improvementRequests`) from https://raw.githubusercontent.com/shinzui/okf-profiles/v0.25.0/package.dhall.
