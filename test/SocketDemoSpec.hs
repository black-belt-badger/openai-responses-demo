{-# LANGUAGE OverloadedStrings #-}
module SocketDemoSpec (spec) where

import Control.Concurrent (forkFinally, killThread, threadDelay)
import Control.Concurrent.MVar (newEmptyMVar, putMVar, readMVar, tryReadMVar, tryTakeMVar)
import Control.Exception (AsyncException(ThreadKilled), bracket, finally, fromException, throwIO, try)
import Control.Monad (unless, void)
import qualified Data.ByteString as BS
import qualified Data.ByteString.Lazy as LBS
import GHC.Conc (threadWaitRead)
import qualified Network.Socket as TCP
import qualified Network.Socket.ByteString as Net
import qualified Network.WebSockets as WS
import OpenAI.Responses.SocketDemo
import System.Timeout (timeout)
import Test.Hspec

spec :: Spec
spec = describe "loopback WebSocket supervision" $ do
  it "surfaces a peer failure with a connection pending before accept" $ do
    listenerRef <- newEmptyMVar
    let failure = userError "peer before accept"
        acquire listener _ = do
          putMVar listenerRef listener
          TCP.withFdSocket listener (threadWaitRead . fromIntegral)
          throwIO failure
    timeout 2000000 (try (runSocketDemoWithPeer acquire (const (fail "unexpected accept"))))
      `shouldReturn` Just (Left failure)
    readMVar listenerRef >>= expectClosed

  it "closes the client connection when the peer fails during upgrade" $ do
    accepted <- newEmptyMVar
    let failure = userError "peer during upgrade"
        acquire listener use = do
          (socket, _) <- TCP.accept listener
          putMVar accepted socket
          use socket
        peer socket = do
          readUpgrade socket BS.empty
          throwIO failure
        check = do
          timeout 2000000 (try (runSocketDemoWithPeer acquire peer))
            `shouldReturn` Just (Left failure)
          socket <- readMVar accepted
          -- The fixture owns the accepted end and leaves it open to observe EOF.
          timeout 2000000 (Net.recv socket 1) `shouldReturn` Just BS.empty
    check `finally` (tryTakeMVar accepted >>= mapM_ TCP.close)

  it "keeps the post-upgrade peer error when closing TCP wakes the client first" $ do
    listenerRef <- newEmptyMVar
    accepted <- newEmptyMVar
    closed <- newEmptyMVar
    let failure = userError "peer rejected first command"
        acquire listener use = do
          putMVar listenerRef listener
          bracket (fst <$> TCP.accept listener) release $ \socket -> do
            putMVar accepted socket
            use socket
        release socket = do
          TCP.close socket
          putMVar closed ()
          -- Widen the original race: EOF is visible before this worker exits.
          threadDelay 100000
        peer socket = do
          ws <- WS.makePendingConnection socket WS.defaultConnectionOptions >>= WS.acceptRequest
          void (WS.receiveData ws :: IO LBS.ByteString)
          throwIO failure
    timeout 2000000 (try (runSocketDemoWithPeer acquire peer))
      `shouldReturn` Just (Left failure)
    tryReadMVar closed `shouldReturn` Just ()
    readMVar listenerRef >>= expectClosed
    readMVar accepted >>= expectClosed

  it "preserves the client error when the peer throws during close" $ do
    listenerRef <- newEmptyMVar
    accepted <- newEmptyMVar
    teardown <- newEmptyMVar
    let acquire listener use = do
          putMVar listenerRef listener
          bracket (fst <$> TCP.accept listener) TCP.close $ \socket -> do
            putMVar accepted socket
            use socket
        peer socket = do
          ws <- WS.makePendingConnection socket WS.defaultConnectionOptions >>= WS.acceptRequest
          void (WS.receiveData ws :: IO LBS.ByteString)
          let awaitClientClose = do
                WS.sendBinaryData ws ("bad" :: LBS.ByteString)
                void (try (WS.receiveData ws :: IO LBS.ByteString) :: IO (Either WS.ConnectionException LBS.ByteString))
              failTeardown = do
                putMVar teardown ()
                throwIO (userError "secondary peer teardown")
          -- Throw even if scope exit cancels the peer waiting for Close.
          awaitClientClose `finally` failTeardown
    timeout 2000000 (runSocketDemoWithPeer acquire peer) `shouldReturn`
      Just (Left "InvalidSocketMessage \"Expected a WebSocket text message\"")
    tryReadMVar teardown `shouldReturn` Just ()
    readMVar listenerRef >>= expectClosed
    readMVar accepted >>= expectClosed

  it "cancels a stalled conversation and releases the peer and listener" $ do
    listenerRef <- newEmptyMVar
    ready <- newEmptyMVar
    stalled <- newEmptyMVar
    tornDown <- newEmptyMVar
    finished <- newEmptyMVar
    let acquire listener use = do
          putMVar listenerRef listener
          bracket (fst <$> TCP.accept listener) TCP.close use
        peer socket = do
          ws <- WS.makePendingConnection socket WS.defaultConnectionOptions >>= WS.acceptRequest
          void (WS.receiveData ws :: IO LBS.ByteString)
          (putMVar ready socket >> readMVar stalled) `finally` putMVar tornDown ()
        run = runSocketDemoWithPeer acquire peer
        check worker = do
          socket <- readMVar ready
          killThread worker
          outcome <- readMVar finished
          case outcome of
            Left err -> fromException err `shouldBe` Just ThreadKilled
            Right result -> expectationFailure ("Expected cancellation, got " ++ show result)
          tryReadMVar tornDown `shouldReturn` Just ()
          readMVar listenerRef >>= expectClosed
          expectClosed socket
    timeout 10000000 (bracket (forkFinally run (putMVar finished)) killThread check)
      `shouldReturn` Just ()

  -- The demo already bounds the entire exchange at ten seconds. A shorter
  -- outer timer also counts cold code loading and can cancel a healthy peer.
  it "allows the normal peer to finish after sending the continuation" $
    runSocketDemo Continuation `shouldReturn` Right ()
  it "retains SocketInterrupted after the normal peer drops the connection" $
    runSocketDemo AbruptClose `shouldReturn` Left "SocketInterrupted"

expectClosed :: TCP.Socket -> Expectation
expectClosed socket = TCP.withFdSocket socket pure `shouldReturn` (-1)

readUpgrade :: TCP.Socket -> BS.ByteString -> IO ()
readUpgrade socket seen = unless ("\r\n\r\n" `BS.isInfixOf` seen) $ do
  chunk <- Net.recv socket 4096
  if BS.null chunk then fail "connection closed before upgrade"
                   else readUpgrade socket (seen <> chunk)
