module Hanmoto.Renderer.Chromium (Driver (..), Launcher (..), RenderFailure (..), capture, captureWithAssets) where

import Control.Concurrent (threadDelay)
import Control.Exception (IOException, bracket, try)
import Control.Monad (unless)
import Data.Aeson (FromJSON (..), Value, eitherDecodeStrict', encode, object, withObject, (.:), (.=))
import Data.ByteString (ByteString)
import Data.ByteString qualified as Bytes
import Data.ByteString.Lazy qualified as Lazy
import Data.CaseInsensitive qualified as CI
import Data.Char (isDigit)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (decodeUtf8, encodeUtf8)
import Hanmoto.Publication.Manifest
import Hanmoto.Publication.Storage hiding (withObject)
import Hanmoto.Publication.Thumbnail
import Hanmoto.Renderer.Content
import System.Directory (listDirectory)
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath (isAbsolute, (</>))
import System.IO (BufferMode (NoBuffering), Handle, IOMode (ReadMode, WriteMode), hClose, hSetBinaryMode, hSetBuffering, withBinaryFile)
import System.IO.Temp (withSystemTempDirectory)
import System.Posix.Files (readSymbolicLink)
import System.Posix.Signals (sigKILL, signalProcess, signalProcessGroup)
import System.Process
import System.Timeout (timeout)

data Launcher = Isolated !FilePath | FixtureDriver

data Driver = Driver
  { node :: !FilePath,
    script :: !FilePath,
    playwright :: !FilePath,
    chromium :: !(Maybe FilePath),
    launcher :: !Launcher
  }

data RenderFailure
  = RevisionUnavailable
  | StorageUnavailable
  | RendererUnavailable
  | RenderFailed !Text
  deriving stock (Eq, Show)

data DriverMessage = Asset !Text !Text | Image !Int !Text | Failure !Text

instance FromJSON DriverMessage where
  parseJSON = withObject "driver message" $ \message -> do
    kind <- message .: "kind"
    case kind :: Text of
      "asset" -> Asset <$> message .: "method" <*> message .: "path"
      "image" -> Image <$> message .: "length" <*> message .: "version"
      "failure" -> Failure <$> message .: "reason"
      _ -> fail "invalid driver message"

capture :: Driver -> ObjectReader -> Manifest -> IO (Either RenderFailure ByteString)
capture driver reader manifest = fmap (fmap fst) $ captureWithAssets driver Nothing (entryUrl manifest) Map.empty serve
  where
    serve cache method path = case resolveAsset manifest path of
      Nothing -> pure (Right (cache, AssetResponse 404 [] ""))
      Just file -> do
        loaded <- case Map.lookup file.sha256Digest cache of
          Just bytes | fromIntegral (Bytes.length bytes) == sizeBytes file.size -> pure (Right bytes)
          Just _ -> pure (Left (SizeMismatch file.path))
          Nothing -> readAsset reader file
        pure $ case loaded of
          Left (MissingObject _) -> Left (RenderFailed "entry")
          Left (SizeMismatch _) -> Left (RenderFailed "entry")
          Left (InvalidStoredObject _) -> Left (RenderFailed "entry")
          Left _ -> Left StorageUnavailable
          Right bytes ->
            let cached = Map.insert file.sha256Digest bytes cache
             in Right (cached, assetResponse manifest file (if method == "HEAD" then "" else bytes))

captureWithAssets ::
  Driver ->
  Maybe Int ->
  ByteString ->
  cache ->
  (cache -> Text -> ByteString -> IO (Either RenderFailure (cache, AssetResponse))) ->
  IO (Either RenderFailure (ByteString, Text))
captureWithAssets driver probePort entry initialCache serve =
  withSystemTempDirectory "hanmoto-capture" $ \directory -> do
    result <- try @IOException $ do
      variables <- traverse (\key -> fmap ((key,) <$>) (lookupEnv key)) allowedEnvironment
      let args = driver.script : driver.playwright : maybe [] pure driver.chromium
          launch = case driver.launcher of
            FixtureDriver -> proc driver.node args
            Isolated unshare ->
              proc unshare (["--map-current-user", "--net", "--pid", "--fork", "--kill-child", "--", driver.node] <> args)
          environment = [("HOME", directory), ("TMPDIR", directory)] <> foldMap (maybe [] pure) variables
      unless (all isAbsolute (driver.node : args) && isAbsolute (cmdPath launch)) $ fail "relative driver path"
      network <- case driver.launcher of
        Isolated _ -> Just <$> readSymbolicLink "/proc/self/ns/net"
        FixtureDriver -> pure Nothing
      completed <- withBinaryFile "/dev/null" WriteMode $ \sink ->
        bracket
          (createProcess launch {cwd = Just directory, env = Just environment, std_in = CreatePipe, std_out = CreatePipe, std_err = UseHandle sink, close_fds = True, create_group = True})
          stop
          (timeout 20_000_000 . run network)
      case (completed, driver.launcher) of
        (Nothing, Isolated _) -> do
          cleaned <- timeout 1_000_000 (waitForCleanup directory)
          pure (Left (RenderFailed (maybe "exit" (const "timeout") cleaned)))
        _ -> pure (fromMaybe (Left (RenderFailed "timeout")) completed)
    pure (either (const (Left (RenderFailed "exit"))) id result)
  where
    cmdPath CreateProcess {cmdspec = RawCommand exe _} = exe
    cmdPath _ = ""
    allowedEnvironment =
      ["FONTCONFIG_FILE", "FONTCONFIG_PATH"] <> case driver.chromium of
        Nothing -> ["PLAYWRIGHT_BROWSERS_PATH"]
        Just _ -> []
    run network (Just input, Just output, _, process) = do
      mapM_ (\handle -> hSetBinaryMode handle True >> hSetBuffering handle NoBuffering) [input, output]
      send input (object ["entry" .= decodeUtf8 entry, "parentNetwork" .= network, "probePort" .= probePort]) ""
      answer <- exchange input output initialCache (0 :: Int) 0 ""
      case answer of
        Left failure -> pure (Left failure)
        Right (image, version, extra) -> do
          hClose input
          trailing <- if Bytes.null extra then Bytes.hGet output 1 else pure extra
          status <- waitForProcess process
          pure $
            if status == ExitSuccess && Bytes.null trailing
              then Right (image, version)
              else Left (RenderFailed "exit")
    run _ _ = pure (Left (RenderFailed "exit"))

    exchange input output cache count sent pending = do
      (line, rest) <- readLine output pending
      case eitherDecodeStrict' line of
        Right (Asset method path)
          | count >= 4000 -> pure (Left (RenderFailed "limit"))
          | otherwise -> do
              loaded <-
                if method == "GET" || method == "HEAD"
                  then serve cache method (encodeUtf8 path)
                  else pure (Right (cache, AssetResponse 405 [] ""))
              case loaded of
                Left failure -> pure (Left failure)
                Right (nextCache, AssetResponse status headers bytes) -> do
                  let total = sent + Bytes.length bytes
                  if total > 200_000_000
                    then pure (Left (RenderFailed "limit"))
                    else do
                      let fields =
                            Map.fromList [(decodeUtf8 (CI.foldedCase name), decodeUtf8 value) | (name, value) <- headers]
                      send input (object ["status" .= status, "headers" .= fields, "length" .= Bytes.length bytes]) bytes
                      exchange input output nextCache (count + 1) total rest
        Right (Image size version)
          | size > fromIntegral maxThumbnailBytes -> pure (Left (RenderFailed "too_large"))
          | size > 0 -> do
              let (known, extra) = Bytes.splitAt size rest
              remainder <- Bytes.hGet output (size - Bytes.length known)
              let image = known <> remainder
              pure $
                if Bytes.length image == size && validThumbnail image
                  then Right (image, version, extra)
                  else Left (RenderFailed "dimensions")
        Right (Failure reason)
          | reason `elem` ["timeout", "navigation", "entry", "exit", "limit", "too_large", "dimensions"] ->
              pure (Left (RenderFailed reason))
        _ -> pure (Left (RenderFailed "exit"))

    waitForCleanup directory = do
      names <- filter (all isDigit) <$> listDirectory "/proc"
      lingering <- traverse (usesProfile directory) names
      if or lingering then threadDelay 20_000 >> waitForCleanup directory else pure ()
    usesProfile directory pid = do
      result <- try @IOException $ withBinaryFile ("/proc" </> pid </> "cmdline") ReadMode (`Bytes.hGet` 16_384)
      let marker = "--user-data-dir=" <> encodeUtf8 (Text.pack (directory <> "/"))
      pure $ either (const False) (any (Bytes.isPrefixOf marker) . Bytes.split 0) result

    stop (input, output, _, process) = do
      mapM_ (ignoreIO . hClose) (foldMap (maybe [] pure) [input, output])
      pid <- getPid process
      case pid of
        Nothing -> pure ()
        Just owned -> do
          ignoreIO (terminateProcess process)
          threadDelay 100_000
          -- An unreaped leader reserves this PID. On Linux --kill-child
          -- kills namespace PID 1, including descendants that called setsid.
          case driver.launcher of
            Isolated _ -> ignoreIO (signalProcess sigKILL owned)
            FixtureDriver -> ignoreIO (signalProcessGroup sigKILL owned)
      _ <- waitForProcess process
      pure ()

send :: Handle -> Value -> ByteString -> IO ()
send input message bytes = do
  let encoded = Lazy.toStrict (encode message)
  unless (Bytes.length encoded <= 65536) (fail "driver frame too long")
  Bytes.hPut input (encoded <> "\n")
  Bytes.hPut input bytes

readLine :: Handle -> ByteString -> IO (ByteString, ByteString)
readLine output pending =
  let (line, rest) = Bytes.break (== 10) pending
   in if Bytes.length line > 65536
        then fail "driver frame too long"
        else
          if not (Bytes.null rest)
            then pure (line, Bytes.drop 1 rest)
            else do
              more <- Bytes.hGetSome output 8192
              if Bytes.null more then fail "truncated driver frame" else readLine output (pending <> more)

ignoreIO :: IO () -> IO ()
ignoreIO operation = try @IOException operation >> pure ()
