{-# LANGUAGE OverloadedStrings #-}
module HttpDemoSpec (spec) where

import Control.Exception (bracket, try)
import Data.Aeson (eitherDecode)
import qualified Data.ByteString as BS
import GHC.IO.Handle (hDuplicate, hDuplicateTo)
import qualified Network.HTTP.Client as HTTP
import Network.HTTP.Types (status404)
import qualified Network.Socket as Socket
import qualified OpenAI.Responses as R
import OpenAI.Responses.Demo (runDemo)
import OpenAI.Responses.HttpDemo (HttpScenario(Lifecycle), withHttpDemoPeer)
import OpenAI.Responses.HttpDemo.Internal (CompactionFixture(..), runCompactionDemo)
import System.Exit (ExitCode(..))
import System.IO (Handle, IOMode(ReadMode, WriteMode), hClose, stderr, stdout)
import Test.Hspec

spec :: Spec
spec = do
  describe "offline standalone compaction" $ do
    it "continues with the full ordered window" $
      expectCompaction (runDemo ["http-demo", "compaction"]) (Right ()) "cmp_demo item_compacted\n" ""
    it "continues with the singleton window" $
      expectCompaction (runCompactionDemo SingletonCompaction) (Right ()) "cmp_demo item_compacted\n" ""
    it "rejects a future item between supported items" $
      expectRejected UnknownCompactionItem "Compaction output item 2: unsupported item\n"
    it "requires a compaction item" $
      expectRejected MissingCompactionItem "Expected exactly one compaction item\n"
    it "rejects invalid retained content" $
      expectRejected InvalidRetainedContent "Compaction output item 1: invalid retained user content\n"
    it "rejects a phased assistant item" $
      expectRejected PhasedAssistantItem "Compaction output item 2: unsupported item\n"

  it "decodes the actual post-deletion peer reply as the pinned ErrorResponse" $
    withHttpDemoPeer Lifecycle $ \port -> do
      manager <- HTTP.newManager (HTTP.managerSetProxy HTTP.noProxy HTTP.defaultManagerSettings)
      root <- HTTP.parseRequest ("http://127.0.0.1:" ++ show port ++ "/v1/responses")
      let send req = HTTP.httpLbs req manager
          job = root { HTTP.path = "/v1/responses/resp_job" }
      _ <- send root { HTTP.method = "POST", HTTP.requestBody = HTTP.RequestBodyLBS
        "{\"model\":\"fixture-model\",\"input\":\"Say hello\",\"background\":true}" }
      _ <- send job
      _ <- send job { HTTP.method = "POST", HTTP.path = "/v1/responses/resp_job/cancel" }
      _ <- send job
      _ <- send job { HTTP.method = "DELETE" }
      missing <- send job
      HTTP.responseStatus missing `shouldBe` status404
      let decoded = eitherDecode (HTTP.responseBody missing) :: Either String R.ErrorResponse
      fmap R.errorResponseError decoded `shouldBe`
        Right (R.mkError (Just "response_not_found") "Response was deleted" Nothing "invalid_request_error")

expectRejected :: CompactionFixture -> BS.ByteString -> Expectation
expectRejected fixture = expectCompaction (runCompactionDemo fixture) (Left (ExitFailure 1)) ""

expectCompaction :: IO () -> Either ExitCode () -> BS.ByteString -> BS.ByteString -> Expectation
expectCompaction action exit expectedOutput expectedError = do
  ((result, actualError), actualOutput) <- capture stdout (capture stderr (try action))
  result `shouldBe` exit
  actualOutput `shouldBe` expectedOutput
  actualError `shouldBe` expectedError

capture :: Handle -> IO a -> IO (a, BS.ByteString)
capture target action = do
  (reader, writer) <- Socket.socketPair Socket.AF_UNIX Socket.Stream Socket.defaultProtocol
  bracket (Socket.socketToHandle reader ReadMode) hClose $ \source -> do
    result <- bracket (Socket.socketToHandle writer WriteMode) hClose $ \sink ->
      bracket (hDuplicate target) hClose $ \original ->
        bracket (hDuplicateTo sink target) (const (hDuplicateTo original target)) (const action)
    bytes <- BS.hGetContents source
    pure (result, bytes)
