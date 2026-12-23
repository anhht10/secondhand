"""
FastAPI routes for Hybrid On-Device + Embedding Visual Similarity Search.
"""
from __future__ import annotations

from typing import Any, Optional

from fastapi import APIRouter
from pydantic import BaseModel, Field

from app.core.auth_context import get_auth_context
from app.core.config import get_settings
from app.services.backend_client import get_backend_client
from app.services.visual_similarity_service import VisualSimilarityService

router = APIRouter(prefix="/ai/visual-search", tags=["Visual Similarity Search"])

_similarity_service: Optional[VisualSimilarityService] = None


def get_visual_similarity_service() -> VisualSimilarityService:
    global _similarity_service
    if _similarity_service is None:
        _similarity_service = VisualSimilarityService(
            backend_client=get_backend_client(),
            settings=get_settings(),
        )
    return _similarity_service


class VisualSearchMatchRequest(BaseModel):
    embedding: list[float] = Field(..., min_length=1280, max_length=1280)
    keywords: list[str] = Field(default_factory=list, max_length=5)
    top_k: int = Field(default=12, ge=1, le=30)
    min_similarity: float = Field(default=0.15, ge=0.0, le=1.0)


class VisualSearchMatchItem(BaseModel):
    productId: str
    similarity: float
    hybridScore: float
    keywordMatched: bool
    product: dict[str, Any]


class VisualSearchMatchResponse(BaseModel):
    matches: list[VisualSearchMatchItem]
    totalIndexed: int
    embeddings: dict[str, list[float]] = Field(default_factory=dict)


@router.post(
    "/match",
    response_model=VisualSearchMatchResponse,
    summary="Rank active products by Cosine Similarity against an on-device 1280-D MobileNetV2 embedding",
)
async def match_visual_similarity(
    payload: VisualSearchMatchRequest,
) -> VisualSearchMatchResponse:
    service = get_visual_similarity_service()
    result = await service.match_products(
        query_embedding=payload.embedding,
        keywords=payload.keywords,
        top_k=payload.top_k,
        min_similarity=payload.min_similarity,
        auth_context=get_auth_context(),
    )
    return VisualSearchMatchResponse(**result)
