"""
Export lightweight MobileNetV2 ImageNet (.tflite) + labels.txt
into C:/cross-ck/apps/fe/assets/models/ for On-Device Visual Search.
"""
from __future__ import annotations

import json
from pathlib import Path
import numpy as np
import tensorflow as tf


def main() -> None:
    root_dir = Path(__file__).resolve().parents[3]
    output_dir = root_dir / "apps" / "fe" / "assets" / "models"
    output_dir.mkdir(parents=True, exist_ok=True)

    tflite_path = output_dir / "visual_search.tflite"
    labels_path = output_dir / "visual_search_labels.txt"

    print("Loading MobileNetV2 (ImageNet, 224x224) dual-output (probs + L2 embedding)...")
    base_model = tf.keras.applications.MobileNetV2(
        weights="imagenet",
        input_shape=(224, 224, 3),
        classifier_activation="softmax",
    )
    gap_output = base_model.get_layer("global_average_pooling2d").output
    norm_embedding = tf.keras.layers.UnitNormalization(axis=-1, name="embedding")(gap_output)
    model = tf.keras.Model(
        inputs=base_model.input,
        outputs=[base_model.output, norm_embedding],
    )

    # Dynamic-range quantization -> ~3.62 MB, float32 input [-1, 1],
    # outputs: [1, 1000] softmax probs & [1, 1280] L2-normalized embedding
    converter = tf.lite.TFLiteConverter.from_keras_model(model)
    converter.optimizations = [tf.lite.Optimize.DEFAULT]
    tflite_bytes = converter.convert()
    tflite_path.write_bytes(tflite_bytes)
    size_mb = len(tflite_bytes) / (1024 * 1024)
    print(f"Saved TFLite dual-output model: {tflite_path} ({size_mb:.2f} MB)")

    # Download/read standard 1000-class ImageNet labels via keras cache
    class_index_path = tf.keras.utils.get_file(
        "imagenet_class_index.json",
        "https://storage.googleapis.com/download.tensorflow.org/data/imagenet_class_index.json",
        cache_subdir="models",
    )
    class_index = json.loads(Path(class_index_path).read_text(encoding="utf-8"))
    labels = [class_index[str(i)][1].replace("_", " ") for i in range(1000)]
    labels_path.write_text("\n".join(labels) + "\n", encoding="utf-8")
    print(f"Saved {len(labels)} labels to: {labels_path}")

    # Verify TFLite interpreter input/output tensors and inference
    interpreter = tf.lite.Interpreter(model_path=str(tflite_path))
    interpreter.allocate_tensors()
    input_details = interpreter.get_input_details()
    output_details = interpreter.get_output_details()
    print("Input details:", input_details)
    print("Output details:", output_details)

    dummy_input = np.zeros((1, 224, 224, 3), dtype=np.float32)
    interpreter.set_tensor(input_details[0]["index"], dummy_input)
    interpreter.invoke()
    for out_d in output_details:
        arr = interpreter.get_tensor(out_d["index"])[0]
        if arr.shape[0] == 1000:
            print(f"Verified probs shape={arr.shape}, sum={arr.sum():.4f}, top_idx={int(np.argmax(arr))}")
        else:
            norm = float(np.linalg.norm(arr))
            print(f"Verified embedding shape={arr.shape}, L2_norm={norm:.4f}")


if __name__ == "__main__":
    main()
