module Main (main) where

import OpenAI.Responses.Demo (runDemo)
import System.Environment (getArgs)

main :: IO ()
main = getArgs >>= runDemo
