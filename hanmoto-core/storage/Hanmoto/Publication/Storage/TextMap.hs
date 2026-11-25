{-# LANGUAGE DeriveAnyClass #-}

module Hanmoto.Publication.Storage.TextMap
  ( CanonicalText (..),
    TextSpan (..),
    canonicalText,
    QuoteMatch (..),
    matchesPassage,
    locateQuote,
  )
where

import Data.Aeson (FromJSON, ToJSON)
import Data.ByteString qualified as Bytes
import Data.Char (isSpace)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as Encoding
import GHC.Generics (Generic)
import Zenacy.HTML qualified as Html

data CanonicalText = CanonicalText
  { text :: !Text,
    spans :: ![TextSpan]
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON)

-- Canonical offsets count Unicode scalar values. DOM offsets count UTF-16 code
-- units, and nodePath indexes childNodes from the document, including comments.
data TextSpan = TextSpan
  { normalizedStart :: !Int,
    normalizedEnd :: !Int,
    nodePath :: ![Int],
    domStart :: !Int,
    domEnd :: !Int
  }
  deriving stock (Eq, Show, Generic)
  deriving anyclass (FromJSON, ToJSON)

data Builder = Builder
  { offset :: !Int,
    pieces :: ![Text],
    spans :: ![TextSpan],
    pendingSpace :: !(Maybe ([Int], Int, Int))
  }

canonicalText :: Bytes.ByteString -> Either Text CanonicalText
canonicalText bytes = do
  decoded <- either (const (Left "The entry document must be UTF-8")) Right (Encoding.decodeUtf8' bytes)
  let html = maybe decoded id (Text.stripPrefix "\xfeff" decoded)
  parsed <- either (const (Left "Could not parse the entry document")) Right (Html.htmlParse (Html.HTMLOptions False False) html)
  let result = visit [] (Builder 0 [] [] Nothing) (Html.htmlResultDocument parsed)
  pure (CanonicalText (Text.concat (reverse result.pieces)) (reverse result.spans))

visit :: [Int] -> Builder -> Html.HTMLNode -> Builder
visit path builder = \case
  Html.HTMLDocument _ _ children -> visitChildren path builder children
  Html.HTMLElement name _ attributes children
    | not (hidden name attributes) -> visitChildren path builder children
  Html.HTMLText value -> appendNode (reverse path) value builder
  _ -> builder

visitChildren :: [Int] -> Builder -> [Html.HTMLNode] -> Builder
visitChildren parent builder children =
  foldl' (\current (index, child) -> visit (index : parent) current child) builder (zip [0 ..] children)

hidden :: Text -> [Html.HTMLAttr] -> Bool
hidden name attributes =
  name `elem` ["head", "script", "style", "template"]
    || any hides attributes
  where
    hides (Html.HTMLAttr key value _) = case key of
      "hidden" -> True
      "aria-hidden" -> Text.toLower (Text.strip value) == "true"
      "style" -> any invisible (Text.splitOn ";" value)
      _ -> False
    invisible decl =
      let compact = Text.toLower (Text.filter (not . isSpace) decl)
          style = maybe compact id (Text.stripSuffix "!important" compact)
       in style `elem` ["display:none", "visibility:hidden", "content-visibility:hidden"]

appendNode :: [Int] -> Text -> Builder -> Builder
appendNode path value builder =
  snd (foldl' append (0, builder) (Text.groupBy sameWhitespace value))
  where
    sameWhitespace first second = isSpace first == isSpace second
    append (start, current) run =
      let end = start + Text.foldl' (\size character -> size + if character > '\xffff' then 2 else 1) 0 run
          next
            | Just (first, _) <- Text.uncons run,
              isSpace first =
                case current.pendingSpace of
                  Nothing -> current {pendingSpace = Just (path, start, end)}
                  Just _ -> current
            | otherwise =
                let spaced = case current.pendingSpace of
                      Just (spacePath, spaceStart, spaceEnd)
                        | current.offset > 0 -> appendSpan spacePath spaceStart spaceEnd " " current
                      _ -> current
                 in appendSpan path start end run spaced {pendingSpace = Nothing}
       in (end, next)

appendSpan :: [Int] -> Int -> Int -> Text -> Builder -> Builder
appendSpan path start end value builder =
  let next = builder.offset + Text.length value
   in builder
        { offset = next,
          pieces = value : builder.pieces,
          spans = TextSpan builder.offset next path start end : builder.spans
        }

data QuoteMatch
  = QuoteFound !Int
  | QuoteMoved !Int
  | QuoteContext !Int
  | QuoteAmbiguous ![Int]
  | QuoteMissing
  deriving stock (Eq, Show)

matchesPassage :: CanonicalText -> Int -> Int -> Text -> Text -> Text -> Bool
matchesPassage canonical start end quote prefix suffix =
  start >= 0
    && end > start
    && end <= Text.length canonical.text
    && Text.take (end - start) after == quote
    && prefix `Text.isSuffixOf` before
    && suffix `Text.isPrefixOf` Text.drop (end - start) after
  where
    (before, after) = Text.splitAt start canonical.text

locateQuote :: CanonicalText -> Int -> Text -> Text -> Text -> QuoteMatch
locateQuote canonical original quote prefix suffix
  | Text.null quote = QuoteMissing
  | otherwise = case occurrences 0 "" canonical.text of
      [] -> QuoteMissing
      [(start, _)]
        | start == original -> QuoteFound start
        | otherwise -> QuoteMoved start
      matches -> case [start | (start, True) <- matches] of
        [start] -> QuoteContext start
        _ -> QuoteAmbiguous (map fst matches)
  where
    quoteLength = Text.length quote
    contextLength = Text.length prefix
    -- Advance one scalar from each match to include overlapping occurrences.
    occurrences offset previous remaining =
      let (gap, atQuote) = Text.breakOn quote remaining
       in case Text.uncons atQuote of
            Nothing -> []
            Just (first, rest) ->
              let !start = offset + Text.length gap
                  before = Text.takeEnd contextLength (previous <> Text.takeEnd contextLength gap)
                  matchesContext = before == prefix && suffix `Text.isPrefixOf` Text.drop quoteLength atQuote
                  nextContext = Text.takeEnd contextLength (Text.snoc before first)
               in (start, matchesContext) : occurrences (start + 1) nextContext rest
