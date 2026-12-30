{-# LANGUAGE OverloadedStrings #-}
module WalkthroughSpec (spec) where

import Data.Text (Text)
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
  describe "fixture browser" $ do
    it "starts at Complete and keeps selection within the list bounds" $ do
      expectList CompleteFixture initialBrowser
      expectList CompleteFixture (moveBrowser Up initialBrowser)
      let refusal = moveBrowser Down initialBrowser
      expectList RefusalFixture refusal
      let interrupted = moveBrowser Down refusal
      expectList InterruptedFixture interrupted
      expectList InterruptedFixture (moveBrowser Down interrupted)
      expectList RefusalFixture (moveBrowser Up interrupted)
    it "opens text, switches steps, and returns to the same selection" $ do
      let opened = openFixture (Right walkthrough) (moveBrowser Down (moveBrowser Down initialBrowser))
      expectDetail InterruptedFixture ResponseText "A provisional response" opened
      let terminal = moveBrowser Down opened
      expectDetail InterruptedFixture TerminalOutcome "Interrupted" terminal
      expectDetail InterruptedFixture ResponseText "A provisional response" (moveBrowser Up terminal)
      let list = backToFixtures terminal
      expectList InterruptedFixture list
      expectDetail InterruptedFixture ResponseText "A provisional response"
        (openFixture (Right walkthrough) list)
    it "can return from a fixture error and open a healthy fixture" $ do
      let broken = openFixture (Left "Malformed response") initialBrowser
      case moveBrowser Down broken of
        FixtureDetail CompleteFixture (Left err) -> err `shouldBe` "Malformed response"
        _ -> expectationFailure "Navigation replaced the fixture error."
      let list = backToFixtures broken
      expectList CompleteFixture list
      expectDetail InterruptedFixture ResponseText "A provisional response"
        (openFixture (Right walkthrough) (moveBrowser Down (moveBrowser Down list)))
  where
    refusalError = "Invalid complete fixture: Refusal: [\"No\"]"

expectList :: Fixture -> Browser -> Expectation
expectList expected (FixtureList fixture) = fixture `shouldBe` expected
expectList _ _ = expectationFailure "Expected the fixture list."

expectDetail :: Fixture -> Step -> Text -> Browser -> Expectation
expectDetail expectedFixture expectedStep expectedText browser = case browser of
  FixtureDetail fixture (Right walkthrough) -> do
    fixture `shouldBe` expectedFixture
    selectedStep walkthrough `shouldBe` expectedStep
    detail walkthrough `shouldBe` expectedText
  _ -> expectationFailure "Expected a decoded fixture detail."

expectCompleteRejection :: Outcome -> [Output] -> String -> Expectation
expectCompleteRejection state items expected =
  case completeWalkthrough (Response "resp_test" state items) of
    Left err -> err `shouldBe` expected
    Right _ -> expectationFailure "An invalid response opened a complete walkthrough."
