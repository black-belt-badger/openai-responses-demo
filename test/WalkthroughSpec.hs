{-# LANGUAGE OverloadedStrings #-}
module WalkthroughSpec (spec) where

import Data.Aeson
import Data.Aeson.Types (parseMaybe)
import Data.IORef
import Data.List (isInfixOf)
import Data.Text (Text)
import OpenAI.Responses.API (FunctionCall(..), Outcome(..), Output(..), Response(..))
import OpenAI.Responses.Client (ClientError(..))
import OpenAI.Responses.Workflow (toolConversationTrace)
import Test.Hspec
import Walkthrough.Model

spec :: Spec
spec = do
  let walkthrough = interruptedWalkthrough "A provisional response"
  it "starts on the decoded partial text" $ do
    selectedLabels walkthrough `shouldBe` ["Partial text"]
    detail walkthrough `shouldBe` "A provisional response"
  it "shows the interruption as a separate outcome and can return to the text" $ do
    let terminal = moveStep Down walkthrough
    selectedLabels terminal `shouldBe` ["Terminal outcome"]
    detail terminal `shouldBe` "Interrupted"
    let partial = moveStep Up terminal
    selectedLabels partial `shouldBe` ["Partial text"]
    detail partial `shouldBe` "A provisional response"
  it "switches between the decoded refusal and the refusal outcome" $ do
    let response = Response "resp_test" Completed [Refusal "Alternate refusal wording"]
    case refusalWalkthrough response of
      Left err -> expectationFailure err
      Right refusal -> do
        selectedLabels refusal `shouldBe` ["Refusal text"]
        detail refusal `shouldBe` "Alternate refusal wording"
        let terminal = moveStep Down refusal
        selectedLabels terminal `shouldBe` ["Terminal outcome"]
        detail terminal `shouldBe` "Response refused.\nWire status: completed"
        detail (moveStep Up terminal) `shouldBe` "Alternate refusal wording"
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
          selectedLabels complete `shouldBe` ["Answer text"]
          detail complete `shouldBe` "Second example\nFirst example"
          let terminal = moveStep Down complete
          selectedLabels terminal `shouldBe` ["Terminal outcome"]
          detail terminal `shouldBe` "Completed"
          let answer = moveStep Up terminal
          selectedLabels answer `shouldBe` ["Answer text"]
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
      let toolCall = moveBrowser Down interrupted
      expectList ToolCallFixture toolCall
      expectList ToolCallFixture (moveBrowser Down toolCall)
      expectList RefusalFixture (moveBrowser Up interrupted)
    it "opens text, switches steps, and returns to the same selection" $ do
      let opened = openFixture (Right walkthrough) (moveBrowser Down (moveBrowser Down initialBrowser))
      expectDetail InterruptedFixture "Partial text" "A provisional response" opened
      let terminal = moveBrowser Down opened
      expectDetail InterruptedFixture "Terminal outcome" "Interrupted" terminal
      expectDetail InterruptedFixture "Partial text" "A provisional response" (moveBrowser Up terminal)
      let list = backToFixtures terminal
      expectList InterruptedFixture list
      expectDetail InterruptedFixture "Partial text" "A provisional response"
        (openFixture (Right walkthrough) list)
    it "can return from a fixture error and open a healthy fixture" $ do
      let broken = openFixture (Left "Malformed response") initialBrowser
      case moveBrowser Down broken of
        FixtureDetail CompleteFixture (Left err) -> err `shouldBe` "Malformed response"
        _ -> expectationFailure "Navigation replaced the fixture error."
      let list = backToFixtures broken
      expectList CompleteFixture list
      expectDetail InterruptedFixture "Partial text" "A provisional response"
        (openFixture (Right walkthrough) (moveBrowser Down (moveBrowser Down list)))
  describe "local tool call" $ do
    it "shows the actual call, continuation and final answer and navigates them in order" $ do
      (result, count) <- runLocalPartner "{\"number\":-17}" "call_test" "resp_start" "-34" $
        Response "resp_end" Completed [Answer "Result: -34"]
      count `shouldBe` 2
      case result of
        Left err -> expectationFailure err
        Right walkthroughResult -> do
          let opened = openFixture (Right walkthroughResult) toolSelection
              continuation = moveBrowser Down opened
              final = moveBrowser Down continuation
          stepRows walkthroughResult `shouldBe`
            [(True, "Tool call"), (False, "Continuation"), (False, "Final response")]
          expectDetail ToolCallFixture "Tool call" callDetails opened
          expectDetail ToolCallFixture "Tool call" callDetails (moveBrowser Up opened)
          expectDetail ToolCallFixture "Continuation" continuationDetails continuation
          expectDetail ToolCallFixture "Final response" finalDetails final
          expectDetail ToolCallFixture "Final response" finalDetails (moveBrowser Down final)
          expectDetail ToolCallFixture "Continuation" continuationDetails (moveBrowser Up final)
          let list = backToFixtures final
          expectList ToolCallFixture list
          expectDetail ToolCallFixture "Tool call" callDetails (openFixture (Right walkthroughResult) list)
    it "stops before sending a continuation when arguments are malformed" $ do
      (result, count) <- runLocalPartner "{\"number\":\"bad\"}" "call_test" "resp_start" "-34" completed
      count `shouldBe` 1
      expectToolFailure "number" result
    it "shows an error when the partner rejects the call ID and can open a healthy fixture after Back" $ do
      (result, count) <- runLocalPartner validArgs "call_other" "resp_start" "-34" completed
      count `shouldBe` 2
      expectToolFailure "Incorrect call ID" result
      let broken = openFixture result toolSelection
      case moveBrowser Down broken of
        FixtureDetail ToolCallFixture (Left err) -> err `shouldSatisfy` isInfixOf "Incorrect call ID"
        _ -> expectationFailure "Navigation replaced the tool call error."
      let list = backToFixtures broken
      expectList ToolCallFixture list
      expectDetail InterruptedFixture "Partial text" "A provisional response"
        (openFixture (Right walkthrough) (moveBrowser Up list))
    it "shows an error when the partner rejects the previous response ID" $ do
      (result, count) <- runLocalPartner validArgs "call_test" "resp_other" "-34" completed
      count `shouldBe` 2
      expectToolFailure "Incorrect previous response ID" result
    it "shows an error when the partner rejects the computed output" $ do
      (result, count) <- runLocalPartner validArgs "call_test" "resp_start" "34" completed
      count `shouldBe` 2
      expectToolFailure "Incorrect function output" result
    it "shows an error for a failed final response even if it carries text" $ do
      let failed = Response "resp_end" (Failed Nothing) [Answer "Partial text"]
      (result, count) <- runLocalPartner validArgs "call_test" "resp_start" "-34" failed
      count `shouldBe` 2
      expectToolFailure "Failed Nothing" result
  where
    toolSelection = moveBrowser Down (moveBrowser Down (moveBrowser Down initialBrowser))
    validArgs = "{\"number\":-17}"
    completed = Response "resp_end" Completed [Answer "-34"]
    callDetails = "double_integer\nnumber = -17\ncall_id = call_test\n"
    continuationDetails = "output = \"-34\"\ncall_id = call_test\nprevious_response_id = resp_start\n"
    finalDetails = "Answer: Result: -34\nResponse ID: resp_end\nStatus: Completed\n"
    refusalError = "Invalid complete fixture: Refusal: [\"No\"]"

expectList :: Fixture -> Browser -> Expectation
expectList expected (FixtureList fixture) = fixture `shouldBe` expected
expectList _ _ = expectationFailure "Expected the fixture list."

expectDetail :: Fixture -> Text -> Text -> Browser -> Expectation
expectDetail expectedFixture expectedStep expectedText browser = case browser of
  FixtureDetail fixture (Right walkthrough) -> do
    fixture `shouldBe` expectedFixture
    selectedLabels walkthrough `shouldBe` [expectedStep]
    detail walkthrough `shouldBe` expectedText
  _ -> expectationFailure "Expected a decoded fixture detail."

expectCompleteRejection :: Outcome -> [Output] -> String -> Expectation
expectCompleteRejection state items expected =
  case completeWalkthrough (Response "resp_test" state items) of
    Left err -> err `shouldBe` expected
    Right _ -> expectationFailure "An invalid response opened a complete walkthrough."

selectedLabels :: Walkthrough -> [Text]
selectedLabels model = [label | (True, label) <- stepRows model]

runLocalPartner :: Text -> Text -> Text -> Text -> Response -> IO (Either String Walkthrough, Int)
runLocalPartner args expectedCall expectedPrevious expectedOutput final = do
  requests <- newIORef (0 :: Int)
  let send payload = do
        index <- atomicModifyIORef' requests (\n -> (n + 1, n))
        pure $ case index of
          0 -> Right (Response "resp_start" Completed [ToolCall (FunctionCall "call_test" "double_integer" args)])
          1 -> validate payload
          _ -> Left (InvalidResponse "Unexpected additional request")
      validate payload
        | field "previous_response_id" /= Just (String expectedPrevious) = reject "Incorrect previous response ID"
        | otherwise = case field "input" of
            Just [item]
              | outputField item "type" /= Just "function_call_output" -> reject "Incorrect continuation type"
              | outputField item "call_id" /= Just expectedCall -> reject "Incorrect call ID"
              | outputField item "output" /= Just expectedOutput -> reject "Incorrect function output"
              | otherwise -> Right final
            _ -> reject "Expected one function output"
        where
          field key = parseMaybe (withObject "request" (.: key)) payload
          outputField :: Value -> Key -> Maybe Text
          outputField item key = parseMaybe (withObject "function output" (.: key)) item
      reject = Left . InvalidResponse
  result <- toolConversationTrace send "fixture-model"
  count <- readIORef requests
  pure (toolCallWalkthrough <$> result, count)

expectToolFailure :: String -> Either String Walkthrough -> Expectation
expectToolFailure diagnostic result = case result of
  Left err -> err `shouldSatisfy` isInfixOf diagnostic
  Right _ -> expectationFailure "An invalid conversation opened a walkthrough."
