let AgentPlans =
      https://raw.githubusercontent.com/shinzui/mori-schema/b8e715402b0f2174763590946d4573d32d292ca0/extensions/agent-plans/package.dhall
        sha256:0b567808087da1924fb121df044c9432f676bb81305d5373809e3182d054943b

let planned =
      \(file : Text) ->
        AgentPlans.ExposedPlan::{
        , kind = AgentPlans.PlanKind.ExecPlan
        , file
        , status = AgentPlans.PlanStatus.NotStarted
        }

let completed =
      \(file : Text) ->
        AgentPlans.ExposedPlan::{
        , kind = AgentPlans.PlanKind.ExecPlan
        , file
        , status = AgentPlans.PlanStatus.Complete
        }

in  AgentPlans.AgentPlansCatalog::{
    , plans =
      [ planned
          "docs/plans/22-list-share-links-across-publications-for-creators-and-administrators.md"
      , planned
          "docs/plans/23-control-publication-analytics-and-identify-publications-and-revisions-in-page-views.md"
      , planned "docs/plans/29-list-visible-publications-from-the-hanmoto-cli.md"
      , AgentPlans.ExposedPlan::{
        , kind = AgentPlans.PlanKind.ExecPlan
        , file = "docs/plans/33-render-store-and-serve-a-thumbnail-of-each-revision.md"
        , status = AgentPlans.PlanStatus.InProgress
        }
      , AgentPlans.ExposedPlan::{
        , kind = AgentPlans.PlanKind.MasterPlan
        , file =
            "docs/masterplans/6-add-version-reporting-help-guides-and-agent-assist-to-the-hanmoto-cli.md"
        , status = AgentPlans.PlanStatus.Complete
        }
      , completed "docs/plans/30-report-the-hanmoto-cli-version-and-build-revision.md"
      , completed "docs/plans/31-embed-offline-guides-in-the-hanmoto-cli.md"
      , AgentPlans.ExposedPlan::{
        , kind = AgentPlans.PlanKind.ExecPlan
        , file =
            "docs/plans/32-launch-interactive-agent-assistance-from-the-hanmoto-cli.md"
        , status = AgentPlans.PlanStatus.Complete
        , dependencies =
          [ AgentPlans.PlanDependency::{
            , kind = AgentPlans.DependencyKind.Hard
            , target =
                "mori://shinzui/hanmoto/plans/31-embed-offline-guides-in-the-hanmoto-cli"
            }
          ]
        }
      , AgentPlans.ExposedPlan::{
        , kind = AgentPlans.PlanKind.ExecPlan
        , file = "docs/plans/24-publish-html-to-labs-with-an-engineer-s-own-account.md"
        , status = AgentPlans.PlanStatus.Cancelled
        , summary = Some "Superseded by MasterPlan 5."
        }
      , AgentPlans.ExposedPlan::{
        , kind = AgentPlans.PlanKind.MasterPlan
        , file = "docs/masterplans/5-publish-to-multiple-hanmoto-servers-with-personal-sign-in.md"
        , status = AgentPlans.PlanStatus.Complete
        }
      , completed "docs/plans/25-configure-named-hanmoto-servers-with-settei.md"
      , completed "docs/plans/26-sign-in-to-a-selected-hanmoto-server-from-the-cli.md"
      , completed "docs/plans/27-track-repository-publications-across-hanmoto-servers.md"
      , completed "docs/plans/28-verify-published-links-with-ordinary-readers-across-deployments.md"
      , AgentPlans.ExposedPlan::{
        , kind = AgentPlans.PlanKind.ExecPlan
        , file =
            "docs/plans/6-associate-mori-projects-and-deliver-publication-events.md"
        , status = AgentPlans.PlanStatus.InProgress
        , summary = Some
            "Delivered the stored project association and Mori feed. Consumer event acceptance remains open."
        }
      , AgentPlans.ExposedPlan::{
        , kind = AgentPlans.PlanKind.ExecPlan
        , file =
            "docs/plans/8-serve-authorized-publication-descriptors-and-resolve-discussion-passages.md"
        , status = AgentPlans.PlanStatus.InProgress
        , summary = Some
            "Native publication descriptors and revision-bound selection have owner evidence. Composed member-viewer acceptance remains open."
        }
      ]
    }
