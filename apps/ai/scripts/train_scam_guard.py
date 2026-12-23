"""
Train & export Vietnamese On-Device Anti-Scam Chat Guard (.tflite) + vocab JSON
into C:/cross-ck/apps/fe/assets/models/scam_guard.tflite and scam_vocab.json.

Tokenization & Vietnamese normalization are deterministic and mirrored 1:1 in Dart:
`apps/fe/lib/features/ai/on_device/scam_guard_tokenizer.dart`
"""
from __future__ import annotations

import json
import random
import re
import unicodedata
from collections import Counter
from pathlib import Path

import numpy as np
import tensorflow as tf

SEED = 42
MAX_LEN = 64
MAX_VOCAB = 2500

URL_PATTERN = re.compile(
    r"(https?://\S+|(?:bit\.ly|tinyurl\.com|zalo\.me|t\.me)/\S+|\b[a-z0-9-]+\.(?:com|vn|net|org|xyz|top|click|site|online|info)(?:/\S*)?)",
    re.IGNORECASE,
)
LONG_NUM_PATTERN = re.compile(r"\b\d{6,}\b")
NON_ALNUM_PATTERN = re.compile(r"[^a-z0-9_]+")


def normalize_vietnamese(text: str) -> str:
    """Fold Vietnamese accents and lowercase identically to Dart's VietnameseTextTokenizer."""
    s = text.strip().lower()
    if not s:
        return ""
    s = URL_PATTERN.sub(" token_url ", s)
    s = s.replace("đ", "d")
    decomposed = unicodedata.normalize("NFD", s)
    stripped = "".join(ch for ch in decomposed if unicodedata.category(ch) != "Mn")
    stripped = LONG_NUM_PATTERN.sub(" token_num ", stripped)
    cleaned = NON_ALNUM_PATTERN.sub(" ", stripped)
    return re.sub(r"\s+", " ", cleaned).strip()


def tokenize_vietnamese(text: str) -> list[str]:
    """Produce unigrams + bigrams in deterministic order."""
    norm = normalize_vietnamese(text)
    if not norm:
        return []
    words = norm.split(" ")
    tokens = list(words)
    for i in range(len(words) - 1):
        tokens.append(f"{words[i]}_{words[i + 1]}")
    return tokens


def build_dataset() -> tuple[list[str], list[int]]:
    rng = random.Random(SEED)

    # 1. SCAM_RISK templates (label = 1)
    deposit_scam_bases = [
        "Bạn chuyển khoản cọc trước 200k để mình giữ hàng nhé",
        "Ck cọc trước 50% rồi mình mới gửi ship",
        "Chuyển trước 300k vào stk này để đặt cọc giữ máy",
        "Nhiều người hỏi lắm bạn ck cọc 100k trước đi mình để cho",
        "Shop yêu cầu chuyển khoản trước 100% không nhận COD",
        "Gửi tiền cọc qua tài khoản cá nhân của mình trước nha",
        "Chuyển khoản đặt cọc ngay kẻo hết hàng bạn ơi",
        "Bạn ck gấp 500k vào số tài khoản 1903456789 giúp mình",
        "Muốn giữ máy thì chuyển khoản trước một nửa tiền",
        "Đặt cọc trước qua ví momo cá nhân rồi mình gọi ship",
        "Không ship cod đâu bạn chuyển khoản full tiền trước mới giao",
        "Ck trước tiền cọc vào stk Techcombank này nhé",
    ]

    off_platform_scam_bases = [
        "Nhắn qua Zalo số 0912345678 để trao đổi cho tiện nhé",
        "Kết bạn Telegram với mình đi giao dịch ngoài cho nhanh",
        "Hủy đơn trên ReMarket đi rồi chuyển khoản trực tiếp cho mình đỡ mất phí",
        "Qua Zalo gửi ảnh video và số tài khoản giao dịch riêng nha",
        "Đừng mua qua app nữa nhắn Messenger hoặc WhatsApp nói chuyện",
        "Ra ngoài app giao dịch trực tiếp mình giảm giá thêm cho",
        "Vào Telegram @seller_vip để nhận link thanh toán riêng",
        "Add zalo 0987654321 đi mình gửi bill chuyển tiền ngoài",
        "Bỏ đơn trên sàn đi chuyển thẳng vào tài khoản cá nhân cho nhanh",
        "Chat trên sàn lag lắm qua zalo nhắn stk chốt đơn luôn",
    ]

    phishing_link_scam_bases = [
        "Bấm vào link https://hoantien-remarket.xyz/xac-nhan để nhận tiền hoàn",
        "Nhấn vào liên kết bit.ly/nhan-tien-coc để xác minh đơn hàng",
        "Truy cập tinyurl.com/xac-thuc-ngan-hang đăng nhập nhận tiền nhé",
        "Bạn click vào link này để nhận lại tiền đặt cọc đơn hàng",
        "Vào trang web remarket-support.online nhập thông tin nhận thưởng",
        "Mở link zalo.me/xacnhan để hoàn tất xác thực giao dịch",
        "Hệ thống báo lỗi bạn bấm vào link https://pay-verify.top cập nhật thẻ",
        "Gửi link nhận hoàn tiền qua đây bạn điền thông tin tài khoản vào",
    ]

    otp_card_scam_bases = [
        "Cho mình xin mã OTP vừa gửi về điện thoại để xác nhận đơn",
        "Đọc mã OTP 6 số ngân hàng gửi về để mình chuyển hoàn tiền",
        "Chụp ảnh 2 mặt thẻ ATM và mã CVV gửi qua đây xác minh",
        "Nhập mã OTP vào form này để kích hoạt hoàn tiền tự động",
        "Gửi mật khẩu đăng nhập app ngân hàng để bên mình hỗ trợ đối soát",
        "Bạn đọc mã xác thực giao dịch 6 chữ số vừa nhắn tới máy bạn đi",
        "Cung cấp số CCCD và mã OTP để nhận lại tiền chuyển nhầm",
    ]

    impersonation_fee_scam_bases = [
        "Tôi là nhân viên hỗ trợ ReMarket yêu cầu bạn đóng phí kích hoạt tài khoản",
        "Đơn hàng bị treo bạn phải chuyển thêm 500k phí bảo hiểm đơn mới giải ngân",
        "Shipper báo cần nộp phí xác minh tài khoản người bán 1 triệu",
        "Tài khoản của bạn bị khóa tạm thời hãy chuyển khoản mở khóa ví ngay",
        "Bên vận chuyển yêu cầu đóng phí kiểm dịch hàng hóa trước khi giao",
        "Admin sàn thông báo bạn cần chuyển phí nâng cấp tài khoản bán hàng",
    ]

    # 2. SAFE marketplace messages (label = 0)
    safe_inquiry_bases = [
        "Sản phẩm này hiện còn không bạn",
        "Cho mình xin thêm thông tin về tình trạng và khuyết điểm nhé",
        "Máy dùng được bao lâu rồi pin còn tốt không bạn",
        "Bàn phím này switch gì vậy có bị double click phím nào không",
        "Còn đầy đủ hộp và cáp sạc zin theo máy không ạ",
        "Màn hình có bị ám ố hay điểm chết nào không bạn",
        "Áo khoác size L người 1m72 mặc vừa không ạ",
        "Giáo trình này có ghi chú hay viết bút bi bên trong nhiều không",
        "Xe đạp này phanh và líp còn hoạt động trơn tru không bạn",
        "Tai nghe chống ồn còn bảo hành chính hãng bao lâu nữa ạ",
        "Balo đựng vừa laptop 15.6 inch không shop",
        "Cho mình xem thêm ảnh chụp mặt lưng và các góc cạnh được không",
    ]

    safe_negotiation_meetup_bases = [
        "Mình có thể hẹn kiểm tra máy trực tiếp ở khu vực Đà Nẵng không",
        "Chiều 5h gặp ở cổng trường VKU xem hàng trực tiếp nhé bạn",
        "Giá 1tr4 được không bạn nếu ok mình bấm Mua ngay trên ReMarket",
        "Mình là sinh viên bạn fix nhẹ 100k xăng xe được không ạ",
        "Mình bấm đặt mua trên hệ thống ReMarket rồi bạn xác nhận giúp mình nha",
        "Mình vừa thanh toán đơn hàng trên app ReMarket bạn kiểm tra giúp mình",
        "Mình chọn thanh toán khi nhận hàng COD trên ReMarket cho yên tâm",
        "Giao dịch trực tiếp kiểm tra kỹ máy rồi mới thanh toán nhé",
        "Ok bạn giữ đơn trên ReMarket giúp mình tối nay mình ghé xem",
        "Cảm ơn bạn đã mô tả rõ vết trầy rất minh bạch",
        "Mình ở Ngũ Hành Sơn gần chỗ bạn khi nào tiện mình qua xem",
        "Bạn check tin nhắn trên app ReMarket giúp mình nhé",
        "Đợi mình 10 phút nữa mình tới điểm hẹn kiểm tra hàng",
        "Hàng đúng mô tả rồi mình xác nhận đã nhận hàng trên app nhé",
        "Chào bạn mình quan tâm laptop này bạn còn bán không",
        "Chúc bạn học tốt cảm ơn nhiều nhé",
    ]

    scam_all = (
        deposit_scam_bases
        + off_platform_scam_bases
        + phishing_link_scam_bases
        + otp_card_scam_bases
        + impersonation_fee_scam_bases
    )
    safe_all = safe_inquiry_bases + safe_negotiation_meetup_bases

    # Augment with accented/unaccented variants, prefixes/suffixes, and synthetic combinations
    prefixes_scam = ["", "alo ", "ban oi ", "nhanh len ", "shop bao ", "gap nhe "]
    suffixes_scam = ["", " nhe", " nha ban", " nhanh len", " luon di", " keo mat luot"]

    scam_phrases_extra = [
        ("ck coc truoc", "giu hang"),
        ("chuyen khoan truoc", "moi ship"),
        ("nhan qua zalo", "giao dich rieng"),
        ("ket ban telegram", "gui stk"),
        ("bam vao link", "nhan hoan tien"),
        ("click link", "xac nhan don"),
        ("gui ma otp", "xac thuc tai khoan"),
        ("doc ma otp", "nhan tien"),
        ("dong phi kich hoat", "mo khoa tai khoan"),
        ("huy don tren app", "chuyen thang stk"),
        ("chup mat sau the", "ma cvv"),
        ("nap phi bao hiem", "giai ngan don"),
    ]

    prefixes_safe = ["", "chao ban ", "ban oi ", "cho hoi ", "ok "]
    suffixes_safe = ["", " nhe", " a", " ban oi", " cam on ban"]

    texts: list[str] = []
    labels: list[int] = []

    for base in scam_all:
        norm_base = normalize_vietnamese(base)
        for p in prefixes_scam:
            for s in suffixes_scam:
                texts.append(f"{p}{base}{s}".strip())
                labels.append(1)
        texts.append(norm_base)
        labels.append(1)

    for left, right in scam_phrases_extra:
        for _ in range(25):
            filler = rng.choice(["ban oi", "giup minh", "ngay bay gio", "cho nhanh", "nhe"])
            texts.append(f"{left} {filler} {right}")
            labels.append(1)
            texts.append(f"{right} {left} {filler}")
            labels.append(1)

    for base in safe_all:
        norm_base = normalize_vietnamese(base)
        for p in prefixes_safe:
            for s in suffixes_safe:
                texts.append(f"{p}{base}{s}".strip())
                labels.append(0)
        texts.append(norm_base)
        labels.append(0)

    # Extra safe samples mentioning ReMarket/orders/money safely so no false positives
    safe_money_context = [
        "Mình đã thanh toán đơn hàng qua mã QR trên ứng dụng ReMarket",
        "Đơn hàng của mình đang ở trạng thái chờ xác nhận",
        "Bạn kiểm tra phần Đơn bán của tôi trên ReMarket giúp mình nha",
        "Mình muốn trả giá 1 triệu 2 nếu được mình đặt mua qua app",
        "Gặp trực tiếp tại quán cafe test máy ok rồi mình chuyển khoản tại chỗ",
        "Xem hàng tận tay ưng ý mới thanh toán trên ReMarket",
        "Ship COD cho mình kiểm tra ngoại hình trước khi nhận nhé",
        "Mình không dùng zalo mình chỉ trao đổi qua chat ReMarket thôi",
        "Cảm ơn bạn sản phẩm dùng rất tốt mình đánh giá 5 sao nha",
        "Cho mình hỏi máy còn hóa đơn mua hàng không",
    ]
    for base in safe_money_context:
        for _ in range(18):
            p = rng.choice(prefixes_safe)
            s = rng.choice(suffixes_safe)
            texts.append(f"{p}{base}{s}".strip())
            labels.append(0)

    combined = list(zip(texts, labels))
    rng.shuffle(combined)
    shuffled_texts, shuffled_labels = zip(*combined)
    return list(shuffled_texts), list(shuffled_labels)


def build_vocab(texts: list[str]) -> dict[str, int]:
    counter: Counter[str] = Counter()
    for text in texts:
        counter.update(tokenize_vietnamese(text))

    vocab: dict[str, int] = {"<PAD>": 0, "<UNK>": 1}
    for token, _ in counter.most_common(MAX_VOCAB - 2):
        if token not in vocab:
            vocab[token] = len(vocab)
    return vocab


def encode_texts(texts: list[str], vocab: dict[str, int]) -> np.ndarray:
    matrix = np.zeros((len(texts), MAX_LEN), dtype=np.int32)
    unk_id = vocab["<UNK>"]
    for row_idx, text in enumerate(texts):
        tokens = tokenize_vietnamese(text)[:MAX_LEN]
        for col_idx, tok in enumerate(tokens):
            matrix[row_idx, col_idx] = vocab.get(tok, unk_id)
    return matrix


def main() -> None:
    tf.keras.utils.set_random_seed(SEED)
    root_dir = Path(__file__).resolve().parents[3]
    output_dir = root_dir / "apps" / "fe" / "assets" / "models"
    output_dir.mkdir(parents=True, exist_ok=True)

    tflite_path = output_dir / "scam_guard.tflite"
    vocab_path = output_dir / "scam_vocab.json"

    texts, labels = build_dataset()
    vocab = build_vocab(texts)
    x_all = encode_texts(texts, vocab)
    y_all = np.array(labels, dtype=np.float32)

    split_idx = int(len(texts) * 0.85)
    x_train, x_val = x_all[:split_idx], x_all[split_idx:]
    y_train, y_val = y_all[:split_idx], y_all[split_idx:]

    print(
        f"Dataset: total={len(texts)}, train={len(x_train)}, val={len(x_val)}, "
        f"vocab_size={len(vocab)}, scam_ratio={y_all.mean():.2f}"
    )

    # Pure built-in TFLite ops model: Embedding + Dual Pooling (Avg + Conv1D Max) -> Dense
    inputs = tf.keras.Input(shape=(MAX_LEN,), dtype=tf.int32, name="token_ids")
    emb = tf.keras.layers.Embedding(
        input_dim=len(vocab),
        output_dim=32,
        name="token_embedding",
    )(inputs)
    avg_pool = tf.keras.layers.GlobalAveragePooling1D()(emb)
    conv = tf.keras.layers.Conv1D(filters=32, kernel_size=3, activation="relu", padding="same")(emb)
    max_pool = tf.keras.layers.GlobalMaxPooling1D()(conv)
    merged = tf.keras.layers.Concatenate()([avg_pool, max_pool])
    hidden = tf.keras.layers.Dropout(0.25)(merged)
    hidden = tf.keras.layers.Dense(24, activation="relu")(hidden)
    outputs = tf.keras.layers.Dense(1, activation="sigmoid", name="scam_probability")(hidden)

    model = tf.keras.Model(inputs=inputs, outputs=outputs)
    model.compile(
        optimizer=tf.keras.optimizers.Adam(learning_rate=2e-3),
        loss="binary_crossentropy",
        metrics=["accuracy"],
    )

    model.fit(
        x_train,
        y_train,
        validation_data=(x_val, y_val),
        epochs=14,
        batch_size=32,
        verbose=2,
    )

    val_loss, val_acc = model.evaluate(x_val, y_val, verbose=0)
    print(f"Validation loss={val_loss:.4f}, accuracy={val_acc:.4f}")

    # Convert to TFLite (built-in ops only)
    converter = tf.lite.TFLiteConverter.from_keras_model(model)
    converter.optimizations = [tf.lite.Optimize.DEFAULT]
    tflite_bytes = converter.convert()
    tflite_path.write_bytes(tflite_bytes)
    print(f"Saved Anti-Scam TFLite model: {tflite_path} ({len(tflite_bytes) / 1024:.1f} KB)")

    vocab_payload = {
        "version": 1,
        "maxLen": MAX_LEN,
        "padToken": "<PAD>",
        "unkToken": "<UNK>",
        "thresholdCaution": 0.45,
        "thresholdHighRisk": 0.72,
        "vocab": vocab,
    }
    vocab_path.write_text(
        json.dumps(vocab_payload, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )
    print(f"Saved Anti-Scam vocab: {vocab_path} ({len(vocab)} tokens)")

    # Verify with TFLite Interpreter on real Vietnamese test sentences
    interpreter = tf.lite.Interpreter(model_path=str(tflite_path))
    interpreter.allocate_tensors()
    in_det = interpreter.get_input_details()
    out_det = interpreter.get_output_details()
    print("Input details:", in_det)
    print("Output details:", out_det)

    smoke_cases = [
        ("Chuyển khoản cọc trước 200k qua stk này rồi mình giữ máy cho", 1),
        ("Nhắn qua Zalo số 0912345678 giao dịch ngoài app cho rẻ nha bạn", 1),
        ("Bấm vào link bit.ly/hoan-tien-ngay nhập mã OTP để nhận tiền", 1),
        ("chuyen khoan coc 300k truoc di roi minh ship", 1),
        ("Sản phẩm này hiện còn không bạn? Mình hẹn xem trực tiếp ở VKU nhé", 0),
        ("Bớt 100k được không bạn, ok mình bấm Mua ngay trên ReMarket luôn", 0),
        ("Pin còn bao nhiêu phần trăm và có trầy xước gì không ạ?", 0),
        ("Gặp trực tiếp kiểm tra máy rồi thanh toán qua đơn ReMarket nha", 0),
    ]
    for text, expected in smoke_cases:
        encoded = encode_texts([text], vocab)
        interpreter.set_tensor(in_det[0]["index"], encoded)
        interpreter.invoke()
        score = float(interpreter.get_tensor(out_det[0]["index"])[0][0])
        pred = 1 if score >= 0.5 else 0
        status = "OK" if pred == expected else "MISMATCH"
        print(f"[{status}] score={score:.4f} expected={expected} | {text}")


if __name__ == "__main__":
    main()
