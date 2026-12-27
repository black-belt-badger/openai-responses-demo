module DemoSpec (spec) where

import OpenAI.Responses.Demo
import Test.Hspec
import Test.QuickCheck

spec :: Spec
spec = do
  it "keeps model and prompt intact in offline mode" $ property $ \m p ->
    parseCommand ["preview",m,p] == Just (Preview m p)
  it "requires an explicit execution mode" $
    parseCommand ["model","prompt"] `shouldBe` Nothing
