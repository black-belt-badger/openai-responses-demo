{-# LANGUAGE OverloadedStrings #-}

module OpenAI.Responses.HttpDemo.Internal
  ( CompactionFixture(..), runCompactionDemo, compactionScript
  , Step(..), withPeer, loopbackClient, snapshot
  ) where

import Control.Monad (unless, when)
import Data.Aeson (FromJSON, Result(..), ToJSON, Value(..), decode, eitherDecode, encode, fromJSON, object, toJSON, (.=))
import Data.ByteString (ByteString)
import qualified Data.ByteString.Lazy as LBS
import Data.IORef (atomicModifyIORef', newIORef, readIORef, writeIORef)
import Data.Text (Text)
import qualified Data.Text.IO as Text
import qualified Network.HTTP.Client as HTTP
import Network.HTTP.Types
import qualified Network.Wai as Wai
import Network.Wai.Handler.Warp (testWithApplication)
import qualified OpenAI.Responses as R
import OpenAI.Responses.Client
import System.Exit (die)

data CompactionFixture
  = RetainedWindow
  | SingletonCompaction
  | UnknownCompactionItem
  | MissingCompactionItem
  | InvalidRetainedContent
  | PhasedAssistantItem

runCompactionDemo :: CompactionFixture -> IO ()
runCompactionDemo fixture = do
  result <- withPeer (compactionScript fixture) $ \port -> loopbackClient port >>= compact
  either die Text.putStrLn result

loopbackClient :: Int -> IO Client
loopbackClient port = do
  let route req = pure req { HTTP.secure = False, HTTP.host = "127.0.0.1", HTTP.port = port }
      settings = HTTP.managerSetProxy HTTP.noProxy HTTP.defaultManagerSettings
  manager <- HTTP.newManager settings { HTTP.managerModifyRequest = route }
  pure (newClientWithManager manager "fixture-key")

withPeer :: [Step] -> (Int -> IO a) -> IO a
withPeer steps usePeer = do
  remaining <- newIORef steps
  unexpected <- newIORef False
  let peer req respond = do
        body <- Wai.strictRequestBody req
        step <- atomicModifyIORef' remaining $ \pending -> case pending of
          first : rest -> (rest, Just first)
          [] -> ([], Nothing)
        case step of
          Just (Step verb path query payload status reply)
            | Wai.requestMethod req == verb, Wai.rawPathInfo req == path, Wai.queryString req == query
            , maybe (LBS.null body) (\expected -> decode body == Just expected) payload ->
                respond (Wai.responseLBS status [(hContentType, "application/json"), ("x-request-id", "req_demo")] (encode reply))
          _ -> do
            writeIORef unexpected True
            respond (Wai.responseLBS status400 [] "Unexpected loopback request")
  result <- testWithApplication (pure peer) usePeer
  sawUnexpected <- readIORef unexpected
  when sawUnexpected (fail "Unexpected loopback request")
  pending <- readIORef remaining
  unless (null pending) (fail "The demo ended before all expected requests arrived")
  pure result

compact :: Client -> IO (Either String Text)
compact client = do
  let body = (R.mkCompactResponseMethodPublicBody (Just "fixture-model"))
        { R.compactResponseMethodPublicBodyPreviousResponseId = R.Present (Just "resp_history") }
  result <- executeResponseRequest client (R.Compact body)
  case result of
    Left _ -> pure (Left "Compaction request failed")
    Right resource -> case continuation (R.compactResourceOutput resource) of
      Left reason -> pure (Left reason)
      Right (items, itemId) -> do
        let followUp = R.mkCreateResponse
              { R.createResponseModel = R.Present "fixture-model"
              , R.createResponseInput = R.Present (R.InputParamItems (items ++ [newUserMessage]))
              }
        resumed <- executeResponseRequest client (R.Create followUp)
        pure $ case resumed of
          Left _ -> Left "Compaction continuation request failed"
          Right _ -> Right (R.compactResourceId resource <> " " <> itemId)
  where
    newUserMessage = R.InputItemEasyInputMessage $
      (R.mkEasyInputMessage R.EasyInputMessageRoleUser (R.EasyInputMessageContentText "What comes next?"))
        { R.easyInputMessageType = R.Present R.EasyInputMessageTypeMessage }

continuation :: [R.ItemField] -> Either String ([R.InputItem], Text)
continuation output = do
  items <- traverse convert (zip [1 :: Int ..] output)
  case [R.compactionBodyId item | R.ItemFieldCompaction item <- output] of
    [itemId] -> Right (items, itemId)
    _ -> Left "Expected exactly one compaction item"
  where
    convert (position, item) =
      let atPosition reason = Left ("Compaction output item " ++ show position ++ ": " ++ reason)
       in case item of
        R.ItemFieldCompaction summary ->
          maybe (atPosition "invalid compaction summary") (Right . wrap . R.ItemCompaction) (checkedReplay summary)
        R.ItemFieldMessage msg
          | R.messageRole msg == R.MessageRoleUser, R.messagePhase msg == R.Omitted
          , not (null (R.messageContent msg)) ->
              maybe (atPosition "invalid retained user content") (Right . wrap . R.ItemInputMessage) (checkedReplay msg)
        _ -> atPosition "unsupported item"
    wrap = R.InputItemItem

-- Check the request schema and require a lossless conversion, including extras
-- such as the retained user message ID. Never report parser errors with data.
checkedReplay :: (ToJSON a, FromJSON b, ToJSON b) => a -> Maybe b
checkedReplay original =
  let wire = toJSON original
   in case fromJSON wire of
    Success replayed | toJSON replayed == wire -> Just replayed
    _ -> Nothing

-- The peer checks the raw HTTP requests independently of the typed client requests.
data Step = Step Method ByteString Query (Maybe Value) Status Value

compactionScript :: CompactionFixture -> [Step]
compactionScript scenario =
  Step methodPost "/v1/responses/compact" []
    (Just (fixtureJSON "{\"model\":\"fixture-model\",\"previous_response_id\":\"resp_history\"}"))
    status200 (compactionReply output) : followUp
  where
    retained = "{\"type\":\"message\",\"id\":\"msg_retained\",\"role\":\"user\",\"status\":\"completed\",\
               \\"content\":[{\"type\":\"input_text\",\"text\":\"Keep this turn\"}]}"
    opaque = "{\"type\":\"compaction\",\"id\":\"item_compacted\",\"encrypted_content\":\"opaque-fixture\"}"
    (output, followUp) = case scenario of
      RetainedWindow -> ([retained, opaque], [creation
        "{\"model\":\"fixture-model\",\"input\":[\
        \{\"type\":\"message\",\"id\":\"msg_retained\",\"role\":\"user\",\"status\":\"completed\",\
        \\"content\":[{\"type\":\"input_text\",\"text\":\"Keep this turn\"}]},\
        \{\"type\":\"compaction\",\"id\":\"item_compacted\",\"encrypted_content\":\"opaque-fixture\"},\
        \{\"type\":\"message\",\"role\":\"user\",\"content\":\"What comes next?\"}]}"])
      SingletonCompaction -> ([opaque], [creation
        "{\"model\":\"fixture-model\",\"input\":[\
        \{\"type\":\"compaction\",\"id\":\"item_compacted\",\"encrypted_content\":\"opaque-fixture\"},\
        \{\"type\":\"message\",\"role\":\"user\",\"content\":\"What comes next?\"}]}"])
      UnknownCompactionItem ->
        ([retained, "{\"type\":\"future_item\",\"secret\":\"opaque-future\"}", opaque], [])
      MissingCompactionItem -> ([retained], [])
      InvalidRetainedContent ->
        (["{\"type\":\"message\",\"id\":\"msg_invalid\",\"role\":\"user\",\"status\":\"completed\",\
          \\"content\":[{\"type\":\"future_content\",\"secret\":\"opaque-invalid\"}]}", opaque], [])
      PhasedAssistantItem ->
        ([retained, "{\"type\":\"message\",\"id\":\"msg_assistant\",\"role\":\"assistant\",\
          \\"status\":\"completed\",\"phase\":\"commentary\",\
          \\"content\":[{\"type\":\"output_text\",\"text\":\"Working\",\"annotations\":[],\"logprobs\":[]}]}", opaque], [])
    creation payload =
      Step methodPost "/v1/responses" [] (Just (fixtureJSON payload)) status200 (snapshot "resp_continued" "completed")

fixtureJSON :: LBS.ByteString -> Value
fixtureJSON = either (const (error "Invalid JSON in HTTP demo fixture")) id . eitherDecode

compactionReply :: [LBS.ByteString] -> Value
compactionReply items =
  object ["object" .= String "response.compaction", "id" .= String "cmp_demo", "created_at" .= Number 1,
          "safety_identifier" .= Null, "output" .= map fixtureJSON items,
          "usage" .= object ["input_tokens" .= Number 3, "output_tokens" .= Number 1, "total_tokens" .= Number 4,
            "input_tokens_details" .= object ["cached_tokens" .= Number 0, "cache_write_tokens" .= Number 0],
            "output_tokens_details" .= object ["reasoning_tokens" .= Number 0]]]

snapshot :: Text -> Text -> Value
snapshot ident status = object
  [ "object" .= String "response", "id" .= String ident, "status" .= status, "created_at" .= Number 1
  , "access_programs" .= Null, "metadata" .= object [], "error" .= Null, "incomplete_details" .= Null
  , "instructions" .= Null, "temperature" .= Number 1, "top_p" .= Number 1, "tools" .= ([] :: [Value])
  , "tool_choice" .= String "auto", "model" .= String "fixture-model", "parallel_tool_calls" .= Bool False
  , "output" .= ([] :: [Value]) ]
