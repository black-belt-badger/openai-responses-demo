{-# LANGUAGE OverloadedStrings #-}
-- The qualified archive owns the requests, stream decoder and answer checks.
module Main where

import qualified Data.ByteString.Char8 as BS
import Network.HTTP.Client
import OpenAI.Responses.Client (newClientWithManager)
import OpenAI.Responses.Workflow (smoke)
import System.Environment (getArgs, getEnv)
import System.Exit (exitFailure)
import Text.Read (readMaybe)

main :: IO ()
main = do
  args <- getArgs
  case args of
    [value] | Just portNumber <- readMaybe value, portNumber > 0, portNumber <= 65535 -> do
      token <- BS.pack <$> getEnv "OPERATOR_LOCAL_TOKEN"
      let settings = managerSetProxy noProxy defaultManagerSettings
          route req
            | host req == "api.openai.com" && secure req && path req == "/v1/responses" =
                pure req {host="127.0.0.1", secure=False, port=portNumber, redirectCount=0}
            | host req == "127.0.0.1" && port req == portNumber && not (secure req) && path req == "/v1/responses" = pure req
            | otherwise = fail "unexpected workflow destination"
      manager <- newManager settings {managerRetryableException=const False, managerModifyRequest=route,
                                      managerResponseTimeout=responseTimeoutMicro 65000000}
      result <- smoke (newClientWithManager manager token) "gpt-6-luna"
      either (const exitFailure) pure result
    _ -> exitFailure
