{-# LANGUAGE OverloadedStrings #-}
module Walkthrough.Model
  ( Walkthrough, completeWalkthrough, interruptedWalkthrough, refusalWalkthrough, toolCallWalkthrough
  , title, stepRows, moveStep, detail
  , Fixture(..), fixtures, fixtureLabel
  , Browser(..), Direction(..), initialBrowser, moveBrowser, openFixture, backToFixtures
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import OpenAI.Responses.API (FunctionCall(..), Outcome(..), Output(..), Response(..), TextResponse(..), completedText)
import OpenAI.Responses.Workflow (ToolTranscript(..))

data Step = Step Text Text

data Walkthrough = Walkthrough
  { title :: Text
  , earlierSteps :: [Step] -- nearest first
  , currentStep :: Step
  , laterSteps :: [Step]
  }

data Fixture = CompleteFixture | RefusalFixture | InterruptedFixture | ToolCallFixture
  deriving (Bounded, Enum, Eq, Show)

fixtures :: [Fixture]
fixtures = [minBound .. maxBound]

fixtureLabel :: Fixture -> Text
fixtureLabel CompleteFixture = "Complete"
fixtureLabel RefusalFixture = "Refusal"
fixtureLabel InterruptedFixture = "Interrupted"
fixtureLabel ToolCallFixture = "Local tool call"

data Browser = FixtureList Fixture | FixtureDetail Fixture (Either String Walkthrough)

data Direction = Up | Down

initialBrowser :: Browser
initialBrowser = FixtureList minBound

moveBrowser :: Direction -> Browser -> Browser
moveBrowser Up (FixtureList fixture)
  | fixture /= minBound = FixtureList (pred fixture)
moveBrowser Down (FixtureList fixture)
  | fixture /= maxBound = FixtureList (succ fixture)
moveBrowser direction (FixtureDetail fixture result) =
  FixtureDetail fixture (moveStep direction <$> result)
moveBrowser _ browser = browser

openFixture :: Either String Walkthrough -> Browser -> Browser
openFixture result (FixtureList fixture) =
  FixtureDetail fixture (firstStep <$> result)
openFixture _ browser = browser

backToFixtures :: Browser -> Browser
backToFixtures (FixtureDetail fixture _) = FixtureList fixture
backToFixtures browser = browser

interruptedWalkthrough :: Text -> Walkthrough
interruptedWalkthrough text =
  recordedWalkthrough "Recorded stream walkthrough" "Partial text" text "Interrupted"

completeWalkthrough :: Response -> Either String Walkthrough
completeWalkthrough response = case completedText response of
  Left err -> Left ("Invalid complete fixture: " ++ err)
  Right (TextResponse _ []) -> Left "Expected the complete fixture to contain answer text."
  Right (TextResponse _ answers) -> Right
    (recordedWalkthrough "Recorded complete response walkthrough" "Answer text"
      (T.intercalate "\n" answers) "Completed")

refusalWalkthrough :: Response -> Either String Walkthrough
refusalWalkthrough response = case outcome response of
  Completed -> case [text | Refusal text <- output response] of
    [] -> Left "Expected the refusal fixture to contain a refusal."
    refusals -> Right
      (recordedWalkthrough "Recorded refusal walkthrough" "Refusal text" (T.intercalate "\n" refusals)
        "Response refused.\nWire status: completed")
  state -> Left ("Expected the refusal fixture to be completed, got " ++ show state)

recordedWalkthrough :: Text -> Text -> Text -> Text -> Walkthrough
recordedWalkthrough heading label responseText outcomeText =
  Walkthrough heading [] (Step label responseText) [Step "Terminal outcome" outcomeText]

toolCallWalkthrough :: ToolTranscript -> Walkthrough
toolCallWalkthrough transcript =
  Walkthrough "Local tool call walkthrough" [] callStep [continuationStep, finalStep]
  where
    call = receivedCall transcript
    callStep = Step "Tool call" (T.unlines
      [ functionName call
      , "number = " <> T.pack (show (decodedNumber transcript))
      , "call_id = " <> callId call
      ])
    continuationStep = Step "Continuation" (T.unlines
      [ "output = " <> T.pack (show (sentOutput transcript))
      , "call_id = " <> callId call
      , "previous_response_id = " <> previousResponseId transcript
      ])
    response = finalResponse transcript
    finalStep = Step "Final response" (T.unlines
      [ "Answer: " <> finalAnswer transcript
      , "Response ID: " <> identifier response
      , "Status: " <> T.pack (show (outcome response))
      ])

stepRows :: Walkthrough -> [(Bool, Text)]
stepRows walkthrough =
  map (row False) (reverse (earlierSteps walkthrough))
    ++ [row True (currentStep walkthrough)]
    ++ map (row False) (laterSteps walkthrough)
  where
    row selected (Step label _) = (selected, label)

moveStep :: Direction -> Walkthrough -> Walkthrough
moveStep Up (Walkthrough heading (step : earlier) current later) =
  Walkthrough heading earlier step (current : later)
moveStep Down (Walkthrough heading earlier current (step : later)) =
  Walkthrough heading (current : earlier) step later
moveStep _ walkthrough = walkthrough

firstStep :: Walkthrough -> Walkthrough
firstStep walkthrough = case earlierSteps walkthrough of
  [] -> walkthrough
  _ -> firstStep (moveStep Up walkthrough)

detail :: Walkthrough -> Text
detail walkthrough = case currentStep walkthrough of
  Step _ body -> body
