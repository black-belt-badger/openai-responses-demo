{-# LANGUAGE OverloadedStrings #-}
module Walkthrough.Model
  ( Step(..), Walkthrough, completeWalkthrough, interruptedWalkthrough, refusalWalkthrough
  , title, stepLabel, selectedStep, selectStep, detail
  , Fixture(..), fixtures, fixtureLabel
  , Browser(..), Direction(..), initialBrowser, moveBrowser, openFixture, backToFixtures
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import OpenAI.Responses.API (Outcome(..), Output(..), Response(..), TextResponse(..), completedText)

data Step = ResponseText | TerminalOutcome deriving (Eq, Show)

data Walkthrough = Walkthrough
  { title :: Text
  , textLabel :: Text
  , responseText :: Text
  , outcomeText :: Text
  , selectedStep :: Step
  }

data Fixture = CompleteFixture | RefusalFixture | InterruptedFixture
  deriving (Bounded, Enum, Eq, Show)

fixtures :: [Fixture]
fixtures = [minBound .. maxBound]

fixtureLabel :: Fixture -> Text
fixtureLabel CompleteFixture = "Complete"
fixtureLabel RefusalFixture = "Refusal"
fixtureLabel InterruptedFixture = "Interrupted"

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
  FixtureDetail fixture (selectStep step <$> result)
  where
    step = case direction of
      Up -> ResponseText
      Down -> TerminalOutcome
moveBrowser _ browser = browser

openFixture :: Either String Walkthrough -> Browser -> Browser
openFixture result (FixtureList fixture) =
  FixtureDetail fixture (selectStep ResponseText <$> result)
openFixture _ browser = browser

backToFixtures :: Browser -> Browser
backToFixtures (FixtureDetail fixture _) = FixtureList fixture
backToFixtures browser = browser

interruptedWalkthrough :: Text -> Walkthrough
interruptedWalkthrough text =
  Walkthrough "Recorded stream walkthrough" "Partial text" text "Interrupted" ResponseText

completeWalkthrough :: Response -> Either String Walkthrough
completeWalkthrough response = case completedText response of
  Left err -> Left ("Invalid complete fixture: " ++ err)
  Right (TextResponse _ []) -> Left "Expected the complete fixture to contain answer text."
  Right (TextResponse _ answers) -> Right
    (Walkthrough "Recorded complete response walkthrough" "Answer text"
      (T.intercalate "\n" answers) "Completed" ResponseText)

refusalWalkthrough :: Response -> Either String Walkthrough
refusalWalkthrough response = case outcome response of
  Completed -> case [text | Refusal text <- output response] of
    [] -> Left "Expected the refusal fixture to contain a refusal."
    refusals -> Right
      (Walkthrough "Recorded refusal walkthrough" "Refusal text" (T.intercalate "\n" refusals)
        "Response refused.\nWire status: completed" ResponseText)
  state -> Left ("Expected the refusal fixture to be completed, got " ++ show state)

stepLabel :: Walkthrough -> Step -> Text
stepLabel walkthrough ResponseText = textLabel walkthrough
stepLabel _ TerminalOutcome = "Terminal outcome"

selectStep :: Step -> Walkthrough -> Walkthrough
selectStep step walkthrough = walkthrough { selectedStep = step }

detail :: Walkthrough -> Text
detail walkthrough = case selectedStep walkthrough of
  ResponseText -> responseText walkthrough
  TerminalOutcome -> outcomeText walkthrough
