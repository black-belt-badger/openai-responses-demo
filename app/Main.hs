module Main (main) where

import OpenAI.Responses.Demo (runDemo)
import System.Environment (getArgs)
import System.IO (hFlush, stdout)

main :: IO ()
main = do
  getArgs >>= runDemo
  hFlush stdout
