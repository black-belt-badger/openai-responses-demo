{-# LANGUAGE OverloadedStrings #-}
module HttpDemoSpec (spec) where

import Data.Aeson (eitherDecode)
import qualified Network.HTTP.Client as HTTP
import Network.HTTP.Types (status404)
import qualified OpenAI.Responses as R
import OpenAI.Responses.HttpDemo (HttpScenario(Lifecycle), withHttpDemoPeer)
import Test.Hspec

spec :: Spec
spec = it "decodes the actual post-deletion peer reply as the pinned ErrorResponse" $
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
