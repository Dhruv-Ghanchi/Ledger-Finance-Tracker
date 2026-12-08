from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from typing import List, Literal

from app.auth.firebase import get_current_user, CurrentUser
from app.subscriptions.checker import require_premium
from app.chat.agent import agent, ChatDependencies, gemini_model
from app.chat.cleaning import strip_markdown
from pydantic_ai.messages import ModelMessage, ModelRequest, ModelResponse, TextPart, UserPromptPart
from pydantic_ai.models.openai import OpenAIChatModel
from pydantic_ai.providers.openai import OpenAIProvider
import os
import logging
import time
from collections import defaultdict

# Groq retired its Llama chat models (llama-3.3-70b-versatile now 404s).
# gpt-oss-120b supports the tool calling the agent needs. Override via GROQ_MODEL.
DEFAULT_GROQ_MODEL = "openai/gpt-oss-120b"

router = APIRouter(prefix="/api/chat", tags=["chat"])

RATE_LIMIT_DURATION = 60
MAX_REQUESTS_PER_MINUTE = 5
user_rate_limits = defaultdict(list)

def check_rate_limit(user_id: str):
    now = time.time()
    user_requests = user_rate_limits[user_id]
    user_requests = [t for t in user_requests if now - t < RATE_LIMIT_DURATION]
    if len(user_requests) >= MAX_REQUESTS_PER_MINUTE:
        raise HTTPException(status_code=429, detail="Rate limit exceeded. Try again later.")
    user_requests.append(now)
    user_rate_limits[user_id] = user_requests

MAX_HISTORY = 20

class ChatMessage(BaseModel):
    role: Literal["user", "assistant"]
    content: str = Field(min_length=1, max_length=2000)

class ChatRequest(BaseModel):
    messages: List[ChatMessage] = Field(min_length=1, max_length=60)

@router.post("")
async def chat_endpoint(request: ChatRequest, current_user: CurrentUser = Depends(get_current_user), _ = Depends(require_premium)):
    check_rate_limit(current_user.firebase_uid)
    if not request.messages:
        raise HTTPException(status_code=400, detail="No messages provided")
        
    if request.messages[-1].role != "user":
        raise HTTPException(status_code=400, detail="Last message must be from the user")
    user_prompt = request.messages[-1].content
    request.messages = request.messages[-MAX_HISTORY:]
    
    # Construct history for Pydantic AI
    history: List[ModelMessage] = []
    for msg in request.messages[:-1]:
        if msg.role == "user":
            history.append(ModelRequest(parts=[UserPromptPart(content=msg.content)]))
        elif msg.role == "assistant":
            # For simplicity, we assume text response. Tool calls in history require more complex parsing,
            # but this is usually sufficient for simple back-and-forth context.
            history.append(ModelResponse(parts=[TextPart(content=msg.content)]))
            
    deps = ChatDependencies(user_id=current_user.firebase_uid)
    
    try:
        # Run agent with primary model (Gemini)
        result = await agent.run(user_prompt, model=gemini_model(), deps=deps, message_history=history)
        output_text = strip_markdown(result.output)
        return {"response": output_text}
    except Exception as e:
        logging.error(f"Primary model (Gemini) failed: {e}. Falling back to Groq.")
        try:
            groq_model = OpenAIChatModel(
                os.environ.get("GROQ_MODEL", DEFAULT_GROQ_MODEL),
                provider=OpenAIProvider(
                    base_url='https://api.groq.com/openai/v1',
                    api_key=os.environ.get("GROQ_API_KEY", "")
                )
            )
            # Run with Groq fallback
            result = await agent.run(user_prompt, model=groq_model, deps=deps, message_history=history)
            return {"response": strip_markdown(result.output)}
        except Exception as e2:
            logging.error(f"Fallback model (Groq) also failed: {e2}")
            raise HTTPException(status_code=503, detail="Koin is busy right now. Please try again in a minute.")
