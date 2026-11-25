module EnAcceptance (exerciseEn) where

import Control.Monad (replicateM)
import Data.Aeson (Value, encode, object, (.=))
import Data.ByteString.Char8 qualified as Bytes
import Data.KindID qualified as KindID
import Data.Set qualified as Set
import Data.Text (Text)
import Hanmoto.Server.Authority qualified as Auth
import Hanmoto.Server.En (bindEn)
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types (status200)
import Test.Tasty.HUnit ((@?=))

-- Run only against a dedicated En deployment with the Hanmoto schema loaded.
exerciseEn :: String -> String -> IO ()
exerciseEn url key = do
  base <- Http.parseRequest url
  manager <- Http.newManager Http.defaultManagerSettings
  publication <- KindID.genKindID @"pub"
  otherPublications <- replicateM 100 (KindID.genKindID @"pub")
  let endpoint = base {Http.requestHeaders = [("Authorization", "Bearer " <> Bytes.pack key)]}
      authority = bindEn manager endpoint Auth.unavailableAuthority
      owner = Auth.PersonSubject "owner"
      reader = Auth.PersonSubject "reader"
      operator = Auth.AgentSubject "operator"
      user person = Auth.Principal person Auth.Person Nothing
      agent = Auth.Principal operator (Auth.Agent (Just owner)) (Just "session")
      resource = Auth.ExistingPublication publication
      create = Auth.NewPublication publication
      ownerWrites = [Auth.PutRelation owner Auth.Owner, Auth.PutRelation operator Auth.Editor]
      transfer = [Auth.RemoveRelation owner Auth.Owner, Auth.PutRelation reader Auth.Owner]
      ref :: Text -> Text -> Value
      ref kind identifier = object ["objectType" .= kind, "objectId" .= identifier]
      subject :: Text -> Text -> Value
      subject kind identifier = object ["kind" .= ("id" :: Text), "objectType" .= kind, "objectId" .= identifier]
      tuple :: Value -> Text -> Value -> Value
      tuple target relation principal = object ["object" .= target, "relation" .= relation, "subject" .= principal]
      seed =
        tuple (ref "publication_policy" "hanmoto") "creator" (subject "agent" "operator")
          : tuple (ref "team" "readers") "member" (subject "person" "reader")
          : [tuple (ref "publication" (KindID.toText pub)) "viewer" (subject "person" "reader") | pub <- otherPublications]
      seedRequest =
        endpoint
          { Http.method = "POST",
            Http.path = "/v1/relationships",
            Http.requestHeaders = ("Content-Type", "application/json") : Http.requestHeaders endpoint,
            Http.requestBody = Http.RequestBodyLBS (encode (object ["tuples" .= seed]))
          }
  reply <- Http.httpLbs seedRequest manager
  Http.responseStatus reply @?= status200
  let unauthenticated = bindEn manager base Auth.unavailableAuthority
  unauthenticated.check agent Auth.Create create >>= (@?= Left Auth.AuthorityUnavailable)
  authority.check (user reader) Auth.Create create >>= (@?= Left Auth.Denied)
  authority.check agent Auth.Create create >>= (@?= Right ())
  authority.check (user owner) Auth.View resource >>= (@?= Left Auth.Denied)
  authority.changeRelations publication "initialize" ownerWrites >>= (@?= Right ())
  authority.changeRelations publication "initialize" ownerWrites >>= (@?= Right ())
  authority.check (user owner) Auth.Erase resource >>= (@?= Right ())
  authority.check agent Auth.Publish resource >>= (@?= Right ())
  authority.check agent Auth.Erase resource >>= (@?= Left Auth.Denied)
  authority.check (user reader) Auth.View resource >>= (@?= Left Auth.Denied)
  authority.changeRelations publication "team" [Auth.PutRelation (Auth.TeamMembers "readers") Auth.Viewer] >>= (@?= Right ())
  authority.check (user reader) Auth.View resource >>= (@?= Right ())
  authority.check (user reader) Auth.ViewHistory resource >>= (@?= Left Auth.Denied)
  authority.lookup (user reader) Auth.View >>= (@?= Right (Set.fromList (publication : otherPublications)))
  authority.changeRelations publication "transfer" transfer >>= (@?= Right ())
  authority.changeRelations publication "transfer" transfer >>= (@?= Right ())
  authority.check (user owner) Auth.Erase resource >>= (@?= Left Auth.Denied)
  authority.check (user reader) Auth.Erase resource >>= (@?= Right ())
