{-# LANGUAGE OverloadedStrings #-}

module OpenAI.Responses.HttpDemo (HttpScenario(..), runHttpDemo, withHttpDemoPeer) where

import Control.Monad (unless, when)
import Data.Aeson (FromJSON, Value(..), object, toJSON, (.=))
import Data.Text.Encoding (decodeLatin1)
import qualified Data.Text.IO as Text
import Network.HTTP.Types
import qualified OpenAI.Responses as R
import OpenAI.Responses.API (ServiceError(..))
import OpenAI.Responses.Client
import OpenAI.Responses.HttpDemo.Internal
  ( CompactionFixture(RetainedWindow), Step(..), compactionScript, loopbackClient
  , runCompactionDemo, snapshot, withPeer
  )

data HttpScenario = PaginatedInputs | Compaction | Lifecycle deriving (Eq, Show)

runHttpDemo :: HttpScenario -> IO ()
runHttpDemo PaginatedInputs = withHttpDemoPeer PaginatedInputs $ \port -> loopbackClient port >>= listInputs
runHttpDemo Compaction = runCompactionDemo RetainedWindow
runHttpDemo Lifecycle = withHttpDemoPeer Lifecycle $ \port -> loopbackClient port >>= lifecycle

withHttpDemoPeer :: HttpScenario -> (Int -> IO a) -> IO a
withHttpDemoPeer = withPeer . script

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
script Compaction = compactionScript RetainedWindow
script Lifecycle =
  [ Step methodPost "/v1/responses" [] (Just (object ["model" .= String "fixture-model",
      "input" .= String "Say hello", "background" .= Bool True])) status200 (snapshot "resp_job" "queued")
  , Step methodGet resource [] Nothing status200 (snapshot "resp_job" "in_progress")
  , Step methodPost (resource <> "/cancel") [] Nothing status200 (snapshot "resp_job" "cancelled")
  , Step methodGet resource [] Nothing status200 (snapshot "resp_job" "cancelled")
  , Step methodDelete resource [] Nothing status200 (object ["object" .= String "response.deleted",
      "id" .= String "resp_job", "deleted" .= Bool True])
  , Step methodGet resource [] Nothing status404 (object ["error" .= object
      ["code" .= String "response_not_found", "message" .= String "Response was deleted",
       "param" .= Null, "type" .= String "invalid_request_error"]]) ]
  where resource = "/v1/responses/resp_job"
