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
      ]
    , docs =
      [ Schema.DocRef::{
        , key = "readme"
        , kind = Schema.DocKind.Guide
        , audience = Schema.DocAudience.Internal
        , description = Some
            "Hanmoto charter, the meaning of the name, ownership boundaries, and specification-stage status."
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
