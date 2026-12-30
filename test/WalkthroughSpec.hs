{-# LANGUAGE OverloadedStrings #-}
module WalkthroughSpec (spec) where

import Test.Hspec
import Walkthrough.Model

spec :: Spec
spec = do
  let walkthrough = interruptedWalkthrough "A provisional response"
  it "starts on the decoded partial text" $ do
    selectedStep walkthrough `shouldBe` PartialText
    detail walkthrough `shouldBe` "A provisional response"
  it "shows the interruption as a separate outcome and can return to the text" $ do
    let terminal = selectStep TerminalOutcome walkthrough
    selectedStep terminal `shouldBe` TerminalOutcome
    detail terminal `shouldBe` "Interrupted"
    let partial = selectStep PartialText terminal
    selectedStep partial `shouldBe` PartialText
    detail partial `shouldBe` "A provisional response"
