{-# LANGUAGE OverloadedStrings #-}

module OpenAI.Responses.HttpDemo (HttpScenario(..), runHttpDemo, withHttpDemoPeer) where

import Control.Monad (unless, when)
import Data.Aeson (FromJSON, Value(..), decode, encode, object, toJSON, (.=))
import Data.ByteString (ByteString)
import qualified Data.ByteString.Lazy as LBS
import Data.IORef (atomicModifyIORef', newIORef, readIORef)
import Data.Text (Text)
import Data.Text.Encoding (decodeLatin1)
import qualified Data.Text.IO as Text
import qualified Network.HTTP.Client as HTTP
import Network.HTTP.Types
import qualified Network.Wai as Wai
import Network.Wai.Handler.Warp (testWithApplication)
import qualified OpenAI.Responses as R
import OpenAI.Responses.API (ServiceError(..))
import OpenAI.Responses.Client

data HttpScenario = PaginatedInputs | Compaction | Lifecycle deriving (Eq, Show)

runHttpDemo :: HttpScenario -> IO ()
runHttpDemo scenario = withHttpDemoPeer scenario $ \port -> do
  let route req = pure req { HTTP.secure = False, HTTP.host = "127.0.0.1", HTTP.port = port }
      settings = HTTP.managerSetProxy HTTP.noProxy HTTP.defaultManagerSettings
  manager <- HTTP.newManager settings { HTTP.managerModifyRequest = route }
  let client = newClientWithManager manager "fixture-key"
  case scenario of
    PaginatedInputs -> listInputs client
    Compaction -> compact client
    Lifecycle -> lifecycle client

withHttpDemoPeer :: HttpScenario -> (Int -> IO a) -> IO a
withHttpDemoPeer scenario usePeer = do
  remaining <- newIORef (script scenario)
  let peer req respond = do
        body <- Wai.strictRequestBody req
        step <- atomicModifyIORef' remaining $ \steps -> case steps of
          first : rest -> (rest, Just first)
          [] -> ([], Nothing)
        case step of
          Just (Step verb path query payload status reply)
            | Wai.requestMethod req == verb, Wai.rawPathInfo req == path, Wai.queryString req == query
            , maybe (LBS.null body) (\expected -> decode body == Just expected) payload ->
                respond (Wai.responseLBS status [(hContentType, "application/json"), ("x-request-id", "req_demo")] (encode reply))
          _ -> respond (Wai.responseLBS status400 [] "Unexpected loopback request")
  result <- testWithApplication (pure peer) usePeer
  pending <- readIORef remaining
  unless (null pending) (fail "The demo ended before all expected requests arrived")
  pure result

request :: FromJSON a => Client -> R.Request a event -> IO a
request client op = executeResponseRequest client op >>= either (fail . show) pure

listInputs :: Client -> IO ()
listInputs client = do
  size <- maybe (fail "Invalid page size") pure (R.pageSize 2)
  let fetch opts = do
        page <- request client (R.ListInputs "resp_inputs" opts)
        mapM_ printItem (R.responseItemListData page)
        when (R.responseItemListHasMore page) $
          fetch opts { R.after = R.Present (R.responseItemListLastId page) }
      printItem (R.ItemResourceInputMessageResource msg) = Text.putStrLn (R.inputMessageResourceId msg)
      printItem _ = fail "Expected an input message"
  fetch R.listDefaults { R.limit = R.Present size, R.order = R.Present R.Ascending }

compact :: Client -> IO ()
compact client = do
  let body = (R.mkCompactResponseMethodPublicBody (Just "fixture-model"))
        { R.compactResponseMethodPublicBodyPreviousResponseId = R.Present (Just "resp_history") }
  result <- request client (R.Compact body)
  case R.compactResourceOutput result of
    [R.ItemFieldCompaction item] ->
      Text.putStrLn (R.compactResourceId result <> " " <> R.compactionBodyId item)
    _ -> fail "Expected a compaction item"

lifecycle :: Client -> IO ()
lifecycle client = do
  let create = (R.textCreate "fixture-model" "Say hello") { R.createResponseBackground = R.Present (Just True) }
  first <- request client (R.Create create)
  let rid = R.responseId first
      printState response = case R.responseStatus response of
        R.Present state | R.responseId response == rid, String label <- toJSON state ->
          Text.putStrLn (rid <> " " <> label)
        _ -> fail "Missing status or unexpected response ID"
      get = R.Retrieve rid R.retrieveDefaults
  printState first
  request client get >>= printState
  request client (R.Cancel rid) >>= printState
  request client get >>= printState
  deleted <- request client (R.Delete rid)
  unless (R.deletedResponseId deleted == rid && R.deletedResponseDeleted deleted) (fail "Deletion was not confirmed")
  Text.putStrLn (rid <> " deleted")
  missing <- executeResponseRequest client get
  case missing of
    Left (ApiError 404 (Just reqId) (Just (ServiceError (Just "response_not_found") _))) ->
      Text.putStrLn (rid <> " 404 " <> decodeLatin1 reqId)
    _ -> fail "Expected response_not_found and a request ID after deletion"

-- The peer checks the raw HTTP requests independently of the typed client requests.
data Step = Step Method ByteString Query (Maybe Value) Status Value

script :: HttpScenario -> [Step]
script PaginatedInputs =
  [ page [] "msg_1" "msg/2" ["msg_1", "msg/2"] True
  , page [("after", Just "msg/2")] "msg_3" "msg_3" ["msg_3"] False ]
  where
    page cursor first lastId ids more = Step methodGet "/v1/responses/resp_inputs/input_items"
      ([("limit", Just "2"), ("order", Just "asc")] ++ cursor) Nothing status200 $
      object ["object" .= String "list", "first_id" .= String first, "last_id" .= String lastId,
              "has_more" .= Bool more, "data" .= map message ids]
    message ident = object ["id" .= String ident, "type" .= String "message", "role" .= String "user",
                            "content" .= [object ["type" .= String "input_text", "text" .= String "hello"]]]
script Compaction =
  [ Step methodPost "/v1/responses/compact" []
      (Just (object ["model" .= String "fixture-model", "previous_response_id" .= String "resp_history"])) status200 $
      object ["object" .= String "response.compaction", "id" .= String "cmp_demo", "created_at" .= Number 1,
              "safety_identifier" .= Null, "output" .= [object ["type" .= String "compaction",
                "id" .= String "item_compacted", "encrypted_content" .= String "opaque-fixture"]],
              "usage" .= object ["input_tokens" .= Number 3, "output_tokens" .= Number 1, "total_tokens" .= Number 4,
                "input_tokens_details" .= object ["cached_tokens" .= Number 0, "cache_write_tokens" .= Number 0],
                "output_tokens_details" .= object ["reasoning_tokens" .= Number 0]]] ]
script Lifecycle =
  [ Step methodPost "/v1/responses" [] (Just (object ["model" .= String "fixture-model",
      "input" .= String "Say hello", "background" .= Bool True])) status200 (snapshot "queued")
  , Step methodGet resource [] Nothing status200 (snapshot "in_progress")
  , Step methodPost (resource <> "/cancel") [] Nothing status200 (snapshot "cancelled")
  , Step methodGet resource [] Nothing status200 (snapshot "cancelled")
  , Step methodDelete resource [] Nothing status200 (object ["object" .= String "response.deleted",
      "id" .= String "resp_job", "deleted" .= Bool True])
  , Step methodGet resource [] Nothing status404 (object ["error" .= object
      ["code" .= String "response_not_found", "message" .= String "Response was deleted",
       "param" .= Null, "type" .= String "invalid_request_error"]]) ]
  where resource = "/v1/responses/resp_job"

snapshot :: Text -> Value
snapshot status = object
  [ "object" .= String "response", "id" .= String "resp_job", "status" .= status, "created_at" .= Number 1
  , "access_programs" .= Null, "metadata" .= object [], "error" .= Null, "incomplete_details" .= Null
  , "instructions" .= Null, "temperature" .= Number 1, "top_p" .= Number 1, "tools" .= ([] :: [Value])
  , "tool_choice" .= String "auto", "model" .= String "fixture-model", "parallel_tool_calls" .= Bool False
  , "output" .= ([] :: [Value]) ]
