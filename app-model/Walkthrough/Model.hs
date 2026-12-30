{-# LANGUAGE OverloadedStrings #-}
module Walkthrough.Model
  ( Step(..), Walkthrough, interruptedWalkthrough, selectedStep, selectStep, detail
  ) where

import Data.Text (Text)

data Step = PartialText | TerminalOutcome deriving (Eq, Show)

data Walkthrough = Walkthrough
  { partialText :: Text
  , selectedStep :: Step
  }

interruptedWalkthrough :: Text -> Walkthrough
interruptedWalkthrough text = Walkthrough text PartialText

selectStep :: Step -> Walkthrough -> Walkthrough
selectStep step walkthrough = walkthrough { selectedStep = step }

detail :: Walkthrough -> Text
detail walkthrough = case selectedStep walkthrough of
  PartialText -> partialText walkthrough
  TerminalOutcome -> "Interrupted"
