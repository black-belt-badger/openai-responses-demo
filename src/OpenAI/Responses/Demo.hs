{-# LANGUAGE OverloadedStrings #-}
module OpenAI.Responses.Demo (Command(..), parseCommand, runDemo) where

import Data.Aeson (eitherDecode, encode)
import qualified Data.ByteString.Char8 as BS
import qualified Data.ByteString.Lazy.Char8 as LBS
import qualified Data.Text as T
import qualified Data.Text.IO as T
import OpenAI.Responses.API
import OpenAI.Responses.Client
import OpenAI.Responses.HttpDemo
import OpenAI.Responses.SocketDemo
import OpenAI.Responses.Stream
import OpenAI.Responses.Workflow
import System.Environment (lookupEnv)
import System.Exit (die)
import System.IO (hFlush, stderr, stdin, stdout)

data Command = Preview String String | Live String String | Stream String String
             | HttpDemo HttpScenario | SocketDemo PeerScenario | Replay | ReplayStream | ToolDemo | LiveTests String deriving (Eq, Show)

parseCommand :: [String] -> Maybe Command
parseCommand ["preview", m, p] = Just (Preview m p)
parseCommand ["live", m, p] = Just (Live m p)
parseCommand ["stream", m, p] = Just (Stream m p)
parseCommand ["live-tests", m] = Just (LiveTests m)
parseCommand ["replay"] = Just Replay
parseCommand ["replay-stream"] = Just ReplayStream
parseCommand ["websocket-demo", "continuation"] = Just (SocketDemo Continuation)
parseCommand ["websocket-demo", "abrupt-close"] = Just (SocketDemo AbruptClose)
parseCommand ["http-demo", "paginated-inputs"] = Just (HttpDemo PaginatedInputs)
parseCommand ["http-demo", "compaction"] = Just (HttpDemo Compaction)
parseCommand ["http-demo", "lifecycle"] = Just (HttpDemo Lifecycle)
parseCommand ["tool-demo"] = Just ToolDemo
parseCommand _ = Nothing

runDemo :: [String] -> IO ()
runDemo args = case parseCommand args of
  Nothing -> die "Usage: (preview|live|stream) MODEL PROMPT | http-demo (paginated-inputs|compaction|lifecycle) | websocket-demo (continuation|abrupt-close) | replay | replay-stream | tool-demo | live-tests MODEL"
  Just (Preview m p) -> LBS.putStrLn (encode (TextRequest (T.pack m) (T.pack p)))
  Just Replay -> LBS.getContents >>= either die (printResponse True) . eitherDecode
  Just ReplayStream -> readEventStream (BS.hGetSome stdin 4096) emit >>= finishStream
  Just (SocketDemo scenario) -> runSocketDemo scenario >>= either die pure
  Just (HttpDemo scenario) -> runHttpDemo scenario
  Just ToolDemo -> offlineToolDemo >>= either die (printResponse True)
  Just (Live m p) -> withKey $ \client ->
    createDetailed client (TextRequest (T.pack m) (T.pack p)) >>= either (die . show) (printResponse True)
  Just (Stream m p) -> withKey $ \client -> do
    streamResponse client (TextRequest (T.pack m) (T.pack p)) emit >>= finishStream
  Just (LiveTests m) -> do
    optIn <- lookupEnv "OPENAI_RUN_LIVE"
    if optIn == Just "1" then withKey $ \client ->
      smoke client (T.pack m) >>= either die (const (putStrLn "Text, stream and tool round trip passed."))
    else die "Set OPENAI_RUN_LIVE=1 to opt into four billable requests."
  where
    finishStream :: Show e => Either e Response -> IO ()
    finishStream result = putStrLn "" >> either (die . show) (printResponse False) result
    emit (TextDelta t) = T.putStr t >> hFlush stdout
    emit _ = pure ()

withKey :: (Client -> IO ()) -> IO ()
withKey action = do
  key <- lookupEnv "OPENAI_API_KEY"
  case key of
    Just token | not (null token) -> newClient (BS.pack token) >>= action
    _ -> die "Set OPENAI_API_KEY for live requests."

printResponse :: Bool -> Response -> IO ()
printResponse printText r = do
  mapM_ render (output r)
  case outcome r of
    Completed | any refused (output r) -> die "Response refused."
              | otherwise -> pure ()
    state -> die ("Response status: " ++ show state)
  where
    render (Answer t) | printText = T.putStrLn t
    render (Refusal t) = T.hPutStrLn stderr ("Refusal: " <> t)
    render _ = pure ()
    refused (Refusal _) = True
    refused _ = False
