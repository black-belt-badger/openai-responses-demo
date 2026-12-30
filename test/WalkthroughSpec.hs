{-# LANGUAGE OverloadedStrings #-}
module WalkthroughSpec (spec) where

import OpenAI.Responses.API (Outcome(..), Output(..), Response(..))
import Test.Hspec
import Walkthrough.Model

spec :: Spec
spec = do
  let walkthrough = interruptedWalkthrough "A provisional response"
  it "starts on the decoded partial text" $ do
    selectedStep walkthrough `shouldBe` ResponseText
    detail walkthrough `shouldBe` "A provisional response"
  it "shows the interruption as a separate outcome and can return to the text" $ do
    let terminal = selectStep TerminalOutcome walkthrough
    selectedStep terminal `shouldBe` TerminalOutcome
    detail terminal `shouldBe` "Interrupted"
    let partial = selectStep ResponseText terminal
    selectedStep partial `shouldBe` ResponseText
    detail partial `shouldBe` "A provisional response"
  it "switches between the decoded refusal and the refusal outcome" $ do
    let response = Response "resp_test" Completed [Refusal "Alternate refusal wording"]
    case refusalWalkthrough response of
      Left err -> expectationFailure err
      Right refusal -> do
        selectedStep refusal `shouldBe` ResponseText
        detail refusal `shouldBe` "Alternate refusal wording"
        let terminal = selectStep TerminalOutcome refusal
        selectedStep terminal `shouldBe` TerminalOutcome
        detail terminal `shouldBe` "Response refused.\nWire status: completed"
        detail (selectStep ResponseText terminal) `shouldBe` "Alternate refusal wording"
  it "rejects a completed response containing only answer text" $ do
    let response = Response "resp_test" Completed [Answer "A complete answer"]
    case refusalWalkthrough response of
      Left err -> err `shouldBe` "Expected the refusal fixture to contain a refusal."
      Right _ -> expectationFailure "A completed answer opened a refusal walkthrough."
  describe "complete response" $ do
    it "starts on ordered answer segments and can navigate to completion and back" $ do
      let answers = [Answer "Second example", OtherOutput "reasoning", Answer "First example"]
      case completeWalkthrough (Response "resp_test" Completed answers) of
        Left err -> expectationFailure err
        Right complete -> do
          selectedStep complete `shouldBe` ResponseText
          detail complete `shouldBe` "Second example\nFirst example"
          let terminal = selectStep TerminalOutcome complete
          selectedStep terminal `shouldBe` TerminalOutcome
          detail terminal `shouldBe` "Completed"
          let answer = selectStep ResponseText terminal
          selectedStep answer `shouldBe` ResponseText
          detail answer `shouldBe` detail complete
    it "rejects a refusal even when there is also answer text" $ do
      expectCompleteRejection Completed [Refusal "No"] refusalError
      expectCompleteRejection Completed [Answer "Some text", Refusal "No"] refusalError
    it "rejects an incomplete response with partial text" $
      expectCompleteRejection (Incomplete Nothing) [Answer "Partial text"]
        "Invalid complete fixture: Response status: Incomplete Nothing"
    it "rejects a completed response without answer segments" $
      expectCompleteRejection Completed [OtherOutput "reasoning"]
        "Expected the complete fixture to contain answer text."
  where
    refusalError = "Invalid complete fixture: Refusal: [\"No\"]"

expectCompleteRejection :: Outcome -> [Output] -> String -> Expectation
expectCompleteRejection state items expected =
  case completeWalkthrough (Response "resp_test" state items) of
    Left err -> err `shouldBe` expected
    Right _ -> expectationFailure "An invalid response opened a complete walkthrough."
