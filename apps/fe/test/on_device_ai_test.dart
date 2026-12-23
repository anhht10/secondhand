import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:remarket_fe/app/theme/app_theme.dart';
import 'package:remarket_fe/core/network/network_result.dart';
import 'package:remarket_fe/core/storage/local_preferences.dart';
import 'package:remarket_fe/features/ai/on_device/defect_detector_interpreter.dart';
import 'package:remarket_fe/features/ai/on_device/defect_detector_models.dart';
import 'package:remarket_fe/features/ai/on_device/defect_detector_service.dart';
import 'package:remarket_fe/features/ai/on_device/on_device_ai_providers.dart';
import 'package:remarket_fe/features/ai/on_device/scam_guard_interpreter.dart';
import 'package:remarket_fe/features/ai/on_device/scam_guard_service.dart';
import 'package:remarket_fe/features/ai/on_device/scam_guard_tokenizer.dart';
import 'package:remarket_fe/features/ai/on_device/visual_search_interpreter.dart';
import 'package:remarket_fe/features/ai/on_device/visual_search_models.dart';
import 'package:remarket_fe/features/ai/on_device/visual_search_service.dart';
import 'package:remarket_fe/features/auth/domain/auth_repository.dart';
import 'package:remarket_fe/features/auth/domain/auth_state.dart';
import 'package:remarket_fe/features/auth/presentation/controllers/auth_controller.dart';
import 'package:remarket_fe/features/categories/data/models/category_model.dart';
import 'package:remarket_fe/features/categories/presentation/providers/category_providers.dart';
import 'package:remarket_fe/features/home/presentation/screens/home_screen.dart';
import 'package:remarket_fe/features/listings/presentation/screens/create_listing_screen.dart';
import 'package:remarket_fe/features/messages/data/models/message_models.dart';
import 'package:remarket_fe/features/messages/data/repositories/messages_repository.dart';
import 'package:remarket_fe/features/messages/presentation/providers/messages_providers.dart';
import 'package:remarket_fe/features/messages/presentation/screens/chat_screen.dart';
import 'package:remarket_fe/features/orders/presentation/providers/order_providers.dart';
import 'package:remarket_fe/features/products/data/models/product_model.dart';
import 'package:remarket_fe/features/products/data/repositories/product_repository.dart';
import 'package:remarket_fe/features/products/presentation/providers/product_providers.dart';
import 'package:remarket_fe/features/wishlist/data/repositories/wishlist_repository.dart';
import 'package:remarket_fe/features/wishlist/presentation/providers/wishlist_providers.dart';
import 'package:remarket_fe/shared/models/user_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeVisualRunner implements VisualSearchInterpreterRunner {
  _FakeVisualRunner({
    required this.probabilities,
    List<double>? embedding,
  }) : embedding = embedding ??
            List<double>.generate(1280, (i) => i == 0 ? 1.0 : 0.0);

  final List<double> probabilities;
  final List<double> embedding;
  bool loaded = false;

  @override
  bool get isSupported => true;

  @override
  Future<void> ensureLoaded(String modelAssetPath) async {
    loaded = true;
  }

  @override
  Future<VisualSearchModelOutput> predict(
    Uint8List imageBytes, {
    int numClasses = 1000,
    int embeddingDim = 1280,
  }) async {
    return VisualSearchModelOutput(
      probabilities: probabilities,
      embedding: embedding,
    );
  }

  @override
  Future<void> dispose() async {}
}

class _FakeDefectRunner implements DefectDetectorInterpreterRunner {
  _FakeDefectRunner({required this.probabilities});

  final List<double> probabilities;
  bool loaded = false;

  @override
  bool get isSupported => true;

  @override
  Future<void> ensureLoaded(String modelAssetPath) async {
    loaded = true;
  }

  @override
  Future<List<double>> predict(
    Uint8List imageBytes, {
    int numClasses = 4,
  }) async {
    return probabilities;
  }

  @override
  Future<void> dispose() async {}
}

class _FakeScamRunner implements ScamGuardInterpreterRunner {
  _FakeScamRunner(this.scorer);

  final double Function(Int32List tokenIds) scorer;
  bool loaded = false;

  @override
  bool get isSupported => true;

  @override
  Future<void> ensureLoaded(String modelAssetPath) async {
    loaded = true;
  }

  @override
  Future<double> predict(Int32List tokenIds) async => scorer(tokenIds);

  @override
  Future<void> dispose() async {}
}

class _FakeAuthRepository implements AuthRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<NetworkResult<UserModel?>> restoreSession() async =>
      const NetworkSuccess<UserModel?>(
        data: UserModel(
          id: 'buyer-1',
          email: 'lamnt.23ite@gmail.com',
          displayName: 'Thái Lâm',
        ),
      );
}

class _FakeProductRepository implements ProductRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<NetworkResult<ProductFeedResponse>> getProducts(
    ProductFilterQuery query,
  ) async {
    return const NetworkSuccess<ProductFeedResponse>(
      data: ProductFeedResponse(items: <ProductModel>[]),
    );
  }
}

class _FakeWishlistRepository implements WishlistRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<NetworkResult<List<ProductModel>>> getWishlist() async =>
      const NetworkSuccess<List<ProductModel>>(data: <ProductModel>[]);
}

class _FakeMessagesRepository implements MessagesRepository {
  _FakeMessagesRepository(this.messages);

  final List<MessageModel> messages;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<NetworkResult<List<ConversationModel>>> getConversations({
    int page = 1,
    int limit = 30,
  }) async =>
      const NetworkSuccess<List<ConversationModel>>(
        data: <ConversationModel>[],
      );

  @override
  Future<NetworkResult<ConversationModel>> getConversationById(
    String conversationId,
  ) async {
    return NetworkSuccess<ConversationModel>(
      data: ConversationModel(
        id: conversationId,
        buyer: const ProductSellerSummary(
          id: 'buyer-1',
          displayName: 'Thái Lâm',
        ),
        seller: const ProductSellerSummary(
          id: 'seller-1',
          displayName: 'Nguyễn Văn A',
        ),
        product: const ConversationProductSummary(
          id: 'prod-1',
          title: 'MacBook Air M1 256GB',
          price: 13500000,
          condition: ProductCondition.likeNew,
          status: ProductStatus.active,
        ),
      ),
    );
  }

  @override
  Future<NetworkResult<List<MessageModel>>> getConversationMessages(
    String conversationId, {
    int page = 1,
    int limit = 50,
  }) async {
    return NetworkSuccess<List<MessageModel>>(data: messages);
  }

  @override
  Future<NetworkResult<MessageModel>> markMessageAsRead(String messageId) async =>
      NetworkSuccess<MessageModel>(
        data: MessageModel(
          id: messageId,
          conversationId: 'conv-1',
          senderId: 'seller-1',
          senderName: 'Người bán A',
          content: '',
          isRead: true,
        ),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('On-Device Visual Search (MobileNetV2)', () {
    test('VisualSearchLabelMapper maps ImageNet labels to ReMarket keywords & categories', () {
      final laptop = VisualSearchLabelMapper.mapLabel('laptop', 0.91);
      expect(laptop.searchKeyword, equals('laptop'));
      expect(laptop.categorySlug, equals('computers-accessories'));
      expect(laptop.confidencePercent, equals(91));

      final keyboard = VisualSearchLabelMapper.mapLabel('computer keyboard', 0.84);
      expect(keyboard.searchKeyword, equals('bàn phím'));
      expect(keyboard.categorySlug, equals('computers-accessories'));

      final phone = VisualSearchLabelMapper.mapLabel('cellular telephone', 0.77);
      expect(phone.searchKeyword, equals('điện thoại'));
      expect(phone.categorySlug, equals('phones-tablets'));

      final headphone = VisualSearchLabelMapper.mapLabel('headphone', 0.65);
      expect(headphone.searchKeyword, equals('tai nghe'));
      expect(headphone.categorySlug, equals('electronics'));

      final bike = VisualSearchLabelMapper.mapLabel('mountain bike', 0.88);
      expect(bike.searchKeyword, equals('xe đạp'));
      expect(bike.categorySlug, equals('sports-hobbies'));
    });

    test('VisualSearchLabelMapper.buildTopKCandidates ranks & deduplicates keywords', () {
      final labels = <String>[
        'laptop',
        'notebook',
        'computer keyboard',
        'mouse',
      ];
      final probs = <double>[0.55, 0.25, 0.15, 0.05];

      final top3 = VisualSearchLabelMapper.buildTopKCandidates(
        probabilities: probs,
        labels: labels,
        topK: 3,
      );

      expect(top3, hasLength(3));
      expect(top3[0].searchKeyword, equals('laptop'));
      // 'notebook' also maps to 'laptop' so it is deduplicated in favor of keyboard & mouse
      expect(top3[1].searchKeyword, equals('bàn phím'));
      expect(top3[2].searchKeyword, equals('chuột'));
    });

    test('preprocessImageForMobileNetV2 resizes to 224x224 and normalizes to [-1, 1]', () {
      final synthetic = img.Image(width: 80, height: 40);
      img.fill(synthetic, color: img.ColorRgb8(255, 128, 0));
      final pngBytes = Uint8List.fromList(img.encodePng(synthetic));

      final tensor = preprocessImageForMobileNetV2(pngBytes, inputSize: 224);
      expect(tensor.length, equals(1 * 224 * 224 * 3));
      expect(tensor[0], closeTo(1.0, 0.02)); // R=255 -> 1.0
      expect(tensor[1], closeTo(0.0, 0.02)); // G=128 -> ~0.004
      expect(tensor[2], closeTo(-1.0, 0.02)); // B=0 -> -1.0
    });

    test('OnDeviceVisualSearchService loads real visual_search_labels.txt and classifies image', () async {
      final rawLabels = await rootBundle.loadString(
        'assets/models/visual_search_labels.txt',
      );
      final labelsList = rawLabels
          .split('\n')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
      expect(labelsList.length, equals(1000));

      final laptopIndex = labelsList.indexOf('laptop');
      expect(laptopIndex, greaterThanOrEqualTo(0));

      final probs = List<double>.filled(1000, 0.0001);
      probs[laptopIndex] = 0.89;

      final fakeRunner = _FakeVisualRunner(probabilities: probs);
      final service = OnDeviceVisualSearchService(runner: fakeRunner);

      final result = await service.classifyImage(Uint8List.fromList(<int>[1, 2, 3]));
      expect(fakeRunner.loaded, isTrue);
      expect(result.isSupportedPlatform, isTrue);
      expect(result.hasEmbedding, isTrue);
      expect(result.embedding, hasLength(1280));
      expect(result.topPrediction, isNotNull);
      expect(result.topPrediction!.rawLabel, equals('laptop'));
      expect(result.topPrediction!.searchKeyword, equals('laptop'));
      expect(result.topPrediction!.confidencePercent, equals(89));
    });

    test('VisualSimilarityMath ranks products by Cosine Similarity and LocalPreferences caches embeddings', () async {
      expect(
        VisualSimilarityMath.cosineSimilarity(<double>[1, 0], <double>[1, 0]),
        closeTo(1.0, 0.001),
      );
      expect(
        VisualSimilarityMath.cosineSimilarity(<double>[1, 0], <double>[0, 1]),
        closeTo(0.0, 0.001),
      );

      const laptop = ProductModel(
        id: 'p-laptop',
        title: 'MacBook Air M1',
        description: 'Máy đẹp 99%',
        price: 13500000,
        condition: ProductCondition.likeNew,
        status: ProductStatus.active,
        seller: ProductSellerSummary(id: 's1', displayName: 'Lâm'),
        category: ProductCategorySummary(id: 'c1', name: 'Máy tính'),
      );
      const shoe = ProductModel(
        id: 'p-shoe',
        title: 'Giày chạy bộ',
        description: 'Size 42',
        price: 450000,
        condition: ProductCondition.good,
        status: ProductStatus.active,
        seller: ProductSellerSummary(id: 's1', displayName: 'Lâm'),
        category: ProductCategorySummary(id: 'c2', name: 'Thời trang'),
      );

      final embLaptop = List<double>.generate(1280, (i) => i == 0 ? 1.0 : 0.0);
      final embShoe = List<double>.generate(1280, (i) => i == 1 ? 1.0 : 0.0);
      final queryEmb = List<double>.generate(
        1280,
        (i) => i == 0 ? 0.96 : (i == 1 ? 0.04 : 0.0),
      );

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = LocalPreferences(await SharedPreferences.getInstance());
      await prefs.saveCachedProductEmbeddings(<String, List<double>>{
        'p-laptop': embLaptop,
        'p-shoe': embShoe,
      });
      final restoredEmbs = prefs.readCachedProductEmbeddings();
      expect(restoredEmbs.keys, containsAll(<String>['p-laptop', 'p-shoe']));

      final ranked = VisualSimilarityMath.rankLocally(
        products: const <ProductModel>[shoe, laptop],
        queryEmbedding: queryEmb,
        cachedEmbeddings: restoredEmbs,
        keywords: const <String>['macbook'],
      );
      expect(ranked, hasLength(1));
      expect(ranked.first.product.id, equals('p-laptop'));
      expect(ranked.first.similarityPercent, greaterThan(95));
    });

    test('ProductRepository.filterCachedProductsLocally supports accented and unaccented offline queries', () {
      const keyboard = ProductModel(
        id: 'p1',
        title: 'Bàn phím cơ Keychron K2 Pro',
        description: 'Gõ êm, còn mới 99%',
        price: 1450000,
        condition: ProductCondition.likeNew,
        status: ProductStatus.active,
        seller: ProductSellerSummary(id: 's1', displayName: 'Lâm'),
        category: ProductCategorySummary(
          id: 'c1',
          name: 'Máy tính & Phụ kiện',
          slug: 'computers-accessories',
        ),
      );
      const bike = ProductModel(
        id: 'p2',
        title: 'Xe đạp thể thao Giant',
        description: 'Phanh đĩa hoạt động tốt',
        price: 3200000,
        condition: ProductCondition.good,
        status: ProductStatus.active,
        seller: ProductSellerSummary(id: 's1', displayName: 'Lâm'),
        category: ProductCategorySummary(
          id: 'c2',
          name: 'Phụ kiện & Khác',
          slug: 'sports-hobbies',
        ),
      );

      final unaccentedMatches = ProductRepository.filterCachedProductsLocally(
        const <ProductModel>[keyboard, bike],
        const ProductFilterQuery(search: 'ban phim'),
      );
      expect(unaccentedMatches, hasLength(1));
      expect(unaccentedMatches.first.id, equals('p1'));

      final accentedMatches = ProductRepository.filterCachedProductsLocally(
        const <ProductModel>[keyboard, bike],
        const ProductFilterQuery(search: 'xe đạp'),
      );
      expect(accentedMatches, hasLength(1));
      expect(accentedMatches.first.id, equals('p2'));
    });
  });

  group('On-Device Anti-Scam Chat Guard (Vietnamese .tflite)', () {
    test('VietnameseTextTokenizer normalizes accents, URLs, long numbers, and bigrams identically to Python', () {
      expect(
        VietnameseTextTokenizer.normalizeVietnamese(
          'Chuyển khoản cọc trước 200k qua 0912345678!',
        ),
        equals('chuyen khoan coc truoc 200k qua token_num'),
      );

      expect(
        VietnameseTextTokenizer.normalizeVietnamese(
          'Bấm vào link https://hoantien-remarket.xyz/xac-nhan ngay',
        ),
        equals('bam vao link token_url ngay'),
      );

      final tokens = VietnameseTextTokenizer.tokenize('Đặt cọc trước');
      expect(
        tokens,
        equals(<String>['dat', 'coc', 'truoc', 'dat_coc', 'coc_truoc']),
      );
    });

    test('scam_vocab.json loads cleanly and encodes Vietnamese scam & safe messages to non-UNK IDs', () async {
      final rawJson = await rootBundle.loadString('assets/models/scam_vocab.json');
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      final rawVocab = decoded['vocab'] as Map<String, dynamic>;
      final vocab = rawVocab.map((k, v) => MapEntry(k, (v as num).toInt()));

      expect(decoded['maxLen'], equals(64));
      expect(vocab['chuyen_khoan'], isNotNull);
      expect(vocab['zalo'], isNotNull);
      expect(vocab['otp'], isNotNull);

      final encoded = VietnameseTextTokenizer.encodeToIds(
        'Chuyển khoản cọc trước qua Zalo nhé',
        vocab: vocab,
        maxLen: 64,
      );
      expect(encoded.length, equals(64));
      // First tokens should map to known vocab entries (> 1)
      expect(encoded[0], greaterThan(1));
      expect(encoded[1], greaterThan(1));
      // Trailing positions are padded with 0
      expect(encoded[63], equals(0));
    });

    test('ScamRiskEvaluator classifies high-risk, caution, and safe messages with Vietnamese reasons', () {
      final highRisk = ScamRiskEvaluator.buildAnalysis(
        rawText: 'Bạn ck cọc trước 200k rồi nhắn qua Zalo và gửi mã OTP nhé',
        probability: 0.96,
        inferenceTimeMs: 2,
      );
      expect(highRisk.isScamRisk, isTrue);
      expect(highRisk.riskLevel, equals(ScamRiskLevel.highRisk));
      expect(highRisk.riskPercent, equals(96));
      expect(highRisk.reasons.length, greaterThanOrEqualTo(3));

      final safe = ScamRiskEvaluator.buildAnalysis(
        rawText: 'Hẹn gặp trực tiếp kiểm tra máy rồi thanh toán qua ReMarket nhé',
        probability: 0.02,
        inferenceTimeMs: 1,
      );
      expect(safe.isScamRisk, isFalse);
      expect(safe.riskLevel, equals(ScamRiskLevel.safe));
      expect(safe.reasons, isEmpty);

      // Verify Web fallback detects QR deposit phrasing too
      final webScore = ScamRiskEvaluator.webFallbackScore('quét qr để đặt cọc mè');
      expect(webScore, greaterThanOrEqualTo(0.72));
      expect(
        ScamRiskEvaluator.webFallbackScore(
          'Mình đã thanh toán qua mã QR đơn hàng ReMarket rồi',
        ),
        lessThan(0.45),
      );
    });

    test('OnDeviceScamGuardService runs inference with scam_vocab.json and caches results', () async {
      var predictCalls = 0;
      final fakeRunner = _FakeScamRunner((ids) {
        predictCalls++;
        // Verify non-zero token IDs arrived from VietnameseTextTokenizer
        return ids[0] > 1 ? 0.94 : 0.02;
      });

      final service = OnDeviceScamGuardService(runner: fakeRunner);
      final first = await service.analyzeMessage(
        'Bạn chuyển khoản cọc trước 200k qua Zalo nhé',
      );
      final second = await service.analyzeMessage(
        'Bạn chuyển khoản cọc trước 200k qua Zalo nhé',
      );

      expect(fakeRunner.loaded, isTrue);
      expect(predictCalls, equals(1)); // Second call served from cache
      expect(first.isScamRisk, isTrue);
      expect(first.riskLevel, equals(ScamRiskLevel.highRisk));
      expect(second.riskScore, equals(first.riskScore));
    });
  });

  group('On-Device AI Widget Smoke Tests', () {
    testWidgets('HomeScreen displays On-Device Visual Search camera button', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localPreferencesProvider.overrideWithValue(LocalPreferences(prefs)),
            productRepositoryProvider.overrideWithValue(_FakeProductRepository()),
            wishlistRepositoryProvider.overrideWithValue(_FakeWishlistRepository()),
            categoriesProvider.overrideWith((ref) async => const <CategoryModel>[]),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const HomeScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('visual_search_button')), findsOneWidget);
    });

    testWidgets('ChatScreen scans incoming scam message and displays Anti-Scam warning banner + badge', (tester) async {
      final scamService = OnDeviceScamGuardService(
        runner: _FakeScamRunner((_) => 0.95),
      );
      await tester.runAsync(() => scamService.initialize());

      final fakeMessages = <MessageModel>[
        MessageModel(
          id: 'msg-1',
          conversationId: 'conv-1',
          senderId: 'seller-1',
          senderName: 'Người bán A',
          content: 'Bạn chuyển khoản cọc trước 300k qua Zalo 0912345678 để giữ máy nhé',
          createdAt: DateTime(2026, 12, 22, 10, 0),
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            authControllerProvider.overrideWith(
              (ref) => AuthController(repository: _FakeAuthRepository())
                ..state = const AuthState(
                  status: AuthStatus.authenticated,
                  user: UserModel(
                    id: 'buyer-1',
                    email: 'lamnt.23ite@gmail.com',
                    displayName: 'Thái Lâm',
                  ),
                ),
            ),
            messagesRepositoryProvider.overrideWithValue(
              _FakeMessagesRepository(fakeMessages),
            ),
            scamGuardServiceProvider.overrideWithValue(scamService),
            productOrderSummaryProvider.overrideWith(
              (ref, productId) async => null,
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const ChatScreen(conversationId: 'conv-1'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byKey(const Key('anti_scam_warning_banner')), findsOneWidget);
      expect(find.textContaining('Cảnh báo Anti-Scam'), findsWidgets);
    });
  });

  group('On-Device Surface Defect Detector (.tflite)', () {
    test('DefectPredictionMapper maps clean, cracked, scratch, and stain_oil with suggested disclosure & condition', () {
      final cracked = DefectPredictionMapper.fromProbabilities(
        probabilities: const <double>[0.02, 0.88, 0.07, 0.03],
        classKeys: const <String>['clean', 'cracked', 'scratch', 'stain_oil'],
        inferenceTimeMs: 28,
      );
      expect(cracked.detectedClass, equals(DefectClass.cracked));
      expect(cracked.hasDefect, isTrue);
      expect(cracked.confidencePercent, equals(88));
      expect(
        cracked.detectedClass.suggestedCondition,
        equals(ProductCondition.fair),
      );
      expect(
        cracked.detectedClass.suggestedDisclosureText,
        contains('nứt/vỡ'),
      );

      final clean = DefectPredictionMapper.fromProbabilities(
        probabilities: const <double>[0.94, 0.01, 0.03, 0.02],
        classKeys: const <String>['clean', 'cracked', 'scratch', 'stain_oil'],
        inferenceTimeMs: 22,
      );
      expect(clean.detectedClass, equals(DefectClass.clean));
      expect(clean.hasDefect, isFalse);
      expect(clean.detectedClass.suggestedDisclosureText, isNull);
    });

    test('OnDeviceDefectDetectorService loads real defect_labels.json and scans image bytes', () async {
      final rawJson =
          await rootBundle.loadString('assets/models/defect_labels.json');
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      final classes = (decoded['classes'] as List).cast<String>();
      expect(
        classes,
        equals(<String>['clean', 'cracked', 'scratch', 'stain_oil']),
      );

      final fakeRunner = _FakeDefectRunner(
        probabilities: const <double>[0.04, 0.05, 0.86, 0.05],
      );
      final service = OnDeviceDefectDetectorService(runner: fakeRunner);

      final scan = await service.scanImageBytes(
        Uint8List.fromList(<int>[1, 2, 3]),
      );
      expect(fakeRunner.loaded, isTrue);
      expect(scan.detectedClass, equals(DefectClass.scratch));
      expect(scan.hasDefect, isTrue);
      expect(scan.confidencePercent, equals(86));
    });

    testWidgets('CreateListingScreen displays On-Device Defect Scan button', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localPreferencesProvider.overrideWithValue(LocalPreferences(prefs)),
            authControllerProvider.overrideWith(
              (ref) => AuthController(repository: _FakeAuthRepository())
                ..state = const AuthState(
                  status: AuthStatus.authenticated,
                  user: UserModel(
                    id: 'seller-1',
                    email: 'nguyenthailam.qng2020@gmail.com',
                    displayName: 'Nguyễn Thái Lâm',
                  ),
                ),
            ),
            categoriesProvider.overrideWith(
              (ref) async => const <CategoryModel>[
                CategoryModel(
                  id: 'cat-1',
                  name: 'Điện thoại & Máy tính bảng',
                  slug: 'phones-tablets',
                ),
              ],
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const CreateListingScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('scan_defect_button')), findsOneWidget);
    });
  });
}
