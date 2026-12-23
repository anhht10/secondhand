"""
Visual Similarity Matching Service (`app.services.visual_similarity_service`).

Computes and caches 1280-D L2-normalized MobileNetV2 embeddings for ReMarket
product thumbnails using the exact same `visual_search.tflite` dual-output
model used on-device in Flutter, then ranks active catalog items by Cosine
Similarity (with optional hybrid keyword boost from on-device Top-K labels).
"""
from __future__ import annotations

import asyncio
import json
import logging
import math
from pathlib import Path
from typing import Any, Optional
from urllib.parse import urlparse

import httpx
import numpy as np
from PIL import Image

from app.core.auth_context import VerifiedUserContext
from app.core.config import Settings, get_settings
from app.services.backend_client import BackendClient

logger = logging.getLogger("remarket.ai.services.visual_similarity")

IMG_SIZE = 224
EMBEDDING_DIM = 1280


def cosine_similarity(vec_a: list[float] | np.ndarray, vec_b: list[float] | np.ndarray) -> float:
    a = np.asarray(vec_a, dtype=np.float32)
    b = np.asarray(vec_b, dtype=np.float32)
    if a.shape != b.shape or a.size == 0:
        return 0.0
    norm_a = float(np.linalg.norm(a))
    norm_b = float(np.linalg.norm(b))
    if norm_a <= 1e-8 or norm_b <= 1e-8:
        return 0.0
    return float(np.dot(a, b) / (norm_a * norm_b))


def _preprocess_image_bytes(image_bytes: bytes) -> np.ndarray:
    from io import BytesIO

    with Image.open(BytesIO(image_bytes)) as im:
        im = im.convert("RGB")
        w, h = im.size
        min_dim = min(w, h)
        left = (w - min_dim) // 2
        top = (h - min_dim) // 2
        im = im.crop((left, top, left + min_dim, top + min_dim))
        im = im.resize((IMG_SIZE, IMG_SIZE), Image.Resampling.BILINEAR)
        arr = np.asarray(im, dtype=np.float32)
        arr = (arr / 127.5) - 1.0
        return np.expand_dims(arr, axis=0)


class TfliteDualEmbeddingExtractor:
    """Lazy wrapper around `visual_search.tflite` to extract 1280-D image embeddings."""

    def __init__(self, model_path: Path) -> None:
        self._model_path = model_path
        self._interpreter: Any = None
        self._input_index: int = 0
        self._embedding_output_index: int = 1
        self._lock = asyncio.Lock()

    def _ensure_loaded_sync(self) -> None:
        if self._interpreter is not None:
            return
        if not self._model_path.exists():
            raise FileNotFoundError(f"Visual search TFLite model not found: {self._model_path}")

        import tensorflow as tf  # Lazy import so lightweight unit tests stay fast

        interp = tf.lite.Interpreter(model_path=str(self._model_path))
        interp.allocate_tensors()
        in_details = interp.get_input_details()
        out_details = interp.get_output_details()

        emb_idx = out_details[-1]["index"]
        for d in out_details:
            shape = list(d.get("shape", []))
            if len(shape) >= 2 and shape[-1] == EMBEDDING_DIM:
                emb_idx = d["index"]
                break

        self._interpreter = interp
        self._input_index = in_details[0]["index"]
        self._embedding_output_index = emb_idx

    async def extract_embedding(self, image_bytes: bytes) -> list[float]:
        async with self._lock:
            return await asyncio.to_thread(self._extract_sync, image_bytes)

    def _extract_sync(self, image_bytes: bytes) -> list[float]:
        self._ensure_loaded_sync()
        tensor_in = _preprocess_image_bytes(image_bytes)
        self._interpreter.set_tensor(self._input_index, tensor_in)
        self._interpreter.invoke()
        raw_emb = self._interpreter.get_tensor(self._embedding_output_index)[0]
        norm = float(np.linalg.norm(raw_emb))
        if norm > 1e-8:
            raw_emb = raw_emb / norm
        return [round(float(x), 6) for x in raw_emb.tolist()]


class VisualSimilarityService:
    """Indexes active product thumbnails and ranks visual similarity matches."""

    def __init__(
        self,
        *,
        backend_client: BackendClient,
        settings: Optional[Settings] = None,
        extractor: Optional[TfliteDualEmbeddingExtractor] = None,
        cache_path: Optional[Path] = None,
    ) -> None:
        self._backend_client = backend_client
        self._settings = settings or get_settings()
        ai_root = Path(__file__).resolve().parents[2]
        default_model = ai_root.parent / "fe" / "assets" / "models" / "visual_search.tflite"
        self._extractor = extractor or TfliteDualEmbeddingExtractor(default_model)
        self._cache_path = cache_path or (ai_root / "data" / "visual_embeddings_cache.json")
        self._cache: dict[str, dict[str, Any]] = self._load_cache()

    def _load_cache(self) -> dict[str, dict[str, Any]]:
        if not self._cache_path.exists():
            return {}
        try:
            data = json.loads(self._cache_path.read_text(encoding="utf-8"))
            if isinstance(data, dict):
                return data
        except Exception as exc:
            logger.warning("Failed to read visual embedding cache: %s", exc)
        return {}

    def _save_cache(self) -> None:
        try:
            self._cache_path.parent.mkdir(parents=True, exist_ok=True)
            self._cache_path.write_text(
                json.dumps(self._cache, ensure_ascii=False),
                encoding="utf-8",
            )
        except Exception as exc:
            logger.warning("Failed to save visual embedding cache: %s", exc)

    def _resolve_image_url(self, raw_url: str) -> str:
        url = (raw_url or "").strip()
        if not url:
            return ""
        if url.startswith("http://") or url.startswith("https://"):
            return url
        parsed = urlparse(self._settings.BACKEND_API_BASE_URL)
        origin = f"{parsed.scheme}://{parsed.netloc}" if parsed.scheme and parsed.netloc else "http://localhost:3000"
        if not url.startswith("/"):
            url = f"/{url}"
        return f"{origin}{url}"

    @staticmethod
    def _extract_primary_image(product: dict[str, Any]) -> str:
        images = product.get("images") or []
        if not isinstance(images, list) or not images:
            return ""
        first = images[0]
        if isinstance(first, dict):
            return str(first.get("url") or "").strip()
        return str(first).strip()

    async def _get_or_compute_product_embedding(
        self,
        *,
        product_id: str,
        image_url: str,
        http_client: httpx.AsyncClient,
    ) -> Optional[list[float]]:
        if not product_id or not image_url:
            return None
        cached = self._cache.get(product_id)
        if (
            isinstance(cached, dict)
            and cached.get("imageUrl") == image_url
            and isinstance(cached.get("embedding"), list)
            and len(cached["embedding"]) == EMBEDDING_DIM
        ):
            return cached["embedding"]

        resolved_url = self._resolve_image_url(image_url)
        if not resolved_url:
            return None

        try:
            resp = await http_client.get(resolved_url, timeout=8.0, follow_redirects=True)
            if resp.status_code != 200 or not resp.content:
                return None
            emb = await self._extractor.extract_embedding(resp.content)
            if len(emb) == EMBEDDING_DIM:
                self._cache[product_id] = {
                    "imageUrl": image_url,
                    "embedding": emb,
                }
                return emb
        except Exception as exc:
            logger.debug("Unable to embed product %s (%s): %s", product_id, resolved_url, exc)
        return None

    async def match_products(
        self,
        *,
        query_embedding: list[float],
        keywords: list[str] | None = None,
        top_k: int = 12,
        min_similarity: float = 0.15,
        auth_context: Optional[VerifiedUserContext] = None,
    ) -> dict[str, Any]:
        list_res = await self._backend_client.list_products(
            limit=50,
            status="ACTIVE",
            auth_context=auth_context,
        )
        raw_products = list_res.get("data")
        if not isinstance(raw_products, list):
            raw_products = []

        cleaned_keywords = [k.strip().lower() for k in (keywords or []) if k and k.strip()]
        cache_dirty = False
        scored_items: list[dict[str, Any]] = []
        exported_embeddings: dict[str, list[float]] = {}

        async with httpx.AsyncClient() as http_client:
            for prod in raw_products:
                if not isinstance(prod, dict):
                    continue
                prod_id = str(prod.get("id") or prod.get("_id") or "").strip()
                if not prod_id:
                    continue
                img_url = self._extract_primary_image(prod)
                prev_cached = self._cache.get(prod_id)
                emb = await self._get_or_compute_product_embedding(
                    product_id=prod_id,
                    image_url=img_url,
                    http_client=http_client,
                )
                if emb is not None and self._cache.get(prod_id) is not prev_cached:
                    cache_dirty = True

                vis_sim = cosine_similarity(query_embedding, emb) if emb is not None else 0.0
                if emb is not None:
                    exported_embeddings[prod_id] = emb

                # Hybrid boost when on-device Top-K Vietnamese labels also match product metadata
                title_blob = " ".join(
                    [
                        str(prod.get("title") or ""),
                        str(prod.get("description") or ""),
                        " ".join(str(t) for t in (prod.get("tags") or [])),
                    ]
                ).lower()
                kw_match = any(kw in title_blob for kw in cleaned_keywords)
                hybrid_score = vis_sim + (0.12 if kw_match else 0.0)

                if vis_sim >= min_similarity or kw_match:
                    scored_items.append(
                        {
                            "productId": prod_id,
                            "similarity": round(max(0.0, min(1.0, vis_sim)), 4),
                            "hybridScore": round(hybrid_score, 4),
                            "keywordMatched": kw_match,
                            "product": prod,
                        }
                    )

        if cache_dirty:
            self._save_cache()

        scored_items.sort(key=lambda item: (item["hybridScore"], item["similarity"]), reverse=True)
        top_items = scored_items[: max(1, min(top_k, 30))]

        return {
            "matches": top_items,
            "totalIndexed": len(exported_embeddings),
            "embeddings": exported_embeddings,
        }
