from __future__ import annotations

from pathlib import Path
import pytest

from app.services.visual_similarity_service import (
    EMBEDDING_DIM,
    VisualSimilarityService,
    cosine_similarity,
)


class _FakeBackendClient:
    async def list_products(self, **_kwargs):
        return {
            "data": [
                {
                    "_id": "prod-keyboard",
                    "title": "Bàn phím cơ Keychron K6",
                    "description": "Gõ êm, switch brown",
                    "price": 1350000,
                    "condition": "GOOD",
                    "status": "ACTIVE",
                    "images": [{"url": "https://example.com/kb.jpg"}],
                    "tags": ["keychron", "banphim"],
                },
                {
                    "_id": "prod-headphone",
                    "title": "Tai nghe Sony WH-1000XM4",
                    "description": "Chống ồn chủ động",
                    "price": 3950000,
                    "condition": "LIKE_NEW",
                    "status": "ACTIVE",
                    "images": [{"url": "https://example.com/hp.jpg"}],
                    "tags": ["sony"],
                },
            ]
        }


class _FakeExtractor:
    async def extract_embedding(self, _bytes: bytes) -> list[float]:
        return [0.0] * EMBEDDING_DIM


def test_cosine_similarity_metrics() -> None:
    assert cosine_similarity([1.0, 0.0], [1.0, 0.0]) == pytest.approx(1.0)
    assert cosine_similarity([1.0, 0.0], [0.0, 1.0]) == pytest.approx(0.0)
    assert cosine_similarity([], []) == 0.0


@pytest.mark.asyncio
async def test_visual_similarity_service_ranks_cached_embeddings(tmp_path: Path) -> None:
    cache_file = tmp_path / "vis_cache.json"
    kb_emb = [1.0] + [0.0] * (EMBEDDING_DIM - 1)
    hp_emb = [0.0, 1.0] + [0.0] * (EMBEDDING_DIM - 2)
    cache_file.write_text(
        __import__("json").dumps(
            {
                "prod-keyboard": {"imageUrl": "https://example.com/kb.jpg", "embedding": kb_emb},
                "prod-headphone": {"imageUrl": "https://example.com/hp.jpg", "embedding": hp_emb},
            }
        ),
        encoding="utf-8",
    )

    svc = VisualSimilarityService(
        backend_client=_FakeBackendClient(),  # type: ignore[arg-type]
        extractor=_FakeExtractor(),  # type: ignore[arg-type]
        cache_path=cache_file,
    )

    query_emb = [0.95, 0.05] + [0.0] * (EMBEDDING_DIM - 2)
    result = await svc.match_products(
        query_embedding=query_emb,
        keywords=["bàn phím"],
        top_k=5,
        min_similarity=0.1,
    )

    assert result["totalIndexed"] == 2
    assert len(result["matches"]) == 1
    assert result["matches"][0]["productId"] == "prod-keyboard"
    assert result["matches"][0]["similarity"] > 0.9
    assert result["matches"][0]["keywordMatched"] is True
