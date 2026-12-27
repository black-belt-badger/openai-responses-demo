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
              expectedOutput = toJSON [object ["type" .= String "function_call_output", "call_id" .= String "abc", "output" .= String "42"]]
              reject = Wai.responseLBS status400 [] "{}"
              result = case index of
                0 -> json (reply "r0" [message "hello"])
                1 | field "stream" == Just (Bool True) -> Wai.responseLBS status200 [(hContentType,"text/event-stream")]
                      ("data: {\"type\":\"response.output_text.delta\",\"delta\":\"hello\"}\n\n"
                        <> "data: " <> encode (object ["type" .= String "response.completed",
                             "response" .= object ["id" .= String "r1","status" .= String "completed","output" .= [message "hello"]]]) <> "\n\n")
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
