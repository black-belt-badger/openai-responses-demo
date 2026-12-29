{-# LANGUAGE OverloadedStrings #-}

module OpenAI.Responses.SocketDemo (PeerScenario(..), runSocketDemo, runSocketDemoWithPeer) where

import Control.Concurrent.Async (waitSTM, withAsync)
import Control.Concurrent.STM (atomically, newEmptyTMVarIO, throwSTM, tryPutTMVar, tryReadTMVar)
import Control.Exception (SomeException, bracket, handle, onException, throwIO)
import Control.Monad (unless, void)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (ExceptT(..), runExceptT, throwE, withExceptT)
import Data.Aeson (Value(..), eitherDecode, eitherDecodeStrict', encode, object, (.=))
import qualified Data.ByteString.Lazy as LBS
import Data.Text (Text)
import qualified Data.Text.Encoding as Encoding
import qualified Data.Text.IO as Text
import qualified Network.Connection as Transport
import qualified Network.Socket as TCP
import qualified Network.WebSockets as WS
import qualified OpenAI.Responses as R
import OpenAI.Responses.WebSocket
import System.IO (hFlush, stdout)
import System.Timeout (timeout)

data PeerScenario = Continuation | AbruptClose deriving (Eq, Show)

runSocketDemo :: PeerScenario -> IO (Either String ())
runSocketDemo scenario = runSocketDemoWithPeer withAccepted (serve scenario)
  where
    withAccepted listener = bracket (fst <$> TCP.accept listener) TCP.close

data FirstFailure = PeerFailed SomeException | ClientFailed

-- | Run the standard conversation with a scoped loopback transport and peer.
-- The transport provider owns the accepted socket for the duration of its callback.
runSocketDemoWithPeer :: (TCP.Socket -> (TCP.Socket -> IO ()) -> IO ())
                      -> (TCP.Socket -> IO ()) -> IO (Either String ())
runSocketDemoWithPeer withTransport servePeer = do
  result <- timeout 10000000 $
    bracket (WS.makeListenSocket "127.0.0.1" 0) TCP.close $ \listener -> do
      port <- TCP.socketPort listener
      firstFailure <- newEmptyTMVarIO
      let record = atomically . void . tryPutTMVar firstFailure
          peerFailed err = record (PeerFailed err) >> throwIO err
          -- Record protocol failures inside the accepted socket's bracket,
          -- before its close can cause an unrelated EOF in the client.
          peerAction = handle peerFailed $
            withTransport listener (handle peerFailed . servePeer)
          markClientFailed = record ClientFailed
          clientAction = runClient port markClientFailed `onException` markClientFailed
      withAsync peerAction $ \peer ->
        withAsync clientAction $ \client -> atomically $ do
          failure <- tryReadTMVar firstFailure
          case failure of
            Just (PeerFailed err) -> throwSTM err
            Just ClientFailed -> waitSTM client
            Nothing -> waitSTM peer >> waitSTM client
  pure (maybe (Left "Loopback WebSocket timed out") id result)

runClient :: TCP.PortNumber -> IO () -> IO (Either String ())
runClient port markFailed = do
  context <- Transport.initConnectionContext
  let params = Transport.ConnectionParams "127.0.0.1" port Nothing Nothing
      talk socket = do
        outcome <- runExceptT (conversation socket) `onException` markFailed
        -- The pinned client sends Close after the conversation returns.
        case outcome of
          Left _ -> markFailed
          Right () -> pure ()
        pure outcome
  bracket (Transport.connectTo context params) Transport.connectionClose $ \connection -> do
    outcome <- withResponsesWebSocketOn connection "fixture-key" talk
    case outcome of
      Left err -> markFailed >> pure (Left (show err))
      Right value -> pure value

conversation :: ResponsesSocket -> ExceptT String IO ()
conversation socket = do
  let tool = R.mkFunctionTool "opening_time" (Just mempty)
      first = (R.socketCreate "fixture-model" (R.ResponsesWebSocketInputText "When do we open?"))
        { R.responsesClientEventResponseCreateTools = R.Present [R.RequestToolFunction tool] }
      send command = withExceptT show (ExceptT (sendResponseEvent socket (R.ClientCreate command)))
  send first
  response <- readTurn socket
  case R.responseOutput response of
    [R.OutputItemFunctionCall call] | R.functionToolCallName call == "opening_time"
      && eitherDecodeStrict' (Encoding.encodeUtf8 (R.functionToolCallArguments call)) == Right (object []) ->
        send (R.socketContinueFunction response call "09:00")
    _ -> throwE "Expected an opening_time call with empty arguments"
  final <- readTurn socket
  liftIO (Text.putStrLn (R.responseId final))

readTurn :: ResponsesSocket -> ExceptT String IO R.Response
readTurn socket = do
  event <- withExceptT show (ExceptT (receiveResponseEvent socket))
  case event of
    R.ServerError err -> throwE (show err)
    R.ServerStream stream -> case R.socketPayload stream of
      R.SocketOutputTextDelta delta -> do
        liftIO (Text.putStrLn (R.responseTextDeltaEventDelta delta) >> hFlush stdout)
        readTurn socket
      payload -> case R.terminal (R.asStreamEvent payload) of
        Just (R.Finished response) -> pure response
        Just other -> throwE (show other)
        Nothing -> readTurn socket
    other -> throwE ("Unexpected Responses event: " ++ show other)

serve :: PeerScenario -> TCP.Socket -> IO ()
serve scenario transport = do
  pending <- WS.makePendingConnection transport WS.defaultConnectionOptions
  unless (WS.requestPath (WS.pendingRequest pending) == "/v1/responses") (fail "Unexpected WebSocket path")
  socket <- WS.acceptRequest pending
  expectCommand socket (object
    [ "type" .= String "response.create", "input" .= String "When do we open?", "model" .= String "fixture-model"
    , "tools" .= [object ["type" .= String "function", "name" .= String "opening_time", "parameters" .= object []]] ])
  case scenario of
    AbruptClose -> WS.sendTextData socket (encode (object
      [ "type" .= String "response.output_text.delta", "sequence_number" .= Number 1
      , "output_index" .= Number 0, "content_index" .= Number 0, "item_id" .= String "msg_1"
      , "delta" .= String "Partial answer", "logprobs" .= ([] :: [Value]) ]))
      -- Returning drops TCP without a WebSocket close frame or terminal response.
    Continuation -> do
      let call = object ["type" .= String "function_call", "name" .= String "opening_time",
                         "id" .= String "item_1", "call_id" .= String "call_hours", "arguments" .= String "{}"]
      WS.sendTextData socket (completed 1 "resp_hours" [call])
      expectCommand socket (object
        [ "type" .= String "response.create", "model" .= String "fixture-model"
        , "previous_response_id" .= String "resp_hours", "input" .= [object
            ["type" .= String "function_call_output", "call_id" .= String "call_hours", "output" .= String "09:00"]] ])
      WS.sendTextData socket (completed 2 "resp_final" [])

expectCommand :: WS.Connection -> Value -> IO ()
expectCommand socket expected = do
  bytes <- WS.receiveData socket
  unless (eitherDecode bytes == Right expected) (fail ("Unexpected loopback command: " ++ show bytes))

completed :: Int -> Text -> [Value] -> LBS.ByteString
completed seqNo ident items = encode (object
  [ "type" .= String "response.completed", "sequence_number" .= seqNo
  , "response" .= object
      [ "object" .= String "response", "id" .= ident, "status" .= String "completed", "created_at" .= Number 1
      , "access_programs" .= Null, "metadata" .= object [], "error" .= Null, "incomplete_details" .= Null
      , "instructions" .= Null, "temperature" .= Number 1, "top_p" .= Number 1, "tools" .= ([] :: [Value])
      , "tool_choice" .= String "auto", "model" .= String "fixture-model", "parallel_tool_calls" .= False
      , "output" .= items ] ])
