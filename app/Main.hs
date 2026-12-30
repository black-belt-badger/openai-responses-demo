module Main (main) where

import OpenAI.Responses.Demo (runDemo)
import System.Environment (getArgs)
import System.Exit (die)
import System.IO (hFlush, stdout)
import System.IO.Error (catchIOError, ioeGetHandle)
import Walkthrough
  ( runCompleteWalkthrough, runFixtureBrowser, runInterruptedWalkthrough
  , runRefusalWalkthrough, runToolCallWalkthrough
  )

main :: IO ()
main = catchIOError run report
  where
    run = do
      args <- getArgs
      case args of
        ["walkthrough"] -> runFixtureBrowser
        ["walkthrough", "complete"] -> runCompleteWalkthrough
        ["walkthrough", "interrupted"] -> runInterruptedWalkthrough
        ["walkthrough", "refusal"] -> runRefusalWalkthrough
        ["walkthrough", "tool-call"] -> runToolCallWalkthrough
        _ -> runDemo args
      hFlush stdout

    -- GHC treats an uncaught broken pipe on stdout as a successful exit.
    report err
      | ioeGetHandle err == Just stdout = die (show err)
      | otherwise = ioError err
