-- | Normalize Mori project references for publication associations.
--
-- Mori owns project identity and aliases. Hanmoto asks
-- @GET /v1/refs/resolve@ once, when a caller associates a publication, and
-- stores the canonical identity it reports. Hanmoto never asks Mori to read a
-- publication reference.
module Hanmoto.Server.Mori
  ( MoriProjects (..),
    ProjectResolution (..),
    bindMori,
    unavailableMori,
    resolutionFromReply,
  )
where

import Control.Exception (try)
import Data.Aeson (Value, eitherDecode, withObject, (.:))
import Data.Aeson.Types (parseEither)
import Data.ByteString qualified as Bytes
import Data.Text (Text)
import Data.Text.Encoding (encodeUtf8)
import Hanmoto.Publication.Revision (projectSegments)
import Network.HTTP.Client qualified as Http
import Network.HTTP.Types (hAccept, renderSimpleQuery, statusCode)

data ProjectResolution
  = -- | The canonical @mori://<namespace>/<name>@ identity, after aliases.
    ProjectCanonical !Text
  | -- | Mori has no such project.
    ProjectUnknown
  | -- | The reference is not a Mori project URI.
    ProjectMalformed
  | -- | Mori could not answer. The caller may retry.
    ProjectUnavailable
  deriving stock (Eq, Show)

newtype MoriProjects = MoriProjects
  { normalizeProject :: Text -> IO ProjectResolution
  }

-- | A deployment with no Mori binding cannot associate publications. Publishing
-- without an association never calls Mori.
unavailableMori :: MoriProjects
unavailableMori = MoriProjects (const (pure ProjectUnavailable))

-- | The endpoint is the Mori API origin, carrying any bearer header it requires.
bindMori :: Http.Manager -> Http.Request -> MoriProjects
bindMori manager endpoint = MoriProjects $ \reference ->
  case projectSegments reference of
    Nothing -> pure ProjectMalformed
    Just _ -> do
      let request =
            endpoint
              { Http.method = "GET",
                Http.path = Bytes.dropWhileEnd (== 47) (Http.path endpoint) <> "/v1/refs/resolve",
                Http.queryString = renderSimpleQuery True [("uri", encodeUtf8 reference)],
                Http.requestHeaders = (hAccept, "application/json") : Http.requestHeaders endpoint,
                Http.redirectCount = 0,
                Http.responseTimeout = Http.responseTimeoutMicro 5_000_000,
                Http.checkResponse = \_ _ -> pure ()
              }
      reply <- try @Http.HttpException $
        Http.withResponse request manager $ \response -> do
          body <- Http.brReadSome (Http.responseBody response) 262_144
          pure (statusCode (Http.responseStatus response), body)
      pure $ case reply of
        Left _ -> ProjectUnavailable
        Right (status, body) -> resolutionFromReply status (either (const Nothing) Just (eitherDecode body))

-- | Interpret one Mori reply. Only a resolved project identity counts; an
-- artifact reference is malformed for this purpose.
resolutionFromReply :: Int -> Maybe Value -> ProjectResolution
resolutionFromReply status body = case status of
  200 -> maybe ProjectUnavailable canonical body
  404 -> ProjectUnknown
  400 -> ProjectMalformed
  _ -> ProjectUnavailable
  where
    canonical value = case parseEither parseProject value of
      Right ("project", identity) | Just _ <- projectSegments identity -> ProjectCanonical identity
      Right _ -> ProjectMalformed
      Left _ -> ProjectUnavailable
    parseProject = withObject "Mori resolution" $ \reply -> do
      kind <- reply .: "artifact_kind"
      project <- reply .: "project" >>= withObject "Mori project" (.: "ref")
      pure (kind :: Text, project)
