-- Created once by keiro-dsl. This module is application-owned; review and edit it to accept conformance changes.
module KeiroConformance.Expectations (expectedServiceConformanceFacts) where

expectedServiceConformanceFacts :: [(String, String)]
expectedServiceConformanceFacts =
  [ ("mapped-surface/aggregate-command/Publication/AgentSession/Publication command CommitRevision .agentSession : AgentSession", "consumer-build:Publication,private-event-history:Publication"),
    ("mapped-surface/aggregate-command/Publication/BlobDigests/Publication command CommitRevision .blobDigests : BlobDigests", "consumer-build:Publication,private-event-history:Publication"),
    ("mapped-surface/aggregate-command/Publication/ReplacementRevision/Publication command Withdraw .replacement : ReplacementRevision", "consumer-build:Publication,private-event-history:Publication"),
    ("mapped-surface/private-event-payload/Publication/AgentSession/Publication event RevisionPublished .agentSession : AgentSession", "consumer-build:Publication,private-event-history:Publication"),
    ("mapped-surface/private-event-payload/Publication/BlobDigests/Publication event RevisionPublished .blobDigests : BlobDigests", "consumer-build:Publication,private-event-history:Publication"),
    ("mapped-surface/private-event-payload/Publication/ReplacementRevision/Publication event RevisionWithdrawn .replacement : ReplacementRevision", "consumer-build:Publication,private-event-history:Publication")
  ]
