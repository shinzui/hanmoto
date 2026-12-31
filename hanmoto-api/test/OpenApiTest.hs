module Main (main) where

import Control.Lens (ix, (^.), (^?))
import Data.Aeson (ToJSON, Value (..), eitherDecode, encode, toJSON)
import Data.Aeson.Key (Key)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KM
import Data.List (nub, sort)
import Data.OpenApi (OpenApi, components, schemas, validateJSON)
import Data.Text qualified as Text
import Data.Time (UTCTime)
import Hanmoto.Administration.Api qualified as Admin
import Hanmoto.Api.OpenApi (openApi)
import Hanmoto.Api.Publication qualified as Publication
import Hanmoto.Api.Result qualified as Problems
import Hanmoto.Collection.Api qualified as C
import Hanmoto.Events.Api qualified as Events
import Hanmoto.Indexing.Api qualified as Indexing
import Hanmoto.Session.Api (SessionView (..))
import Test.Tasty (defaultMain, testGroup)
import Test.Tasty.HUnit (assertBool, assertFailure, testCase, (@?=))

at :: Key -> Value -> Value
at key (Object fields) = maybe Null id (KM.lookup key fields)
at _ _ = Null

main :: IO ()
main =
  defaultMain $
    testGroup
      "derived schema"
      [ testCase "OpenAPI 3.1 roundtrip" $ do
          at "openapi" doc @?= String "3.1.0"
          assertBool "schema decodes as OpenApi" (case eitherDecode @OpenApi (encode openApi) of Right _ -> True; Left _ -> False),
        testCase "all served paths are tracked" $
          sort (map fst (entries (at "paths" doc))) @?= servedPaths,
        testCase "each operation has a stable unique identifier" $ do
          let ids = map (at "operationId" . snd) operations
          assertBool "all operation identifiers are present" (all validOperationId ids)
          length (nub ids) @?= length ids,
        testCase "each operation declares errors and their media types" $
          mapM_ checkErrorMedia operations,
        testCase "paginated operations expose Relay arguments and a single 400 body" $
          mapM_ checkPagination [operation | (_, operation) <- operations, at "operationId" operation `elem` pageOperations],
        testCase "collection suggestions expose bounded results without cursors" $ do
          let operation = at "get" (at "/v1/collections/suggestions" (at "paths" doc))
              params = case at "parameters" operation of
                Array values -> [(at "name" p, at "schema" p) | p <- foldr (:) [] values, at "in" p == "query"]
                _ -> []
          at "operationId" operation @?= "suggestCollections"
          sort (map fst params) @?= ["limit", "q", "relation"]
          limit <- maybe (assertFailure "missing suggestion limit") pure (lookup "limit" params)
          map (\key -> at key limit) ["minimum", "maximum", "default"] @?= map Number [1, 20, 10],
        testCase "listing routes expose the granted relation" $
          mapM_
            ( \path -> do
                let operation = at "get" (at path (at "paths" doc))
                    relations = case at "parameters" operation of
                      Array values -> [at "enum" (at "schema" p) | p <- foldr (:) [] values, at "in" p == "query", at "name" p == "relation"]
                      _ -> []
                relations @?= [toJSON (["any", "owned", "managed", "editable", "granted"] :: [Text.Text])]
            )
            ["/v1/publications", "/v1/collections", "/v1/collections/suggestions"],
        testCase "cross-publication share listings expose their filters and nullable publication title" $ do
          let get path = at "get" (at path (at "paths" doc))
              filters operation = case at "parameters" operation of
                Array values -> [at "name" value | value <- foldr (:) [] values, at "in" value == "query"]
                _ -> []
              schema = at "PublicationShareView" (at "schemas" (at "components" doc))
              properties = at "properties" schema
          sort (filters (get "/v1/shares")) @?= ["after", "before", "creator", "first", "last", "status"]
          sort (filters (get "/v1/admin/shares")) @?= ["after", "audience", "before", "first", "last", "owner", "publication", "status"]
          at "type" (at "publication" properties) @?= "string"
          assertBool "title permits null" (containsNull (at "title" properties))
          sort (map fst (entries properties))
            @?= ["audience", "createdAt", "creator", "expiresAt", "followCurrent", "note", "publication", "revision", "revokedAt", "share", "status", "title"],
        testCase "management operations require a documented Shomei bearer token" $ do
          let scheme = at "shomeiBearer" (at "securitySchemes" (at "components" doc))
          at "type" scheme @?= "http"
          at "scheme" scheme @?= "bearer"
          mapM_ checkSecurity operations,
        testCase "problem codec uses the public field names" $
          sort (map fst (entries (toJSON (Problems.problem Problems.badRequest "Example"))))
            @?= ["actualCurrent", "code", "detail", "retryable", "status", "title", "type"],
        testCase "problem catalog has unique codes and only retries dependency failures" $ do
          let codes = map (.code) Problems.problemCatalog
          length (nub codes) @?= length codes
          mapM_ checkProblemSpec Problems.problemCatalog,
        testCase "encoded DTOs validate against the published schemas" $ do
          let time = read "2026-11-27 12:00:00 UTC" :: UTCTime
              view = Publication.PublicationSummary "pub_test" "Example" Nothing "active" Nothing time time Nothing 0 Nothing Nothing
          validate "Problem" (Problems.problem Problems.badRequest "Example")
          let collection = C.CollectionSummary "col_test" "Board reviews" Nothing "owner" time time 1
          validate "CollectionSummary" collection
          let suggestion = C.CollectionSuggestion "col_test" "Board reviews" "owner"
          validate "CollectionSuggestion" suggestion
          validate "CollectionSuggestions" (C.CollectionSuggestions [suggestion] True)
          validate "CollectionDetail" (C.CollectionDetail collection ["view"])
          validate "CollectionDraft" (C.CollectionDraft "Board reviews" Nothing)
          validate "CollectionResult" (C.CollectionResult "col_test" True)
          validate "CollectionActivityEntry" (C.CollectionActivityEntry "1" (C.CollectionActivityKindWire minBound) time "owner" Nothing False (Just "Board reviews") Nothing Nothing Nothing)
          let named = Publication.CollectionRef "col_test" (Just "Named")
          validate "CollectionRef" named
          validate "CollectionRef" (Publication.CollectionRef "col_test" Nothing)
          validate "CollectionMembership" (Publication.CollectionMembership "col_test")
          validate "MembershipResult" (Publication.MembershipResult "pub_test" Nothing True)
          validate "MembershipResult" (Publication.MembershipResult "pub_test" (Just "col_test") True)
          validate "PublicationDraft" (Publication.PublicationDraft "Test" Nothing (Just "col_test"))
          -- Validate the two branches separately (see the anyOf limitation below).
          let nested = Publication.PublicationSummary "pub_test" "Example" Nothing "active" Nothing time time Nothing 0 Nothing (Just named)
              props = at "properties" (at "PublicationSummary" (at "schemas" (at "components" doc)))
          at "anyOf" (at "collection" props) @?= toJSON [KM.singleton "$ref" (String "#/components/schemas/CollectionRef"), KM.singleton "type" (String "null")]
          at "collection" (toJSON nested) @?= toJSON named
          validate "CollectionRef" (at "collection" (toJSON nested))
          validate "PublicationSummary" view
          validate "PublicationDetail" (Publication.PublicationDetail view ["view"] True)
          validate "PublicationAnalytics" (Publication.PublicationAnalytics False)
          validate "RoleAssignment" (Publication.RoleAssignment "person" Publication.PersonKind Publication.OwnerRole)
          validate "ShareView" (Publication.ShareView "share_test" Publication.Internal Nothing True Nothing "owner" time time Publication.ShareLinkExpired Nothing)
          validate "PublicationShareView" (Publication.PublicationShareView "pub_test" Nothing "share_test" Publication.Internal Nothing True Nothing "owner" time time Publication.ShareLinkRevoked (Just time))
          validate "LabelView" (Publication.LabelView "latest" "rev_test" 1)
          validate "SessionView" (SessionView "person" "person" Nothing ["create_publication"])
          validate "EnrollmentRequest" (Admin.EnrollmentRequest ["user_test"])
          let enrolled = Admin.EnrollmentResult (zipWith Admin.EnrollmentEntry ["user_a", "user_b", "nobody"] [minBound .. maxBound])
          validate "EnrollmentResult" enrolled
          toJSON (map (.outcome) enrolled.results) @?= toJSON ["enrolled", "already_member", "invalid" :: Text.Text]
          validate "MemberAccessView" (Admin.MemberAccessView "user_test" True False True)
          validate "MutationResult" (Publication.MutationResult "pub_test" Nothing Nothing True False)
          validate "PublishResult" (Publication.PublishResult "pub_test" "rev_test" 1 "digest" "https://view.test" Nothing True Nothing 0 Nothing Nothing)
          -- The openapi3 validator checks a value inside a nullable anyOf against
          -- the wrapper, so nested association objects are validated on their own.
          let association = Publication.AssociationView "mori://shinzui/kikan" "explainer" "mori://shinzui/kikan/publications/explainer"
          validate "AssociationView" association
          validate "AssociationRequest" (Publication.AssociationRequest "mori://shinzui/kikan-alias" "explainer")
          validate "AssociationFailure" (Publication.AssociationFailure (Problems.problem Problems.referenceUnavailable "Could not reach Mori") "association:abc")
          validate "AssociationResult" (Publication.AssociationResult "pub_test" Nothing True)
          validate "AssociationEntry" (Indexing.AssociationEntry "pub_test" Indexing.Associated (Just "mori://shinzui/kikan") (Just "explainer") (Just "mori://shinzui/kikan/publications/explainer") "active" (Just "rev_test") (Just 1) (Just "https://view.test/publications/pub_test") time)
          validate "AssociationEntry" (Indexing.AssociationEntry "pub_test" Indexing.Erased Nothing Nothing Nothing "erased" Nothing Nothing Nothing time)
          validate "EventEntry" (Events.EventEntry "hanmoto_v1_abc" "hanmoto" "RevisionPublished" 1 "pub_test" time (Events.FactPayload (toJSON (KM.fromList [("publication", "pub_test" :: Value)]))))
          validate "AssociationResolution" (Indexing.AssociationResolution Indexing.Withdrawn (Just "pub_test") (Just "rev_test") (Just 1) (Just False) (Just "active") Nothing)
          validate "PublishResult" (Publication.PublishResult "pub_test" "rev_test" 1 "digest" "https://view.test" Nothing True (Just "mori://shinzui/kikan/publications/explainer/revisions/1") 0 Nothing Nothing)
          validate "RevisionView" (Publication.RevisionView "rev_test" 1 "digest" "person:test" Nothing time Nothing Nothing "https://view.test")
          validate "ShareCreated" (Publication.ShareCreated "share_test" Nothing time)
          validate "ViewGrant" (Publication.ViewGrant "https://view.test" time)
          validate "PrepareResult" (Publication.PrepareResult "upload_test" "rev_test" ["digest"] []),
        testCase "live and ready both describe 200 and 503" $
          mapM_
            ( \path -> do
                let responses = at "responses" (at "get" (at path (at "paths" doc)))
                mapM_ (\status -> assertBool "missing probe response" (at status responses /= Null)) ["200", "503"]
            )
            ["/health/live", "/health/ready"],
        testCase "publish declares JSON success and a problem JSON precondition conflict" $ do
          let path = at "/v1/publications/{publication}/publish" (at "paths" doc)
              responses = at "responses" (at "post" path)
          assertBool "typed success" (at "application/json" (at "content" (at "200" responses)) /= Null)
          assertBool "typed conflict" (at "application/problem+json" (at "content" (at "409" responses)) /= Null),
        testCase "discussion routes declare typed requests and responses" $ do
          let paths = at "paths" doc
              descriptor = at "get" (at "/v1/publications/{publication}/discussion-source" paths)
              validatePassage = at "post" (at "/v1/publications/{publication}/discussion-source/validate-passage" paths)
              resolve = at "post" (at "/v1/publications/{publication}/discussion-source/resolve-passage" paths)
              jsonResponse status media operation = at media (at "content" (at status (at "responses" operation)))
          mapM_
            ( \operation -> do
                assertBool "typed authorized result" (jsonResponse "200" "application/json" operation /= Null)
                assertBool "typed denial" (jsonResponse "404" "application/problem+json" operation /= Null)
            )
            [descriptor, validatePassage, resolve]
          assertBool "typed captured selector" (at "requestBody" validatePassage /= Null)
          assertBool "typed attachment to resolve" (at "requestBody" resolve /= Null),
        testCase "library probe properties and nullable timestamp" $ do
          let schema = at "ProbeStatus" (at "schemas" (at "components" doc))
              props = at "properties" schema
          (case props of Object fields -> sort (KM.keys fields); _ -> []) @?= ["check", "failingSince", "status"]
          assertBool "fixed key is required" (case at "required" schema of Array keys -> String "failingSince" `elem` keys; _ -> False)
          assertBool "timestamp permits null" (containsNull (at "failingSince" props))
      ]
  where
    doc = toJSON openApi
    operations =
      [ (path, operation)
      | (path, item) <- entries (at "paths" doc),
        (method, operation) <- entries item,
        method `elem` ["get", "head", "post", "put", "patch", "delete", "options", "trace"]
      ]

entries :: Value -> [(Key, Value)]
entries (Object fields) = KM.toList fields
entries _ = []

validOperationId :: Value -> Bool
validOperationId (String identifier) = not (Text.null identifier)
validOperationId _ = False

cannotFailOperations :: [Value]
cannotFailOperations = []

nonProblemErrorOperations :: [Value]
nonProblemErrorOperations = ["getLiveness", "getReadiness"]

pageOperations :: [Value]
pageOperations = ["listInheritedPublicationRoles", "listCollections", "listCollectionActivity", "listCollectionRoles", "listPublications", "listRevisions", "listPublicationRoles", "listPublicationShares", "listCreatorShares", "listPublicationLabels", "listPublicationActivity", "listAdministrativePublications", "listAdministrativeShares", "listAdministrators", "listAssociationChanges", "listPublicationEvents"]

checkErrorMedia :: (Key, Value) -> IO ()
checkErrorMedia (path, operation) = do
  let identifier = at "operationId" operation
      errors = filter ((>= "400") . fst) (entries (at "responses" operation))
  assertBool (show identifier <> " declares error responses") (not (null errors) || identifier `elem` cannotFailOperations)
  if "/v1/" `Text.isPrefixOf` Key.toText path && identifier `notElem` nonProblemErrorOperations
    then sort (map fst errors) @?= (if identifier `elem` pageOperations then ["400", "401", "403", "404", "500", "503"] else ["400", "401", "403", "404", "409", "413", "500", "503"])
    else pure ()
  if identifier `elem` nonProblemErrorOperations
    then pure ()
    else mapM_ (checkResponse identifier) errors
  where
    checkResponse identifier (status, response)
      | status == "400" && identifier `elem` pageOperations = pure ()
      | otherwise =
          assertBool (show identifier <> " declares problem JSON for " <> show status) $
            at "application/problem+json" (at "content" response) /= Null

checkPagination :: Value -> IO ()
checkPagination operation = do
  parameters <- case at "parameters" operation of
    Array values -> pure (map (at "name") (foldr (:) [] values))
    _ -> assertFailure "Missing Relay parameters"
  assertBool "all Relay cursor arguments are declared" (all (`elem` parameters) ["first", "after", "last", "before"])
  let media = at "content" (at "400" (at "responses" operation))
  assertBool "Relay uses JSON media" (at "application/json" media /= Null)
  mapM_
    ( \(key, entry) -> do
        assertBool "Relay 400 only offers JSON" (Key.toText key `elem` ["application/json", "application/json;charset=utf-8"])
        at "$ref" (at "schema" entry) @?= "#/components/schemas/RelayPageError"
    )
    (entries media)

checkSecurity :: (Key, Value) -> IO ()
checkSecurity (path, operation) = do
  case at "parameters" operation of
    Array params -> assertBool "Authorization is described by the security scheme" (not (any isAuthorization params))
    _ -> pure ()
  if "/v1/" `Text.isPrefixOf` Key.toText path
    then case at "security" operation of
      Array security -> assertBool "Shomei authorization is required" (any ((/= Null) . at "shomeiBearer") security)
      _ -> assertFailure "Missing management security requirement"
    else pure ()
  where
    isAuthorization value = case at "name" value of
      String name -> Text.toCaseFold name == "authorization" && at "in" value == "header"
      _ -> False

checkProblemSpec :: Problems.ProblemSpec -> IO ()
checkProblemSpec spec = do
  spec.retryable @?= (spec.status == 503)
  if spec `elem` Problems.middlewareOnly
    then pure ()
    else case Problems.problemOutcome spec "Example" :: Problems.Outcome () of
      Problems.BadRequest value -> value.status @?= 400
      Problems.Unauthenticated value -> value.status @?= 401
      Problems.Forbidden value -> value.status @?= 403
      Problems.NotFound value -> value.status @?= 404
      Problems.Conflict value -> value.status @?= 409
      Problems.LimitExceeded value -> value.status @?= 413
      Problems.InternalFault value -> value.status @?= 500
      Problems.Unavailable value -> value.status @?= 503
      Problems.Success () -> assertFailure "Problem returned as a success"

validate :: (ToJSON a) => Text.Text -> a -> IO ()
validate name value =
  case openApi ^? components . schemas . ix name of
    Nothing -> assertFailure ("Missing schema " <> Text.unpack name)
    Just schema -> validateJSON (openApi ^. components . schemas) schema (toJSON value) @?= []

servedPaths :: [Key]
servedPaths =
  [ "/health/live",
    "/health/ready",
    "/v1/admin/administrators",
    "/v1/admin/members",
    "/v1/admin/members/{member}",
    "/v1/admin/publications",
    "/v1/admin/shares",
    "/v1/associations",
    "/v1/associations/resolve",
    "/v1/collections",
    "/v1/collections/suggestions",
    "/v1/collections/{collection}",
    "/v1/collections/{collection}/activity",
    "/v1/collections/{collection}/owner",
    "/v1/collections/{collection}/roles",
    "/v1/collections/{collection}/roles/{role}",
    "/v1/events",
    "/v1/publications",
    "/v1/publications/{publication}",
    "/v1/publications/{publication}/activity",
    "/v1/publications/{publication}/analytics",
    "/v1/publications/{publication}/archive",
    "/v1/publications/{publication}/association",
    "/v1/publications/{publication}/collection",
    "/v1/publications/{publication}/collection/roles/{role}",
    "/v1/publications/{publication}/current",
    "/v1/publications/{publication}/discussion-source",
    "/v1/publications/{publication}/discussion-source/resolve-passage",
    "/v1/publications/{publication}/discussion-source/validate-passage",
    "/v1/publications/{publication}/labels",
    "/v1/publications/{publication}/labels/{label}",
    "/v1/publications/{publication}/owner",
    "/v1/publications/{publication}/publish",
    "/v1/publications/{publication}/restore",
    "/v1/publications/{publication}/revisions",
    "/v1/publications/{publication}/revisions/{revision}",
    "/v1/publications/{publication}/revisions/{revision}/thumbnail",
    "/v1/publications/{publication}/revisions/{revision}/view-grant",
    "/v1/publications/{publication}/revisions/{revision}/withdraw",
    "/v1/publications/{publication}/roles",
    "/v1/publications/{publication}/roles/{role}",
    "/v1/publications/{publication}/shares",
    "/v1/publications/{publication}/shares/{share}",
    "/v1/publications/{publication}/uploads",
    "/v1/publications/{publication}/uploads/{upload}/{digest}",
    "/v1/session",
    "/v1/shares"
  ]

containsNull :: Value -> Bool
containsNull (String "null") = True
containsNull (Object fields) = any containsNull fields
containsNull (Array values) = any containsNull values
containsNull _ = False
