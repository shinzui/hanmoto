{-# LANGUAGE MultilineStrings #-}

module Hanmoto.Server.BrowserSessionStore
  ( Login (..),
    StoredSession (..),
    saveLogin,
    takeLogin,
    saveSession,
    readSession,
    removeSession,
    refreshSession,
    pruneSessions,
  )
where

import Control.Exception (bracket)
import Control.Monad (void)
import Control.Monad.Except (ExceptT (..), runExceptT)
import Data.Aeson (Value, object, (.=))
import Data.ByteString (ByteString)
import Data.ByteString.Base64 qualified as Base64
import Data.Text (Text)
import Data.Text.Encoding (decodeUtf8)
import Data.Time (UTCTime)
import Effectful (Eff, (:>))
import Hasql.Connection qualified as Connection
import Hasql.Connection.Settings qualified as Settings
import Hasql.Decoders qualified as Dec
import Hasql.Encoders qualified as Enc
import Hasql.Session qualified as Session
import Hasql.Statement (Statement, preparable)
import Hasql.Transaction qualified as Tx
import Kiroku.Store.Effect (Store)
import Kiroku.Store.Transaction (runTransaction)

data Login = Login
  { destination :: !Text,
    verifier :: !Text,
    active :: !Bool
  }

data StoredSession = StoredSession
  { credentials :: !ByteString,
    accessUntil :: !UTCTime
  }

saveLogin :: (Store :> es) => Text -> Text -> Text -> Text -> Eff es ()
saveLogin state browser destination verifier =
  runTransaction $
    Tx.statement (object ["state" .= state, "browser" .= browser, "destination" .= destination, "verifier" .= verifier]) $
      jsonStatement
        """
        INSERT INTO hanmoto.browser_logins (state_digest, browser_digest, destination, verifier)
        VALUES ($1->>'state', $1->>'browser', $1->>'destination', $1->>'verifier')
        """
        Dec.noResult

takeLogin :: (Store :> es) => Text -> Text -> Eff es (Maybe Login)
takeLogin state browser =
  runTransaction $
    Tx.statement (object ["state" .= state, "browser" .= browser]) $
      jsonStatement
        """
        DELETE FROM hanmoto.browser_logins
        WHERE state_digest = $1->>'state' AND browser_digest = $1->>'browser'
        RETURNING destination, verifier, expires_at > now()
        """
        (Dec.rowMaybe (Login <$> column Dec.text <*> column Dec.text <*> column Dec.bool))

saveSession :: (Store :> es) => Maybe Text -> Text -> StoredSession -> Eff es ()
saveSession previous key session =
  runTransaction $ do
    mapM_ (\old -> Tx.statement old deleteSession) previous
    Tx.statement (sessionParameters key session) $
      jsonStatement
        "INSERT INTO hanmoto.browser_sessions (session_digest, credentials, access_until) VALUES ($1->>'key', decode($1->>'credentials', 'base64'), ($1->>'until')::timestamptz)"
        Dec.noResult

readSession :: (Store :> es) => Text -> Eff es (Maybe StoredSession)
readSession key = runTransaction (Tx.statement key (sessionRead ""))

removeSession :: (Store :> es) => Text -> Eff es ()
removeSession key = runTransaction (Tx.statement key deleteSession)

-- The lock spans the provider exchange. A competing replica re-reads the
-- committed access token once it acquires the row. A disconnected transaction
-- rolls back when its dedicated connection is released.
refreshSession ::
  Settings.Settings ->
  Text ->
  (StoredSession -> IO (Either () (Maybe StoredSession))) ->
  IO (Either () (Maybe StoredSession))
refreshSession settings key renew =
  bracket (Connection.acquire (settings <> Settings.other "connect_timeout" "5")) (either (const (pure ())) Connection.release) $ \case
    Left _ -> pure (Left ())
    Right connection -> do
      let use :: Session.Session a -> ExceptT () IO a
          use action = ExceptT (either (const (Left ())) Right <$> Connection.use connection action)
      runExceptT $ do
        current <- use $ do
          Session.statement () (preparable "BEGIN" Enc.noParams Dec.noResult)
          Session.statement () (preparable "SET LOCAL lock_timeout = '8s'" Enc.noParams Dec.noResult)
          Session.statement key (sessionRead " FOR UPDATE")
        result <- case current of
          Nothing -> pure Nothing
          Just stored -> do
            updated <- ExceptT (renew stored)
            case updated of
              Nothing -> use (Session.statement key deleteSession)
              Just next
                | next.credentials /= stored.credentials ->
                    use $
                      Session.statement (sessionParameters key next) $
                        jsonStatement
                          "UPDATE hanmoto.browser_sessions SET credentials = decode($1->>'credentials', 'base64'), access_until = ($1->>'until')::timestamptz WHERE session_digest = $1->>'key'"
                          Dec.noResult
              Just _ -> pure ()
            pure updated
        use (Session.statement () (preparable "COMMIT" Enc.noParams Dec.noResult))
        pure result

pruneSessions :: (Store :> es) => Eff es ()
pruneSessions =
  runTransaction $
    void $
      Tx.statement () $
        preparable
          """
          WITH abandoned AS (
            DELETE FROM hanmoto.browser_logins WHERE expires_at <= now() - interval '10 minutes'
          )
          DELETE FROM hanmoto.browser_sessions WHERE expires_at <= now()
          """
          Enc.noParams
          Dec.noResult

sessionParameters :: Text -> StoredSession -> Value
sessionParameters key stored =
  object ["key" .= key, "credentials" .= decodeUtf8 (Base64.encode stored.credentials), "until" .= stored.accessUntil]

sessionRead :: Text -> Statement Text (Maybe StoredSession)
sessionRead suffix =
  textStatement
    ("SELECT credentials, access_until FROM hanmoto.browser_sessions WHERE session_digest = $1 AND expires_at > now()" <> suffix)
    (Dec.rowMaybe (StoredSession <$> column Dec.bytea <*> column Dec.timestamptz))

deleteSession :: Statement Text ()
deleteSession = textStatement "DELETE FROM hanmoto.browser_sessions WHERE session_digest = $1" Dec.noResult

textStatement :: Text -> Dec.Result a -> Statement Text a
textStatement sql = preparable sql (Enc.param (Enc.nonNullable Enc.text))

jsonStatement :: Text -> Dec.Result a -> Statement Value a
jsonStatement sql = preparable sql (Enc.param (Enc.nonNullable Enc.jsonb))

column :: Dec.Value a -> Dec.Row a
column = Dec.column . Dec.nonNullable
