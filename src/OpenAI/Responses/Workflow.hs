{-# LANGUAGE OverloadedStrings #-}
module OpenAI.Responses.Workflow
  ( ToolTranscript(..), toolConversationTrace, offlineToolTrace
  , toolConversation, offlineToolDemo, smoke, textPayload
  ) where

import Data.Aeson
import Data.Aeson.Types (parseEither)
import Data.IORef
import qualified Data.Text as T
import Data.Text (Text)
import qualified Data.Text.Encoding as T
import OpenAI.Responses.API
import OpenAI.Responses.Client
import OpenAI.Responses.Stream

textPayload :: Text -> Text -> Value
textPayload m prompt = object ["model" .= m, "input" .= prompt, "max_output_tokens" .= (256 :: Int), "store" .= False]

toolName :: Text
toolName = "double_integer"

tool :: Value
tool = object ["type" .= String "function", "name" .= toolName, "strict" .= True,
  "description" .= String "Return twice the given integer.",
  "parameters" .= object ["type" .= String "object", "additionalProperties" .= False,
    "properties" .= object ["number" .= object ["type" .= String "integer"]],
    "required" .= [String "number"]]]

type Send = Value -> IO (Either ClientError Response)

data ToolTranscript = ToolTranscript
  { receivedCall :: FunctionCall
  , decodedNumber :: Integer
  , previousResponseId :: Text
  , sentOutput :: Text
  , finalResponse :: Response
  , finalAnswer :: Text
  }

toolConversation :: Send -> Text -> IO (Either String Response)
toolConversation send m = fmap (fmap finalResponse) (toolConversationTrace send m)

toolConversationTrace :: Send -> Text -> IO (Either String ToolTranscript)
toolConversationTrace send m = do
  first <- send (object ["model" .= m, "input" .= String "Double 21 using the tool. Then answer with the resulting decimal number.",
    "tools" .= [tool], "tool_choice" .= object ["type" .= String "function", "name" .= toolName],
    "parallel_tool_calls" .= False, "max_output_tokens" .= (256 :: Int), "store" .= True])
  case either (Left . show) decodeCall first of
    Left err -> pure (Left err)
    Right (call, number, previousId) -> do
      let result = T.pack (show (2 * number))
      final <- send (object ["model" .= m, "previous_response_id" .= previousId,
        "input" .= [object ["type" .= String "function_call_output", "call_id" .= callId call, "output" .= result]],
        "tools" .= [tool], "tool_choice" .= String "none", "store" .= False, "max_output_tokens" .= (256 :: Int)])
      pure $ do
        response <- either (Left . show) Right final
        answer <- answerText response
        pure (ToolTranscript call number previousId result response answer)
  where
    decodeCall r = case (outcome r, [c | ToolCall c <- output r], [t | Refusal t <- output r]) of
      (Completed, [call], []) | functionName call == toolName -> do
        args <- eitherDecodeStrict' (T.encodeUtf8 (arguments call))
        number <- parseEither (withObject "double_integer arguments" (.: "number")) args
        pure (call, number, identifier r)
      _ -> Left ("Expected one completed double_integer call, received " ++ show r)

answerText :: Response -> Either String Text
answerText r = do
  result <- completedText r
  let answer = T.concat (textSegments result)
  if T.null answer then Left "Expected nonempty answer text" else Right answer

offlineToolDemo :: IO (Either String Response)
offlineToolDemo = fmap (fmap finalResponse) offlineToolTrace

-- | An entirely local partner for the two-request conversation.
offlineToolTrace :: IO (Either String ToolTranscript)
offlineToolTrace = toolConversationTrace fixture "fixture-model"
  where
    fixture payload = pure $ case parseEither (withObject "request" (.:? "previous_response_id")) payload of
      Right Nothing -> Right (Response "resp_first" Completed [ToolCall (FunctionCall "call_demo" toolName "{\"number\":21}")])
      Right (Just (String "resp_first")) ->
        let expected = [object ["type" .= String "function_call_output", "call_id" .= String "call_demo", "output" .= String "42"]]
        in case parseEither (withObject "follow-up" (.: "input")) payload of
          Right actual | actual == expected -> Right (Response "resp_final" Completed [Answer "42"])
          _ -> Left (InvalidResponse "Incorrect function output or call ID")
      _ -> Left (InvalidResponse "Incorrect previous response ID")

-- | Four bounded POSTs: text, streaming, tool call, tool result.
smoke :: Client -> Text -> IO (Either String ())
smoke client m = do
  text <- createDetailed client (textPayload m "Say hello in one word.")
  case either (Left . show) answerText text of
    Left err -> pure (Left err)
    Right _ -> do
      deltas <- newIORef []
      streamed <- streamResponse client (textPayload m "Say hello in one word.") $ \e -> case e of
        TextDelta t -> modifyIORef' deltas (t:)
        _ -> pure ()
      observed <- T.concat . reverse <$> readIORef deltas
      case either (Left . show) answerText streamed of
        Left err -> pure (Left err)
        Right answer | answer /= observed -> pure (Left "Stream deltas differ from terminal text")
        Right _ -> do
          final <- toolConversation (createDetailed client) m
          pure $ do
            answer <- final >>= answerText
            case T.strip answer of
              "42" -> Right ()
              "The result of doubling 21 is 42." -> Right ()
              _ -> Left "Expected the tool result 42"
