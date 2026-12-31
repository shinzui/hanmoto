{-# LANGUAGE RankNTypes #-}
{-# OPTIONS_GHC -Wno-orphans #-}

module Hanmoto.Api.OpenApi (openApi, allowedMethods) where

import Control.Lens (Lens', itoListOf, itraversed, ix, traversed, (%@~), (%~), (&), (.~), (?~), (^?))
import Control.Lens qualified as Lens
import Data.Aeson (toJSON)
import Data.List (nub)
import Data.Maybe (isJust)
import Data.OpenApi (ToParamSchema (..))
import Data.OpenApi qualified as Api
import Data.Proxy (Proxy (..))
import Data.Text (Text)
import Data.Text qualified as Text
import Hanmoto.Api (ServiceApi)
import Hanmoto.Api.Publication (PublicationRelationFilter, PublicationStatusFilter)
import Hanmoto.Collection.Api (CollectionSort, defaultSuggestionLimit, maxSuggestionLimit)
import Relay.Pagination.Servant.OpenApi ()
import Servant.API (NamedRoutes)
import Servant.OpenApi (toOpenApi)
import Web.HttpApiData (ToHttpApiData (..))

openApi :: Api.OpenApi
openApi =
  toOpenApi (Proxy @(NamedRoutes ServiceApi))
    & Api.info . Api.title .~ "hanmoto"
    & Api.info . Api.version .~ "0.1.0.0"
    & Api.info . Api.description ?~ "Manage versioned HTML publications, revisions, and sharing."
    & Api.components . Api.securitySchemes
      .~ Api.SecurityDefinitions
        (mempty & Lens.at "shomeiBearer" ?~ Api.SecurityScheme (Api.SecuritySchemeHttp (Api.HttpSchemeBearer Nothing)) (Just "A Shomei access token."))
    & Api.paths . itraversed %@~ decoratePath
    & Api.paths . ix "/v1/collections/suggestions" . Api.get . traversed . Api.parameters . traversed . Api._Inline %~ describeSuggestionParam
    & Api.components . Api.schemas . traverse %~ nullableProperties
    & Api.components . Api.schemas . ix "ProbeStatus" . Api.required %~ (<> ["failingSince"])

-- Replace the derived Int bounds with the limits the handler enforces.
describeSuggestionParam :: Api.Param -> Api.Param
describeSuggestionParam param = case param Lens.^. Api.name of
  "limit" -> param & Api.schema . traversed . Api._Inline %~ bounds
  "q" -> param & Api.description ?~ "Literal title fragment, up to 200 characters after trimming. Blank input returns recent collections."
  _ -> param
  where
    bounds schema =
      schema
        & Api.minimum_ ?~ 1
        & Api.maximum_ ?~ fromIntegral maxSuggestionLimit
        & Api.default_ ?~ toJSON defaultSuggestionLimit

-- openapi-hs 5.0 marks generic Maybe fields optional but omits their null type.
-- The management codecs encode Nothing as null. Preserve the derived schema
-- for the non-null branch, including references and format constraints.
-- mori://shinzui/openapi-hs/packages/openapi-hs
nullableProperties :: Api.Schema -> Api.Schema
nullableProperties schema =
  schema & Api.properties . itraversed %@~ allowNull
  where
    allowNull key property
      | key `elem` (schema Lens.^. Api.required) = property
      | otherwise = Api.Inline (mempty & Api.anyOf ?~ [property, nullSchema])
    nullSchema = Api.Inline (mempty & Api.type_ ?~ Api.OpenApiTypeSingle Api.OpenApiNull)

decoratePath :: FilePath -> Api.PathItem -> Api.PathItem
decoratePath path item = foldr decorate item [minBound .. maxBound]
  where
    decorate method = methodOperation method . traversed %~ applyMetadata method
    applyMetadata method operation =
      operation
        & Api.operationId .~ lookup (method, path) operationIds
        & if "/v1/" `Text.isPrefixOf` Text.pack path
          then
            (Api.security .~ [Api.SecurityRequirement (mempty & Lens.at "shomeiBearer" ?~ [])])
              . (Api.parameters %~ filter keepParameter)
          else id
    keepParameter (Api.Inline parameter) =
      parameter Lens.^. Api.in_ /= Api.ParamHeader || Text.toCaseFold (parameter Lens.^. Api.name) /= "authorization"
    keepParameter (Api.Ref _) = True

data Method = Get | Head | Post | Put | Patch | Delete | Options | Trace
  deriving stock (Bounded, Enum, Eq, Show)

methodOperation :: Method -> Lens' Api.PathItem (Maybe Api.Operation)
methodOperation = \case
  Get -> Api.get
  Head -> Api.head_
  Post -> Api.post
  Put -> Api.put
  Patch -> Api.patch
  Delete -> Api.delete
  Options -> Api.options
  Trace -> Api.trace

-- Servant's default 405 leaves Allow empty. Use the methods of the matching
-- derived path to construct the header without maintaining a second route tree.
allowedMethods :: [Text] -> [Text]
allowedMethods segments =
  nub
    [ methodName
    | (path, item) <- routePaths,
      matches (Text.splitOn "/" (Text.drop 1 (Text.pack path))) segments,
      method <- [minBound .. maxBound],
      isJust (item ^? methodOperation method . traversed),
      methodName <- names method
    ]
  where
    names Get = ["GET", "HEAD"]
    names method = [Text.toUpper (Text.pack (show method))]
    matches template actual =
      length template == length actual && and (zipWith matchSegment template actual)
    matchSegment template actual = "{" `Text.isPrefixOf` template || template == actual

routePaths :: [(FilePath, Api.PathItem)]
routePaths = itoListOf (Api.paths . itraversed) openApi

operationIds :: [((Method, FilePath), Text)]
operationIds =
  [ ((Get, "/health/live"), "getLiveness"),
    ((Get, "/health/ready"), "getReadiness"),
    ((Get, "/v1/collections"), "listCollections"),
    ((Get, "/v1/collections/suggestions"), "suggestCollections"),
    ((Put, "/v1/collections/{collection}"), "createCollection"),
    ((Get, "/v1/collections/{collection}"), "getCollection"),
    ((Patch, "/v1/collections/{collection}"), "renameCollection"),
    ((Delete, "/v1/collections/{collection}"), "deleteCollection"),
    ((Get, "/v1/collections/{collection}/roles/{role}"), "listCollectionRoles"),
    ((Put, "/v1/collections/{collection}/roles"), "setCollectionRole"),
    ((Put, "/v1/collections/{collection}/owner"), "transferCollectionOwner"),
    ((Get, "/v1/collections/{collection}/activity"), "listCollectionActivity"),
    ((Get, "/v1/publications/{publication}/collection/roles/{role}"), "listInheritedPublicationRoles"),
    ((Put, "/v1/publications/{publication}/collection"), "setPublicationCollection"),
    ((Delete, "/v1/publications/{publication}/collection"), "clearPublicationCollection"),
    ((Get, "/v1/publications"), "listPublications"),
    ((Get, "/v1/shares"), "listCreatorShares"),
    ((Get, "/v1/session"), "getSession"),
    ((Get, "/v1/admin/publications"), "listAdministrativePublications"),
    ((Get, "/v1/admin/shares"), "listAdministrativeShares"),
    ((Get, "/v1/admin/administrators"), "listAdministrators"),
    ((Put, "/v1/admin/members"), "enrollMembers"),
    ((Get, "/v1/admin/members/{member}"), "getMemberAccess"),
    ((Delete, "/v1/publications/{publication}"), "erasePublication"),
    ((Get, "/v1/publications/{publication}"), "getPublication"),
    ((Patch, "/v1/publications/{publication}"), "retitlePublication"),
    ((Put, "/v1/publications/{publication}"), "createPublication"),
    ((Post, "/v1/publications/{publication}/uploads"), "prepareUpload"),
    ((Put, "/v1/publications/{publication}/uploads/{upload}/{digest}"), "uploadFile"),
    ((Post, "/v1/publications/{publication}/publish"), "publishRevision"),
    ((Get, "/v1/publications/{publication}/current"), "getCurrentRevision"),
    ((Put, "/v1/publications/{publication}/current"), "setCurrentRevision"),
    ((Get, "/v1/publications/{publication}/revisions"), "listRevisions"),
    ((Get, "/v1/publications/{publication}/revisions/{revision}"), "getRevision"),
    ((Get, "/v1/publications/{publication}/revisions/{revision}/thumbnail"), "getRevisionThumbnail"),
    ((Post, "/v1/publications/{publication}/revisions/{revision}/view-grant"), "issueViewGrant"),
    ((Get, "/v1/publications/{publication}/discussion-source"), "getDiscussionSource"),
    ((Post, "/v1/publications/{publication}/discussion-source/validate-passage"), "validateDiscussionPassage"),
    ((Post, "/v1/publications/{publication}/discussion-source/resolve-passage"), "resolveDiscussionPassage"),
    ((Get, "/v1/publications/{publication}/roles/{role}"), "listPublicationRoles"),
    ((Get, "/v1/publications/{publication}/shares"), "listPublicationShares"),
    ((Get, "/v1/publications/{publication}/activity"), "listPublicationActivity"),
    ((Get, "/v1/publications/{publication}/labels"), "listPublicationLabels"),
    ((Post, "/v1/publications/{publication}/shares"), "createShare"),
    ((Delete, "/v1/publications/{publication}/shares/{share}"), "revokeShare"),
    ((Get, "/v1/publications/{publication}/labels/{label}"), "getLabelledRevision"),
    ((Put, "/v1/publications/{publication}/labels/{label}"), "setRevisionLabel"),
    ((Post, "/v1/publications/{publication}/revisions/{revision}/withdraw"), "withdrawRevision"),
    ((Put, "/v1/publications/{publication}/roles"), "setPublicationRole"),
    ((Put, "/v1/publications/{publication}/owner"), "transferPublicationOwner"),
    ((Put, "/v1/publications/{publication}/analytics"), "setPublicationAnalytics"),
    ((Post, "/v1/publications/{publication}/archive"), "archivePublication"),
    ((Post, "/v1/publications/{publication}/restore"), "restorePublication"),
    ((Put, "/v1/publications/{publication}/association"), "associatePublication"),
    ((Delete, "/v1/publications/{publication}/association"), "dissociatePublication"),
    ((Get, "/v1/associations"), "listAssociationChanges"),
    ((Get, "/v1/associations/resolve"), "resolveAssociation"),
    ((Get, "/v1/events"), "listPublicationEvents")
  ]

instance ToParamSchema PublicationStatusFilter where
  toParamSchema = filterSchema

instance ToParamSchema CollectionSort where
  toParamSchema = filterSchema

instance ToParamSchema PublicationRelationFilter where
  toParamSchema = filterSchema

filterSchema :: forall a. (Bounded a, Enum a, ToHttpApiData a) => Proxy a -> Api.Schema
filterSchema _ =
  mempty
    & Api.type_ ?~ Api.OpenApiTypeSingle Api.OpenApiString
    & Api.enum_ ?~ map (toJSON . toUrlPiece) ([minBound .. maxBound] :: [a])
