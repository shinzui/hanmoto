module LocalLock (withLocalLock, privateDirectory) where

import Control.Concurrent (threadDelay)
import Control.Exception (bracket, throwIO)
import Control.Monad (unless)
import Foreign.C (CInt (..))
import System.Directory (createDirectoryIfMissing)
import System.Posix.Files
  ( fileOwner,
    getFdStatus,
    getSymbolicLinkStatus,
    isDirectory,
    isRegularFile,
    linkCount,
    setFileMode,
  )
import System.Posix.IO (OpenFileFlags (..), OpenMode (ReadWrite), closeFd, defaultFileFlags, openFd)
import System.Posix.Types (Fd (..))
import System.Posix.User (getEffectiveUserID)
import System.Timeout (timeout)

foreign import ccall unsafe "hanmoto_try_lock" tryLock :: CInt -> IO CInt

privateDirectory :: FilePath -> IO ()
privateDirectory path = do
  createDirectoryIfMissing True path
  status <- getSymbolicLinkStatus path
  owner <- getEffectiveUserID
  unless (isDirectory status && fileOwner status == owner) $
    throwIO (userError "Hanmoto state requires a private user-owned directory.")
  setFileMode path 0o700

withLocalLock :: FilePath -> IO a -> IO a
withLocalLock path action =
  bracket (openFd path ReadWrite flags) closeFd $ \fd@(Fd raw) -> do
    status <- getFdStatus fd
    owner <- getEffectiveUserID
    unless (isRegularFile status && fileOwner status == owner && linkCount status == 1) $
      throwIO (userError "Hanmoto requires a regular user-owned lock file.")
    let acquire =
          tryLock raw >>= \case
            1 -> pure ()
            0 -> threadDelay 100_000 >> acquire
            _ -> throwIO (userError "Could not acquire the Hanmoto lock.")
    timeout 30_000_000 acquire >>= \case
      Just () -> action
      Nothing -> throwIO (userError "Another Hanmoto command is still using this state. Try again.")
  where
    flags = defaultFileFlags {creat = Just 0o600, nofollow = True, nonBlock = True, cloexec = True}
