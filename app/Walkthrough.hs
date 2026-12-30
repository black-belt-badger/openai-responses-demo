{-# LANGUAGE OverloadedStrings #-}
module Walkthrough (runCompleteWalkthrough, runInterruptedWalkthrough, runRefusalWalkthrough) where

import Brick
import Control.Monad (void)
import Data.Aeson (eitherDecodeFileStrict')
import qualified Data.ByteString as BS
import Data.IORef (modifyIORef', newIORef, readIORef)
import qualified Data.Text as T
import qualified Graphics.Vty as V
import OpenAI.Responses.API (Response)
import OpenAI.Responses.Stream (StreamError(..), StreamEvent(..), readEventStream)
import Paths_openai_responses_demo (getDataFileName)
import System.Exit (die)
import System.IO (IOMode(ReadMode), withBinaryFile)
import System.IO.Error (catchIOError)
import Walkthrough.Model

runInterruptedWalkthrough :: IO ()
runInterruptedWalkthrough = do
  path <- getDataFileName "examples/interrupted.sse"
  deltas <- newIORef []
  let collect (TextDelta text) = modifyIORef' deltas (text :)
      collect _ = pure ()
  outcome <- withBinaryFile path ReadMode $ \fixture ->
    readEventStream (BS.hGetSome fixture 4096) collect
  case outcome of
    Left Interrupted -> do
      text <- T.concat . reverse <$> readIORef deltas
      showWalkthrough (interruptedWalkthrough text)
    Left err -> die ("Cannot decode interrupted fixture: " ++ show err)
    Right _ -> die "Expected the interrupted fixture to end before a terminal event."

runRefusalWalkthrough :: IO ()
runRefusalWalkthrough = runJSONWalkthrough "refusal" "examples/refusal.json" refusalWalkthrough

runCompleteWalkthrough :: IO ()
runCompleteWalkthrough = runJSONWalkthrough "complete" "examples/text-response.json" completeWalkthrough

runJSONWalkthrough :: String -> FilePath -> (Response -> Either String Walkthrough) -> IO ()
runJSONWalkthrough scenario fixture classify = do
  path <- getDataFileName fixture
  decoded <- catchIOError (eitherDecodeFileStrict' path) $ \err ->
    die ("Cannot read " ++ scenario ++ " fixture: " ++ show err)
  case decoded of
    Left err -> die ("Cannot decode " ++ scenario ++ " fixture: " ++ err)
    Right response -> either die showWalkthrough (classify response)

showWalkthrough :: Walkthrough -> IO ()
showWalkthrough = void . defaultMain walkthroughApp

walkthroughApp :: App Walkthrough () ()
walkthroughApp = App
  { appDraw = drawWalkthrough
  , appChooseCursor = neverShowCursor
  , appHandleEvent = handleEvent
  , appStartEvent = pure ()
  , appAttrMap = const (attrMap V.defAttr [])
  }

handleEvent :: BrickEvent () () -> EventM () Walkthrough ()
handleEvent (VtyEvent (V.EvKey key [])) = case key of
  V.KUp -> modify (selectStep ResponseText)
  V.KDown -> modify (selectStep TerminalOutcome)
  V.KChar 'q' -> halt
  V.KEsc -> halt
  _ -> pure ()
-- Brick redraws on resize using the existing selection.
handleEvent _ = pure ()

drawWalkthrough :: Walkthrough -> [Widget ()]
drawWalkthrough walkthrough =
  [ vBox
      [ txtWrap (title walkthrough)
      , padTop (Pad 1) (row ResponseText)
      , row TerminalOutcome
      , padTop (Pad 1) (txtWrap (detail walkthrough))
      , padTop (Pad 1) (txtWrap "Up/Down: select. q or Esc: quit.")
      ]
  ]
  where
    row step = txtWrap (marker step <> stepLabel walkthrough step)
    marker step
      | step == selectedStep walkthrough = "> "
      | otherwise = "  "
