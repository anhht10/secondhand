import '../../../../core/network/network_result.dart';
import '../../../../core/storage/local_preferences.dart';
import '../datasources/product_remote_data_source.dart';
import '../models/product_model.dart';

/// Result of a product feed query including whether it was served from the
/// local offline cache (`F10 - Offline Cached Mode`).
class ProductFeedResponse {
  const ProductFeedResponse({
    required this.items,
    this.meta,
    this.isFromOfflineCache = false,
    this.cachedAt,
  });

  final List<ProductModel> items;
  final PaginationMeta? meta;
  final bool isFromOfflineCache;
  final DateTime? cachedAt;
}

/// Repository for Products (`GET/POST/PATCH/DELETE /api/v1/products`) and
/// offline feed caching (`SharedPreferences`).
class ProductRepository {
  const ProductRepository({
    required this.remoteDataSource,
    this.localPreferences,
  });

  final ProductRemoteDataSource remoteDataSource;
  final LocalPreferences? localPreferences;

  Future<NetworkResult<ProductFeedResponse>> getProducts(
    ProductFilterQuery query,
  ) async {
    final result = await remoteDataSource.getProducts(query);
    if (result is NetworkSuccess<List<ProductModel>>) {
      // Cache the first page of the default discovery feed for offline mode
      if (query.page == 1 && !query.hasActiveFilters) {
        await localPreferences?.saveCachedProductsJson(
          result.data.map((p) => p.toJson()).toList(growable: false),
        );
      }
      return NetworkSuccess<ProductFeedResponse>(
        data: ProductFeedResponse(
          items: result.data,
          meta: result.meta,
          isFromOfflineCache: false,
        ),
        message: result.message,
        meta: result.meta,
      );
    }

    final error = (result as NetworkFailure<List<ProductModel>>).error;
    final cachedJson = localPreferences?.readCachedProductsJson() ?? const [];
    final isOfflineError = error.isNetworkError ||
        error.code == 'NETWORK_ERROR' ||
        error.code == 'TIMEOUT_ERROR';
    if (isOfflineError && query.page == 1 && cachedJson.isNotEmpty) {
      final cachedItems =
          cachedJson.map(ProductModel.fromJson).toList(growable: false);
      final filteredItems = filterCachedProductsLocally(cachedItems, query);
      return NetworkSuccess<ProductFeedResponse>(
        data: ProductFeedResponse(
          items: filteredItems,
          meta: PaginationMeta(
            page: 1,
            limit: query.limit,
            total: filteredItems.length,
            totalPages: 1,
            hasNextPage: false,
            hasPrevPage: false,
          ),
          isFromOfflineCache: true,
          cachedAt: localPreferences?.readCachedProductsTimestamp(),
        ),
        message: 'Loaded from offline cache',
      );
    }

    return NetworkFailure<ProductFeedResponse>(error);
  }

  /// Applies search, category, condition, price, and sort filters locally
  /// so Offline Cached Mode and On-Device Visual Search remain functional offline.
  static List<ProductModel> filterCachedProductsLocally(
    List<ProductModel> items,
    ProductFilterQuery query,
  ) {
    final normalizedSearch = _normalizeForLocalSearch(query.search ?? '');
    final searchTokens = normalizedSearch
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList(growable: false);

    final filtered = items.where((product) {
      if (query.categoryId != null && query.categoryId!.trim().isNotEmpty) {
        final targetCat = query.categoryId!.trim().toLowerCase();
        if (product.category.id.toLowerCase() != targetCat &&
            product.category.slug.toLowerCase() != targetCat) {
          return false;
        }
      }
      if (query.condition != null && product.condition != query.condition) {
        return false;
      }
      if (query.minPrice != null && product.price < query.minPrice!) {
        return false;
      }
      if (query.maxPrice != null && product.price > query.maxPrice!) {
        return false;
      }
      if (searchTokens.isNotEmpty) {
        final haystack = _normalizeForLocalSearch(
          '${product.title} ${product.description} ${product.tags.join(' ')} '
          '${product.category.name} ${product.category.slug} ${product.defectDisclosure}',
        );
        for (final token in searchTokens) {
          if (!haystack.contains(token)) {
            return false;
          }
        }
      }
      return true;
    }).toList(growable: false);

    final sorted = List<ProductModel>.from(filtered);
    switch (query.resolvedSortParam) {
      case 'price_asc':
        sorted.sort((a, b) => a.price.compareTo(b.price));
        break;
      case 'price_desc':
        sorted.sort((a, b) => b.price.compareTo(a.price));
        break;
      case 'popular':
        sorted.sort((a, b) => b.viewsCount.compareTo(a.viewsCount));
        break;
      case 'newest':
      default:
        sorted.sort((a, b) {
          final ta = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          final tb = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          return tb.compareTo(ta);
        });
        break;
    }
    return sorted;
  }

  static String _normalizeForLocalSearch(String input) {
    final lower = input.toLowerCase().trim();
    if (lower.isEmpty) return '';
    const diacriticsMap = <String, String>{
      'à': 'a', 'á': 'a', 'ạ': 'a', 'ả': 'a', 'ã': 'a',
      'â': 'a', 'ầ': 'a', 'ấ': 'a', 'ậ': 'a', 'ẩ': 'a', 'ẫ': 'a',
      'ă': 'a', 'ằ': 'a', 'ắ': 'a', 'ặ': 'a', 'ẳ': 'a', 'ẵ': 'a',
      'è': 'e', 'é': 'e', 'ẹ': 'e', 'ẻ': 'e', 'ẽ': 'e',
      'ê': 'e', 'ề': 'e', 'ế': 'e', 'ệ': 'e', 'ể': 'e', 'ễ': 'e',
      'ì': 'i', 'í': 'i', 'ị': 'i', 'ỉ': 'i', 'ĩ': 'i',
      'ò': 'o', 'ó': 'o', 'ọ': 'o', 'ỏ': 'o', 'õ': 'o',
      'ô': 'o', 'ồ': 'o', 'ố': 'o', 'ộ': 'o', 'ổ': 'o', 'ỗ': 'o',
      'ơ': 'o', 'ờ': 'o', 'ớ': 'o', 'ợ': 'o', 'ở': 'o', 'ỡ': 'o',
      'ù': 'u', 'ú': 'u', 'ụ': 'u', 'ủ': 'u', 'ũ': 'u',
      'ư': 'u', 'ừ': 'u', 'ứ': 'u', 'ự': 'u', 'ử': 'u', 'ữ': 'u',
      'ỳ': 'y', 'ý': 'y', 'ỵ': 'y', 'ỷ': 'y', 'ỹ': 'y',
      'đ': 'd',
    };
    final buffer = StringBuffer();
    for (var i = 0; i < lower.length; i++) {
      final ch = lower[i];
      buffer.write(diacriticsMap[ch] ?? ch);
    }
    return buffer.toString();
  }

  Future<NetworkResult<List<ProductModel>>> getMyListings({
    int page = 1,
    int limit = 20,
    ProductStatus? status,
  }) {
    return remoteDataSource.getMyListings(
      page: page,
      limit: limit,
      status: status,
    );
  }

  Future<NetworkResult<ProductModel>> getProductById(String id) {
    return remoteDataSource.getProductById(id);
  }

  Future<NetworkResult<ProductModel>> createProduct({
    required String title,
    required String description,
    required double price,
    double? originalPrice,
    required String categoryId,
    required ProductCondition condition,
    String? defectDisclosure,
    List<String> images = const <String>[],
    String? location,
    ProductStatus status = ProductStatus.active,
    ProductAiMetadata? aiMetadata,
  }) {
    return remoteDataSource.createProduct(
      title: title,
      description: description,
      price: price,
      originalPrice: originalPrice,
      categoryId: categoryId,
      condition: condition,
      defectDisclosure: defectDisclosure,
      images: images,
      location: location,
      status: status,
      aiMetadata: aiMetadata,
    );
  }

  Future<NetworkResult<ProductModel>> updateProduct({
    required String productId,
    String? title,
    String? description,
    double? price,
    double? originalPrice,
    String? categoryId,
    ProductCondition? condition,
    String? defectDisclosure,
    List<String>? images,
    String? location,
  }) {
    return remoteDataSource.updateProduct(
      productId: productId,
      title: title,
      description: description,
      price: price,
      originalPrice: originalPrice,
      categoryId: categoryId,
      condition: condition,
      defectDisclosure: defectDisclosure,
      images: images,
      location: location,
    );
  }

  Future<NetworkResult<ProductModel>> updateProductStatus({
    required String productId,
    required ProductStatus status,
  }) {
    return remoteDataSource.updateProductStatus(
      productId: productId,
      status: status,
    );
  }

  Future<NetworkResult<void>> deleteProduct(String productId) {
    return remoteDataSource.deleteProduct(productId);
  }

  Future<NetworkResult<List<String>>> uploadImages(
    List<UploadableImageFile> files,
  ) {
    return remoteDataSource.uploadImages(files);
  }
}
