let Schema = https://raw.githubusercontent.com/shinzui/hurl-workbench/a29d26ad5e90aa762de88be18f06fddf67b6d02f/schema/package.dhall
  sha256:15d039bc9c099f0c89cc2e400dc59692ace74f002d21ee60d63065fd0ffce14b

in Schema.Workspace::{
  , schemaVersion = Schema.schemaVersion
  , parameters =
      [ Schema.Parameter::{ name = "base_url", defaultValue = Some "http://127.0.0.1:8080" }
      , Schema.Parameter::{ name = "ui_origin", defaultValue = Some "https://ui.hanmoto.test" }
      , Schema.Parameter::{ name = "collection_id" }
      , Schema.Parameter::{ name = "collection_a" }
      , Schema.Parameter::{ name = "collection_b" }
      , Schema.Parameter::{ name = "collection_page" }
      , Schema.Parameter::{ name = "curator_subject" }
      , Schema.Parameter::{ name = "team_principal" }
      , Schema.Parameter::{ name = "curator_token" , kind = Schema.ParameterKind.Secret }
      , Schema.Parameter::{ name = "teammate_token" , kind = Schema.ParameterKind.Secret }
      , Schema.Parameter::{ name = "publication_id" }
      , Schema.Parameter::{ name = "publication" }
      , Schema.Parameter::{ name = "admin_guest_path" , kind = Schema.ParameterKind.Secret }
      , Schema.Parameter::{ name = "admin_guest_host" }
      , Schema.Parameter::{ name = "admin_share" }
      , Schema.Parameter::{ name = "admin_revision" }
      , Schema.Parameter::{ name = "archived_target" }
      , Schema.Parameter::{ name = "admin_target" }
      , Schema.Parameter::{ name = "administrator_token" , kind = Schema.ParameterKind.Secret }
      , Schema.Parameter::{ name = "administrator_subject" }
      , Schema.Parameter::{ name = "second_size" }
      , Schema.Parameter::{ name = "second_digest" }
      , Schema.Parameter::{ name = "css_size" }
      , Schema.Parameter::{ name = "css_digest" }
      , Schema.Parameter::{ name = "html_size" }
      , Schema.Parameter::{ name = "html_digest" }
      , Schema.Parameter::{ name = "journey_key" }
      , Schema.Parameter::{ name = "journey_third" }
      , Schema.Parameter::{ name = "journey_second" }
      , Schema.Parameter::{ name = "journey_publication" }
      , Schema.Parameter::{ name = "collaborator_token" , kind = Schema.ParameterKind.Secret }
      , Schema.Parameter::{ name = "owner_token" , kind = Schema.ParameterKind.Secret }
      , Schema.Parameter::{ name = "collaborator_subject" }
      , Schema.Parameter::{ name = "owner_subject" }
      , Schema.Parameter::{
        , name = "admin_token"
        , kind = Schema.ParameterKind.Secret
        , environment = Some "HANMOTO_TEST_ADMIN_TOKEN"
        }
      , Schema.Parameter::{
        , name = "manager_token"
        , kind = Schema.ParameterKind.Secret
        , environment = Some "HANMOTO_TEST_MANAGER_TOKEN"
        }
      , Schema.Parameter::{
        , name = "person_token"
        , kind = Schema.ParameterKind.Secret
        , environment = Some "HANMOTO_TEST_PERSON_TOKEN"
        }
      ]
  , fragments =
      [ Schema.Fragment::{ name = "health", path = "tests/api/health.hurl" }
      , Schema.Fragment::{ name = "perimeter", path = "tests/api/perimeter.hurl" }
      , Schema.Fragment::{ name = "collaborators", path = "tests/api/collaborators.hurl" }
      , Schema.Fragment::{ name = "shares", path = "tests/api/shares.hurl" }
      , Schema.Fragment::{ name = "labels", path = "tests/api/labels.hurl" }
      , Schema.Fragment::{ name = "person-upload", path = "tests/api/journeys/person-upload.hurl" }
      , Schema.Fragment::{ name = "person-catalog", path = "tests/api/journeys/person-catalog.hurl" }
      , Schema.Fragment::{ name = "person-management", path = "tests/api/journeys/person-management.hurl" }
      , Schema.Fragment::{ name = "administrator", path = "tests/api/journeys/administrator.hurl" }
      , Schema.Fragment::{ name = "administration", path = "tests/api/administration.hurl" }
      , Schema.Fragment::{ name = "activity", path = "tests/api/activity.hurl" }
      , Schema.Fragment::{ name = "collections", path = "tests/api/collections.hurl" }
      , Schema.Fragment::{ name = "collection-membership", path = "tests/api/collection-membership.hurl" }
      , Schema.Fragment::{ name = "collection-journey", path = "tests/api/journeys/collections.hurl" }
      , Schema.Fragment::{ name = "publications", path = "tests/api/publications.hurl" }
      ]
  , workflows =
      [ Schema.Workflow::{ name = "health", fragments = [ "health" ], parameters = [ "base_url" ] }
      , Schema.Workflow::{ name = "perimeter", fragments = [ "perimeter" ], parameters = [ "base_url", "ui_origin" ] }
      , Schema.Workflow::{ name = "collaborators", fragments = [ "collaborators" ], parameters = [ "base_url", "manager_token", "publication" ] }
      , Schema.Workflow::{ name = "shares", fragments = [ "shares" ], parameters = [ "base_url", "manager_token", "publication" ] }
      , Schema.Workflow::{ name = "labels", fragments = [ "labels" ], parameters = [ "base_url", "manager_token", "publication" ] }
      , Schema.Workflow::{ name = "person-journey", fragments = [ "person-upload", "person-catalog", "person-management" ], parameters = [ "base_url", "owner_subject", "collaborator_subject", "owner_token", "collaborator_token", "journey_publication", "journey_second", "journey_third", "journey_key", "html_digest", "html_size", "css_digest", "css_size", "second_digest", "second_size" ] }
      , Schema.Workflow::{ name = "administrator-journey", fragments = [ "administrator" ], parameters = [ "base_url", "owner_subject", "collaborator_subject", "owner_token", "collaborator_token", "administrator_subject", "administrator_token", "journey_key", "admin_target", "archived_target", "admin_revision", "admin_share", "admin_guest_host", "admin_guest_path" ] }
      , Schema.Workflow::{ name = "administration", fragments = [ "administration" ], parameters = [ "base_url", "admin_token", "publication" ] }
      , Schema.Workflow::{ name = "activity", fragments = [ "activity" ], parameters = [ "base_url", "manager_token", "publication" ] }
      , Schema.Workflow::{ name = "collections", fragments = [ "collections" ], parameters = [ "base_url", "person_token", "collection_id" ] }
      , Schema.Workflow::{ name = "collection-membership", fragments = [ "collection-membership" ], parameters = [ "base_url", "person_token", "publication_id", "collection_id" ] }
      , Schema.Workflow::{ name = "collection-journey", fragments = [ "collection-journey" ], parameters = [ "collection_a", "collection_b", "collection_page", "curator_subject", "team_principal", "curator_token", "teammate_token", "base_url", "journey_key", "owner_subject", "collaborator_subject", "owner_token", "collaborator_token", "administrator_token", "html_digest", "html_size", "css_digest", "css_size" ] }
      , Schema.Workflow::{ name = "publications", fragments = [ "publications" ], parameters = [ "base_url", "person_token", "publication_id" ] }
      ]
  , recipes =
      [ Schema.Recipe::{ name = "health", workflow = "health", safety = Schema.Safety.ReadOnly }
      , Schema.Recipe::{ name = "perimeter", workflow = "perimeter", safety = Schema.Safety.ReadOnly }
      , Schema.Recipe::{ name = "collaborators", workflow = "collaborators", safety = Schema.Safety.ReadOnly }
      , Schema.Recipe::{ name = "shares", workflow = "shares", safety = Schema.Safety.ReadOnly }
      , Schema.Recipe::{ name = "labels", workflow = "labels", safety = Schema.Safety.ReadOnly }
      , Schema.Recipe::{ name = "person-journey", workflow = "person-journey", safety = Schema.Safety.Mutating }
      , Schema.Recipe::{ name = "administrator-journey", workflow = "administrator-journey", safety = Schema.Safety.Mutating }
      , Schema.Recipe::{ name = "administration", workflow = "administration", safety = Schema.Safety.Mutating }
      , Schema.Recipe::{ name = "activity", workflow = "activity", safety = Schema.Safety.ReadOnly }
      , Schema.Recipe::{ name = "collections", workflow = "collections", safety = Schema.Safety.Mutating }
      , Schema.Recipe::{ name = "collection-membership", workflow = "collection-membership", safety = Schema.Safety.Mutating }
      , Schema.Recipe::{ name = "collection-journey", workflow = "collection-journey", safety = Schema.Safety.Mutating }
      , Schema.Recipe::{ name = "publications", workflow = "publications", safety = Schema.Safety.Mutating }
      ]
  , suites =
      [ Schema.Suite::{ name = "smoke", runs = [ Schema.RunReference.Recipe "health" ], failFast = True }
      , Schema.Suite::{ name = "interface", runs = [ Schema.RunReference.Recipe "person-journey" ], failFast = True }
      , Schema.Suite::{ name = "perimeter", runs = [ Schema.RunReference.Recipe "perimeter" ], failFast = True }
      ]
}
