let Schema = https://raw.githubusercontent.com/shinzui/hurl-workbench/a29d26ad5e90aa762de88be18f06fddf67b6d02f/schema/package.dhall
  sha256:15d039bc9c099f0c89cc2e400dc59692ace74f002d21ee60d63065fd0ffce14b

in Schema.Workspace::{
  , schemaVersion = Schema.schemaVersion
  , parameters =
      [ Schema.Parameter::{ name = "base_url", defaultValue = Some "http://127.0.0.1:8080" }
      , Schema.Parameter::{ name = "ui_origin", defaultValue = Some "https://ui.hanmoto.test" }
      , Schema.Parameter::{ name = "publication_id" }
      , Schema.Parameter::{
        , name = "person_token"
        , kind = Schema.ParameterKind.Secret
        , environment = Some "HANMOTO_TEST_PERSON_TOKEN"
        }
      ]
  , fragments =
      [ Schema.Fragment::{ name = "health", path = "tests/api/health.hurl" }
      , Schema.Fragment::{ name = "perimeter", path = "tests/api/perimeter.hurl" }
      , Schema.Fragment::{ name = "publications", path = "tests/api/publications.hurl" }
      ]
  , workflows =
      [ Schema.Workflow::{ name = "health", fragments = [ "health" ], parameters = [ "base_url" ] }
      , Schema.Workflow::{ name = "perimeter", fragments = [ "perimeter" ], parameters = [ "base_url", "ui_origin" ] }
      , Schema.Workflow::{ name = "publications", fragments = [ "publications" ], parameters = [ "base_url", "person_token", "publication_id" ] }
      ]
  , recipes =
      [ Schema.Recipe::{ name = "health", workflow = "health", safety = Schema.Safety.ReadOnly }
      , Schema.Recipe::{ name = "perimeter", workflow = "perimeter", safety = Schema.Safety.ReadOnly }
      , Schema.Recipe::{ name = "publications", workflow = "publications", safety = Schema.Safety.Mutating }
      ]
  , suites =
      [ Schema.Suite::{ name = "smoke", runs = [ Schema.RunReference.Recipe "health" ], failFast = True }
      , Schema.Suite::{ name = "perimeter", runs = [ Schema.RunReference.Recipe "perimeter" ], failFast = True }
      ]
}
