import '../../../../core/network/api_endpoints.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../core/network/network_result.dart';
import '../../../products/data/models/product_model.dart';
import '../../on_device/visual_search_models.dart';
import '../models/ai_models.dart';

/// Remote data source for the 4 AI features proxied via NestJS (`/api/v1/ai/*`).
///
/// Strictly calls NestJS Gateway (`:3000/api/v1/ai/*`); never calls FastAPI (`:8000`) directly.
class AiRemoteDataSource {
  const AiRemoteDataSource(this._apiClient);

  final ApiClient _apiClient;

  /// `POST /api/v1/ai/generate-listing` (`AI 1`)
  Future<NetworkResult<AiGeneratedListingModel>> generateListing({
    required String title,
    String? brand,
    String? category,
    required ProductCondition condition,
    double? price,
    double? originalPrice,
    String? defectDisclosure,
    List<String> imageUrls = const <String>[],
  }) {
    final payload = <String, dynamic>{
      'title': title.trim(),
      if (brand != null && brand.trim().isNotEmpty) 'brand': brand.trim(),
      if (category != null && category.trim().isNotEmpty)
        'category': category.trim(),
      'condition': condition.apiValue,
      if (price != null && price > 0) 'price': price.round(),
      if (originalPrice != null && originalPrice > 0)
        'originalPrice': originalPrice.round(),
      if (defectDisclosure != null && defectDisclosure.trim().isNotEmpty)
        'defectDisclosure': defectDisclosure.trim(),
      if (imageUrls.isNotEmpty) 'imageUrls': imageUrls,
    };

    return _apiClient.post<AiGeneratedListingModel>(
      ApiEndpoints.aiGenerateListing,
      data: payload,
      parser: (rawData) =>
          AiGeneratedListingModel.fromJson(rawData as Map<String, dynamic>),
    );
  }

  /// `POST /api/v1/ai/estimate-price` (`AI 2`)
  Future<NetworkResult<AiPriceEstimateModel>> estimatePrice({
    required String title,
    String? brand,
    String? category,
    required ProductCondition condition,
    double? originalPrice,
    String? defectDisclosure,
  }) {
    final payload = <String, dynamic>{
      'title': title.trim(),
      if (brand != null && brand.trim().isNotEmpty) 'brand': brand.trim(),
      if (category != null && category.trim().isNotEmpty)
        'category': category.trim(),
      'condition': condition.apiValue,
      if (originalPrice != null && originalPrice > 0)
        'originalPrice': originalPrice.round(),
      if (defectDisclosure != null && defectDisclosure.trim().isNotEmpty)
        'defectDisclosure': defectDisclosure.trim(),
    };

    return _apiClient.post<AiPriceEstimateModel>(
      ApiEndpoints.aiEstimatePrice,
      data: payload,
      parser: (rawData) =>
          AiPriceEstimateModel.fromJson(rawData as Map<String, dynamic>),
    );
  }

  /// `POST /api/v1/ai/buyer-checklist` (`AI 3`)
  Future<NetworkResult<AiBuyerChecklistModel>> getBuyerChecklist({
    String? productId,
    String? title,
    String? category,
    ProductCondition? condition,
    double? price,
    String? defectDisclosure,
    bool forceRefresh = false,
  }) {
    final payload = <String, dynamic>{
      if (productId != null && productId.trim().isNotEmpty)
        'productId': productId.trim(),
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (category != null && category.trim().isNotEmpty)
        'category': category.trim(),
      if (condition != null) 'condition': condition.apiValue,
      if (price != null && price > 0) 'price': price.round(),
      if (defectDisclosure != null && defectDisclosure.trim().isNotEmpty)
        'defectDisclosure': defectDisclosure.trim(),
      'forceRefresh': forceRefresh,
    };

    return _apiClient.post<AiBuyerChecklistModel>(
      ApiEndpoints.aiBuyerChecklist,
      data: payload,
      parser: (rawData) =>
          AiBuyerChecklistModel.fromJson(rawData as Map<String, dynamic>),
    );
  }

  /// `POST /api/v1/ai/chat` (`AI 4`)
  Future<NetworkResult<AiChatResponseModel>> sendChatMessage({
    required String message,
    String? threadId,
    double? maxBudget,
    String? category,
  }) {
    final payload = <String, dynamic>{
      'message': message.trim(),
      if (threadId != null && threadId.trim().isNotEmpty)
        'thread_id': threadId.trim(),
      if (maxBudget != null && maxBudget > 0) 'maxBudget': maxBudget.round(),
      if (category != null && category.trim().isNotEmpty)
        'category': category.trim(),
    };

    return _apiClient.post<AiChatResponseModel>(
      ApiEndpoints.aiChat,
      data: payload,
      parser: (rawData) =>
          AiChatResponseModel.fromJson(rawData as Map<String, dynamic>),
    );
  }

  /// `DELETE /api/v1/ai/conversations/:conversationId`
  Future<NetworkResult<void>> deleteConversation(String conversationId) {
    return _apiClient.delete<void>(
      ApiEndpoints.aiConversationById(conversationId),
      parser: (_) {},
    );
  }

  /// `POST /api/v1/ai/visual-search` (Hybrid On-Device Embedding Cosine Similarity)
  Future<NetworkResult<VisualSearchRemoteResponse>> matchVisualSimilarity({
    required List<double> embedding,
    List<String> keywords = const <String>[],
    int topK = 12,
    double minSimilarity = 0.15,
  }) {
    final payload = <String, dynamic>{
      'embedding': embedding,
      if (keywords.isNotEmpty) 'keywords': keywords.take(5).toList(growable: false),
      'topK': topK,
      'minSimilarity': minSimilarity,
    };

    return _apiClient.post<VisualSearchRemoteResponse>(
      ApiEndpoints.aiVisualSearch,
      data: payload,
      parser: (rawData) => VisualSearchRemoteResponse.fromJson(
        rawData as Map<String, dynamic>,
      ),
    );
  }
}

class VisualSearchRemoteResponse {
  const VisualSearchRemoteResponse({
    required this.matches,
    required this.totalIndexed,
    required this.embeddings,
  });

  final List<VisualSimilarityMatch> matches;
  final int totalIndexed;
  final Map<String, List<double>> embeddings;

  factory VisualSearchRemoteResponse.fromJson(Map<String, dynamic> json) {
    final rawMatches = json['matches'] as List? ?? const <dynamic>[];
    final matches = <VisualSimilarityMatch>[];
    for (final item in rawMatches) {
      if (item is Map<String, dynamic> &&
          item['product'] is Map<String, dynamic>) {
        matches.add(
          VisualSimilarityMatch(
            product: ProductModel.fromJson(
              item['product'] as Map<String, dynamic>,
            ),
            similarity: (item['similarity'] as num?)?.toDouble() ?? 0.0,
            hybridScore: (item['hybridScore'] as num?)?.toDouble() ?? 0.0,
            keywordMatched: (item['keywordMatched'] as bool?) ?? false,
          ),
        );
      }
    }

    final rawEmbs = json['embeddings'];
    final embeddings = <String, List<double>>{};
    if (rawEmbs is Map<String, dynamic>) {
      rawEmbs.forEach((key, value) {
        if (value is List) {
          embeddings[key] = value
              .whereType<num>()
              .map((n) => n.toDouble())
              .toList(growable: false);
        }
      });
    }

    return VisualSearchRemoteResponse(
      matches: matches,
      totalIndexed: (json['totalIndexed'] as num?)?.toInt() ?? embeddings.length,
      embeddings: embeddings,
    );
  }
}
