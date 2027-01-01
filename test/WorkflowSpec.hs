{-# LANGUAGE OverloadedStrings #-}
module WorkflowSpec (spec) where

import Control.Concurrent (threadDelay)
import Control.Monad (when)
import Data.Aeson
import Data.Aeson.Types (parseMaybe)
import qualified Data.ByteString as BS
import qualified Data.ByteString.Lazy as LBS
import Data.IORef
import qualified Data.Text as Text
import Data.Text (Text)
import qualified Network.HTTP.Client as HTTP
import qualified Network.HTTP.Client.Internal as HTTP
import Network.HTTP.Types
import qualified Network.Wai as Wai
import Network.Wai.Handler.Warp (testWithApplication)
import OpenAI.Responses.API (Outcome(Completed), Output(Answer), Response(Response))
import OpenAI.Responses.Client (executeResponseRequest, newClientWithManager)
import qualified OpenAI.Responses as R
import OpenAI.Responses.Workflow (offlineToolDemo, smoke)
import Test.Hspec

data SmokePeer
  = FinalAnswer Text | MalformedArguments | TimeoutAfterStorage | LostCreationReply | DivergentStream

data DeletionPeer
  = ConfirmDeletion | WrongDeletedId | WrongObject | DeletionNotConfirmed | RejectDeletion | LostDeletionReply

data Cleanup = Confirmed Text | Unresolved Text | StoredIdUnknown | NotRequired
  deriving (Eq, Show)

data Call = Call Method BS.ByteString (Maybe Value)
  deriving (Eq, Show)

data Rehearsal = Rehearsal (Either String ()) Cleanup [Call]
  deriving (Eq, Show)

spec :: Spec
spec = do
  it "runs a two-turn function call locally" $
    offlineToolDemo `shouldReturn` Right (Response "resp_final" Completed [Answer "42"])
  describe "four-request smoke suite over loopback" $ do
    let badAnswer = Left "Expected the tool result 42"
        withAnswer answer expected = do
          Rehearsal result cleanup calls <- rehearse (FinalAnswer answer) ConfirmDeletion
          result `shouldBe` expected
          cleanup `shouldBe` Confirmed storedId
          expectCalls 4 True calls
    it "accepts the bare tool result and confirms cleanup for the stored turn" $
      withAnswer "42" (Right ())
    it "accepts the observed hosted answer" $
      withAnswer "The result of doubling 21 is 42." (Right ())
    it "rejects a wrong result in the observed sentence form" $
      withAnswer "The result of doubling 21 is 43." badAnswer
    it "rejects a larger number containing 42" $
      withAnswer "142" badAnswer
    it "rejects contradictory text and still cleans up the stored response" $
      withAnswer "The result of doubling 21 is 42. Actually, it is 43." badAnswer
    it "rejects a terminal SSE message that differs from the observed delta before storage" $ do
      Rehearsal result cleanup calls <- rehearse DivergentStream ConfirmDeletion
      result `shouldBe` Left "Stream deltas differ from terminal text"
      cleanup `shouldBe` NotRequired
      expectCalls 2 False calls
    it "cleans up a known stored response after malformed tool arguments" $ do
      Rehearsal result cleanup calls <- rehearse MalformedArguments ConfirmDeletion
      result `shouldSatisfy` either (Text.isInfixOf "number" . Text.pack) (const False)
      cleanup `shouldBe` Confirmed storedId
      expectCalls 3 True calls
    it "cleans up a known stored response after the fourth request times out" $ do
      Rehearsal result cleanup calls <- rehearse TimeoutAfterStorage ConfirmDeletion
      result `shouldBe` Left "TransportError"
      cleanup `shouldBe` Confirmed storedId
      expectCalls 4 True calls
    it "leaves a lost creation reply unresolved without guessing an ID or retrying" $ do
      Rehearsal result cleanup calls <- rehearse LostCreationReply ConfirmDeletion
      result `shouldSatisfy` either (const True) (const False)
      cleanup `shouldBe` StoredIdUnknown
      expectCalls 3 False calls
    let unsuccessful =
          [("wrong ID", WrongDeletedId), ("wrong object", WrongObject),
           ("unconfirmed flag", DeletionNotConfirmed), ("failed request", RejectDeletion),
           ("lost deletion reply", LostDeletionReply)]
    mapM_ (\(description, deletion) -> it ("preserves the workflow error with " ++ description) $ do
      Rehearsal result cleanup calls <- rehearse (FinalAnswer "43") deletion
      result `shouldBe` badAnswer
      cleanup `shouldBe` Unresolved storedId
      expectCalls 4 True calls) unsuccessful
    it "reports cleanup failure separately from a successful workflow" $ do
      Rehearsal result cleanup calls <- rehearse (FinalAnswer "42") RejectDeletion
      result `shouldBe` Right ()
      cleanup `shouldBe` Unresolved storedId
      expectCalls 4 True calls

storedId :: Text
storedId = "resp_stored"

expectCalls :: Int -> Bool -> [Call] -> Expectation
expectCalls count shouldDelete calls = do
  let post = [payload | Call method "/v1/responses" payload <- calls, method == methodPost]
      expectedRoutes = replicate count (methodPost, "/v1/responses")
        ++ [(methodDelete, "/v1/responses/resp_stored") | shouldDelete]
  [(method,path) | Call method path _ <- calls] `shouldBe` expectedRoutes
  map (field "store") post `shouldBe` map (Just . Bool) (take count [False,False,True,False])
  map (field "max_output_tokens") post `shouldBe` replicate count (Just (Number 256))

field :: Key -> Maybe Value -> Maybe Value
field name payload = payload >>= parseMaybe (withObject "request" (.: name))

rehearse :: SmokePeer -> DeletionPeer -> IO Rehearsal
rehearse workflowPeer deletionPeer = do
  seen <- newIORef []
  attemptedStorage <- newIORef False
  currentRequestStores <- newIORef False
  storedResponse <- newIORef Nothing
  testWithApplication (pure (peer seen workflowPeer deletionPeer)) $ \port -> do
    let settings = HTTP.managerSetProxy HTTP.noProxy HTTP.defaultManagerSettings
        route req
          | HTTP.host req == "api.openai.com" && HTTP.secure req = do
              let storesResponse = HTTP.method req == methodPost && HTTP.path req == "/v1/responses"
                    && stores (HTTP.requestBody req)
              -- The smoke workflow is sequential. Record the request flag
              -- here, before the HTTP response drops the original body.
              writeIORef currentRequestStores storesResponse
              when storesResponse (writeIORef attemptedStorage True)
              pure req {HTTP.secure = False, HTTP.host = "127.0.0.1", HTTP.port = port}
          | HTTP.host req == "127.0.0.1" && HTTP.port req == port && not (HTTP.secure req) = pure req
          | otherwise = fail "unexpected smoke origin"
    manager <- HTTP.newManager settings
      { HTTP.managerModifyRequest = route
      , HTTP.managerModifyResponse = observeStoredReply currentRequestStores storedResponse
      , HTTP.managerResponseTimeout = HTTP.responseTimeoutMicro 300000
      }
    let oneShot = manager {HTTP.mRetryableException = const False}
        client = newClientWithManager oneShot "fixture-key"
    result <- smoke client "fixture-model"
    stored <- readIORef storedResponse
    attempted <- readIORef attemptedStorage
    cleanup <- case stored of
      Nothing -> pure (if attempted then StoredIdUnknown else NotRequired)
      Just rid -> do
        answer <- executeResponseRequest client (R.Delete rid)
        pure $ case answer of
          Right receipt | R.deletedResponseId receipt == rid && R.deletedResponseDeleted receipt -> Confirmed rid
          _ -> Unresolved rid
    Rehearsal result cleanup . reverse <$> readIORef seen

stores :: HTTP.RequestBody -> Bool
stores body = field "store" (case body of
  HTTP.RequestBodyLBS bytes -> decode bytes
  HTTP.RequestBodyBS bytes -> decodeStrict' bytes
  _ -> Nothing) == Just (Bool True)

-- Observe only the response received by the client. A peer can create the
-- synthetic resource and lose the reply before any ID reaches the operator.
observeStoredReply :: IORef Bool -> IORef (Maybe Text) -> HTTP.Response HTTP.BodyReader
                   -> IO (HTTP.Response HTTP.BodyReader)
observeStoredReply currentRequestStores stored response = do
  storedTurn <- readIORef currentRequestStores
  let original = HTTP.getOriginalRequest response
  if HTTP.responseStatus response /= status200 || HTTP.method original /= methodPost
     || HTTP.path original /= "/v1/responses" || not storedTurn
    then pure response
    else do
      chunks <- newIORef []
      let body = do
            chunk <- HTTP.responseBody response
            if BS.null chunk
              then do
                raw <- LBS.fromChunks . reverse <$> readIORef chunks
                let replyFields = decode raw
                case (field "object" replyFields, field "id" replyFields) of
                  (Just (String "response"), Just (String rid)) | not (Text.null rid) ->
                    writeIORef stored (Just rid)
                  _ -> pure ()
              else modifyIORef' chunks (chunk :)
            pure chunk
      pure response {HTTP.responseBody = body}

peer :: IORef [Call] -> SmokePeer -> DeletionPeer -> Wai.Application
peer seen workflowPeer deletionPeer req respond = do
  bytes <- Wai.strictRequestBody req
  let method = Wai.requestMethod req
      path = Wai.rawPathInfo req
      payload = decode bytes
  index <- atomicModifyIORef' seen $ \calls ->
    (Call method path payload : calls, length calls)
  if lookup hAuthorization (Wai.requestHeaders req) /= Just "Bearer fixture-key"
    then respond reject
    else case (method, path) of
      ("POST", "/v1/responses")
        | field "model" payload == Just (String "fixture-model")
        , field "max_output_tokens" payload == Just (Number 256) ->
            smokeReply workflowPeer index payload >>= respond
      ("DELETE", "/v1/responses/resp_stored") -> respond (deleteReply deletionPeer)
      _ -> respond reject

smokeReply :: SmokePeer -> Int -> Maybe Value -> IO Wai.Response
smokeReply scenario index payload = case index of
  0 | notStored, noTools -> pure (reply "r0" [message "hello"])
  1 | notStored, noTools, field "stream" payload == Just (Bool True) -> pure streamReply
  2 | field "store" payload == Just (Bool True), approvedTool,
      field "parallel_tool_calls" payload == Just (Bool False),
      field "tool_choice" payload == Just (object ["type" .= String "function", "name" .= String "double_integer"]) ->
        pure $ case scenario of
          LostCreationReply -> dropped
          MalformedArguments -> toolReply "{\"number\":\"not-an-integer\"}"
          _ -> toolReply "{\"number\":21}"
  3 | notStored, approvedTool, field "tool_choice" payload == Just (String "none"),
      field "previous_response_id" payload == Just (String storedId),
      field "input" payload == Just (toJSON [object ["type" .= String "function_call_output",
        "call_id" .= String "abc", "output" .= String "42"]]) ->
        case scenario of
          TimeoutAfterStorage -> threadDelay 800000 >> pure (reply "r3" [message "42"])
          FinalAnswer answer -> pure (reply "r3" [message answer])
          _ -> pure reject
  _ -> pure reject
  where
    notStored = field "store" payload == Just (Bool False)
    noTools = field "tools" payload == Nothing
    approvedTool = field "tools" payload == Just (toJSON [object
      ["type" .= String "function", "name" .= String "double_integer", "strict" .= True,
       "description" .= String "Return twice the given integer.", "parameters" .= object
         ["type" .= String "object", "additionalProperties" .= False,
          "properties" .= object ["number" .= object ["type" .= String "integer"]],
          "required" .= [String "number"]]]])
    toolReply arguments = reply storedId [object ["type" .= String "function_call",
      "call_id" .= String "abc", "name" .= String "double_integer", "arguments" .= String arguments]]
    streamReply = Wai.responseLBS status200 [(hContentType, "text/event-stream")] $
      frame (object ["type" .= String "response.output_text.delta", "sequence_number" .= Number 1,
        "item_id" .= String "msg_1", "output_index" .= Number 0, "content_index" .= Number 0,
        "delta" .= String delta, "logprobs" .= ([] :: [Value])]) <>
      frame (object ["type" .= String "response.completed", "sequence_number" .= Number 2,
        "response" .= completedSnapshot])
    delta = case scenario of
      DivergentStream -> "different"
      _ -> "hello"
    frame event = "data: " <> encode event <> "\n\n"

reply :: Text -> [Value] -> Wai.Response
reply rid items = json (object
  ["id" .= rid, "object" .= String "response", "status" .= String "completed", "output" .= items])

message :: Text -> Value
message text = object ["type" .= String "message", "content" .= [object
  ["type" .= String "output_text", "text" .= text]]]

json :: Value -> Wai.Response
json = Wai.responseLBS status200 [(hContentType, "application/json")] . encode

reject :: Wai.Response
reject = Wai.responseLBS status400 [] "{}"

dropped :: Wai.Response
dropped = Wai.responseRaw (\_ _ -> pure ()) (Wai.responseLBS status500 [] "")

deleteReply :: DeletionPeer -> Wai.Response
deleteReply scenario = case scenario of
  ConfirmDeletion -> receipt "response.deleted" storedId True
  WrongDeletedId -> receipt "response.deleted" "resp_elsewhere" True
  WrongObject -> receipt "response" storedId True
  DeletionNotConfirmed -> receipt "response.deleted" storedId False
  RejectDeletion -> Wai.responseLBS status429 [] "{}"
  LostDeletionReply -> dropped
  where
    receipt :: Text -> Text -> Bool -> Wai.Response
    receipt kind rid deleted = json (object ["object" .= String kind, "id" .= rid, "deleted" .= deleted])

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
