-- DDD model for hanmoto, bootstrapped on 2026-12-16 from domain/hanmoto.keiro-workspace
-- (2 member specs), README.md, docs/initial-spec.md, docs/adr/, docs/user/ and the hand-written
-- server, gateway and worker modules.
-- Every inferred value carries a `-- REVIEW:` comment.
let Ddd =
      https://raw.githubusercontent.com/shinzui/mori-schema/b8e715402b0f2174763590946d4573d32d292ca0/extensions/ddd/package.dhall
        sha256:161f306c24b3585cb7615bd9a6010758215f6284867fc3073442fbfe02c9edc6

let Schema =
      https://raw.githubusercontent.com/shinzui/mori-schema/b8e715402b0f2174763590946d4573d32d292ca0/package.dhall
        sha256:04ed841410adb9a6c574b903aa10633127b3f0ba4344a242f434f6482a5f6886

let command =
      \(message : Text) ->
        Ddd.CoordinationMessage::{ message, kind = Ddd.MessageKind.Command }

let contextOf =
      \(project : Text) ->
      \(key : Text) ->
        Schema.MoriRef::{
        , namespace = "shinzui"
        , name = project
        , kind = Some Schema.MoriArtifactKind.DddContext
        , key = Some key
        }

let hanmotoContext = contextOf "hanmoto" "hanmoto"

let term =
      \(name : Text) ->
      \(definition : Text) ->
        Ddd.GlossaryTerm::{ term = name, definition, context = Some "hanmoto" }

in  Ddd.DddModel::{
    , -- evidence: mori.dhall:39 (domains); docs/initial-spec.md:65
      domain = Some "Publication"
    , subdomains =
      [ -- evidence: docs/initial-spec.md:65-70 (one context, so one subdomain)
        Ddd.Subdomain::{
        , key = "publication-hosting"
        , -- REVIEW: inferred; named from mori.dhall:39 ("Publication", "Document Hosting")
          name = "Publication Hosting"
        , -- REVIEW: inferred; no doc classifies the subdomain, and this is the only thing the service does
          kind = Ddd.SubdomainKind.Core
        , description = Some
            "Publications of authored HTML, their immutable revisions, who may see which revision, and the links that let guests in."
        }
      ]
    , contexts =
      [ -- evidence: domain/hanmoto.keiro-workspace (service hanmoto); docs/initial-spec.md:65-66 (name);
        -- README.md:3-6 and :64-70, docs/initial-spec.md:83-86 (purpose)
        Ddd.BoundedContext::{
        , key = "hanmoto"
        , name = "Publication"
        , purpose = Some
            "Let agents and people publish HTML pages with a stable identity and immutable revisions, and decide who may see which revision. It does not author, edit, or judge the content it publishes."
        , subdomain = Some "publication-hosting"
        , -- REVIEW: inferred; mori.dhall:35 declares the lifecycle Experimental
          status = Some Ddd.ContextStatus.Emerging
        }
      ]
    , aggregates =
      [ -- evidence: domain/hanmoto/publication.keiro:34 (aggregate Publication)
        -- keiro: mori://shinzui/hanmoto/keiro/aggregates/hanmoto/Publication
        Ddd.Aggregate::{
        , key = "publication"
        , name = "Publication"
        , context = Some "hanmoto"
        , contextRef = Some hanmotoContext
        , -- docs/initial-spec.md:93-96 and :123-125
          description = Some
            "Something a person or agent published: its accountable owner, its immutable revisions, the one that is current, its labels, and an optional place in a Mori project. It is active, archived, or erased."
        , commands =
          [ "Create"
          , "Retitle"
          , "TransferOwner"
          , "CommitRevision"
          , "SetCurrent"
          , "SetLabel"
          , "Withdraw"
          , "Archive"
          , "Restore"
          , "Erase"
          , "Associate"
          , "Dissociate"
          ]
        , events =
          [ "PublicationCreated"
          , "PublicationRetitled"
          , "PublicationOwnershipTransferred"
          , "RevisionPublished"
          , "CurrentRevisionChanged"
          , "RevisionLabelled"
          , "RevisionWithdrawn"
          , "PublicationArchived"
          , "PublicationRestored"
          , "PublicationErased"
          , "PublicationAssociated"
          , "PublicationDissociated"
          ]
        , invariants =
          [ -- docs/initial-spec.md:129-130
            "A revision never changes; a correction is a new revision."
          , -- docs/initial-spec.md:98; hanmoto-core/src/Hanmoto/Publication/Store.hs:312-313
            "Revisions are numbered from 1 in the order they are published."
          , -- docs/initial-spec.md:137-138; hanmoto-core/src/Hanmoto/Publication/Store.hs:308-309
            "Publishing content identical to the current revision adds no revision."
          , -- docs/initial-spec.md:131-134; hanmoto-core/src/Hanmoto/Publication/Store.hs:371-376
            "A publisher who states which revision they expect to be current is refused when another one is."
          , -- docs/initial-spec.md:148; hanmoto-core/src/Hanmoto/Publication/Store.hs:290-293 and :331
            "The current revision is never a withdrawn one."
          , -- docs/initial-spec.md:148-149; hanmoto-core/src/Hanmoto/Publication/Store.hs:345-349
            "Withdrawing the current revision either names another revision that is not withdrawn to replace it or leaves the publication with no current revision."
          , -- hanmoto-core/src/Hanmoto/Publication/Store.hs:343
            "A withdrawal always gives a reason."
          , -- domain/hanmoto/publication.keiro:98-126; hanmoto-core/src/Hanmoto/Publication/Store.hs:305, :329, :337 and :359
            "An archived publication accepts no new revision, no change of current revision, no label, and no project association until it is restored."
          , -- domain/hanmoto/publication.keiro:136-141; docs/initial-spec.md:124-125
            "Erasure is final: an erased publication accepts no further change."
          , -- docs/initial-spec.md:320-321; docs/adr/015-associate-publications-with-canonical-mori-projects.md:23-26
            "A publication belongs to at most one project, and no other publication in that project has its slug."
          , -- hanmoto-server/src/Hanmoto/Server/Management.hs:693; hanmoto-core/src/Hanmoto/Publication/Store.hs:299 and :369
            "A publication always has a title until it is erased."
          , -- hanmoto-server/src/Hanmoto/Server/Management.hs:694-698 and :738; docs/adr/005-gate-management-on-publication-authority.md:40-42
            "The accountable owner is a person or a team, never an agent, and an agent without one cannot publish something new."
          , -- docs/initial-spec.md:136; hanmoto-core/src/Hanmoto/Publication/Store.hs:237-242
            "Repeating a request with the same operation key returns the first result, and reusing the key for a different request is refused."
          ]
        }
      , -- evidence: docs/initial-spec.md:116-118 and :281-302; hanmoto-server/src/Hanmoto/Server/ShareStore.hs:41-160
        -- REVIEW: inferred; hand-written and stored as rows, modelled as an aggregate because it has its
        -- own identity, lifecycle and facts
        Ddd.Aggregate::{
        , key = "share-link"
        , name = "Share Link"
        , context = Some "hanmoto"
        , contextRef = Some hanmotoContext
        , description = Some
            "A revocable, expiring link that lets a guest view one publication, either pinned to one revision or following the current one."
        , -- REVIEW: inferred; the two operation names in docs/openapi.json:7440 and :7582
          commands = [ "CreateShare", "RevokeShare" ]
        , -- hanmoto-core/src/Hanmoto/Integration/Events.hs:113-114
          events = [ "ShareLinkCreated", "ShareLinkRevoked" ]
        , invariants =
          [ -- docs/initial-spec.md:285-286; hanmoto-server/src/Hanmoto/Server/Management.hs:601-605
            "A link is pinned to one revision unless its creator explicitly chose to follow the current one."
          , -- docs/initial-spec.md:288-289; hanmoto-server/src/Hanmoto/Server/Management.hs:596-598
            "Every link expires, and never later than the deployment's maximum lifetime, 90 days by default."
          , -- docs/initial-spec.md:283-284; docs/adr/007-record-share-lifecycle-and-bound-redemption.md:14-19
            "The secret in a link is shown once, at creation, and cannot be recovered."
          , -- docs/adr/007-record-share-lifecycle-and-bound-redemption.md:14-16; hanmoto-server/src/Hanmoto/Server/Management.hs:628-635
            "A link works only after its guest relationship has been confirmed."
          , -- docs/initial-spec.md:290-291; hanmoto-server/src/Hanmoto/Server/Management.hs:589-592
            "An external link needs a permission of its own, which being able to view the publication does not give."
          , -- docs/initial-spec.md:293-296; hanmoto-server/src/Hanmoto/Server/Management.hs:656-668
            "A guest gets in only while the link is active and unexpired, the publication is active, and the revision is not withdrawn."
          , -- docs/initial-spec.md:298-300; docs/adr/007-record-share-lifecycle-and-bound-redemption.md:39-41
            "A revoked link admits no new visit; a page already open stays readable until its view grant ends."
          , -- hanmoto-core/src/Hanmoto/Publication/Store.hs:504
            "Erasing a publication revokes all its links."
          ]
        }
      ]
    , processManagers =
      [ -- evidence: hanmoto-server/src/Hanmoto/Server/Management.hs:715-789;
        -- hanmoto-server/src/Hanmoto/Server/RoleJournal.hs:40-110;
        -- docs/adr/005-gate-management-on-publication-authority.md:24-27; hand-written, so no keiro
        -- implementationRef
        -- REVIEW: inferred; a process manager because an accepted change is stored before En is asked to
        -- apply it, and a later request finishes it
        Ddd.ProcessManager::{
        , key = "role-change"
        , -- REVIEW: inferred; the code calls the record a role intent and the ADR a role journal
          name = "Role change"
        , context = "hanmoto"
        , contextRef = Some hanmotoContext
        , description = Some
            "Keeps a publication's roles in En and its recorded owner in step. It stores the requested change first, applies it in En, then records the result and, for a transfer, the new owner. If it is interrupted, the next role change on that publication finishes it first."
        , -- hanmoto-server/src/Hanmoto/Server/RoleJournal.hs:40-48; hanmoto-migrations/migrations/application/0004-publication-provisioning.sql:7-16
          durableState =
          [ "publication, requesting principal and agent session"
          , "operation key and a digest of the request"
          , "the roles to grant and remove"
          , "the new owner, for a transfer"
          , "the result, once finished"
          ]
        , correlationKeys = [ "publication", "actor", "operationKey" ]
        , -- hanmoto-migrations/migrations/application/0004-publication-provisioning.sql:15-18
          correlationRule =
            "One instance per accepted request, and at most one unfinished instance per publication"
        , -- hanmoto-server/src/Hanmoto/Server/Management.hs:760-788; docs/adr/005-gate-management-on-publication-authority.md:27
          transactionBoundary =
            "The requested change commits first. En applies all its relationship changes in one batch. The result then commits, in the same transaction as the ownership event when the owner changes."
        , -- hanmoto-server/src/Hanmoto/Server/Management.hs:749-754; hanmoto-server/src/Hanmoto/Server/En.hs:41-45
          idempotencyStrategy =
            "A repeated request returns the recorded result, and the same key with a different request is refused. Granting a role that is held or removing one that is not changes nothing, so the batch can be applied again."
        , -- hanmoto-server/src/Hanmoto/Server/Management.hs:744-747
          retryPolicy =
            "There is no timer. An unfinished change is applied again when the next role change or transfer on the publication arrives, whoever asks for it."
        , -- REVIEW: inferred from hanmoto-server/src/Hanmoto/Server/Management.hs:744-748; no doc describes a change that can never be applied
          deadLetterPolicy =
            "Nothing is set aside: an unfinished change that keeps failing also blocks every later role change on the publication"
        , -- REVIEW: inferred; no operator procedure is documented
          repairProcedure =
            "Repeat the request, or make any role change on the publication, once En can be reached"
        , -- REVIEW: inferred from hanmoto-server/src/Hanmoto/Server/RoleJournal.hs:52-110 and hanmoto-core/src/Hanmoto/Publication/Store.hs:503
          replayEvidence =
            "There is no coordinator stream: the stored request and its result are authoritative until the publication is erased, which deletes them"
        , -- docs/openapi.json:6965 and :5971 (operations setPublicationRole, transferPublicationOwner)
          consumes =
          [ command "SetPublicationRole", command "TransferPublicationOwner" ]
        , -- hanmoto-server/src/Hanmoto/Server/Management.hs:771 (En) and :780 (the aggregate command)
          emits = [ command "POST /v1/relationships", command "TransferOwner" ]
        , implementation = Some
            "changeRole and applyRole in Hanmoto.Server.Management, storing through Hanmoto.Server.RoleJournal, inside the hanmoto-server executable"
        , flows = [ "transfer-ownership" ]
        }
      ]
    , mappings =
      [ -- evidence: docs/initial-spec.md:71; hanmoto-server/src/Hanmoto/Server/Shomei.hs:32-72. Shomei has
        -- no registered DDD model.
        Ddd.ContextMapping::{
        , upstream = "mori://shinzui/shomei"
        , downstream = "hanmoto"
        , downstreamRef = Some hanmotoContext
        , -- REVIEW: inferred; Hanmoto uses Shomei's subjects, sessions and scopes as they are
          pattern = Ddd.RelationshipPattern.Conformist
        , notes = Some
            "Access tokens of people and agents introspected over HTTP on each management request, browser sign-in for the viewer, and client-credentials tokens for calling Meibo."
        }
      , -- evidence: docs/initial-spec.md:73 and :247-269; hanmoto-server/src/Hanmoto/Server/En.hs:31-87;
        -- config/publication.en. En has no registered DDD model.
        Ddd.ContextMapping::{
        , upstream = "mori://shinzui/en"
        , downstream = "hanmoto"
        , downstreamRef = Some hanmotoContext
        , -- REVIEW: inferred; an adapter turns Hanmoto's own roles and permissions into En relationships and checks
          pattern = Ddd.RelationshipPattern.AnticorruptionLayer
        , notes = Some
            "Permission checks, visible-publication lookup, and role, guest and team relationships over HTTP, against a publication schema that Hanmoto supplies. After startup, a background loop links publications to the deployment policy where that relationship is missing."
        }
      , -- evidence: docs/initial-spec.md:72; README.md:144-146; hanmoto-server/src/Hanmoto/Server/Meibo.hs:1-18;
        -- hanmoto-server/app/Standalone.hs:357-379 (the roster loop)
        Ddd.ContextMapping::{
        , upstream = "meibo"
        , upstreamRef = Some (contextOf "meibo" "meibo")
        , downstream = "hanmoto"
        , downstreamRef = Some hanmotoContext
        , -- REVIEW: inferred; owners and team members are translated into Hanmoto's own subjects
          pattern = Ddd.RelationshipPattern.AnticorruptionLayer
        , notes = Some
            "An agent's accountable owner, read over HTTP when it creates a publication, and the members of owning teams, polled and mirrored into En. Off unless configured."
        }
      , -- evidence: docs/initial-spec.md:320-323; hanmoto-server/src/Hanmoto/Server/Mori.hs:1-6 and :47-86;
        -- docs/adr/015-associate-publications-with-canonical-mori-projects.md:28-32
        Ddd.ContextMapping::{
        , -- REVIEW: inferred; Mori's registered model has two contexts, and registry is the one that owns projects
          upstream = "registry"
        , upstreamRef = Some (contextOf "mori" "registry")
        , downstream = "hanmoto"
        , downstreamRef = Some hanmotoContext
        , -- REVIEW: inferred; an adapter reduces the resolver's answer to one canonical project reference
          pattern = Ddd.RelationshipPattern.AnticorruptionLayer
        , notes = Some
            "Project reference resolution over HTTP when a publication is associated. Publishing without an association never calls Mori."
        }
      , -- evidence: docs/adr/016-feed-project-indexes-from-a-commit-ordered-association-log.md:17-34;
        -- mori://shinzui/mori/okf/improvement-requests/concepts/IR-74 (completed)
        Ddd.ContextMapping::{
        , upstream = "hanmoto"
        , upstreamRef = Some hanmotoContext
        , -- REVIEW: inferred; registry is the context that resolves references, so it holds the index
          downstream = "registry"
        , downstreamRef = Some (contextOf "mori" "registry")
        , -- REVIEW: inferred; a supported feed for any project index, not one made for Mori
          pattern = Ddd.RelationshipPattern.OpenHostService
        , notes = Some
            "A resumable feed of association changes over HTTP, from which Mori keeps its index of publication references. Open only to principals allowed to index."
        }
      , -- evidence: docs/improvement-requests/resolve-a-publication-reference-under-the-callers-own-authority.md:30-52;
        -- docs/adr/018-serve-facts-from-a-commit-ordered-log-and-relay-them-to-kafka.md:17-32. Shiori's model
        -- declares this edge from its side as AnticorruptionLayer.
        Ddd.ContextMapping::{
        , upstream = "hanmoto"
        , upstreamRef = Some hanmotoContext
        , downstream = "shiori"
        , downstreamRef = Some (contextOf "shiori" "shiori")
        , -- REVIEW: inferred; the general read API and public facts, with nothing made for Shiori
          pattern = Ddd.RelationshipPattern.OpenHostService
        , notes = Some
            "Association resolution and publication read over HTTP when a publication is marked, and the PublicationErased, PublicationProjectAssociated and PublicationProjectDissociated facts on topic hanmoto.publications.v1."
        }
      , -- evidence: docs/initial-spec.md:395-396; hanmoto-core/src/Hanmoto/Integration/Events.hs:96-118;
        -- docs/user/publication-api.md:96; mori://shinzui/kawa/okf/improvement-requests/concepts/IR-7
        -- (proposed) and mori://shinzui/kawa/okf/improvement-requests/concepts/IR-12 (proposed)
        Ddd.ContextMapping::{
        , upstream = "hanmoto"
        , upstreamRef = Some hanmotoContext
        , -- REVIEW: inferred; Hanmoto publishes the facts, but both of Kawa's requests for mapping them are still proposed
          downstream = "kawa"
        , downstreamRef = Some (contextOf "kawa" "kawa")
        , -- REVIEW: inferred; a versioned, documented family of 13 facts that any consumer may read
          pattern = Ddd.RelationshipPattern.PublishedLanguage
        , notes = Some
            "Publication, revision and share facts on topic hanmoto.publications.v1, also readable over HTTP. Payloads never carry titles, notes or content. Kafka delivery needs the worker to be running."
        }
      , -- evidence: docs/initial-spec.md:400-401; docs/adr/008-consume-platform-buckets-and-rotating-key-sets.md:32-57;
        -- hanmoto-server/gateway/Hanmoto/Gateway/Kansoku.hs:121-190. Kansoku has no registered DDD model.
        Ddd.ContextMapping::{
        , upstream = "mori://shinzui/kansoku"
        , downstream = "hanmoto"
        , downstreamRef = Some hanmotoContext
        , -- REVIEW: inferred; Hanmoto sends page views in Kansoku's own event format
          pattern = Ddd.RelationshipPattern.Conformist
        , notes = Some
            "One page view sent over HTTP for each completed delivery of a page, if the publication allows analytics. Views can be lost. Off unless configured."
        }
      , -- evidence: docs/improvement-requests/list-share-links-across-publications.md:36;
        -- docs/user/build-a-management-interface.md:4; hanmoto-ui declares a dependency on this project.
        -- It has no registered DDD model.
        Ddd.ContextMapping::{
        , upstream = "hanmoto"
        , upstreamRef = Some hanmotoContext
        , downstream = "mori://shinzui/hanmoto-ui"
        , -- REVIEW: inferred; a documented management API for any interface
          pattern = Ddd.RelationshipPattern.OpenHostService
        , notes = Some
            "The management API over HTTP, called by the web console for previewing, sharing and administering publications."
        }
      ]
    , flows =
      [ -- evidence: docs/initial-spec.md:131-138; hanmoto-server/src/Hanmoto/Server/Management.hs:998-1060;
        -- docs/openapi.json:7715, :7857 and :6113 (operations prepareUpload, uploadFile, publishRevision)
        Ddd.MessageFlow::{
        , key = "publish-a-revision"
        , name = "An author publishes a revision"
        , description = Some
            "A person or agent declares the files of a page, uploads them, and publishes them as a new revision, which becomes current unless they ask otherwise. The fact RevisionPublished then goes out on topic hanmoto.publications.v1. A project association requested at the same time runs afterwards, and its failure does not undo the revision."
        , steps =
          [ Ddd.FlowStep::{
            , order = 1
            , message = "PrepareUpload"
            , kind = Ddd.MessageKind.Command
            , from = "author"
            , to = "hanmoto"
            , contents = Some "entry file; path, digest, size and media type of each file"
            }
          , Ddd.FlowStep::{
            , order = 2
            , message = "POST /v1/check"
            , kind = Ddd.MessageKind.Query
            , from = "hanmoto"
            , to = "mori://shinzui/en"
            }
          , Ddd.FlowStep::{
            , order = 3
            , message = "UploadFile"
            , kind = Ddd.MessageKind.Command
            , from = "author"
            , to = "hanmoto"
            }
          , Ddd.FlowStep::{
            , order = 4
            , message = "PublishRevision"
            , kind = Ddd.MessageKind.Command
            , from = "author"
            , to = "hanmoto"
            , contents = Some
                "upload, message, expected current revision, whether to make it current"
            }
          , Ddd.FlowStep::{
            , order = 5
            , message = "CommitRevision"
            , kind = Ddd.MessageKind.Command
            , from = "hanmoto"
            , to = "hanmoto"
            }
          , Ddd.FlowStep::{
            , order = 6
            , message = "RevisionPublished"
            , kind = Ddd.MessageKind.Event
            , from = "hanmoto"
            , to = "hanmoto"
            , contents = Some
                "revisionId, sequence, contentDigest, setCurrent, actor, agentSession"
            }
          ]
        }
      , -- evidence: hanmoto-server/src/Hanmoto/Server/Management.hs:728-789;
        -- docs/openapi.json:5971 (operation transferPublicationOwner)
        Ddd.MessageFlow::{
        , key = "transfer-ownership"
        , name = "A publication changes owner"
        , description = Some
            "The role-change coordinator stores the request, swaps the owner in En, and records the new owner. Granting or removing any other role makes the first two hops only, because roles other than owner are kept in En alone. Ownership transfers are not published as facts."
        , steps =
          [ Ddd.FlowStep::{
            , order = 1
            , message = "TransferPublicationOwner"
            , kind = Ddd.MessageKind.Command
            , from = "owner"
            , to = "hanmoto"
            }
          , Ddd.FlowStep::{
            , order = 2
            , message = "POST /v1/relationships"
            , kind = Ddd.MessageKind.Command
            , from = "hanmoto"
            , to = "mori://shinzui/en"
            , contents = Some "grant the new owner, remove the old one"
            }
          , Ddd.FlowStep::{
            , order = 3
            , message = "TransferOwner"
            , kind = Ddd.MessageKind.Command
            , from = "hanmoto"
            , to = "hanmoto"
            }
          , Ddd.FlowStep::{
            , order = 4
            , message = "PublicationOwnershipTransferred"
            , kind = Ddd.MessageKind.Event
            , from = "hanmoto"
            , to = "hanmoto"
            , contents = Some "owner, actor, timestamp"
            }
          ]
        }
      , -- evidence: docs/initial-spec.md:281-302; hanmoto-server/src/Hanmoto/Server/Management.hs:587-676;
        -- docs/openapi.json:7440 and :7582 (operations createShare, revokeShare)
        Ddd.MessageFlow::{
        , key = "share-with-a-guest"
        , name = "A guest reads a shared publication"
        , description = Some
            "A manager creates a link and passes its URL to a guest. Each visit is checked against the link, the publication, the revision and En before the guest gets a short-lived view grant. Revoking the link ends new visits at once, before the relationship is removed from En."
        , steps =
          [ Ddd.FlowStep::{
            , order = 1
            , message = "CreateShare"
            , kind = Ddd.MessageKind.Command
            , from = "manager"
            , to = "hanmoto"
            , contents = Some
                "audience, pinned revision or follow current, expiry, note"
            }
          , Ddd.FlowStep::{
            , order = 2
            , message = "POST /v1/relationships"
            , kind = Ddd.MessageKind.Command
            , from = "hanmoto"
            , to = "mori://shinzui/en"
            }
          , Ddd.FlowStep::{
            , order = 3
            , message = "ShareLinkCreated"
            , kind = Ddd.MessageKind.Event
            , from = "hanmoto"
            , to = "hanmoto"
            , contents = Some
                "share, publication, audience, revision, followCurrent, expiresAt"
            }
          , Ddd.FlowStep::{
            , order = 4
            , message = "GET /s/{token}"
            , kind = Ddd.MessageKind.Query
            , from = "guest"
            , to = "hanmoto"
            }
          , Ddd.FlowStep::{
            , order = 5
            , message = "POST /v1/check"
            , kind = Ddd.MessageKind.Query
            , from = "hanmoto"
            , to = "mori://shinzui/en"
            }
          , Ddd.FlowStep::{
            , order = 6
            , message = "RevokeShare"
            , kind = Ddd.MessageKind.Command
            , from = "manager"
            , to = "hanmoto"
            }
          , Ddd.FlowStep::{
            , order = 7
            , message = "ShareLinkRevoked"
            , kind = Ddd.MessageKind.Event
            , from = "hanmoto"
            , to = "hanmoto"
            }
          , Ddd.FlowStep::{
            , order = 8
            , message = "POST /v1/relationships"
            , kind = Ddd.MessageKind.Command
            , from = "hanmoto"
            , to = "mori://shinzui/en"
            }
          ]
        }
      , -- evidence: hanmoto-server/src/Hanmoto/Server/Management.hs:1068-1117;
        -- docs/adr/016-feed-project-indexes-from-a-commit-ordered-association-log.md:17-34;
        -- docs/openapi.json:4694 and :2947 (operations associatePublication, listAssociationChanges)
        Ddd.MessageFlow::{
        , key = "associate-with-a-project"
        , name = "A publication gets a Mori reference"
        , description = Some
            "An author gives a publication a slug in a Mori project. Hanmoto asks Mori for the project's canonical reference, stores the association, and adds it to the feed that Mori reads to resolve publication references."
        , steps =
          [ Ddd.FlowStep::{
            , order = 1
            , message = "AssociatePublication"
            , kind = Ddd.MessageKind.Command
            , from = "author"
            , to = "hanmoto"
            , contents = Some "project, slug"
            }
          , Ddd.FlowStep::{
            , order = 2
            , message = "GET /v1/refs/resolve"
            , kind = Ddd.MessageKind.Query
            , from = "hanmoto"
            , to = "registry"
            }
          , Ddd.FlowStep::{
            , order = 3
            , message = "Associate"
            , kind = Ddd.MessageKind.Command
            , from = "hanmoto"
            , to = "hanmoto"
            }
          , Ddd.FlowStep::{
            , order = 4
            , message = "PublicationAssociated"
            , kind = Ddd.MessageKind.Event
            , from = "hanmoto"
            , to = "hanmoto"
            }
          , Ddd.FlowStep::{
            , order = 5
            , message = "GET /v1/associations"
            , kind = Ddd.MessageKind.Query
            , from = "registry"
            , to = "hanmoto"
            , contents = Some
                "publication, state, project, slug, lifecycle, current revision"
            }
          ]
        }
      , -- evidence: docs/initial-spec.md:123-125; hanmoto-core/src/Hanmoto/Publication/Store.hs:494-504;
        -- docs/openapi.json:3570 (operation erasePublication); Shiori's model (flow publication-erased)
        Ddd.MessageFlow::{
        , key = "erase-a-publication"
        , name = "An owner erases a publication"
        , description = Some
            "Erasure deletes the title, labels, association, activity and role records, and revokes every share link. The published fact names only the publication, and earlier facts about it are removed from the feed. Shiori then erases the marks on it, when its intake is switched on."
        , steps =
          [ Ddd.FlowStep::{
            , order = 1
            , message = "ErasePublication"
            , kind = Ddd.MessageKind.Command
            , from = "owner"
            , to = "hanmoto"
            }
          , Ddd.FlowStep::{
            , order = 2
            , message = "Erase"
            , kind = Ddd.MessageKind.Command
            , from = "hanmoto"
            , to = "hanmoto"
            }
          , Ddd.FlowStep::{
            , order = 3
            , message = "PublicationErased"
            , kind = Ddd.MessageKind.Event
            , from = "hanmoto"
            , to = "shiori"
            , contents = Some "publication, actor, occurredAt"
            }
          ]
        }
      , -- evidence: docs/adr/006-bind-view-grants-to-isolated-origins.md:50-56;
        -- hanmoto-server/gateway/Hanmoto/Gateway/Kansoku.hs:91-108 and :175-251;
        -- docs/openapi.json:6682 (operation issueViewGrant)
        Ddd.MessageFlow::{
        , key = "count-a-view"
        , name = "A page view is counted"
        , description = Some
            "A reader gets a view grant and opens the page. When the whole page has been delivered, Hanmoto checks that the publication allows analytics and sends Kansoku one page view, trying up to three times. A view is an observation, not a publication fact, and one that cannot be sent is dropped."
        , steps =
          [ Ddd.FlowStep::{
            , order = 1
            , message = "IssueViewGrant"
            , kind = Ddd.MessageKind.Command
            , from = "reader"
            , to = "hanmoto"
            }
          , Ddd.FlowStep::{
            , order = 2
            , message = "page_view"
            , kind = Ddd.MessageKind.Event
            , from = "hanmoto"
            , to = "mori://shinzui/kansoku"
            , contents = Some "eventId, occurredAt, url, publication, revision"
            }
          ]
        }
      ]
    , glossary =
      [ -- docs/initial-spec.md:93-96; README.md:59-62
        term
          "Publication"
          "Something published under a stable identity, with a title, an accountable owner, revisions, and at most one current revision."
      , -- docs/initial-spec.md:98-101
        term
          "Revision"
          "One immutable version of a publication's content, numbered from 1 within the publication."
      , -- docs/initial-spec.md:103-106
        term
          "Manifest"
          "A revision's content: the entry page and the list of files, each with its path, digest, size and media type."
      , -- docs/initial-spec.md:105-106
        term
          "Content digest"
          "The fingerprint of a revision's manifest. Two revisions with the same content digest have identical content."
      , -- docs/initial-spec.md:139-143
        term
          "Current revision"
          "The revision readers see when they ask for no particular one. Moving it back to an earlier revision is how a rollback is done."
      , -- docs/initial-spec.md:95-96
        term
          "Draft"
          "A publication with no current revision. It serves nothing."
      , -- docs/initial-spec.md:113-114
        term
          "Label"
          "A name that points to one revision. A label can be moved, and every move is recorded."
      , -- docs/initial-spec.md:144-149
        term
          "Withdrawal"
          "Removing one revision from serving, for example because it exposed a secret. The history keeps who withdrew it and why, not the content."
      , -- docs/initial-spec.md:123-124
        term
          "Archived"
          "The state in which only managers can view a publication and its share links stop working, until it is restored."
      , -- docs/initial-spec.md:124-125 and :310-311
        term
          "Tombstone"
          "What remains of an erased publication: its identity, who erased it, and when."
      , -- docs/initial-spec.md:116-118
        term
          "Share link"
          "A revocable, expiring link that lets a guest view one publication, pinned to one revision or following the current one."
      , -- docs/initial-spec.md:120-121
        term
          "View grant"
          "A short-lived signed token that lets one viewer load one revision. It is made on demand and never stored."
      , -- docs/initial-spec.md:293-305
        term
          "Guest"
          "Someone who views a publication through a share link. A guest has no identity and cannot comment."
      , -- docs/initial-spec.md:320-323
        term
          "Project association"
          "The optional link between a publication and one Mori project, with a slug that is unique in that project."
      , -- docs/initial-spec.md:342-345
        term
          "Source provenance"
          "A record of where a revision's content came from, such as a repository, path and commit."
      , -- docs/initial-spec.md:374-377
        term
          "Canonical text"
          "The text extracted from a revision's entry page when it is published, used to find a quoted passage in any revision."
      , -- docs/initial-spec.md:136
        term
          "Operation key"
          "A key the caller chooses for a change, so that repeating the request returns the original result."
      ]
    , verification = Some Ddd.Verification::{
      , lastReviewed = Some
          "2026-12-16 (bootstrapped from keiro-dsl; not yet reviewed)"
      , notes = Some
          "1 subdomain, 1 context, 2 aggregates, 1 process manager, 9 mappings, 6 flows, 17 glossary terms; 22 REVIEW markers. Sources: domain/hanmoto.keiro-workspace, README.md, docs/initial-spec.md, docs/adr/, docs/user/, docs/openapi.json, hanmoto-core, hanmoto-server, hanmoto-workers."
      }
    }
