let AgentPlans =
      https://raw.githubusercontent.com/shinzui/mori-schema/1ed7527a9132dd3f4f2251c2ab7891fadb7006e8/extensions/agent-plans/package.dhall
        sha256:0b567808087da1924fb121df044c9432f676bb81305d5373809e3182d054943b

let planned =
      \(file : Text) ->
        AgentPlans.ExposedPlan::{
        , kind = AgentPlans.PlanKind.ExecPlan
        , file
        , status = AgentPlans.PlanStatus.NotStarted
        }

in  AgentPlans.AgentPlansCatalog::{
    , plans =
      [ planned
          "docs/plans/22-list-share-links-across-publications-for-creators-and-administrators.md"
      , planned
          "docs/plans/23-control-publication-analytics-and-identify-publications-and-revisions-in-page-views.md"
      ]
    }
