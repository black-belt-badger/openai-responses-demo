{-# LANGUAGE OverloadedStrings #-}
module Walkthrough
  ( runCompleteWalkthrough, runFixtureBrowser, runInterruptedWalkthrough
  , runRefusalWalkthrough, runToolCallWalkthrough
  ) where

import Brick hiding (Down, Up)
import Control.Monad (void)
import Control.Monad.IO.Class (liftIO)
import Data.Aeson (eitherDecodeFileStrict')
import qualified Data.ByteString as BS
import Data.IORef (modifyIORef', newIORef, readIORef)
import qualified Data.Text as T
import qualified Graphics.Vty as V
import OpenAI.Responses.API (Response)
import OpenAI.Responses.Stream (StreamError(..), StreamEvent(..), readEventStream)
import OpenAI.Responses.Workflow (offlineToolTrace)
import Paths_openai_responses_demo (getDataFileName)
import System.Exit (die)
import System.IO (IOMode(ReadMode), withBinaryFile)
import System.IO.Error (tryIOError)
import Walkthrough.Model

runInterruptedWalkthrough :: IO ()
runInterruptedWalkthrough = runWalkthrough InterruptedFixture

runRefusalWalkthrough :: IO ()
runRefusalWalkthrough = runWalkthrough RefusalFixture

runCompleteWalkthrough :: IO ()
runCompleteWalkthrough = runWalkthrough CompleteFixture

runToolCallWalkthrough :: IO ()
runToolCallWalkthrough = runWalkthrough ToolCallFixture

runWalkthrough :: Fixture -> IO ()
runWalkthrough fixture = loadFixture fixture >>= either die showWalkthrough

loadFixture :: Fixture -> IO (Either String Walkthrough)
loadFixture CompleteFixture = loadJSON "complete" "examples/text-response.json" completeWalkthrough
loadFixture RefusalFixture = loadJSON "refusal" "examples/refusal.json" refusalWalkthrough
loadFixture ToolCallFixture = fmap (fmap toolCallWalkthrough) offlineToolTrace
loadFixture InterruptedFixture = do
  path <- getDataFileName "examples/interrupted.sse"
  deltas <- newIORef []
  let collect (TextDelta text) = modifyIORef' deltas (text :)
      collect _ = pure ()
  outcome <- withBinaryFile path ReadMode $ \fixture ->
    readEventStream (BS.hGetSome fixture 4096) collect
  case outcome of
    Left Interrupted -> do
      text <- T.concat . reverse <$> readIORef deltas
      pure (Right (interruptedWalkthrough text))
    Left err -> pure (Left ("Cannot decode interrupted fixture: " ++ show err))
    Right _ -> pure (Left "Expected the interrupted fixture to end before a terminal event.")

loadJSON :: String -> FilePath -> (Response -> Either String Walkthrough) -> IO (Either String Walkthrough)
loadJSON scenario fixture classify = do
  path <- getDataFileName fixture
  decoded <- tryIOError (eitherDecodeFileStrict' path)
  pure $ case decoded of
    Left err -> Left ("Cannot read " ++ scenario ++ " fixture: " ++ show err)
    Right (Left err) -> Left ("Cannot decode " ++ scenario ++ " fixture: " ++ err)
    Right (Right response) -> classify response

runFixtureBrowser :: IO ()
runFixtureBrowser = void (defaultMain (terminalApp drawBrowser handleBrowserEvent) initialBrowser)

loadBrowserFixture :: Fixture -> IO (Either String Walkthrough)
loadBrowserFixture fixture = do
  loaded <- tryIOError (loadFixture fixture)
  pure $ case loaded of
    Left err -> Left (show err)
    Right (Right walkthrough)
      -- EOF without a terminal event can occur before any text is decoded.
      | fixture == InterruptedFixture && T.null (detail walkthrough) ->
          Left "Expected partial text before the interruption."
    Right result -> result

showWalkthrough :: Walkthrough -> IO ()
showWalkthrough = void . defaultMain (terminalApp (drawWalkthrough directControls) handleEvent)

terminalApp :: (s -> [Widget ()]) -> (BrickEvent () () -> EventM () s ()) -> App s () ()
terminalApp draw handle = App
  { appDraw = draw
  , appChooseCursor = neverShowCursor
  , appHandleEvent = handle
  , appStartEvent = pure ()
  , appAttrMap = const (attrMap V.defAttr [])
  }

handleEvent :: BrickEvent () () -> EventM () Walkthrough ()
handleEvent (VtyEvent (V.EvKey key [])) = case key of
  V.KUp -> modify (moveStep Up)
  V.KDown -> modify (moveStep Down)
  V.KChar 'q' -> halt
  V.KEsc -> halt
  _ -> pure ()
-- Brick redraws on resize using the existing selection.
handleEvent _ = pure ()

handleBrowserEvent :: BrickEvent () () -> EventM () Browser ()
handleBrowserEvent (VtyEvent (V.EvKey key [])) = case key of
  V.KUp -> modify (moveBrowser Up)
  V.KDown -> modify (moveBrowser Down)
  V.KEnter -> do
    browser <- get
    case browser of
      FixtureList fixture -> do
        loaded <- liftIO (loadBrowserFixture fixture)
        modify (openFixture loaded)
      FixtureDetail _ _ -> pure ()
  V.KChar 'b' -> modify backToFixtures
  V.KChar 'q' -> halt
  V.KEsc -> halt
  _ -> pure ()
handleBrowserEvent _ = pure ()

drawBrowser :: Browser -> [Widget ()]
drawBrowser (FixtureList selected) =
  [ vBox
      [ txt "Offline fixture browser"
      , padTop (Pad 1) (vBox (map row fixtures))
      , padTop (Pad 1) (txtWrap "Up/Down: select. Enter: open. q or Esc: quit.")
      ]
  ]
  where
    row fixture = txt (selectionMark (fixture == selected) <> fixtureLabel fixture)
drawBrowser (FixtureDetail fixture (Left err)) =
  [ vBox
      [ txtWrap ("Cannot open " <> fixtureLabel fixture <> " fixture")
      , padTop (Pad 1) (txtWrap (T.pack err))
      , padTop (Pad 1) (txtWrap backAndQuit)
      ]
  ]
drawBrowser (FixtureDetail _ (Right walkthrough)) =
  drawWalkthrough ("Up/Down: select. " <> backAndQuit) walkthrough

directControls :: T.Text
directControls = "Up/Down: select. q or Esc: quit."

backAndQuit :: T.Text
backAndQuit = "b: back. q or Esc: quit."

selectionMark :: Bool -> T.Text
selectionMark True = "> "
selectionMark False = "  "

drawWalkthrough :: T.Text -> Walkthrough -> [Widget ()]
drawWalkthrough controls walkthrough =
  [ vBox
      [ txtWrap (title walkthrough)
      , padTop (Pad 1) (vBox (map row (stepRows walkthrough)))
      , padTop (Pad 1) (txtWrap (detail walkthrough))
      , padTop (Pad 1) (txtWrap controls)
      ]
  ]
  where
    row (selected, label) = txtWrap (selectionMark selected <> label)
