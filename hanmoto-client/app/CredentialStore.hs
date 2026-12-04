{-# LANGUAGE CPP #-}
{-# LANGUAGE ImportQualifiedPost #-}
{-# LANGUAGE OverloadedRecordDot #-}

module CredentialStore
  ( CredentialStore (..),
    desktopStore,
    targetKey,
    personKey,
    withTargetLock,
    unavailable,
  )
where

import CliConfig (BrowserClient (..), Target (..))
import Control.Exception (throwIO)
import Control.Monad (unless)
import Crypto.Hash (Digest, SHA256, hash)
import Data.Aeson (encode)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.Text (Text)
import Data.Text qualified as Text
import LocalLock (privateDirectory, withLocalLock)
import PersonalAuth (OAuthFailure (..))
import System.Directory (XdgDirectory (XdgData), getXdgDirectory)
import System.FilePath ((</>))

#if defined(darwin_HOST_OS)
import Control.Exception (bracket)
import Data.Maybe (fromMaybe)
import Foreign (Ptr, alloca, free, peek)
import Foreign.C (CChar, CInt (..), CSize (..), CString, withCString)
import System.Environment (lookupEnv)
#else
import Control.Exception (IOException, try)
import Data.Text.Encoding (decodeUtf8, encodeUtf8)
import System.Directory (findExecutable)
import System.Exit (ExitCode (..))
import System.Process (readProcessWithExitCode)
import System.Timeout (timeout)
#endif

data CredentialStore = CredentialStore
  { readItem :: Text -> IO (Maybe Bytes.ByteString),
    writeItem :: Text -> Bytes.ByteString -> IO (),
    deleteItem :: Text -> IO ()
  }

targetKey :: Target -> BrowserClient -> Text
targetKey target client = fingerprint [target.endpoint, client.issuer, client.clientId, client.redirectUri]

personKey :: Text -> Text -> Text
personKey target subject = fingerprint [target, subject]

fingerprint :: [Text] -> Text
fingerprint = Text.pack . show . (hash :: Bytes.ByteString -> Digest SHA256) . Lazy.toStrict . encode

withTargetLock :: Text -> IO a -> IO a
withTargetLock key action = do
  directory <- getXdgDirectory XdgData "hanmoto/auth"
  privateDirectory directory
  withLocalLock (directory </> Text.unpack key <> ".lock") action

unavailable :: OAuthFailure
unavailable = OAuthFailure "Could not use the credential store. Unlock Keychain or Secret Service and try again. For automation, supply --token-file."

#if defined(darwin_HOST_OS)
foreign import ccall safe "hanmoto_keychain_read"
  readNative :: CString -> CString -> Ptr (Ptr CChar) -> Ptr CSize -> IO CInt
foreign import ccall safe "hanmoto_keychain_write"
  writeNative :: CString -> CString -> CString -> CSize -> IO CInt
foreign import ccall safe "hanmoto_keychain_delete"
  deleteNative :: CString -> CString -> IO CInt

desktopStore :: CredentialStore
desktopStore = CredentialStore readSecret writeSecret deleteSecret
  where
    withAccount key action = do
      keychain <- fromMaybe "" <$> lookupEnv "HANMOTO_KEYCHAIN"
      withCString (Text.unpack key) $ \account -> withCString keychain (action account)
    readSecret key = withAccount key $ \account path -> alloca $ \value -> alloca $ \size ->
      readNative account path value size >>= \case
        0 -> do
          count <- fromIntegral <$> peek size
          bracket (peek value) free (\buffer -> Just <$> Bytes.packCStringLen (buffer, count))
        1 -> pure Nothing
        _ -> throwIO unavailable
    writeSecret key value = withAccount key $ \account path ->
      Bytes.useAsCStringLen value $ \(bytes, size) -> do
        result <- writeNative account path bytes (fromIntegral size)
        unless (result == 0) (throwIO unavailable)
    deleteSecret key = withAccount key $ \account path -> do
      result <- deleteNative account path
      unless (result == 0) (throwIO unavailable)
#else
desktopStore :: CredentialStore
desktopStore = CredentialStore readSecret writeSecret deleteSecret
  where
    readSecret key = secretTool ["lookup"] key "" >>= \case
      (ExitSuccess, output, _) -> pure (Just (encodeUtf8 (Text.pack output)))
      (ExitFailure 1, _, "") -> pure Nothing
      _ -> throwIO unavailable
    writeSecret key value = do
      (status, _, _) <- secretTool ["store", "--label=Hanmoto personal sign-in"] key (Text.unpack (decodeUtf8 value))
      unless (status == ExitSuccess) (throwIO unavailable)
    deleteSecret key = secretTool ["clear"] key "" >>= \case
      (ExitSuccess, _, _) -> pure ()
      (ExitFailure 1, _, "") -> pure ()
      _ -> throwIO unavailable

secretTool :: [String] -> Text -> String -> IO (ExitCode, String, String)
secretTool command key input = do
  executable <- findExecutable "secret-tool" >>= maybe (throwIO unavailable) pure
  outcome <- try @IOException $ timeout 20_000_000 $
    readProcessWithExitCode executable (command <> ["application", "org.hanmoto.cli", "account", Text.unpack key]) input
  either (const (throwIO unavailable)) (maybe (throwIO unavailable) pure) outcome
#endif
