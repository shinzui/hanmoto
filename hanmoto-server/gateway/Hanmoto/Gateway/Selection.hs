{-# LANGUAGE TemplateHaskell #-}

module Hanmoto.Gateway.Selection (selectionBridge) where

import Data.ByteString (ByteString)
import Data.FileEmbed (embedFile, makeRelativeToProject)

selectionBridge :: ByteString
selectionBridge = $(makeRelativeToProject "gateway/selection.js" >>= embedFile)
