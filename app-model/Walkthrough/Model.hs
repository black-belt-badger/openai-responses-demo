{-# LANGUAGE OverloadedStrings #-}
module Walkthrough.Model
  ( Step(..), Walkthrough, interruptedWalkthrough, refusalWalkthrough
  , title, stepLabel, selectedStep, selectStep, detail
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import OpenAI.Responses.API (Outcome(..), Output(..), Response(..))

data Step = ResponseText | TerminalOutcome deriving (Eq, Show)

data Walkthrough = Walkthrough
  { title :: Text
  , textLabel :: Text
  , responseText :: Text
  , outcomeText :: Text
  , selectedStep :: Step
  }

interruptedWalkthrough :: Text -> Walkthrough
interruptedWalkthrough text =
  Walkthrough "Recorded stream walkthrough" "Partial text" text "Interrupted" ResponseText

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
