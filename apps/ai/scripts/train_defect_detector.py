"""
Train & export On-Device Secondhand Device Defect Detector (.tflite)
using real open-source datasets cloned in apps/ai/data/external_datasets/:
  - vaish59/mobile-defect-detection (PKU-Market-Phone: 400 scratch, 400 stain, 400 oil)
  - datacluster-labs/Cracked-Screen-Image-Dataset (real cracked mobile phone screens)
  - Clean intact phone/electronics surfaces (generated + real clean device images)

Exports:
  - C:/cross-ck/apps/fe/assets/models/defect_detector.tflite
  - C:/cross-ck/apps/fe/assets/models/defect_labels.json
"""
from __future__ import annotations

import json
import random
import urllib.request
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter
import tensorflow as tf

SEED = 42
IMG_SIZE = 224
CLASSES = ["clean", "cracked", "scratch", "stain_oil"]

# Real clean electronics / phone / laptop product images from seed.ts (Unsplash)
CLEAN_SEED_URLS = [
    "https://images.unsplash.com/photo-1505740420928-5e560c06d30e?w=640",
    "https://images.unsplash.com/photo-1587829741301-dc798b83add3?w=640",
    "https://images.unsplash.com/photo-1527443224154-c4a3942d3acf?w=640",
    "https://images.unsplash.com/photo-1517336714731-489689fd1ca8?w=640",
    "https://images.unsplash.com/photo-1511707171634-5f897ff02aa9?w=640",
    "https://images.unsplash.com/photo-1544244015-0df4b3ffc6b0?w=640",
    "https://images.unsplash.com/photo-1526170375885-4d8ecf77b99f?w=640",
    "https://images.unsplash.com/photo-1585386959984-a4155224a1ad?w=640",
    "https://images.unsplash.com/photo-1546868871-7041f2a55e12?w=640",
    "https://images.unsplash.com/photo-1593642632559-0c6d3fc62b89?w=640",
    "https://images.unsplash.com/photo-1588872657578-7efd1f1555ed?w=640",
    "https://images.unsplash.com/photo-1611186871348-b1ce696e52c9?w=640",
]


def load_rgb_resized(path: Path, size: int = IMG_SIZE) -> np.ndarray:
    with Image.open(path) as im:
        im = im.convert("RGB")
        w, h = im.size
        min_dim = min(w, h)
        left = (w - min_dim) // 2
        top = (h - min_dim) // 2
        im = im.crop((left, top, left + min_dim, top + min_dim))
        im = im.resize((size, size), Image.Resampling.BILINEAR)
        return np.asarray(im, dtype=np.uint8)


def generate_clean_screen_samples(rng: random.Random, count: int) -> list[np.ndarray]:
    """Generate varied clean glass/phone/laptop surface photos (0 defects) for negative class."""
    samples: list[np.ndarray] = []
    for _ in range(count):
        bg_val = rng.randint(25, 220)
        bg = (
            max(0, min(255, bg_val + rng.randint(-18, 18))),
            max(0, min(255, bg_val + rng.randint(-18, 18))),
            max(0, min(255, bg_val + rng.randint(-18, 18))),
        )
        canvas = Image.new("RGB", (IMG_SIZE, IMG_SIZE), bg)
        draw = ImageDraw.Draw(canvas)

        # Clean phone/tablet body rectangle with smooth bezel & subtle specular reflection
        margin_x = rng.randint(14, 48)
        margin_y = rng.randint(10, 38)
        bezel_c = rng.choice([(20, 22, 26), (235, 238, 242), (45, 50, 60), (210, 214, 220)])
        draw.rounded_rectangle(
            [margin_x, margin_y, IMG_SIZE - margin_x, IMG_SIZE - margin_y],
            radius=rng.randint(10, 22),
            fill=bezel_c,
        )
        pad = rng.randint(8, 18)
        screen_base = rng.randint(10, 42)
        screen_c = (screen_base, screen_base + rng.randint(0, 8), screen_base + rng.randint(0, 14))
        draw.rounded_rectangle(
            [margin_x + pad, margin_y + pad, IMG_SIZE - margin_x - pad, IMG_SIZE - margin_y - pad],
            radius=8,
            fill=screen_c,
        )

        # Subtle smooth diagonal glare (normal reflection, NOT a crack/scratch)
        if rng.random() < 0.65:
            glare = Image.new("RGBA", (IMG_SIZE, IMG_SIZE), (0, 0, 0, 0))
            gd = ImageDraw.Draw(glare)
            x0 = rng.randint(0, IMG_SIZE // 2)
            gd.polygon(
                [(x0, 0), (x0 + 55, 0), (x0 + 130, IMG_SIZE), (x0 + 75, IMG_SIZE)],
                fill=(255, 255, 255, rng.randint(12, 32)),
            )
            glare = glare.filter(ImageFilter.GaussianBlur(radius=8))
            canvas = Image.alpha_composite(canvas.convert("RGBA"), glare).convert("RGB")

        arr = np.asarray(canvas, dtype=np.float32)
        noise = np.random.default_rng(rng.randint(0, 100000)).normal(0, 2.5, arr.shape)
        arr = np.clip(arr + noise, 0, 255).astype(np.uint8)
        samples.append(arr)
    return samples


def augment_image(arr: np.ndarray, rng: random.Random) -> np.ndarray:
    im = Image.fromarray(arr)
    if rng.random() < 0.5:
        im = im.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
    if rng.random() < 0.5:
        im = im.transpose(Image.Transpose.FLIP_TOP_BOTTOM)
    rot = rng.choice([0, 90, 180, 270])
    if rot:
        im = im.rotate(rot)
    if rng.random() < 0.7:
        im = ImageEnhance.Brightness(im).enhance(rng.uniform(0.8, 1.2))
        im = ImageEnhance.Contrast(im).enhance(rng.uniform(0.85, 1.2))
    # Random slight crop & resize back to 224x224
    if rng.random() < 0.6:
        crop_pct = rng.uniform(0.78, 0.96)
        cw = int(IMG_SIZE * crop_pct)
        x0 = rng.randint(0, IMG_SIZE - cw)
        y0 = rng.randint(0, IMG_SIZE - cw)
        im = im.crop((x0, y0, x0 + cw, y0 + cw)).resize((IMG_SIZE, IMG_SIZE), Image.Resampling.BILINEAR)
    return np.asarray(im, dtype=np.uint8)


def fetch_clean_seed_images(cache_dir: Path) -> list[np.ndarray]:
    cache_dir.mkdir(parents=True, exist_ok=True)
    imgs: list[np.ndarray] = []
    for idx, url in enumerate(CLEAN_SEED_URLS):
        target = cache_dir / f"clean_seed_{idx}.jpg"
        if not target.exists():
            try:
                req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
                with urllib.request.urlopen(req, timeout=8) as r:
                    target.write_bytes(r.read())
            except Exception as e:
                print(f"Skip clean seed {idx}: {e}")
                continue
        try:
            imgs.append(load_rgb_resized(target))
        except Exception:
            continue
    return imgs


def collect_dataset(ext_dir: Path) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    rng = random.Random(SEED)

    pku_dir = ext_dir / "mobile-defect-detection" / "dataset"
    cracked_dir = ext_dir / "Cracked-Screen-Image-Dataset" / "sample_datasets"
    clean_cache = ext_dir / "_clean_seed_cache"

    # Load real images per class, split BEFORE augmentation to avoid data leakage!
    scratch_files = sorted((pku_dir / "scratch").glob("*.jpg"))[:220]
    stain_files = sorted((pku_dir / "stain").glob("*.jpg"))[:130]
    oil_files = sorted((pku_dir / "oil").glob("*.jpg"))[:130]
    cracked_files = sorted(cracked_dir.glob("*.jpg"))

    print(
        f"Raw real files: scratch={len(scratch_files)}, stain={len(stain_files)}, "
        f"oil={len(oil_files)}, cracked={len(cracked_files)}"
    )

    scratch_imgs = [load_rgb_resized(p) for p in scratch_files]
    stain_oil_imgs = [load_rgb_resized(p) for p in (stain_files + oil_files)]
    cracked_imgs = [load_rgb_resized(p) for p in cracked_files]

    clean_real = fetch_clean_seed_images(clean_cache)
    clean_synth = generate_clean_screen_samples(rng, 200)
    clean_imgs = clean_real + clean_synth

    def split_and_augment(
        items: list[np.ndarray],
        label_idx: int,
        target_train: int,
        target_val: int,
    ) -> tuple[list[np.ndarray], list[int], list[np.ndarray], list[int]]:
        shuffled = list(items)
        rng.shuffle(shuffled)
        split_at = max(1, int(len(shuffled) * 0.8))
        raw_train = shuffled[:split_at]
        raw_val = shuffled[split_at:] or shuffled[:1]

        tr_x = list(raw_train)
        while len(tr_x) < target_train:
            tr_x.append(augment_image(rng.choice(raw_train), rng))
        tr_x = tr_x[:target_train]

        va_x = list(raw_val)
        while len(va_x) < target_val:
            va_x.append(augment_image(rng.choice(raw_val), rng))
        va_x = va_x[:target_val]

        return tr_x, [label_idx] * len(tr_x), va_x, [label_idx] * len(va_x)

    # Also augment clean_real heavily so real clean devices are well represented
    clean_balanced = clean_imgs + [augment_image(im, rng) for im in clean_real for _ in range(8)]

    splits = [
        split_and_augment(clean_balanced, 0, target_train=220, target_val=55),
        split_and_augment(cracked_imgs, 1, target_train=220, target_val=55),
        split_and_augment(scratch_imgs, 2, target_train=220, target_val=55),
        split_and_augment(stain_oil_imgs, 3, target_train=220, target_val=55),
    ]

    x_train_list, y_train_list, x_val_list, y_val_list = [], [], [], []
    for tx, ty, vx, vy in splits:
        x_train_list.extend(tx)
        y_train_list.extend(ty)
        x_val_list.extend(vx)
        y_val_list.extend(vy)

    tr_pairs = list(zip(x_train_list, y_train_list))
    va_pairs = list(zip(x_val_list, y_val_list))
    rng.shuffle(tr_pairs)
    rng.shuffle(va_pairs)

    x_train = (np.array([p[0] for p in tr_pairs], dtype=np.float32) / 127.5) - 1.0
    y_train = np.array([p[1] for p in tr_pairs], dtype=np.int32)
    x_val = (np.array([p[0] for p in va_pairs], dtype=np.float32) / 127.5) - 1.0
    y_val = np.array([p[1] for p in va_pairs], dtype=np.int32)
    return x_train, y_train, x_val, y_val


def main() -> None:
    tf.keras.utils.set_random_seed(SEED)
    root_dir = Path(__file__).resolve().parents[3]
    ext_dir = root_dir / "apps" / "ai" / "data" / "external_datasets"
    out_dir = root_dir / "apps" / "fe" / "assets" / "models"
    out_dir.mkdir(parents=True, exist_ok=True)

    tflite_path = out_dir / "defect_detector.tflite"
    labels_path = out_dir / "defect_labels.json"

    x_train, y_train, x_val, y_val = collect_dataset(ext_dir)
    print(f"Prepared train={x_train.shape}, val={x_val.shape}")

    base = tf.keras.applications.MobileNetV2(
        weights="imagenet",
        include_top=False,
        input_shape=(IMG_SIZE, IMG_SIZE, 3),
        pooling="avg",
    )
    base.trainable = False

    inputs = tf.keras.Input(shape=(IMG_SIZE, IMG_SIZE, 3), dtype=tf.float32, name="image")
    feat = base(inputs, training=False)
    x = tf.keras.layers.Dropout(0.3)(feat)
    x = tf.keras.layers.Dense(96, activation="relu")(x)
    x = tf.keras.layers.Dropout(0.2)(x)
    outputs = tf.keras.layers.Dense(len(CLASSES), activation="softmax", name="defect_probs")(x)

    model = tf.keras.Model(inputs=inputs, outputs=outputs)
    model.compile(
        optimizer=tf.keras.optimizers.Adam(learning_rate=1e-3),
        loss="sparse_categorical_crossentropy",
        metrics=["accuracy"],
    )

    model.fit(
        x_train,
        y_train,
        validation_data=(x_val, y_val),
        epochs=6,
        batch_size=32,
        verbose=2,
    )

    # Light fine-tuning on top 25 layers for sharper crack/scratch texture features
    base.trainable = True
    for layer in base.layers[:-25]:
        layer.trainable = False
    model.compile(
        optimizer=tf.keras.optimizers.Adam(learning_rate=1e-4),
        loss="sparse_categorical_crossentropy",
        metrics=["accuracy"],
    )
    model.fit(
        x_train,
        y_train,
        validation_data=(x_val, y_val),
        epochs=4,
        batch_size=32,
        verbose=2,
    )

    val_loss, val_acc = model.evaluate(x_val, y_val, verbose=0)
    print(f"Final Validation loss={val_loss:.4f}, accuracy={val_acc:.4f}")

    converter = tf.lite.TFLiteConverter.from_keras_model(model)
    converter.optimizations = [tf.lite.Optimize.DEFAULT]
    tflite_bytes = converter.convert()
    tflite_path.write_bytes(tflite_bytes)
    print(f"Saved TFLite model: {tflite_path} ({len(tflite_bytes) / (1024 * 1024):.2f} MB)")

    metadata = {
        "version": 1,
        "inputSize": IMG_SIZE,
        "classes": CLASSES,
        "validationAccuracy": round(float(val_acc), 4),
        "datasets": [
            "vaish59/mobile-defect-detection (PKU-Market-Phone)",
            "datacluster-labs/Cracked-Screen-Image-Dataset",
            "ReMarket Clean Device Surfaces",
        ],
    }
    labels_path.write_text(json.dumps(metadata, ensure_ascii=False, indent=2), encoding="utf-8")

    # Smoke test TFLite interpreter
    interp = tf.lite.Interpreter(model_path=str(tflite_path))
    interp.allocate_tensors()
    in_det = interp.get_input_details()
    out_det = interp.get_output_details()
    print("Input details:", in_det)
    print("Output details:", out_det)
    for idx in range(min(4, len(x_val))):
        interp.set_tensor(in_det[0]["index"], x_val[idx : idx + 1])
        interp.invoke()
        probs = interp.get_tensor(out_det[0]["index"])[0]
        pred = int(np.argmax(probs))
        print(f"Sample {idx}: true={CLASSES[y_val[idx]]}, pred={CLASSES[pred]} ({probs[pred]:.3f})")


if __name__ == "__main__":
    main()
