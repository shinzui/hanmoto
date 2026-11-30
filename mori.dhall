-- Upstream has no release tags; the pin is the commit `mori schema upgrade` selected (2026-11-24).
let Schema =
      https://raw.githubusercontent.com/shinzui/mori-schema/1ed7527a9132dd3f4f2251c2ab7891fadb7006e8/package.dhall
        sha256:30f64b8cbeb90ab5afa76a523b05da707006bc31e886eec0aeb79e36f8b0afa1

let package = \(suffix : Text) ->
      Schema.Package::{
      , name = "hanmoto-${suffix}"
      , path = Some "hanmoto-${suffix}"
      , type = Schema.PackageType.Library
      , language = Schema.Language.Haskell
      }

let documentationProfile = \(exportName : Text) ->
      Some
        ( Schema.ProfileBinding.Published
            Schema.PinnedImport::{
            , publisher = "shinzui/okf-profiles"
            , publisherRef = Some
                Schema.MoriRef::{ namespace = "shinzui", name = "okf-profiles" }
            , export = Some exportName
            , version = Some "v0.25.0"
            , pin = Some
                "sha256:ec74cc6f7b8ee1a5af81ee7fc8804f35cf2c9ba4010671d9e881da72eb6719d3"
            }
        )

in  Schema.Project::{
    , project = Schema.ProjectIdentity::{
      , name = "hanmoto"
      , namespace = "shinzui"
      , type = Schema.PackageType.Application
      , language = Schema.Language.Haskell
      , lifecycle = Schema.Lifecycle.Experimental
      , description = Some
          "Hanmoto (版元) — versioned publication of agent- and human-authored HTML: immutable revisions in GCS, Shomei/En access, revocable guest links, sandboxed serving, optional Mori project URIs."
      , domains =
        [ "Publication", "Document Hosting", "layer:knowledge-format" ]
      , owners = [ "shinzui" ]
      }
    , repos =
      [ Schema.Repo::{
        , name = "hanmoto"
        , github = Some "shinzui/hanmoto"
        , localPath = Some "."
        }
      ]
    , packages =
      [ package "core"
      , package "api"
      , package "client"
      , package "migrations"
      , package "server"
      , package "workers"
      ]
    , apis =
      [ Schema.Api::{
        , name = "hanmoto-api"
        , type = Schema.ApiType.OpenAPI
        , specPath = "docs/openapi.json"
        , owner = "hanmoto-api"
        , ownerRef = Some Schema.MoriRef::{
          , namespace = "shinzui"
          , name = "hanmoto"
          , kind = Some Schema.MoriArtifactKind.Package
          , key = Some "hanmoto-api"
          }
        }
      ]
    , okfBundles =
      [ Schema.OkfBundle::{
        , name = "friction-log"
        , path = "docs/friction-log"
        , okfVersion = "0.2"
        , profile = Some "docs/friction-log/profile.dhall"
        , description = Some "Friction encountered while implementing plans"
        }
      , Schema.OkfBundle::{
        , name = "improvement-requests"
        , path = "docs/improvement-requests"
        , okfVersion = "0.2"
        , profile = Some "docs/improvement-requests/profile.dhall"
        , description = Some
            "Proposed improvements with stable IR handles and verifiable acceptance criteria"
        }
      , Schema.OkfBundle::{
        , name = "user-documentation"
        , path = "docs/user"
        , okfVersion = "0.2"
        , profileBinding = documentationProfile "documentation.userDocumentation"
        , isDocumentation = True
        , description = Some "Guides, reference, and operational procedures for Hanmoto"
        }
      , Schema.OkfBundle::{
        , name = "capabilities"
        , path = "docs/capabilities"
        , okfVersion = "0.2"
        , profileBinding = documentationProfile "coordination.capabilities"
        , description = Some "Implemented Hanmoto capabilities and their verification evidence"
        }
      ]
    , docs =
      [ Schema.DocRef::{
        , key = "readme"
        , kind = Schema.DocKind.Guide
        , audience = Schema.DocAudience.Internal
        , description = Some
            "Hanmoto charter, ownership boundaries, documentation links, and implementation status."
        , location = Schema.DocLocation.LocalFile "README.md"
        }
      , Schema.DocRef::{
        , key = "initial-spec"
        , kind = Schema.DocKind.Spec
        , audience = Schema.DocAudience.Internal
        , description = Some
            "Initial publication, revision, storage, serving, sharing, authorization, integration, and acceptance specification."
        , location = Schema.DocLocation.LocalFile "docs/initial-spec.md"
        }
      ]
    }
