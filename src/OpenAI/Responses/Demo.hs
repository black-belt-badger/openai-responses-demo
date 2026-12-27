module OpenAI.Responses.Demo (Command(..), parseCommand, runDemo) where

import Data.Aeson (encode)
import qualified Data.ByteString.Char8 as BS
import qualified Data.ByteString.Lazy.Char8 as LBS
import qualified Data.Text as T
import qualified Data.Text.IO as T
import OpenAI.Responses.API
import OpenAI.Responses.Client
import System.Environment (lookupEnv)
import System.Exit (die)

data Command = Preview String String | Live String String deriving (Eq, Show)

parseCommand :: [String] -> Maybe Command
parseCommand ["preview", modelName, prompt] = Just (Preview modelName prompt)
parseCommand ["live", modelName, prompt] = Just (Live modelName prompt)
parseCommand _ = Nothing

runDemo :: [String] -> IO ()
runDemo args = case parseCommand args of
  Nothing -> die "Usage: openai-responses-demo (preview|live) MODEL PROMPT"
  Just (Preview m p) -> LBS.putStrLn (encode (request m p))
  Just (Live m p) -> do
    key <- lookupEnv "OPENAI_API_KEY"
    case key of
      Just token | not (null token) -> do
        client <- newClient (BS.pack token)
        result <- createResponse client (request m p)
        case result of
          Left err -> die (show err)
          Right response -> mapM_ T.putStrLn (textSegments response)
      _ -> die "Set OPENAI_API_KEY to run live mode."
  where
    request m p = TextRequest (T.pack m) (T.pack p)
