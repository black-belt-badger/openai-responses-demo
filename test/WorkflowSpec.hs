{-# LANGUAGE OverloadedStrings #-}
module WorkflowSpec (spec) where

import Data.Aeson
import Data.Aeson.Types (parseMaybe)
import Data.IORef
import qualified Network.HTTP.Client as HTTP
import Network.HTTP.Types
import qualified Network.Wai as Wai
import Network.Wai.Handler.Warp (testWithApplication)
import OpenAI.Responses.API
import OpenAI.Responses.Client
import OpenAI.Responses.Workflow
import Test.Hspec

spec :: Spec
spec = do
  it "runs a two-turn function call locally" $
    offlineToolDemo `shouldReturn` Right (Response "resp_final" Completed [Answer "42"])
  it "exercises the complete live suite against a four-request loopback server" $ do
    requests <- newIORef (0 :: Int)
    let app req respond = do
          index <- atomicModifyIORef' requests (\n -> (n+1,n))
          bytes <- Wai.strictRequestBody req
          let fields = decode bytes
              field k = fields >>= parseMaybe (.: k)
              valid = Wai.requestMethod req == "POST" && Wai.rawPathInfo req == "/v1/responses"
                && field "model" == Just (String "fixture-model") && field "max_output_tokens" == Just (Number 256)
              json = Wai.responseLBS status200 [(hContentType,"application/json")]
              reply ident items = encode (object ["id" .= String ident, "status" .= String "completed", "output" .= items])
              message t = object ["type" .= String "message","content" .= [object ["type" .= String "output_text","text" .= String t]]]
              frame event = "data: " <> encode event <> "\n\n"
              textDelta = object
                [ "type" .= String "response.output_text.delta", "sequence_number" .= Number 1
                , "item_id" .= String "msg_1", "output_index" .= Number 0, "content_index" .= Number 0
                , "delta" .= String "hello", "logprobs" .= ([] :: [Value])
                ]
              completedEvent = object
                [ "type" .= String "response.completed", "sequence_number" .= Number 2
                , "response" .= completedSnapshot
                ]
              expectedOutput = toJSON [object ["type" .= String "function_call_output", "call_id" .= String "abc", "output" .= String "42"]]
              reject = Wai.responseLBS status400 [] "{}"
              result = case index of
                0 -> json (reply "r0" [message "hello"])
                1 | field "stream" == Just (Bool True) -> Wai.responseLBS status200 [(hContentType,"text/event-stream")]
                      (frame textDelta <> frame completedEvent)
                2 | field "tool_choice" == Just (object ["type" .= String "function","name" .= String "double_integer"]) ->
                      json (reply "r2" [object ["type" .= String "function_call","call_id" .= String "abc",
                        "name" .= String "double_integer","arguments" .= String "{\"number\":21}"]])
                3 | field "previous_response_id" == Just (String "r2"), field "input" == Just expectedOutput ->
                      json (reply "r3" [message "42"])
                _ -> reject
          respond (if valid then result else reject)
    testWithApplication (pure app) $ \port -> do
      let settings = HTTP.managerSetProxy HTTP.noProxy HTTP.defaultManagerSettings
          route req = pure req { HTTP.secure = False, HTTP.host = "127.0.0.1", HTTP.port = port }
      manager <- HTTP.newManager settings { HTTP.managerModifyRequest = route }
      smoke (newClientWithManager manager "fixture-key") "fixture-model" `shouldReturn` Right ()
    readIORef requests `shouldReturn` 4

completedSnapshot :: Value
completedSnapshot = object
  [ "object" .= String "response", "id" .= String "r1", "status" .= String "completed"
  , "created_at" .= Number 1, "completed_at" .= Number 2, "model" .= String "fixture-model"
  , "access_programs" .= Null, "error" .= Null, "incomplete_details" .= Null
  , "metadata" .= object [], "instructions" .= Null, "temperature" .= Number 1, "top_p" .= Number 1
  , "tools" .= ([] :: [Value]), "tool_choice" .= String "auto", "parallel_tool_calls" .= False
  , "output" .= [object
      [ "type" .= String "message", "id" .= String "msg_1", "role" .= String "assistant"
      , "status" .= String "completed", "content" .= [object
          [ "type" .= String "output_text", "text" .= String "hello"
          , "annotations" .= ([] :: [Value]), "logprobs" .= ([] :: [Value])
          ]]
      ]]
  ]
